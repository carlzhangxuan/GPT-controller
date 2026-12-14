import CoreAudio
import SwiftUI

struct SoundCard: View {
    @ObservedObject var service: Service

    var body: some View {
        Card {
            HStack {
                Label("Microphone & Output", systemImage: "waveform").font(.title2.weight(.semibold))
                Spacer()
                if service.prefs.application == .googleMeet && service.prefs.enabled && service.tab == 0 {
                    Text(service.meetLink.micLabel).foregroundStyle(.secondary).font(.callout)
                } else if service.phase != .idle {
                    Label("Dictation in progress", systemImage: "waveform").foregroundStyle(.secondary)
                }
            }
            AudioDeviceControls(check: service.microphone, outputCheck: service.outputCheck,
                                monitor: service.monitor, busy: service.phase != .idle)
        }
    }
}

extension MeetLink {
    var micLabel: String {
        guard let current, current.identity == bound else { return "Meet mic unverified" }
        switch current.stage {
        case .preview: return "Meet preview · Not in call"
        case .unavailable: return "Meet mic unverified"
        case .ready, .captionsOff, .captionsUnknown:
            guard let on = current.microphoneOn else { return "Meet mic unverified" }
            return on ? "Meet mic on" : "Meet muted"
        }
    }
}

struct AudioDeviceControls: View {
    @ObservedObject var check: MicrophoneCheck
    @ObservedObject var outputCheck: OutputCheck
    @ObservedObject var monitor: SoundMonitor
    let busy: Bool

    @State private var inputs = SoundSelection<InputPort>()
    @State private var outputs = SoundSelection<OutputPort>()
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private var testing: Bool { check.running || outputCheck.running }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            SoundRow(title: "Input", symbol: "mic.fill", selection: $inputs, locked: busy || testing, pinned: monitor.running)
            MicrophonePanel(check: check, monitor: monitor, busy: busy, selected: inputs.selected,
                            muted: inputs.levels?.muted == true, outputRunning: outputCheck.running)
            Spacer(minLength: 0)
            Divider()
            SoundRow(title: "Output", symbol: "headphones", selection: $outputs, locked: busy || testing)
            outputTest
            Spacer(minLength: 0)
            Divider()
            HStack(spacing: 12) {
                Text("Local levels only. Tests leave Mac defaults unchanged. Volume and mute affect all apps.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Sound settings") {
                    Service.settings("com.apple.Sound-Settings.extension")
                }.buttonStyle(.link).fixedSize()
            }
        }
        .onAppear { refresh() }
        .onChange(of: check.input) { _, _ in refresh() }
        .onChange(of: inputs.selected) { _, _ in check.clearResult() }
        .onChange(of: outputs.selected) { _, _ in outputCheck.cancel() }
        .onChange(of: busy) { _, busy in if busy { stopTests() } }
        .onReceive(tick) { _ in if NSApp.isActive || testing || monitor.running { refresh() } }
        .onDisappear { stopTests() }
    }

    private func refresh() {
        check.refresh()
        inputs.refresh()
        if let watched = monitor.input, let device = inputs.devices.first(where: { $0.uid == watched.uid }),
           inputs.selected?.id != device.id { inputs.choose(device.id) }
        outputs.refresh()
    }

    private func stopTests() {
        check.clearResult()
        outputCheck.cancel()
    }

    private var outputHint: String {
        guard let selected = outputs.selected else { return "Choose an available output." }
        if outputCheck.running { return "Playing two tones…" }
        if outputs.levels?.muted == true { return "Unmute this output to hear the test." }
        if outputs.levels?.volume == 0 { return "Output volume is zero. Raise it gradually before testing." }
        if busy || check.running { return "Finish the microphone session first." }
        switch outputCheck.state {
        case .sent: return "Tones sent to the selected output. Check what you heard."
        case .failed: return "Couldn’t play on this output. Check the connection and volume."
        default:
            return selected.isController
                ? "Plug headphones into the controller. Listen for left, then right."
                : "Listen for two short tones, left then right on stereo devices."
        }
    }

    private var outputTest: some View {
        HStack(alignment: .top, spacing: 14) {
            Button {
                if outputCheck.running { outputCheck.cancel() }
                else if let target = outputs.selected { outputCheck.start(target) }
            } label: {
                Label(outputCheck.running ? "Stop" : "Test output",
                    systemImage: outputCheck.running ? "stop.fill" : "speaker.wave.2.fill")
                    .frame(width: 110)
            }
            .disabled(!outputCheck.running && (outputs.selected == nil || outputs.levels?.volume == 0
                || outputs.levels?.muted == true || check.running || busy))
            .frame(height: 72)
            VStack(alignment: .leading, spacing: 5) {
                SoundMeterView(reading: outputCheck.reading, title: outputCheck.running ? "Playing" : "Idle",
                               active: outputCheck.running, output: true)
                Text(outputHint).font(.callout).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
            }
        }
    }
}

private struct SoundRow<Port: SoundPort>: View {
    let title: String
    let symbol: String
    @Binding var selection: SoundSelection<Port>
    let locked: Bool
    var pinned = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(title, systemImage: symbol).font(.headline)
                Spacer()
                if selection.failed {
                    Label("Change failed. Check this device.", systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(.orange)
                } else if let format = selection.levels?.format {
                    Text(format).font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                Picker(title + " device", selection: Binding<AudioDeviceID?>(
                    get: { selection.selected?.id },
                    set: { if let id = $0 { selection.choose(id) } }
                )) {
                    if selection.selected == nil {
                        Text(selection.missing ? "Disconnected · Choose a device" : "Choose a device")
                            .tag(AudioDeviceID?.none)
                    }
                    ForEach(selection.devices) { device in
                        let markDefault = device == selection.system && device != selection.selected
                        Text(device.displayName + (markDefault ? "  ·  Mac default" : ""))
                            .tag(Optional(device.id))
                    }
                }
                .labelsHidden().accessibilityLabel(title + " device")
                .disabled(selection.devices.isEmpty || locked || pinned)
                .help(pinned ? "Stop monitoring to change inputs." : (selection.selected?.name ?? "No device selected"))
                Group {
                    if let device = selection.selected, device == selection.system {
                        Label("Mac default", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Color.connected).font(.callout)
                    } else {
                        Button("Make default") {
                            if let selected = selection.selected { selection.apply(.select, to: selected) }
                        }.disabled(locked || selection.selected == nil || !SoundDevice<Port>.canSwitch)
                        .accessibilityLabel("Make selected " + title.lowercased() + " the Mac default")
                    }
                }.frame(width: 124)
            }
            if let device = selection.selected, let state = selection.levels {
                VolumeRow(title: title, device: device, state: state, selection: $selection)
                    .id(device.uid).disabled(locked)
            } else {
                Text(selection.missing ? "The selected device disconnected." : "No \(title.lowercased()) available.")
                    .font(.callout).foregroundStyle(.secondary).frame(height: 24)
            }
        }
    }
}

private struct VolumeRow<Port: SoundPort>: View {
    let title: String
    let device: SoundDevice<Port>
    let state: SoundDevice<Port>.State
    @Binding var selection: SoundSelection<Port>
    @State private var dragged: Float32?

    var body: some View {
        HStack(spacing: 12) {
            Text("Volume").foregroundStyle(.secondary)
            if let level = state.volume {
                Slider(value: Binding(
                    get: { dragged ?? level },
                    set: { value in
                        if dragged == nil { selection.apply(.volume(value), to: device) }
                        else { dragged = value }
                    }
                ), in: 0...1) { editing in
                    if editing { dragged = level }
                    else if let value = dragged {
                        dragged = nil
                        selection.apply(.volume(value), to: device)
                    }
                }
                .disabled(!state.canSetVolume)
                .accessibilityLabel(title + " volume")
                Text(dragged ?? level, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit().frame(width: 40, alignment: .trailing)
            } else {
                Text("Controlled by device").font(.callout).foregroundStyle(.secondary)
                Spacer()
            }
            Toggle("Mute", isOn: Binding(
                get: { state.muted == true },
                set: { selection.apply(.mute($0), to: device) }
            ))
            .toggleStyle(.switch).controlSize(.small).fixedSize().disabled(!state.canMute)
            .accessibilityLabel("Mute " + title.lowercased())
            .help("Change the selected device’s mute setting for all apps.")
        }.frame(height: 24)
    }
}
