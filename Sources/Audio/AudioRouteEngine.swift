import Foundation

// Actor owns native lifecycle off the UI executor. Callback stays entirely C++.
actor AudioRouteEngine {
    private var handle: OpaquePointer?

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
    }

    func stop() {
        SSRouteDestroy(handle)
        handle = nil
    }

    func setVolume(_ volume: Float) { SSRouteSetGain(handle, volume) }
    func metrics() -> (frames: UInt64, peak: Float, renderedFrames: UInt64, outputPeak: Float) {
        SSRouteRefreshSources(handle)
        return (SSRouteFrames(handle), SSRoutePeak(handle), SSRouteRenderedFrames(handle), SSRouteOutputPeak(handle))
    }
}
