import SwiftUI

struct RouteVolumeControl: View {
    let appName: String
    @Binding var volume: Float
    @State private var percentage: Int

    init(appName: String, volume: Binding<Float>) {
        self.appName = appName
        _volume = volume
        _percentage = State(initialValue: Int((volume.wrappedValue * 100).rounded()))
    }

    var body: some View {
        HStack {
            Text("Volume")
            Slider(value: $volume, in: 0...1, step: 0.01)
                .accessibilityLabel("\(appName) routed volume")
                .accessibilityValue("\(percentage) percent")
            TextField("Percent", value: $percentage, format: .number.grouping(.never))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 52)
                .accessibilityLabel("\(appName) volume percentage")
                .help("Enter 0–100. Zero mutes this app while its route is on.")
            Text("%")
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .onChange(of: percentage) { _, value in
            let clamped = min(100, max(0, value))
            percentage = clamped
            let newVolume = Float(clamped) / 100
            if volume != newVolume { volume = newVolume }
        }
        .onChange(of: volume) { _, value in
            percentage = Int((value * 100).rounded())
        }
    }
}
