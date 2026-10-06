import AppKit
import SwiftUI

/// The row's volume: a Control-Center capsule slider.
/// Fill follows the pointer 1:1 (no animation). Detents at 0, 50 and 100 % with `tick`;
/// ⌥-drag moves 5× finer and skips detents; double-click returns to 100 %.
/// Keys: ← / → 5 %, ⌥ ← / → 1 %, Home / End 0 / 100 %.
struct AppRowVolume: View {
    let appName: String
    let value: Float
    let onChange: (Float) -> Void
    @Binding var isDragging: Bool
    var focus: FocusState<AppRowFocus?>.Binding

    @Environment(\.resolvedReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false
    @State private var anchor: (x: CGFloat, value: Float, fine: Bool)?

    enum Metrics {
        static let height: CGFloat = 18
        static let track: CGFloat = 4
        static let knob: CGFloat = 13
        static let knobDragScale: CGFloat = 1.12
        static let readoutWidth: CGFloat = 34
        static let detents: [Float] = [0, 0.5, 1]
        static let detentPull: Float = 0.02     // snaps within ±2 %
        static let fineScale: CGFloat = 0.2     // ⌥-drag
        static let step: Float = 0.05
        static let fineStep: Float = 0.01
    }

    private var percent: Int { Int((value * 100).rounded()) }
    private var showsReadout: Bool { hovering || isDragging || focus.wrappedValue == .volume }

    var body: some View {
        HStack(spacing: Spacing.xs) {
            GeometryReader { geo in
                let w = max(1, geo.size.width - Metrics.knob)
                let x = Metrics.knob / 2 + w * CGFloat(value)
                ZStack(alignment: .leading) {
                    Capsule().fill(AppRowPalette.track).frame(height: Metrics.track)
                    Capsule().fill(AppRowPalette.fill).frame(width: max(Metrics.track, x), height: Metrics.track)
                    Circle()
                        .fill(.white)
                        .shadow(color: .black.opacity(0.12), radius: 0, x: 0, y: 0)
                        .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
                        .shadow(color: .black.opacity(isDragging ? 0.28 : 0.22), radius: isDragging ? 4 : 1.5, y: isDragging ? 2 : 1)
                        .frame(width: Metrics.knob, height: Metrics.knob)
                        .scaleEffect(isDragging && !reduceMotion ? Metrics.knobDragScale : 1)
                        .overlay {
                            if focus.wrappedValue == .volume {
                                Circle().strokeBorder(AppRowPalette.focus, lineWidth: 3).padding(-3)
                            }
                        }
                        .offset(x: x - Metrics.knob / 2)
                        .animation(Motion.snap.resolved(reduceMotion: reduceMotion), value: isDragging)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(drag(width: w))
            }
            .frame(height: Metrics.height)
            .onHover { hovering = $0 }

            Text("\(percent)%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .contentTransition(Motion.numberTransition(reduceMotion: reduceMotion))
                .animation(isDragging ? nil : Motion.snap.resolved(reduceMotion: reduceMotion), value: percent)
                .frame(width: Metrics.readoutWidth, alignment: .trailing)
                .opacity(showsReadout ? 1 : 0)
                .animation(Motion.fade.animation, value: showsReadout)
        }
        .focusable(isEnabled)
        .focused(focus, equals: .volume)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .home, .end]) { press in
            let step = press.modifiers.contains(.option) ? Metrics.fineStep : Metrics.step
            switch press.key {
            case .leftArrow: commit(value - step, crossingFrom: value)
            case .rightArrow: commit(value + step, crossingFrom: value)
            case .home: commit(0, crossingFrom: value)
            default: commit(1, crossingFrom: value)
            }
            return .handled
        }
        .accessibilityHidden(true)   // the row exposes volume as its adjustable action
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { g in
                let fine = NSEvent.modifierFlags.contains(.option)
                if anchor == nil {
                    isDragging = true
                    if NSApp.currentEvent?.clickCount == 2 {
                        commit(1, crossingFrom: value)   // double-click → 100 %
                        anchor = (g.location.x, 1, fine)
                        return
                    }
                    let start = fine ? value : Float((g.location.x - Metrics.knob / 2) / width)
                    anchor = (g.location.x, start, fine)
                    commit(start, crossingFrom: value, snaps: !fine)
                    return
                }
                guard var a = anchor else { return }
                if a.fine != fine {           // re-anchor when ⌥ changes mid-drag
                    a = (g.location.x, value, fine)
                    anchor = a
                }
                let scale = fine ? Metrics.fineScale : 1
                let next = a.value + Float((g.location.x - a.x) * scale / width)
                commit(next, crossingFrom: value, snaps: !fine)
            }
            .onEnded { _ in
                anchor = nil
                isDragging = false
            }
    }

    /// Clamps, applies detents, plays `tick` when a detent is reached or crossed.
    private func commit(_ proposed: Float, crossingFrom old: Float, snaps: Bool = true) {
        var v = min(1, max(0, proposed))
        if snaps, let d = Metrics.detents.first(where: { abs($0 - v) <= Metrics.detentPull }) { v = d }
        guard v != old else { return }
        let crossed = Metrics.detents.contains { d in
            (old < d && v >= d) || (old > d && v <= d)
        }
        if crossed { SoundPlayer.shared.play(.tick) }
        onChange(v)
    }
}

/// Focusable parts of a row, in Tab order.
enum AppRowFocus: Hashable {
    case chip, volume, action
}
