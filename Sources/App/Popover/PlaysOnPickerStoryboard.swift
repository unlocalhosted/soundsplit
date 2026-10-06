import SwiftUI

/* ─────────────────────────────────────────────────────────────────────────
 * ANIMATION STORYBOARD — "PLAYS ON" OPENS (chip clicked, or Return/Space/→ on it)
 *
 * Read top-to-bottom. Each value is ms after the trigger.
 *
 *    0ms   chip darkens (AppRow.isPickerOpen); the row's second line
 *          (slider / status) clears in 70ms — one thing at a time
 *    0ms   list unrolls from under the row: reveal mask 0 → 100% height
 *          (settle); rows below slide down with it (same transaction)
 *    0ms   ✓ already on the current choice (no snap on open: nothing changed)
 *    0ms   focus lands on the checked item; arrival engine warms (prepareArrival)
 *   20ms   items rise 4pt, opacity 0 → 1 (settle), staggered 40ms, cap 6
 *          (item i at 20 + 40·min(i, 5) ms; the 7th+ arrive with the 6th)
 *
 * HOVER / ARROW onto an item:
 *    0ms   highlight fades in (fade 120ms); keyboard adds the focus ring
 *    0ms   dotted lead-in draws into the item's glyph (settle): "sound would
 *          go here" — preview, nothing committed; prepareArrival(that device)
 *
 * PICK (click, or Return/Space on the highlight):
 *    0ms   press fill; ✓ snaps onto the pick (scale 0.6 → 1, snap), leaves the old
 *   90ms   COMMIT: one transaction sets playsOn + AppRowJump + closes the list
 *   90ms   list folds: items fade 100ms, mask collapses to the row (settle)
 *   90ms   the row's jump starts here (AppRowStoryboard: +60 recoil, +360 arrival)
 *  450ms   ♪ landing chime out of the destination itself (playArrival) — live row
 *   90ms   ♪ landing chime at once — quiet row (AppRow adds latch.on)
 *          Same as Mac: no chime (AppRow plays latch.on)
 *          Picking the item that is already checked just closes the list.
 *
 * CLOSE without change (Esc / ←, or the chip again):
 *    0ms   items fade 100ms, mask collapses (settle); keyboard: focus → chip
 *
 * DEVICE APPEARS while open:
 *    0ms   its slot opens (settle); item rises 4pt + fades in
 *    0ms   glyph's "appears" motion: drops 4u into place, jelly at landing
 *  200ms   ♪ arrive — only while the panel is key and on screen (user looking)
 *          VoiceOver: "Studio Display connected."
 *
 * DEVICE DISAPPEARS while open:
 *    0ms   not chosen: fades (100ms), slot collapses (settle); highlight moves on
 *    0ms   chosen: stays (the choice is always visible), dims to 45% + "away"
 *          VoiceOver: "Desk Speakers disconnected."
 *
 * MANY DEVICES: up to 7 rows show whole; more scroll with 7½ rows visible (the half row says
 *   "more"; an arriving 8th device never shrinks the list), a soft 18pt fade on each edge that
 *   has more; arrows scroll the highlight in.
 *
 * Reduce Motion: no rise, stagger, lead-in travel, ✓ snap or glyph drop.
 * The list, items and ✓ crossfade (Motion.fade, 120ms); height steps at once.
 * ───────────────────────────────────────────────────────────────────────── */

/// Every stage time of the picker, in seconds after its trigger. The only place these numbers live.
enum PlaysOnPickerTiming {
    static let itemsAt: Double = 0.02           // first item starts rising
    static let itemStagger: Double = Motion.staggerStep   // 40ms between items
    static let staggerCap: Int = Motion.staggerCap        // 7th+ arrive with the 6th
    static let commitHold: Double = 0.09        // ✓ visibly lands before the list folds
    static let itemsOut: Double = 0.10          // items fade while the list folds
    static let arriveCueAt: Double = 0.20       // `arrive` lands as the dropped glyph touches down

    /// When the destination's arrival frame happens, measured from the commit (AppRow's jump).
    static func landingDelay(isLive: Bool, reduceMotion: Bool) -> Double {
        isLive && !reduceMotion ? AppRowTiming.arrivalAt : 0
    }

    static func itemDelay(index: Int, reduceMotion: Bool) -> Double {
        reduceMotion ? 0 : itemsAt + Motion.staggerDelay(index: index, reduceMotion: false)
    }
}

/* The list as a whole */
enum PlaysOnListFX {
    static let scrollsAfter = 7                 // up to 7 items never scroll (hiding half a row helps no one)
    static let maxVisibleRows: Double = 7.5     // once scrolling; the half row hints at more, and the
                                                // list never shrinks when an 8th device arrives
    static let edgeFade: CGFloat = 18           // pt, soft fade at a scrollable edge
    static let followGap: CGFloat = 4           // after "Same as Mac"
    static let groupGap: CGFloat = 4            // either side of the quiet divider
    static let dividerOpacity: Double = 0.10    // primary.opacity — quiet
    static let paddingTop: CGFloat = 2
    static let paddingBottom: CGFloat = 8
    static let revealCurve = Motion.settle      // mask unroll / fold
}

/* One item */
enum PlaysOnItemFX {
    static let height: CGFloat = 30             // = chip height; ≥ HitTarget.minimum
    static let rise: CGFloat = 4                // pt an item rises from (open, appears)
    static let checkColumn: CGFloat = 14
    /// ✓ centred under the row's app icon.
    static let checkInset: CGFloat = (AppRowMetrics.appIcon - checkColumn) / 2
    /// Dotted lead-in, drawn on hover/focus; fills the space so the glyph sits on the name column.
    static let leadColumn: CGFloat = AppRowMetrics.secondLineInset - checkInset - checkColumn
    static let leadInset: CGFloat = 3
    static let glyph: CGFloat = AppRowMetrics.deviceIcon
    static let gap: CGFloat = 8
    static let checkFrom: CGFloat = 0.6         // ✓ snaps in from this scale
    static let awayOpacity: Double = 0.45       // chosen device that is away
    static let focusRing: CGFloat = 2
    static let leadDot: CGFloat = 1.5           // dot diameter
    static let leadSpacing: CGFloat = 2.8       // centre to centre
}
