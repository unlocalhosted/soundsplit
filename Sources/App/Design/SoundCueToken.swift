import Foundation

/// Named UI sounds and their rules (docs/UX_REVIEW.md §4). Names and metadata only; playback lives in Sources/App/Sound/.
/// Global rules: play only on direct gestures or the onboarding payoff; never while an alert or TCC prompt is up;
/// respect the in-app "Play sounds" setting and `com.apple.sound.uiaudio.enabled`.
enum SoundCueToken: String, CaseIterable, Sendable {
    /// Slider crosses 0, 50 or 100. Not the same detent twice within 300 ms.
    case tick
    /// User turns a route on or picks a destination. Never on programmatic enable.
    case latchOn = "latch.on"
    /// User turns a route off or pauses all. Never on programmatic stop.
    case latchOff = "latch.off"
    /// Route created in the main app. Not during onboarding.
    case arrive
    /// Onboarding Jump, or a live route changes destination. Panned source → destination.
    /// Not when the destination is the system default, permission is pending, or sounds are muted.
    case whoosh
    /// Undo after remove.
    case undo
    /// A typed error appears. Not for self-healing problems.
    case nudge

    var duration: TimeInterval {
        switch self {
        case .tick: 0.008
        case .latchOn: 0.120
        case .latchOff: 0.100
        case .arrive: 0.180
        case .whoosh: 0.350
        case .undo: 0.180
        case .nudge: 0.150
        }
    }

    /// True when the cue may only follow a direct user gesture. Whoosh (onboarding payoff) and nudge (errors) are event-driven.
    var userGestureOnly: Bool {
        switch self {
        case .whoosh, .nudge: false
        case .tick, .latchOn, .latchOff, .arrive, .undo: true
        }
    }

    /// Level relative to the master gain.
    var gainDecibels: Double { self == .nudge ? -12 : 0 }

    var isPanned: Bool { self == .whoosh }

    /// Minimum gap between two plays of the same cue.
    static let debounce: TimeInterval = 0.300
    /// Linear gain applied to every cue.
    static let masterGain: Float = 0.25
}
