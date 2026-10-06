import AppKit

// TEMPORARY adapters so the onboarding skeleton runs today. Each one is replaced
// when its owning layer lands (docs/UX_REVIEW.md §6):
// - RouteStoreOnboardingAdapter.startRoute → typed route state layer.

/// Read-only TCC preflight; never prompts.
struct SystemPermissionProbe: AudioPermissionProbe {
    func currentPermission() async -> OnboardingPermission { AudioCapturePermission.probe() }
}

/// Bridges onboarding to the existing RouteStore through its public API only.
@MainActor final class RouteStoreOnboardingAdapter: OnboardingAudioCatalog, OnboardingRouteStarter {
    private let store: RouteStore
    private let activity: PlaybackActivityMonitor

    init(store: RouteStore, activity: PlaybackActivityMonitor) {
        self.store = store
        self.activity = activity
        activity.start()
    }

    /// Apps making sound right now, most recently started first.
    func playingApps() -> [AppChoice] {
        // Known media first (most recent first within each group); unknown apps after.
        let apps = activity.playingApps.map { AppChoice(id: $0.bundleID, name: $0.name, url: $0.bundleURL) }
        return apps.filter { OnboardingCoordinator.isMedia($0.id) } + apps.filter { !OnboardingCoordinator.isMedia($0.id) }
    }

    func outputs() -> [AudioDevice] { store.devices }

    func currentOutputName() -> String { store.defaultOutputName }

    func level(for bundleID: String) -> Float? { store.outputPeak(appBundleID: bundleID) }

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
            if let failure = store.failures[id] {
                return failure.reason == .permissionDenied ? .permissionDenied : .failed(failure.detail)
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
        Task { @MainActor in try? await AppRelauncher.relaunch() }
    }
}
