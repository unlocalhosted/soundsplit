# SoundSplit visual language

Sits between the UX review (`UX_REVIEW.md`, what the product does) and the tokens (`Sources/App/Design/`, the numbers). Every component, icon, motion and sound must be traceable to a rule here. If it can't be, it doesn't ship.

## 1. The one idea

**Sound is a physical thing that travels, and SoundSplit lets you see where it goes.**

Every screen is a small, honest diagram of real audio: a **source** (an app) emits a **signal** that travels along a **path** to a **destination** (a device). The product's single verb is *send*. The single transformation is *a signal leaving one destination and arriving at another*. All visuals are evidence of that transformation, never decoration on top of it.

## 1a. Show, don't explain (owner directive, 2026-10-06)

The current window is a stack of instructions: 6 grey sentences, 2 pickers, a disabled button, and jargon ("route", "output", "Play through", "System default"). It reads like a settings form and asks the user to understand Core Audio. That's the failure mode this language exists to prevent.

**Audience test: someone who has never heard the word "output".** They must understand, from the picture alone, what the app does and what every control will do *before* pressing it.

Rules:
- **Follow the industry model; beat it on care, not novelty** (research, `docs/RESEARCH_CONVENTIONS.md`). Every successful consumer product — SoundSource, Windows Volume Mixer, FineTune, Spotify Connect, AirPlay — uses **one row per app, playing apps first, each with a volume and a "Plays on" device picker defaulting to "Same as Mac"**. Node/wire diagrams exist only in pro tools (Loopback, Audio Hijack, Helvum); even Rogue Amoeba keeps them out of its consumer app. So: there is no "route" concept in the UI and no "add" form. The user changes a property of an app ("Spotify plays on AirPods"), never builds something.
- **The diagram is evidence, not the interface.** The Source → Signal → Path → Destination vocabulary below is used for *feedback*: the onboarding Jump, the brief travel from a row to its device chip when the choice changes, and a tiny per-row flow indicator (app icon ⟶ device glyph, filled while sound plays). It is never a canvas you click on.
- **Surface: menu-bar popover first**, the industry convention for a utility like this. The full window is secondary (the same list, more room).
- **No instructional paragraphs.** Zero always-visible help text. If a control needs a sentence to be understood, redesign the control. Help exists only as a short, contextual hint at the moment it's needed (e.g. "Connect your AirPods and they'll appear here." inside the empty slot where they'd appear).
- **Every option is a picture plus at most three plain words.** App icon + "Spotify". Device icon + "AirPods Pro". "Same as Mac" instead of "System default". "Send to" instead of "Play through". Never: route, output, device, stream, capture, tap, system audio, refresh.
- **Preview before commit.** Hovering/focusing a destination shows what will happen (the path to it draws in dotted) so pressing is never a guess.
- **No refresh, no "missing" instructions.** New apps and headphones appear by themselves, with an arrival animation that makes their appearance noticeable.
- **One thing to look at.** At most one primary focal point per screen; at most 5 interactive elements visible before the user engages; everything else revealed on hover/selection.
- **Soothing to the eye.** Generous negative space (prefer `Spacing.l`/`xl` between groups), low-contrast surfaces, no divider lines between every row, no text heavier than semibold, large calm targets. Dark and light both feel like dusk, not a spreadsheet.

## 2. Facets of quality (ranked)

0. **Obvious** — understood by a non-technical person from the picture alone (§1a).
1. **Honest** — what's drawn is what's happening. Motion means sound is moving. Colour means sound is live. Nothing animates to look busy.
2. **Immediate** — reacts within one frame to real input; never waits on an animation to let you act.
3. **Physical** — things have mass, travel at a speed, arrive with a landing. Springs, not curves.
4. **Quiet** — a menu-bar utility lives beside the user's work. Calm at rest, expressive only at the moment of change.
5. **Warm** — whimsy comes from responsiveness and small arrivals, never jokes or confetti.

When two facets conflict, the higher one wins (e.g. *Honest* beats *Warm*: no fake meters).

## 3. The vocabulary (four nouns)

| Noun | What it is | How it's drawn |
|---|---|---|
| **Source** | An app making sound | Its real app icon (squircle), never a generic glyph. The only place full-colour imagery appears. |
| **Signal** | The audio itself | A stroked line whose **weight is the level** (2 pt silent → 4 pt loud, `MeterTiming` smoothing) and whose colour is the source→destination gradient. Waves = concentric arcs sharing one centre. |
| **Path** | Where an app plays (shown as feedback, never clicked) | A cubic curve leaving the source horizontally and entering the destination horizontally. Dotted = possible, solid = active, broken by a glyph = blocked (lock, error). |
| **Destination** | An output device | A rounded-rect "receiver" with its custom transport icon and device accent. Receives the signal; it lands, it doesn't just change colour. |

Flow direction is always **leading → trailing** (left → right in LTR; mirrored in RTL). Sources lead, destinations trail. Never vertical flow except in the menu-bar panel list, where each row is its own left→right sentence: `[icon] Spotify ⟶ [AirPods]`.

## 4. Colour is earned by sound

- At rest the interface is **achromatic**: system label colours, materials, Liquid Glass. No brand colour washes.
- Colour appears only from three sources, in this priority: **state** (`RouteStatusTone`), **entity identity** (`AppAccent`, `DeviceTransport.accent`), **system accent** (focus, selection, primary button).
- **A path is grey until sound flows through it.** When the route is `.live`, the path fills with the source→destination gradient. When it falls silent (after the 10 s hysteresis), it drains back to grey over `ease.drift`. This is the primary "it's working" signal and it's free of text.
- Gradients exist only along a path, from source accent to destination accent. No decorative gradients, no gradient text, no glow halos.
- State must survive **colour-off**: every state also differs by glyph and line style (solid/dotted/broken).

## 5. Shape grammar

- **Squircle** (continuous corners) for every rounded shape; radii from `Radius`, concentric when nested.
- **Circles** only for things that are points in time or position: the travelling signal dot, the wave centre, live indicators.
- **Lines** are strokes with round caps and joins. 1.5 at the 24-pt icon grid; 2 pt for UI paths at rest.
- **No hard 90° corners** anywhere visible except text-field carets and the window frame.
- One stroke family: icons, paths and waves share the same cap, join and weight logic so the diagram and the icons look drawn by the same hand.

## 6. Iconography

Custom set (`Resources/Icons/`, generated to `IconShape`). SF Symbols remain for generic chrome (gear, plus, xmark, chevrons) — custom icons only for the domain nouns above and their states.

- Icons are **built from the vocabulary**: waves are arcs on a shared centre; route icons use the path curve; locks sit *on* a path. A user who has seen the onboarding should recognise every icon as a piece of the same diagram.
- Every animatable part is a separate named element (`wave-1…3`, `path`, `shackle`) so motion can show the transformation (waves light up with level, a shackle lifts, a path draws on).
- **Concept packet required before geometry** for every icon: user outcome & call site; verb/object; before → transition → after; the invariant visible in every frame; nearest-neighbour it must not be confused with; forbidden motifs; and the tests in §11.

## 7. Motion personality: weighted, causal, brief

- **Motion is evidence.** Ambient motion runs only while real audio plays (flowing path dash, breathing waves driven by level) and stops within `MeterTiming.release` of silence. Nothing loops for decoration.
- **Speed of sound.** A signal travelling a path moves at a constant **600 pt/s** (clamped 240–520 ms), so travel time scales with distance and the jump always feels like the same physical event.
- **Cause precedes effect.** The destination reacts only when the signal *arrives* (bounce + glyph), never before. The source reacts when the signal *leaves*.
- **Springs for things that move, fades for things that appear** (`Motion.snap/settle/bounce` vs `fade/drift`). At most one overshoot, only on arrivals (`bounce`).
- **Interruptible.** Every animation retargets from its current value; nothing blocks input.
- **Reduce Motion** keeps meaning, drops travel: line goes dotted→solid, colour fills, arrival is a 200 ms crossfade in onboarding / 120 ms fade elsewhere.

## 8. Sound personality: the same instrument

- One instrument family — **Glass** (owner pick, 2026-10-06): soft FM glass chimes and kalimba, bright for ~10 ms then a pure tail — in one scale (D major pentatonic, so any two cues sound consonant), one room. Positive actions rise in pitch with the `bounce` spring's overshoot. Cues are the audible half of a motion: they happen at the same frame as the motion they belong to, and only for user-caused arrivals and departures (see the `SoundCueToken` rules).
- The user's audio is the content; our cues must sit **under** it: short, quiet, tails 150–250 ms.
- The whoosh (a glassy "zhwip" landing on a soft D6 ping) is the only panned cue: it travels in the same direction, at the same time, as the visual signal, and its ping lands with the destination's arrival bounce.

## 9. Materials & depth

- Three planes only: window (flat), card (material), float (Liquid Glass). Depth means "temporary and above": onboarding, menu panel, toasts.
- Shadows only while something is lifted (drag). Resting elements never cast shadows.
- The onboarding mesh gradient is the one large field of colour in the product and it is made only from the current source and destination accents. It reflects what is being routed.

## 10. Voice

- Plain present-tense statements of fact: "Spotify is playing." "Spotify now plays through AirPods Pro."
- One idea per sentence, sentence case, no exclamation marks except none.
- Verbs: *Send*, *Follow Mac output*, *Pause*, *Resume*, *Undo*. Never "route" as a user-facing verb, never "tap", never "audio stream".
- Errors are calm and own the problem: "macOS said no — easy to fix." Never blame, never codes in the headline.
- Whimsy in copy is rare and earned: only at the payoff ("Hear that?"), never in errors, settings or menus.

## 11. Tests every visual must pass

- **Label-off** — with all text hidden, can you tell what's routed where and whether it's live?
- **Motion-off** — with Reduce Motion, is every state still distinct?
- **Colour-off** — in greyscale, is every state still distinct?
- **16 pt** — does the icon or row still read at menu-bar size?
- **Counterfactual** — if this shape/motion were removed, would the user lose information? If not, remove it.
- **Nearest neighbour** — could it be mistaken for something else on macOS (volume HUD, Bluetooth menu, AirPlay picker)? If so, redraw.

## 12. Forbidden

Confetti, sparkles, particle bursts. Decorative equalizer bars or meters not driven by real levels (pre-permission uses a slow breathing ring, visibly different from a meter, labelled "playing"). Cables, plugs, jacks or patch-bay skeuomorphism. Musical notes as decoration. Glows, neon, gradient text. Shake on error. Bouncing on anything that isn't an arrival. Brand colour floods. Sounds on timers or programmatic changes.

## 13. Material: frosted glass (owner pick, 2026-10-06)

Icons and floating surfaces use **frosted glass** with one fixed top-left light source. The material carries state:
- **Rest:** soft frost.
- **Blocked / paused:** frost densifies (more blur, lower transmission), tint drains to cool grey — cold and closed.
- **Open / flowing:** frost thins and the source's tint glows through from behind (backlit), intensity ∝ live level.
- **Arrival:** a specular glint sweeps from the side the sound came from, with a volume-preserving jelly squash.

Rendered with SwiftUI Metal shaders, budgeted for every M1 Mac and newer: shaders run only during an event or while live audio drives them, render static at rest, pause when not visible, and fall back to plain layers in Low Power Mode and under Reduce Transparency. Reduce Motion keeps frost/tint changes (state) and drops travel, squash and glint.
