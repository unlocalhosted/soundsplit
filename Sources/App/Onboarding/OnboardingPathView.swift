import SwiftUI

/// A path on the stage, drawn as a glass tube (VISUAL_LANGUAGE §3, prototype `PathGlass`).
///
/// The path's look *is* its state, with no labels needed:
/// - **dotted**: a possibility (a device you could pick).
/// - **clear**: a choice, nothing flowing yet (staged; the lock may break it).
/// - **tinted**: sound flowing, source accent → destination accent, filled from the source.
///
/// States: rest · preview (hover/focus: the dots flow toward the device) · calling (waiting for a
/// device to connect) · staged · blocked (gap for the lock, dimmed to 40 % when denied) · live
/// (a faint highlight dash travels while the app really plays). Reduce Motion: nothing flows;
/// every state still differs by line style and colour.
struct StagePathView: View {
    enum Style: Equatable {
        case dotted
        /// Dotted, flowing: hovered or focused device, or a slot waiting for a device.
        case flowing
        case tube
    }

    let path: StagePath
    var style: Style = .dotted
    /// Source and destination accents for the tint.
    var colors: (Color, Color) = (.clear, .clear)
    /// 0…1 of the path tinted, from the source end (the fill travelling behind the signal).
    var tintFill: Double = 0
    var tintOpacity: Double = 0
    /// 0…1 of `StageLayout.lockGap`: the break the lock makes in the middle.
    var gap: Double = 0
    /// 1 = full, 0.4 = denied.
    var dim: Double = 1
    /// For a tube: crossfade back toward dots (the Mac path draining after the jump).
    var dottedMix: Double = 0
    /// A highlight dash travels source → destination (only while sound really flows).
    var live = false
    var opacity: Double = 1

    @Environment(\.resolvedReduceMotion) private var reduceMotion

    private enum Metrics {
        static let dotWidth: CGFloat = 4
        static let dotPreviewWidth: CGFloat = 4.5
        static let dotSpacing: CGFloat = 10
        static let dotOpacity = 0.85
        static let edgeWidth: CGFloat = 6.5
        static let glassWidth: CGFloat = 5
        static let tintWidth: CGFloat = 4
        static let specWidth: CGFloat = 1
        static let specOffset: CGFloat = -1.3
        static let liveDash: [CGFloat] = [3, 45]
        static let liveWidth: CGFloat = 1.6
        static let flowCycle: Double = 0.9    // one dot spacing per cycle
        static let liveCycle: Double = 1.6    // one live dash period per cycle
        static let previewInk = Color.primary.opacity(0.6)   // the previewed path reads clearly over rest dots
    }

    var body: some View {
        ZStack {
            switch style {
            case .dotted, .flowing:
                dots(flowing: style == .flowing && !reduceMotion, width: style == .flowing ? Metrics.dotPreviewWidth : Metrics.dotWidth)
                    .opacity(style == .flowing ? 1 : Metrics.dotOpacity)
            case .tube:
                if dottedMix > 0.01 {
                    dots(flowing: false, width: Metrics.dotWidth).opacity(dottedMix * Metrics.dotOpacity)
                }
                tube.opacity(1 - dottedMix)
            }
        }
        .opacity(opacity * dim)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Dots

    private func dots(flowing: Bool, width: CGFloat) -> some View {
        Group {
            if flowing {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let phase = -CGFloat((t / Metrics.flowCycle).truncatingRemainder(dividingBy: 1)) * Metrics.dotSpacing
                    dotShape(width: width, phase: phase, color: Metrics.previewInk)
                }
            } else {
                dotShape(width: width, phase: 0, color: style == .flowing ? Metrics.previewInk : StagePalette.dot)
            }
        }
    }

    private func dotShape(width: CGFloat, phase: CGFloat, color: Color = StagePalette.dot) -> some View {
        path.path.stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round,
                                                               dash: [0, Metrics.dotSpacing], dashPhase: phase))
    }

    // MARK: Tube

    private var tube: some View {
        let g = min(0.5, gap * StageLayout.lockGap / max(path.length, 1))
        let gradient = LinearGradient(colors: [colors.0, colors.1],
                                      startPoint: UnitPoint(x: path.start.x / StageLayout.size.width, y: 0),
                                      endPoint: UnitPoint(x: path.end.x / StageLayout.size.width, y: 0))
        return ZStack {
            segments(gap: g) { $0.stroke(StagePalette.tubeEdge, style: round(Metrics.edgeWidth)) }
            segments(gap: g) { $0.stroke(StagePalette.tubeGlass, style: round(Metrics.glassWidth)) }
            if tintOpacity > 0.001 {
                path.path.trimmedPath(from: 0, to: min(1, max(0, tintFill)))
                    .stroke(gradient, style: round(Metrics.tintWidth))
                    .opacity(0.9 * tintOpacity)
                    .mask(segments(gap: g) { $0.stroke(.white, style: round(Metrics.edgeWidth)) })
            }
            if live && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let period = Metrics.liveDash.reduce(0, +)
                    let phase = -CGFloat((t / Metrics.liveCycle).truncatingRemainder(dividingBy: 1)) * period
                    path.path.stroke(Color.white.opacity(0.75),
                                     style: StrokeStyle(lineWidth: Metrics.liveWidth, lineCap: .round, dash: Metrics.liveDash, dashPhase: phase))
                }
            }
            segments(gap: g) { $0.stroke(StagePalette.tubeSpec, style: round(Metrics.specWidth)) }
                .offset(y: Metrics.specOffset)
                .opacity(0.8)
        }
    }

    /// The path, or its two halves either side of the lock's gap.
    @ViewBuilder
    private func segments<V: View>(gap: CGFloat, _ draw: (Path) -> V) -> some View {
        if gap > 0.002 {
            draw(path.path.trimmedPath(from: 0, to: 0.5 - gap))
            draw(path.path.trimmedPath(from: 0.5 + gap, to: 1))
        } else {
            draw(path.path)
        }
    }

    private func round(_ width: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round) }
}

/// The travelling signal: a glass bead. Circles are only for points in time (VISUAL_LANGUAGE §5).
struct SignalBead: View {
    let point: CGPoint
    let accent: Color
    var radius: CGFloat = 6.5

    var body: some View {
        ZStack {
            Circle().fill(.white.opacity(0.95))
            Circle().strokeBorder(accent, lineWidth: 2)
            Circle().fill(.white).frame(width: 4, height: 4).offset(x: -1.6, y: -1.8)
        }
        .frame(width: radius * 2, height: radius * 2)
        .position(point)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
