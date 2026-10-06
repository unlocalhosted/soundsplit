import SwiftUI

// PLACEHOLDER scenes: deliberately plain. Each is replaced, one at a time, by its
// real scene (docs/UX_REVIEW.md §3) built on the design tokens. Swap the type in
// OnboardingSceneSwitch and delete the placeholder.

struct OnboardingSceneSwitch: View {
    let coordinator: OnboardingCoordinator

    var body: some View {
        VStack(spacing: 12) {
            switch coordinator.step {
            case .preflight: PreflightPlaceholder()
            case .somethingPlaying: SomethingPlayingPlaceholder(coordinator: coordinator)
            case .chooseDestination: ChooseDestinationPlaceholder(coordinator: coordinator)
            case .askPermission: AskPermissionPlaceholder(coordinator: coordinator)
            case .awaitingPermission: AwaitingPermissionPlaceholder()
            case .permissionDenied: PermissionDeniedPlaceholder(coordinator: coordinator)
            case .jump: JumpPlaceholder(coordinator: coordinator)
            case .livesHere: LivesHerePlaceholder(coordinator: coordinator)
            case .complete: EmptyView()
            }
            if let message = coordinator.errorMessage {
                Text(message).foregroundStyle(.secondary)
            }
        }
        .padding()
    }
}

private struct PreflightPlaceholder: View {
    var body: some View {
        ProgressView()
    }
}

private struct SomethingPlayingPlaceholder: View {
    let coordinator: OnboardingCoordinator

    var body: some View {
        let app = coordinator.playingApps.first
        Text(app.map { "\($0.name) is playing." } ?? "Play something.")
        Text("Right now it comes out of your \(coordinator.currentOutputName).")
        Button("Choose where it should go") { if let app { coordinator.confirmApp(app.id) } }
            .keyboardShortcut(.defaultAction)
            .disabled(app == nil)
        Menu("Pick an app instead") {
            ForEach(coordinator.playingApps) { app in
                Button(app.name) { coordinator.confirmApp(app.id) }
            }
        }
        .fixedSize()
    }
}

private struct ChooseDestinationPlaceholder: View {
    let coordinator: OnboardingCoordinator
    @State private var selection = AudioRoute.systemDefaultOutputUID

    var body: some View {
        Text("Where should it go?")
        Text("Everything else stays where it is.")
        Picker("Play through", selection: $selection) {
            Text("System default").tag(AudioRoute.systemDefaultOutputUID)
            ForEach(coordinator.outputs) { device in Text(device.name).tag(device.uid) }
        }
        .fixedSize()
        Button("Continue") { coordinator.confirmDestination(selection) }
            .keyboardShortcut(.defaultAction)
            .disabled(coordinator.isStartingRoute)
        Button("Back") { coordinator.back() }
            .disabled(coordinator.isStartingRoute)
    }
}

private struct AskPermissionPlaceholder: View {
    let coordinator: OnboardingCoordinator

    var body: some View {
        Text("One permission.")
        Text("macOS will ask to let SoundSplit record System Audio.")
        Button("Continue") { coordinator.requestPermission() }
            .keyboardShortcut(.defaultAction)
        Button("Back") { coordinator.back() }
    }
}

private struct AwaitingPermissionPlaceholder: View {
    var body: some View {
        Text("Waiting for your answer…")
    }
}

private struct PermissionDeniedPlaceholder: View {
    let coordinator: OnboardingCoordinator

    var body: some View {
        Text(coordinator.permission == .granted ? "Access granted." : "macOS said no — easy to fix.")
        Button("Open Privacy Settings") { coordinator.openPrivacySettings() }
            .keyboardShortcut(.defaultAction)
        Button("Relaunch SoundSplit") { coordinator.relaunch() }
            .disabled(coordinator.permission != .granted)
    }
}

private struct JumpPlaceholder: View {
    let coordinator: OnboardingCoordinator

    var body: some View {
        Text("Routed. Press play to hear it.")
        Button("Done") { coordinator.finishJump() }
            .keyboardShortcut(.defaultAction)
        Button("Route another app") { coordinator.routeAnother() }
    }
}

private struct LivesHerePlaceholder: View {
    let coordinator: OnboardingCoordinator

    var body: some View {
        Text("SoundSplit lives in the menu bar.")
        Button("Done") { coordinator.finish() }
            .keyboardShortcut(.defaultAction)
    }
}
