import AppKit
import SwiftUI

/// A gallery-only app: no RouteStore, no engines, no AppDelegate. Cues muted unless `--gallery-sounds`.
struct AppRowGalleryApp: App {
    init() {
        // Fixtures, the fake level source and the demo script must never make sound.
        // `--gallery-sounds` lets real clicks audition cues (the demo script stays silent).
        SoundPlayer.shared.isSuppressed = !AppRowGalleryLaunch.flag("--gallery-sounds")
    }

    var body: some Scene {
        WindowGroup(PlaysOnPickerGalleryLaunch.isRequested ? "Plays On Gallery" : "AppRow Gallery", id: "component-gallery") {
            if PlaysOnPickerGalleryLaunch.isRequested {
                PlaysOnPickerGallery()   // `--gallery-picker`: the "Plays on" list page
            } else {
                AppRowGallery()
            }
        }
            .defaultSize(width: 1010, height: 1000)
            .restorationBehavior(.disabled)
    }
}

/// Component gallery for `AppRow`: every state, light and dark, driven by fixture rows and a fake
/// level source. Opened with `--component-gallery`; nothing here runs otherwise.
///
/// Silent unless `--gallery-sounds` (then cues follow real clicks only; the demo stays scripted).
/// Extra flags: `--gallery-hover` (rows drawn hovered), `--gallery-reduce-motion`,
/// `--gallery-live-only` (three live rows; add `--gallery-one-column` for exactly three, for CPU measurement),
/// `--gallery-empty` (CPU baseline), `--gallery-page-1` / `--gallery-page-2` (half the rows), `--gallery-demo` (scripted events:
/// jump, error, start, follow…, for screenshots of transitions), `--gallery-volume-states` (the volume number drawn hovered on
/// Music, mid-drag on Podcasts and being typed into on TV), `--gallery-script=volume` (scrubs Music's volume),
/// `--gallery-log-volume` (prints every stored volume write), `--haptics-log` (prints every haptic request).
enum AppRowGalleryLaunch {
    static let argument = "--component-gallery"
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains(argument) }
    static func flag(_ name: String) -> Bool { ProcessInfo.processInfo.arguments.contains(name) }
    /// `--gallery-showcase`: README recordings — four realistic rows, no toolbar or captions, one column
    /// (`--gallery-dark` for dark), and a scripted jump → volume scrub → picker → follow sequence.
    static var showcase: Bool { flag("--gallery-showcase") }
}

@MainActor @Observable
final class AppRowGalleryModel {
    struct Entry: Identifiable {
        let id: String
        var caption: String
        var row: AppAudioRow
        var deviceID: String?          // nil = Same as Mac
        var accent: AppAccent
        var jump: AppRowJump?
        var disabled = false
    }

    struct Device {
        let id: String, name: String, short: String, transport: DeviceTransport
    }

    static let devices: [Device] = AppRowGalleryLaunch.showcase ? showcaseDevices : galleryDevices
    /// The showcase uses this Mac's real outputs, not stand-ins.
    static let showcaseDevices: [Device] = [
        Device(id: "mbp", name: "MacBook Pro Speakers", short: "MacBook", transport: .builtIn),
        Device(id: "airpods", name: "AirPods Pro", short: "AirPods", transport: .bluetooth),
        Device(id: "lg", name: "LG HDR 4K", short: "LG HDR 4K", transport: .display),
    ]
    static let galleryDevices: [Device] = [
        Device(id: "mbp", name: "MacBook Pro Speakers", short: "MacBook", transport: .builtIn),
        Device(id: "desk", name: "Desk Speakers", short: "Desk", transport: .usb),
        Device(id: "airpods", name: "AirPods Pro", short: "AirPods", transport: .bluetooth),
        Device(id: "homepod", name: "Kitchen HomePod", short: "HomePod", transport: .airPlay),
    ]

    var entries: [Entry] = []
    var macOutput = "mbp"
    var simulatesHover = AppRowGalleryLaunch.flag("--gallery-hover")
    var motion: MotionPreference = AppRowGalleryLaunch.flag("--gallery-reduce-motion") ? .reduced : .system
    var liveOnly = AppRowGalleryLaunch.flag("--gallery-live-only")
    var openPicker: String?
    /// Volume number drawn hovered / dragged / typed into, per entry (gallery only).
    var volumeSimulation: [String: AppRowVolumeSimulation] = AppRowGalleryLaunch.flag("--gallery-volume-states")
        ? ["music": .hover, "podcasts": .drag, "tv": .edit] : [:]
    private var jumpCounter = 0

    init() {
        if AppRowGalleryLaunch.showcase {
            // Everything starts on the Mac — the way macOS leaves it.
            entries = [
                entry("zoom", "", "us.zoom.xos", "Zoom", .live, nil, 1, playing: true, tint: 0x0B5CFF),
                entry("music", "", "com.apple.Music", "Music", .live, nil, 0.8, playing: true, tint: 0xFA2D48),
                entry("chrome", "", "com.google.Chrome", "Chrome", .live, nil, 1, playing: true, tint: 0x1A73E8),
                entry("safari", "", "com.apple.Safari", "Safari", nil, nil, 1, playing: true, tint: 0x3A9BF7),
            ]
            return
        }
        entries = [
            entry("music", "Live · Desk", "com.apple.Music", "Music", .live, "desk", 0.8, playing: true, tint: 0xFA2D48),
            entry("podcasts", "Live · AirPods", "com.apple.podcasts", "Podcasts", .live, "airpods", 1, playing: true, tint: 0x9B4DE0),
            entry("tv", "Live · Same as Mac, 60 %", "com.apple.TV", "TV", .live, nil, 0.6, playing: true, tint: 0x3A7BF7),
            entry("memos", "Live · muted (0 %)", "com.apple.VoiceMemos", "Voice Memos", .live, "desk", 0, playing: true, tint: 0xFF453A),
            entry("safari", "Not customised · playing", "com.apple.Safari", "Safari", nil, nil, 1, playing: true, tint: 0x3A9BF7),
            entry("mail", "Not customised · quiet", "com.apple.mail", "Mail", nil, nil, 1, playing: false, tint: 0x2F8CFF),
            entry("facetime", "Starting", "com.apple.FaceTime", "FaceTime", .starting, "desk", 1, playing: true, tint: 0x34C759),
            entry("messages", "Permission pending", "com.apple.MobileSMS", "Messages", .permissionPending, "airpods", 1, playing: true, tint: 0x34C759),
            entry("books", "Ready", "com.apple.iBooksX", "Books", .ready, "homepod", 1, playing: false, tint: 0xFF9500),
            entry("notes", "Paused", "com.apple.Notes", "Notes", .paused, "desk", 0.7, playing: true, tint: 0xFFCC00),
            entry("freeform", "Device away", "com.apple.freeform", "Freeform", .attention(.deviceMissing(name: "AirPods Pro")), "airpods", 1, playing: true, tint: 0x0A84FF),
            entry("photos", "App not open", "com.apple.Photos", "Photos", .attention(.appNotRunning(name: "Photos")), "homepod", 1, playing: false, tint: 0xFF2D55),
            entry("maps", "Permission denied", "com.apple.Maps", "Maps", .error(.permissionDenied), "desk", 1, playing: true, tint: 0x30B0C7),
            entry("calendar", "Couldn’t connect", "com.apple.iCal", "Calendar", .error(.captureFailed(message: "Tap failed (-50)")), "airpods", 1, playing: true, tint: 0xFF3B30),
            entry("reminders", "Disabled", "com.apple.reminders", "Reminders", .live, "desk", 0.5, playing: true, tint: 0xFF9500, disabled: true),
        ]
    }

    /// `--gallery-page-1` / `--gallery-page-2` show one half (screenshots of a short window).
    /// Flag-only on purpose: a bare value argument ("2") is delivered as a file to open, and the
    /// window group then opens no default window.
    let page: Int = AppRowGalleryLaunch.flag("--gallery-page-1") ? 1 : AppRowGalleryLaunch.flag("--gallery-page-2") ? 2 : 0

    var visibleEntries: [Entry] {
        if AppRowGalleryLaunch.flag("--gallery-empty") { return [] }   // CPU baseline: app + window, no rows
        if AppRowGalleryLaunch.showcase { return entries }
        if liveOnly { return entries.filter { ["music", "podcasts", "tv"].contains($0.id) } }
        switch page {
        case 1: return Array(entries.prefix(8))
        case 2: return Array(entries.dropFirst(8))
        default: return entries
        }
    }

    // MARK: Fixtures

    private func entry(_ id: String, _ caption: String, _ bundleID: String, _ name: String, _ state: RouteState?,
                       _ device: String?, _ volume: Float, playing: Bool, tint: UInt32, disabled: Bool = false) -> Entry {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        let icon = url.map { NSWorkspace.shared.icon(forFile: $0.path) }
        let playsOn: PlaysOn = device.map { d in .device(uid: d, name: Self.devices.first { $0.id == d }!.name) } ?? .sameAsMac
        let row = AppAudioRow(bundleID: bundleID, name: name, icon: icon, url: url, isPlaying: playing, playsOn: playsOn,
                              volume: volume, isPinned: false, routeState: state, membership: playing ? .playing : .kept)
        let color = Color(.sRGB, red: Double((tint >> 16) & 0xFF) / 255, green: Double((tint >> 8) & 0xFF) / 255,
                          blue: Double(tint & 0xFF) / 255)
        return Entry(id: id, caption: caption, row: row, deviceID: device, accent: AppAccent(color: color), disabled: disabled)
    }

    func destination(for entry: Entry) -> AppRowDestination {
        let id = entry.deviceID ?? macOutput
        let d = Self.devices.first { $0.id == id }!
        return AppRowDestination(id: d.id, name: d.name, shortName: d.short, transport: d.transport, isMacOutput: id == macOutput)
    }

    private func update(_ id: String, _ change: (inout Entry) -> Void) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[i])
    }

    private func rebuild(_ e: inout Entry, state: RouteState?? = .none, device: String?? = .none, volume: Float? = nil, playing: Bool? = nil) {
        let r = e.row
        let newDevice = device ?? e.deviceID
        let playsOn: PlaysOn = newDevice.map { d in .device(uid: d, name: Self.devices.first { $0.id == d }!.name) } ?? .sameAsMac
        e.deviceID = newDevice
        e.row = AppAudioRow(bundleID: r.bundleID, name: r.name, icon: r.icon, url: r.url, isPlaying: playing ?? r.isPlaying,
                            playsOn: playsOn, volume: volume ?? r.volume, isPinned: r.isPinned,
                            routeState: state ?? r.routeState, membership: r.membership)
    }

    // MARK: Intents (simulated picker and engine)

    /// Simulated "Plays on" picker: cycles Desk → AirPods → HomePod → Same as Mac.
    func chooseNext(_ id: String) {
        let order: [String?] = ["desk", "airpods", "homepod", nil]
        update(id) { e in
            let i = order.firstIndex(where: { $0 == e.deviceID }) ?? 0
            jumpCounter += 1
            rebuild(&e, device: .some(order[(i + 1) % order.count]))
            e.jump = AppRowJump(id: jumpCounter, userCaused: true)
        }
    }

    func choose(_ id: String, device: String?) {
        update(id) { e in
            jumpCounter += 1
            rebuild(&e, device: .some(device))
            e.jump = AppRowJump(id: jumpCounter, userCaused: true)
        }
    }

    /// Read at poll time (the fake level is post-volume, like LevelFeed), not captured at render.
    func volume(of id: String) -> Float { entries.first { $0.id == id }?.row.volume ?? 1 }

    func setVolume(_ id: String, _ v: Float) {
        if AppRowGalleryLaunch.flag("--gallery-log-volume") {   // scripted scroll checks read the stored value
            FileHandle.standardError.write(Data("volume \(id) = \(v)\n".utf8))
        }
        update(id) { rebuild(&$0, volume: v) }
    }

    func perform(_ action: AppRowAction, on id: String) {
        switch action {
        case .resume: update(id) { rebuild(&$0, state: .some(.live)) }
        case .retry:
            update(id) { rebuild(&$0, state: .some(.starting)) }
            Task { try? await Task.sleep(for: .milliseconds(700)); update(id) { rebuild(&$0, state: .some(.live)) } }
        case .openSettings:
            Task { try? await Task.sleep(for: .milliseconds(1200)); update(id) { rebuild(&$0, state: .some(.live)) } }
        }
    }

    /// `--gallery-script=volume`: Music's number is dragged 80 → 50 (detent, held) → 100 → 35 at 30 Hz,
    /// the way a pointer would scrub it, then released.
    func scrubVolume(id: String = "music", legs: [(Float, Int)] = [(0.5, 30), (0.5, 8), (1.0, 40), (1.0, 8), (0.35, 50)]) async {
        volumeSimulation[id] = .drag
        var v = entries.first { $0.id == id }?.row.volume ?? 0.8
        for (target, frames) in legs {
            let start = v
            for f in 1...frames {
                try? await Task.sleep(for: .milliseconds(33))
                v = start + (target - start) * Float(f) / Float(frames)
                setVolume(id, (v * 100).rounded() / 100)
            }
        }
        try? await Task.sleep(for: .milliseconds(300))
        volumeSimulation[id] = nil
    }

    func toggleMacOutput() { macOutput = macOutput == "mbp" ? "airpods" : "mbp" }

    /// README showcase: the call goes to your earphones, music to the monitor, the browser turned down.
    func runShowcase() {
        Task {
            try? await Task.sleep(for: .seconds(1.4)); openPicker = "zoom"
            try? await Task.sleep(for: .seconds(1.4)); openPicker = nil; choose("zoom", device: "airpods")
            try? await Task.sleep(for: .seconds(2.0)); openPicker = "music"
            try? await Task.sleep(for: .seconds(1.3)); openPicker = nil; choose("music", device: "lg")
            try? await Task.sleep(for: .seconds(2.0)); await scrubVolume(id: "chrome", legs: [(0.6, 24), (0.3, 30)])
        }
    }

    func startFaceTime() {
        update("facetime") { rebuild(&$0, state: .some(.starting)) }
        Task { try? await Task.sleep(for: .milliseconds(600)); update("facetime") { rebuild(&$0, state: .some(.live)) } }
    }

    func toggleCalendarError() {
        update("calendar") { e in
            rebuild(&e, state: .some(e.row.routeState == .live ? .error(.captureFailed(message: "Tap failed (-50)")) : .live))
        }
    }

    func toggleNotesPause() {
        update("notes") { e in rebuild(&e, state: .some(e.row.routeState == .paused ? .live : .paused)) }
    }

    func toggleAirPodsAway() {
        update("freeform") { e in
            rebuild(&e, state: .some(e.row.routeState == .live ? .attention(.deviceMissing(name: "AirPods Pro")) : .live))
        }
    }

    /// Scripted events for screenshots (`--gallery-demo`).
    func runDemo() {
        SoundPlayer.shared.isSuppressed = true   // scripted changes are never gestures
        Task {
            let steps: [(Double, () -> Void)] = [
                (2.0, { self.chooseNext("music") }),
                (4.0, { self.toggleCalendarError() }),
                (5.0, { self.toggleCalendarError() }),
                (6.0, { self.startFaceTime() }),
                (8.0, { self.toggleMacOutput() }),
                (10.0, { self.toggleNotesPause() }),
                (11.0, { self.chooseNext("books") }),
                (12.0, { self.toggleAirPodsAway() }),
                (14.0, { self.openPicker = "music" }),
            ]
            var t = 0.0
            for (at, step) in steps {
                try? await Task.sleep(for: .seconds(at - t))
                t = at
                step()
            }
        }
    }
}

/// Fake meter: musical, speech-like and steady shapes, so each live row breathes differently.
enum AppRowFakeLevels {
    static func level(for id: String, at t: Double) -> Float {
        let v: Double = switch id {
        case "music": 0.5 + 0.3 * pow(max(0, sin(t * .pi * 4)), 4) + 0.1 * sin(t * 0.7)
        case "podcasts": sin(t * 0.8) > -0.3 ? 0.12 + 0.6 * max(0, sin(t * .pi * 5.3)) * (0.75 + 0.25 * sin(t * 17)) : 0.03
        case "calendar", "freeform", "facetime": 0.55 + 0.25 * pow(max(0, sin(t * .pi * 3.6)), 3)
        default: 0.4 + 0.2 * sin(t * 2.3) + 0.08 * sin(t * 11)
        }
        return Float(max(0, min(1, v)))
    }
}

struct AppRowGallery: View {
    @State private var model = AppRowGalleryModel()

    var body: some View {
        Group {
            if AppRowGalleryLaunch.showcase {
                column(AppRowGalleryLaunch.flag("--gallery-dark") ? .dark : .light)
                    .fixedSize()
            } else {
                VStack(spacing: 0) {
                    controls
                    Divider()
                    ScrollView {
                        HStack(alignment: .top, spacing: Spacing.l) {
                            column(.light)
                            if !AppRowGalleryLaunch.flag("--gallery-one-column") { column(.dark) }
                        }
                        .padding(Spacing.l)
                    }
                }
                .frame(minWidth: 820, minHeight: 640)
            }
        }
        .environment(\.motionPreference, model.motion)
        .resolvesMotionPreference()
        .glassVisibilityTracking()
        .onAppear {
            if AppRowGalleryLaunch.flag("--gallery-demo") { model.runDemo() }
            if AppRowGalleryLaunch.showcase { model.runShowcase() }
            AppRowGalleryScript.requested?.run(on: model)   // `--gallery-script=follow|stress` (AppRowGalleryScript.swift)
        }
    }

    private var controls: some View {
        HStack(spacing: Spacing.xs) {
            Button("Jump Music") { model.chooseNext("music") }
            Button("Jump Books (quiet)") { model.chooseNext("books") }
            Button("Mac → \(model.macOutput == "mbp" ? "AirPods" : "MacBook")") { model.toggleMacOutput() }
            Button("Start FaceTime") { model.startFaceTime() }
            Button("Calendar error") { model.toggleCalendarError() }
            Button("Pause Notes") { model.toggleNotesPause() }
            Button("AirPods away") { model.toggleAirPodsAway() }
            Spacer()
            Toggle("Hover", isOn: $model.simulatesHover)
            Toggle("Live only", isOn: $model.liveOnly)
            Picker("Motion", selection: $model.motion) {
                Text("System").tag(MotionPreference.system)
                Text("Reduced").tag(MotionPreference.reduced)
                Text("Full").tag(MotionPreference.full)
            }
            .frame(width: 170)
        }
        .controlSize(.small)
        .padding(Spacing.s)
    }

    private func column(_ scheme: ColorScheme) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(model.visibleEntries) { entry in
                VStack(alignment: .leading, spacing: 0) {
                    if !AppRowGalleryLaunch.showcase {
                        Text(entry.caption)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .padding(.leading, Spacing.s)
                            .padding(.top, 4)
                    }
                    AppRow(row: entry.row, destination: model.destination(for: entry),
                           level: { [model] in AppRowFakeLevels.level(for: entry.id, at: Date().timeIntervalSinceReferenceDate) * model.volume(of: entry.id) },
                           accent: entry.accent, isPickerOpen: model.openPicker == entry.id, jump: entry.jump,
                           followIndex: followIndex(entry),
                           onChooseDevice: { model.chooseNext(entry.id) },
                           onVolumeChange: { model.setVolume(entry.id, $0) },
                           onAction: { model.perform($0, on: entry.id) })
                        .disabled(entry.disabled)
                        .environment(\.appRowVolumeSimulation, model.volumeSimulation[entry.id] ?? .none)
                }
            }
        }
        .padding(Spacing.xs)
        .frame(width: ColumnTrack.panel)
        .background(.regularMaterial, in: Radius.shape(Radius.float))
        .overlay(Radius.shape(Radius.float).strokeBorder(AppRowPalette.rim, lineWidth: 0.5))
        .padding(Spacing.l)
        .background(wallpaper(scheme), in: Radius.shape(Radius.card))
        .appRowColumns(deviceLabels: AppRowGalleryModel.devices.map(\.short))
        .environment(\.appRowSimulatesHover, model.simulatesHover)
        .environment(\.colorScheme, scheme)
    }

    private func followIndex(_ entry: AppRowGalleryModel.Entry) -> Int {
        let follows = model.visibleEntries.filter { $0.deviceID == nil }
        return follows.firstIndex { $0.id == entry.id } ?? 0
    }

    private func wallpaper(_ scheme: ColorScheme) -> LinearGradient { Self.wallpaper(scheme) }

    static func wallpaper(_ scheme: ColorScheme) -> LinearGradient {
        scheme == .dark
            ? LinearGradient(colors: [Color(red: 0.48, green: 0.24, blue: 0.32), Color(red: 0.16, green: 0.13, blue: 0.30),
                                      Color(red: 0.11, green: 0.31, blue: 0.44)], startPoint: .topLeading, endPoint: .bottomTrailing)
            : LinearGradient(colors: [Color(red: 0.96, green: 0.73, blue: 0.54), Color(red: 0.72, green: 0.61, blue: 0.94),
                                      Color(red: 0.44, green: 0.71, blue: 0.85)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
