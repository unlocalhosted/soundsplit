import AppKit
import SwiftUI

/* ─────────────────────────────────────────────────────────────────────────
 * ANIMATION STORYBOARD — Scene "Lives here" fold (OnboardingStep.livesHere,
 *   from LivesTiming.fold = 1500 ms; the orb has already flown into the item)
 *
 *    0ms   the window folds into a popover hung under the menu-bar item
 *          (frame, settle-like curve, 420ms); the stage becomes the real
 *          rows, each app on the device scene 4 gave it
 *  420ms   the menu-bar item lights up once, as if its menu were open
 *  600ms   footer "SoundSplit lives here." + Done rises 4pt (settle)
 *          (= LivesTiming.callout, 2100 ms into the scene)
 *  Done  → the popover closes into the item (fade + shrink, 200ms)
 *          → complete
 * Reduce Motion: no travel; the window crossfades into place (200ms).
 * ───────────────────────────────────────────────────────────────────────── */
enum LivesHereTiming {
    static let fold = 0.42          // window → popover
    static let markLight = 0.42     // the menu-bar item lights
    static let footer = LivesTiming.callout - LivesTiming.fold   // "SoundSplit lives here." + Done
    static let all = [markLight, footer]
    static let close = 0.20         // popover closes into the item
    static let reduceMotionFade = 0.20
}

enum LivesHereLayout {
    static let popover = CGSize(width: ColumnTrack.panel, height: 236)
    /// How far right of the popover's trailing edge the item's centre sits (hung under it).
    static let itemInset: CGFloat = 40
    static let gapBelowMenuBar: CGFloat = 6
    static let footerRise: CGFloat = 4
}

/// "Lives here": the window becomes the menu-bar popover, so the lesson sits where it's true.
struct OnboardingLivesHere: View {
    let coordinator: OnboardingCoordinator

    @Environment(\.resolvedReduceMotion) private var reduceMotion
    @State private var stage = 0
    @State private var window: NSWindow?
    @State private var highlight = MenuBarItemHighlight()
    @State private var closing = false

    var body: some View {
        let model = OnboardingStageModel(coordinator)
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text("Playing now")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, Spacing.xs)
                .padding(.bottom, Spacing.xxs)
            ForEach(model.apps) { app in
                row(app: app, model: model)
            }
            Spacer(minLength: 0)
            footer
        }
        .padding(Spacing.s)
        .frame(width: LivesHereLayout.popover.width, height: LivesHereLayout.popover.height, alignment: .top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()   // a popover has no title bar
        .background(WindowReader { window = $0 })
        .opacity(closing ? 0 : 1)
        .task(id: window != nil) {
            guard let window else { return }
            await fold(window)
        }
        .onDisappear { highlight.hide() }
    }

    /// The real row, inert: a picture of the main UI, not a second set of controls. Each app is
    /// where scene 3 sent it (the call on the headphones, music on the Mac at the volume it was
    /// given, the browser the same as the Mac). Device names stay generic, as everywhere in onboarding.
    private func row(app: StageApp, model: OnboardingStageModel) -> some View {
        let device = model.device(coordinator.appPlacement[app.id]) ?? model.splitDevice(for: app)
        let sameAsMac = device == nil || (app.role == .browser && device?.role == .mac)
        let playsOn: PlaysOn = sameAsMac ? .sameAsMac : .device(uid: device!.id, name: device!.name)
        let playing = coordinator.playingApps.contains { $0.id == app.id }
        let row = AppAudioRow(bundleID: app.id, name: app.shortName, icon: app.icon, url: app.choice.url, isPlaying: playing,
                              playsOn: playsOn, volume: coordinator.appVolume[app.id] ?? 1, isPinned: false,
                              routeState: nil, membership: .playing)
        let shown = sameAsMac ? model.mac : device
        let destination = shown.map {
            AppRowDestination(id: $0.id, name: $0.name, transport: $0.kind.glyphFamily, isMacOutput: $0.role == .mac)
        } ?? AppRowDestination(id: AudioRoute.systemDefaultOutputUID, name: OnboardingDeviceName.mac,
                               transport: .builtIn, isMacOutput: true)
        return AppRow(row: row, destination: destination, level: { nil },
                      accent: AppAccent.resolve(bundleID: app.id, url: app.choice.url),
                      onChooseDevice: {}, onVolumeChange: { _ in }, onAction: { _ in })
            .allowsHitTesting(false)
    }

    private var footer: some View {
        HStack {
            Text("SoundSplit lives here.")
                .font(.callout.weight(.semibold))
            Spacer()
            Button("Done") { close() }
                .buttonStyle(.glassProminent).tint(.accentColor)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, Spacing.xs)
        .opacity(stage >= 2 ? 1 : 0)
        .offset(y: stage >= 2 || reduceMotion ? 0 : LivesHereLayout.footerRise)
        .motion(.settle, value: stage)
    }

    // MARK: Fold

    private func fold(_ window: NSWindow) async {
        // A popover has no window buttons.
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(button)?.isHidden = true
        }
        let screen = window.screen ?? NSScreen.main
        let item = MenuBarItemHighlight.statusItemFrame(on: screen)
        let target = Self.popoverFrame(under: item, on: screen)
        OnboardingStopwatch.shared.log("fold: status item \(item.map { "\($0)" } ?? "none") → popover \(target)")
        if reduceMotion {
            await NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = LivesHereTiming.reduceMotionFade / 2
                window.animator().alphaValue = 0
            }
            window.setFrame(target, display: true)
            await NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = LivesHereTiming.reduceMotionFade / 2
                window.animator().alphaValue = 1
            }
        } else {
            await NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = LivesHereTiming.fold
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)   // ≈ Motion.settle
                window.animator().setFrame(target, display: true)
            }
        }
        let start = ContinuousClock.now
        for (i, at) in LivesHereTiming.all.enumerated() {
            if !reduceMotion { try? await Task.sleep(until: start + .milliseconds(Int((at - LivesHereTiming.fold) * 1000)), clock: .continuous) }
            guard !Task.isCancelled else { return }
            stage = i + 1
            if i == 0, let item { highlight.show(over: item) }
        }
    }

    private func close() {
        guard !closing else { return }
        highlight.hide()
        guard let window, !reduceMotion else { coordinator.finish(); return }
        let item = MenuBarItemHighlight.statusItemFrame(on: window.screen)
        let end = item.map { CGRect(x: $0.midX - 20, y: $0.minY - 20, width: 40, height: 20) } ?? window.frame
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = LivesHereTiming.close
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            window.animator().setFrame(end, display: true)
            window.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                coordinator.finish()
                window.alphaValue = 1
            }
        }
        closing = true
    }

    /// The popover's frame, hung under the status item (or the top-right corner without one).
    static func popoverFrame(under item: CGRect?, on screen: NSScreen?) -> CGRect {
        let size = LivesHereLayout.popover
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let anchorX = item?.midX ?? visible.maxX - 120
        let top = (item?.minY ?? visible.maxY) - LivesHereLayout.gapBelowMenuBar
        let x = min(max(anchorX - size.width + LivesHereLayout.itemInset, visible.minX + 8), visible.maxX - size.width - 8)
        return CGRect(x: x, y: top - size.height, width: size.width, height: size.height)
    }
}

/// Lights the app's menu-bar item once, the way an open menu does, so "lives here" points at it.
@MainActor
final class MenuBarItemHighlight {
    private var panel: NSPanel?

    /// Our process's status item, in screen coordinates (MenuBarExtra, or the preview's item).
    /// With several displays the item is on each menu bar: prefer the one on `screen`.
    static func statusItemFrame(on screen: NSScreen? = nil) -> CGRect? {
        let items = NSApp.windows.filter { String(describing: type(of: $0)).contains("StatusBarWindow") && $0.frame.width > 0 }.map(\.frame)
        if let screen, let here = items.first(where: { screen.frame.intersects($0) }) { return here }
        return items.first
    }

    func show(over frame: CGRect) {
        let panel = self.panel ?? NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                          backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: MenuBarItemGlow())
        panel.setFrame(frame.insetBy(dx: 0, dy: 1), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 1
        }
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct MenuBarItemGlow: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(Color.primary.opacity(0.18))
            .padding(.horizontal, 1)
    }
}

/// Hands the hosting NSWindow to SwiftUI.
struct WindowReader: NSViewRepresentable {
    let onWindow: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        var onWindow: (@MainActor (NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.onWindow?(window) }
            }
        }
    }
}
