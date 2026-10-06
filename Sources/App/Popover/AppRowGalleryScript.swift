import AppKit

/// Debug-only scripted reproductions for the component gallery (performance measurement).
///
/// `--gallery-script=follow`  toggles the Mac's output once, 1.5 s after launch.
/// `--gallery-script=stress`  toggles it every 300 ms, ten times, starting at 1.5 s.
/// `--gallery-script=steady`  no events (steady-state CPU).
/// `--gallery-script=volume`  scrubs Music's volume number at 30 Hz for ~4.5 s, starting at 1.5 s, then once more at 8 s.
///
/// Every script orders the window to the front without activating the app, so measurements run
/// on an unoccluded window (an occluded window draws nothing and reads as near-zero CPU) without
/// taking keyboard focus.
///
/// Unlike `--gallery-demo`, sounds are not force-suppressed: they follow `--gallery-sounds`.
/// One token (`=value`) on purpose: a bare value argument is delivered as a file to open.
enum AppRowGalleryScript: String {
    case follow, stress, steady, volume

    static var requested: AppRowGalleryScript? {
        let prefix = "--gallery-script="
        guard let arg = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix(prefix) }) else { return nil }
        return AppRowGalleryScript(rawValue: String(arg.dropFirst(prefix.count)))
    }

    @MainActor func run(on model: AppRowGalleryModel) {
        let toggles = switch self { case .follow: 1; case .stress: 10; case .steady, .volume: 0 }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            for window in NSApp.windows where window.isVisible { window.orderFrontRegardless() }
            try? await Task.sleep(for: .milliseconds(1200))
            for i in 0..<toggles {
                if i > 0 { try? await Task.sleep(for: .milliseconds(300)) }
                model.toggleMacOutput()
            }
            if self == .volume {
                await model.scrubVolume()
                try? await Task.sleep(for: .seconds(2))
                await model.scrubVolume()
            }
        }
    }
}
