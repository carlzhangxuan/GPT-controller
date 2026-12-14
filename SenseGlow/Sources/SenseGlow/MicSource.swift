import AVFoundation
import CoreAudio

struct InputChoice: Identifiable, Equatable {
    let id: String
    let name: String

    static func available() -> [InputChoice] {
        let session = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external],
                                                       mediaType: .audio, position: .unspecified)
        let preferred = AVCaptureDevice.default(for: .audio)
        var devices = session.devices.filter { $0.isConnected && $0.hasMediaType(.audio) }
        if let preferred {
            devices.removeAll { $0.uniqueID == preferred.uniqueID }
            devices.insert(preferred, at: 0)
        }
        return devices.map { InputChoice(id: $0.uniqueID, name: $0.localizedName) }
    }
}

struct PlaybackRoute: Equatable {
    let id: AudioObjectID
    let name: String

    static func current() -> PlaybackRoute? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: id))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return nil }
        address.mSelector = kAudioObjectPropertyName
        var title: Unmanaged<CFString>?
        size = UInt32(MemoryLayout.size(ofValue: title))
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &title) == noErr, let title else {
            return PlaybackRoute(id: id, name: "Default output")
        }
        return PlaybackRoute(id: id, name: title.takeRetainedValue() as String)
    }
}

/// Configured and torn down on the audio control queue. Never connect the mic
/// to an output. The serial delegate queue processes PCM without file I/O.
final class MicSource: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private var session: AVCaptureSession?
    private var output: AVCaptureAudioDataOutput?
    private let delivery = DispatchQueue(label: "SenseGlow.MicPCM", qos: .userInitiated)
    private let samples: ([Float], Double) -> Void
    private let failure: (String) -> Void
    private var observers = [NSObjectProtocol]()
    private var invalidFormat = false

    init(samples: @escaping ([Float], Double) -> Void, failure: @escaping (String) -> Void) {
        self.samples = samples
        self.failure = failure
    }

    func start(id: String) throws {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
              let mic = AVCaptureDevice(uniqueID: id), mic.isConnected, mic.hasMediaType(.audio) else {
            throw MicError.unavailable
        }
        let input = try AVCaptureDeviceInput(device: mic)
        let capture = AVCaptureSession()
        let sink = AVCaptureAudioDataOutput()
        guard capture.canAddInput(input) else { throw MicError.unavailable }
        capture.addInput(input)
        guard capture.canAddOutput(sink) else { throw MicError.unavailable }
        capture.addOutput(sink)
        sink.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48000,
            AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false
        ]
        sink.setSampleBufferDelegate(self, queue: delivery)
        session = capture
        output = sink
        let center = NotificationCenter.default
        for notification in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
            observers.append(center.addObserver(forName: notification, object: capture, queue: nil) { [weak self] _ in
                self?.failure("Microphone interrupted. Check the device and try again.")
            })
        }
        observers.append(center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification,
                                            object: mic, queue: nil) { [weak self] _ in
            self?.failure("Microphone disconnected. Choose another input.")
        })
        capture.startRunning()
        guard capture.isRunning else { stop(); throw MicError.unavailable }
    }

    func stop() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        output?.setSampleBufferDelegate(nil, queue: nil)
        session?.stopRunning()
        output = nil
        session = nil
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        process(buffer)
    }

    func process(_ buffer: CMSampleBuffer) {
        guard !invalidFormat, buffer.isValid, buffer.numSamples > 0 else { return }
        guard let format = buffer.formatDescription?.audioStreamBasicDescription,
              format.mFormatID == kAudioFormatLinearPCM, format.mChannelsPerFrame == 1,
              format.mBitsPerChannel == 32, format.mBytesPerFrame == 4,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
              let data = buffer.dataBuffer, buffer.numSamples <= 65536,
              CMBlockBufferGetDataLength(data) >= buffer.numSamples * 4 else {
            invalidFormat = true
            failure("Mic format unavailable. Choose another input.")
            return
        }
        var mono = [Float](repeating: 0, count: buffer.numSamples)
        let result = mono.withUnsafeMutableBytes { bytes in
            CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: bytes.count, destination: bytes.baseAddress!)
        }
        if result == noErr { samples(mono, format.mSampleRate) }
    }

    enum MicError: LocalizedError {
        case unavailable
        var errorDescription: String? { "Microphone unavailable. Check access or choose another device." }
    }
}
