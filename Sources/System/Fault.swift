import Foundation

/// Fault injection for verification runs: `--fault=<name>[,<name>…]` on the command line.
/// Each fault drives a real recovery path through the app's normal code; none is reachable
/// without the flag. File faults need no flag: point `SOUNDSPLIT_SUPPORT_DIR` at a scratch
/// folder holding a corrupt routes.json, or make that folder read-only.
enum Fault: String, CaseIterable, Sendable {
    /// Simulates `kAudioHardwarePropertyServiceRestarted` 5 s after launch (coreaudiod restart).
    case coreaudiodRestart = "coreaudiod-restart"
    /// Engines report a frozen playback-callback counter, as a device that stopped calling back.
    case outputStall = "output-stall"
    /// SwiftUI shaders are treated as unavailable (as with a missing default.metallib or no Metal
    /// device): every shader effect takes its plain fallback.
    case noMetal = "no-metal"

    static let active: Set<Fault> = {
        var faults = Set<Fault>()
        #if DEBUG   // release builds ignore fault flags
        for argument in CommandLine.arguments where argument.hasPrefix("--fault=") {
            for name in argument.dropFirst("--fault=".count).split(separator: ",") {
                if let fault = Fault(rawValue: String(name)) { faults.insert(fault) }
            }
        }
        #endif
        return faults
    }()

    static func isActive(_ fault: Fault) -> Bool { active.contains(fault) }
}
