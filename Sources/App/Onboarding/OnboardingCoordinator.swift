import AppKit
import Observation

/// State machine for the first run: the barrier, the only choice macOS gives, the solution, one
/// permission, and where SoundSplit lives.
///
/// SoundSplit plays its own melody (one voice per app), so the user hears the limitation and the
/// solution before macOS is asked for anything. The coordinator owns the persisted step and
/// the system side effects (permission request, recovery polling, relaunch); the stage owns the
/// choreography and the sound, and reports the user's moves here.
///
/// Every transition persists the step *before* running its effects, so the request that raises
/// the macOS alert (and any relaunch after it) always finds the state it needs to resume.
@MainActor @Observable
final class OnboardingCoordinator {
    private(set) var step: OnboardingStep
    private(set) var context: OnboardingContext
    private(set) var permission: OnboardingPermission = .undetermined
    /// Access is granted in System Settings but this process still can't capture; only a relaunch helps.
    private(set) var needsRelaunch = false
    /// Access was just granted: the lock unlocks, then "It lives up here."
    private(set) var isUnlocking = false
    private(set) var completion: OnboardingCompletion?
    /// The current step was restored at launch (a relaunch resume): scenes skip their entrances.
    private(set) var isResumed = false
    /// "Lives here": the orb has reached the menu bar and the window has folded into the popover.
    private(set) var isFolded = false
    /// Scene 2: where macOS's one choice currently sends everything.
    private(set) var side: OnboardingSide = .mac
    /// How many times the toggle has been flipped (the "But what if…" waits for one).
    private(set) var flips = 0
    private(set) var outputs: [AudioDevice] = []
    private(set) var currentOutputName = ""
    private(set) var playingApps: [AppChoice] = []
    /// Whether onboarding should replace the routes window at this launch.
    let presentsAtLaunch: Bool

    /// The app comes forward before macOS asks (the alert attaches to the active app). Off only for
    /// debug snapshots, which must never take focus.
    static var activatesForAlert = true
    static let permissionTimeout: Duration = .seconds(10)
    static let permissionPollInterval: Duration = .seconds(2)
    static let catalogPollInterval: Duration = .seconds(1)
    /// Unlock storyboard → "It lives up here" (UNLOCK_TIMING.handoff).
    static let unlockHandoff: Duration = .milliseconds(700)
    /// A grant noticed while denied: the switch flips, then the unlock (prototype: 900 ms).
    static let grantSettle: Duration = .milliseconds(900)

    @ObservationIgnored private let probe: any AudioPermissionProbe
    @ObservationIgnored private let catalog: any OnboardingAudioCatalog
    @ObservationIgnored private let requester: any OnboardingPermissionRequester
    @ObservationIgnored private let system: any OnboardingSystemActions
    @ObservationIgnored private let persistence: OnboardingPersistence
    @ObservationIgnored private var effect: Task<Void, Never>?
    @ObservationIgnored private var request: Task<Void, Never>?
    @ObservationIgnored private var catalogPoll: Task<Void, Never>?
    @ObservationIgnored private var unlock: Task<Void, Never>?
    @ObservationIgnored private var hasBegun = false
    @ObservationIgnored private var isTerminating = false
    @ObservationIgnored private var terminationObserver: NSObjectProtocol?

    init(probe: any AudioPermissionProbe,
         catalog: any OnboardingAudioCatalog,
         requester: any OnboardingPermissionRequester,
         system: any OnboardingSystemActions,
         persistence: OnboardingPersistence = OnboardingPersistence(),
         hasExistingRoutes: Bool,
         arguments: [String] = ProcessInfo.processInfo.arguments) {
        self.probe = probe
        self.catalog = catalog
        self.requester = requester
        self.system = system
        self.persistence = persistence
        if arguments.contains(OnboardingPersistence.resetArgument) { persistence.reset() }
        let saved = persistence.load()
        let initial: OnboardingStep
        switch saved.step {
        case nil:
            // Users who set up routes before onboarding existed skip it.
            initial = hasExistingRoutes ? .complete : .barrier
        case .complete, .livesHere:
            initial = .complete
        case let resumed? where [.awaitingPermission, .permissionDenied].contains(resumed):
            // Relaunch resume (after granting access in System Settings): only the permission steps.
            initial = resumed
        default:
            // Earlier scenes hold nothing irreversible: start over.
            initial = .barrier
        }
        step = initial
        context = initial == .barrier ? OnboardingContext() : saved.context
        presentsAtLaunch = initial != .complete
        isResumed = initial != .barrier && initial != .complete
        persistence.save(step: initial, context: context)
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isTerminating = true }
            }
    }

    // MARK: Derived

    /// The Mac's own speakers (the built-in output, else the current default output).
    var macDevice: AudioDevice? {
        let offered = outputs.filter { $0.identity.kind.prominence != .hidden }
        return offered.first { $0.isBuiltIn } ?? offered.first { $0.name == currentOutputName } ?? offered.first
    }

    /// The headphones on the other side of the toggle, if any are connected.
    var headphonesDevice: AudioDevice? {
        outputs.first { $0.identity.kind.category == .headphones && $0.identity.kind.prominence != .hidden }
    }

    // MARK: Lifecycle

    /// Reads the Mac and runs the current step's effects. Called when the onboarding window appears.
    func begin() {
        guard !hasBegun, step != .complete else { return }
        hasBegun = true
        refreshCatalog()
        catalogPoll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.catalogPollInterval)
                guard let self, !Task.isCancelled, self.step != .complete else { return }
                self.refreshCatalog()
            }
        }
        Task { [weak self] in
            guard let self else { return }
            let result = await self.probe.currentPermission()
            if self.permission == .undetermined { self.permission = result }
        }
        runEffects(for: step)
    }

    /// Back to the start (the panel's "Replay Onboarding…"). The caller then opens the window,
    /// whose appearance calls `begin()`.
    func replay() {
        cancelAll()
        context = OnboardingContext()
        permission = .undetermined
        needsRelaunch = false
        isUnlocking = false
        completion = nil
        hasBegun = false
        isResumed = false
        isFolded = false
        side = .mac
        flips = 0
        appPlacement = [:]
        appVolume = [:]
        setStep(.barrier)
    }

    // MARK: Scene events (reported by the stage)

    /// The Mac ⇄ Headphones toggle (scene 2). The first flip turns the barrier into "Never both."
    func flip(to new: OnboardingSide) {
        guard [.barrier, .choice].contains(step), new != side else { return }
        guard new == .mac || headphonesDevice != nil else { return }
        side = new
        flips += 1
        context.destinationUID = new == .headphones ? headphonesDevice?.uid : nil
        if step == .barrier { transition(to: .choice) } else { persistence.save(step: step, context: context) }
    }

    /// "But what if…" (or, with only the Mac, Continue): the solution scene.
    func toSplit() {
        guard [.barrier, .choice].contains(step) else { return }
        transition(to: .split)
    }

    /// Scene 3: where each app was sent, and any volume it was given (the popover shows them).
    private(set) var appPlacement: [String: String] = [:]
    private(set) var appVolume: [String: Float] = [:]

    func recordPlacement(app: String, device: String) { appPlacement[app] = device }
    func recordVolume(app: String, volume: Float) { appVolume[app] = volume }

    /// The solution scene is done: ask once, or (access already granted) straight to "lives here".
    func finishSplit() {
        guard step == .split else { return }
        transition(to: permission == .granted ? .livesHere : .askPermission)
    }

    /// askPermission → awaitingPermission: Continue. Persists before the request that raises the alert.
    func requestPermission() {
        guard step == .askPermission else { return }
        if permission == .granted { granted(); return }
        if Self.activatesForAlert { NSApplication.shared.activate() }
        transition(to: .awaitingPermission)
    }

    func openPrivacySettings() {
        guard step == .permissionDenied else { return }
        system.openPrivacySettings()
    }

    /// permissionDenied: self-relaunch once access is granted. State is already persisted.
    func relaunch() {
        guard step == .permissionDenied else { return }
        persistence.save(step: step, context: context)
        system.relaunch()
    }

    /// Scene 5's storyboard reached the fold (LivesTiming.fold).
    func markFolded() {
        guard step == .livesHere else { return }
        isFolded = true
    }

    /// livesHere → complete (Done).
    func finish() {
        guard step == .livesHere else { return }
        complete(.finished)
    }

    /// Any step → complete. No confirmation.
    func skip() {
        complete(.skipped)
    }

    /// The user closed the onboarding window: mark complete.
    func windowClosed() {
        guard !isTerminating else { return }
        complete(.closed)
    }

    // MARK: Transitions

    private func complete(_ reason: OnboardingCompletion) {
        guard step != .complete else { return }
        completion = reason
        transition(to: .complete)
    }

    private func setStep(_ next: OnboardingStep) {
        step = next
        // livesHere already counts as done: a relaunch must never show onboarding again.
        persistence.save(step: next == .livesHere ? .complete : next, context: context)
    }

    private func transition(to next: OnboardingStep) {
        guard next != step else { return }
        isResumed = false
        setStep(next)
        runEffects(for: next)
    }

    private func cancelAll() {
        effect?.cancel()
        effect = nil
        request?.cancel()
        request = nil
        catalogPoll?.cancel()
        catalogPoll = nil
        unlock?.cancel()
        unlock = nil
    }

    private func runEffects(for step: OnboardingStep) {
        effect?.cancel()
        effect = nil
        switch step {
        case .awaitingPermission:
            startRequest(withTimeout: true)
        case .permissionDenied:
            effect = Task { [weak self] in await self?.pollPermission() }
        case .complete:
            cancelAll()
        case .barrier, .choice, .split, .askPermission, .livesHere:
            break
        }
    }

    // MARK: Effects

    private func refreshCatalog() {
        let fresh = catalog.outputs()
        if fresh != outputs { outputs = fresh }
        let name = catalog.currentOutputName()
        if name != currentOutputName { currentOutputName = name }
        // The headphones disconnected: everything comes back to the Mac.
        if let dest = context.destinationUID, !outputs.isEmpty, !outputs.contains(where: { $0.uid == dest }) {
            context.destinationUID = nil
            side = .mac
            persistence.save(step: self.step == .livesHere ? .complete : self.step, context: context)
        }
        if step != .livesHere {
            let apps = catalog.playingApps()
            if apps != playingApps { playingApps = apps }
        }
    }

    /// The installed app with `bundleID`, for the scenes' app fallbacks.
    func installedApp(_ bundleID: String) -> AppChoice? { catalog.installedApp(bundleID) }

    /// Recovery probe: the denied switch flips by itself once access is granted, and the request
    /// is retried so the flow continues without a relaunch when macOS allows it.
    private func pollPermission() async {
        while !Task.isCancelled, step == .permissionDenied {
            let result = await probe.currentPermission()
            guard !Task.isCancelled, step == .permissionDenied else { return }
            permission = result
            if result == .granted, request == nil, !needsRelaunch, !isUnlocking {
                try? await Task.sleep(for: Self.grantSettle)
                guard !Task.isCancelled, step == .permissionDenied else { return }
                startRequest(withTimeout: false)
            }
            try? await Task.sleep(for: Self.permissionPollInterval)
        }
    }

    private func startRequest(withTimeout: Bool) {
        request?.cancel()
        request = Task { [weak self] in
            guard let self else { return }
            let result = await self.requester.requestAccess()
            guard !Task.isCancelled else { return }
            self.request = nil
            self.handle(result)
        }
        guard withTimeout else { return }
        effect = Task { [weak self] in
            try? await Task.sleep(for: Self.permissionTimeout)
            guard !Task.isCancelled, let self, self.step == .awaitingPermission, !self.isUnlocking else { return }
            // The request keeps running; a late grant still moves on.
            self.transition(to: .permissionDenied)
        }
    }

    private func handle(_ result: AudioCapturePermission.RequestResult) {
        guard [.awaitingPermission, .permissionDenied].contains(step) else { return }
        switch result {
        case .granted:
            granted()
        case .grantedNeedsRelaunch:
            permission = .granted
            needsRelaunch = true
            if step != .permissionDenied { transition(to: .permissionDenied) }
        case .denied:
            permission = .denied
            if step != .permissionDenied { transition(to: .permissionDenied) }
        case .undecided:
            if step != .permissionDenied { transition(to: .permissionDenied) }
        }
    }

    /// Access granted: the lock unlocks (UNLOCK storyboard), then "It lives up here".
    private func granted() {
        effect?.cancel()   // the wait's timeout must never overtake a grant
        effect = nil
        permission = .granted
        needsRelaunch = false
        isUnlocking = true
        unlock = Task { [weak self] in
            try? await Task.sleep(for: Self.unlockHandoff)
            guard let self, !Task.isCancelled else { return }
            self.isUnlocking = false
            if [.askPermission, .awaitingPermission, .permissionDenied].contains(self.step) {
                self.transition(to: .livesHere)
            }
        }
    }
}

/// The two sides of macOS's one output choice.
enum OnboardingSide: Sendable, Equatable {
    case mac, headphones
}
