import AppKit
import SwiftUI

/// # AppRow — one app in the menu-bar popover
///
/// **Concept packet** (port of the approved prototype, prototype/popover, + owner decisions 2026-10-06
/// + the level-bar change).
///
/// - **User outcome.** "Spotify is on the desk speakers, Zoom is in my AirPods, and I can see it at
///   a glance." The row is a left → right sentence: `[app icon] Name ⟶ [device chip]`.
/// - **Verb / object.** *Send* an app's sound to a device. Words: "Plays on", "Same as Mac". Never
///   route, output, stream.
/// - **The connection is a level bar.** While live, the slot between name and chip is a meter: a
///   1.8 s rolling history of the real level, emitted at the app and travelling toward the device,
///   tinted from the app's colour into the device's accent. Silent route: a calm flat gradient
///   baseline. No tap (not customised): a thin neutral line, and a static "playing" mark when the
///   app plays. Never a fake level.
/// - **Before → transition → after.** Change device while live: history scrolls off toward the old
///   device, a pulse travels to the new one, the chip lands with a glint and a squash, the whoosh's
///   ping on the same frame (AppRowStoryboard.swift). Error: halves recoil, × snaps in, one calm
///   line + one action. Pause: the last shape freezes and frosts, gate bars drop in.
/// - **Grid.** Rows of one list share column tracks — `[icon] [name] [bar] [chip]` — owned by the
///   list (`.appRowColumns(deviceLabels:)`, AppRowColumns.swift): one chip width on one trailing
///   edge, bars of one length, and no width ever changes with a row's device or state.
/// - **Invariants.** App leading, device trailing. The chosen device is always visible (dimmed when
///   away). Colour only while sound really flows. Nothing moves unless sound or the user caused it;
///   the only loops are the live meter, the attention call and the keyhole breath.
/// - **Nearest neighbours.** Control Center Sound (one slider for the whole Mac) — we lead with the
///   app icon; SoundSource rows (meter + slider + menu) — we fold the meter into the connection and
///   reveal the slider only when engaged.
/// - **Forbidden.** Instructional text, shake on error, decorative motion, "route"/"output",
///   divider lines, meters not driven by the real level.
/// - **Tests.** Label-off (Same as Mac has no glass; chosen devices do), colour-off (meter vs
///   baseline vs dotted vs gate vs lock vs ×), motion-off (every state is still distinct).
///
/// Data in, intents out. The row never talks to `AppAudioList` or `RouteStore`.
struct AppRow: View, @MainActor Equatable {
    let row: AppAudioRow
    /// The chosen device, or the Mac's current output when the row follows the Mac.
    let destination: AppRowDestination
    /// Live peak 0…1 for this app (`AppAudioList.level(for:)`). Polled only while live and visible.
    let level: @MainActor () -> Float?
    var accent: AppAccent = .fallback
    /// The "Plays on" picker for this row is open: the chip darkens and the list sits directly under
    /// the sentence (PlaysOnPicker.swift). The only thing that changes a row's height.
    var isPickerOpen = false
    /// Set with the data change when the user picked a new device (see `AppRowJump`).
    var jump: AppRowJump? = nil
    /// Position among Same-as-Mac rows, for the follow stagger.
    var followIndex = 0
    /// Bump to move keyboard focus to the chip (the picker closed from the keyboard).
    var chipFocusRequest = 0
    let onChooseDevice: () -> Void
    let onVolumeChange: (Float) -> Void
    let onAction: (AppRowAction) -> Void

    @Environment(\.resolvedReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.appRowSimulatesHover) private var simulatesHover
    /// The list's shared column tracks (AppRowColumns.swift); a row used alone measures its own.
    @Environment(\.appRowColumns) private var listColumns
    @FocusState private var focus: AppRowFocus?

    @State private var hovering = false
    @State private var dragging = false
    @State private var isVisible = false
    @State private var history = AppRowLevelHistory()
    @State private var barWidth: CGFloat = 120
    /// Width of the inline status in the bar track; the bar clears a gap that wide around it.
    @State private var statusWidth: CGFloat = 0
    /// Stage-driven choreography: each event bumps `eventCount` with a new `script`.
    @State private var script = AppRowScript.quiet
    @State private var eventCount = 0
    @State private var leavingFace: AppRowChipFace?
    @State private var oldAccent: Color = .gray
    @State private var errorCount = 0
    @State private var stageTask: Task<Void, Never>?

    /// Rows are compared by their data, never by their closures (a closure is never equal to another),
    /// so a change to one row — a volume write, a level — rebuilds that row alone, not every row of the
    /// list. The closures a kept row holds capture the same row id and model, so they stay valid.
    static func == (a: AppRow, b: AppRow) -> Bool {
        a.row == b.row && a.destination == b.destination && a.accent == b.accent && a.isPickerOpen == b.isPickerOpen
            && a.jump == b.jump && a.followIndex == b.followIndex && a.chipFocusRequest == b.chipFocusRequest
    }

    private var presentation: AppRowPresentation { AppRowPresentation(row: row, destination: destination) }
    private var face: AppRowChipFace { AppRowChipFace(destination: destination, followsMac: row.playsOn == .sameAsMac) }
    private var engaged: Bool { hovering || simulatesHover || focus != nil || dragging || isPickerOpen }
    /// Alone, the possible labels are this row's device and "Same as Mac" (memoised per pair).
    private var columns: AppRowColumns { listColumns ?? .measuring(deviceLabels: [destination.shortName]) }

    var body: some View {
        let p = presentation
        // Built once per data change, not once per keyframe: the animator re-evaluates its content
        // on every frame of a jump or follow, and only the frame-driven parts should cost anything then.
        let spoken = AppRowPresentation.sentence(row: row, destination: destination, stateWords: p.stateWords)
        let chipName = face.followsMac ? "Same as Mac, \(destination.name)" : destination.name
        KeyframeAnimator(initialValue: AppRowFrame(), trigger: eventCount) { frame in
            sentence(p, frame: frame, spoken: spoken, chipName: chipName)
        } keyframes: { _ in
            script.keyframes()
        }
        .padding(.horizontal, Spacing.xs)
        .background {
            Radius.shape(Radius.row)
                // While its list is open the row and list share one tray (`playsOnTray`), drawn by the panel.
                .fill(engaged && isEnabled && !isPickerOpen ? AppRowPalette.hover : .clear)
                .animation(Motion.fade.animation, value: engaged)
        }
        .opacity(isEnabled ? 1 : 0.45)
        .contentShape(Radius.shape(Radius.row))
        .onHover { hovering = $0 }
        .onAppear { isVisible = true }
        .onDisappear {
            isVisible = false
            stageTask?.cancel()
        }
        .onChange(of: ChangeKey(face: face, jumpID: jump?.id)) { old, new in
            destinationChanged(from: old, to: new)
        }
        .onChange(of: p.kind) { old, new in kindChanged(from: old, to: new, presentation: p) }
        .onChange(of: chipFocusRequest) {
            // After the list has left the focus chain.
            DispatchQueue.main.async { focus = .chip }
        }
        // VoiceOver: the row is a group — the sentence, then the status action, the chip and the
        // volume ("Music volume, 80 percent", adjustable) as their own elements.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isPickerOpen ? [.isSelected] : [])
    }

    // MARK: Line 1 — the sentence

    private func sentence(_ p: AppRowPresentation, frame: AppRowFrame, spoken: String, chipName: String) -> some View {
        HStack(spacing: AppRowMetrics.gap) {
            HStack(spacing: AppRowMetrics.gap) {
                AppRowIcon(image: row.icon, frosted: p.iconFrosted, recoilX: reduceMotion ? 0 : frame.recoilX)
                Text(row.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(p.quiet ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(width: columns.name, alignment: .leading)
                    .help(row.name)
            }
            // One sentence for VoiceOver: "Music, playing, plays on Desk Speakers, volume 80 percent".
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityAction(named: "Choose where it plays") { onChooseDevice() }
            AppRowMeter(line: p.line, tint: accent.color, accent: destination.transport.accent,
                        oldAccent: oldAccent, history: history, level: level, frame: frame,
                        isVisible: isVisible, errorTrigger: errorCount,
                        notch: p.status == nil ? 0 : statusWidth / 2 + AppRowMetrics.statusClearance, width: $barWidth)                .overlay { inlineStatus(p) }
            AppRowChip(face: face, width: columns.chip, glass: p.glass, dimmed: p.deviceDimmed, isOpen: isPickerOpen,
                       isFocused: focus == .chip, tint: accent.color, frame: reduceMotion ? AppRowFrame() : frame,
                       leavingFace: leavingFace, history: history, isVisible: isVisible && p.isLive,
                       accessibilityName: chipName,
                       action: onChooseDevice)
                .focusable(isEnabled)
                .focused($focus, equals: .chip)
                .focusEffectDisabled()
                .onKeyPress(keys: [.return, .space, .rightArrow]) { _ in
                    onChooseDevice()
                    return .handled
                }
            AppRowVolume(appName: row.name, value: row.volume, isAdjustable: p.volumeAdjustable, tint: accent.color,
                         onChange: onVolumeChange, isDragging: $dragging, focus: $focus)
                .padding(.leading, ColumnTrack.volumeGap - AppRowMetrics.gap)
        }
        // One fixed line: no state, hover or drag ever changes a row's height.
        .frame(height: AppRowMetrics.rowHeight)
    }

    // MARK: Inline status — inside the bar track, never a second line

    /// Status words and the single action sit at the middle of the level bar; the bar clears a gap
    /// for them, so its frost / dots / lock / × stay legible at both ends. The longest wording that
    /// fits the track wins (ViewThatFits), down to a glyph with a tooltip — nothing ever truncates.
    @ViewBuilder private func inlineStatus(_ p: AppRowPresentation) -> some View {
        if let status = p.status {
            ViewThatFits(in: .horizontal) {
                ForEach(Array(AppRowInlineStatus.variants(status, line: p.line).enumerated()), id: \.offset) { _, v in
                    AppRowInlineStatus(variant: v, status: status, line: p.line, actionFocused: focus == .action,
                                       perform: perform)
                        .fixedSize()
                }
            }
            .focusable(isEnabled && status.action != nil)
            .focused($focus, equals: .action)
            .focusEffectDisabled()
            .onKeyPress(keys: [.return, .space]) { _ in
                guard let action = status.action else { return .ignored }
                perform(action)
                return .handled
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { statusWidth = $0 }
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
            .id(status)   // a new state crossfades in place; the row's height never moves
        }
    }

    // MARK: Events

    private struct ChangeKey: Equatable {
        var face: AppRowChipFace
        var jumpID: Int?
    }

    private func destinationChanged(from old: ChangeKey, to new: ChangeKey) {
        guard old.face != new.face else { return }
        let userCaused = new.jumpID != old.jumpID && (jump?.userCaused ?? false)
        let live = presentation.isLive
        leavingFace = old.face
        oldAccent = old.face.destination.transport.accent
        stageTask?.cancel()

        if userCaused {
            AccessibilityAnnouncer.announce("\(row.name) now plays on \(new.face.followsMac ? "Same as Mac, \(destination.name)" : destination.name).")
        }
        let whooshes = userCaused && live && !destination.isMacOutput && !reduceMotion
        if userCaused && !whooshes { SoundPlayer.shared.play(.latchOn) }

        guard !reduceMotion else {
            history.reset()   // Reduce Motion: chip crossfades (Motion.fade); no travel
            leavingFace = nil
            return
        }
        let next: AppRowScript = userCaused ? (live ? .jump : .quiet) : .follow(index: followIndex)
        script = next
        eventCount += 1
        // Stage-driven side effects, timed from the same storyboard as the keyframes.
        stageTask = Task { @MainActor in
            if whooshes {
                try? await Task.sleep(for: .seconds(next.delay + AppRowTiming.whooshAt))
                guard !Task.isCancelled else { return }
                // Panned from the source (leading) to the chip (trailing); the ping lands at arrival.
                SoundPlayer.shared.whoosh(from: -0.6, to: 0.6)
                try? await Task.sleep(for: .seconds(next.arrival - next.delay - AppRowTiming.whooshAt))
            } else {
                try? await Task.sleep(for: .seconds(next.arrival))
            }
            guard !Task.isCancelled else { return }
            if next.scrollsOff { history.reset() }   // new destination, new history
            try? await Task.sleep(for: .seconds(AppRowTiming.settled))
            guard !Task.isCancelled else { return }
            leavingFace = nil
        }
    }

    private func kindChanged(from old: AppRowPresentation.Kind, to new: AppRowPresentation.Kind, presentation p: AppRowPresentation) {
        if let text = p.announcement(appName: row.name, destination: destination, from: old) {
            AccessibilityAnnouncer.announce(text)
        }
        if p.isError { SoundPlayer.shared.play(.nudge) }   // a typed error appears (event-driven cue)
        if new == .captureFailed && !reduceMotion { errorCount += 1 }
        if old == .starting && new == .live && !reduceMotion && leavingFace == nil {
            script = .start(barWidth: Double(barWidth))
            eventCount += 1
        }
        if new == .live && (old == .paused) { history.reset() }
    }

    private func perform(_ action: AppRowAction) {
        if action == .resume { SoundPlayer.shared.play(.latchOn) }
        onAction(action)
    }
}

/// One wording of the inline status: glyph, words, action — any of them may be left out.
struct AppRowInlineVariant: Hashable {
    var glyph: Bool
    var words: String?
    var actionTitle: String?
    /// Glyph-only action (narrowest track): the glyph is the button, the full title its tooltip.
    var iconAction = false
}

/// The status inside the bar track. Words take the state's colour; the action is a small capsule.
struct AppRowInlineStatus: View {
    let variant: AppRowInlineVariant
    let status: AppRowPresentation.Status
    let line: AppRowPresentation.Line
    let actionFocused: Bool
    let perform: (AppRowAction) -> Void

    /// Longest first. Every state ends in a variant that fits the minimum bar.
    static func variants(_ s: AppRowPresentation.Status, line: AppRowPresentation.Line) -> [AppRowInlineVariant] {
        let hasGlyph = Self.hasGlyph(line)
        var out: [AppRowInlineVariant] = []
        if let a = s.action {
            out.append(.init(glyph: hasGlyph, words: s.words, actionTitle: a.title))
            if s.words != nil { out.append(.init(glyph: hasGlyph, words: nil, actionTitle: a.title)) }
            out.append(.init(glyph: hasGlyph, words: nil, actionTitle: a.shortTitle))
            if hasGlyph { out.append(.init(glyph: false, words: nil, actionTitle: a.shortTitle)) }
            out.append(.init(glyph: true, words: nil, actionTitle: a.title, iconAction: true))
        } else {
            out.append(.init(glyph: hasGlyph, words: s.words))
            if let short = s.shortWords {
                out.append(.init(glyph: hasGlyph, words: short))
                if hasGlyph { out.append(.init(glyph: false, words: short)) }
            }
            if hasGlyph { out.append(.init(glyph: true, words: nil)) }
            out.append(.init(glyph: false, words: nil))
        }
        return out
    }

    private static func hasGlyph(_ line: AppRowPresentation.Line) -> Bool {
        switch line {
        case .locked, .broken: true
        default: false
        }
    }

    private var tint: AnyShapeStyle {
        status.tone.map { AnyShapeStyle(AppRowPalette.statusColor($0)) } ?? AnyShapeStyle(.secondary)
    }

    var body: some View {
        HStack(spacing: AppRowMetrics.statusSpacing) {
            if variant.iconAction, let action = status.action {
                AppRowPill(isFocused: actionFocused, help: action.title, action: { perform(action) }) {
                    actionGlyph(action)
                }
            } else {
                if variant.glyph { glyphView }
                if let words = variant.words {
                    Text(words)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                }
                if let title = variant.actionTitle, let action = status.action {
                    AppRowPill(isFocused: actionFocused, help: action.title, action: { perform(action) }) {
                        Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
                    }
                }
            }
        }
        .help(status.words ?? status.action?.title ?? "")
    }

    /// What the narrowest action button shows: the action itself, as a glyph.
    private func actionGlyph(_ action: AppRowAction) -> some View {
        let name = switch action {
        case .resume: "play.fill"
        case .retry: "arrow.clockwise"
        case .openSettings: "lock.open.fill"
        }
        return Image(systemName: name).font(.system(size: 10, weight: .semibold))
    }

    @ViewBuilder private var glyphView: some View {
        switch line {
        case .locked(let asking):
            AppRowLock(asking: asking)
        case .broken:
            Path { p in
                p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 6, y: 6))
                p.move(to: CGPoint(x: 6, y: 0)); p.addLine(to: CGPoint(x: 0, y: 6))
            }
            .stroke(RouteStatusTone.error.color, style: StrokeStyle(lineWidth: 1.75, lineCap: .round))
            .frame(width: 6, height: 6)
            .padding(2)
        default:
            EmptyView()
        }
    }
}

/// The inline status's single action: a small frosted capsule that fits inside the bar track.
private struct AppRowPill<Label: View>: View {
    let isFocused: Bool
    let help: String
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var hovering = false
    @Environment(\.resolvedReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            label
                .padding(.horizontal, AppRowMetrics.pillPaddingX)
                .frame(height: AppRowMetrics.pillHeight)
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(PillStyle(hovering: hovering, reduceMotion: reduceMotion))
        .overlay {
            if isFocused {
                Capsule(style: .continuous).strokeBorder(AppRowPalette.focus, lineWidth: 2.5).padding(-3)
            }
        }
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }

    private struct PillStyle: ButtonStyle {
        let hovering: Bool
        let reduceMotion: Bool
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(Capsule(style: .continuous).fill(configuration.isPressed ? AppRowPalette.track
                                                             : hovering ? AppRowPalette.track.opacity(0.8) : AppRowPalette.press))
                .overlay(Capsule(style: .continuous).strokeBorder(AppRowPalette.rimLow, lineWidth: 0.5))
                .scaleEffect(configuration.isPressed && !reduceMotion ? Motion.pressScale : 1)
                .animation(Motion.snap.resolved(reduceMotion: reduceMotion), value: configuration.isPressed)
        }
    }
}

/// Polite VoiceOver announcements; never for level changes.
@MainActor
enum AccessibilityAnnouncer {
    static func announce(_ text: String) {
        var message = AttributedString(text)
        message.accessibilitySpeechAnnouncementPriority = .low
        AccessibilityNotification.Announcement(message).post()
    }
}

// MARK: - Gallery hook

private struct AppRowSimulatesHoverKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Component gallery only: draw rows as if the pointer were over them.
    var appRowSimulatesHover: Bool {
        get { self[AppRowSimulatesHoverKey.self] }
        set { self[AppRowSimulatesHoverKey.self] = newValue }
    }
}
