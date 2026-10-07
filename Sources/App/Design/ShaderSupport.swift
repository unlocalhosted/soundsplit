import Foundation
import Metal

/// Whether SwiftUI shader effects (`ShaderLibrary.default`) can run. A missing default.metallib
/// (a build that skipped the Metal step) or no Metal device does not crash SwiftUI: every
/// effect silently draws nothing useful (the volume wheel became a blank white bar). Views ask
/// this once and take their plain, non-shader rendering instead. `--fault=no-metal` forces it off.
enum ShaderSupport {
    static let isAvailable: Bool = {
        guard !Fault.isActive(.noMetal) else { return false }
        return Bundle.main.url(forResource: "default", withExtension: "metallib") != nil
            && MTLCreateSystemDefaultDevice() != nil
    }()
}
