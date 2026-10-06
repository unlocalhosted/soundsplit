import AppKit
import SwiftUI

// MARK: - Scroll

/// Wheel and trackpad scroll over the volume column (thumbwheel + number).
///
/// Why not hover-gated: the old handler was a local event monitor installed only while SwiftUI
/// reported hover over the number, so a scroll did nothing whenever hover had not been delivered —
/// the panel opening under a still pointer (no mouse-moved, no hover), a window that is not in front,
/// the pointer pinned by a drag — and it hijacked any scroll that passed over the number once it was
/// hovered (a list fling's momentum became a volume change).
///
/// Now: one local monitor per mounted column, alive for as long as the column is in a window, which
/// hit-tests each scroll itself against the column's frame on screen and latches whole gestures:
/// - trackpad: a gesture is owned when it *begins* over the column; its `changed` events adjust the
///   value, `ended` finishes the interaction, and its momentum is swallowed without changing the value
///   (a flick would otherwise overshoot), so the list underneath never moves;
/// - mouse wheel (no phases): each notch over the column is owned; the interaction ends 0.35 s after
///   the last notch;
/// - a gesture that began elsewhere (scrolling the list) passes straight through, even when the
///   number slides under the pointer.
/// The anchor view never takes clicks (`hitTest` returns nil), so drag, hover and focus are untouched.
struct AppRowVolumeScrollAnchor: NSViewRepresentable {
    var isEnabled: Bool
    /// Travel in points (positive = physical up = louder), with the modifier flags of the event.
    let onScroll: @MainActor (Double, NSEvent.ModifierFlags) -> Void
    let onEnd: @MainActor () -> Void

    func makeNSView(context: Context) -> AnchorView {
        let v = AnchorView()
        v.isEnabled = isEnabled; v.onScroll = onScroll; v.onEnd = onEnd
        return v
    }

    func updateNSView(_ v: AnchorView, context: Context) {
        v.isEnabled = isEnabled; v.onScroll = onScroll; v.onEnd = onEnd
    }

    static func dismantleNSView(_ v: AnchorView, coordinator: ()) { v.stop() }

    @MainActor
    final class AnchorView: NSView {
        var isEnabled = true
        var onScroll: (@MainActor (Double, NSEvent.ModifierFlags) -> Void)?
        var onEnd: (@MainActor () -> Void)?
        private var monitor: Any?
        private var ownsGesture = false
        private var swallowsMomentum = false
        private var wheelEnd: Task<Void, Never>?

        /// Points of travel per wheel line: a notch ≈ 2 %.
        static let wheelLine: Double = 4
        static let wheelEnd: Double = 0.35

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { stop() } else { start() }
        }

        private func start() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event) ? nil : event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            wheelEnd?.cancel()
            if ownsGesture { ownsGesture = false; onEnd?() }
        }

        /// Whether the event is over this column, in screen space (works for events with no window,
        /// e.g. ones posted to the process).
        private func contains(_ event: NSEvent) -> Bool {
            guard let window, !isHiddenOrHasHiddenAncestor else { return false }
            if let w = event.window, w !== window { return false }
            let screenPoint = event.window.map { $0.convertPoint(toScreen: event.locationInWindow) } ?? event.locationInWindow
            let frame = window.convertToScreen(convert(bounds, to: nil))
            return frame.contains(screenPoint)
        }

        /// Returns true when the column consumed the event.
        private func handle(_ event: NSEvent) -> Bool {
            // Momentum after a gesture we owned: swallow (the list must not fling), never adjust.
            if !event.momentumPhase.isEmpty {
                guard swallowsMomentum else { return false }
                if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) { swallowsMomentum = false }
                return true
            }
            let phase = event.phase
            if phase.isEmpty {
                // Mouse wheel: each notch decides for itself.
                guard isEnabled, contains(event) else { return false }
                travel(event, lines: true)
                wheelEnd?.cancel()
                wheelEnd = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(Self.wheelEnd))
                    guard !Task.isCancelled else { return }
                    self?.onEnd?()
                }
                return true
            }
            if phase.contains(.mayBegin) { return isEnabled && contains(event) }
            if phase.contains(.began) {
                swallowsMomentum = false
                ownsGesture = isEnabled && contains(event)
                if ownsGesture { travel(event, lines: false) }
                return ownsGesture
            }
            guard ownsGesture else { return false }
            if phase.contains(.ended) || phase.contains(.cancelled) {
                ownsGesture = false
                swallowsMomentum = true
                onEnd?()
                return true
            }
            travel(event, lines: false)
            return true
        }

        private func travel(_ event: NSEvent, lines: Bool) {
            let dy = Double(event.scrollingDeltaY)
            guard dy != 0 else { return }
            // Physical up = louder, whatever the natural-scrolling setting.
            let up = event.isDirectionInvertedFromDevice ? -dy : dy
            let points = event.hasPreciseScrollingDeltas ? up : up * Self.wheelLine
            onScroll?(points, event.modifierFlags)
        }
    }
}

// MARK: - Haptics

/// Force Touch trackpad feedback for the volume control: it should feel like turning a stepped pot.
/// Only for the user's own gestures (drag, trackpad / wheel scroll, click-to-unmute) — never for
/// programmatic changes, never for momentum scroll. Follows `haptics.enabled` (UserDefaults, default on).
///
/// | Event                                   | Pattern        |
/// |-----------------------------------------|----------------|
/// | every 2 % of travel (50 detents)        | `.generic` — a crisp click; distance-driven, ≥ 25 ms apart, skipped (never queued) when faster |
/// | 50 %                                    | `.levelChange` |
/// | 0 % and 100 % (hard stops, 2 pt hold)    | `.alignment` — the firmer "end of travel" |
/// | mute / unmute (click on the muted wheel or number) | `.alignment`   |
///
/// Platform limit: haptics play only on Force Touch trackpads (built-in or Magic Trackpad 2+), never
/// on mice (Magic Mouse included), and only while a finger is on the pad — true during drag and scroll.
///
/// `--haptics-log` (or `SOUNDSPLIT_HAPTICS_LOG=1`) prints every request to stderr with the value, a
/// millisecond timestamp and running counts, so cadence can be checked from a scripted scrub.
@MainActor
enum VolumeHaptics {
    static let defaultsKey = "haptics.enabled"

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true }

    private static let logs = ProcessInfo.processInfo.arguments.contains("--haptics-log")
        || ProcessInfo.processInfo.environment["SOUNDSPLIT_HAPTICS_LOG"] == "1"
    private static let epoch = Date()
    private(set) static var counts: [String: Int] = [:]

    /// One 2 % detent click.
    static func step(_ value: Double) { perform(.generic, "detent", value) }
    /// The 50 % centre.
    static func centre(_ value: Double) { perform(.levelChange, "centre", value) }
    /// 0 % / 100 %: end of travel.
    static func stop(_ value: Double) { perform(.alignment, "stop", value) }
    /// Click-to-unmute on the muted wheel or number.
    static func mute(_ value: Double) { perform(.alignment, "unmute", value) }

    private static func perform(_ pattern: NSHapticFeedbackManager.FeedbackPattern, _ name: String, _ value: Double) {
        guard isEnabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        guard logs else { return }
        counts[name, default: 0] += 1
        let ms = Int(Date().timeIntervalSince(epoch) * 1000)
        let summary = counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        FileHandle.standardError.write(Data("haptic t=\(ms)ms \(name) value=\(Int((value * 100).rounded()))% | \(summary)\n".utf8))
    }
}
