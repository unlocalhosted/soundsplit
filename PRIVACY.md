# SoundSplit privacy policy

Last updated: 2026-10-07

**SoundSplit collects nothing.** It has no accounts, analytics, crash reporting, advertising or tracking.

## Audio

SoundSplit asks macOS for *System Audio Recording* access because that is how macOS lets one app redirect another app's sound. SoundSplit:

- only captures the apps you choose to send somewhere else or turn down;
- passes their sound straight to the device you picked, in memory, in real time;
- never records audio, never saves it to disk and never sends it over the network.

## What stays on your Mac

- Your choices (which app plays on which device, and its volume) in `~/Library/Application Support/SoundSplit/routes.json`.
- Small caches of app icons and colours, and app preferences in `com.unlocalhosted.soundsplit`.
- Local logs through macOS's unified logging, which never leave your Mac unless you share them.

## Network

SoundSplit connects to the internet only to check for updates: once a day, and when you choose **Check for Updates…**. It downloads `https://soundsplit.unlocalhosted.com/appcast.xml` and, if you accept, the update. Sparkle's standard request includes no personal data. SoundSplit doesn't send system profiles.

## Questions

Contact: privacy@unlocalhosted.com
