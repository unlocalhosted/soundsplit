# Sound sources: attribution, tapping and identity

What SoundSplit knows about the apps that make sound on a Mac: how each one's audio is attributed to the app (so the right row lights up), how it is tapped (so "Plays on" and volume work), what can't work, and the colour and icon each row carries.

Code: `Sources/Routes/SoundSourceCatalog.swift` (the list), `WebAppIdentity.swift` (PWAs and Safari web apps), `SourceIcon.swift` (row icons), `AppAccentResolver.swift` (row colours). Attribution itself lives in `Sources/Audio/PlaybackActivityMonitor.swift`; tap process selection in `Sources/Audio/AudioBridge.mm` (`SSRouteRefreshSources`).

## 1. How sound is attributed and tapped

Core Audio exposes one *process object* per client process (`kAudioHardwarePropertyProcessObjectList`) with its PID, bundle ID and `IsRunningOutput`. The process that opens the output is often not the app the user knows:

| Audio path (`SoundSourceAudioPath`) | Who opens the output | Attribution (PlaybackActivityMonitor) | Tap selection (AudioBridge) |
|---|---|---|---|
| `ownProcess` | The app itself | Rule 1: the process is a user-facing app | Bundle ID equality |
| `bundledHelpers` | A helper inside the app bundle: Chromium's audio service (`--utility-sub-type=audio.mojom.AudioService`), Electron/CEF helpers, Firefox content processes | Rule 2: outermost `.app` in the executable path | Executable under `<app>/Contents/` |
| `webKitGPUProcess` | `com.apple.WebKit.GPU` in /System (a Cryptex path on macOS 26) | Rule 3: macOS's responsible process (`responsibility_get_pid_responsible_for_pid`) | **Not matched** (see §5, finding 1) |
| `systemService` | A system daemon (FaceTime calls: `avconferenced`) | Usually unattributed | Not matched |

One process per browser carries every tab: **per-tab control is impossible** for every browser. The same holds for Electron apps with several windows.

## 2. Verified on this Mac (2026-10-06, macOS 26.6)

Checked by running the real `PlaybackActivityMonitor` in a throwaway harness under `.build/` (not committed), observing only. Nothing created routes or taps, and no permissions were changed. Playback used a near-silent file.

| App | What Core Audio reported | Attributed to | Result |
|---|---|---|---|
| VLC 3.0.20 | CA bundle `org.videolan.vlc`, exe `/Applications/VLC.app/Contents/MacOS/VLC` | `org.videolan.vlc` | ✅ rule 1 |
| Safari 26.6 | CA bundle `com.apple.WebKit.GPU`, exe `/System/Volumes/Preboot/Cryptexes/Incoming/OS/System/Library/Frameworks/WebKit.framework/…/com.apple.WebKit.GPU` | `com.apple.Safari` | ✅ rule 3 (responsibility) |
| Google Chrome 154 | CA bundle `com.google.Chrome.helper`, exe `…/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper`, args `--type=utility --utility-sub-type=audio.mojom.AudioService` | `com.google.Chrome` | ✅ rule 2 |
| Klack (seen passively) | its own process | `com.henrikruscon.Klack` | ✅ rule 1 |
| Test bundle with nested helper (`.build/testhost`, near-silent) | CA bundle `…testhost.helper`, exe `TestHost.app/Contents/Frameworks/TestHost Helper.app/…` | `dev.local.soundsplit.testhost` | ✅ rule 2, the Electron/Chromium shape |
| Chrome PWAs (YouTube Music, YouTube, Gmail…) | Shim Info.plist: `CFBundleExecutable = app_mode_loader`, `CrBundleIdentifier = com.google.Chrome`, `CrAppModeShortcutURL` | Chrome (shared audio service) | Read from the real bundles; playback not run |
| Music, TV, Podcasts, Books, QuickTime, FaceTime, Messages, zoom.us, Stremio 5, OBS, Kyoku 2 | — | — | Installed, researched, **not verified on this Mac**. Playback tests stopped at the owner's request: no launching the owner's apps. |

Kyoku 2 (`me.dcordero.kyoku`) is a Catalyst flashcard app (education category), not a music client. It is left out of the catalog; its row colour comes from its icon (`#0080A6` / `#2DB0DE`).

## 3. Web apps (PWAs and Safari web apps)

- **Chromium app shims** (`com.google.Chrome.app.<id>`, `com.microsoft.edgemac.app.*`, `com.brave.Browser.app.*`, …) are tiny `app_mode_loader` bundles in `~/Applications/<Browser> Apps.localized/`. They never open audio. The web app's sound plays in the browser's single audio-service helper, so Core Audio attributes it to the **browser**, and no Core Audio property can separate it. SoundSplit shows the browser row. `WebAppIdentity` reads `CrBundleIdentifier` / `CrAppModeShortcutURL` from the shim so that:
  - `SoundSourceCatalog.audioOwnerBundleID(for:url:)` maps a shim to its browser. **Use it before creating a route**: a route keyed to the shim bundle would tap nothing.
  - A shim row, if one is ever shown (for example from an app picker), gets its own icon and its web brand colour: the YouTube Music shim gets YouTube red, by matching `music.youtube.com` to the catalog's `webHosts`.
- **Safari web apps** (`com.apple.Safari.WebApp.<UUID>`, macOS 14+ "Add to Dock") run as their own process hosting WebKit. Their GPU process's responsible process is the web app, not Safari, so rule 3 should attribute the sound to the web app with its own name and icon. This is inferred from WebKit's process model and not verified here: no Safari web app is installed, and creating one would change the owner's Dock. Tapping one has the same gap as Safari (§5).

## 4. Known limitations

- **Per tab:** impossible in every browser, as described above.
- **Exclusive / hog mode:** an app holding `kAudioDevicePropertyHogMode` owns the device. Taps on other apps' audio to that device fail, and SoundSplit can't send other apps there. This affects TIDAL, Qobuz and Amazon Music (Exclusive / Ultra HD settings), VLC S/PDIF passthrough, IINA/mpv `coreaudio-exclusive`, and Swinsian/VOX exclusive access.
- **Voice-processing IO (calls):** Zoom, Teams, Discord, WhatsApp, FaceTime and Webex use VPIO, which binds the input and output devices together for echo cancellation. Moving only the call's output elsewhere through a tap can weaken echo cancellation, because the canceller still hears the original device. FaceTime call audio is rendered by `avconferenced`, a daemon whose responsible process may not be FaceTime, so it may show up unattributed.
- **DRM / protected media:** FairPlay content (Apple TV+, Netflix/Disney+/Prime in Safari, the TV app) protects the *video* path. Video goes black in screen capture. Apple documents no rule that keeps protected *audio* out of Core Audio process taps, and public tap projects describe taps as leaving DRM playback intact, unlike virtual drivers. Treat it as **unverified**: checking it needs a running tap with System Audio Recording permission plus a protected stream, and neither was allowed in this pass. Chrome/Edge Widevine audio goes through the ordinary audio service, so it attributes and taps like any other Chrome audio.
- **Steam:** games are separate bundles, often with generic IDs (`com.unity3d.player`). The `~/Applications/<Game>.app` shortcuts Steam creates are shell stubs (`open steam://run/<id>`), not the game.
- **DAWs (Logic, Ableton, GarageBand):** they work, but a tap adds latency. Not suitable while recording or performing.

## 5. Findings for the audio layer (not changed here)

1. **Safari, Orion, DuckDuckGo and Safari web apps are attributed but probably not tapped.** `SSRouteRefreshSources` matches a process by bundle ID or by an executable under `<app>/Contents/`. `com.apple.WebKit.GPU` matches neither: its CA bundle ID is its own and its path is in the system Cryptex. So a Safari route most likely taps nothing, unless macOS 26's `CATapDescription.bundleIDs` resolves responsibility on its own, which is unverified. The fix is to also match processes whose responsible PID belongs to the route's app, the same SPI PlaybackActivityMonitor already uses. Each WebKit host has its own GPU process, so this is not over-broad.
2. **Chromium shims must be routed through their browser** (`audioOwnerBundleID(for:url:)`).

## 6. Row identity

### Icon (`SourceIcon`)

1. The app's live icon. For a web app this is its own shim bundle's icon, never the browser's. `NSRunningApplication.icon`, else `NSWorkspace.icon(forFile:)`. Both are IconServices multi-representation images; AppKit picks the closest representation for the drawn size. Verified: 16 pt@2x → 32 px, 32 pt@2x → 64 px, 64 pt@2x → 128 px, with no upscaling.
2. The last-known icon from `~/Library/Application Support/SplitSound/SourceIdentity/Icons/<bundle>.tiff` (16/32/64/128 px reps sharing one point size, rewritten when the app's version changes). Verified by resolving a test bundle, deleting it, then resolving again → `cached`, with the 64 px rep chosen for 32 pt@2x.
3. A neutral frosted squircle with the app's initial, drawn at draw time in the current appearance.

Helpers never show: rows carry the owner's bundle ID, and any helper URL is walked up to its outermost `.app`.

**macOS 26 icon styles (Default / Dark / Clear / Tinted):** IconServices renders the user's chosen system style. Drawing the same `NSImage` under `aqua` and `darkAqua` gave identical pixels for every app tested, so the style follows the system setting, not the drawing appearance. This Mac uses the Default style, and changing the setting to test the others was out of scope. `SourceIcon.purgeMemory()` exists so a style change can refresh icons.

### Colour (`AppAccent.resolve(bundleID:url:)`)

1. **Catalog brand** (`SoundSource.brand`, optional hand-tuned `light` / `dark`), including web brands for shims.
2. **Icon extraction**: the icon is downsampled to 32×32 sRGB. Pixels that are transparent (α < 0.5), near-black (OKLab L < 0.2), near-white (L > 0.93) or grey (C < 0.05) are dropped. The rest build a 24-bin hue histogram weighted by chroma² × α. The peak bin, smoothed with its neighbours, is averaged in OKLab, with chroma floored at 0.08. If under 6 % of the icon is chromatic, the icon counts as monochrome and step 3 applies.
3. **Fallback**: `AppAccent.fallback` (system accent).

Each colour is turned into two variants. Lightness is clamped into the band (OKLCH L 0.45–0.65 light, 0.55–0.75 dark), then moved darker (light mode) or lighter (dark mode) until it clears **4.5:1** against the worst-case surface: white in light mode, `#323232` in dark mode. Hue is kept; chroma drops only where sRGB can't hold it. For saturated reds this pushes the dark variant above 0.75 (Apple Music becomes `#FF686D`): the contrast floor wins over the band. Results are cached in `SourceIdentity/accents.json` per bundle ID + version + algorithm version. An uninstalled app reuses its last stored palette.

Sample icon-derived accents on this Mac (light / dark): Kyoku 2 `#0080A6`/`#2DB0DE`, QuickTime `#0672EA`/`#549BFF`, OBS `#455283`/`#8999CF`, Obsidian `#7E5ACF`/`#A786FF`, Claude `#C94F2B`/`#F27450`, VS Code `#097BC2`/`#41A0EB`, Xcode `#0075DD`/`#469BFF`, Ghostty `#254AB2`/`#6996FF`, Gmail PWA `#DD3439`/`#FF6763`, Blender `#B36000`/`#E28126`, Screen Studio `#6531AA`/`#B082FF`. TV, Linear and Capacities are monochrome, so they get the system accent.

## 7. Catalog

64 sources and 88 bundle IDs. **Bold** IDs were read from real bundles on this Mac. `org.mozilla.nightly` is Playwright's Nightly in `~/Library/Caches/ms-playwright`. The other IDs come from vendor documentation and common knowledge and are unverified here. Accents are computed by the code above; "icon" means the colour comes from the installed app's icon at runtime.

### Browser

| Source | Bundle IDs | Audio path | Accent light / dark | This Mac |
|---|---|---|---|---|
| Safari | **`com.apple.Safari`**<br>`com.apple.SafariTechnologyPreview` | webKitGPUProcess | `#0074E4` / `#4D9CFF` (brand #0A84FF) | verified |
| Google Chrome | **`com.google.Chrome`**<br>`com.google.Chrome.beta`<br>`com.google.Chrome.dev`<br>`com.google.Chrome.canary` | bundledHelpers | `#1A73E8` / `#559AFF` (brand #1A73E8) | verified |
| Chromium | `org.chromium.Chromium` | bundledHelpers | `#3072DF` / `#5C99FF` (brand #4285F4) | — |
| Arc | `company.thebrowser.Browser` | bundledHelpers | `#DE2B53` / `#FF677C` (brand #FF4F6D) | — |
| Dia | `company.thebrowser.dia` | bundledHelpers | icon (not installed) | — |
| Firefox | `org.mozilla.firefox`<br>`org.mozilla.firefoxdeveloperedition`<br>**`org.mozilla.nightly`** | bundledHelpers | `#D04900` / `#FF7139` (brand #FF7139) | installed, researched |
| Zen | `app.zen-browser.zen` | bundledHelpers | icon (not installed) | — |
| Microsoft Edge | `com.microsoft.edgemac`<br>`com.microsoft.edgemac.Beta`<br>`com.microsoft.edgemac.Dev`<br>`com.microsoft.edgemac.Canary` | bundledHelpers | `#0078D4` / `#3D9EFD` (brand #0078D4) | — |
| Brave | `com.brave.Browser`<br>`com.brave.Browser.beta`<br>`com.brave.Browser.nightly` | bundledHelpers | `#DD3700` / `#FF6A47` (brand #FB542B) | — |
| Opera | `com.operasoftware.Opera`<br>`com.operasoftware.OperaGX`<br>`com.operasoftware.OperaAir` | bundledHelpers | `#ED0023` / `#FF6861` (brand #FF1B2D) | — |
| Vivaldi | `com.vivaldi.Vivaldi`<br>`com.vivaldi.Vivaldi.snapshot` | bundledHelpers | `#E2292E` / `#FF685F` (brand #EF3939) | — |
| Orion | `com.kagi.kagimacOS`<br>`com.kagi.kagimacOS.RC` | webKitGPUProcess | `#7A5AF8` / `#988BFF` (brand #7B5CFA) | — |
| DuckDuckGo | `com.duckduckgo.macos.browser` | webKitGPUProcess | `#CE4923` / `#F9704B` (brand #DE5833) | — |

### Music

| Source | Bundle IDs | Audio path | Accent light / dark | This Mac |
|---|---|---|---|---|
| Music | **`com.apple.Music`**<br>`com.apple.iTunes` | ownProcess | `#E90E3B` / `#FF686D` (brand #FA2D48) | installed, researched |
| Spotify | `com.spotify.client` | ownProcess | `#008939` / `#1DB954` (brand #1DB954) | — |
| TIDAL | `com.tidal.desktop` | bundledHelpers | icon (not installed) | — |
| Deezer | `com.deezer.deezer-desktop` | bundledHelpers | `#A238FF` / `#B87EFF` (brand #A238FF) | — |
| Amazon Music | `com.amazon.music` | ownProcess | `#008389` / `#00C5CE` (brand #25D1DA) | — |
| YouTube Music | `com.github.th-ch.youtube-music`<br>**`com.google.Chrome.app.cinhimbnkkaeohfgghhklpknlkffjgod`** | bundledHelpers | `#EC0000` / `#FF6A59` (brand #FF0000) | installed, researched |
| SoundCloud | — (web only: soundcloud.com) | bundledHelpers | `#D34500` / `#FF6C38` (brand #FF5500) | — |
| Pandora | `com.pandora.desktop` | bundledHelpers | `#3668FF` / `#6B97FF` (brand #3668FF) | — |
| Qobuz | `com.qobuz.QobuzDesktop` | ownProcess | icon (not installed) | — |
| Cider | `sh.cider.electron`<br>`sh.cider.genten.mac` | bundledHelpers | `#D93750` / `#FF6976` (brand #FA586A) | — |
| Plexamp | `tv.plex.plexamp` | bundledHelpers | `#9E6D00` / `#E49F08` (brand #E5A00D) | — |
| Swinsian | `com.swinsian.Swinsian` | ownProcess | icon (not installed) | — |
| VOX | `com.coppertino.Vox` | ownProcess | `#C65100` / `#FF6D14` (brand #FF6A00) | — |
| Doppler | `co.brushedtype.doppler-macos` | ownProcess | icon (not installed) | — |

### Video

| Source | Bundle IDs | Audio path | Accent light / dark | This Mac |
|---|---|---|---|---|
| TV | **`com.apple.TV`** | ownProcess | system accent (monochrome) | installed, researched |
| QuickTime Player | **`com.apple.QuickTimePlayerX`** | ownProcess | `#0672EA` / `#549BFF` (icon) | installed, researched |
| VLC | **`org.videolan.vlc`** | ownProcess | `#B55F00` / `#FF8800` (brand #FF8800) | verified |
| IINA | `com.colliderli.iina` | ownProcess | icon (not installed) | — |
| mpv | `io.mpv` | ownProcess | icon (not installed) | — |
| Infuse | `com.firecore.infuse` | ownProcess | `#BA5D00` / `#F58220` (brand #F58220) | — |
| Plex | `tv.plex.desktop`<br>`tv.plex.plexmediaplayer`<br>`tv.plex.htpc` | bundledHelpers | `#9E6D00` / `#E49F08` (brand #E5A00D) | — |
| Stremio | **`com.westbridge.stremio5-mac`**<br>`com.smartcodeltd.stremio`<br>`com.stremio.stremio` | ownProcess | `#8A5AAB` / `#B786DA` (brand #8A5AAB) | installed, researched |
| Prime Video | `com.amazon.aiv.AIVApp` | ownProcess | `#007FAB` / `#00A8E1` (brand #00A8E1) | — |
| Netflix | — (web only: netflix.com) | bundledHelpers | `#E50914` / `#FF695B` (brand #E50914) | — |
| Disney+ | — (web only: disneyplus.com) | bundledHelpers | `#0063E5` / `#5A9AFF` (brand #0063E5) | — |
| YouTube | **`com.google.Chrome.app.agimnkijcaahngcdmfeangaknmldooml`** | bundledHelpers | `#EC0000` / `#FF6A59` (brand #FF0000) | installed, researched |
| Twitch | — (web only: twitch.tv) | bundledHelpers | `#9146FF` / `#AA83FF` (brand #9146FF) | — |

### Call

| Source | Bundle IDs | Audio path | Accent light / dark | This Mac |
|---|---|---|---|---|
| Zoom | **`us.zoom.xos`** | ownProcess | `#0B5CFF` / `#6398FF` (brand #0B5CFF) | installed, researched |
| Microsoft Teams | `com.microsoft.teams2`<br>`com.microsoft.teams` | bundledHelpers | `#5B5FC7` / `#8790FD` (brand #5B5FC7) | — |
| Slack | `com.tinyspeck.slackmacgap` | bundledHelpers | `#783680` / `#FF6482` (brand #4A154B) | — |
| Discord | `com.hnc.Discord`<br>`com.hnc.DiscordPTB`<br>`com.hnc.DiscordCanary` | bundledHelpers | `#5865F2` / `#7E91FF` (brand #5865F2) | — |
| FaceTime | **`com.apple.FaceTime`** | systemService | `#008932` / `#34C759` (brand #34C759) | installed, researched |
| Messages | **`com.apple.MobileSMS`** | ownProcess | `#008932` / `#34C759` (brand #34C759) | installed, researched |
| WhatsApp | `net.whatsapp.WhatsApp`<br>`desktop.WhatsApp` | ownProcess | `#00893C` / `#1DCF63` (brand #25D366) | — |
| Telegram | `ru.keepcoder.Telegram`<br>`org.telegram.desktop` | ownProcess | `#007DB2` / `#26A5E4` (brand #26A5E4) | — |
| Signal | `org.whispersystems.signal-desktop` | bundledHelpers | `#3470E9` / `#6297FF` (brand #3A76F0) | — |
| Webex | `Cisco-Systems.Spark`<br>`com.webex.meetingmanager` | ownProcess | `#0081A2` / `#00BCEB` (brand #00BCEB) | — |
| Google Meet | `com.google.Chrome.app.kjgfgldnnfoeklkmfkjfagphfepbbdan` | bundledHelpers | `#008937` / `#12B14C` (brand #00AC47) | — |
| Skype | `com.skype.skype` | bundledHelpers | `#007EAF` / `#00AFF0` (brand #00AFF0) | — |

### Podcast

| Source | Bundle IDs | Audio path | Accent light / dark | This Mac |
|---|---|---|---|---|
| Podcasts | **`com.apple.podcasts`** | ownProcess | `#9B4DCA` / `#C678F8` (brand #9B4DCA) | installed, researched |
| Books | **`com.apple.iBooksX`** | ownProcess | `#AE6400` / `#F89100` (brand #FF9500) | installed, researched |
| Audible | `com.audible.iphone` | ownProcess | `#AB6600` / `#F39511` (brand #F8991C) | — |
| Overcast | `fm.overcast.overcast` | ownProcess | `#BC5B00` / `#FC7E0F` (brand #FC7E0F) | — |
| Pocket Casts | `au.com.shiftyjelly.PocketCasts` | bundledHelpers | `#E32A28` / `#FF6A5D` (brand #F43E37) | — |

### Creative

| Source | Bundle IDs | Audio path | Accent light / dark | This Mac |
|---|---|---|---|---|
| OBS | **`com.obsproject.obs-studio`** | ownProcess | `#455283` / `#8999CF` (icon) | installed, researched |
| Logic Pro | `com.apple.logic10` | ownProcess | icon (not installed) | — |
| GarageBand | `com.apple.garageband10` | ownProcess | `#B36000` / `#F58A1F` (brand #F58A1F) | — |
| Ableton Live | `com.ableton.live` | ownProcess | icon (not installed) | — |
| Final Cut Pro | `com.apple.FinalCut` | ownProcess | icon (not installed) | — |
| Audacity | `org.audacityteam.audacity` | ownProcess | icon (not installed) | — |

### Game

| Source | Bundle IDs | Audio path | Accent light / dark | This Mac |
|---|---|---|---|---|
| Steam | `com.valvesoftware.steam` | bundledHelpers | `#007AC9` / `#1A9FFF` (brand #1A9FFF) | — |
