import AppKit
import SwiftUI

/// # PlaysOnPicker — the "Plays on" list that unrolls under an app row
///
/// **Concept packet** (port of the approved prototype, prototype/popover `PlaysOnList`, + owner
/// decisions 2026-10-06).
///
/// - **User outcome.** "Send Spotify to the AirPods" in one click, without leaving the row. The
///   list answers *where can this go?* and *where is it now?* (the ✓) at a glance.
/// - **Verb / object.** *Send* this app's sound to a device. Words: "Same as Mac", device names,
///   "away". Never route, output, default.
/// - **Shape.** Control Center's checkmark list, inline under the row (not a nested popover): a
///   second floating plane would fight focus and clip at the screen edge. Same as Mac first (it
///   names the device the Mac uses now), then real hardware A→Z, then virtual devices under a quiet
///   divider. Meeting-app devices are never offered (they would send the app into a call).
/// - **Before → transition → after.** Chip `[🎧] AirPods ⌄` → the list unrolls from under the row
///   (settle), items rise 4 pt staggered 40 ms, the slider tucks away → pick: ✓ snaps across, the
///   list folds *as* the row's jump begins (same transaction), the chime lands out of the device on
///   the arrival frame (PlaysOnPickerStoryboard.swift).
/// - **Invariants.** Exactly one ✓. The chosen device is always listed, even away (dimmed). Only one
///   list open. Hover previews (dotted lead-in) and never commits. Nothing moves unless the user or
///   a device caused it.
/// - **Nearest neighbours.** Control Center AirPlay / Sound output list — same checkmark grammar,
///   but every list belongs to one app row and starts with "Same as Mac"; macOS pop-up menus — we
///   stay in place and keep the panel's glass instead of a separate menu window.
/// - **Forbidden.** Instructional text, "route/output/default", a nested popover, divider lines
///   between items, sounds on hover or on programmatic changes, colour on idle glyphs.
/// - **Tests.** Label-off (✓ + glyphs say where; Same as Mac is the first, glass-less face),
///   colour-off (✓ and dimming carry state), motion-off (every state still distinct).
///
/// **Composition** (the panel does this; the gallery shows it):
/// ```swift
/// VStack(spacing: 0) {
///     AppRow(..., isPickerOpen: open, jump: jump, chipFocusRequest: focusToken, onChooseDevice: toggle, ...)
///     if open { PlaysOnPicker(...) { result in withMotion(.settle) { apply(result) } } }
/// }
/// ```
/// `onFinish` with a choice must set the new `playsOn`, a new `AppRowJump` and close the list in
/// one transaction, so the fold and the jump start on the same frame.
///
/// Data in, intents out. The picker never talks to `AppAudioList` or `RouteStore`.
struct PlaysOnPicker: View {
    let appName: String
    let devices: [PlaysOnDevice]
    /// UID of the Mac's current output (named by "Same as Mac").
    let macOutputID: String
    let current: PlaysOn
    /// The app is producing sound now: the checked glyph glows, and the landing waits for the jump.
    var appIsPlaying = false
    /// The row is live (AppRow plays the travelling jump), so the arrival frame is +360 ms.
    var rowIsLive = false
    let onFinish: (PlaysOnPickerResult) -> Void

    @Environment(\.resolvedReduceMotion) private var reduceMotion
    @Environment(\.playsOnCues) private var cues
    @Environment(\.playsOnSimulatedCursor) private var simulatedCursor
    @FocusState private var listFocused: Bool
    @AccessibilityFocusState private var accessibilityFocus: String?

    /// Keyboard cursor (item id). Starts on the ✓; hover moves it too, like a menu.
    @State private var cursor: String?
    @State private var hoverID: String?
    @State private var keyboardMode = false
    /// The pick, between the ✓ snap and the commit.
    @State private var committed: String?
    /// Items present when the list opened; later ones are arrivals.
    @State private var initialIDs: Set<String>?
    @State private var prepared: Set<String> = []
    @State private var scroll = PlaysOnScrollState()
    @State private var host = PlaysOnHostWindow()

    private var content: PlaysOnPickerContent {
        PlaysOnPickerContent(devices: devices, macOutputID: macOutputID, current: current)
    }

    var body: some View {
        let content = content
        let items = content.items
        let scrolls = items.count > PlaysOnListFX.scrollsAfter
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                list(items)
            }
            .scrollDisabled(!scrolls)
            .scrollIndicators(scrolls ? .automatic : .hidden)
            .frame(height: height(of: items))
            .onScrollGeometryChange(for: PlaysOnScrollState.self) { geo in
                PlaysOnScrollState(offset: geo.contentOffset.y, content: geo.contentSize.height, visible: geo.containerSize.height)
            } action: { _, new in
                scroll = new
            }
            .mask { edgeFade(enabled: scrolls) }
            .onChange(of: cursor) { _, id in
                guard keyboardMode, scrolls, let id else { return }
                withMotion(.settle, reduceMotion: reduceMotion) { proxy.scrollTo(id) }
            }
            .onAppear {
                if scrolls { proxy.scrollTo(items[content.checkedIndex].id, anchor: .center) }
            }
        }
        .padding(.top, PlaysOnListFX.paddingTop)
        .padding(.bottom, PlaysOnListFX.paddingBottom)
        // Same tracks as the row: the list spans name → chip and ends on the chip's trailing edge,
        // leaving the volume column (which stays put while the list is open) clear.
        .padding(.trailing, ColumnTrack.volumeGap + ColumnTrack.volume)
        .focusable()
        .focused($listFocused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down, action: handleKey)
        .onAppear(perform: opened)
        .background(PlaysOnWindowReader(host: host))
        .onChange(of: items.map(\.id)) { old, new in devicesChanged(from: old, to: new, items: items) }
        .onChange(of: items.filter { !$0.isAvailable }.map(\.id)) { old, new in
            // The chosen device went away (or came back) while the list is open.
            for id in Set(new).subtracting(old) { if let i = items.first(where: { $0.id == id }) { announce("\(i.device.name) disconnected.") } }
            for id in Set(old).subtracting(new) { if let i = items.first(where: { $0.id == id }) { announce("\(i.device.name) connected.") } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(appName) plays on")
    }

    // MARK: Layout

    private func list(_ items: [PlaysOnItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 && items[index - 1].group != item.group {
                    separator(between: items[index - 1].group, and: item.group)
                }
                PlaysOnPickerItem(
                    item: item,
                    isChecked: (committed ?? items.first(where: \.isChecked)?.id) == item.id,
                    isHighlighted: isHighlighted(item.id),
                    showsFocusRing: (keyboardMode || simulatedCursor != nil) && currentCursor == item.id,
                    entranceDelay: PlaysOnPickerTiming.itemDelay(index: index, reduceMotion: reduceMotion),
                    isArrival: initialIDs.map { !$0.contains(item.id) } ?? false,
                    appIsPlaying: appIsPlaying,
                    onHover: { inside in hover(item, inside: inside) },
                    onPick: { pick(item) })
                .id(item.id)
                .accessibilityFocused($accessibilityFocus, equals: item.id)
                .transition(.asymmetric(insertion: .identity,
                                        removal: .opacity.animation(.easeOut(duration: PlaysOnPickerTiming.itemsOut))))
            }
        }
        // Devices arriving or leaving open/close their slot with the settle spring.
        .animation(Motion.settle.resolved(reduceMotion: reduceMotion), value: items.map(\.id))
    }

    /// Same as Mac is set apart by space; virtual devices by space and a quiet hairline.
    @ViewBuilder private func separator(between a: PlaysOnItem.Group, and b: PlaysOnItem.Group) -> some View {
        if b == .secondary {
            Rectangle()
                .fill(Color.primary.opacity(PlaysOnListFX.dividerOpacity))
                .frame(height: 0.5)
                .padding(.leading, AppRowMetrics.secondLineInset)
                .padding(.trailing, Spacing.xs)
                .padding(.vertical, PlaysOnListFX.groupGap)
                .accessibilityHidden(true)
        } else {
            Color.clear.frame(height: PlaysOnListFX.followGap).accessibilityHidden(true)
        }
    }

    private func separatorHeight(_ items: [PlaysOnItem]) -> CGFloat {
        var h: CGFloat = 0
        for i in items.indices.dropFirst() where items[i - 1].group != items[i].group {
            h += items[i].group == .secondary ? 2 * PlaysOnListFX.groupGap + 0.5 : PlaysOnListFX.followGap
        }
        return h
    }

    private func height(of items: [PlaysOnItem]) -> CGFloat {
        let full = CGFloat(items.count) * PlaysOnItemFX.height + separatorHeight(items)
        guard items.count > PlaysOnListFX.scrollsAfter else { return full }
        return CGFloat(PlaysOnListFX.maxVisibleRows) * PlaysOnItemFX.height + PlaysOnListFX.followGap
    }

    /// Soft fade on each edge that has more to scroll to.
    @ViewBuilder private func edgeFade(enabled: Bool) -> some View {
        let fade = PlaysOnListFX.edgeFade
        let top = enabled && scroll.offset > 1
        let bottom = enabled && scroll.offset < scroll.content - scroll.visible - 1
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(top ? 0 : 1), .black], startPoint: .top, endPoint: .bottom).frame(height: fade)
            Color.black
            LinearGradient(colors: [.black, .black.opacity(bottom ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(height: fade)
        }
        .animation(Motion.fade.animation, value: top)
        .animation(Motion.fade.animation, value: bottom)
    }

    // MARK: Highlight

    private var currentCursor: String? { simulatedCursor ?? cursor }

    private func isHighlighted(_ id: String) -> Bool {
        hoverID == id || ((keyboardMode || simulatedCursor != nil) && currentCursor == id)
    }

    private func hover(_ item: PlaysOnItem, inside: Bool) {
        if inside {
            hoverID = item.id
            guard item.isAvailable else { return }
            cursor = item.id
            keyboardMode = false
            warm(item)
        } else if hoverID == item.id {
            hoverID = nil
        }
    }

    // MARK: Events

    private func opened() {
        let items = content.items
        initialIDs = Set(items.map(\.id))
        let checked = items[content.checkedIndex]
        cursor = checked.id
        // Opened from the keyboard (Return/Space/→ on the chip): show the cursor at once.
        keyboardMode = NSApp.currentEvent?.type == .keyDown
        listFocused = true
        accessibilityFocus = checked.id
        warm(checked)
    }

    private func warm(_ item: PlaysOnItem) {
        guard !prepared.contains(item.device.id) else { return }
        prepared.insert(item.device.id)
        cues.prepare(item.device)
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let content = content
        let items = content.items
        guard committed == nil else { return .handled }
        let i = items.firstIndex { $0.id == cursor } ?? content.checkedIndex
        switch press.key {
        case .downArrow: move(to: keyboardMode ? content.index(after: i, step: 1) : i, in: items)
        case .upArrow: move(to: keyboardMode ? content.index(after: i, step: -1) : i, in: items)
        case .home: move(to: content.firstAvailable, in: items)
        case .end: move(to: content.lastAvailable, in: items)
        case .return, .space: pick(items[i], byKeyboard: true)
        case .escape, .leftArrow: finish(PlaysOnPickerResult(choice: nil, returnsFocus: true))
        default: return .ignored
        }
        return .handled
    }

    private func move(to index: Int, in items: [PlaysOnItem]) {
        keyboardMode = true
        hoverID = nil
        cursor = items[index].id
        accessibilityFocus = items[index].id
        warm(items[index])
    }

    private func pick(_ item: PlaysOnItem, byKeyboard: Bool = false) {
        guard item.isAvailable, committed == nil else { return }
        if item.isChecked {
            // Choosing what is already chosen: nothing changes, the list just closes.
            finish(PlaysOnPickerResult(choice: nil, returnsFocus: byKeyboard))
            return
        }
        withMotion(.snap, reduceMotion: reduceMotion) { committed = item.id }
        let choice = item.playsOn
        let landing = item.isSameAsMac ? nil : item.device
        let landingDelay = PlaysOnPickerTiming.landingDelay(isLive: rowIsLive, reduceMotion: reduceMotion)
        let cues = cues
        let finish = onFinish
        let host = host
        // Unstructured on purpose: the list is gone by the arrival frame, the chime is not.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(PlaysOnPickerTiming.commitHold))
            if !byKeyboard { host.clearFocus() }
            finish(PlaysOnPickerResult(choice: choice, returnsFocus: byKeyboard))
            guard let landing else { return }
            if landingDelay > 0 { try? await Task.sleep(for: .seconds(landingDelay)) }
            cues.land(landing)
        }
    }

    private func finish(_ result: PlaysOnPickerResult) {
        listFocused = false
        if !result.returnsFocus { host.clearFocus() }
        onFinish(result)
    }

    private func devicesChanged(from old: [String], to new: [String], items: [PlaysOnItem]) {
        for id in Set(new).subtracting(old) {
            if let item = items.first(where: { $0.id == id }) { announce("\(item.device.name) connected.") }
        }
        let gone = Set(old).subtracting(new)
        for id in gone where id != PlaysOnItem.sameAsMacID {
            let name = devices.first { $0.id == id }?.name ?? "A device"
            announce("\(name) disconnected.")
        }
        // The cursor never rests on something that left.
        if let c = cursor, gone.contains(c) {
            let content = content
            cursor = content.items[content.checkedIndex].id
        }
    }

    private func announce(_ text: String) {
        AccessibilityAnnouncer.announce(text)
    }
}

/// What the picker hands back. `choice == nil`: closed without a change.
struct PlaysOnPickerResult: Equatable {
    var choice: PlaysOn?
    /// Closed from the keyboard: focus goes back to the row's chip.
    var returnsFocus: Bool
}

extension View {
    /// The open row and its list read as one object that grew in place: one quiet tray behind both.
    func playsOnTray(isOpen: Bool) -> some View {
        background {
            Radius.shape(Radius.row)
                .fill(isOpen ? AppRowPalette.hover : .clear)
                .animation(Motion.fade.animation, value: isOpen)
        }
    }
}

/// The window hosting the list, so a pointer pick can leave nothing focused. Without this, SwiftUI
/// hands focus to the next chip in the panel when the list leaves and draws its ring, as if the
/// user had tabbed there (critique round 2).
@MainActor final class PlaysOnHostWindow {
    weak var window: NSWindow?

    func clearFocus() {
        window?.makeFirstResponder(nil)
        // Again after the list has left the view tree, in case focus was reassigned on removal.
        DispatchQueue.main.async { [weak window] in window?.makeFirstResponder(nil) }
    }
}

private struct PlaysOnWindowReader: NSViewRepresentable {
    let host: PlaysOnHostWindow
    func makeNSView(context: Context) -> NSView { Reader(host: host) }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Reader: NSView {
        let host: PlaysOnHostWindow
        init(host: PlaysOnHostWindow) { self.host = host; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() { host.window = window }
    }
}

struct PlaysOnScrollState: Equatable {
    var offset: CGFloat = 0
    var content: CGFloat = 0
    var visible: CGFloat = 0
}

// MARK: - Open / fold

/// The list unrolls from under the row and folds back into it: a top-anchored reveal mask on the
/// settle spring, items fading on the way out. Reduce Motion: a plain crossfade.
struct PlaysOnRevealTransition: Transition {
    var reduceMotion: Bool

    func body(content: Content, phase: TransitionPhase) -> some View {
        if reduceMotion {
            content.opacity(phase.isIdentity ? 1 : 0)
        } else {
            content
                .mask(alignment: .top) {
                    Rectangle().scaleEffect(x: 1, y: phase.isIdentity ? 1 : 0.001, anchor: .top)
                }
                .animation(.easeOut(duration: PlaysOnPickerTiming.itemsOut)) { $0.opacity(phase == .didDisappear ? 0 : 1) }
        }
    }
}

extension View {
    /// Insert / remove the picker with the unroll / fold (call inside `withMotion(.settle)`).
    func playsOnReveal(reduceMotion: Bool) -> some View {
        transition(PlaysOnRevealTransition(reduceMotion: reduceMotion))
    }
}
