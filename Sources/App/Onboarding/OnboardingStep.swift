import Foundation

/// Every scene of the first run, in flow order: the barrier (one place for everything), the only
/// choice macOS gives (Mac *or* headphones), the solution (SoundSplit splits apps between them),
/// one permission, and where SoundSplit lives.
/// Raw values are persisted; never rename a case without migrating stored state
/// (`OnboardingPersistence` maps retired values).
enum OnboardingStep: String, Codable, CaseIterable, Sendable {
    /// Scene 1: every app sits over the Mac, the melody plays from it. "Your Mac plays everything in one place."
    case barrier
    /// Scene 2: the Mac ⇄ Headphones toggle has been flipped: all apps move together. "Never both."
    case choice
    /// Scene 3: the wave funnel splits the apps between the two devices; per-app volume.
    case split
    /// Scene 4b: "One permission."
    case askPermission
    /// The macOS alert is up.
    case awaitingPermission
    /// macOS said no (or didn't answer); waits for the switch in System Settings.
    case permissionDenied
    /// Scene 5: "It lives up here." The orb flies into the menu bar; the window folds.
    case livesHere
    case complete
}

/// Choices staged during onboarding, persisted with the step so a relaunch (after granting
/// System Audio Recording) resumes with the sound where the user left it.
struct OnboardingContext: Codable, Equatable, Sendable {
    /// The headphones the sound was sent to (the call stays there in the solution scene).
    var destinationUID: String?
}

/// What macOS reports for System Audio Recording access.
typealias OnboardingPermission = AudioCapturePermission.Status

/// How onboarding ended; decides whether the routes window opens afterwards.
enum OnboardingCompletion: Sendable {
    case finished
    case skipped
    case closed
}
