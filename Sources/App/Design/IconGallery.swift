import SwiftUI

/// Debug-only icon gallery, opened with the `--icon-gallery` launch argument. Shows every icon at
/// 16/24/48/96 in light and dark, the menu-bar templates, and one button per real event.
/// The gallery as its own app: no RouteStore, no audio engine, no onboarding, no menu-bar item.
struct IconGalleryApp: App {
    var body: some Scene {
        Window("Icon Gallery", id: IconGallery.windowID) { IconGalleryView() }
            .restorationBehavior(.disabled)
    }
}

enum IconGallery {
    static let windowID = "icon-gallery"
    /// Cues are muted in the gallery unless `--icon-gallery-cues` is passed (to audition one cue, once).
    static var playsCues: Bool { ProcessInfo.processInfo.arguments.contains("--icon-gallery-cues") }
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("--icon-gallery") }
    /// `--icon-gallery-budget`: only the 20-icon row, to measure the icons' own cost.
    static var budgetOnly: Bool { ProcessInfo.processInfo.arguments.contains("--icon-gallery-budget") }
}

/// Identity accents for the gallery (the app resolves these from DeviceTransport / AppAccent).
private func galleryAccent(_ icon: Icon) -> Color {
    func hex(_ v: UInt32) -> Color { Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255) }
    switch icon {
    case .deviceHeadphones: return hex(0x5B5FEF)
    case .deviceDesk: return hex(0x14A08F)
    case .deviceDisplay: return hex(0x7C3AED)
    case .deviceWireless: return hex(0x2563EB)
    case .deviceBuiltin, .deviceSpeaker, .deviceCombined: return hex(0x64748B)
    case .statusLive, .flow, .statusReady: return hex(0x1FAE55)
    case .statusError: return hex(0xE5484D)
    case .statusAttention: return hex(0xE08A00)
    default: return hex(0x5B5FEF)
    }
}

struct IconGalleryView: View {
    @State private var motions: [Icon: GlassMotion] = Dictionary(uniqueKeysWithValues: Icon.allCases.filter { $0.glass != nil }.map { ($0, GlassMotion(icon: $0)) })
    @State private var stress: [GlassMotion] = (0..<20).map { _ in GlassMotion(icon: .statusLive) }
    @State private var levelTask: Task<Void, Never>?
    @State private var liveTargets: Set<Icon> = []
    @State private var stressing = false
    @State private var gain: Double = 0.62
    @State private var reduceMotion = false

    private let glassIcons = Icon.allCases.filter { $0.glass != nil }
    private let sizes: [CGFloat] = [16, 24, 48, 96]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if !IconGallery.budgetOnly {
                        header
                        HStack(alignment: .top, spacing: 12) {
                            ladder.environment(\.colorScheme, .light).padding(16).background(Color(white: 0.98), in: .rect(cornerRadius: 18))
                            ladder.environment(\.colorScheme, .dark).padding(16).background(Color(white: 0.12), in: .rect(cornerRadius: 18))
                        }
                        templates.id("templates")
                        events.id("events")
                    }
                    stressPanel.id("stress")
                }
                .padding(24)
            }
            .task { await automation(proxy) }
        }
        .frame(minWidth: 1100, minHeight: 800)
        .glassVisibilityTracking()
        .onDisappear { levelTask?.cancel() }
    }

    /// Verification hooks: `--icon-gallery-section=<templates|events|stress>` scrolls there,
    /// `--icon-gallery-autoplay` fires every event once, `--icon-gallery-stress` animates the 20-icon budget row.
    private func automation(_ proxy: ScrollViewProxy) async {
        let args = ProcessInfo.processInfo.arguments
        if let section = args.first(where: { $0.hasPrefix("--icon-gallery-section=") })?.split(separator: "=").last {
            try? await Task.sleep(for: .milliseconds(300))
            proxy.scrollTo(String(section), anchor: .top)
        }
        if args.contains("--icon-gallery-stress") { stressing = true; startLevel(nil) }
        guard args.contains("--icon-gallery-autoplay") else { return }
        let delay = args.first(where: { $0.hasPrefix("--icon-gallery-autoplay-delay=") }).flatMap { Double($0.split(separator: "=").last ?? "") } ?? 1.5
        try? await Task.sleep(for: .seconds(delay))
        let rm = reduceMotion
        for icon in [Icon.statusLive, .flow] { startLevel(icon) }
        motions[.lock]?.send(.grantAccess, reduceMotion: rm)
        motions[.statusPaused]?.send(.paused, reduceMotion: rm)
        motions[.statusError]?.send(.error, reduceMotion: rm)
        motions[.statusAttention]?.send(.deviceMissing, reduceMotion: rm)
        motions[.sameAsMac]?.send(.followMac, reduceMotion: rm)
        for icon in glassIcons where icon.rawValue.hasPrefix("device-") {
            motions[icon]?.send(icon == .deviceDesk ? .appeared : .soundLanded(from: icon == .deviceSpeaker ? .trailing : .leading), reduceMotion: rm)
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Glass icons").font(.title.weight(.semibold))
                Text("Frosted glass · one light, top-left · Metal effects \(ProcessInfo.processInfo.isLowPowerModeEnabled ? "off (Low Power Mode)" : "on")")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Reduce Motion", isOn: $reduceMotion).toggleStyle(.switch)
        }
    }

    private var ladder: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 10) {
            ForEach(glassIcons, id: \.self) { icon in
                GridRow {
                    Text(icon.rawValue).font(.caption.monospaced()).foregroundStyle(.secondary).frame(width: 120, alignment: .leading)
                    ForEach(sizes, id: \.self) { s in
                        GlassIconView(icon, size: s, tint: galleryAccent(icon))
                    }
                }
            }
        }
    }

    private var templates: some View {
        HStack(spacing: 20) {
            Text("Menu bar templates, 18 pt").font(.headline)
            ForEach([Icon.menubarNone, .menubarReady, .menubarLive, .menubarIdle, .menubarAttention], id: \.self) { icon in
                HStack(spacing: 6) {
                    Image(nsImage: icon.templateImage(pointSize: 18)).renderingMode(.template)
                    Text(icon.rawValue).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 10))
    }

    private struct EventButton { let title: String; let action: () -> Void }

    private func eventButtons(for icon: Icon) -> [EventButton] {
        let m = motions[icon]!
        let send: (IconEvent) -> Void = { m.send($0, reduceMotion: reduceMotion, playsCue: IconGallery.playsCues && $0.cue != nil) }
        switch icon {
        case .lock:
            return [.init(title: "Waiting for your answer") { send(.awaitingAnswer) },
                    .init(title: "macOS grants access") { send(.grantAccess) },
                    .init(title: "macOS says no") { send(.denied) },
                    .init(title: "Reset") { m.reset() }]
        case .statusLive, .flow, .statusReady:
            return [.init(title: "Spotify starts playing") { startLevel(icon) },
                    .init(title: "Gets louder") { gain = 0.95; startLevel(icon) },
                    .init(title: "Stops") { stopLevel(icon) }]
        case .statusPaused:
            return [.init(title: "You pause Spotify") { send(.paused) }, .init(title: "You resume") { send(.resumed) }]
        case .statusError:
            return [.init(title: "Something needs you") { send(.error) }]
        case .statusAttention:
            return [.init(title: "AirPods go missing") { send(.deviceMissing) }, .init(title: "They come back") { send(.deviceReturned) }]
        case .sameAsMac:
            return [.init(title: "You pick Same as Mac") { send(.followMac) }]
        case .appMark, .lockOpen:
            return []
        default:
            return [.init(title: "Sound lands") { send(.soundLanded(from: .leading)) },
                    .init(title: "From the right") { send(.soundLanded(from: .trailing)) },
                    .init(title: "Connects") { send(.appeared) },
                    .init(title: "Reset") { m.reset() }]
        }
    }

    private var events: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Events").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12)], spacing: 12) {
                ForEach(glassIcons.filter { !eventButtons(for: $0).isEmpty }, id: \.self) { icon in
                    VStack(spacing: 10) {
                        GlassIconView(icon, size: 96, tint: galleryAccent(icon), motion: motions[icon])
                            .frame(height: 120)
                        Text(icon.title).font(.caption).foregroundStyle(.secondary)
                        FlowButtons(buttons: eventButtons(for: icon).map { ($0.title, $0.action) })
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 14))
                }
            }
        }
    }

    private var stressPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Budget check: 20 live icons").font(.headline)
                Spacer()
                Button(stressing ? "Stop all" : "Animate all 20") {
                    stressing.toggle()
                    if stressing { startLevel(nil) } else { stopLevel(nil) }
                }
            }
            HStack(spacing: 8) {
                ForEach(stress.indices, id: \.self) { i in
                    GlassIconView(.statusLive, size: 40, tint: galleryAccent(.statusLive), motion: stress[i])
                }
            }
        }
    }

    // MARK: Simulated level (MeterTiming-rate stream, like PlaybackActivityMonitor)

    private func startLevel(_ icon: Icon?) {
        if let icon { liveTargets.insert(icon) }
        guard levelTask == nil else { return }
        levelTask = Task { @MainActor in
            var t = 0.0, beat = -1, accent = 1.0
            while !Task.isCancelled {
                t += 1.0 / 30
                let b = Int(t / 0.48)
                if b != beat { beat = b; accent = 0.65 + 0.35 * abs(sin(Double(b) * 12.9898) * 43758.5453).truncatingRemainder(dividingBy: 1) }
                let kick = exp(-t.truncatingRemainder(dividingBy: 0.48) / 0.09) * accent
                let level = Float(min(1, gain * (0.42 + 0.52 * kick + 0.05 * Double.random(in: 0...1))))
                for target in liveTargets { motions[target]?.send(.level(level), reduceMotion: reduceMotion) }
                if stressing { for (i, m) in stress.enumerated() { m.send(.level(level * Float(0.7 + 0.3 * Double(i % 4) / 3)), reduceMotion: reduceMotion) } }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    private func stopLevel(_ icon: Icon?) {
        if let icon { liveTargets.remove(icon); motions[icon]?.send(.level(0), reduceMotion: reduceMotion) }
        else { stress.forEach { $0.send(.level(0), reduceMotion: reduceMotion) } }
        gain = 0.62
        if liveTargets.isEmpty && !stressing { levelTask?.cancel(); levelTask = nil }
    }
}

private struct FlowButtons: View {
    let buttons: [(String, () -> Void)]
    var body: some View {
        VStack(spacing: 6) {
            ForEach(Array(stride(from: 0, to: buttons.count, by: 2)), id: \.self) { i in
                HStack(spacing: 6) {
                    ForEach(i..<min(i + 2, buttons.count), id: \.self) { j in
                        Button(buttons[j].0, action: buttons[j].1).controlSize(.small)
                    }
                }
            }
        }
    }
}
