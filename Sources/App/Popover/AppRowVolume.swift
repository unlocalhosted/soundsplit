import AppKit
import SwiftUI

/// The row's volume: a number you scrub, in its own column track after the chip.
///
///     Music  ▁▃▅▂▇▃▁  [Desk ⌄]   80%
///                                ↕  drag up = louder
///
/// It never changes the row's height (the old hover slider grew a second line on every hover).
///
/// | State     | Picture |
/// |-----------|---------|
/// | rest      | `80%`, rounded mono digits, secondary; rolls (`.numericText`) on discrete changes |
/// | hover     | ↕ cursor, faint capsule, "Drag up or down to change volume" |
/// | drag      | cursor hidden and pinned where it started (a dial); capsule a step darker; a thin vertical fill beside the number; detents 0/50/100 with `tick` and a 2 pt hold |
/// | scroll    | wheel / trackpad over the number adjusts it, same detents |
/// | focused   | focus ring; ↑/↓ 1 %, ⇧ 10 %, Return to type |
/// | typing    | inline field (double-click or Return); Return commits, Esc or leaving cancels |
/// | muted (0) | speaker-slash glyph, secondary; a click restores the previous value |
/// | disabled  | dimmed number, no cursor, no gestures, not focusable (paused / blocked routes) |
///
/// Drag rates: 1 % per 2 pt; ⌥ fine 0.25 % per pt (shown rounded); ⇧ coarse, 5 % steps.
/// Model writes are throttled to ≤ 30 Hz while the value moves, and the final value is written on release.
struct AppRowVolume: View {
    let appName: String
    let value: Float
    var isAdjustable = true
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
        static let scrollEnd: Double = 0.35        // s without scroll events ends a scroll
        static let indicatorLinger: Double = 0.6
        static let keyStep: Float = 0.01
        static let keyBigStep: Float = 0.10
        /// VoiceOver increment / decrement.
        static let step: Float = 0.05
        static let indicatorHeight: CGFloat = 18
        static let indicatorWidth: CGFloat = 3
        static let highlightHeight: CGFloat = 24
        static let highlightInset: CGFloat = 4
    }

    private var adjustable: Bool { isAdjustable && isEnabled }
    private var shown: Float { live ?? value }
    private var percent: Int { Int((shown * 100).rounded()) }
    private var muted: Bool { percent == 0 }
    private var dragging: Bool { isDragging || simulation == .drag }
    private var highlighted: Bool { adjustable && (hovering || dragging || simulation == .hover || editing) }
    private var showsEditor: Bool { editing || simulation == .edit }

    var body: some View {
        ZStack(alignment: .trailing) {
            if showsEditor {
                editor
            } else {
                readout
            }
        }
        .frame(width: ColumnTrack.volume, height: Metrics.highlightHeight, alignment: .trailing)
        .background {
            Capsule(style: .continuous)
                .fill(dragging || showsEditor ? AppRowPalette.press : AppRowPalette.hover.opacity(1.4))
                .padding(.horizontal, -Metrics.highlightInset)
                .opacity(highlighted || showsEditor ? 1 : 0)
                .animation(Motion.fade.animation, value: highlighted)
        }
        .overlay {
            if focus.wrappedValue == .volume && !showsEditor {
                Capsule(style: .continuous).strokeBorder(AppRowPalette.focus, lineWidth: 2.5)
                    .padding(.horizontal, -Metrics.highlightInset - 1).padding(.vertical, -1)
            }
        }
        .overlay(alignment: .leading) { indicator }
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
                if simulation == .edit { draft = "\(Int((value * 100).rounded()))" }
            }
            .accessibilityLabel("\(appName) volume, percent")
    }

    /// A thin vertical fill in the gap before the number, while the value is moving.
    private var indicator: some View {
        let fill = CGFloat(min(1, max(0, shown)))
        return ZStack(alignment: .bottom) {
            Capsule(style: .continuous).fill(AppRowPalette.track)
            Capsule(style: .continuous).fill(AppRowPalette.fill)
                .frame(height: max(Metrics.indicatorWidth, Metrics.indicatorHeight * fill))
        }
        .frame(width: Metrics.indicatorWidth, height: Metrics.indicatorHeight)
        // Centred in the free space between the chip and the number's capsule.
        .offset(x: -(Metrics.highlightInset + ColumnTrack.volumeGap + Metrics.indicatorWidth) / 2)
        .opacity(indicatorShown ? 1 : 0)
        .scaleEffect(y: indicatorShown || reduceMotion ? 1 : 0.6, anchor: .center)
        .animation(reduceMotion ? nil : Motion.snap.animation, value: indicatorShown)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Pointer

    private func hover(_ phase: HoverPhase) {
        switch phase {
        case .active:
            if !hovering { hovering = true }
            guard adjustable else { return }
            if !cursorPushed { NSCursor.resizeUpDown.push(); cursorPushed = true }
            engine.watchScroll { points in scrolled(points) } ended: { endInteraction() }
        case .ended:
            hovering = false
            engine.unwatchScroll()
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
                    if muted { setDiscrete(restore) }   // click at 0 → back to the previous value
                    return
                }
                endInteraction()
            }
    }

    private func scrolled(_ points: Double) {
        if !engine.isDragging && live == nil { engine.begin(from: Double(shown)) }
        apply(points: points, flags: NSEvent.modifierFlags)
    }

    /// One step of scrub travel (points, positive = up = louder).
    private func apply(points: Double, flags: NSEvent.ModifierFlags) {
        guard let next = engine.travel(points: points, flags: flags) else { return }
        if live == nil || !indicatorShown { indicator(true) }
        live = Float(next)
        engine.write(Float(next), to: onChange)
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
        let next = min(1, max(0, (old + Double(delta)) * 100).rounded() / 100)
        if Metrics.detents.contains(where: { (old < $0 && next >= $0) || (old > $0 && next <= $0) }) { engine.tick() }
        setDiscrete(Float(next))
        indicator(true)
        indicator(false)
    }

    private func setDiscrete(_ v: Float) {
        live = nil
        onChange(min(1, max(0, v)))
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
        engine.unwatchScroll()
        if engine.isDragging { _ = engine.endDrag() }
        if cursorPushed { NSCursor.pop(); cursorPushed = false }
    }
}

/// The scrub's mechanics, outside SwiftUI state (event monitors, cursor, throttle, detents).
@MainActor
final class AppRowVolumeEngine {
    typealias Metrics = AppRowVolume.Metrics

    private(set) var isDragging = false
    private(set) var isScrolling = false
    var lingerTask: Task<Void, Never>?

    /// Unrounded position, so fine travel accumulates.
    private var raw: Double = 0
    private var hold: Double = 0
    private var moved = false
    private var cursorHidden = false
    private var dragMonitor: Any?
    private var scrollMonitor: Any?
    private var scrollEndTask: Task<Void, Never>?
    private var lastTick = Date.distantPast
    private var lastWrite = Date.distantPast
    private var pendingWrite: Task<Void, Never>?

    func begin(from value: Double) {
        raw = value
        hold = 0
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

    // MARK: Scroll (only while the pointer is over the number)

    func watchScroll(_ onTravel: @escaping (Double) -> Void, ended: @escaping () -> Void) {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
            guard let self else { return event }
            let dy = Double(event.scrollingDeltaY)
            guard dy != 0 else { return nil }
            // Physical up = louder, whatever the natural-scrolling setting.
            let up = event.isDirectionInvertedFromDevice ? -dy : dy
            let points = event.hasPreciseScrollingDeltas ? up : up * 2   // a wheel line ≈ 1 %
            self.isScrolling = true
            onTravel(points)
            self.scrollEndTask?.cancel()
            self.scrollEndTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(Metrics.scrollEnd))
                guard !Task.isCancelled else { return }
                self.isScrolling = false
                ended()
            }
            return nil   // the number owns the scroll; the list underneath doesn't move
        }
    }

    func unwatchScroll() {
        if let m = scrollMonitor { NSEvent.removeMonitor(m) }
        scrollMonitor = nil
    }

    // MARK: Travel → value

    /// Applies travel with rate by modifier, soft detents (0/50/100: `tick` + a 2 pt hold) and clamping.
    /// Returns the value to show, or nil when nothing changed.
    func travel(points: Double, flags: NSEvent.ModifierFlags) -> Double? {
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
        if let d = Metrics.detents.first(where: { (old < $0 && raw >= $0) || (old > $0 && raw <= $0) }) {
            raw = d
            hold = Metrics.detentHold
            tick()
        }
        let quantum = fine ? Metrics.fineStep : coarse ? Metrics.coarseStep : 0.01
        return (raw / quantum).rounded() * quantum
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
