import CoreAudio
import SwiftUI

// HAL property reads inspect device metadata only. They never start an audio stream.
private struct AudioProperty {
    let object: AudioObjectID
    let address: AudioObjectPropertyAddress

    init(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
         _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) {
        self.object = object
        address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    var writable: Bool {
        var address = address
        var allowed = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(object, &address, &allowed) == noErr && allowed.boolValue
    }

    func read<T>(_ initial: T) -> T? {
        var address = address
        var result = initial
        var count = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &result) { pointer in
            AudioObjectGetPropertyData(object, &address, 0, nil, &count, UnsafeMutableRawPointer(pointer))
        }
        guard status == noErr, count == MemoryLayout<T>.size else { return nil }
        return result
    }

    var string: String? {
        guard let value = read(Optional<Unmanaged<CFString>>.none) ?? nil else { return nil }
        let text = value.takeRetainedValue() as String
        return text.isEmpty ? nil : text
    }

    var objects: [AudioObjectID] {
        var address = address
        var bytes: UInt32 = 0
        let stride = UInt32(MemoryLayout<AudioObjectID>.stride)
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &bytes) == noErr,
            bytes > 0, bytes.isMultiple(of: stride)
        else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(bytes / stride))
        let result = ids.withUnsafeMutableBytes { buffer in
            AudioObjectGetPropertyData(object, &address, 0, nil, &bytes, buffer.baseAddress!)
        }
        return result == noErr ? Array(ids.prefix(Int(bytes / stride))) : []
    }

    func set<T: Numeric>(_ number: T) -> Bool {
        guard writable else { return false }
        var address = address
        return withUnsafeBytes(of: number) { bytes in
            AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(bytes.count), bytes.baseAddress!) == noErr
        }
    }
}

struct InputDevice: Identifiable, Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String

    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let defaultInput = AudioProperty(system, kAudioHardwarePropertyDefaultInputDevice)

    static var canSwitch: Bool { defaultInput.writable }

    static func available() -> [Self] {
        AudioProperty(system, kAudioHardwarePropertyDevices).objects.compactMap { id -> Self? in
            guard AudioProperty(id, kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeInput)
                .read(UInt32(0)) == 1,
                AudioProperty(id, kAudioDevicePropertyDeviceIsAlive).read(UInt32(0)) == 1,
                let uid = AudioProperty(id, kAudioDevicePropertyDeviceUID).string,
                let name = AudioProperty(id, kAudioObjectPropertyName).string
            else { return nil }
            return Self(id: id, uid: uid, name: name)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func input(_ selector: AudioObjectPropertySelector) -> AudioProperty {
        AudioProperty(id, selector, kAudioObjectPropertyScopeInput)
    }

    // A receiver may disconnect or macOS may change the route while a menu or slider is open.
    enum Change: Equatable {
        case select, volume(Float32), mute(Bool)

        func accepts(_ target: InputDevice, current: MacInput?, liveUID: String?) -> Bool {
            guard target.uid == liveUID else { return false }
            switch self {
            case .select: return true
            case .volume(let value): return current?.uid == target.uid && (0...1).contains(value)
            case .mute: return current?.uid == target.uid
            }
        }
    }

    func apply(_ change: Change) -> Bool {
        guard change.accepts(self, current: MacInput.current(),
            liveUID: AudioProperty(id, kAudioDevicePropertyDeviceUID).string)
        else { return false }
        switch change {
        case .select: return Self.defaultInput.set(id)
        case .mute(let muted): return input(kAudioDevicePropertyMute).set(UInt32(muted ? 1 : 0))
        case .volume(let value): return input(kAudioDevicePropertyVolumeScalar).set(value)
        }
    }

    struct State: Equatable {
        let volume: Float32?
        let canSetVolume: Bool
        let muted: Bool?
        let canMute: Bool
        let format: String
    }

    func read() -> State {
        let volume = input(kAudioDevicePropertyVolumeScalar)
        let mute = input(kAudioDevicePropertyMute)
        let firstStream = input(kAudioDevicePropertyStreams).objects.first
        let format = firstStream.flatMap {
            AudioProperty($0, kAudioStreamPropertyPhysicalFormat).read(AudioStreamBasicDescription())
        }
        let level = volume.read(Float32(0)).flatMap { (0...1).contains($0) ? $0 : nil }
        let muted = mute.read(UInt32(0)).map { $0 != 0 }
        return State(
            volume: level, canSetVolume: level != nil && volume.writable,
            muted: muted, canMute: muted != nil && mute.writable,
            format: Self.describe(format))
    }

    static func describe(_ format: AudioStreamBasicDescription?) -> String {
        guard let format, format.mSampleRate.isFinite, format.mSampleRate > 0 else { return "Unavailable" }
        var parts = [String(format: "%g kHz", format.mSampleRate / 1000)]
        if format.mFormatID == kAudioFormatLinearPCM, format.mBitsPerChannel > 0 {
            parts.append("\(format.mBitsPerChannel)-bit")
        }
        switch format.mChannelsPerFrame {
        case 0: break
        case 1: parts.append("Mono")
        case 2: parts.append("Stereo")
        default: parts.append("\(format.mChannelsPerFrame) channels")
        }
        return parts.joined(separator: " · ")
    }
}

struct AudioDeviceControls: View {
    @ObservedObject var check: MicrophoneCheck
    let busy: Bool
    @State private var devices: [InputDevice] = []
    @State private var current: InputDevice?
    @State private var state: InputDevice.State?
    @State private var canSwitch = false
    @State private var failed = false
    @State private var dragging = false
    @State private var volume: Float32 = 0
    private let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            MicrophonePanel(check: check, busy: busy)
            Divider()
            HStack {
                Text("Input format")
                Text(state?.format ?? "Unavailable").foregroundStyle(.secondary)
                Spacer()
            }
            if let current, let state {
                HStack(spacing: 12) {
                    Text("Input volume")
                    if state.volume != nil {
                        Slider(value: Binding(
                            get: { volume },
                            set: { newValue in
                                volume = newValue
                                if !dragging { apply(.volume(newValue), to: current) }
                            }
                        ), in: 0...1) { editing in
                            dragging = editing
                            if !editing { apply(.volume(volume), to: current) }
                        }
                        .disabled(!state.canSetVolume)
                        .accessibilityLabel("Input volume")
                        Text(volume, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit().frame(width: 42, alignment: .trailing)
                    } else {
                        Text("Unavailable").foregroundStyle(.secondary)
                        Spacer()
                    }
                    Toggle("Mute", isOn: Binding(
                        get: { state.muted == true },
                        set: { apply(.mute($0), to: current) }
                    ))
                    .toggleStyle(.switch).controlSize(.small).fixedSize()
                    .disabled(!state.canMute)
                    .help(state.canMute ? "Mute this microphone for all apps." : "Mute is unavailable for this input.")
                }
            }
            Divider()
            Text("Choose the Mac default input").font(.headline)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(devices) { device in
                        HStack {
                            Text(device.name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            if device == current {
                                Label("Default", systemImage: "checkmark.circle.fill").foregroundStyle(Color.connected)
                            } else {
                                Button("Make default") { apply(.select, to: device) }
                                    .disabled(!canSwitch || check.running || busy)
                                    .help("Change the default microphone for this Mac.")
                                    .accessibilityLabel("Use " + device.name + " as the Mac default input")
                            }
                        }.frame(height: 32).padding(.horizontal, 3)
                        Divider()
                    }
                }
            }
            if failed {
                Label("The input changed or could not be adjusted. Try again.", systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(.orange)
            } else {
                Text("Changes apply across this Mac. Apps can choose their own input.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .onAppear { refresh() }
        .onChange(of: check.input) { _, _ in if !dragging { refresh() } }
        .onReceive(tick) { _ in if !dragging && NSApp.isActive { refresh() } }
    }

    private func refresh() {
        check.refresh()
        devices = InputDevice.available()
        canSwitch = InputDevice.canSwitch
        current = devices.first { $0.uid == check.input?.uid }
        state = current?.read()
        volume = state?.volume ?? 0
    }

    private func apply(_ change: InputDevice.Change, to device: InputDevice) {
        guard change != .select || (!busy && !check.running) else { return }
        failed = !device.apply(change)
        refresh()
    }
}
