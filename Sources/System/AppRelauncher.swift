import AppKit

/// Restarts SoundSplit as a fresh process, e.g. after System Audio Recording is
/// granted (macOS applies the new authorization to new processes).
enum AppRelauncher {
    enum Failure: LocalizedError {
        case notAnApplicationBundle(URL)
        var errorDescription: String? { "SoundSplit couldn’t relaunch itself. Quit and open it again." }
    }

    /// Opens a new instance of the running bundle, then terminates this one.
    /// If the new instance can't be opened, this instance keeps running and the
    /// error is thrown. Both instances coexist briefly; saved state must already
    /// be persisted before calling.
    @MainActor
    static func relaunch() async throws {
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app" else { throw Failure.notAnApplicationBundle(bundleURL) }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration)
        NSApp.terminate(nil)
    }
}
