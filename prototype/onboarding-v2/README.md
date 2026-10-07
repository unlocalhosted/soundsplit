# SoundSplit first run v2: "Hold a sound in your hand"

An interactive prototype of the proposed onboarding. You feel the product working in the first
few seconds, before macOS asks for anything: SoundSplit plays its own little melody, you pick it up,
carry it to your AirPods, and hear it move.

**Open it:** serve this folder and use Chrome, Safari or Arc, with headphones on.

- In Claude Code, run the `onboarding-v2-prototype` launch config (port 5180), or
- `python3 -m http.server 5180 --directory prototype/onboarding-v2`, then open <http://localhost:5180>.

It needs a network connection (React, Motion and DialKit load from esm.sh). Opening it as a
`file://` page works, but the Glass WAVs can't load that way, so the whoosh and landing chimes fall back
to a synthesized ping.

- **Left:** scenario controls (your devices, what's playing, how macOS answers, theme, Reduce
  Motion, mute), scene shortcuts, a "Simulate drag" button, the state readout, and the
  **seconds-to-aha** stopwatch (from window shown to the sound landing on another device).
- **Top right:** DialKit panels: Orb (size, breath, carry spring, squash, stretch, lift), Snap
  (radius, pull, lean, glow, haptic tick) and Sound (volume, tempo, lift low-pass, lift dip, crossfade).
- **Bottom:** the DialKit timeline for **Drop**. Drop the orb once, then scrub.
- **Reloading counts as a relaunch.** Progress is kept in `localStorage`, and the permission steps
  resume using the same rules as `OnboardingCoordinator.init`.
- **Review URLs:** `?solo` (desktop only), `?mute`, `?theme=light|dark`, `?rm=1`, `?devices=1..4`,
  `?apps=none`, `?fresh`.

## Scenes (one continuous stage)

| # | Step (proposed Swift case) | What happens | Timing (TIMING constants) |
|---|---|---|---|
| 0 | `wake` (browser only) | A frosted, unlit bead rests above the MacBook. "Click to listen". The click strikes it: one ring, the frost clears, a D6 glass bell rings. The Mac app doesn't need this step, because there's no autoplay rule, so there the melody starts with the window. | Mac 200, bead 500, hint 900 ms |
| 1 | `meet` | "This is a sound." The melody loops for real; the orb breathes with its own envelope (AnalyserNode RMS → scale and inner light). | title 500, "Pick it up." 1500 ms |
| 2 | `meet`→`carry` | Your devices float in around it. The Mac slides aside to make room, and the orb rides along. Grabbing early brings them in at once. | devices 2600 ms, stagger 120 ms; one invitation hop at 9 s |
| 3 | `carry` | Pick it up. The spring follow has mass and lag (k 320, c 24, m 1.25), the orb squashes on grab and stretches with velocity, and the caustic lets go of the device. Devices within 104 pt lean toward the orb and their frost thins. Inside 62% of that radius it snaps, with a tiny glass tick as the stand-in for the `.alignment` haptic. | — |
| 3 | `landed` | **Drop** timeline: the orb flies and hops to the device (300 ms), lands with a squash, and the device does its receive motion (cups squeeze, screen flexes, arcs light, base flexes). A glint sweeps from the side the sound came from and the backlight blooms. "Hear that? Now it plays on AirPods Pro." You can keep carrying it. | land 300, title 420, Continue 1100 ms |
| 4 | `everyApp` | "Not one or the other. Both." The orb splits into three coloured beads, and each becomes a **real app icon** as it lands on its own device (Music, Zoom, Chrome, exported from this Mac). Each carries one voice of the melody (tune, bass, sparkle) to that device, so the split is audible. Copy: "macOS plays everything in one place. SoundSplit lets each app choose its own, and remembers it next time." | split 120, travel 700, line 900, permission 2600 ms |
| 4b | `askPermission` / `awaitingPermission` / `permissionDenied` | "One permission." with a frosted glass lock. Continue raises a simulated macOS alert. While it's up, the stage dims to 55%, the melody ducks to 45% and no cues play. If macOS says no: "macOS said no — easy to fix.", a picture of the switch and Open System Settings. The switch flips itself on grant, or offers Relaunch when the grant needs one. Slow answer: a 10 s timeout. | lock 60, copy 120 ms; hint at 5 s |
| 5 | `livesHere` | Unlock (latch.on). The orb flies along an arc into the menu bar and becomes the forking-wave mark (one pulse along the wave). The melody fades over the flight, and the window folds into the popover with the real rows. | fly 450, land 1150, fold 1500, Done 2100 ms |

Other paths:
- **One device:** a dashed slot reads "Connect AirPods or speakers. They'll appear here." "Connect
  AirPods" in the panel makes the AirPods rise into place with the `arrive` cue, played from that
  device. Dropping the orb back on the Mac gives a happy bounce; Continue is always available.
- **Keyboard and VoiceOver:** the orb is a focusable button ("Sound, playing on MacBook Pro Speakers. Move
  to AirPods Pro? Use the arrow keys, then Return."). Arrow keys carry it between devices, Return
  drops it, Esc cancels. A polite live region announces "Over AirPods Pro. Press Return to move the sound here."
- **Reduce Motion:** the story keeps its beats, but there's no travel, squash or glint. The drop is a 200 ms crossfade
  and the sound still moves, with the whoosh still playing.
- **Skip** (every scene) and **close** silence everything within 40 ms and suspend the AudioContext. A hidden
  page suspends it too.

## How the sound works (Web Audio)

```
voice (FM glass + kalimba tine) → role bus (melody | bass | sparkle) → analyser (the orb's breath)
  → carry low-pass → lift gain → matrix[role][device] → device chain (pan · EQ · room) → master
```

- **The melody** is synthesized live: 16 eighth notes at 100 bpm (4.8 s), D major pentatonic. Voices
  use the Glass palette recipe (inharmonic 1:3.5 FM whose brightness fades in about 10 ms, plus a 5.4× tine
  partial) with long, warm tails. A lookahead scheduler keeps the loop seamless. It's quiet: master 0.35, with
  voices peaking around 0.2.
- **Carry:** the low-pass glides from 18 kHz to 2.2 kHz and the level dips to 0.82 over 120 ms. The pan follows the
  orb's x across the whole stage, which is the stereo field.
- **Drop:** the matrix crossfades every voice to the new device's chain in 80 ms. The whoosh (Glass WAV,
  steered from the release point to the device, with channels swapped for right-to-left moves) lands its ping on
  the 300 ms landing frame, together with the device's own landing chime (Glass WAVs, played *through that
  device's chain*).
- **Device colouring**, so the move is audible in headphones:
  - MacBook Pro Speakers: small and mid-focused (HP 300 Hz, +3 dB at 1.6 kHz, LP 6.5 kHz, narrow).
  - AirPods Pro: close, dry and centred (+3.5 dB low shelf, slightly louder).
  - LG HDR 4K: thin monitor speakers in a short room.
  - HomePod (example): round low end with a shimmering 1.3 s tail.
- **Honest motion:** the orb's breath, the inner light and each device's backlight come from per-role
  AnalyserNode RMS with MeterTiming smoothing (60 ms attack, 300 ms release), measured before the master, so it
  still breathes when muted.
- Audio starts only on the first click, inside the gesture, as browsers require. To verify without hearing it,
  check `__proto.Audio.debug()` (context state, low-pass, pans, matrix, loaded buffers) and
  `__proto.Engine.level`.

## Performance

A single rAF loop (`Engine`) owns the orb, the caustic, device lean and glow, and the app orbs' breath. It
writes transforms and CSS variables only when they change, with no React render per frame. The physics runs in
1/120 s substeps, so it keeps real time when frames are throttled. The loop sleeps when nothing moves or
sounds and when the page is hidden. Measured in headless Chrome 154 (2× DPR, Performance.getMetrics, main thread):

| Phase | Main-thread busy | Engine cost |
|---|---|---|
| Breathing (melody playing, untouched) | 5–7.5% | 0.10–0.15 ms/frame at 60 fps |
| Carrying with a real pointer | 5–6% | 0.11–0.15 ms/frame |
| Drop and settle (DialKit timeline re-rendering) | 5–11% | 0.13 ms/frame |
| After Skip | 0.5% | 0 (asleep; AudioContext suspended) |

## Design critique (interface-craft method), what changed

**Round 1**
- *Material mismatch:* the orb read as glossy plastic, with a hard white dot and a saturated gradient, next to frosted
  devices. It's now a frosted shell with the light inside and the icons' top-left highlight arc.
- *The caustic read as a smear:* a blurred line floated under a lifted orb. It's now light pooled on
  the device that lets go when lifted.
- *Bottom-heavy, sparse stage:* devices went from 84 to 96 pt, and the Mac starts centre stage with the
  others floating in around it.
- *Snap zone too tight:* the lifted orb is drawn above its physics point, so the core zone grew from 50% to 62%.
- *Engine:* it now writes only on change, sleeps after Skip, and the physics uses real-time substeps.

**Round 2**
- Under Reduce Motion, the beats used to be skipped, so "every app" went straight to permission and the voices
  never split. Now the beats are kept and only travel becomes crossfades.
- During the unlock, "macOS is asking." and the 55% dim lingered. Both are now gone the moment access is granted.
- The denied switch was off-centre (Motion's transform overrode the centring). Fixed.
- The wait's 10 s timeout could overtake a grant during the unlock. Fixed: a grant clears pending timers.
- The arrow keys used a stale layout before the devices arrived. Picking the orb up now brings them in first.
- *Real, not mocked* (owner): real app icons exported from this Mac (`export-app-icons.swift`) and real
  device names. The invented "Desk Speakers" was replaced by an LG HDR 4K display, and the HomePod is labelled as an example.
  Scene 4 copy now carries the owner's narrative.

The agent did not judge the visuals or the sound for taste: the review checks covered structure, behaviour and
measurements. The look, the melody and the feel are the owner's call.

## Open questions

1. **The wake click.** It exists only because of browser autoplay rules. In the Mac app, should the melody start
   with the window (as briefed), or should the first click stay as a ritual?
2. **Melody level and length.** 0.35 master and a 4.8 s loop were chosen blind (no listening). Needs an audition.
3. **Scene 4 split.** Splitting the melody's voices across devices is the most "felt" version of "each app
   chooses". Is it too clever? The alternative keeps the melody whole and only shows the app icons.
4. **Title.** "Not one or the other. Both." works with two or more devices. With one device it reads "Every app
   can choose." Is that the right fallback?
5. **Haptic stand-in.** The browser can't do Force Touch, so the snap plays a quiet tick. The Mac app would use
   `.alignment` haptics with no sound. Keep the tick there too?
6. **Mark.** The flyer becomes the forking-wave app mark, as a template glyph. The shipping status item might use
   the `menubar-*` status glyphs instead; which one should the orb become?

## Files

- `index.html`: the prototype (storyboards, TIMING tables, Drop timeline, audio graph, engine).
- `icons/*.svg`: the shipped layered Glass icons (`Resources/Icons/Glass`), styled at runtime with
  `GlassMaterial` tokens and inlined by `inline-icons.py` (run it after changing an SVG).
- `icons/apps/*.png`: real app icons, exported by `xcrun swift prototype/onboarding-v2/export-app-icons.swift`.
- `sounds/`: Glass palette WAVs (whoosh, arrive, latch.on) and the per-device landing chimes.
- `review/`: screenshots of every scene (dark, light, Reduce Motion, one device + denied, four devices,
  connect AirPods, the "lives here" frame strip).
