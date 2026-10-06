import SwiftUI

/* ─────────────────────────────────────────────────────────────────────────
 * ANIMATION STORYBOARD — Scene "Arrive + Pick"
 *   (preflight → somethingPlaying → chooseDestination; decision A
 *    confirms the loudest app, so the pick is the first thing seen)
 *
 *    0ms   window clears in (system window appearance)
 *  120ms   source app rises 24pt → 0 (bounce), opacity over 180ms
 *  200ms   title "Where should Spotify play?" (fade)
 *  300ms   breathing ring + "playing" (honest pre-permission, not a meter)
 *  360ms   device cards rise 12pt → 0, stagger 40ms (settle)
 *  480ms   one pulse leaves the source → the Mac's output at 600pt/s
 *          (shows where the sound goes now). No sound.
 *  hover   path to the device previews as flowing dots; card lifts 2pt
 *  click   card press .97 (snap)                         ♪ latch.on
 * ───────────────────────────────────────────────────────────────────────── */
enum ArriveTiming {
    static let sourceRise = 0.120   // app icon rises in
    static let title = 0.200        // title fades in
    static let ring = 0.300         // breathing "playing" ring
    static let devices = 0.360      // device cards stagger in
    static let pulse = 0.480        // one pulse shows where the sound goes now
    static let all = [sourceRise, title, ring, devices, pulse]
}

/* ─────────────────────────────────────────────────────────────────────────
 * ANIMATION STORYBOARD — Scene "Nothing playing" (somethingPlaying, empty)
 *
 *    0ms   window clears in
 *  120ms   three recent apps fan in (−12°, 0°, +12°), frosted, stagger
 *          40ms (settle)
 *  200ms   title "Play something."
 *  360ms   destinations fade in at 40% (not choosable yet)
 *  poll    re-detect every 1s; when one plays, decision A confirms it
 *          and the stage re-enters as "Arrive + Pick"
 * ───────────────────────────────────────────────────────────────────────── */
enum NothingTiming {
    static let fan = 0.120
    static let title = 0.200
    static let devices = 0.360
    static let all = [fan, title, devices]
}

/* ─────────────────────────────────────────────────────────────────────────
 * ANIMATION STORYBOARD — Scenes "Frame / Wait / Recover"
 *   (askPermission → awaitingPermission → permissionDenied)
 *
 *    0ms   staged path: dotted → clear glass, still untinted (fade)
 *   60ms   frosted lock drops onto the path's midpoint from −8pt (snap)
 *  120ms   "One permission." + one sentence + Continue (fade)
 *  Continue → NSApp.activate(); everything except path + lock dims to
 *          55%; "macOS is asking." sits at the bottom edge, because the
 *          system alert lands over the top of the window
 *  loop    one soft highlight drifts across the lock's frost, 2.8s
 * 5000ms   hint "Don't see it? It may be behind this window."
 *  deny    path dims to 40% (drift). No shake. No sound. A picture of
 *          the Settings switch to turn on + "Open System Settings"
 *  grant   (2s probe) the switch flips itself on (snap), the lock warms;
 *          the route starts (→ Jump) or "Relaunch SoundSplit" becomes
 *          primary when macOS needs a relaunch (needsRelaunch)
 * ───────────────────────────────────────────────────────────────────────── */
enum FrameTiming {
    static let lockDrop = 0.060
    static let copy = 0.120
    static let all = [lockDrop, copy]
    static let waitDim = 0.55
    static let deniedDim = 0.40
    static let waitHintAfter: Duration = .seconds(5)
}

/// The scene switch: one continuous stage for every step but "Lives here".
struct OnboardingSceneSwitch: View {
    let coordinator: OnboardingCoordinator

    var body: some View {
        if coordinator.step == .livesHere {
            OnboardingLivesHere(coordinator: coordinator)
        } else {
            OnboardingStage(coordinator: coordinator)
        }
    }
}

/// The stage. Source left, destinations right, a path between; each scene changes one thing.
struct OnboardingStage: View {
    let coordinator: OnboardingCoordinator

    @Environment(\.resolvedReduceMotion) private var reduceMotion
    @Environment(\.onboardingCues) private var cues

    @State private var arriveStage = 0
    @State private var nothingStage = 0
    @State private var frameStage = 0
    /// Preview only (`--onboarding-hover`): draw the first choosable device hovered, for screenshots.
    @State private var hovered: String? = OnboardingPreviewLaunch.isRequested && OnboardingPreviewLaunch.flag("--onboarding-hover")
        ? OnboardingPreviewWorld.airPods.uid : nil
    @State private var waitHint = false
    @State private var pulseStart: Date?
    @State private var jumpStart: Date?
    @State private var jumpDone = false
    @State private var rmPingLanded = false
    @State private var landedToken = 0
    @State private var knownDevices: Set<String>?
    @State private var appeared: [String: Int] = [:]
    @State private var devicesOnStage = false

    private var step: OnboardingStep { coordinator.step }

    var body: some View {
        let model = OnboardingStageModel(coordinator)
        let animating = pulseStart != nil || (jumpStart != nil && !jumpDone)
        TimelineView(.animation(minimumInterval: nil, paused: !animating)) { context in
            stage(model, now: context.date)
        }
        .frame(width: StageLayout.size.width, height: StageLayout.size.height)
        .task(id: entranceKey(model)) { await playEntrance(model) }
        .task(id: step) { await stepEffects(model) }
        .onChange(of: model.devices.map(\.id)) { _, ids in devicesChanged(ids) }
        .onChange(of: nothingStage >= 3 || arriveStage >= 4) { _, shown in if shown { devicesOnStage = true } }
        .animation(Motion.fade.animation, value: model.nothingPlaying)
        .onAppear { if knownDevices == nil, !model.devices.isEmpty { knownDevices = Set(model.devices.map(\.id)) } }
    }

    // MARK: Composition

    @ViewBuilder
    private func stage(_ m: OnboardingStageModel, now: Date) -> some View {
        let pose = jumpPose(m, now: now)
        let waiting = step == .awaitingPermission
        let denied = step == .permissionDenied
        let deniedGranted = denied && coordinator.permission == .granted
        let restDim = waiting ? FrameTiming.waitDim : 1
        let staged = [.askPermission, .awaitingPermission, .permissionDenied, .jump].contains(step)
            || (step == .chooseDestination && coordinator.isStartingRoute)
        // Once on stage, destinations stay: "Nothing playing" → pick changes only the source.
        let showDevices = devicesOnStage || (m.nothingPlaying
            ? nothingStage >= 3
            : step != .preflight && arriveStage >= 4)
        let accent = m.app?.accent ?? .accentColor

        ZStack(alignment: .topLeading) {
            OnboardingMesh(source: m.app?.accent, destination: m.destination?.accent,
                           sourceOn: m.app != nil && !m.nothingPlaying, bloom: pose.bloom)

            // Paths
            ZStack(alignment: .topLeading) {
                if let mac = m.mac {
                    everythingElse(to: mac)
                        .opacity(showDevices ? (m.nothingPlaying ? 0.5 : restDim) : 0)
                        .motion(.drift, value: showDevices)
                }
                ForEach(m.devices) { d in
                    devicePath(d, model: m, staged: staged, pose: pose, restDim: restDim, denied: denied && !deniedGranted)
                        .opacity(showDevices ? 1 : 0)
                        .motion(.fade, value: showDevices)
                }
                if m.devices.count == 1, showDevices, !m.nothingPlaying {
                    StagePathView(path: StageLayout.path(toCardAt: slotY(m)), style: .flowing, opacity: 0.8)
                }
                if let start = pulseStart, let mac = m.mac, !reduceMotion {
                    pulseBead(mac.path, accent: accent, start: start, now: now)
                }
                if step == .jump, !reduceMotion, let dest = m.destination, pose.travel > 0, pose.travel < 1 {
                    SignalBead(point: dest.path.point(at: pose.travel), accent: accent)
                }
            }
            .frame(width: StageLayout.size.width, height: StageLayout.size.height, alignment: .topLeading)

            // Source
            if m.nothingPlaying {
                StageAppFan(apps: coordinator.recentApps.map(StageApp.init), shown: nothingStage >= 1)
                    .position(StageLayout.source)
                    .transition(.opacity.animation(Motion.fade.animation))
            } else if let app = m.app {
                StageSourceView(app: app, isPlaying: m.appIsPlaying,
                                risen: arriveStage >= 1, ringShown: arriveStage >= 3,
                                recoil: pose.recoil, dim: restDim,
                                swapChoices: step == .chooseDestination ? m.swapChoices : [],
                                onSwap: { coordinator.swapApp($0) })
                    .position(x: StageLayout.source.x, y: StageLayout.source.y + 22)
            }

            // Devices
            ForEach(Array(m.devices.enumerated()), id: \.element.id) { i, d in
                deviceCard(d, index: i, model: m, shown: showDevices, pose: pose, restDim: restDim)
                    .position(x: d.cardFrame.midX, y: d.cardFrame.midY)
                    .motion(.settle, value: d.y)   // rows re-flow when a device connects
            }
            if m.devices.count == 1, !m.nothingPlaying {
                slotCard
                    .opacity(showDevices ? 1 : 0)
                    .position(x: StageLayout.cardX + StageLayout.card.width / 2, y: slotY(m))
            }

            // Lock
            if let dest = m.destination, let phase = lockPhase(deniedGranted: deniedGranted) {
                StageLockView(center: dest.path.point(at: 0.5), phase: phase,
                              shown: frameStage >= 1 || coordinator.isResumed || step == .jump,
                              accent: accent, unlockPlaysCue: step == .jump && !coordinator.isResumed)
                    .opacity(step == .jump && pose.gap < 0.01 ? 0 : 1)
            }

            if denied {
                DeniedSwitch(granted: deniedGranted)
                    .position(x: StageLayout.size.width / 2, y: 112)
            }

            titles(m, pose: pose, deniedGranted: deniedGranted)
                .frame(width: StageLayout.size.width)
                .padding(.top, 34)

            OnboardingActionBar(coordinator: coordinator, model: m, showsJumpActions: pose.showsActions,
                                waitHint: waitHint, deniedGranted: deniedGranted)
                .frame(width: StageLayout.size.width, height: StageLayout.size.height, alignment: .bottom)

            SoundToggle()
                .frame(width: StageLayout.size.width, alignment: .trailing)
                .padding(.top, 10)
                .padding(.trailing, -10)
        }
        .frame(width: StageLayout.size.width, height: StageLayout.size.height, alignment: .topLeading)
    }

    private func everythingElse(to mac: StageDevice) -> some View {
        let p = StageLayout.everythingElsePath(toCardAt: mac.y)
        return p.path
            .stroke(StagePalette.elseLine, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .mask(LinearGradient(colors: [.clear, .white, .white], startPoint: .leading, endPoint: .trailing)
                .frame(width: StageLayout.size.width))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func devicePath(_ d: StageDevice, model m: OnboardingStageModel, staged: Bool, pose: JumpPose,
                            restDim: Double, denied: Bool) -> some View {
        let accent = m.app?.accent ?? .accentColor
        if d.id == m.destination?.id, staged {
            // The staged path: clear glass, broken by the lock until the jump closes it.
            let fromLock = coordinator.jumpFollowsLock
            StagePathView(path: d.path, style: .tube, colors: (accent, d.accent),
                          tintFill: step == .jump ? pose.travel : 0,
                          tintOpacity: step == .jump && pose.travel > 0 ? 1 : 0,
                          gap: step == .jump ? (fromLock ? pose.gap : 0) : (step == .chooseDestination ? 0 : 1),
                          dim: denied ? FrameTiming.deniedDim : 1,
                          live: step == .jump && pose.arrived && coordinator.jumpAudio == .playing)
                .motion(.drift, value: denied)
                .animation(reduceMotion && step == .jump ? .easeOut(duration: JumpTiming.reduceMotionFade) : nil, value: step)
        } else if d.isMacOutput, m.appIsPlaying, !m.nothingPlaying {
            // Where the app plays now: tinted. After the jump it drains back to dots.
            let drain = step == .jump ? pose.drain : 1
            StagePathView(path: d.path, style: .tube, colors: (accent, d.accent), tintFill: 1, tintOpacity: drain,
                          dottedMix: 1 - drain, opacity: restDim)
                .animation(reduceMotion && step == .jump ? .easeOut(duration: JumpTiming.reduceMotionFade) : nil, value: step)
        } else {
            let previewing = hovered == d.id && step == .chooseDestination && !d.isMacOutput
            StagePathView(path: d.path, style: previewing ? .flowing : .dotted,
                          opacity: m.nothingPlaying ? 0.4 : restDim)
        }
    }

    private func deviceCard(_ d: StageDevice, index: Int, model m: OnboardingStageModel, shown: Bool,
                            pose: JumpPose, restDim: Double) -> some View {
        let isDest = d.id == m.destination?.id
        let receiving = isDest && step == .jump
        let selectable = step == .chooseDestination && !d.isMacOutput && !coordinator.isStartingRoute && !m.nothingPlaying
        let macHasSound = d.isMacOutput && m.appIsPlaying && !(step == .jump && pose.drain < 0.5)
        let caption: String = {
            if d.isMacOutput {
                if step == .jump, pose.arrived { return "Everything else" }
                return macHasSound && !m.nothingPlaying ? "Playing now" : ""
            }
            if receiving, pose.arrived, let app = m.app { return app.name }
            return ""
        }()
        return StageDeviceCard(
            device: d, shown: shown, index: index, selectable: selectable, inert: m.nothingPlaying,
            chosen: isDest && step == .chooseDestination,
            previewed: hovered == d.id,
            dim: isDest ? 1 : restDim,
            backlight: receiving ? pose.bloom : (macHasSound && !m.nothingPlaying ? 0.3 : 0),
            glint: receiving ? pose.glint : -1,
            squash: receiving && !reduceMotion ? pose.squash : 0,
            caption: caption,
            landedToken: isDest ? landedToken : 0,
            appearedToken: appeared[d.id] ?? 0,
            playsArriveCue: true,
            onHover: { h in
                if h { hovered = d.id; cues.prepareArrival(on: d.device) } else if hovered == d.id { hovered = nil }
            },
            onPick: {
                cues.play(.latchOn)
                coordinator.confirmDestination(d.id)
            })
    }

    private var slotCard: some View {
        Radius.shape(Radius.card)
            .strokeBorder(StagePalette.dot, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            .overlay {
                Text("Connect headphones or a speaker. It’ll appear here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Spacing.s)
            }
            .frame(width: StageLayout.card.width, height: StageLayout.card.height)
    }

    private func slotY(_ m: OnboardingStageModel) -> CGFloat { StageLayout.cardRows(count: 2)[1] }

    private func pulseBead(_ path: StagePath, accent: Color, start: Date, now: Date) -> some View {
        let u = now.timeIntervalSince(start) / path.travelTime
        let p = CubicBezierEase.signal(u)
        return Circle()
            .fill(.white)
            .overlay(Circle().strokeBorder(accent, lineWidth: 1.5))
            .frame(width: 8, height: 8)
            .opacity(u > 0 && u < 1 ? sin(.pi * u) : 0)
            .position(path.point(at: p))
            .accessibilityHidden(true)
    }

    // MARK: Titles

    private func titles(_ m: OnboardingStageModel, pose: JumpPose, deniedGranted: Bool) -> some View {
        let t = title(m, pose: pose, deniedGranted: deniedGranted)
        return VStack(spacing: Spacing.xs) {
            Text(t.text)
                .font(.onboardingTitle.weight(.semibold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if let sub = t.sub {
                Text(sub)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Spacing.xxl)
        .opacity(t.shown ? 1 : 0)
        .id(t.key)
        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: reduceMotion ? 0 : 4)),
                                removal: .opacity.combined(with: .offset(y: reduceMotion ? 0 : -4))))
        .animation(Motion.fade.animation, value: t.key)
        .animation(Motion.fade.animation, value: t.shown)
        .accessibilityElement(children: .combine)
    }

    private struct Title { var key: String; var text: String; var sub: String?; var shown: Bool }

    private func title(_ m: OnboardingStageModel, pose: JumpPose, deniedGranted: Bool) -> Title {
        let app = m.app?.name ?? "It"
        let dest = m.destination?.name ?? "there"
        var t: Title
        switch step {
        case .preflight, .complete, .livesHere:
            t = Title(key: "none", text: " ", shown: false)
        case .somethingPlaying:
            t = m.nothingPlaying
                ? Title(key: "nothing", text: "Play something.", sub: "Start any app’s sound and it shows up here.", shown: nothingStage >= 2)
                : Title(key: "playing", text: "\(app) is playing.", shown: arriveStage >= 2)
        case .chooseDestination:
            t = Title(key: "pick-\(app)", text: "Where should \(app) play?", sub: "Everything else stays where it is.",
                      shown: arriveStage >= 2)
        case .askPermission:
            t = Title(key: "ask", text: "One permission.",
                      sub: "macOS will ask to allow System Audio Recording\u{00A0}— only to move \(app)’s sound, never saved.",
                      shown: frameStage >= 2 || coordinator.isResumed)
        case .awaitingPermission:
            t = Title(key: "wait", text: " ", shown: false)   // the copy moves to the bottom edge
        case .permissionDenied:
            t = deniedGranted ? Title(key: "granted", text: "Allowed.", shown: true)
                : Title(key: "denied", text: "macOS said no — easy to fix.", shown: true)
        case .jump:
            let landed = reduceMotion ? rmPingLanded : pose.showsTitle
            switch coordinator.jumpAudio {
            case .playing: t = Title(key: "hear", text: "Hear that?", sub: "\(app) now plays on \(dest).", shown: landed)
            case .silent: t = Title(key: "press-play", text: "Press play to hear it.", sub: "\(app) will play on \(dest).", shown: landed)
            case .waiting: t = Title(key: "jumping", text: " ", shown: false)
            }
        }
        if let error = coordinator.errorMessage { t.sub = error; t.shown = true }
        return t
    }

    // MARK: Lock

    private func lockPhase(deniedGranted: Bool) -> StageLockView.Phase? {
        switch step {
        case .askPermission: .blocked
        case .awaitingPermission: .asking
        case .permissionDenied: deniedGranted ? .warmed : .denied
        case .jump where coordinator.jumpFollowsLock: .unlocking
        default: nil
        }
    }

    // MARK: Jump pose

    private func jumpPose(_ m: OnboardingStageModel, now: Date) -> JumpPose {
        guard step == .jump else { return .before }
        if coordinator.isResumed || reduceMotion { return .after }
        guard let start = jumpStart else { return coordinator.jumpFollowsLock ? .before : JumpPose.at(JumpTiming.leave, travel: 0.3) }
        let travel = m.destination?.path.travelTime ?? 0.3
        let offset = coordinator.jumpFollowsLock ? 0 : JumpTiming.leave
        return JumpPose.at(now.timeIntervalSince(start) + offset, travel: travel)
    }

    // MARK: Effects

    private func entranceKey(_ m: OnboardingStageModel) -> String {
        if m.nothingPlaying { return "nothing" }
        return "arrive-\(m.app?.id ?? "")-\(step == .preflight)"
    }

    /// Runs the scene's entrance stages (a single integer per scene, from its TIMING table).
    private func playEntrance(_ m: OnboardingStageModel) async {
        let skip = reduceMotion || coordinator.isResumed || [.askPermission, .awaitingPermission, .permissionDenied, .jump].contains(step)
        if m.nothingPlaying {
            await runStages(NothingTiming.all, skip: skip) { nothingStage = $0 }
            return
        }
        guard step != .preflight, m.app != nil else { arriveStage = 0; return }
        await runStages(ArriveTiming.all, skip: skip) { arriveStage = $0 }
        if !skip, step == .chooseDestination, m.appIsPlaying, m.mac != nil {
            pulseStart = .now
            try? await Task.sleep(for: .seconds(m.mac?.path.travelTime ?? 0.3))
            pulseStart = nil
        }
    }

    private func runStages(_ times: [Double], skip: Bool, set: (Int) -> Void) async {
        if skip { set(times.count); return }
        set(0)
        let start = ContinuousClock.now
        for (i, at) in times.enumerated() {
            try? await Task.sleep(until: start + .milliseconds(Int(at * 1000)), clock: .continuous)
            guard !Task.isCancelled else { return }
            set(i + 1)
        }
    }

    private func stepEffects(_ m: OnboardingStageModel) async {
        waitHint = false
        switch step {
        case .askPermission:
            await runStages(FrameTiming.all, skip: reduceMotion || coordinator.isResumed) { frameStage = $0 }
        case .awaitingPermission:
            frameStage = FrameTiming.all.count
            try? await Task.sleep(for: FrameTiming.waitHintAfter)
            if !Task.isCancelled { waitHint = true }
        case .permissionDenied:
            frameStage = FrameTiming.all.count
        case .jump:
            frameStage = FrameTiming.all.count
            await playJump(m)
        default:
            break
        }
    }

    /// Schedules the jump's sounds against its timeline (sound is attached to the real event:
    /// entering `.jump`). The ping of the whoosh and the device's landing chime share the arrival frame.
    private func playJump(_ m: OnboardingStageModel) async {
        guard !coordinator.isResumed, let dest = m.destination else { jumpDone = true; return }
        let whooshes = !dest.isMacOutput
        let pan = { (x: CGFloat) -> Float in Float(x / StageLayout.size.width * 2 - 1) }
        let from = pan(StageLayout.source.x), to = pan(dest.cardFrame.midX)
        cues.prepareArrival(on: dest.device)
        if reduceMotion {
            // Sound isn't motion: the whoosh still plays; the copy lands on its ping.
            if whooshes { cues.whoosh(from: from, to: to) }
            try? await Task.sleep(for: .seconds(cues.whooshLanding))
            guard !Task.isCancelled else { return }
            rmPingLanded = true
            landedToken += 1
            if whooshes { cues.arrival(on: dest.device) }
            OnboardingStopwatch.shared.aha()
            return
        }
        let offset = coordinator.jumpFollowsLock ? 0 : JumpTiming.leave
        let arrive = JumpTiming.arrive(travel: dest.path.travelTime) - offset
        let whooshAt = max(0, arrive - cues.whooshLanding)
        jumpDone = false
        let start = ContinuousClock.now
        jumpStart = .now
        if whooshes {
            try? await Task.sleep(until: start + .milliseconds(Int(whooshAt * 1000)), clock: .continuous)
            guard !Task.isCancelled else { return }
            cues.whoosh(from: from, to: to)
        }
        try? await Task.sleep(until: start + .milliseconds(Int(arrive * 1000)), clock: .continuous)
        guard !Task.isCancelled else { return }
        landedToken += 1
        if whooshes { cues.arrival(on: dest.device) }
        OnboardingStopwatch.shared.aha()
        try? await Task.sleep(until: start + .milliseconds(Int((arrive + JumpTiming.settled) * 1000)), clock: .continuous)
        jumpDone = true
    }

    /// A device connected while onboarding is open: it drops in, with `arrive` (owner decision).
    private func devicesChanged(_ ids: [String]) {
        guard let known = knownDevices else { knownDevices = Set(ids); return }
        for id in ids where !known.contains(id) { appeared[id, default: 0] += 1 }
        knownDevices = known.union(ids)
    }
}

/// "In System Settings, turn this on": a picture of the one switch, which flips itself when
/// macOS reports access. States: off (grey track) · on (green, knob slides, `snap`).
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

/// The corner "Play sounds" toggle (UX_REVIEW §3).
private struct SoundToggle: View {
    @Environment(\.onboardingCues) private var cues
    @State private var muted = false

    var body: some View {
        Button {
            muted.toggle()
            cues.isMuted = muted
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
