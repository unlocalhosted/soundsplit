import SwiftUI

/// The bottom edge: Skip on the leading side (every scene, no confirmation), the scene's one
/// next action on the trailing side. While macOS asks, the waiting copy sits here, because the
/// system alert lands over the top of the window.
struct OnboardingActionBar: View {
    let coordinator: OnboardingCoordinator
    /// The scene's next step ("But what if…", "Continue"), or nil while it isn't offered yet.
    var continueTitle: String?
    var askReady: Bool
    var waitHint: Bool
    /// An app is in hand: no button takes Return or Esc from the carry.
    var held: Bool

    var body: some View {
        HStack(spacing: Spacing.xs) {
            if ![.livesHere, .complete].contains(coordinator.step) { skip }
            if coordinator.step == .awaitingPermission, !coordinator.isUnlocking { asking }
            Spacer(minLength: Spacing.xs)
            trailing
                .transition(.opacity.animation(Motion.fade.animation))
        }
        .controlSize(.large)
        .padding(.horizontal, Spacing.l - 4)
        .padding(.bottom, 18)
        .animation(Motion.fade.animation, value: continueTitle)
    }

    private var asking: some View {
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
    }

    @ViewBuilder
    private var trailing: some View {
        switch coordinator.step {
        case .barrier, .choice:
            if let continueTitle { primary(continueTitle) { coordinator.toSplit() } }
        case .split:
            if let continueTitle { primary(continueTitle) { coordinator.finishSplit() } }
        case .askPermission where askReady:
            primary("Continue") { coordinator.requestPermission() }
        case .permissionDenied:
            if coordinator.permission == .granted {
                if coordinator.needsRelaunch {
                    primary("Relaunch SoundSplit") { coordinator.relaunch() }
                }
            } else {
                primary("Open System Settings") { coordinator.openPrivacySettings() }
            }
        default:
            EmptyView()
        }
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.glassProminent).tint(.accentColor)
            .keyboardShortcut(held ? nil : .defaultAction)
    }

    private var skip: some View {
        Button("Skip") { coordinator.skip() }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .keyboardShortcut(held ? nil : .cancelAction)
    }
}
