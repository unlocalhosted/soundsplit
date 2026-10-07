import AppKit
import Observation
import SwiftUI

enum OnboardingWindow {
    static let id = "onboarding"
    static let size = StageGeometry.size
}

/// Facts about this launch that scenes need. Set by AppDelegate, which may run
/// before or after SwiftUI presents the launch windows, so it is observable.
@MainActor @Observable
final class LaunchContext {
    static let shared = LaunchContext()
    var isLoginLaunch = false
}

/// Root of the onboarding window: the stage, window lifecycle, Reduce Motion, visibility and the
/// melody's lifetime (it never outlives the window: Skip, close, finish and hide all silence it).
struct OnboardingRootView: View {
    let coordinator: OnboardingCoordinator
    /// The real app opens the routes window after Done/Skip; the preview has none.
    var finishOpensRoutes = true
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.onboardingCues) private var cues
    @State private var melody = OnboardingMelodyPlayer()

    var body: some View {
        let folded = coordinator.step == .livesHere && coordinator.isFolded
        OnboardingSceneSwitch(coordinator: coordinator)
            .environment(\.onboardingMelody, melody)
            .background(WindowVisibilityObserver { visible in melody.isSuspended = !visible })
            // "Lives here" animates the window itself down to the popover, so the content may be either size.
            .frame(minWidth: folded ? LivesHereLayout.popover.width : OnboardingWindow.size.width,
                   maxWidth: OnboardingWindow.size.width,
                   minHeight: folded ? LivesHereLayout.popover.height : OnboardingWindow.size.height,
                   maxHeight: OnboardingWindow.size.height)
            .resolvesMotionPreference()
            .glassVisibilityTracking()
            .background(WindowCloseObserver {
                // A login launch closes the window programmatically; that isn't a dismissal.
                guard !LaunchContext.shared.isLoginLaunch else { return }
                coordinator.windowClosed()
            })
            .onAppear {
                if LaunchContext.shared.isLoginLaunch || coordinator.step == .complete {
                    dismissWindow(id: OnboardingWindow.id)
                } else {
                    OnboardingStopwatch.shared.windowShown()
                    melody.isMuted = cues.isMuted
                    melody.prepare()
                    coordinator.begin()
                }
            }
            .onDisappear { melody.stop() }
            .onChange(of: LaunchContext.shared.isLoginLaunch) { _, isLoginLaunch in
                if isLoginLaunch { dismissWindow(id: OnboardingWindow.id) }
            }
            .onChange(of: coordinator.step) { _, step in
                guard step == .complete else { return }
                melody.stop()
                if coordinator.completion != .closed, finishOpensRoutes {
                    openWindow(id: "routes")
                    NSApplication.shared.activate()
                }
                dismissWindow(id: OnboardingWindow.id)
            }
    }
}

/// Window background: frosted glass. The mesh (source → destination accents) is drawn by the
/// stage on top of it, since it follows the scene.
struct OnboardingBackdrop: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.regularMaterial)
            Rectangle().fill(StagePalette.windowTint)
        }
        .ignoresSafeArea()
    }
}

/// Reports whether the hosting window can be seen (occlusion, minimise, the app hidden), so the
/// melody's engines stop while nobody can see the stage.
private struct WindowVisibilityObserver: NSViewRepresentable {
    let onChange: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) { view.onChange = onChange }

    final class ObserverView: NSView {
        var onChange: (@MainActor (Bool) -> Void)?
        private var tokens: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tokens.forEach(NotificationCenter.default.removeObserver)
            tokens = []
            guard let window else { return }
            let report: @Sendable (Notification) -> Void = { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let window = self.window else { return }
                    self.onChange?(window.occlusionState.contains(.visible) && !NSApp.isHidden)
                }
            }
            let center = NotificationCenter.default
            tokens.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main, using: report))
            tokens.append(center.addObserver(forName: NSApplication.didHideNotification, object: nil, queue: .main, using: report))
            tokens.append(center.addObserver(forName: NSApplication.didUnhideNotification, object: nil, queue: .main, using: report))
        }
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
