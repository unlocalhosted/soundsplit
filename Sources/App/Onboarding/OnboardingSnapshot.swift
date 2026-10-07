#if DEBUG
import AppKit
import SwiftUI

/// `--onboarding-snapshot=<dir>` (debug builds only): renders every onboarding scene and state to
/// PNGs without ever showing anything. The real stage and coordinator run against the simulated
/// Mac in a borderless window ordered *below the desktop picture* (drawn and animating, never
/// visible), as an accessory app (no Dock icon, no menu bar, never activated), with all sound
/// muted (no audio engine starts) and no menu-bar item or flight panel. Each frame is the window's
/// layer tree rendered into a bitmap over a stand-in desktop, so nothing needs screen recording.
/// `--onboarding-snapshot-only=<prefix>` limits the run to matching shots (e.g. `cpu-`).
@MainActor
enum OnboardingSnapshot {
    static let argument = "--onboarding-snapshot"
    private(set) static var isActive = false

    static var directory: URL? { OnboardingPreviewLaunch.value(argument).map { URL(fileURLWithPath: $0) } }

    struct Shot {
        let name: String
        let scene: OnboardingPreviewHost.Scene
        var scheme: ColorScheme = .dark
        var reduceMotion = false
        /// Capture times (seconds after the scene starts) and their labels.
        let frames: [(Double, String)]
    }

    static let shots: [Shot] = {
        var all: [Shot] = []
        for scheme in [ColorScheme.dark, .light] {
            let p = scheme == .dark ? "dark" : "light"
            all += [
                Shot(name: "\(p)-1-barrier", scene: .barrier, scheme: scheme,
                     frames: [(0.45, "a-apps-pop"), (2.0, "b-toggle")]),
                Shot(name: "\(p)-2-choice", scene: .choice, scheme: scheme,
                     frames: [(1.75, "a-leaving"), (1.95, "b-flight"), (2.15, "c-landing"), (3.2, "d-never-both")]),
                Shot(name: "\(p)-3-split", scene: .split, scheme: scheme,
                     frames: [(3.6, "a-funnel"), (4.15, "b-rise"), (4.8, "c-ride"), (5.4, "d-ride-late"), (6.0, "e-landed"),
                              (7.2, "f-volume"), (8.4, "g-continue")]),
                Shot(name: "\(p)-3-carry", scene: .carry, scheme: scheme, frames: [(8.3, "a-held"), (8.95, "b-over"), (10.0, "c-dropped")]),
                Shot(name: "\(p)-4-ask", scene: .ask, scheme: scheme, frames: [(9.6, "a-one-permission")]),
                Shot(name: "\(p)-4-wait", scene: .wait, scheme: scheme, frames: [(10.2, "a-asking"), (15.5, "b-hint")]),
                Shot(name: "\(p)-4-denied", scene: .denied, scheme: scheme, frames: [(10.8, "a-denied")]),
                Shot(name: "\(p)-4-allowed", scene: .allowed, scheme: scheme, frames: [(14.0, "a-allowed-relaunch")]),
                Shot(name: "\(p)-5-lives", scene: .lives, scheme: scheme, frames: [(10.4, "a-unlock"), (11.5, "b-lives-up-here"), (13.6, "c-popover")]),
                Shot(name: "\(p)-6-one-device", scene: .onedevice, scheme: scheme, frames: [(1.2, "a-barrier"), (6.4, "b-own-volume")]),
                Shot(name: "\(p)-7-connect", scene: .connect, scheme: scheme, frames: [(2.4, "a-slot"), (3.0, "b-arriving"), (4.0, "c-connected")]),
            ]
        }
        all += [
            Shot(name: "rm-2-choice", scene: .choice, reduceMotion: true, frames: [(1.7, "a-crossfade"), (2.4, "b-landed")]),
            Shot(name: "rm-3-split", scene: .split, reduceMotion: true, frames: [(3.6, "a-funnel"), (4.6, "b-split"), (7.2, "c-volume")]),
            Shot(name: "cpu-breathing", scene: .barrier, frames: [(12, "end")]),
            Shot(name: "cpu-flipping", scene: .carrying, frames: [(14, "end")]),
            Shot(name: "cpu-carry", scene: .carry, frames: [(12, "end")]),
        ]
        return all
    }()

    static func run(to directory: URL) {
        isActive = true
        OnboardingCoordinator.activatesForAlert = false
        OrbStageView.animatesWhenOccluded = true
        GlassVisibilityReader.forceVisible = true
        SoundPlayer.shared.isSuppressed = true
        SourceIdentityCache.root = FileManager.default.temporaryDirectory.appendingPathComponent("SoundSplitOnboardingPreview")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let host = OnboardingPreviewHost(installsStatusItem: false)
        host.cues.isMuted = true
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: StageGeometry.size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.stationary, .ignoresCycle, .canJoinAllSpaces]
        window.hasShadow = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = NSHostingView(rootView: OnboardingPreviewRoot(host: host))
        window.center()
        window.orderBack(nil)
        let only = OnboardingPreviewLaunch.value("--onboarding-snapshot-only")
        Task { @MainActor in
            for shot in shots where only.map({ shot.name.hasPrefix($0) }) ?? !shot.name.hasPrefix("cpu-") {
                await take(shot, host: host, window: window, directory: directory)
            }
            print("snapshots: done")
            fflush(stdout)
            exit(0)
        }
        app.run()
    }

    private static func take(_ shot: Shot, host: OnboardingPreviewHost, window: NSWindow, directory: URL) async {
        host.scheme = shot.scheme
        host.motion = shot.reduceMotion ? .reduced : .full
        window.appearance = NSAppearance(named: shot.scheme == .dark ? .darkAqua : .aqua)
        window.setContentSize(StageGeometry.size)
        window.center()
        host.world.devicesScenario = .two
        host.world.permissionScenario = .allow
        host.go(to: shot.scene)
        print("shot \(shot.name) start")
        fflush(stdout)
        let start = ContinuousClock.now
        for (at, label) in shot.frames {
            try? await Task.sleep(until: start + .milliseconds(Int(at * 1000)), clock: .continuous)
            guard !shot.name.hasPrefix("cpu-") else { continue }
            let url = directory.appendingPathComponent("\(shot.name)-\(label).png")
            capture(window, dark: shot.scheme == .dark, to: url)
        }
        print("shot \(shot.name) end")
        fflush(stdout)
    }

    /// The window's layer tree over a stand-in desktop (the prototype's wallpaper) and the window's
    /// frost tint, at 2×.
    private static func capture(_ window: NSWindow, dark: Bool, to url: URL) {
        guard let view = window.contentView, let layer = view.layer else { return }
        view.layoutSubtreeIfNeeded()
        CATransaction.flush()
        let scale: CGFloat = 2
        let size = view.bounds.size
        guard let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: scale, y: scale)
        // Desktop: the prototype's soft wallpaper, then the window's frost.
        let wall: [NSColor] = dark
            ? [NSColor(srgbRed: 0.42, green: 0.24, blue: 0.35, alpha: 1), NSColor(srgbRed: 0.24, green: 0.22, blue: 0.44, alpha: 1), NSColor(srgbRed: 0.04, green: 0.06, blue: 0.12, alpha: 1)]
            : [NSColor(srgbRed: 0.96, green: 0.73, blue: 0.64, alpha: 1), NSColor(srgbRed: 0.73, green: 0.70, blue: 0.91, alpha: 1), NSColor(srgbRed: 0.56, green: 0.70, blue: 0.90, alpha: 1)]
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: wall.map(\.cgColor) as CFArray, locations: [0, 0.5, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: size.width, y: 0), options: [])
        let tint = dark ? NSColor(srgbRed: 24 / 255, green: 26 / 255, blue: 34 / 255, alpha: 0.86) : NSColor(srgbRed: 246 / 255, green: 247 / 255, blue: 251 / 255, alpha: 0.84)
        ctx.setFillColor(tint.cgColor)
        ctx.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: 20, cornerHeight: 20, transform: nil))
        ctx.fillPath()
        // Layer trees render y-down for flipped (AppKit) views.
        if layer.isGeometryFlipped || view.isFlipped {
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        layer.render(in: ctx)
        guard let image = ctx.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }
}
#endif
