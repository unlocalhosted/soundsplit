import SwiftUI

// The app row's inputs and the one derivation from data to picture (the state table).
// Rendering lives in AppRow.swift; nothing here draws.

/// Where the chip says the sound lands. For "Same as Mac" it is the Mac's current output;
/// for a chosen device it is that device, even while it is away.
struct AppRowDestination: Equatable, Sendable {
    /// Device UID. Stable identity for change detection (the jump).
    var id: String
    /// Full name, spoken by VoiceOver ("Desk Speakers").
    var name: String
    /// What fits in the chip and in a three-word status ("Desk", "AirPods").
    var shortName: String
    var transport: DeviceTransport
    /// True when this device is the Mac's own current output. The whoosh never plays toward it.
    var isMacOutput: Bool

    init(id: String, name: String, shortName: String? = nil, transport: DeviceTransport, isMacOutput: Bool = false) {
        self.id = id
        self.name = name
        self.shortName = shortName ?? name
        self.transport = transport
        self.isMacOutput = isMacOutput
    }
}

/// The one action a status line can offer.
enum AppRowAction: Sendable, Hashable {
    /// Paused → on again.
    case resume
    /// Capture failed → try again.
    case retry
    /// Permission denied → open System Settings at System Audio Recording.
    case openSettings

    var title: String {
        switch self {
        case .resume: "Resume"
        case .retry: "Try again"
        case .openSettings: "Allow in Settings"
        }
    }

    /// The shortest honest wording, for a narrow level-bar track.
    var shortTitle: String {
        switch self {
        case .resume: "Resume"
        case .retry: "Retry"
        case .openSettings: "Allow"
        }
    }
}

/// Set by the parent in the same transaction as the data change when the *user* picked a
/// new "Plays on". A destination change without a new `id` is treated as the Mac moving
/// underneath a Same-as-Mac row (a follow: glint + squash, no travel, no sound).
struct AppRowJump: Equatable, Sendable {
    var id: Int
    var userCaused: Bool = true
}

/// Everything the row shows for one data state. Pure function of `AppAudioRow` + destination.
struct AppRowPresentation: Equatable {
    enum Kind: Equatable {
        /// No saved setting: plays exactly as without SoundSplit. No tap, so no honest level.
        case notCustomised(playing: Bool)
        case starting, permissionPending, ready, live, paused
        case deviceMissing, appNotRunning
        case permissionDenied, captureFailed
    }

    /// What the connection slot between the name and the chip draws.
    enum Line: Equatable {
        /// Thin neutral baseline; a static "playing" mark in the middle when the app is playing.
        case neutral(playing: Bool)
        /// Dotted; accent dots light once toward the chip.
        case sweep
        /// Live meter: rolling level history, app tint → device accent.
        case meter
        /// Route on, silent: calm flat gradient baseline, low opacity.
        case rest
        /// Paused: last meter shape frozen and frosted, gate bars in the middle.
        case frozen
        /// Device away: dotted, dots brighten in sequence toward the device.
        case calling
        /// App not open: dotted, dim, still.
        case dormant
        /// Permission: frosted bar, lock in the middle; keyhole breathes while macOS asks.
        case locked(asking: Bool)
        /// Capture failed: halves recoil, × at the break.
        case broken
    }

    /// The chip's frosted-glass grammar (VISUAL_LANGUAGE §13).
    enum Glass: Equatable {
        /// "Same as Mac": nothing placed here, so no glass object.
        case none
        case rest
        /// Thinner frost while starting.
        case thinning
        /// Frost thins and the app's tint glows through ∝ level.
        case backlit
        /// Densified, tint drained to cool grey, content greyscale.
        case blocked
    }

    /// A state's words and single action, drawn inline in the level-bar track (the row never grows a
    /// second line). `shortWords` is the fallback when the full words don't fit the track.
    struct Status: Hashable {
        var words: String?
        var shortWords: String?
        var tone: RouteStatusTone?
        var action: AppRowAction?
    }

    let kind: Kind
    let line: Line
    let glass: Glass
    /// The chosen device is shown dimmed (away).
    let deviceDimmed: Bool
    /// The app icon wears a frost veil (paused, not open).
    let iconFrosted: Bool
    /// Name in secondary colour (quiet rows).
    let quiet: Bool
    let status: Status?
    /// The volume number may be changed. Off while the route is paused or blocked (permission,
    /// capture failure): the number stays visible, dimmed. Same-as-Mac rows stay adjustable (below
    /// 100 % creates the route, AppAudioList semantics).
    let volumeAdjustable: Bool
    /// Spoken state word(s) inside the row sentence.
    let stateWords: String

    init(row: AppAudioRow, destination: AppRowDestination) {
        let kind: Kind = switch row.routeState {
        case nil: .notCustomised(playing: row.isPlaying)
        case .starting?: .starting
        case .permissionPending?: .permissionPending
        case .ready?: .ready
        case .live?: .live
        case .paused?: .paused
        case .attention(.deviceMissing)?: .deviceMissing
        case .attention(.appNotRunning)?: .appNotRunning
        case .error(.permissionDenied)?: .permissionDenied
        case .error(.captureFailed)?: .captureFailed
        }
        self.kind = kind
        let followsMac = row.playsOn == .sameAsMac

        switch kind {
        case .notCustomised(let playing):
            line = .neutral(playing: playing); glass = .none; status = nil
            stateWords = playing ? "playing" : "quiet"
        case .starting:
            line = .sweep; glass = followsMac ? .none : .thinning; status = nil
            stateWords = "starting"
        case .permissionPending:
            line = .locked(asking: true); glass = followsMac ? .none : .blocked
            status = Status(words: "Check macOS prompt", shortWords: "Asking", tone: nil, action: nil)
            stateWords = "waiting for macOS"
        case .ready:
            line = .rest; glass = followsMac ? .none : .rest; status = nil
            stateWords = "quiet"
        case .live:
            line = .meter; glass = followsMac ? .none : .backlit; status = nil
            stateWords = "playing"
        case .paused:
            line = .frozen; glass = followsMac ? .none : .blocked
            status = Status(words: "Paused", shortWords: nil, tone: nil, action: .resume)
            stateWords = "paused"
        case .deviceMissing:
            line = .calling; glass = followsMac ? .none : .rest
            status = Status(words: "\(destination.shortName) away · on Mac", shortWords: "On Mac", tone: .attention, action: nil)
            stateWords = "\(destination.shortName) away, playing on Mac"
        case .appNotRunning:
            line = .dormant; glass = followsMac ? .none : .rest; status = nil
            stateWords = "not open"
        case .permissionDenied:
            line = .locked(asking: false); glass = followsMac ? .none : .blocked
            status = Status(words: nil, shortWords: nil, tone: .error, action: .openSettings)
            stateWords = "needs access"
        case .captureFailed:
            line = .broken; glass = followsMac ? .none : .blocked
            status = Status(words: "Couldn’t connect", shortWords: nil, tone: .error, action: .retry)
            stateWords = "couldn’t connect"
        }
        deviceDimmed = kind == .deviceMissing
        iconFrosted = kind == .paused || kind == .appNotRunning
        quiet = switch kind {
        case .notCustomised(let playing): !playing
        case .live, .starting: false
        default: !row.isPlaying
        }
        volumeAdjustable = switch kind {
        case .paused, .permissionPending, .permissionDenied, .captureFailed: false
        default: true
        }
    }

    var isLive: Bool { kind == .live }
    var isError: Bool { kind == .permissionDenied || kind == .captureFailed }

    /// The row as one sentence: "Spotify, playing, plays on Desk Speakers, volume 80 percent".
    static func sentence(row: AppAudioRow, destination: AppRowDestination, stateWords: String) -> String {
        let where_ = row.playsOn == .sameAsMac ? "Same as Mac" : destination.name
        return "\(row.name), \(stateWords), plays on \(where_), volume \(Int((row.volume * 100).rounded())) percent"
    }

    /// Polite announcement for a meaningful change into this state; nil for level-driven flips.
    func announcement(appName: String, destination: AppRowDestination, from old: Kind) -> String? {
        switch kind {
        case .captureFailed: return "\(appName) couldn’t connect."
        case .permissionDenied: return "\(appName) needs access."
        case .permissionPending: return "\(appName) is waiting for macOS."
        case .deviceMissing: return "\(destination.shortName) away. \(appName) plays on the Mac for now."
        case .paused: return "\(appName) paused."
        case .ready, .live:
            switch old {
            case .deviceMissing, .captureFailed, .permissionDenied, .permissionPending, .paused:
                return "\(appName) plays on \(destination.name) again."
            default: return nil
            }
        default: return nil
        }
    }
}
