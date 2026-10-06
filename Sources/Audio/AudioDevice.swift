import CoreAudio

struct AudioDevice: Identifiable, Hashable, Sendable {
    let id: AudioObjectID
    let uid: String
    let name: String
    let isBuiltIn: Bool
    /// Transport, model and resolved `DeviceKind` (see `DeviceIdentity`).
    var identity: DeviceIdentity = .unknown
}
