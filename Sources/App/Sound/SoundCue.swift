import Foundation

/// SoundSplit's interface sounds (docs/UX_REVIEW.md §4). Root D, struck wood,
/// rendered procedurally at 48 kHz — no bundled audio assets.
enum SoundCue: String, CaseIterable, Sendable {
    /// Soft pitched click (D7), 8 ms. Slider crosses a detent.
    case tick
    /// Rising minor third D5→F5, 120 ms. User turns a route on / picks a destination.
    case latchOn = "latch.on"
    /// Falling F5→D5, 100 ms. User turns a route off, Pause all.
    case latchOff = "latch.off"
    /// Open fifth D5–A5, 180 ms. Route created.
    case arrive
    /// Band-passed noise sweep travelling source→destination, 350 ms.
    case whoosh
    /// Fifth reversed A5–D5, 180 ms. Undo after remove.
    case undo
    /// Muted low thud on D3, −12 dB below the other cues, 150 ms. Typed error.
    case nudge

    /// Exact rendered length in seconds for `palette`.
    func duration(in palette: SoundPalette = .default) -> Double { palette.duration(of: self) }

    /// Sample peak before the player's master gain. Melodic cues sit at −3 dBFS;
    /// everything else is set relative to them.
    var peakDecibels: Float {
        switch self {
        case .latchOn, .latchOff, .arrive, .undo: -3
        case .tick: -10      // repeats while dragging; must stay underneath
        case .whoosh: -6     // broadband, so it reads louder than its peak
        case .nudge: -15     // §4: −12 dB under the melodic cues
        }
    }

    func frameCount(in palette: SoundPalette = .default) -> Int {
        SoundSynthesis.frameCount(seconds: duration(in: palette))
    }

    /// Renders the cue as mono Float32 samples at 48 kHz. Deterministic.
    func renderMono(in palette: SoundPalette = .default) -> [Float] {
        typealias S = SoundSynthesis
        var buffer = [Float](repeating: 0, count: frameCount(in: palette))
        var noise = S.NoiseSource(seed: 0x50_55_4E_44 &+ UInt64(Self.allCases.firstIndex(of: self)!))
        guard palette == .wood else {
            palette.render(self, into: &buffer, noise: &noise)
            // Short, never clipped: the fade only rounds off the last quarter.
            let fade = self == .tick ? duration(in: palette) * 0.35 : min(0.06, duration(in: palette) * 0.25)
            S.finish(&buffer, fadeOut: fade, peakDecibels: peakDecibels + palette.trimDecibels)
            return buffer
        }
        switch self {
        case .latchOn:
            // Grace note then the landing note: the softer first hit makes it feel
            // like a single gesture rather than two beeps.
            S.strike(into: &buffer, at: 0.000, frequency: S.Pitch.d5, velocity: 0.62, decay: 0.040, noise: &noise)
            S.strike(into: &buffer, at: 0.036, frequency: S.Pitch.f5, velocity: 1.00, decay: 0.046, noise: &noise)
            S.finish(&buffer, fadeOut: 0.018, peakDecibels: peakDecibels)
        case .latchOff:
            // Mirror of latch.on, slightly quicker and darker: closing, not failing.
            S.strike(into: &buffer, at: 0.000, frequency: S.Pitch.f5, velocity: 0.70, decay: 0.032, noise: &noise)
            S.strike(into: &buffer, at: 0.030, frequency: S.Pitch.d5, velocity: 0.82, decay: 0.036, noise: &noise)
            S.finish(&buffer, fadeOut: 0.016, peakDecibels: peakDecibels)
        case .arrive:
            S.strike(into: &buffer, at: 0.000, frequency: S.Pitch.d5, velocity: 0.70, decay: 0.070, noise: &noise)
            S.strike(into: &buffer, at: 0.052, frequency: S.Pitch.a5, velocity: 1.00, decay: 0.062, noise: &noise)
            S.finish(&buffer, fadeOut: 0.030, peakDecibels: peakDecibels)
        case .undo:
            S.strike(into: &buffer, at: 0.000, frequency: S.Pitch.a5, velocity: 0.78, decay: 0.060, noise: &noise)
            S.strike(into: &buffer, at: 0.052, frequency: S.Pitch.d5, velocity: 0.92, decay: 0.070, noise: &noise)
            S.finish(&buffer, fadeOut: 0.030, peakDecibels: peakDecibels)
        case .tick:
            renderTick(into: &buffer, noise: &noise)
        case .nudge:
            renderNudge(into: &buffer, noise: &noise)
        case .whoosh:
            renderWhoosh(into: &buffer, noise: &noise)
        }
        return buffer
    }

    // MARK: - Non-melodic cues

    /// A tiny wooden detent: one ~1.3 ms decaying mode on D7 with a breath of noise.
    private func renderTick(into buffer: inout [Float], noise: inout SoundSynthesis.NoiseSource) {
        typealias S = SoundSynthesis
        let partials = [
            S.Partial(ratio: 1.00, amplitude: 1.00, decayScale: 1.00),
            S.Partial(ratio: 2.76, amplitude: 0.18, decayScale: 0.45),
        ]
        S.strike(into: &buffer, at: 0, frequency: S.Pitch.d7, velocity: 1, decay: 0.0013,
                 partials: partials, attack: 0.0003, noise: &noise)
        S.addNoiseBurst(into: &buffer, at: 0, amplitude: 0.22, decay: 0.0004, lowpassHz: 6_000, noise: &noise)
        S.finish(&buffer, fadeOut: 0.0025, peakDecibels: peakDecibels)
    }

    /// A felt-mallet thump on D3: slight downward pitch settle, an octave mode so it
    /// still reads on laptop speakers, then low-passed to keep it muted.
    private func renderNudge(into buffer: inout [Float], noise: inout SoundSynthesis.NoiseSource) {
        typealias S = SoundSynthesis
        let sr = S.sampleRate
        let modes: [(ratio: Double, amplitude: Double, tau: Double)] = [
            (1.00, 1.00, 0.040), (2.00, 0.42, 0.024), (3.93, 0.10, 0.008),
        ]
        var phases = [Double](repeating: 0, count: modes.count)
        let attackFrames = 0.002 * sr
        for n in buffer.indices {
            let t = Double(n) / sr
            let bend = 1 + 0.10 * exp(-t / 0.014) // lands on pitch within ~40 ms
            let envelopeBase = S.raisedCosineRise(Double(n), attackFrames)
            var sample = 0.0
            for (k, mode) in modes.enumerated() {
                phases[k] += 2 * Double.pi * S.Pitch.d3 * mode.ratio * bend / sr
                sample += mode.amplitude * exp(-t / mode.tau) * sin(phases[k])
            }
            buffer[n] = Float(sample * envelopeBase)
        }
        S.addNoiseBurst(into: &buffer, at: 0, amplitude: 0.12, decay: 0.004, lowpassHz: 420, noise: &noise)
        var muffle = S.OnePoleLowpass(cutoff: 1_100)
        var muffle2 = S.OnePoleLowpass(cutoff: 1_100)
        for n in buffer.indices { buffer[n] = Float(muffle2.process(muffle.process(Double(buffer[n])))) }
        S.finish(&buffer, fadeOut: 0.030, peakDecibels: peakDecibels)
    }

    /// Air moving past: two band-passed noise layers whose centre rises to a peak
    /// just before the midpoint and falls after it (a gentle Doppler arc).
    private func renderWhoosh(into buffer: inout [Float], noise: inout SoundSynthesis.NoiseSource) {
        typealias S = SoundSynthesis
        let count = buffer.count
        let peakAt = 0.42
        var focused = S.StateVariableFilter(q: 1.8)
        var body = S.StateVariableFilter(q: 0.7)
        for n in 0..<count {
            let p = Double(n) / Double(count - 1)
            // Centre frequency: 320 Hz → 2.4 kHz at the peak → 1.1 kHz, on a log scale.
            let cutoff: Double
            if p < peakAt {
                let u = S.travel(p / peakAt)
                cutoff = 320 * pow(2_400 / 320, u)
            } else {
                let u = S.travel((p - peakAt) / (1 - peakAt))
                cutoff = 2_400 * pow(1_100 / 2_400, u)
            }
            // Loudness: smooth swell in, longer release out.
            let envelope: Double
            if p < peakAt {
                envelope = pow(sin(Double.pi / 2 * p / peakAt), 2)
            } else {
                envelope = pow(cos(Double.pi / 2 * (p - peakAt) / (1 - peakAt)), 2.4)
            }
            let x = noise.next()
            let sample = 0.65 * focused.bandpass(x, cutoff: cutoff) + 0.35 * body.bandpass(x, cutoff: cutoff * 0.5)
            buffer[n] = Float(sample * envelope)
        }
        S.finish(&buffer, fadeOut: 0.012, peakDecibels: peakDecibels)
    }

    // MARK: - Whoosh travel

    /// Renders the whoosh into interleaved-free stereo channels, panning along the
    /// cue's travel curve from `from` to `to` (each -1 left … 1 right).
    static func panWhoosh(
        mono: UnsafeBufferPointer<Float>, travel: UnsafeBufferPointer<Float>,
        from: Float, to: Float,
        left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>
    ) {
        for n in 0..<mono.count {
            let gains = SoundSynthesis.equalPower(from + (to - from) * travel[n])
            left[n] = mono[n] * gains.left
            right[n] = mono[n] * gains.right
        }
    }

    /// Per-frame pan progress (0…1) for the whoosh: it reaches the destination
    /// exactly when the palette's whoosh lands.
    static func whooshTravel(in palette: SoundPalette = .default) -> [Float] {
        let count = SoundCue.whoosh.frameCount(in: palette)
        let landing = Double(SoundSynthesis.frameCount(seconds: palette.whooshLanding) - 1)
        return (0..<count).map { Float(SoundSynthesis.travel(Double($0) / landing)) }
    }
}
