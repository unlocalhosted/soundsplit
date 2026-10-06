import Foundation

/// The single user-facing state of one route, derived by `RouteStore.state(for:)`.
/// Each case maps to one colour, glyph and verb in the UI (see docs/UX_REVIEW.md §4).
enum RouteState: Equatable {
    case paused
    case starting
    case permissionPending
    case ready
    case live
    case attention(AttentionReason)
    case error(ErrorReason)

    /// Stable machine-readable form, written to status.json. Do not localise or rename.
    var code: String {
        switch self {
        case .paused: "paused"
        case .starting: "starting"
        case .permissionPending: "permissionPending"
        case .ready: "ready"
        case .live: "live"
        case .attention(let reason): "attention.\(reason.code)"
        case .error(let reason): "error.\(reason.code)"
        }
    }

    /// States where macOS System Audio Recording access is the thing to look at.
    var isPermissionRelated: Bool {
        switch self {
        case .permissionPending, .error(.permissionDenied): true
        default: false
        }
    }
}

/// Self-healing: the route resumes on its own when the condition clears.
enum AttentionReason: Equatable {
    case deviceMissing(name: String)
    case appNotRunning(name: String)

    var code: String {
        switch self {
        case .deviceMissing: "deviceMissing"
        case .appNotRunning: "appNotRunning"
        }
    }
}

/// Needs the user: the route stays stopped until Retry, a route change, or wake.
enum ErrorReason: Equatable {
    case permissionDenied
    case captureFailed(message: String)

    var code: String {
        switch self {
        case .permissionDenied: "permissionDenied"
        case .captureFailed: "captureFailed"
        }
    }

    /// The one place engine errors become route errors.
    /// Today the engine throws an NSError whose description is
    /// "<stage> failed (<OSStatus>). Check System Settings …" (AudioBridge.mm), so this
    /// parses the stage. Creating the process tap is the step macOS gates behind
    /// System Audio Recording access, so a failure there is treated as a denial.
    /// When the engine throws a typed `AudioRouteError`, switch on it here instead.
    init(from error: Error) {
        let message = error.localizedDescription
        if message.hasPrefix("Create process tap failed") {
            self = .permissionDenied
        } else {
            self = .captureFailed(message: message)
        }
    }
}

/// An engine failure as recorded by the store: the classified reason plus the
/// engine's original text, shown verbatim until the recovery UI is redesigned.
struct RouteFailure: Equatable {
    let reason: ErrorReason
    let detail: String

    init(_ error: Error) {
        reason = ErrorReason(from: error)
        detail = error.localizedDescription
    }
}
