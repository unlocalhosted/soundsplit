import Foundation

/// SoundSplit's own melody for the first run ("Hold a sound in your hand",
/// prototype/onboarding-v2/index.html §4). SoundSplit plays it itself, so it needs no
/// permission: the user hears a sound move between devices before macOS asks for anything.
///
/// The score, voices and timing are copied from the prototype's `MELODY`/`VOICE` tables:
/// two 16-step phrases of eighth notes at 100 bpm (a 9.6 s loop), D major pentatonic, three
/// voices (tune, bass, sparkle) in the Glass palette (inharmonic 1:3.5 FM whose brightness
/// fades in ~10 ms, plus a 5.4× kalimba tine on the tune). Web Audio rendered it live with a
/// lookahead scheduler; here each voice is rendered once into PCM (`OnboardingMelodyScore`)
/// and played sample-exactly by `OnboardingMelodyPlayer`, so nothing synthesizes on the audio thread.
enum OnboardingMelody {
    /// The three voices. In scene 4 each one is an app, carried to its own device.
    enum Voice: Int, CaseIterable, Sendable {
        case melody, bass, sparkle
    }

    static let tempo = 100.0
    /// One eighth note.
    static var stepDuration: Double { 60 / tempo / 2 }
    static let steps = 32
    static var loopDuration: Double { Double(steps) * stepDuration }
    /// The wake bell rings at once; the loop starts on the next beat (prototype `startLoop(0.3)`).
    static let bellAt = 0.01
    static let loopStart = 0.30
    /// The master swells in, never a jolt (prototype `wake`: 600 ms ramp).
    static let swellIn = 0.60

    typealias Note = (pitch: Double, velocity: Double)

    private static let D3 = midi(50), A3 = midi(57), B3 = midi(59)
    private static let A4 = midi(69), B4 = midi(71)
    private static let D5 = midi(74), E5 = midi(76), Fs5 = midi(78), A5 = midi(81), B5 = midi(83)
    private static let D6 = midi(86), Fs6 = midi(90)

    static func midi(_ n: Int) -> Double { 440 * pow(2, Double(n - 69) / 12) }

    /// Phrase A, then A′ (same opening, answering ending). Exactly the prototype's MELODY.
    static let score: [Voice: [Note?]] = [
        .melody: [(D5, 0.9), nil, (Fs5, 0.6), (A4, 0.55), (E5, 0.7), nil, (A5, 0.6), (Fs5, 0.55),
                  (B4, 0.85), nil, (D5, 0.6), (E5, 0.6), (A4, 0.7), nil, (E5, 0.55), nil,
                  (D5, 0.85), nil, (Fs5, 0.6), (A4, 0.5), (E5, 0.65), nil, (B5, 0.55), (A5, 0.5),
                  (Fs5, 0.75), nil, (E5, 0.55), (D5, 0.6), (D5, 0.7), nil, nil, nil],
        .bass: [(D3, 1), nil, nil, nil, nil, nil, nil, nil, (B3, 0.9), nil, nil, nil, (A3, 0.8), nil, nil, nil,
                (D3, 1), nil, nil, nil, nil, nil, nil, nil, (B3, 0.85), nil, nil, nil, (A3, 0.75), nil, (D3, 0.6), nil],
        .sparkle: [nil, nil, nil, nil, nil, nil, (D6, 0.8), nil, nil, nil, nil, nil, nil, nil, (A5, 0.7), (Fs6, 0.45),
                   nil, nil, nil, nil, nil, nil, (A5, 0.7), nil, nil, nil, nil, nil, (D6, 0.6), nil, nil, nil],
    ]

    /// Glass voice parameters (prototype VOICE). `gain` is the peak per unit velocity.
    struct VoiceParams: Sendable {
        let gain: Double, attack: Double, decay: Double
        let ratio: Double, index: Double, floor: Double, indexDecay: Double
        let tine: (ratio: Double, gain: Double, decay: Double)?
    }

    static func params(_ voice: Voice) -> VoiceParams {
        switch voice {
        case .melody: VoiceParams(gain: 0.20, attack: 0.004, decay: 0.55, ratio: 3.5, index: 1.0, floor: 0.06, indexDecay: 0.012,
                                  tine: (5.4, 0.05, 0.045))
        case .bass: VoiceParams(gain: 0.20, attack: 0.030, decay: 1.10, ratio: 1.0, index: 0.35, floor: 0.10, indexDecay: 0.20, tine: nil)
        case .sparkle: VoiceParams(gain: 0.065, attack: 0.002, decay: 0.38, ratio: 3.5, index: 0.7, floor: 0.05, indexDecay: 0.008, tine: nil)
        }
    }

    /// The wake bell: D6 on the tune's voice at velocity 1.1 (prototype `strike('melody', D6, …, 1.1)`).
    static let bell: Note = (D6, 1.1)

    // MARK: Level

    /// The prototype's master, 0.18, on voices peaking around 0.2: the same absolute level the owner
    /// heard (the mix peaks near -21 dBFS), so it sits under SoundPlayer's cue master (0.25) and the
    /// landing chimes stay on top of it.
    static let masterGain: Float = 0.18

    // MARK: Rendering

    /// Adds one Glass strike (prototype `strike`): linear attack to `velocity × gain`, then an
    /// exponential tail with time constant `decay`; FM depth falls from `f × index` toward
    /// `f × index × floor` with time constant `indexDecay`; optional kalimba tine.
    static func strike(_ voice: Voice, frequency f: Double, velocity: Double, at start: Double,
                       into buffer: inout [Float], wrap: Bool) {
        let p = params(voice)
        let sr = SoundSynthesis.sampleRate
        let first = Int((start * sr).rounded())
        let peak = velocity * p.gain
        let length = Int(((p.attack + p.decay * 7) * sr).rounded())
        let count = buffer.count
        var carrier = 0.0, modulator = 0.0
        let modStep = 2 * Double.pi * f * p.ratio / sr
        for i in 0..<length {
            var n = first + i
            if n >= count { if wrap { n -= count } else { break } }
            let t = Double(i) / sr
            let env = t < p.attack ? peak * t / p.attack : peak * exp(-(t - p.attack) / p.decay)
            let depth = f * p.index * (p.floor + (1 - p.floor) * exp(-t / p.indexDecay))
            buffer[n] += Float(env * sin(carrier))
            carrier += 2 * Double.pi * (f + depth * sin(modulator)) / sr
            modulator += modStep
        }
        guard let tine = p.tine else { return }
        let tineLength = Int((tine.decay * 9 * sr).rounded())
        let tinePeak = peak * tine.gain
        let tineStep = 2 * Double.pi * f * tine.ratio / sr
        var phase = 0.0
        for i in 0..<tineLength {
            var n = first + i
            if n >= count { if wrap { n -= count } else { break } }
            let t = Double(i) / sr
            let env = t < 0.002 ? tinePeak * t / 0.002 : tinePeak * exp(-(t - 0.002) / tine.decay)
            buffer[n] += Float(env * sin(phase))
            phase += tineStep
        }
    }
}

/// The rendered melody: per voice, the opening (wake bell + first pass, tails included) and the
/// seamless loop (every later pass, with the previous pass's tails wrapped into its start), plus
/// a 10 ms RMS envelope of each so the orb breathes with the real sound even when muted.
final class OnboardingMelodyScore: Sendable {
    static let envelopeBlock = 480   // 10 ms at 48 kHz

    /// `opening[v]` covers song time 0 ..< `loopStart + loopDuration`.
    let opening: [[Float]]
    /// `loop[v]` repeats from song time `loopStart + loopDuration`.
    let loop: [[Float]]
    let openingRMS: [[Float]]
    let loopRMS: [[Float]]
    let openingFrames: Int
    let loopFrames: Int

    init() {
        typealias M = OnboardingMelody
        let sr = SoundSynthesis.sampleRate
        let loopFrames = Int((M.loopDuration * sr).rounded())
        let openingFrames = Int(((M.loopStart + M.loopDuration) * sr).rounded())
        var opening: [[Float]] = []
        var loop: [[Float]] = []
        for voice in M.Voice.allCases {
            var first = [Float](repeating: 0, count: openingFrames)
            var again = [Float](repeating: 0, count: loopFrames)
            if voice == .melody {
                M.strike(.melody, frequency: M.bell.pitch, velocity: M.bell.velocity, at: M.bellAt, into: &first, wrap: false)
            }
            for (step, note) in (M.score[voice] ?? []).enumerated() {
                guard let note else { continue }
                let at = Double(step) * M.stepDuration
                M.strike(voice, frequency: note.pitch, velocity: note.velocity, at: M.loopStart + at, into: &first, wrap: false)
                M.strike(voice, frequency: note.pitch, velocity: note.velocity, at: at, into: &again, wrap: true)
            }
            opening.append(first)
            loop.append(again)
        }
        self.opening = opening
        self.loop = loop
        self.openingFrames = openingFrames
        self.loopFrames = loopFrames
        openingRMS = opening.map(Self.envelope)
        loopRMS = loop.map(Self.envelope)
    }

    /// The voice's sample at song frame `n` (0 = the wake).
    @inline(__always)
    func sample(_ voice: Int, frame n: Int) -> Float {
        if n < 0 { return 0 }
        if n < openingFrames { return opening[voice][n] }
        return loop[voice][(n - openingFrames) % loopFrames]
    }

    /// RMS of the voice around song time `t` (pre-master, 0 before the wake).
    func rms(_ voice: OnboardingMelody.Voice, at t: Double) -> Float {
        let n = Int(t * SoundSynthesis.sampleRate)
        guard n >= 0 else { return 0 }
        if n < openingFrames { return openingRMS[voice.rawValue][min(n / Self.envelopeBlock, openingRMS[voice.rawValue].count - 1)] }
        let i = ((n - openingFrames) % loopFrames) / Self.envelopeBlock
        return loopRMS[voice.rawValue][min(i, loopRMS[voice.rawValue].count - 1)]
    }

    private static func envelope(_ samples: [Float]) -> [Float] {
        stride(from: 0, to: samples.count, by: envelopeBlock).map { start in
            let end = min(samples.count, start + envelopeBlock)
            var sum: Float = 0
            for i in start..<end { sum += samples[i] * samples[i] }
            return (sum / Float(end - start)).squareRoot()
        }
    }
}
