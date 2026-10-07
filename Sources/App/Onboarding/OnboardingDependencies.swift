import Foundation

// Injection seams for the onboarding flow. The real app conforms with OnboardingAdapters.swift;
// `--onboarding-preview` with a simulated Mac (OnboardingPreview.swift).

/// Read-only probe for System Audio Recording access. Must never show a system prompt.
@MainActor protocol AudioPermissionProbe {
    func currentPermission() async -> OnboardingPermission
}

/// The one permission request ("One permission." → Continue). May raise the macOS alert.
/// Must be idempotent: a relaunch resume calls it again.
@MainActor protocol OnboardingPermissionRequester {
    func requestAccess() async -> AudioCapturePermission.RequestResult
}

/// Live catalog the scenes read: where the sound can go, and what's playing now.
@MainActor protocol OnboardingAudioCatalog {
    /// Apps currently producing audio, most recent first.
    func playingApps() -> [AppChoice]
    /// Connected output devices.
    func outputs() -> [AudioDevice]
    /// Name of the Mac's current default output, e.g. "MacBook Pro Speakers".
    func currentOutputName() -> String
    /// The installed app with this bundle ID, if any (scene 4 falls back to installed apps).
    func installedApp(_ bundleID: String) -> AppChoice?
}

/// System side effects used by the permission recovery scene.
@MainActor protocol OnboardingSystemActions {
    func openPrivacySettings()
    func relaunch()
}
