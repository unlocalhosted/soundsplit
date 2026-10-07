import AppKit
import SwiftUI

/// The real app list: one `AppRow` per `store.appAudio.rows`, the "Plays on" list unrolled under
/// the open row, and the "Everything else" footer. Shown by the menu-bar extra and by the
/// "routes" window (same view, same width). Composition copied from PlaysOnPickerGallery;
/// panel material, rhythm and footer follow prototype/popover (index.html).
struct SoundSplitPanel: View {
    let store: RouteStore
    let onboarding: OnboardingCoordinator

    @Environment(\.openWindow) private var openWindow
    @Environment(\.resolvedReduceMotion) private var reduceMotion
    @State private var openID: String?
    @State private var jumps: [String: AppRowJump] = [:]
    @State private var focusRequests: [String: Int] = [:]
    @State private var jumpCounter = 0
    @State private var subscription: LevelFeed.Subscription?
    @State private var listHeight: CGFloat = 0

    /// The list scrolls past this; the footer never does.
    private static let maxListHeight: CGFloat = 520
    /// Opens the footer's own list (the Mac's output) instead of a row's.
    static let macListID = "__mac"

    var body: some View {
        let devices = offeredDevices
        let rows = store.appAudio.rows.map(\.forPanel)
        VStack(spacing: 0) {
            // App controls: one quiet ⋯ in the top-right, centred over the volume column.
            HStack {
                Spacer()
                PanelMenuButton()
                    .frame(width: HitTarget.minimum.width, height: HitTarget.minimum.height + 2)
            }
            .padding(.trailing, Spacing.xs + (ColumnTrack.volume - HitTarget.minimum.width) / 2)
            .padding(.bottom, -Spacing.xxs)
            if rows.isEmpty {
                PanelEmptyState(mac: macDevice(devices))
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { row in
                            rowWithPicker(row, rows: rows, devices: devices)
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                }
                .scrollIndicators(listHeight > Self.maxListHeight ? .automatic : .hidden)
                .frame(height: min(max(listHeight, 1), Self.maxListHeight))
            }
            if let notice = store.notice {
                PanelNotice(text: notice) {
                    withMotion(.settle, reduceMotion: reduceMotion) { store.notice = nil }
                }
                .padding(.top, Spacing.xxs)
                .transition(.opacity)
            }
            PanelFooter(store: store, mac: macDevice(devices), devices: devices,
                        isOpen: openID == Self.macListID,
                        onToggle: { toggle(Self.macListID) },
                        onChoose: chooseMacOutput)
                .padding(.top, Spacing.xxs)
        }
        .padding(Spacing.xs)
        .frame(width: ColumnTrack.panel)
        .appRowColumns(deviceLabels: devices.map(\.shortName), appNames: rows.map(\.name))
        .glassVisibilityTracking()
        .onAppear(perform: appeared)
        .onDisappear(perform: disappeared)
        .onChange(of: reduceMotion) { _, reduce in
            if let subscription { store.appAudio.setLevelsReduceMotion(reduce, for: subscription) }
        }
    }

    // MARK: Rows

    private func rowWithPicker(_ row: AppAudioRow, rows: [AppAudioRow], devices: [PlaysOnDevice]) -> some View {
        let open = openID == row.id
        let id = row.id
        let appAudio = store.appAudio
        return VStack(alignment: .leading, spacing: 0) {
            AppRow(row: row, destination: destination(for: row, devices: devices),
                   level: { appAudio.level(for: id) },
                   accent: row.accent, isPickerOpen: open, jump: jumps[id],
                   followIndex: rows.filter { $0.playsOn == .sameAsMac }.firstIndex { $0.id == id } ?? 0,
                   chipFocusRequest: focusRequests[id] ?? 0,
                   onChooseDevice: { toggle(id) },
                   onVolumeChange: { appAudio.setVolume($0, for: id) },
                   onAction: { perform($0, on: id) })
            if open {
                PlaysOnPicker(appName: row.name, devices: devices, macOutputID: store.macOutputUID ?? "",
                              current: row.playsOn, appIsPlaying: row.isPlaying,
                              rowIsLive: row.routeState == .live) { result in
                    finish(row, result)
                }
                .padding(.horizontal, Spacing.xs)
                .playsOnReveal(reduceMotion: reduceMotion)
            }
        }
        .playsOnTray(isOpen: open)
        .contextMenu {
            Button("Restore Default") { restoreDefault(row) }
                .disabled(!row.isCustomised && row.routeState == nil)
        }
    }

    /// Back to Same as Mac at 100 %; animates like a user pick (chip lands on the Mac).
    private func restoreDefault(_ row: AppAudioRow) {
        withMotion(.settle, reduceMotion: reduceMotion) {
            let moves = row.playsOn != .sameAsMac
            store.appAudio.reset(row.id)
            if moves {
                jumpCounter += 1
                jumps[row.id] = AppRowJump(id: jumpCounter, userCaused: true)
            }
            openID = nil
        }
    }

    private var offeredDevices: [PlaysOnDevice] {
        store.devices.map { d in
            PlaysOnDevice(id: d.uid, name: d.name, shortName: Self.shortName(d.name), kind: d.identity.kind)
        }
    }

    private func macDevice(_ devices: [PlaysOnDevice]) -> PlaysOnDevice {
        devices.first { $0.id == store.macOutputUID }
            ?? PlaysOnDevice(id: store.macOutputUID ?? "", name: store.defaultOutputName,
                             shortName: Self.shortName(store.defaultOutputName),
                             kind: .macSpeakers(DeviceIdentity.thisMacForm))
    }

    private func destination(for row: AppAudioRow, devices: [PlaysOnDevice]) -> AppRowDestination {
        let macID = store.macOutputUID
        switch row.playsOn {
        case .sameAsMac:
            return macDevice(devices).destination(isMacOutput: true)
        case .device(let uid, let name):
            let d = devices.first { $0.id == uid }
                ?? PlaysOnDevice(id: uid, name: name, shortName: Self.shortName(name), kind: .speaker, isConnected: false)
            return d.destination(isMacOutput: uid == macID)
        }
    }

    /// What fits in a chip: short names stay whole; long ones keep their product word.
    static func shortName(_ name: String) -> String {
        for product in ["AirPods Max", "AirPods Pro", "AirPods", "HomePod", "MacBook", "Studio Display", "Beats"]
            where name.localizedCaseInsensitiveContains(product) { return product }
        if name.count <= 12 { return name }
        return name.split(separator: " ").first.map(String.init) ?? name
    }

    // MARK: Intents

    /// Chip pressed: toggle this list; opening one folds any other (the footer's included).
    private func toggle(_ id: String) {
        withMotion(.settle, reduceMotion: reduceMotion) { openID = openID == id ? nil : id }
    }

    /// A choice sets playsOn, the jump and closes the list in one transaction.
    private func finish(_ row: AppAudioRow, _ result: PlaysOnPickerResult) {
        withMotion(.settle, reduceMotion: reduceMotion) {
            if let choice = result.choice, choice != row.playsOn, store.appAudio.setPlaysOn(choice, for: row.id) {
                jumpCounter += 1
                jumps[row.id] = AppRowJump(id: jumpCounter, userCaused: true)
            }
            openID = nil
        }
        if result.returnsFocus { focusRequests[row.id, default: 0] += 1 }
    }

    /// The footer's list: the Mac itself moves; Same-as-Mac rows follow (their chips glint).
    private func chooseMacOutput(_ uid: String) {
        withMotion(.settle, reduceMotion: reduceMotion) {
            if uid != store.macOutputUID { store.setMacOutput(uid: uid) }
            openID = nil
        }
    }

    private func perform(_ action: AppRowAction, on id: String) {
        switch action {
        case .resume: store.resume(appBundleID: id)
        case .retry: store.retry(appBundleID: id)
        case .openSettings: SystemOnboardingActions().openPrivacySettings()
        }
    }

    private func replayOnboarding() {
        onboarding.replay()
        openWindow(id: OnboardingWindow.id)
        NSApplication.shared.activate()
    }

    // MARK: Visibility

    private func appeared() {
        PanelMenu.shared.configure(store: store, replayOnboarding: replayOnboarding)
        PanelVisibility.count += 1
        store.appAudio.holdsOrder = true
        if subscription == nil { subscription = store.appAudio.subscribeToLevels(reduceMotion: reduceMotion) }
    }

    private func disappeared() {
        PanelVisibility.count = max(0, PanelVisibility.count - 1)
        if PanelVisibility.count == 0 { store.appAudio.holdsOrder = false }
        if let subscription { store.appAudio.unsubscribeFromLevels(subscription) }
        subscription = nil
        openID = nil
    }
}

/// The window and the menu-bar panel can both be on screen; order holds while either is.
@MainActor private enum PanelVisibility {
    static var count = 0
}

private extension AppAudioRow {
    /// The row as the panel shows it: the short product name ("Chrome", not "Google Chrome") and
    /// the cached/live/placeholder icon when the list didn't carry one.
    @MainActor var forPanel: AppAudioRow {
        AppAudioRow(bundleID: bundleID, name: PanelNames.short(name, bundleID: bundleID), icon: icon ?? sourceIcon, url: url,
                    isPlaying: isPlaying, playsOn: playsOn, volume: volume, isPinned: isPinned,
                    routeState: routeState, membership: membership)
    }
}

/// App names as people say them. The catalog's product name, minus the maker's name.
enum PanelNames {
    private static let makers = ["Google ", "Microsoft ", "Mozilla ", "Adobe ", "Apple ", "Brave "]

    static func short(_ name: String, bundleID: String) -> String {
        let base = SoundSourceCatalog.source(forBundleID: bundleID)?.name ?? name
        for maker in makers where base.hasPrefix(maker) && base.count > maker.count {
            return String(base.dropFirst(maker.count))
        }
        return base
    }
}

// MARK: - Material

/// The prototype's panel frost: blurred, saturated wallpaper under a thin veil
/// (`rgba(var(--veil), .35)`, blur 30, saturate 1.6), a 0.5 pt rim and a top highlight.
struct PanelFrost: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            PanelBlur()
            Rectangle().fill(AppRowPalette.veil.opacity(scheme == .dark ? 0.30 : 0.35))
        }
    }
}

private struct PanelBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> PanelEffectView {
        let view = PanelEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: PanelEffectView, context: Context) {}
}

/// The menu-bar extra's own window: drop its opaque background so the panel's frost and rounded
/// rim are what's seen, and start without a focus ring (also when the window becomes key again;
/// Tab still moves into the list).
struct PanelWindowConfigurator: NSViewRepresentable {
    /// True for the menu-bar window, whose system background is replaced by `PanelFrost`.
    var replacesBackground: Bool

    func makeNSView(context: Context) -> ConfiguratorView {
        let view = ConfiguratorView()
        view.replacesBackground = replacesBackground
        return view
    }

    func updateNSView(_ view: ConfiguratorView, context: Context) {}

    final class ConfiguratorView: NSView {
        var replacesBackground = false
        private var token: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let token { NotificationCenter.default.removeObserver(token) }
            token = nil
            guard let window else { return }
            if replacesBackground {
                window.isOpaque = false
                window.backgroundColor = .clear
                DispatchQueue.main.async { [weak self] in self?.hideSystemBackdrops() }
            }
            clearFocus(window)
            token = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window,
                                                           queue: .main) { [weak window] _ in
                MainActor.assumeIsolated { if let window { ConfiguratorView.clearFocusSoon(window) } }
            }
        }

        private func clearFocus(_ window: NSWindow) { Self.clearFocusSoon(window) }

        /// AppKit picks an initial first responder (a chip or volume number) after the window becomes key.
        static func clearFocusSoon(_ window: NSWindow) {
            Task { @MainActor in
                for _ in 0..<3 {
                    window.makeFirstResponder(nil)
                    try? await Task.sleep(for: .milliseconds(60))
                }
            }
        }

        /// Hides the window's own visual-effect backdrops (siblings behind the hosting view), so
        /// `PanelFrost` is the one material. An effect view that contains the panel is left alone.
        private func hideSystemBackdrops() {
            guard let root = window?.contentView?.superview ?? window?.contentView else { return }
            func walk(_ view: NSView) {
                for sub in view.subviews {
                    if let effect = sub as? NSVisualEffectView, !(effect is PanelEffectView), !isDescendant(of: effect) {
                        effect.isHidden = true
                    }
                    walk(sub)
                }
            }
            walk(root)
        }
    }
}

final class PanelEffectView: NSVisualEffectView {}

// MARK: - Empty state

/// Nothing is playing and nothing is customised: the Mac's device and one calm line.
private struct PanelEmptyState: View {
    let mac: PlaysOnDevice

    var body: some View {
        VStack(spacing: Spacing.s) {
            HStack(spacing: 6) {
                Capsule().fill(Color.primary.opacity(0.26)).frame(width: 46, height: 1.5)
                    .mask(HStack(spacing: 2.5) { ForEach(0..<10, id: \.self) { _ in Circle().frame(width: 1.5) } })
                GlassIconView(mac.icon, size: 56, label: mac.name)
            }
            Text("Play something.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.l)
    }
}

// MARK: - Notice

/// The store's one app-level notice (saved routes recovered, a save that failed, a login-item
/// problem): a quiet line above the footer, never a modal. It stays until dismissed or until the
/// store clears it (a later save succeeds). Rows keep their own route errors; this is only for
/// things no row owns.
private struct PanelNotice: View {
    let text: String
    let onDismiss: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Image(systemName: "info.circle")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(hovering ? .primary : .tertiary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help("Dismiss")
            .accessibilityLabel("Dismiss notice")
        }
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, Spacing.xs)
        .background(Color.primary.opacity(0.05), in: Radius.shape(Radius.row))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Footer

/// "Everything else": four frosted squircles (every other app), a flow line, the Mac's current
/// output as a glass chip (opens the Mac's own list). App controls live in the ⋯ at the top.
private struct PanelFooter: View {
    @Bindable var store: RouteStore
    let mac: PlaysOnDevice
    let devices: [PlaysOnDevice]
    let isOpen: Bool
    let onToggle: () -> Void
    let onChoose: (String) -> Void

    @Environment(\.resolvedReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing.xs) {
                EveryOtherAppMark()
                    .frame(width: AppRowMetrics.appIcon)
                Text("Everything else")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                Capsule()
                    .fill(Color.primary.opacity(0.26))
                    .frame(minWidth: 12, maxWidth: .infinity)
                    .frame(height: 1.5)
                MacChip(mac: mac, isOpen: isOpen, action: onToggle)
                    .fixedSize()
                    .layoutPriority(1)
                // The chip ends where the rows' chips end; the volume column stays clear.
                Color.clear.frame(width: ColumnTrack.volumeGap + ColumnTrack.volume - Spacing.xs, height: 1)
            }
            .frame(minHeight: 40)
            .padding(.horizontal, Spacing.xs)
            if isOpen {
                MacOutputList(devices: devices, current: mac.id, onChoose: onChoose)
                    .padding(.horizontal, Spacing.xs)
                    .playsOnReveal(reduceMotion: reduceMotion)
            }
        }
        .playsOnTray(isOpen: isOpen)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Everything else plays on \(mac.name)")
    }
}

/// The footer's chip: a glass capsule (the Mac's device is a placed choice), glyph + short name + chevron.
private struct MacChip: View {
    let mac: PlaysOnDevice
    let isOpen: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: AppRowMetrics.chipSpacing) {
                GlassIconView(mac.icon, size: AppRowMetrics.deviceIcon)
                Text(mac.shortName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: AppRowMetrics.chevronSize, weight: .semibold))
                    .opacity(0.45)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .padding(.leading, 5)
            .padding(.trailing, AppRowMetrics.chipTrailing)
            .frame(height: AppRowMetrics.chipHeight)
            .background {
                ZStack {
                    Capsule(style: .continuous).fill(.ultraThinMaterial)
                    Capsule(style: .continuous).fill(isOpen ? AppRowPalette.press : hovering ? AppRowPalette.hover : .clear)
                }
            }
            .overlay(Capsule(style: .continuous).strokeBorder(AppRowPalette.rim, lineWidth: 0.5))
            .overlay(alignment: .top) {
                Capsule(style: .continuous).fill(AppRowPalette.rimLow).frame(height: 1).padding(.horizontal, 10)
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Everything else plays on \(mac.name)")
        .accessibilityHint("Choose where the Mac plays")
    }
}

/// The Mac's own output list: Control Center's checkmark list, no "Same as Mac" (this *is* the Mac).
private struct MacOutputList: View {
    let devices: [PlaysOnDevice]
    let current: String
    let onChoose: (String) -> Void

    var body: some View {
        let order: (PlaysOnDevice, PlaysOnDevice) -> Bool = { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let offered = devices.filter { $0.isConnected && $0.kind.prominence != .hidden }
        let primary = offered.filter { $0.kind.prominence == .primary }.sorted(by: order)
        let secondary = offered.filter { $0.kind.prominence != .primary }.sorted(by: order)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(primary) { MacOutputItem(device: $0, isChecked: $0.id == current) { onChoose($0) } }
            if !primary.isEmpty && !secondary.isEmpty { Color.clear.frame(height: 4) }
            ForEach(secondary) { MacOutputItem(device: $0, isChecked: $0.id == current) { onChoose($0) } }
        }
        .padding(.top, 2)
        .padding(.bottom, Spacing.xs)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Everything else plays on")
    }
}

private struct MacOutputItem: View {
    let device: PlaysOnDevice
    let isChecked: Bool
    let onPick: (String) -> Void
    @State private var hovering = false

    var body: some View {
        Button { onPick(device.id) } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .opacity(isChecked ? 1 : 0)
                    .frame(width: 14)
                GlassIconView(device.icon, size: AppRowMetrics.deviceIcon)
                Text(device.name)
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Spacing.xs)
            .frame(height: 32)
            .background(Radius.shape(Radius.control).fill(hovering ? AppRowPalette.hover : .clear))
            .contentShape(Radius.shape(Radius.control))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(device.name), \(device.kindWord)")
        .accessibilityAddTraits(isChecked ? [.isSelected] : [])
    }
}

/// Four small frosted squircles: "all the other apps", never the SoundSplit mark (22 pt, as drawn
/// in the prototype: 9 pt cells, 2.6 radius, label-3 fill, rim stroke).
private struct EveryOtherAppMark: View {
    var body: some View {
        Grid(horizontalSpacing: 2, verticalSpacing: 2) {
            ForEach(0..<2, id: \.self) { _ in
                GridRow {
                    ForEach(0..<2, id: \.self) { _ in
                        Radius.shape(2.6)
                            .fill(Color.primary.opacity(0.26))
                            .overlay(Radius.shape(2.6).strokeBorder(AppRowPalette.rim, lineWidth: 0.5))
                            .frame(width: 9, height: 9)
                    }
                }
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }
}

// MARK: - Menu-bar glyph

/// The menu-bar item is always the SoundSplit mark (a wave forking into two paths); state only
/// varies it subtly, so the brand never changes shape.
enum MenuBarMark: String, CaseIterable {
    /// No customised app: the mark, wave quiet.
    case none
    /// Something customised, nothing sounding: same picture as none (the panel says the rest).
    case ready
    /// A customised app is sounding: the wave is lit.
    case live
    /// Everything paused: the whole mark dims.
    case paused
    /// Waiting / blocked / failed: a small dot badge on the upper path's end.
    case attention

    var label: String {
        switch self {
        case .none, .ready: "SoundSplit"
        case .live: "SoundSplit, sound is playing"
        case .paused: "SoundSplit, paused"
        case .attention: "SoundSplit, needs attention"
        }
    }

    /// The menu-bar image for this state, drawn once. The label is re-evaluated on every rows/routes
    /// change (each volume write while scrubbing); handing the status item the same `NSImage` lets it
    /// skip the redraw. The image is vector, so it still renders at any screen's scale.
    @MainActor var cachedImage: NSImage {
        if let kept = Self.images[self] { return kept }
        let made = image()
        Self.images[self] = made
        return made
    }

    @MainActor private static var images: [MenuBarMark: NSImage] = [:]

    func image(pointSize: CGFloat = 18) -> NSImage {
        let parts: [String: CGFloat] = switch self {
        case .live: [:]
        case .none, .ready, .attention: ["wave": 0.55]
        case .paused: ["wave": 0.35, "path-upper": 0.35, "path-lower": 0.35]
        }
        let base = Icon.menubarNone.templateImage(pointSize: pointSize, partOpacity: parts)
        guard self == .attention else {
            base.accessibilityDescription = label
            return base
        }
        let image = NSImage(size: base.size, flipped: true) { rect in
            base.draw(in: rect)
            guard let context = NSGraphicsContext.current?.cgContext else { return true }
            let unit = rect.width / 24
            let centre = CGPoint(x: 20 * unit, y: 5.5 * unit)
            // Knock a ring out of the upper path so the dot reads at 18 pt, then draw the dot.
            context.setBlendMode(.clear)
            context.fillEllipse(in: CGRect(x: centre.x - 4.2 * unit, y: centre.y - 4.2 * unit, width: 8.4 * unit, height: 8.4 * unit))
            context.setBlendMode(.normal)
            context.setFillColor(NSColor.black.cgColor)
            context.fillEllipse(in: CGRect(x: centre.x - 2.8 * unit, y: centre.y - 2.8 * unit, width: 5.6 * unit, height: 5.6 * unit))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = label
        return image
    }
}

extension RouteStore {
    /// The menu-bar mark's state: attention beats live beats paused/ready.
    var menuBarMark: MenuBarMark {
        let states = appAudio.rows.compactMap(\.routeState)
        if states.contains(where: { s in
            switch s {
            case .attention, .error, .permissionPending: true
            default: false
            }
        }) { return .attention }
        if states.contains(.live) { return .live }
        if routes.isEmpty { return .none }
        return allPaused ? .paused : .ready
    }
}
