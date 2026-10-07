import AVFoundation
import CoreAudio
import os

/// Plays the onboarding melody and moves it, voice by voice, between real output devices.
///
/// ```
/// score (pre-rendered voices) ─▶ per-device engine: Σ voice × gain[v] → lift → carry low-pass
///                                                     → master (volume · duck · fade) → pan ─▶ device
/// ```
///
/// - One `OnboardingMelodyOutput` (an `AVAudioEngine` bound to the device) per device that plays
///   a voice; all of them read the same song position from the host clock, so a voice crossfades
///   from one device to another on the beat (80 ms on a drop, 300 ms in scene 4).
/// - Engines are built off the main actor. A device that isn't ready within `bindDeadline`, or
///   fails, plays on the system default output instead (retried after `retryAfter`); when it
///   comes up later, the voice crossfades over to it. A device nobody plays on is released after
///   `idleRelease`.
/// - Muted (the corner toggle), hidden or stopped: no engine runs. The song clock keeps going, so
///   `level(_:)` (the orb's breath) is the real envelope either way.
/// - `stop()` silences within 40 ms and tears every engine down; nothing outlives the window.
@MainActor
final class OnboardingMelodyPlayer {
    typealias Voice = OnboardingMelody.Voice

    static let bindDeadline: Duration = .milliseconds(250)
    static let retryAfter: Duration = .seconds(30)
    static let idleRelease: Duration = .seconds(10)
    static let stopFade: Float = 0.04
    static let duckLevel: Float = 0.45
    static let carryCutoff: Float = 2_200
    static let carryLift: Float = 0.82

    /// A device as the player knows it: its ID, or 0 (`systemDefault`) for the system default output.
    typealias Key = AudioDeviceID
    static let systemDefault: Key = 0

    private let logger = Logger(subsystem: "com.unlocalhosted.soundsplit", category: "Sound")
    private let clock = ContinuousClock()
    private let queue = DispatchQueue(label: "com.unlocalhosted.soundsplit.onboarding-melody", qos: .userInitiated)
    private var score: OnboardingMelodyScore?
    private var rendering: Task<OnboardingMelodyScore, Never>?

    /// Host time of the wake (song time 0), or nil before it.
    private var songStart: UInt64?
    private var outputs: [Key: OnboardingMelodyOutput] = [:]
    private var binding: Set<Key> = []
    private var failedAt: [AudioDeviceID: ContinuousClock.Instant] = [:]
    private var lastUsed: [Key: ContinuousClock.Instant] = [:]
    private var idleTask: Task<Void, Never>?

    /// Where each voice should play, and where it plays right now (a device still binding keeps
    /// the voice where it was).
    private var desired: [Voice: Key] = [:]
    private var effective: [Voice: Key] = [:]
    private var pans: [Key: Float] = [:]
    private var volumes: [Voice: Float] = [:]
    private var carrying = false
    private var heldPan: Float?
    private var ducked = false
    private var fade: Float = 1
    private var fadeRamp = Float(OnboardingMelody.swellIn)

    /// The window's "Play sounds" toggle.
    var isMuted = false {
        didSet {
            guard isMuted != oldValue else { return }
            if isMuted { retireAll(fade: Self.stopFade) } else if isPlaying { ensureEngines() }
        }
    }

    /// The window is hidden or occluded: engines stop; they resume when it's back.
    var isSuspended = false {
        didSet {
            guard isSuspended != oldValue else { return }
            if isSuspended { retireAll(fade: Self.stopFade) } else if isPlaying { fadeRamp = 0.1; ensureEngines() }
        }
    }

    /// Between the wake and `stop()`/the end of `fadeOut`.
    private(set) var isPlaying = false

    nonisolated init() {}

    // MARK: Lifecycle

    /// Renders the score in the background (≈ tens of ms). Cheap to repeat.
    func prepare() {
        guard score == nil, rendering == nil else { return }
        rendering = Task.detached(priority: .userInitiated) { OnboardingMelodyScore() }
    }

    /// The wake: the bell rings and the loop starts, all voices on `device`, swelling in over 600 ms.
    func wake(on device: AudioDevice?) async {
        prepare()
        if score == nil, let rendering { score = await rendering.value }
        songStart = mach_absolute_time()
        isPlaying = true
        fade = 1
        fadeRamp = Float(OnboardingMelody.swellIn)
        for voice in Voice.allCases { desired[voice] = key(device); effective[voice] = key(device) }
        ensureEngines()
    }

    /// Skip, close, finish: silent within 40 ms, then every engine is released.
    func stop() {
        isPlaying = false
        songStart = nil
        volumes = [:]
        desired = [:]
        effective = [:]
        retireAll(fade: Self.stopFade)
    }

    /// Scene 5: the melody fades over `seconds`, then stops.
    func fadeOut(over seconds: Double) {
        guard isPlaying, fade > 0 else { return }
        fade = 0
        fadeRamp = Float(seconds)
        applyMaster()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds + 0.06))
            guard let self, self.fade == 0 else { return }
            self.stop()
        }
    }

    // MARK: Moving the sound

    /// The drop: every voice moves to `device`, crossfaded.
    func move(to device: AudioDevice?, crossfade: Double = 0.08) {
        assign(Dictionary(uniqueKeysWithValues: Voice.allCases.map { ($0, device) }), crossfade: crossfade)
    }

    /// Scene 4: each voice (one app) to its own device.
    func assign(_ map: [Voice: AudioDevice?], crossfade: Double = 0.3) {
        for (voice, device) in map { desired[voice] = key(device) }
        for output in outputs.values { output.mix.voiceRamp.value = Float(crossfade) }
        resolve()
    }

    /// Builds the engine for `device` ahead of a likely drop (orb over it), so the move is instant.
    func prepare(on device: AudioDevice) {
        guard isPlaying, !isMuted, !isSuspended else { return }
        startEngine(key(device))
    }

    /// One voice's volume (one app's volume wheel), ramped over the voice crossfade.
    func setVolume(_ voice: Voice, _ volume: Float, over seconds: Double = 0.8) {
        volumes[voice] = volume
        for output in outputs.values {
            output.mix.voiceRamp.value = Float(seconds)
            output.mix.voiceVolume[voice.rawValue].value = volume
        }
    }

    // MARK: Carry, pan, duck

    /// The sound is in your hand: a little muffled and lower (18 k → 2.2 k, ×0.82 over 120 ms).
    func carry(_ on: Bool) {
        carrying = on
        if !on { heldPan = nil }
        for output in outputs.values { applyCarry(output) }
    }

    /// While held the pan follows the orb across the whole stage (-1 left … 1 right).
    func holdPan(_ pan: Float) {
        heldPan = pan
        for output in outputs.values { output.mix.panRamp.value = 0.03; output.mix.pan.value = pan }
    }

    /// At rest each device sits where it stands on stage (`x` as -1…1, narrowed like the prototype).
    func restPans(_ positions: [(device: AudioDevice?, x: Float)]) {
        pans = Dictionary(positions.map { (key($0.device), $0.x * 0.8 * 0.6) }, uniquingKeysWith: { a, _ in a })
        heldPan = nil
        for (key, output) in outputs {
            output.mix.panRamp.value = 0.12
            output.mix.pan.value = pans[key] ?? 0
        }
    }

    /// While the macOS alert is up the melody ducks to 45%.
    func duck(_ on: Bool) {
        ducked = on
        for output in outputs.values { output.mix.masterRamp.value = 0.15 }
        applyMaster(ramp: false)
    }

    // MARK: Level (the orb's breath)

    /// Song time since the wake, or nil before it.
    var songTime: Double? {
        guard let songStart, isPlaying else { return nil }
        return Double(mach_absolute_time() - songStart) / Self.ticksPerSecond
    }

    /// The voice's (or all voices') RMS now, 0…1, pre-master: it breathes even when muted.
    func level(_ voice: Voice? = nil) -> Double {
        guard let score, let t = songTime else { return 0 }
        let fadeNow: Double = fade == 0 ? 0 : 1
        let voices = voice.map { [$0] } ?? Voice.allCases
        var sum: Double = 0
        for v in voices { let r = Double(score.rms(v, at: t)); sum += r * r }
        return min(1, sum.squareRoot() * 4.5) * fadeNow
    }

    // MARK: Engines

    private func key(_ device: AudioDevice?) -> Key { device?.id ?? Self.systemDefault }

    /// Each voice plays where it wants to once that engine runs; a device that can't bind plays on
    /// the system default; one still binding keeps the voice where it was (the deadline moves it).
    private func resolve() {
        for voice in Voice.allCases {
            guard let want = desired[voice] else { continue }
            if outputs[want]?.isRunning == true {
                effective[voice] = want
            } else if !canBind(want) {
                effective[voice] = Self.systemDefault
            }
        }
        ensureEngines()
    }

    private func ensureEngines() {
        guard isPlaying, !isMuted, !isSuspended, score != nil else { return }
        for key in Set(effective.values).union(desired.values) {
            startEngine(canBind(key) ? key : Self.systemDefault)
        }
        applyVoices()
    }

    private func canBind(_ key: Key) -> Bool {
        guard key != Self.systemDefault else { return true }
        if let failed = failedAt[key], clock.now - failed < Self.retryAfter { return false }
        return ArrivalCuePlayer.isAlive(key)
    }

    private func startEngine(_ key: Key) {
        lastUsed[key] = clock.now
        touch()
        guard let score, let songStart, outputs[key] == nil, !binding.contains(key) else { return }
        guard canBind(key) else { startEngine(Self.systemDefault); return }
        binding.insert(key)
        let gain = OnboardingMelody.masterGain
        let device: AudioDeviceID? = key == Self.systemDefault ? nil : key
        queue.async { [weak self] in
            let output = OnboardingMelodyOutput.make(device: device, score: score, songStart: songStart, masterGain: gain)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.finishBinding(key, output) }
            }
        }
        // A device that isn't up in time: the voice plays on the system default meanwhile.
        if key != Self.systemDefault {
            Task { [weak self] in
                try? await Task.sleep(for: Self.bindDeadline)
                guard let self, self.binding.contains(key) else { return }
                for voice in Voice.allCases where self.desired[voice] == key
                    && self.outputs[self.effective[voice] ?? key]?.isRunning != true {
                    self.effective[voice] = Self.systemDefault
                }
                self.startEngine(Self.systemDefault)
                self.applyVoices()
            }
        }
    }

    private func finishBinding(_ key: Key, _ output: OnboardingMelodyOutput?) {
        binding.remove(key)
        guard let output else {
            if key != Self.systemDefault {
                failedAt[key] = clock.now
                logger.error("Onboarding melody: device \(key) couldn't start; playing on the system default")
            }
            resolve()
            return
        }
        guard isPlaying, !isMuted, !isSuspended else { retire(output, fade: 0); return }
        failedAt[key] = nil
        outputs[key] = output
        logger.notice("Onboarding melody: engine running on \(key == Self.systemDefault ? "the system default" : "device \(key)", privacy: .public)")
        output.mix.voiceRamp.value = 0.08
        for (voice, volume) in volumes { output.mix.voiceVolume[voice.rawValue].value = volume }
        output.mix.masterRamp.value = fadeRamp
        output.mix.pan.value = heldPan ?? pans[key] ?? 0
        applyCarry(output)
        output.onConfigurationChange { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.outputs[key] === output else { return }
                self.outputs[key] = nil
                self.retire(output, fade: 0)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(150))
                    self.resolve()
                }
            }
        }
        resolve()
        applyMaster()
    }

    private func applyVoices() {
        for (key, output) in outputs {
            for voice in Voice.allCases {
                output.mix.voiceGain[voice.rawValue].value = effective[voice] == key ? 1 : 0
            }
        }
    }

    private func applyCarry(_ output: OnboardingMelodyOutput) {
        output.mix.carryRamp.value = carrying ? 0.12 : 0.18
        output.mix.cutoff.value = carrying ? Self.carryCutoff : 18_000
        output.mix.lift.value = carrying ? Self.carryLift : 1
    }

    private func applyMaster(ramp: Bool = true) {
        let level = (ducked ? Self.duckLevel : 1) * fade
        for output in outputs.values {
            if ramp { output.mix.masterRamp.value = fadeRamp }
            output.mix.master.value = level
        }
    }

    private func retireAll(fade: Float) {
        let all = Array(outputs.values)
        if !all.isEmpty { logger.notice("Onboarding melody: stopping \(all.count) engine(s)") }
        outputs = [:]
        binding = []
        for output in all { retire(output, fade: fade) }
        idleTask?.cancel()
        idleTask = nil
    }

    /// Ramps the output silent, then stops it off the main actor.
    private func retire(_ output: OnboardingMelodyOutput, fade: Float) {
        output.removeObserver()
        output.mix.masterRamp.value = max(0.005, fade)
        output.mix.master.value = 0
        let delay = Double(fade) + 0.02
        queue.asyncAfter(deadline: .now() + delay) { output.stop() }
    }

    /// Releases engines no voice has used for `idleRelease` (a pre-bound device the orb only hovered).
    private func touch() {
        guard idleTask == nil else { return }
        idleTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                let used = Set(self.effective.values).union(self.desired.values)
                for (key, output) in self.outputs where !used.contains(key) {
                    if let last = self.lastUsed[key], self.clock.now - last >= Self.idleRelease {
                        self.outputs[key] = nil
                        self.retire(output, fade: 0.02)
                    }
                }
                if self.outputs.isEmpty, self.binding.isEmpty { self.idleTask = nil; return }
            }
        }
    }

    private static let ticksPerSecond: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return 1e9 * Double(info.denom) / Double(info.numer)
    }()
}
