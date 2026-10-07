import AppKit
import OSLog
import Sparkle

/// Sparkle 2 auto-updates (feed, EdDSA key and daily schedule live in Info.plist).
///
/// Started once at launch. Scheduled background checks run only in release builds that use the
/// real support folder: debug builds and isolated verification runs (`SOUNDSPLIT_SUPPORT_DIR`)
/// never check on their own, though "Check for Updates…" still works when chosen by hand.
@MainActor
final class SoftwareUpdater: NSObject, SPUUpdaterDelegate {
    static let shared = SoftwareUpdater()

    private let logger = Logger(subsystem: "com.unlocalhosted.soundsplit", category: "Updates")
    private var controller: SPUStandardUpdaterController?

    /// Background checks allowed for this run.
    nonisolated static var checksAutomatically: Bool {
        #if DEBUG
        false
        #else
        !SupportDirectory.isOverridden
        #endif
    }

    func start() {
        guard controller == nil else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        let version = Bundle(for: SPUUpdater.self).infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        logger.notice("Sparkle \(version, privacy: .public) started; automatic checks \(Self.checksAutomatically ? "on" : "off", privacy: .public)")
    }

    /// False while a check or update is already in progress (the menu item is disabled then).
    var canCheckForUpdates: Bool { controller?.updater.canCheckForUpdates ?? false }

    func checkForUpdates() {
        NSApp.activate()
        controller?.checkForUpdates(nil)
    }

    nonisolated func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard updateCheck == .updatesInBackground, !Self.checksAutomatically else { return }
        throw NSError(domain: SUSparkleErrorDomain, code: Int(SUError.noUpdateError.rawValue),
                      userInfo: [NSLocalizedDescriptionKey: "Automatic update checks are off for this build."])
    }
}
