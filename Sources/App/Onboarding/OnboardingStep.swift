import Foundation

/// Every scene of "The Jump" onboarding (docs/UX_REVIEW.md §3), in flow order.
/// Raw values are persisted; never rename a case without migrating stored state.
enum OnboardingStep: String, Codable, CaseIterable, Sendable {
    case preflight
    case somethingPlaying
    case chooseDestination
    case askPermission
    case awaitingPermission
    case permissionDenied
    case jump
    case livesHere
    case complete
}

/// Choices staged during onboarding, persisted with the step so a relaunch
/// (for example after granting System Audio Recording) resumes with them.
struct OnboardingContext: Codable, Equatable, Sendable {
    var appBundleID: String?
    var destinationUID: String?
}

/// What macOS reports for System Audio Recording access.
enum AudioCapturePermission: String, Sendable {
    case granted
    case denied
    case undetermined
}

/// How onboarding ended; decides whether the routes window opens afterwards.
enum OnboardingCompletion: Sendable {
    case finished
    case skipped
    case closed
}
