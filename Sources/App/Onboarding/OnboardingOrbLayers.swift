import AppKit
import QuartzCore

/// One app as an orb: its real icon inside a small frosted glass bead, its name underneath, and
/// (scene 3) a volume wheel around it. Core Animation only; the stage engine writes position,
/// transform and opacity each frame with actions off.
@MainActor
final class AppOrbLayers {
    let root = CALayer()
    private let bead = CAGradientLayer()
    private let rim = CAShapeLayer()
    private let spec = CAShapeLayer()
    private let icon = CALayer()
    private let label = CATextLayer()
    private let wheelTrack = CAShapeLayer()
    private let wheel = CAShapeLayer()
    private let hover = CALayer()
    static let size: CGFloat = 44

    static let noActions: [String: any CAAction] = Dictionary(uniqueKeysWithValues:
        ["opacity", "transform", "position", "bounds", "frame", "colors", "strokeColor", "fillColor", "path", "hidden",
         "shadowOpacity", "strokeEnd", "string", "contents", "foregroundColor"].map { ($0, NSNull()) })

    init(icon image: NSImage, name: String, scale: CGFloat) {
        let s = Self.size
        let bounds = CGRect(x: 0, y: 0, width: s, height: s)
        root.bounds = bounds
        root.actions = Self.noActions
        root.shadowRadius = 4
        root.shadowOffset = CGSize(width: 0, height: -3)
        root.shadowOpacity = 0.25
        root.shadowColor = NSColor.black.cgColor
        bead.type = .radial
        bead.frame = bounds
        bead.cornerRadius = s / 2
        bead.startPoint = CGPoint(x: 0.36, y: 0.30)
        bead.endPoint = CGPoint(x: 1.24, y: 1.18)
        bead.locations = [0, 0.55, 1]
        bead.actions = Self.noActions
        rim.path = CGPath(ellipseIn: bounds.insetBy(dx: 0.25, dy: 0.25), transform: nil)
        rim.fillColor = nil
        rim.lineWidth = 0.5
        rim.actions = Self.noActions
        let arc = CGMutablePath()
        // The Glass icons' top-left highlight: a short arc hugging the rim.
        arc.addArc(center: CGPoint(x: s / 2, y: s / 2), radius: s / 2 - 3, startAngle: .pi * 1.08, endAngle: .pi * 1.42, clockwise: false)
        spec.path = arc
        spec.fillColor = nil
        spec.strokeColor = NSColor(white: 1, alpha: 0.85).cgColor
        spec.lineWidth = 1.3
        spec.lineCap = .round
        spec.actions = Self.noActions
        let iconSize: CGFloat = 30
        icon.frame = CGRect(x: (s - iconSize) / 2, y: (s - iconSize) / 2, width: iconSize, height: iconSize)
        icon.contents = image.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: scale)])
        icon.contentsGravity = .resizeAspect
        icon.actions = Self.noActions
        hover.frame = bounds
        hover.cornerRadius = s / 2
        hover.backgroundColor = NSColor(white: 1, alpha: 0.14).cgColor
        hover.opacity = 0
        hover.actions = Self.noActions
        label.string = name
        label.fontSize = 11
        label.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        label.alignmentMode = .center
        label.contentsScale = scale
        label.frame = CGRect(x: -30, y: s + 4, width: s + 60, height: 15)
        label.actions = Self.noActions
        label.opacity = 0
        let ring = CGPath(ellipseIn: bounds.insetBy(dx: -5, dy: -5), transform: nil)
        for layer in [wheelTrack, wheel] {
            layer.path = ring
            layer.fillColor = nil
            layer.lineWidth = 2.5
            layer.lineCap = .round
            layer.actions = Self.noActions
            layer.opacity = 0
            // Start at 12 o'clock, clockwise (the layer is in a flipped tree).
            layer.frame = bounds
            layer.transform = CATransform3DMakeRotation(-.pi / 2, 0, 0, 1)
        }
        wheel.strokeEnd = 1
        for layer in [bead, rim, spec, icon, hover, wheelTrack, wheel] as [CALayer] { root.addSublayer(layer) }
        root.addSublayer(label)
    }

    func applyAppearance(_ appearance: NSAppearance) {
        appearance.performAsCurrentDrawingAppearance {
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            bead.colors = (dark
                ? [NSColor(white: 1, alpha: 0.30), NSColor(white: 1, alpha: 0.12), NSColor(white: 1, alpha: 0.22)]
                : [NSColor(white: 1, alpha: 0.95), NSColor(srgbRed: 0.93, green: 0.94, blue: 0.97, alpha: 0.80),
                   NSColor(srgbRed: 0.84, green: 0.86, blue: 0.92, alpha: 0.85)]).map(\.cgColor)
            rim.strokeColor = (dark ? NSColor(white: 1, alpha: 0.22) : NSColor(srgbRed: 16 / 255, green: 20 / 255, blue: 40 / 255, alpha: 0.16)).cgColor
            label.foregroundColor = NSColor.labelColor.cgColor
            wheelTrack.strokeColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
            wheel.strokeColor = NSColor(StagePalette.markEdge).cgColor
            root.shadowOpacity = dark ? 0.45 : 0.22
        }
    }

    func setLabelShown(_ shown: Bool) { label.opacity = shown ? 1 : 0 }
    func setLabel(_ text: String) { label.string = text }
    func setHovered(_ on: Bool) { hover.opacity = on ? 1 : 0 }

    /// The volume wheel: hidden, or shown at `volume` 0…1.
    func setWheel(_ volume: Double?) {
        wheelTrack.opacity = volume == nil ? 0 : 1
        wheel.opacity = volume == nil ? 0 : 1
        wheel.strokeEnd = CGFloat(volume ?? 1)
    }
}

/// The wave funnel: the app mark (a wave that forks into two paths), standing between the source
/// and the two devices. Drawn as a luminous frosted tube: a soft indigo glow, the glass body, a
/// bright core. It draws itself on (the wave, then both branches).
@MainActor
final class FunnelLayers {
    let root = CALayer()
    private var strokes: [CAShapeLayer] = []

    init() {
        root.actions = AppOrbLayers.noActions
        root.opacity = 0
    }

    func build(targets: [CGPoint], appearance: NSAppearance) {
        root.sublayers?.forEach { $0.removeFromSuperlayer() }
        strokes = []
        appearance.performAsCurrentDrawingAppearance {
            for target in targets {
                let path = StageGeometry.funnelPath(to: target)
                for (width, colour, glow) in [(9.0, NSColor(StagePalette.markGlow), true),
                                              (4.5, NSColor(StagePalette.markMid), false),
                                              (1.4, NSColor(StagePalette.markCore), false)] {
                    let line = CAShapeLayer()
                    line.path = path
                    line.fillColor = nil
                    line.strokeColor = colour.cgColor
                    line.lineWidth = width
                    line.lineCap = .round
                    line.lineJoin = .round
                    if glow {
                        line.shadowColor = colour.withAlphaComponent(1).cgColor
                        line.shadowRadius = 6
                        line.shadowOpacity = 0.8
                        line.shadowOffset = .zero
                    }
                    line.actions = AppOrbLayers.noActions
                    root.addSublayer(line)
                    strokes.append(line)
                }
            }
        }
    }

    /// Draws on over `duration` (Reduce Motion: fades in instead). `animated: false` shows it at once.
    func show(animated: Bool, reduceMotion: Bool, duration: Double) {
        root.opacity = 1
        guard animated else { return }
        if reduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = DropTiming.reduceMotionFade
            root.add(fade, forKey: "fade")
            return
        }
        for line in strokes {
            let draw = CABasicAnimation(keyPath: "strokeEnd")
            draw.fromValue = 0
            draw.toValue = 1
            draw.duration = duration
            draw.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
            line.add(draw, forKey: "draw")
        }
    }

    func hide(duration: Double) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = root.presentation()?.opacity ?? root.opacity
        fade.toValue = 0
        fade.duration = duration
        root.opacity = 0
        root.add(fade, forKey: "fade")
    }

    func setDim(_ dim: Double) { root.opacity = root.opacity > 0 ? Float(dim) : 0 }
}

/// The app mark as a luminous glyph (scene 5's flyer): the menu-bar mark's wave and two paths,
/// stroked like the funnel, `size` points square.
@MainActor
enum MarkGlyphLayer {
    static func make(size: CGFloat, appearance: NSAppearance) -> CALayer {
        let container = CALayer()
        container.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        container.isGeometryFlipped = true
        appearance.performAsCurrentDrawingAppearance {
            let rect = container.bounds
            let k = size / IconGrid.size
            for part in Icon.menubarNone.parts {
                for (width, colour, glow) in [(3.2, NSColor(StagePalette.markGlow), true),
                                              (1.7, NSColor(StagePalette.markMid), false),
                                              (0.6, NSColor(StagePalette.markCore), false)] {
                    let line = CAShapeLayer()
                    line.frame = rect
                    line.path = part.path(in: rect).cgPath
                    line.fillColor = nil
                    line.strokeColor = colour.cgColor
                    line.lineWidth = width * k
                    line.lineCap = .round
                    if glow {
                        line.shadowColor = colour.withAlphaComponent(1).cgColor
                        line.shadowRadius = 2 * k
                        line.shadowOpacity = 0.8
                        line.shadowOffset = .zero
                    }
                    container.addSublayer(line)
                }
            }
        }
        return container
    }
}
