# Menu-bar popover prototype

The daily surface of SoundSplit: one row per app, where it plays, how loud. A throwaway, browser-only prototype for deciding the design before SwiftUI. Nothing here ships.

## Open it

`index.html` loads React 19, Motion and DialKit 1.4.3 from esm.sh and the frosted-glass icons from `icons/`. Browsers block ES modules and relative images on `file://`, so serve the folder:

```sh
cd prototype/popover && python3 -m http.server 5178
# open http://localhost:5178
```

No npm install. Needs a network connection the first time (CDN).

- **Left:** scenario buttons ("Spotify starts", "Plug in AirPods", "Zoom errors", "Nothing playing", …) and review toggles (Reduce Motion, Sounds, Light/Dark, label-off and colour-off tests from VISUAL_LANGUAGE §11).
- **Top right:** DialKit panels for springs, panel glass, frost, sizes and level smoothing.
- **Bottom:** the DialKit timeline for the "jump" choreography. Change Spotify's "Plays on" to scrub it.
- URL flags: `?clean` hides the scenario rail (for screenshots), `?rm` starts in Reduce Motion. Console hooks: `__run('Zoom errors')`, `__tl.seek(0.3)`.

**Icons.** `icons/device-headphones|device-builtin|lock.svg` are the frosted-glass set from the Glass icon agent (`glass-frost` direction); `icons/menubar-*.svg` come from `Resources/Icons`. Desk speaker, HomePod and display are glass-styled placeholders drawn in `PlaceholderGlass`. Everything goes through one `<Icon name>` component, so swapping in the finished set means dropping SVGs into `icons/` and adding them to `ICON_FILES`.

**Frosted glass material (owner direction).** Rest = soft frost. Blocked/paused = frost densifies and the tint drains to cool grey (`--veil-cool`, greyscale content). Playing = frost thins and the app's tint glows through from behind, ∝ live level. Arrival = specular glint sweeping from the leading side (where the sound came from) + jelly squash. Dials: `Glass` panel.

---

## Concept packet (written before any code)

### User outcome
"Zoom is in my AirPods, Spotify is on the speakers, and I can see that at a glance." The user changes a *property of an app* (where it plays, how loud) and sees it happen. They never build anything, never read anything.

### Real situations the screen must survive
1. **Spotify on the desk speakers + a Zoom call in AirPods.** Two live rows, two different destinations, both obviously working. The user glances, sees both rows breathing, closes the popover.
2. **Plugging in headphones mid-song.** macOS switches its own output to the AirPods. Every app on "Same as Mac" follows: their chips change to AirPods with a glint. Apps the user pinned to the speakers stay put, visibly unaffected. That difference is the whole product, shown without words.
3. **An app erroring.** Zoom's connection fails. Its row's path snaps (×), the chip frosts over, and one calm line says what to do: "Couldn't connect · Try again". Nothing shakes, nothing turns the whole panel red.
4. **Nothing playing.** The panel shows the Mac's own speakers as a frosted object waiting, and two words: "Nothing playing". When sound starts, the app arrives into the list. No paragraph, no "how to".
5. **A device disappears while open.** AirPods die. Zoom (pinned to AirPods) goes to "Waiting for AirPods" with the attention dots calling out; Same-as-Mac apps drop back to the speakers with a glint.

### Verb / object
**Send** (verb) **an app's sound** (object) **to a device**. UI words: "Plays on", "Same as Mac". Never route, output, device, stream.

### Interactions: before → transition → after

| Interaction | Before | Transition | After |
|---|---|---|---|
| Open "Plays on" | Row shows chip `[🎧] AirPods` | Row grows in place (settle); checkmark list slides out from under the chip, items rise 4 pt and stagger 40 ms | List: "Same as Mac" first, then devices, ✓ on the current one |
| Hover a device | List at rest | A dotted lead-in draws into that item's icon (preview: "sound would go here") | Dotted cue visible; nothing committed |
| **Change device on a playing app (the jump)** | Sound flows row → old chip | ✓ snaps; list folds; a signal leaves the app icon (source recoils), travels the row's flow path at 600 pt/s to the chip; old device frosts out as it leaves; **on arrival** the new device lands with a glint sweeping from the left (the side the sound came from), a jelly squash, the device's own receive motion; the glass whoosh's ping lands on that frame | Chip shows new device, backlit by the app's tint ∝ level |
| Change device on a quiet app | Grey path | Same, without the travelling signal (no sound to move); chip crossfades + glint | Chip shows new device, path solid grey |
| Volume drag | Track at value | Fill follows the pointer 1:1 (no animation), number tooltip | New value; 100 % detent |
| App starts playing | Not in list / dim recent row | Row arrives at the top (settle, rises 8 pt); one pulse travels icon → chip; chip frost thins, tint glows through | Live row |
| App stops (after hysteresis) | Live | Tint drains chip → source over `drift` | Ready row; leaves after 60 s grace |
| Device plugs in | List/chips as before | Same-as-Mac chips glint to the new device; an open list gets a new item rising in (settle) | |
| Device disappears | Chip shows device | Pinned rows: chip frosts, attention dots start; Same-as-Mac rows: glint back to speakers | |
| Error | Live | Path halves recoil, × scales in (snap), chip frosts; one line + one button appear | Calm error row |

### Invariants (true in every frame)
- Every row reads as a left → right sentence: **[app] ⟶ [device]**. The app is always leading, the device always trailing.
- Colour on a row only while sound is really flowing (tint ∝ real level). At rest, achromatic frost.
- The device the user chose is always visible, even when missing (frosted, never removed).
- The checkmark is always on exactly one item.
- Nothing moves unless sound or the user caused it. The only loops: live flow, attention dots, pending keyhole.

### Nearest neighbours, and why we're not them
- **macOS Sound menu / Control Center Sound module** — one slider and one device for the *whole Mac*. We look like its sibling (same capsule slider, same checkmark list), but every row starts with an *app icon*, so it can't be mistaken for system volume. The footer row ("Everything else") is literally the Control Center model, shrunk to one line, so the relationship is explicit.
- **Control Center AirPlay picker** — a flat device list with a checkmark. We reuse it exactly for "Plays on" (convention, research §3), but inline under the row, and with "Same as Mac" first.
- **SoundSource** — the category leader's popover: system devices on top, then dense rows with meter, slider, mute, boost, output menu, effects. We drop meters (the level lives in the chip's glass tint and the path weight), boost, mute, effects, and the system-device header; we add the flow cue and the jump. Fewer controls per row, nothing technical.

### Forbidden here
Instructional text; meters/EQ bars; divider lines between rows; "route", "output"; shaking on error; confetti; loops without sound; a node canvas.

### Tests (VISUAL_LANGUAGE §11)
Toggles on the page run them live: **label-off** (all text hidden), **colour-off** (greyscale), **motion-off** (Reduce Motion).

---

## Key decisions

1. **"Plays on" opens inline, not as a nested popover.** A popover from a popover fights focus, clips at the screen edge and adds a second floating plane (VISUAL_LANGUAGE §9 allows three planes). Control Center on macOS 26 expands modules in place; the AirPlay list in Control Center is a flat in-place list. Inline keeps the keyboard order linear (row → list → next row) and the VoiceOver tree flat. Only one list open at a time; opening another folds the first.
2. **The chip is the picker trigger and the destination.** It's where the sound lands, so it's also where you change where the sound lands. One control per idea.
3. **Level lives in the glass, not in a meter.** Frosted glass, backlit: the chip's frost thins and the app's tint glows through it in proportion to the real level; the flow path's weight follows the same level. No bars. Rest = soft frost; paused/blocked = denser frost, tint drained to cool grey (owner direction, frosted glass).
4. **Two densities of row.** Playing rows are two lines (sentence + slider). Quiet rows (recent, kept, not running) are one line, frosted, slider revealed on hover/focus. This keeps the visible interactive count low (§1a "≤ 5 before engaging") while the thing you're listening to is always one gesture away.
5. **Footer = "Everything else".** A single line: Mac icon, "Everything else", chip with the Mac's current device. It's the trunk the Same-as-Mac rows follow; changing it makes those rows' chips glint in sequence, which teaches "Same as Mac" without a sentence.
6. **Settings and Quit behind one ⋯ button** at the footer's trailing edge (a standard menu: Settings…, Pause all, Quit). ⌘, and ⌘Q work while the popover is open. No header, no title: the menu-bar icon is the title.
7. **"Same as Mac" has no glass chip** (added in round 2). A glass capsule means "you put this app here". Following the Mac draws only the device icon and a secondary label, echoing the footer. This is the label-off difference between "Safari follows the Mac" and "Safari is pinned to the MacBook".
8. **State words are ≤ 3 and only when the picture can't say it alone**: "Paused", "Waiting for AirPods", "Couldn't connect" + "Try again", "Allow in Settings", "Check macOS prompt". Live, ready and starting need no words.

## Row states (RouteState → picture)

| State | Path (row → chip) | Chip glass | App icon | Words / control |
|---|---|---|---|---|
| no route, playing (Same as Mac) | solid, flowing, weight ∝ level | no glass: bare device icon + secondary "Same as Mac" | clear | — |
| `live` | solid, flowing | backlit ∝ level | clear | — |
| `ready` | solid grey, still | soft frost | clear | — |
| `starting` | dots light one by one toward the chip | frost thinning | clear | — |
| `paused` | two bars drop into the path; after them dims | dense frost, cool grey | frosted | "Paused" + Resume |
| `permissionPending` | path broken by a lock, keyhole breathing | dense frost | clear | "Check macOS prompt" |
| `error(permissionDenied)` | path broken by a lock | dense frost | clear | "Allow in Settings" (button) |
| `attention(deviceMissing)` | dotted, dots call out one at a time | device frosted at 40 % | clear | "Waiting for AirPods" |
| `attention(appNotRunning)` | dotted grey | soft frost | frosted | — (one-line row) |
| `error(captureFailed)` | halves recoil, × in the break | dense frost | clear | "Couldn't connect" · "Try again" |

## Keyboard

- Opening the popover focuses the first row. **↑ / ↓** move between rows (roving focus; Tab also walks every control).
- **Return / Space / →** on a row or chip opens its "Plays on" list, focus on the checked item. **↑ / ↓** move, **Return** chooses (and closes), **Esc / ←** closes without change and returns focus to the chip.
- On the volume slider: **← / →** 5 %, **⌥ ← / →** 1 %, **Home / End** 0 / 100 %.
- **Esc** with no list open closes the popover. **⌘,** Settings, **⌘Q** Quit, **⌘P** Pause all.

## VoiceOver

- Each row is a group labelled as one sentence: "Spotify, playing, plays on AirPods Pro, volume 80 percent." Not playing: "Slack, quiet, plays on Same as Mac."
- The chip is a pop-up button: "Plays on, AirPods Pro". The list is a menu of radio items ("Same as Mac, MacBook Pro Speakers, checked").
- The slider is "Spotify volume, 80 percent".
- Announcements (polite live region) only for user-caused or meaningful changes: "Spotify now plays on AirPods Pro." "AirPods Pro connected." "Zoom couldn't connect." No announcements for level changes.
- State words are part of the row label, so the glyph-only states (live, ready) are still spoken.

## Reduced motion

Toggle on the page (in the app: system setting or SoundSplit's override). Keeps meaning, drops travel: no travelling signal (the path goes solid and the chip crossfades in 120 ms), no glint sweep or squash, no flowing dashes (live is a solid, tinted path), attention dots static, list opens with a fade.

## Critique log

Appended after each review round. Format: interface-craft `design-critique.md`. These are the agent's own checks; aesthetic approval is the owner's call.

### Round 1 (screenshots: default call, error + pending + AirPods in, denied + quit + AirPods out, paused + starting, waiting for AirPods, nothing playing, mid-jump)

**Context.** A menu-bar utility opened for two seconds, many times a day, often mid-call. Routine and low-stakes, except when sound is going to the wrong place during a meeting, when it becomes urgent.

**First impressions.** The sentence structure works: four rows, each `[app] ⟶ [device]`, readable without labels. But the eye lands first on the two white slider knobs, then on the green and blue chips, and only then on what's actually happening. The live paths are beaded with white dots and look busy.

**Visual design**
- **Live path looks dotted** — the flowing highlight was a 0.1/9.9 dash, which renders as white beads on the line. Dotted is our grammar for *possible / not yet* (the waiting state uses dots). In colour-off, live and waiting are nearly the same picture. Live should be a solid line with a long, soft sheen moving along it.
- **Slider knobs outweigh the destination** — two 16 pt pure-white knobs are the brightest marks in the panel. Volume is secondary to "where". Smaller knob (13 pt), lower-contrast fill.
- **Chips read as coloured buttons** — tint at 0.9 makes the Desk and AirPods chips look like selected toggles or primary buttons rather than glass lit from behind. Backlight max to 0.6, radiating from the leading edge where sound enters.
- **Ragged path starts** — path length depends on the app name, so the four lines start at four different x positions. A fixed name column (64 pt) lines every path up and gives the chips a calm right edge.
- **Paused icon looks broken** — blur 1.6 with no veil reads as a rendering bug, not frosted glass. Needs a veil and a rim so it reads as a sheet of frost in front of the icon.
- **Glint was a white smear** — at 0.95 white over 40 % of the chip, the arrival glint covered the label; before arrival it was parked half-inside the chip, so mid-travel frames showed a white blob. Narrower, 0.55 peak, plus-lighter, invisible until the arrival marker.

**Interface design**
- **False focus on open** — the first row was highlighted on open (focus-within from programmatic focus), so it looked selected. Highlight only for keyboard focus (`:has(:focus-visible)`).
- **List opened below the slider** — the checkmark list appeared under the volume, far from the chip that opened it. It now opens directly under the sentence; the slider hides while choosing (one thing at a time).
- **Footer label truncated** — "Everything e…": the footer needs its own spacing; the label is the one piece of text there.
- **Footer used the brand mark** — the SoundSplit mark means "this app", not "all other apps". Replaced with four frosted squircles (every other app).

**Consistency & conventions** — The checkmark list and capsule slider match Control Center; the chip + chevron is a standard pop-up button. The Glass-set icons (headphones, laptop, lock) and the placeholders (desk speaker, HomePod, display) are close enough in material that swapping in the real set is structurally invisible.

**User context** — Mid-call, the user wants "is Zoom in my AirPods?" answered in under a second. The row does that. "Waiting for AirPods" and "Couldn't connect · Try again" are calm and specific.

**Top opportunities (applied before round 2)**
1. Live path solid + sheen; never dots.
2. Quieter knobs and backlight, so the destination is the focal point.
3. Fixed name column.
4. List directly under the sentence; slider hidden while choosing.
5. Keyboard-only focus highlight; glint only at arrival.

### Round 2 (screenshots: default after fixes, list open + Studio Display connecting, jump at 0.20 s and 0.45 s, light mode, label-off + colour-off, Reduce Motion jump + AirPods out)

**First impressions.** The focal point moved to where it belongs: the column of chips on the right, with the backlit ones clearly carrying sound. The paths line up and read as one column of arrows. The panel is calmer.

**Visual design**
- **Label-off failure: Same as Mac vs a chosen MacBook** — with text hidden, Safari's "Same as Mac" chip (laptop icon in a glass capsule) was identical to a row explicitly set to the MacBook. That hides the most important distinction in the product. *Fix:* "Same as Mac" draws no glass object, just the device icon and a secondary label (nothing has been placed there; it echoes the footer). Placed choices are glass capsules. Now label-off shows two different things. This also maps 1:1 to `AppAudioRow.isCustomised`.
- **Empty chip mid-jump** — between the old device frosting out (ended 0.24 s) and the arrival (0.36 s) the chip was blank for 120 ms. *Fix:* leave stretched to 0.26 s so the old device is still dissolving when the signal lands.
- **Glint now reads as a specular streak**, not a smear, and only exists after the arrival marker. The squash at 0.07 is felt rather than seen; owner to tune in the Glass panel.
- **Light mode** holds: the frosted panel over a bright wallpaper stays legible; the green backlight on Desk is the only saturated colour besides app icons.

**Interface design**
- **Device arrival in an open list works** (Studio Display rises into place with the `arrive` cue), but the list grows the popover downward; on a short screen the footer can be pushed off. In SwiftUI the panel should cap its height and scroll the app list, never the footer.
- **Menu-bar icon didn't say "waiting"** — it showed the brand mark while Zoom waited for AirPods. *Fix:* menu-bar glyph now uses the repo's `menubar-*.svg` states: attention for error/waiting/pending, live, ready (something customised), none.
- **Reduce Motion** — every state stays distinct (dotted waiting path is static, live is a solid tinted line, chip swaps with a 120 ms crossfade). During the 120 ms crossfade, status line and slider briefly overlap; acceptable at that duration.

**Colour-off** — live (thick path with sheen, glass chip) vs ready (thin grey line) vs waiting (dotted) vs error (× in the break, frosted chip) vs paused (bars) are all distinct in greyscale.

**Still open (not fixed, for the owner)**
- Chip width changes with the device name (Desk → HomePod), so the path shortens on arrival. Equal-width chips would be steadier but waste space; a layout animation on the chip would hide it.
- Two glass objects per row (app icon, device chip) plus the slider: at six playing apps the panel is ~460 pt tall. Collapsing sliders for all but the hovered row would halve that, at the cost of one-glance volume.

## Owner decisions (2026-10-06)
1. **Missing device → plays on the Mac.** While an app's chosen device is away, its sound follows the Mac's current output; it returns to the chosen device automatically when it reconnects. Row reads e.g. "AirPods away · on Mac" (attention tone), never silence.
2. **Footer can change the Mac's own output.** Yes.
3. **Chip width animates** (settle spring) when the device name changes; the path length follows.
4. **Sliders on hover only**, except the row being interacted with (keyboard focus, open picker, or dragging).
5. Squash 0.07 and glint strength approved as tuned.
6. **Keep the pointer tilt** on the empty-state glass device.

**Popover approved for Swift build**, one component at a time: app row → Plays-on picker → footer → panel shell → empty state.
