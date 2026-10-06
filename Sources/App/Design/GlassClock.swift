import AppKit
import Observation
import QuartzCore

/// One display-synchronised clock for every animating Glass icon, so a frame updates all of them in
/// a single transaction instead of each icon committing on its own phase. It runs only while some
/// icon is active: 60 fps while a discrete event plays, 30 fps when only live levels move (the meter
/// updates at 30 Hz), and it stops entirely when everything is at rest.
@MainActor
@Observable
final class GlassClock {
    static let shared = GlassClock()

    /// Seconds since the reference date, advanced once per display frame while running.
    private(set) var now: Double = Date.timeIntervalSinceReferenceDate

    @ObservationIgnored private var members: [WeakMotion] = []
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var fullRate = false
    @ObservationIgnored private lazy var proxy = LinkProxy { [weak self] in self?.tick() }

    private struct WeakMotion { weak var motion: GlassMotion? }

    func register(_ motion: GlassMotion) { members.append(WeakMotion(motion: motion)) }

    /// Self-driven renderers (Core Animation hosts) get the tick directly, with no SwiftUI update.
    func addHandler(_ owner: AnyObject, _ handler: @escaping @MainActor (Double) -> Void) {
        let id = ObjectIdentifier(owner)
        handlers[id] = (WeakOwner(object: owner), handler)
    }
    @ObservationIgnored private var handlers: [ObjectIdentifier: (WeakOwner, @MainActor (Double) -> Void)] = [:]
    private struct WeakOwner { weak var object: AnyObject? }

    /// Called when a motion becomes active or starts an event.
    func wake() {
        now = Date.timeIntervalSinceReferenceDate
        updateRate()
        guard link == nil, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let link = screen.displayLink(target: proxy, selector: #selector(LinkProxy.fire))
        self.link = link
        applyRate(to: link)
        link.add(to: .main, forMode: .common)
    }

    private func tick() {
        members.removeAll { $0.motion == nil }
        let wall = Date.timeIntervalSinceReferenceDate
        handlers = handlers.filter { $0.value.0.object != nil }
        for (_, entry) in handlers { entry.1(wall) }   // final frame included, so hosts land on their rest pose
        guard members.contains(where: { $0.motion?.isActive == true }) else {
            link?.invalidate(); link = nil
            return
        }
        updateRate()
        now = wall
        if GlassClock.debug {
            ticks += 1
            if now - tickWindow >= 1 { FileHandle.standardError.write(Data("GlassClock \(ticks) fps\n".utf8)); ticks = 0; tickWindow = now }
        }
    }
    @ObservationIgnored private var ticks = 0
    @ObservationIgnored private var tickWindow: Double = 0
    private static let debug = ProcessInfo.processInfo.environment["GLASS_CLOCK_DEBUG"] != nil

    private func updateRate() {
        let wantsFull = members.contains { $0.motion?.isEventRunning == true }
        guard wantsFull != fullRate else { return }
        fullRate = wantsFull
        if let link { applyRate(to: link) }
    }

    private func applyRate(to link: CADisplayLink) {
        let fps: Float = fullRate ? 60 : 30
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: fps, preferred: fps)
    }

    /// The display link fires on the main run loop it was added to.
    @MainActor
    private final class LinkProxy: NSObject {
        let action: @MainActor () -> Void
        init(_ action: @escaping @MainActor () -> Void) { self.action = action }
        @objc func fire() { action() }
    }
}
