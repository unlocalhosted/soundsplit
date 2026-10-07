import AppKit
import SwiftUI

// The storyboards and TIMING tables of the first run. Motion craft (springs, the drop timeline,
// carry physics, the Glass device reactions) comes from prototype/onboarding-v2; the story is the
// owner's: the barrier, the only choice macOS gives, then the solution.
// Each scene's entrance is one integer stage advanced by its table (`OnboardingStages.run`).

/* ─────────────────────────────────────────────────────────
 * ANIMATION STORYBOARD — Scene 1 "The barrier"
 *   0 = window shown. The melody swells in from the Mac (600ms):
 *   the first thing you hear is the problem — everything in one place.
 *
 *    0ms   window clears in (system window appearance)
 *  150ms   the MacBook rises 8pt → 0 (settle); the headphones (or a
 *          dashed "Connect headphones" slot) fade in on the right
 *  350ms   Zoom, Music and Chrome pop in as one tethered clump over
 *          the MacBook, stagger 60ms (bounce)
 *  500ms   "Your Mac plays everything in one place."
 * 1300ms   the Mac ⇄ Headphones toggle fades in (fade, rises 4pt)
 * ───────────────────────────────────────────────────────── */
enum BarrierTiming {
    static let devices = 0.150
    static let apps = 0.350
    static let title = 0.500
    static let toggle = 1.300
    static let all = [devices, apps, title, toggle]
    static let macRise: CGFloat = 8
    static let appStagger = 0.06
}

/* ─────────────────────────────────────────────────────────
 * ANIMATION STORYBOARD — Scene 2 "The only choice macOS gives you"
 *   0 = the toggle is flipped.
 *
 *    0ms   the thumb slides (snap); the clump leaves as ONE body:
 *          flight to the other device, hop 22pt (420ms)   [whoosh]
 *  420ms   LAND: clump squashes (bounce); the device receives the
 *          sound (Glass receive motion, glint from the side it came
 *          from); every voice of the melody crosses to that output
 *          in 80ms; that device's landing chime plays from it
 *  420ms   "macOS lets you choose: MacBook or headphones." / "Never both."
 * 1100ms   "But what if…" (after the first flip; flip again any time)
 * Reduce Motion: no flight; the clump crossfades (200ms). The sound
 * still moves, whoosh included.
 * ───────────────────────────────────────────────────────── */
enum FlipTiming {
    static let flight = 0.42
    static let hop: CGFloat = 22
    static let title = 0.42
    static let actions = 1.10
    static let crossfade = 0.08
}

/* ─────────────────────────────────────────────────────────
 * ANIMATION STORYBOARD — Scene 3 "SoundSplit" (the solution)
 *   0 = "But what if…".
 *
 *    0ms   the toggle fades out; title → "SoundSplit sends each app
 *          where you want — and remembers it."
 *  200ms   the wave funnel draws itself between the source and the two
 *          devices: the wave (300ms), then both branches (300ms)
 *  750ms   the clump lets go of its device and rises into the
 *          funnel's mouth (settle); the tether dissolves
 * 1150ms   the apps ride through: Zoom takes the branch to the
 *          headphones, Music and Chrome the branch to the MacBook,
 *          stagger 140ms, 900ms each                [whoosh per branch]
 *  land    each lands with a squash; the device receives the sound and
 *          plays its landing chime; that app's voice moves there (80ms)
 * 3000ms   Music's volume wheel turns 100% → 40% (800ms); its voice
 *          follows. "…and each app gets its own volume."
 * 4100ms   Continue. Any app can now be dragged to the other device.
 * One device: no funnel travel; the apps stay on the Mac and the
 * volume wheel is the lesson ("SoundSplit gives each app its own volume.").
 * ───────────────────────────────────────────────────────── */
enum SplitTiming {
    static let funnel = 0.200
    static let rise = 0.750
    static let ride = 1.150
    static let volume = 3.000
    static let actions = 4.100
    static let all = [funnel, rise, ride, volume, actions]
    static let drawWave = 0.30, drawBranches = 0.30
    static let rideDuration = 0.90
    static let rideStagger = 0.14
    static let volumeTurn = 0.80
    static let demoVolume: Float = 0.4
}

/* ─────────────────────────────────────────────────────────
 * ANIMATION STORYBOARD — Carry one app (scene 3, after the split)
 *
 *  grab     the app squashes, lifts 10pt; its voice muffles
 *           (low-pass 18k → 2.2k, ×0.82 over 120ms)
 *  carry    spring follow (k 320, c 24, m 1.25: it has mass); stretch
 *           along velocity; devices within 104pt lean ≤7° and glow
 *  snap     inside 62% of that: magnetic pull 55%, Force Touch
 *           `.alignment` haptic (no sound)
 *  drop     flight + hop 14pt (300ms) → land: receive motion, chime,
 *           that voice moves (80ms)                       [whoosh]
 * ───────────────────────────────────────────────────────── */
enum CarryPhysics {
    static let orbSize: CGFloat = 40
    static let breath = 0.05
    static let stiffness = 320.0, damping = 24.0, mass = 1.25
    static let restStiffness = 240.0, restDamping = 26.0
    static let squash = 0.16
    static let stretch = 0.14
    static let lift: CGFloat = 10
    static let snapRadius: CGFloat = 104
    static let snapCore: CGFloat = 0.62
    static let pull = 0.55
    static let leanDegrees = 7.0
    static let glow = 0.45
    static let substep = 1.0 / 120
}

enum DropTiming {
    static let land = 0.30
    static let hop: CGFloat = 14
    static let hopUp = 0.14, hopDown = 0.16
    static let squashIn = 0.05
    static let crossfade = 0.08
    static let settled = 0.90
    static let reduceMotionFade = 0.20
}

/* ─────────────────────────────────────────────────────────
 * ANIMATION STORYBOARD — "One permission" → Wait → Recover
 *
 *    0ms   the apps dim to 70% (they're waiting)
 *   60ms   a frosted lock drops onto the funnel's fork from −8pt (snap)
 *  120ms   "One permission." + "To move other apps' sound the way you
 *          just saw, macOS asks once." + Continue (fade)
 *  Continue → the macOS alert; the stage dims to 55% except the lock;
 *          the melody ducks to 45%; "macOS is asking." at the bottom
 *          edge; one highlight drifts across the lock's frost
 * 5000ms   hint "Don't see it? It may be behind this window."
 *  deny    frost thickens, tint drains. No shake, no sound. A picture
 *          of the one switch + "Open System Settings"
 *  grant   the switch flips (snap) → unlock
 * ───────────────────────────────────────────────────────── */
enum AskTiming {
    static let lock = 0.060
    static let copy = 0.120
    static let all = [lock, copy]
    static let waitDim = 0.55
    static let appDim = 0.70
    static let waitHintAfter: Duration = .seconds(5)
    static let lockDrop: CGFloat = -8
}

/* ─────────────────────────────────────────────────────────
 * ANIMATION STORYBOARD — Unlock (MOTION.md lock, granted)
 *    0ms   key turns: body dips (60ms)
 *   60ms   shackle lifts (snap), swings −22° (settle)   [latch.on]
 *  380ms   lock fades, scale .9 (fade)
 *  700ms   → It lives here      (OnboardingCoordinator.unlockHandoff)
 * ───────────────────────────────────────────────────────── */
enum UnlockTiming {
    static let shackle = 0.060
    static let dissolve = 0.380
    static let handoff = 0.700
}

/* ─────────────────────────────────────────────────────────
 * ANIMATION STORYBOARD — Scene 5 "It lives up here"
 *   0 = granted (or, already allowed, the end of scene 3).
 *
 *    0ms   the apps settle where they were sent
 *  450ms   the funnel gathers into the app mark (the same forking
 *          wave) and flies along an arc into the menu-bar item,
 *          shrinking to the icon's 18pt; the melody fades over 1.2s
 * 1150ms   it lands: one pulse runs along the item's wave and both
 *          branches (600ms)
 * 1500ms   the window folds into the popover under the item (settle):
 *          the real rows, each app on its own device
 * 2100ms   "SoundSplit lives here." + Done
 * ───────────────────────────────────────────────────────── */
enum LivesTiming {
    static let gather = 0.0
    static let fly = 0.450
    static let land = 1.150
    static let fold = 1.500
    static let callout = 2.100
    static let all = [gather, fly, land, fold, callout]
    static let flight = 0.700
    static let fadeOut = 1.2
    static let startSize: CGFloat = 96
    static let endSize: CGFloat = 18
}

// MARK: - Stage geometry (window coordinates, pt, y down)

/// One stage; it is also the stereo field (left of the window sounds left).
enum StageGeometry {
    static let size = CGSize(width: 640, height: 480)
    static let macX: CGFloat = 180
    static let headphonesX: CGFloat = 460
    static let deviceY: CGFloat = 356
    static let orbAbove: CGFloat = 92
    static let deviceSize: CGFloat = 96
    static let titleTop: CGFloat = 46
    static let toggleY: CGFloat = 168
    /// The wave funnel: mouth (where the apps enter), the fork, and its two branches.
    static let funnelMouth = CGPoint(x: 320, y: 150)
    static let funnelFork = CGPoint(x: 320, y: 208)

    /// Where an app rests above a device.
    static func anchor(x: CGFloat) -> CGPoint { CGPoint(x: x, y: deviceY - orbAbove) }

    /// -1 (left) … 1 (right) for a stage x.
    static func pan(_ x: CGFloat) -> Float { Float(min(1, max(-1, x / size.width * 2 - 1))) }

    /// The tethered clump: three apps in a tight row-and-a-half over one device.
    static func clumpOffset(_ index: Int, of count: Int) -> CGPoint {
        let offsets = [CGPoint(x: -30, y: 6), CGPoint(x: 0, y: -8), CGPoint(x: 30, y: 6)]
        return count == 1 ? .zero : offsets[min(index, offsets.count - 1)]
    }

    /// Apps resting side by side on one device (after the split).
    static func spreadOffset(_ index: Int, of count: Int) -> CGPoint {
        CGPoint(x: (CGFloat(index) - CGFloat(count - 1) / 2) * 62, y: 0)
    }

    /// The funnel as two paths from the mouth: the wave (the mark's wave, standing up), then a branch
    /// curving down to each device's resting point.
    static func funnelPath(to target: CGPoint) -> CGPath {
        let p = CGMutablePath()
        let m = funnelMouth, f = funnelFork
        let swing = (f.y - m.y) / 4, amplitude: CGFloat = 14
        p.move(to: m)
        // The mark's wave, two swings (high, low), travelling down into the fork.
        p.addCurve(to: CGPoint(x: m.x, y: m.y + swing * 2),
                   control1: CGPoint(x: m.x + amplitude * 1.3, y: m.y + swing * 0.4), control2: CGPoint(x: m.x + amplitude * 1.3, y: m.y + swing * 1.6))
        p.addCurve(to: f, control1: CGPoint(x: m.x - amplitude * 1.3, y: m.y + swing * 2.4), control2: CGPoint(x: m.x - amplitude * 1.3, y: m.y + swing * 3.6))
        // The branch: like the mark's two paths, it peels away from the fork, then settles onto the device.
        p.addCurve(to: target, control1: CGPoint(x: f.x + (target.x - f.x) * 0.15, y: f.y + 22),
                   control2: CGPoint(x: target.x - (target.x - f.x) * 0.1, y: target.y - 40))
        return p
    }
}

// MARK: - Palette

/// The onboarding's colours. The funnel and the glow are SoundSplit's own: the app mark's
/// Night-glass indigo; everything else is achromatic frosted glass.
enum StagePalette {
    static let markCore = dynamic(light: (244, 243, 255, 1), dark: (255, 255, 255, 1))
    static let markMid = dynamic(light: (183, 187, 255, 1), dark: (163, 169, 255, 1))
    static let markEdge = dynamic(light: (91, 95, 245, 1), dark: (91, 95, 245, 1))
    static let markGlow = dynamic(light: (99, 102, 241, 0.55), dark: (129, 140, 248, 0.6))
    /// The tether binding the clump: frosted glass.
    static let tether = dynamic(light: (255, 255, 255, 0.55), dark: (255, 255, 255, 0.12))
    static let tetherRim = dynamic(light: (16, 20, 40, 0.10), dark: (255, 255, 255, 0.16))
    /// Dashed "connect a device" slot.
    static let dot = dynamic(light: (60, 66, 84, 0.36), dark: (220, 226, 240, 0.30))
    /// The window's own frost over the desktop.
    static let windowTint = dynamic(light: (246, 247, 251, 0.62), dark: (24, 26, 34, 0.58))
    static let cardFrost = dynamic(light: (255, 255, 255, 0.35), dark: (255, 255, 255, 0.08))
    static let cardRim = dynamic(light: (255, 255, 255, 0.70), dark: (255, 255, 255, 0.14))
    static let switchOff = Color(red: 120 / 255, green: 120 / 255, blue: 128 / 255).opacity(0.32)
    static let switchOn = Color(red: 52 / 255, green: 199 / 255, blue: 89 / 255)

    static func dynamic(light: (Double, Double, Double, Double), dark: (Double, Double, Double, Double)) -> Color {
        Color(nsColor: nsDynamic(light: light, dark: dark))
    }

    static func nsDynamic(light: (Double, Double, Double, Double), dark: (Double, Double, Double, Double)) -> NSColor {
        NSColor(name: nil) { appearance in
            let c = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: c.3)
        }
    }
}

// MARK: - Curves

/// CSS-style cubic-bezier easing, for the curves the prototype tuned by hand.
struct CubicBezierEase: Sendable {
    let x1: Double, y1: Double, x2: Double, y2: Double

    static let flight = CubicBezierEase(x1: 0.3, y1: 0, x2: 0.2, y2: 1)   // drop flight
    static let easeOut = CubicBezierEase(x1: 0, y1: 0, x2: 0.58, y2: 1)
    static let easeIn = CubicBezierEase(x1: 0.42, y1: 0, x2: 1, y2: 1)
    static let ride = CubicBezierEase(x1: 0.45, y1: 0, x2: 0.25, y2: 1)    // through the funnel

    func callAsFunction(_ u: Double) -> Double {
        let u = min(1, max(0, u))
        var t = u
        for _ in 0..<8 {
            let x = sample(t, x1, x2) - u
            let d = derivative(t, x1, x2)
            guard abs(d) > 1e-6 else { break }
            t = min(1, max(0, t - x / d))
        }
        return sample(t, y1, y2)
    }

    private func sample(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let c = 3 * a, bb = 3 * (b - a) - c, aa = 1 - c - bb
        return ((aa * t + bb) * t + c) * t
    }

    private func derivative(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let c = 3 * a, bb = 3 * (b - a) - c, aa = 1 - c - bb
        return (3 * aa * t + 2 * bb) * t + c
    }
}

extension Motion {
    /// The spring token's displacement from 1 → 0 at `t` seconds (closed form, mass 1).
    func springDecay(_ t: Double) -> Double {
        let (response, zeta) = springParameters
        guard t > 0 else { return 1 }
        let w0 = 2 * Double.pi / response
        guard zeta < 1 else { return exp(-w0 * t) * (1 + w0 * t) }
        let wd = w0 * (1 - zeta * zeta).squareRoot()
        return exp(-zeta * w0 * t) * (cos(wd * t) + zeta / (1 - zeta * zeta).squareRoot() * sin(wd * t))
    }
}

/// A path flattened for constant-speed travel: position at a fraction of its length.
struct StagePathSampler {
    private var points: [CGPoint] = []
    private var lengths: [CGFloat] = []

    init(_ path: CGPath) {
        var current = CGPoint.zero
        path.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint:
                current = e.points[0]
                points.append(current)
            case .addLineToPoint:
                current = e.points[0]
                points.append(current)
            case .addQuadCurveToPoint:
                let (c, to) = (e.points[0], e.points[1])
                for i in 1...24 {
                    let t = CGFloat(i) / 24, u = 1 - t
                    points.append(CGPoint(x: u * u * current.x + 2 * u * t * c.x + t * t * to.x,
                                          y: u * u * current.y + 2 * u * t * c.y + t * t * to.y))
                }
                current = to
            case .addCurveToPoint:
                let (c1, c2, to) = (e.points[0], e.points[1], e.points[2])
                for i in 1...32 {
                    let t = CGFloat(i) / 32, u = 1 - t
                    let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                    points.append(CGPoint(x: a * current.x + b * c1.x + c * c2.x + d * to.x,
                                          y: a * current.y + b * c1.y + c * c2.y + d * to.y))
                }
                current = to
            default: break
            }
        }
        var total: CGFloat = 0
        lengths = points.indices.map { i in
            if i > 0 { total += hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y) }
            return total
        }
    }

    func point(at fraction: Double) -> CGPoint {
        guard let last = lengths.last, last > 0 else { return points.first ?? .zero }
        let target = CGFloat(min(1, max(0, fraction))) * last
        var lo = 0, hi = lengths.count - 1
        while lo < hi { let mid = (lo + hi) / 2; if lengths[mid] < target { lo = mid + 1 } else { hi = mid } }
        guard lo > 0 else { return points[0] }
        let span = lengths[lo] - lengths[lo - 1]
        let k = span > 0 ? (target - lengths[lo - 1]) / span : 0
        return CGPoint(x: points[lo - 1].x + (points[lo].x - points[lo - 1].x) * k,
                       y: points[lo - 1].y + (points[lo].y - points[lo - 1].y) * k)
    }
}

// MARK: - Stages

enum OnboardingStages {
    /// Runs a storyboard's stages: `set(i + 1)` at each table time (seconds from now).
    /// Skipped (resume, Reduce Motion where the scene says so): jumps to the last stage.
    @MainActor static func run(_ times: [Double], skip: Bool, set: (Int) -> Void) async {
        if skip { set(times.count); return }
        set(0)
        let start = ContinuousClock.now
        for (i, at) in times.enumerated() {
            try? await Task.sleep(until: start + .milliseconds(Int(at * 1000)), clock: .continuous)
            guard !Task.isCancelled else { return }
            set(i + 1)
        }
    }
}
