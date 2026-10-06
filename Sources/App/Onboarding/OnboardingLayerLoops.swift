import AppKit
import QuartzCore
import SwiftUI

// The stage's only continuous loops, run by Core Animation in the render server: no SwiftUI
// re-render per frame, so the window's frosted materials aren't recomposited by the app every
// frame (a TimelineView ring cost ~10 % CPU; these cost ~0). Each loop exists only while its
// condition is true (VISUAL_LANGUAGE §7: motion is evidence).

/// The pre-permission "playing" ring: a slow symmetric breath, visibly not a level.
struct BreathingRing: NSViewRepresentable {
    let color: Color
    let diameter: CGFloat
    var lineWidth: CGFloat = 1.5
    var breath: Double = 2.4
    var scale: CGFloat = 1.07
    var opacity: (low: Float, high: Float) = (0.35, 0.65)

    func makeNSView(context: Context) -> LoopHostView { LoopHostView() }

    func updateNSView(_ view: LoopHostView, context: Context) {
        let ring = view.shape
        let inset = lineWidth / 2
        ring.frame = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        ring.path = CGPath(ellipseIn: ring.bounds.insetBy(dx: inset, dy: inset), transform: nil)
        ring.fillColor = nil
        ring.lineWidth = lineWidth
        ring.strokeColor = view.resolve(color)
        guard ring.animation(forKey: "breath") == nil else { return }
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 1
        grow.toValue = scale
        let glow = CABasicAnimation(keyPath: "opacity")
        glow.fromValue = opacity.low
        glow.toValue = opacity.high
        let group = CAAnimationGroup()
        group.animations = [grow, glow]
        group.duration = breath / 2
        group.autoreverses = true
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        ring.add(group, forKey: "breath")
    }
}

/// A dash pattern travelling along a stage path (preview dots, a slot calling, live flow).
struct FlowingDash: NSViewRepresentable {
    let path: StagePath
    let color: Color
    let lineWidth: CGFloat
    let dash: [CGFloat]
    /// Seconds for the pattern to travel one period.
    let cycle: Double

    func makeNSView(context: Context) -> LoopHostView { LoopHostView() }

    func updateNSView(_ view: LoopHostView, context: Context) {
        let line = view.shape
        line.frame = CGRect(origin: .zero, size: StageLayout.size)
        line.path = path.path.cgPath
        line.fillColor = nil
        line.strokeColor = view.resolve(color)
        line.lineWidth = lineWidth
        line.lineCap = .round
        line.lineDashPattern = dash.map { NSNumber(value: Double($0)) }
        guard line.animation(forKey: "flow") == nil else { return }
        let flow = CABasicAnimation(keyPath: "lineDashPhase")
        flow.fromValue = 0
        flow.toValue = -dash.reduce(0, +)
        flow.duration = cycle
        flow.repeatCount = .infinity
        line.add(flow, forKey: "flow")
    }
}

/// A flipped, layer-backed host for one animated shape layer.
final class LoopHostView: NSView {
    let shape = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(shape)
        shape.actions = ["path": NSNull(), "strokeColor": NSNull(), "frame": NSNull(), "bounds": NSNull(), "position": NSNull()]
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Resolves a (possibly dynamic) SwiftUI colour in this view's appearance.
    func resolve(_ color: Color) -> CGColor {
        var cg = NSColor(color).cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { cg = NSColor(color).cgColor }
        return cg
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
