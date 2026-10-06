import AppKit
import SwiftUI

/// The real app list: one `AppRow` per `store.appAudio.rows`, the "Plays on" list unrolled under
/// the open row, and the "Everything else" footer. Shown by the menu-bar extra and by the
/// "routes" window (same view, same width). Composition copied from PlaysOnPickerGallery.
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

    var body: some View {
        let devices = offeredDevices
        let rows = store.appAudio.rows
        VStack(spacing: 0) {
            if rows.isEmpty {
                PanelEmptyState()
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(rows) { row in
                            rowWithPicker(row, rows: rows, devices: devices)
                        }
                    }
                    .padding(Spacing.xs)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                }
                .scrollIndicators(listHeight > Self.maxListHeight ? .automatic : .hidden)
                .frame(height: min(max(listHeight, 1), Self.maxListHeight))
            }
            Divider().padding(.horizontal, Spacing.s)
            PanelFooter(store: store, macDevice: macDevice(devices), onReplayOnboarding: replayOnboarding)
        }
        .frame(width: ColumnTrack.panel)
        .appRowColumns(deviceLabels: devices.map(\.shortName))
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
            AppRow(row: row.withResolvedIcon, destination: destination(for: row, devices: devices),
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
    }

    private var offeredDevices: [PlaysOnDevice] {
        store.devices.map { d in
            PlaysOnDevice(id: d.uid, name: d.name, shortName: Self.shortName(d.name), kind: d.identity.kind)
        }
    }

    private func macDevice(_ devices: [PlaysOnDevice]) -> PlaysOnDevice {
        devices.first { $0.id == store.macOutputUID }
            ?? PlaysOnDevice(id: store.macOutputUID ?? "", name: store.defaultOutputName,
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

    /// Chip pressed: toggle this row's list; opening one folds any other.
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
        PanelVisibility.count += 1
        store.appAudio.holdsOrder = true
        if subscription == nil { subscription = store.appAudio.subscribeToLevels(reduceMotion: reduceMotion) }
        // The menu-bar window becomes key on open and AppKit focuses the first control (a volume
        // number), which draws a ring and an engaged row before the user did anything. Start unfocused;
        // Tab still moves into the list.
        Task { @MainActor in
            for _ in 0..<3 {
                NSApp.keyWindow?.makeFirstResponder(nil)
                try? await Task.sleep(for: .milliseconds(60))
            }
        }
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
    /// The row with the cached/live/placeholder icon when the list didn't carry one.
    @MainActor var withResolvedIcon: AppAudioRow {
        guard icon == nil else { return self }
        return AppAudioRow(bundleID: bundleID, name: name, icon: sourceIcon, url: url, isPlaying: isPlaying, playsOn: playsOn,
                           volume: volume, isPinned: isPinned, routeState: routeState, membership: membership)
    }
}

// MARK: - Empty state

/// Nothing is playing and nothing is customised: one calm line, no instructions.
private struct PanelEmptyState: View {
    var body: some View {
        VStack(spacing: Spacing.s) {
            GlassIconView(.deviceSpeaker, size: 44, label: "No apps")
            Text("Play something.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.xl)
    }
}

// MARK: - Footer

/// "Everything else": four frosted squircles (every other app), the Mac's current output, and
/// one ⋯ menu (Open at login, Pause all / Resume all, Replay onboarding, Quit).
private struct PanelFooter: View {
    @Bindable var store: RouteStore
    let macDevice: PlaysOnDevice
    let onReplayOnboarding: () -> Void

    var body: some View {
        HStack(spacing: Spacing.xs) {
            EveryOtherAppMark()
            Text("Everything else")
                .font(.body)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: Spacing.xs)
            HStack(spacing: Spacing.xxs) {
                GlassIconView(macDevice.icon, size: 18)
                Text(macDevice.name)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Plays on \(macDevice.name)")
            menu
        }
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, Spacing.xs)
    }

    private var menu: some View {
        Menu {
            Toggle("Open at Login", isOn: Binding(get: { store.launchAtLogin }, set: { store.setLaunchAtLogin($0) }))
            if store.allPaused {
                Button("Resume All") { store.resumeAll() }.disabled(store.routes.isEmpty)
            } else {
                Button("Pause All") { store.pauseAll() }
            }
            Button("Replay Onboarding…", action: onReplayOnboarding)
            Divider()
            Button("Quit SoundSplit") {
                store.shutdown()
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(.secondary)
                .minimumHitTarget()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More")
    }
}

/// Four small frosted squircles: "all the other apps", never the SoundSplit mark.
private struct EveryOtherAppMark: View {
    var body: some View {
        let cell: CGFloat = 9
        Grid(horizontalSpacing: 2, verticalSpacing: 2) {
            ForEach(0..<2, id: \.self) { _ in
                GridRow {
                    ForEach(0..<2, id: \.self) { _ in
                        Radius.shape(2.5)
                            .fill(.thinMaterial)
                            .overlay(Radius.shape(2.5).fill(Color.primary.opacity(0.10)))
                            .overlay(Radius.shape(2.5).strokeBorder(AppRowPalette.rim, lineWidth: 0.5))
                            .frame(width: cell, height: cell)
                    }
                }
            }
        }
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
    }
}

// MARK: - Menu-bar glyph

extension RouteStore {
    /// The menu-bar template for the overall state: attention beats live beats ready/idle.
    var menuBarIcon: Icon {
        let states = appAudio.rows.compactMap(\.routeState)
        if states.contains(where: { s in
            switch s {
            case .attention, .error, .permissionPending: true
            default: false
            }
        }) { return .menubarAttention }
        if states.contains(.live) { return .menubarLive }
        if routes.isEmpty { return .menubarNone }
        return allPaused ? .menubarIdle : .menubarReady
    }
}
