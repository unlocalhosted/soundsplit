import AppKit
import QuartzCore
import SwiftUI

/// What the stage engine needs from the scene. Set from SwiftUI when the scene changes, never per frame.
struct OrbStageConfig: Equatable {
    struct Device: Equatable {
        let id: String
        let name: String
        let icon: Icon
        let accent: Color
        let x: CGFloat
        var shown: Bool
        var caption: String
    }

    struct App: Equatable {
        let id: String
        let name: String
        let voice: OnboardingMelody.Voice
        let icon: NSImage
        static func == (a: App, b: App) -> Bool { a.id == b.id && a.name == b.name && a.voice == b.voice }
    }

    var devices: [Device] = []
    var apps: [App] = []
    var appsShown = false
    /// Scenes 1–2: every app sits, tethered into one clump, on this device. Nil once split.
    var clumpDeviceID: String?
    /// Scene 3, after the split: any app can be carried to the other device.
    var interactive = false
    /// Devices and apps (not the lock) dim while macOS asks; the apps a little while they wait.
    var dim: Double = 1
    var appDim: Double = 1
    var reduceMotion = false
    var macRise: CGFloat = BarrierTiming.macRise
}

/// Events from the stage to the scene. All low frequency (state changes), except `heldPan`.
struct OrbStageEvents {
    var held: (_ app: String?) -> Void = { _ in }
    var heldPan: (_ voice: OnboardingMelody.Voice, _ pan: Float) -> Void = { _, _ in }
    /// The held app is over a device (snapped), or nil.
    var over: (_ device: String?) -> Void = { _ in }
    /// A whoosh should start now, travelling `fromX` → `toX` (its ping lands with the arrival).
    var whoosh: (_ fromX: CGFloat, _ toX: CGFloat) -> Void = { _, _ in }
    /// The tethered clump landed on a device (every voice moves there).
    var clumpLanded: (_ device: String, _ fromX: CGFloat) -> Void = { _, _ in }
    /// One app landed on a device (after the funnel ride, or a drop).
    var appLanded: (_ app: String, _ device: String, _ fromX: CGFloat) -> Void = { _, _, _ in }
}

/// The stage's live layer: one display-linked loop owns the app orbs, their tether, the funnel and
/// the devices' lean, glow and backlight. It writes Core Animation properties only (no SwiftUI
/// render per frame), integrates physics in 1/120 s substeps so it keeps real time when frames drop,
/// and sleeps when nothing moves or sounds and while the window is hidden.
@MainActor
final class OrbStageView: NSView {
    var events = OrbStageEvents()
    /// The melody's level source (one voice, or all), 0…1.
    var level: (OnboardingMelody.Voice?) -> Double = { _ in 0 }
    var isMelodyPlaying: () -> Bool = { false }
    /// Snapshot runs render in a window nobody sees: keep animating as if it were visible.
    static var animatesWhenOccluded = false

    private(set) var config = OrbStageConfig()
    private let backHost = LayerHostView()
    private let orbHost = LayerHostView()
    private let funnel = FunnelLayers()
    private let tether = CALayer()
    private var holders: [String: DeviceHolder] = [:]
    private var glows: [String: CAGradientLayer] = [:]
    private var orbs: [String: Orb] = [:]
    private var order: [String] = []
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    private var lastLevelSend: CFTimeInterval = 0
    private var smoothed: [Double] = [0, 0, 0]

    /// One app orb's motion state (prototype `o`, per app).
    private final class Orb {
        let layers: AppOrbLayers
        let app: OrbStageConfig.App
        var x: CGFloat = 0, y: CGFloat = 0, vx: CGFloat = 0, vy: CGFloat = 0
        var lift = 0.0, liftV = 0.0, sq = 0.0, sqV = 0.0
        var appearAt: CFTimeInterval?
        var alpha = 0.0
        var device: String?
        var ride: (sampler: StagePathSampler, device: String, start: CFTimeInterval, landed: Bool)?
        var drop: (device: String, from: CGPoint, start: CFTimeInterval, landed: Bool)?
        var volume: (from: Double, to: Double, start: CFTimeInterval)?
        var shownVolume: Double?
        let accessibility = OrbAccessibilityElement()
        init(app: OrbStageConfig.App, layers: AppOrbLayers) { self.app = app; self.layers = layers }
    }

    // The clump (scenes 1–2): one body, so the limitation is felt.
    private var tethered = true
    private var cx: CGFloat = 0, cy: CGFloat = 0, cvx: CGFloat = 0, cvy: CGFloat = 0
    private var clumpSq = 0.0, clumpSqV = 0.0
    private var clumpFlight: (to: String, from: CGPoint, start: CFTimeInterval, landed: Bool)?
    private var clumpTarget: CGPoint?
    private var tetherAlpha = 0.0
    private var placed = false

    // Carry (scene 3)
    private var held: String?
    private var pointer = CGPoint.zero, grabOffset = CGPoint.zero
    private var snapped: String?
    private var hovered: String?
    private var script: (from: CGPoint, to: CGPoint, start: CFTimeInterval, duration: Double)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        addSubview(backHost)
        addSubview(orbHost)
        backHost.root.addSublayer(funnel.root)
        tether.actions = AppOrbLayers.noActions
        tether.cornerRadius = 32
        tether.borderWidth = 0.5
        tether.opacity = 0
        orbHost.root.addSublayer(tether)
        setAccessibilityElement(false)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func layout() {
        super.layout()
        backHost.frame = bounds
        orbHost.frame = bounds
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        for orb in orbs.values { orb.layers.applyAppearance(effectiveAppearance) }
        for (id, glow) in glows { colorGlow(glow, id: id) }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            tether.backgroundColor = NSColor(StagePalette.tether).cgColor
            tether.borderColor = NSColor(StagePalette.tetherRim).cgColor
        }
        if funnel.root.opacity > 0 { buildFunnel() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
        if window != nil, link == nil {
            let link = displayLink(target: self, selector: #selector(frame(_:)))
            link.add(to: .main, forMode: .common)
            link.isPaused = true
            self.link = link
            NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        if window == nil { link?.invalidate(); link = nil }
        kick()
    }

    @objc private func occlusionChanged() { kick() }

    // MARK: Configuration

    func apply(_ new: OrbStageConfig) {
        let old = config
        config = new
        syncDevices(old: old)
        syncApps(old: old)
        if new.clumpDeviceID != old.clumpDeviceID, let to = new.clumpDeviceID {
            if !placed || old.clumpDeviceID == nil {
                if let a = anchor(for: to) { cx = a.x; cy = a.y }
            } else {
                flyClump(to: to)
            }
        }
        placed = true
        if !new.interactive, held != nil { cancelCarry() }
        refreshAccessibility()
        kick()
    }

    /// Scene 3: the funnel appears (draws itself on), or is shown already drawn.
    func showFunnel(animated: Bool) {
        buildFunnel()
        funnel.show(animated: animated, reduceMotion: config.reduceMotion, duration: SplitTiming.drawWave + SplitTiming.drawBranches)
    }

    func hideFunnel(duration: Double = 0.3) { funnel.hide(duration: duration) }

    /// Where the funnel forks (the lock sits there; scene 5's mark leaves from there).
    var funnelFork: CGPoint { StageGeometry.funnelFork }

    /// Scene 3: the clump lets go and rises into the funnel's mouth.
    func riseIntoFunnel() {
        guard tethered else { return }
        clumpTarget = StageGeometry.funnelMouth
        kick()
    }

    /// Scene 3: each app rides its branch to `placement[app]` (staggered), or, `animated: false`
    /// (resume, Reduce Motion), is simply there.
    func split(_ placement: [String: String], animated: Bool) {
        tethered = false
        clumpTarget = nil
        if !animated || config.reduceMotion { tetherAlpha = 0; tether.opacity = 0 }
        let start = CACurrentMediaTime()
        var stagger = 0
        var whooshed = Set<String>()
        for id in order {
            guard let orb = orbs[id], let device = placement[id] else { continue }
            if !animated || config.reduceMotion {
                orb.device = device
                if let rest = restPoint(for: id, device: device, in: placement) { orb.x = rest.x; orb.y = rest.y }
                orb.vx = 0; orb.vy = 0
                continue
            }
            let to = restPoint(for: id, device: device, in: placement) ?? CGPoint(x: orb.x, y: orb.y)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: orb.x, y: orb.y))
            path.addLine(to: StageGeometry.funnelMouth)
            path.addPath(StageGeometry.funnelPath(to: to))
            let begin = start + Double(stagger) * SplitTiming.rideStagger
            orb.ride = (StagePathSampler(path), device, begin, false)
            orb.device = device
            stagger += 1
            // One whoosh per branch, timed so its ping lands with the first arrival on it.
            if !whooshed.contains(device) {
                whooshed.insert(device)
                let land = begin + SplitTiming.rideDuration
                let fromX = StageGeometry.funnelFork.x
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, land - DropTiming.land - CACurrentMediaTime())) { [weak self] in
                    self?.events.whoosh(fromX, to.x)
                }
            }
        }
        if !animated || config.reduceMotion {
            for id in order { if let orb = orbs[id], let d = placement[id] { events.appLanded(id, d, orb.x) } }
        }
        kick()
    }

    /// Back to one clump on `device` (a replay of the barrier); not animated.
    func regroup(on device: String) {
        tethered = true
        clumpTarget = nil
        if let a = anchor(for: device) { cx = a.x; cy = a.y }
        for orb in orbs.values { orb.ride = nil; orb.drop = nil; orb.device = device }
        kick()
    }

    /// The per-app volume wheel: shown on `app`, turning to `volume` (nil hides it).
    func setVolume(_ app: String, to volume: Double?, animated: Bool) {
        guard let orb = orbs[app] else { return }
        guard let volume else { orb.volume = nil; orb.shownVolume = nil; orb.layers.setWheel(nil); orb.layers.setLabel(orb.app.name); return }
        let from = orb.shownVolume ?? 1
        if animated, !config.reduceMotion {
            orb.volume = (from, volume, CACurrentMediaTime())
        } else {
            orb.shownVolume = volume
        }
        kick()
    }

    // MARK: Devices

    private func anchor(for id: String?) -> CGPoint? {
        guard let d = config.devices.first(where: { $0.id == id }) else { return nil }
        return StageGeometry.anchor(x: d.x)
    }

    private func syncDevices(old: OrbStageConfig) {
        let ids = Set(config.devices.map(\.id))
        for (id, holder) in holders where !ids.contains(id) {
            holder.removeFromSuperview()
            holders[id] = nil
            glows[id]?.removeFromSuperlayer()
            glows[id] = nil
        }
        for d in config.devices {
            let holder: DeviceHolder
            if let existing = holders[d.id] {
                holder = existing
            } else {
                holder = DeviceHolder(device: d)
                holder.x = d.x
                holders[d.id] = holder
                addSubview(holder, positioned: .below, relativeTo: orbHost)
                let glow = CAGradientLayer()
                glow.type = .radial
                glow.startPoint = CGPoint(x: 0.5, y: 0.5)
                glow.endPoint = CGPoint(x: 1, y: 1)
                glow.bounds = CGRect(x: 0, y: 0, width: 150, height: 120)
                glow.actions = AppOrbLayers.noActions
                glow.opacity = 0
                backHost.root.addSublayer(glow)
                glows[d.id] = glow
                colorGlow(glow, id: d.id)
                // Headphones that connect while the stage is up drop in with `arrive`.
                if old.devices.contains(where: \.shown), d.shown {
                    holder.motion.send(.appeared, reduceMotion: config.reduceMotion, playsCue: true)
                }
            }
            holder.update(d)
            holder.targetX = d.x
            if d.shown != holder.isShown {
                let rise = config.reduceMotion ? 0 : config.macRise
                holder.setShown(d.shown, rise: rise, delay: 0, reduceMotion: config.reduceMotion)
            }
            if config.reduceMotion { holder.x = d.x }
        }
    }

    private func colorGlow(_ glow: CAGradientLayer, id: String) {
        guard let d = config.devices.first(where: { $0.id == id }) else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let c = NSColor(d.accent)
            glow.colors = [c.withAlphaComponent(0.55).cgColor, c.withAlphaComponent(0).cgColor]
        }
    }

    private func buildFunnel() {
        let targets = config.devices.map { StageGeometry.anchor(x: $0.x) }
        funnel.build(targets: targets, appearance: effectiveAppearance)
    }

    // MARK: Apps

    private func syncApps(old: OrbStageConfig) {
        let ids = config.apps.map(\.id)
        for (id, orb) in orbs where !ids.contains(id) {
            orb.layers.root.removeFromSuperlayer()
            orbs[id] = nil
        }
        order = ids
        let scale = window?.backingScaleFactor ?? 2
        for (i, app) in config.apps.enumerated() where orbs[app.id] == nil {
            let layers = AppOrbLayers(icon: app.icon, name: app.name, scale: scale)
            layers.applyAppearance(effectiveAppearance)
            layers.root.opacity = 0
            orbHost.root.addSublayer(layers.root)
            let orb = Orb(app: app, layers: layers)
            orb.device = config.clumpDeviceID
            let a = anchor(for: config.clumpDeviceID) ?? CGPoint(x: 320, y: 240)
            let off = StageGeometry.clumpOffset(i, of: config.apps.count)
            orb.x = a.x + off.x; orb.y = a.y + off.y
            orb.accessibility.stage = self
            orb.accessibility.appID = app.id
            orbs[app.id] = orb
        }
        if config.appsShown, !old.appsShown {
            let now = CACurrentMediaTime()
            for (i, id) in order.enumerated() { orbs[id]?.appearAt = now + (config.reduceMotion ? 0 : Double(i) * BarrierTiming.appStagger) }
        }
        if !config.appsShown { for orb in orbs.values { orb.appearAt = nil } }
    }

    /// Where an app rests: in the clump, or side by side with the others on its device.
    private func restPoint(for id: String, device: String?, in placement: [String: String]? = nil) -> CGPoint? {
        guard let a = anchor(for: device) else { return nil }
        let together = order.filter { other in (placement?[other] ?? orbs[other]?.device) == device }
        let k = together.firstIndex(of: id) ?? 0
        let off = StageGeometry.spreadOffset(k, of: together.count)
        return CGPoint(x: a.x + off.x, y: a.y + off.y)
    }

    // MARK: Loop

    private func kick() {
        guard let link else { return }
        let visible = (window?.occlusionState.contains(.visible) ?? false) || (Self.animatesWhenOccluded && window != nil)
        link.isPaused = !visible
        if !visible { lastFrame = 0 }
    }

    @objc private func frame(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = min(0.1, lastFrame == 0 ? 1.0 / 60 : now - lastFrame)
        lastFrame = now
        let steps = max(1, Int((dt / CarryPhysics.substep).rounded(.up)))
        let h = dt / Double(steps)
        let reduce = config.reduceMotion
        var moving = false

        if let sc = script {
            let u = min(1, (now - sc.start) / sc.duration)
            let e = u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2
            pointer = CGPoint(x: sc.from.x + (sc.to.x - sc.from.x) * e, y: sc.from.y + (sc.to.y - sc.from.y) * e - sin(.pi * u) * 40)
            if u >= 1 { script = nil; release() }
        }

        // Levels: MeterTiming (60 ms attack, 300 ms release) on the real envelope, per voice.
        for v in OnboardingMelody.Voice.allCases {
            smoothed[v.rawValue] = MeterTiming.smoothed(smoothed[v.rawValue], toward: level(v), elapsed: dt)
        }

        // The clump: one body, flying as one when macOS's one choice is flipped.
        if let f = clumpFlight {
            let t = now - f.start
            let a = anchor(for: f.to) ?? CGPoint(x: cx, y: cy)
            if reduce {
                cx = a.x; cy = a.y
            } else {
                let p = CubicBezierEase.flight(t / FlipTiming.flight)
                let up = FlipTiming.flight * 0.45
                let hop: CGFloat = t < up ? -FlipTiming.hop * CGFloat(CubicBezierEase.easeOut(t / up))
                    : -FlipTiming.hop * (1 - CGFloat(CubicBezierEase.easeIn((t - up) / (FlipTiming.flight - up))))
                cx = f.from.x + (a.x - f.from.x) * p
                cy = f.from.y + (a.y - f.from.y) * p + (t < FlipTiming.flight ? hop : 0)
            }
            cvx = 0; cvy = 0
            if !f.landed, t >= (reduce ? DropTiming.reduceMotionFade / 2 : FlipTiming.flight) {
                clumpFlight?.landed = true
                clumpSq = reduce ? 0 : 1; clumpSqV = 0
                for orb in orbs.values { orb.device = f.to }
                land(on: f.to, fromX: f.from.x)
                events.clumpLanded(f.to, f.from.x)
                clumpFlight = nil
            }
            moving = true
        } else if tethered {
            let target = clumpTarget ?? anchor(for: config.clumpDeviceID) ?? CGPoint(x: cx, y: cy)
            if reduce { cx = target.x; cy = target.y } else {
                for _ in 0..<steps {
                    cvx += CGFloat((-CarryPhysics.restStiffness * Double(cx - target.x) - CarryPhysics.restDamping * Double(cvx)) / CarryPhysics.mass * h)
                    cvy += CGFloat((-CarryPhysics.restStiffness * Double(cy - target.y) - CarryPhysics.restDamping * Double(cvy)) / CarryPhysics.mass * h)
                    cx += cvx * CGFloat(h); cy += cvy * CGFloat(h)
                }
            }
            if hypot(cvx, cvy) > 0.5 || hypot(cx - target.x, cy - target.y) > 0.3 { moving = true }
        }
        for _ in 0..<steps { clumpSqV += (-420 * clumpSq - 16 * clumpSqV) * h; clumpSq += clumpSqV * h }
        if abs(clumpSqV) > 0.01 { moving = true }

        for (i, id) in order.enumerated() {
            guard let orb = orbs[id] else { continue }
            if step(orb, index: i, now: now, dt: dt, steps: steps, h: h, reduce: reduce) { moving = true }
            write(orb, reduce: reduce)
        }
        writeTether(dt: dt)
        writeDevices(now: now, reduce: reduce)
        if holders.values.contains(where: \.isAnimating) { moving = true }

        let sounding = isMelodyPlaying() || smoothed.contains { $0 > 0.002 }
        if !moving && !sounding {
            link.isPaused = true
            lastFrame = 0
        } else {
            // Breathing alone needs no more than 30 fps; motion runs at 60 (physics substeps at 120 Hz).
            let range = moving ? CAFrameRateRange(minimum: 60, maximum: 120, preferred: 60) : CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
            if link.preferredFrameRateRange != range { link.preferredFrameRateRange = range }
        }
    }

    /// Advances one orb. Returns whether it is still moving.
    private func step(_ orb: Orb, index: Int, now: CFTimeInterval, dt: Double, steps: Int, h: Double, reduce: Bool) -> Bool {
        var moving = false
        // Entrance: pops in (bounce) with the clump's stagger.
        let shownTarget = config.appsShown && (orb.appearAt.map { now >= $0 } ?? false) ? 1.0 : 0.0
        let alphaBefore = orb.alpha
        orb.alpha += (shownTarget - orb.alpha) * (1 - exp(-dt / (reduce ? 0.07 : 0.05)))
        if abs(orb.alpha - alphaBefore) > 0.001 { moving = true }

        if let r = orb.ride {
            let t = now - r.start
            if t >= 0 {
                let u = t / SplitTiming.rideDuration
                let p = reduce ? 1 : CubicBezierEase.ride(u)
                let pt = r.sampler.point(at: p)
                orb.vx = (pt.x - orb.x) / CGFloat(max(dt, 1e-3)); orb.vy = (pt.y - orb.y) / CGFloat(max(dt, 1e-3))
                orb.x = pt.x; orb.y = pt.y
                if u >= 1, !r.landed {
                    orb.ride = nil
                    orb.vx = 0; orb.vy = 0
                    orb.sq = 1; orb.sqV = 0
                    land(on: r.device, fromX: StageGeometry.funnelFork.x)
                    events.appLanded(orb.app.id, r.device, StageGeometry.funnelFork.x)
                }
            } else if tethered == false {
                // Waiting its turn at the funnel's mouth.
                let mouth = StageGeometry.funnelMouth
                let off = StageGeometry.clumpOffset(index, of: order.count)
                orb.x += (mouth.x + off.x - orb.x) * 0.2; orb.y += (mouth.y + off.y - orb.y) * 0.2
            }
            moving = true
        } else if let d = orb.drop {
            let t = now - d.start
            let a = restPoint(for: orb.app.id, device: d.device) ?? CGPoint(x: orb.x, y: orb.y)
            if reduce {
                orb.x = a.x; orb.y = a.y
            } else {
                let p = CubicBezierEase.flight(t / DropTiming.land)
                let hop: CGFloat = t < DropTiming.hopUp
                    ? -DropTiming.hop * CGFloat(CubicBezierEase.easeOut(t / DropTiming.hopUp))
                    : -DropTiming.hop * (1 - CGFloat(CubicBezierEase.easeIn((t - DropTiming.hopUp) / DropTiming.hopDown)))
                orb.x = d.from.x + (a.x - d.from.x) * p
                orb.y = d.from.y + (a.y - d.from.y) * p + (t < DropTiming.land ? hop : 0)
            }
            orb.vx = 0; orb.vy = 0
            if !d.landed, t >= DropTiming.land {
                orb.drop?.landed = true
                orb.sq = reduce ? 0 : 1; orb.sqV = 0
                land(on: d.device, fromX: d.from.x)
                events.appLanded(orb.app.id, d.device, d.from.x)
            }
            if t >= DropTiming.settled { orb.drop = nil }
            moving = true
        } else if tethered {
            let off = StageGeometry.clumpOffset(index, of: order.count)
            orb.x = cx + off.x; orb.y = cy + off.y
            orb.vx = cvx; orb.vy = cvy
            orb.sq = clumpSq
        } else {
            var target = restPoint(for: orb.app.id, device: orb.device) ?? CGPoint(x: orb.x, y: orb.y)
            let isHeld = held == orb.app.id
            if isHeld {
                target = CGPoint(x: pointer.x - grabOffset.x, y: pointer.y - grabOffset.y)
                if let near = nearestDevice(to: target) {
                    if near.distance < CarryPhysics.snapRadius {
                        let pull = CarryPhysics.pull * pow(1 - Double(near.distance / CarryPhysics.snapRadius), 2)
                        target = CGPoint(x: target.x + (near.anchor.x - target.x) * pull, y: target.y + (near.anchor.y - target.y) * pull)
                    }
                    let now = near.distance < CarryPhysics.snapRadius * CarryPhysics.snapCore ? near.id : nil
                    if now != snapped { setSnapped(now) }
                }
                events.heldPan(orb.app.voice, StageGeometry.pan(orb.x))
            }
            if reduce && isHeld { orb.x = target.x; orb.y = target.y } else {
                let k = isHeld ? CarryPhysics.stiffness : CarryPhysics.restStiffness
                let c = isHeld ? CarryPhysics.damping : CarryPhysics.restDamping
                for _ in 0..<steps {
                    orb.vx += CGFloat((-k * Double(orb.x - target.x) - c * Double(orb.vx)) / CarryPhysics.mass * h)
                    orb.vy += CGFloat((-k * Double(orb.y - target.y) - c * Double(orb.vy)) / CarryPhysics.mass * h)
                    orb.x += orb.vx * CGFloat(h); orb.y += orb.vy * CGFloat(h)
                }
            }
            if isHeld || hypot(orb.vx, orb.vy) > 0.5 || hypot(orb.x - target.x, orb.y - target.y) > 0.3 { moving = true }
        }
        let liftTarget: Double = held == orb.app.id ? 1 : 0
        for _ in 0..<steps {
            orb.liftV += (-180 * (orb.lift - liftTarget) - 18 * orb.liftV) * h; orb.lift += orb.liftV * h
            if !tethered { orb.sqV += (-420 * orb.sq - 16 * orb.sqV) * h; orb.sq += orb.sqV * h }
        }
        if abs(orb.liftV) > 0.01 || abs(orb.sqV) > 0.01 { moving = true }
        if let v = orb.volume {
            let u = min(1, (now - v.start) / SplitTiming.volumeTurn)
            let e = u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2
            orb.shownVolume = v.from + (v.to - v.from) * e
            if u >= 1 { orb.volume = nil }
            moving = true
        }
        return moving
    }

    private func write(_ orb: Orb, reduce: Bool) {
        let speed = Double(hypot(orb.vx, orb.vy))
        let st = reduce ? 0 : min(CarryPhysics.stretch, speed / 2600)
        let angle = atan2(Double(orb.vy), Double(orb.vx))
        let breath = 1 + CarryPhysics.breath * smoothed[orb.app.voice.rawValue]
        let squash = reduce ? 0 : orb.sq * CarryPhysics.squash
        let liftPx = reduce ? 0 : CGFloat(orb.lift) * CarryPhysics.lift
        let pop = reduce ? 1 : 0.4 + 0.6 * orb.alpha
        var t = CATransform3DMakeRotation(angle, 0, 0, 1)
        t = CATransform3DScale(t, 1 + st, 1 - st * 0.6, 1)
        t = CATransform3DRotate(t, -angle, 0, 0, 1)
        t = CATransform3DScale(t, (1 + squash) * breath * pop, (1 - squash) * breath * pop, 1)
        orb.layers.root.position = CGPoint(x: orb.x, y: orb.y - liftPx)
        orb.layers.root.transform = t
        orb.layers.root.opacity = Float(orb.alpha * config.appDim * config.dim)
        orb.layers.setLabelShown(!tethered && orb.ride == nil)
        if let v = orb.shownVolume {
            orb.layers.setWheel(v)
            orb.layers.setLabel("\(orb.app.name) \(Int((v * 100).rounded()))%")
        }
        orb.accessibility.position = CGPoint(x: orb.x, y: orb.y)
    }

    private func writeTether(dt: Double) {
        let target = tethered && config.appsShown && clumpTarget == nil ? 1.0 : 0.0
        tetherAlpha += (target - tetherAlpha) * (1 - exp(-dt / 0.12))
        let squash = config.reduceMotion ? 0 : clumpSq * CarryPhysics.squash
        tether.bounds = CGRect(x: 0, y: 0, width: 124, height: 64)
        tether.position = CGPoint(x: cx, y: cy - 2)
        tether.transform = CATransform3DMakeScale(1 + squash, 1 - squash, 1)
        let shownApps = orbs.values.map(\.alpha).max() ?? 0
        tether.opacity = Float(tetherAlpha * shownApps * config.dim)
    }

    private func writeDevices(now: CFTimeInterval, reduce: Bool) {
        let sendLevels = now - lastLevelSend > 1.0 / 15
        if sendLevels { lastLevelSend = now }
        let heldOrb = held.flatMap { orbs[$0] }
        for d in config.devices {
            guard let holder = holders[d.id], let glow = glows[d.id] else { continue }
            holder.step(now: now)
            let a = StageGeometry.anchor(x: holder.x)
            var prox: CGFloat = 0
            var lean: CGFloat = 0
            if let o = heldOrb {
                let distance = hypot(o.x - a.x, o.y - a.y)
                prox = max(0, min(1, 1 - distance / CarryPhysics.snapRadius))
                lean = reduce ? 0 : max(-1, min(1, (o.x - holder.x) / CarryPhysics.snapRadius)) * CGFloat(CarryPhysics.leanDegrees) * prox
            }
            holder.pose(lean: Double(lean), lift: reduce ? 0 : Double(prox) * 3, prox: Double(prox), dim: config.dim)
            glow.position = CGPoint(x: holder.x, y: StageGeometry.deviceY + 4)
            glow.opacity = Float(Double(prox) * CarryPhysics.glow + (snapped == d.id ? 0.2 : 0)) * Float(holder.alpha)
            // The device playing a voice glows with it (its glass backlight follows that voice's level).
            guard sendLevels else { continue }
            let playing = orbs.values.filter { $0.device == d.id && $0.ride == nil && held != $0.app.id && $0.alpha > 0.5 }
                .map { smoothed[$0.app.voice.rawValue] * ($0.shownVolume ?? 1) }.max() ?? 0
            holder.sendLevel(playing, reduceMotion: reduce)
        }
    }

    private func land(on device: String, fromX: CGFloat) {
        guard let holder = holders[device] else { return }
        if config.reduceMotion {
            // Reduce Motion: no receive motion, glint or fill sweep; the device's backlight simply
            // follows the voice now playing on it (the level feed below).
        } else {
            holder.motion.send(.soundLanded(from: fromX <= holder.x ? .leading : .trailing), reduceMotion: false)
        }
    }

    private func flyClump(to device: String) {
        clumpFlight = (device, CGPoint(x: cx, y: cy), CACurrentMediaTime(), false)
        if config.reduceMotion { crossfadeApps() }
        if let a = anchor(for: device) { events.whoosh(cx, a.x) }
        kick()
    }

    /// Reduce Motion: the apps crossfade out at the source and in at the destination (200 ms).
    private func crossfadeApps() {
        for orb in orbs.values {
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [1, 0, 1]
            fade.keyTimes = [0, 0.5, 1]
            fade.duration = DropTiming.reduceMotionFade
            orb.layers.root.add(fade, forKey: "rmMove")
        }
    }

    private func nearestDevice(to p: CGPoint) -> (id: String, anchor: CGPoint, distance: CGFloat)? {
        config.devices.filter(\.shown).map { d -> (String, CGPoint, CGFloat) in
            let a = StageGeometry.anchor(x: d.x)
            return (d.id, a, hypot(p.x - a.x, p.y - a.y))
        }.min { $0.2 < $1.2 }.map { (id: $0.0, anchor: $0.1, distance: $0.2) }
    }

    private func setSnapped(_ id: String?) {
        if let old = snapped, old != id { holders[old]?.motion.setTinted(false) }
        snapped = id
        if let id {
            holders[id]?.motion.setTinted(true)
            // The magnetic snap is felt, not heard: Force Touch alignment haptic.
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        events.over(id)
    }

    // MARK: Carry one app (scene 3)

    private func orb(at p: CGPoint) -> Orb? {
        guard config.interactive else { return nil }
        return order.compactMap { orbs[$0] }.first { $0.alpha > 0.5 && $0.ride == nil && hypot(p.x - $0.x, p.y - $0.y) <= AppOrbLayers.size / 2 + 6 }
    }

    private func grab(_ orb: Orb, at p: CGPoint) {
        orb.drop = nil
        held = orb.app.id
        pointer = p
        grabOffset = CGPoint(x: p.x - orb.x, y: p.y - orb.y)
        snapped = orb.device
        orb.sq = 1; orb.sqV = 0
        events.held(orb.app.id)
        NSCursor.closedHand.set()
        kick()
    }

    private func release() {
        guard let id = held, let orb = orbs[id] else { return }
        let target = snapped
        held = nil
        events.held(nil)
        events.over(nil)
        if let old = snapped, old != target { holders[old]?.motion.setTinted(false) }
        snapped = nil
        if let target, target != orb.device {
            let from = CGPoint(x: orb.x, y: orb.y - CGFloat(orb.lift) * CarryPhysics.lift)
            orb.device = target
            orb.drop = (target, from, CACurrentMediaTime(), false)
            if config.reduceMotion {
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [1, 0, 1]
                fade.keyTimes = [0, 0.5, 1]
                fade.duration = DropTiming.reduceMotionFade
                orb.layers.root.add(fade, forKey: "rmDrop")
            }
            if let a = anchor(for: target) { events.whoosh(from.x, a.x) }
        } else {
            if let t = target { holders[t]?.motion.setTinted(false) }
            orb.sq = 0.9; orb.sqV = 0   // back home: one happy bounce; the sound didn't move, so no cue
        }
        refreshAccessibility()
        kick()
    }

    private func cancelCarry() {
        held = nil
        if let old = snapped { holders[old]?.motion.setTinted(false) }
        snapped = nil
        events.held(nil)
        events.over(nil)
    }

    /// The preview's scripted drag: picks `app` up and carries it to `device` (1.2 s), then lets go.
    func simulateDrag(app: String, to device: String) {
        guard config.interactive, let orb = orbs[app], let a = anchor(for: device) else { return }
        grab(orb, at: CGPoint(x: orb.x, y: orb.y))
        script = (CGPoint(x: orb.x, y: orb.y), CGPoint(x: a.x + 6, y: a.y + 4), CACurrentMediaTime(), 1.2)
        kick()
    }

    /// VoiceOver and the preview: sends one app to the other device, the way a drop would.
    func moveApp(_ id: String) {
        guard config.interactive, let orb = orbs[id], orb.ride == nil, orb.drop == nil else { return }
        guard let other = config.devices.first(where: { $0.id != orb.device && $0.shown })?.id else { return }
        let from = CGPoint(x: orb.x, y: orb.y)
        orb.device = other
        orb.drop = (other, from, CACurrentMediaTime(), false)
        if let a = anchor(for: other) { events.whoosh(from.x, a.x) }
        refreshAccessibility()
        kick()
    }

    // MARK: Input

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func mouseDown(with event: NSEvent) {
        let p = point(event)
        guard let orb = orb(at: p) else { window?.performDrag(with: event); return }
        grab(orb, at: p)
    }

    override func mouseDragged(with event: NSEvent) {
        guard held != nil else { return }
        pointer = point(event)
    }

    override func mouseUp(with event: NSEvent) {
        guard held != nil else { return }
        release()
        updateHover(point(event))
    }

    override func mouseMoved(with event: NSEvent) { updateHover(point(event)) }

    override func mouseExited(with event: NSEvent) {
        if let id = hovered { orbs[id]?.layers.setHovered(false); hovered = nil }
        if held == nil { NSCursor.arrow.set() }
    }

    private func updateHover(_ p: CGPoint) {
        guard held == nil else { return }
        let over = orb(at: p)?.app.id
        guard over != hovered else { return }
        if let id = hovered { orbs[id]?.layers.setHovered(false) }
        hovered = over
        if let id = over { orbs[id]?.layers.setHovered(true) }
        (over == nil ? NSCursor.arrow : NSCursor.openHand).set()
    }

    // MARK: Accessibility

    override func accessibilityChildren() -> [Any]? {
        order.compactMap { orbs[$0] }.filter { $0.alpha > 0.5 }.map(\.accessibility)
    }

    private func refreshAccessibility() {
        for orb in orbs.values {
            let device = config.devices.first { $0.id == orb.device }?.name ?? "this Mac"
            orb.accessibility.setAccessibilityLabel("\(orb.app.name), plays on \(device)")
            orb.accessibility.canMove = config.interactive
        }
    }

    /// A polite announcement for VoiceOver ("Zoom moved to your headphones.").
    func announce(_ text: String) {
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
}

// MARK: - Device holder

/// One device on stage: its real Glass icon (leaning via Core Animation, never a SwiftUI render)
/// and its generic name and caption underneath. Fades and rises in.
@MainActor
final class DeviceHolder: NSView {
    static let width: CGFloat = 176
    static let height: CGFloat = 96 + 6 + 32

    let motion: GlassMotion
    private let lean = NSView()
    private let icon: NSHostingView<DeviceIconContent>
    private let label: NSHostingView<DeviceLabelContent>
    private var device: OrbStageConfig.Device
    private var emphasized = false

    var x: CGFloat = 0
    var targetX: CGFloat = 0
    private var vxSpring: CGFloat = 0
    private(set) var isShown = false
    private(set) var alpha: Double = 0
    private var rise: CGFloat = 0
    private var appear: (from: Double, to: Double, riseFrom: CGFloat, start: CFTimeInterval, delay: Double, duration: Double, spring: Bool)?
    private var dim = 1.0

    init(device: OrbStageConfig.Device) {
        self.device = device
        motion = GlassMotion(icon: device.icon)
        icon = NSHostingView(rootView: DeviceIconContent(icon: device.icon, accent: device.accent, motion: motion))
        label = NSHostingView(rootView: DeviceLabelContent(name: device.name, caption: device.caption, emphasized: false))
        super.init(frame: CGRect(x: 0, y: 0, width: Self.width, height: Self.height))
        wantsLayer = true
        lean.wantsLayer = true
        lean.frame = CGRect(x: (Self.width - 96) / 2, y: 0, width: 96, height: 96)
        icon.frame = lean.bounds
        lean.addSubview(icon)
        addSubview(lean)
        label.frame = CGRect(x: 0, y: 102, width: Self.width, height: 32)
        addSubview(label)
        alphaValue = 0
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(device.name)
    }

    required init?(coder: NSCoder) { fatalError("unused") }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var isAnimating: Bool { appear != nil || abs(targetX - x) > 0.3 || abs(vxSpring) > 0.5 }

    func update(_ d: OrbStageConfig.Device) {
        let changed = d.caption != device.caption || d.name != device.name
        device = d
        if changed { refreshLabel() }
        setAccessibilityLabel(d.caption.isEmpty ? d.name : "\(d.name), \(d.caption)")
    }

    private func refreshLabel() {
        label.rootView = DeviceLabelContent(name: device.name, caption: device.caption, emphasized: emphasized)
    }

    func setShown(_ shown: Bool, rise: CGFloat, delay: Double, reduceMotion: Bool) {
        isShown = shown
        appear = (alpha, shown ? 1 : 0, shown ? rise : 0, CACurrentMediaTime(), delay, reduceMotion ? DropTiming.reduceMotionFade : 0.32, !reduceMotion)
        if shown { self.rise = rise }
    }

    /// Advances the rise-in and any slide (settle springs).
    func step(now: CFTimeInterval) {
        if let a = appear {
            let t = now - a.start - a.delay
            if t >= 0 {
                let u = min(1, t / a.duration)
                alpha = a.from + (a.to - a.from) * (1 - pow(1 - u, 3))
                rise = a.spring ? a.riseFrom * CGFloat(max(0, Motion.settle.springDecay(t))) : 0
                if u >= 1, abs(rise) < 0.2 { alpha = a.to; rise = 0; appear = nil }
            }
        }
        let w = 2 * Double.pi / 0.32
        let dt = 1.0 / 120
        for _ in 0..<2 {
            vxSpring += CGFloat((-w * w * Double(x - targetX) - 2 * 0.82 * w * Double(vxSpring)) * dt)
            x += vxSpring * CGFloat(dt)
        }
        if abs(targetX - x) < 0.3, abs(vxSpring) < 0.5 { x = targetX; vxSpring = 0 }
        let y = StageGeometry.deviceY - 48 + rise
        let origin = CGPoint(x: (x - Self.width / 2).rounded(), y: y.rounded())
        if frame.origin != origin { setFrameOrigin(origin) }
        let a = CGFloat(alpha * dim)
        if abs(alphaValue - a) > 0.004 { alphaValue = a }
    }

    func pose(lean degrees: Double, lift: Double, prox: Double, dim: Double) {
        self.dim = dim
        // transform-origin 50% 92% of the 96 pt object: lean, then lift toward the app.
        guard let layer = lean.layer else { return }
        let anchor = CGPoint(x: layer.anchorPoint.x * 96, y: layer.anchorPoint.y * 96)
        let pivot = CGPoint(x: 48 - anchor.x, y: 96 * 0.92 - anchor.y)
        var t = CATransform3DMakeTranslation(pivot.x, pivot.y, 0)
        t = CATransform3DRotate(t, CGFloat(-degrees * .pi / 180) * (layer.contentsAreFlipped() ? -1 : 1), 0, 0, 1)
        t = CATransform3DTranslate(t, -pivot.x, -pivot.y + CGFloat(-lift) * (layer.contentsAreFlipped() ? 1 : -1), 0)
        if !CATransform3DEqualToTransform(layer.sublayerTransform, t) {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            layer.sublayerTransform = t
            CATransaction.commit()
        }
        let emphasize = prox > 0.5
        if emphasize != emphasized { emphasized = emphasize; refreshLabel() }
    }

    private var lastLevel = 0.0
    private var litStill: Bool?
    func sendLevel(_ level: Double, reduceMotion: Bool) {
        if reduceMotion {
            // Reduce Motion: the backlight is state, not a meter: lit while a voice plays here.
            let lit = level > 0.001
            if lit != litStill { litStill = lit; motion.setTinted(lit) }
            return
        }
        litStill = nil
        guard level > 0.001 || lastLevel > 0.001 else { return }
        lastLevel = level
        motion.send(.level(Float(level)), reduceMotion: false)
    }
}

struct DeviceIconContent: View {
    let icon: Icon
    let accent: Color
    let motion: GlassMotion

    var body: some View {
        GlassIconView(icon, size: StageGeometry.deviceSize, tint: accent, motion: motion)
            .frame(width: StageGeometry.deviceSize, height: StageGeometry.deviceSize)
    }
}

struct DeviceLabelContent: View {
    let name: String
    let caption: String
    let emphasized: Bool

    var body: some View {
        VStack(spacing: 1) {
            Text(name)
                .font(.callout.weight(.medium))
                .foregroundStyle(.primary)
                .opacity(emphasized ? 1 : 0.8)
                .lineLimit(1)
            Text(caption.isEmpty ? " " : caption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(width: DeviceHolder.width)
        .accessibilityHidden(true)
    }
}

// MARK: - Plumbing

/// A flipped, layer-hosting view: AppKit leaves its layer tree to us. Never takes events.
final class LayerHostView: NSView {
    let root = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        root.isGeometryFlipped = true
        root.actions = AppOrbLayers.noActions
        layer = root
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("unused") }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// An app orb as VoiceOver sees it: "Zoom, plays on Headphones". In the solution scene it is a
/// button: pressing it sends the app to the other device.
final class OrbAccessibilityElement: NSAccessibilityElement {
    weak var stage: OrbStageView?
    var appID = ""
    var position = CGPoint.zero
    var canMove = false

    override func accessibilityRole() -> NSAccessibility.Role? { canMove ? .button : .image }
    override func accessibilityParent() -> Any? { stage }
    override func isAccessibilityElement() -> Bool { true }

    override func accessibilityFrame() -> NSRect {
        nonisolated(unsafe) let element = self
        return MainActor.assumeIsolated { element.screenFrame() }
    }

    override func accessibilityPerformPress() -> Bool {
        nonisolated(unsafe) let element = self
        return MainActor.assumeIsolated {
            guard element.canMove else { return false }
            element.stage?.moveApp(element.appID)
            return true
        }
    }

    @MainActor private func screenFrame() -> NSRect {
        guard let stage, let window = stage.window else { return .zero }
        let r = CGRect(x: position.x - 22, y: position.y - 22, width: 44, height: 44)
        return window.convertToScreen(stage.convert(r, to: nil))
    }
}

/// SwiftUI host for the stage view.
struct OrbStage: NSViewRepresentable {
    let config: OrbStageConfig
    let events: OrbStageEvents
    let level: (OnboardingMelody.Voice?) -> Double
    let isPlaying: () -> Bool
    let onView: (OrbStageView) -> Void

    func makeNSView(context: Context) -> OrbStageView {
        let view = OrbStageView(frame: CGRect(origin: .zero, size: StageGeometry.size))
        onView(view)
        return view
    }

    func updateNSView(_ view: OrbStageView, context: Context) {
        view.events = events
        view.level = level
        view.isMelodyPlaying = isPlaying
        if view.config != config { view.apply(config) }
    }
}
