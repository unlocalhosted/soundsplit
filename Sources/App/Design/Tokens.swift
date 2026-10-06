import AppKit
import CoreAudio
import SwiftUI

// Design primitives (docs/UX_REVIEW.md §4). Views take values from here, never literals.

// MARK: - Colour

/// Backgrounds by depth. Text always uses system label colours on top of these.
enum Surface {
    /// The window itself.
    static let window = Color(nsColor: .windowBackgroundColor)
    /// Grouped content: rows, cards. Never shadowed.
    static let card = Material.regularMaterial
}

extension View {
    /// Floating chrome (onboarding window, Undo toast). Liquid Glass; the only level that may shadow, and only while dragged.
    func floatSurface(cornerRadius: CGFloat = Radius.float) -> some View {
        glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// The five route states. These are the only colours allowed on status; each state owns one colour, glyph and optional cue.
enum RouteStatusTone: CaseIterable, Sendable {
    /// Audio is flowing to the destination.
    case live
    /// Route is running, nothing heard yet.
    case ready
    /// User turned the route off.
    case paused
    /// Self-healing problem (device missing, app not running). No user action needed.
    case attention
    /// Needs the user (permission denied, capture failed).
    case error

    var color: Color {
        switch self {
        case .live: .green
        case .ready: .accentColor
        case .paused: .secondary
        case .attention: .orange
        case .error: .red
        }
    }

    /// Custom glyph (docs/icons/CONCEPTS.md): every state is drawn as what happens to the path.
    var icon: Icon {
        switch self {
        case .live: .statusLive
        case .ready: .statusReady
        case .paused: .statusPaused
        case .attention: .statusAttention
        case .error: .statusError
        }
    }

    /// SF Symbol fallback, kept until every call site uses `icon`.
    var symbolName: String {
        switch self {
        case .live: "speaker.wave.3"
        case .ready: "speaker.wave.2"
        case .paused: "pause.circle"
        case .attention: "exclamationmark.triangle"
        case .error: "xmark.octagon"
        }
    }

    /// Live runs `.symbolEffect(.variableColor)`; every other glyph is still.
    var animatesSymbol: Bool { self == .live }

    /// Cue for entering this state by direct gesture or a typed error. Live is deliberately silent.
    var cue: SoundCueToken? {
        switch self {
        case .paused: .latchOff
        case .error: .nudge
        case .live, .ready, .attention: nil
        }
    }

    var maySound: Bool { cue != nil }

    /// Only `error` surfaces a recovery action; `attention` resolves by itself.
    var needsUser: Bool { self == .error }
}

/// Output device kinds, for glyphs and identity accents.
enum DeviceTransport: CaseIterable, Sendable {
    case bluetooth, usb, builtIn, display, airPlay, virtual, unknown

    init(coreAudioTransport type: UInt32) {
        switch type {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: self = .bluetooth
        case kAudioDeviceTransportTypeUSB: self = .usb
        case kAudioDeviceTransportTypeBuiltIn: self = .builtIn
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: self = .display
        case kAudioDeviceTransportTypeAirPlay: self = .airPlay
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate: self = .virtual
        default: self = .unknown
        }
    }

    /// Custom destination glyph, drawn to read as a chip in the "Plays on" list.
    var icon: Icon {
        switch self {
        case .bluetooth: .deviceHeadphones
        case .usb: .deviceDesk
        case .builtIn: .deviceBuiltin
        case .display: .deviceDisplay
        case .airPlay: .deviceWireless
        case .virtual: .deviceCombined
        case .unknown: .deviceSpeaker
        }
    }

    /// SF Symbol fallback, kept until every call site uses `icon`.
    var symbolName: String {
        switch self {
        case .bluetooth: "headphones"
        case .usb: "cable.connector"
        case .builtIn: "laptopcomputer"
        case .display: "tv"
        case .airPlay: "airplayaudio"
        case .virtual: "square.stack.3d.up"
        case .unknown: "hifispeaker"
        }
    }

    /// Identity only, never meaning. Each variant clears 4.5:1 on its window background.
    /// Built once: a fresh dynamic NSColor per call never compares equal, which defeats caches keyed on it.
    var accent: Color {
        switch self {
        case .bluetooth: Self.indigo
        case .usb: Self.teal
        case .builtIn, .unknown: Self.grey
        case .display: Self.violet
        case .airPlay: Self.blue
        case .virtual: Self.slate
        }
    }

    private static let indigo = dynamic(light: 0x4F46E5, dark: 0x818CF8)
    private static let teal = dynamic(light: 0x0F766E, dark: 0x2DD4BF)
    private static let grey = dynamic(light: 0x6B7280, dark: 0x9CA3AF)
    private static let violet = dynamic(light: 0x7C3AED, dark: 0xA78BFA)
    private static let blue = dynamic(light: 0x2563EB, dark: 0x60A5FA)
    private static let slate = dynamic(light: 0x475569, dark: 0x94A3B8)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return srgb(isDark ? dark : light)
        })
    }

    private static func srgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1)
    }
}

/// An app's identity colour. Produced by the accent-extraction layer (dominant icon colour,
/// clamped OKLCH L 45–65 light / 55–75 dark); this type is only the seam. Identity, never meaning.
struct AppAccent: Hashable, Sendable {
    let color: Color

    static let fallback = AppAccent(color: .accentColor)
}

// MARK: - Typography

/// Text styles only, so Dynamic Type and platform metrics apply. No point sizes anywhere.
extension Font {
    static let onboardingTitle = Font.largeTitle
    static let routeAppName = Font.title2
    static let sectionHeading = Font.headline
    static let deviceName = Font.headline
    static let routeStatus = Font.callout
    static let diagnostic = Font.caption
    /// Volume and level readouts. Pair with `Motion.numberTransition` when the value animates.
    static let percentReadout = Font.system(.title3, design: .rounded, weight: .medium).monospacedDigit()
}

// MARK: - Spacing

/// 4-pt scale. Use a named layout constant where one fits; raw steps otherwise.
enum Spacing {
    static let xxxs: CGFloat = 2
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let s: CGFloat = 12
    static let m: CGFloat = 16
    static let l: CGFloat = 24
    static let xl: CGFloat = 32
    static let xxl: CGFloat = 48

    static let rowInset = s
    static let groupGap = xs
    static let sectionGap = m
    static let onboardingInset = xl
}

// MARK: - Column tracks

/// Shared column tracks for lists of rows (a subgrid): every row in a list uses the same widths, so
/// columns line up across rows and nothing changes width when one row's content changes.
/// (Not named `Layout`: that is SwiftUI's layout protocol.)
enum ColumnTrack {
    /// The device chip track is as wide as the longest label the list can show, within these bounds.
    static let chipMin: CGFloat = 108
    static let chipMax: CGFloat = 156
    /// The volume track: the 10 pt thumbwheel slot, a 6 pt gap, then the number — "100%" in
    /// `Font.percentReadout` (15 pt rounded medium, 39.6 pt wide) plus 2 pt for SwiftUI's rounding.
    /// Wheels sit on the leading edge and numbers are right-aligned, so every row's wheel and number line
    /// up and "8%", "80%" and "100%" never move the columns. (The 24 pt round knob it replaced took 14 pt
    /// more; the level bar got it back.)
    static let volume: CGFloat = 10 + 6 + 42
    /// Gap between the chip and the volume track.
    static let volumeGap: CGFloat = 12
    /// The app list's panel (menu-bar popover) width. 400 since volume became the fourth column:
    /// at 340 the level bar — which now also carries the inline status — would be under 10 pt.
    static let panel: CGFloat = 400
}

enum HitTarget {
    /// Smallest clickable area, regardless of the glyph drawn.
    static let minimum = CGSize(width: 28, height: 20)
}

extension View {
    /// Pads the clickable area up to `HitTarget.minimum` without changing what is drawn.
    func minimumHitTarget() -> some View {
        frame(minWidth: HitTarget.minimum.width, minHeight: HitTarget.minimum.height)
            .contentShape(Rectangle())
    }
}

// MARK: - Radius

/// Concentric corners: an inset shape uses `concentric(parent:padding:)`, never its own literal.
enum Radius {
    static let control: CGFloat = 6
    static let row: CGFloat = 10
    static let card: CGFloat = 14
    static let float: CGFloat = 20

    static func concentric(parent: CGFloat, padding: CGFloat) -> CGFloat {
        max(0, parent - padding)
    }

    static func shape(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    /// Pills and chips.
    static let capsule = Capsule(style: .continuous)
}

/// Motion speed tracks size: small shapes snap, large ones settle or bounce.
enum ShapeScale: CaseIterable, Sendable {
    case capsule, control, row, card, float

    var defaultMotion: Motion {
        switch self {
        case .capsule, .control: .snap
        case .row, .card, .float: .settle
        }
    }
}

// MARK: - Elevation

/// Depth levels. Only `float` may cast a shadow, and only while being dragged.
enum Elevation: CaseIterable, Sendable {
    /// Directly on the window.
    case flat
    /// `Surface.card`; separated by material, not shadow.
    case material
    /// Liquid Glass via `floatSurface()`.
    case float
}

struct DragShadow: ViewModifier {
    let isDragging: Bool
    @Environment(\.resolvedReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .shadow(color: .black.opacity(isDragging ? 0.18 : 0), radius: 24, y: isDragging ? 12 : 0)
            .animation(Motion.settle.resolved(reduceMotion: reduceMotion), value: isDragging)
    }
}

extension View {
    func dragShadow(isDragging: Bool) -> some View {
        modifier(DragShadow(isDragging: isDragging))
    }
}
