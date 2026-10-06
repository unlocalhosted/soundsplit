import AppKit
import CoreAudio
import SwiftUI

// `--onboarding-preview`: the real onboarding window and coordinator against a simulated Mac.
// No RouteStore, no engines, no TCC, no real audio devices touched; onboarding state lives in a
// separate defaults suite. Cues are muted unless `--onboarding-sounds`.
//
// Flags (single tokens; a bare value would be opened as a file):
//   --onboarding-scene=<arrive|nothing|ask|wait|denied|allowed|jump|direct|silent|lives|onlymac>
//   --onboarding-dark / --onboarding-light      appearance
//   --onboarding-reduce-motion                  in-app Reduce Motion
//   --onboarding-autoplay                       human-paced run; prints seconds-to-aha
//   --onboarding-sounds                         cues audible (arrivals play on the default output)

enum OnboardingPreviewLaunch {
    static let argument = "--onboarding-preview"
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains(argument) }
    static func flag(_ name: String) -> Bool { ProcessInfo.processInfo.arguments.contains(name) }
    static func value(_ name: String) -> String? {
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) }
    }
}

struct OnboardingPreviewApp: App {
    @State private var host = OnboardingPreviewHost()

    init() {
        SoundPlayer.shared.isSuppressed = !OnboardingPreviewLaunch.flag("--onboarding-sounds")
        // Icon/accent caches go to a scratch folder, never the user's Application Support.
        SourceIdentityCache.root = FileManager.default.temporaryDirectory.appendingPathComponent("SoundSplitOnboardingPreview")
        OnboardingStopwatch.shared.isLogging = true
    }

    var body: some Scene {
        Window("Welcome to SoundSplit", id: OnboardingWindow.id) {
            OnboardingRootView(coordinator: host.coordinator, finishOpensRoutes: false)
                .id(host.generation)
                .environment(\.onboardingCues, host.cues)
                .environment(\.motionPreference, host.motion)
                .preferredColorScheme(host.scheme)
                .background(WindowReader { window in
                    OnboardingStopwatch.shared.log("window \(window.windowNumber)")
                    // The controls window opens too; the onboarding is the key window, as in the real first run.
                    window.makeKeyAndOrderFront(nil)
                })
                .containerBackground(for: .window) { OnboardingBackdrop() }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .windowBackgroundDragBehavior(.enabled)
        .defaultWindowPlacement { _, _ in WindowPlacement(.center) }
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
        Window("Onboarding Preview", id: "onboarding-preview-controls") {
            OnboardingPreviewControls(host: host)
        }
        .windowResizability(.contentSize)
        .defaultWindowPlacement { _, context in
            WindowPlacement(x: 40, y: 80)
        }
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
    }
}

// MARK: - Simulated Mac

@MainActor @Observable
final class OnboardingPreviewWorld {
    enum Playing: String, CaseIterable, Identifiable {
        case musicAndSpotify = "Music + Spotify", spotify = "Spotify", music = "Music", nothing = "Nothing"
        var id: String { rawValue }
    }
    enum Devices: String, CaseIterable, Identifiable {
        case macAndAirPods = "Mac + AirPods", three = "Mac + AirPods + Desk", macOnly = "Mac only", meeting = "Mac + AirPods + Zoom device"
        var id: String { rawValue }
    }
    enum Permission: String, CaseIterable, Identifiable {
        case allow = "Allow", deny = "Deny", slow = "Slow (5 s)", manual = "Manual", granted = "Already allowed"
        var id: String { rawValue }
    }

    var playingScenario: Playing = .musicAndSpotify
    var devicesScenario: Devices = .macAndAirPods
    var permissionScenario: Permission = .allow
    /// macOS needs a relaunch before a grant made in System Settings takes effect.
    var needsRelaunch = true
    /// The routed app makes no sound after the jump ("Press play to hear it.").
    var silentAfterJump = false
    /// Seconds the scripted user takes to answer the macOS alert.
    var answerDelay: Double = 1.5

    // The simulated system
    private(set) var tcc: OnboardingPermission = .undetermined
    private(set) var grantNeedsRelaunch = false
    private(set) var alertUp = false
    var playing: [String] = []
    var outputs: [AudioDevice] = []
    private var waiters: [CheckedContinuation<RouteStartResult, Never>] = []

    static let apps: [String: AppChoice] = [
        "com.apple.Music": choice("com.apple.Music", "Music"),
        "com.spotify.client": choice("com.spotify.client", "Spotify"),
        "com.apple.podcasts": choice("com.apple.podcasts", "Podcasts"),
        "org.videolan.vlc": choice("org.videolan.vlc", "VLC"),
    ]

    private static func choice(_ id: String, _ name: String) -> AppChoice {
        AppChoice(id: id, name: name, url: NSWorkspace.shared.urlForApplication(withBundleIdentifier: id))
    }

    static let mac = device(9001, "preview.mac", "MacBook Pro Speakers", builtIn: true, kAudioDeviceTransportTypeBuiltIn, .macSpeakers(.laptop))
    static let airPods = device(9002, "preview.airpods", "AirPods Pro", builtIn: false, kAudioDeviceTransportTypeBluetooth, .airPods(.pro2))
    static let desk = device(9003, "preview.desk", "Desk Speakers", builtIn: false, kAudioDeviceTransportTypeUSB, .speaker)
    static let zoom = device(9004, "preview.zoom", "ZoomAudioDevice", builtIn: false, kAudioDeviceTransportTypeVirtual, .virtual(.meeting))

    private static func device(_ id: AudioObjectID, _ uid: String, _ name: String, builtIn: Bool, _ transport: UInt32, _ kind: DeviceKind) -> AudioDevice {
        AudioDevice(id: id, uid: uid, name: name, isBuiltIn: builtIn,
                    identity: DeviceIdentity(transportType: transport, modelUID: nil, manufacturer: "Preview", kind: kind))
    }

    /// Back to the scenario's starting world (a fresh Mac).
    func reset() {
        tcc = permissionScenario == .granted ? .granted : .undetermined
        grantNeedsRelaunch = false
        alertUp = false
        resumeWaiters(.permissionDenied)
        playing = switch playingScenario {
        case .musicAndSpotify: ["com.apple.Music", "com.spotify.client"]
        case .spotify: ["com.spotify.client"]
        case .music: ["com.apple.Music"]
        case .nothing: []
        }
        outputs = switch devicesScenario {
        case .macAndAirPods: [Self.mac, Self.airPods]
        case .three: [Self.mac, Self.airPods, Self.desk]
        case .macOnly: [Self.mac]
        case .meeting: [Self.mac, Self.airPods, Self.zoom]
        }
    }

    /// A relaunch: the new process sees any grant made in Settings.
    func relaunched() {
        grantNeedsRelaunch = false
        alertUp = false
        resumeWaiters(.permissionDenied)
    }

    // MARK: Route start (may "raise" the TCC alert)

    func startRoute(app: String) async -> RouteStartResult {
        switch tcc {
        case .granted:
            try? await Task.sleep(for: .milliseconds(220))
            if grantNeedsRelaunch { return .permissionDenied }
            routeStarted(app: app)
            return .started
        case .denied:
            try? await Task.sleep(for: .milliseconds(120))
            return .permissionDenied
        case .undetermined:
            let slow = permissionScenario == .slow
            let result = await withCheckedContinuation { (c: CheckedContinuation<RouteStartResult, Never>) in
                waiters.append(c)
                guard waiters.count == 1 else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(slow ? 2500 : 350))
                    guard !self.waiters.isEmpty else { return }
                    self.alertUp = true
                    OnboardingStopwatch.shared.log("macOS alert up")
                    switch self.permissionScenario {
                    case .allow, .slow, .granted:
                        try? await Task.sleep(for: .seconds(slow ? 5 : self.answerDelay))
                        self.answerAlert(allow: true)
                    case .deny:
                        try? await Task.sleep(for: .seconds(self.answerDelay))
                        self.answerAlert(allow: false)
                    case .manual:
                        break
                    }
                }
            }
            if result == .started { routeStarted(app: app) }
            return result
        }
    }

    func answerAlert(allow: Bool) {
        guard alertUp else { return }
        alertUp = false
        tcc = allow ? .granted : .denied
        OnboardingStopwatch.shared.log("macOS alert answered: \(allow ? "Allow" : "Don't Allow")")
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            self.resumeWaiters(allow ? .started : .permissionDenied)
        }
    }

    /// Simulates the user turning SoundSplit on in System Settings.
    func toggleInSettings() {
        guard tcc != .granted else { return }
        tcc = .granted
        grantNeedsRelaunch = needsRelaunch
        OnboardingStopwatch.shared.log("Settings switch on\(needsRelaunch ? " (needs relaunch)" : "")")
    }

    func startPlaying(_ id: String) { if !playing.contains(id) { playing.insert(id, at: 0) } }
    func connect(_ device: AudioDevice) { if !outputs.contains(device) { outputs.append(device) } }

    private func routeStarted(app: String) {
        if silentAfterJump { playing.removeAll { $0 == app } }
    }

    private func resumeWaiters(_ result: RouteStartResult) {
        let w = waiters
        waiters = []
        w.forEach { $0.resume(returning: result) }
    }
}

@MainActor final class PreviewCatalog: OnboardingAudioCatalog {
    let world: OnboardingPreviewWorld
    init(world: OnboardingPreviewWorld) { self.world = world }
    func playingApps() -> [AppChoice] { world.playing.compactMap { OnboardingPreviewWorld.apps[$0] } }
    func outputs() -> [AudioDevice] { world.outputs }
    func currentOutputName() -> String { OnboardingPreviewWorld.mac.name }
    func recentApps() -> [AppChoice] {
        ["com.apple.Music", "com.spotify.client", "com.apple.podcasts"].compactMap { OnboardingPreviewWorld.apps[$0] }
    }
    func level(for bundleID: String) -> Float? {
        world.playing.contains(bundleID) ? AppRowFakeLevels.level(for: "music", at: Date().timeIntervalSinceReferenceDate) : nil
    }
}

@MainActor final class PreviewRouteStarter: OnboardingRouteStarter {
    let world: OnboardingPreviewWorld
    init(world: OnboardingPreviewWorld) { self.world = world }
    func startRoute(appBundleID: String, outputUID: String) async -> RouteStartResult {
        await world.startRoute(app: appBundleID)
    }
}

@MainActor final class PreviewProbe: AudioPermissionProbe {
    let world: OnboardingPreviewWorld
    init(world: OnboardingPreviewWorld) { self.world = world }
    func currentPermission() async -> OnboardingPermission { world.tcc }
}

@MainActor final class PreviewSystemActions: OnboardingSystemActions {
    weak var host: OnboardingPreviewHost?
    func openPrivacySettings() {
        OnboardingStopwatch.shared.log("open System Settings (simulated: the switch turns on in 1.5 s)")
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1500))
            self.host?.world.toggleInSettings()
        }
    }
    func relaunch() { host?.relaunch() }
}

/// Cues for the preview: the real player (muted unless `--onboarding-sounds`); arrivals for the
/// fake devices play the same landing chime on the real default output.
@MainActor final class PreviewOnboardingCues: OnboardingCuePlaying {
    var isMuted: Bool {
        get { SoundPlayer.shared.isSuppressed }
        set { SoundPlayer.shared.isSuppressed = newValue }
    }
    func play(_ cue: SoundCue) { SoundPlayer.shared.play(cue) }
    func whoosh(from: Float, to: Float) { SoundPlayer.shared.whoosh(from: from, to: to) }
    func arrival(on device: AudioDevice) {
        guard let real = AudioHardwareCatalog.outputs().first(where: { $0.id == AudioHardwareCatalog.defaultOutput() }) else { return }
        SoundPlayer.shared.playArrival(on: real, kind: device.identity.kind)
    }
    func prepareArrival(on device: AudioDevice) {}
    var whooshLanding: Double { SoundPlayer.shared.palette.whooshLanding }
}

// MARK: - Host

@MainActor @Observable
final class OnboardingPreviewHost {
    let world = OnboardingPreviewWorld()
    let cues = PreviewOnboardingCues()
    private(set) var coordinator: OnboardingCoordinator
    private(set) var generation = 0
    var motion: MotionPreference = OnboardingPreviewLaunch.flag("--onboarding-reduce-motion") ? .reduced : .system
    var scheme: ColorScheme? = OnboardingPreviewLaunch.flag("--onboarding-dark") ? .dark
        : OnboardingPreviewLaunch.flag("--onboarding-light") ? .light : nil
    private let system = PreviewSystemActions()
    private let persistence = OnboardingPersistence(defaults: UserDefaults(suiteName: "dev.local.SplitSound.onboarding-preview")!)
    @ObservationIgnored private var script: Task<Void, Never>?
    @ObservationIgnored private var statusItem: NSStatusItem?

    enum Scene: String, CaseIterable, Identifiable {
        case arrive, nothing, starts, connect, onlymac, ask, wait, denied, allowed, jump, direct, silent, lives
        var id: String { rawValue }
        var title: String {
            switch self {
            case .arrive: "Arrive + pick"
            case .nothing: "Nothing playing"
            case .starts: "Nothing → music starts (2 s)"
            case .connect: "Pick → AirPods connect (1.5 s)"
            case .onlymac: "Only the Mac"
            case .ask: "Frame (one permission)"
            case .wait: "Wait (macOS asking)"
            case .denied: "Recover (denied)"
            case .allowed: "Recover → allowed, relaunch"
            case .jump: "The Jump (after unlock)"
            case .direct: "The Jump (already allowed)"
            case .silent: "The Jump, app silent"
            case .lives: "Lives here"
            }
        }
    }

    init() {
        persistence.reset()
        world.reset()
        coordinator = Self.makeCoordinator(world: world, system: system, persistence: persistence)
        system.host = self
        Task { @MainActor in self.installStatusItem() }
        if let scene = OnboardingPreviewLaunch.value("--onboarding-scene").flatMap(Scene.init(rawValue:)) {
            Task { @MainActor in self.go(to: scene) }
        } else if OnboardingPreviewLaunch.flag("--onboarding-autoplay") {
            Task { @MainActor in self.autoplay() }
        }
    }

    private static func makeCoordinator(world: OnboardingPreviewWorld, system: PreviewSystemActions,
                                        persistence: OnboardingPersistence) -> OnboardingCoordinator {
        OnboardingCoordinator(probe: PreviewProbe(world: world), catalog: PreviewCatalog(world: world),
                              routes: PreviewRouteStarter(world: world), system: system,
                              persistence: persistence, hasExistingRoutes: false, arguments: [])
    }

    /// A status item to fold "Lives here" into (the real app has its MenuBarExtra).
    func installStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "speaker.wave.2", accessibilityDescription: "SoundSplit preview")
        statusItem = item
    }

    /// A fresh first run on a fresh simulated Mac.
    func restart() {
        script?.cancel()
        persistence.reset()
        world.reset()
        coordinator = Self.makeCoordinator(world: world, system: system, persistence: persistence)
        generation += 1
    }

    /// "Relaunch SoundSplit": a new coordinator over the same persisted state (the resume rule).
    func relaunch() {
        OnboardingStopwatch.shared.log("relaunch (simulated)")
        world.relaunched()
        coordinator = Self.makeCoordinator(world: world, system: system, persistence: persistence)
        generation += 1
    }

    /// Fast-forwards through the real coordinator API to a scene.
    func go(to scene: Scene) {
        script?.cancel()
        switch scene {
        case .nothing, .starts: world.playingScenario = .nothing
        case .connect: world.devicesScenario = .macOnly
        case .onlymac: world.devicesScenario = .macOnly
        case .wait: world.permissionScenario = .manual
        case .denied, .allowed: world.permissionScenario = .deny; world.answerDelay = 0.2
        case .jump, .silent, .lives: world.permissionScenario = .allow; world.answerDelay = 0.3
        case .direct: world.permissionScenario = .granted
        case .arrive, .ask: break
        }
        if scene == .silent { world.silentAfterJump = true }
        if scene != .nothing, scene != .starts, world.playingScenario == .nothing { world.playingScenario = .musicAndSpotify }
        restart()
        let c = coordinator
        script = Task { @MainActor in
            if scene == .starts {
                try? await Task.sleep(for: .seconds(2))
                OnboardingStopwatch.shared.log("Music starts playing")
                self.world.startPlaying("com.apple.Music")
                return
            }
            if scene == .connect {
                try? await Task.sleep(for: .seconds(1.5))
                OnboardingStopwatch.shared.log("AirPods connect")
                self.world.connect(OnboardingPreviewWorld.airPods)
                return
            }
            guard [.ask, .wait, .denied, .allowed, .jump, .direct, .silent, .lives].contains(scene) else { return }
            guard await self.until({ c.step == .chooseDestination }) else { return }
            try? await Task.sleep(for: .milliseconds(700))
            c.confirmDestination(OnboardingPreviewWorld.airPods.uid)
            if scene == .direct { return }
            guard scene != .ask, await self.until({ c.step == .askPermission }) else { return }
            try? await Task.sleep(for: .milliseconds(400))
            c.requestPermission()
            if scene == .allowed {
                guard await self.until({ c.step == .permissionDenied }) else { return }
                try? await Task.sleep(for: .milliseconds(900))
                self.world.toggleInSettings()
            }
            if scene == .lives {
                guard await self.until({ c.step == .jump }, timeout: 6) else { return }
                try? await Task.sleep(for: .milliseconds(2200))
                c.finishJump()
            }
        }
    }

    /// Human-paced first run (prototype README §3): 2.0 s to read and pick, 2.5 s to read the
    /// framing, 2.0 s on the macOS alert. The stopwatch prints seconds-to-aha.
    func autoplay() {
        script?.cancel()
        world.permissionScenario = OnboardingPreviewLaunch.flag("--onboarding-granted") ? .granted : .allow
        world.answerDelay = 2.0
        restart()
        let c = coordinator
        script = Task { @MainActor in
            guard await self.until({ c.step == .chooseDestination }) else { return }
            try? await Task.sleep(for: .seconds(2.0))
            OnboardingStopwatch.shared.log("click: AirPods Pro")
            c.confirmDestination(OnboardingPreviewWorld.airPods.uid)
            guard await self.until({ c.step == .askPermission || c.step == .jump }) else { return }
            if c.step == .askPermission {
                try? await Task.sleep(for: .seconds(2.5))
                OnboardingStopwatch.shared.log("click: Continue")
                c.requestPermission()
            }
        }
    }

    private func until(_ condition: @escaping () -> Bool, timeout: Double = 4) async -> Bool {
        let deadline = ContinuousClock.now + .milliseconds(Int(timeout * 1000))
        while !condition() {
            guard !Task.isCancelled, ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }
}

// MARK: - Controls

struct OnboardingPreviewControls: View {
    @Bindable var host: OnboardingPreviewHost
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let world = host.world
        Form {
            Section("Scenario") {
                Picker("Playing", selection: Bindable(world).playingScenario) {
                    ForEach(OnboardingPreviewWorld.Playing.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Devices", selection: Bindable(world).devicesScenario) {
                    ForEach(OnboardingPreviewWorld.Devices.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Permission", selection: Bindable(world).permissionScenario) {
                    ForEach(OnboardingPreviewWorld.Permission.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("Grant in Settings needs relaunch", isOn: Bindable(world).needsRelaunch)
                Toggle("App silent after the jump", isOn: Bindable(world).silentAfterJump)
                Picker("Motion", selection: $host.motion) {
                    Text("System").tag(MotionPreference.system)
                    Text("Reduced").tag(MotionPreference.reduced)
                    Text("Full").tag(MotionPreference.full)
                }
                Picker("Appearance", selection: $host.scheme) {
                    Text("System").tag(ColorScheme?.none)
                    Text("Light").tag(ColorScheme?.some(.light))
                    Text("Dark").tag(ColorScheme?.some(.dark))
                }
                Button("Restart onboarding") { reopen { host.restart() } }
                Button("Human-paced run (stopwatch)") { reopen { host.autoplay() } }
            }
            Section("Scenes") {
                ForEach(OnboardingPreviewHost.Scene.allCases) { scene in
                    Button(scene.title) { reopen { host.go(to: scene) } }
                }
            }
            Section("Simulated Mac") {
                LabeledContent("Step", value: host.coordinator.step.rawValue)
                LabeledContent("TCC", value: "\(world.tcc)" + (world.grantNeedsRelaunch ? " (needs relaunch)" : ""))
                if world.alertUp {
                    HStack {
                        Text("macOS alert is up")
                        Button("Don’t Allow") { world.answerAlert(allow: false) }
                        Button("Allow") { world.answerAlert(allow: true) }
                    }
                }
                Button("Turn on in System Settings") { world.toggleInSettings() }
                Button("Start playing Spotify") { world.startPlaying("com.spotify.client") }
                Button("Connect Desk Speakers") { world.connect(OnboardingPreviewWorld.desk) }
                LabeledContent("Seconds to aha", value: OnboardingStopwatch.shared.lastAha.map { String(format: "%.2f s", $0) } ?? "—")
            }
        }
        .formStyle(.grouped)
        .frame(width: 340)
        .onAppear { host.installStatusItem() }
        .onChange(of: host.coordinator.step) { _, step in OnboardingStopwatch.shared.log("step \(step.rawValue)") }
    }

    private func reopen(_ action: () -> Void) {
        action()
        openWindow(id: OnboardingWindow.id)
    }
}
