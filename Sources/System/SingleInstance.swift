import AppKit
import OSLog

/// One SoundSplit at a time. Two instances would each tap the same apps (double-muted taps,
/// two aggregates per app) and race on routes.json.
///
/// At launch, before any route starts: if another instance with this bundle ID is running,
/// wait up to `handoverWait` for it to quit (that is how `AppRelauncher` hands over, and how a
/// login launch meets a copy that is still shutting down). If it is still there, bring it
/// forward and exit quietly. Runs that point at their own support folder
/// (`SOUNDSPLIT_SUPPORT_DIR`) are isolated verification runs and are allowed alongside.
enum SingleInstance {
    static let handoverWait: TimeInterval = 5

    @MainActor static func ensure() {
        guard !SupportDirectory.isOverridden, let bundleID = Bundle.main.bundleIdentifier else { return }
        let own = ProcessInfo.processInfo.processIdentifier
        func others() -> [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != own && !$0.isTerminated }
        }
        guard !others().isEmpty else { return }
        let deadline = Date().addingTimeInterval(handoverWait)
        // Spin the run loop (not sleep) so `isTerminated` and the running-apps list stay current.
        while !others().isEmpty, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        guard let other = others().first else { return }
        Logger(subsystem: "com.unlocalhosted.soundsplit", category: "Launch")
            .notice("SoundSplit is already running (pid \(other.processIdentifier)); handing over and exiting")
        other.activate()
        exit(0)
    }
}
