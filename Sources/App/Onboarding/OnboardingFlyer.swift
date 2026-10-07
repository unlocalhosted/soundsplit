import AppKit
import QuartzCore
import SwiftUI

/// Scene 5's flight: the funnel, gathered into the app mark (the same forking wave), leaves the
/// onboarding window and flies along an arc into SoundSplit's menu-bar item, shrinking 96 → 18 pt
/// (the icon's size; 700 ms, ease in-out); as it lands one pulse of light runs along the item's
/// wave and both branches. Drawn in a transparent, click-through panel above the menu bar, then
/// removed. Reduce Motion: the mark fades in place and the pulse is skipped.
@MainActor
final class OnboardingFlyer {
    private var panel: NSPanel?
    private var cleanup: Task<Void, Never>?

    func fly(from start: CGPoint, reduceMotion: Bool) {
        cancel()
        #if DEBUG
        guard !OnboardingSnapshot.isActive else { return }   // snapshots never put anything on screen
        #endif
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(start) }) ?? NSScreen.main else { return }
        let item = MenuBarItemHighlight.statusItemFrame(on: screen)
        let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Onboarding flight"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let host = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        let root = CALayer()
        host.layer = root
        host.wantsLayer = true
        panel.contentView = host
        panel.setFrame(screen.frame, display: false)
        panel.orderFrontRegardless()
        self.panel = panel

        let mark = MarkGlyphLayer.make(size: LivesTiming.startSize, appearance: NSApp.effectiveAppearance)
        let local = { (p: CGPoint) in CGPoint(x: p.x - screen.frame.minX, y: p.y - screen.frame.minY) }
        let from = local(start)
        mark.position = from
        root.addSublayer(mark)

        let flight = reduceMotion ? DropTiming.reduceMotionFade : LivesTiming.flight
        if reduceMotion || item == nil {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = flight
            mark.opacity = 0
            mark.add(fade, forKey: "fade")
        } else if let item {
            // The item lives on another display's menu bar: fly up to this display's menu bar, toward it.
            let onScreen = screen.frame.intersects(item)
            let target = onScreen ? CGPoint(x: item.midX, y: item.midY)
                : CGPoint(x: min(max(item.midX, screen.frame.minX + 24), screen.frame.maxX - 24), y: screen.frame.maxY - 12)
            let to = local(target)
            let path = CGMutablePath()
            path.move(to: from)
            // Up and over: the arc's apex sits 120 pt above the start, 55% of the way across.
            path.addQuadCurve(to: to, control: CGPoint(x: from.x + (to.x - from.x) * 0.55, y: max(from.y + 120, to.y)))
            let move = CAKeyframeAnimation(keyPath: "position")
            move.path = path
            let shrink = CABasicAnimation(keyPath: "transform.scale")
            shrink.fromValue = 1
            shrink.toValue = LivesTiming.endSize / LivesTiming.startSize
            let vanish = CAKeyframeAnimation(keyPath: "opacity")
            vanish.values = [1, 1, 0]
            vanish.keyTimes = [0, 0.94, 1]
            let group = CAAnimationGroup()
            group.animations = [move, shrink, vanish]
            group.duration = flight
            group.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.25, 1)
            mark.position = to
            mark.opacity = 0
            mark.add(group, forKey: "flight")
            if onScreen { pulse(over: to, in: root, after: flight) }
        }
        cleanup = Task { [weak self] in
            try? await Task.sleep(for: .seconds(flight + 0.9))
            guard !Task.isCancelled else { return }
            self?.cancel()
        }
    }

    func cancel() {
        cleanup?.cancel()
        cleanup = nil
        panel?.orderOut(nil)
        panel = nil
    }

    /// One pulse along the menu-bar mark's wave (360 ms), then both branches (300 ms).
    private func pulse(over centre: CGPoint, in root: CALayer, after delay: Double) {
        let glyph: CGFloat = 18
        let container = CALayer()
        container.frame = CGRect(x: centre.x - glyph / 2, y: centre.y - glyph / 2, width: glyph, height: glyph)
        container.isGeometryFlipped = true
        root.addSublayer(container)
        let rect = CGRect(x: 0, y: 0, width: glyph, height: glyph)
        let colour = NSColor(StagePalette.markMid)
        for part in Icon.menubarNone.parts {
            let line = CAShapeLayer()
            line.frame = rect
            line.path = part.path(in: rect).cgPath
            line.fillColor = nil
            line.strokeColor = colour.cgColor
            line.lineWidth = 2
            line.lineCap = .round
            line.shadowColor = colour.cgColor
            line.shadowRadius = 2.5
            line.shadowOpacity = 1
            line.shadowOffset = .zero
            line.strokeStart = 0
            line.strokeEnd = 0
            container.addSublayer(line)
            let isWave = part.id == "wave"
            let begin = CACurrentMediaTime() + delay + (isWave ? 0 : 0.3)
            let duration = isWave ? 0.36 : 0.30
            let head = CABasicAnimation(keyPath: "strokeEnd")
            head.fromValue = 0
            head.toValue = 1
            let tail = CABasicAnimation(keyPath: "strokeStart")
            tail.fromValue = -0.3
            tail.toValue = 1
            let group = CAAnimationGroup()
            group.animations = [head, tail]
            group.beginTime = begin
            group.duration = duration
            group.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
            line.add(group, forKey: "pulse")
        }
    }
}
