import Foundation

// Injection seams for the onboarding flow. Parallel layers replace the
// temporary adapters in OnboardingAdapters.swift by conforming to these.

/// Pre-flight and recovery probe for System Audio Recording access.
/// Must not show a system prompt (empty-process tap, created then destroyed).
@MainActor protocol AudioPermissionProbe {
    func currentPermission() async -> AudioCapturePermission
}

/// Live catalog the scenes read: what's playing, and where it can go.
@MainActor protocol OnboardingAudioCatalog {
    /// Apps currently producing audio, loudest first.
    func playingApps() -> [AppChoice]
    /// Connected output devices.
    func outputs() -> [AudioDevice]
    /// Name of the Mac's current default output, e.g. "MacBook Pro Speakers".
    func currentOutputName() -> String
}

enum RouteStartResult: Equatable, Sendable {
    case started
    case permissionDenied
    case failed(String)
}

/// Creates (or re-enables) the enabled route for the staged app and output and
/// suspends until its engine starts or fails. May trigger the TCC prompt.
/// Must be idempotent: a relaunch calls it again for the same staged route.
@MainActor protocol OnboardingRouteStarter {
    func startRoute(appBundleID: String, outputUID: String) async -> RouteStartResult
}

/// System side effects used by the permission recovery scene.
@MainActor protocol OnboardingSystemActions {
    func openPrivacySettings()
    func relaunch()
}
