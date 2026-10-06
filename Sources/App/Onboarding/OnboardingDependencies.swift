import Foundation

// Injection seams for the onboarding flow. Parallel layers replace the
// temporary adapters in OnboardingAdapters.swift by conforming to these.

/// Pre-flight and recovery probe for System Audio Recording access.
/// Must not show a system prompt (empty-process tap, created then destroyed).
@MainActor protocol AudioPermissionProbe {
    func currentPermission() async -> OnboardingPermission
}

/// Live catalog the scenes read: what's playing, and where it can go.
@MainActor protocol OnboardingAudioCatalog {
    /// Apps currently producing audio, loudest first.
    func playingApps() -> [AppChoice]
    /// Connected output devices.
    func outputs() -> [AudioDevice]
    /// Name of the Mac's current default output, e.g. "MacBook Pro Speakers".
    func currentOutputName() -> String
    /// Up to three apps that recently made sound (or are known sound apps that are open),
    /// shown frosted in the "Nothing playing" scene and offered by "Pick an app instead".
    func recentApps() -> [AppChoice]
    /// The routed app's live output level 0…1, or nil when nothing measures it (no tap yet).
    func level(for bundleID: String) -> Float?
}

extension OnboardingAudioCatalog {
    /// Default: open apps the sound-source catalog knows play media, most recently launched first.
    func recentApps() -> [AppChoice] {
        let media: Set<SoundSourceCategory> = [.music, .video, .podcast, .browser]
        return AppChoice.running()
            .filter { SoundSourceCatalog.source(forBundleID: $0.id).map { media.contains($0.category) } ?? false }
            .prefix(3)
            .map { $0 }
    }

    func level(for bundleID: String) -> Float? { nil }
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
