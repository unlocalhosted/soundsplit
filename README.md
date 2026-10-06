# SplitSound

Native macOS menu-bar app for independent app-to-output audio routes. Requires macOS 26 or later; this personal build targets Apple Silicon.

## Use

Open `SplitSound.app` beside this source folder. A paused Klack-to-built-in-speakers route appears automatically when Klack is running. Turn it on and allow macOS system-audio access. If no prompt appears, click Audio access, then use + under System Audio Recording Only to add SplitSound.app. After granting access, relaunch SplitSound or use Retry. Keep AirPods selected as your Mac's default output. Other apps continue using that output.

Add more running apps with the App and Play through pickers. Each app has one destination and its own volume. Routes can run simultaneously. Closing the window leaves the menu-bar app running; use its menu to reopen routes, pause all, or quit. Enable Open at login for automatic background launch. If macOS requires approval, allow it in General > Login Items.

Routes persist by bundle ID and device UID, rather than transient process/device numbers. A missing output pauses that route and retries when the output returns. Missing apps reconnect through Core Audio's process restoration. Quit, pause, removal, and sleep release routes and restore original playback. After wake, saved enabled routes restart. A capture failure stays visible and requires Retry, avoiding repeated permission prompts.

## Build

Requires Xcode command-line tools with the macOS 26 SDK. No external packages, audio drivers, server, or developer account.

```sh
zsh scripts/build.sh
open ../SplitSound.app
```

The bundle is locally ad-hoc signed. This is a personal build, not notarized for distribution. Updating a locally signed build may require reauthorizing system-audio capture.

## Architecture

- `AudioHardwareCatalog`: enumerates physical/virtual output devices and reads the system default, without changing it.
- `AudioRoute`: persisted route intent: app bundle ID, output UID, enabled state, volume.
- `RouteStore`: lifecycle coordinator, persistence, reconnection, sleep/wake, login registration, user-facing state.
- `AudioRouteEngine`: an actor that owns native route setup and cleanup away from the UI thread.
- `AudioBridge.mm`: per-app private process tap, private capture aggregate, and an independent HAL client on the chosen output. A bounded stereo ring crosses device clocks; linear interpolation converts sample rates and small occupancy adjustments compensate drift. Float32 callbacks apply gain without allocation or locks. Muted-when-tapped semantics suppress original playback only while capture runs.
- SwiftUI window and menu bar: native controls and semantic system styling, with visible status and recovery actions.

Multiple routes compose independent engines. Future multi-output groups, presets, and device preferences can extend route intent/coordinator without putting audio callbacks in UI code. One destination per app is enforced to prevent overlapping taps. Routing affects the whole app, including its output streams; individual browser tabs aren't separate apps.

Preferences and local diagnostic counters live in `~/Library/Application Support/SplitSound/`. No audio is recorded to disk or sent over the network. `status.json` reports route setup, captured frame counts, and recent signal activity; it cannot prove physical audibility or measure end-to-end latency. Speaker loudness also depends on its hardware volume.

## Verification status

See QA.md for build and native UI evidence. macOS audio capture has not yet been authorized for this local bundle, and AirPods disconnected during the session. End-to-end signal delivery and audible latency remain unverified until permission is granted and headphones reconnect.
