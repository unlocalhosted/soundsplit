import SwiftUI

/// The frosted lock that sits *on* the staged path (VISUAL_LANGUAGE §6, MOTION.md "Lock").
/// It is the real `GlassIconView(.lock)` driven by its domain events; this view only places it,
/// drops it in, and hides the glyph's own straight path (the stage draws the real, curved one).
///
/// States: dropping in (from −8 pt, `snap`) · blocked (dense frost, colour drained) · asking
/// (`.awaitingAnswer`: one soft highlight drifts across the frost, the only loop) · denied
/// (`.denied`: no shake, no sound; the stage dims the path) · allowed in Settings (warms: frost
/// thins, tint returns) · unlocking (`.grantAccess`: key turns, shackle lifts with `latch.on`,
/// swings open, frost thins, melts into the path at 660 ms). Reduce Motion: drop becomes a fade,
/// the loop is a static highlight, the unlock is a crossfade.
struct StageLockView: View {
    enum Phase: Equatable {
        case blocked, asking, denied, warmed, unlocking
    }

    let center: CGPoint
    let phase: Phase
    var shown = true
    let accent: Color
    /// The unlock plays its cue only when it follows a real grant during this run.
    var unlockPlaysCue = true

    @State private var motion = GlassMotion(icon: .lock)
    @Environment(\.resolvedReduceMotion) private var reduceMotion

    private enum Drop { static let from: CGFloat = -8 }

    var body: some View {
        let size = StageLayout.lockSize
        GlassIconView(.lock, size: size, tint: accent, motion: motion, label: label)   // no hero ripple: the asking loop stays on the cheap layer path
            .mask(LockPathMask().fill(style: FillStyle(eoFill: true)))
            .frame(width: size, height: size)
            .position(x: center.x, y: center.y - size * StageLayout.lockPathY + size / 2)
            .offset(y: shown || reduceMotion ? 0 : Drop.from)
            .opacity(shown ? 1 : 0)
            .animation(reduceMotion ? Motion.fade.animation : Motion.snap.animation, value: shown)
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
        case .unlocking: motion.send(.grantAccess, reduceMotion: reduceMotion, playsCue: unlockPlaysCue)
        }
    }
}

/// Hides the lock glyph's own horizontal path where it sticks out either side of the body
/// (lock.svg: path at y = 30, body x 13.5…34.5, on a 48-unit artboard).
private struct LockPathMask: Shape {
    func path(in rect: CGRect) -> Path {
        let k = rect.width / 48
        let band = (top: 23.0 * k, bottom: 37.0 * k)   // tube 3.4 wide at y 30, plus its frost blur and shadow
        var p = Path(rect)
        p.addRect(CGRect(x: 0, y: band.top, width: 13.3 * k, height: band.bottom - band.top))
        p.addRect(CGRect(x: 34.4 * k, y: band.top, width: rect.width - 34.4 * k, height: band.bottom - band.top))
        return p
    }
}
