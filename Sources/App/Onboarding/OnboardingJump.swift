import SwiftUI

/* ─────────────────────────────────────────────────────────────────────────
 * ANIMATION STORYBOARD — "The Jump" (OnboardingStep.jump; the hero)
 *
 * Read top-to-bottom. 0 = macOS granted access (the step became .jump).
 * Ported from prototype/onboarding JUMP_TIMELINE.
 *
 *    0ms   key turns: lock dips (GlassMotion .grantAccess)
 *   60ms   shackle lifts (snap)                              ♪ latch.on
 *  170ms   shackle swings open −22° (settle)
 *  300ms   frost thins, backlight blooms through the lock
 *  660ms   lock melts into the path; the gap closes (120ms)
 *  780ms   signal leaves: source recoils 3pt (bounce)
 *  780ms   bead travels the path at 600pt/s; tint fills behind it
 *  780ms   source → Mac tint drains, receiver → source (drift):
 *          the Mac keeps "everything else" (its faint line stays)
 *  arrive−ping  whoosh starts, panned source → destination ♪ whoosh
 *  ARRIVE  (= leave + travel) glint sweeps L→R, card jelly-squashes
 *          (bounce), the glyph acts out its landing, the device
 *          plays its own landing chime                     ♪ arrival
 *  ARRIVE  destination backlight + window mesh bloom (drift)
 *  +60ms   "Hear that?" (or, if the app isn't heard within 1.5s of
 *          the jump, "Press play to hear it.")
 *  +200ms  Done / Another app
 *
 * Straight from the pick (access already granted): no lock; the
 * timeline starts at `leave`.
 * Reduce Motion: no travel, recoil, glint, squash or bloom. The path
 * goes dotted → tinted in a 200ms crossfade. The whoosh still plays
 * (sound isn't motion; owner decision) and the copy lands on its ping.
 * ───────────────────────────────────────────────────────────────────────── */

enum JumpTiming {
    static let keyTurn: Double = 0          // GlassMotion .grantAccess starts
    static let shackle: Double = 0.06       // shackle lifts; latch.on (played by the lock's event)
    static let dissolve: Double = 0.66      // lock melts into the path
    static let dissolveLength: Double = 0.12
    static let leave: Double = 0.78         // signal leaves the source
    static let recoilIn: Double = 0.07      // source recoil attack
    static let drainLength: Double = 0.60   // Mac path drains (drift)
    static let glintLength: Double = 0.42
    static let squashIn: Double = 0.06
    static let bloomLength: Double = 0.60   // backlight + mesh (drift)
    static let titleAfterArrive: Double = 0.06
    static let actionsAfterArrive: Double = 0.20
    static let settled: Double = 1.0        // after arrival; the timeline pauses here
    static let reduceMotionFade: Double = 0.20

    /// When the signal lands for a path of this travel time.
    static func arrive(travel: Double) -> Double { leave + travel }
}

/// Every animated quantity of the jump at one instant. A pure function of time, so the stage
/// can sample it from a `TimelineView` that runs only while the jump plays.
struct JumpPose: Equatable {
    var gap: Double = 1           // 1 = the lock's break, 0 = closed
    var recoil: CGFloat = 0       // source, pt
    var travel: Double = 0        // bead progress 0…1 (and the tint fill behind it)
    var drain: Double = 1         // Mac path tint 1 → 0
    var glint: Double = -1        // 0…1 while sweeping
    var squash: Double = 0        // 0…1
    var bloom: Double = 0         // destination backlight + mesh 0…1
    var arrived = false
    var showsTitle = false
    var showsActions = false

    /// Before the jump: the staged, locked path.
    static let before = JumpPose()
    /// After the jump (and the resumed / Reduce Motion end state).
    static let after = JumpPose(gap: 0, recoil: 0, travel: 1, drain: 0, glint: -1, squash: 0, bloom: 1,
                                arrived: true, showsTitle: true, showsActions: true)

    /// The pose `t` seconds into the jump timeline, for a path that takes `travel` seconds.
    static func at(_ t: Double, travel travelTime: Double) -> JumpPose {
        let arrive = JumpTiming.arrive(travel: travelTime)
        var p = JumpPose()
        func ease(_ start: Double, _ length: Double) -> Double { min(1, max(0, (t - start) / length)) }
        func easeOut(_ u: Double) -> Double { 1 - pow(1 - u, 3) }
        func easeInOut(_ u: Double) -> Double { u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2 }

        p.gap = 1 - easeOut(ease(JumpTiming.dissolve, JumpTiming.dissolveLength))

        // Source recoil: 3 pt back over 70 ms, then the bounce spring home.
        if t >= JumpTiming.leave {
            let k = t - JumpTiming.leave
            if k < JumpTiming.recoilIn {
                p.recoil = -3 * CGFloat(easeOut(k / JumpTiming.recoilIn))
            } else {
                let spring = SpringTrack(t0: JumpTiming.leave + JumpTiming.recoilIn, x0: -3, v0: 0, target: 0, token: .bounce)
                p.recoil = CGFloat(spring.sample(t).x)
            }
        }

        p.travel = CubicBezierEase.signal(ease(JumpTiming.leave, travelTime))
        p.drain = 1 - easeInOut(ease(JumpTiming.leave, JumpTiming.drainLength))

        if t >= arrive {
            p.arrived = true
            let g = ease(arrive, JumpTiming.glintLength)
            p.glint = g < 1 ? g : -1
            let k = t - arrive
            if k < JumpTiming.squashIn {
                p.squash = easeOut(k / JumpTiming.squashIn)
            } else {
                let spring = SpringTrack(t0: arrive + JumpTiming.squashIn, x0: 1, v0: 0, target: 0, token: .bounce)
                p.squash = spring.sample(t).x
            }
            p.bloom = easeInOut(ease(arrive, JumpTiming.bloomLength))
        }
        p.showsTitle = t >= arrive + JumpTiming.titleAfterArrive
        p.showsActions = t >= arrive + JumpTiming.actionsAfterArrive
        return p
    }
}
