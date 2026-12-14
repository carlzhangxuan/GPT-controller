import SwiftUI

private extension Color {
    init(light: SIMD3<Float>) {
        self.init(.sRGB, red: Double(light.x), green: Double(light.y), blue: Double(light.z))
    }
}

struct LightBarButton: View {
    @ObservedObject var lightBar: ControllerLight
    @State private var showing = false

    var body: some View {
        Button {
            showing.toggle()
        } label: {
            HStack(spacing: 6) {
                Capsule()
                    .fill(lightBar.color.map(Color.init(light:)) ?? Color.secondary.opacity(0.36))
                    .frame(width: 17, height: 6)
                    .shadow(color: (lightBar.color.map(Color.init(light:)) ?? .clear).opacity(0.65), radius: 3)
                Text("Light bar")
                Image(systemName: "chevron.down").font(.caption2)
            }.fixedSize()
        }
        .font(.callout).buttonStyle(.plain)
        .accessibilityLabel("Light bar")
        .accessibilityValue(lightBar.status)
        .help("Light bar · " + lightBar.status)
        .popover(isPresented: $showing) { LightBarOptions(lightBar: lightBar) }
    }
}

struct LightBarOptions: View {
    @ObservedObject var lightBar: ControllerLight

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Light bar", systemImage: "light.strip.2").font(.headline)
                Spacer()
                Text(lightBar.status).foregroundStyle(.secondary).font(.callout)
            }
            ZStack {
                let tint = lightBar.color.map(Color.init(light:)) ?? .secondary.opacity(0.16)
                Capsule().fill(tint).frame(height: 12).blur(radius: 9).opacity(0.56)
                Capsule().fill(tint).frame(height: 6)
            }.frame(height: 16).accessibilityHidden(true)
            Picker("Light mode", selection: $lightBar.mode) {
                ForEach(LightMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
            }.labelsHidden().pickerStyle(.segmented)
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
                Text(lightBar.mode == .rainbow
                    ? "Colors cycle while idle. Voice and Meet states take priority."
                    : "Meet colors appear only when the microphone state is verified.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Button(lightBar.testing ? "Stop test" : "Test light") { lightBar.toggleTest() }
                    .disabled(!lightBar.canTest)
                Spacer()
                Text(testHint).font(.caption).foregroundStyle(.secondary)
            }
        }
        .font(.callout).padding(18).frame(width: 336)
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
