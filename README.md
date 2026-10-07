<div align="center">

<img src="docs/readme/icon.png" width="128" alt="SoundSplit icon">

# SoundSplit

### Your Mac lets you choose one speaker. Choose all of them.

macOS makes you pick a single output: your earphones *or* your laptop. SoundSplit lets you use both at once, and every other speaker you own, per app, each with its own volume. Set it once, and it's remembered.

[![Download](https://img.shields.io/badge/Download-v0.9.0%20beta-5b5bf0?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/unlocalhosted/soundsplit/releases/latest)

![macOS 26](https://img.shields.io/badge/macOS-26%20Tahoe-1f1f24?style=flat-square)
![Apple silicon](https://img.shields.io/badge/Apple%20silicon-M1%20and%20newer-1f1f24?style=flat-square)
![Privacy](https://img.shields.io/badge/collects-nothing-14b8a6?style=flat-square)
![No drivers](https://img.shields.io/badge/no%20drivers-no%20admin%20password-14b8a6?style=flat-square)

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/readme/demo-dark.gif">
  <img src="docs/readme/demo-light.gif" width="600" alt="Zoom moves to AirPods, Music moves to the LG monitor, Chrome's volume turns down to 30%, Safari stays on the Mac">
</picture>

<sub>Recorded live: the call goes to your AirPods, the music to your monitor, Chrome turned down, and everything else stays on the Mac.</sub>

</div>

<br>

## Why SoundSplit

**macOS gives you one output and one volume.** Choose your AirPods and *everything* goes to your AirPods: the call, the music, every notification. Turn the volume down and *everything* gets quieter.

**SoundSplit gives every app its own.**

| | macOS | SoundSplit |
|---|:---:|:---:|
| Play on your earphones **and** your laptop at the same time | — | ✓ |
| Add your monitor, desk speakers, HomePod… as many as you have | — | ✓ |
| Choose the device **per app** | — | ✓ |
| Set the volume **per app** | — | ✓ |
| Remember it all for next time | — | ✓ |

Nothing to install but the app itself: no audio driver, no admin password, no routing graph. Pick an app, pick where it plays, and you're done.

<br>

<table>
<tr>
<td width="50%" valign="top">

### One app, its own speaker
Click a row's device and choose where that app plays: your call in your AirPods while the music stays on the laptop. **Same as Mac** follows whatever your Mac is using. The sound jumps over instantly, and you hear it land.

</td>
<td width="50%">
<img src="docs/readme/plays-on.jpg" alt="Zoom landing on AirPods while the other apps stay on the Mac">
</td>
</tr>
<tr>
<td width="50%">
<img src="docs/readme/volume.jpg" alt="Chrome turned down to 30% while the other apps stay at their own volumes">
</td>
<td width="50%" valign="top">

### One app, its own volume
macOS has one volume for everything. SoundSplit gives every app its own wheel: turn a noisy browser down to 30% without touching your call or your music. Drag it, scroll it, or type a number. On a Force Touch trackpad it clicks like a real stepped knob.

</td>
</tr>
<tr>
<td width="50%" valign="top">

### Watch the sound move
Live level bars carry each app's colour toward the device it plays on. When you send it somewhere new, the sound visibly travels there, with a whoosh and a soft landing chime from the device itself.

</td>
<td width="50%">
<img src="docs/readme/jump.jpg" alt="Music arriving on the LG monitor">
</td>
</tr>
</table>

<br>

### Set it once. It remembers.

- **Saved per app:** Zoom on your AirPods, Music on the monitor, Chrome at 30%. SoundSplit keeps each app's device and volume and applies them every time that app plays, even after a restart.
- **It just works:** your choices come back after sleep, when an app relaunches, or when headphones reconnect.
- **Your AirPods walked away?** That app plays on your Mac and moves back when they return. No silence, no surprises.
- **It costs nothing:** about 0% CPU sitting in the menu bar, and nothing is captured until you redirect an app.
- **It heals itself:** a sleeping display, a device that changes format, or macOS restarting its audio system are all handled quietly.
- **One click back:** right-click a row for **Restore Default**, or **Restore All Defaults…** from the menu.
- **For everyone:** VoiceOver, full keyboard control, Reduce Motion and Reduce Transparency are all supported.

<br>

## Install

1. [Download the latest DMG](https://github.com/unlocalhosted/soundsplit/releases/latest), open it, and drag **SoundSplit** into **Applications**.
2. Open SoundSplit. It isn't notarized yet, so the first time macOS will block it: go to **System Settings → Privacy & Security** and click **Open Anyway**.
3. Allow **System Audio Recording** when the short first-run guide asks.

That's it. SoundSplit lives in your menu bar as a little wave splitting in two.

<div align="center"><img src="docs/readme/onboarding.jpg" width="560" alt="First run: hear the sound land"></div>

<br>

## Privacy

**SoundSplit collects nothing:** no accounts, analytics or tracking. The sound of the apps you redirect passes straight through, in memory, and is never recorded, saved or sent anywhere. The only network request is a daily update check. Read the full [privacy policy](PRIVACY.md).

<br>

## FAQ

<details>
<summary><b>Why does macOS call it "System Audio Recording"?</b></summary>
<br>
It's how macOS lets one app redirect another app's sound. SoundSplit only touches the apps you choose, and never records anything.
</details>

<details>
<summary><b>Can browser tabs play on different devices?</b></summary>
<br>
No. A browser is one app to macOS, so all its tabs move together. Use a second browser if you need them apart.
</details>

<details>
<summary><b>An app won't move. Why?</b></summary>
<br>
Some music apps have an "exclusive mode" (TIDAL, Qobuz, Amazon Music, VLC passthrough) that takes over the device. Turn it off in that app.
</details>

<details>
<summary><b>Why does it ask for audio permission again after an update?</b></summary>
<br>
Until SoundSplit is signed with an Apple Developer ID, macOS treats each update as a new app. A signed release will remember your permission.
</details>

<details>
<summary><b>How do I uninstall it?</b></summary>
<br>

Choose **Restore All Defaults…**, then **Quit SoundSplit**, and drag it to the Trash. To remove everything:

```sh
rm -rf ~/Library/Application\ Support/SoundSplit
defaults delete com.unlocalhosted.soundsplit
tccutil reset AudioCapture com.unlocalhosted.soundsplit
```
</details>

<br>

## Build from source

Requires Xcode with the macOS 26 SDK and the Metal toolchain.

```sh
zsh scripts/build.sh            # debug build → build/SoundSplit.app
zsh scripts/build.sh --release  # release build (hardened runtime)
zsh scripts/release.sh 0.9.0    # release build + DMG + signed update feed in dist/
```

- [Releasing](docs/RELEASING.md): versioning, update signing keys, the Developer ID path.
- [QA checklist](QA.md)
- [Changelog](CHANGELOG.md)
- Design docs: [visual language](docs/VISUAL_LANGUAGE.md), [UX review](docs/UX_REVIEW.md), [icon motion](docs/icons/MOTION.md), [sound sources](docs/SOUND_SOURCES.md)

<details>
<summary><b>How it works</b></summary>
<br>
Each redirected app gets a private Core Audio process tap, muted while it's tapped, plus a private aggregate device to capture it and an independent output on the device you chose. A lock-free ring buffer bridges the two device clocks, with resampling and drift compensation. Apps you haven't touched are never tapped. The UI is SwiftUI, with frosted-glass materials drawn by small Metal shaders that only run while something is moving.
</details>

<br>

<div align="center">
<sub>Made with care by <a href="https://unlocalhosted.com">Unlocalhosted</a> · © 2026</sub>
</div>
