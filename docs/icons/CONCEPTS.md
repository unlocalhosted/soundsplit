# SoundSplit icon concepts (phase A)

Concept packets required by `docs/VISUAL_LANGUAGE.md` §6, written before any geometry. Every glyph is a piece of one diagram: **Source → Signal → Path → Destination** (§3). Geometry rules live in `README.md`; the owner reviews the result in the in-app icon gallery.

## Shared vocabulary

Every icon is assembled from these parts and nothing else:

| Part | Drawn as | Means |
|---|---|---|
| `source` | Filled dot, r 1.5 | Where sound starts (an app). The only circle that is filled. Circles mean points (§5). |
| `wave-1…3` | Concentric arcs on the source's centre, radii 4.5 / 8.25 / 12, ±45° | Sound actually present (the signal). Only drawn when sound is real (§2 *Honest*). |
| `path` | Horizontal line, or a cubic leaving and entering horizontally | Where the sound goes. Solid = active, dotted = possible, broken by a glyph = blocked (§3). |
| `receiver` | Short vertical rounded bar at the trailing end | The destination's edge: where the path lands. Used wherever the destination has no device picture of its own. |

Flow is always leading → trailing. No arrowheads anywhere: direction is told by source dot (leading) and receiver bar (trailing). Arrowheads are generic UI chrome and would make the set look like SF Symbols.

**Global forbidden motifs (§12):** plugs, cables, jacks, patch cords; musical notes; EQ or meter bars not driven by level; speaker cones with waves (that is the macOS volume HUD and Sound menu); the Bluetooth rune; Apple's AirPlay triangle-in-rings mark; arrowheads; sparkles.

**Tests for every packet (§11):** *label-off* (meaning without words), *motion-off* (still states distinct), *colour-off* (distinct in greyscale; template images are monochrome), *16 pt* (reads at menu-bar size), *counterfactual* (remove a part and see whether information is lost), *nearest neighbour* (not mistaken for a macOS glyph).

---

## Destinations (device chips)

Call site for all seven: the "Plays on" checkmark list (one row per device: glyph · name · checkmark) and the device chip in each app row (`[Spotify] ⟶ [glyph AirPods]`), shown at 13–16 pt. They must share one optical weight so a list of mixed devices looks even. None of them may contain waves: a device glyph names a thing, it does not claim sound is playing (that's the flow indicator's job).

### `device-headphones` (Bluetooth transport)
- **Outcome:** "Spotify plays on my headphones." Picks the thing on the user's head.
- **Verb/object:** send → headphones.
- **Before → transition → after:** chip at rest → selected (checkmark appears, glyph tints with the Bluetooth accent) → arrival bounce when the signal lands.
- **Invariant:** headband arc + two ear cups.
- **Nearest neighbour rejected:** Bluetooth menu extra (rune) — no rune; AirPods (Apple trademark stem shape) — generic over-ear cups instead.
- **Forbidden:** cable hanging from the cups, rune, waves.
- **Tests:** label-off ✓ headphones are universally recognised; 16 pt ✓ two cups survive as two blocks; counterfactual: remove the band and it reads as two pills → band stays. Bluetooth speakers also show this glyph (most Bluetooth outputs are headphones); accepted.

### `device-desk` (USB transport)
- **Outcome:** "Send it to the box on my desk" (USB speakers, DAC, headset base, interface).
- **Verb/object:** send → desk audio box.
- **Before → transition → after:** as above.
- **Invariant:** a landscape body with one large round control and a small indicator.
- **Nearest neighbour rejected:** SF `cable.connector` (the old symbol) — forbidden plug motif, and "USB" means nothing to the audience test. Radio glyph — no antenna.
- **Forbidden:** plugs, cables, ports.
- **Tests:** label-off: reads as "a hi-fi box", which is what a USB audio device is to a non-technical user; 16 pt ✓ (knob + body); counterfactual: drop the indicator dot and it reads as a plain dial → dot kept.

### `device-builtin` (built-in speakers)
- **Outcome:** "Back to the Mac's own speakers."
- **Invariant:** open laptop, screen above a wider base.
- **Before → transition → after:** as above.
- **Nearest neighbour rejected:** `same-as-mac` — that glyph is a merge of paths, never a computer, so the two can sit next to each other at the top of the list without confusion.
- **Forbidden:** waves on the screen (would claim sound).
- **Tests:** 16 pt ✓ (screen + base with a clear gap); desktops with built-in speakers (iMac) also get this glyph; accepted as "this Mac".

### `device-display` (HDMI / DisplayPort)
- **Outcome:** "Play through my monitor / TV."
- **Invariant:** screen on a stand.
- **Nearest neighbour rejected:** laptop (built-in) — stand instead of base; Apple TV — no "tv" label.
- **Forbidden:** cables to the display.
- **Tests:** label-off ✓; 16 pt ✓.

### `device-wireless` (AirPlay transport)
- **Outcome:** "Send it to the speaker in the other room."
- **Invariant:** a soft speaker body (with the speaker family's driver dot) and two arcs above it on one centre — something that receives sound over the air.
- **Nearest neighbour rejected:** the AirPlay picker button (rings + triangle) — explicitly not drawn; the Wi-Fi menu extra — arcs face up but sit on a body, and there is no dot at the centre.
- **Forbidden:** Apple's AirPlay mark, Wi-Fi fan with a dot.
- **Tests:** 16 pt ✓ (body + two arcs); counterfactual: without arcs it's the generic speaker → arcs carry "over the air".

### `device-combined` (virtual / aggregate)
- **Outcome:** "Send it to a combined device" (aggregate, multi-output, virtual drivers).
- **Invariant:** two overlapping rounded squares with the shared region filled — two things acting as one.
- **Nearest neighbour rejected:** SF `square.on.square` (copy) — the filled overlap makes it a merge, not a duplicate.
- **Forbidden:** 3D stacks (old symbol), plug icons for drivers.
- **Tests:** colour-off ✓ (fill carries the meaning); 16 pt: the overlap is a 3 px square at 2×, visible.

### `device-speaker` (unknown transport)
- **Outcome:** a device we can't classify still looks like "a speaker".
- **Invariant:** portrait cabinet, woofer ring, tweeter dot.
- **Nearest neighbour rejected:** macOS volume HUD (cone + waves) — no cone, no waves.
- **Tests:** 16 pt ✓.

### `same-as-mac` (first item in every "Plays on" list)
- **Outcome:** "Spotify plays wherever the Mac plays." The default; following, not choosing a thing.
- **Verb/object:** follow → the Mac's choice.
- **Before → transition → after:** the app's own path (branch) runs alongside → curves in and **merges** into the Mac's main path → one path lands on the receiver.
- **Invariant:** two paths become one before a single receiver.
- **Nearest neighbour rejected:** `device-builtin` (laptop) — this glyph is never a computer, because "Same as Mac" may mean AirPods right now; Git "merge" glyph — no arrowheads or nodes on the trunk, ends in a receiver bar, and it lives only in the audio picker.
- **Forbidden:** laptop or desktop outlines, chain links, a "link" symbol.
- **Tests:** label-off: "this joins the main stream"; counterfactual: remove the branch and it's just a route → branch kept; it is the inverse of the app mark (one splits into two), which is deliberate.

## Row state (status glyphs)

Call site: the row's secondary line and recovery card, coloured by `RouteStatusTone`, 13–16 pt beside callout text. Built on `source` + `path` so a state reads as *what is happening to the path*. Must also survive colour-off.

| Glyph | Outcome | Invariant | Before → transition → after | Nearest neighbour rejected |
|---|---|---|---|---|
| `status-live` | "Sound is going there now." | source + 3 waves | ready path retracts as waves light 1 → 3 (40 ms stagger, wave count follows level) | macOS Sound menu / volume HUD: no speaker cone, waves sit on a dot |
| `status-ready` | "Set up; nothing playing yet." Same picture as `flow` at rest, on purpose. | source + solid path + receiver | path draws on from the source (trim, settle) | a "minus"/slider: the dot and bar make it a connection |
| `status-paused` | "You turned this off." | path broken by two bars | bars drop into the gap (snap) | media pause button: the bars sit *on* a path between source and receiver |
| `status-attention` | "Waiting for the device to come back; nothing to do." | dotted path + receiver | solid path breaks into dots (possible, not active) | loading spinner: static dots on a line, not a ring |
| `status-error` | "Needs you." | path broken by × | the × snaps into the gap, path ends recoil 1 pt | close button: the × is *on* a path, never alone |

Forbidden: triangles-with-! and octagons (generic alerts that say nothing about sound). Tests: colour-off ✓ (waves / solid / bars / dots / ×); motion-off ✓ (states are geometry); 16 pt ✓; counterfactual: every part is the state.

## Menu bar (template image, monochrome, 16–18 pt)

Call site: the status item. One glyph summarises all apps. Must not be mistaken for the system Sound menu extra (speaker cone + waves) sitting a few items away — none of these has a cone.

| Glyph | Outcome | Invariant |
|---|---|---|
| `menubar-none` | Nothing sent elsewhere; SoundSplit at rest. | The app mark, simplified (wave splits into two paths). Brand at rest. |
| `menubar-idle` | Everything paused (title "All paused"). | Same as `status-paused`. |
| `menubar-ready` | Sending, but silent. | Same as `status-ready`. |
| `menubar-live` | Sound is being sent. `wave-1…3` light progressively with the loudest sent app's level (alpha in the template image). | Same as `status-live`. |
| `menubar-attention` | A device is missing; it will heal. | Same as `status-attention`. |

Geometry is shared with the status glyphs on purpose: the menu bar and the row tell the same story with the same picture. Errors appear in the menu bar as `attention` (the row shows `error`).

## Onboarding and brand

### `lock` / `lock-open`
- **Outcome:** scene 3, "One permission." The path to the device is blocked by macOS until the user allows it.
- **Verb/object:** allow → system audio permission.
- **Before → transition → after:** path broken by a closed lock → shackle lifts (snap) → lock dissolves 120 ms and the path joins (scene 4).
- **Invariant:** the lock sits **on** the path (`path-in`, `body`, `path-out`), §6.
- **Nearest neighbour rejected:** the macOS padlock in Settings — ours always has a path through it.
- **Tests:** label-off ✓ "something stands in the way"; 16 pt ✓; counterfactual: without the path it's a generic security lock → path kept.

### `flow` (per-row flow indicator; replaces the old route arrow)
- **Outcome:** in every app row, `[Spotify] ⟶ [AirPods]` — tells at a glance which way sound goes and whether it is going right now.
- **Verb/object:** sound flows → device.
- **Before → transition → after:** grey path at rest → fills with the source → destination gradient while sound plays (path weight follows level, 2 → 4 pt) → drains back to grey on silence (`ease.drift`).
- **Invariant:** source dot, horizontal path, receiver bar.
- **Nearest neighbour rejected:** SF `arrow.right` — no arrowhead; slider track — it has a source dot and a receiver bar, not a thumb.
- **Forbidden:** animated dash when silent (dishonest), arrowheads.
- **Tests:** label-off ✓; 13 pt ✓ (three parts only); colour-off: live vs silent is told by weight + the waves of `status-live`, not colour alone.

### `app-mark`
- **Outcome:** SoundSplit's identity: Dock (if ever shown), onboarding, About, `menubar-none`.
- **Verb/object:** one sound → two places.
- **Before → transition → after:** a wave enters from the leading edge → reaches the fork → divides into two paths that carry on past the trailing edge.
- **Invariant:** one wave becomes two paths, both leaving horizontally (the §3 path curve).
- **Nearest neighbour rejected:** Git branch glyph (`arrow.triangle.branch`) — no arrowheads or nodes, the trunk is a waveform; tuning fork — the branches leave horizontally and run on instead of closing into tines.
- **Phase B change:** receiver bars on the branch ends were tried and dropped: at 16 pt they turned the mark into a bracket. Destinations are implied off-canvas.
- **Tests:** 16 pt: the wave must keep at least one full crest; counterfactual: replace the wave with a line and it's a generic fork → wave kept.
