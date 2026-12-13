import SwiftUI

struct MicrophonePanel: View {
    @ObservedObject var check: MicrophoneCheck
    let busy: Bool

    private var status: String {
        guard check.input != nil else { return "Connect a microphone." }
        if busy { return "ChatGPT dictation in progress" }
        switch check.state {
        case .idle: return "5-second test · Audio stays on Mac"
        case .starting: return "Waiting for microphone…"
        case .listening: return check.detected ? "Sound detected · Listening…" : "Speak now…"
        case .detected: return "Sound detected"
        case .quiet: return "No clear signal. Check mute."
        case .denied: return "Microphone access is off."
        case .changed: return "Input changed. Test again."
        case .failed: return "Couldn’t read this input."
        }
    }

    private var signal: Bool { check.detected || check.state == .detected }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Mac default input", systemImage: "mic.fill")
                    .font(.headline)
                Spacer()
                Button {
                    if check.running { check.cancel() } else { check.start() }
                } label: {
                    Label(
                        check.running ? "Stop" : "Test mic",
                        systemImage: check.running ? "stop.fill" : "waveform"
                    )
                    .frame(minWidth: 76)
                }
                .disabled(check.input == nil || busy)
                .help(
                    check.running
                        ? "Stop the microphone test"
                        : "Measure the default input for five seconds. No audio is saved or sent.")
            }
            Text(check.input?.name ?? "No input device")
                .font(.system(size: 15, weight: .medium))
                .lineLimit(1).truncationMode(.middle)
                .help(check.input?.name ?? "No input device")
                .accessibilityLabel("Default input, " + (check.input?.name ?? "No input device"))
            HStack(spacing: 3) {
                ForEach(0..<28, id: \.self) { index in
                    Capsule()
                        .fill(
                            check.level * 28 > Double(index)
                                ? (signal ? Color.connected : Color.accentColor)
                                : Color.secondary.opacity(0.24))
                }
            }
            .frame(height: 7)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Input level")
            .accessibilityValue(check.running ? "\(Int(check.level * 100)) percent" : "Off")
            HStack(spacing: 5) {
                if signal && !busy {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.connected)
                }
                Text(status).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.88)
                Spacer(minLength: 0)
                if !check.running {
                    let denied = check.state == .denied && check.input != nil
                    Button(denied ? "Permissions" : "Sound") {
                        Service.settings(
                            denied
                                ? "com.apple.preference.security?Privacy_Microphone"
                                : "com.apple.Sound-Settings.extension")
                    }.buttonStyle(.link).fixedSize()
                        .help(
                            denied
                                ? "Open Microphone privacy settings"
                                : "Choose a default input in Sound settings")
                }
            }.font(.callout)
        }
        .onAppear { check.refresh() }
        .onDisappear { check.cancel() }
    }
}
