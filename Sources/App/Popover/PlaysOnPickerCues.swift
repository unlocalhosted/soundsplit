import SwiftUI

/// The picker's two sound hooks, injected through the environment so fixtures never need Core Audio.
///
/// - `prepare` warms the arrival engine for a device as the list opens or an item is hovered,
///   so the landing chime is instant.
/// - `land` plays the device's landing chime *out of that device* at the row's arrival frame.
///
/// Both obey `SoundPlayer`'s gates (preference, macOS UI sounds, suppression, debounce).
struct PlaysOnCues: Sendable {
    var prepare: @MainActor @Sendable (PlaysOnDevice) -> Void
    var land: @MainActor @Sendable (PlaysOnDevice) -> Void

    /// Production: resolves the device by UID; a device that is gone gets no chime.
    static let live = PlaysOnCues(
        prepare: { device in
            guard SoundPlayer.shared.isAllowed, let output = output(uid: device.id) else { return }
            SoundPlayer.shared.prepareArrival(on: output)
        },
        land: { device in
            guard SoundPlayer.shared.isAllowed, let output = output(uid: device.id) else { return }
            SoundPlayer.shared.playArrival(on: output, kind: device.kind)
        })

    /// Component gallery: fixture devices don't exist, so the fixture's kind is auditioned on the
    /// Mac's current output. Silent unless the gallery runs with `--gallery-sounds`.
    static let audition = PlaysOnCues(
        prepare: { _ in },
        land: { device in
            guard SoundPlayer.shared.isAllowed else { return }
            let id = AudioHardwareCatalog.defaultOutput()
            guard let output = AudioHardwareCatalog.outputs().first(where: { $0.id == id }) else { return }
            SoundPlayer.shared.playArrival(on: output, kind: device.kind)
        })

    static let silent = PlaysOnCues(prepare: { _ in }, land: { _ in })

    @MainActor private static func output(uid: String) -> AudioDevice? {
        AudioHardwareCatalog.outputs().first { $0.uid == uid }
    }
}

private struct PlaysOnCuesKey: EnvironmentKey {
    static let defaultValue = PlaysOnCues.live
}

private struct PlaysOnSimulatedCursorKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var playsOnCues: PlaysOnCues {
        get { self[PlaysOnCuesKey.self] }
        set { self[PlaysOnCuesKey.self] = newValue }
    }

    /// Component gallery only: draw this item as keyboard-highlighted (for screenshots).
    var playsOnSimulatedCursor: String? {
        get { self[PlaysOnSimulatedCursorKey.self] }
        set { self[PlaysOnSimulatedCursorKey.self] = newValue }
    }
}
