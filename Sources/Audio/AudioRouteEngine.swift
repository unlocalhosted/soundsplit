import Foundation
import Synchronization

// Actor owns native lifecycle off the UI executor. Callback stays entirely C++.
actor AudioRouteEngine {
    private var handle: OpaquePointer?
    /// Fast UI meter for this route, readable from any thread without hopping onto the actor
    /// (whose `start` can block for seconds on the permission prompt). See `LevelFeed`.
    nonisolated let meter = RouteMeter()

    func start(bundleID: String, appBundlePath: String, output: AudioDevice, volume: Float) throws {
        stop()
        var failure = SSRouteFailure()
        handle = bundleID.withCString { bundle in
            appBundlePath.withCString { path in SSRouteCreate(bundle, path, output.id, &failure) }
        }
        guard handle != nil else {
            throw AudioRouteError.from(stage: failure.stage, status: failure.status, outputUID: output.uid,
                                       permission: AudioCapturePermission.probe())
        }
        SSRouteSetGain(handle, volume)
        meter.attach(handle)
    }

    func stop() {
        meter.detach() // before destroy: the meter can never read a freed route
        SSRouteDestroy(handle)
        handle = nil
    }

    func setVolume(_ volume: Float) { SSRouteSetGain(handle, volume) }
    struct Metrics: Sendable {
        var frames: UInt64, peak: Float, renderedFrames: UInt64, outputPeak: Float
        /// Playback callbacks so far; a value that stops moving means the output stalled.
        var outputCallbacks: UInt64
        var health: SSRouteHealth
    }

    func metrics() -> Metrics {
        SSRouteRefreshSources(handle)
        return Metrics(frames: SSRouteFrames(handle), peak: SSRoutePeak(handle),
                       renderedFrames: SSRouteRenderedFrames(handle), outputPeak: SSRouteOutputPeak(handle),
                       outputCallbacks: Fault.isActive(.outputStall) ? 0 : SSRouteOutputCallbacks(handle),
                       health: SSRouteCheckHealth(handle))
    }
}

/// The UI-meter view of one native route. Its lock guards only the route pointer against
/// `SSRouteDestroy`, and is taken by the LevelFeed sampler and the engine actor, never by the
/// audio callbacks, which only touch the bridge's lock-free atomics.
final class RouteMeter: LevelSource {
    /// The route pointer's bit pattern (0 = none): a plain Sendable value under the lock.
    private let handle = Mutex<UInt>(0)

    func attach(_ route: OpaquePointer?) {
        let bits = UInt(bitPattern: route)
        handle.withLock { $0 = bits }
    }
    func detach() { handle.withLock { $0 = 0 } }

    func takeReading() -> LevelReading {
        handle.withLock { bits in
            var peak: Float = 0, rms: Float = 0
            SSRouteTakeMeter(OpaquePointer(bitPattern: bits), &peak, &rms)
            return LevelReading(peak: peak, rms: rms)
        }
    }
}
