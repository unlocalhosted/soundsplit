import AppKit
import SwiftUI

// What the stage shows, derived from the coordinator. Pure: no state, no effects.

/// A device as drawn: the real output (it decides where the sound goes) under a friendly,
/// generic name. Onboarding never shows product or user-given names (owner): "MacBook",
/// "Headphones", "Monitor", "Speaker".
struct StageDevice: Identifiable, Equatable {
    enum Role: Equatable { case mac, headphones }
    let device: AudioDevice
    let role: Role
    let x: CGFloat

    var id: String { device.uid }
    var name: String { OnboardingDeviceName.placeholder(for: device) }
    var kind: DeviceKind { device.identity.kind }
    var icon: Icon { kind.icon }
    var accent: Color { kind.glyphFamily.accent }
    var anchor: CGPoint { StageGeometry.anchor(x: x) }
}

/// Generic device names for onboarding copy and labels, from the device's kind.
enum OnboardingDeviceName {
    static func placeholder(for device: AudioDevice) -> String {
        switch device.identity.kind.category {
        case .builtIn: mac
        case .headphones: "Headphones"
        case .display: "Monitor"
        case .speaker, .airPlay, .interface, .virtual: "Speaker"
        }
    }

    /// This Mac, by form: a laptop is "MacBook", an iMac "iMac", anything else "Mac".
    static var mac: String {
        switch DeviceIdentity.thisMacForm {
        case .laptop: "MacBook"
        case .iMac: "iMac"
        default: "Mac"
        }
    }
}

/// An app as drawn: its real icon and brand colour, and the melody voice it carries.
struct StageApp: Identifiable, Equatable {
    enum Role: Equatable { case call, music, browser }
    let choice: AppChoice
    let role: Role

    var id: String { choice.id }
    /// The name people know the app by (the sound-source catalog's "Zoom", not the bundle's "zoom.us").
    var name: String { SoundSourceCatalog.source(forBundleID: choice.id)?.name ?? choice.name }
    /// What fits under a 34 pt icon ("Chrome", not "Google Chrome").
    var shortName: String { name.replacingOccurrences(of: "Google ", with: "").replacingOccurrences(of: "Microsoft ", with: "") }
    /// The melody voice this app carries.
    var voice: OnboardingMelody.Voice {
        switch role {
        case .call: .melody     // the call carries the tune, and goes to your headphones
        case .music: .bass
        case .browser: .sparkle
        }
    }

    @MainActor var icon: NSImage { SourceIcon.image(bundleID: choice.id, url: choice.url, name: choice.name) }
}

@MainActor
struct OnboardingStageModel {
    /// The Mac (left) and the headphones (right), when connected.
    let mac: StageDevice?
    let headphones: StageDevice?
    /// A call app, a music app and a browser: what plays now in those roles, else common installed ones.
    let apps: [StageApp]

    var devices: [StageDevice] { [mac, headphones].compactMap { $0 } }
    var isSingleDevice: Bool { headphones == nil }

    init(_ c: OnboardingCoordinator) {
        mac = c.macDevice.map { StageDevice(device: $0, role: .mac, x: StageGeometry.macX) }
        headphones = c.headphonesDevice.map { StageDevice(device: $0, role: .headphones, x: StageGeometry.headphonesX) }
        apps = Self.pickApps(playing: c.playingApps, installed: c.installedApp)
    }

    func device(_ id: String?) -> StageDevice? { devices.first { $0.id == id } }

    /// Scene 3's split: the call to the headphones (your call in your ears); music and browser stay
    /// on the Mac. With only the Mac, everything stays there.
    func splitDevice(for app: StageApp) -> StageDevice? {
        app.role == .call ? (headphones ?? mac) : mac
    }

    // MARK: Apps

    static let callApps = ["us.zoom.xos", "com.microsoft.teams2", "com.microsoft.teams", "com.apple.FaceTime"]
    static let musicApps = ["com.apple.Music", "com.spotify.client"]
    static let browserApps = ["com.google.Chrome", "com.apple.Safari", "company.thebrowser.Browser"]

    /// One app per role: something playing now in that category, else the first installed common one.
    static func pickApps(playing: [AppChoice], installed: (String) -> AppChoice?) -> [StageApp] {
        func category(_ id: String) -> SoundSourceCategory? { SoundSourceCatalog.source(forBundleID: id)?.category }
        var used = Set<String>()
        func pick(_ role: StageApp.Role, categories: Set<SoundSourceCategory>, fallbacks: [String]) -> StageApp? {
            let choice = playing.first { !used.contains($0.id) && category($0.id).map(categories.contains) == true }
                ?? fallbacks.lazy.filter { !used.contains($0) }.compactMap(installed).first
            guard let choice else { return nil }
            used.insert(choice.id)
            return StageApp(choice: choice, role: role)
        }
        return [
            pick(.call, categories: [.call], fallbacks: callApps),
            pick(.music, categories: [.music, .podcast, .video], fallbacks: musicApps),
            pick(.browser, categories: [.browser], fallbacks: browserApps),
        ].compactMap { $0 }
    }
}

// MARK: - Sound seam

/// The onboarding's one-shot cues. Real: `SoundPlayer`. Preview: the same player; arrivals for
/// simulated devices play on the real default output (the fake devices don't exist).
@MainActor protocol OnboardingCuePlaying: AnyObject {
    /// The window's corner "Play sounds" toggle (also mutes the melody).
    var isMuted: Bool { get set }
    func play(_ cue: SoundCue)
    /// Panned from → to; each -1 (left) … 1 (right).
    func whoosh(from: Float, to: Float)
    /// The landing chime, played out of the destination device itself.
    func arrival(on device: AudioDevice)
    func prepareArrival(on device: AudioDevice)
    /// The device the melody should actually use for `device` (preview: nil = default output).
    func melodyOutput(for device: AudioDevice) -> AudioDevice?
}

@MainActor final class SystemOnboardingCues: OnboardingCuePlaying {
    nonisolated init() {}
    var isMuted: Bool {
        get { !SoundPlayer.shared.playSounds }
        set { SoundPlayer.shared.playSounds = !newValue }
    }
    func play(_ cue: SoundCue) { SoundPlayer.shared.play(cue) }
    func whoosh(from: Float, to: Float) { SoundPlayer.shared.whoosh(from: from, to: to) }
    func arrival(on device: AudioDevice) { SoundPlayer.shared.playArrival(on: device) }
    func prepareArrival(on device: AudioDevice) { SoundPlayer.shared.prepareArrival(on: device) }
    func melodyOutput(for device: AudioDevice) -> AudioDevice? { device }
}

private struct OnboardingCuesKey: EnvironmentKey {
    nonisolated(unsafe) static let defaultValue: any OnboardingCuePlaying = SystemOnboardingCues()
}

extension EnvironmentValues {
    var onboardingCues: any OnboardingCuePlaying {
        get { self[OnboardingCuesKey.self] }
        set { self[OnboardingCuesKey.self] = newValue }
    }
}

// MARK: - Instrumentation

/// Seconds-to-aha: from the window appearing to the first time the sound is split. Logged in the preview.
@MainActor final class OnboardingStopwatch {
    static let shared = OnboardingStopwatch()
    var isLogging = false
    private var shownAt: ContinuousClock.Instant?
    private(set) var lastAha: Double?

    func windowShown() {
        shownAt = .now
        lastAha = nil
        log("window shown")
    }

    func aha() {
        guard let shownAt, lastAha == nil else { return }
        let d = ContinuousClock.now - shownAt
        lastAha = Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
        log(String(format: "aha %.2f s", lastAha!))
    }

    func log(_ message: String) {
        guard isLogging else { return }
        let t = shownAt.map { ContinuousClock.now - $0 }.map { Double($0.components.seconds) + Double($0.components.attoseconds) / 1e18 } ?? 0
        print(String(format: "[onboarding] %6.2f  %@", t, message))
        fflush(stdout)
    }
}
