import SwiftUI

struct RouteRow: View {
    let route: AudioRoute
    @Bindable var store: RouteStore
    @State private var draft: AudioRoute

    init(route: AudioRoute, store: RouteStore) {
        self.route = route
        self.store = store
        _draft = State(initialValue: route)
    }

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Label(route.appName, systemImage: "app")
                    .font(.headline)
                Spacer()
                Toggle("Route \(route.appName)", isOn: $draft.enabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                Button("Remove \(route.appName) route", systemImage: "trash") { store.remove(route.id) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
            Picker("Play through", selection: $draft.outputUID) {
                Text("System default (\(store.defaultOutputName))").tag(AudioRoute.systemDefaultOutputUID)
                ForEach(store.devices) { device in
                    Text(device.name).tag(device.uid)
                }
                if draft.outputUID != AudioRoute.systemDefaultOutputUID && !store.devices.contains(where: { $0.uid == draft.outputUID }) {
                    Text("\(draft.outputName) (disconnected)").tag(draft.outputUID)
                }
            }
            RouteVolumeControl(appName: route.appName, volume: $draft.volume)
            if let message = store.message(for: route) {
                Text(message).foregroundStyle(.secondary).textSelection(.enabled)
                if needsRecovery {
                    HStack {
                        if !store.startingIDs.contains(route.id) { Button("Retry") { store.retry(route.id) } }
                        Button("Audio permissions") { openPermissions() }
                    }
                }
            } else {
                Label(statusText, systemImage: draft.enabled ? "speaker.wave.2" : "pause.circle")
                    .foregroundStyle(.secondary)
                if state.isPermissionRelated {
                    Button("Audio access…") { openPermissions() }
                        .help("Allow SoundSplit under System Audio Recording Only in Privacy & Security. If absent, use + to add SoundSplit.app.")
                }
            }
        }
        .onChange(of: draft) { _, value in
            var updated = value
            if value.outputUID == AudioRoute.systemDefaultOutputUID { updated.outputName = "System default" }
            else if let device = store.devices.first(where: { $0.uid == value.outputUID }) { updated.outputName = device.name }
            store.update(updated)
        }
        .onChange(of: route) { _, value in
            if draft != value { draft = value }
        }
    }

    private var state: RouteState { store.state(for: route) }

    private var needsRecovery: Bool {
        if case .error = state { return true }
        return state == .permissionPending
    }

    private var statusText: String {
        let outputName = route.outputUID == AudioRoute.systemDefaultOutputUID ? store.defaultOutputName : route.outputName
        switch state {
        case .starting: return "Starting route…"
        case .live: return "Audio received · playing through \(outputName)"
        case .ready: return "Ready · waiting for \(route.appName) audio"
        default: return "Paused · using system output"
        }
    }

    private func openPermissions() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(url)
    }
}
