import SwiftUI

/// A destination on the stage: a frosted receiver with the device's glyph, name and one caption.
/// It hangs off the app (never a system output switcher: no checkmarks, no list chrome).
///
/// States: entering (rises 12 pt, stagger 40 ms, `settle`) · rest · hover/focus (lifts 2 pt and
/// the path to it previews as flowing dots; focus adds the system focus ring) · pressed (0.97,
/// `snap`) · unavailable (the Mac's own output: it is where the sound already is) · inert (40 %,
/// nothing to send yet) · chosen (accent ring while staged) · receiving (the Jump: backlight
/// blooms from the side the sound came from, a glint sweeps, the card jelly-squashes, the glyph
/// acts out its landing) · has sound (the Mac while the app still plays there) · appeared (a
/// device connected during onboarding: it drops in with `arrive`). Reduce Motion: no lift, rise,
/// glint or squash; state still reads from backlight, ring and caption.
struct StageDeviceCard: View {
    let device: StageDevice
    var shown = true
    var index = 0
    var selectable = false
    var inert = false
    var chosen = false
    /// The stage's hover/focus preview points at this card (also set by the preview's `--onboarding-hover`).
    var previewed = false
    var dim: Double = 1
    /// 0…1 backlight from the jump's bloom (receiving) or a resting glow (the Mac with sound).
    var backlight: Double = 0
    /// Jump glint progress 0…1 (outside: none).
    var glint: Double = -1
    /// Jump squash 0…1.
    var squash: Double = 0
    var caption: String = ""
    /// Bump to act out "sound landed here" on the glyph.
    var landedToken = 0
    /// Bump to act out "this device just connected".
    var appearedToken = 0
    var playsArriveCue = false
    var onHover: (Bool) -> Void = { _ in }
    var onPick: () -> Void = {}

    @State private var motion: GlassMotion
    @State private var hovering = false
    @FocusState private var focused: Bool
    @Environment(\.resolvedReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    private enum Card {
        static let riseFrom: CGFloat = 12
        static let hoverLift: CGFloat = 2
        static let glyph: CGFloat = 38
        static let inertOpacity = 0.4
        static let squashAmount = 0.06       // area-preserving jelly, pushed from the source side
        static let glintWidth: CGFloat = 20
        static let glintSkew: CGFloat = -0.32 // ≈ −18°
        static let glintTravel: CGFloat = 210
        static let backlightReach = 0.72      // radial reach from the leading edge
        static let lightGlintTint = 0.35      // owner: the light-mode glint carries a faint destination tint
    }

    init(device: StageDevice, shown: Bool = true, index: Int = 0, selectable: Bool = false, inert: Bool = false,
         chosen: Bool = false, previewed: Bool = false, dim: Double = 1, backlight: Double = 0, glint: Double = -1, squash: Double = 0,
         caption: String = "", landedToken: Int = 0, appearedToken: Int = 0, playsArriveCue: Bool = false,
         onHover: @escaping (Bool) -> Void = { _ in }, onPick: @escaping () -> Void = {}) {
        self.device = device; self.shown = shown; self.index = index; self.selectable = selectable
        self.inert = inert; self.chosen = chosen; self.previewed = previewed; self.dim = dim; self.backlight = backlight; self.glint = glint
        self.squash = squash; self.caption = caption; self.landedToken = landedToken
        self.appearedToken = appearedToken; self.playsArriveCue = playsArriveCue
        self.onHover = onHover; self.onPick = onPick
        _motion = State(initialValue: GlassMotion(icon: device.icon))
    }

    var body: some View {
        let lifted = (hovering || focused || previewed) && selectable && !reduceMotion
        let sx = 1 - Card.squashAmount * squash
        Button(action: onPick) {
            face
        }
        .buttonStyle(CardPressStyle(reduceMotion: reduceMotion))
        .disabled(!selectable)
        .focusable(selectable)
        .focused($focused)
        .focusEffectDisabled()
        .onHover { h in
            hovering = h && selectable
            onHover(hovering)
        }
        .onChange(of: focused) { _, f in onHover(f || hovering) }
        .scaleEffect(x: sx, y: 1 / sx, anchor: .trailing)
        .offset(y: shown || reduceMotion ? (lifted ? -Card.hoverLift : 0) : Card.riseFrom)
        .opacity(shown ? (inert ? Card.inertOpacity : dim) : 0)
        .animation((reduceMotion ? Motion.fade.animation : Motion.settle.animation)
            .delay(shown ? Motion.staggerDelay(index: index, reduceMotion: reduceMotion) : 0), value: shown)
        .motion(.settle, value: lifted)
        .motion(.drift, value: dim)
        .onChange(of: landedToken) { _, _ in motion.send(.soundLanded(from: .leading), reduceMotion: reduceMotion) }
        .onChange(of: appearedToken) { _, _ in
            motion.send(.appeared, reduceMotion: reduceMotion, playsCue: playsArriveCue)
        }
        .frame(width: StageLayout.card.width, height: StageLayout.card.height)
        .accessibilityLabel(device.name + (caption.isEmpty ? "" : ", \(caption)"))
        .accessibilityHint(selectable ? "Sends the sound here" : "")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var face: some View {
        ZStack(alignment: .leading) {
            glass
            HStack(spacing: 10) {
                GlassIconView(device.icon, size: Card.glyph, tint: device.accent,
                              isTinted: backlight > 0.5, motion: motion)
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.name)
                        .font(.callout.weight(.semibold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.9)
                        .foregroundStyle(.primary)
                    Text(caption.isEmpty ? " " : caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .transaction { $0.animation = nil }   // swap words at once: a cross-dissolve of two captions reads as noise
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 10)
            .padding(.trailing, Spacing.s)
        }
        .frame(width: StageLayout.card.width, height: StageLayout.card.height)
        .overlay {
            Radius.shape(Radius.card + 2)
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .padding(-2)
                .opacity(chosen || focused ? 1 : 0)
                .motion(.fade, value: chosen || focused)
        }
        .contentShape(Radius.shape(Radius.card))
    }

    private var glass: some View {
        let shape = Radius.shape(Radius.card)
        return ZStack {
            shape.fill(.ultraThinMaterial)
            shape.fill(StagePalette.cardFrost)
            // Backlight: the destination's colour glowing through the frost from the side the sound came from.
            shape.fill(RadialGradient(colors: [device.accent, device.accent.opacity(0)],
                                      center: .leading, startRadius: 0,
                                      endRadius: StageLayout.card.width * Card.backlightReach * 1.3))
                .opacity(backlight * 0.55)
            if glint > 0 && glint < 1 && !reduceMotion { glintBand }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(StagePalette.cardRim, lineWidth: 0.5))
        .overlay(shape.inset(by: -0.5).strokeBorder(StagePalette.cardEdge, lineWidth: 0.5))
    }

    /// The arrival glint: one specular band sweeping from the side the sound came from.
    private var glintBand: some View {
        let eased = 1 - pow(1 - glint, 3)
        let center = scheme == .dark ? Color.white.opacity(0.8)
            : Color.white.mix(with: device.accent, by: Card.lightGlintTint).opacity(0.85)
        return LinearGradient(colors: [center.opacity(0), center, center.opacity(0)], startPoint: .leading, endPoint: .trailing)
            .frame(width: Card.glintWidth, height: StageLayout.card.height * 1.4)
            .transformEffect(CGAffineTransform(a: 1, b: 0, c: Card.glintSkew, d: 1, tx: 0, ty: 0))
            .offset(x: -40 + Card.glintTravel * eased)
            .opacity(sin(.pi * glint))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Press: 0.97 with `snap`; Reduce Motion: no scale.
private struct CardPressStyle: ButtonStyle {
    let reduceMotion: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? Motion.pressScale : 1)
            .animation(Motion.snap.animation, value: configuration.isPressed)
    }
}
