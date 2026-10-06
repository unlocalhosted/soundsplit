import Foundation

/// Sound-design directions for the same seven cues. All share the D major
/// pentatonic, rising pitch for positive actions, spring pitch overshoot that
/// mirrors the UI's `bounce`, and tails under 250 ms (the whoosh excepted).
enum SoundPalette: String, CaseIterable, Sendable {
    /// Struck marimba, the original quiet set.
    case wood
    /// Liquid pops and droplets: pitch-swept sine blips.
    case bubble
    /// FM glass chimes / kalimba: sparkly but soft.
    case glass
    /// Rounded triangle/square blips with portamento slides.
    case toy
    /// A tiny wordless voice: formant "bwip", "ba-dee", "wheee", "hm?".
    case voice

    static let `default`: SoundPalette = .glass

    var displayName: String {
        switch self {
        case .wood: "Wood"
        case .bubble: "Bubble"
        case .glass: "Glass"
        case .toy: "Toy"
        case .voice: "Little voice"
        }
    }

    func duration(of cue: SoundCue) -> Double {
        switch (self, cue) {
        case (.wood, .tick): 0.008
        case (.wood, .latchOn): 0.120
        case (.wood, .latchOff): 0.100
        case (.wood, .arrive): 0.180
        case (.wood, .whoosh): 0.350
        case (.wood, .undo): 0.180
        case (.wood, .nudge): 0.150

        case (.bubble, .tick): 0.022
        case (.bubble, .latchOn): 0.170
        case (.bubble, .latchOff): 0.150
        case (.bubble, .arrive): 0.230
        case (.bubble, .whoosh): 0.390
        case (.bubble, .undo): 0.220
        case (.bubble, .nudge): 0.180

        case (.glass, .tick): 0.020
        case (.glass, .latchOn): 0.210
        case (.glass, .latchOff): 0.170
        case (.glass, .arrive): 0.250
        case (.glass, .whoosh): 0.400
        case (.glass, .undo): 0.240
        case (.glass, .nudge): 0.190

        case (.toy, .tick): 0.018
        case (.toy, .latchOn): 0.180
        case (.toy, .latchOff): 0.150
        case (.toy, .arrive): 0.230
        case (.toy, .whoosh): 0.390
        case (.toy, .undo): 0.220
        case (.toy, .nudge): 0.190

        case (.voice, .tick): 0.020
        case (.voice, .latchOn): 0.180
        case (.voice, .latchOff): 0.160
        case (.voice, .arrive): 0.240
        case (.voice, .whoosh): 0.400
        case (.voice, .undo): 0.230
        case (.voice, .nudge): 0.210
        }
    }

    /// When the whoosh lands (its pan reaches the destination and, for the
    /// playful sets, the arrival "plip" sounds).
    var whooshLanding: Double { self == .wood ? 0.350 : 0.300 }

    /// Level trim so palettes feel equally loud despite different crest factors.
    var trimDecibels: Float {
        switch self {
        case .wood, .bubble, .glass, .voice: 0
        case .toy: -3.5
        }
    }

    /// Renders `cue` for the playful palettes (wood keeps its own renderer).
    func render(_ cue: SoundCue, into buffer: inout [Float], noise: inout SoundSynthesis.NoiseSource) {
        switch self {
        case .wood: break
        case .bubble: Self.bubble(cue, &buffer, &noise)
        case .glass: Self.glass(cue, &buffer, &noise)
        case .toy: Self.toy(cue, &buffer, &noise)
        case .voice: Self.voice(cue, &buffer, &noise)
        }
    }

    // MARK: - A. Bubble

    private static func bubble(_ cue: SoundCue, _ b: inout [Float], _ noise: inout SoundSynthesis.NoiseSource) {
        typealias S = SoundSynthesis
        typealias P = S.Pitch
        func drop(_ at: Double, _ hz: Double, rise: Double, decay: Double, gain: Double, riseTime: Double = 0.016) {
            S.render(S.Tone(start: at, pitch: S.droplet(hz, rise: rise, time: riseTime), gain: gain,
                            attack: 0.0012, decay: decay, chorusCents: 6), into: &b)
        }
        switch cue {
        case .tick:
            // A single tiny droplet.
            S.render(S.Tone(start: 0, pitch: S.droplet(P.fs6, rise: 0.189, time: 0.004),
                            attack: 0.0006, decay: 0.006), into: &b)
        case .latchOn:
            // "bl-oop": two droplets, the second rising almost to the octave.
            drop(0.000, P.d5, rise: 0.26, decay: 0.030, gain: 0.6)
            drop(0.050, P.a5, rise: 0.335, decay: 0.050, gain: 1.0)
        case .latchOff:
            // Same pair, sinking: the bubble settles rather than pops.
            drop(0.000, P.a5, rise: 0.1225, decay: 0.028, gain: 0.7)
            drop(0.045, P.fs5, rise: -0.2063, decay: 0.045, gain: 0.85, riseTime: 0.025)
        case .arrive:
            // Three bubbles rising through the triad, a little droplet on top.
            drop(0.000, P.d5, rise: 0.1225, decay: 0.030, gain: 0.55)
            drop(0.045, P.fs5, rise: 0.189, decay: 0.035, gain: 0.7)
            drop(0.090, P.a5, rise: 0.335, decay: 0.060, gain: 1.0)
            drop(0.140, P.d6, rise: 0.26, decay: 0.030, gain: 0.3)
        case .whoosh:
            // A liquid swoop up two octaves with a faint gurgle, then a "plip".
            let swoop = S.glide(from: P.d4, to: P.d6, time: 0.30)
            S.render(S.Tone(start: 0, pitch: swoop, gain: 0.8, chorusCents: 10,
                            vibratoRate: 26, vibratoCents: 35, swell: (0.21, 0.30)), into: &b)
            S.addBreath(into: &b, start: 0, pitch: swoop, ratio: 2, q: 2.2, gain: 0.35,
                        swell: (0.20, 0.30), noise: &noise)
            drop(0.300, P.a5, rise: 0.335, decay: 0.028, gain: 0.75, riseTime: 0.010)
        case .undo:
            // Rewind (quick sinking glide), then a rising droplet: put back.
            S.render(S.Tone(start: 0, pitch: S.glide(from: P.a5, to: P.d5, time: 0.060), gain: 0.45,
                            attack: 0.002, hold: 0.04, decay: 0.020, chorusCents: 6), into: &b)
            drop(0.085, P.a5, rise: 0.335, decay: 0.050, gain: 1.0)
        case .nudge:
            // A low "blub" that sinks a fourth: gentle, not wrong-buzzer.
            S.render(S.Tone(start: 0, pitch: S.spring(from: P.d4, to: P.a3, response: 0.09),
                            attack: 0.003, hold: 0.02, decay: 0.05, chorusCents: 8), into: &b)
            S.soften(&b, cutoff: 1_200)
        }
    }

    // MARK: - B. Glass & bell

    private static func glass(_ cue: SoundCue, _ b: inout [Float], _ noise: inout SoundSynthesis.NoiseSource) {
        typealias S = SoundSynthesis
        typealias P = S.Pitch
        /// Soft glass: inharmonic 1:3.5 FM whose brightness fades in ~10 ms.
        func bell(_ at: Double, _ hz: Double, gain: Double, decay: Double,
                  ratio: Double = 3.5, index: Double = 1.1, indexDecay: Double = 0.010) {
            S.render(S.Tone(start: at, pitch: S.constant(hz),
                            timbre: .fm(ratio: ratio, index: index, indexDecay: indexDecay),
                            gain: gain, attack: 0.0015, decay: decay, chorusCents: 5), into: &b)
        }
        switch cue {
        case .tick:
            bell(0, P.d7, gain: 1, decay: 0.005, index: 0.7, indexDecay: 0.003)
        case .latchOn:
            bell(0.000, P.d5, gain: 0.55, decay: 0.055)
            bell(0.045, P.a5, gain: 1.0, decay: 0.085)
            bell(0.045, P.d6, gain: 0.16, decay: 0.060, ratio: 2, index: 0.4)
        case .latchOff:
            bell(0.000, P.a5, gain: 0.6, decay: 0.045, index: 0.8)
            bell(0.040, P.d5, gain: 0.85, decay: 0.065, index: 0.7)
        case .arrive:
            // A rolled kalimba chord, D–F♯–A–D.
            bell(0.000, P.d5, gain: 0.45, decay: 0.07, ratio: 5, index: 0.6)
            bell(0.030, P.fs5, gain: 0.55, decay: 0.08, ratio: 5, index: 0.6)
            bell(0.060, P.a5, gain: 0.7, decay: 0.09, ratio: 5, index: 0.6)
            bell(0.090, P.d6, gain: 0.9, decay: 0.10, ratio: 5, index: 0.6)
        case .whoosh:
            // A glassy rub sweeping up (harmonic FM gives "zhwip"), then a soft ping.
            let swoop = S.glide(from: P.a4, to: P.a6, time: 0.30)
            S.render(S.Tone(start: 0, pitch: swoop, timbre: .fm(ratio: 2, index: 1.6, indexDecay: 10),
                            gain: 0.55, chorusCents: 12, swell: (0.20, 0.30)), into: &b)
            S.addBreath(into: &b, start: 0, pitch: swoop, ratio: 3, q: 3, gain: 0.25,
                        swell: (0.22, 0.30), noise: &noise)
            bell(0.300, P.d6, gain: 0.7, decay: 0.040, index: 0.5)
        case .undo:
            // Rewind glint gliding down, then a warm major-third dyad.
            S.render(S.Tone(start: 0, pitch: S.glide(from: P.d6, to: P.d5, time: 0.070),
                            timbre: .fm(ratio: 2, index: 0.5, indexDecay: 0.05),
                            gain: 0.4, attack: 0.003, hold: 0.05, decay: 0.02, chorusCents: 6), into: &b)
            bell(0.090, P.fs5, gain: 0.6, decay: 0.085)
            bell(0.090, P.a5, gain: 0.75, decay: 0.085)
        case .nudge:
            // Two dull glass "dun-dun"s, a fifth down.
            bell(0.000, P.d4, gain: 1.0, decay: 0.045, ratio: 1.4, index: 0.6, indexDecay: 0.02)
            bell(0.075, P.a3, gain: 0.65, decay: 0.050, ratio: 1.4, index: 0.5, indexDecay: 0.02)
            S.soften(&b, cutoff: 1_300)
        }
    }

    // MARK: - C. Toy synth

    private static func toy(_ cue: SoundCue, _ b: inout [Float], _ noise: inout SoundSynthesis.NoiseSource) {
        typealias S = SoundSynthesis
        typealias P = S.Pitch
        let warm = S.Timbre.roundedSquare(harmonics: 6, rolloff: 1.6)
        func blip(_ at: Double, _ pitch: @escaping S.PitchCurve, gain: Double = 1, hold: Double, decay: Double,
                  timbre: S.Timbre? = nil, vibrato: Double = 0) {
            S.render(S.Tone(start: at, pitch: pitch, timbre: timbre ?? warm, gain: gain,
                            attack: 0.003, hold: hold, decay: decay, chorusCents: 7,
                            vibratoRate: 7, vibratoCents: vibrato), into: &b)
        }
        switch cue {
        case .tick:
            blip(0, S.constant(P.a6), hold: 0.002, decay: 0.004, timbre: .triangle(harmonics: 3))
        case .latchOn:
            // "bwoop!": portamento up a fifth with a springy overshoot.
            blip(0, S.spring(from: P.d5, to: P.a5, response: 0.07), hold: 0.06, decay: 0.045)
        case .latchOff:
            blip(0, S.spring(from: P.a5, to: P.d5, response: 0.06), gain: 0.9, hold: 0.035, decay: 0.040)
        case .arrive:
            // A soft "coin": up a fourth, second note held with a little vibrato.
            blip(0.000, S.constant(P.a5), gain: 0.75, hold: 0.035, decay: 0.020)
            blip(0.055, S.spring(from: P.b5, to: P.d6, response: 0.05), hold: 0.05, decay: 0.06, vibrato: 14)
        case .whoosh:
            // Slide-whistle zip up two octaves with fast vibrato, then a "plip".
            let swoop = S.glide(from: P.d4, to: P.d6, time: 0.30)
            S.render(S.Tone(start: 0, pitch: swoop, timbre: .triangle(harmonics: 5), gain: 0.85,
                            chorusCents: 9, vibratoRate: 11, vibratoCents: 30, swell: (0.20, 0.30)), into: &b)
            S.addBreath(into: &b, start: 0, pitch: swoop, ratio: 2, q: 2, gain: 0.2,
                        swell: (0.20, 0.30), noise: &noise)
            blip(0.300, S.spring(from: P.d6, to: P.a6, response: 0.03), gain: 0.55, hold: 0.008, decay: 0.022,
                 timbre: .triangle(harmonics: 3))
        case .undo:
            // Quick downward run (rewind), then a bright confirming blip.
            blip(0.000, S.constant(P.d6), gain: 0.4, hold: 0.012, decay: 0.010)
            blip(0.028, S.constant(P.a5), gain: 0.45, hold: 0.012, decay: 0.010)
            blip(0.056, S.constant(P.fs5), gain: 0.5, hold: 0.012, decay: 0.012)
            blip(0.095, S.spring(from: P.fs5, to: P.a5, response: 0.05), hold: 0.04, decay: 0.05)
        case .nudge:
            // A soft "uh-oh", down a major third.
            blip(0.000, S.constant(P.fs4), hold: 0.045, decay: 0.03, timbre: .triangle(harmonics: 3))
            blip(0.090, S.constant(P.d4), gain: 0.9, hold: 0.035, decay: 0.05, timbre: .triangle(harmonics: 3))
        }
        S.soften(&b, cutoff: cue == .nudge ? 1_200 : 4_500)
    }

    // MARK: - D. Little voice (wildcard)

    /// SoundSplit moves *sound*; giving the cues a tiny wordless voice makes each
    /// jump feel like something alive hopping from speaker to speaker.
    private static func voice(_ cue: SoundCue, _ b: inout [Float], _ noise: inout SoundSynthesis.NoiseSource) {
        typealias S = SoundSynthesis
        typealias P = S.Pitch
        typealias V = S.Vowel
        func say(_ at: Double, _ pitch: @escaping S.PitchCurve, _ from: V, _ to: V, glide: Double,
                 gain: Double = 1, hold: Double, decay: Double, vibrato: Double = 0) {
            S.render(S.Tone(start: at, pitch: pitch, timbre: .vowel(from: from, to: to, glide: glide),
                            gain: gain, attack: 0.005, hold: hold, decay: decay, chorusCents: 6,
                            vibratoRate: 6.5, vibratoCents: vibrato), into: &b)
        }
        switch cue {
        case .tick:
            say(0, S.constant(P.a5), .ih, .ih, glide: 1, hold: 0.002, decay: 0.005)
        case .latchOn:
            // "bwip!"
            say(0, S.spring(from: P.d5, to: P.a5, response: 0.07), .oo, .ee, glide: 0.06, hold: 0.045, decay: 0.045)
        case .latchOff:
            // "bwoo."
            say(0, S.spring(from: P.a5, to: P.d5, response: 0.07), .ee, .oo, glide: 0.06,
                gain: 0.9, hold: 0.035, decay: 0.045)
        case .arrive:
            // "ba-dee!"
            say(0.000, S.constant(P.d5), .ah, .ah, glide: 1, gain: 0.8, hold: 0.03, decay: 0.025)
            say(0.070, S.spring(from: P.fs5, to: P.a5, response: 0.06), .ih, .ee, glide: 0.04,
                hold: 0.045, decay: 0.06, vibrato: 18)
        case .whoosh:
            // "wheee" sliding up two octaves on a breath, landing with a little "p".
            let swoop = S.glide(from: P.d4, to: P.d6, time: 0.30)
            S.render(S.Tone(start: 0, pitch: swoop, timbre: .vowel(from: .oo, to: .ee, glide: 0.28),
                            gain: 0.8, chorusCents: 10, vibratoRate: 7, vibratoCents: 20,
                            swell: (0.20, 0.30)), into: &b)
            S.addBreath(into: &b, start: 0, pitch: swoop, ratio: 2.5, q: 1.6, gain: 0.3,
                        swell: (0.18, 0.30), noise: &noise)
            say(0.300, S.spring(from: P.a5, to: P.d6, response: 0.03), .oo, .ee, glide: 0.015,
                gain: 0.6, hold: 0.008, decay: 0.022)
        case .undo:
            // "wup-da": a falling "wuh" (rewind), then a bright "da".
            say(0.000, S.glide(from: P.a5, to: P.d5, time: 0.06), .oh, .oo, glide: 0.06,
                gain: 0.55, hold: 0.04, decay: 0.02)
            say(0.085, S.spring(from: P.fs5, to: P.a5, response: 0.05), .ah, .ah, glide: 1,
                hold: 0.04, decay: 0.055)
        case .nudge:
            // "hm?": a closed-mouth hum that lifts at the end, like a gentle question.
            let hum: S.PitchCurve = { t in t < 0.07 ? P.d4 : S.glide(from: P.d4, to: P.fs4, time: 0.06)(t - 0.07) }
            say(0, hum, .mm, .mm, glide: 1, hold: 0.10, decay: 0.045)
            S.soften(&b, cutoff: 1_400)
        }
    }
}
