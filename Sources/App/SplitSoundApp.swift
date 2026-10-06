import AppKit
import SwiftUI

@main
struct SplitSoundApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = RouteStore()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("SplitSound", id: "routes") {
            RoutesView(store: store)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    store.shutdown()
                }
        }
        .defaultSize(width: 560, height: 680)
        MenuBarExtra("SplitSound", systemImage: store.activeCount > 0 ? "speaker.wave.2.fill" : "speaker.wave.2") {
            Text(store.activeCount == 0 ? "No active routes" : "\(store.activeCount) active route\(store.activeCount == 1 ? "" : "s")")
            Text("Other audio: \(store.defaultOutputName)")
            Divider()
            Button("Audio routes…") {
                openWindow(id: "routes")
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
            Button("Pause all routes") { store.pauseAll() }.disabled(store.allPaused)
            Divider()
            Button("Quit SplitSound") {
                store.shutdown()
                NSApplication.shared.terminate(nil)
            }.keyboardShortcut("q")
        }
    }
}
