import SwiftUI

struct MicrophonePanel: View {
    @ObservedObject var check: MicrophoneCheck
    let busy: Bool
    let selected: InputDevice?
    let muted: Bool

    private var status: String {
        guard selected != nil else { return "Choose an available input." }
        if busy { return "Dictation in progress" }
        if muted { return "Unmute this input to test it." }
        switch check.state {
        case .idle: return "Speak for five seconds. Audio stays on this Mac."
        case .starting: return "Waiting for microphone…"
        case .listening: return check.detected ? "Sound detected · Listening…" : "Speak now…"
        case .detected: return "Sound detected"
        case .quiet: return "No clear signal. Check mute and input volume."
        case .denied: return "Microphone access is off."
        case .changed: return "Input changed. Test again."
        case .failed: return "Couldn’t read this input."
        }
    }

    private var signal: Bool { check.detected || check.state == .detected }

    var body: some View {
        HStack(spacing: 14) {
            Button {
                if check.running { check.cancel() }
                else if let selected {
                    check.start(selected: MacInput(uid: selected.uid, name: selected.name))
                }
            } label: {
                Label(check.running ? "Stop" : "Test mic", systemImage: check.running ? "stop.fill" : "waveform")
                    .frame(width: 104)
            }
            .disabled(!check.running && (selected == nil || muted || busy))
            .help(check.running ? "Stop the microphone test" : "Check the selected input without saving audio.")
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) {
                    if signal && !busy && !muted {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.connected)
                    }
                    Text(status).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                    if check.state == .denied {
                        Button("Permissions") {
                            Service.settings("com.apple.preference.security?Privacy_Microphone")
                        }.buttonStyle(.link).fixedSize()
                    }
                }.font(.callout)
                HStack(spacing: 3) {
                    ForEach(0..<38, id: \.self) { index in
                        Capsule().fill(
                            check.level * 38 > Double(index)
                                ? (signal ? Color.connected : Color.accentColor)
                                : Color.secondary.opacity(0.24))
                    }
                }
                .frame(height: 7)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Input level")
                .accessibilityValue(check.running ? "\(Int(check.level * 100)) percent" : "Off")
            }
        }
    }
}
