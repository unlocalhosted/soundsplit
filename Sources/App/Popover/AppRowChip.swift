import AppKit
import SwiftUI

// The destination chip (the "Plays on" trigger), the app icon, and the row's material palette.

// MARK: - Icons

/// The row's only route to glyph drawing: the frosted-glass set. Swapping renderers is this one body.
struct RowIcon: View, @MainActor Equatable {
    let icon: Icon
    let size: CGFloat
    var tint: Color = .accentColor
    /// Colour is earned by sound: tint only while sound is really flowing.
    var isTinted = false
    var motion: GlassMotion? = nil

    static func == (a: RowIcon, b: RowIcon) -> Bool {
        a.icon == b.icon && a.size == b.size && a.tint == b.tint && a.isTinted == b.isTinted && a.motion === b.motion
    }

    init(_ icon: Icon, size: CGFloat, tint: Color = .accentColor, isTinted: Bool = false, motion: GlassMotion? = nil) {
        self.icon = icon
        self.size = size
        self.tint = tint
        self.isTinted = isTinted
        self.motion = motion
    }

    var body: some View {
        if icon.glass != nil {
            GlassIconView(icon, size: size, tint: tint, isTinted: isTinted, motion: motion)
        } else {
            IconView(icon, size: size)
        }
    }
}

// MARK: - Palette

/// Frosted-glass colours, mirroring the approved prototype's CSS primitives (light / dark).
enum AppRowPalette {
    static let veil = dynamic(light: (248, 248, 252), dark: (30, 32, 44))
    static let veilCool = dynamic(light: (206, 211, 224), dark: (64, 68, 82))
    static let rim = dynamicWhite(light: 0.85, dark: 0.22)
    static let rimLow = dynamicWhite(light: 0.25, dark: 0.06)
    static let hover = Color.primary.opacity(0.055)
    static let press = Color.primary.opacity(0.09)
    static let track = Color.primary.opacity(0.13)
    static let fill = Color.primary.opacity(0.55)
    static let focus = Color(nsColor: .keyboardFocusIndicatorColor)

    /// Status words in their tone, darkened in light mode so 11-pt text clears 4.5:1 on frost.
    static func statusColor(_ tone: RouteStatusTone) -> Color {
        switch tone {
        case .attention: dynamic(light: (178, 74, 0), dark: (255, 166, 64))
        case .error: dynamic(light: (200, 30, 40), dark: (255, 110, 110))
        default: tone.color
        }
    }

    /// Veil opacity by glass state (prototype Glass dials, approved).
    static let frostRest: Double = 0.55
    static let frostLive: Double = 0.15
    static let frostThinning: Double = 0.40
    static let frostBlocked: Double = 0.85
    static let backlightMax: Double = 0.6

    private static func dynamic(light: (Int, Int, Int), dark: (Int, Int, Int)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let c = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1)
        })
    }

    private static func dynamicWhite(light: CGFloat, dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(white: 1, alpha: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        })
    }
}

/// Row geometry. Spacing and radii come from Tokens; these are the row's own measures.
enum AppRowMetrics {
    static let appIcon: CGFloat = 30
    static let deviceIcon: CGFloat = 18
    static let nameColumn: CGFloat = 64          // minimum name track; the list widens it (AppRowColumns.name)
    static let nameColumnMax: CGFloat = 96       // past this the level bar would drop under ~30 pt in the 400 pt panel
    static let gap: CGFloat = 10
    static let rowPaddingY: CGFloat = 7
    static let chipHeight: CGFloat = 30
    static let chipLeading: CGFloat = 6
    static let chipTrailing: CGFloat = 9
    static let chipSpacing: CGFloat = 6          // glyph ↔ label ↔ chevron
    static let chevronSize: CGFloat = 8
    // The chip's width is the list's chip track (AppRowColumns), never the label's.
    static var secondLineInset: CGFloat { appIcon + gap }
    /// Every row is exactly one line this tall, in every state (only the open picker adds height).
    static let rowHeight: CGFloat = appIcon + 2 * rowPaddingY
    /// Inline status in the bar track: clearance the bar keeps on each side of it, and its gaps.
    static let statusClearance: CGFloat = 5
    static let statusSpacing: CGFloat = 5
    static let pillHeight: CGFloat = 20
    static let pillPaddingX: CGFloat = 8
}

// MARK: - App icon

struct AppRowIcon: View, @MainActor Equatable {
    let image: NSImage?
    let frosted: Bool
    let recoilX: Double
    @Environment(\.resolvedReduceMotion) private var reduceMotion

    /// Same picture, same offset: skipped when the row's sentence rebuilds for a chip-only keyframe.
    static func == (a: AppRowIcon, b: AppRowIcon) -> Bool {
        a.image === b.image && a.frosted == b.frosted && a.recoilX == b.recoilX
    }

    private static let fallback = NSWorkspace.shared.icon(for: .application)
    private var radius: CGFloat { AppRowMetrics.appIcon * 0.23 }

    var body: some View {
        Image(nsImage: image ?? Self.fallback)
            .resizable()
            .interpolation(.high)
            .frame(width: AppRowMetrics.appIcon, height: AppRowMetrics.appIcon)
            .saturation(frosted ? 0.2 : 1)
            .overlay {
                if frosted {
                    // A sheet of frost in front of the icon: veil + rim, not a bare blur.
                    Radius.shape(radius)
                        .fill(LinearGradient(colors: [AppRowPalette.veilCool.opacity(0.55), AppRowPalette.veilCool.opacity(0.35)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(Radius.shape(radius).strokeBorder(AppRowPalette.rim, lineWidth: 0.5))
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? Motion.fade.animation : Motion.drift.animation, value: frosted)
            .offset(x: recoilX)
            .accessibilityHidden(true)
    }
}

// MARK: - Chip

/// What the chip face shows: a device, or "Same as Mac" with the Mac's device icon and no glass.
struct AppRowChipFace: Equatable {
    var destination: AppRowDestination
    var followsMac: Bool
    static let sameAsMacLabel = "Same as Mac"
    var label: String { followsMac ? Self.sameAsMacLabel : destination.shortName }
    var id: String { (followsMac ? "mac:" : "") + destination.id }
}

struct AppRowChip: View, @MainActor Equatable {
    let face: AppRowChipFace
    /// The chip track (AppRowColumns.chip): constant across faces and states.
    let width: CGFloat
    let glass: AppRowPresentation.Glass
    let dimmed: Bool
    let isOpen: Bool
    let isFocused: Bool
    let tint: Color
    let frame: AppRowFrame
    /// Old face during the leave phase of a jump.
    let leavingFace: AppRowChipFace?
    let history: AppRowLevelHistory
    let isVisible: Bool
    let accessibilityName: String
    let action: () -> Void

    @Environment(\.resolvedReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    static func == (a: AppRowChip, b: AppRowChip) -> Bool {
        a.face == b.face && a.width == b.width && a.glass == b.glass && a.dimmed == b.dimmed && a.isOpen == b.isOpen
            && a.isFocused == b.isFocused && a.tint == b.tint && a.frame == b.frame && a.leavingFace == b.leavingFace
            && a.history === b.history && a.isVisible == b.isVisible && a.accessibilityName == b.accessibilityName
    }

    var body: some View {
        Button(action: action) {
            content
        }
        .buttonStyle(AppRowChipStyle(glass: glass, isOpen: isOpen, hovering: hovering && isEnabled))
        .scaleEffect(x: frame.squashX, y: frame.squashY)
        .overlay {
            if isFocused {
                Capsule(style: .continuous)
                    .strokeBorder(AppRowPalette.focus, lineWidth: 2.5)
                    .padding(-3)
                    .allowsHitTesting(false)
            }
        }
        .onHover { hovering = $0 }
        .help("Plays on \(face.followsMac ? "Same as Mac" : face.destination.name)")
        .accessibilityLabel("Plays on, \(accessibilityName)")
    }

    private var shownFace: AppRowChipFace { frame.showsOldFace ? (leavingFace ?? face) : face }

    private var content: some View {
        HStack(spacing: AppRowMetrics.chipSpacing) {
            faceView(shownFace)
                .opacity(frame.showsOldFace ? frame.leaveOpacity : 1)
                .blur(radius: frame.showsOldFace ? frame.leaveBlur : 0)
                // The new device lands crisp under the glint, inside the same frame.
                .transaction { if !reduceMotion { $0.animation = nil } }
                .id(reduceMotion ? shownFace.id : "face")
                .transition(.opacity)
                // Takes the slack (a Spacer would add one more `chipSpacing` the measurement doesn't count).
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.down")
                .font(.system(size: AppRowMetrics.chevronSize, weight: .semibold))
                .foregroundStyle(.secondary)
                .opacity(0.8)
        }
        .padding(.leading, AppRowMetrics.chipLeading)
        .padding(.trailing, AppRowMetrics.chipTrailing)
        // A fixed track: the face swaps inside it, so neither the chip nor the bar beside it moves.
        .frame(width: width, height: AppRowMetrics.chipHeight)
        .background { glassLayers(for: frame.showsOldFace ? (leavingFace?.followsMac ?? face.followsMac) : face.followsMac) }
        .overlay { glintLayer }
        .contentShape(Capsule(style: .continuous))
    }

    private func faceView(_ face: AppRowChipFace) -> some View {
        let blocked = glass == .blocked
        let k = frame.receive
        let receiveScale: CGFloat = switch face.destination.transport {
        case .bluetooth: 1 - 0.06 * k        // cups squeeze inward
        case .builtIn: 1 + 0.04 * k          // the base, where the speakers live
        default: 1 + 0.05 * k                // cone pushes air
        }
        return HStack(spacing: 6) {
            RowIcon(face.destination.transport.icon, size: AppRowMetrics.deviceIcon, tint: face.destination.transport.accent,
                    isTinted: glass == .backlit && !face.followsMac)
                .scaleEffect(x: receiveScale, y: 1)
                .foregroundStyle(face.followsMac ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            Text(face.label)
                .font(.callout.weight(.medium))
                .contentTransition(.identity)   // the glint carries the change; no glyph morph
                .lineLimit(1)
                .truncationMode(.middle)   // "Studio…Speakers": both ends say which device
                .foregroundStyle(face.followsMac ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
        }
        .saturation(blocked ? 0 : 1)
        .opacity((blocked ? 0.7 : 1) * (dimmed ? 0.45 : 1))
    }

    // Frosted glass: [backlight] under [veil], rim on top. "Same as Mac" draws none of it.
    @ViewBuilder private func glassLayers(for followsMac: Bool) -> some View {
        if !followsMac && glass != .none {
            ZStack {
                if glass == .backlit {
                    AppRowBacklight(tint: tint, history: history, isVisible: isVisible)
                } else {
                    Capsule(style: .continuous)
                        .fill(glass == .blocked ? AppRowPalette.veilCool : AppRowPalette.veil)
                        .opacity(veilOpacity)
                }
            }
            .clipShape(Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(LinearGradient(colors: [AppRowPalette.rim, AppRowPalette.rimLow],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 0.5)
            }
            .transition(.opacity)
        }
    }

    private var veilOpacity: Double {
        switch glass {
        case .none: 0
        case .rest: AppRowPalette.frostRest
        case .thinning: AppRowPalette.frostThinning
        case .backlit: AppRowPalette.frostRest   // drawn by AppRowBacklight, thinning with level
        case .blocked: AppRowPalette.frostBlocked
        }
    }

    /// The chip is exactly `width` wide (its track), so the band is placed from that number: no
    /// GeometryReader, which would add a layout pass to every glint frame.
    @ViewBuilder private var glintLayer: some View {
        if !reduceMotion, frame.glint < 1, !frame.showsOldFace {
            let w = width * AppRowChipFX.glintWidth
            let x = -w + (frame.glint + 1) / 2 * (width + w)
            LinearGradient(stops: [
                .init(color: .white.opacity(0), location: 0),
                .init(color: .white.opacity(0.08), location: 0.3),
                .init(color: .white.opacity(AppRowChipFX.glintPeak), location: 0.5),
                .init(color: .white.opacity(0.08), location: 0.7),
                .init(color: .white.opacity(0), location: 1),
            ], startPoint: UnitPoint(x: 0, y: 0.4), endPoint: UnitPoint(x: 1, y: 0.6))
            .frame(width: w, height: AppRowMetrics.chipHeight)
            .offset(x: x)
            .frame(width: width, height: AppRowMetrics.chipHeight, alignment: .leading)
            .blendMode(.plusLighter)
            .clipShape(Capsule(style: .continuous))
            .allowsHitTesting(false)
        }
    }
}

/// The app's tint glowing through the frost from the leading edge (where sound enters), ∝ level.
/// Redraws only while live and visible; reads the level the bar already smoothed.
private struct AppRowBacklight: View {
    let tint: Color
    let history: AppRowLevelHistory
    let isVisible: Bool
    @Environment(\.resolvedReduceMotion) private var reduceMotion
    @Environment(\.glassAnimationsVisible) private var windowVisible
    @State private var clockID = UUID()

    var body: some View {
        Group {
            let _ = AppRowClock.shared.slowNow   // redraw on the shared clock's slow beat
            let v = history.level
            ZStack {
                RadialGradient(colors: [tint, tint.opacity(0.35), .clear], center: UnitPoint(x: 0.18, y: 0.5),
                               startRadius: 0, endRadius: 90)
                    .opacity(min(1, v * 1.25) * AppRowPalette.backlightMax)
                // The frost thins as the level rises (rest 0.55 → live 0.15).
                AppRowPalette.veil.opacity(AppRowPalette.frostRest + (AppRowPalette.frostLive - AppRowPalette.frostRest) * min(1, v * 1.6))
            }
        }
        .onChange(of: isVisible && windowVisible, initial: true) { _, visible in
            if visible {
                AppRowClock.shared.subscribe(clockID, interval: reduceMotion ? 0.25 : AppRowClock.slowInterval)
            } else {
                AppRowClock.shared.unsubscribe(clockID)
            }
        }
        .onDisappear { AppRowClock.shared.unsubscribe(clockID) }
    }
}

/// Press, hover and "open" backgrounds for the chip. Press scale is `Motion.pressScale` on `snap`.
private struct AppRowChipStyle: ButtonStyle {
    let glass: AppRowPresentation.Glass
    let isOpen: Bool
    let hovering: Bool
    @Environment(\.resolvedReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Capsule(style: .continuous)
                    .fill(configuration.isPressed || isOpen ? AppRowPalette.press : hovering ? AppRowPalette.hover : .clear)
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? Motion.pressScale : 1)
            .animation(Motion.snap.resolved(reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}
