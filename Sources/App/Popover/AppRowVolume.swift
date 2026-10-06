import AppKit
import SwiftUI

/// The row's volume: a thumbwheel sunk in the panel and a number you scrub, in their own column track after the chip.
///
///     Music  ▁▃▅▂▇▃▁  [Desk ⌄]   ▤ 80%
///                                ↕  roll, drag or scroll up = louder
///
/// It never changes the row's height (the old hover slider grew a second line on every hover).
///
/// | State     | Picture |
/// |-----------|---------|
/// | rest      | `80%`, rounded mono digits, secondary; rolls (`.numericText`) on discrete changes |
/// | hover     | ↕ cursor, faint capsule, "Drag up or down to change volume" |
/// | drag      | cursor hidden and pinned where it started (a dial); capsule a step darker; the wheel backlit in the app's accent, its ridges rolling; detents 0/50/100 with `tick`, a haptic and a 2 pt hold |
/// | scroll    | wheel / trackpad over the thumbwheel or number adjusts it, same detents (AppRowVolumeScrollAnchor); never scrolls the list |
/// | focused   | focus ring; ↑/↓ 1 %, ⇧ 10 %, Return to type |
/// | typing    | inline field (double-click or Return); Return commits, Esc or leaving cancels |
/// | muted (0) | speaker-slash glyph, secondary; wheel frosted cool grey; a click restores the previous value |
/// | disabled  | dimmed number, flat, dim wheel, no cursor, no gestures, not focusable (paused / blocked routes) |
///
/// The thumbwheel (AppRowVolumeWheel.swift) is part of the same hit target; its ridges roll in 2 % detents
/// with the haptic clicks. Haptics (VolumeHaptics, AppRowVolumeInput.swift): a
/// crisp click per 2 % of travel, `levelChange` at 50 %, `alignment` at the 0 / 100 % stops and on unmute.
///
/// Values: the readout rounds to the nearest percent, and any write that reads as 100 % (or 0 %) stores
/// exactly 1.0 (or 0), so "100%" is never 0.995 underneath and a Same-as-Mac route at 100 % can settle.
///
/// Drag rates: 1 % per 2 pt; ⌥ fine 0.25 % per pt (shown rounded); ⇧ coarse, 5 % steps.
/// Model writes are throttled to ≤ 30 Hz while the value moves, and the final value is written on release.
struct AppRowVolume: View, @MainActor Equatable {
    let appName: String
    let value: Float
    var isAdjustable = true
    /// The app's accent: the wheel is backlit with it while the value moves.
    var tint: Color = .accentColor
    let onChange: (Float) -> Void
    @Binding var isDragging: Bool
    var focus: FocusState<AppRowFocus?>.Binding

    @Environment(\.resolvedReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.appRowVolumeSimulation) private var simulation

    @State private var hovering = false
    @State private var cursorPushed = false
    /// The value shown while the user is changing it (ahead of the throttled model writes).
    @State private var live: Float?
    /// The wheel stays lit a moment after the value stops moving.
    @State private var indicatorShown = false
    @State private var editing = false
    @State private var draft = ""
    /// Last non-zero value, for click-to-unmute.
    @State private var restore: Float = 1
    @State private var engine = AppRowVolumeEngine()
    @FocusState private var fieldFocused: Bool

    enum Metrics {
        static let perPoint: Double = 0.005        // 1 % per 2 pt
        static let finePerPoint: Double = 0.0025   // ⌥: 0.25 % per pt
        static let coarsePerPoint: Double = 0.01   // ⇧: moves faster, lands on 5 % steps
        static let coarseStep: Double = 0.05
        static let fineStep: Double = 0.0025
        static let detents: [Double] = [0, 0.5, 1]
        static let detentHold: Double = 2          // pt of travel held at a detent
        static let tickSpacing: Double = 0.09      // s between ticks (debounce)
        static let writeInterval: Double = 1.0 / 30
        static let hapticSpacing: Double = 0.025   // s between detent clicks; faster travel skips clicks
        static let hapticStep: Int = 2             // a detent click every 2 % (50 across the range)
        static let wheelGap: CGFloat = 6
        static let indicatorLinger: Double = 0.6
        static let keyStep: Float = 0.01
        static let keyBigStep: Float = 0.10
        /// VoiceOver increment / decrement.
        static let step: Float = 0.05
        static let highlightHeight: CGFloat = 24
        static let highlightInset: CGFloat = 4
    }

    /// The number and wheel don't move with the row's choreography: during a jump's keyframes the
    /// row rebuilds its sentence every frame, and this column is skipped unless its own inputs changed.
    static func == (a: AppRowVolume, b: AppRowVolume) -> Bool {
        a.appName == b.appName && a.value == b.value && a.isAdjustable == b.isAdjustable && a.tint == b.tint
            && a.isDragging == b.isDragging && a.focus.wrappedValue == b.focus.wrappedValue
    }

    private var adjustable: Bool { isAdjustable && isEnabled }
    private var shown: Float { live ?? value }
    private var percent: Int { AppRowVolume.percent(shown) }
    private var muted: Bool { percent == 0 }
    private var dragging: Bool { isDragging || simulation == .drag }
    private var highlighted: Bool { adjustable && (hovering || dragging || simulation == .hover || editing) }
    private var showsEditor: Bool { editing || simulation == .edit }

    var body: some View {
        HStack(spacing: 0) {
            AppRowVolumeWheel(value: wheelValue, activity: wheelActivity, isEnabled: adjustable, tint: tint,
                              reduceMotion: reduceMotion)
                .overlay {
                    // The focus ring hugs the slot (the opening you'd put your thumb in).
                    if focus.wrappedValue == .volume && !showsEditor {
                        RoundedRectangle(cornerRadius: VolumeWheelCache.cornerRadius + 2.5, style: .continuous)
                            .strokeBorder(AppRowPalette.focus, lineWidth: 2.5)
                            .padding(-3)
                    }
                }
            Spacer(minLength: Metrics.wheelGap)
            ZStack(alignment: .trailing) {
                if showsEditor {
                    editor
                } else {
                    readout
                }
            }
        }
        .frame(width: ColumnTrack.volume, height: Metrics.highlightHeight, alignment: .trailing)
        .background {
            AppRowVolumeScrollAnchor(isEnabled: adjustable && !showsEditor,
                                     onScroll: { points, flags in scrolled(points, flags: flags) },
                                     onEnd: { endScroll() })
                .padding(.horizontal, -Metrics.highlightInset)
        }
        .background {
            Capsule(style: .continuous)
                .fill(dragging || showsEditor ? AppRowPalette.press : AppRowPalette.hover.opacity(1.4))
                // Behind the number only: the wheel shows its own hover (its ridges brighten), and a
                // capsule end peeking out around the slot read as a halo.
                .padding(.leading, AppRowVolumeWheel.slot.width + 2)
                .padding(.trailing, -Metrics.highlightInset)
                .opacity(highlighted || showsEditor ? 1 : 0)
                .animation(Motion.fade.animation, value: highlighted)
        }
        .opacity(isAdjustable ? 1 : 0.45)
        .contentShape(Rectangle())
        .onContinuousHover { phase in hover(phase) }
        .gesture(adjustable && !showsEditor ? drag : nil)
        .help(adjustable ? "Drag up or down to change volume" : "")
        .focusable(adjustable && !showsEditor)
        .focused(focus, equals: .volume)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow, .return]) { press in key(press) }
        .onChange(of: value, initial: true) { _, v in
            if v > 0 { restore = v }
            if let l = live, abs(l - v) < 0.0005, !isDragging, !engine.isScrolling { live = nil }
        }
        .onChange(of: simulation, initial: true) { _, sim in indicator(sim == .drag) }
        .onDisappear { teardown() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(appName) volume")
        .accessibilityValue(muted ? "muted" : "\(percent) percent")
        .accessibilityAddTraits(adjustable ? [] : [.isStaticText])
        .accessibilityAdjustableAction { direction in
            guard adjustable else { return }
            switch direction {
            case .increment: step(by: Metrics.step)
            case .decrement: step(by: -Metrics.step)
            @unknown default: break
            }
        }
        .accessibilityAction(named: "Type a volume") { if adjustable { beginEditing() } }
    }

    // MARK: Pictures

    @ViewBuilder private var readout: some View {
        if muted {
            Image(systemName: "speaker.slash.fill")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .transition(.opacity)
        } else {
            // The digits carry the value; the % sign is a quieter unit (critique: "100%" at full
            // weight in every row out-shouted the app names).
            Text("\(percent)\(Text("%").font(.system(.callout, design: .rounded, weight: .medium)).foregroundStyle(.tertiary))")
                .font(.percentReadout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
                .contentTransition(Motion.numberTransition(reduceMotion: reduceMotion))
                // Rolls on discrete changes (keys, typed value, unmute, outside changes); follows the
                // pointer instantly while scrubbing.
                .animation(live != nil || dragging || reduceMotion ? nil : Motion.snap.animation, value: percent)
        }
    }

    private var editor: some View {
        TextField("", text: $draft)
            .textFieldStyle(.plain)
            .font(.percentReadout)
            .multilineTextAlignment(.trailing)
            .foregroundStyle(.primary)
            .focused($fieldFocused)
            .onSubmit(commitEditing)
            .onKeyPress(.escape) { cancelEditing(); return .handled }
            .onChange(of: fieldFocused) { _, focused in if !focused && editing { cancelEditing() } }
            .onAppear {
                if simulation == .edit { draft = "\(AppRowVolume.percent(value))" }
            }
            .accessibilityLabel("\(appName) volume, percent")
    }

    /// The wheel's ridges step in the haptic detents (2 %), so what you see matches what you feel.
    private var wheelValue: Float {
        let step = Float(Metrics.hapticStep) / 100
        return (shown / step).rounded() * step
    }

    private var wheelActivity: AppRowVolumeWheel.Activity {
        if dragging || indicatorShown || engine.isScrolling { return .adjusting }
        return highlighted ? .hover : .rest
    }

    // MARK: Pointer

    private func hover(_ phase: HoverPhase) {
        switch phase {
        case .active:
            if !hovering { hovering = true }
            guard adjustable else { return }
            if !cursorPushed { NSCursor.resizeUpDown.push(); cursorPushed = true }
        case .ended:
            hovering = false
            if cursorPushed && !isDragging { NSCursor.pop(); cursorPushed = false }
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { _ in
                guard !isDragging else { return }
                if NSApp.currentEvent?.clickCount == 2 { beginEditing(); return }
                isDragging = true
                engine.beginDrag(from: Double(shown)) { points, flags in
                    apply(points: points, flags: flags)
                }
            }
            .onEnded { _ in
                guard isDragging else { return }
                let moved = engine.endDrag()
                isDragging = false
                if cursorPushed && !hovering { NSCursor.pop(); cursorPushed = false }
                if !moved {
                    if muted {   // click at 0 → back to the previous value
                        VolumeHaptics.mute(Double(restore))
                        setDiscrete(restore)
                    }
                    return
                }
                endInteraction()
            }
    }

    private func scrolled(_ points: Double, flags: NSEvent.ModifierFlags) {
        guard adjustable, !engine.isDragging else { return }
        if !engine.isScrolling {
            engine.isScrolling = true
            engine.begin(from: Double(shown))
        }
        apply(points: points, flags: flags)
    }

    private func endScroll() {
        guard engine.isScrolling else { return }
        engine.isScrolling = false
        endInteraction()
    }

    /// One step of scrub travel (points, positive = up = louder).
    private func apply(points: Double, flags: NSEvent.ModifierFlags) {
        guard let next = engine.travel(points: points, flags: flags) else { return }
        if live == nil || !indicatorShown { indicator(true) }
        let stored = AppRowVolume.normalized(next)
        live = stored
        engine.write(stored, to: onChange)
    }

    private func endInteraction() {
        if let l = live { engine.flush(l, to: onChange) }
        indicator(false)
        // Hand back to the model once it has the final value (see onChange(of: value)).
        let finalValue = live
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            if live == finalValue && !isDragging && !engine.isScrolling { live = nil }
        }
    }

    private func indicator(_ on: Bool) {
        engine.lingerTask?.cancel()
        if on { indicatorShown = true; return }
        engine.lingerTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(reduceMotion ? 0 : Metrics.indicatorLinger))
            guard !Task.isCancelled else { return }
            indicatorShown = false
        }
    }

    // MARK: Keys and typing

    private func key(_ press: KeyPress) -> KeyPress.Result {
        guard adjustable, !showsEditor else { return .ignored }
        switch press.key {
        case .return: beginEditing()
        case .upArrow: step(by: press.modifiers.contains(.shift) ? Metrics.keyBigStep : Metrics.keyStep)
        default: step(by: press.modifiers.contains(.shift) ? -Metrics.keyBigStep : -Metrics.keyStep)
        }
        return .handled
    }

    private func step(by delta: Float) {
        let old = Double(value)
        let next = min(1, max(0, ((old + Double(delta)) * 100).rounded() / 100))
        if Metrics.detents.contains(where: { (old < $0 && next >= $0) || (old > $0 && next <= $0) }) {
            engine.tick()
        }
        setDiscrete(Float(next))
        indicator(true)
        indicator(false)
    }

    private func setDiscrete(_ v: Float) {
        live = nil
        onChange(AppRowVolume.normalized(Double(v)))
    }

    private func beginEditing() {
        draft = "\(percent)"
        editing = true
        DispatchQueue.main.async { fieldFocused = true }
    }

    private func commitEditing() {
        let digits = draft.filter(\.isNumber)
        editing = false
        focus.wrappedValue = .volume
        guard let n = Int(digits.prefix(3)) else { return }
        setDiscrete(Float(min(100, max(0, n))) / 100)
    }

    private func cancelEditing() {
        editing = false
        focus.wrappedValue = .volume
    }

    private func teardown() {
        engine.isScrolling = false
        if engine.isDragging { _ = engine.endDrag() }
        if cursorPushed { NSCursor.pop(); cursorPushed = false }
    }
}

extension AppRowVolume {
    /// The percent shown for a stored value: nearest, in Double (Float `0.995 * 100` must read 100, not 99).
    static func percent(_ v: Float) -> Int { Int((Double(min(1, max(0, v))) * 100).rounded()) }

    /// What a write stores: clamped, and exactly 1 / 0 whenever it would read as 100 % / 0 %.
    static func normalized(_ v: Double) -> Float {
        let c = min(1, max(0, v))
        let p = (c * 100).rounded()
        if p >= 100 { return 1 }
        if p <= 0 { return 0 }
        return Float(c)
    }
}

/// The scrub's mechanics, outside SwiftUI state (event monitors, cursor, throttle, detents).
@MainActor
final class AppRowVolumeEngine {
    typealias Metrics = AppRowVolume.Metrics

    private(set) var isDragging = false
    /// A wheel / trackpad scroll is adjusting the value (set by the view from AppRowVolumeScrollAnchor).
    var isScrolling = false
    /// The last `travel` landed on a detent (0 / 50 / 100).
    private(set) var crossedDetent = false
    var lingerTask: Task<Void, Never>?

    /// Unrounded position, so fine travel accumulates.
    private var raw: Double = 0
    private var hold: Double = 0
    private var moved = false
    private var cursorHidden = false
    private var dragMonitor: Any?
    private var lastTick = Date.distantPast
    private var lastHaptic = Date.distantPast
    /// The percent the shown value was at after the last travel (for detent crossings).
    private var lastPercent = 0
    private var lastWrite = Date.distantPast
    private var pendingWrite: Task<Void, Never>?

    func begin(from value: Double) {
        raw = value
        hold = 0
        lastPercent = Int((value * 100).rounded())
    }

    // MARK: Drag (a dial: the cursor is hidden and pinned where it started)

    func beginDrag(from value: Double, onTravel: @escaping (Double, NSEvent.ModifierFlags) -> Void) {
        begin(from: value)
        isDragging = true
        moved = false
        dragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] event in
            guard let self, self.isDragging else { return event }
            let dy = Double(event.deltaY)
            guard dy != 0 else { return event }
            if !self.cursorHidden {
                // Pin the pointer: travel keeps arriving as deltas, the cursor stays put.
                NSCursor.hide()
                CGAssociateMouseAndMouseCursorPosition(0)
                self.cursorHidden = true
            }
            self.moved = true
            onTravel(-dy, event.modifierFlags)   // up = louder
            return event
        }
    }

    /// Returns whether the pointer travelled (false: it was a click).
    func endDrag() -> Bool {
        if let m = dragMonitor { NSEvent.removeMonitor(m) }
        dragMonitor = nil
        if cursorHidden {
            CGAssociateMouseAndMouseCursorPosition(1)
            NSCursor.unhide()
            cursorHidden = false
        }
        isDragging = false
        return moved
    }

    // MARK: Travel → value

    /// Applies travel with rate by modifier, soft detents (0/50/100: `tick` + a 2 pt hold) and clamping.
    /// Returns the value to show, or nil when nothing changed.
    func travel(points: Double, flags: NSEvent.ModifierFlags) -> Double? {
        crossedDetent = false
        var p = points
        if hold > 0 {
            let used = min(abs(p), hold)
            hold -= used
            p = p > 0 ? p - used : p + used
            if p == 0 { return nil }
        }
        let fine = flags.contains(.option), coarse = flags.contains(.shift)
        let rate = fine ? Metrics.finePerPoint : coarse ? Metrics.coarsePerPoint : Metrics.perPoint
        let old = raw
        raw = min(1, max(0, raw + p * rate))
        let e = 1e-9   // landing exactly on a detent counts (0.56 − 0.06 is 0.5000000001)
        if let d = Metrics.detents.first(where: { (old < $0 - e && raw >= $0 - e) || (old > $0 + e && raw <= $0 + e) }) {
            raw = d
            hold = Metrics.detentHold
            crossedDetent = true
            tick()
            if d == 0.5 { VolumeHaptics.centre(d) } else { VolumeHaptics.stop(d) }
        }
        let quantum = fine ? Metrics.fineStep : coarse ? Metrics.coarseStep : 0.01
        let shown = (raw / quantum).rounded() * quantum
        crossings(to: shown)
        return shown
    }

    /// Distance-driven detents: a click each time the shown value enters a new 2 % step — slow turns
    /// click slowly, fast turns quickly — at most one per 25 ms; clicks that come faster are dropped,
    /// never queued (a real knob doesn't buzz). 0 / 50 / 100 already had their own pattern.
    private func crossings(to shown: Double) {
        let percent = Int((shown * 100).rounded())
        defer { lastPercent = percent }
        func bucket(_ p: Int, _ size: Int) -> Int { Int((Double(p) / Double(size)).rounded(.down)) }
        guard bucket(percent, Metrics.hapticStep) != bucket(lastPercent, Metrics.hapticStep), !crossedDetent else { return }
        let now = Date()
        guard now.timeIntervalSince(lastHaptic) >= Metrics.hapticSpacing else { return }
        lastHaptic = now
        VolumeHaptics.step(shown)
    }

    func tick() {
        let now = Date()
        guard now.timeIntervalSince(lastTick) >= Metrics.tickSpacing else { return }
        lastTick = now
        SoundPlayer.shared.play(.tick)
    }

    // MARK: Throttled writes

    /// ≤ 30 Hz: writes now if the last write is old enough, else once at the end of the window.
    func write(_ value: Float, to onChange: @escaping (Float) -> Void) {
        let since = Date().timeIntervalSince(lastWrite)
        pendingWrite?.cancel()
        if since >= Metrics.writeInterval {
            lastWrite = Date()
            onChange(value)
        } else {
            pendingWrite = Task { @MainActor in
                try? await Task.sleep(for: .seconds(Metrics.writeInterval - since))
                guard !Task.isCancelled else { return }
                self.lastWrite = Date()
                onChange(value)
            }
        }
    }

    /// The final value, on release.
    func flush(_ value: Float, to onChange: (Float) -> Void) {
        pendingWrite?.cancel()
        pendingWrite = nil
        lastWrite = Date()
        onChange(value)
    }
}

/// Focusable parts of a row, in Tab order.
enum AppRowFocus: Hashable {
    case chip, volume, action
}

// MARK: - Gallery hook

/// Component gallery only: draw a row's number as if hovered, dragged or being typed into.
enum AppRowVolumeSimulation: Equatable, Sendable {
    case none, hover, drag, edit
}

private struct AppRowVolumeSimulationKey: EnvironmentKey {
    static let defaultValue = AppRowVolumeSimulation.none
}

extension EnvironmentValues {
    var appRowVolumeSimulation: AppRowVolumeSimulation {
        get { self[AppRowVolumeSimulationKey.self] }
        set { self[AppRowVolumeSimulationKey.self] = newValue }
    }
}
