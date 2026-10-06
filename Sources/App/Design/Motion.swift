import SwiftUI

/// Motion tokens. Physics for things that move, eases for things that appear.
/// Always resolve through `resolved(reduceMotion:)`, `.motion(_:value:)` or `withMotion` so Reduce Motion is never forgotten.
enum Motion: CaseIterable, Sendable {
    /// Toggles, presses, checks. Small shapes.
    case snap
    /// Layout, insert, remove. Silent unless user-initiated.
    case settle
    /// Arrivals; at most one overshoot. May carry a cue.
    case bounce
    /// Appear/disappear. Always silent.
    case fade
    /// Slow ambient change (gradient bloom).
    case drift

    var animation: Animation {
        switch self {
        case .snap: .spring(response: 0.18, dampingFraction: 0.90)
        case .settle: .spring(response: 0.32, dampingFraction: 0.82)
        case .bounce: .spring(response: 0.45, dampingFraction: 0.65)
        case .fade: .easeOut(duration: 0.12)
        case .drift: .easeInOut(duration: 0.6)
        }
    }

    /// Response and damping fraction of the spring tokens, for code that integrates springs itself
    /// (the Glass icon motion solves them in closed form). Eases report their duration and no damping.
    var springParameters: (response: Double, damping: Double) {
        switch self {
        case .snap: (0.18, 0.90)
        case .settle: (0.32, 0.82)
        case .bounce: (0.45, 0.65)
        case .fade: (0.12, 1)
        case .drift: (0.6, 1)
        }
    }

    /// Reduce Motion: springs become a fade, drift does not run.
    func resolved(reduceMotion: Bool) -> Animation? {
        guard reduceMotion else { return animation }
        switch self {
        case .snap, .settle, .bounce, .fade: return Motion.fade.animation
        case .drift: return nil
        }
    }

    /// Scale applied while a control is held.
    static let pressScale: CGFloat = 0.97

    static let staggerStep: TimeInterval = 0.040
    static let staggerCap = 6

    /// Entrance delay for the item at `index`. Items past the sixth arrive with the sixth; zero under Reduce Motion.
    static func staggerDelay(index: Int, reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0 : Double(min(max(index, 0), staggerCap - 1)) * staggerStep
    }

    /// Changing numbers roll; under Reduce Motion they crossfade.
    static func numberTransition(reduceMotion: Bool) -> ContentTransition {
        reduceMotion ? .opacity : .numericText()
    }
}

/// Level meter ballistics: fast attack, slow release.
enum MeterTiming {
    static let attack: TimeInterval = 0.060
    static let release: TimeInterval = 0.300
    /// Redraw throttle under Reduce Motion (4 Hz); nil means every display frame.
    static func minimumInterval(reduceMotion: Bool) -> TimeInterval? {
        reduceMotion ? 0.25 : nil
    }

    /// One-pole smoothing toward `target` over `elapsed` seconds.
    static func smoothed(_ current: Double, toward target: Double, elapsed: TimeInterval) -> Double {
        let tau = target > current ? attack : release
        return current + (target - current) * (1 - exp(-max(elapsed, 0) / tau))
    }
}

// MARK: - Reduce Motion resolution

/// In-app override from Settings. `.system` follows the accessibility preference.
enum MotionPreference: String, CaseIterable, Sendable {
    case system, reduced, full

    func reducesMotion(system: Bool) -> Bool {
        switch self {
        case .system: system
        case .reduced: true
        case .full: false
        }
    }
}

private struct MotionPreferenceKey: EnvironmentKey {
    static let defaultValue = MotionPreference.system
}

private struct ResolvedReduceMotionKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Set once near the root from Settings.
    var motionPreference: MotionPreference {
        get { self[MotionPreferenceKey.self] }
        set { self[MotionPreferenceKey.self] = newValue }
    }

    /// The effective answer. Read this, not `accessibilityReduceMotion`. Requires `.resolvesMotionPreference()` at the root.
    var resolvedReduceMotion: Bool {
        get { self[ResolvedReduceMotionKey.self] }
        set { self[ResolvedReduceMotionKey.self] = newValue }
    }
}

private struct MotionPreferenceResolver: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var system
    @Environment(\.motionPreference) private var preference

    func body(content: Content) -> some View {
        content.environment(\.resolvedReduceMotion, preference.reducesMotion(system: system))
    }
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    let token: Motion
    let value: Value
    @Environment(\.resolvedReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(token.resolved(reduceMotion: reduceMotion), value: value)
    }
}

extension View {
    /// Apply at each scene root, after `.environment(\.motionPreference, …)`.
    func resolvesMotionPreference() -> some View {
        modifier(MotionPreferenceResolver())
    }

    /// Reduce-Motion-aware `.animation(_:value:)`.
    func motion<Value: Equatable>(_ token: Motion, value: Value) -> some View {
        modifier(MotionModifier(token: token, value: value))
    }
}

/// Reduce-Motion-aware `withAnimation`. Pass `@Environment(\.resolvedReduceMotion)`.
@MainActor
func withMotion<Result>(_ token: Motion, reduceMotion: Bool, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(token.resolved(reduceMotion: reduceMotion), body)
}
