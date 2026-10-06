# Local verification — 6 October 2026

## Confirmed

- Native app builds in Swift 6 mode with Swift 6.4 and Objective-C++/C++20, targeting Apple Silicon and macOS 26. Final compilation and signature validation pass.
- The initial app captured Klack while AirPods remained the default output. After granting audio access, the user explicitly confirmed that speaker/headphone routing worked.
- A second, independent native probe route processed audio alongside Klack. Capture counters advanced independently; the system default was not changed by the app.
- Native UI covers app selection, output selection, independent volume, pause-all, removal, persistence, and background window behavior. Accessible volume actions changed a route from 100% to 90% and back. In the generic build, Chrome's volume changed to 50% while Klack stayed at 100%, and Chrome's destination changed to System default.
- Core Audio's live process inventory showed Chrome and separate Chrome helper identities. The generic bridge now groups sources by application-bundle ownership and refreshes when audio processes change. No Klack-specific name or bundle ID remains in production source.
- The build uses an existing Apple Development certificate when available, giving successive builds a stable designated requirement instead of a changing ad-hoc code hash. This signing transition requires refreshing the previous audio authorization once.

## Remaining validation

Final Chrome signal delivery and the 50% rendered gain check await macOS audio authorization for the new signing identity. The native first-time setup disclosure and route recovery action open the audio-privacy pane. The previous authorization was for the earlier ad-hoc build; permission was not modified automatically.

A real logout/login, sleep/wake, repeated headphone reconnects, long-running multi-route stability, and quantitative end-to-end latency have not been exercised. Audio capture and rendered-frame/peak diagnostics prove digital-path activity, not physical audibility; the user's confirmation provides the initial Klack audibility check.

## Completion check

Refresh SplitSound under System Settings > Privacy & Security > Screen & System Audio Recording > System Audio Recording Only, then relaunch if requested. Verify Chrome's standalone local tone through its chosen output, with Klack active on speakers. Compare input and output peaks at 50% and 100% gain, then remove temporary test routes and leave the user's Klack route enabled.

## Explicit-selection update

Removed all generated demo routes from local preferences and verified an empty configuration after relaunch. App and output selectors display their placeholders; Add route stays disabled until both choices refer to available items. Detection menus showed the actual running applications and connected outputs without selecting any of them. Missing/closed items have open/connect guidance, and invalid pending selections clear. Native screenshot inspection confirmed setup controls and the Add button fit in the initial window after removing the large empty-state panel. Final build and signature validation pass. The app is left with zero configured routes.

## Exact per-app volume entry

Added whole-percent numeric entry beside each route slider, with 1% slider steps. Native UI verification set Chrome to 10% and Klack to 35% independently, then Chrome to 75%; changing either preserved the other. Entering 101 clamped to 100 and -1 clamped to 0. A slider accessibility increment/decrement synchronized the numeric field by 1%. Relaunch restored Chrome at 10% and Klack at 35%, also confirmed in persisted route data. Temporary verification routes stayed paused and were removed afterward; no examples are preconfigured. App-level scope includes all browser tabs. Actual playback/gain verification for the development-signed build still awaits refreshed audio authorization, as noted above.

## Repository relocation and naming

Source moved to the soundsplit repository, with the display name SoundSplit. Build and app outputs now stay within ignored repository-local folders. The existing bundle ID and preferences directory remain unchanged for authorization/settings continuity. This change does not alter the audio engine or its verification limits.
