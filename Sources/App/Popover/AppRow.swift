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
struct AppRow: View {
    let row: AppAudioRow
    /// The chosen device, or the Mac's current output when the row follows the Mac.
    let destination: AppRowDestination
    /// Live peak 0…1 for this app (`AppAudioList.level(for:)`). Polled only while live and visible.
    let level: @MainActor () -> Float?
    var accent: AppAccent = .fallback
    /// The "Plays on" picker for this row is open: the chip darkens and the second line (slider or
    /// status) tucks away so the list sits directly under the sentence (PlaysOnPicker.swift).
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
    /// Stage-driven choreography: each event bumps `eventCount` with a new `script`.
    @State private var script = AppRowScript.quiet
    @State private var eventCount = 0
    @State private var leavingFace: AppRowChipFace?
    @State private var oldAccent: Color = .gray
    @State private var errorCount = 0
    @State private var stageTask: Task<Void, Never>?

    private var presentation: AppRowPresentation { AppRowPresentation(row: row, destination: destination) }
    private var face: AppRowChipFace { AppRowChipFace(destination: destination, followsMac: row.playsOn == .sameAsMac) }
    private var engaged: Bool { hovering || simulatesHover || focus != nil || dragging || isPickerOpen }
    private var showsVolume: Bool { presentation.allowsVolume && engaged && isEnabled }
    /// Alone, the possible labels are this row's device and "Same as Mac" (memoised per pair).
    private var columns: AppRowColumns { listColumns ?? .measuring(deviceLabels: [destination.shortName]) }

    var body: some View {
        let p = presentation
        VStack(alignment: .leading, spacing: 0) {
            KeyframeAnimator(initialValue: AppRowFrame(), trigger: eventCount) { frame in
                sentence(p, frame: frame)
            } keyframes: { _ in
                script.keyframes()
            }
            secondLine(p)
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
        .motion(.settle, value: secondLineKey(p))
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
        // One sentence for VoiceOver, with the row's controls as actions.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppRowPresentation.sentence(row: row, destination: destination, stateWords: p.stateWords))
        .accessibilityAddTraits(isPickerOpen ? [.isSelected] : [])
        .accessibilityAction(named: "Choose where it plays") { onChooseDevice() }
        .accessibilityActions {
            if let action = p.status?.action {
                Button(action.title) { perform(action) }
            }
        }
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onVolumeChange(min(1, row.volume + AppRowVolume.Metrics.step))
            case .decrement: onVolumeChange(max(0, row.volume - AppRowVolume.Metrics.step))
            @unknown default: break
            }
        }
    }

    // MARK: Line 1 — the sentence

    private func sentence(_ p: AppRowPresentation, frame: AppRowFrame) -> some View {
        HStack(spacing: AppRowMetrics.gap) {
            AppRowIcon(image: row.icon, frosted: p.iconFrosted, recoilX: reduceMotion ? 0 : frame.recoilX)
            Text(row.name)
                .font(.body.weight(.medium))
                .foregroundStyle(p.quiet ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: AppRowMetrics.nameColumn, alignment: .leading)
                .help(row.name)
            AppRowMeter(line: p.line, tint: accent.color, accent: destination.transport.accent,
                        oldAccent: oldAccent, history: history, level: level, frame: frame,
                        isVisible: isVisible, errorTrigger: errorCount, width: $barWidth)
            AppRowChip(face: face, width: columns.chip, glass: p.glass, dimmed: p.deviceDimmed, isOpen: isPickerOpen,
                       isFocused: focus == .chip, tint: accent.color, frame: reduceMotion ? AppRowFrame() : frame,
                       leavingFace: leavingFace, history: history, isVisible: isVisible && p.isLive,
                       accessibilityName: face.followsMac ? "Same as Mac, \(destination.name)" : destination.name,
                       action: onChooseDevice)
                .focusable(isEnabled)
                .focused($focus, equals: .chip)
                .focusEffectDisabled()
                .onKeyPress(keys: [.return, .space, .rightArrow]) { _ in
                    onChooseDevice()
                    return .handled
                }
        }
        .frame(minHeight: AppRowMetrics.appIcon + 2 * AppRowMetrics.rowPaddingY)
    }

    // MARK: Line 2 — status (≤ 3 words + ≤ 1 action) or volume

    @ViewBuilder private func secondLine(_ p: AppRowPresentation) -> some View {
        Group {
            if isPickerOpen {
                EmptyView()   // one thing at a time: the "Plays on" list takes this place
            } else if let status = p.status {
                HStack(spacing: Spacing.xs) {
                    if let words = status.words {
                        Text(words)
                            .font(.subheadline)
                            .foregroundStyle(status.tone.map { AnyShapeStyle(AppRowPalette.statusColor($0)) } ?? AnyShapeStyle(.secondary))
                    }
                    if let action = status.action {
                        AppRowPill(title: action.title, isFocused: focus == .action) { perform(action) }
                            .focusable(isEnabled)
                            .focused($focus, equals: .action)
                            .focusEffectDisabled()
                            .onKeyPress(keys: [.return, .space]) { _ in perform(action); return .handled }
                    }
                }
                .frame(minHeight: 22)
                .padding(.bottom, 10)
                .transition(secondLineTransition)
            } else if showsVolume {
                AppRowVolume(appName: row.name, value: row.volume, onChange: onVolumeChange,
                             isDragging: $dragging, focus: $focus)
                    .padding(.bottom, 10)
                    .transition(secondLineTransition)
            }
        }
        .padding(.leading, AppRowMetrics.secondLineInset)
    }

    /// The outgoing line clears quickly before the incoming one settles in, so a status and the
    /// slider never overlap mid-change (critique round 2).
    private var secondLineTransition: AnyTransition {
        let out = AnyTransition.opacity.animation(.easeOut(duration: AppRowTiming.lineOut))
        let into = reduceMotion
            ? AnyTransition.opacity.animation(Motion.fade.animation.delay(AppRowTiming.lineOut))
            : AnyTransition.opacity.combined(with: .offset(y: -4)).animation(Motion.settle.animation.delay(AppRowTiming.lineOut))
        return .asymmetric(insertion: into, removal: out)
    }

    private func secondLineKey(_ p: AppRowPresentation) -> String {
        if isPickerOpen { return "picker" }
        if let s = p.status { return "status:\(s.words ?? "")\(s.action?.title ?? "")" }
        return showsVolume ? "volume" : "none"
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

/// The status line's single action: a small frosted capsule.
private struct AppRowPill: View {
    let title: String
    let isFocused: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.resolvedReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 10)
                .frame(height: 22)
        }
        .buttonStyle(PillStyle(hovering: hovering, reduceMotion: reduceMotion))
        .overlay {
            if isFocused {
                Capsule(style: .continuous).strokeBorder(AppRowPalette.focus, lineWidth: 2.5).padding(-3)
            }
        }
        .onHover { hovering = $0 }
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
