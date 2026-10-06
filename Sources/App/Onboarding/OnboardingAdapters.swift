import AppKit

// TEMPORARY adapters so the onboarding skeleton runs today. Each one is replaced
// when its owning layer lands (docs/UX_REVIEW.md §6):
// - UndeterminedPermissionProbe → permission probe layer (empty-process tap).
// - RouteStoreOnboardingAdapter.playingApps → playing-now detection layer.
// - RouteStoreOnboardingAdapter.startRoute → typed route state layer.
// - SystemOnboardingActions.relaunch → self-relaunch layer.

/// Always reports `.undetermined`, so the permission scene is always shown.
struct UndeterminedPermissionProbe: AudioPermissionProbe {
    func currentPermission() async -> AudioCapturePermission { .undetermined }
}

/// Bridges onboarding to the existing RouteStore through its public API only.
@MainActor final class RouteStoreOnboardingAdapter: OnboardingAudioCatalog, OnboardingRouteStarter {
    private let store: RouteStore

    init(store: RouteStore) {
        self.store = store
    }

    /// RouteStore can't tell which apps are playing yet; offer every running app.
    func playingApps() -> [AppChoice] { store.apps }

    func outputs() -> [AudioDevice] { store.devices }

    func currentOutputName() -> String { store.defaultOutputName }

    func startRoute(appBundleID: String, outputUID: String) async -> RouteStartResult {
        store.refreshCatalog()
        let outputName = outputUID == AudioRoute.systemDefaultOutputUID
            ? "System default" : store.devices.first(where: { $0.uid == outputUID })?.name
        guard let outputName else { return .failed("That output disconnected. Connect it and try again.") }
        if !store.routes.contains(where: { $0.appBundleID == appBundleID }) {
            guard let app = store.apps.first(where: { $0.id == appBundleID }) else {
                return .failed("That app closed. Open it and try again.")
            }
            store.add(app: app, outputUID: outputUID)
        }
        guard var route = store.routes.first(where: { $0.appBundleID == appBundleID }) else {
            return .failed(store.notice ?? "Could not create the route.")
        }
        route.outputUID = outputUID
        route.outputName = outputName
        route.enabled = true
        store.update(route)
        let id = route.id
        // RouteStore exposes no start callback; watch its published state instead.
        while !Task.isCancelled {
            if store.activeIDs.contains(id) { return .started }
            if let message = store.messages[id], !message.hasPrefix("Waiting for"),
               !message.hasPrefix("Audio setup is waiting") {
                return .failed(message)
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return .failed("Cancelled.")
    }
}

struct SystemOnboardingActions: OnboardingSystemActions {
    func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(url)
    }

    func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            guard error == nil else { return }
            Task { @MainActor in NSApplication.shared.terminate(nil) }
        }
    }
}
