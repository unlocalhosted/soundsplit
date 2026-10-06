import AppKit

/// Where one app's sound comes out. The user-facing words are "Plays on".
enum PlaysOn: Hashable, Sendable {
    /// Follows the Mac's own output (the system default). Shown as "Same as Mac".
    case sameAsMac
    /// A specific output, remembered by UID; `name` is the last known display name,
    /// so a disconnected device can still be shown.
    case device(uid: String, name: String)

    /// The persisted form: `AudioRoute.outputUID`.
    var outputUID: String {
        switch self {
        case .sameAsMac: AudioRoute.systemDefaultOutputUID
        case .device(let uid, _): uid
        }
    }

    init(route: AudioRoute) {
        self = route.outputUID == AudioRoute.systemDefaultOutputUID
            ? .sameAsMac : .device(uid: route.outputUID, name: route.outputName)
    }
}

/// One app as the list shows it: who it is, whether it's making sound, where it
/// plays and how loud. The route behind it is an implementation detail.
struct AppAudioRow: Identifiable, Equatable {
    /// Why the row is in the list. Also its canonical section, in this order.
    enum Membership: Int, Comparable, Sendable {
        /// Producing sound right now.
        case playing
        /// Not playing, but the user changed it (has a saved setting) or pinned it.
        case kept
        /// Not playing and not kept; stays visible for `AppAudioList.graceWindow`
        /// after it stopped or after the user last touched it.
        case recent

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

        var code: String {
            switch self {
            case .playing: "playing"
            case .kept: "kept"
            case .recent: "recent"
            }
        }
    }

    let bundleID: String
    let name: String
    let icon: NSImage?
    let url: URL?
    let isPlaying: Bool
    let playsOn: PlaysOn
    /// 0…1. 1 is the app's own level (no change).
    let volume: Float
    let isPinned: Bool
    /// The saved route's state, or nil when the app has no saved setting and
    /// plays exactly as it would without SoundSplit (no tap is running).
    let routeState: RouteState?
    let membership: Membership

    var id: String { bundleID }

    /// The user changed where it plays or how loud it is.
    var isCustomised: Bool { playsOn != .sameAsMac || volume < 1 }
}
