import AppKit
import Observation
import SwiftUI

enum OnboardingWindow {
    static let id = "onboarding"
    static let size = CGSize(width: 520, height: 420)
}

/// Facts about this launch that scenes need. Set by AppDelegate, which may run
/// before or after SwiftUI presents the launch windows, so it is observable.
@MainActor @Observable
final class LaunchContext {
    static let shared = LaunchContext()
    var isLoginLaunch = false
}

/// Root of the onboarding window: scene switch, Skip, window lifecycle.
struct OnboardingRootView: View {
    let coordinator: OnboardingCoordinator
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        OnboardingSceneSwitch(coordinator: coordinator)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topTrailing) {
                if coordinator.step != .complete {
                    Button("Skip") { coordinator.skip() }
                        .keyboardShortcut(.cancelAction)
                        .padding()
                }
            }
            .frame(width: OnboardingWindow.size.width, height: OnboardingWindow.size.height)
            .background(WindowCloseObserver {
                // A login launch closes the window programmatically; that isn't a dismissal.
                guard !LaunchContext.shared.isLoginLaunch else { return }
                coordinator.windowClosed()
            })
            .onAppear {
                if LaunchContext.shared.isLoginLaunch || coordinator.step == .complete {
                    dismissWindow(id: OnboardingWindow.id)
                } else {
                    coordinator.begin()
                }
            }
            .onChange(of: LaunchContext.shared.isLoginLaunch) { _, isLoginLaunch in
                if isLoginLaunch { dismissWindow(id: OnboardingWindow.id) }
            }
            .onChange(of: coordinator.step) { _, step in
                guard step == .complete else { return }
                if coordinator.completion != .closed {
                    openWindow(id: "routes")
                    NSApplication.shared.activate()
                }
                dismissWindow(id: OnboardingWindow.id)
            }
    }
}

/// Window background seam: the future glass + mesh gradient replaces this view.
struct OnboardingBackdrop: View {
    var body: some View {
        Color(nsColor: .windowBackgroundColor)
    }
}

/// Reports when the hosting NSWindow closes (red button, ⌘W).
private struct WindowCloseObserver: NSViewRepresentable {
    let onClose: @MainActor () -> Void

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onClose = onClose
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.onClose = onClose
    }

    final class ObserverView: NSView {
        var onClose: (@MainActor () -> Void)?
        private var token: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let token { NotificationCenter.default.removeObserver(token) }
            token = nil
            guard let window else { return }
            token = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.onClose?() }
                }
        }
    }
}
