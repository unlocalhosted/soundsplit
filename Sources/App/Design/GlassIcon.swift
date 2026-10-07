import AppKit
import SwiftUI

// MARK: - Material

/// The Frosted Glass material. One light, top-left, for every icon in the app.
/// Soft frost is rest; dense frost (colour drained to cool grey) is blocked; thin frost with the
/// accent glowing through from behind is sound flowing.
struct GlassMaterial {
    let spec: Color, line: Color, shade: Color, shadow: Color, milk: Color, ink: Color, amber: Color
    let body: (Color, Color)
    let tube: (Color, Color, Color)
    let shadeAlpha: Double
    let milkMax: Double
    /// Blur (grid units) of what is seen through the glass at rest and at full frost.
    let lensBlur: Double, frostBlur: Double
    let rimWidth: Double
    let causticStrength: Double

    static func frosted(_ scheme: ColorScheme) -> GlassMaterial {
        scheme == .dark
            ? GlassMaterial(
                spec: .white.opacity(0.86), line: .white.opacity(0.2), shade: .black, shadow: .black.opacity(0.62),
                milk: Color(red: 0.45, green: 0.47, blue: 0.53), ink: Color(red: 0.04, green: 0.05, blue: 0.07),
                amber: Color(red: 0.96, green: 0.62, blue: 0.04),
                body: (.white.opacity(0.32), .white.opacity(0.14)),
                tube: (.white.opacity(0.55), Color(red: 0.86, green: 0.88, blue: 0.92).opacity(0.3), Color(red: 0.47, green: 0.5, blue: 0.57).opacity(0.45)),
                shadeAlpha: 0.2, milkMax: 0.85, lensBlur: 0.6, frostBlur: 1.6, rimWidth: 0.7, causticStrength: 0.55)
            : GlassMaterial(
                spec: .white.opacity(0.96), line: Color(red: 0.06, green: 0.08, blue: 0.16).opacity(0.16),
                shade: Color(red: 0.05, green: 0.08, blue: 0.15), shadow: Color(red: 0.06, green: 0.08, blue: 0.17).opacity(0.3),
                milk: Color(red: 0.957, green: 0.965, blue: 0.98), ink: Color(red: 0.17, green: 0.2, blue: 0.25),
                amber: Color(red: 0.88, green: 0.54, blue: 0),
                body: (.white.opacity(0.88), Color(red: 0.925, green: 0.937, blue: 0.965).opacity(0.66)),
                tube: (.white.opacity(0.95), Color(red: 0.886, green: 0.902, blue: 0.94).opacity(0.8), Color(red: 0.59, green: 0.63, blue: 0.71).opacity(0.7)),
                shadeAlpha: 0.12, milkMax: 0.9, lensBlur: 0.6, frostBlur: 1.6, rimWidth: 0.7, causticStrength: 0.5)
    }
}

// MARK: - Visibility (animation budget)

private struct GlassAnimationsVisibleKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// False while the hosting window is occluded or minimised: Glass timelines pause.
    var glassAnimationsVisible: Bool {
        get { self[GlassAnimationsVisibleKey.self] }
        set { self[GlassAnimationsVisibleKey.self] = newValue }
    }
}

/// Tracks the hosting window's occlusion and publishes it as `glassAnimationsVisible`.
struct GlassVisibilityReader: ViewModifier {
    /// Debug snapshots render windows nobody can see; their Glass icons should still animate.
    @MainActor static var forceVisible = false
    @State private var visible = true
    func body(content: Content) -> some View {
        content
            .environment(\.glassAnimationsVisible, visible)
            .background(OcclusionProbe(visible: $visible).frame(width: 0, height: 0))
    }

    private struct OcclusionProbe: NSViewRepresentable {
        @Binding var visible: Bool
        func makeNSView(context: Context) -> ProbeView { ProbeView(onChange: { visible = $0 }) }
        func updateNSView(_ view: ProbeView, context: Context) {}
    }

    final class ProbeView: NSView {
        let onChange: (Bool) -> Void
        private var token: NSObjectProtocol?
        init(onChange: @escaping (Bool) -> Void) { self.onChange = onChange; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("unused") }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let token { NotificationCenter.default.removeObserver(token) }
            guard let window else { return }
            token = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let window = self.window else { return }
                    self.onChange(window.occlusionState.contains(.visible) || GlassVisibilityReader.forceVisible)
                }
            }
        }
    }
}

extension View {
    /// Apply once per window that shows animated Glass icons.
    func glassVisibilityTracking() -> some View { modifier(GlassVisibilityReader()) }
}

// MARK: - View

/// A Glass icon. Each part's material layers are rasterised once (equatable canvases); events and
/// level only drive GPU-composited properties: part transform, layer opacity, blur radius, the
/// backlight's gradient mask, and the Metal effects (glint, backlight front, frost grain, ripple).
/// At rest nothing ticks. Low Power Mode and Reduce Transparency drop the Metal effects.
struct GlassIconView: View, @MainActor Equatable {
    let icon: Icon
    var size: CGFloat
    var tint: Color
    var secondaryTint: Color
    var isTinted: Bool
    var motion: GlassMotion?
    var label: String?
    /// Hero icons (onboarding, About) may run the Metal lens ripple on every live peak. Off by
    /// default: sustained live motion then stays on the Core Animation path, which costs ~0.3 % CPU per icon.
    var heroEffects: Bool

    /// Motion reaches the body through `GlassMotion`/`GlassClock` observation, not through this
    /// comparison: an icon whose inputs are unchanged is not re-composed when its row rebuilds.
    static func == (a: GlassIconView, b: GlassIconView) -> Bool {
        a.icon == b.icon && a.size == b.size && a.tint == b.tint && a.secondaryTint == b.secondaryTint
            && a.isTinted == b.isTinted && a.motion === b.motion && a.label == b.label && a.heroEffects == b.heroEffects
    }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.glassAnimationsVisible) private var visible
    @Environment(\.displayScale) private var displayScale

    init(_ icon: Icon, size: CGFloat, tint: Color = .accentColor, secondaryTint: Color = Color(red: 0.06, green: 0.62, blue: 0.56),
         isTinted: Bool = false, motion: GlassMotion? = nil, label: String? = nil, heroEffects: Bool = false) {
        self.icon = icon; self.size = size; self.tint = tint; self.secondaryTint = secondaryTint
        self.isTinted = isTinted; self.motion = motion; self.label = label; self.heroEffects = heroEffects
    }

    var body: some View {
        Group {
            if let motion {
                if motion.isActive, !motion.isEventRunning, !(heroEffects && size >= 48), visible {
                    // Level / loops on list-size icons: Core Animation layers drive themselves from the clock.
                    GlassLayerHost(motion: motion, icon: icon,
                                   images: GlassLayerCache.images(for: GlassLayerStyle(icon: icon, size: size, dark: scheme == .dark, tint: tint, secondary: secondaryTint),
                                                                  scale: displayScale, shaders: shadersAllowed),
                                   size: size, scale: displayScale, reduceTransparency: reduceTransparency)
                        .frame(width: size, height: size)
                } else {
                    // Events and large icons: SwiftUI Canvas + Metal effects on the shared display-synchronised clock.
                    let live = motion.isActive && visible
                    composed(live ? motion.pose(at: GlassClock.shared.now) : motion.pose(at: .greatestFiniteMagnitude))
                }
            } else {
                composed(GlassMotion.staticPose(for: icon, tinted: isTinted))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(label == nil)
        .accessibilityLabel(Text(label ?? icon.title))
    }

    private var shadersAllowed: Bool { ShaderSupport.isAvailable && !reduceTransparency && !ProcessInfo.processInfo.isLowPowerModeEnabled }

    @ViewBuilder
    private func composed(_ pose: GlassPose) -> some View {
        let canvasSize = CGSize(width: size, height: size)
        let k = size / IconGrid.size
        let shaders = shadersAllowed
        let rippleCenter = icon.glass?.part("wave-1")?.anchor ?? CGPoint(x: 12, y: 12)
        let mapper = GlassPoseMapper(icon: icon, pose: pose)
        let style = GlassLayerStyle(icon: icon, size: size, dark: scheme == .dark, tint: tint, secondary: secondaryTint)
        let frost = reduceTransparency ? max(pose.frost, 0.7) : pose.frost
        let parts = (icon.glass?.parts ?? []).map { ($0, mapper.state(for: $0, frost: frost, k: k)) }
        let images = GlassLayerCache.images(for: style, scale: displayScale, shaders: shaders)
        let canvas = Canvas(opaque: false, rendersAsynchronously: false) { context, area in
            for (part, state) in parts {
                GlassCompositor(part: part, state: state, images: images[part.id] ?? [:], size: area, scale: displayScale).draw(in: &context)
            }
        }
        .frame(width: size, height: size)
        // Effects are attached only while one runs: a disabled effect still costs an offscreen pass.
        let fillFront = shaders && pose.fill > 0.01 && pose.fill < 1 && pose.tint > 0.05
        let glint = shaders && pose.isGlinting
        let ripple = shaders && heroEffects && size >= 48 && pose.ripple > 0.002   // sub-point below 48 pt: invisible
        if !(fillFront || glint || ripple) {
            canvas
        } else {
        canvas
        .colorEffect(ShaderLibrary.glassFillFront(.float2(canvasSize), .float(pose.fill), .float(pose.fillFromTrailing ? 1 : 0),
                                                  .float(min(1, pose.tint)), .color(tint)),
                     isEnabled: fillFront)
        .colorEffect(ShaderLibrary.glassGlint(.float2(canvasSize), .float(pose.glint), .float(pose.glintFromTrailing ? 1 : 0), .float(0.9)),
                     isEnabled: glint)
        .distortionEffect(ShaderLibrary.glassRipple(.float2(CGPoint(x: rippleCenter.x * k, y: rippleCenter.y * k)),
                                                    .float(pose.rippleRadius * 13 * k), .float(pose.ripple * 0.45 * k), .float(1.6 * k)),
                          maxSampleOffset: CGSize(width: 0.5 * k, height: 0.5 * k),
                          isEnabled: ripple)
        }
    }
}

/// Per-part dynamic values, in points where geometric.
struct GlassPartState {
    var transform: CGAffineTransform = .identity
    var opacity: Double = 1
    var tint: Double = 0
    var frost: Double = 0
    var seenBlur: Double = 0
    var seenOpacity: Double = 0.3
    var fill: Double = 1.2
    var fillFromTrailing = false
    var sweep: Double = -1
    // shadow
    var shadowScaleX: Double = 1
    var shadowBlur: Double = 1
    var shadowOpacity: Double = 1
    var caustic: Double = 0
}

/// Maps a pose to each part's transform and material amounts (the event semantics live here).
struct GlassPoseMapper {
    let icon: Icon
    let pose: GlassPose

    private static let lockParts: Set<String> = ["shackle", "body", "keyhole", "shadow"]
    private static let dimmedWhenPaused: Set<String> = ["path-out", "receiver"]

    private func scaleAbout(_ sx: Double, _ sy: Double, _ p: CGPoint) -> CGAffineTransform {
        CGAffineTransform(translationX: -p.x, y: -p.y).concatenating(CGAffineTransform(scaleX: sx, y: sy)).concatenating(CGAffineTransform(translationX: p.x, y: p.y))
    }
    private func rotateAbout(_ degrees: Double, _ p: CGPoint) -> CGAffineTransform {
        CGAffineTransform(translationX: -p.x, y: -p.y).concatenating(CGAffineTransform(rotationAngle: degrees * .pi / 180)).concatenating(CGAffineTransform(translationX: p.x, y: p.y))
    }

    func state(for part: GlassPart, frost: Double, k: Double) -> GlassPartState {
        var s = GlassPartState()
        let (t, opacity) = gridTransform(for: part)
        // Grid-unit transform -> points (the view maps the 24 grid onto size × size exactly).
        s.transform = CGAffineTransform(scaleX: 1 / k, y: 1 / k).concatenating(t).concatenating(CGAffineTransform(scaleX: k, y: k))
        s.opacity = opacity
        s.tint = tintAmount(for: part)
        s.frost = frost
        s.seenBlur = (0.6 + frost * 1.0) * k
        s.seenOpacity = 0.3 * (1 - 0.5 * frost)
        s.fill = pose.fill; s.fillFromTrailing = pose.fillFromTrailing
        s.sweep = part.id == "body" ? pose.sweep : -1
        let h = min(1, max(0, -pose.drop / 4))
        s.shadowScaleX = (1 - pose.react * 0.084) * (1 - 0.4 * h)
        s.shadowBlur = (0.75 + 1.25 * h) * k
        s.shadowOpacity = 1 - 0.6 * h
        s.caustic = pose.caustic * (0.4 + pose.tint)
        return s
    }

    func gridTransform(for part: GlassPart) -> (CGAffineTransform, Double) {
        var t = CGAffineTransform.identity
        var opacity = 1.0
        let a = part.anchor ?? CGPoint(x: 12, y: 12)
        let isLock = icon == .lock || icon == .lockOpen
        switch part.id {
        case "shackle" where isLock:
            let stretch = min(0.12, max(0, -pose.liftVelocity * 0.004))      // elastic, area preserving
            t = scaleAbout(1 / (1 + stretch), 1 + stretch, a)
                .concatenating(rotateAbout(pose.swing, a))
                .concatenating(CGAffineTransform(translationX: 0, y: pose.lift))
        case "cup-l", "cup-r":
            let s = pose.react * 0.06, dir: Double = part.id == "cup-l" ? 1 : -1
            t = scaleAbout(1 - s, 1 / (1 - s), a).concatenating(CGAffineTransform(translationX: dir * pose.react, y: 0))
        case "band": t = scaleAbout(1 - pose.react * 0.06, 1, a)
        case "base": t = scaleAbout(1 + 0.03 * pose.react, 1, a)
        case "screen" where icon == .deviceDisplay: t = scaleAbout(1 + 0.03 * pose.react, 1 + 0.03 * pose.react, a)
        case "woofer": t = scaleAbout(1 + 0.06 * pose.react, 1 + 0.06 * pose.react, a)
        case "knob": t = rotateAbout(30 * pose.react, a)
        case "square-a": t = CGAffineTransform(translationX: 0.7 * pose.react, y: 0.7 * pose.react)
        case "square-b": t = CGAffineTransform(translationX: -0.7 * pose.react, y: -0.7 * pose.react)
        case "wave-1", "wave-2", "wave-3":
            let i = Int(part.id.suffix(1))! - 1
            opacity = pose.waveOpacity[i]
            t = scaleAbout(1 + pose.waveScale, 1 + pose.waveScale, a)
        case "bars":
            opacity = pose.barsOpacity
            t = CGAffineTransform(translationX: 0, y: pose.bars)
        case "path-in" where icon == .statusError: t = CGAffineTransform(translationX: -pose.recoil, y: 0)
        case "path-out" where icon == .statusError: t = CGAffineTransform(translationX: pose.recoil, y: 0)
        case "cross":
            let s = max(0.6, pose.cross)
            opacity = min(1, pose.cross / 0.6)
            t = scaleAbout(s, s, a)
        case "receiver":
            opacity = pose.receiver
            t = CGAffineTransform(translationX: pose.recoil, y: 0)
        case "branch": t = scaleAbout(1, 1 + 0.5 * pose.merge, a)
        case let id where id.hasPrefix("dot-"):
            let i = Int(id.suffix(1))! - 1
            if pose.dotsPhase >= 0 { opacity = Int(pose.dotsPhase * 5) == i ? 1 : 0.35 } else { opacity = pose.dots }
        case "path" where isLock: opacity = 1 - 0.6 * pose.pathDim
        default: break
        }
        if icon == .statusPaused, GlassPoseMapper.dimmedWhenPaused.contains(part.id) { opacity *= 1 - 0.6 * pose.pathDim }
        if isLock, GlassPoseMapper.lockParts.contains(part.id) {
            let f = 1 - 0.1 * pose.lockFade
            t = t.concatenating(CGAffineTransform(translationX: 0, y: pose.dip)).concatenating(scaleAbout(f, f, CGPoint(x: 12, y: 15)))
            opacity *= 1 - pose.lockFade
        }
        if part.id != "shadow" {   // appear: drop and jelly-land; the shadow stays on the table
            let j = pose.squash * 0.06
            t = t.concatenating(CGAffineTransform(translationX: 0, y: pose.drop))
                .concatenating(scaleAbout(1 + j, 1 / (1 + j), CGPoint(x: 12, y: 21.5)))
        }
        return (t, opacity * pose.appear)
    }

    private func tintAmount(for part: GlassPart) -> Double {
        guard part.tint != .none else { return 0 }
        switch part.id {
        case "wave-1": return pose.waveTint[0]
        case "wave-2": return pose.waveTint[1]
        case "wave-3": return pose.waveTint[2]
        case "source" where icon == .statusLive: return pose.sourceTint
        case "arc-1": return min(1, pose.tint + pose.arcGlow[0] * 0.6)
        case "arc-2": return min(1, pose.tint + pose.arcGlow[1] * 0.6)
        default: return pose.tint
        }
    }
}

/// Everything a layer's pixels depend on. Equal style, equal pixels: the canvas is not redrawn.
///
/// Colours are compared by their resolved components, never by `Color` identity: a `Color` made
/// from a dynamic `NSColor` (`DeviceTransport.accent`, built fresh on every call) is only equal to
/// itself, so keying on it made every body evaluation a cache miss. Each miss re-rendered every
/// stage through `ImageRenderer`, grew the cache forever, and handed RenderBox brand-new images to
/// upload, which allocated new IOSurfaces in the commit (the follow-transition hang).
struct GlassLayerStyle: Hashable {
    let icon: Icon
    let size: CGFloat
    let dark: Bool
    let tint: Color
    let secondary: Color
    private let tintKey: Color.Resolved
    private let secondaryKey: Color.Resolved

    init(icon: Icon, size: CGFloat, dark: Bool, tint: Color, secondary: Color) {
        self.icon = icon; self.size = size; self.dark = dark; self.tint = tint; self.secondary = secondary
        // Resolved in the same default environment the off-screen ImageRenderer draws them in.
        let environment = EnvironmentValues()
        tintKey = tint.resolve(in: environment)
        secondaryKey = secondary.resolve(in: environment)
    }

    static func == (a: Self, b: Self) -> Bool {
        a.icon == b.icon && a.size == b.size && a.dark == b.dark && a.tintKey == b.tintKey && a.secondaryKey == b.secondaryKey
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(icon); hasher.combine(size); hasher.combine(dark)
        hasher.combine(tintKey); hasher.combine(secondaryKey)
    }
}

/// Composites one part from its cached layer images. Per frame this is a handful of image draws
/// with a transform and opacities; nothing is re-rasterised and no views are rebuilt.
struct GlassCompositor {
    let part: GlassPart
    let state: GlassPartState
    let images: [GlassStage: CGImage]
    let size: CGSize
    let scale: CGFloat

    func draw(in context: inout GraphicsContext) {
        let rect = CGRect(origin: .zero, size: size)
        func put(_ stage: GlassStage, _ opacity: Double, in c: inout GraphicsContext) {
            guard opacity > 0.002, let image = images[stage] else { return }
            var g = c
            g.opacity = opacity
            g.draw(Image(decorative: image, scale: scale), in: rect)
        }
        if images[.shadow] != nil {
            // The shadow stays on the table: it only tightens, softens and fades.
            var c = context
            let box = part.layers.first?.gridPath.boundingRect ?? .zero
            let k = size.width / IconGrid.size
            let cx = box.midX * k
            c.concatenate(CGAffineTransform(translationX: cx, y: 0).scaledBy(x: state.shadowScaleX, y: 1).translatedBy(x: -cx, y: 0))
            let soft = min(1, max(0, (state.shadowBlur / max(k, 0.001) - 0.75) / 1.25))
            put(.shadow, state.shadowOpacity * (1 - soft), in: &c)
            put(.shadowFar, state.shadowOpacity * soft, in: &c)
            put(.caustic, min(1, state.caustic) * (1 - soft), in: &c)
            return
        }
        var c = context
        c.opacity = state.opacity
        c.concatenate(state.transform)
        put(.base, 1, in: &c)
        if images[.seen] != nil {
            let f = min(1, max(0, state.frost))
            put(.seen, state.seenOpacity * (1 - f), in: &c)
            put(.seenFrost, state.seenOpacity * f, in: &c)
        }
        if state.tint > 0.002, images[.tint] != nil, state.fill >= 1.12 {
            put(.tint, state.tint, in: &c)       // steady state: a plain draw, no mask pass
        } else if state.tint > 0.002, let tintImage = images[.tint] {
            var t = c
            t.opacity = state.tint
            t.drawLayer { g in
                g.draw(Image(decorative: tintImage, scale: scale), in: rect)
                // Backlight fills from the source side: mask with a soft moving edge.
                let p = min(1, max(0, state.fill)), e = min(1, max(p + 0.0001, state.fill + 0.12))
                let x0 = size.width / 24, x1 = size.width * 23 / 24
                g.blendMode = .destinationIn
                g.fill(Path(rect.insetBy(dx: -size.width, dy: -size.height)),
                       with: .linearGradient(Gradient(stops: [.init(color: .white, location: p), .init(color: .white.opacity(0), location: e)]),
                                             startPoint: CGPoint(x: state.fillFromTrailing ? x1 : x0, y: 0),
                                             endPoint: CGPoint(x: state.fillFromTrailing ? x0 : x1, y: 0)))
            }
        }
        put(.milk, state.frost, in: &c)
        if state.sweep >= 0, let clip = images[.clip] {
            // The lock's only loop: a soft highlight drifting across the frost while macOS waits.
            let ph = state.sweep, e = ph < 0.5 ? 4 * ph * ph * ph : 1 - pow(-2 * ph + 2, 3) / 2
            c.drawLayer { g in
                let x = size.width * (0.22 + 0.56 * e)
                var band = Path()
                band.addLines([CGPoint(x: x - size.width * 0.06, y: 0), CGPoint(x: x + size.width * 0.12, y: 0),
                               CGPoint(x: x + size.width * 0.02, y: size.height), CGPoint(x: x - size.width * 0.16, y: size.height)])
                g.fill(band, with: .linearGradient(Gradient(colors: [.white.opacity(0), .white.opacity(0.55 * sin(.pi * ph)), .white.opacity(0)]),
                                                   startPoint: CGPoint(x: x - size.width * 0.16, y: 0), endPoint: CGPoint(x: x + size.width * 0.12, y: 0)))
                g.blendMode = .destinationIn
                g.draw(Image(decorative: clip, scale: scale), in: rect)
            }
        }
        put(.top, 1, in: &c)
    }
}

/// Rasterised layer stages, keyed by everything their pixels depend on. Built once per style and
/// display scale (on first use), then shared by every view showing that icon.
@MainActor
enum GlassLayerCache {
    private struct Key: Hashable { let style: GlassLayerStyle; let scale: CGFloat; let shaders: Bool }
    private static var store: [Key: [String: [GlassStage: CGImage]]] = [:]
    private static let maxEntries = 256

    static func images(for style: GlassLayerStyle, scale: CGFloat, shaders: Bool = ShaderSupport.isAvailable) -> [String: [GlassStage: CGImage]] {
        let key = Key(style: style, scale: max(1, scale), shaders: shaders)
        if let hit = store[key] { return hit }
        // Bounded by icons × sizes × appearances × tints in practice; the cap is a backstop so an
        // unstable key can never again turn into unbounded rendering and IOSurface growth.
        if store.count >= maxEntries { store.removeAll(keepingCapacity: true) }
        var out: [String: [GlassStage: CGImage]] = [:]
        for part in style.icon.glass?.parts ?? [] {
            var stages: [GlassStage: CGImage] = [:]
            for stage in GlassStage.allCases where stage.applies(to: part) {
                // The frost grain shader is baked into the milk layer once, on the GPU, instead of running every frame.
                let grain = stage == .milk && style.size >= 32 && shaders
                let renderer = ImageRenderer(content: GlassLayerCanvas(partID: part.id, stage: stage, style: style)
                    .colorEffect(ShaderLibrary.glassFrostGrain(.float(1)), isEnabled: grain))
                renderer.scale = key.scale
                renderer.isOpaque = false
                if let cg = renderer.cgImage { stages[stage] = cg }
            }
            out[part.id] = stages
        }
        store[key] = out
        return out
    }
}

enum GlassStage: Hashable, CaseIterable {
    case base, seen, seenFrost, clip, tint, milk, top, shadow, shadowFar, caustic

    func applies(to part: GlassPart) -> Bool {
        let hasShadow = part.layers.contains { $0.kind == .shadow }
        let hasBody = part.layers.contains { $0.kind == .body }
        switch self {
        case .shadow, .shadowFar, .caustic: return hasShadow
        case .seen, .seenFrost: return hasBody && part.sees != nil
        case .clip: return hasBody && part.id == "body"
        case .tint: return !hasShadow && part.tint != .none
        case .base, .milk, .top: return !hasShadow
        }
    }
}

/// One stage of one part, drawn at rest. Rendered off-screen into the cache.
struct GlassLayerCanvas: View {
    let partID: String
    let stage: GlassStage
    let style: GlassLayerStyle

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: false) { context, size in
            guard let glyph = style.icon.glass, let part = glyph.part(partID) else { return }
            GlassStageRenderer(glyph: glyph, part: part, style: style, material: .frosted(style.dark ? .dark : .light))
                .draw(stage, in: &context, size: size)
        }
        .frame(width: style.size, height: style.size)
    }
}

/// Draws one stage of a part at rest. Light is top-left.
struct GlassStageRenderer {
    let glyph: GlassGlyph
    let part: GlassPart
    let style: GlassLayerStyle
    let material: GlassMaterial

    private var accent: Color { part.tint == .secondary ? style.secondary : style.tint }

    func draw(_ stage: GlassStage, in ctx: inout GraphicsContext, size: CGSize) {
        let k = min(size.width, size.height) / IconGrid.size
        let grid = CGAffineTransform(scaleX: k, y: k)
        let m = material
        for layer in part.layers {
            let path = layer.gridPath.applying(grid)
            let box = path.boundingRect
            switch (stage, layer.kind) {
            case (.shadow, .shadow), (.shadowFar, .shadow):
                var c = ctx
                c.addFilter(.blur(radius: (stage == .shadow ? 0.75 : 2) * k))
                c.fill(path, with: .color(m.shadow))
            case (.caustic, .shadow):
                // Light that passed through the glass, pooled on the table.
                let color = (style.icon == .lock || style.icon == .lockOpen) ? m.amber : style.tint
                let c = CGPoint(x: box.midX, y: box.midY)
                let t = CGAffineTransform(translationX: -c.x, y: -c.y).concatenating(CGAffineTransform(scaleX: 0.58, y: 0.55))
                    .concatenating(CGAffineTransform(translationX: c.x + 0.75 * k, y: c.y - 0.1 * k))
                var cc = ctx
                cc.addFilter(.blur(radius: 0.75 * k))
                cc.fill(path.applying(t), with: .color(color.opacity(m.causticStrength)))
            case (.base, .body):
                ctx.fill(path, with: .linearGradient(Gradient(colors: [m.body.0, m.body.1]),
                                                     startPoint: box.origin, endPoint: CGPoint(x: box.minX + box.width * 0.7, y: box.maxY)))
            case (.clip, .body):
                ctx.fill(path, with: .color(.white))
            case (.seen, .body), (.seenFrost, .body):
                // What is behind the glass, lensed by its thickness and blurred: lens-only (clear) or frosted.
                guard let seen = part.sees.flatMap(glyph.part) else { break }
                let lens = grid.concatenating(CGAffineTransform(translationX: 0.25 * k, y: 0.4 * k))
                ctx.drawLayer { c in
                    c.drawLayer { s in
                        s.addFilter(.blur(radius: (stage == .seen ? m.lensBlur : m.frostBlur) * k))
                        for l in seen.layers {
                            let sp = l.gridPath.applying(lens)
                            switch l.kind {
                            case let .tube(w): s.stroke(sp, with: .color(m.shade), style: StrokeStyle(lineWidth: w * k, lineCap: .round, lineJoin: .round))
                            case .body: s.fill(sp, with: .color(m.shade.opacity(0.5)))
                            default: break
                            }
                        }
                    }
                    c.blendMode = .destinationIn
                    c.fill(path, with: .color(.white))
                }
            case (.tint, .body):
                // Backlight: the accent glowing through the frost from behind.
                ctx.fill(path, with: .radialGradient(Gradient(colors: [accent.mix(with: .white, by: 0.35), accent]),
                                                     center: CGPoint(x: box.midX, y: box.midY), startRadius: 0, endRadius: max(box.width, box.height) * 0.75))
            case (.milk, .body):
                ctx.fill(path, with: .color(m.milk.opacity(m.milkMax)))
            case (.top, .body):
                var c = ctx
                c.clip(to: path)
                c.stroke(path, with: .linearGradient(Gradient(stops: [.init(color: m.shade.opacity(0), location: 0.55), .init(color: m.shade.opacity(m.shadeAlpha), location: 1)]),
                                                     startPoint: CGPoint(x: 0, y: box.minY), endPoint: CGPoint(x: 0, y: box.maxY)), lineWidth: 1.6 * k)
                c.stroke(path, with: .linearGradient(Gradient(stops: [.init(color: m.spec, location: 0), .init(color: m.spec.opacity(0), location: 0.34),
                                                                      .init(color: m.spec.opacity(0), location: 0.78), .init(color: m.spec.opacity(0.6), location: 1)]),
                                                     startPoint: box.origin, endPoint: CGPoint(x: box.maxX, y: box.maxY)), lineWidth: m.rimWidth * 2 * k)
                ctx.stroke(path, with: .color(m.line), lineWidth: 0.25 * k)
            case let (.base, .tube(w)):
                let tb = box.insetBy(dx: 0, dy: -w * k / 2)
                ctx.stroke(path, with: .color(m.line), style: StrokeStyle(lineWidth: (w + 0.3) * k, lineCap: .round, lineJoin: .round))
                ctx.stroke(path, with: .linearGradient(Gradient(stops: [.init(color: m.tube.0, location: 0), .init(color: m.tube.1, location: 0.55), .init(color: m.tube.2, location: 1)]),
                                                       startPoint: CGPoint(x: 0, y: tb.minY), endPoint: CGPoint(x: 0, y: tb.maxY)),
                           style: StrokeStyle(lineWidth: w * k, lineCap: .round, lineJoin: .round))
            case let (.tint, .tube(w)):
                let tb = box.insetBy(dx: 0, dy: -w * k / 2)
                ctx.stroke(path, with: .linearGradient(Gradient(colors: [accent.mix(with: .white, by: 0.4), accent]),
                                                       startPoint: CGPoint(x: 0, y: tb.minY), endPoint: CGPoint(x: 0, y: tb.maxY)),
                           style: StrokeStyle(lineWidth: w * k, lineCap: .round, lineJoin: .round))
            case let (.milk, .tube(w)):
                ctx.stroke(path, with: .color(m.milk.opacity(m.milkMax * 0.55)), style: StrokeStyle(lineWidth: w * k, lineCap: .round, lineJoin: .round))
            case let (.top, .tube(w)):
                ctx.stroke(path.offsetBy(dx: 0.15 * k, dy: w * 0.24 * k), with: .color(m.shade.opacity(m.shadeAlpha * 1.4)),
                           style: StrokeStyle(lineWidth: w * 0.3 * k, lineCap: .round, lineJoin: .round))
                var s = ctx
                s.addFilter(.blur(radius: 0.15 * k))
                s.stroke(path.offsetBy(dx: -0.15 * k, dy: -w * 0.24 * k), with: .color(m.spec.opacity(0.9)),
                         style: StrokeStyle(lineWidth: w * 0.26 * k, lineCap: .round, lineJoin: .round))
            case let (.top, .detail(tone)):
                switch tone {
                case .ink: ctx.fill(path, with: .color(m.ink.opacity(0.78)))
                case .amber: ctx.fill(path, with: .color(m.amber))
                case .accent: ctx.fill(path, with: .color(style.tint.opacity(0.8)))
                }
            case let (.top, .highlight(w)):
                ctx.stroke(path, with: .color(m.spec), style: StrokeStyle(lineWidth: w * k, lineCap: .round))
            default:
                break
            }
        }
    }
}
