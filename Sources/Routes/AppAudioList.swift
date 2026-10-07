import AppKit
import Observation

/// The model behind the main surface: one row per app, each with where it
/// "Plays on" and a volume. There is no "route" here; a route is how a customised
/// app is implemented, and `RouteStore` keeps owning persistence, reconnection,
/// sleep/wake and the engines.
///
/// **Membership** (SoundSource convention), canonical order top to bottom:
/// 1. `.playing` — apps making sound now, most recently started first.
/// 2. `.kept` — not playing, but with a saved setting (any saved route, including
///    ones from routes.json written by older versions) or pinned; by name.
/// 3. `.recent` — everything else that played, or that the user touched, within
///    `graceWindow`; most recent first. This keeps rows from vanishing between
///    tracks or right after a reset.
///
/// **Stable order.** While `holdsOrder` is false (nothing on screen) `rows` is
/// always in canonical order. Setting it to true (the UI does this when the list
/// appears) sorts once, then freezes positions: existing rows keep their relative
/// order even when they change section, new rows are inserted at the top, and rows
/// whose membership ends are removed in place. Setting it to false, then true again
/// (the list is re-shown) re-sorts.
///
/// **Defaults remove the route.** An app at Same as Mac and 100 % has no saved route
/// and no tap. `reset` and `setPlaysOn(.sameAsMac)` remove it at once; `setVolume`
/// reaching 100 % removes it after `settleDelay`, so dragging a slider through 100 %
/// doesn't tear down and rebuild the tap (a route at gain 1 sounds identical meanwhile).
@MainActor @Observable
final class AppAudioList {
    /// How long a row stays after its app stops playing or the user last touched it.
    static let graceWindow: TimeInterval = 60
    /// How long a row must stay at the default volume before its route is removed.
    static let settleDelay: Duration = .milliseconds(800)

    /// The rows to show, in display order (see the type's documentation).
    private(set) var rows: [AppAudioRow] = []

    /// True while the list is on screen; see "Stable order" above.
    var holdsOrder = false {
        didSet {
            guard holdsOrder != oldValue else { return }
            if holdsOrder { order = [] }
            refresh()
        }
    }

    /// The playing-now source. Shared so other features (onboarding) can reuse it.
    let activity: PlaybackActivityMonitor

    @ObservationIgnored private unowned let store: RouteStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let pinsKey = "appAudio.pinnedBundleIDs"
    @ObservationIgnored private var pinned: [String] = []
    /// Bundle IDs in the frozen display order while `holdsOrder` is true.
    @ObservationIgnored private var order: [String] = []
    /// Last moment each app was seen playing or touched by an intent.
    @ObservationIgnored private var lastSeen: [String: Date] = [:]
    @ObservationIgnored private var wasPlaying: Set<String> = []
    @ObservationIgnored private var identities: [String: Identity] = [:]
    @ObservationIgnored private var pendingRemovals: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var started = false

    init(store: RouteStore, activity: PlaybackActivityMonitor = PlaybackActivityMonitor(),
         defaults: UserDefaults = .standard) {
        self.store = store
        self.activity = activity
        self.defaults = defaults
        pinned = defaults.stringArray(forKey: pinsKey) ?? []
    }

    /// Starts playing-now detection and keeps `rows` current. Idempotent.
    func start() {
        guard !started else { return }
        started = true
        activity.start()
        track()
    }

    // MARK: - Intents

    /// Sets where an app plays. A device must be connected, or be the app's
    /// current (disconnected) choice. Returns false when nothing could be applied.
    @discardableResult
    func setPlaysOn(_ playsOn: PlaysOn, for bundleID: String) -> Bool {
        let volume = savedRoute(bundleID)?.volume ?? 1
        let outputName: String
        switch playsOn {
        case .sameAsMac:
            outputName = "System default"
        case .device(let uid, let name):
            if let device = store.devices.first(where: { $0.uid == uid }) {
                outputName = device.name
            } else if savedRoute(bundleID)?.outputUID == uid {
                outputName = name
            } else {
                return false
            }
        }
        touch(bundleID)
        cancelPendingRemoval(bundleID)
        if playsOn == .sameAsMac && volume >= 1 {
            store.removeRoute(appBundleID: bundleID)
        } else {
            store.setRoute(appBundleID: bundleID, appName: identity(bundleID).name,
                           outputUID: playsOn.outputUID, outputName: outputName, volume: volume)
        }
        refresh()
        return true
    }

    /// Sets an app's volume, 0…1 (clamped). Reaching 100 % at Same as Mac removes
    /// the route after `settleDelay` unless another change arrives first.
    func setVolume(_ volume: Float, for bundleID: String) {
        let volume = min(1, max(0, volume))
        touch(bundleID)
        cancelPendingRemoval(bundleID)
        let route = savedRoute(bundleID)
        let playsOn = route.map(PlaysOn.init(route:)) ?? .sameAsMac
        if playsOn == .sameAsMac && volume >= 1 {
            guard route != nil else { return refresh() }
            if let route, route.enabled, route.volume != 1 {
                // Sound at 100 % right away; the tap goes once the value settles.
                // (A paused route already plays normally, so it is just removed.)
                store.setRoute(appBundleID: bundleID, appName: route.appName, outputUID: route.outputUID,
                               outputName: route.outputName, volume: 1)
            }
            pendingRemovals[bundleID] = Task { [weak self] in
                try? await Task.sleep(for: Self.settleDelay)
                guard !Task.isCancelled, let self else { return }
                self.pendingRemovals[bundleID] = nil
                self.store.removeRoute(appBundleID: bundleID)
                self.refresh()
            }
        } else {
            let outputName = route?.outputName ?? "System default"
            store.setRoute(appBundleID: bundleID, appName: route?.appName ?? identity(bundleID).name,
                           outputUID: playsOn.outputUID, outputName: outputName, volume: volume)
        }
        refresh()
    }

    /// Back to Same as Mac at 100 %: removes the route at once. Pin is kept.
    func reset(_ bundleID: String) {
        touch(bundleID)
        cancelPendingRemoval(bundleID)
        store.removeRoute(appBundleID: bundleID)
        refresh()
    }

    /// Every app back to Same as Mac at 100 %: removes all routes. Pins are kept.
    func resetAll() {
        for bundleID in store.routes.map(\.appBundleID) { reset(bundleID) }
    }

    func pin(_ bundleID: String) {
        guard !pinned.contains(bundleID) else { return }
        pinned.append(bundleID)
        defaults.set(pinned, forKey: pinsKey)
        refresh()
    }

    func unpin(_ bundleID: String) {
        guard pinned.contains(bundleID) else { return }
        pinned.removeAll { $0 == bundleID }
        defaults.set(pinned, forKey: pinsKey)
        // Unpinning shouldn't make the row vanish under the pointer.
        touch(bundleID)
        refresh()
    }

    /// Live output level (0…1 peak, after volume) for the meter. Nil when the app has no
    /// running route: measuring needs the tap. Not observed; poll it (e.g. from a clock tick).
    /// While a `subscribeToLevels` subscription is held this is the ~30 Hz smoothed level
    /// (MeterTiming attack/release already applied); otherwise RouteStore's 2 s sample.
    func level(for bundleID: String) -> Float? {
        store.meterLevel(appBundleID: bundleID)
    }

    /// Makes `level(for:)` fast while held. Subscribe when meters become visible (popover
    /// appears), unsubscribe when they don't (popover closes). Reference counted; with no
    /// subscription nothing samples. `reduceMotion` is the resolved preference (4 Hz when true).
    func subscribeToLevels(reduceMotion: Bool) -> LevelFeed.Subscription {
        store.levelFeed.subscribe(reduceMotion: reduceMotion)
    }

    func setLevelsReduceMotion(_ reduceMotion: Bool, for subscription: LevelFeed.Subscription) {
        store.levelFeed.setReduceMotion(reduceMotion, for: subscription)
    }

    func unsubscribeFromLevels(_ subscription: LevelFeed.Subscription) {
        store.levelFeed.unsubscribe(subscription)
    }

    // MARK: - Derivation

    private struct Identity {
        let name: String
        let icon: NSImage?
        let url: URL?
    }

    /// Re-derives rows now, and again whenever anything it read changes.
    private func track() {
        withObservationTracking { refresh() } onChange: { [weak self] in
            Task { @MainActor in self?.track() }
        }
    }

    private func refresh() {
        let now = Date()
        let playing = activity.playingApps
        let routes = store.routes
        // Grace counts from the moment an app stops, which is this refresh for any
        // app that was playing at the previous one.
        let playingNow = Set(playing.map(\.bundleID))
        for bundleID in wasPlaying.subtracting(playingNow) { lastSeen[bundleID] = now }
        wasPlaying = playingNow
        for app in playing {
            lastSeen[app.bundleID] = now
            identities[app.bundleID] = Identity(name: app.name, icon: app.icon, url: app.bundleURL)
        }
        let playingIndex = Dictionary(playing.enumerated().map { ($1.bundleID, $0) }, uniquingKeysWith: { a, _ in a })
        let routeByApp = Dictionary(routes.map { ($0.appBundleID, $0) }, uniquingKeysWith: { a, _ in a })

        var members: [String: AppAudioRow.Membership] = [:]
        for bundleID in lastSeen.keys where now.timeIntervalSince(lastSeen[bundleID]!) < Self.graceWindow {
            members[bundleID] = .recent
        }
        for bundleID in Set(routeByApp.keys).union(pinned) { members[bundleID] = .kept }
        for bundleID in playingIndex.keys { members[bundleID] = .playing }
        lastSeen = lastSeen.filter { members[$0.key] != nil || now.timeIntervalSince($0.value) < Self.graceWindow }

        var built: [String: AppAudioRow] = [:]
        for (bundleID, membership) in members {
            let identity = identity(bundleID, fallbackName: routeByApp[bundleID]?.appName)
            let route = routeByApp[bundleID]
            built[bundleID] = AppAudioRow(
                bundleID: bundleID, name: identity.name, icon: identity.icon, url: identity.url,
                isPlaying: playingIndex[bundleID] != nil,
                playsOn: route.map(PlaysOn.init(route:)) ?? .sameAsMac,
                volume: route?.volume ?? 1,
                isPinned: pinned.contains(bundleID),
                routeState: route.map { store.state(for: $0) },
                membership: membership)
        }

        let canonical = built.values.sorted { lhs, rhs in
            if lhs.membership != rhs.membership { return lhs.membership < rhs.membership }
            switch lhs.membership {
            case .playing:
                return playingIndex[lhs.bundleID]! < playingIndex[rhs.bundleID]!
            case .kept:
                let byName = lhs.name.localizedStandardCompare(rhs.name)
                return byName == .orderedSame ? lhs.bundleID < rhs.bundleID : byName == .orderedAscending
            case .recent:
                let (l, r) = (lastSeen[lhs.bundleID] ?? .distantPast, lastSeen[rhs.bundleID] ?? .distantPast)
                return l == r ? lhs.bundleID < rhs.bundleID : l > r
            }
        }.map(\.bundleID)

        let ids: [String]
        if holdsOrder && !order.isEmpty {
            let kept = order.filter { built[$0] != nil }
            let known = Set(kept)
            let added = canonical.filter { !known.contains($0) }
            ids = added + kept
        } else {
            ids = canonical
        }
        if holdsOrder { order = ids }

        let next = ids.compactMap { built[$0] }
        if next != rows {
            rows = next
            store.rowsDidChange()
        }
        scheduleExpiry(now: now, playing: Set(playingIndex.keys), kept: Set(routeByApp.keys).union(pinned))
    }

    /// Wakes up when the oldest `.recent` row's grace ends, so it leaves on time
    /// without polling.
    private func scheduleExpiry(now: Date, playing: Set<String>, kept: Set<String>) {
        expiry?.cancel()
        let ends = lastSeen.filter { !playing.contains($0.key) && !kept.contains($0.key) }
            .map { $0.value.addingTimeInterval(Self.graceWindow) }
            .filter { $0 > now }
        guard let next = ends.min() else { return }
        let delay = next.timeIntervalSince(now) + 0.05
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    private func identity(_ bundleID: String, fallbackName: String? = nil) -> Identity {
        if let known = identities[bundleID] { return known }
        let resolved: Identity
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            resolved = Identity(name: app.localizedName ?? fallbackName ?? bundleID, icon: app.icon, url: app.bundleURL)
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            resolved = Identity(name: name, icon: NSWorkspace.shared.icon(forFile: url.path), url: url)
        } else {
            return Identity(name: fallbackName ?? bundleID, icon: nil, url: nil)
        }
        identities[bundleID] = resolved
        return resolved
    }

    private func savedRoute(_ bundleID: String) -> AudioRoute? {
        store.routes.first(where: { $0.appBundleID == bundleID })
    }

    private func touch(_ bundleID: String) { lastSeen[bundleID] = Date() }

    private func cancelPendingRemoval(_ bundleID: String) {
        pendingRemovals.removeValue(forKey: bundleID)?.cancel()
    }

    // MARK: - Diagnostics

    /// The `rows` array written to status.json.
    func diagnostics(now: Date = Date()) -> [[String: Any]] {
        rows.map { row in
            let playsOnName: String = switch row.playsOn {
            case .sameAsMac: "Same as Mac"
            case .device(_, let name): name
            }
            let graceLeft: Any = row.membership == .recent
                ? ((Self.graceWindow - now.timeIntervalSince(lastSeen[row.bundleID] ?? now)) * 10).rounded() / 10
                : NSNull()
            return ["bundleID": row.bundleID, "name": row.name, "membership": row.membership.code,
                    "isPlaying": row.isPlaying, "playsOn": row.playsOn.outputUID, "playsOnName": playsOnName,
                    "volume": row.volume, "isPinned": row.isPinned, "isCustomised": row.isCustomised,
                    "hasRoute": row.routeState != nil, "state": row.routeState?.code ?? NSNull(),
                    "level": store.outputPeak(appBundleID: row.bundleID) ?? NSNull(), "graceSecondsLeft": graceLeft,
                    "removalPending": pendingRemovals[row.bundleID] != nil]
        }
    }
}
