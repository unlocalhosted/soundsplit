import SwiftUI

/// The scene switch: one continuous stage until "Lives here" folds the window into the popover.
struct OnboardingSceneSwitch: View {
    let coordinator: OnboardingCoordinator

    var body: some View {
        if coordinator.step == .livesHere, coordinator.isFolded {
            OnboardingLivesHere(coordinator: coordinator)
        } else {
            OnboardingStage(coordinator: coordinator)
        }
    }
}

/// The stage: titles, the live layer (devices, app orbs, tether, funnel; Core Animation), the
/// Mac ⇄ Headphones toggle, the lock and the action bar. Owns the scene choreography and the
/// sound; reports the user's choices to the coordinator.
struct OnboardingStage: View {
    let coordinator: OnboardingCoordinator

    @Environment(\.resolvedReduceMotion) private var reduceMotion
    @Environment(\.onboardingCues) private var cues
    @Environment(\.onboardingMelody) private var melody

    @State private var stageRef = StageRef()
    @State private var barrierStage = 0
    @State private var splitStage = 0
    @State private var askStage = 0
    @State private var livesStage = 0
    @State private var landedOnce = false
    @State private var flipLanded = false
    @State private var canAskWhatIf = false
    @State private var heldApp: String?
    @State private var over: String?
    @State private var waitHint = false
    @State private var flyer = OnboardingFlyer()

    private var step: OnboardingStep { coordinator.step }

    var body: some View {
        let model = OnboardingStageModel(coordinator)
        ZStack(alignment: .topLeading) {
            OrbStage(config: config(model), events: events(), level: { [melody] in melody.level($0) },
                     isPlaying: { [melody] in melody.isPlaying }, onView: register)
                .frame(width: StageGeometry.size.width, height: StageGeometry.size.height)

            if model.isSingleDevice, step != .livesHere, barrierStage >= 1 || step != .barrier {
                ConnectSlot()
                    .position(x: StageGeometry.headphonesX, y: StageGeometry.deviceY + 15)
                    .transition(.opacity.animation(reduceMotion ? Motion.fade.animation : Motion.drift.animation))
            }

            if [.barrier, .choice].contains(step), barrierStage >= 4 {
                OnboardingOutputToggle(side: coordinator.side, macName: model.mac?.name ?? OnboardingDeviceName.mac,
                                       macIcon: model.mac?.icon ?? .deviceBuiltin, headphonesName: model.headphones?.name,
                                       onFlip: { coordinator.flip(to: $0) })
                    .position(x: StageGeometry.size.width / 2, y: StageGeometry.toggleY)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: reduceMotion ? 0 : 4)), removal: .opacity)
                        .animation(Motion.fade.animation))
            }

            if (isPermissionScene || coordinator.isUnlocking) && step != .livesHere {
                OnboardingLock(phase: lockPhase, shown: askStage >= 1 || coordinator.isResumed || step != .askPermission,
                               playsCue: !coordinator.isResumed)
                    .position(model.isSingleDevice ? CGPoint(x: 320, y: StageGeometry.toggleY) : StageGeometry.funnelFork)
            }

            if step == .permissionDenied {
                DeniedSwitch(granted: coordinator.permission == .granted)
                    .position(x: StageGeometry.size.width / 2, y: 112)
            }

            OnboardingTitles(title: title(model), dimmed: heldApp != nil)
                .frame(width: StageGeometry.size.width)
                .padding(.top, StageGeometry.titleTop - 8)
                .allowsHitTesting(false)

            OnboardingActionBar(coordinator: coordinator, continueTitle: continueTitle(model),
                                askReady: askStage >= 2 || coordinator.isResumed, waitHint: waitHint, held: heldApp != nil)
                .frame(width: StageGeometry.size.width, height: StageGeometry.size.height, alignment: .bottom)

            SoundToggle()
                .frame(width: StageGeometry.size.width, alignment: .trailing)
                .padding(.top, 10)
        }
        .frame(width: StageGeometry.size.width, height: StageGeometry.size.height, alignment: .topLeading)
        .task(id: "barrier-\([.barrier, .choice].contains(step))") { await runBarrier(model) }
        .task(id: "split-\(step == .split)") { await runSplit() }
        .task(id: "ask-\(step)") { await runAsk() }
        .task(id: "lives-\(step == .livesHere)") { await runLives() }
        .onChange(of: step == .awaitingPermission && !coordinator.isUnlocking) { _, ducked in melody.duck(ducked) }
        .onChange(of: model.devices.map(\.id)) { _, _ in restPans() }
        .onDisappear { flyer.cancel() }
    }

    private func register(_ view: OrbStageView) {
        stageRef.view = view
        #if DEBUG
        OnboardingStageDriver.view = view
        #endif
    }

    // MARK: Derived state

    private var isPermissionScene: Bool { [.askPermission, .awaitingPermission, .permissionDenied].contains(step) }

    private var lockPhase: OnboardingLock.Phase {
        if coordinator.isUnlocking { return .unlocking }
        switch step {
        case .awaitingPermission: return .asking
        case .permissionDenied: return coordinator.permission == .granted ? .warmed : .denied
        default: return .blocked
        }
    }

    private func continueTitle(_ m: OnboardingStageModel) -> String? {
        switch step {
        case .barrier where m.isSingleDevice && barrierStage >= 4: "Continue"
        case .choice where canAskWhatIf: "But what if…"
        case .split where splitStage >= 5: "Continue"
        default: nil
        }
    }

    private func config(_ m: OnboardingStageModel) -> OrbStageConfig {
        var c = OrbStageConfig()
        let early = step == .barrier && barrierStage < 1
        c.devices = m.devices.map { d in
            .init(id: d.id, name: d.name, icon: d.icon, accent: d.accent, x: d.x, shown: !early, caption: "")
        }
        c.apps = m.apps.map { .init(id: $0.id, name: $0.shortName, voice: $0.voice, icon: $0.icon) }
        c.appsShown = step != .barrier || barrierStage >= 2
        if [.barrier, .choice].contains(step) {
            c.clumpDeviceID = coordinator.side == .headphones ? (m.headphones ?? m.mac)?.id : m.mac?.id
        }
        c.interactive = step == .split && splitStage >= 5 && !m.isSingleDevice
        let waiting = step == .awaitingPermission && !coordinator.isUnlocking
        c.dim = waiting ? AskTiming.waitDim : 1
        c.appDim = isPermissionScene && !coordinator.isUnlocking ? AskTiming.appDim : 1
        c.reduceMotion = reduceMotion
        return c
    }

    // MARK: Titles

    private func title(_ m: OnboardingStageModel) -> OnboardingTitles.Title {
        let mac = m.mac?.name ?? OnboardingDeviceName.mac
        if coordinator.isUnlocking, isPermissionScene { return .init(key: "granted", text: "Allowed.") }
        switch step {
        case .complete, .awaitingPermission:
            return .init(key: "none", text: "")
        case .barrier:
            return .init(key: "barrier", text: barrierStage >= 3 ? "Your Mac plays everything in one place." : "",
                         sub: m.isSingleDevice && barrierStage >= 4 ? "Every app, one speaker, one volume." : nil)
        case .choice:
            return .init(key: "choice", text: "macOS lets you choose: \(mac) or headphones.",
                         sub: flipLanded || reduceMotion ? "Never both." : nil)
        case .split:
            if m.isSingleDevice {
                return .init(key: "split-one", text: "SoundSplit gives each app its own volume.",
                             sub: splitStage >= 4 ? "Connect headphones and each app can choose where it plays, too." : nil)
            }
            return .init(key: "split", text: "SoundSplit sends each app where you want — and remembers it.",
                         sub: splitStage >= 4 ? "…and each app gets its own volume." : nil)
        case .askPermission:
            let ready = askStage >= 2 || coordinator.isResumed
            return .init(key: "ask", text: ready ? "One permission." : "",
                         sub: ready ? "To move other apps’ sound the way you just saw, macOS asks once." : nil)
        case .permissionDenied:
            return coordinator.permission == .granted
                ? .init(key: "granted", text: "Allowed.")
                : .init(key: "denied", text: "macOS said no — easy to fix.")
        case .livesHere:
            return .init(key: "lives", text: livesStage >= 2 ? "It lives up here." : "")
        }
    }

    // MARK: Events from the live layer

    private func events() -> OrbStageEvents {
        var e = OrbStageEvents()
        e.whoosh = { fromX, toX in cues.whoosh(from: StageGeometry.pan(fromX), to: StageGeometry.pan(toX)) }
        e.clumpLanded = { id, _ in clumpLanded(on: id) }
        e.appLanded = { app, device, _ in appLanded(app, on: device) }
        e.held = { app in
            heldApp = app
            melody.carry(app != nil)
        }
        e.over = { id in
            over = id
            let m = OnboardingStageModel(coordinator)
            guard let id, let d = m.device(id) else { return }
            cues.prepareArrival(on: d.device)
            if let out = cues.melodyOutput(for: d.device) { melody.prepare(on: out) }
            stageRef.view?.announce("Over \(d.name). Release to send it here.")
        }
        return e
    }

    /// Scene 2: the whole clump landed — every voice moves to that output, its chime plays from it.
    private func clumpLanded(on id: String) {
        let m = OnboardingStageModel(coordinator)
        guard let d = m.device(id) else { return }
        melody.move(to: cues.melodyOutput(for: d.device), crossfade: FlipTiming.crossfade)
        cues.arrival(on: d.device)
        restPans()
        flipLanded = true
        stageRef.view?.announce(d.role == .headphones ? "Everything moved to your headphones. All of it."
                                                      : "Everything moved back to your \(d.name).")
        guard !landedOnce else { return }
        landedOnce = true
        Task {
            try? await Task.sleep(for: .seconds(FlipTiming.actions - FlipTiming.flight))
            canAskWhatIf = true
        }
    }

    /// Scene 3: one app landed — its voice moves to that output, the device's chime plays from it.
    private func appLanded(_ app: String, on device: String) {
        let m = OnboardingStageModel(coordinator)
        guard let d = m.device(device), let a = m.apps.first(where: { $0.id == app }) else { return }
        melody.assign([a.voice: cues.melodyOutput(for: d.device)], crossfade: DropTiming.crossfade)
        cues.arrival(on: d.device)
        coordinator.recordPlacement(app: app, device: device)
        if d.role == .headphones { OnboardingStopwatch.shared.aha() }
        stageRef.view?.announce(d.role == .headphones ? "\(a.name) went to your headphones." : "\(a.name) stays on your \(d.name).")
    }

    private func restPans() {
        let m = OnboardingStageModel(coordinator)
        melody.restPans(m.devices.map { (cues.melodyOutput(for: $0.device), StageGeometry.pan($0.x)) })
    }

    private func placement(_ m: OnboardingStageModel) -> [String: String] {
        var map: [String: String] = [:]
        for app in m.apps { if let d = coordinator.appPlacement[app.id] ?? m.splitDevice(for: app)?.id { map[app.id] = d } }
        return map
    }

    // MARK: Storyboards

    /// Scenes 1–2. The melody swells in from the Mac with the window: the first thing you hear is
    /// the barrier itself (every app, one place). The toggle is the first thing you touch.
    private func runBarrier(_ m: OnboardingStageModel) async {
        guard [.barrier, .choice].contains(step) else { return }
        if !melody.isPlaying {
            Task {
                await melody.wake(on: m.mac.flatMap { cues.melodyOutput(for: $0.device) })
                restPans()
            }
        }
        // Reduce Motion keeps the story's beats (they're content); only travel becomes crossfades.
        await OnboardingStages.run(BarrierTiming.all, skip: step == .choice) { barrierStage = $0 }
    }

    /// Scene 3: the funnel, the rise, the ride, the volume wheel, then free play.
    private func runSplit() async {
        guard step == .split else { return }
        let m = OnboardingStageModel(coordinator)
        let map = placement(m)
        // A split from the headphones side starts with everything there; the sound follows the apps.
        await OnboardingStages.run(SplitTiming.all, skip: false) { stage in
            splitStage = stage
            guard let view = stageRef.view else { return }
            switch stage {
            case 1: if !m.isSingleDevice { view.showFunnel(animated: true) }
            case 2: if m.isSingleDevice { view.split(map, animated: false) } else if !reduceMotion { view.riseIntoFunnel() }
            case 3: if !m.isSingleDevice { view.split(map, animated: true) }
            case 4:
                if let music = m.apps.first(where: { $0.role == .music }) {
                    view.setVolume(music.id, to: Double(SplitTiming.demoVolume), animated: true)
                    melody.setVolume(music.voice, SplitTiming.demoVolume, over: SplitTiming.volumeTurn)
                    coordinator.recordVolume(app: music.id, volume: SplitTiming.demoVolume)
                    view.announce("\(music.name) turned down to \(Int(SplitTiming.demoVolume * 100)) percent. The others didn’t change.")
                }
            default: break
            }
        }
    }

    private func runAsk() async {
        waitHint = false
        // A relaunch resumes here: the split is already made; show it as it was and let the melody play.
        if isPermissionScene, coordinator.isResumed, let view = stageRef.view {
            let m = OnboardingStageModel(coordinator)
            if !m.isSingleDevice { view.showFunnel(animated: false) }
            view.split(placement(m), animated: false)
            if let music = m.apps.first(where: { $0.role == .music }) { view.setVolume(music.id, to: Double(SplitTiming.demoVolume), animated: false) }
            if !melody.isPlaying {
                let map = placement(m)
                Task {
                    await melody.wake(on: m.mac.flatMap { cues.melodyOutput(for: $0.device) })
                    var voices: [OnboardingMelody.Voice: AudioDevice?] = [:]
                    for app in m.apps { voices[app.voice] = m.device(map[app.id]).flatMap { cues.melodyOutput(for: $0.device) } }
                    melody.assign(voices, crossfade: 0.08)
                    if let music = m.apps.first(where: { $0.role == .music }) { melody.setVolume(music.voice, SplitTiming.demoVolume, over: 0.01) }
                    restPans()
                }
            }
        }
        switch step {
        case .askPermission:
            await OnboardingStages.run(AskTiming.all, skip: reduceMotion || coordinator.isResumed) { askStage = $0 }
        case .awaitingPermission:
            askStage = AskTiming.all.count
            try? await Task.sleep(for: AskTiming.waitHintAfter)
            if !Task.isCancelled { waitHint = true }
        case .permissionDenied:
            askStage = AskTiming.all.count
        default:
            break
        }
    }

    private func runLives() async {
        guard step == .livesHere else { return }
        await OnboardingStages.run(LivesTiming.all, skip: false) { stage in
            if stage == 2 {
                // The funnel gathers into the app mark and flies up to the menu bar; the melody fades.
                melody.fadeOut(over: LivesTiming.fadeOut)
                if let view = stageRef.view, let window = view.window {
                    view.hideFunnel(duration: 0.2)
                    let p = view.convert(view.funnelFork, to: nil)
                    flyer.fly(from: window.convertPoint(toScreen: p), reduceMotion: reduceMotion)
                }
            }
            livesStage = stage
            if stage == 4 { coordinator.markFolded() }
        }
    }
}

/// Holds the AppKit stage view without making it observable state.
@MainActor final class StageRef {
    weak var view: OrbStageView?
}

// MARK: - Titles

struct OnboardingTitles: View {
    struct Title: Equatable {
        var key: String
        var text: String
        var sub: String? = nil
    }

    let title: Title
    let dimmed: Bool
    @Environment(\.resolvedReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Spacing.xs) {
            Text(title.text.isEmpty ? " " : title.text)
                .font(.onboardingTitle.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            ZStack {
                if let sub = title.sub {
                    Text(sub)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 440)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity.animation(reduceMotion ? Motion.fade.animation : Motion.drift.animation))
                        .id(sub)
                }
            }
        }
        .padding(.horizontal, 56)
        .id(title.key + (title.text.isEmpty ? "0" : "1"))
        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: reduceMotion ? 0 : 4)),
                                removal: .opacity.combined(with: .offset(y: reduceMotion ? 0 : -4))))
        .animation(Motion.fade.animation, value: title)
        .opacity(dimmed ? 0.35 : 1)
        .animation(.easeInOut(duration: 0.6), value: dimmed)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - No headphones: the slot

/// "Connect headphones." A dashed place for the device that isn't there yet; it fills when one connects.
private struct ConnectSlot: View {
    var body: some View {
        VStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(StagePalette.dot, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .frame(width: StageGeometry.deviceSize, height: StageGeometry.deviceSize)
            Text("Connect headphones.\nThey’ll appear here.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(width: 160)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Lock and switch

/// The frosted glass lock (MOTION.md "Lock"): the real `GlassIconView(.lock)` driven by its domain
/// events, with the glyph's own straight path hidden; it sits on the funnel's fork. States: blocked
/// (dense frost) · asking (one highlight drifts across) · denied (no shake, no sound) · warmed
/// (allowed in Settings) · unlocking (key turns, shackle lifts with `latch.on`, dissolves at 380 ms).
struct OnboardingLock: View {
    enum Phase: Equatable { case blocked, asking, denied, warmed, unlocking }
    let phase: Phase
    var shown = true
    var playsCue = true

    @State private var motion = GlassMotion(icon: .lock)
    @State private var dissolved = false
    @Environment(\.resolvedReduceMotion) private var reduceMotion

    private static let size: CGFloat = 64

    var body: some View {
        GlassIconView(.lock, size: Self.size, motion: motion, label: label)
            .mask(LockPathMask().fill(style: FillStyle(eoFill: true)))
            .frame(width: Self.size, height: Self.size)
            .offset(y: shown || reduceMotion ? 0 : AskTiming.lockDrop)
            .opacity(shown && !dissolved ? 1 : 0)
            .scaleEffect(dissolved && !reduceMotion ? 0.9 : 1)
            .animation(reduceMotion ? Motion.fade.animation : Motion.snap.animation, value: shown)
            .animation(Motion.fade.animation, value: dissolved)
            .onAppear { apply(phase, initial: true) }
            .onChange(of: phase) { _, new in apply(new, initial: false) }
            .allowsHitTesting(false)
    }

    private var label: String {
        switch phase {
        case .blocked: "Needs one permission"
        case .asking: "macOS is asking"
        case .denied: "Blocked by macOS"
        case .warmed, .unlocking: "Allowed"
        }
    }

    private func apply(_ phase: Phase, initial: Bool) {
        switch phase {
        case .blocked: if !initial { motion.reset() }
        case .asking: motion.send(.awaitingAnswer, reduceMotion: reduceMotion)
        case .denied: motion.send(.denied, reduceMotion: reduceMotion)
        case .warmed: motion.setTinted(true)
        case .unlocking:
            motion.send(.grantAccess, reduceMotion: reduceMotion, playsCue: playsCue)
            Task {
                try? await Task.sleep(for: .seconds(reduceMotion ? 0.2 : UnlockTiming.dissolve))
                dissolved = true
            }
        }
    }
}

/// Hides the lock glyph's own horizontal path either side of the body (lock.svg: path at y = 30,
/// body x 13.5…34.5, on a 48-unit artboard).
private struct LockPathMask: Shape {
    func path(in rect: CGRect) -> Path {
        let k = rect.width / 48
        let band = (top: 23.0 * k, bottom: 37.0 * k)
        var p = Path(rect)
        p.addRect(CGRect(x: 0, y: band.top, width: 13.3 * k, height: band.bottom - band.top))
        p.addRect(CGRect(x: 34.4 * k, y: band.top, width: rect.width - 34.4 * k, height: band.bottom - band.top))
        return p
    }
}

/// "In System Settings, turn this on": a picture of the one switch, which flips itself when macOS
/// reports access. States: off (grey track) · on (green, knob slides, `snap`).
private struct DeniedSwitch: View {
    let granted: Bool
    @Environment(\.resolvedReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        HStack(spacing: 10) {
            GlassIconView(.appMark, size: 22, label: nil)
            Text("SoundSplit").font(.callout)
            Capsule()
                .fill(granted ? StagePalette.switchOn : StagePalette.switchOff)
                .frame(width: 32, height: 19)
                .overlay(alignment: granted ? .trailing : .leading) {
                    Circle().fill(.white).frame(width: 15, height: 15)
                        .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
                        .padding(2)
                }
                .motion(.snap, value: granted)
        }
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, Spacing.xs)
        .background(StagePalette.cardFrost, in: Radius.shape(Radius.row))
        .overlay(Radius.shape(Radius.row).strokeBorder(StagePalette.cardRim, lineWidth: 0.5))
        .opacity(shown ? 1 : 0)
        .offset(y: shown || reduceMotion ? 0 : 8)
        .onAppear { withMotion(.settle, reduceMotion: reduceMotion) { shown = true } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(granted ? "SoundSplit is allowed in System Settings" : "In System Settings, turn on SoundSplit")
    }
}

// MARK: - Corner sound toggle

/// "Play sounds" (top right): mutes the melody and every cue.
private struct SoundToggle: View {
    @Environment(\.onboardingCues) private var cues
    @Environment(\.onboardingMelody) private var melody
    @State private var muted = false

    var body: some View {
        Button {
            muted.toggle()
            cues.isMuted = muted
            melody.isMuted = muted
        } label: {
            Image(systemName: muted ? "speaker.slash" : "speaker.wave.2")
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help("Play sounds")
        .accessibilityLabel(muted ? "Sounds off" : "Sounds on")
        .onAppear { muted = cues.isMuted }
        .padding(.trailing, Spacing.m)
    }
}

// MARK: - Melody environment

private struct OnboardingMelodyKey: EnvironmentKey {
    static let defaultValue = OnboardingMelodyPlayer()
}

extension EnvironmentValues {
    var onboardingMelody: OnboardingMelodyPlayer {
        get { self[OnboardingMelodyKey.self] }
        set { self[OnboardingMelodyKey.self] = newValue }
    }
}
