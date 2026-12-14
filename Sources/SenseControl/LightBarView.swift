import SwiftUI

private extension Color {
    init(light: SIMD3<Float>) {
        self.init(.sRGB, red: Double(light.x), green: Double(light.y), blue: Double(light.z))
    }
}

struct LightBarOptions: View {
    @ObservedObject var lightBar: ControllerLight

    var body: some View {
        SettingsTile(title: "Light bar", symbol: "light.strip.2") {
            Picker("Light mode", selection: $lightBar.mode) {
                ForEach(LightMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
            }.labelsHidden().pickerStyle(.segmented)
                .help("Rainbow cycles while idle. Dictation and confirmed Meet microphone states take priority.")
            if lightBar.mode == .system {
                Text("Use the controller’s original light color.")
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 10) {
                    Text("Brightness")
                    Slider(value: $lightBar.brightness, in: 0.1...1, step: 0.05)
                        .accessibilityLabel("Light bar brightness")
                    Text(lightBar.brightness, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit().frame(width: 40, alignment: .trailing)
                }
                Grid(alignment: .leading, horizontalSpacing: 26, verticalSpacing: 9) {
                    GridRow {
                        legend(.idle, lightBar.mode == .rainbow ? "Idle rainbow" : "Idle")
                        legend(.listening, "Listening / mic on")
                    }
                    GridRow {
                        legend(.finishing, "Processing")
                        legend(.muted, "Meet muted")
                    }
                }
            }
            Spacer(minLength: 0)
            Divider()
            HStack(spacing: 8) {
                let tint = (lightBar.color ?? lightBar.originalColor).map(Color.init(light:)) ?? .secondary.opacity(0.16)
                Capsule().fill(tint).frame(width: 34, height: 6)
                    .shadow(color: tint.opacity(0.5), radius: 4).accessibilityHidden(true)
                Text(lightBar.status).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button(lightBar.testing ? "Stop test" : "Test light") { lightBar.toggleTest() }
                    .disabled(!lightBar.canTest).help(testHint)
            }.frame(minHeight: 24)
        }
        .font(.callout)
    }

    private var testHint: String {
        if lightBar.testing { return "Restores color automatically" }
        switch lightBar.availability {
        case .ready: return lightBar.canTest ? "8 seconds · Light only" : "Available when idle"
        case .paused: return "Enable controls to test"
        case .disconnected: return "Connect a DualSense"
        case .unsupported: return "No light control on this device"
        }
    }

    private func legend(_ signal: LightSignal, _ label: String) -> some View {
        HStack(spacing: 7) {
            if signal == .idle && lightBar.mode == .rainbow {
                Circle().fill(LinearGradient(colors: [.blue, .purple, .pink, .orange],
                    startPoint: .leading, endPoint: .trailing)).frame(width: 10, height: 10)
            } else {
                Circle().fill(Color(light: signal.rgb)).frame(width: 10, height: 10)
            }
            Text(label)
        }
    }
}
