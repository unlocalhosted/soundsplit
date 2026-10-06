import AppKit
import SwiftUI

// What the stage shows, derived from the coordinator. Pure: no state, no effects.

/// The source app as drawn: its real icon and brand colour (VISUAL_LANGUAGE §3).
struct StageApp: Equatable {
    let id: String
    let name: String
    let url: URL?

    @MainActor var icon: NSImage { SourceIcon.image(bundleID: id, url: url, name: name) }
    @MainActor var accent: Color { AppAccent.resolve(bundleID: id, url: url).color }

    init(_ choice: AppChoice) {
        id = choice.id
        name = choice.name
        url = choice.url
    }
}

/// A destination as drawn on the stage.
struct StageDevice: Identifiable, Equatable {
    let device: AudioDevice
    /// The Mac's own current output: where everything plays today.
    let isMacOutput: Bool
    /// Vertical centre of its card.
    let y: CGFloat

    var id: String { device.uid }
    var name: String { device.name }
    var kind: DeviceKind { device.identity.kind }
    var icon: Icon { kind.icon }
    var accent: Color { kind.glyphFamily.accent }
    var path: StagePath { StageLayout.path(toCardAt: y) }
    var cardFrame: CGRect {
        CGRect(x: StageLayout.cardX, y: y - StageLayout.card.height / 2,
               width: StageLayout.card.width, height: StageLayout.card.height)
    }
}

@MainActor
struct OnboardingStageModel {
    /// The staged app, or the loudest playing app before one is staged.
    let app: StageApp?
    /// Apps the ▾ can swap to (other playing apps).
    let swapChoices: [StageApp]
    let devices: [StageDevice]
    let destination: StageDevice?
    let mac: StageDevice?
    /// Nothing is playing and nothing is staged.
    let nothingPlaying: Bool
    /// The staged app is producing sound right now (pre-permission this is "playing", not a level).
    let appIsPlaying: Bool

    init(_ c: OnboardingCoordinator) {
        let playing = c.candidateApps
        let staged = c.context.appBundleID
        let stagedChoice = staged.flatMap { id in
            c.playingApps.first { $0.id == id } ?? c.recentApps.first { $0.id == id }
                ?? AppChoice(id: id, name: Self.displayName(bundleID: id), url: nil)
        }
        // UI-sound apps (keyboard clickers, chimes) don't count as "playing"; they stay swappable.
        let media = playing.filter { OnboardingCoordinator.isMedia($0.id) }
        let appChoice = stagedChoice ?? media.first
        app = appChoice.map(StageApp.init)
        swapChoices = playing.filter { $0.id != appChoice?.id }.map(StageApp.init)
        nothingPlaying = staged == nil && media.isEmpty
        appIsPlaying = appChoice.map { a in c.playingApps.contains { $0.id == a.id } } ?? false

        // Meeting apps' private devices are never offered (DeviceKind.Prominence.hidden).
        let offered = c.outputs.filter { $0.identity.kind.prominence != .hidden }
        let macUID = offered.first { $0.name == c.currentOutputName }?.uid
            ?? offered.first { $0.isBuiltIn }?.uid
        let chosen = c.context.destinationUID
        var ordered = offered.sorted { a, b in
            func rank(_ d: AudioDevice) -> Int { d.uid == macUID ? 0 : d.identity.kind.prominence == .primary ? 1 : 2 }
            return (rank(a), a.name) < (rank(b), b.name)
        }
        if ordered.count > StageLayout.maxDevices {
            // Keep the Mac and the chosen device; fill with the most prominent others, in order.
            let keep = Set([macUID, chosen].compactMap { $0 })
            var picked = Set(ordered.filter { keep.contains($0.uid) }.map(\.uid))
            for d in ordered where picked.count < StageLayout.maxDevices { picked.insert(d.uid) }
            ordered = ordered.filter { picked.contains($0.uid) }
        }
        // Only the Mac: it takes the top row and the bottom row is the "connect a device" slot.
        let rows = StageLayout.cardRows(count: ordered.count == 1 ? 2 : ordered.count)
        let stageDevices = ordered.enumerated().map { i, d in StageDevice(device: d, isMacOutput: d.uid == macUID, y: rows[i]) }
        devices = stageDevices
        mac = stageDevices.first { $0.isMacOutput }
        destination = chosen.flatMap { uid in stageDevices.first { $0.id == uid } }
    }

    /// The app's name when it isn't playing (resumed after a relaunch): from its bundle.
    private static func displayName(bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}

// MARK: - Sound seam

/// The onboarding's sounds. Real: `SoundPlayer`. Preview: the same player, muted unless
/// `--onboarding-sounds`, with arrivals played on the real default output (the fake devices don't exist).
@MainActor protocol OnboardingCuePlaying: AnyObject {
    /// The window's corner "Play sounds" toggle.
    var isMuted: Bool { get set }
    func play(_ cue: SoundCue)
    /// Panned source → destination; `from`/`to` are -1 (left) … 1 (right).
    func whoosh(from: Float, to: Float)
    /// The landing chime, played out of the destination device itself.
    func arrival(on device: AudioDevice)
    func prepareArrival(on device: AudioDevice)
    /// Seconds from the whoosh's start to its ping (the palette owns the real value).
    var whooshLanding: Double { get }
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
    var whooshLanding: Double { SoundPlayer.shared.palette.whooshLanding }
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

/// Seconds-to-aha: from the window appearing to the whoosh's ping landing. Printed in the preview.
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
        print(String(format: "[onboarding] %6.2f  %@  (wall %.3f)", t, message, Date().timeIntervalSince1970))
        fflush(stdout)
    }
}
