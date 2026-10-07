# Release QA checklist

Run on a release build installed from the DMG (`zsh scripts/release.sh <version>`), on an Apple-silicon Mac with macOS 26. Tick every box before uploading.

## Install and first run
- [ ] DMG opens with the Night glass background; app and Applications link positioned; drag-install works.
- [ ] First launch blocked by Gatekeeper → **Open Anyway** in Privacy & Security launches it (until Developer ID).
- [ ] Onboarding shows on first launch only; Skip works; closing the window keeps any route made.
- [ ] Permission: Allow → sound moves; Don't Allow → recovery screen, then granting in Settings recovers (Relaunch if asked).
- [ ] Upgrading from a pre-release build keeps routes and settings (migration from `dev.local.SplitSound`).

## Daily use
- [ ] Menu-bar mark shows; click opens the panel; right-click shows the app menu.
- [ ] Playing apps appear by themselves; a stopped app's row stays ~60 s.
- [ ] Plays on: pick a device → sound moves with the jump animation and the landing chime from that device.
- [ ] Same as Mac follows the Mac output when it changes (footer device switch).
- [ ] Volume: drag, scroll (trackpad and mouse), ↑/↓, double-click to type, click to unmute; haptic detents on a Force Touch trackpad.
- [ ] Restore Default (row right-click) and Restore All Defaults… (with confirmation).
- [ ] Pause All / Resume All; Open at Login survives a restart.

## Failure and recovery
- [ ] Chosen device unplugged → "away · on Mac" and audio continues on the Mac; reconnect → moves back.
- [ ] Routed app quits and relaunches → route resumes.
- [ ] Sleep/wake → routes resume, no stuck mute.
- [ ] Permission revoked in Settings while running → rows show Allow; apps play normally.
- [ ] Second copy launched → hands over to the first and quits.
- [ ] Corrupt `routes.json` → notice shown, last good routes restored, bad file kept aside.

## Updates
- [ ] Check for Updates… finds a newer test appcast, verifies the EdDSA signature, installs and relaunches.
- [ ] After an update, routes and settings are intact (expect one audio-permission prompt without Developer ID).

## Accessibility and quality
- [ ] VoiceOver reads each row as one sentence; picker items are radio items; all controls keyboard-reachable.
- [ ] Reduce Motion: crossfades only; Reduce Transparency and Low Power Mode: plain fallbacks, no blank shapes.
- [ ] Light and dark appearance both legible.
- [ ] Idle in menu bar ≈ 0% CPU; panel open with 3 playing apps ≤ ~5%.
- [ ] No crash reports in `~/Library/Logs/DiagnosticReports` after the session.
