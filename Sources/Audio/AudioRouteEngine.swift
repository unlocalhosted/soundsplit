import Foundation

// Actor owns native lifecycle off the UI executor. Callback stays entirely C++.
actor AudioRouteEngine {
    private var handle: OpaquePointer?

    func start(bundleID: String, appBundlePath: String, output: AudioDevice, volume: Float) throws {
        stop()
        var message = [CChar](repeating: 0, count: 512)
        handle = bundleID.withCString { bundle in
            appBundlePath.withCString { path in SSRouteCreate(bundle, path, output.id, &message, UInt32(message.count)) }
        }
        guard handle != nil else {
            let description = message.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            throw NSError(domain: "SplitSound", code: 1, userInfo: [NSLocalizedDescriptionKey: description])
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
