# SoundSplit

Choose where each app plays. Spotify on your speakers, a call in your AirPods, everything else wherever your Mac is playing, each with its own volume. A menu-bar app for macOS 26 on Apple silicon (M1 and newer).

Website and downloads: <https://soundsplit.unlocalhosted.com>

## Install

1. Download `SoundSplit-<version>.dmg`, open it, and drag **SoundSplit** into **Applications**.
2. Open SoundSplit from Applications. SoundSplit isn't notarized yet, so macOS blocks the first launch:
   open **System Settings → Privacy & Security**, scroll to *"SoundSplit" was blocked*, and click **Open Anyway**.
3. The first-run guide asks for **System Audio Recording** access. SoundSplit only touches the apps you choose and never records or sends audio anywhere (see [Privacy](PRIVACY.md)).

SoundSplit lives in the menu bar (the forking-wave icon). Right-click it for the app menu.

**Updates.** SoundSplit checks for updates once a day; use **Check for Updates…** in the menu any time. Until SoundSplit is signed with an Apple Developer ID, macOS asks for audio access again after each update.

## Use

- Every app making sound gets a row. Click its device to choose where it **plays on**; **Same as Mac** follows your Mac's output.
- Drag or scroll the wheel next to the number to change that app's volume; double-click the number to type one.
- Right-click a row for **Restore Default**. The app menu has **Restore All Defaults…**, **Pause All**, **Open at Login** and **Replay Onboarding…**.
- If a chosen device goes away, the app plays on your Mac until it comes back.

Browsers count as one app: tabs can't play on different devices. Apps that take exclusive control of a device (some "exclusive mode" settings in music apps) can't be redirected.

## Uninstall

1. Choose **Restore All Defaults…**, then **Quit SoundSplit** from the app menu.
2. Move SoundSplit from Applications to the Trash.
3. Optional cleanup: delete `~/Library/Application Support/SoundSplit` and run
   `defaults delete com.unlocalhosted.soundsplit`. To clear the audio permission:
   `tccutil reset AudioCapture com.unlocalhosted.soundsplit`.

## Build from source

Requires Xcode with the macOS 26 SDK and the Metal toolchain.

```sh
zsh scripts/build.sh            # debug build → build/SoundSplit.app (galleries and test flags included)
zsh scripts/build.sh --release  # release build: hardened runtime, debug tools unreachable
zsh scripts/release.sh 1.0.0    # release build + DMG + signed appcast in dist/
```

Releasing, signing keys and the Developer ID path: [docs/RELEASING.md](docs/RELEASING.md). Pre-release checks: [QA.md](QA.md).

## How it works

Each redirected app gets a private Core Audio process tap (muted while tapped), a private aggregate device to capture it, and an independent output on the chosen device; a lock-free ring buffer crosses the two device clocks with resampling and drift compensation. Untouched apps are never tapped. See [docs/](docs/) for the UX review, visual language, sound sources and component notes.

© 2026 Unlocalhosted.
