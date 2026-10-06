import AppKit
import SwiftUI

/// Entry point. `--icon-gallery` and `--component-gallery` launch gallery-only apps that never build a
/// RouteStore, so a verification run can't start audio taps next to a running SoundSplit.
@main
enum SoundSplitMain {
    @MainActor static func main() {
        if IconGallery.isRequested {
            IconGalleryApp.main()
        } else if AppRowGalleryLaunch.isRequested {
            AppRowGalleryApp.main()   // `--component-gallery`: fixtures only, no RouteStore (Sources/App/Popover)
        } else if OnboardingPreviewLaunch.isRequested {
            OnboardingPreviewApp.main()   // `--onboarding-preview`: simulated adapters, no RouteStore/TCC (Sources/App/Onboarding)
        } else {
            SoundSplitApp.main()
        }
    }
}

struct SoundSplitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store: RouteStore
    @State private var onboarding: OnboardingCoordinator
    @Environment(\.openWindow) private var openWindow

    init() {
        let store = RouteStore()
        let adapter = RouteStoreOnboardingAdapter(store: store, activity: store.appAudio.activity)
        _store = State(initialValue: store)
        _onboarding = State(initialValue: OnboardingCoordinator(
            probe: SystemPermissionProbe(), catalog: adapter, routes: adapter,
            system: SystemOnboardingActions(), hasExistingRoutes: !store.routes.isEmpty))
    }

    var body: some Scene {
        Window("SoundSplit", id: "routes") {
            RoutesView(store: store)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    store.shutdown()
                }
        }
        .defaultSize(width: 560, height: 680)
        .defaultLaunchBehavior(onboarding.presentsAtLaunch ? .suppressed : .automatic)
        Window("Welcome to SoundSplit", id: OnboardingWindow.id) {
            OnboardingRootView(coordinator: onboarding)
                .containerBackground(for: .window) { OnboardingBackdrop() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    store.shutdown()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .windowBackgroundDragBehavior(.enabled)
        .defaultWindowPlacement { _, _ in WindowPlacement(.center) }
        .defaultLaunchBehavior(onboarding.presentsAtLaunch ? .presented : .suppressed)
        .restorationBehavior(.disabled)
        MenuBarExtra("SoundSplit", systemImage: store.activeCount > 0 ? "speaker.wave.2.fill" : "speaker.wave.2") {
            Text(store.activeCount == 0 ? "No active routes" : "\(store.activeCount) active route\(store.activeCount == 1 ? "" : "s")")
            Text("Other audio: \(store.defaultOutputName)")
            Divider()
            Button("Audio routes…") {
                openWindow(id: "routes")
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
            Button("Pause all routes") { store.pauseAll() }.disabled(store.allPaused)
            Divider()
            Button("Quit SoundSplit") {
                store.shutdown()
                NSApplication.shared.terminate(nil)
            }.keyboardShortcut("q")
        }
    }
}
