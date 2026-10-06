import AppKit

struct AppChoice: Identifiable, Hashable {
    let id: String
    let name: String
    let url: URL?

    @MainActor static func running() -> [AppChoice] {
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy != .prohibited, let url = app.bundleURL,
                  url.pathExtension == "app", !url.path.contains("/Contents/"),
                  !(url.path.hasPrefix("/System/Library/") && app.activationPolicy != .regular), let id = app.bundleIdentifier,
                  id != Bundle.main.bundleIdentifier, seen.insert(id).inserted else { return nil }
            return AppChoice(id: id, name: app.localizedName ?? id, url: url)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
