import SwiftUI

/// The bottom edge: Skip on the leading side (every scene, no confirmation), the scene's one
/// next action on the trailing side. While macOS asks, the waiting copy lives here, because the
/// system alert lands over the top of the window (prototype proposal C).
struct OnboardingActionBar: View {
    let coordinator: OnboardingCoordinator
    let model: OnboardingStageModel
    var showsJumpActions: Bool
    var waitHint: Bool
    var deniedGranted: Bool

    @Environment(\.resolvedReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Spacing.xs) {
            leading
            Spacer(minLength: Spacing.xs)
            trailing
        }
        .controlSize(.large)
        .padding(.horizontal, Spacing.l)
        .padding(.bottom, 18)
    }

    @ViewBuilder
    private var leading: some View {
        switch coordinator.step {
        case .awaitingPermission:
            VStack(alignment: .leading, spacing: 2) {
                Text("macOS is asking.")
                    .font(.title3.weight(.semibold))
                Text("Don’t see it? It may be behind this window.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .opacity(waitHint ? 1 : 0)
                    .motion(.fade, value: waitHint)
            }
            .accessibilityElement(children: .combine)
            .padding(.leading, Spacing.xxs)
        case .jump where showsJumpActions:
            EmptyView()
        default:
            skip
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch coordinator.step {
        case .somethingPlaying where model.nothingPlaying:
            Menu("Pick an app instead") {
                ForEach(coordinator.recentApps) { app in
                    Button {
                        coordinator.confirmApp(app.id)
                    } label: {
                        Label { Text(app.name) } icon: { Image(nsImage: StageApp(app).icon) }
                    }
                }
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .fixedSize()
            .disabled(coordinator.recentApps.isEmpty)
        case .askPermission:
            Button("Back") { coordinator.back() }
                .buttonStyle(.borderless)
            Button("Continue") { coordinator.requestPermission() }
                .buttonStyle(.glassProminent).tint(.accentColor)
                .keyboardShortcut(.defaultAction)
        case .awaitingPermission:
            skip
        case .permissionDenied:
            if deniedGranted {
                if coordinator.needsRelaunch {
                    Button("Relaunch SoundSplit") { coordinator.relaunch() }
                        .buttonStyle(.glassProminent).tint(.accentColor)
                        .keyboardShortcut(.defaultAction)
                }
            } else {
                Button("Open System Settings") { coordinator.openPrivacySettings() }
                    .buttonStyle(.glassProminent).tint(.accentColor)
                    .keyboardShortcut(.defaultAction)
            }
        case .jump where showsJumpActions:
            HStack(spacing: Spacing.xs) {
                Button("Another app") { coordinator.routeAnother() }
                    .buttonStyle(.glass)
                Button("Done") { coordinator.finishJump() }
                    .buttonStyle(.glassProminent).tint(.accentColor)
                    .keyboardShortcut(.defaultAction)
            }
            .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 4)))
        default:
            EmptyView()
        }
    }

    private var skip: some View {
        Button("Skip") { coordinator.skip() }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .keyboardShortcut(.cancelAction)
    }
}

/// The window's one large field of colour, made only from the current source and destination
/// accents (VISUAL_LANGUAGE §9). Source glows from the leading side once an app is on stage; the
/// destination blooms on the trailing side when the sound lands. Reduce Motion: static mesh.
struct OnboardingMesh: View {
    var source: Color?
    var destination: Color?
    var sourceOn: Bool
    /// 0…1 destination bloom (the jump's arrival).
    var bloom: Double

    @Environment(\.colorScheme) private var scheme
    @State private var sourceLevel = 0.0

    private enum Mix {
        static let source = 0.20
        static let destination = 0.24
    }

    var body: some View {
        let s = (source ?? .clear).opacity(Mix.source * sourceLevel)
        let d = (destination ?? .clear).opacity(Mix.destination * bloom)
        let clear = Color.clear
        MeshGradient(width: 3, height: 3, points: [
            [0, 0], [0.5, 0], [1, 0],
            [0, 0.55], [0.5, 0.5], [1, 0.62],
            [0, 1], [0.5, 1], [1, 1],
        ], colors: [
            clear, clear, clear,
            s, clear, d,
            s.opacity(0.5), clear, d.opacity(0.6),
        ])
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { sourceLevel = sourceOn ? 1 : 0 }
        .onChange(of: sourceOn) { _, on in withAnimation(Motion.drift.animation) { sourceLevel = on ? 1 : 0 } }
    }
}
