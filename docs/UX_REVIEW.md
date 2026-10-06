# SoundSplit UX review (Fable, 2026-10-06)

Source of truth for the onboarding + whimsy work. Build order is in §6.

## 1. Current state audit (top issues)

1. **Routes are born dead** — `AudioRoute.swift:10` defaults `enabled = false`. Add → nothing happens → hunt for a switch. Routes should be created enabled; "Add" should *be* the magic.
2. **No "currently playing" signal** — `kAudioProcessPropertyIsRunningOutput` is readable without TCC; picker should lead with "Spotify · playing now" instead of alphabetical Finder/Terminal.
3. **2 s polling instead of listeners** — `RouteStore.swift:41-49`. Use `AudioObjectAddPropertyListenerBlock` on devices/default output and `NSWorkspace` launch/terminate notifications; delete Refresh button and both "then refresh the list" hints.
4. **Status flicker** — `RouteStore.swift:214-215` toggles `heardIDs` every tick from an `exchange(0)` peak. Needs hysteresis (heard within last 10 s).
5. **"Audio access…" button shows on healthy routes** (`RouteRow.swift:48-51`) whenever audio is paused.
6. **Errors are grey text with raw OSStatus** (`AudioBridge.mm:262`, `RouteRow.swift:38`); string-matched `hasPrefix("Waiting for")`. Need typed errors.
7. **No permission choreography** — no pre-prompt framing, no `NSApp.activate()` before the TCC alert, no grant detection, no self-relaunch.
8. **Pause all has no inverse** (`RouteStore.swift:102-108`).
9. **Remove is instant, unconfirmed, un-undoable** (`RouteRow.swift:23`).
10. **Volume editable while paused**, silently no-op; no mute, no fine control.
11. **Notices far from their cause** (`RoutesView.swift:56`).
12. **Copy**: "Play through" → "Send to"; "System default (X)" → "Follow Mac output · X"; dense multi-idea sentences; explanatory text should be `Section(footer:)`.
13. **No identity** — generic `app` symbol; `NSRunningApplication.icon` is available. No device transport glyphs.
14. **Conventions** — `MenuBarExtra` `.menu` style can't host sliders → use `.window`; Open at login belongs in a `Settings` scene; `activate(ignoringOtherApps:)` deprecated; no shortcuts / `.help()` / default action.
15. **Accessibility** — no state-change announcements, status conveyed only by grey text, no focus restoration after Add, no Reduce Motion handling (no motion at all).
16. Diagnostics path still says `SplitSound`; nothing in-app points to it on failure.

## 2. The aha moment

**Sound physically jumps from one place to another the instant you ask.** Spotify plays from the laptop; tap "→ AirPods"; it's in your ears while everything else stays put.

Fastest path: detect what's playing (no permission needed) → show its icon + live meter + "Spotify is playing through MacBook Pro Speakers." → outputs as big targets → one click = create *enabled* route = TCC prompt (first time) = audio jumps. Target: **< 10 s**, one decision, one system alert.

TCC choreography rules:
- Frame it immediately before the click, using macOS's words ("System Audio Recording").
- `NSApp.activate()` right before starting the engine so the alert lands on top.
- **Stage the route first, persist it, then ask.** Persist route (enabled) + `onboarding.step = .awaitingPermission` *before* the tap call so a relaunch resumes the exact scene and the route starts itself.
- Treat the blocking call as `.permissionPending` ("Waiting for your answer…").
- On denial: one recovery card ("Open Privacy Settings", self-relaunch) + a probe every 2 s so the card turns green by itself on grant.
- Probe (empty-process `CATapDescription`, created then destroyed) is also the pre-flight: returning users with permission skip the permission scene.

## 3. Onboarding — "The Jump"

Floating ~520×420 window, `.glassEffect()` chrome over a `MeshGradient` coloured from source app icon → destination. Nothing autoplays > 700 ms; every scene has a visible next action; Skip on every scene (no confirm).

Springs: `snap` (0.18, 0.90), `settle` (0.32, 0.82), `bounce` (0.45, 0.65). Sound master gain 0.25, pinned to system default output, "Play sounds" toggle in scene 1's corner.

- **Scene 0 — Pre-flight (invisible, < 50 ms):** probe tap → granted/denied/unknown; `playingApps`; outputs.
- **Scene 1 — "Something's playing":** loudest playing app icon (64 pt) rises 24 pt with `bounce`, opacity 180 ms; ring of 24 bars (`Canvas` + `TimelineView`) at idle 0.15–0.3 (honest "playing" label pre-permission); current-output pill slides in +120 ms. Title "Spotify is playing." Subtitle "Right now it comes out of your MacBook Pro Speakers." Button "Choose where it should go →". **No sound.** Nothing playing: three recent icons fanned (−12°, 0°, +12°), "Play something." — re-detect every 1 s, collapse into scene 1 via `matchedGeometryEffect`; "Pick an app instead" link.
- **Scene 2 — "Where should Spotify go?":** icon docks top-left to 40 pt (`settle`); device cards stagger 40 ms, rise 12 pt; transport glyph + name; dotted `Canvas` path from icon to each card (current device solid). Hover lifts 2 pt, dash phase flows. Arrow keys + Return. Select → `latch.on`. Subtitle "Everything else stays where it is." Only built-in device → "Connect AirPods or speakers" card with pulsing Bluetooth glyph, live-filled.
- **Scene 3 — "One permission." (only if not granted):** card slides right; bright line broken by `lock.fill` (`snap`). Body: "macOS will ask to let SoundSplit record *System Audio*. It only hears the apps you route, and nothing is saved." Continue → persist + activate + start. Pending: lock `.variableColor.iterative`, "Waiting for your answer…". Deny/10 s timeout: `lock.slash` one-overshoot `bounce`, "macOS said no — easy to fix.", "Open Privacy Settings" + "Relaunch SoundSplit" (enabled when probe says granted). No sound on deny.
- **Scene 4 — "The Jump":** triggered by first real `metrics.peak > threshold` (1.5 s cap → "Routed. Press play to hear it."). Lock dissolves 120 ms; `KeyframeAnimator` dot travels the path 420 ms; card bounces 1→1.06→1, glyph `.bounce`; meter ring moves to the card via `matchedGeometryEffect`; mesh destination colour blooms 600 ms. Title "Hear that?" Subtitle "Spotify now plays through AirPods Pro. Everything else stays on your speakers." Volume slider appears +80 ms. Sound: `whoosh` panned source→destination (skip if muted or destination == system default). "Done" / "Route another app". Engine failure → typed error inline, never scene 4.
- **Scene 5 — "Lives here":** window shrinks/flies to the status item frame (`settle`, 500 ms), menu bar icon `.bounce`, 2 s callout "SoundSplit lives here. ⌥⌘S opens it." Sets `onboarding.complete`.
- **Reduce Motion:** 200 ms crossfades only; static meter; static mesh; jump = dotted→solid line + accent border. Sounds still play.
- Closing onboarding at any point keeps the staged route.

## 4. Design primitives

**Colour** — `surface.window` (windowBackground), `surface.card` (.regularMaterial), `surface.float` (.glassEffect); system label colours for text; state colours: `live` green, `ready` accent, `paused` secondaryLabel, `attention` orange (self-healing), `error` red (needs user). `accent.app(bundleID)` = dominant icon colour clamped OKLCH L 45–65 light / 55–75 dark; `accent.device(transport)` = Bluetooth indigo, USB teal, built-in grey, HDMI/DP violet, AirPlay blue, virtual slate. State colours are the only colours on status; accents carry identity, never meaning; gradients flow source → destination; 4.5:1 contrast.

**Type** (text styles only) — largeTitle onboarding titles; title2 route app name; headline section/device names; body; callout status; caption diagnostics. Percent readouts: `.monospacedDigit()`, rounded, title3 medium.

**Spacing** — 4-pt base: 2, 4, 8, 12, 16, 24, 32, 48. Row inner 12, groups 8, sections 16, onboarding inset 32. Hit targets ≥ 28×20.

**Radius** (concentric) — control 6, row 10, card 14, float 20, pill capsule. Nested = parent − padding.

**Elevation** — flat / material (no shadow) / float (Liquid Glass; shadow only during drag: r24 y12 black 0.18).

**Motion** — `spring.snap` (0.18/0.90) toggles, press 0.97, checks; `spring.settle` (0.32/0.82) layout, insert/remove; `spring.bounce` (0.45/0.65) arrivals, max one overshoot; `ease.fade` 120 ms easeOut; `ease.drift` 600 ms easeInOut; `tl.meter` 60 ms attack / 300 ms release; `stagger` 40 ms, cap 6. Physics for things that move, eases for things that appear. Numbers via `.numericText()`. Reduce Motion: springs → fade, stagger 0, meter 4 Hz, drift none.

**Sound** — Glass palette (superseded marimba/wood, see VISUAL_LANGUAGE §8), D major pentatonic, 48 kHz, one player per cue pinned to system default output, master 0.25.

| Cue | Character | Length | Plays when | Never when |
|---|---|---|---|---|
| `tick` | soft click | 8 ms | slider crosses 0/50/100 | same detent within 300 ms |
| `latch.on` | D5→F5 | 120 ms | user turns route on / selects destination | programmatic enable |
| `latch.off` | F5→D5 | 100 ms | user turns route off, Pause all | programmatic stop |
| `arrive` | D5–A5 | 180 ms | route created in main app | during onboarding |
| `whoosh` | filtered noise sweep, panned | 350 ms | onboarding Jump; live route changes destination | destination is system default; permission pending; muted |
| `undo` | A5–D5 | 180 ms | Undo after remove | — |
| `nudge` | muted low thud −12 dB | 150 ms | typed error appears | self-healing errors |

Global: only on direct gestures or the onboarding payoff; 300 ms debounce per cue; respect in-app "Play sounds" and `com.apple.sound.uiaudio.enabled`; never while an alert/TCC prompt is up.

**Connecting rule** — each state has one colour, glyph, verb, optional sound: live = green / `speaker.wave.3` variableColor / "Playing through X" / silent; ready = accent / `speaker.wave.2` / "Ready · play something"; paused = secondary / `pause.circle` / "Paused" / latch.off; attention = orange / `exclamationmark.triangle` / "Waiting for AirPods"; error = red / `xmark.octagon` / "macOS blocked audio access" / nudge. Motion speed tracks radius (pill/control → snap, row → settle, card/float → settle/bounce). `bounce` moments may sound; `settle` silent unless user-initiated; `fade` always silent.

## 5. Component inventory (main app)

- **Menu bar** (P0): `.window` style panel with compact rows; icon states slash / speaker / wave.2 / wave.3 variableColor (live) / badge orange / red; ⌥⌘S.
- **Route row** (P0): states paused, starting, permissionPending, ready, live, attention(deviceMissing/appNotRunning), error(permissionDenied/captureFailed). Real icon + 3 pt accent edge, device chip as picker trigger, state-coloured status, flowing arrow while live, insert/remove `settle`, VoiceOver announcements + combined label.
- **Volume** (P0/P1): disabled when paused; detents + tick; Option fine-drag; double-click → 100%; mute button; `.numericText()`; level strip behind track.
- **App picker** (P0): icon grid — Playing now / Recently played / Everything else; routed apps show destination chip.
- **Device picker** (P0): cards with transport glyph; "Follow Mac output · X" first; whoosh on live re-route.
- **Add route** (P0): sheet → app grid → device cards → route created **enabled**, `bounce` + `arrive`, focus to new row.
- **Toggle** (P0): `snap`, latch sounds, Pause all ↔ Resume all.
- **Remove** (P0): Delete key + context menu, glass Undo toast 6 s, ⌘Z.
- **Empty state** (P1): embedded onboarding scene 1.
- **RecoveryCard** (P0): glyph, title, consequence, 1–2 actions, Details (stage + OSStatus) + Copy diagnostics, self-updating permission probe.
- **Settings scene** (P0): login, sounds, motion override, diagnostics folder.

## 6. Build order

1. State model (`RouteState` enum + 10 s heard hysteresis)
2. Event-driven catalog (listeners, delete Refresh + hints)
3. Playing-now detection (`IsRunningOutput`)
4. Permission probe + typed errors + self-relaunch
5. Design tokens (`Tokens.swift`)
6. Accent extraction
7. Sound engine
8. Route row · 9. Volume · 10. Toggle · 11. Remove + Undo · 12. Device picker · 13. App picker · 14. Add flow · 15. RecoveryCard · 16. Menu bar panel · 17. Settings
18–22. Onboarding scenes 1–5 · 23. Reduce Motion pass · 24. Copy pass
