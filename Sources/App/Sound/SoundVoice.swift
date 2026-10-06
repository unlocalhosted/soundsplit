import Foundation

/// A small additive/FM voice used by the playful palettes. Render-time only.
extension SoundSynthesis {
    /// Pitch over local time (seconds → Hz).
    typealias PitchCurve = (Double) -> Double

    // MARK: - Pitch curves

    static func constant(_ hz: Double) -> PitchCurve { { _ in hz } }

    /// Pitch carried by a spring with the UI's `bounce` damping (0.65): it lands on
    /// `to` with one ~7 % overshoot of the interval, the audible twin of the visual
    /// bounce. `response` is time-scaled for sound (tens of ms, not 0.45 s).
    static func spring(from: Double, to: Double, response: Double, damping: Double = 0.65) -> PitchCurve {
        let cents = 1200 * log2(from / to)
        let w0 = 2 * Double.pi / response
        let root = (1 - damping * damping).squareRoot()
        let wd = w0 * root
        return { t in
            let e = exp(-damping * w0 * t) * (cos(wd * t) + damping / root * sin(wd * t))
            return to * pow(2, cents * e / 1200)
        }
    }

    /// Log-frequency portamento with eased ends, holding `to` after `time`.
    static func glide(from: Double, to: Double, time: Double) -> PitchCurve {
        { t in from * pow(to / from, travel(t / time)) }
    }

    /// A droplet: the cavity shrinks, so pitch rises quickly then settles
    /// (`rise` is a fraction of `hz`; negative values sink instead).
    static func droplet(_ hz: Double, rise: Double, time: Double) -> PitchCurve {
        { t in hz * (1 + rise * (1 - exp(-t / time))) }
    }

    // MARK: - Timbre

    struct Vowel {
        let formants: [(frequency: Double, bandwidth: Double, gain: Double)]
        static let oo = Vowel(formants: [(300, 160, 1), (870, 220, 0.45), (2_240, 320, 0.12)])
        static let oh = Vowel(formants: [(570, 180, 1), (840, 220, 0.6), (2_410, 320, 0.12)])
        static let ah = Vowel(formants: [(730, 200, 1), (1_090, 240, 0.55), (2_440, 320, 0.18)])
        static let ih = Vowel(formants: [(390, 170, 1), (1_990, 260, 0.45), (2_550, 320, 0.25)])
        static let ee = Vowel(formants: [(270, 160, 1), (2_290, 280, 0.5), (3_010, 340, 0.3)])
        /// Closed-mouth hum: strong low resonance, faint upper ones.
        static let mm = Vowel(formants: [(250, 140, 1), (1_100, 300, 0.08), (2_400, 400, 0.03)])

        func weight(at f: Double, blendingTo other: Vowel, by u: Double) -> Double {
            var sum = 0.0
            for i in formants.indices {
                let a = formants[i], b = other.formants[i]
                let centre = a.frequency + (b.frequency - a.frequency) * u
                let width = a.bandwidth + (b.bandwidth - a.bandwidth) * u
                let gain = a.gain + (b.gain - a.gain) * u
                let x = (f - centre) / width
                sum += gain / (1 + x * x)
            }
            return sum
        }
    }

    enum Timbre {
        case sine
        /// Band-limited triangle: the soft, flute-like chiptune voice.
        case triangle(harmonics: Int)
        /// Odd harmonics falling as 1/kʳ — between square (r = 1) and triangle (r = 2).
        case roundedSquare(harmonics: Int, rolloff: Double)
        /// Two-operator FM; the index decays so the strike is bright and the tail pure.
        case fm(ratio: Double, index: Double, indexDecay: Double)
        /// Glottal-ish source shaped by vowel formants, gliding `from` → `to`.
        case vowel(from: Vowel, to: Vowel, glide: Double)
    }

    struct Tone {
        var start: Double
        var pitch: PitchCurve
        var timbre: Timbre = .sine
        var gain: Double = 1
        var attack: Double = 0.002
        var hold: Double = 0
        var decay: Double = 0.05
        /// Two voices ±cents/2 apart for warmth; 0 = single voice.
        var chorusCents: Double = 0
        var vibratoRate: Double = 0
        var vibratoCents: Double = 0
        /// Optional swell envelope (sin² up to `peak`, cos² down to `end`) used by
        /// sweeps; replaces attack/hold/decay when set.
        var swell: (peak: Double, end: Double)? = nil
    }

    static func render(_ tone: Tone, into buffer: inout [Float]) {
        let start = frameCount(seconds: tone.start)
        guard start < buffer.count else { return }
        let detunes: [Double] = tone.chorusCents == 0
            ? [1] : [pow(2, -tone.chorusCents / 2400), pow(2, tone.chorusCents / 2400)]
        let voiceGain = tone.gain / Double(detunes.count).squareRoot()
        for detune in detunes {
            var phase = 0.0
            for n in start..<buffer.count {
                let t = Double(n - start) / sampleRate
                let envelope = amplitude(of: tone, at: t)
                if envelope < 0 { break }
                var f = tone.pitch(t) * detune
                if tone.vibratoCents != 0 {
                    f *= pow(2, tone.vibratoCents / 1200 * sin(2 * Double.pi * tone.vibratoRate * t))
                }
                phase += 2 * Double.pi * f / sampleRate
                buffer[n] += Float(voiceGain * envelope * sample(tone.timbre, phase: phase, frequency: f, t: t))
            }
        }
    }

    /// Envelope at local time `t`; negative once the tone has fully ended.
    private static func amplitude(of tone: Tone, at t: Double) -> Double {
        if let swell = tone.swell {
            if t < swell.peak { return pow(sin(Double.pi / 2 * t / swell.peak), 2) }
            if t < swell.end { return pow(cos(Double.pi / 2 * (t - swell.peak) / (swell.end - swell.peak)), 2.2) }
            return -1
        }
        let rise = raisedCosineRise(t, tone.attack)
        let sustainEnd = tone.attack + tone.hold
        guard t > sustainEnd else { return rise }
        let level = exp(-(t - sustainEnd) / tone.decay)
        return level < 1e-5 ? -1 : level
    }

    private static func sample(_ timbre: Timbre, phase: Double, frequency f: Double, t: Double) -> Double {
        let limit = sampleRate * 0.45
        switch timbre {
        case .sine:
            return sin(phase)
        case .triangle(let harmonics):
            var s = 0.0
            var k = 1
            while k <= harmonics * 2 - 1, Double(k) * f < limit {
                let sign: Double = (k / 2) % 2 == 0 ? 1 : -1
                s += sign * sin(Double(k) * phase) / Double(k * k)
                k += 2
            }
            return s * 0.81
        case .roundedSquare(let harmonics, let rolloff):
            var s = 0.0
            var k = 1
            while k <= harmonics * 2 - 1, Double(k) * f < limit {
                s += sin(Double(k) * phase) / pow(Double(k), rolloff)
                k += 2
            }
            return s * 0.8
        case .fm(let ratio, let index, let indexDecay):
            let i = index * exp(-t / indexDecay)
            return sin(phase + i * sin(ratio * phase))
        case .vowel(let from, let to, let glide):
            let u = travel(t / glide)
            var s = 0.0
            var k = 1
            while Double(k) * f < min(limit, 5_000) {
                let h = Double(k) * f
                s += from.weight(at: h, blendingTo: to, by: u) / Double(k).squareRoot() * sin(Double(k) * phase)
                k += 1
            }
            return s * 0.6
        }
    }

    /// Breathy air that follows a pitch curve: band-passed noise centred on
    /// `pitch × ratio`, shaped by a swell. Adds the "zip" texture to sweeps.
    static func addBreath(
        into buffer: inout [Float], start: Double, pitch: PitchCurve, ratio: Double,
        q: Double, gain: Double, swell: (peak: Double, end: Double), noise: inout NoiseSource
    ) {
        var filter = StateVariableFilter(q: q)
        let first = frameCount(seconds: start)
        let last = min(buffer.count, first + frameCount(seconds: swell.end))
        guard first < last else { return }
        for n in first..<last {
            let t = Double(n - first) / sampleRate
            let envelope = t < swell.peak
                ? pow(sin(Double.pi / 2 * t / swell.peak), 2)
                : pow(cos(Double.pi / 2 * (t - swell.peak) / (swell.end - swell.peak)), 2.2)
            buffer[n] += Float(gain * envelope * filter.bandpass(noise.next(), cutoff: pitch(t) * ratio))
        }
    }

    /// Gentle two-pole low-pass over the whole buffer (rounds off toy edges).
    static func soften(_ buffer: inout [Float], cutoff: Double) {
        var a = OnePoleLowpass(cutoff: cutoff), b = OnePoleLowpass(cutoff: cutoff)
        for n in buffer.indices { buffer[n] = Float(b.process(a.process(Double(buffer[n])))) }
    }
}
