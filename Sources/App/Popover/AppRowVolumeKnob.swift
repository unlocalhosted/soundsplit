import AppKit
import SwiftUI

/// The knob in front of the volume number: a raised frosted-glass cylinder standing off the panel.
///
/// Built like the object it pictures:
/// - **body** — side wall + domed cap with a chamfer, lit from the top-left by a Metal shader
///   (`volumeKnob`, Shaders/VolumeKnob.metal) and its contact shadow (tight core + soft falloff,
///   down-right). Rendered once per state into a cached image (`VolumeKnobCache`), never per frame.
/// - **grip ridges** (knurling on the side wall) and the **pointer** (an engraved line on the cap) —
///   the only parts that turn, as a layer rotation. The light, the highlights and the shadow stay put,
///   which is what makes it read as a solid thing rather than a spinning picture.
///
/// It is a picture of the value, not a second control: the number's hit target covers it, so a drag
/// or a scroll on the knob or the number does the same thing.
///
/// | State     | Picture |
/// |-----------|---------|
/// | rest      | milky frost, raised, shadow down-right; pointer at −135° (0 %) … +135° (100 %) in 2 % detents |
/// | hover     | frost thins a touch, a breath of the app's accent |
/// | adjusting | pressed: sinks 0.5 pt, shadow tightens; the cap glows with the app's accent from within; the pointer steps on `snap` |
/// | 10 % mark | the grip ridges catch a glint (with the haptic detent) |
/// | muted (0) | denser frost, cool grey; pointer at −135° |
/// | disabled  | flat: no relief, no specular, no lift |
///
/// Reduce Motion: the pointer jumps (no spring), no glint, states swap without the crossfade.
struct AppRowVolumeKnob: View {
    enum Activity: Equatable { case rest, hover, adjusting }

    let value: Float
    var activity: Activity
    var isEnabled: Bool
    var tint: Color
    /// Bumped on every detent / 10 % crossing.
    var glintTrigger: Int
    var reduceMotion: Bool

    static let size: CGFloat = 24
    static let sweep: Double = 135       // degrees either side of top
    static let mutedTint = Color(red: 0.55, green: 0.60, blue: 0.68)

    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale

    private var muted: Bool { (Double(value) * 100).rounded() <= 0 }
    private var turn: Double { -Self.sweep + 2 * Self.sweep * Double(min(1, max(0, value))) }
    private var pressed: Bool { isEnabled && activity == .adjusting }

    private var mode: VolumeKnobCache.Mode {
        if !isEnabled { return .disabled }
        if muted { return activity == .adjusting ? .mutedActive : .muted }
        switch activity {
        case .rest: return .rest
        case .hover: return .hover
        case .adjusting: return .adjusting
        }
    }

    var body: some View {
        let key = VolumeKnobCache.Key(mode: mode, dark: scheme == .dark, pressed: pressed,
                                      tint: (muted ? Self.mutedTint : tint).resolve(in: EnvironmentValues()),
                                      scale: max(1, displayScale))
        let sink: CGFloat = pressed ? VolumeKnobCache.sink : 0
        ZStack {
            Image(nsImage: VolumeKnobCache.image(for: key))
                .resizable()
                .frame(width: VolumeKnobCache.canvas, height: VolumeKnobCache.canvas)
                .id(key)
                .transition(.opacity)
            // Pointer + ridges turn in the render server (CASpringAnimation): a scrub costs no
            // per-frame SwiftUI updates, and the lit body underneath is never redrawn.
            KnobTurnLayers(turn: turn, sink: sink, dark: scheme == .dark, enabled: isEnabled,
                           glintTrigger: glintTrigger, reduceMotion: reduceMotion, scale: max(1, displayScale))
                .frame(width: Self.size, height: Self.size)
        }
        .animation(reduceMotion ? nil : Motion.fade.animation, value: key)
        .frame(width: Self.size, height: Self.size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Lit knob bodies, rendered through the Metal shader once per state and kept.
///
/// Keyed by *resolved* colour components, never `Color` identity (a `Color` made from a dynamic
/// `NSColor` is only equal to itself, which turned every lookup into a miss — the old follow hang).
/// Bounded: modes × appearances × pressed × app accents × scales; the cap is a backstop.
@MainActor
enum VolumeKnobCache {
    enum Mode: Hashable { case rest, hover, adjusting, muted, mutedActive, disabled }

    struct Key: Hashable {
        let mode: Mode
        let dark: Bool
        let pressed: Bool
        let tint: Color.Resolved
        let scale: CGFloat
    }

    /// The image is larger than the knob so the shadow can fall outside it.
    static let canvas: CGFloat = AppRowVolumeKnob.size + 10
    static let wallRadius: CGFloat = AppRowVolumeKnob.size / 2
    static let capRadius: CGFloat = AppRowVolumeKnob.size / 2 - 2.3
    /// The cap sits up-left of the footprint (a slightly oblique view), so the wall shows bottom-right.
    static let capOffset = CGSize(width: -0.45, height: -0.85)
    static let sink: CGFloat = 0.5
    static let ridgeCount = 30

    private static var store: [Key: NSImage] = [:]
    private static let maxEntries = 96

    static func image(for key: Key) -> NSImage {
        if let hit = store[key] { return hit }
        if store.count >= maxEntries { store.removeAll(keepingCapacity: true) }
        let renderer = ImageRenderer(content: Body(key: key))
        renderer.scale = key.scale
        renderer.isOpaque = false
        let image = renderer.nsImage ?? NSImage(size: CGSize(width: canvas, height: canvas))
        store[key] = image
        return image
    }

    private struct Body: View {
        let key: Key

        var body: some View {
            let c = Float(canvas / 2)
            let sink = Float(key.pressed ? VolumeKnobCache.sink : 0)
            let p = parameters
            let flat: Float = key.mode == .disabled ? 1 : 0
            ZStack {
                // Contact shadow: a tight dark core and a soft falloff, down-right of the light.
                // Pressed: the knob is nearer the panel, so both tighten.
                if key.mode != .disabled {
                    Circle()
                        .fill(.black.opacity(key.dark ? 0.55 : 0.30))
                        .frame(width: wallRadius * 2 - 0.6, height: wallRadius * 2 - 0.6)
                        .offset(x: key.pressed ? 0.35 : 0.7, y: key.pressed ? 1.3 : 1.5)
                        .blur(radius: key.pressed ? 0.7 : 1.0)
                    Circle()
                        .fill(.black.opacity(key.dark ? 0.32 : 0.15))
                        .frame(width: wallRadius * 2 + 1, height: wallRadius * 2 + 1)
                        .offset(x: key.pressed ? 0.8 : 1.5, y: key.pressed ? 2.3 : 3.2)
                        .blur(radius: key.pressed ? 2.0 : 3.0)
                } else {
                    Circle()
                        .fill(.black.opacity(key.dark ? 0.25 : 0.10))
                        .frame(width: wallRadius * 2, height: wallRadius * 2)
                        .offset(y: 0.6)
                        .blur(radius: 0.8)
                }
                Rectangle()
                    .fill(.white)
                    .frame(width: canvas, height: canvas)
                    .colorEffect(ShaderLibrary.volumeKnob(
                        .float3(c, c + sink, Float(wallRadius)),
                        .float3(c + Float(capOffset.width), c + Float(capOffset.height) + sink, Float(capRadius)),
                        .color(Color(key.tint)),
                        .float(p.glow), .float(p.frost), .float(key.dark ? 1 : 0), .float(flat),
                        .float(Float(key.scale))))
            }
            .frame(width: canvas, height: canvas)
        }

        private var parameters: (glow: Float, frost: Float) {
            switch key.mode {
            case .rest: (0, 0.5)
            case .hover: (0.12, 0.4)
            case .adjusting: (0.85, 0.22)
            case .muted: (0.3, 0.95)
            case .mutedActive: (0.45, 0.7)
            case .disabled: (0, 0.9)
            }
        }
    }
}

/// Knurling on the visible side wall: engraved ticks (a shade line and a lit line beside it).
/// Rendered once per appearance into a layer image (KnobTurnLayers).
private struct KnobRidges: View {
    let dark: Bool
    let lit: Double
    /// Only the lit edges (the glint layer).
    var litOnly = false

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r0 = VolumeKnobCache.wallRadius - 1.15, r1 = VolumeKnobCache.wallRadius - 0.25
            var shade = Path(), light = Path()
            for i in 0..<VolumeKnobCache.ridgeCount {
                let a = Double(i) / Double(VolumeKnobCache.ridgeCount) * 2 * .pi
                shade.move(to: CGPoint(x: c.x + r0 * cos(a), y: c.y + r0 * sin(a)))
                shade.addLine(to: CGPoint(x: c.x + r1 * cos(a), y: c.y + r1 * sin(a)))
                let b = a + 0.045
                light.move(to: CGPoint(x: c.x + r0 * cos(b), y: c.y + r0 * sin(b)))
                light.addLine(to: CGPoint(x: c.x + r1 * cos(b), y: c.y + r1 * sin(b)))
            }
            if litOnly {
                ctx.stroke(light, with: .color(.white.opacity(0.8)), lineWidth: 0.55)
            } else {
                ctx.stroke(shade, with: .color(.black.opacity(dark ? 0.32 : 0.14)), lineWidth: 0.5)
                ctx.stroke(light, with: .color(.white.opacity(dark ? 0.22 : 0.5)), lineWidth: 0.4)
            }
        }
        .frame(width: AppRowVolumeKnob.size, height: AppRowVolumeKnob.size)
    }
}

/// The pointer: an engraved line on the cap (a groove and its lit lower lip).
private struct KnobPointer: View {
    let dark: Bool
    let enabled: Bool

    var body: some View {
        let r = VolumeKnobCache.capRadius
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            var groove = Path()
            groove.move(to: CGPoint(x: c.x, y: c.y - r * 0.80))
            groove.addLine(to: CGPoint(x: c.x, y: c.y - r * 0.34))
            ctx.stroke(groove.offsetBy(dx: 0.35, dy: 0.45), with: .color(dark ? Color.black.opacity(0.35) : Color.white.opacity(0.7)),
                       style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            ctx.stroke(groove, with: .color(Color(white: dark ? 0.92 : 0.18).opacity(enabled ? 0.85 : 0.45)),
                       style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        .frame(width: r * 2, height: r * 2)
    }
}

/// The turning parts as Core Animation layers. Images are rendered once per appearance and kept;
/// rotation and the pressed sink are `CASpringAnimation`s with the `snap` token's physics; the glint is
/// an opacity keyframe on a lit copy of the ridges.
private struct KnobTurnLayers: NSViewRepresentable {
    let turn: Double
    let sink: CGFloat
    let dark: Bool
    let enabled: Bool
    let glintTrigger: Int
    let reduceMotion: Bool
    let scale: CGFloat

    func makeNSView(context: Context) -> TurnView { TurnView() }

    func updateNSView(_ v: TurnView, context: Context) {
        v.update(turn: turn, sink: sink, dark: dark, enabled: enabled, glintTrigger: glintTrigger,
                 reduceMotion: reduceMotion, scale: scale)
    }

    @MainActor
    final class TurnView: NSView {
        private let ridges = CALayer(), glint = CALayer(), pointer = CALayer()
        private var art: ArtKey?
        private var turn: Double?
        private var sink: CGFloat = 0
        private var glintTrigger: Int?

        struct ArtKey: Hashable { let dark: Bool; let enabled: Bool; let scale: CGFloat }
        private static var cache: [ArtKey: (ridges: CGImage?, lit: CGImage?, pointer: CGImage?)] = [:]

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = false
            for l in [ridges, glint, pointer] {
                l.contentsGravity = .resize
                l.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull(), "transform": NSNull(), "opacity": NSNull()]
                layer?.addSublayer(l)
            }
            glint.opacity = 0
        }

        required init?(coder: NSCoder) { fatalError() }

        /// Flipped: the backing layer is geometry-flipped, so +y is down and a positive z rotation is
        /// clockwise — the same as SwiftUI's rotationEffect.
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            place()
        }

        private func place() {
            let s = AppRowVolumeKnob.size, r = VolumeKnobCache.capRadius
            let mid = CGPoint(x: bounds.midX, y: bounds.midY)
            ridges.bounds = CGRect(x: 0, y: 0, width: s, height: s)
            glint.bounds = ridges.bounds
            pointer.bounds = CGRect(x: 0, y: 0, width: r * 2, height: r * 2)
            ridges.position = CGPoint(x: mid.x, y: mid.y + sink)
            glint.position = ridges.position
            pointer.position = CGPoint(x: mid.x + VolumeKnobCache.capOffset.width,
                                       y: mid.y + VolumeKnobCache.capOffset.height + sink)
        }

        func update(turn newTurn: Double, sink newSink: CGFloat, dark: Bool, enabled: Bool, glintTrigger trigger: Int,
                    reduceMotion: Bool, scale: CGFloat) {
            let key = ArtKey(dark: dark, enabled: enabled, scale: scale)
            if key != art {
                art = key
                let images = Self.images(for: key)
                ridges.contents = images.ridges; glint.contents = images.lit; pointer.contents = images.pointer
                for l in [ridges, glint, pointer] { l.contentsScale = scale }
            }
            if newSink != sink {
                sink = newSink
                let layers = [ridges, glint, pointer]
                let from = layers.map { $0.presentation()?.position ?? $0.position }
                place()
                if !reduceMotion {
                    for (l, f) in zip(layers, from) { spring(l, "position", from: NSValue(point: f), to: NSValue(point: l.position)) }
                }
            }
            if newTurn != turn {
                let first = turn == nil
                turn = newTurn
                let to = CATransform3DMakeRotation(CGFloat(newTurn * .pi / 180), 0, 0, 1)
                for l in [ridges, glint, pointer] {
                    let from = l.presentation()?.transform ?? l.transform
                    l.transform = to
                    if !reduceMotion && !first { spring(l, "transform", from: NSValue(caTransform3D: from), to: NSValue(caTransform3D: to)) }
                }
            }
            if let last = glintTrigger, trigger != last, enabled, !reduceMotion {
                let a = CAKeyframeAnimation(keyPath: "opacity")
                a.values = [0, 1, 0]
                a.keyTimes = [0, 0.24, 1]
                a.duration = 0.34
                glint.add(a, forKey: "glint")
            }
            glintTrigger = trigger
        }

        private func spring(_ l: CALayer, _ keyPath: String, from: Any, to: Any) {
            let (response, damping) = Motion.snap.springParameters
            let a = CASpringAnimation(keyPath: keyPath)
            a.mass = 1
            a.stiffness = pow(2 * .pi / response, 2)
            a.damping = 4 * .pi * damping / response
            a.fromValue = from
            a.toValue = to
            a.duration = a.settlingDuration
            l.add(a, forKey: keyPath)
        }

        private static func images(for key: ArtKey) -> (ridges: CGImage?, lit: CGImage?, pointer: CGImage?) {
            if let hit = cache[key] { return hit }
            func render<V: View>(_ v: V) -> CGImage? {
                let r = ImageRenderer(content: v)
                r.scale = key.scale
                r.isOpaque = false
                return r.cgImage
            }
            let out = (render(KnobRidges(dark: key.dark, lit: 0)),
                       render(KnobRidges(dark: key.dark, lit: 1, litOnly: true)),
                       render(KnobPointer(dark: key.dark, enabled: key.enabled)))
            cache[key] = out
            return out
        }
    }
}
