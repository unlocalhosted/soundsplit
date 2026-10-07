import AppKit
import CoreAudio
import Observation
import OSLog
import ServiceManagement

@MainActor @Observable
final class RouteStore {
    /// Input peak above which a route counts as carrying audio.
    static let heardThreshold: Float = 0.0001
    /// A route stays live this long after its last audible peak, so gaps between songs don't flicker.
    static let heardHold: TimeInterval = 10
    /// Startup that blocks this long is assumed to be waiting on the macOS permission prompt.
    static let permissionWait: TimeInterval = 8
    /// With access already granted, a startup that blocks this long is a device that won't start
    /// (an HDMI display asleep can take ~10 s; this is well past that).
    static let startTimeout: TimeInterval = 30
    /// A stalled or reconfigured route is rebuilt at most this many times in a row before it shows
    /// an error; any tick where its output is calling back again resets the count.
    static let maxRecoveries = 3

    var routes: [AudioRoute] = []
    var devices: [AudioDevice] = []
    var apps: [AppChoice] = []
    var activeIDs = Set<UUID>()
    var heardIDs = Set<UUID>()
    var startingIDs = Set<UUID>()
    /// Engine failures; a route with one stays stopped until Retry, a route change, or wake.
    var failures: [UUID: RouteFailure] = [:]
    /// Routes whose startup outlived `permissionWait`; like failures, they don't restart on their own.
    var permissionWaitIDs = Set<UUID>()
    var defaultOutputName = "System default"
    var launchAtLogin = false
    var notice: String?
    @ObservationIgnored private var engines: [UUID: AudioRouteEngine] = [:]
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var startups: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var deviceIDs: [UUID: UInt32] = [:]
    @ObservationIgnored private var startTimes: [UUID: Date] = [:]
    @ObservationIgnored private var lastHeard: [UUID: Date] = [:]
    @ObservationIgnored private var frameCounts: [UUID: UInt64] = [:]
    @ObservationIgnored private var renderedFrameCounts: [UUID: UInt64] = [:]
    @ObservationIgnored private var outputPeaks: [UUID: Float] = [:]
    @ObservationIgnored private var inputPeaks: [UUID: Float] = [:]
    @ObservationIgnored private var defaultOutputID: UInt32 = 0
    /// Fast UI levels for running routes; samples only while the UI subscribes (see `LevelFeed`).
    @ObservationIgnored let levelFeed = LevelFeed()
    /// The per-app list the UI shows (one row per app, "Plays on" + volume).
    /// Built on this store's routes; started at launch so status.json carries its rows.
    @ObservationIgnored private(set) lazy var appAudio = AppAudioList(store: self)
    @ObservationIgnored private var storage: URL { SupportDirectory.url }
    @ObservationIgnored private var routesFile: RoutesFile { RoutesFile(directory: storage) }
    /// False when routes.json exists but couldn't be read or set aside: saving would destroy it.
    @ObservationIgnored private var canSave = true

    /// Diagnostics (status.json) are written on every tick only when asked for
    /// (`--diagnostics`, or `defaults write com.unlocalhosted.soundsplit diagnostics.statusFile -bool YES`);
    /// otherwise only when a route's or row's state changes, never for counters alone.
    @ObservationIgnored private let diagnosticsAlways = ProcessInfo.processInfo.arguments.contains("--diagnostics")
        || UserDefaults.standard.bool(forKey: "diagnostics.statusFile")
    @ObservationIgnored private var lastDiagnosticsKey = ""
    @ObservationIgnored private var pendingDiagnostics: Task<Void, Never>?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    static let saveFailure = "Couldn’t save your routes (the disk may be full or read-only). They keep working until SoundSplit quits."
    static let saveDelay: Duration = .milliseconds(300)
    static let diagnosticsDelay: Duration = .milliseconds(500)
    @ObservationIgnored private var catalogRefreshPending = false
    @ObservationIgnored private var hardwareListener: AudioObjectPropertyListenerBlock?
    @ObservationIgnored private var serviceListener: AudioObjectPropertyListenerBlock?
    /// Consecutive automatic rebuilds per route (stall, format change); survives `stopEngine`.
    @ObservationIgnored private var recoveries: [UUID: Int] = [:]
    /// Playback-callback counter at the previous tick, per running route.
    @ObservationIgnored private var lastCallbacks: [UUID: UInt64] = [:]
    /// System Audio Recording as last read off the main thread (TCC preflight); nil = unknown.
    @ObservationIgnored private var permissionGranted: Bool?
    @ObservationIgnored private var permissionCheck: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "com.unlocalhosted.soundsplit", category: "Routes")

    init() {
        refreshCatalog()
        launchAtLogin = [.enabled, .requiresApproval].contains(SMAppService.mainApp.status)
        let loaded = routesFile.load()
        routes = loaded.routes
        canSave = loaded.canSave
        notice = loaded.notice
        reconcile()
        installSystemListeners()
        appAudio.start()
        writeDiagnosticsIfNeeded()
    }

    // MARK: Scheduling

    /// The catalog (devices, apps, the Mac's output) is event-driven: Core Audio notifies device and
    /// default-output changes, NSWorkspace notifies app launches and quits, and the panel refreshes
    /// once as it opens. Polling it every 2 s cost a LaunchServices round trip per running app and
    /// ~25 HAL reads each tick, which was the whole of the app's CPU at rest.
    private func installSystemListeners() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.suspend() }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.resume() }
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.scheduleCatalogRefresh() }
            }
        }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.scheduleCatalogRefresh() }
        }
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        }
        hardwareListener = listener
        // coreaudiod restarted (crash, `killall coreaudiod`, some driver installs): every tap,
        // aggregate, device ID and process object we hold is dead. Rebuild from scratch.
        let restart: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.audioServiceRestarted() }
        }
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyServiceRestarted,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, restart) == noErr {
            serviceListener = restart
        }
        if Fault.isActive(.coreaudiodRestart) {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                self?.logger.notice("Fault: simulating coreaudiod restart")
                self?.audioServiceRestarted()
            }
        }
    }

    /// Tears every engine down (their HAL objects died with the daemon), forgets per-route
    /// problems that the restart may have caused, re-arms the playing-now listeners, and rebuilds
    /// once the daemon has had a moment to publish its devices again.
    private func audioServiceRestarted() {
        logger.notice("Core Audio service restarted; rebuilding \(self.engines.count) route(s)")
        // Suspended like sleep, so the burst of device notifications during the restart doesn't
        // start engines against a half-published HAL and leave them stuck in error.
        suspend()
        recoveries.removeAll()
        appAudio.activity.stop()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self else { return }
            self.appAudio.activity.start()
            self.resume() // clears failures and permission waits, refreshes the catalog, reconciles
        }
    }

    /// Coalesces a burst of system notifications (a device arriving fires several) into one refresh
    /// on the next run-loop turn, then reconciles so routes follow at once instead of within 2 s.
    private func scheduleCatalogRefresh() {
        guard !catalogRefreshPending else { return }
        catalogRefreshPending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.catalogRefreshPending = false
            let before = self.devices
            self.refreshCatalog()
            // A device arriving or leaving is a natural retry: a route that failed against a device
            // that wasn't ready (login launch, a display waking, Bluetooth switching profiles) gets
            // another start. Permission failures still wait for the user.
            if self.devices != before {
                for (id, failure) in self.failures where failure.reason != .permissionDenied {
                    self.failures.removeValue(forKey: id)
                    self.recoveries.removeValue(forKey: id)
                }
            }
            self.reconcile()
        }
    }

    /// The 2 s tick samples engine metrics (heard → live), ages `heardIDs` and times the permission
    /// wait. It exists only while an engine is running or starting; with no route on, nothing is
    /// scheduled and the process sleeps between system events.
    private func ensureMonitor() {
        guard monitor == nil, !suspended, !(engines.isEmpty && startups.isEmpty) else { return }
        checkPermission() // early, so a slow start isn't mistaken for the permission prompt
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self else { return }
                self.reconcile()
                self.sampleMetrics()
                self.checkPermission()
                if self.engines.isEmpty && self.startups.isEmpty {
                    self.monitor = nil
                    self.writeDiagnosticsIfNeeded()
                    return
                }
            }
        }
    }

    var activeCount: Int { activeIDs.count }
    var allPaused: Bool { !routes.contains(where: \.enabled) }

    /// The one derivation of a route's user-facing state. Precedence runs top to bottom.
    func state(for route: AudioRoute) -> RouteState {
        guard route.enabled else { return .paused }
        if let failure = failures[route.id] { return .error(failure.reason) }
        guard outputDevice(for: route) != nil else { return .attention(.deviceMissing(name: route.outputName)) }
        if permissionWaitIDs.contains(route.id) { return .permissionPending }
        if startingIDs.contains(route.id) { return .starting }
        guard activeIDs.contains(route.id) else { return .paused }
        guard apps.contains(where: { $0.id == route.appBundleID }) else { return .attention(.appNotRunning(name: route.appName)) }
        return heardIDs.contains(route.id) ? .live : .ready
    }

    /// Explanatory text for states that need one; nil when the short status line suffices.
    func message(for route: AudioRoute) -> String? {
        switch state(for: route) {
        case .paused, .starting, .ready, .live: nil
        case .attention(.deviceMissing(let name)): "\(name) away · on Mac"
        case .attention(.appNotRunning(let name)): "Waiting for \(name) to open."
        case .permissionPending:
            "Audio setup is waiting for macOS. Allow SoundSplit under System Audio Recording Only; if absent, use + to add this app. Relaunch after granting access."
        case .error: failures[route.id]?.detail
        }
    }

    /// Re-reads devices, running apps and the Mac's output. Publishes only what changed: an
    /// observable assignment of an equal value still invalidates every view and derivation reading it.
    func refreshCatalog() {
        let outputs = AudioHardwareCatalog.outputs()
        if outputs != devices { devices = outputs }
        let running = AppChoice.running()
        if running != apps { apps = running }
        defaultOutputID = AudioHardwareCatalog.defaultOutput()
        let name = devices.first(where: { $0.id == defaultOutputID })?.name ?? "System default"
        if name != defaultOutputName { defaultOutputName = name }
    }

    /// Changes the Mac's own output (the footer's "Everything else" list). Same-as-Mac rows follow.
    func setMacOutput(uid: String) {
        guard let device = devices.first(where: { $0.uid == uid }), AudioHardwareCatalog.setDefaultOutput(device.id) else { return }
        refreshCatalog()
        reconcile()
    }

    func add(app: AppChoice, outputUID: String) {
        guard !routes.contains(where: { $0.appBundleID == app.id }) else {
            notice = "\(app.name) already has a route. Change its output below."
            return
        }
        let name = outputUID == AudioRoute.systemDefaultOutputUID ? "System default" : devices.first(where: { $0.uid == outputUID })?.name
        guard let name else { return }
        routes.append(AudioRoute(appBundleID: app.id, appName: app.name, outputUID: outputUID, outputName: name, enabled: true))
        save()
        reconcile()
    }

    func update(_ route: AudioRoute) {
        var route = route
        route.volume = AudioRoute.sanitized(route.volume)
        guard let index = routes.firstIndex(where: { $0.id == route.id }) else { return }
        let previous = routes[index]
        routes[index] = route
        if previous.outputUID != route.outputUID || previous.enabled != route.enabled {
            stopEngine(route.id)
            clearProblems(route.id)
        }
        if let engine = engines[route.id] { Task { await engine.setVolume(route.volume) } }
        save()
        reconcile()
    }

    func remove(_ id: UUID) {
        stopEngine(id)
        routes.removeAll { $0.id == id }
        clearProblems(id)
        save()
        reconcile()
    }

    /// Creates or changes the one route for an app and turns it on. Used by
    /// `AppAudioList`. Output changes restart the engine; volume changes only set its gain.
    func setRoute(appBundleID: String, appName: String, outputUID: String, outputName: String, volume: Float) {
        let volume = AudioRoute.sanitized(volume)
        guard let existing = routes.first(where: { $0.appBundleID == appBundleID }) else {
            routes.append(AudioRoute(appBundleID: appBundleID, appName: appName, outputUID: outputUID,
                                     outputName: outputName, enabled: true, volume: volume))
            save()
            reconcile()
            return
        }
        var route = existing
        route.outputUID = outputUID
        route.outputName = outputName
        route.volume = volume
        route.enabled = true
        guard route != existing else { return }
        update(route)
    }

    /// Removes an app's route, if any: its tap stops and the app plays normally again.
    func removeRoute(appBundleID: String) {
        guard let route = routes.first(where: { $0.appBundleID == appBundleID }) else { return }
        remove(route.id)
    }

    /// Latest post-volume output peak (0…1) of an app's running route, from the engine
    /// metrics sampled each reconcile tick (2 s). Nil when no route is running: without
    /// a tap there is nothing to measure.
    func outputPeak(appBundleID: String) -> Float? {
        guard let route = routes.first(where: { $0.appBundleID == appBundleID }),
              activeIDs.contains(route.id) else { return nil }
        return outputPeaks[route.id] ?? 0
    }

    /// The meter's level for an app's running route: the smoothed ~30 Hz `levelFeed` peak while
    /// the feed samples it, otherwise `outputPeak(appBundleID:)`. Nil when no route is running.
    func meterLevel(appBundleID: String) -> Float? {
        guard let route = routes.first(where: { $0.appBundleID == appBundleID }),
              activeIDs.contains(route.id) else { return nil }
        return levelFeed.level(for: route.id)?.peak ?? outputPeaks[route.id] ?? 0
    }

    func pauseAll() {
        for index in routes.indices { routes[index].enabled = false }
        for id in Array(engines.keys) { stopEngine(id) }
        failures.removeAll()
        permissionWaitIDs.removeAll()
        activeIDs.removeAll()
        save()
    }

    /// Turns every saved route back on (the footer's "Resume all").
    func resumeAll() {
        for index in routes.indices { routes[index].enabled = true }
        save()
        reconcile()
    }

    /// Turns one app's route back on (a paused row's "Resume").
    func resume(appBundleID: String) {
        guard var route = routes.first(where: { $0.appBundleID == appBundleID }) else { return }
        route.enabled = true
        update(route)
    }

    /// Retries one app's route after a capture failure.
    func retry(appBundleID: String) {
        guard let route = routes.first(where: { $0.appBundleID == appBundleID }) else { return }
        retry(route.id)
    }

    /// UID of the device the Mac plays through now (what "Same as Mac" names). Changes with `defaultOutputName`.
    var macOutputUID: String? { macOutputDevice?.uid }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLogin = [.enabled, .requiresApproval].contains(SMAppService.mainApp.status)
            if SMAppService.mainApp.status == .requiresApproval { notice = "Allow SoundSplit in System Settings > General > Login Items." }
        } catch { notice = error.localizedDescription }
    }

    func retry(_ id: UUID) {
        clearProblems(id)
        stopEngine(id)
        reconcile()
    }

    func shutdown() {
        monitor?.cancel()
        monitor = nil
        if pendingSave != nil { saveNow() }
        for id in Array(engines.keys) { stopEngine(id) }
    }

    private func suspend() {
        suspended = true
        monitor?.cancel()
        monitor = nil
        for id in Array(engines.keys) { stopEngine(id) }
        activeIDs.removeAll()
    }

    private func resume() {
        suspended = false
        failures.removeAll()
        permissionWaitIDs.removeAll()
        refreshCatalog()
        reconcile()
    }

    private func outputDevice(for route: AudioRoute) -> AudioDevice? {
        route.outputUID == AudioRoute.systemDefaultOutputUID
            ? devices.first(where: { $0.id == defaultOutputID }) : devices.first(where: { $0.uid == route.outputUID })
    }

    private var macOutputDevice: AudioDevice? {
        devices.first(where: { $0.id == defaultOutputID })
    }

    private func clearProblems(_ id: UUID) {
        failures.removeValue(forKey: id)
        permissionWaitIDs.remove(id)
        recoveries.removeValue(forKey: id)
    }

    private func stopEngine(_ id: UUID) {
        startups.removeValue(forKey: id)?.cancel()
        startingIDs.remove(id)
        startTimes.removeValue(forKey: id)
        activeIDs.remove(id)
        heardIDs.remove(id)
        lastHeard.removeValue(forKey: id)
        lastCallbacks.removeValue(forKey: id)
        deviceIDs.removeValue(forKey: id)
        frameCounts.removeValue(forKey: id)
        renderedFrameCounts.removeValue(forKey: id)
        outputPeaks.removeValue(forKey: id)
        inputPeaks.removeValue(forKey: id)
        levelFeed.detach(id)
        if let engine = engines.removeValue(forKey: id) { Task { await engine.stop() } }
    }

    private func reconcile() {
        guard !suspended else { return }
        defer {
            ensureMonitor()
            writeDiagnosticsIfNeeded()
        }
        for route in routes {
            guard route.enabled else { continue }
            // A missing chosen output plays on the Mac's current output, keeping the app's
            // volume, and moves back on its own when the chosen output returns.
            guard let device = outputDevice(for: route) ?? macOutputDevice else {
                stopEngine(route.id)
                clearProblems(route.id)
                continue
            }
            if deviceIDs[route.id] != device.id {
                stopEngine(route.id)
                guard failures[route.id] == nil, !permissionWaitIDs.contains(route.id) else { continue }
                let engine = AudioRouteEngine()
                engines[route.id] = engine
                deviceIDs[route.id] = device.id
                startingIDs.insert(route.id)
                startTimes[route.id] = Date()
                let appPath = (apps.first(where: { $0.id == route.appBundleID })?.url
                    ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: route.appBundleID))?.path ?? ""
                startups[route.id] = Task { [weak self] in
                    do {
                        try await engine.start(bundleID: route.appBundleID, appBundlePath: appPath, output: device, volume: route.volume)
                        guard let self, !Task.isCancelled, self.engines[route.id] === engine else {
                            await engine.stop()
                            return
                        }
                        self.startingIDs.remove(route.id)
                        self.startTimes.removeValue(forKey: route.id)
                        self.clearProblems(route.id)
                        self.startups.removeValue(forKey: route.id)
                        self.activeIDs.insert(route.id)
                        self.levelFeed.attach(engine.meter, for: route.id)
                    } catch {
                        guard let self, !Task.isCancelled, self.engines[route.id] === engine else { return }
                        self.startingIDs.remove(route.id)
                        self.startTimes.removeValue(forKey: route.id)
                        self.permissionWaitIDs.remove(route.id)
                        self.startups.removeValue(forKey: route.id)
                        self.failures[route.id] = RouteFailure(error)
                    }
                }
            }
            if let began = startTimes[route.id] {
                let waited = Date().timeIntervalSince(began)
                if permissionGranted == true {
                    // Access is known to be granted, so a long start is the device, not macOS asking.
                    // It stays "starting" until the device answers or the timeout calls it.
                    if waited > Self.startTimeout {
                        logger.error("Route for \(route.appBundleID, privacy: .public) didn't start within \(Self.startTimeout) s")
                        stopEngine(route.id)
                        failures[route.id] = RouteFailure(AudioRouteError.deviceUnavailable(
                            deviceUID: device.uid, stage: "Start speaker playback", status: kAudioHardwareNotReadyError))
                    }
                } else if waited > Self.permissionWait, !permissionWaitIDs.contains(route.id) {
                    permissionWaitIDs.insert(route.id)
                }
            }
        }
    }

    /// Reads each running engine's counters (the 2 s tick): heard → live, and the 10 s hold after the
    /// last audible peak. Separate from `reconcile()` so an intent (a volume write at 30 Hz while
    /// scrubbing) only touches engine lifecycle and never hops to the actor or the HAL.
    private func sampleMetrics() {
        for route in routes {
            guard activeIDs.contains(route.id), let engine = engines[route.id] else { continue }
            if heardIDs.contains(route.id),
               Date().timeIntervalSince(lastHeard[route.id] ?? .distantPast) > Self.heardHold {
                heardIDs.remove(route.id)
            }
            Task { [weak self] in
                let metrics = await engine.metrics()
                guard let self, self.engines[route.id] === engine else { return }
                self.frameCounts[route.id] = metrics.frames
                self.renderedFrameCounts[route.id] = metrics.renderedFrames
                self.outputPeaks[route.id] = metrics.outputPeak
                self.inputPeaks[route.id] = metrics.peak
                let previous = self.lastCallbacks.updateValue(metrics.outputCallbacks, forKey: route.id)
                if metrics.health != .OK {
                    self.recover(route, because: "health \(metrics.health.rawValue)")
                    return
                }
                if let previous {
                    guard metrics.outputCallbacks != previous else {
                        self.recover(route, because: "output stopped calling back")
                        return
                    }
                    self.recoveries.removeValue(forKey: route.id)
                }
                if metrics.peak > Self.heardThreshold {
                    self.lastHeard[route.id] = Date()
                    if !self.heardIDs.contains(route.id) {
                        self.heardIDs.insert(route.id)
                        self.writeDiagnosticsIfNeeded()
                    }
                }
            }
        }
    }

    /// A running route whose output stalled (device asleep, hogged by another app, reconfigured
    /// under us) or whose sample rate changed (the resampling ratio is fixed at start) is rebuilt.
    /// After `maxRecoveries` rebuilds in a row without the output coming back, it shows the
    /// device error instead of looping; the tap is already gone, so the app plays normally.
    private func recover(_ route: AudioRoute, because reason: String) {
        let attempt = (recoveries[route.id] ?? 0) + 1
        recoveries[route.id] = attempt
        let uid = deviceIDs[route.id].flatMap { id in devices.first { $0.id == id }?.uid } ?? route.outputUID
        logger.notice("Rebuilding route for \(route.appBundleID, privacy: .public) (\(reason, privacy: .public)), attempt \(attempt)")
        stopEngine(route.id)
        if attempt > Self.maxRecoveries {
            failures[route.id] = RouteFailure(AudioRouteError.deviceUnavailable(
                deviceUID: uid, stage: "Play to output", status: kAudioHardwareNotRunningError))
        }
        reconcile()
    }

    /// Reads System Audio Recording off the main thread (TCC preflight is an XPC round trip).
    /// Revoked while routes run: the taps would deliver silence and keep the apps muted, so every
    /// engine stops (apps play normally again) and the routes show the permission error.
    private func checkPermission() {
        guard permissionCheck == nil else { return }
        permissionCheck = Task { [weak self] in
            let result = await Task.detached(priority: .utility) { AudioCapturePermission.tccPreflight() }.value
            guard let self else { return }
            self.permissionCheck = nil
            guard let result else { return } // SPI unavailable: nothing reliable to act on
            self.permissionGranted = result == 0
            guard result == 1 else { return }
            let affected = self.routes.filter { self.engines[$0.id] != nil }
            guard !affected.isEmpty else { return }
            self.logger.error("System Audio Recording revoked; stopping \(affected.count) route(s)")
            for route in affected {
                self.stopEngine(route.id)
                self.failures[route.id] = RouteFailure(AudioRouteError.permissionDenied(stage: "System Audio Recording", status: 0))
            }
            self.writeDiagnosticsIfNeeded()
        }
    }

    /// Persists routes.json shortly after the last change: a volume scrub writes the model at up to
    /// 30 Hz, and one atomic file write per gesture is enough. `shutdown()` flushes a pending save.
    private func save() {
        guard pendingSave == nil else { return }
        pendingSave = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.saveDelay)
            guard let self, !Task.isCancelled else { return }
            self.pendingSave = nil
            self.saveNow()
        }
    }

    private func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        guard canSave else { return } // the unreadable file stays as it is; the notice already says so
        do {
            try routesFile.save(routes)
            if notice == Self.saveFailure { notice = nil }
        } catch {
            Logger(subsystem: "com.unlocalhosted.soundsplit", category: "Routes")
                .error("Saving routes failed: \(error.localizedDescription, privacy: .public)")
            notice = Self.saveFailure
        }
    }

    /// `AppAudioList` reports a change in its rows (an app started or stopped playing, a pin).
    func rowsDidChange() { writeDiagnosticsIfNeeded() }

    /// Writes status.json when a route or row changed state (or always, with the diagnostics flag).
    /// Counters alone (frames, peaks, seconds-ago) never cause a write: at rest the disk stays quiet.
    private func writeDiagnosticsIfNeeded() {
        let key = routes.map { "\($0.id)|\($0.enabled)|\($0.outputUID)|\($0.volume)|\(state(for: $0).code)" }.joined(separator: ";")
            + "#" + appAudio.rows.map { "\($0.bundleID)|\($0.membership.code)|\($0.isPlaying)|\($0.playsOn.outputUID)|\($0.volume)|\($0.isPinned)|\($0.routeState?.code ?? "-")" }.joined(separator: ";")
            + "#" + defaultOutputName
        guard diagnosticsAlways || key != lastDiagnosticsKey else { return }
        lastDiagnosticsKey = key
        // Coalesced: a scrub changes the volume 30 times a second; the file follows once it settles.
        guard pendingDiagnostics == nil else { return }
        pendingDiagnostics = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.diagnosticsDelay)
            guard let self, !Task.isCancelled else { return }
            self.pendingDiagnostics = nil
            self.writeDiagnostics()
        }
    }

    private func writeDiagnostics() {
        let now = Date()
        let snapshots: [[String: Any]] = routes.map { route in
            let capturedFrames: UInt64 = frameCounts[route.id] ?? 0
            let playedFrames: UInt64 = renderedFrameCounts[route.id] ?? 0
            let inputPeak: Float = inputPeaks[route.id] ?? 0
            let outputPeak: Float = outputPeaks[route.id] ?? 0
            let heardAgo: Any = lastHeard[route.id].map { (now.timeIntervalSince($0) * 10).rounded() / 10 } ?? NSNull()
            return ["app": route.appName, "bundleID": route.appBundleID, "output": route.outputName,
             "enabled": route.enabled, "state": state(for: route).code,
             "active": activeIDs.contains(route.id), "starting": startingIDs.contains(route.id),
             "frames": capturedFrames, "heardAudio": heardIDs.contains(route.id),
             "lastHeardSecondsAgo": heardAgo,
             "renderedFrames": playedFrames,
             "inputPeak": inputPeak, "outputPeak": outputPeak,
             "volume": route.volume,
             "message": message(for: route) ?? ""]
        }
        let snapshot: [String: Any] = ["defaultOutput": defaultOutputName, "routes": snapshots,
            "rows": appAudio.diagnostics(now: now), "updated": now.ISO8601Format()]
        // isValidJSONObject first: JSONSerialization raises an ObjC exception (not a Swift error)
        // on a NaN or infinite number, which would abort the app.
        guard JSONSerialization.isValidJSONObject(snapshot),
              let data = try? JSONSerialization.data(withJSONObject: snapshot, options: .prettyPrinted) else { return }
        try? FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
        try? data.write(to: storage.appendingPathComponent("status.json"), options: .atomic)
    }
}
