import Foundation
import os

/// One-time move from the pre-release identity (`dev.local.SplitSound`, folder `SplitSound`)
/// to the shipping one (`com.unlocalhosted.soundsplit`, folder `SoundSplit`). Runs before
/// anything reads settings or routes; never overwrites data that already exists in the new
/// place, and leaves the old copies behind untouched.
enum LegacyMigration {
    static let legacyBundleID = "dev.local.SplitSound"
    static let legacyFolderName = "SplitSound"
    private static let doneKey = "migration.legacyIdentity.done"

    static func run(defaults: UserDefaults = .standard, fileManager: FileManager = .default) {
        guard !defaults.bool(forKey: doneKey) else { return }
        let logger = Logger(subsystem: "com.unlocalhosted.soundsplit", category: "Launch")

        // Preferences: copy keys the new domain doesn't have yet.
        if let old = defaults.persistentDomain(forName: legacyBundleID), !old.isEmpty {
            var copied = 0
            for (key, value) in old where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
                copied += 1
            }
            logger.notice("Migrated \(copied) settings from \(legacyBundleID, privacy: .public)")
        }

        // Files: move the old support folder if the new one doesn't exist yet.
        if !SupportDirectory.isOverridden,
           let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let old = base.appendingPathComponent(legacyFolderName, isDirectory: true)
            let new = SupportDirectory.url
            if fileManager.fileExists(atPath: old.path), !fileManager.fileExists(atPath: new.path) {
                do {
                    try fileManager.copyItem(at: old, to: new)
                    logger.notice("Copied support files from \(old.path, privacy: .public)")
                } catch {
                    logger.error("Support folder migration failed: \(error.localizedDescription, privacy: .public)")
                    return   // try again next launch
                }
            }
        }
        defaults.set(true, forKey: doneKey)
    }
}
