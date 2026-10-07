#if DEBUG
import AppKit
import CoreAudio
import SwiftUI

// `--onboarding-preview` (debug builds only): the real onboarding window, stage and coordinator
// against a simulated Mac. No RouteStore, no TCC, no permission prompt, no route; onboarding state
// lives in a separate defaults suite. The simulated devices don't exist, so the melody and the
// landing chimes play on the real default output, unless muted.
//
// Flags (single tokens; a bare value would be opened as a file):
//   --onboarding-scene=<barrier|choice|split|carry|ask|wait|denied|allowed|lives|onedevice|connect|carrying>
//   --onboarding-autoplay        human-paced run; prints seconds-to-aha
//   --onboarding-mute            melody and cues silent (no audio engine starts)
//   --onboarding-dark / --onboarding-light      appearance
//   --onboarding-reduce-motion   in-app Reduce Motion
// `--onboarding-snapshot=<dir>` renders every scene offscreen to PNGs instead (OnboardingSnapshot).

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
        SoundPlayer.shared.isSuppressed = OnboardingPreviewLaunch.flag("--onboarding-mute")
        // Icon/accent caches go to a scratch folder, never the user's Application Support.
        SourceIdentityCache.root = FileManager.default.temporaryDirectory.appendingPathComponent("SoundSplitOnboardingPreview")
        OnboardingStopwatch.shared.isLogging = true
    }

    var body: some Scene {
        Window("Welcome to SoundSplit", id: OnboardingWindow.id) {
            OnboardingPreviewRoot(host: host)
                .background(WindowReader { window in
                    OnboardingStopwatch.shared.log("window \(window.windowNumber)")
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
        .defaultWindowPlacement { _, _ in WindowPlacement(x: 40, y: 80) }
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
    }
}

/// The onboarding root against the simulated Mac (shared by the preview and the snapshots).
struct OnboardingPreviewRoot: View {
    let host: OnboardingPreviewHost

    var body: some View {
        OnboardingRootView(coordinator: host.coordinator, finishOpensRoutes: false)
            .id(host.generation)
            .environment(\.onboardingCues, host.cues)
            .environment(\.motionPreference, host.motion)
            .preferredColorScheme(host.scheme)
    }
}

// MARK: - Simulated Mac

@MainActor @Observable
final class OnboardingPreviewWorld {
    enum Playing: String, CaseIterable, Identifiable {
        case apps = "Zoom, Music, Chrome", nothing = "Nothing (installed apps)"
        var id: String { rawValue }
    }
    enum Devices: String, CaseIterable, Identifiable {
        case two = "MacBook + headphones", macOnly = "MacBook only", more = "MacBook + headphones + monitor"
        var id: String { rawValue }
    }
    enum Permission: String, CaseIterable, Identifiable {
        case allow = "Allow", deny = "Don’t Allow", slow = "Slow (12 s)", manual = "Manual", granted = "Already allowed"
        var id: String { rawValue }
    }

    var playingScenario: Playing = .apps
    var devicesScenario: Devices = .two
    var permissionScenario: Permission = .allow
    /// macOS needs a relaunch before a grant made in System Settings takes effect.
    var needsRelaunch = true
    /// Seconds the scripted user takes to answer the macOS alert.
    var answerDelay: Double = 1.5

    private(set) var tcc: OnboardingPermission = .undetermined
    private(set) var grantNeedsRelaunch = false
    private(set) var alertUp = false
    var playing: [String] = []
    var outputs: [AudioDevice] = []
    private var waiters: [CheckedContinuation<AudioCapturePermission.RequestResult, Never>] = []

    static let mac = device(9001, "preview.mac", "MacBook Pro Speakers", builtIn: true, kAudioDeviceTransportTypeBuiltIn, .macSpeakers(.laptop))
    static let headphones = device(9002, "preview.headphones", "AirPods Pro", builtIn: false, kAudioDeviceTransportTypeBluetooth, .airPods(.pro2))
    static let monitor = device(9003, "preview.monitor", "LG HDR 4K", builtIn: false, kAudioDeviceTransportTypeHDMI, .display)

    private static func device(_ id: AudioObjectID, _ uid: String, _ name: String, builtIn: Bool, _ transport: UInt32, _ kind: DeviceKind) -> AudioDevice {
        AudioDevice(id: id, uid: uid, name: name, isBuiltIn: builtIn,
                    identity: DeviceIdentity(transportType: transport, modelUID: nil, manufacturer: "Preview", kind: kind))
    }

    /// Back to the scenario's starting world (a fresh Mac).
    func reset() {
        tcc = permissionScenario == .granted ? .granted : .undetermined
        grantNeedsRelaunch = false
        alertUp = false
        resumeWaiters(.denied)
        // Real apps on this Mac, as if they were playing (icons are the real ones).
        playing = playingScenario == .apps ? ["us.zoom.xos", "com.apple.Music", "com.google.Chrome"] : []
        outputs = switch devicesScenario {
        case .two: [Self.mac, Self.headphones]
        case .macOnly: [Self.mac]
        case .more: [Self.mac, Self.headphones, Self.monitor]
        }
    }

    /// A relaunch: the new process sees any grant made in Settings.
    func relaunched() {
        grantNeedsRelaunch = false
        alertUp = false
        resumeWaiters(.denied)
    }

    /// The simulated macOS alert: up after 350 ms, answered by the scenario.
    func request() async -> AudioCapturePermission.RequestResult {
        switch tcc {
        case .granted: return grantNeedsRelaunch ? .grantedNeedsRelaunch : .granted
        case .denied: return .denied
        case .undetermined:
            return await withCheckedContinuation { (c: CheckedContinuation<AudioCapturePermission.RequestResult, Never>) in
                waiters.append(c)
                guard waiters.count == 1 else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !self.waiters.isEmpty else { return }
                    self.alertUp = true
                    OnboardingStopwatch.shared.log("macOS alert up (simulated)")
                    switch self.permissionScenario {
                    case .allow, .granted:
                        try? await Task.sleep(for: .seconds(self.answerDelay))
                        self.answerAlert(allow: true)
                    case .slow:
                        try? await Task.sleep(for: .seconds(12))
                        self.answerAlert(allow: true)
                    case .deny:
                        try? await Task.sleep(for: .seconds(self.answerDelay))
                        self.answerAlert(allow: false)
                    case .manual:
                        break
                    }
                }
            }
        }
    }

    func answerAlert(allow: Bool) {
        guard alertUp else { return }
        alertUp = false
        tcc = allow ? .granted : .denied
        OnboardingStopwatch.shared.log("macOS alert answered: \(allow ? "Allow" : "Don't Allow")")
        resumeWaiters(allow ? .granted : .denied)
    }

    /// Simulates the user turning SoundSplit on in System Settings.
    func toggleInSettings() {
        guard tcc != .granted else { return }
        tcc = .granted
        grantNeedsRelaunch = needsRelaunch
        OnboardingStopwatch.shared.log("Settings switch on\(needsRelaunch ? " (needs relaunch)" : "")")
    }

    func connect(_ device: AudioDevice) { if !outputs.contains(device) { outputs.append(device) } }
    func disconnect(_ device: AudioDevice) { outputs.removeAll { $0 == device } }

    private func resumeWaiters(_ result: AudioCapturePermission.RequestResult) {
        let w = waiters
        waiters = []
        w.forEach { $0.resume(returning: result) }
    }
}

@MainActor final class PreviewCatalog: OnboardingAudioCatalog {
    let world: OnboardingPreviewWorld
    init(world: OnboardingPreviewWorld) { self.world = world }
    func playingApps() -> [AppChoice] { world.playing.compactMap(AppChoice.installed) }
    func outputs() -> [AudioDevice] { world.outputs }
    func currentOutputName() -> String { OnboardingPreviewWorld.mac.name }
    func installedApp(_ bundleID: String) -> AppChoice? { AppChoice.installed(bundleID) }
}

@MainActor final class PreviewRequester: OnboardingPermissionRequester {
    let world: OnboardingPreviewWorld
    init(world: OnboardingPreviewWorld) { self.world = world }
    func requestAccess() async -> AudioCapturePermission.RequestResult { await world.request() }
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

/// Cues for the preview: the real player (silent with `--onboarding-mute`); arrivals for the
/// simulated devices play their landing chime on the real default output, and so does the melody.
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
    func melodyOutput(for device: AudioDevice) -> AudioDevice? { nil }
}

/// Lets a scripted preview reach the stage (drag an app) the way a user would.
@MainActor enum OnboardingStageDriver {
    static weak var view: OrbStageView?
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
        case barrier, choice, split, carry, ask, wait, denied, allowed, lives, onedevice, connect, carrying
        var id: String { rawValue }
        var title: String {
            switch self {
            case .barrier: "1 · Everything in one place"
            case .choice: "2 · Flip to headphones (all move)"
            case .split: "3 · SoundSplit splits them"
            case .carry: "3 · Carry Chrome to the headphones"
            case .ask: "4 · One permission"
            case .wait: "4 · macOS is asking"
            case .denied: "4 · macOS said no"
            case .allowed: "4 · Allowed in Settings, relaunch"
            case .lives: "5 · It lives up here"
            case .onedevice: "MacBook only: own volume"
            case .connect: "MacBook only → headphones connect"
            case .carrying: "Flip back and forth (CPU check)"
            }
        }
    }

    init(installsStatusItem: Bool = true) {
        persistence.reset()
        world.reset()
        coordinator = Self.makeCoordinator(world: world, system: system, persistence: persistence)
        system.host = self
        cues.isMuted = OnboardingPreviewLaunch.flag("--onboarding-mute")
        if installsStatusItem { Task { @MainActor in self.installStatusItem() } }
        if let scene = OnboardingPreviewLaunch.value("--onboarding-scene").flatMap(Scene.init(rawValue:)) {
            Task { @MainActor in self.go(to: scene) }
        } else if OnboardingPreviewLaunch.flag("--onboarding-autoplay") {
            Task { @MainActor in self.autoplay() }
        }
    }

    private static func makeCoordinator(world: OnboardingPreviewWorld, system: PreviewSystemActions,
                                        persistence: OnboardingPersistence) -> OnboardingCoordinator {
        OnboardingCoordinator(probe: PreviewProbe(world: world), catalog: PreviewCatalog(world: world),
                              requester: PreviewRequester(world: world), system: system,
                              persistence: persistence, hasExistingRoutes: false, arguments: [])
    }

    /// The real app's menu-bar mark, for scene 5 to fly into (the real app has its MenuBarExtra).
    func installStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = MenuBarMark.none.cachedImage
        statusItem = item
    }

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

    /// Fast-forwards through the real stage and coordinator to a scene, the way a user would.
    func go(to scene: Scene) {
        script?.cancel()
        switch scene {
        case .onedevice, .connect: world.devicesScenario = .macOnly
        case .wait: world.permissionScenario = .manual
        case .denied, .allowed: world.permissionScenario = .deny; world.answerDelay = 0.3
        case .lives: world.permissionScenario = .allow; world.answerDelay = 0.4
        default: break
        }
        if ![.onedevice, .connect].contains(scene), world.devicesScenario == .macOnly { world.devicesScenario = .two }
        restart()
        let c = coordinator
        script = Task { @MainActor in
            guard scene != .barrier else { return }
            if scene == .connect {
                try? await Task.sleep(for: .seconds(2.6))
                OnboardingStopwatch.shared.log("headphones connect (simulated)")
                self.world.connect(OnboardingPreviewWorld.headphones)
                return
            }
            try? await Task.sleep(for: .seconds(1.6))
            if scene == .onedevice { c.toSplit(); return }
            c.flip(to: .headphones)
            if scene == .choice { return }
            if scene == .carrying {
                var side = OnboardingSide.mac
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(1100))
                    c.flip(to: side)
                    side = side == .mac ? .headphones : .mac
                }
                return
            }
            try? await Task.sleep(for: .seconds(1.6))
            c.toSplit()
            if scene == .split { return }
            guard await self.until({ OnboardingStageDriver.view?.config.interactive == true }, timeout: 6) else { return }
            if scene == .carry {
                try? await Task.sleep(for: .milliseconds(300))
                let chrome = OnboardingStageModel(c).apps.first { $0.role == .browser }
                if let chrome { OnboardingStageDriver.view?.simulateDrag(app: chrome.id, to: OnboardingPreviewWorld.headphones.uid) }
                return
            }
            c.finishSplit()
            guard await self.until({ c.step == .askPermission }, timeout: 4) else { return }
            if scene == .ask { return }
            try? await Task.sleep(for: .milliseconds(400))
            c.requestPermission()
            if scene == .allowed {
                guard await self.until({ c.step == .permissionDenied }) else { return }
                try? await Task.sleep(for: .milliseconds(900))
                self.world.toggleInSettings()
            }
        }
    }

    /// Human-paced first run: 2 s with the barrier, flip, 2.5 s to hear it, "But what if…",
    /// the split plays out, 2.5 s to read the framing, 2 s on the macOS alert.
    func autoplay() {
        script?.cancel()
        world.permissionScenario = .allow
        world.answerDelay = 2.0
        restart()
        let c = coordinator
        script = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.0))
            OnboardingStopwatch.shared.log("flip: headphones")
            c.flip(to: .headphones)
            try? await Task.sleep(for: .seconds(2.5))
            OnboardingStopwatch.shared.log("click: But what if…")
            c.toSplit()
            guard await self.until({ OnboardingStageDriver.view?.config.interactive == true }, timeout: 8) else { return }
            try? await Task.sleep(for: .seconds(1.5))
            c.finishSplit()
            guard await self.until({ c.step == .askPermission }, timeout: 5) else { return }
            try? await Task.sleep(for: .seconds(2.5))
            OnboardingStopwatch.shared.log("click: Continue")
            c.requestPermission()
        }
    }

    func until(_ condition: @escaping () -> Bool, timeout: Double = 4) async -> Bool {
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
                Picker("macOS answers", selection: Bindable(world).permissionScenario) {
                    ForEach(OnboardingPreviewWorld.Permission.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("Grant in Settings needs relaunch", isOn: Bindable(world).needsRelaunch)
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
                Button("Connect headphones") { world.connect(OnboardingPreviewWorld.headphones) }
                Button("Disconnect headphones") { world.disconnect(OnboardingPreviewWorld.headphones) }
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
#endif
