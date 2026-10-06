import SwiftUI

/// The frosted-glass knob in front of the volume number (`Icon.volumeKnob`, Resources/Icons/Glass).
///
/// It is a picture of the value, not a second control: the number's hit target covers it, so a drag or
/// a scroll on the knob or the number does the same thing.
///
/// | State     | Picture |
/// |-----------|---------|
/// | rest      | frosted (frost 0.45), no colour; the pointer at −135° (0 %) … +135° (100 %) |
/// | hover     | frost thins a little, a breath of the app's accent |
/// | adjusting | frost thins to 0.08 and the glass is backlit with the app's accent (material grammar: colour only while something flows); the pointer follows on `snap` |
/// | detent    | 0 / 50 / 100: a specular glint sweeps the grip ridges (with the `tick` and the haptic) |
/// | muted (0) | frost densifies (0.9), cool grey; the pointer rests at −135° |
/// | disabled  | dense frost (1), no colour, no response |
///
/// Reduce Motion: the pointer jumps (no spring) and there is no glint.
struct AppRowVolumeKnob: View {
    enum Activity: Equatable { case rest, hover, adjusting }

    let value: Float
    var activity: Activity
    var isEnabled: Bool
    var tint: Color
    /// Bumped on every detent crossing.
    var glintTrigger: Int
    var reduceMotion: Bool

    static let size: CGFloat = 20
    static let sweep: Double = 135       // degrees either side of top
    static let mutedTint = Color(red: 0.55, green: 0.60, blue: 0.68)

    @State private var glint: Double = -1

    private var muted: Bool { (Double(value) * 100).rounded() <= 0 }

    private var turn: Double { -Self.sweep + 2 * Self.sweep * Double(min(1, max(0, value))) }

    private var frost: Double {
        guard isEnabled else { return 1 }
        if muted { return activity == .adjusting ? 0.55 : 0.9 }
        switch activity {
        case .rest: return 0.45
        case .hover: return 0.3
        case .adjusting: return 0.08
        }
    }

    private var tintAmount: Double {
        guard isEnabled else { return 0 }
        if muted { return 0.45 }
        switch activity {
        case .rest: return 0
        case .hover: return 0.14
        case .adjusting: return 0.9
        }
    }

    var body: some View {
        KnobGlass(turn: turn, frost: frost, tint: tintAmount, glint: glint,
                  color: muted || !isEnabled ? Self.mutedTint : tint)
            // The pointer turns on `snap`; frost and colour cross on `fade` (they are appearance, not travel).
            .animation(reduceMotion ? nil : Motion.snap.animation, value: turn)
            .animation(Motion.fade.animation, value: frost)
            .animation(Motion.fade.animation, value: tintAmount)
            .frame(width: Self.size, height: Self.size)
            .onChange(of: glintTrigger) { _, _ in runGlint() }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func runGlint() {
        guard !reduceMotion, isEnabled else { return }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { glint = 0 }
        withAnimation(.easeOut(duration: 0.34)) { glint = 1 } completion: {
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { glint = -1 }
        }
    }
}

/// The glass itself, animatable on the four channels the knob drives.
private struct KnobGlass: View, Animatable {
    var turn: Double
    var frost: Double
    var tint: Double
    var glint: Double
    let color: Color

    nonisolated var animatableData: AnimatablePair<Double, AnimatablePair<Double, AnimatablePair<Double, Double>>> {
        get { AnimatablePair(turn, AnimatablePair(frost, AnimatablePair(tint, glint))) }
        set { turn = newValue.first; frost = newValue.second.first; tint = newValue.second.second.first; glint = newValue.second.second.second }
    }

    var body: some View {
        var pose = GlassPose()
        pose.turn = turn
        pose.frost = frost
        pose.tint = tint
        pose.glint = glint
        pose.caustic = 0.6
        return GlassIconView(.volumeKnob, size: AppRowVolumeKnob.size, tint: color, pose: pose)
    }
}
