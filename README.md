# SoundSplit

Native macOS menu-bar app for independent app-to-output audio routes. Requires macOS 26 or later; this personal build targets Apple Silicon.

## Use

Build and open `build/SoundSplit.app` from this repository. App and output choices start blank. The app detects running applications and connected outputs. Open a missing app or connect a missing output, then refresh. Choose both explicitly, then add the route. Both selectors reset after adding; only user-created routes are saved and restored. Turn it on and allow macOS system-audio access. If no prompt appears, click Audio access, then use + under System Audio Recording Only to add SoundSplit.app. After granting access, relaunch SoundSplit or use Retry. Keep AirPods selected as your Mac's default output. Other apps continue using that output.

Use System default to adjust an app’s volume while following the Mac’s chosen output automatically. Choose a named device to pin that app to it. Add more running apps with the App and Play through pickers. Each app has one destination and its own volume. Routes can run simultaneously. Closing the window leaves the menu-bar app running; use its menu to reopen routes, pause all, or quit. Enable Open at login for automatic background launch. If macOS requires approval, allow it in General > Login Items.

Routes persist by app bundle ID and destination intent (system default or device UID), rather than transient process/device numbers. A missing output pauses that route and retries when the output returns. Missing apps reconnect through Core Audio's process restoration. Quit, pause, removal, and sleep release routes and restore original playback. After wake, saved enabled routes restart. A capture failure stays visible and requires Retry, avoiding repeated permission prompts.

Set each app’s level with its slider or type an exact percentage beside it: 10, 75, 35, or any whole number from 0 to 100. Changes apply independently while routes are on and persist across relaunches. Zero mutes the routed app; Pause restores its ordinary audio. Chrome’s level covers all Chrome audio, including YouTube and meetings in Chrome. Use a separate meeting app or browser when those need independent levels.

## Build

Requires Xcode command-line tools with the macOS 26 SDK. No external packages, audio drivers, server, or developer account.

```sh
zsh scripts/build.sh
open build/SoundSplit.app
```

The build script uses an existing Apple Development signing identity when available and otherwise signs ad-hoc. Set SOUNDSPLIT_SIGN_IDENTITY to select an identity explicitly (or use - for ad-hoc signing). Build artifacts stay inside ignored `.build/` and `build/` folders. The legacy SPLITSOUND_SIGN_IDENTITY override remains supported. This personal build is not notarized for distribution. Switching signing identity, or rebuilding ad-hoc, may require reauthorizing system-audio capture.

## Architecture

- `AudioHardwareCatalog`: enumerates physical/virtual output devices and reads the system default, without changing it.
- `AudioRoute`: persisted route intent: app bundle ID, output UID, enabled state, volume.
- `RouteStore`: lifecycle coordinator, persistence, reconnection, sleep/wake, login registration, user-facing state.
- `AudioRouteEngine`: an actor that owns native route setup and cleanup away from the UI thread.
- `AudioBridge.mm`: per-app private process tap (including audio helpers owned by its application bundle), private capture aggregate, and an independent HAL client on the chosen output. A bounded stereo ring crosses device clocks; linear interpolation converts sample rates and small occupancy adjustments compensate drift. Float32 callbacks apply gain without allocation or locks. Muted-when-tapped semantics suppress original playback only while capture runs.
- SwiftUI window and menu bar: native controls and semantic system styling, with visible status and recovery actions.

Multiple routes compose independent engines. Future multi-output groups, presets, and device preferences can extend route intent/coordinator without putting audio callbacks in UI code. Audio helper processes are discovered by executable ownership within the selected app bundle; live process lists refresh without adding helper entries to the UI. One destination per app is enforced to prevent overlapping taps. Routing affects the whole app, including its output streams; individual browser tabs aren't separate apps.

Preferences and local diagnostic counters live in `~/Library/Application Support/SplitSound/`. No audio is recorded to disk or sent over the network. `status.json` reports route setup, captured and rendered frame counts, and input/output signal peaks; it cannot prove physical audibility or measure end-to-end latency. It is rewritten when a route or row changes state, so the app stays idle at rest; to refresh its counters every 2 s as well, launch with `--diagnostics` or run `defaults write dev.local.SplitSound diagnostics.statusFile -bool YES`. Speaker loudness also depends on its hardware volume.

## Verification status

See QA.md for build and native UI evidence. The user authorized the initial build and confirmed Klack routing worked with AirPods connected. The generic update adds helper ownership and system-default destinations; see QA.md for the latest verification and remaining limits.

The project is named SoundSplit. Its original `dev.local.SplitSound` bundle identity and `SplitSound` preferences folder are retained so the rename preserves saved routes and the existing signing identity. macOS may display the earlier app name in audio permissions.
