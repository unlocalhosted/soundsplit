import AppKit
import Carbon

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let loginLaunch = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == keyAELaunchedAsLogInItem
            || event?.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil
        if loginLaunch {
            // Background launches never show onboarding; it waits for the next normal launch.
            LaunchContext.shared.isLoginLaunch = true
            DispatchQueue.main.async { NSApplication.shared.hide(nil) }
        }
        SoftwareUpdater.shared.start()
        SoundPlayer.shared.runDemoIfRequested()
    }
}
