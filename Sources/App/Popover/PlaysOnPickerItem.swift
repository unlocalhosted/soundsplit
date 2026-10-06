import SwiftUI

/// One line of the "Plays on" list: `[✓] [lead-in] [glass glyph] Name · detail`.
///
/// States: rest · highlighted (hover or keyboard cursor; keyboard adds the focus ring and the
/// lead-in) · pressed · checked (✓, glyph backlit only while the app really plays) · away
/// (chosen but disconnected: 45 %, "away", not pickable) · arriving (a device that appeared while
/// the list was open: the glyph's "appears" motion, `arrive` cue only if the user is looking).
struct PlaysOnPickerItem: View {
    let item: PlaysOnItem
    /// ✓ shown here (the committed pick wins over the data's check while the list folds).
    let isChecked: Bool
    let isHighlighted: Bool
    let showsFocusRing: Bool
    /// Entrance delay for the open stagger.
    let entranceDelay: Double
    /// Appeared after the list opened: play the device's "appears" event.
    let isArrival: Bool
    /// The app is playing: the checked glyph is backlit by the device accent (colour is earned by sound).
    let appIsPlaying: Bool
    let onHover: (Bool) -> Void
    let onPick: () -> Void

    @Environment(\.resolvedReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.glassAnimationsVisible) private var glassVisible
    @State private var shown = false
    @State private var motion: GlassMotion?

    var body: some View {
        Button(action: onPick) {
            // ✓ under the app icon; the glyph on the name column (where the row's second line starts).
            HStack(spacing: 0) {
                checkmark
                PlaysOnLeadIn(isDrawn: isHighlighted && item.isAvailable && !isChecked)
                    .padding(.trailing, PlaysOnItemFX.leadInset)
                    .frame(width: PlaysOnItemFX.leadColumn)
                RowIcon(item.device.icon, size: PlaysOnItemFX.glyph, tint: item.device.kind.glyphFamily.accent,
                        isTinted: isChecked && appIsPlaying && !item.isSameAsMac, motion: motion)
                    .opacity(item.isSameAsMac ? 0.8 : 1)
                    .padding(.trailing, PlaysOnItemFX.gap)
                label
                Spacer(minLength: 0)
            }
            .padding(.leading, PlaysOnItemFX.checkInset)
            .padding(.trailing, Spacing.xs)
            .frame(height: PlaysOnItemFX.height)
            .contentShape(Radius.shape(Radius.control))
        }
        .buttonStyle(PlaysOnItemStyle(isHighlighted: isHighlighted && item.isAvailable, showsFocusRing: showsFocusRing))
        .disabled(!item.isAvailable)
        .opacity(item.isAvailable ? 1 : PlaysOnItemFX.awayOpacity)
        .animation(Motion.fade.animation, value: item.isAvailable)
        .onHover { onHover($0) }
        .help(item.detail.map { "\(item.title) · \($0)" } ?? item.title)
        // Entrance: rise 4pt + fade, staggered by the list (crossfade under Reduce Motion).
        .opacity(shown ? 1 : 0)
        .offset(y: shown || reduceMotion ? 0 : PlaysOnItemFX.rise)
        .onAppear(perform: enter)
        // VoiceOver: a radio item of the menu.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityLabel)
        .accessibilityValue(isChecked ? "selected" : "")
        .accessibilityAddTraits(isChecked ? [.isButton, .isSelected] : [.isButton])
        .accessibilityAction { if item.isAvailable { onPick() } }
    }

    // MARK: Parts

    private var checkmark: some View {
        ZStack {
            if isChecked {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.primary)
                    .transition(reduceMotion ? .opacity : .scale(scale: PlaysOnItemFX.checkFrom).combined(with: .opacity))
            }
        }
        .frame(width: PlaysOnItemFX.checkColumn)
        .animation(Motion.snap.resolved(reduceMotion: reduceMotion), value: isChecked)
    }

    private var label: some View {
        HStack(spacing: 0) {
            Text(item.title)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            if let detail = item.detail {
                Text(" · \(detail)")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .transition(.opacity)
            }
        }
        .font(.body)
    }

    // MARK: Events

    private func enter() {
        if isArrival {
            // "Device appears" (docs/icons/MOTION.md): the glyph drops into place; `arrive` only if looking.
            let m = GlassMotion(icon: item.device.icon)
            motion = m
            let looking = activeState == .key && glassVisible
            m.send(.appeared, reduceMotion: reduceMotion, playsCue: looking)
        }
        guard !shown else { return }
        if reduceMotion {
            withAnimation(Motion.fade.animation.delay(isArrival ? 0 : entranceDelay)) { shown = true }
        } else {
            withAnimation(Motion.settle.animation.delay(isArrival ? 0 : entranceDelay)) { shown = true }
        }
    }
}

/// Dotted lead-in: "sound would go here". Drawn toward the glyph on hover/focus, never committed.
private struct PlaysOnLeadIn: View {
    let isDrawn: Bool
    @Environment(\.resolvedReduceMotion) private var reduceMotion

    var body: some View {
        Canvas { context, size in
            let count = Int(size.width / PlaysOnItemFX.leadSpacing)
            // Dots brighten toward the glyph: a direction (a path being offered), not an ellipsis.
            for i in 0..<count {
                let x = size.width - PlaysOnItemFX.leadDot / 2 - CGFloat(count - 1 - i) * PlaysOnItemFX.leadSpacing
                let r = CGRect(x: x - PlaysOnItemFX.leadDot / 2, y: size.height / 2 - PlaysOnItemFX.leadDot / 2,
                               width: PlaysOnItemFX.leadDot, height: PlaysOnItemFX.leadDot)
                let k = count > 1 ? Double(i) / Double(count - 1) : 1
                context.fill(Circle().path(in: r), with: .color(.primary.opacity(0.18 + 0.5 * k)))
            }
        }
        .frame(height: 6)
        // Draws from the leading side into the glyph (mask grows toward trailing).
        .mask(alignment: .leading) {
            Rectangle().scaleEffect(x: isDrawn || reduceMotion ? 1 : 0.001, anchor: .leading)
        }
        .opacity(isDrawn ? 1 : 0)
        .animation(isDrawn ? Motion.settle.resolved(reduceMotion: reduceMotion) : Motion.fade.animation, value: isDrawn)
        .accessibilityHidden(true)
    }
}

/// Highlight, press and keyboard focus ring for one item.
private struct PlaysOnItemStyle: ButtonStyle {
    let isHighlighted: Bool
    let showsFocusRing: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Radius.shape(Radius.control)
                    .fill(configuration.isPressed ? AppRowPalette.press : isHighlighted ? AppRowPalette.hover : .clear)
                    .animation(configuration.isPressed ? nil : Motion.fade.animation, value: isHighlighted)
            }
            .overlay {
                if showsFocusRing {
                    Radius.shape(Radius.control)
                        .strokeBorder(AppRowPalette.focus, lineWidth: PlaysOnItemFX.focusRing)
                        .allowsHitTesting(false)
                }
            }
    }
}
