# SoundSplit first run: "The Jump" prototype

Interactive prototype of the first-run onboarding. It runs the real Swift state machine
(`Sources/App/Onboarding/OnboardingCoordinator.swift`), re-implemented one-to-one in JS, against a
simulated Mac: menu bar, a macOS permission alert, System Settings, relaunch.

**Open it:** double-click `index.html` (Chrome, Safari or Arc; it needs a network connection for
React, Motion and DialKit from esm.sh). If your browser blocks module scripts from `file://`,
serve the folder: `python3 -m http.server 4173 -d prototype/onboarding` and open
<http://localhost:4173>.

- Left: scenario controls, scene shortcuts, a step readout (the Swift `OnboardingStep` and the
  persisted step), and the **seconds-to-aha** stopwatch.
- Top right: DialKit panels (springs, glass, signal, sound).
- Bottom: DialKit timeline for **The Jump**. Use "Scene: Jump" on the left, then scrub.
- Reloading the page counts as a relaunch: progress is kept in `localStorage`, and resumes using the
  same rules as `OnboardingCoordinator.init`.

Sounds are the Glass palette WAVs (`sounds/`, copied from the sound-audition build). Icons are the
**frosted glass** direction (`icons/`, copied from the icon agent's `glass-frost` set) and are
inlined into `index.html` by `inline-icons.py`. Run `python3 inline-icons.py` after changing any SVG.

---

## 1. Concept packet

**User outcome.** In under 10 seconds, hear Spotify move from the laptop speakers into AirPods
while everything else stays where it was, and know that SoundSplit lives in the menu bar.

**The real situation.**
1. *Most common.* Spotify is already playing on the MacBook speakers. AirPods are connected (or in a
   drawer, so not connected yet). The person opens SoundSplit because they want one app somewhere
   else, now.
2. *Nothing playing.* They installed it ahead of time. There is nothing to move yet.
3. *Only built-in speakers.* The AirPods are in the drawer. The only place sound can go is where it
   already plays.

**Verb / object.** *Send* Spotify to AirPods. Spotify is the subject, the device is its property
("Spotify plays on AirPods"). There is no "route" and nothing to build.

**Before → transition → after, per scene.**

| Scene (Swift step) | Before | Transition | After |
|---|---|---|---|
| Arrive (`preflight`, `somethingPlaying`) | Nothing on screen | Glass window clears into view; Spotify rises; one pulse shows where its sound goes right now | "Spotify is playing on the MacBook speakers," shown as a picture, not a sentence |
| Pick (`chooseDestination`) | Possible places drawn as dotted paths | Hovering draws a preview; clicking makes that path solid clear glass | One staged choice; Spotify still plays on the Mac (honest: nothing moved yet) |
| Frame (`askPermission`) | Staged path | A frosted lock drops onto it | "One permission." plus one sentence, then Continue |
| Wait (`awaitingPermission`) | macOS alert is up | Everything dims except the lock; one soft highlight drifts across its frost | Calm: "macOS is asking." |
| Recover (`permissionDenied`) | macOS said no | The frost thickens, the tint drains to cool grey, the path dims. No shake, no sound | A picture of the one switch to flip, plus "Open System Settings". The card turns itself back on when access is granted |
| **The Jump** (`jump`) | A lock on a clear path | Shackle releases, frost thins, the lock melts into the path; the signal leaves Spotify, travels at the speed of sound, and lands on AirPods with a glint and a squash, timed to the glass ping | "Hear that?" Spotify plays on AirPods; the Mac keeps everything else |
| Lives here (`livesHere`) | The diagram in a window | The window folds into the menu-bar popover; the diagram becomes one row: `Spotify ⟶ AirPods Pro` | The person knows where it lives and what the main UI looks like |

**The invariant (true in every frame).** Source on the left, destinations on the right, a path
between them. A dotted path is a possibility, a clear path is a choice, a tinted path means sound is
flowing, a frosted lock means blocked. No scene replaces the picture; each scene changes one thing
in it. This is why the onboarding is one continuous stage and not a set of pages.

**Causal actors.** Source: Spotify's icon (it recoils when the signal leaves). Signal: a glass bead
plus the tint that fills the path behind it. Receiver: the AirPods card (glint from the side the
sound came from, a jelly squash, then the backlight blooms through the frost). The localized payoff
sits on the receiver, never on the whole screen.

**Nearest neighbours we reject.**
- *Generic carousel onboarding* (three swipeable cards, dots, "Next", a feature list). It explains
  rather than shows, separates the promise from the product, and every page is a paragraph.
- *macOS Setup Assistant* (full-window pages, Continue at the bottom right, one form per page).
  It's familiar but bureaucratic, and makes the TCC alert feel like a step in a form.
- *Competitor first runs* (FineTune, Fader, SoundSource): "grant permission when prompted", then an
  empty list. None of them get the user to the aha (docs/RESEARCH_CONVENTIONS.md). Here is where
  we win.
- Also: the macOS volume HUD, the Bluetooth menu and the AirPlay picker. Device cards must not read
  as a system output switcher; they hang off one app.

**Forbidden motifs.** Confetti, sparkles, particle bursts, glows and halos, fake meters (before
permission, the ring around Spotify breathes slowly and is labelled "playing"; it is visibly not a
meter), musical notes, cables or jacks, shaking on error, bouncing on anything that isn't an
arrival, text walls, a progress-dots carousel, generic stroke draw-on.

**Tests.**
- *Label-off:* with all text hidden, can you tell what is playing, where, and that it moved? (Yes:
  tinted path, lock, landing.)
- *Motion-off (Reduce Motion):* every state is still distinct (dotted / clear / tinted / frosted
  lock), and the Jump becomes dotted → solid with a tint crossfade.
- *Counterfactual:* removing the travel would lose cause and effect; removing the glint would lose
  "it landed here"; removing the mesh bloom would lose nothing important, which is why it is subtle.

---

## 2. Scenes, timings, sound cues

All springs are the `Motion` tokens converted exactly from SwiftUI (response, dampingFraction)
to (stiffness, damping) with mass 1: `k = (2π/response)²`, `c = 2·ζ·(2π/response)`.

| Token | SwiftUI | stiffness / damping |
|---|---|---|
| snap | 0.18 / 0.90 | 1218.5 / 62.83 |
| settle | 0.32 / 0.82 | 385.5 / 32.20 |
| bounce | 0.45 / 0.65 | 194.9 / 18.15 |
| fade | easeOut 120 ms | — |
| drift | easeInOut 600 ms | — |

Each scene has its own `ANIMATION STORYBOARD` block and `TIMING` constants in `index.html`.
Sound cue points are marked **[cue]**.

**Arrive + Pick** (window shown → ready)
```
   0ms  window clears in: opacity 0→1, scale .97→1, backdrop blur 0→30 (settle)
 120ms  Spotify rises 24pt → 0 (bounce), opacity over 180ms
 200ms  title "Where should Spotify play?"
 300ms  breathing ring + "playing" (pre-permission; honest, not a meter)
 360ms  device cards rise 12pt, stagger 40ms (settle)
 480ms  pulse leaves Spotify → MacBook speakers at 600pt/s; Mac base recoils (bounce)
        no sound in this scene; input is live from 0ms
click   card press .97 (snap)  [cue latch.on]
```

**Frame → Wait → Recover**
```
   0ms  staged path dotted → clear; frosted lock drops onto its midpoint from −8pt (snap)
 120ms  "One permission." + one sentence + Continue
Continue → NSApp.activate(); everything except path+lock dims to 55%;
        "macOS is asking." sits at the bottom edge, because the system alert lands over the top
 350ms  [macOS alert, out of our control; 2.5 s in "slow"]
 loop   one soft highlight drifts across the lock's frost, 2.8 s (the pending loop)
5000ms  hint: "Don't see it? It may be behind this window."
10 s    timeout → Recover (the alert may still be up; a late Allow still jumps)
deny    frost thickens + tint drains to cool grey + path dims to 40% (drift). No shake, no sound.
probe   every 2 s; on grant the switch picture flips on by itself, the lock warms,
        and the route starts (Jump) or "Relaunch SoundSplit" becomes primary
```

**The Jump** (DialKit timeline "The Jump"; 0 = macOS granted access)
```
   0ms  key turns: lock dips 1pt (60ms ease-out), then settles back
  60ms  shackle lifts 5u (snap)                                [cue latch.on]
 170ms  shackle swings open −22° (settle)
 300ms  frost thins and the backlight (source→destination tint) blooms (280ms ease-out)
 660ms  lock melts into the path: fade, scale .9, gap closes (120ms)
 780ms  signal leaves: Spotify recoils 3pt (bounce)
 780ms  bead travels the path; tint fills behind it (182pt at 600pt/s = 300ms)
 780ms  Spotify→Mac tint drains, receiver → source (drift); the Mac keeps "everything else"
 780ms  whoosh starts: "zhwip" travels L→R with the bead      [cue whoosh]
1080ms  ARRIVAL: glint sweeps L→R, card jelly-squashes (bounce)  [ping inside whoosh @300ms]
1080ms  AirPods backlight + window mesh bloom (drift)
1140ms  "Hear that?" / "Spotify now plays on AirPods Pro."
1220ms  volume slider     1280ms  Done / Another app
```
The whoosh WAV is pre-panned left → right and its ping sits at 300 ms (measured from the
file), so it is scheduled at `arrive − 0.30 s`. On this stage the path is 182 pt, so travel is
exactly 300 ms and the whoosh starts the instant the signal leaves: sound and picture are one
event. Arrival, whoosh and copy times are derived from the path length, so a longer path keeps
the ping on the landing. The aha is the ping.

**Lives here**
```
   0ms  Done: window folds into the menu-bar popover hung under the status item (settle);
        app and device icons fly into the row via shared layout; the path becomes the row's arrow
 420ms  menu-bar mark: one pulse runs along the wave and splits into both branches (first launch only)
 520ms  popover footer "SoundSplit lives here. ⌥⌘S opens it." + Got it
"Got it" → popover closes into the icon → complete
```

**Reduce Motion:** 200 ms crossfades; no travel, glint, squash, rise or bloom; the Jump is
dotted → solid + tint crossfade; the pending loop becomes a static highlight. Sounds still play.

---

## 3. Mapping to the Swift state machine

Every scene is an `OnboardingStep`; the JS coordinator uses the same method names
(`confirmApp`, `confirmDestination`, `requestPermission`, `back`, `openPrivacySettings`,
`relaunch`, `finishJump`, `routeAnother`, `finish`, `skip`, `windowClosed`), the same effects
(1 s catalog poll, 10 s permission timeout, 2 s permission probe), the same persistence rule
(save before effects; `livesHere` is saved as `complete`), and the same resume rule (resume
`awaitingPermission` / `permissionDenied` / `jump`; start over from `preflight` otherwise,
keeping the staged app and device).

See "Proposed changes" in the critique log below for what the prototype argues should change.

### Seconds to aha (measured in the prototype)

The stopwatch starts when the window appears and stops on the whoosh's ping. Scripted runs with
human-paced pauses (2.0 s to read and pick, 2.5 s to read the framing, 2.0 s on the macOS alert):

| Scenario | Clicks (ours) | Aha |
|---|---|---|
| Music playing, first run, Allow | 2 + macOS Allow | **8.8 s** |
| Same, with Proposal A off (Swift as it is today) | 3 + macOS Allow | 10.3 s |
| Permission already granted (returning user, replay) | 1 | **3.2 s** |
| Nothing playing; music starts about 3.7 s in | 1 | 7.2 s (most of it is the user starting music) |
| Deny, then fix in Settings, relaunch | — | not timed: recovery, not first impression |

---

## 4. Proposed changes to the Swift state machine

**A. Skip the `somethingPlaying` click when something is playing.** If `playingApps` is non-empty,
call `confirmApp(loudest)` from the step's effect; the source chip's ▾ swaps the app. The step stays
for "nothing playing" and for choosing between several apps. It saves one decision and about 1.5 s,
and it is the difference between 10.3 s and 8.8 s. Toggle: *Proposals → A*.

**B. Fix a "Relaunch" flicker in `permissionDenied`.** Today: the probe reports `.granted`, so
`pollPermission` calls `startRoute`; if macOS still wants a relaunch the start returns
`.permissionDenied`, `handle(_:)` sets `permission = .denied`, the Relaunch button disables, and
2 s later the probe flips it back and retries. The button flickers every 2 s and the route start
retries forever. Fix: in `handle(.permissionDenied)`, when `step == .permissionDenied` and the
probe says granted, keep `permission == .granted`, set a `needsRelaunch` flag, and stop retrying.
Toggle: *Proposals → B* (off shows the current behaviour).

**C. Swap the waiting copy's position (view-only).** The TCC alert usually lands over the top
of the screen, which is exactly where our title is. The waiting line goes at the window's bottom
edge.

**D. (Open) Merge `askPermission` into the pick.** Hovering or focusing a device already previews
the path. That preview could carry the frosted lock and the one framing sentence, and the click
itself could raise the alert. That would be 1 click and about 6.3 s. It is not built: the framing
sentence would then be visible before every pick, and it is the strongest "Recording" reassurance
we have. Owner's call.

No new steps are needed. Every scene maps to an existing `OnboardingStep`; the Jump's unlock is the
first 780 ms of `.jump`, which is why `jump` needs to know whether a lock was shown. (The prototype
tracks it; Swift can derive it from the previous step.)

---

## 5. Design critique log (design-critique.md format, on my own screenshots)

### Round 1: first full build (dark, music playing, AirPods + speakers)

**Context.** First run of a menu-bar utility. The user is curious and a little wary: the one
system alert says *record*.

**First impressions.** The stage reads as one picture, and the Jump lands with real cause and
effect. But copy leaked in three places, two overlays collided with the diagram, and the lock, the
emotional pivot, was the smallest thing on screen.

**Visual design**
- **Lock too small**: at 48 pt the body was about 20 pt, smaller than the device glyphs, at the one
  moment the whole story turns on. Now 84 pt (body about 37 pt), sitting exactly on the path.
- **Paths vanish in light mode**: white glass on white frost. The invariant ("a path between")
  failed in light appearance. The hairline is darker now and the glass fill greyer.
- **Glint read as a smear**: a 36 px opaque band with soft-light blending looked like a reflection
  bug, not an arrival. Now 20 px with normal blending.
- **Card name wrapping**: "MacBook Pro Speakers" ran to 3 lines at 150 pt. Cards are 176 pt now
  (2 lines, still the longest label).

**Interface design**
- **Is any screen a paragraph?** Yes, *One permission.*: two sentences, 25 words. We were missing
  a chance to let the lock carry the message. It's now one 15-word sentence. Every other screen is
  a title plus at most one short line.
- **Waiting was invisible**: the simulated macOS alert covered "macOS is asking." and the lock,
  so the calm state couldn't be seen. Fixed by Proposal C.
- **Denied overlay collided** with the Mac card, and "Relaunch SoundSplit to finish." collided
  with the switch picture. The picture of the switch is the instruction; the subtitle was
  redundant and is gone.
- **Lives-here callout** pointed at the popover, not at the icon. It's folded into the popover
  footer, so the lesson ("it lives here") sits where it's true.
- **Dead control**: "Pick an app instead" did nothing. It now opens an app menu.

**Consistency and conventions**
- **Tautology**: the Mac's own speakers were captioned "Same as Mac". Removed.
- **Resume replayed entrances**: after a relaunch, the source and cards rose in again as if new.
  They now stay in place, and only the unlock plays.

**User context.** Fear spikes at the alert. Calm comes from nothing moving except the frost
highlight, and from saying where to look.

**Top opportunities (all done):** one-sentence framing; waiting copy out from under the alert; lock
size; light-mode paths; callout into the popover.

### Round 2: after fixes (light and dark, all scenes)

**First impressions.** One focal point per scene now. The light appearance holds together.
The hero is legible frame by frame (scrubbed at 0, .22, .5, .72, .93, 1.16 and 2.4 s).

- **Framing line broke at the em dash**, which started line 2. It now uses a non-breaking space,
  so the dash stays on line 1.
- **Fan of recent apps** read as one blob (icons overlapped by 70%). It's spread wider.
- **A Swift bug surfaced by the prototype**: Relaunch flicker after granting in Settings
  (Proposal B).
- **Glint is subtle in light mode.** White specular on white frost is inherently low contrast;
  it carries mostly through the squash and the indigo backlight. Left for the owner to judge.
- **Seconds to aha: 8.8 s** (target < 10 s) with Proposal A; 10.3 s without it.

Remaining known gaps: the honest 1.5 s "no audio yet" branch ("Press play to hear it") isn't
built; the icon set has no speaker or display glyphs yet, so only built-in and headphones are
shown; app icons are lettered placeholders, not brand art.

---

## 6. Open questions for the owner

1. **Proposal A** (auto-confirm the loudest app): accept? It is what gets us under 10 s.
2. **Proposal D** (raise the alert straight from the pick): faster, but the framing becomes always
   visible. Worth a test?
3. **`arrive` when AirPods connect during onboarding**: MOTION.md says play it (the user is
   watching the picker), SoundCueToken says never during onboarding. The prototype stays silent.
4. **Light-mode glint**: accept subtle, or give the glint a faint destination tint?
5. **Should the Mac path keep "Everything else" flowing** (a faint live line from an implied
   "other apps" source) to make "everything else stays" visible? It's not drawn now, to keep one
   focal point.
6. **Reduce Motion whoosh**: the sound still plays (per UX_REVIEW). Should it be the unpanned
   ping only?
