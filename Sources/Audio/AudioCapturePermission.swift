import CoreAudio
import Darwin
import Foundation

/// System Audio Recording (TCC service `kTCCServiceAudioCapture`) authorization.
///
/// macOS has no public API to read or request this permission. The strategy:
/// 1. TCC preflight (`TCCAccessPreflight`, private TCC.framework, resolved with
///    dlsym). It is read-only: it never shows a prompt and never starts audio.
///    Observed results: 0 = granted, 1 = denied, anything else = not decided yet.
/// 2. If that symbol is ever unavailable, fall back to creating and immediately
///    destroying a private, unmuted process tap over zero processes
///    (`SSProbeProcessTap`). No aggregate device or IOProc is created, so no audio
///    stream runs. Observed on macOS 26 (2026-10-06) from an undecided process:
///    creation returned noErr immediately, did not block, and left the TCC
///    preflight at "not decided", i.e. creating a tap alone did not record a
///    decision. Reports indicate a denied tap also creates fine and later
///    delivers silence (not verified here), so success maps to `.undetermined`
///    and only an outright failure maps to `.denied` (heuristic).
///
/// The private symbol may change in a future macOS; the fallback keeps `probe()`
/// safe, just less precise.
enum AudioCapturePermission {
    enum Status: Sendable, Equatable {
        case granted, denied, undetermined
    }

    static func probe() -> Status {
        if let result = tccPreflight() {
            return switch result {
            case 0: .granted
            case 1: .denied
            default: .undetermined
            }
        }
        return SSProbeProcessTap() == noErr ? .undetermined : .denied
    }

    /// Yields the current status immediately, then again whenever it changes,
    /// checking every `interval`. Cancel the consuming task to stop polling.
    static func updates(every interval: Duration = .seconds(2)) -> AsyncStream<Status> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .utility) {
                var last: Status?
                while !Task.isCancelled {
                    let status = probe()
                    if status != last {
                        continuation.yield(status)
                        last = status
                    }
                    try? await Task.sleep(for: interval)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Raw `TCCAccessPreflight` result, or nil when the SPI cannot be resolved.
    static func tccPreflight() -> Int? {
        guard let function = preflightFunction else { return nil }
        return Int(function(service, nil))
    }

    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32
    private nonisolated(unsafe) static let service = "kTCCServiceAudioCapture" as CFString
    private static let preflightFunction: Preflight? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_LAZY),
              let symbol = dlsym(handle, "TCCAccessPreflight") else { return nil }
        return unsafeBitCast(symbol, to: Preflight.self)
    }()
}
