import Foundation

/// Where SoundSplit keeps its files: `~/Library/Application Support/SoundSplit/` (pre-release
/// builds used `SplitSound/`; `LegacyMigration` copies it across once). `SOUNDSPLIT_SUPPORT_DIR`
/// points a verification run at a scratch folder, so file faults (corrupt JSON, a read-only
/// volume) can be exercised without touching the owner's real routes.
enum SupportDirectory {
    static let url: URL = {
        if let override = ProcessInfo.processInfo.environment["SOUNDSPLIT_SUPPORT_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("SoundSplit", isDirectory: true)
    }()

    static var isOverridden: Bool { ProcessInfo.processInfo.environment["SOUNDSPLIT_SUPPORT_DIR"]?.isEmpty == false }
}

/// routes.json, read and written so a bad file never silently costs the user their routes.
///
/// - Missing file: no routes, nothing to say.
/// - Unreadable file (permissions, I/O error): no routes, a notice, and saving is switched off
///   so the file on disk is never overwritten with an empty list.
/// - Corrupt or partial JSON: the file is renamed to `routes.corrupt-<time>.json` (kept, never
///   deleted), the last good copy (`routes.backup.json`, refreshed on every good load) is used
///   if there is one, and a notice says what happened.
/// - Some entries unreadable: the readable ones load, the original file is kept aside the same way.
struct RoutesFile {
    struct Loaded {
        var routes: [AudioRoute]
        /// Plain-language explanation for the panel, when something needed recovering.
        var notice: String?
        /// False when saving would overwrite a file we could not read or set aside.
        var canSave: Bool
    }

    let directory: URL
    var file: URL { directory.appendingPathComponent("routes.json") }
    var backup: URL { directory.appendingPathComponent("routes.backup.json") }

    func load(now: Date = Date()) -> Loaded {
        let manager = FileManager.default
        guard manager.fileExists(atPath: file.path) else { return Loaded(routes: [], notice: nil, canSave: true) }
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch {
            return Loaded(routes: [], notice: "SoundSplit can’t read its saved routes, so changes won’t be saved until it can. (\(error.localizedDescription))",
                          canSave: false)
        }
        switch Self.decode(data) {
        case .some(let decoded) where decoded.dropped == 0:
            try? data.write(to: backup, options: .atomic) // last known good
            return Loaded(routes: decoded.routes, notice: nil, canSave: true)
        case .some(let decoded):
            guard let aside = setAside(now: now) else {
                return Loaded(routes: decoded.routes, notice: "Some saved routes couldn’t be read. Changes won’t be saved until the settings folder is writable.", canSave: false)
            }
            let count = decoded.dropped == 1 ? "One saved route" : "\(decoded.dropped) saved routes"
            try? save(decoded.routes) // the readable ones survive the next launch even if nothing changes
            return Loaded(routes: decoded.routes, notice: "\(count) couldn’t be read and \(decoded.dropped == 1 ? "was" : "were") kept aside in \(aside).", canSave: true)
        case .none:
            guard let aside = setAside(now: now) else {
                return Loaded(routes: [], notice: "Saved routes couldn’t be read. Changes won’t be saved until the settings folder is writable.", canSave: false)
            }
            if let backupData = try? Data(contentsOf: backup), let restored = Self.decode(backupData), !restored.routes.isEmpty {
                try? save(restored.routes)
                return Loaded(routes: restored.routes, notice: "Saved routes were damaged, so SoundSplit restored the last good copy. The damaged file is in \(aside).", canSave: true)
            }
            return Loaded(routes: [], notice: "Saved routes were damaged and kept aside in \(aside). SoundSplit started with none.", canSave: true)
        }
    }

    func save(_ routes: [AudioRoute]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(routes).write(to: file, options: .atomic)
    }

    /// Renames routes.json out of the way; returns the new file name, or nil if it couldn't move.
    private func setAside(now: Date) -> String? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let name = "routes.corrupt-\(formatter.string(from: now)).json"
        do {
            try FileManager.default.moveItem(at: file, to: directory.appendingPathComponent(name))
            return name
        } catch {
            return nil
        }
    }

    /// nil when the data isn't a JSON array at all; otherwise the entries that decode.
    static func decode(_ data: Data) -> (routes: [AudioRoute], dropped: Int)? {
        guard let entries = try? JSONDecoder().decode([Lossy<AudioRoute>].self, from: data) else { return nil }
        var seen = Set<String>()
        var routes: [AudioRoute] = []
        for case .some(let route) in entries.map(\.value) where seen.insert(route.appBundleID).inserted {
            routes.append(route) // one route per app: the store assumes it
        }
        return (routes, entries.count - entries.filter { $0.value != nil }.count)
    }
}

/// Decodes one array element without failing the whole array.
private struct Lossy<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}
