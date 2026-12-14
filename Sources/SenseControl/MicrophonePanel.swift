import SwiftUI

struct MicrophonePanel: View {
    @ObservedObject var check: MicrophoneCheck
    @ObservedObject var monitor: SoundMonitor
    let busy: Bool
    let selected: InputDevice?
    let muted: Bool
    let outputRunning: Bool

    private var status: String {
        if monitor.running {
            if muted { return "Device muted. Monitoring stays on until stopped." }
            if monitor.state == .starting { return "Waiting for microphone…" }
            return busy ? "Dictation in progress · Monitoring local input." : "Local mic only · Stays on across profiles until stopped."
        }
        guard selected != nil else { return "Choose an available input." }
        if muted { return "Unmute this input to test it." }
        if monitor.state == .failed { return "Monitor stopped. Check the input and try again." }
        if monitor.state == .denied { return "Microphone access is off." }
        if busy { return "Dictation in progress · Start monitoring for local levels." }
        switch check.state {
        case .idle: return "Test for 5 seconds or monitor across profiles until stopped."
        case .starting: return "Waiting for microphone…"
        case .listening: return check.detected ? "Sound detected · Listening…" : "Speak now…"
        case .detected: return "Sound detected"
        case .quiet: return "No clear signal. Check mute and input volume."
        case .denied: return "Microphone access is off."
        case .changed: return "Input changed. Test again."
        case .failed: return "Couldn’t read this input."
        }
    }

    private var title: String {
        if muted { return "Muted" }
        if monitor.state == .live { return "Live" }
        if monitor.running || check.state == .starting { return "Starting" }
        return check.running ? "Testing" : "Off"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 10) {
                Button {
                    if monitor.running { monitor.stop() }
                    else if let selected {
                        check.clearResult()
                        monitor.start(MacInput(uid: selected.uid, name: selected.displayName))
                    }
                } label: {
                    Label(monitor.running ? "Stop monitor" : "Monitor mic",
                          systemImage: monitor.running ? "stop.fill" : "mic.fill").frame(width: 110)
                }
                .buttonStyle(.borderedProminent)
                .tint(monitor.running ? .red : .accentColor)
                .disabled(!monitor.running && (selected == nil || check.running || muted || outputRunning))
                .help("Monitor this microphone until stopped, even when the window closes. No audio is saved.")
                Button {
                    if check.running { check.cancel() }
                    else if let selected {
                        monitor.stop()
                        check.start(selected: MacInput(uid: selected.uid, name: selected.name))
                    }
                } label: {
                    Label(check.running ? "Stop test" : "Test mic", systemImage: check.running ? "stop.fill" : "waveform")
                        .frame(width: 110)
                }.disabled(!check.running && (monitor.running || outputRunning || selected == nil || muted || busy))
            }.frame(height: 72)
            VStack(alignment: .leading, spacing: 5) {
                SoundMeterView(reading: monitor.running ? monitor.reading : check.reading,
                               title: title, active: monitor.state == .live || check.running)
                HStack(spacing: 5) {
                    if check.detected && !busy && !muted {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.connected)
                    }
                    Text(status).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                    if check.state == .denied || monitor.state == .denied {
                        Button("Permissions") {
                            Service.settings("com.apple.preference.security?Privacy_Microphone")
                        }.buttonStyle(.link).fixedSize()
                    }
                }.font(.callout)
            }
        }
    }
}
