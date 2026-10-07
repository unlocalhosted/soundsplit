import AVFoundation
import AudioToolbox
import CoreAudio
import Synchronization
import os

/// A Float that the main actor writes and the render thread reads, without locks.
final class OnboardingAtomicFloat: Sendable {
    private let bits: Atomic<UInt32>
    init(_ value: Float) { bits = Atomic(value.bitPattern) }
    var value: Float {
        get { Float(bitPattern: bits.load(ordering: .relaxed)) }
        set { bits.store(newValue.bitPattern, ordering: .relaxed) }
    }
}

/// What one output should play. The main actor sets targets; the render thread glides toward
/// them sample by sample (linear ramps of the given length), so no move ever clicks.
final class OnboardingMelodyMix: Sendable {
    /// Per-voice gain, 0 or 1 (which voices this device plays), and how long the move takes.
    let voiceGain = OnboardingMelody.Voice.allCases.map { _ in OnboardingAtomicFloat(0) }
    let voiceRamp = OnboardingAtomicFloat(0.08)
    /// Per-voice volume (scene 3's per-app volume wheel), multiplied into the gain.
    let voiceVolume = OnboardingMelody.Voice.allCases.map { _ in OnboardingAtomicFloat(1) }
    /// Stereo position -1…1 (the stage is the stereo field).
    let pan = OnboardingAtomicFloat(0)
    let panRamp = OnboardingAtomicFloat(0.03)
    /// Carry: low-pass cutoff (Hz) and lift level, ramped over `carryRamp`.
    let cutoff = OnboardingAtomicFloat(18_000)
    let lift = OnboardingAtomicFloat(1)
    let carryRamp = OnboardingAtomicFloat(0.12)
    /// Master (volume × duck × fade) and its ramp.
    let master = OnboardingAtomicFloat(0)
    let masterRamp = OnboardingAtomicFloat(Float(OnboardingMelody.swellIn))
}

/// One `AVAudioEngine` bound to one output device (`kAudioOutputUnitProperty_CurrentDevice`,
/// as `ArrivalCuePlayer.Engine` does), playing the melody through an `AVAudioSourceNode` that
/// reads the pre-rendered score at the shared song position. Built and started off the main
/// actor; every AVFoundation call that can raise is wrapped in `catchingObjCException`.
final class OnboardingMelodyOutput: @unchecked Sendable {
    static let format = AVAudioFormat(standardFormatWithSampleRate: SoundSynthesis.sampleRate, channels: 2)!

    let device: AudioDeviceID?
    let mix = OnboardingMelodyMix()
    private let engine: AVAudioEngine
    private var observer: NSObjectProtocol?

    private init(device: AudioDeviceID?, engine: AVAudioEngine) {
        self.device = device
        self.engine = engine
    }

    var isRunning: Bool { engine.isRunning }

    /// Builds and starts an engine on `device` (nil = system default). May block for as long as
    /// the device takes to start; nil on failure. `songStart` is the host time of the wake.
    static func make(device: AudioDeviceID?, score: OnboardingMelodyScore, songStart: UInt64, masterGain: Float) -> OnboardingMelodyOutput? {
        let logger = Logger(subsystem: "com.unlocalhosted.soundsplit", category: "Sound")
        let engine = AVAudioEngine()
        if let device {
            guard let unit = engine.outputNode.audioUnit else { return nil }
            var id = device
            let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                              &id, UInt32(MemoryLayout<AudioDeviceID>.size))
            guard status == noErr else {
                logger.error("Onboarding melody: binding device \(device) failed (\(status))")
                return nil
            }
        }
        let output = OnboardingMelodyOutput(device: device, engine: engine)
        let renderer = OnboardingMelodyRenderer(score: score, mix: output.mix, songStart: songStart)
        let source = AVAudioSourceNode(format: format) { _, timestamp, frameCount, buffers in
            renderer.render(timestamp: timestamp, frames: Int(frameCount), buffers: buffers)
            return noErr
        }
        guard catchingObjCException("Onboarding melody graph setup", {
            engine.attach(source)
            engine.connect(source, to: engine.mainMixerNode, format: format)
            engine.mainMixerNode.outputVolume = masterGain
            engine.prepare()
        }) else { return nil }
        do {
            try engine.start()
        } catch {
            logger.error("Onboarding melody engine failed to start: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        if let device, ArrivalCuePlayer.Engine.currentDevice(of: engine) != device {
            engine.stop()
            return nil
        }
        // start() can succeed and the engine stop again at once (device asleep, gone or reconfigured).
        guard engine.isRunning else {
            logger.error("Onboarding melody engine stopped right after starting")
            return nil
        }
        return output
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
        catchingObjCException("Onboarding melody stop") { engine.stop() }
    }
}

/// Render-thread state. Touched only by the source node's render block.
final class OnboardingMelodyRenderer: @unchecked Sendable {
    private let score: OnboardingMelodyScore
    private let mix: OnboardingMelodyMix
    private let songStart: UInt64
    private let sampleRate = SoundSynthesis.sampleRate
    private var frame: Int?
    /// Current per-voice gains (3, fixed): no allocation on the render thread.
    private let gains = UnsafeMutablePointer<Float>.allocate(capacity: 3)
    private let targets = UnsafeMutablePointer<Float>.allocate(capacity: 3)
    private var pan: Float
    private var cutoff: Float = 18_000
    private var lift: Float = 1
    private var master: Float = 0
    private var low = (Float(0), Float(0))
    private static let ticksPerSecond: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return 1e9 * Double(info.denom) / Double(info.numer)
    }()

    init(score: OnboardingMelodyScore, mix: OnboardingMelodyMix, songStart: UInt64) {
        self.score = score
        self.mix = mix
        self.songStart = songStart
        for v in 0..<3 { gains[v] = mix.voiceGain[v].value; targets[v] = gains[v] }
        pan = mix.pan.value
    }

    deinit {
        gains.deallocate()
        targets.deallocate()
    }

    func render(timestamp: UnsafePointer<AudioTimeStamp>, frames: Int, buffers: UnsafeMutablePointer<AudioBufferList>) {
        let list = UnsafeMutableAudioBufferListPointer(buffers)
        guard list.count >= 2, let left = list[0].mData?.assumingMemoryBound(to: Float.self),
              let right = list[1].mData?.assumingMemoryBound(to: Float.self) else { return }
        // The song position follows the host clock, so every device plays the same beat; after
        // the first callback it advances sample by sample (re-synced only on a real jump).
        let ts = timestamp.pointee
        if ts.mFlags.contains(.hostTimeValid), ts.mHostTime >= songStart {
            let expected = Int(Double(ts.mHostTime - songStart) / Self.ticksPerSecond * sampleRate)
            if frame == nil || abs(expected - frame!) > Int(sampleRate * 0.05) { frame = expected }
        }
        var n = frame ?? 0
        let sr = Float(sampleRate)
        var anyVoice = false
        for v in 0..<3 {
            targets[v] = mix.voiceGain[v].value * mix.voiceVolume[v].value
            if gains[v] > 0 || targets[v] > 0 { anyVoice = true }
        }
        let voiceStep = 1 / max(1, mix.voiceRamp.value * sr)
        let panTarget = mix.pan.value, panStep = 2 / max(1, mix.panRamp.value * sr)
        let cutoffTarget = mix.cutoff.value, liftTarget = mix.lift.value
        let carrySamples = max(1, mix.carryRamp.value * sr)
        let cutoffStep = abs(cutoffTarget - cutoff) / carrySamples, liftStep = abs(liftTarget - lift) / carrySamples
        let masterTarget = mix.master.value, masterStep = max(abs(masterTarget - master), 0.0001) / max(1, mix.masterRamp.value * sr)
        let silent = (master == 0 && masterTarget == 0) || !anyVoice
        for i in 0..<frames {
            var s: Float = 0
            if !silent {
                for v in 0..<3 {
                    gains[v] = approach(gains[v], targets[v], voiceStep)
                    if gains[v] > 0 { s += score.sample(v, frame: n) * gains[v] }
                }
            }
            master = approach(master, masterTarget, masterStep)
            pan = approach(pan, panTarget, panStep)
            cutoff = approach(cutoff, cutoffTarget, cutoffStep)
            lift = approach(lift, liftTarget, liftStep)
            var x = s * lift * master
            // Carry: two cascaded one-pole low-passes (≈ the prototype's biquad, Q 0.5). Open, they track the input.
            if cutoff < 17_000 {
                let a = 1 - exp(-2 * Float.pi * cutoff / sr)
                low.0 += a * (x - low.0); low.1 += a * (low.0 - low.1)
                x = low.1
            } else {
                low = (x, x)
            }
            let theta = (min(max(pan, -1), 1) + 1) * Float.pi / 4
            left[i] = x * cos(theta)
            right[i] = x * sin(theta)
            n += 1
        }
        frame = n
    }

    @inline(__always)
    private func approach(_ value: Float, _ target: Float, _ step: Float) -> Float {
        value < target ? min(target, value + step) : max(target, value - step)
    }
}
