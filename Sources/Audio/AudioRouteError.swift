import CoreAudio
import Foundation

/// Why a route could not start. `errorDescription` is plain language for people;
/// `diagnostic` keeps the failing stage and raw OSStatus for logs and support.
enum AudioRouteError: LocalizedError, Sendable, Equatable {
    case permissionDenied(stage: String, status: OSStatus)
    case unsupportedFormat(deviceUID: String, stage: String, status: OSStatus)
    case deviceUnavailable(deviceUID: String, stage: String, status: OSStatus)
    case captureFailed(stage: String, status: OSStatus)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            "SoundSplit isn’t allowed to hear other apps yet. Turn on SoundSplit in System Settings > Privacy & Security > System Audio Recording, then relaunch SoundSplit."
        case .unsupportedFormat:
            "This output uses an audio format SoundSplit can’t play to. Choose another output."
        case .deviceUnavailable:
            "This output disconnected or is being used exclusively by another app. Reconnect it or choose another output."
        case .captureFailed:
            "SoundSplit couldn’t start capturing this app’s sound. Try again."
        }
    }

    var stage: String {
        switch self {
        case let .permissionDenied(stage, _), let .unsupportedFormat(_, stage, _),
             let .deviceUnavailable(_, stage, _), let .captureFailed(stage, _): stage
        }
    }

    var status: OSStatus {
        switch self {
        case let .permissionDenied(_, status), let .unsupportedFormat(_, _, status),
             let .deviceUnavailable(_, _, status), let .captureFailed(_, status): status
        }
    }

    /// e.g. `Start app capture failed: 1852797029 ('nope')`.
    var diagnostic: String {
        var text = "\(stage) failed: \(status) (\(Self.fourCC(status)))"
        switch self {
        case let .unsupportedFormat(uid, _, _), let .deviceUnavailable(uid, _, _): text += " device=\(uid)"
        default: break
        }
        return text
    }

    static func fourCC(_ status: OSStatus) -> String {
        let value = UInt32(bitPattern: status)
        let bytes = [24, 16, 8, 0].map { UInt8((value >> UInt32($0)) & 0xFF) }
        guard bytes.allSatisfy({ (0x20...0x7E).contains($0) }) else { return "\(status)" }
        return "'" + String(decoding: bytes, as: UTF8.self) + "'"
    }
}

extension AudioRouteError {
    /// Maps a native setup failure to a typed error.
    ///
    /// Confidence notes (Core Audio does not document TCC-specific statuses):
    /// - The TCC preflight (`AudioCapturePermission.probe()`) is the authoritative
    ///   signal. When it says `.granted`, no failure is reported as a permission
    ///   problem; when it says `.denied`, failures on capture-side stages are.
    /// - Without a definite preflight answer, `'nope'` (IllegalOperation) and
    ///   `'!hog'` (Permissions) on capture-side stages are *heuristically* treated as
    ///   denial. Neither is documented as the TCC code.
    /// - A denied process tap is commonly reported to *succeed* and deliver silence
    ///   rather than fail; that case cannot surface here and needs the probe.
    /// - Output-side stages talk to a real device: `'!dat'` is the bridge's own
    ///   float32 check (high confidence); `'!obj'`/`'!dev'`/`'stop'`/`'nrdy'` mean
    ///   the device object went away or isn't running (high confidence); `'!hog'`
    ///   means another process holds it in hog mode (high confidence).
    static func from(stage rawStage: SSRouteStage, status: OSStatus, outputUID: String,
                     permission: AudioCapturePermission.Status) -> AudioRouteError {
        let stage = Self.name(of: rawStage)
        switch rawStage {
        case .validateOutputFormat, .connectOutput, .startOutput:
            switch status {
            case kAudioDeviceUnsupportedFormatError:
                return .unsupportedFormat(deviceUID: outputUID, stage: stage, status: status)
            case kAudioHardwareBadObjectError, kAudioHardwareBadDeviceError, kAudioHardwareNotRunningError,
                 kAudioHardwareNotReadyError, kAudioDevicePermissionsError:
                return .deviceUnavailable(deviceUID: outputUID, stage: stage, status: status)
            default:
                return .captureFailed(stage: stage, status: status)
            }
        default:
            switch permission {
            case .denied: return .permissionDenied(stage: stage, status: status)
            case .granted: return .captureFailed(stage: stage, status: status)
            case .undetermined:
                if status == kAudioHardwareIllegalOperationError || status == kAudioDevicePermissionsError {
                    return .permissionDenied(stage: stage, status: status)
                }
                return .captureFailed(stage: stage, status: status)
            }
        }
    }

    static func name(of stage: SSRouteStage) -> String {
        switch stage {
        case .createTap: "Create process tap"
        case .createCaptureDevice: "Create private capture device"
        case .validateCaptureFormat: "Validate capture format"
        case .validateOutputFormat: "Validate output format"
        case .connectOutput: "Connect speaker playback"
        case .startOutput: "Start speaker playback"
        case .connectCapture: "Connect app capture"
        case .startCapture: "Start app capture"
        case .none: "Route setup"
        @unknown default: "Route setup"
        }
    }
}
