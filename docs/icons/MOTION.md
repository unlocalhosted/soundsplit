# Icon motion: every animation is an event

Replaces the generic "draw-on" demo, which is **banned**: strokes tracing themselves describe how the icon was drawn, not what happened. Rule (VISUAL_LANGUAGE §7, interface-craft "meaning first"): an icon moves only when a real domain event happens, and the motion *acts out that event* on the part of the glyph that represents it. No event → no motion. If removing the motion loses no information, remove it.

Each entry: **event** (what triggers it in the product) · **meaning** (what the user should understand) · **motion** (which part, what transform, physics) · **sound** · **reduce motion**. Units are on the 24-pt grid; springs are the `Motion` tokens.

## The only three loops allowed
A loop means "something is ongoing and you may be waiting on it". Each stops the instant its condition ends.
1. **Live waves** — while audio actually plays.
2. **Attention dots** — while waiting for a device to come back.
3. **Pending keyhole** — while macOS is waiting for the user's answer.

---

## Lock (permission scene)

**Pending** — event: TCC prompt is up, waiting for the user. Meaning: *"macOS is asking you."* Motion: only the keyhole dot breathes, opacity 0.45 ↔ 1, 1.4 s sine, nothing else moves. Sound: none. Reduce motion: keyhole at 0.7, static.

**Granted → unlock** — event: probe reports granted. Meaning: *"the way is open; sound can pass."* Motion, in causal order:
1. 0 ms — *key turns*: body dips 0.5u, 60 ms ease-out (anticipation).
2. 60 ms — *shackle releases*: shackle lifts 2.5u straight up out of the body (`snap`, one small overshoot), then its free (right) leg swings open −22° about the left leg (`settle`). Body returns to rest.
3. 380 ms — *path reconnects*: `path-in` and `path-out` grow toward each other through the lock's position while the lock fades and scales to 0.9 (`fade`), meeting in the middle. Now it is one unbroken path → hands off to the Jump.
Sound: `latch.on` exactly at step 2 (the click of the shackle). Reduce motion: crossfade lock → lock-open → joined path, 200 ms each.

**Denied** — event: user declined / timeout. Meaning: *"still blocked, nothing broke."* Motion: none on the lock (no shake — forbidden). The two path halves dim to 40% over `drift`. Sound: none (never punish). Reduce motion: same.

## Live waves (`status-live`, `menubar-live`)
Event: real level from the engine (`MeterTiming` 60 ms attack / 300 ms release). Meaning: *"sound is coming out of this app right now, this loud."* Motion: waves are sound leaving the source dot. A wave lights when the level crosses its threshold (5 / 35 / 65 %). On each level peak, lit waves expand outward from the dot's centre (scale 1 → 1.05, origin = source centre), then settle back — so the rhythm *is* the audio's rhythm. No stagger, no fixed tempo, nothing when silent: on silence, waves go dark **from the outside in** over the release (sound fading toward its source). Reduce motion: waves switch on/off by threshold at 4 Hz, no expansion.

## Ready → live (`flow`, `status-ready`)
Event: a quiet app starts playing. Meaning: *"sound has started travelling to this device."* Motion: one bright pulse travels the path source → receiver at the speed-of-sound token (600 pt/s, clamped 240–520 ms); the path behind it fills with colour; on arrival the receiver bar recoils 1u away from the path and returns (`bounce`, one overshoot). Then it's `live`. Reverse (sound stops, after hysteresis): colour drains receiver → source over `drift`, no pulse. Sound: none (the user's own audio is the cue). Reduce motion: path colour crossfade.

## Paused (`status-paused`, `menubar-idle`)
Event: user turns an app's custom output off / Pause all. Meaning: *"a gate closed; sound stops here."* Motion: the two bars drop down into the path from 3u above (`snap`); the stretch of path after the bars dims to 40% simultaneously. **Resume**: bars lift up 3u and fade, then a pulse travels from the bars to the receiver (as in ready → live). Sound: `latch.off` on drop, `latch.on` on lift. Reduce motion: bars fade in/out, path dims.

## Error (`status-error`)
Event: a typed error that needs the user. Meaning: *"the connection snapped."* Motion: the path halves recoil apart 1u each (`bounce`, single overshoot) as the × scales in from 0.6 at the break point (`snap`). Once. Sound: `nudge`. Reduce motion: × fades in, halves don't move.

## Attention (`status-attention`)
Event: the chosen device is missing (unplugged/out of range) and SoundSplit is waiting for it. Meaning: *"calling out, waiting for it to come back."* Motion: the dotted path's dots brighten one at a time, source → receiver, 1.2 s cycle, like a signal being sent and not answered; the receiver bar sits at 40%. When the device returns: all dots fill in together into a solid path, receiver bar to 100% with the arrival recoil (`bounce`). Sound: `arrive` on return only. Reduce motion: static dotted path; on return a crossfade to solid.

## Devices
**No idle motion, ever.** Two events only:

**Device appears** (connected, comes into range) — Meaning: *"it's here now."* Motion: the icon rises 4u into place with opacity 0 → 1 (`settle`). Sound: `arrive` (only when the user is looking at the picker). Reduce motion: fade.

**Device receives sound** (chosen in "Plays on", or the Jump lands on it) — Meaning: *"the sound landed here."* The part that emits sound reacts once, the way that object would:
- headphones: cups squeeze inward 1u toward the head and return (`bounce`) — like settling on your ears.
- speaker (unknown): woofer ring pushes outward 6% and returns (`bounce`) — a cone moving air.
- wireless speaker: its two arcs light up outward in turn, once (40 ms apart) — sound leaving it.
- display: screen does nothing; its stand-base... no — the screen frame scales 1.03 and returns (`bounce`). (Displays aren't primarily speakers; keep it the most modest.)
- laptop (built-in): base scales 1.03 horizontally and returns (`bounce`) — the speakers live in the base.
- desk audio box: knob rotates +30° and back (`settle`) — volume coming up.
- combined: the two squares slide 1u toward each other and return — two outputs acting as one.
Sound: none here (the whoosh's landing ping covers it). Reduce motion: none — the row's state change carries the meaning.

## Same as Mac
Event: user picks "Same as Mac". Meaning: *"this app now follows wherever the Mac plays."* Motion: the app's branch slides along and merges into the Mac's trunk (morph of `branch` toward `trunk`, `settle`), then the receiver recoils once (`bounce`). Sound: `latch.on`. Reduce motion: crossfade.

## App mark / menu bar at rest
No motion. The brand doesn't fidget. Exception: first launch only — a single pulse flows along the wave into the fork and splits into both branches (the product's whole idea, once), 600 ms. Reduce motion: none.

---

## Review checklist (for the preview and for SwiftUI)
- Each demo button is labelled with the **event**, not the icon ("macOS grants access", "AirPods disconnect", "Spotify starts playing"), and plays only that event's motion.
- Motion-off test: with motion removed, the end state alone still shows what happened.
- Label-off test: a viewer guesses the event from the motion alone.
- No generic stagger, no draw-on, no motion on icons whose event didn't happen.
