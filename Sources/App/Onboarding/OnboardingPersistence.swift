import Foundation

/// Stores the onboarding step and staged context in UserDefaults.
struct OnboardingPersistence {
    static let resetArgument = "--reset-onboarding"

    private enum Key {
        static let step = "onboarding.step"
        static let destinationUID = "onboarding.destinationUID"
    }

    /// Steps of the retired "The Jump" onboarding. `jump` ran after the grant, with the route
    /// started, so it counts as done; the earlier ones held nothing irreversible.
    private static let legacy: [String: OnboardingStep] = [
        "preflight": .barrier, "somethingPlaying": .barrier, "chooseDestination": .barrier, "jump": .complete,
    ]

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The saved step (nil when onboarding has never run) and staged context.
    func load() -> (step: OnboardingStep?, context: OnboardingContext) {
        let raw = defaults.string(forKey: Key.step)
        let step = raw.flatMap { OnboardingStep(rawValue: $0) ?? Self.legacy[$0] }
        return (step, OnboardingContext(destinationUID: defaults.string(forKey: Key.destinationUID)))
    }

    func save(step: OnboardingStep, context: OnboardingContext) {
        defaults.set(step.rawValue, forKey: Key.step)
        defaults.set(context.destinationUID, forKey: Key.destinationUID)
    }

    /// Clears staged state and explicitly marks onboarding as not started, so it
    /// shows even for users who already have saved routes.
    func reset() {
        save(step: .barrier, context: OnboardingContext())
    }
}
