import SwiftUI

// The connection slot between the app name and the chip: a semantic level bar.
// While live it IS the connection: a short rolling history of the real level, emitted at the
// source and travelling toward the device, in the app tint → device accent gradient.

/// Geometry of the bar.
enum AppRowMeterMetrics {
    static let height: CGFloat = 16
    static let minWidth: CGFloat = 24
    static let pitch: CGFloat = 5               // one history sample every 5 pt
    static let tickWidth: CGFloat = 2.5
    static let tickMin: CGFloat = 2             // = the baseline: quiet moments merge into a solid line
    static let tickMax: CGFloat = 11
    static let levelGain: Double = 1.0          // peak → tick height
    static let history: Double = 1.8            // seconds of level shown
    static let baseline: CGFloat = 1.5
    static let restOpacity: Double = 0.38
    static let liveOpacity: Double = 0.85
    static let dot: CGFloat = 1.6
    static let dotPitch: CGFloat = 4
    static let glyphGap: CGFloat = 9            // half-gap around a glyph at the break
    /// The history steps one tick per redraw (an LED scroller: no sub-tick motion, so no aliasing),
    /// which makes the redraw rate history / capacity ≈ 15 Hz for a 120-pt bar.
    static func stepInterval(width: CGFloat) -> Double {
        history / Double(max(1, Int((width - 4) / pitch)))
    }
    /// The attention call (dots brightening in sequence).
    static let callInterval: Double = 1.0 / 20
    /// The chip's glow follows the already-smoothed level; 10 Hz is indistinguishable and a third of the cost.
    static let backlightInterval: Double = 1.0 / 10
}

/// One clock for every row's live drawing. All meters and backlights redraw in the same
/// transaction (one commit per tick instead of one per row and timeline), and the timer runs only
/// while something live is visible. Subscribers ask for an interval; the clock ticks at the fastest.
@MainActor @Observable
final class AppRowClock {
    static let shared = AppRowClock()

    /// Advances every tick. Read it only while you need to move.
    private(set) var now = Date()
    /// Advances at most every `slowInterval` (the chip backlight).
    private(set) var slowNow = Date()
    static let slowInterval: Double = AppRowMeterMetrics.backlightInterval

    @ObservationIgnored private var subscribers: [UUID: Double] = [:]
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var currentInterval: Double = 0

    func subscribe(_ id: UUID, interval: Double) {
        subscribers[id] = interval
        reschedule()
    }

    func unsubscribe(_ id: UUID) {
        guard subscribers.removeValue(forKey: id) != nil else { return }
        reschedule()
    }

    private func reschedule() {
        let wanted = subscribers.values.min() ?? 0
        guard wanted != currentInterval else { return }
        timer?.invalidate()
        timer = nil
        currentInterval = wanted
        guard wanted > 0 else { return }
        let t = Timer(timeInterval: wanted, repeats: true) { _ in
            MainActor.assumeIsolated { AppRowClock.shared.tick() }
        }
        t.tolerance = wanted * 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let date = Date()
        now = date
        if date.timeIntervalSince(slowNow) >= Self.slowInterval * 0.9 { slowNow = date }
    }
}

/// Rolling level history, owned by one row. Not observable: it is advanced on `AppRowClock` ticks.
/// Index 0 is the newest sample (at the source end); samples age toward the device.
@MainActor
final class AppRowLevelHistory {
    private(set) var samples: [Double] = []
    /// Level now, as delivered: the source (LevelFeed) already applies MeterTiming 60 ms attack /
    /// 300 ms release, so smoothing again here would only add lag. Drives the chip backlight.
    private(set) var level: Double = 0
    /// Sub-tick offset (0 while stepping; kept so a smooth-scroll variant needs no API change).
    private(set) var phase: Double = 0
    private var lastDate: Date?
    private var sinceSample: Double = 0

    /// Advances to `date`. Idempotent per date, so two timelines may call it in one frame.
    func advance(to date: Date, target: Double, capacity: Int, steps: Bool) {
        guard capacity > 0 else { return }
        let interval = steps ? 0.25 : AppRowMeterMetrics.history / Double(capacity)
        guard let last = lastDate else {
            lastDate = date
            return
        }
        let elapsed = date.timeIntervalSince(last)
        guard elapsed > 0 else { return }
        lastDate = date
        // A gap (popover was closed, row was paused) doesn't fast-forward old silence.
        let dt = min(elapsed, 0.25)
        level = target.isFinite ? max(0, min(1, target)) : 0
        sinceSample += dt
        while sinceSample >= interval {
            sinceSample -= interval
            samples.insert(level, at: 0)
        }
        if samples.count > capacity + 1 { samples.removeLast(samples.count - capacity - 1) }
        phase = 0   // stepping, see `AppRowMeterMetrics.stepInterval`
    }

    /// Marks a pause in sampling (not live / not visible) without dropping the shape.
    func suspend() { lastDate = nil }

    /// Empties the bar (a jump landed: new destination, new history).
    func reset() {
        samples = []
        level = 0
        phase = 0
        sinceSample = 0
        lastDate = nil
    }
}

/// Draws the slot for one `AppRowPresentation.Line`.
struct AppRowMeter: View, @MainActor Equatable {
    let line: AppRowPresentation.Line
    let tint: Color
    let accent: Color
    /// The previous destination's accent, while the old history scrolls off.
    let oldAccent: Color
    let history: AppRowLevelHistory
    let level: @MainActor () -> Float?
    let frame: AppRowFrame
    let isVisible: Bool
    let errorTrigger: Int
    /// Half-width of a clear gap at the middle of the bar, where the inline status sits (its words,
    /// glyph and action replace the glyph at the break). 0: no status.
    var notch: CGFloat = 0
    @Binding var width: CGFloat

    @Environment(\.resolvedReduceMotion) private var reduceMotion
    /// False while the window is occluded or minimised: the clock lets go and nothing draws.
    @Environment(\.glassAnimationsVisible) private var windowVisible
    @State private var sweep: CGFloat = 0
    @State private var clockID = UUID()

    /// Ticks arrive through `AppRowClock` observation, not through this comparison, so a meter whose
    /// inputs are unchanged is skipped when its row rebuilds for another reason.
    static func == (a: AppRowMeter, b: AppRowMeter) -> Bool {
        a.line == b.line && a.tint == b.tint && a.accent == b.accent && a.oldAccent == b.oldAccent && a.history === b.history
            && a.frame.meterKey == b.frame.meterKey && a.isVisible == b.isVisible && a.errorTrigger == b.errorTrigger
            && a.notch == b.notch && a.width == b.width
    }

    private struct ClockNeed: Equatable {
        var ticking: Bool
        var interval: Double
    }

    var body: some View {
        KeyframeAnimator(initialValue: 0.0, trigger: errorTrigger) { recoil in
            let now = ticking ? AppRowClock.shared.now : Date()
            Canvas(rendersAsynchronously: false) { gc, size in
                draw(in: &gc, size: size, now: now, recoil: reduceMotion ? 0 : recoil)
            }
        } keyframes: { _ in
            LinearKeyframe(0, duration: 0.0001)
            LinearKeyframe(Double(AppRowMeterFX.errorRecoil), duration: AppRowTiming.errorRecoilIn)
            SpringKeyframe(0, duration: AppRowTiming.errorRecoilSettle, spring: AppRowMeterFX.errorRecoilSpring)
        }
        .overlay { glyph }
        .frame(minWidth: AppRowMeterMetrics.minWidth, maxWidth: .infinity)
        .frame(height: AppRowMeterMetrics.height)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: line) { _, new in
            if new == .sweep { startSweep() }
            if new != .meter { history.suspend() }
        }
        .onAppear { if line == .sweep { startSweep() } }
        .onChange(of: isVisible) { _, visible in if !visible { history.suspend() } }
        .onChange(of: ClockNeed(ticking: ticking, interval: interval), initial: true) { _, need in
            if need.ticking { AppRowClock.shared.subscribe(clockID, interval: need.interval) }
            else { AppRowClock.shared.unsubscribe(clockID) }
        }
        .onDisappear { AppRowClock.shared.unsubscribe(clockID) }
        .accessibilityHidden(true)
    }

    // MARK: Schedule

    /// Starting: accent dots light once toward the chip. One sweep, not a loop.
    private func startSweep() {
        sweep = reduceMotion ? 1 : 0
        guard !reduceMotion else { return }
        withAnimation(.linear(duration: AppRowTiming.startingSweep)) { sweep = 1 }
    }

    /// Ticks only while something real is moving: live audio, the attention call, the one start sweep,
    /// or an event frame (driven by the parent's keyframes, which re-render us anyway).
    private var ticking: Bool {
        guard isVisible, windowVisible else { return false }
        switch line {
        case .meter: return true
        case .calling: return !reduceMotion
        default: return false
        }
    }

    private var interval: Double {
        line == .meter ? (reduceMotion ? 0.25 : AppRowMeterMetrics.stepInterval(width: width)) : AppRowMeterMetrics.callInterval
    }

    // MARK: Drawing

    private func draw(in gc: inout GraphicsContext, size: CGSize, now: Date, recoil: Double) {
        let w = size.width, mid = size.height / 2
        let x0: CGFloat = 2, x1 = w - 2, cx = w / 2
        let gap = max(AppRowMeterMetrics.glyphGap, notch)
        let gradient = GraphicsContext.Shading.linearGradient(
            Gradient(colors: [tint, accent]), startPoint: CGPoint(x: x0, y: mid), endPoint: CGPoint(x: x1, y: mid))
        let neutral = GraphicsContext.Shading.color(.primary.opacity(0.22))

        func stroke(_ a: CGFloat, _ b: CGFloat, _ shading: GraphicsContext.Shading, width: CGFloat = AppRowMeterMetrics.baseline,
                    dash: [CGFloat] = [], opacity: Double = 1) {
            guard b > a else { return }
            var p = Path()
            p.move(to: CGPoint(x: a, y: mid))
            p.addLine(to: CGPoint(x: b, y: mid))
            var layer = gc
            layer.opacity = opacity
            layer.stroke(p, with: shading, style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dash))
        }
        let dots: [CGFloat] = [0, AppRowMeterMetrics.dotPitch]

        switch line {
        case .neutral(let playing):
            if playing {
                stroke(x0, cx - gap, neutral, width: 1)
                stroke(cx + gap, x1, neutral, width: 1)
            } else {
                stroke(x0, x1, neutral, width: 1)
            }

        case .sweep:
            stroke(x0, x1, neutral, dash: dots)   // the lit dots are an animated overlay (see `glyph`)

        case .rest:
            stroke(x0, x1, gradient, width: 2, opacity: AppRowMeterMetrics.restOpacity)

        case .meter:
            let capacity = Int((x1 - x0) / AppRowMeterMetrics.pitch)
            if frame.historyShift == 0 && frame.pulse < 0 {
                history.advance(to: now, target: Double(level() ?? 0), capacity: capacity, steps: reduceMotion)
            }
            // Until the new device lands, the old history keeps the old destination's colour.
            let shading = frame.showsOldFace || frame.historyShift > 0
                ? GraphicsContext.Shading.linearGradient(Gradient(colors: [tint, oldAccent]),
                                                        startPoint: CGPoint(x: x0, y: mid), endPoint: CGPoint(x: x1, y: mid))
                : gradient
            // A continuous solid baseline: live is never dotted (dotted means waiting).
            stroke(x0, x1, shading, width: 2, opacity: 0.8 * frame.historyOpacity + 0.3 * (1 - frame.historyOpacity))
            let shift = frame.historyShift * (x1 - x0)
            ticks(in: &gc, x0: x0, x1: x1, mid: mid, shift: shift, phase: history.phase,
                  shading: shading, opacity: AppRowMeterMetrics.liveOpacity * frame.historyOpacity)

        case .frozen:
            var frost = gc
            frost.addFilter(.blur(radius: 0.6))
            let cool = GraphicsContext.Shading.color(.secondary.opacity(0.5))
            if history.samples.isEmpty {
                stroke(x0, cx - gap, cool, width: 2, opacity: 0.6)
                stroke(cx + gap, x1, cool, width: 2, opacity: 0.35)
            } else {
                frost.clip(to: Path(CGRect(x: 0, y: 0, width: cx - gap, height: size.height)))
                ticks(in: &frost, x0: x0, x1: x1, mid: mid, shift: 0, phase: history.phase, shading: cool, opacity: 0.6)
                var after = gc
                after.addFilter(.blur(radius: 0.6))
                after.clip(to: Path(CGRect(x: cx + gap, y: 0, width: w, height: size.height)))
                ticks(in: &after, x0: x0, x1: x1, mid: mid, shift: 0, phase: history.phase, shading: cool, opacity: 0.3)
            }

        case .calling:
            if notch > 0 {
                stroke(x0, cx - gap, neutral, dash: dots)
                stroke(cx + gap, x1, neutral, dash: dots)
            } else {
                stroke(x0, x1, neutral, dash: dots)
            }
            guard !reduceMotion else { break }
            // Dots brighten one at a time, source → device, like a call not yet answered.
            let t = now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: AppRowTiming.callCycle) / AppRowTiming.callCycle
            let band: CGFloat = 10
            let head = x0 - band + (x1 - x0 + 2 * band) * t
            var x = x0
            while x <= x1 {
                if notch > 0 && abs(x - cx) < gap { x += AppRowMeterMetrics.dotPitch; continue }
                let k = exp(-pow(Double((x - head) / band), 2))
                if k > 0.02 {
                    let r = AppRowMeterMetrics.dot / 2 + 0.4 * k
                    gc.fill(Path(ellipseIn: CGRect(x: x - r, y: mid - r, width: 2 * r, height: 2 * r)),
                            with: .color(.primary.opacity(0.9 * k)))
                }
                x += AppRowMeterMetrics.dotPitch
            }

        case .dormant:
            stroke(x0, x1, neutral, dash: dots, opacity: 0.6)

        case .locked:
            var frost = gc
            frost.addFilter(.blur(radius: 0.5))
            let cool = GraphicsContext.Shading.color(.secondary.opacity(0.45))
            var a = Path(); a.move(to: CGPoint(x: x0, y: mid)); a.addLine(to: CGPoint(x: cx - gap - 1, y: mid))
            var b = Path(); b.move(to: CGPoint(x: cx + gap + 1, y: mid)); b.addLine(to: CGPoint(x: x1, y: mid))
            frost.stroke(a, with: cool, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            frost.opacity = 0.5
            frost.stroke(b, with: cool, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))

        case .broken:
            let r = CGFloat(recoil)
            let half = max(7, notch)
            stroke(x0 - r, cx - half - r, neutral)
            stroke(cx + half + r, x1 + r, neutral, opacity: 0.45)
        }

        // The travelling pulse (jump, start), over any line.
        if frame.pulse >= 0 {
            let x = x0 + (x1 - x0) * frame.pulse
            let r = AppRowMeterFX.pulseRadius
            gc.fill(Path(ellipseIn: CGRect(x: x - r, y: mid - r, width: 2 * r, height: 2 * r)), with: .color(.white))
            let c = r - 1.4
            gc.fill(Path(ellipseIn: CGRect(x: x - c, y: mid - c, width: 2 * c, height: 2 * c)), with: .color(tint))
        }
    }

    private func ticks(in gc: inout GraphicsContext, x0: CGFloat, x1: CGFloat, mid: CGFloat, shift: CGFloat,
                       phase: Double, shading: GraphicsContext.Shading, opacity: Double) {
        guard opacity > 0 else { return }
        var bars = Path()
        let m = AppRowMeterMetrics.self
        for (i, v) in history.samples.enumerated() {
            let x = x0 + (CGFloat(i) + CGFloat(phase)) * m.pitch + shift
            guard x <= x1 else { break }
            let h = m.tickMin + (m.tickMax - m.tickMin) * CGFloat(min(1, v * m.levelGain))
            bars.addRoundedRect(in: CGRect(x: x - m.tickWidth / 2, y: mid - h / 2, width: m.tickWidth, height: h),
                                cornerSize: CGSize(width: m.tickWidth / 2, height: m.tickWidth / 2))
        }
        var layer = gc
        layer.opacity = opacity
        layer.fill(bars, with: shading)
    }

    // MARK: Glyphs at the break (SwiftUI, so they can transition)

    @ViewBuilder private var glyph: some View {
        ZStack {
            switch notch > 0 ? .rest : line {   // an inline status carries its own glyph
            case .sweep:
                DottedLine()
                    .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0, AppRowMeterMetrics.dotPitch]))
                    .padding(.horizontal, 2)
                    .mask(alignment: .leading) {
                        Rectangle().scaleEffect(x: sweep, anchor: .leading)
                    }
            case .neutral(playing: true):
                RowIcon(.statusLive, size: 12)
                    .foregroundStyle(.tertiary)
                    .transition(.opacity)
            case .frozen:
                HStack(spacing: 2) {
                    Capsule().frame(width: 2, height: 10)
                    Capsule().frame(width: 2, height: 10)
                }
                .foregroundStyle(.secondary)
                .transition(reduceMotion ? .opacity : .offset(y: -3).combined(with: .opacity))
            case .locked(let asking):
                AppRowLock(asking: asking)
                    .transition(.opacity)
            case .broken:
                Path { p in
                    p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 6, y: 6))
                    p.move(to: CGPoint(x: 6, y: 0)); p.addLine(to: CGPoint(x: 0, y: 6))
                }
                .stroke(RouteStatusTone.error.color, style: StrokeStyle(lineWidth: 1.75, lineCap: .round))
                .frame(width: 6, height: 6)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
            default:
                EmptyView()
            }
        }
        .motion(.snap, value: line)
    }
}

private struct DottedLine: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return p
    }
}

/// The lock that sits on the bar (Glass lock). While macOS asks, the lock runs its one loop
/// (`IconEvent.awaitingAnswer`); denied, it stays frosted and still.
struct AppRowLock: View {
    let asking: Bool
    @Environment(\.resolvedReduceMotion) private var reduceMotion
    @State private var motion = GlassMotion(icon: .lock)

    var body: some View {
        RowIcon(.lock, size: 16, motion: motion)
            .onAppear { send() }
            .onChange(of: asking) { send() }
            .onChange(of: reduceMotion) { send() }
    }

    private func send() {
        motion.send(asking ? .awaitingAnswer : .denied, reduceMotion: reduceMotion)
    }
}
