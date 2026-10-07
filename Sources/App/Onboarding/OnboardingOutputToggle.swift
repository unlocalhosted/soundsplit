import SwiftUI

/// The only choice macOS gives: one output for everything, Mac *or* headphones. A large two-way
/// switch in the shape of the system output picker, so the limitation is the thing you touch.
///
/// States: rest · hover (the other side brightens) · pressed (thumb .97, snap) · focused (system
/// focus ring; ← → flip, Space/Return flips) · selected (thumb under the chosen side, `snap`) ·
/// disabled side (no headphones: dimmed, "Connect headphones" help) · Reduce Motion (the thumb
/// crossfades instead of sliding). VoiceOver reads it as a two-option picker, "Plays on".
struct OnboardingOutputToggle: View {
    let side: OnboardingSide
    let macName: String
    let macIcon: Icon
    /// Nil when no headphones are connected: that side is disabled.
    let headphonesName: String?
    let onFlip: (OnboardingSide) -> Void

    @Environment(\.resolvedReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var hovered: OnboardingSide?
    @GestureState private var pressed = false

    private enum Metrics {
        static let size = CGSize(width: 320, height: 48)
        static let inset: CGFloat = 4
    }

    var body: some View {
        let half = Metrics.size.width / 2
        ZStack(alignment: .leading) {
            Capsule()
                .fill(.thinMaterial)
                .overlay(Capsule().strokeBorder(StagePalette.cardRim, lineWidth: 0.5))
            Capsule()
                .fill(Color.accentColor)
                .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                .frame(width: half - Metrics.inset * 2, height: Metrics.size.height - Metrics.inset * 2)
                .scaleEffect(pressed && !reduceMotion ? Motion.pressScale : 1)
                .offset(x: Metrics.inset + (side == .headphones ? half : 0))
                // Reduce Motion: the thumb doesn't travel; it crossfades from one side to the other.
                .id(reduceMotion ? "thumb-\(side)" : "thumb")
                .transition(.opacity)
                .animation(reduceMotion ? Motion.fade.animation : Motion.snap.animation, value: side)
                .animation(Motion.snap.animation, value: pressed)
            HStack(spacing: 0) {
                segment(.mac, title: macName, symbol: macIcon == .deviceBuiltin ? "laptopcomputer" : "desktopcomputer")
                segment(.headphones, title: headphonesName ?? "Headphones", symbol: "headphones")
                    .opacity(headphonesName == nil ? 0.4 : 1)
                    .help(headphonesName == nil ? "Connect headphones" : "")
            }
        }
        .frame(width: Metrics.size.width, height: Metrics.size.height)
        .contentShape(Capsule())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($pressed) { _, state, _ in state = true }
            .onEnded { value in
                let tapped: OnboardingSide = value.location.x < half ? .mac : .headphones
                flip(tapped == side ? (side == .mac ? .headphones : .mac) : tapped)
            })
        .onContinuousHover { phase in
            if case let .active(p) = phase { hovered = p.x < half ? .mac : .headphones } else { hovered = nil }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled(false)
        .onKeyPress(.leftArrow) { flip(.mac); return .handled }
        .onKeyPress(.rightArrow) { flip(.headphones); return .handled }
        .onKeyPress(.space) { flip(side == .mac ? .headphones : .mac); return .handled }
        .accessibilityRepresentation {
            Picker("Plays on", selection: Binding(get: { side }, set: { flip($0) })) {
                Text(macName).tag(OnboardingSide.mac)
                Text(headphonesName ?? "Headphones (not connected)").tag(OnboardingSide.headphones)
            }
            .pickerStyle(.segmented)
        }
    }

    private func segment(_ which: OnboardingSide, title: String, symbol: String) -> some View {
        let selected = which == side
        return HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(title)
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(selected ? Color.white : (hovered == which ? Color.primary : Color.secondary))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Motion.fade.animation, value: selected)
        .animation(Motion.fade.animation, value: hovered)
    }

    private func flip(_ to: OnboardingSide) {
        guard to != side, to == .mac || headphonesName != nil else { return }
        onFlip(to)
    }
}
