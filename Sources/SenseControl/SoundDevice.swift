import CoreAudio
import Foundation

// HAL property reads inspect device metadata only. They never start an audio stream.
struct AudioProperty {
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

    var objects: [AudioObjectID] { objectList ?? [] }

    // An empty stream list is valid on a single-direction device. A failed
    // query must not be interpreted as proof that the device has no inputs.
    var objectList: [AudioObjectID]? {
        var address = address
        var bytes: UInt32 = 0
        let stride = UInt32(MemoryLayout<AudioObjectID>.stride)
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &bytes) == noErr,
            bytes.isMultiple(of: stride)
        else { return nil }
        guard bytes > 0 else { return [] }
        let requested = bytes
        var ids = [AudioObjectID](repeating: 0, count: Int(bytes / stride))
        let result = ids.withUnsafeMutableBytes { buffer in
            AudioObjectGetPropertyData(object, &address, 0, nil, &bytes, buffer.baseAddress!)
        }
        return result == noErr && bytes == requested ? ids : nil
    }

    func set<T: Numeric>(_ number: T) -> Bool {
        guard writable else { return false }
        var address = address
        return withUnsafeBytes(of: number) { bytes in
            AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(bytes.count), bytes.baseAddress!) == noErr
        }
    }
}

protocol SoundPort {
    static var scope: AudioObjectPropertyScope { get }
    static var defaultSelector: AudioObjectPropertySelector { get }
}
enum InputPort: SoundPort {
    static let scope = kAudioObjectPropertyScopeInput
    static let defaultSelector = kAudioHardwarePropertyDefaultInputDevice
}
enum OutputPort: SoundPort {
    static let scope = kAudioObjectPropertyScopeOutput
    static let defaultSelector = kAudioHardwarePropertyDefaultOutputDevice
}

typealias InputDevice = SoundDevice<InputPort>
typealias OutputDevice = SoundDevice<OutputPort>

// A controller can expose separate input and output objects with identical
// names. Address them by direction, device ID and UID, never by list index.
struct SoundDevice<Port: SoundPort>: Identifiable, Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    var isController = false
    var transport: UInt32?

    private static var system: AudioObjectID { AudioObjectID(kAudioObjectSystemObject) }
    private static var defaultRoute: AudioProperty { AudioProperty(system, Port.defaultSelector) }
    static var canSwitch: Bool { defaultRoute.writable }
    static var defaultID: AudioDeviceID? { defaultRoute.read(AudioDeviceID(0)) }

    static func available() -> [Self] {
        AudioProperty(system, kAudioHardwarePropertyDevices).objects.compactMap { id -> Self? in
            guard AudioProperty(id, kAudioDevicePropertyDeviceCanBeDefaultDevice, Port.scope)
                .read(UInt32(0)) == 1,
                AudioProperty(id, kAudioDevicePropertyDeviceIsAlive).read(UInt32(0)) == 1,
                let uid = AudioProperty(id, kAudioDevicePropertyDeviceUID).string,
                let name = AudioProperty(id, kAudioObjectPropertyName).string
            else { return nil }
            let transport = AudioProperty(id, kAudioDevicePropertyTransportType).read(UInt32(0))
            let controller = name.localizedCaseInsensitiveContains("DualSense") && transport == kAudioDeviceTransportTypeUSB
            return Self(id: id, uid: uid, name: name, isController: controller, transport: transport)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var displayName: String {
        guard isController else { return name }
        return Port.scope == kAudioObjectPropertyScopeInput
            ? "DualSense · USB microphone" : "DualSense · USB headphones"
    }

    private func property(_ selector: AudioObjectPropertySelector) -> AudioProperty {
        AudioProperty(id, selector, Port.scope)
    }
    var isCurrentDevice: Bool {
        AudioProperty(id, kAudioDevicePropertyDeviceIsAlive).read(UInt32(0)) == 1
            && property(kAudioDevicePropertyDeviceCanBeDefaultDevice).read(UInt32(0)) == 1
            && AudioProperty(id, kAudioDevicePropertyDeviceUID).string == uid
    }

    enum Change: Equatable {
        case select, volume(Float32), mute(Bool)

        func accepts(_ target: SoundDevice, selected: SoundDevice?, liveUID: String?) -> Bool {
            guard target == selected, target.uid == liveUID else { return false }
            if case .volume(let value) = self { return (0...1).contains(value) }
            return true
        }
    }

    func apply(_ change: Change, selected: Self?) -> Bool {
        guard change.accepts(self, selected: selected, liveUID: isCurrentDevice ? uid : nil) else { return false }
        switch change {
        case .select: return Self.defaultRoute.set(id)
        case .mute(let muted): return property(kAudioDevicePropertyMute).set(UInt32(muted ? 1 : 0))
        case .volume(let value): return property(kAudioDevicePropertyVolumeScalar).set(value)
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
        let volume = property(kAudioDevicePropertyVolumeScalar)
        let mute = property(kAudioDevicePropertyMute)
        let firstStream = property(kAudioDevicePropertyStreams).objects.first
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
