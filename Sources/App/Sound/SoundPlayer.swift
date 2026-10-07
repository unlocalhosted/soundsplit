import AVFoundation
import CoreAudio
import os

/// Plays `SoundCue`s on the system default output.
///
/// Routing note: SoundSplit only ever taps *other* apps' processes, never its own,
/// so cues played here on the system default output can never leak into a route.
///
/// Latency: cues are rendered once into PCM buffers and one player node per cue is
/// attached up front. Once the engine is ready, `play` only schedules an existing
/// buffer — no rendering, node creation or buffer allocation. The engine is released
/// after a short idle period so the output device can sleep; callers about to need
/// sound (e.g. when a panel opens) should call `warmUp()`.
///
/// Starting never blocks the main actor: starting the default output can take
/// seconds (an HDMI sink whose display is asleep times out after ~10 s), so engines
/// are built and started on a private queue, as `ArrivalCuePlayer` does. A cue that
/// arrives while the engine is starting waits at most `startDeadline`, then is
/// skipped rather than played late. A default output that failed to start is not
/// retried for `retryAfter`, or until the default output changes.
@MainActor
final class SoundPlayer {
    static let shared = SoundPlayer()

    /// UserDefaults key for the in-app "Play sounds" preference (defaults to on).
    static let playSoundsDefaultsKey = "sounds.playSounds"
    /// UserDefaults key for the chosen `SoundPalette` (defaults to `SoundPalette.default`).
    static let paletteDefaultsKey = "sounds.palette"
    /// Launch argument that plays every cue once, for end-to-end checks without UI.
    static let demoLaunchArgument = "--play-cues"

    static let masterGain: Float = 0.25
    static let debounce: Duration = .milliseconds(300)
    static let idleShutdown: Duration = .seconds(15)
    static let startDeadline: Duration = .milliseconds(250)
    static let retryAfter: Duration = .seconds(30)

    /// In-app "Play sounds" preference.
    var playSounds: Bool {
        get { UserDefaults.standard.bool(forKey: Self.playSoundsDefaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.playSoundsDefaultsKey) }
    }

    /// The sound-design direction cues are rendered in. Changing it re-renders the
    /// buffers immediately (off the play path), so the next cue uses the new set.
    var palette: SoundPalette {
        get {
            UserDefaults.standard.string(forKey: Self.paletteDefaultsKey).flatMap(SoundPalette.init(rawValue:))
                ?? .default
        }
        set {
            guard newValue != palette else { return }
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.paletteDefaultsKey)
            for player in engine?.players ?? [] { player.stop() }
            pending = nil
            monoBuffers = []
            whooshBuffers = []
            renderIfNeeded()
        }
    }

    /// macOS "Play user interface sound effects" (Sound settings). True when unset.
    var systemInterfaceSoundsEnabled: Bool {
        var exists: DarwinBoolean = false
        let value = CFPreferencesGetAppBooleanValue(
            "com.apple.sound.uiaudio.enabled" as CFString, kCFPreferencesAnyApplication, &exists)
        return exists.boolValue ? value : true
    }

    /// Set while a system alert or TCC prompt is on screen; all cues are dropped.
    var isSuppressed = false

    /// Whether a cue requested now would be heard (ignoring debounce).
    var isAllowed: Bool { playSounds && systemInterfaceSoundsEnabled && !isSuppressed }

    /// Whether the engine is running, so a cue requested now plays immediately.
    var isReady: Bool { engine?.isRunning == true }

    /// Starts a built engine; runs on the start queue and may block for as long as
    /// the output device takes. Replaceable to simulate a device that hangs or fails.
    var engineStart: @Sendable (AVAudioEngine) throws -> Void = { try $0.start() }

    private let logger = Logger(subsystem: "com.unlocalhosted.soundsplit", category: "Sound")
    private let clock = ContinuousClock()
    private var lastPlayed: [ContinuousClock.Instant?] = Array(repeating: nil, count: SoundCue.allCases.count)
    private var lastActivity: ContinuousClock.Instant?
    private var lastArrival: ContinuousClock.Instant?
    private let arrivals = ArrivalCuePlayer(masterGain: SoundPlayer.masterGain)

    private var monoBuffers: [AVAudioPCMBuffer] = []
    /// The whoosh pans at play time; it alternates between two stereo buffers so a
    /// buffer is never rewritten while the render thread may still be reading it.
    private var whooshBuffers: [AVAudioPCMBuffer] = []
    private var whooshNext = 0
    private var whooshMono: [Float] = []
    private var whooshTravel: [Float] = []

    private let startQueue = DispatchQueue(label: "com.unlocalhosted.soundsplit.sound-start",
                                           qos: .userInitiated, attributes: .concurrent)
    private var engine: Engine?
    /// The start in flight; a rebuild abandons it (a hung start can't hold up the next).
    private var starting: (generation: UInt64, device: AudioDeviceID)?
    private var generation: UInt64 = 0
    private var failed: (device: AudioDeviceID, at: ContinuousClock.Instant)?
    private var pending: Pending?
    private var pendingCounter: UInt64 = 0
    private var idleTimer: Timer?
    private var rebuildPending = false
    private var defaultOutputListener: AudioObjectPropertyListenerBlock?

    private enum Sound {
        case cue(SoundCue, pan: Float)
        case whoosh(from: Float, to: Float)
    }

    private struct Pending {
        let id: UInt64
        let sound: Sound
    }

    private init() {
        UserDefaults.standard.register(defaults: [Self.playSoundsDefaultsKey: true])
    }

    // MARK: - Public API

    /// Renders cues (first call only) and starts the engine in the background so the
    /// next cue is instant. Never blocks on the output device.
    func warmUp() {
        renderIfNeeded()
        installDefaultOutputListener()
        lastActivity = clock.now
        if let engine {
            if engine.isRunning { return }
            retireEngine()   // stopped itself without a configuration notification
        }
        startInBackground()
    }

    /// Plays `cue` unless sounds are off, suppressed, or the same cue played within
    /// the last 300 ms. `pan` is -1 (left) … 1 (right); for `.whoosh` it is the
    /// destination and the sound travels from the mirrored side (`-pan`).
    /// Returns whether the cue was scheduled, or queued for an engine that is
    /// starting (it plays if the engine is ready within `startDeadline`, else it is
    /// skipped).
    @discardableResult
    func play(_ cue: SoundCue, pan: Float = 0) -> Bool {
        if cue == .whoosh { return whoosh(from: -pan, to: pan) }
        guard admit(cue) else { return false }
        return emit(.cue(cue, pan: pan))
    }

    /// Plays the whoosh travelling from `from` to `to` (each -1 left … 1 right),
    /// e.g. from the source app's on-screen side toward the destination device.
    @discardableResult
    func whoosh(from: Float, to: Float) -> Bool {
        guard admit(.whoosh) else { return false }
        return emit(.whoosh(from: from, to: to))
    }

    /// Plays the destination's landing cue *out of that device*, so the user hears
    /// the sound land where they sent it. Call only for a user's own choice of
    /// destination (picked in "Plays on", or the Jump landing), at the frame the
    /// destination's arrival motion starts. `kind` defaults to the device's
    /// resolved kind.
    ///
    /// Same rules as `play`: preference, macOS UI-sound setting, suppression, a
    /// 300 ms debounce and master gain 0.25. Virtual devices (aggregates, loopback,
    /// meeting apps) get no ping of their own — it would land in a recording or a
    /// call — so their arrival plays the Mac's own landing cue on the default
    /// output. Binding happens off the main actor; if the device can't play within
    /// `ArrivalCuePlayer.bindDeadline` (or fails), the cue plays on the default output.
    /// `playedBack` fires on an audio thread once the cue has fully left the device.
    /// Returns whether a cue was scheduled.
    @discardableResult
    func playArrival(on device: AudioDevice, kind: DeviceKind? = nil,
                     playedBack: (@Sendable () -> Void)? = nil) -> Bool {
        guard isAllowed else { return false }
        let now = clock.now
        if let lastArrival, now - lastArrival < Self.debounce { return false }
        lastArrival = now
        let output: ArrivalCuePlayer.Output?
        if let cue = (kind ?? device.identity.kind).landingCue {
            output = arrivals.play(cue, on: device.id, playedBack: playedBack)
        } else {
            let fallback = AudioHardwareCatalog.outputs().first { $0.id == AudioHardwareCatalog.defaultOutput() }
            output = arrivals.play(fallback?.identity.kind.landingCue ?? .builtIn, on: nil, playedBack: playedBack)
        }
        return output != nil
    }

    /// Builds the arrival engine for `device` ahead of time (e.g. as "Plays on"
    /// opens or a destination is hovered), so the ping is instant. Cheap to repeat.
    func prepareArrival(on device: AudioDevice) {
        guard isAllowed, device.identity.kind.landingCue != nil else { return }
        arrivals.prepare(on: device.id)
    }

    /// The arrival engine currently held (nil once released after idle).
    var arrivalOutput: ArrivalCuePlayer.Output? { arrivals.output }
    /// Where the most recent arrival cue actually played.
    var lastArrivalPlayedOn: ArrivalCuePlayer.Output? { arrivals.lastPlayed }

    /// Runs `body` with cues suppressed (e.g. around a blocking TCC request),
    /// restoring the previous state afterwards.
    func suppressing<T>(_ body: () throws -> T) rethrows -> T {
        let previous = isSuppressed
        isSuppressed = true
        defer { isSuppressed = previous }
        return try body()
    }

    func suppressing<T>(_ body: @MainActor () async throws -> T) async rethrows -> T {
        let previous = isSuppressed
        isSuppressed = true
        defer { isSuppressed = previous }
        return try await body()
    }

    /// Plays every cue in order, ~600 ms apart, through the real engine. Ignores the
    /// preferences and debounce so it is always audible; for verification only.
    func demoAllCues() {
        warmUp()
        logger.notice("Cue demo: palette=\(self.palette.rawValue, privacy: .public) playSounds=\(self.playSounds) systemUISounds=\(self.systemInterfaceSoundsEnabled)")
        Task { @MainActor in
            for cue in SoundCue.allCases {
                let scheduled = emit(cue == .whoosh ? .whoosh(from: -0.8, to: 0.8) : .cue(cue, pan: 0))
                logger.notice("Cue demo: \(cue.rawValue, privacy: .public) scheduled=\(scheduled)")
                try? await Task.sleep(for: .milliseconds(600))
            }
        }
    }

    /// Call once at launch; runs `demoAllCues()` when started with `--play-cues`.
    /// `--sound-palette <name>` (e.g. `bubble`) selects and saves a palette first.
    func runDemoIfRequested(arguments: [String] = CommandLine.arguments) {
        if let flag = arguments.firstIndex(of: "--sound-palette"), flag + 1 < arguments.count,
           let chosen = SoundPalette(rawValue: arguments[flag + 1]) {
            palette = chosen
        }
        if arguments.contains(Self.demoLaunchArgument) { demoAllCues() }
    }

    // MARK: - Gating

    private func admit(_ cue: SoundCue) -> Bool {
        guard isAllowed else { return false }
        let index = cue.index
        let now = clock.now
        if let last = lastPlayed[index], now - last < Self.debounce { return false }
        lastPlayed[index] = now
        return true
    }

    // MARK: - Playback

    /// Plays `sound` now if the engine is running; otherwise starts it and queues the
    /// sound for at most `startDeadline`.
    private func emit(_ sound: Sound) -> Bool {
        if let engine, engine.isRunning {
            schedule(sound, on: engine)
            return true
        }
        warmUp()
        guard starting != nil else { return false }   // no usable output, or backing off
        pendingCounter += 1
        let request = Pending(id: pendingCounter, sound: sound)
        pending = request
        Task { [weak self] in
            try? await Task.sleep(for: Self.startDeadline)
            guard let self, self.pending?.id == request.id else { return }
            self.pending = nil
            self.logger.notice("Sound engine not ready in time; cue skipped")
        }
        return true
    }

    private func schedule(_ sound: Sound, on engine: Engine) {
        let player: AVAudioPlayerNode
        let buffer: AVAudioPCMBuffer
        switch sound {
        case let .cue(cue, pan):
            player = engine.players[cue.index]
            player.pan = min(max(pan, -1), 1)
            buffer = monoBuffers[cue.index]
        case let .whoosh(from, to):
            player = engine.players[SoundCue.whoosh.index]
            buffer = whooshBuffers[whooshNext]
            whooshNext = 1 - whooshNext
            guard let channels = buffer.floatChannelData else { return }
            whooshMono.withUnsafeBufferPointer { mono in
                whooshTravel.withUnsafeBufferPointer { travel in
                    SoundCue.panWhoosh(mono: mono, travel: travel,
                                       from: min(max(from, -1), 1), to: min(max(to, -1), 1),
                                       left: channels[0], right: channels[1])
                }
            }
        }
        // The engine can stop between the caller's check and here (device change); play() on a
        // stopped engine raises an ObjC exception, so re-check at the last moment.
        guard engine.isRunning else { return }
        // The check above can go stale before play() (the engine stops on another thread).
        catchingObjCException("Sound cue schedule") {
            player.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
            if !player.isPlaying { player.play() }
        }
        lastActivity = clock.now
    }

    // MARK: - Rendering

    private func renderIfNeeded() {
        guard monoBuffers.isEmpty else { return }
        let mono = Engine.format(channels: 1)
        let stereo = Engine.format(channels: 2)
        let palette = palette
        for cue in SoundCue.allCases {
            let samples = cue.renderMono(in: palette)
            let buffer = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(samples.count))!
            buffer.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: $0.count) }
            monoBuffers.append(buffer)
            if cue == .whoosh { whooshMono = samples }
        }
        whooshTravel = SoundCue.whooshTravel(in: palette)
        whooshBuffers = (0..<2).map { _ in
            let buffer = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: AVAudioFrameCount(whooshMono.count))!
            buffer.frameLength = AVAudioFrameCount(whooshMono.count)
            return buffer
        }
    }

    // MARK: - Engine lifecycle

    /// Builds and starts an engine on the default output, off the main actor, unless
    /// one is already starting, there is no live default output, or it failed recently.
    private func startInBackground() {
        guard starting == nil else { return }
        let device = AudioHardwareCatalog.defaultOutput()
        guard device != 0, ArrivalCuePlayer.isAlive(device) else { return }
        if let failed, failed.device == device, clock.now - failed.at < Self.retryAfter { return }
        generation += 1
        let generation = generation
        starting = (generation, device)
        let gain = Self.masterGain, start = engineStart
        startQueue.async { [weak self] in
            let engine = Engine.make(masterGain: gain, start: start)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.finishStart(generation, device, engine) }
            }
        }
    }

    private func finishStart(_ generation: UInt64, _ device: AudioDeviceID, _ started: Engine?) {
        guard starting?.generation == generation else {
            // Abandoned by a rebuild while it was starting.
            if let started { startQueue.async { started.stop() } }
            return
        }
        starting = nil
        guard let started else {
            failed = (device, clock.now)
            pending = nil
            logger.error("Sound engine couldn't start on device \(device); not retrying for \(Self.retryAfter)")
            return
        }
        failed = nil
        engine = started
        // The engine stops itself when the output configuration changes (device
        // switched, sample rate changed); rebuild on the new default output.
        started.onConfigurationChange {
            MainActor.assumeIsolated { SoundPlayer.shared.scheduleRebuild() }
        }
        startIdleTimer()
        if let pending {
            self.pending = nil
            schedule(pending.sound, on: started)
        }
    }

    /// Releases the engine (and with it the device). Stopping can wait on the device
    /// too, so it happens off the main actor.
    private func retireEngine() {
        idleTimer?.invalidate()
        idleTimer = nil
        guard let engine else { return }
        self.engine = nil
        engine.removeObserver()
        startQueue.async { engine.stop() }
    }

    /// The default output changed: it gets a fresh start, whatever the old one did.
    private func defaultOutputChanged() {
        failed = nil
        scheduleRebuild()
    }

    /// Coalesces bursts of device notifications into one rebuild.
    private func scheduleRebuild() {
        guard !rebuildPending else { return }
        rebuildPending = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            rebuildPending = false
            let wanted = lastActivity.map { clock.now - $0 < Self.idleShutdown } ?? false
            retireEngine()
            starting = nil
            pending = nil
            if wanted { startInBackground() }
            logger.info("Sound engine rebuilt for new output configuration")
        }
    }

    private func installDefaultOutputListener() {
        guard defaultOutputListener == nil else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let listener: AudioObjectPropertyListenerBlock = { _, _ in
            MainActor.assumeIsolated { SoundPlayer.shared.defaultOutputChanged() }
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        if status == noErr { defaultOutputListener = listener }
    }

    private func startIdleTimer() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated { SoundPlayer.shared.stopIfIdle() }
        }
    }

    private func stopIfIdle() {
        if let lastActivity, clock.now - lastActivity < Self.idleShutdown { return }
        retireEngine()
    }
}

// MARK: - Engine

extension SoundPlayer {
    /// A started engine with one player per cue. Built on the start queue, then used
    /// from the main actor; AVAudioEngine's scheduling calls are thread-safe.
    final class Engine: @unchecked Sendable {
        let players: [AVAudioPlayerNode]
        private let engine: AVAudioEngine
        private var observer: NSObjectProtocol?

        private init(engine: AVAudioEngine, players: [AVAudioPlayerNode]) {
            self.engine = engine
            self.players = players
        }

        var isRunning: Bool { engine.isRunning }

        static func format(channels: AVAudioChannelCount) -> AVAudioFormat {
            AVAudioFormat(standardFormatWithSampleRate: SoundSynthesis.sampleRate, channels: channels)!
        }

        /// Builds an engine on the system default output and starts it with `start`.
        /// May block for as long as the device takes to start; nil on failure.
        static func make(masterGain: Float, start: (AVAudioEngine) throws -> Void) -> Engine? {
            let engine = AVAudioEngine()
            let players = SoundCue.allCases.map { _ in AVAudioPlayerNode() }
            // Graph setup raises (not throws) when the output can't take the format or vanished.
            guard catchingObjCException("Sound engine graph setup", {
                for (cue, player) in zip(SoundCue.allCases, players) {
                    engine.attach(player)
                    engine.connect(player, to: engine.mainMixerNode, format: format(channels: cue == .whoosh ? 2 : 1))
                }
                engine.mainMixerNode.outputVolume = masterGain
                engine.prepare()
            }) else { return nil }
            do {
                try start(engine)
            } catch {
                Logger(subsystem: "com.unlocalhosted.soundsplit", category: "Sound")
                    .error("Sound engine failed to start: \(error.localizedDescription, privacy: .public)")
                return nil
            }
            return Engine(engine: engine, players: players)
        }

        func onConfigurationChange(_ handler: @escaping @Sendable () -> Void) {
            observer = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { _ in handler() }
        }

        func removeObserver() {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
        }

        func stop() {
            for player in players { player.stop() }
            engine.stop()
        }
    }
}

private extension SoundCue {
    /// Position in `allCases`, without touching the array on the play path.
    var index: Int {
        switch self {
        case .tick: 0
        case .latchOn: 1
        case .latchOff: 2
        case .arrive: 3
        case .whoosh: 4
        case .undo: 5
        case .nudge: 6
        }
    }
}
