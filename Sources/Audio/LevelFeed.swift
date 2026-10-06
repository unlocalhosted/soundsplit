import Dispatch
import Foundation

/// One meter reading: the post-volume output since the previous reading, 0…1 linear.
struct LevelReading: Sendable, Equatable {
    /// Max |sample|. Never under-reads a transient, whatever the sampling rate.
    var peak: Float
    /// Loudest short-block (one audio callback, ~5–10 ms) RMS: tracks perceived loudness.
    var rms: Float

    static let silent = LevelReading(peak: 0, rms: 0)
}

/// Something the feed can meter. `takeReading()` returns what happened since the previous call
/// and resets; it is called from the feed's sampling queue only, never from the main thread.
protocol LevelSource: AnyObject, Sendable {
    func takeReading() -> LevelReading
}

/// Fast, cheap per-route levels for the UI.
///
/// While at least one consumer is subscribed (and at least one route is metered), a timer on a
/// background queue samples every source at 30 Hz (4 Hz when every subscriber resolved Reduce
/// Motion), applies `MeterTiming` attack/release smoothing using the real elapsed time between
/// ticks, and hands the main actor one batched snapshot per tick. Snapshots that didn't change
/// (silence that has fully decayed) are not delivered at all. With no subscriber, nothing runs.
///
/// `levels` is deliberately not observable: publishing must not invalidate views at 30 Hz. Poll
/// it from your own redraw clock (the rows already do via `AppAudioList.level(for:)`).
///
/// Readings are windowed peak/RMS rather than a decaying hold in the bridge: the bridge stays a
/// pair of `max` atomics, and the decay lives here where it's tunable and Reduce Motion aware.
@MainActor
final class LevelFeed {
    struct Subscription: Hashable, Sendable { fileprivate let id: UInt64 }

    static let fullInterval: Double = 1.0 / 30
    static let reducedInterval: Double = 1.0 / 4

    /// Smoothed level per route; empty while the feed isn't sampling.
    private(set) var levels: [UUID: LevelReading] = [:]
    /// True while the timer runs (a subscriber exists and some route is metered).
    var isSampling: Bool { sampler != nil }

    private var subscribers: [UInt64: Bool] = [:]  // id → reduce motion
    private var nextID: UInt64 = 0
    private var sources: [UUID: any LevelSource] = [:]
    private var sampler: Sampler?
    private var generation: UInt64 = 0

    // MARK: Consumers

    /// Starts (or keeps) sampling for as long as the returned subscription is held. Call when the
    /// meters become visible; pass `unsubscribe` the result when they stop being visible.
    func subscribe(reduceMotion: Bool) -> Subscription {
        nextID += 1
        subscribers[nextID] = reduceMotion
        reschedule()
        return Subscription(id: nextID)
    }

    func setReduceMotion(_ reduceMotion: Bool, for subscription: Subscription) {
        guard subscribers[subscription.id] != nil, subscribers[subscription.id] != reduceMotion else { return }
        subscribers[subscription.id] = reduceMotion
        reschedule()
    }

    func unsubscribe(_ subscription: Subscription) {
        guard subscribers.removeValue(forKey: subscription.id) != nil else { return }
        reschedule()
    }

    /// The smoothed level for a route, or nil when the feed isn't sampling it.
    func level(for id: UUID) -> LevelReading? { levels[id] }

    // MARK: Sources

    func attach(_ source: any LevelSource, for id: UUID) {
        sources[id] = source
        sampler?.setSources(sources)
        reschedule()
    }

    func detach(_ id: UUID) {
        guard sources.removeValue(forKey: id) != nil else { return }
        levels.removeValue(forKey: id)
        sampler?.setSources(sources)
        reschedule()
    }

    // MARK: Scheduling

    private var wantedInterval: Double? {
        guard !subscribers.isEmpty, !sources.isEmpty else { return nil }
        return subscribers.values.allSatisfy { $0 } ? Self.reducedInterval : Self.fullInterval
    }

    private func reschedule() {
        let wanted = wantedInterval
        guard wanted != sampler?.interval else { return }
        sampler?.stop()
        sampler = nil
        generation &+= 1
        guard let wanted else {
            levels = [:]
            return
        }
        let generation = generation
        let sampler = Sampler(interval: wanted) { [weak self] snapshot in
            // One hop and one assignment per tick for all routes.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == generation else { return }
                    self.levels = snapshot
                }
            }
        }
        sampler.setSources(sources)
        sampler.start()
        self.sampler = sampler
    }
}

/// The background half: owns the timer and smoothing state, touched only on `queue`.
private final class Sampler: @unchecked Sendable {
    let interval: Double
    private let queue = DispatchQueue(label: "SoundSplit.LevelFeed", qos: .userInteractive)
    private let publish: @Sendable ([UUID: LevelReading]) -> Void
    private var timer: DispatchSourceTimer?
    // Queue-confined state.
    private var sources: [(UUID, any LevelSource)] = []
    private var smoothed: [UUID: (peak: Double, rms: Double)] = [:]
    private var lastTick: UInt64 = 0
    private var lastPublished: [UUID: LevelReading] = [:]

    /// Below this a decaying level snaps to zero, so fully-decayed silence stops publishing.
    private static let floor: Double = 0.0005

    init(interval: Double, publish: @escaping @Sendable ([UUID: LevelReading]) -> Void) {
        self.interval = interval
        self.publish = publish
    }

    deinit { timer?.cancel() }

    func setSources(_ sources: [UUID: any LevelSource]) {
        let list = Array(sources)
        queue.async { [self] in
            self.sources = list
            let ids = Set(list.map(\.0))
            smoothed = smoothed.filter { ids.contains($0.key) }
        }
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let nanos = Int(interval * 1e9)
        // Tight leeway at 30 Hz keeps the meter even; coalescing freely at 4 Hz costs nothing visible.
        timer.schedule(deadline: .now(), repeating: .nanoseconds(nanos),
                       leeway: .nanoseconds(interval < 0.1 ? 2_000_000 : 25_000_000))
        timer.setEventHandler { [weak self] in self?.tick() }
        self.timer = timer
        timer.resume()
    }

    func stop() {
        timer?.cancel()
    }

    private func tick() {
        let now = DispatchTime.now().uptimeNanoseconds
        let elapsed = lastTick == 0 ? interval : Double(now &- lastTick) / 1e9
        lastTick = now
        var snapshot: [UUID: LevelReading] = [:]
        snapshot.reserveCapacity(sources.count)
        for (id, source) in sources {
            let reading = source.takeReading()
            var level = smoothed[id] ?? (0, 0)
            level.peak = Self.step(level.peak, toward: reading.peak, elapsed: elapsed)
            level.rms = Self.step(level.rms, toward: reading.rms, elapsed: elapsed)
            smoothed[id] = level
            snapshot[id] = LevelReading(peak: Float(level.peak), rms: Float(level.rms))
        }
        guard snapshot != lastPublished else { return }
        lastPublished = snapshot
        publish(snapshot)
    }

    private static func step(_ current: Double, toward raw: Float, elapsed: Double) -> Double {
        let target = Double(min(max(raw.isFinite ? raw : 0, 0), 1))
        let next = MeterTiming.smoothed(current, toward: target, elapsed: elapsed)
        return next < floor ? 0 : next
    }
}
