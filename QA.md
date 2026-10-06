# Local verification — 6 October 2026

- Build: Swift 6 mode using Swift 6.4; Objective-C++ compiled with ARC and C++20. Apple Silicon, deployment target macOS 26. No third-party dependencies. Final compilation and local signature verification pass.
- Native UI: launched the actual `.app`, observed Klack preselected with MacBook Pro Speakers, default output initially AirPods, toggled the route, paused all routes, selected the standalone probe app, added its paused route, and removed it. Preferences retained the Klack route across relaunches. Native screenshot inspected for legibility, hierarchy, overflow, and visible states.
- Accessibility: native volume slider exposes increment/decrement actions; a 100% to 90% to 100% change updated the label and persisted correctly. The running-app picker excludes nested helpers and system agents.
- Background: app is an LSUIElement menu-bar app. Closing its window leaves its process running. Menu can reopen routes and pause/quit. Login registration is implemented, but a real logout/login and system sleep/wake were not exercised in this session.
- Permission recovery: Core Audio setup no longer runs on the UI thread. Prolonged setup exposes audio-permission instructions; the first-time setup disclosure opens the correct system pane and reveals the app bundle for adding it. No privacy permission was granted automatically.
- Signal integration: built a separate native probe app and a hardware-backed CLI harness using the production bridge. Harness completed with `frames=0`, `peak=0`, and `unchangedDefault=yes`; this is not a successful signal test. The probe tone had been triggered before the delayed capture start completed. SplitSound was absent from the system-audio authorization list, so app capture cannot yet be certified. AirPods disconnected during the session and were no longer enumerated by macOS.

## Required completion check

1. Grant SplitSound **System Audio Recording Only** access. Relaunch the app if macOS asks.
2. Reconnect AirPods and select them as the Mac's default output.
3. Enable Klack's route to MacBook Pro Speakers. Type physically while another app plays through AirPods. Confirm Klack is audible only through the speakers, other audio stays in AirPods, and keyboard feedback feels immediate.
4. Pause the Klack route and confirm normal headphone playback resumes; relaunch Klack and SplitSound to confirm saved routing returns. Add a second app route to verify simultaneous routing.

Captured frame/signal counters provide digital-path evidence only. Physical audibility, absence of headphone duplication, end-to-end latency, device reconnects, and long-running multi-route stability remain unverified pending that check.
