import SwiftUI

/* ─────────────────────────────────────────────────────────────────────────
 * ANIMATION STORYBOARD — THE JUMP (the user changes "Plays on" while it plays)
 *
 * Read top-to-bottom. Each value is ms after the user picks a device.
 * Ported from prototype/popover JUMP_TIMELINE; the meter replaces the beam.
 *
 *    0ms   picker commits (its own animation; not this component)
 *   60ms   signal leaves: app icon recoils 1.5pt toward the leading edge
 *   60ms   ♪ CUE whoosh — panned source → chip; its ping lands at +300ms
 *   60ms   level history scrolls off toward the OLD device (160ms, ease-in)
 *   60ms   old device frosts out of the chip (blur 0 → 4, opacity 1 → 0, 260ms)
 *  120ms   one bright pulse leaves the source, travels the bar (240ms)
 *  360ms   ARRIVAL: chip shows the new device in the same fixed frame (chip track)
 *  360ms   ♪ whoosh ping lands on this frame
 *  360ms   glint sweeps across the chip from the leading side (420ms)
 *  360ms   jelly squash 1.07 × 0.93 → 1 (spring, one overshoot)
 *  380ms   device's own receive motion (cups squeeze / cone pushes)
 *  360ms   history restarts empty, filling from the source in the new gradient
 *  900ms   settled
 *
 * QUIET JUMP (user changes a row that isn't live): no signal to move.
 *    0ms   chip face swaps at once (fixed frame) + glint + squash; ♪ latch.on
 *
 * FOLLOW (the Mac's own output changes under a Same-as-Mac row):
 *    0ms   +40ms × followIndex: glint + squash, no travel, silent
 *
 * START (starting → live):
 *    0ms   one pulse travels the bar at 600pt/s (240–520ms)
 *  ARRIVAL chip recoils (squash, one overshoot); backlight fades in ∝ level
 *
 * ERROR (→ captureFailed): halves recoil 1.5pt apart (spring), × scales
 *        in from 0.6 (snap). Once. ♪ nudge
 *
 * Reduce Motion: no recoil, scroll, pulse, glint or squash. Chip crossfades
 * (Motion.fade, 120ms); meter steps at 4Hz without scrolling; loops static.
 * ───────────────────────────────────────────────────────────────────────── */

/// Every stage time of the row's choreography, in seconds after the trigger.
/// The only place these numbers live.
enum AppRowTiming {
    static let recoilAt: Double = 0.06          // source recoils as the signal leaves
    static let whooshAt: Double = 0.06          // whoosh starts; palette lands its ping +0.30
    static let scrollOffAt: Double = 0.06       // history scrolls toward the old device
    static let scrollOff: Double = 0.16         // …over this long
    static let leaveAt: Double = 0.06           // old face frosts out
    static let leave: Double = 0.26             // …over this long (still dissolving at arrival)
    static let pulseAt: Double = 0.12           // pulse departs the source
    static let arrivalAt: Double = 0.36         // new device lands; ping
    static let glint: Double = 0.42             // glint sweep duration
    static let squashIn: Double = 0.08          // squash attack
    static let squashSettle: Double = 0.42      // squash spring back
    static let receiveDelay: Double = 0.02      // receive motion after arrival
    static let receiveIn: Double = 0.08
    static let receiveSettle: Double = 0.40
    static let settled: Double = 0.90           // whole jump done
    static let followStagger: Double = 0.040    // Same-as-Mac chips follow top → bottom
    static let startingSweep: Double = 0.60     // starting: dots light toward the chip
    static let callCycle: Double = 1.2          // attention dots, one call
    static let keyholeBreath: Double = 0.7      // half of the 1.4 s keyhole breath
    static let lineOut: Double = 0.07           // second line (status/slider) clears before the next arrives
    static let errorRecoilIn: Double = 0.08
    static let errorRecoilSettle: Double = 0.30

    /// VISUAL_LANGUAGE §7: signals travel at 600 pt/s, clamped 240–520 ms.
    static let speedOfSound: Double = 600
    static func travelTime(points: Double) -> Double {
        min(0.52, max(0.24, points / speedOfSound))
    }
}

/* Source app icon */
enum AppRowSourceFX {
    static let recoil: CGFloat = -1.5             // pt toward the leading edge
    static let recoilCurve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0, y: 0), endControlPoint: UnitPoint(x: 0.58, y: 1))
    static let recoilSpring = Spring(duration: 0.30, bounce: 0.2)
}

/* Chip glass during arrivals */
enum AppRowChipFX {
    static let squash: Double = 0.07              // approved by the owner (2026-10-06)
    static let squashSpring = Spring(duration: AppRowTiming.squashSettle, bounce: 0.45)
    static let squashCurve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0, y: 0), endControlPoint: UnitPoint(x: 0.58, y: 1))
    static let leaveBlur: Double = 4              // pt, old face frosting out
    static let leaveCurve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.4, y: 0), endControlPoint: UnitPoint(x: 1, y: 1))
    static let glintWidth: Double = 0.35          // fraction of chip width
    static let glintPeak: Double = 0.55           // white, plus-lighter
    static let glintCurve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.2, y: 0), endControlPoint: UnitPoint(x: 0.2, y: 1))
    static let receiveSpring = Spring(duration: AppRowTiming.receiveSettle, bounce: 0.4)
}

/* The level bar */
enum AppRowMeterFX {
    static let scrollCurve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.4, y: 0), endControlPoint: UnitPoint(x: 1, y: 1))
    static let pulseCurve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.25, y: 0), endControlPoint: UnitPoint(x: 0.75, y: 1))
    static let pulseRadius: CGFloat = 3
    static let errorRecoil: CGFloat = 1.5
    static let errorRecoilSpring = Spring(duration: AppRowTiming.errorRecoilSettle, bounce: 0.45)
}

/// One frame of the row's event choreography. At rest every value is identity.
struct AppRowFrame: Equatable {
    var recoilX: Double = 0
    /// 0 → 1: the old history has scrolled this fraction of the bar toward the old device.
    var historyShift: Double = 0
    var historyOpacity: Double = 1
    /// < 0 hidden; 0…1 position of the travelling pulse along the bar.
    var pulse: Double = -1
    var leaveOpacity: Double = 1
    var leaveBlur: Double = 0
    /// < 0.5: the chip still shows the old device.
    var arrived: Double = 1
    /// −1 → 1 across the chip; ≥ 1 hidden.
    var glint: Double = 1
    var squashX: Double = 1
    var squashY: Double = 1
    var receive: Double = 0

    var showsOldFace: Bool { arrived < 0.5 }

    /// The part of a frame the level bar draws. A chip-only stage (glint, squash, receive) leaves it
    /// unchanged, so the bar is not redrawn for it.
    struct MeterKey: Equatable {
        var historyShift: Double, historyOpacity: Double, pulse: Double, showsOldFace: Bool
    }
    var meterKey: MeterKey { MeterKey(historyShift: historyShift, historyOpacity: historyOpacity, pulse: pulse, showsOldFace: showsOldFace) }
}

/// A parametric script; every event (jump, quiet jump, follow, start pulse) is one of these.
struct AppRowScript: Equatable {
    var delay: Double = 0
    var recoils = false
    var scrollsOff = false
    var pulseAt: Double? = nil
    var pulseDuration: Double = 0
    var arrivalAt: Double = 0
    var leaves = false
    var glints = false
    var squashes = false
    var receives = false

    static let jump = AppRowScript(recoils: true, scrollsOff: true, pulseAt: AppRowTiming.pulseAt,
                                   pulseDuration: AppRowTiming.arrivalAt - AppRowTiming.pulseAt,
                                   arrivalAt: AppRowTiming.arrivalAt, leaves: true,
                                   glints: true, squashes: true, receives: true)
    static let quiet = AppRowScript(glints: true, squashes: true, receives: true)
    static func follow(index: Int) -> AppRowScript {
        AppRowScript(delay: Double(min(max(index, 0), Motion.staggerCap - 1)) * AppRowTiming.followStagger,
                     glints: true, squashes: true)
    }
    static func start(barWidth: Double) -> AppRowScript {
        let travel = AppRowTiming.travelTime(points: barWidth)
        return AppRowScript(pulseAt: 0, pulseDuration: travel, arrivalAt: travel, squashes: true)
    }

    /// Seconds from trigger to the frame the destination reacts.
    var arrival: Double { delay + arrivalAt }
}

extension AppRowScript {
    private static let epsilon = 0.0001
    private func d(_ t: Double) -> Double { max(Self.epsilon, t) }

    /// Keyframes for this script. Every track is always present; a disabled step animates to its rest value.
    @KeyframesBuilder<AppRowFrame>
    func keyframes() -> some Keyframes<AppRowFrame> {
        let arrival = delay + arrivalAt
        KeyframeTrack(\.recoilX) {
            LinearKeyframe(0, duration: d(delay + AppRowTiming.recoilAt))
            LinearKeyframe(recoils ? Double(AppRowSourceFX.recoil) : 0, duration: 0.06, timingCurve: AppRowSourceFX.recoilCurve)
            SpringKeyframe(0, duration: 0.30, spring: AppRowSourceFX.recoilSpring)
        }
        KeyframeTrack(\.historyShift) {
            MoveKeyframe(0)
            LinearKeyframe(0, duration: d(delay + AppRowTiming.scrollOffAt))
            LinearKeyframe(scrollsOff ? 1 : 0, duration: AppRowTiming.scrollOff, timingCurve: AppRowMeterFX.scrollCurve)
            LinearKeyframe(scrollsOff ? 1 : 0, duration: d(arrival - delay - AppRowTiming.scrollOffAt - AppRowTiming.scrollOff))
            MoveKeyframe(0)
        }
        KeyframeTrack(\.historyOpacity) {
            MoveKeyframe(1)
            LinearKeyframe(1, duration: d(delay + AppRowTiming.scrollOffAt))
            LinearKeyframe(scrollsOff ? 0 : 1, duration: AppRowTiming.scrollOff, timingCurve: AppRowMeterFX.scrollCurve)
            LinearKeyframe(scrollsOff ? 0 : 1, duration: d(arrival - delay - AppRowTiming.scrollOffAt - AppRowTiming.scrollOff))
            MoveKeyframe(1)
        }
        KeyframeTrack(\.pulse) {
            MoveKeyframe(-1)
            LinearKeyframe(-1, duration: d(delay + (pulseAt ?? 0)))
            MoveKeyframe(pulseAt == nil ? -1 : 0)
            LinearKeyframe(pulseAt == nil ? -1 : 1, duration: d(pulseDuration), timingCurve: AppRowMeterFX.pulseCurve)
            MoveKeyframe(-1)
        }
        KeyframeTrack(\.leaveOpacity) {
            MoveKeyframe(1)
            LinearKeyframe(1, duration: d(delay + AppRowTiming.leaveAt))
            LinearKeyframe(leaves ? 0 : 1, duration: AppRowTiming.leave, timingCurve: AppRowChipFX.leaveCurve)
            LinearKeyframe(leaves ? 0 : 1, duration: d(arrival - delay - AppRowTiming.leaveAt - AppRowTiming.leave))
            MoveKeyframe(1)
        }
        KeyframeTrack(\.leaveBlur) {
            MoveKeyframe(0)
            LinearKeyframe(0, duration: d(delay + AppRowTiming.leaveAt))
            LinearKeyframe(leaves ? AppRowChipFX.leaveBlur : 0, duration: AppRowTiming.leave, timingCurve: AppRowChipFX.leaveCurve)
            LinearKeyframe(leaves ? AppRowChipFX.leaveBlur : 0, duration: d(arrival - delay - AppRowTiming.leaveAt - AppRowTiming.leave))
            MoveKeyframe(0)
        }
        KeyframeTrack(\.arrived) {
            MoveKeyframe(arrivalAt > 0 ? 0 : 1)
            LinearKeyframe(arrivalAt > 0 ? 0 : 1, duration: d(arrival))
            MoveKeyframe(1)
        }
        KeyframeTrack(\.glint) {
            MoveKeyframe(1)
            LinearKeyframe(1, duration: d(arrival))
            MoveKeyframe(glints ? -1 : 1)
            LinearKeyframe(1, duration: AppRowTiming.glint, timingCurve: AppRowChipFX.glintCurve)
        }
        KeyframeTrack(\.squashX) {
            LinearKeyframe(1, duration: d(arrival))
            LinearKeyframe(squashes ? 1 + AppRowChipFX.squash : 1, duration: AppRowTiming.squashIn, timingCurve: AppRowChipFX.squashCurve)
            SpringKeyframe(1, duration: AppRowTiming.squashSettle, spring: AppRowChipFX.squashSpring)
        }
        KeyframeTrack(\.squashY) {
            LinearKeyframe(1, duration: d(arrival))
            LinearKeyframe(squashes ? 1 - AppRowChipFX.squash : 1, duration: AppRowTiming.squashIn, timingCurve: AppRowChipFX.squashCurve)
            SpringKeyframe(1, duration: AppRowTiming.squashSettle, spring: AppRowChipFX.squashSpring)
        }
        KeyframeTrack(\.receive) {
            LinearKeyframe(0, duration: d(arrival + AppRowTiming.receiveDelay))
            LinearKeyframe(receives ? 1 : 0, duration: AppRowTiming.receiveIn, timingCurve: AppRowChipFX.squashCurve)
            SpringKeyframe(0, duration: AppRowTiming.receiveSettle, spring: AppRowChipFX.receiveSpring)
        }
    }
}
