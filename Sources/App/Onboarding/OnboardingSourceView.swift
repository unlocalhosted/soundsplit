import SwiftUI

/// The source: the app making sound, as its real icon (VISUAL_LANGUAGE §3).
///
/// States: entering (rises 24 pt with `bounce`) · playing (a slow breathing ring labelled
/// "playing": honest before permission, visibly not a meter) · quiet (no ring) · dimmed (55 %
/// while macOS asks) · recoiling (3 pt as the signal leaves) · swappable (▾ menu of the other
/// playing apps; decision A picked the loudest). Reduce Motion: no rise, the ring is static.
struct StageSourceView: View {
    let app: StageApp
    let isPlaying: Bool
    /// Entrance progress: rise, then ring.
    var risen: Bool = true
    var ringShown: Bool = true
    var recoil: CGFloat = 0
    var dim: Double = 1
    var swapChoices: [StageApp] = []
    var onSwap: (String) -> Void = { _ in }

    @Environment(\.resolvedReduceMotion) private var reduceMotion

    private enum Ring {
        static let inset: CGFloat = -12
        static let width: CGFloat = 1.5
        static let breath: Double = 2.4       // one breath, seconds
        static let scale: CGFloat = 1.07
        static let opacity = (low: 0.35, high: 0.65, still: 0.6)
    }
    private static let riseFrom: CGFloat = 24
    private static let riseOpacity = Animation.easeOut(duration: 0.18)

    var body: some View {
        let size = StageLayout.sourceIcon
        VStack(spacing: 6) {
            ZStack {
                if isPlaying && ringShown { ring }
                Image(nsImage: app.icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size, height: size)
                    .accessibilityHidden(true)
            }
            .frame(width: size, height: size)
            label
        }
        .frame(width: size + 120)
        .offset(x: recoil, y: risen || reduceMotion ? 0 : Self.riseFrom)
        .opacity(risen ? dim : 0)
        .animation(reduceMotion ? Motion.fade.animation : Motion.bounce.animation, value: risen)
        .animation(reduceMotion ? Motion.fade.animation : Self.riseOpacity, value: risen ? dim : 0)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(app.name)\(isPlaying ? ", playing" : "")")
    }

    private var label: some View {
        VStack(spacing: 1) {
            HStack(spacing: 2) {
                Text(app.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                if !swapChoices.isEmpty {
                    Menu {
                        ForEach(swapChoices, id: \.id) { choice in
                            Button {
                                onSwap(choice.id)
                            } label: {
                                Label { Text(choice.name) } icon: { Image(nsImage: choice.icon) }
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .imageScale(.small)
                            .foregroundStyle(.secondary)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .minimumHitTarget()
                    .accessibilityLabel("Pick another app")
                }
            }
            Text(isPlaying ? "playing" : " ")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var ring: some View {
        let circle = Circle().strokeBorder(app.accent.opacity(0.55), lineWidth: Ring.width)
            .padding(Ring.inset)
            .accessibilityHidden(true)
        if reduceMotion {
            circle.opacity(Ring.opacity.still)
        } else {
            // The pre-permission "playing" ring: slow, symmetric, the same every breath, so it can't
            // be mistaken for a level. Run by Core Animation (no per-frame SwiftUI work).
            BreathingRing(color: app.accent.opacity(0.55),
                          diameter: StageLayout.sourceIcon - 2 * Ring.inset, lineWidth: Ring.width,
                          breath: Ring.breath, scale: Ring.scale,
                          opacity: (Float(Ring.opacity.low), Float(Ring.opacity.high)))
                .frame(width: StageLayout.sourceIcon - 2 * Ring.inset, height: StageLayout.sourceIcon - 2 * Ring.inset)
                .accessibilityHidden(true)
            .transition(.opacity)
        }
    }
}

/// "Nothing playing": three apps that recently made sound, fanned and frosted at rest.
///
/// States: entering (fan in −12° / 0° / +12°, stagger 40 ms, `settle`) · rest (desaturated,
/// 80 %). When one starts playing, the coordinator's decision A confirms it and the stage moves
/// on to the pick. Reduce Motion: no rotation or rise; a fade.
struct StageAppFan: View {
    let apps: [StageApp]
    var shown: Bool

    @Environment(\.resolvedReduceMotion) private var reduceMotion

    private enum Fan {
        static let angles: [Double] = [-12, 0, 12]
        static let spread: CGFloat = 50       // ~10 % overlap, so three icons read as three
        static let size: CGFloat = 56
        static let riseFrom: CGFloat = 12
        static let opacity = 0.8
        static let saturation = 0.35
    }

    var body: some View {
        let shownApps = Array(apps.prefix(3))
        ZStack {
            if shownApps.isEmpty {
                // No recent apps known: one quiet, generic placeholder tile (no fake app).
                Radius.shape(Radius.card)
                    .strokeBorder(StagePalette.dot, style: StrokeStyle(lineWidth: 1.5, dash: [0, 6]))
                    .frame(width: Fan.size, height: Fan.size)
                    .opacity(shown ? 1 : 0)
            }
            ForEach(Array(shownApps.enumerated()), id: \.element.id) { i, app in
                let slot = shownApps.count == 1 ? 1 : shownApps.count == 2 ? (i == 0 ? 0 : 2) : i
                Image(nsImage: app.icon)
                    .resizable()
                    .frame(width: Fan.size, height: Fan.size)
                    .saturation(Fan.saturation)
                    .rotationEffect(.degrees(shown && !reduceMotion ? Fan.angles[slot] : 0), anchor: .bottom)
                    .offset(x: CGFloat(slot - 1) * Fan.spread, y: shown || reduceMotion ? 0 : Fan.riseFrom)
                    .opacity(shown ? Fan.opacity : 0)
                    .zIndex(slot == 1 ? 1 : 0)
                    .animation((reduceMotion ? Motion.fade.animation : Motion.settle.animation)
                        .delay(Motion.staggerDelay(index: i, reduceMotion: reduceMotion)), value: shown)
            }
        }
        .frame(width: Fan.size + 2 * Fan.spread + 20, height: Fan.size + 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(apps.isEmpty ? "No recent apps" : "Recent apps: " + apps.prefix(3).map(\.name).joined(separator: ", "))
    }
}
