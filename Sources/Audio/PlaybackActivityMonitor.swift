import AppKit
import CoreAudio
import Darwin
import Observation

/// An application that is producing audio output right now.
struct PlayingApp: Identifiable, Equatable {
    let bundleID: String
    let name: String
    let icon: NSImage?
    let bundleURL: URL?
    /// When the app went from silent to playing (any of its processes).
    let startedPlayingAt: Date

    var id: String { bundleID }

    static func == (lhs: PlayingApp, rhs: PlayingApp) -> Bool {
        lhs.bundleID == rhs.bundleID && lhs.startedPlayingAt == rhs.startedPlayingAt
    }
}

/// One Core Audio process object currently running output, with its attribution.
/// Includes processes that belong to no user-facing app (afplay, say, system services).
struct PlayingProcess: Identifiable, Equatable, Sendable {
    let audioObjectID: AudioObjectID
    let pid: pid_t
    /// Core Audio's own bundle ID for the process; may be empty or a helper's ID.
    let coreAudioBundleID: String
    let executablePath: String
    /// Bundle ID of the owning user-facing app, or nil when unattributed.
    let ownerBundleID: String?
    let startedPlayingAt: Date

    var id: AudioObjectID { audioObjectID }
}

/// Event-driven "playing now" detection. Reads Core Audio process objects
/// (`kAudioProcessPropertyIsRunningOutput`), which needs no TCC permission, and
/// attributes helper processes (browser renderers, WebKit, Electron) to the app
/// that owns them. Listeners only; no polling.
@MainActor @Observable
final class PlaybackActivityMonitor {
    /// User-facing apps playing now, most recently started first. Excludes SoundSplit.
    private(set) var playingApps: [PlayingApp] = []
    /// Every process currently running output, most recently started first.
    private(set) var playingProcesses: [PlayingProcess] = []
    /// Bundle IDs of apps seen playing in the last 24 h, most recent first.
    /// Persisted, so it survives relaunch.
    private(set) var recentlyPlayed: [String] = []

    static let recentWindow: TimeInterval = 24 * 60 * 60

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let defaultsKey = "playback.recentlyPlayed"
    @ObservationIgnored private var lastPlayed: [String: Date] = [:]

    @ObservationIgnored private var listListener: AudioObjectPropertyListenerBlock?
    @ObservationIgnored private var outputListeners: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
    @ObservationIgnored private var identities: [AudioObjectID: ProcessIdentity] = [:]
    @ObservationIgnored private var processStarts: [AudioObjectID: Date] = [:]
    @ObservationIgnored private var appStarts: [String: Date] = [:]
    @ObservationIgnored private var publishPending = false
    @ObservationIgnored private var lastSaved: Date = .distantPast
    /// The persisted recency list is rewritten at most this often while the same apps keep playing.
    static let saveInterval: TimeInterval = 30

    private static var processListAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyProcessObjectList,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    private static var runningOutputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioProcessPropertyIsRunningOutput,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    /// Measured on macOS 26: the HAL never notifies `IsRunningOutput` by itself.
    /// It notifies `IsRunning` and `Devices` when a process starts or stops IO, so
    /// those trigger a re-read of `IsRunningOutput`. `IsRunningOutput` stays in the
    /// set in case a later release starts notifying it.
    private static let processWatchSelectors: [AudioObjectPropertySelector] = [
        kAudioProcessPropertyIsRunning, kAudioProcessPropertyDevices, kAudioProcessPropertyIsRunningOutput,
    ]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let stored = defaults.dictionary(forKey: defaultsKey) as? [String: Date] { lastPlayed = stored }
        pruneRecent(now: Date())
    }

    isolated deinit { stop() }

    var isRunning: Bool { listListener != nil }

    func start() {
        guard listListener == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.processListChanged() }
        }
        var address = Self.processListAddress
        guard AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block) == noErr else { return }
        listListener = block
        processListChanged()
    }

    func stop() {
        if let block = listListener {
            var address = Self.processListAddress
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
            listListener = nil
        }
        for id in Array(outputListeners.keys) { removeOutputListener(id) }
        identities.removeAll()
        processStarts.removeAll()
        appStarts.removeAll()
        publishPending = false
        playingProcesses = []
        playingApps = []
    }

    // MARK: - Events

    private func processListChanged() {
        let current = Set(Self.processObjectIDs())
        for id in outputListeners.keys where !current.contains(id) {
            removeOutputListener(id)
            identities[id] = nil
            processStarts[id] = nil
        }
        for id in current where outputListeners[id] == nil { addOutputListener(id) }
        for id in current { updateRunning(id) }
        schedulePublish()
    }

    private func runningOutputChanged(_ id: AudioObjectID) {
        updateRunning(id)
        schedulePublish()
    }

    /// One app starting IO makes the HAL notify `IsRunning` and `Devices` for it, and often the
    /// process list and sibling helpers too: a dozen listener calls in one burst. They are folded into
    /// one derivation on the next run-loop turn, so `playingApps` changes once per real event.
    private func schedulePublish() {
        guard !publishPending else { return }
        publishPending = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.publishPending else { return }
                self.publishPending = false
                self.publish()
            }
        }
    }

    private func addOutputListener(_ id: AudioObjectID) {
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.runningOutputChanged(id) }
        }
        var added = false
        for selector in Self.processWatchSelectors {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            added = AudioObjectAddPropertyListenerBlock(id, &address, .main, block) == noErr || added
        }
        if added { outputListeners[id] = block }
    }

    private func removeOutputListener(_ id: AudioObjectID) {
        guard let block = outputListeners.removeValue(forKey: id) else { return }
        for selector in Self.processWatchSelectors {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            // Fails harmlessly when the process object is already gone.
            AudioObjectRemovePropertyListenerBlock(id, &address, .main, block)
        }
    }

    private func updateRunning(_ id: AudioObjectID) {
        if Self.isRunningOutput(id) {
            if processStarts[id] == nil { processStarts[id] = Date() }
            if identities[id] == nil { identities[id] = ProcessIdentity.resolve(id) }
        } else {
            processStarts[id] = nil
        }
    }

    // MARK: - Publishing

    private func publish() {
        let now = Date()
        let ownPID = getpid()
        let ownBundleID = Bundle.main.bundleIdentifier

        var processes: [PlayingProcess] = []
        var appEarliest: [String: (Date, NSRunningApplication?, URL)] = [:]
        for (id, started) in processStarts {
            guard let identity = identities[id], identity.pid != ownPID else { continue }
            let owner = identity.owner
            let ownerID = owner?.bundleID
            if let ownBundleID, ownerID == ownBundleID || identity.coreAudioBundleID == ownBundleID { continue }
            processes.append(PlayingProcess(
                audioObjectID: id, pid: identity.pid, coreAudioBundleID: identity.coreAudioBundleID,
                executablePath: identity.executablePath, ownerBundleID: ownerID, startedPlayingAt: started))
            if let owner {
                let earliest = min(started, appEarliest[owner.bundleID]?.0 ?? started)
                appEarliest[owner.bundleID] = (earliest, owner.app, owner.bundleURL)
            }
        }
        processes.sort { ($0.startedPlayingAt, $0.audioObjectID) > ($1.startedPlayingAt, $1.audioObjectID) }

        // An app's start is the moment it went from silent to playing; keep it
        // stable while any of its processes keeps playing.
        for bundleID in appStarts.keys where appEarliest[bundleID] == nil {
            appStarts[bundleID] = nil
            lastPlayed[bundleID] = now
        }
        var apps: [PlayingApp] = []
        for (bundleID, (earliest, app, url)) in appEarliest {
            let started = appStarts[bundleID] ?? earliest
            appStarts[bundleID] = started
            lastPlayed[bundleID] = now
            let app = app ?? NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
            apps.append(PlayingApp(
                bundleID: bundleID,
                name: app?.localizedName ?? FileManager.default.displayName(atPath: url.path),
                icon: app?.icon ?? NSWorkspace.shared.icon(forFile: url.path),
                bundleURL: url,
                startedPlayingAt: started))
        }
        apps.sort { ($0.startedPlayingAt, $0.bundleID) > ($1.startedPlayingAt, $1.bundleID) }

        if processes != playingProcesses { playingProcesses = processes }
        if apps != playingApps { playingApps = apps }
        pruneRecent(now: now)
    }

    private func pruneRecent(now: Date) {
        lastPlayed = lastPlayed.filter { now.timeIntervalSince($0.value) < Self.recentWindow }
        let ordered = lastPlayed.sorted { ($0.value, $0.key) > ($1.value, $1.key) }.map(\.key)
        let reordered = ordered != recentlyPlayed
        if reordered { recentlyPlayed = ordered }
        // Timestamps of apps still playing move on every event; the 24 h window doesn't need them
        // fresher than `saveInterval`, and a UserDefaults write is an IPC to cfprefsd.
        guard reordered || now.timeIntervalSince(lastSaved) >= Self.saveInterval else { return }
        lastSaved = now
        defaults.set(lastPlayed, forKey: defaultsKey)
    }

    // MARK: - Core Audio reads

    private static func processObjectIDs() -> [AudioObjectID] {
        var address = processListAddress
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func isRunningOutput(_ id: AudioObjectID) -> Bool {
        var address = runningOutputAddress
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr && value != 0
    }
}

// MARK: - Attribution

/// Who a Core Audio process object belongs to. Resolved once per process object.
private struct ProcessIdentity {
    struct Owner {
        let bundleID: String
        let bundleURL: URL
        let app: NSRunningApplication?
    }

    let pid: pid_t
    let coreAudioBundleID: String
    let executablePath: String
    let owner: Owner?

    @MainActor static func resolve(_ id: AudioObjectID) -> ProcessIdentity {
        let pid = readPID(id)
        let coreAudioBundleID = readBundleID(id)
        let path = executablePath(pid)
        return ProcessIdentity(pid: pid, coreAudioBundleID: coreAudioBundleID, executablePath: path,
                               owner: owner(pid: pid, executablePath: path))
    }

    /// 1. The process itself is a user-facing app.
    /// 2. Its executable lives inside a user-facing app bundle (Chrome/Electron helpers):
    ///    the outermost `.app` in the path owns it, matching AudioBridge's ownership rule.
    /// 3. macOS's responsible process is a user-facing app (WebKit XPC services that
    ///    live in /System, e.g. Safari's GPU/WebContent processes).
    @MainActor private static func owner(pid: pid_t, executablePath: String) -> Owner? {
        guard pid > 0 else { return nil }
        if let app = NSRunningApplication(processIdentifier: pid), let owner = userFacing(app) { return owner }
        if let url = outermostAppBundle(executablePath) {
            let running = NSWorkspace.shared.runningApplications.first {
                $0.bundleURL?.resolvingSymlinksInPath().path == url.path
            }
            if let running, let owner = userFacing(running) { return owner }
            if running == nil, !url.path.hasPrefix("/System/"), let id = Bundle(url: url)?.bundleIdentifier {
                return Owner(bundleID: id, bundleURL: url, app: nil)
            }
        }
        if let responsible = responsiblePID(pid), responsible != pid,
           let app = NSRunningApplication(processIdentifier: responsible), let owner = userFacing(app) {
            return owner
        }
        return nil
    }

    /// Same notion of "an app the user can pick" as AppChoice.running().
    @MainActor private static func userFacing(_ app: NSRunningApplication) -> Owner? {
        guard app.activationPolicy != .prohibited, let url = app.bundleURL?.resolvingSymlinksInPath(),
              url.pathExtension == "app", !url.path.contains("/Contents/"),
              !(url.path.hasPrefix("/System/Library/") && app.activationPolicy != .regular),
              let id = app.bundleIdentifier else { return nil }
        return Owner(bundleID: id, bundleURL: url, app: app)
    }

    private static func outermostAppBundle(_ path: String) -> URL? {
        guard let range = path.range(of: ".app/") else { return nil }
        return URL(fileURLWithPath: String(path[..<range.lowerBound]) + ".app")
    }

    private static func readPID(_ id: AudioObjectID) -> pid_t {
        var address = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var pid: pid_t = -1
        var size = UInt32(MemoryLayout<pid_t>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &pid) == noErr ? pid : -1
    }

    private static func readBundleID(_ id: AudioObjectID) -> String {
        var address = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return "" }
        return value.takeRetainedValue() as String
    }

    private static func executablePath(_ pid: pid_t) -> String {
        guard pid > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return "" }
        let path = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        return (path as NSString).resolvingSymlinksInPath
    }

    private typealias ResponsibleFunction = @convention(c) (pid_t) -> pid_t
    /// `responsibility_get_pid_responsible_for_pid` is libsystem SPI; looked up
    /// dynamically so its absence only disables step 3 of attribution.
    private static let responsibleFunction: ResponsibleFunction? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: ResponsibleFunction.self)
    }()

    private static func responsiblePID(_ pid: pid_t) -> pid_t? {
        guard let function = responsibleFunction else { return nil }
        let responsible = function(pid)
        return responsible > 0 ? responsible : nil
    }
}
