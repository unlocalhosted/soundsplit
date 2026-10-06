import Foundation

/// Stores the onboarding step and staged context in UserDefaults.
struct OnboardingPersistence {
    static let resetArgument = "--reset-onboarding"

    private enum Key {
        static let step = "onboarding.step"
        static let appBundleID = "onboarding.appBundleID"
        static let destinationUID = "onboarding.destinationUID"
    }

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The saved step (nil when onboarding has never run) and staged context.
    func load() -> (step: OnboardingStep?, context: OnboardingContext) {
        let step = defaults.string(forKey: Key.step).flatMap(OnboardingStep.init(rawValue:))
        let context = OnboardingContext(appBundleID: defaults.string(forKey: Key.appBundleID),
                                        destinationUID: defaults.string(forKey: Key.destinationUID))
        return (step, context)
    }

    func save(step: OnboardingStep, context: OnboardingContext) {
        defaults.set(step.rawValue, forKey: Key.step)
        defaults.set(context.appBundleID, forKey: Key.appBundleID)
        defaults.set(context.destinationUID, forKey: Key.destinationUID)
    }

    /// Clears staged state and explicitly marks onboarding as not started, so it
    /// shows even for users who already have saved routes.
    func reset() {
        save(step: .preflight, context: OnboardingContext())
    }
}
