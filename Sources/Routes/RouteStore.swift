import AppKit
import Observation
import ServiceManagement

@MainActor @Observable
final class RouteStore {
    var routes: [AudioRoute] = []
    var devices: [AudioDevice] = []
    var apps: [AppChoice] = []
    var messages: [UUID: String] = [:]
    var activeIDs = Set<UUID>()
    var heardIDs = Set<UUID>()
    var startingIDs = Set<UUID>()
    var defaultOutputName = "System default"
    var launchAtLogin = false
    var notice: String?
    @ObservationIgnored private var engines: [UUID: AudioRouteEngine] = [:]
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var startups: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var deviceIDs: [UUID: UInt32] = [:]
    @ObservationIgnored private var startTimes: [UUID: Date] = [:]
    @ObservationIgnored private var frameCounts: [UUID: UInt64] = [:]
    @ObservationIgnored private var renderedFrameCounts: [UUID: UInt64] = [:]
    @ObservationIgnored private var outputPeaks: [UUID: Float] = [:]
    @ObservationIgnored private var inputPeaks: [UUID: Float] = [:]
    @ObservationIgnored private var defaultOutputID: UInt32 = 0
    @ObservationIgnored private var storage: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SplitSound", isDirectory: true)
    }

    init() {
        refreshCatalog()
        launchAtLogin = [.enabled, .requiresApproval].contains(SMAppService.mainApp.status)
        let file = storage.appendingPathComponent("routes.json")
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([AudioRoute].self, from: data) {
            routes = saved
        }
        reconcile()
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self else { return }
                self.refreshCatalog()
                self.reconcile()
                self.writeDiagnostics()
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.suspend() }
            }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.resume() }
            }
    }

    var activeCount: Int { activeIDs.count }
    var allPaused: Bool { !routes.contains(where: \.enabled) }

    func refreshCatalog() {
        devices = AudioHardwareCatalog.outputs()
        apps = AppChoice.running()
        defaultOutputID = AudioHardwareCatalog.defaultOutput()
        defaultOutputName = devices.first(where: { $0.id == defaultOutputID })?.name ?? "System default"
    }

    func add(app: AppChoice, outputUID: String) {
        guard !routes.contains(where: { $0.appBundleID == app.id }) else {
            notice = "\(app.name) already has a route. Change its output below."
            return
        }
        let name = outputUID == AudioRoute.systemDefaultOutputUID ? "System default" : devices.first(where: { $0.uid == outputUID })?.name
        guard let name else { return }
        routes.append(AudioRoute(appBundleID: app.id, appName: app.name, outputUID: outputUID, outputName: name))
        save()
    }

    func update(_ route: AudioRoute) {
        guard let index = routes.firstIndex(where: { $0.id == route.id }) else { return }
        let previous = routes[index]
        routes[index] = route
        if previous.outputUID != route.outputUID || previous.enabled != route.enabled {
            stopEngine(route.id)
            messages.removeValue(forKey: route.id)
        }
        if let engine = engines[route.id] { Task { await engine.setVolume(route.volume) } }
        save()
        reconcile()
    }

    func remove(_ id: UUID) {
        stopEngine(id)
        routes.removeAll { $0.id == id }
        messages.removeValue(forKey: id)
        save()
        reconcile()
    }

    func pauseAll() {
        for index in routes.indices { routes[index].enabled = false }
        for id in Array(engines.keys) { stopEngine(id) }
        messages.removeAll()
        activeIDs.removeAll()
        save()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLogin = [.enabled, .requiresApproval].contains(SMAppService.mainApp.status)
            if SMAppService.mainApp.status == .requiresApproval { notice = "Allow SplitSound in System Settings > General > Login Items." }
        } catch { notice = error.localizedDescription }
    }

    func retry(_ id: UUID) {
        messages.removeValue(forKey: id)
        stopEngine(id)
        reconcile()
    }

    func shutdown() {
        monitor?.cancel()
        for id in Array(engines.keys) { stopEngine(id) }
    }

    private func suspend() {
        suspended = true
        for id in Array(engines.keys) { stopEngine(id) }
        activeIDs.removeAll()
    }

    private func resume() {
        suspended = false
        messages.removeAll()
        refreshCatalog()
        reconcile()
    }

    private func stopEngine(_ id: UUID) {
        startups.removeValue(forKey: id)?.cancel()
        startingIDs.remove(id)
        startTimes.removeValue(forKey: id)
        activeIDs.remove(id)
        heardIDs.remove(id)
        deviceIDs.removeValue(forKey: id)
        frameCounts.removeValue(forKey: id)
        renderedFrameCounts.removeValue(forKey: id)
        outputPeaks.removeValue(forKey: id)
        inputPeaks.removeValue(forKey: id)
        if let engine = engines.removeValue(forKey: id) { Task { await engine.stop() } }
    }

    private func reconcile() {
        guard !suspended else { return }
        for route in routes {
            guard route.enabled else { continue }
            let output = route.outputUID == AudioRoute.systemDefaultOutputUID
                ? devices.first(where: { $0.id == defaultOutputID }) : devices.first(where: { $0.uid == route.outputUID })
            guard let device = output else {
                stopEngine(route.id)
                messages[route.id] = "Waiting for \(route.outputName). Audio follows system output until it returns."
                continue
            }
            if deviceIDs[route.id] != device.id {
                stopEngine(route.id)
                if messages[route.id]?.hasPrefix("Waiting for") == true { messages.removeValue(forKey: route.id) }
                guard messages[route.id] == nil else { continue }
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
                        self.messages.removeValue(forKey: route.id)
                        self.startups.removeValue(forKey: route.id)
                        self.activeIDs.insert(route.id)
                    } catch {
                        guard let self, !Task.isCancelled, self.engines[route.id] === engine else { return }
                        self.startingIDs.remove(route.id)
                        self.startTimes.removeValue(forKey: route.id)
                        self.messages.removeValue(forKey: route.id)
                        self.startups.removeValue(forKey: route.id)
                        self.messages[route.id] = error.localizedDescription
                    }
                }
            }
            if let began = startTimes[route.id], Date().timeIntervalSince(began) > 8 {
                messages[route.id] = "Audio setup is waiting for macOS. Allow SplitSound under System Audio Recording Only; if absent, use + to add this app. Relaunch after granting access."
            }
            guard activeIDs.contains(route.id), let engine = engines[route.id] else { continue }
            if !apps.contains(where: { $0.id == route.appBundleID }) {
                messages[route.id] = "Waiting for \(route.appName) to open."
            } else { messages.removeValue(forKey: route.id) }
            Task { [weak self] in
                let metrics = await engine.metrics()
                guard let self, self.engines[route.id] === engine else { return }
                self.frameCounts[route.id] = metrics.frames
                self.renderedFrameCounts[route.id] = metrics.renderedFrames
                self.outputPeaks[route.id] = metrics.outputPeak
                self.inputPeaks[route.id] = metrics.peak
                if metrics.peak > 0.0001 { self.heardIDs.insert(route.id) }
                else { self.heardIDs.remove(route.id) }
            }
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
            try JSONEncoder().encode(routes).write(to: storage.appendingPathComponent("routes.json"), options: .atomic)
        } catch { notice = "Could not save routes: \(error.localizedDescription)" }
    }

    private func writeDiagnostics() {
        let snapshots: [[String: Any]] = routes.map { route in
            let capturedFrames: UInt64 = frameCounts[route.id] ?? 0
            let playedFrames: UInt64 = renderedFrameCounts[route.id] ?? 0
            let inputPeak: Float = inputPeaks[route.id] ?? 0
            let outputPeak: Float = outputPeaks[route.id] ?? 0
            return ["app": route.appName, "bundleID": route.appBundleID, "output": route.outputName,
             "enabled": route.enabled, "active": activeIDs.contains(route.id), "starting": startingIDs.contains(route.id),
             "frames": capturedFrames, "heardAudio": heardIDs.contains(route.id),
             "renderedFrames": playedFrames,
             "inputPeak": inputPeak, "outputPeak": outputPeak,
             "volume": route.volume,
             "message": messages[route.id] ?? ""]
        }
        let snapshot: [String: Any] = ["defaultOutput": defaultOutputName, "routes": snapshots,
            "updated": Date().ISO8601Format()]
        if let data = try? JSONSerialization.data(withJSONObject: snapshot, options: .prettyPrinted) {
            try? data.write(to: storage.appendingPathComponent("status.json"), options: .atomic)
        }
    }
}
