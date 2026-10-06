import AppKit
import SwiftUI

// One stage, one diagram (prototype/onboarding §1, "The invariant"): the source app on the left,
// destinations on the right, a path between. Scenes change the picture; they never replace it.
// All coordinates are points in the 520 × 420 onboarding window.

/// Where everything sits on the stage. The only place stage geometry lives.
enum StageLayout {
    static let size = OnboardingWindow.size
    /// Centre of the source app icon.
    static let source = CGPoint(x: 116, y: 230)
    static let sourceIcon: CGFloat = 64
    /// Paths leave the source this far right of its centre (clear of the breathing ring).
    static let pathLead: CGFloat = 46
    /// Device cards: left edge, size, gap between rows.
    static let cardX: CGFloat = 316
    static let card = CGSize(width: 176, height: 60)
    static let cardGap: CGFloat = 22
    /// Paths stop this far left of a card.
    static let pathTrail: CGFloat = 4
    /// At most this many destinations are drawn (the Mac's own output plus two).
    static let maxDevices = 3

    /// Vertical centres of `count` device rows, centred on the source row.
    static func cardRows(count: Int) -> [CGFloat] {
        let n = max(1, min(count, maxDevices))
        let step = card.height + cardGap
        let first = source.y - step * CGFloat(n - 1) / 2
        return (0..<n).map { first + CGFloat($0) * step }
    }

    /// The path from the source to a card centred at `y`.
    static func path(toCardAt y: CGFloat) -> StagePath {
        StagePath(from: CGPoint(x: source.x + pathLead, y: source.y), to: CGPoint(x: cardX - pathTrail, y: y))
    }

    /// The faint "everything else" line into the Mac's card: other apps' sound arriving from
    /// off-stage, so "everything else stays" is something you can see (owner decision).
    static func everythingElsePath(toCardAt y: CGFloat) -> StagePath {
        StagePath(from: CGPoint(x: 18, y: y - 58), to: CGPoint(x: cardX - pathTrail, y: y))
    }

    /// The lock glyph is drawn this big, centred on the staged path's midpoint.
    static let lockSize: CGFloat = 84
    /// The lock glyph's own path runs at y = 30 of its 48-unit artboard.
    static let lockPathY: CGFloat = 30 / 48
    /// Half-width (pt) of the break the lock makes in the path.
    static let lockGap: CGFloat = 20
}

/// A cubic path that leaves its start horizontally and enters its end horizontally
/// (VISUAL_LANGUAGE §3), with arc-length lookup so the signal travels at constant speed.
struct StagePath: Equatable {
    let start: CGPoint
    let end: CGPoint
    let length: CGFloat
    private let lut: [CGFloat]
    private static let samples = 96

    init(from start: CGPoint, to end: CGPoint) {
        self.start = start
        self.end = end
        var lut: [CGFloat] = [0]
        var previous = start
        var total: CGFloat = 0
        for i in 1...Self.samples {
            let p = Self.bezier(start, end, CGFloat(i) / CGFloat(Self.samples))
            total += hypot(p.x - previous.x, p.y - previous.y)
            lut.append(total)
            previous = p
        }
        self.lut = lut
        length = total
    }

    var path: Path {
        let mx = (start.x + end.x) / 2
        var p = Path()
        p.move(to: start)
        p.addCurve(to: end, control1: CGPoint(x: mx, y: start.y), control2: CGPoint(x: mx, y: end.y))
        return p
    }

    /// The point at arc-length fraction `s` (0…1).
    func point(at s: CGFloat) -> CGPoint {
        let target = min(max(s, 0), 1) * length
        guard let i = lut.firstIndex(where: { $0 >= target }), i > 0 else { return s <= 0 ? start : end }
        let span = lut[i] - lut[i - 1]
        let t = (CGFloat(i - 1) + (span > 0 ? (target - lut[i - 1]) / span : 0)) / CGFloat(Self.samples)
        return Self.bezier(start, end, t)
    }

    /// Travel time at the speed-of-sound token: 600 pt/s, clamped 240–520 ms (VISUAL_LANGUAGE §7).
    var travelTime: Double { min(0.52, max(0.24, Double(length) / 600)) }

    private static func bezier(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        let mx = (a.x + b.x) / 2
        let u = 1 - t
        let x = u * u * u * a.x + 3 * u * u * t * mx + 3 * u * t * t * mx + t * t * t * b.x
        let y = u * u * u * a.y + 3 * u * u * t * a.y + 3 * u * t * t * b.y + t * t * t * b.y
        return CGPoint(x: x, y: y)
    }

    static func == (lhs: StagePath, rhs: StagePath) -> Bool { lhs.start == rhs.start && lhs.end == rhs.end }
}

/// Stage colours that aren't identity accents. Light/dark pairs from the prototype's tokens,
/// tuned in its critique round 1 so paths stay visible on light frost.
enum StagePalette {
    /// Dotted "possible" paths.
    static let dot = dynamic(light: (60, 66, 84, 0.42), dark: (220, 226, 240, 0.30))
    /// The glass tube's dark edge and its body.
    static let tubeEdge = dynamic(light: (16, 20, 40, 0.26), dark: (0, 0, 0, 0.40))
    static let tubeGlass = dynamic(light: (236, 239, 246, 0.85), dark: (255, 255, 255, 0.40))
    /// Specular line along the top of a tube.
    static let tubeSpec = dynamic(light: (255, 255, 255, 0.95), dark: (255, 255, 255, 0.60))
    /// The "everything else" line: quieter than any path, never coloured.
    static let elseLine = dynamic(light: (60, 66, 84, 0.30), dark: (220, 226, 240, 0.22))
    /// Device card frost and rims.
    static let cardFrost = dynamic(light: (255, 255, 255, 0.55), dark: (255, 255, 255, 0.10))
    static let cardRim = dynamic(light: (255, 255, 255, 0.80), dark: (255, 255, 255, 0.16))
    static let cardEdge = dynamic(light: (16, 20, 40, 0.10), dark: (0, 0, 0, 0.40))
    /// The window's own frost over the mesh.
    static let windowTint = dynamic(light: (248, 249, 252, 0.62), dark: (30, 32, 40, 0.58))
    /// Cool grey the lock's tint drains to when macOS said no.
    static let cool = dynamic(light: (154, 163, 181, 1), dark: (110, 122, 144, 1))
    /// Settings-style switch track.
    static let switchOff = Color(red: 120 / 255, green: 120 / 255, blue: 128 / 255).opacity(0.32)
    static let switchOn = Color(red: 52 / 255, green: 199 / 255, blue: 89 / 255)

    static func dynamic(light: (Double, Double, Double, Double), dark: (Double, Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let c = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: c.3)
        })
    }
}

/// CSS-style cubic-bezier easing, for the few curves the prototype tuned by hand.
struct CubicBezierEase {
    let x1: Double, y1: Double, x2: Double, y2: Double

    static let signal = CubicBezierEase(x1: 0.3, y1: 0, x2: 0.2, y2: 1)      // bead travel
    static let easeOutExpo = CubicBezierEase(x1: 0.16, y1: 1, x2: 0.3, y2: 1) // defrost

    func callAsFunction(_ u: Double) -> Double {
        let u = min(1, max(0, u))
        // Newton on x(t) = u, then y(t).
        var t = u
        for _ in 0..<8 {
            let x = sample(t, x1, x2) - u
            let d = derivative(t, x1, x2)
            if abs(x) < 1e-5 || abs(d) < 1e-6 { break }
            t = min(1, max(0, t - x / d))
        }
        return sample(t, y1, y2)
    }

    private func sample(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
    }

    private func derivative(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * a + 6 * u * t * (b - a) + 3 * t * t * (1 - b)
    }
}
