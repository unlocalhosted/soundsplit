import AppKit
import QuartzCore
import simd
import SwiftUI

/// The thumbwheel in front of the volume number: a knurled cylinder sunk into a slot in the panel,
/// its axis horizontal, only a thin vertical strip of its rolling face showing — a mouse scroll wheel,
/// a Walkman's volume wheel. Rolling it up is louder, exactly like the drag and the scroll.
///
/// Built like the object it pictures:
/// - **slot + face** — the opening (inner shade on the top-left lips, a hairline catch-light on the
///   bottom-right lip) and the cylinder's front arc: brightest just above centre, falling into darkness
///   where it curves away into the wall. A Metal shader (`volumeWheel`, Shaders/VolumeWheel.metal)
///   rendered once per state into a cached image (`VolumeWheelCache`), never per frame.
/// - **knurling** — horizontal grip ridges on the cylinder, the only thing that moves. Each ridge sits at
///   an angle on the cylinder; seen from the front it is at `y = −R·sin θ` and `cos θ` thick, so ridges
///   bunch up and thin out toward the top and bottom (true foreshortening) and fade into the dark there.
///   They roll as Core Animation keyframes sampled from the `snap` spring: the render server moves them,
///   nothing is redrawn, and at rest there is no work at all.
///
/// It is a picture of the value, not a second control: the volume column's hit target covers it, so a
/// drag or a scroll on the wheel or the number does the same thing.
///
/// | State     | Picture |
/// |-----------|---------|
/// | rest      | satin frost in the slot; ridges at value × 250° (2 % detent = half a ridge pitch) |
/// | hover     | ridges brighten, the face thins a touch |
/// | adjusting | backlit with the app's accent from inside the wall (the gap glows); ridges step on `snap` per 2 % |
/// | 0 / 100 % | arriving at a stop: a small rubber-band nudge past it and back |
/// | muted (0) | dense cool-grey frost |
/// | disabled  | flat and dim: no specular, no glow, faint ridges |
///
/// Reduce Motion: ridges jump between detents (no spring, no nudge); states swap without the crossfade.
struct AppRowVolumeWheel: View {
    enum Activity: Equatable { case rest, hover, adjusting }

    let value: Float
    var activity: Activity
    var isEnabled: Bool
    var tint: Color
    var reduceMotion: Bool

    /// The opening in the panel.
    static let slot = CGSize(width: 10, height: 28)
    static let mutedTint = Color(red: 0.55, green: 0.60, blue: 0.68)

    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale

    private var muted: Bool { (Double(value) * 100).rounded() <= 0 }

    private var mode: VolumeWheelCache.Mode {
        if !isEnabled { return .disabled }
        if muted { return activity == .adjusting ? .mutedActive : .muted }
        switch activity {
        case .rest: return .rest
        case .hover: return .hover
        case .adjusting: return .adjusting
        }
    }

    var body: some View {
        let key = VolumeWheelCache.Key(mode: mode, dark: scheme == .dark,
                                       tint: (muted ? Self.mutedTint : tint).resolve(in: EnvironmentValues()),
                                       scale: max(1, displayScale))
        let c = VolumeWheelCache.canvas
        ZStack {
            Image(nsImage: VolumeWheelCache.image(for: key))
                .resizable()
                .frame(width: c.width, height: c.height)
                .id(key)
                .transition(.opacity)
            WheelRidgeLayers(value: Double(min(1, max(0, value))), dark: scheme == .dark,
                             brightness: ridgeBrightness, reduceMotion: reduceMotion, scale: max(1, displayScale))
                .frame(width: c.width, height: c.height)
        }
        .animation(reduceMotion ? nil : Motion.fade.animation, value: key)
        .frame(width: Self.slot.width, height: Self.slot.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var ridgeBrightness: Float {
        if !isEnabled { return 0.35 }
        switch activity {
        case .rest: return 0.78
        case .hover, .adjusting: return 1
        }
    }
}

/// Slot + lit wheel face, rendered through the Metal shader once per state and kept.
///
/// Keyed by *resolved* colour components, never `Color` identity (a `Color` made from a dynamic
/// `NSColor` is only equal to itself, which turned every lookup into a miss — the old follow hang).
/// Bounded: modes × appearances × app accents × scales; the cap is a backstop.
@MainActor
enum VolumeWheelCache {
    enum Mode: Hashable { case rest, hover, adjusting, muted, mutedActive, disabled }

    struct Key: Hashable {
        let mode: Mode
        let dark: Bool
        let tint: Color.Resolved
        let scale: CGFloat
    }

    /// The image is a little larger than the slot so the lips can sit outside it.
    static let margin: CGFloat = 2
    static var canvas: CGSize {
        CGSize(width: AppRowVolumeWheel.slot.width + 2 * margin, height: AppRowVolumeWheel.slot.height + 2 * margin)
    }
    static let cornerRadius: CGFloat = 4
    /// Air between the wheel and the slot wall.
    static let gap: CGFloat = 0.7
    /// The cylinder is a little taller than the opening, so the slot ends clip it before its very edge
    /// (≈ ±70° of the circumference shows).
    static var cylinderRadius: CGFloat { AppRowVolumeWheel.slot.height / 2 + 0.5 }

    private static var store: [Key: NSImage] = [:]
    private static let maxEntries = 96

    static func image(for key: Key) -> NSImage {
        if let hit = store[key] { return hit }
        if store.count >= maxEntries { store.removeAll(keepingCapacity: true) }
        let renderer = ImageRenderer(content: Face(key: key))
        renderer.scale = key.scale
        renderer.isOpaque = false
        let image = renderer.nsImage ?? NSImage(size: canvas)
        store[key] = image
        return image
    }

    private struct Face: View {
        let key: Key

        var body: some View {
            if ShaderSupport.isAvailable { shaded } else { plain }
        }

        /// Without shaders: the same slot, cavity and lit cylinder from flat fills and a vertical
        /// gradient (the shader's albedo and cavity colours), so the wheel still reads as a wheel.
        private var plain: some View {
            let s = AppRowVolumeWheel.slot, p = parameters
            let tint = Color(key.tint)
            let albedo = key.dark ? Color(white: 0.42) : Color(white: 0.87)
            let shade = key.dark ? Color(white: 0.06) : Color(white: 0.40)
            let r = VolumeWheelCache.cornerRadius, gap = VolumeWheelCache.gap
            return ZStack {
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .fill(key.dark ? Color(white: 0.04) : Color(white: 0.46))
                    .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).fill(tint.opacity(Double(p.glow) * 0.75)))
                RoundedRectangle(cornerRadius: max(0, r - gap), style: .continuous)
                    .fill(LinearGradient(stops: [.init(color: shade, location: 0), .init(color: albedo, location: 0.35),
                                                 .init(color: albedo, location: 0.6), .init(color: shade, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: max(0, r - gap), style: .continuous)
                        .fill(tint.opacity(Double(p.glow) * 0.55)))
                    .padding(gap)
            }
            .frame(width: s.width, height: s.height)
            .saturation(key.mode == .disabled ? 0 : 1)
            .opacity(key.mode == .disabled ? 0.55 : 1)
            .frame(width: canvas.width, height: canvas.height)
        }

        private var shaded: some View {
            let c = canvas, s = AppRowVolumeWheel.slot
            let p = parameters
            return Rectangle()
                .fill(.white)
                .frame(width: c.width, height: c.height)
                .colorEffect(ShaderLibrary.volumeWheel(
                    .float4(Float(c.width / 2), Float(c.height / 2), Float(s.width / 2), Float(s.height / 2)),
                    .float4(Float(VolumeWheelCache.cornerRadius), Float(VolumeWheelCache.gap), Float(VolumeWheelCache.cylinderRadius), Float(key.scale)),
                    .color(Color(key.tint)),
                    .float(p.glow), .float(p.frost), .float(key.dark ? 1 : 0), .float(key.mode == .disabled ? 1 : 0)))
        }

        private var parameters: (glow: Float, frost: Float) {
            switch key.mode {
            case .rest: (0, 0.45)
            case .hover: (0.08, 0.35)
            case .adjusting: (0.8, 0.25)
            case .muted: (0.4, 1.0)
            case .mutedActive: (0.55, 0.7)
            case .disabled: (0, 0.9)
            }
        }
    }
}

/// The knurling as Core Animation layers: one small image per ridge (a lit top edge over a shaded
/// bottom edge — a raised bar under a top light), rendered once per appearance. Ridges are placed on
/// the cylinder by angle; rolling is a keyframe animation per ridge sampled from the `snap` spring, so
/// the render server does every frame. A gradient mask fades them into the dark where the face curves
/// away, and the light never moves.
private struct WheelRidgeLayers: NSViewRepresentable {
    let value: Double
    let dark: Bool
    let brightness: Float
    let reduceMotion: Bool
    let scale: CGFloat

    func makeNSView(context: Context) -> RollView { RollView() }

    func updateNSView(_ v: RollView, context: Context) {
        v.update(value: value, dark: dark, brightness: brightness, reduceMotion: reduceMotion, scale: scale)
    }

    @MainActor
    final class RollView: NSView {
        /// Ridges around the whole circumference; about a third of them show at once.
        static let ridgeCount = 36
        static var pitch: Double { 2 * .pi / Double(ridgeCount) }
        /// 0 → 100 % is 250° (about 0.7 of a turn): each 2 % detent rolls exactly half a ridge pitch, so
        /// neighbouring values never look alike and a roll never aliases backwards.
        static var totalTurn: Double { pitch / 2 * 50 }
        /// The stop nudge: how far past 0 / 100 % the wheel springs before settling (radians).
        static let nudge: Double = 0.07
        static let ridgeHeight: CGFloat = 1.6

        private let container = CALayer()
        private let mask = CAGradientLayer()
        private var ridges: [CALayer] = []
        private var art: ArtKey?
        private var target: Double?
        /// The roll in flight, so a new target starts from where the wheel is *and* how fast it is going.
        private var flight: Flight?

        struct ArtKey: Hashable { let dark: Bool; let scale: CGFloat }
        private static var cache: [ArtKey: CGImage] = [:]

        struct Flight {
            let from: Double, to: Double, velocity: Double, start: CFTimeInterval, duration: Double, nudge: Double
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = false
            container.masksToBounds = true
            container.mask = mask
            container.actions = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull()]
            mask.actions = ["position": NSNull(), "bounds": NSNull()]
            layer?.addSublayer(container)
            for _ in 0..<Self.ridgeCount {
                let r = CALayer()
                r.contentsGravity = .resize
                r.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull(), "transform": NSNull(), "opacity": NSNull()]
                container.addSublayer(r)
                ridges.append(r)
            }
        }

        required init?(coder: NSCoder) { fatalError() }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private var wheelSize: CGSize {
            let s = AppRowVolumeWheel.slot, g = VolumeWheelCache.gap
            return CGSize(width: s.width - 2 * g, height: s.height - 2 * g)
        }

        override func layout() {
            super.layout()
            let w = wheelSize
            container.bounds = CGRect(origin: .zero, size: w)
            container.position = CGPoint(x: bounds.midX, y: bounds.midY)
            container.cornerRadius = max(0.5, VolumeWheelCache.cornerRadius - VolumeWheelCache.gap)
            mask.frame = container.bounds
            mask.colors = Self.maskStops(height: w.height).map { NSColor(white: 0, alpha: $0).cgColor }
            for r in ridges { r.bounds = CGRect(x: 0, y: 0, width: w.width, height: Self.ridgeHeight) }
            if let t = target { place(at: t) }
        }

        /// Ridge visibility down the face: how much of the face looks at the viewer (cos θ) times how
        /// much it faces the light, so the ridges are clearest just above centre and gone at the edges.
        private static func maskStops(height: CGFloat) -> [CGFloat] {
            let R = Double(VolumeWheelCache.cylinderRadius), n = 13
            let l = simd_normalize(SIMD3<Double>(-0.55, -0.45, 0.85))
            return (0..<n).map { i in
                let y = (Double(i) / Double(n - 1) - 0.5) * Double(height)
                let v = min(0.999, max(-0.999, y / R)), nz = (1 - v * v).squareRoot()
                let lit = max(0, v * l.y + nz * l.z)
                return CGFloat(pow(nz, 2.2) * (0.55 + 0.45 * lit))
            }
        }

        func update(value: Double, dark: Bool, brightness: Float, reduceMotion: Bool, scale: CGFloat) {
            let key = ArtKey(dark: dark, scale: scale)
            if key != art {
                art = key
                let image = Self.image(for: key, width: wheelSize.width)
                for r in ridges { r.contents = image; r.contentsScale = scale }
            }
            if container.opacity != brightness {
                let a = CABasicAnimation(keyPath: "opacity")
                a.fromValue = container.presentation()?.opacity ?? container.opacity
                a.duration = reduceMotion ? 0 : 0.16
                container.opacity = brightness
                container.add(a, forKey: "opacity")
            }
            let phase = value * Self.totalTurn
            guard phase != target else { return }
            let previous = target
            target = phase
            guard let previous, !reduceMotion else {
                flight = nil
                for r in ridges { r.removeAllAnimations() }
                place(at: phase)
                return
            }
            roll(from: previous, to: phase, atStop: value <= 0 || value >= 1)
        }

        // MARK: Rolling

        /// Places every ridge for a wheel angle (model values: where they rest).
        private func place(at phase: Double) {
            for (i, r) in ridges.enumerated() {
                let g = geometry(ridge: i, phase: phase)
                r.position = g.position
                r.transform = CATransform3DMakeScale(1, g.thickness, 1)
                r.opacity = g.opacity
            }
        }

        private func geometry(ridge i: Int, phase: Double) -> (position: CGPoint, thickness: CGFloat, opacity: Float) {
            // Up = louder: a growing phase carries ridges upward over the front of the wheel.
            var theta = (phase + Double(i) * Self.pitch).truncatingRemainder(dividingBy: 2 * .pi)
            if theta > .pi { theta -= 2 * .pi }
            if theta < -.pi { theta += 2 * .pi }
            let R = Double(VolumeWheelCache.cylinderRadius)
            let h = wheelSize.height
            let c = cos(theta), s = sin(theta)
            if c <= 0.02 {
                // Behind the wheel: parked just past the edge it went over, invisible.
                return (CGPoint(x: wheelSize.width / 2, y: s > 0 ? -4 : h + 4), 0.02, 0)
            }
            return (CGPoint(x: wheelSize.width / 2, y: h / 2 - R * s), CGFloat(max(0.05, c)), 1)
        }

        private func roll(from previous: Double, to phase: Double, atStop: Bool) {
            let now = CACurrentMediaTime()
            let (start, velocity) = flight.map { sample($0, at: now - $0.start) } ?? (previous, 0)
            let direction: Double = phase >= start ? 1 : -1
            let duration = settleDuration
            let f = Flight(from: start, to: phase, velocity: velocity, start: now, duration: duration,
                           nudge: atStop ? Self.nudge * direction : 0)
            flight = f

            let samples = 16
            let times = (0...samples).map { Double($0) / Double(samples) }
            let keyTimes = times.map { NSNumber(value: $0) }
            let phases = times.map { sample(f, at: $0 * duration).phase }
            for (i, r) in ridges.enumerated() {
                let g = phases.map { geometry(ridge: i, phase: $0) }
                let final = geometry(ridge: i, phase: phase)
                r.position = final.position
                r.transform = CATransform3DMakeScale(1, final.thickness, 1)
                r.opacity = final.opacity
                // Most ridges are round the back for the whole roll: nothing to animate.
                guard g.contains(where: { $0.opacity > 0 }) else { r.removeAnimation(forKey: "roll"); continue }
                let pos = CAKeyframeAnimation(keyPath: "position")
                pos.values = g.map { NSValue(point: $0.position) }
                let thick = CAKeyframeAnimation(keyPath: "transform.scale.y")
                thick.values = g.map { $0.thickness }
                var parts = [pos, thick]
                if g.contains(where: { $0.opacity == 0 }) {   // goes over an edge during the roll
                    let fade = CAKeyframeAnimation(keyPath: "opacity")
                    fade.values = g.map { $0.opacity }
                    parts.append(fade)
                }
                let group = CAAnimationGroup()
                for a in parts { a.keyTimes = keyTimes; a.duration = duration }
                group.animations = parts
                group.duration = duration
                r.add(group, forKey: "roll")
            }
        }

        /// The `snap` spring from `from` toward `to` with an initial velocity, plus the stop nudge.
        private func sample(_ f: Flight, at t: Double) -> (phase: Double, velocity: Double) {
            func u(_ t: Double) -> Double {
                let (response, damping) = Motion.snap.springParameters
                let w0 = 2 * .pi / response, u0 = f.from - f.to, v0 = f.velocity
                if damping < 1 {
                    let wd = w0 * (1 - damping * damping).squareRoot()
                    return exp(-damping * w0 * t) * (u0 * cos(wd * t) + (v0 + damping * w0 * u0) / wd * sin(wd * t))
                }
                return exp(-w0 * t) * (u0 + (v0 + w0 * u0) * t)
            }
            let tt = min(t, f.duration)
            // The nudge: a soft overshoot past the stop and back, over the first 0.22 s.
            func bump(_ t: Double) -> Double { t < 0.22 ? f.nudge * sin(.pi * t / 0.22) * (1 - t / 0.22) : 0 }
            let p = f.to + u(tt) + bump(tt)
            let dt = 1.0 / 240
            let v = tt >= f.duration ? 0 : ((f.to + u(tt + dt) + bump(tt + dt)) - p) / dt
            return (p, v)
        }

        private var settleDuration: Double {
            let (response, damping) = Motion.snap.springParameters
            // Time for the envelope to fall under 0.2 % of the step.
            return min(0.6, max(0.26, log(500) / (damping * 2 * .pi / response)))
        }

        private static func image(for key: ArtKey, width: CGFloat) -> CGImage? {
            if let hit = cache[key] { return hit }
            let view = Canvas { ctx, size in
                let inset: CGFloat = 0.4
                let lit = Path(CGRect(x: inset, y: 0, width: size.width - 2 * inset, height: 0.7))
                let shade = Path(CGRect(x: inset, y: 0.75, width: size.width - 2 * inset, height: 0.85))
                ctx.fill(lit, with: .color(.white.opacity(key.dark ? 0.55 : 0.95)))
                ctx.fill(shade, with: .color(.black.opacity(key.dark ? 0.6 : 0.32)))
            }
            .frame(width: width, height: ridgeHeight)
            let r = ImageRenderer(content: view)
            r.scale = key.scale
            r.isOpaque = false
            let image = r.cgImage
            cache[key] = image
            return image
        }
    }
}
