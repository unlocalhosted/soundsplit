import Foundation

/// Pure, allocation-at-render-time-only DSP used to build SoundSplit's cues.
/// Nothing here runs on the audio thread; cues are rendered once into buffers.
enum SoundSynthesis {
    static let sampleRate: Double = 48_000

    /// Equal-tempered pitches around the D root (A4 = 440 Hz).
    /// The playful palettes stay on the D major pentatonic (D E F♯ A B), so any
    /// two cues heard back to back are consonant.
    enum Pitch {
        static let d3 = 146.832
        static let a3 = 220.000
        static let d4 = 293.665
        static let fs4 = 369.994
        static let a4 = 440.000
        static let d5 = 587.330
        static let e5 = 659.255
        static let f5 = 698.456
        static let fs5 = 739.989
        static let a5 = 880.000
        static let b5 = 987.767
        static let d6 = 1_174.659
        static let fs6 = 1_479.978
        static let a6 = 1_760.000
        static let d7 = 2_349.318
    }

    /// One inharmonic mode of a struck bar: frequency ratio to the fundamental,
    /// relative amplitude, and decay time as a fraction of the note's decay.
    struct Partial {
        let ratio: Double
        let amplitude: Double
        let decayScale: Double
    }

    /// A rosewood marimba bar: modes near 1×, 3.93× and 9.24×. Upper modes die
    /// quickly, so the note opens woody and settles to an almost pure tone.
    static let marimba: [Partial] = [
        Partial(ratio: 1.00, amplitude: 1.00, decayScale: 1.00),
        Partial(ratio: 3.93, amplitude: 0.24, decayScale: 0.28),
        Partial(ratio: 9.24, amplitude: 0.055, decayScale: 0.09),
    ]

    static func frameCount(seconds: Double) -> Int { Int((seconds * sampleRate).rounded()) }

    // MARK: - Building blocks

    /// Adds one mallet strike. Brightness follows velocity, like a real mallet:
    /// softer hits excite the upper modes proportionally less.
    static func strike(
        into buffer: inout [Float],
        at startSeconds: Double,
        frequency: Double,
        velocity: Double,
        decay: Double,
        partials: [Partial] = marimba,
        attack: Double = 0.0012,
        noise: inout NoiseSource
    ) {
        let start = frameCount(seconds: startSeconds)
        guard start < buffer.count else { return }
        let attackFrames = max(1.0, attack * sampleRate)
        for partial in partials {
            let f = frequency * partial.ratio
            guard f < sampleRate * 0.45 else { continue }
            let brightness = partial.ratio > 1 ? pow(velocity, 1.6) : velocity
            let amplitude = partial.amplitude * brightness
            let tau = decay * partial.decayScale * sampleRate
            let omega = 2 * Double.pi * f / sampleRate
            for n in start..<buffer.count {
                let i = Double(n - start)
                let envelope = raisedCosineRise(i, attackFrames) * exp(-i / tau)
                if envelope < 1e-6 && i > attackFrames { break }
                buffer[n] += Float(amplitude * envelope * sin(omega * i))
            }
        }
        // Mallet contact: a ~1 ms puff of softened noise gives the "tock" of wood.
        addNoiseBurst(into: &buffer, at: start, amplitude: 0.035 * velocity, decay: 0.0007,
                      lowpassHz: 3_200, noise: &noise)
    }

    /// Short exponentially decaying low-passed noise transient.
    static func addNoiseBurst(
        into buffer: inout [Float], at start: Int, amplitude: Double, decay: Double,
        lowpassHz: Double, noise: inout NoiseSource
    ) {
        var lowpass = OnePoleLowpass(cutoff: lowpassHz)
        let tau = decay * sampleRate
        let attackFrames = 0.00025 * sampleRate
        let end = min(buffer.count, start + Int(tau * 9))
        guard start < end else { return }
        for n in start..<end {
            let i = Double(n - start)
            let envelope = raisedCosineRise(i, attackFrames) * exp(-i / tau)
            buffer[n] += Float(amplitude * envelope * lowpass.process(noise.next()))
        }
    }

    /// 0→1 half-cosine ramp; starting at exactly zero avoids clicks.
    @inline(__always)
    static func raisedCosineRise(_ i: Double, _ frames: Double) -> Double {
        i >= frames ? 1 : 0.5 - 0.5 * cos(Double.pi * i / frames)
    }

    /// Fades the tail to exact silence and normalises the peak to `peakDecibels` dBFS.
    static func finish(_ buffer: inout [Float], fadeOut: Double, peakDecibels: Float) {
        let fadeFrames = min(buffer.count, frameCount(seconds: fadeOut))
        let fadeStart = buffer.count - fadeFrames
        for n in fadeStart..<buffer.count {
            let i = Double(n - fadeStart)
            buffer[n] *= Float(0.5 + 0.5 * cos(Double.pi * i / Double(fadeFrames)))
        }
        if let first = buffer.indices.first { buffer[first] = 0 }
        let peak = buffer.reduce(Float(0)) { max($0, abs($1)) }
        guard peak > 0 else { return }
        let gain = pow(10, peakDecibels / 20) / peak
        for n in buffer.indices { buffer[n] *= gain }
    }

    // MARK: - Filters and noise

    /// Deterministic white noise (SplitMix64) so every render is identical.
    struct NoiseSource {
        private var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return Double(z >> 11) / Double(1 << 53) * 2 - 1
        }
    }

    struct OnePoleLowpass {
        private let a: Double
        private var y: Double = 0
        init(cutoff: Double) { a = 1 - exp(-2 * Double.pi * cutoff / SoundSynthesis.sampleRate) }
        mutating func process(_ x: Double) -> Double {
            y += a * (x - y)
            return y
        }
    }

    /// Topology-preserving state-variable filter (Zavalishin); stable under
    /// per-sample cutoff modulation, which the whoosh sweep relies on.
    struct StateVariableFilter {
        private var ic1 = 0.0
        private var ic2 = 0.0
        let damping: Double
        init(q: Double) { damping = 1 / q }
        mutating func bandpass(_ x: Double, cutoff: Double) -> Double {
            let g = tan(Double.pi * min(cutoff, SoundSynthesis.sampleRate * 0.45) / SoundSynthesis.sampleRate)
            let a1 = 1 / (1 + g * (g + damping))
            let a2 = g * a1
            let a3 = g * a2
            let v3 = x - ic2
            let v1 = a1 * ic1 + a2 * v3
            let v2 = ic2 + a2 * ic1 + a3 * v3
            ic1 = 2 * v1 - ic1
            ic2 = 2 * v2 - ic2
            return v1 * damping // unity gain at the centre frequency
        }
    }

    // MARK: - Pan

    /// Smoothstep travel used by the whoosh: the sound leaves gently, crosses
    /// fastest at its loudest moment, and lands softly.
    static func travel(_ progress: Double) -> Double {
        let p = min(max(progress, 0), 1)
        return p * p * (3 - 2 * p)
    }

    /// Equal-power gains for a pan position in -1...1.
    @inline(__always)
    static func equalPower(_ pan: Float) -> (left: Float, right: Float) {
        let theta = (min(max(pan, -1), 1) + 1) * Float.pi / 4
        return (cos(theta), sin(theta))
    }
}
