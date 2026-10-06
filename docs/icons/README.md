# SoundSplit icons

Custom glyphs for the domain nouns in `docs/VISUAL_LANGUAGE.md` §3; SF Symbols stay for generic chrome. Concepts (what each icon means, and why it looks the way it does) are in `CONCEPTS.md`. Review: the in-app gallery (`open build/SoundSplit.app --args --icon-gallery`) and `gallery/` screenshots.

## Pipeline

1. `Resources/Icons/*.svg` is the source of truth. Edit by hand.
2. `swift scripts/gen-icons.swift` writes `Sources/App/Design/Icons.generated.swift` (glass layers included). Commit the sources and the generated file together. Output is deterministic (sorted files, numbers rounded to 1e-4), so a clean regenerate is a no-op diff.
3. Use from SwiftUI:
   - `IconView(.deviceHeadphones, size: 16)` for a static glyph with the right stroke weight. Inherits `foregroundStyle`, hidden from VoiceOver unless you pass `label:`.
   - `IconShape(icon, part: "wave-2", lineWidth: w, trimEnd: t)` for per-part motion: draw-on via `trimEnd`, or opacity and scale on individual parts.
   - `icon.templateImage(pointSize: 18, partOpacity: ["wave-3": 0.25])` for the menu bar.
   - `DeviceTransport.icon` and `RouteStatusTone.icon` map the model onto glyphs.

## Grid

- **24 × 24 viewBox**, no transforms, absolute coordinates only (upper-case commands).
- **Live area 2–22.** The *outer edge of the ink* (stroke centre ± 0.75) stays inside 2 px padding.
- **Keylines** (measured at the stroke centre): landscape 15–18 × 10.5–12 (laptop, display, desk box); portrait 15 × 18 (speaker); two overlapping 12 × 12 squares (combined); state glyphs span 5.25 → 19.5 on the centre line. Circles appear only as points and drivers, never as an outer frame, and triangles are not used, so no glyph needs circle-vs-square compensation against another.
- **Pixel lattice.** Horizontal and vertical strokes sit on multiples of **1.5** (3, 4.5, 6 … 21). That lands on whole device pixels at 16 pt @1x and @2x and at 24 pt @2x. `IconShape` nudges an odd-pixel stroke by half a pixel so it covers whole pixels. Curves, diagonals and stroke end-points are free.
- Optical centre: the ink box is centred on (12, 12) within 0.75, except glyphs built on the source dot, which keep the dot at (5.25, 12) in every state so states can morph into each other.

## Stroke and fill

- **One stroke: 1.5 at 24**, round caps, round joins, `stroke="currentColor"`, `fill="none"` on the root. Never another `stroke-width`.
- **Fills only where they carry meaning**: the source dot (sound starts here), speaker drivers and keyholes (points), the overlap of the combined device (two become one). `fill="currentColor" stroke="none"`.
- **Dotted = possible.** `stroke-dasharray="0 3"` with round caps gives 1.5-wide dots every 3; put the dots on the lattice.
- **Corner radius language**, derived from the token radii (`Radius.control` 6 ÷ 2 = 3 at 24):
  - 3 when the shape's short side is ≥ 9 (device bodies, screens, squares);
  - 2.25 when it is 6–9 (lock body);
  - capsule (half the short side) when it is ≤ 4.5 (ear cups).
  Nested shapes follow `Radius.concentric(parent:padding:)`.
- No arrowheads. Direction is told by the source dot (leading) and the receiver (trailing).

## Shared parts (the diagram vocabulary)

| Part | Geometry |
|---|---|
| `source` | Filled circle, r 2.25 at (5.25, 12) in state glyphs; r 1.5 when it is a detail inside a device. |
| `wave-1…3` | Concentric arcs on the source centre, radii **5.25 / 9 / 12.75** (gap 2.25 between ink edges, same as dot → first wave), sweep **±45°**, drawn top → bottom. Device glyphs reuse the same radii and sweep pointing up. |
| `path` | Horizontal at y 12 (state glyphs) or a cubic that leaves and enters horizontally (control points level with their end points). |
| `receiver` | Vertical bar at x 19.5, 10.5 tall. Paths land on it. |

## Parts and ids

- Every element is its own part with a unique, stable, lower-case `id`: `wave-1`, `path`, `shackle`, `cup-left`. Same meaning → same id across icons, so motion code can target `wave-2` anywhere.
- Order in the file is the drawing and stagger order: source first, then what travels, then what receives.
- Allowed elements: `path`, `line`, `polyline`, `polygon`, `circle`, `ellipse`, `rect` (with `rx`). No groups, `<use>`, styles, classes, transforms or units. `<title>` is the plain-language name (it becomes `Icon.title`, the accessibility label).
- The generator rejects anything else, so a mistake fails loudly instead of rendering wrong.

## Stroke weight by size

`Icon.lineWidth(forSize:weight:displayScale:)` = `1.5 × (size / 24)^0.6 × weight`, snapped to whole device pixels (minimum 1 px) up to 32 pt.

| Size | Ideal | @2x snapped | Linear would be |
|---|---|---|---|
| 13 pt | 1.04 | 1.0 | 0.81 |
| 16 pt | 1.18 | 1.0 | 1.0 |
| 18 pt (menu bar) | 1.26 | 1.5 | 1.13 |
| 24 pt | 1.5 | 1.5 | 1.5 |
| 64 pt | 2.70 | 2.70 | 4.0 |

Weights: `.light` × 0.75, `.regular` × 1, `.bold` × 1.3.

## Checks before committing a new or changed icon

1. Concept packet in `CONCEPTS.md` first (§6 of the visual language).
2. Regenerate; `zsh scripts/build.sh` with no new warnings; regenerate again and confirm no diff.
3. Open the in-app icon gallery: every size in light and dark, plus each icon's events (MOTION.md).
4. The §11 tests: label-off, motion-off, colour-off, 16 pt, counterfactual, nearest neighbour.
