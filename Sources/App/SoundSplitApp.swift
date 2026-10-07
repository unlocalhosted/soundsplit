import AppKit
import SwiftUI

/// Entry point. `--icon-gallery` and `--component-gallery` launch gallery-only apps that never build a
/// RouteStore, so a verification run can't start audio taps next to a running SoundSplit.
@main
enum SoundSplitMain {
    @MainActor static func main() {
        #if DEBUG
        if launchDebugTool() { return }
        #endif
        SingleInstance.ensure()   // a second copy hands over to the running one and exits
        SoundSplitApp.main()
    }

    #if DEBUG
    /// Galleries, previews and exports exist only in debug builds (`zsh scripts/build.sh`);
    /// release builds (`--release`) compile these entry points out.
    @MainActor private static func launchDebugTool() -> Bool {
        if let directory = MenuBarMarkExport.directory {
            MenuBarMarkExport.run(to: directory)   // docs only: PNGs of the menu-bar mark states, then exit
        } else if IconGallery.isRequested {
            IconGalleryApp.main()
        } else if AppRowGalleryLaunch.isRequested {
            AppRowGalleryApp.main()   // `--component-gallery`: fixtures only, no RouteStore (Sources/App/Popover)
        } else if let directory = OnboardingSnapshot.directory {
            OnboardingSnapshot.run(to: directory)   // offscreen PNGs of every onboarding scene, then exit
        } else if OnboardingPreviewLaunch.isRequested {
            OnboardingPreviewApp.main()   // `--onboarding-preview`: simulated adapters, no RouteStore/TCC (Sources/App/Onboarding)
        } else {
            return false
        }
        return true
    }
    #endif
}

struct SoundSplitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store: RouteStore
    @State private var onboarding: OnboardingCoordinator

    init() {
        LegacyMigration.run()
        let store = RouteStore()
        let catalog = RouteStoreOnboardingAdapter(store: store, activity: store.appAudio.activity)
        _store = State(initialValue: store)
        // Right-click on the menu-bar item works from launch; the panel re-configures with a
        // replay that also opens the onboarding window once it has appeared.
        let coordinator = OnboardingCoordinator(
            probe: SystemPermissionProbe(), catalog: catalog, requester: SystemPermissionRequester(),
            system: SystemOnboardingActions(), hasExistingRoutes: !store.routes.isEmpty)
        _onboarding = State(initialValue: coordinator)
        PanelMenu.shared.configure(store: store, replayOnboarding: { coordinator.replay() })
    }

    var body: some Scene {
        Window("SoundSplit", id: "routes") {
            SoundSplitPanel(store: store, onboarding: onboarding)
                .resolvesMotionPreference()
                .background(PanelWindowConfigurator(replacesBackground: false))
                .containerBackground(for: .window) { PanelFrost() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    store.shutdown()
                }
        }
        .windowResizability(.contentSize)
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
        MenuBarExtra {
            SoundSplitPanel(store: store, onboarding: onboarding)
                .resolvesMotionPreference()
                .background {
                    PanelFrost()
                        .overlay(Radius.shape(Radius.float).strokeBorder(AppRowPalette.rim, lineWidth: 0.5))
                        .clipShape(Radius.shape(Radius.float))
                        .ignoresSafeArea()
                }
                .background(PanelWindowConfigurator(replacesBackground: true))
        } label: {
            let mark = store.menuBarMark
            Image(nsImage: mark.cachedImage)
                .renderingMode(.template)
                .accessibilityLabel(mark.label)
        }
        .menuBarExtraStyle(.window)
    }
}
