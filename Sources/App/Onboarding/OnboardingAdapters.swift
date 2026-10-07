import AppKit
import OSLog

/// Read-only TCC preflight; never prompts.
struct SystemPermissionProbe: AudioPermissionProbe {
    func currentPermission() async -> OnboardingPermission {
        await Task.detached(priority: .userInitiated) { AudioCapturePermission.probe() }.value
    }
}

/// The real request: a discarded global capture that makes macOS ask (`AudioCapturePermission.request`).
/// Runs off the main actor, since starting it can block for as long as the alert is up.
struct SystemPermissionRequester: OnboardingPermissionRequester {
    func requestAccess() async -> AudioCapturePermission.RequestResult {
        await Task.detached(priority: .userInitiated) { await AudioCapturePermission.request() }.value
    }
}

/// Onboarding's view of the real Mac, through RouteStore's public API only.
@MainActor final class RouteStoreOnboardingAdapter: OnboardingAudioCatalog {
    private let store: RouteStore
    private let activity: PlaybackActivityMonitor

    init(store: RouteStore, activity: PlaybackActivityMonitor) {
        self.store = store
        self.activity = activity
        activity.start()
    }

    func playingApps() -> [AppChoice] {
        activity.playingApps.map { AppChoice(id: $0.bundleID, name: $0.name, url: $0.bundleURL) }
    }

    /// RouteStore refreshes its catalog on Core Audio device notifications.
    func outputs() -> [AudioDevice] { store.devices }

    func currentOutputName() -> String { store.defaultOutputName }

    func installedApp(_ bundleID: String) -> AppChoice? { AppChoice.installed(bundleID) }
}

extension AppChoice {
    /// The installed app with `bundleID`, named the way Finder shows it.
    @MainActor static func installed(_ bundleID: String) -> AppChoice? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        return AppChoice(id: bundleID, name: name, url: url)
    }
}

struct SystemOnboardingActions: OnboardingSystemActions {
    func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(url)
    }

    func relaunch() {
        Task { @MainActor in
            do {
                try await AppRelauncher.relaunch()
            } catch {
                // The new copy couldn't be opened; this one keeps running. Say so instead of a
                // button that silently does nothing.
                Logger(subsystem: "com.unlocalhosted.soundsplit", category: "Launch")
                    .error("Relaunch failed: \(error.localizedDescription, privacy: .public)")
                let alert = NSAlert()
                alert.messageText = "SoundSplit couldn’t relaunch itself"
                alert.informativeText = "Quit SoundSplit from its menu, then open it again. Your routes are saved."
                alert.runModal()
            }
        }
    }
}
