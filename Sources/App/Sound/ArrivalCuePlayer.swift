import AVFoundation
import AudioToolbox
import CoreAudio
import os

/// Plays `LandingCue`s out of a *specific* output device, so the arrival ping is
/// heard where the sound was sent. Owned by `SoundPlayer`, which applies the
/// preference, suppression and debounce rules; this type only does the audio.
///
/// One dedicated `AVAudioEngine` whose output unit is bound to the destination's
/// `AudioDeviceID` (`kAudioOutputUnitProperty_CurrentDevice`). It is built lazily
/// (or ahead of time by `prepare(on:)`), kept while pings keep coming, and released
/// after `idleRelease` so the device — often a Bluetooth headset — can sleep.
///
/// Binding never blocks the main actor: starting a device can take seconds (an
/// HDMI sink whose display is asleep times out after ~10 s), so engines are built
/// on a private queue. A ping waits at most `bindDeadline` for its device; after
/// that — or if binding fails — it plays on the system default output instead, and
/// a device that failed is not retried for `retryAfter`.
///
/// Routing note: SoundSplit never taps its own process, so a ping can't leak into a route.
@MainActor
final class ArrivalCuePlayer {
    enum Output: Equatable, Sendable {
        /// Played by an engine bound to this device.
        case device(AudioDeviceID)
        /// Played on the system default output (fallback, or no device asked for).
        case systemDefault
        /// Waiting for this device's engine to start; plays there, or on the system
        /// default once `bindDeadline` passes.
        case binding(AudioDeviceID)
    }

    static let idleRelease: Duration = .seconds(10)
    static let bindDeadline: Duration = .milliseconds(250)
    static let retryAfter: Duration = .seconds(30)

    private let logger = Logger(subsystem: "com.unlocalhosted.soundsplit", category: "Sound")
    private let clock = ContinuousClock()
    private let masterGain: Float
    private let bindQueue = DispatchQueue(label: "com.unlocalhosted.soundsplit.arrival-bind", qos: .userInitiated)
    private var buffers: [LandingCue: AVAudioPCMBuffer] = [:]

    private var bound: (device: AudioDeviceID, engine: Engine)?
    private var fallback: Engine?
    /// The system-default engine starts on its own queue so a slow bind can't delay it.
    private let fallbackQueue = DispatchQueue(label: "com.unlocalhosted.soundsplit.arrival-fallback", qos: .userInitiated)
    private var fallbackStarting = false
    private var pendingFallback: (cue: LandingCue, playedBack: (@Sendable () -> Void)?, at: ContinuousClock.Instant)?
    /// A ping that couldn't play within this long is dropped: late, it would land out of sync.
    static let fallbackStaleness: Duration = .seconds(1)
    private var binding: AudioDeviceID?
    private var failedAt: [AudioDeviceID: ContinuousClock.Instant] = [:]
    private var pending: Pending?
    private var lastActivity: ContinuousClock.Instant?
    private var idleTask: Task<Void, Never>?

    /// Where the most recent ping actually played.
    private(set) var lastPlayed: Output?

    private struct Pending {
        let id: UInt64
        let cue: LandingCue
        let device: AudioDeviceID
        let playedBack: (@Sendable () -> Void)?
    }
    private var pendingCounter: UInt64 = 0

    init(masterGain: Float) {
        self.masterGain = masterGain
    }

    // MARK: - Public API

    /// Where pings for `device` would play right now, if an engine is ready.
    var output: Output? {
        if let bound { return .device(bound.device) }
        if let binding { return .binding(binding) }
        return fallback == nil ? nil : .systemDefault
    }

    /// Starts binding an engine to `device` in the background unless one is ready,
    /// in flight, or the device failed recently. Never blocks. Call when a
    /// destination is about to be chosen so the first ping is instant.
    func prepare(on device: AudioDeviceID) {
        renderIfNeeded()
        if bound?.device == device || binding == device || recentlyFailed(device) { return }
        binding = device
        let gain = masterGain
        bindQueue.async { [weak self] in
            let engine = Engine.make(boundTo: device, masterGain: gain)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.finishBinding(device, engine) }
            }
        }
        touch()
    }

    /// Plays `cue` on `device` (nil = system default). Returns where it played, or
    /// `.binding` if it will play as soon as the device is ready (within
    /// `bindDeadline`, else on the system default). `playedBack` fires on an audio
    /// thread once the last sample has left the device.
    @discardableResult
    func play(_ cue: LandingCue, on device: AudioDeviceID?,
              playedBack: (@Sendable () -> Void)? = nil) -> Output? {
        renderIfNeeded()
        touch()
        guard let device, !recentlyFailed(device), Self.isAlive(device) else {
            return playOnFallback(cue, playedBack: playedBack)
        }
        if let bound, bound.device == device, bound.engine.isRunning {
            bound.engine.schedule(buffers[cue]!, playedBack: playedBack)
            lastPlayed = .device(device)
            return .device(device)
        }
        prepare(on: device)
        pendingCounter += 1
        let request = Pending(id: pendingCounter, cue: cue, device: device, playedBack: playedBack)
        pending = request
        Task { [weak self] in
            try? await Task.sleep(for: Self.bindDeadline)
            guard let self, self.pending?.id == request.id else { return }
            self.pending = nil
            self.logger.notice("Arrival cue: device \(device) not ready in time; playing on system default")
            self.playOnFallback(request.cue, playedBack: request.playedBack)
        }
        return .binding(device)
    }

    /// Stops and releases every engine (and with them the devices).
    func tearDown() {
        idleTask?.cancel()
        idleTask = nil
        pending = nil
        pendingFallback = nil
        if let bound { retire(bound.engine) }
        if let fallback { retire(fallback) }
        bound = nil
        fallback = nil
    }

    // MARK: - Binding

    private func finishBinding(_ device: AudioDeviceID, _ engine: Engine?) {
        if binding == device { binding = nil }
        guard let engine else {
            failedAt[device] = clock.now
            logger.error("Arrival cue: couldn't start an engine on device \(device)")
            if let pending, pending.device == device {
                self.pending = nil
                playOnFallback(pending.cue, playedBack: pending.playedBack)
            }
            return
        }
        failedAt[device] = nil
        if let bound { retire(bound.engine) }
        bound = (device, engine)
        engine.onConfigurationChange { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let bound = self.bound, bound.engine === engine else { return }
                self.retire(bound.engine)
                self.bound = nil
            }
        }
        if let pending, pending.device == device {
            self.pending = nil
            engine.schedule(buffers[pending.cue]!, playedBack: pending.playedBack)
            lastPlayed = .device(device)
        }
        touch()
    }

    /// Plays on the system default output. Starting that engine can block as long as any device
    /// start (an HDMI sink asleep: ~10 s), so it is built on `fallbackQueue`, never on the main
    /// actor; the cue plays once it's up, unless it is older than `fallbackStaleness` by then.
    @discardableResult
    private func playOnFallback(_ cue: LandingCue, playedBack: (@Sendable () -> Void)?) -> Output? {
        if let fallback, fallback.isRunning {
            fallback.schedule(buffers[cue]!, playedBack: playedBack)
            lastPlayed = .systemDefault
            return .systemDefault
        }
        if let fallback { retire(fallback) }
        fallback = nil
        pendingFallback = (cue, playedBack, clock.now)
        guard !fallbackStarting else { return .systemDefault }
        fallbackStarting = true
        let gain = masterGain
        fallbackQueue.async { [weak self] in
            let engine = Engine.make(boundTo: nil, masterGain: gain)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.finishFallback(engine) }
            }
        }
        return .systemDefault
    }

    private func finishFallback(_ engine: Engine?) {
        fallbackStarting = false
        let request = pendingFallback
        pendingFallback = nil
        guard let engine else {
            logger.error("Arrival cue: the system default output couldn't start; cue skipped")
            return
        }
        fallback = engine
        engine.onConfigurationChange { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let fallback = self.fallback, fallback === engine else { return }
                self.retire(fallback)
                self.fallback = nil
            }
        }
        if let request, clock.now - request.at < Self.fallbackStaleness {
            engine.schedule(buffers[request.cue]!, playedBack: request.playedBack)
            lastPlayed = .systemDefault
        }
        touch()
    }

    /// `kAudioDevicePropertyDeviceIsAlive`: a cheap check so a vanished device
    /// falls back at once instead of waiting out the bind deadline.
    static func isAlive(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var alive: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &alive) == noErr && alive != 0
    }

    private func recentlyFailed(_ device: AudioDeviceID) -> Bool {
        guard let failed = failedAt[device] else { return false }
        return clock.now - failed < Self.retryAfter
    }

    /// Stops an engine off the main actor (a stop can wait on the device too).
    private func retire(_ engine: Engine) {
        engine.removeObserver()
        bindQueue.async { engine.stop() }
    }

    // MARK: - Idle release

    private func touch() {
        lastActivity = clock.now
        guard idleTask == nil else { return }
        idleTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, let last = self.lastActivity else { return }
                if self.clock.now - last >= Self.idleRelease, self.binding == nil {
                    self.idleTask = nil
                    self.tearDown()
                    return
                }
            }
        }
    }

    // MARK: - Buffers

    private func renderIfNeeded() {
        guard buffers.isEmpty else { return }
        for cue in LandingCue.allCases {
            let samples = cue.renderMono()
            let buffer = AVAudioPCMBuffer(pcmFormat: Engine.monoFormat, frameCapacity: AVAudioFrameCount(samples.count))!
            buffer.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: $0.count) }
            buffers[cue] = buffer
        }
    }
}

// MARK: - Engine

extension ArrivalCuePlayer {
    /// One started engine with a single mono player. Built on the bind queue, then
    /// used from the main actor; AVAudioEngine's scheduling calls are thread-safe.
    final class Engine: @unchecked Sendable {
        static let monoFormat = AVAudioFormat(standardFormatWithSampleRate: SoundSynthesis.sampleRate, channels: 1)!

        private let engine: AVAudioEngine
        private let player: AVAudioPlayerNode
        private var observer: NSObjectProtocol?

        private init(engine: AVAudioEngine, player: AVAudioPlayerNode) {
            self.engine = engine
            self.player = player
        }

        var isRunning: Bool { engine.isRunning }

        /// Builds and starts an engine bound to `device` (nil = system default).
        /// May block for as long as the device takes to start; nil on failure.
        static func make(boundTo device: AudioDeviceID?, masterGain: Float) -> Engine? {
            let logger = Logger(subsystem: "com.unlocalhosted.soundsplit", category: "Sound")
            let engine = AVAudioEngine()
            if let device {
                // Bind before anything touches the main mixer, so the mixer→output
                // connection is made in the bound device's format.
                guard let unit = engine.outputNode.audioUnit else { return nil }
                var id = device
                let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                                  kAudioUnitScope_Global, 0, &id,
                                                  UInt32(MemoryLayout<AudioDeviceID>.size))
                guard status == noErr else {
                    logger.error("Arrival cue: binding device \(device) failed (\(status))")
                    return nil
                }
            }
            let player = AVAudioPlayerNode()
            // Graph setup raises (not throws) when the output can't take the format or vanished.
            guard catchingObjCException("Arrival cue graph setup", {
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: monoFormat)
                engine.mainMixerNode.outputVolume = masterGain
                engine.prepare()
            }) else { return nil }
            do {
                try engine.start()
            } catch {
                logger.error("Arrival cue engine failed to start: \(error.localizedDescription, privacy: .public)")
                return nil
            }
            if let device, currentDevice(of: engine) != device {
                engine.stop()
                return nil
            }
            // start() can succeed and the engine stop again at once (device asleep, gone or
            // reconfigured); play() on a stopped engine raises an ObjC exception and aborts.
            guard engine.isRunning else {
                logger.error("Arrival cue engine stopped right after starting")
                return nil
            }
            // isRunning above can still go stale before play() (the stop happens on another thread).
            guard catchingObjCException("Arrival cue play", { player.play() }) else {
                engine.stop()
                return nil
            }
            return Engine(engine: engine, player: player)
        }

        func schedule(_ buffer: AVAudioPCMBuffer, playedBack: (@Sendable () -> Void)?) {
            catchingObjCException("Arrival cue schedule") {
                player.scheduleBuffer(buffer, at: nil, options: .interrupts, completionCallbackType: .dataPlayedBack) { _ in
                    playedBack?()
                }
                if !player.isPlaying, engine.isRunning { player.play() }
            }
        }

        /// Device gone, sample rate changed, …: the engine has stopped itself.
        func onConfigurationChange(_ handler: @escaping @Sendable () -> Void) {
            observer = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { _ in handler() }
        }

        func removeObserver() {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
        }

        func stop() {
            player.stop()
            engine.stop()
        }

        /// The device the engine's output unit is actually bound to.
        static func currentDevice(of engine: AVAudioEngine) -> AudioDeviceID? {
            guard let unit = engine.outputNode.audioUnit else { return nil }
            var id = AudioDeviceID(0)
            var size = UInt32(MemoryLayout<AudioDeviceID>.size)
            let status = AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                              kAudioUnitScope_Global, 0, &id, &size)
            return status == noErr ? id : nil
        }
    }
}
