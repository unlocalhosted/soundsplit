import AppKit
import SwiftUI

/// Component gallery page for `PlaysOnPicker`, composed under real `AppRow`s exactly as the panel
/// will: fixtures only, no RouteStore, no engines. Opened with `--component-gallery --gallery-picker`.
///
/// Silent unless `--gallery-sounds` (then a real pick auditions the device kind's landing chime on
/// the Mac's output; the demo script stays silent). Extra flags: `--gallery-reduce-motion`,
/// `--gallery-all-open` (every scenario open at once, for screenshots — breaks "one list at a time"
/// on purpose), `--gallery-one-column` (light only), `--gallery-page-1` / `--gallery-page-2`, `--gallery-closed` (CPU baseline: no list open), `--gallery-cursor` (keyboard cursor drawn on
/// the second item of every open list), `--gallery-demo` (scripted: open, preview, device appears,
/// device leaves, pick → jump).
enum PlaysOnPickerGalleryLaunch {
    static let argument = "--gallery-picker"
    static var isRequested: Bool { AppRowGalleryLaunch.flag(argument) }
}

@MainActor @Observable
final class PlaysOnPickerGalleryModel {
    struct Entry: Identifiable {
        let id: String
        var caption: String
        var row: AppAudioRow
        var accent: AppAccent
        var jump: AppRowJump?
        /// nil: the shared device list.
        var devices: [PlaysOnDevice]?
        var focusRequest = 0
    }

    static let standardDevices: [PlaysOnDevice] = [
        PlaysOnDevice(id: "mbp", name: "MacBook Pro Speakers", shortName: "MacBook", kind: .macSpeakers(.laptop)),
        PlaysOnDevice(id: "desk", name: "Desk Speakers", shortName: "Desk", kind: .usbInterface),
        PlaysOnDevice(id: "airpods", name: "AirPods Pro", shortName: "AirPods", kind: .airPods(.pro1)),
        PlaysOnDevice(id: "homepod", name: "Kitchen HomePod", shortName: "HomePod", kind: .homePod(.mini)),
        PlaysOnDevice(id: "blackhole", name: "BlackHole 2ch", shortName: "BlackHole", kind: .virtual(.loopback)),
        PlaysOnDevice(id: "multi", name: "Multi-Output Device", shortName: "Multi-Output", kind: .virtual(.aggregate)),
        PlaysOnDevice(id: "zoom", name: "ZoomAudioDevice", shortName: "Zoom", kind: .virtual(.meeting)),   // never offered
    ]
    static let studioDisplay = PlaysOnDevice(id: "display", name: "Studio Display", shortName: "Display", kind: .studioDisplay)

    static let manyDevices: [PlaysOnDevice] = standardDevices + [
        PlaysOnDevice(id: "longpods", name: "Vijay’s AirPods Max — Living Room Upstairs", shortName: "AirPods Max", kind: .airPods(.max)),
        PlaysOnDevice(id: "lg", name: "LG UltraFine Display Audio", shortName: "LG", kind: .display),
        PlaysOnDevice(id: "scarlett", name: "Scarlett 2i2 USB", shortName: "Scarlett", kind: .usbInterface),
        PlaysOnDevice(id: "sonos", name: "Sonos Era 100 (Bedroom)", shortName: "Sonos", kind: .airPlay),
        PlaysOnDevice(id: "pill", name: "Beats Pill", shortName: "Pill", kind: .beats(.pill)),
        PlaysOnDevice(id: "tv", name: "Living Room TV", shortName: "TV", kind: .airPlay),
        PlaysOnDevice(id: "jack", name: "External Headphones", shortName: "Headphones", kind: .headphoneJack),
    ]

    var entries: [Entry] = []
    var devices: [PlaysOnDevice] = standardDevices
    var macOutput = "mbp"
    var openID: String?
    var allOpen = AppRowGalleryLaunch.flag("--gallery-all-open")
    var motion: MotionPreference = AppRowGalleryLaunch.flag("--gallery-reduce-motion") ? .reduced : .system
    var simulatedCursor: String? = nil
    private var jumpCounter = 0

    init() {
        var awayDevices = Self.standardDevices
        awayDevices[2].isConnected = false
        entries = [
            entry("music", "Live · Desk", "com.apple.Music", "Music", .live, "desk", tint: 0xFA2D48, playing: true),
            entry("safari", "Same as Mac · playing", "com.apple.Safari", "Safari", nil, nil, tint: 0x3A9BF7, playing: true),
            entry("books", "Quiet · HomePod", "com.apple.iBooksX", "Books", .ready, "homepod", tint: 0xFF9500, playing: false),
            entry("freeform", "Chosen device away", "com.apple.freeform", "Freeform", .attention(.deviceMissing(name: "AirPods Pro")),
                  "airpods", tint: 0x0A84FF, playing: true, devices: awayDevices),
            entry("podcasts", "Many devices · long names", "com.apple.podcasts", "Podcasts", .live, "longpods", tint: 0x9B4DE0,
                  playing: true, devices: Self.manyDevices),
        ]
        openID = allOpen || AppRowGalleryLaunch.flag("--gallery-closed") ? nil : "music"
    }

    private func entry(_ id: String, _ caption: String, _ bundleID: String, _ name: String, _ state: RouteState?, _ device: String?,
                       tint: UInt32, playing: Bool, devices: [PlaysOnDevice]? = nil) -> Entry {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        let icon = url.map { NSWorkspace.shared.icon(forFile: $0.path) }
        let list = devices ?? Self.standardDevices
        let playsOn: PlaysOn = device.map { d in .device(uid: d, name: list.first { $0.id == d }!.name) } ?? .sameAsMac
        let row = AppAudioRow(bundleID: bundleID, name: name, icon: icon, url: url, isPlaying: playing, playsOn: playsOn,
                              volume: 0.8, isPinned: false, routeState: state, membership: playing ? .playing : .kept)
        let color = Color(.sRGB, red: Double((tint >> 16) & 0xFF) / 255, green: Double((tint >> 8) & 0xFF) / 255,
                          blue: Double(tint & 0xFF) / 255)
        return Entry(id: id, caption: caption, row: row, accent: AppAccent(color: color), devices: devices)
    }

    /// `--gallery-page-1` / `--gallery-page-2`: the first three / the last two scenarios (short windows).
    var visibleEntries: [Entry] {
        if AppRowGalleryLaunch.flag("--gallery-page-1") { return Array(entries.prefix(3)) }
        if AppRowGalleryLaunch.flag("--gallery-page-2") { return Array(entries.dropFirst(3)) }
        return entries
    }

    func devices(for entry: Entry) -> [PlaysOnDevice] { entry.devices ?? devices }

    /// Every chip label this list can show: the list's column tracks are measured from these.
    var deviceLabels: [String] { visibleEntries.flatMap { devices(for: $0) }.map(\.shortName) }

    func isOpen(_ entry: Entry) -> Bool { allOpen || openID == entry.id }

    func destination(for entry: Entry) -> AppRowDestination {
        let list = devices(for: entry)
        switch entry.row.playsOn {
        case .sameAsMac:
            let mac = list.first { $0.id == macOutput } ?? Self.standardDevices[0]
            return mac.destination(isMacOutput: true)
        case .device(let uid, let name):
            let d = list.first { $0.id == uid } ?? PlaysOnDevice(id: uid, name: name, kind: .speaker, isConnected: false)
            return d.destination(isMacOutput: uid == macOutput)
        }
    }

    private func update(_ id: String, _ change: (inout Entry) -> Void) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[i])
    }

    // MARK: Intents

    /// Chip pressed: toggle this row's list; opening one folds any other (one list at a time).
    func toggle(_ id: String, reduceMotion: Bool) {
        withMotion(.settle, reduceMotion: reduceMotion) {
            if allOpen { allOpen = false; openID = id } else { openID = openID == id ? nil : id }
        }
    }

    /// The picker finished. A choice sets playsOn, the jump and closes the list in one transaction.
    func finish(_ id: String, _ result: PlaysOnPickerResult, reduceMotion: Bool) {
        withMotion(.settle, reduceMotion: reduceMotion) {
            if let choice = result.choice {
                jumpCounter += 1
                let n = jumpCounter
                update(id) { e in
                    let r = e.row
                    let state: RouteState? = r.routeState.map { s in
                        if case .attention(.deviceMissing) = s { return r.isPlaying ? .live : .ready }
                        return s
                    } ?? (choice == .sameAsMac ? nil : (r.isPlaying ? .live : .ready))
                    e.row = AppAudioRow(bundleID: r.bundleID, name: r.name, icon: r.icon, url: r.url, isPlaying: r.isPlaying,
                                        playsOn: choice, volume: r.volume, isPinned: r.isPinned,
                                        routeState: choice == .sameAsMac && r.volume >= 1 ? nil : state, membership: r.membership)
                    e.jump = AppRowJump(id: n, userCaused: true)
                }
            }
            if allOpen { allOpen = false }
            openID = nil
        }
        if result.returnsFocus { update(id) { $0.focusRequest += 1 } }
    }

    func toggleStudioDisplay() {
        if let i = devices.firstIndex(where: { $0.id == Self.studioDisplay.id }) { devices.remove(at: i) }
        else { devices.append(Self.studioDisplay) }
    }

    func toggleBlackHole() {
        if let i = devices.firstIndex(where: { $0.id == "blackhole" }) { devices.remove(at: i) }
        else { devices.insert(Self.standardDevices[4], at: 0) }
    }

    func toggleDeskAway() {
        guard let i = devices.firstIndex(where: { $0.id == "desk" }) else { return }
        devices[i].isConnected.toggle()
        let away = !devices[i].isConnected
        update("music") { e in
            let r = e.row
            e.row = AppAudioRow(bundleID: r.bundleID, name: r.name, icon: r.icon, url: r.url, isPlaying: r.isPlaying,
                                playsOn: r.playsOn, volume: r.volume, isPinned: r.isPinned,
                                routeState: r.playsOn == .device(uid: "desk", name: "Desk Speakers")
                                    ? (away ? .attention(.deviceMissing(name: "Desk Speakers")) : .live) : r.routeState,
                                membership: r.membership)
        }
    }

    func toggleMacOutput() { macOutput = macOutput == "mbp" ? "airpods" : "mbp" }

    /// Scripted events for screenshots (`--gallery-demo`). Silent: scripted changes are never gestures.
    func runDemo() {
        SoundPlayer.shared.isSuppressed = true
        Task {
            let steps: [(Double, () -> Void)] = [
                (2.0, { self.simulatedCursor = "airpods" }),
                (3.5, { self.toggleStudioDisplay() }),
                (5.0, { self.toggleBlackHole() }),
                (6.5, { self.simulatedCursor = nil; let w = NSApp.windows.first { $0.isVisible }; w?.makeFirstResponder(nil); self.finish("music", PlaysOnPickerResult(choice: .device(uid: "airpods", name: "AirPods Pro"), returnsFocus: false), reduceMotion: self.motion == .reduced); DispatchQueue.main.async { w?.makeFirstResponder(nil) } }),
                (8.5, { self.toggle("music", reduceMotion: self.motion == .reduced) }),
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

struct PlaysOnPickerGallery: View {
    @State private var model = PlaysOnPickerGalleryModel()

    var body: some View {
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
        .environment(\.motionPreference, model.motion)
        .resolvesMotionPreference()
        .glassVisibilityTracking()
        .environment(\.playsOnCues, .audition)
        .onAppear {
            if AppRowGalleryLaunch.flag("--gallery-cursor") { model.simulatedCursor = "desk" }
            if AppRowGalleryLaunch.flag("--gallery-demo") { model.runDemo() }
        }
    }

    private var reduceMotion: Bool { model.motion == .reduced }

    private var controls: some View {
        HStack(spacing: Spacing.xs) {
            Button("Open Music") { model.toggle("music", reduceMotion: reduceMotion) }
            Button(model.devices.contains { $0.id == "display" } ? "Unplug Studio Display" : "Plug in Studio Display") { model.toggleStudioDisplay() }
            Button(model.devices.contains { $0.id == "blackhole" } ? "Remove BlackHole" : "Add BlackHole") { model.toggleBlackHole() }
            Button("Desk away") { model.toggleDeskAway() }
            Button("Mac → \(model.macOutput == "mbp" ? "AirPods" : "MacBook")") { model.toggleMacOutput() }
            Spacer()
            Toggle("All open", isOn: $model.allOpen)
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
                    Text(entry.caption)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .padding(.leading, Spacing.s)
                        .padding(.top, 4)
                    rowWithPicker(entry)
                }
            }
        }
        .padding(Spacing.xs)
        .frame(width: ColumnTrack.panel)
        .background(.regularMaterial, in: Radius.shape(Radius.float))
        .overlay(Radius.shape(Radius.float).strokeBorder(AppRowPalette.rim, lineWidth: 0.5))
        .padding(Spacing.l)
        .background(AppRowGallery.wallpaper(scheme), in: Radius.shape(Radius.card))
        .appRowColumns(deviceLabels: model.deviceLabels)
        .environment(\.colorScheme, scheme)
        .environment(\.playsOnSimulatedCursor, model.simulatedCursor)
    }

    /// The panel's composition: the row, and its list directly under the sentence.
    private func rowWithPicker(_ entry: PlaysOnPickerGalleryModel.Entry) -> some View {
        let open = model.isOpen(entry)
        return VStack(alignment: .leading, spacing: 0) {
            AppRow(row: entry.row, destination: model.destination(for: entry),
                   level: { AppRowFakeLevels.level(for: entry.id, at: Date().timeIntervalSinceReferenceDate) * entry.row.volume },
                   accent: entry.accent, isPickerOpen: open, jump: entry.jump, chipFocusRequest: entry.focusRequest,
                   onChooseDevice: { model.toggle(entry.id, reduceMotion: reduceMotion) },
                   onVolumeChange: { _ in },
                   onAction: { _ in })
            if open {
                PlaysOnPicker(appName: entry.row.name, devices: model.devices(for: entry), macOutputID: model.macOutput,
                              current: entry.row.playsOn, appIsPlaying: entry.row.isPlaying,
                              rowIsLive: entry.row.routeState == .live) { result in
                    model.finish(entry.id, result, reduceMotion: reduceMotion)
                }
                .padding(.horizontal, Spacing.xs)
                .playsOnReveal(reduceMotion: reduceMotion)
            }
        }
        .playsOnTray(isOpen: open)
    }
}
