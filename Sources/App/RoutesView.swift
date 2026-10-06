import SwiftUI

struct RoutesView: View {
    @Bindable var store: RouteStore
    @State private var selectedApp = ""
    @State private var selectedOutput = AudioRoute.systemDefaultOutputUID

    var body: some View {
        Form {
            Section {
                Text("Choose where each app plays.").font(.headline)
                Text("Other apps keep using \(store.defaultOutputName). SplitSound keeps running when this window closes.")
                    .foregroundStyle(.secondary)
                DisclosureGroup("First-time audio setup") {
                    Text("Allow SplitSound under System Audio Recording Only in Privacy & Security. If it isn’t listed, use + to add this app. Relaunch after granting access.")
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Open audio permissions") { openAudioPermissions() }
                        Button("Show app in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                    }
                }
            }
            Section("App routes") {
                if store.routes.isEmpty {
                    ContentUnavailableView("No routes yet", systemImage: "speaker.wave.2",
                        description: Text("Open an app, then add it below."))
                }
                ForEach(store.routes) { route in RouteRow(route: route, store: store) }
            }
            Section("Add a route") {
                Picker("App", selection: $selectedApp) {
                    Text("Choose a running app").tag("")
                    ForEach(availableApps) { app in Text(app.name).tag(app.id) }
                }
                Picker("Play through", selection: $selectedOutput) {
                    Text("System default (\(store.defaultOutputName))").tag(AudioRoute.systemDefaultOutputUID)
                    ForEach(store.devices) { device in Text(device.name).tag(device.uid) }
                }
                Button("Add route") { addRoute() }
                    .disabled(selectedApp.isEmpty || selectedOutput.isEmpty)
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
    }

    private var availableApps: [AppChoice] {
        store.apps.filter { app in !store.routes.contains(where: { $0.appBundleID == app.id }) }
    }

    private func addRoute() {
        guard let app = store.apps.first(where: { $0.id == selectedApp }) else { return }
        store.add(app: app, outputUID: selectedOutput)
        selectedApp = ""
    }

    private func openAudioPermissions() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
    }
}
