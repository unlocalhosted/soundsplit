import AppKit
import Observation

/// State machine for "The Jump" onboarding (docs/UX_REVIEW.md §3).
///
/// Every transition persists the step and staged context *before* running the
/// step's effects, so the route start that may raise the TCC prompt (and any
/// relaunch after it) always finds the state it needs to resume.
@MainActor @Observable
final class OnboardingCoordinator {
    private(set) var step: OnboardingStep
    private(set) var context: OnboardingContext
    private(set) var permission: OnboardingPermission = .undetermined
    /// Access is granted in System Settings but this process still can't capture; only a relaunch helps.
    private(set) var needsRelaunch = false
    private(set) var playingApps: [AppChoice] = []
    private(set) var outputs: [AudioDevice] = []
    private(set) var currentOutputName = ""
    private(set) var isStartingRoute = false
    private(set) var errorMessage: String?
    private(set) var completion: OnboardingCompletion?
    /// Whether onboarding should replace the routes window at this launch.
    let presentsAtLaunch: Bool

    static let permissionTimeout: Duration = .seconds(10)
    static let permissionPollInterval: Duration = .seconds(2)
    static let catalogPollInterval: Duration = .seconds(1)

    @ObservationIgnored private let probe: any AudioPermissionProbe
    @ObservationIgnored private let catalog: any OnboardingAudioCatalog
    @ObservationIgnored private let routes: any OnboardingRouteStarter
    @ObservationIgnored private let system: any OnboardingSystemActions
    @ObservationIgnored private let persistence: OnboardingPersistence
    @ObservationIgnored private var effect: Task<Void, Never>?
    @ObservationIgnored private var routeStart: Task<Void, Never>?
    @ObservationIgnored private var hasBegun = false
    @ObservationIgnored private var isTerminating = false
    @ObservationIgnored private var terminationObserver: NSObjectProtocol?

    init(probe: any AudioPermissionProbe,
         catalog: any OnboardingAudioCatalog,
         routes: any OnboardingRouteStarter,
         system: any OnboardingSystemActions,
         persistence: OnboardingPersistence = OnboardingPersistence(),
         hasExistingRoutes: Bool,
         arguments: [String] = ProcessInfo.processInfo.arguments) {
        self.probe = probe
        self.catalog = catalog
        self.routes = routes
        self.system = system
        self.persistence = persistence
        if arguments.contains(OnboardingPersistence.resetArgument) { persistence.reset() }
        let saved = persistence.load()
        let initial: OnboardingStep
        switch saved.step {
        case nil:
            // Users who set up routes before onboarding existed skip it.
            initial = hasExistingRoutes ? .complete : .preflight
        case .complete, .livesHere:
            initial = .complete
        case let resumed? where [.awaitingPermission, .permissionDenied, .jump].contains(resumed):
            // Relaunch resume: the route is already staged and persisted.
            initial = resumed
        default:
            // Earlier scenes hold nothing irreversible: start over, keeping staged choices.
            initial = .preflight
        }
        step = initial
        context = saved.context
        presentsAtLaunch = initial != .complete
        persistence.save(step: initial, context: saved.context)
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isTerminating = true }
            }
    }

    // MARK: Lifecycle

    /// Runs the current step's effects. Called when the onboarding window appears.
    func begin() {
        guard !hasBegun, step != .complete else { return }
        hasBegun = true
        runEffects(for: step)
    }

    /// Resets onboarding to the start (future Settings "Replay onboarding").
    /// The caller then opens the onboarding window, whose appearance calls `begin()`.
    func replay() {
        cancelAll()
        context = OnboardingContext()
        permission = .undetermined
        needsRelaunch = false
        errorMessage = nil
        completion = nil
        hasBegun = false
        setStep(.preflight)
    }

    // MARK: Scene events

    /// somethingPlaying → chooseDestination
    func confirmApp(_ bundleID: String) {
        guard step == .somethingPlaying else { return }
        context.appBundleID = bundleID
        context.destinationUID = nil
        transition(to: .chooseDestination)
    }

    /// chooseDestination → jump (already granted) or askPermission.
    func confirmDestination(_ outputUID: String) {
        guard step == .chooseDestination, !isStartingRoute, context.appBundleID != nil else { return }
        context.destinationUID = outputUID
        if permission == .granted {
            persistence.save(step: step, context: context)
            startRoute(withTimeout: false)
        } else {
            transition(to: .askPermission)
        }
    }

    /// askPermission → awaitingPermission. Persists before the route start that raises TCC.
    func requestPermission() {
        guard step == .askPermission else { return }
        NSApplication.shared.activate()
        transition(to: .awaitingPermission)
    }

    func back() {
        switch step {
        case .chooseDestination where !isStartingRoute:
            context.destinationUID = nil
            transition(to: .somethingPlaying)
        case .askPermission:
            transition(to: .chooseDestination)
        default:
            break
        }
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

    /// jump → livesHere
    func finishJump() {
        guard step == .jump else { return }
        transition(to: .livesHere)
    }

    /// jump → preflight, keeping the route just made.
    func routeAnother() {
        guard step == .jump else { return }
        context = OnboardingContext()
        transition(to: .preflight)
    }

    /// livesHere → complete
    func finish() {
        guard step == .livesHere else { return }
        complete(.finished)
    }

    /// Any step → complete. No confirmation; any staged route is kept.
    func skip() {
        complete(.skipped)
    }

    /// The user closed the onboarding window: keep the staged route, mark complete.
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
        errorMessage = nil
        setStep(next)
        runEffects(for: next)
    }

    private func cancelAll() {
        effect?.cancel()
        effect = nil
        routeStart?.cancel()
        routeStart = nil
        isStartingRoute = false
    }

    private func runEffects(for step: OnboardingStep) {
        effect?.cancel()
        effect = nil
        switch step {
        case .preflight:
            effect = Task { [weak self] in await self?.runPreflight() }
        case .somethingPlaying, .chooseDestination:
            refreshCatalog()
            effect = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.catalogPollInterval)
                    guard !Task.isCancelled else { return }
                    self?.refreshCatalog()
                }
            }
        case .awaitingPermission:
            startRoute(withTimeout: true)
        case .permissionDenied:
            effect = Task { [weak self] in await self?.pollPermission() }
        case .askPermission, .jump, .livesHere:
            break
        case .complete:
            cancelAll()
        }
    }

    // MARK: Effects

    private func runPreflight() async {
        let result = await probe.currentPermission()
        guard !Task.isCancelled, step == .preflight else { return }
        permission = result
        refreshCatalog()
        transition(to: .somethingPlaying)
    }

    private func refreshCatalog() {
        playingApps = catalog.playingApps()
        outputs = catalog.outputs()
        currentOutputName = catalog.currentOutputName()
    }

    /// Recovery probe: the denied card turns green by itself once access is granted,
    /// and the staged route is retried so the flow can continue without a relaunch.
    private func pollPermission() async {
        while !Task.isCancelled, step == .permissionDenied {
            let result = await probe.currentPermission()
            guard !Task.isCancelled, step == .permissionDenied else { return }
            permission = result
            if result == .granted, routeStart == nil, !needsRelaunch { startRoute(withTimeout: false) }
            try? await Task.sleep(for: Self.permissionPollInterval)
        }
    }

    private func startRoute(withTimeout: Bool) {
        guard let app = context.appBundleID, let output = context.destinationUID else {
            transition(to: .chooseDestination)
            return
        }
        routeStart?.cancel()
        isStartingRoute = true
        routeStart = Task { [weak self] in
            guard let self else { return }
            let result = await self.routes.startRoute(appBundleID: app, outputUID: output)
            guard !Task.isCancelled else { return }
            self.routeStart = nil
            self.isStartingRoute = false
            self.handle(result)
        }
        guard withTimeout else { return }
        effect = Task { [weak self] in
            try? await Task.sleep(for: Self.permissionTimeout)
            guard !Task.isCancelled, let self, self.step == .awaitingPermission else { return }
            // The start keeps running; a late success still moves on to the jump.
            self.transition(to: .permissionDenied)
        }
    }

    private func handle(_ result: RouteStartResult) {
        let startable: Set<OnboardingStep> = [.chooseDestination, .awaitingPermission, .permissionDenied]
        guard startable.contains(step) else { return }
        switch result {
        case .started:
            permission = .granted
            transition(to: .jump)
        case .permissionDenied where permission == .granted && step == .permissionDenied:
            // The grant is real but this process hasn't picked it up: stop retrying, offer Relaunch.
            needsRelaunch = true
        case .permissionDenied:
            permission = .denied
            transition(to: .permissionDenied)
        case .failed(let message):
            transition(to: permission == .granted ? .chooseDestination : .askPermission)
            errorMessage = message
        }
    }
}
