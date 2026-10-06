import Foundation

/// The arrival ping a destination makes when sound lands on it, played *out of
/// that device* (`SoundPlayer.playArrival(on:kind:)`).
///
/// One family inside the Glass palette, so they read as siblings:
/// - the same voice: the Glass palette's soft FM glass bell, bright for ~10 ms,
///   then a pure tail, with the same 5-cent chorus;
/// - the same gesture: a softer grace note a fourth below, then the landing note;
/// - the same landing pitch class: every cue lands on **D** (the root the whoosh's
///   ping lands on), so any device's ping resolves the whoosh.
///
/// What changes is the object: register (how big it is), decay and room (where it
/// is: on your head, on a desk, across the room) and timbre (how round it is).
enum LandingCue: String, CaseIterable, Sendable {
    /// Close, intimate, high, dry: A6 → D7, no room, the quietest.
    case headphones
    /// Wider and lower with a touch of room: A4 → D5 kalimba, octave bloom, short room.
    case speaker
    /// Round with a gentle shimmer: A4 → D5 on a harmonic (round) bell, a slow
    /// shimmering octave and twelfth above it, a little more air.
    case airPlay
    /// Mid and neutral: A5 → D6, the plain Glass bell, no room.
    case display
    /// Small and polite: a single tiny D6 pip, barely any grace.
    case builtIn

    var duration: Double {
        switch self {
        case .headphones: 0.160
        case .speaker: 0.300
        case .airPlay: 0.320
        case .display: 0.220
        case .builtIn: 0.140
        }
    }

    /// Sample peak before the player's master gain. The melodic cues sit at −3 dBFS;
    /// headphones are right at the ear and the built-in cue is meant to be polite.
    var peakDecibels: Float {
        switch self {
        case .headphones: -8
        case .speaker, .airPlay: -3
        case .display: -4
        case .builtIn: -6
        }
    }

    /// Renders the cue as mono Float32 at 48 kHz. Deterministic.
    func renderMono() -> [Float] {
        typealias S = SoundSynthesis
        typealias P = S.Pitch
        var b = [Float](repeating: 0, count: S.frameCount(seconds: duration))
        /// The Glass palette's bell: inharmonic FM whose brightness fades in ~10 ms.
        func bell(_ at: Double, _ hz: Double, gain: Double, decay: Double, ratio: Double = 3.5,
                  index: Double = 1.1, indexDecay: Double = 0.010, attack: Double = 0.0015,
                  chorus: Double = 5, vibrato: (rate: Double, cents: Double) = (0, 0)) {
            S.render(S.Tone(start: at, pitch: S.constant(hz),
                            timbre: .fm(ratio: ratio, index: index, indexDecay: indexDecay),
                            gain: gain, attack: attack, decay: decay, chorusCents: chorus,
                            vibratoRate: vibrato.rate, vibratoCents: vibrato.cents), into: &b)
        }
        switch self {
        case .headphones:
            // Tiny and close: a quick grace, a short pure landing, no air at all.
            bell(0.000, P.a6, gain: 0.45, decay: 0.022, index: 0.6, indexDecay: 0.004)
            bell(0.028, P.d7, gain: 1.0, decay: 0.040, index: 0.7, indexDecay: 0.005)
        case .speaker:
            // Kalimba (1:5) low in the register, with an octave bloom and a short room.
            bell(0.000, P.a4, gain: 0.55, decay: 0.060, ratio: 5, index: 0.7)
            bell(0.040, P.d5, gain: 1.0, decay: 0.110, ratio: 5, index: 0.8)
            bell(0.040, P.d6, gain: 0.22, decay: 0.070, ratio: 5, index: 0.4)
            S.addRoom(&b, size: 0.55, mix: 0.22)
        case .airPlay:
            // Round: harmonic 1:2 FM with a low index; then the shimmer swells in
            // slowly (soft attack, wide chorus, slow vibrato) an octave and a twelfth up.
            bell(0.000, P.a4, gain: 0.5, decay: 0.065, ratio: 2, index: 0.5, indexDecay: 0.02)
            bell(0.045, P.d5, gain: 1.0, decay: 0.120, ratio: 2, index: 0.6, indexDecay: 0.03)
            bell(0.060, P.d6, gain: 0.20, decay: 0.110, ratio: 2, index: 0.2, attack: 0.025,
                 chorus: 11, vibrato: (5.5, 7))
            bell(0.075, P.a6, gain: 0.10, decay: 0.090, ratio: 2, index: 0.1, attack: 0.030,
                 chorus: 13, vibrato: (6.5, 9))
            S.addRoom(&b, size: 0.75, mix: 0.18)
        case .display:
            bell(0.000, P.a5, gain: 0.55, decay: 0.045)
            bell(0.040, P.d6, gain: 1.0, decay: 0.075)
        case .builtIn:
            // One small pip with the faintest lead-in, like a polite knock.
            bell(0.000, P.a5, gain: 0.18, decay: 0.012, index: 0.4, indexDecay: 0.003)
            bell(0.018, P.d6, gain: 1.0, decay: 0.035, index: 0.5, indexDecay: 0.004)
            S.soften(&b, cutoff: 5_000)
        }
        S.finish(&b, fadeOut: min(0.06, duration * 0.25), peakDecibels: peakDecibels)
        return b
    }
}

extension DeviceKind {
    /// The landing cue for this kind, or `nil` for virtual devices: nobody hears a
    /// loopback or aggregate device directly, and a ping would end up in a
    /// recording or a call. Those arrivals play on the Mac's default output instead.
    var landingCue: LandingCue? {
        switch category {
        case .headphones: .headphones
        case .speaker, .interface: .speaker
        case .airPlay: .airPlay
        case .display: .display
        case .builtIn: .builtIn
        case .virtual: nil
        }
    }
}

extension SoundSynthesis {
    /// A small, mono "touch of room": four early reflections and two short
    /// low-passed feedback combs. `size` (0…1) scales the delays; `mix` is the wet
    /// level. Writes into the buffer's own tail, so leave silence after the notes.
    static func addRoom(_ buffer: inout [Float], size: Double, mix: Double) {
        let dry = buffer
        let taps: [(ms: Double, gain: Double)] = [(7, 0.55), (11.5, 0.42), (17, 0.33), (23.5, 0.25)]
        for tap in taps {
            let offset = frameCount(seconds: tap.ms * size / 1000)
            var lowpass = OnePoleLowpass(cutoff: 3_800)
            for n in offset..<buffer.count {
                buffer[n] += Float(mix * tap.gain * lowpass.process(Double(dry[n - offset])))
            }
        }
        for (ms, feedback) in [(29.7, 0.55), (37.1, 0.5)] {
            let delay = max(1, frameCount(seconds: ms * size / 1000))
            var line = [Double](repeating: 0, count: delay)
            var lowpass = OnePoleLowpass(cutoff: 2_600)
            var index = 0
            for n in buffer.indices {
                let out = line[index]
                line[index] = Double(dry[n]) + feedback * lowpass.process(out)
                buffer[n] += Float(mix * 0.35 * out)
                index = (index + 1) % delay
            }
        }
    }
}
