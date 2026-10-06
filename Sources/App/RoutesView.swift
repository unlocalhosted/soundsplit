import SwiftUI

struct RoutesView: View {
    @Bindable var store: RouteStore
    @State private var selectedApp = ""
    @State private var selectedOutput = ""
    @State private var selectionNotice: String?

    var body: some View {
        Form {
            Section {
                Text("Choose where each app plays.").font(.headline)
                Text("Other apps keep using \(store.defaultOutputName). SoundSplit keeps running when this window closes.")
                    .foregroundStyle(.secondary)
                if store.routes.isEmpty {
                    Text("Select an app and output below to create your first route.")
                        .foregroundStyle(.secondary)
                }
                DisclosureGroup("First-time audio setup") {
                    Text("Allow SoundSplit under System Audio Recording Only in Privacy & Security. If it isn’t listed, use + to add this app. Relaunch after granting access.")
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Open audio permissions") { openAudioPermissions() }
                        Button("Show app in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                    }
                }
            }
            if !store.routes.isEmpty {
                Section("App routes") {
                    ForEach(store.routes) { route in RouteRow(route: route, store: store) }
                }
            }
            Section("Add a route") {
                Picker("App", selection: $selectedApp) {
                    Text("Choose a running app").tag("")
                    ForEach(availableApps) { app in Text(app.name).tag(app.id) }
                }
                Text("Open any missing app, then refresh the list.")
                    .foregroundStyle(.secondary)
                Picker("Play through", selection: $selectedOutput) {
                    Text("Choose an output").tag("")
                    Text("System default (\(store.defaultOutputName))").tag(AudioRoute.systemDefaultOutputUID)
                    ForEach(store.devices) { device in Text(device.name).tag(device.uid) }
                }
                Text("Connect any missing headphones or speakers, then refresh the list.")
                    .foregroundStyle(.secondary)
                Button("Add route") { addRoute() }
                    .disabled(!canAdd)
                if let selectionNotice { Text(selectionNotice).foregroundStyle(.secondary) }
                Text("Choose System default to adjust only an app’s volume. Turn on its route to apply changes; pausing restores normal audio.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Open at login", isOn: $store.launchAtLogin)
                    .onChange(of: store.launchAtLogin) { _, value in store.setLaunchAtLogin(value) }
                if let notice = store.notice { Text(notice).foregroundStyle(.secondary).textSelection(.enabled) }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 520, idealWidth: 560, minHeight: 520)
        .toolbar {
            Button("Pause all", systemImage: "pause.fill") { store.pauseAll() }
                .disabled(store.allPaused)
            Button("Refresh", systemImage: "arrow.clockwise") { store.refreshCatalog() }
        }
        .onChange(of: store.apps) { _, _ in
            if !selectedApp.isEmpty && !availableApps.contains(where: { $0.id == selectedApp }) {
                selectedApp = ""
                selectionNotice = "That app closed. Open it to select it again."
            }
        }
        .onChange(of: store.devices) { _, devices in
            if !selectedOutput.isEmpty && selectedOutput != AudioRoute.systemDefaultOutputUID
                && !devices.contains(where: { $0.uid == selectedOutput }) {
                selectedOutput = ""
                selectionNotice = "That output disconnected. Connect it to select it again."
            }
        }
        .onChange(of: selectedApp) { _, value in if !value.isEmpty { selectionNotice = nil } }
        .onChange(of: selectedOutput) { _, value in if !value.isEmpty { selectionNotice = nil } }
    }

    private var availableApps: [AppChoice] {
        store.apps.filter { app in !store.routes.contains(where: { $0.appBundleID == app.id }) }
    }

    private var canAdd: Bool {
        availableApps.contains(where: { $0.id == selectedApp })
            && (selectedOutput == AudioRoute.systemDefaultOutputUID
                ? !store.devices.isEmpty : store.devices.contains(where: { $0.uid == selectedOutput }))
    }

    private func addRoute() {
        guard let app = store.apps.first(where: { $0.id == selectedApp }) else { return }
        store.add(app: app, outputUID: selectedOutput)
        selectedApp = ""
        selectedOutput = ""
        selectionNotice = nil
    }

    private func openAudioPermissions() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
    }
}
