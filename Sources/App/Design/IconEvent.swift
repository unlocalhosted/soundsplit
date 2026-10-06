import Foundation
import Observation
import SwiftUI

/// A real domain event an icon acts out (docs/icons/MOTION.md). No event, no motion.
enum IconEvent: Equatable, Sendable {
    /// Lock: macOS reported the permission granted.
    case grantAccess
    /// Lock: the TCC prompt is up. The only loop on the lock.
    case awaitingAnswer
    /// Lock: declined or timed out. Stays frosted; no shake.
    case denied
    /// Live waves / flow: the meter level of the loudest sent app, 0…1, at meter rate.
    case level(Float)
    /// A device received sound; `from` is the side the sound came from.
    case soundLanded(from: HorizontalEdge)
    /// A device connected or came into range.
    case appeared
    /// The user turned an app's output off / back on.
    case paused, resumed
    /// A typed error that needs the user.
    case error
    /// The chosen device went missing / came back.
    case deviceMissing, deviceReturned
    /// The user picked "Same as Mac".
    case followMac

    /// The sound cue that belongs to the event's motion, if any. Only played for user-caused events.
    var cue: SoundCue? {
        switch self {
        case .grantAccess, .resumed, .followMac: .latchOn
        case .paused: .latchOff
        case .error: .nudge
        case .deviceReturned, .appeared: .arrive
        case .awaitingAnswer, .denied, .level, .soundLanded, .deviceMissing: nil
        }
    }
}

/// Every animatable quantity of a Glass icon at one instant. Units are 24-grid units, degrees, or 0…1.
struct GlassPose: Sendable {
    var frost: Double = 0           // 1 = frosted (blocked/paused), 0 = clear
    var tint: Double = 0            // 0 = no colour, 1 = full accent (sound present)
    var fill: Double = 1.2          // tint mask edge, 0…1.2 across the glyph from `fillEdge`
    var fillFromTrailing = false
    var dip: Double = 0             // lock key-turn
    var lift: Double = 0            // shackle travel (negative = up)
    var liftVelocity: Double = 0    // drives the elastic stretch
    var swing: Double = 0           // shackle rotation, degrees
    var lockFade: Double = 0        // 1 = dissolved into the path
    var sweep: Double = -1          // pending highlight phase 0…1, < 0 = none
    var pathDim: Double = 0         // 0 = full, 1 = dimmed to 40 %
    var react: Double = 0           // device reaction spring (squash, push, slide)
    var squash: Double = 0          // whole-glyph jelly on landing
    var drop: Double = 0            // appear travel (negative = above)
    var appear: Double = 1
    var glint: Double = -1          // specular sweep position 0…1, < 0 = none
    var glintFromTrailing = false
    var ripple: Double = 0          // lens ripple amplitude (live peaks)
    var rippleRadius: Double = 0
    var waveScale: Double = 0
    var waveOpacity: [Double] = [1, 1, 1]
    var waveTint: [Double] = [1, 1, 1]
    var sourceTint: Double = 1
    var caustic: Double = 1
    var bars: Double = 0            // paused bars travel (negative = up)
    var barsOpacity: Double = 1
    var cross: Double = 1           // error × scale-in progress
    var recoil: Double = 0          // error path halves / receiver recoil
    var turn: Double = 0            // volume knob: grip + pointer rotation, degrees (−135 … +135)
    var receiver: Double = 1        // receiver opacity
    var dotsPhase: Double = -1      // attention loop phase, < 0 = static
    var dots: Double = 1            // attention dot fill (deviceReturned)
    var merge: Double = 0           // same-as-mac branch offset (1 = away, 0 = merged)
    var arcGlow: [Double] = [0, 0]  // wireless arcs lighting outward

    var isGlinting: Bool { glint >= 0 && glint <= 1 }
}

/// Drives one Glass icon. Springs come from the `Motion` tokens and are solved in closed form,
/// so `pose(at:)` is a pure function of time: nothing mutates while SwiftUI renders, and an
/// icon at rest costs nothing (the view's timeline pauses when `isActive` is false).
@MainActor
@Observable
final class GlassMotion {
    let icon: Icon
    /// True while any track or loop is moving. Views pause their timeline when false.
    private(set) var isActive = false { didSet { if isActive, !oldValue { GlassClock.shared.wake() } } }
    /// True while a discrete event (not just the level) is animating: views render at full rate.
    private(set) var isEventRunning = false { didSet { if isEventRunning, !oldValue { GlassClock.shared.wake() } } }
    @ObservationIgnored private var eventDeadline: Double = 0

    @ObservationIgnored private var tracks: [Channel: Track] = [:]
    @ObservationIgnored private var loops: [Loop: Double] = [:]
    @ObservationIgnored private var idleTask: Task<Void, Never>?
    @ObservationIgnored private var meter = (level: 0.0, slow: 0.0, time: 0.0, armed: true, lastReduced: 0.0)
    @ObservationIgnored private var flowLive = false
    @ObservationIgnored private let tintLive: Double = 0.86

    init(icon: Icon, tinted: Bool = false) {
        self.icon = icon
        let rest = GlassMotion.restPose(for: icon, tinted: tinted)
        for c in Channel.allCases { tracks[c] = .hold(rest[c]) }
        GlassClock.shared.register(self)
    }

    /// The resting look of an icon before any event: the lock and paused state are frosted, etc.
    static func restPose(for icon: Icon, tinted: Bool = false) -> [Channel: Double] {
        var v = [Channel: Double]()
        for c in Channel.allCases { v[c] = c.neutral }
        // Frosted glass: soft frost at rest with a pastel of the accent; receiving thins the frost and backlights it.
        v[.frost] = tinted ? 0.15 : 0.35
        v[.tint] = tinted ? 0.86 : 0.3
        switch icon {
        case .lock: v[.frost] = 1; v[.tint] = 0                       // blocked: dense, colour drained
        case .lockOpen: v[.frost] = 0.15; v[.tint] = 0.5
        case .statusPaused: v[.frost] = 1; v[.tint] = 0; v[.pathDim] = 1
        case .statusAttention: v[.frost] = 0.7; v[.tint] = 0; v[.receiver] = 0.4; v[.dots] = 0.55
        case .statusLive: v[.frost] = 0.2; v[.tint] = 0.86
        case .appMark: v[.frost] = 0.3; v[.tint] = 1
        default: break
        }
        return v
    }

    static func staticPose(for icon: Icon, tinted: Bool) -> GlassPose {
        let rest = restPose(for: icon, tinted: tinted)
        return makePose { rest[$0] ?? $0.neutral }
    }

    // MARK: Sampling

    func pose(at t: Double) -> GlassPose {
        var p = GlassMotion.makePose { [tracks] c in tracks[c]?.sample(t).x ?? c.neutral }
        p.liftVelocity = tracks[.lift]?.sample(t).v ?? 0
        if let start = loops[.sweep] { p.sweep = ((t - start) / 2.8).truncatingRemainder(dividingBy: 1) }
        if let start = loops[.dots] { p.dotsPhase = ((t - start) / 1.2).truncatingRemainder(dividingBy: 1) }
        p.fillFromTrailing = fillFromTrailing
        p.glintFromTrailing = fillFromTrailing
        return p
    }

    private static func makePose(_ value: (Channel) -> Double) -> GlassPose {
        var p = GlassPose()
        p.frost = value(.frost); p.tint = value(.tint); p.fill = value(.fill)
        p.dip = value(.dip); p.lift = value(.lift); p.swing = value(.swing); p.lockFade = value(.lockFade)
        p.pathDim = value(.pathDim); p.react = value(.react); p.squash = value(.squash)
        p.drop = value(.drop); p.appear = value(.appear); p.glint = value(.glint)
        p.ripple = value(.ripple); p.rippleRadius = value(.rippleRadius); p.waveScale = value(.waveScale)
        p.waveOpacity = [value(.wave1), value(.wave2), value(.wave3)]
        p.waveTint = [value(.waveTint1), value(.waveTint2), value(.waveTint3)]
        p.sourceTint = value(.sourceTint); p.caustic = value(.caustic)
        p.bars = value(.bars); p.barsOpacity = value(.barsOpacity); p.cross = value(.cross)
        p.recoil = value(.recoil); p.receiver = value(.receiver); p.dots = value(.dots); p.merge = value(.merge)
        p.arcGlow = [value(.arcGlow1), value(.arcGlow2)]
        return p
    }

    @ObservationIgnored private var fillFromTrailing = false

    // MARK: Events

    /// Plays `event`. `playsCue` must be true only for user-caused events (VISUAL_LANGUAGE §8).
    func send(_ event: IconEvent, reduceMotion: Bool, playsCue: Bool = false, now: Double = Date.timeIntervalSinceReferenceDate) {
        let rm = reduceMotion
        let fade: (Channel, Double, Double) -> Void = { [self] c, to, delay in ease(c, to: to, duration: 0.12, curve: .easeOut, at: now + delay) }
        switch event {
        case .awaitingAnswer:
            ease(.pathDim, to: 0, duration: 0.6, curve: .easeInOut, at: now)
            if rm { loops[.sweep] = nil } else { loops[.sweep] = now }
        case .denied:
            loops[.sweep] = nil
            ease(.pathDim, to: 1, duration: 0.6, curve: .easeInOut, at: now)   // drift; same under Reduce Motion
        case .grantAccess:
            loops[.sweep] = nil
            if rm {
                // State only: frost clears, then the lock fades into the path.
                ease(.frost, to: 0.15, duration: 0.2, curve: .easeOut, at: now)
                ease(.tint, to: 0.85, duration: 0.2, curve: .easeOut, at: now)
                ease(.lockFade, to: 1, duration: 0.12, curve: .easeOut, at: now + 0.2)
            } else {
                ease(.dip, to: 0.5, duration: 0.06, curve: .easeOut, at: now)              // key turns
                spring(.dip, .settle, to: 0, at: now + 0.06)
                spring(.lift, .snap, to: -2.5, at: now + 0.06)                             // shackle releases
                spring(.swing, .settle, to: -22, at: now + 0.17)                           // free leg swings open
                ease(.frost, to: 0.15, duration: 0.3, curve: .easeOut, at: now + 0.06)     // frost thins as the shackle releases
                ease(.tint, to: 0.85, duration: 0.3, curve: .easeOut, at: now + 0.06)      // and the backlight blooms through
                ease(.lockFade, to: 1, duration: 0.12, curve: .easeOut, at: now + 0.66)    // dissolves into the path
            }
            if playsCue { cue(.latchOn, after: rm ? 0 : 0.06) }
        case let .level(raw):
            level(Double(raw), reduceMotion: rm, now: now)
        case let .soundLanded(from):
            fillFromTrailing = from == .trailing
            set(.fill, 0, at: now); set(.tint, tintLive, at: now)
            ease(.frost, to: 0.15, duration: rm ? 0.12 : 0.3, curve: .easeOut, at: now)
            if rm {
                set(.fill, 1.2, at: now)
            } else {
                spring(.fill, .settle, to: 1.2, at: now)
                impulse(.react, .bounce, velocity: 22, at: now)                 // ~1 peak: cups 6 % squash, 1u inward
                set(.glint, 0, at: now); ease(.glint, to: 1.2, duration: 0.42, curve: .easeOut, at: now)
                if icon == .deviceWireless {
                    pulse(.arcGlow1, at: now); pulse(.arcGlow2, at: now + 0.04)
                }
            }
        case .appeared:
            if rm {
                set(.appear, 0, at: now); fade(.appear, 1, 0)
            } else {
                set(.drop, -4, at: now); set(.appear, 0, at: now)
                spring(.drop, .settle, to: 0, at: now)
                fade(.appear, 1, 0)
                // The jelly lands the frame the drop first reaches the table.
                let landing = tracks[.drop]!.firstCrossing(above: -0.15, from: now) ?? now + 0.2
                impulse(.squash, .bounce, velocity: 1.1, at: landing)
            }
            if playsCue { cue(.arrive, after: rm ? 0 : 0.2) }
        case .paused:
            ease(.frost, to: 1, duration: rm ? 0.12 : 0.6, curve: .easeInOut, at: now)
            ease(.tint, to: 0, duration: rm ? 0.12 : 0.6, curve: .easeInOut, at: now)
            ease(.pathDim, to: 1, duration: rm ? 0.12 : 0.18, curve: .easeOut, at: now)
            if rm { set(.bars, 0, at: now); set(.barsOpacity, 0, at: now); fade(.barsOpacity, 1, 0) }
            else { set(.bars, -3, at: now); set(.barsOpacity, 1, at: now); spring(.bars, .snap, to: 0, at: now) }
            if playsCue { cue(.latchOff) }
        case .resumed:
            ease(.frost, to: 0.35, duration: rm ? 0.12 : 0.3, curve: .easeOut, at: now)
            ease(.pathDim, to: 0, duration: 0.12, curve: .easeOut, at: now)
            fade(.barsOpacity, 0, 0)
            if !rm { spring(.bars, .snap, to: -3, at: now) }
            travel(after: rm ? 0 : 0.12, now: now, reduceMotion: rm)
            if playsCue { cue(.latchOn) }
        case .error:
            if rm { set(.cross, 0, at: now); fade(.cross, 1, 0) }
            else {
                set(.cross, 0.6, at: now); spring(.cross, .snap, to: 1, at: now)
                impulse(.recoil, .bounce, velocity: 22, at: now)
            }
            if playsCue { cue(.nudge) }
        case .deviceMissing:
            ease(.receiver, to: 0.4, duration: 0.12, curve: .easeOut, at: now)
            ease(.dots, to: 0.55, duration: 0.12, curve: .easeOut, at: now)
            ease(.tint, to: 0, duration: 0.6, curve: .easeInOut, at: now)
            ease(.frost, to: 0.7, duration: 0.6, curve: .easeInOut, at: now)
            if !rm { loops[.dots] = now }
        case .deviceReturned:
            loops[.dots] = nil
            fade(.dots, 1, 0); fade(.receiver, 1, 0); fade(.frost, 0.35, 0)
            fillFromTrailing = false
            set(.fill, 0, at: now); set(.tint, tintLive, at: now)
            if rm { set(.fill, 1.2, at: now) }
            else { spring(.fill, .settle, to: 1.2, at: now); impulse(.recoil, .bounce, velocity: 22, at: now + 0.12) }
            if playsCue { cue(.arrive) }
        case .followMac:
            set(.tint, tintLive, at: now)
            if rm { set(.merge, 0, at: now) }
            else {
                set(.merge, 1, at: now); spring(.merge, .settle, to: 0, at: now)
                impulse(.recoil, .bounce, velocity: 22, at: now + 0.28)
            }
            if playsCue { cue(.latchOn, after: rm ? 0 : 0.28) }
        }
        if case .level = event {} else {
            eventDeadline = max(eventDeadline, (tracks.values.map(\.settleTime).max() ?? now) + 0.05)
            if !isEventRunning { isEventRunning = true }
        }
        scheduleIdle(now: now)
    }

    /// Selection / receiving state without an event (e.g. the chosen row in "Plays on"). Tint is state, so it fades in Reduce Motion too.
    func setTinted(_ tinted: Bool, now: Double = Date.timeIntervalSinceReferenceDate) {
        fillFromTrailing = false
        set(.fill, 1.2, at: now)
        ease(.tint, to: tinted ? tintLive : 0.3, duration: 0.12, curve: .easeOut, at: now)
        ease(.frost, to: tinted ? 0.15 : 0.35, duration: 0.12, curve: .easeOut, at: now)
        scheduleIdle(now: now)
    }

    /// Back to the icon's resting look, immediately.
    func reset(tinted: Bool = false) {
        idleTask?.cancel(); idleTask = nil; idleDeadline = 0; loops = [:]; fillFromTrailing = false
        meter = (0, 0, 0, true, 0); flowLive = false
        let rest = GlassMotion.restPose(for: icon, tinted: tinted)
        for c in Channel.allCases { tracks[c] = .hold(rest[c] ?? c.neutral) }
        isActive = false; isEventRunning = false
    }

    // MARK: Live level

    private func level(_ raw: Double, reduceMotion rm: Bool, now: Double) {
        // MeterTiming ballistics: 60 ms attack, 300 ms release.
        let dt = meter.time == 0 ? 1.0 / 60 : min(0.25, now - meter.time)
        meter.time = now
        meter.level = MeterTiming.smoothed(meter.level, toward: raw, elapsed: dt)
        meter.slow += (meter.level - meter.slow) * (1 - exp(-dt / 0.4))
        if rm, now - meter.lastReduced < MeterTiming.minimumInterval(reduceMotion: true)! , raw > 0.001 { return }
        meter.lastReduced = now
        let m = meter.level, sat = min(1, m / 0.8), playing = raw > 0.001 || m > 0.01
        if icon == .flow || icon == .statusReady {
            let wasLive = flowLive, isLive = raw > 0.001
            flowLive = isLive
            if isLive && !wasLive { travel(after: 0, now: now, reduceMotion: rm) }
            if !isLive && wasLive {   // the backlight drains receiver -> source over drift, back to the resting pastel
                ease(.tint, to: 0.3, duration: 0.6, curve: .easeInOut, at: now)
                ease(.frost, to: 0.35, duration: 0.6, curve: .easeInOut, at: now)
            }
            return
        }
        let thresholds = [0.05, 0.35, 0.65]
        let waves: [Channel] = [.wave1, .wave2, .wave3], tints: [Channel] = [.waveTint1, .waveTint2, .waveTint3]
        for i in 0..<3 {
            let lit = m > thresholds[i]
            let o = lit ? 1.0 : 0.22, tn = lit ? tintLive * (0.35 + 0.65 * sat) : 0
            if raw <= 0.001 {
                // Silence: dark from the outside in, over the release.
                let delay = Double(2 - i) * 0.1
                ease(waves[i], to: 0.22, duration: rm ? 0.12 : 0.15, curve: .easeOut, at: now + (rm ? 0 : delay))
                ease(tints[i], to: 0, duration: rm ? 0.12 : 0.15, curve: .easeOut, at: now + (rm ? 0 : delay))
            } else {
                ease(waves[i], to: o, duration: rm ? 0.12 : (lit ? 0.06 : 0.09), curve: .easeOut, at: now)
                ease(tints[i], to: tn, duration: rm ? 0.12 : 0.06, curve: .easeOut, at: now)
            }
        }
        ease(.sourceTint, to: playing ? tintLive * min(1, 0.4 + sat) : 0, duration: rm ? 0.12 : 0.08, curve: .easeOut, at: now)
        ease(.caustic, to: playing ? 0.15 + 0.85 * sat : 0.1, duration: 0.08, curve: .easeOut, at: now)
        ease(.frost, to: playing ? 0.35 - 0.25 * sat : 0.35, duration: rm ? 0.12 : 0.08, curve: .easeOut, at: now)
        if playing, (tracks[.fill]?.target ?? 0) < 1 { fillFromTrailing = false; set(.fill, 0, at: now); if rm { set(.fill, 1.2, at: now) } else { spring(.fill, .settle, to: 1.2, at: now) } }
        if !playing { ease(.fill, to: 0, duration: 0.3, curve: .easeOut, at: now + 0.3) }
        guard !rm else { return }
        // A peak is the level jumping over its own recent average: the rings ripple like a disturbed lens.
        if meter.armed, m - meter.slow > 0.1 {
            meter.armed = false
            let strength = min(1, m / 0.8)
            impulse(.waveScale, .settle, velocity: 2.34 * strength, at: now)
            set(.rippleRadius, 0, at: now); ease(.rippleRadius, to: 1, duration: 0.45, curve: .easeOut, at: now)
            set(.ripple, strength, at: now); ease(.ripple, to: 0, duration: 0.45, curve: .easeOut, at: now)
        }
        if m - meter.slow < 0.03 { meter.armed = true }
    }

    /// Ready -> live: a bright pulse travels the path at the speed-of-sound token; the path fills behind it; the receiver recoils on arrival.
    private func travel(after delay: Double, now: Double, reduceMotion rm: Bool) {
        fillFromTrailing = false
        let t = now + delay, duration = 0.4   // 600 pt/s over a ~240 pt path, clamped 240–520 ms
        set(.tint, tintLive, at: t)
        ease(.frost, to: 0.15, duration: rm ? 0.12 : 0.3, curve: .easeOut, at: t)
        if rm { set(.fill, 0, at: now); ease(.fill, to: 1.2, duration: 0.12, curve: .easeOut, at: t); return }
        set(.fill, 0, at: now); ease(.fill, to: 1.2, duration: duration, curve: .linear, at: t)
        set(.glint, 0, at: t); ease(.glint, to: 1.2, duration: duration, curve: .linear, at: t)
        impulse(.recoil, .bounce, velocity: 22, at: t + duration)
    }

    private func pulse(_ c: Channel, at t: Double) {
        ease(c, to: 1, duration: 0.08, curve: .easeOut, at: t)
        ease(c, to: 0, duration: 0.3, curve: .easeOut, at: t + 0.08)
    }

    private func cue(_ cue: SoundCue, after delay: Double = 0) {
        guard delay > 0 else { SoundPlayer.shared.play(cue); return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            SoundPlayer.shared.play(cue)
        }
    }

    // MARK: Tracks

    private func current(_ c: Channel, at t: Double) -> (x: Double, v: Double) { tracks[c]?.sample(t) ?? (c.neutral, 0) }
    private func set(_ c: Channel, _ value: Double, at t: Double) { tracks[c] = .hold(value, from: t, previous: tracks[c]) }
    private func spring(_ c: Channel, _ token: Motion, to target: Double, at t: Double) {
        let s = current(c, at: t)
        tracks[c] = .spring(SpringTrack(t0: t, x0: s.x, v0: s.v, target: target, token: token), previous: tracks[c])
    }
    private func impulse(_ c: Channel, _ token: Motion, velocity: Double, at t: Double) {
        let s = current(c, at: t)
        tracks[c] = .spring(SpringTrack(t0: t, x0: s.x, v0: s.v + velocity, target: s.x == 0 ? 0 : (tracks[c]?.target ?? 0), token: token), previous: tracks[c])
    }
    private func ease(_ c: Channel, to target: Double, duration: Double, curve: EaseTrack.Curve, at t: Double) {
        let from = current(c, at: t).x
        tracks[c] = .ease(EaseTrack(t0: t, duration: duration, from: from, to: target, curve: curve), previous: tracks[c])
    }

    /// Keeps the view's timeline running until every track settles. One sleeper task per burst,
    /// not one per event: a 30 Hz level stream only pushes the deadline out.
    private func scheduleIdle(now: Double) {
        let wall = Date.timeIntervalSinceReferenceDate
        for (c, track) in tracks { tracks[c] = track.pruned(before: wall) }   // finished history is dropped
        idleDeadline = max(idleDeadline, (tracks.values.map(\.settleTime).max() ?? now) + 0.05)
        // Nothing will move (e.g. a level update that changes no track): stay at rest, don't flap.
        guard idleDeadline > wall || !loops.isEmpty else { return }
        if !isActive { isActive = true }
        guard idleTask == nil else { return }
        idleTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                let wall = Date.timeIntervalSinceReferenceDate
                if self.isEventRunning, wall > self.eventDeadline { self.isEventRunning = false }   // loops (sweep, dots) run on the layer path
                let remaining = self.idleDeadline - wall
                if remaining <= 0, self.loops.isEmpty { self.isActive = false; self.isEventRunning = false; self.idleTask = nil; return }
                let untilEventEnds = self.isEventRunning ? self.eventDeadline - wall : remaining
                try? await Task.sleep(for: .seconds(max(0.05, min(remaining, untilEventEnds))))
            }
        }
    }
    @ObservationIgnored private var idleDeadline: Double = 0

    // MARK: Model

    enum Channel: CaseIterable, Sendable {
        case frost, tint, fill, dip, lift, swing, lockFade, pathDim, react, squash, drop, appear, glint
        case ripple, rippleRadius, waveScale, wave1, wave2, wave3, waveTint1, waveTint2, waveTint3, sourceTint, caustic
        case bars, barsOpacity, cross, recoil, receiver, dots, merge, arcGlow1, arcGlow2

        var neutral: Double {
            switch self {
            case .fill: 1.2
            case .frost: 0.35
            case .tint: 0.3
            case .glint: -1
            case .appear, .wave1, .wave2, .wave3, .barsOpacity, .cross, .receiver, .dots, .caustic: 1
            case .waveTint1, .waveTint2, .waveTint3, .sourceTint: 0.82
            default: 0
            }
        }
    }

    private enum Loop: Hashable { case sweep, dots }
}

// MARK: - Closed-form tracks

/// A damped spring from (x0, v0) toward `target`, using a `Motion` token's response and damping fraction.
struct SpringTrack: Sendable {
    let t0: Double, x0: Double, v0: Double, target: Double
    let omega: Double, zeta: Double

    init(t0: Double, x0: Double, v0: Double, target: Double, token: Motion) {
        self.t0 = t0; self.x0 = x0; self.v0 = v0; self.target = target
        let (response, damping) = token.springParameters
        omega = 2 * .pi / response; zeta = min(damping, 0.999)   // all spring tokens are underdamped
    }

    func sample(_ t: Double) -> (x: Double, v: Double) {
        let dt = max(0, t - t0), y0 = x0 - target
        if zeta * omega * dt > 40 { return (target, 0) }   // settled; also keeps cos(∞) out of the math
        let wd = omega * (1 - zeta * zeta).squareRoot(), decay = exp(-zeta * omega * dt)
        let c = cos(wd * dt), s = sin(wd * dt)
        let y = decay * (y0 * c + (v0 + zeta * omega * y0) / wd * s)
        let v = decay * (v0 * c - (zeta * omega * v0 + omega * omega * y0) / wd * s)
        return (target + y, v)
    }

    /// When the envelope falls under 1e-3 grid units.
    var settleTime: Double {
        let y0 = abs(x0 - target), wd = omega * (1 - zeta * zeta).squareRoot()
        let amplitude = y0 + abs(v0 + zeta * omega * (x0 - target)) / wd
        guard amplitude > 1e-3 else { return t0 }
        return t0 + log(amplitude / 1e-3) / (zeta * omega)
    }
}

struct EaseTrack: Sendable {
    enum Curve: Sendable { case linear, easeOut, easeInOut }
    let t0: Double, duration: Double, from: Double, to: Double, curve: Curve

    func sample(_ t: Double) -> Double {
        let u = duration <= 0 ? 1 : min(1, max(0, (t - t0) / duration))
        let k: Double
        switch curve {
        case .linear: k = u
        case .easeOut: k = 1 - pow(1 - u, 3)
        case .easeInOut: k = u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2
        }
        return from + (to - from) * k
    }
}

/// A channel's motion over time. A new track starting in the future keeps the previous one running until it begins.
indirect enum Track: Sendable {
    case hold(Double, from: Double = 0, previous: Track? = nil)
    case spring(SpringTrack, previous: Track?)
    case ease(EaseTrack, previous: Track?)

    static func hold(_ v: Double?) -> Track { .hold(v ?? 0, from: 0, previous: nil) }

    func sample(_ t: Double) -> (x: Double, v: Double) {
        switch self {
        case let .hold(v, from, previous):
            if t < from, let previous { return previous.sample(t) }
            return (v, 0)
        case let .spring(s, previous):
            if t < s.t0, let previous { return previous.sample(t) }
            return s.sample(t)
        case let .ease(e, previous):
            if t < e.t0, let previous { return previous.sample(t) }
            let x = e.sample(t), x2 = e.sample(t + 0.001)
            return (x, (x2 - x) / 0.001)
        }
    }

    /// Drops the history behind a track once it has started, so chains stay short.
    func pruned(before now: Double) -> Track {
        switch self {
        case let .hold(v, from, previous): from <= now ? .hold(v, from: from, previous: nil) : .hold(v, from: from, previous: previous?.pruned(before: now))
        case let .spring(s, previous): s.t0 <= now ? .spring(s, previous: nil) : .spring(s, previous: previous?.pruned(before: now))
        case let .ease(e, previous): e.t0 <= now ? .ease(e, previous: nil) : .ease(e, previous: previous?.pruned(before: now))
        }
    }

    var target: Double {
        switch self {
        case let .hold(v, _, _): v
        case let .spring(s, _): s.target
        case let .ease(e, _): e.to
        }
    }

    var settleTime: Double {
        switch self {
        case let .hold(_, from, previous): max(from, previous?.settleTime ?? 0)
        case let .spring(s, previous): max(s.settleTime, previous?.settleTime ?? 0)
        case let .ease(e, previous): max(e.t0 + e.duration, previous?.settleTime ?? 0)
        }
    }

    /// First time after `start` the value rises above `threshold` (sampled at 1 ms).
    func firstCrossing(above threshold: Double, from start: Double) -> Double? {
        var t = start
        while t < start + 2 { if sample(t).x > threshold { return t }; t += 0.001 }
        return nil
    }
}
