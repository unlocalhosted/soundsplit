# Releasing SoundSplit

SoundSplit ships as a DMG from `https://soundsplit.unlocalhosted.com/` and updates itself with
[Sparkle 2](https://sparkle-project.org). There is no Developer ID yet, so builds are **ad-hoc
signed and not notarized**. The last section covers what changes once there is one.

## Pieces

| What | Where |
| --- | --- |
| Sparkle | `scripts/fetch-sparkle.sh` downloads the official `Sparkle-2.10.0.tar.xz` GitHub release asset once, checks its pinned SHA-256 and unpacks it into `.build/vendor/` (git-ignored). Never commit the framework. |
| Feed + key | `Info.plist`: `SUFeedURL` (`…/appcast.xml`), `SUPublicEDKey`, `SUEnableAutomaticChecks`, `SUScheduledCheckInterval` 86400 (daily). |
| Updater | `Sources/System/SoftwareUpdater.swift` (`SPUStandardUpdaterController`, started at launch). Debug builds and `SOUNDSPLIT_SUPPORT_DIR` runs never check on their own; **Check for Updates…** in the ⋯ / right-click menu always works. |
| Build | `scripts/build.sh --release`: embeds `Sparkle.framework` in `Contents/Frameworks` and signs inside-out (Sparkle's XPC services, Autoupdate, Updater.app, the framework, then the app) with the hardened runtime. |
| DMG | `scripts/make-dmg.sh` → `dist/SoundSplit-<version>.dmg` (app, `/Applications` link, Night glass background from `scripts/gen-dmg-background.swift`, Finder layout written by `scripts/dmg-layout.py`; ULFO-compressed, ad-hoc signed). It never opens Finder. |
| Release | `scripts/release.sh <version>` does all of it and writes `dist/appcast.xml`. It uploads nothing. |

## Cutting a release

1. Add a `## <version>` section at the top of `CHANGELOG.md`. Write it for users: it becomes
   the text in Sparkle's update window.
2. Run:

   ```sh
   zsh scripts/release.sh 1.1.0
   ```

   This sets `CFBundleShortVersionString` to `1.1.0` and raises `CFBundleVersion` by one
   (Sparkle compares `CFBundleVersion`, so it must only ever go up; force a value with
   `SOUNDSPLIT_BUILD_NUMBER=<n>`). Then it builds the release, makes the DMG, turns the
   changelog section into `dist/SoundSplit-1.1.0.html`, and runs Sparkle's `generate_appcast`
   over `dist/`, which signs the DMG with your EdDSA key (from the login keychain; macOS may ask
   to allow `generate_appcast` access the first time) and writes `dist/appcast.xml`.
3. Upload the files it lists to the site root, under the same names:
   - `SoundSplit-<version>.dmg`
   - `appcast.xml` (replace the old one — upload it **last**, after the DMG is live)
   - any `*.delta` files (binary diffs from earlier versions)
4. Commit `Info.plist` and `CHANGELOG.md`, and tag: `git tag v1.1.0`.

Keep earlier DMGs in `dist/` between releases: `generate_appcast` reuses the existing
`appcast.xml` and builds deltas from them. If `dist/` is lost, download the current
`appcast.xml` (and recent DMGs) from the site into `dist/` before releasing. Otherwise the new
feed contains only the new version.

To check before uploading: open `dist/appcast.xml` and confirm the new `<item>` has the right
`sparkle:version`, `sparkle:shortVersionString` and a `sparkle:edSignature`. To check the
signature, run `.build/vendor/Sparkle-2.10.0/bin/sign_update --verify dist/SoundSplit-<v>.dmg <edSignature>`.

## The EdDSA signing key: back it up

Every update must be signed with the private key that matches `SUPublicEDKey` in the copy
already installed on users' Macs. **If the key is lost, nobody gets updates again.** Existing
installs would only accept a new key through an update signed with the old one.

The key was created with Sparkle's `generate_keys`. It lives in your **login keychain** (service
`https://sparkle-project.org`, account `ed25519`). It is not in the repository and
must never be.

Back it up now, and after any keychain migration:

```sh
.build/vendor/Sparkle-2.10.0/bin/generate_keys -x ~/Desktop/soundsplit-sparkle-private-key
# Move that file into your password manager (as an attachment or secure note) and delete it
# from disk. Treat it like a password: whoever has it can ship updates to every user.
```

Restore it on a new Mac:

```sh
.build/vendor/Sparkle-2.10.0/bin/generate_keys -f /path/to/soundsplit-sparkle-private-key
.build/vendor/Sparkle-2.10.0/bin/generate_keys -p   # must print the SUPublicEDKey in Info.plist
```

## What users see without a Developer ID

- **First launch:** macOS says the app "could not be verified" (`spctl` reports `rejected`).
  Users open it from **System Settings → Privacy & Security → Open Anyway** once. Say so on the
  download page.
- **Audio access after each update:** an ad-hoc signature is tied to the exact build, so macOS
  treats each update as a new app. SoundSplit asks for **System Audio Recording** again after
  updating, and the old entry stays in the list.
- **Library validation:** ad-hoc signatures have no Team ID, so the hardened runtime would refuse
  to load the (also ad-hoc) Sparkle.framework. `build.sh` adds
  `com.apple.security.cs.disable-library-validation` **only** for ad-hoc release builds.
- Sparkle accepts ad-hoc signed updates. The EdDSA signature is what protects them.

## Once there is a Developer ID

1. **Sign with it.** Install the "Developer ID Application" certificate. Then:

   ```sh
   SOUNDSPLIT_SIGN_IDENTITY="Developer ID Application: <Name> (<TEAMID>)" zsh scripts/release.sh 1.2.0
   ```

   `build.sh` already signs every nested Sparkle component and the app with that identity and
   the hardened runtime. The ad-hoc-only `disable-library-validation` entitlement drops out on
   its own. Add `--timestamp` to `sign_flags` in `build.sh` (notarization needs a secure
   timestamp).
2. **Sign the DMG with it too.** In `make-dmg.sh`, replace `--sign -` with the identity, plus
   `--timestamp`.
3. **Notarize and staple** the DMG before `generate_appcast` runs. Stapling changes the file,
   so it has to happen before signing. Do this between `make-dmg.sh` and the appcast step in
   `release.sh`:

   ```sh
   xcrun notarytool store-credentials soundsplit --apple-id <id> --team-id <TEAMID>   # once
   xcrun notarytool submit dist/SoundSplit-1.2.0.dmg --keychain-profile soundsplit --wait
   xcrun stapler staple dist/SoundSplit-1.2.0.dmg
   spctl -a -vv -t open --context context:primary-signature dist/SoundSplit-1.2.0.dmg   # accepted
   ```
4. **What goes away:** the "Open Anyway" step on first launch, and the audio-access re-prompt on
   every update. A Developer ID signature has a stable designated requirement (team +
   bundle ID), so the TCC grant carries across updates. The first Developer ID update still
   asks once, because it moves from ad-hoc to the team signature.
5. Sparkle allows moving from ad-hoc to Developer ID in an update, as long as the EdDSA key
   stays the same. Never change the signing identity and the EdDSA key in the same release.
