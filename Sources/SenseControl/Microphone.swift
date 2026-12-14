import AVFoundation
import CoreAudio
import Foundation

// Reading the default route does not open a microphone or require capture access.
struct MacInput: Equatable {
    let uid: String
    let name: String

    static var defaultAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    static func current() -> Self? {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var address = defaultAddress
        var size = UInt32(MemoryLayout.size(ofValue: device))
        guard
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
            device != kAudioObjectUnknown
        else { return nil }

        func string(_ selector: AudioObjectPropertySelector) -> String? {
            var property = defaultAddress
            property.mSelector = selector
            var value: Unmanaged<CFString>?
            var bytes = UInt32(MemoryLayout.size(ofValue: value))
            guard AudioObjectGetPropertyData(device, &property, 0, nil, &bytes, &value) == noErr,
                let text = value?.takeRetainedValue() as String?, !text.isEmpty
            else { return nil }
            return text
        }
        guard let uid = string(kAudioDevicePropertyDeviceUID), let name = string(kAudioObjectPropertyName)
        else { return nil }
        return Self(uid: uid, name: name)
    }
}

enum MeterEvent {
    case started
    case level(Float, peak: Float? = nil)
    case finished, failed
}

protocol InputMeter: AnyObject {
    func start(_ uid: String, report: @escaping (MeterEvent) -> Void)
    func stop()
}

// Each check owns one session. Its serial queue handles both configuration and
// shutdown. Only scalar levels cross into the UI. No file, playback or transcription.
final class LocalMeter: NSObject, InputMeter, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let queue = DispatchQueue(label: "SenseControl.microphone")
    private let expectedDefaultUID: String?
    private let lock = NSLock()
    private var cancelled = false
    private var stopped: Bool { lock.withLock { cancelled } }
    private var session: AVCaptureSession?
    private var report: ((MeterEvent) -> Void)?
    private var lastUpdate = 0.0
    private var window = LevelWindow()
    private let continuous: Bool

    init(expectedDefaultUID: String?, continuous: Bool = false) {
        self.continuous = continuous
        self.expectedDefaultUID = expectedDefaultUID
    }

    func start(_ uid: String, report: @escaping (MeterEvent) -> Void) {
        queue.async { [weak self] in
            guard let self, !self.stopped else { return }
            self.report = { event in DispatchQueue.main.async { report(event) } }
            // Bind the session to the selected device. Never follow a replacement
            // default device if the selected microphone disappears.
            guard self.continuous || MacInput.current()?.uid == self.expectedDefaultUID,
                let device = AVCaptureDevice(uniqueID: uid), device.uniqueID == uid,
                device.isConnected, device.hasMediaType(.audio), !self.stopped,
                let input = try? AVCaptureDeviceInput(device: device)
            else { return self.end(.failed) }

            let session = AVCaptureSession()
            guard session.canAddInput(input) else { return self.end(.failed) }
            session.addInput(input)
            let output = AVCaptureAudioDataOutput()
            guard session.canAddOutput(output), device.isConnected,
                self.continuous || MacInput.current()?.uid == self.expectedDefaultUID
            else { return self.end(.failed) }
            guard let format = device.activeFormat.formatDescription.audioStreamBasicDescription,
                format.mSampleRate > 0, format.mChannelsPerFrame > 0 else { return self.end(.failed) }
            output.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.mSampleRate,
                AVNumberOfChannelsKey: format.mChannelsPerFrame, AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false
            ]
            output.setSampleBufferDelegate(self, queue: self.queue)
            session.addOutput(output)
            self.session = session
            guard !self.stopped else { return self.end(nil) }
            session.startRunning()
            guard session.isRunning, !self.stopped else { return self.end(.failed) }
            self.report?(.started)
            if self.continuous {
                self.lastUpdate = ProcessInfo.processInfo.systemUptime
                self.watch(device)
                return
            }
            self.queue.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self, let session = self.session else { return }
                self.end(session.isRunning ? .finished : .failed)
            }
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let report, !stopped, sampleBuffer.numSamples > 0 else { return }
        guard let format = sampleBuffer.formatDescription?.audioStreamBasicDescription,
            format.mFormatID == kAudioFormatLinearPCM,
            format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
            format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
            format.mBitsPerChannel == 32,
            (try? sampleBuffer.withAudioBufferList { buffers, _ in
                window.consume(buffers, count: sampleBuffer.numSamples, rate: format.mSampleRate) { rms, peak in
                    report(.level(Float(rms), peak: Float(peak)))
                }
            }) == true else { return end(.failed) }
        lastUpdate = ProcessInfo.processInfo.systemUptime
    }

    private func watch(_ device: AVCaptureDevice) {
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, !self.stopped, let session = self.session else { return }
            guard device.isConnected, session.isRunning, ProcessInfo.processInfo.systemUptime - self.lastUpdate < 3
            else { return self.end(.failed) }
            self.watch(device)
        }
    }

    func stop() {
        // Setup can still be running ahead of teardown on the serial queue.
        lock.withLock { cancelled = true }
        queue.async { self.end(nil) }
    }

    private func end(_ event: MeterEvent?) {
        session?.stopRunning()
        session = nil
        if let event { report?(event) }
        report = nil
    }
}

final class MicrophoneCheck: ObservableObject {
    enum State: Equatable {
        case idle, starting, listening, detected, quiet, denied, failed, changed
    }

    @Published private(set) var input: MacInput?
    @Published private(set) var state = State.idle
    @Published private(set) var reading = SoundReading()
    var level: Double { SoundReading.fraction(reading.rms) }
    @Published private(set) var detected = false
    var running: Bool { state == .starting || state == .listening }

    private let route: () -> MacInput?
    private let request: (@escaping (Bool) -> Void) -> Void
    private let makeMeter: (() -> InputMeter)?
    private let available: (String) -> Bool
    private var explicitUID: String?
    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var meter: InputMeter?
    private var generation = 0
    private var consecutive = 0
    private var receivedLevel = false

    init(
        route: @escaping () -> MacInput? = MacInput.current,
        request: @escaping (@escaping (Bool) -> Void) -> Void = MicrophoneCheck.requestAccess,
        makeMeter: (() -> InputMeter)? = nil,
        available: @escaping (String) -> Bool = { uid in InputDevice.available().contains { $0.uid == uid } }
    ) {
        self.route = route
        self.request = request
        self.makeMeter = makeMeter
        self.available = available
        input = route()
    }

    func observe() {
        guard listeners.isEmpty else { return }
        // A non-default USB mic can disappear without changing the default input.
        var inventory = MacInput.defaultAddress
        inventory.mSelector = kAudioHardwarePropertyDevices
        let changed: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
        for var address in [MacInput.defaultAddress, inventory] {
            if AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, .main, changed) == noErr
            {
                listeners.append((address, changed))
            }
        }
        refresh()
    }

    deinit {
        meter?.stop()
        for (var address, listener) in listeners {
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        }
    }

    func refresh() {
        let current = route()
        if current != input {
            reset(running && current != nil ? .changed : .idle)
            input = current
        } else if let explicitUID, !available(explicitUID) {
            reset(.changed)
        }
    }

    static func requestAccess(_ completion: @escaping (Bool) -> Void) {
        // An unbundled executable (e.g. swift run) has no privacy usage description.
        guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil
        else { return completion(false) }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { allowed in
                DispatchQueue.main.async { completion(allowed) }
            }
        default: completion(false)
        }
    }

    func start() {
        begin(selected: nil)
    }

    func start(selected: MacInput) {
        begin(selected: selected)
    }

    private func begin(selected: MacInput?) {
        guard !running else { return }
        let shown = input
        refresh()
        guard let target = selected ?? input else { return }
        guard input == shown, selected == nil || available(target.uid) else { return reset(.changed) }
        reset(.starting)
        explicitUID = selected?.uid
        let token = generation
        request { [weak self] allowed in
            guard let self, token == self.generation else { return }
            self.refresh()
            guard token == self.generation else { return }
            guard allowed else { return self.reset(.denied) }
            let meter = self.makeMeter?() ?? LocalMeter(expectedDefaultUID: self.input?.uid)
            self.meter = meter
            meter.start(target.uid) { [weak self] event in
                guard let self, self.generation == token else { return }
                self.handle(event)
            }
        }
    }

    private func handle(_ event: MeterEvent) {
        switch event {
        case .started: state = .listening
        case .level(let db, let peak):
            guard db.isFinite || db == -.infinity else { return }
            receivedLevel = true
            reading.push(Double(db), Double(peak ?? db))
            // Ignore a single click or pop. This is a signal check, not voice recognition.
            consecutive = db >= -50 ? consecutive + 1 : 0
            if consecutive == 3 { detected = true }
        case .finished, .failed:
            refresh()
            guard running else { return }
            guard case .finished = event, receivedLevel else { return reset(.failed) }
            reset(detected ? .detected : .quiet)
        }
    }

    func cancel() {
        if running { reset(.idle) }
    }

    func clearResult() {
        if state != .idle { reset(.idle) }
    }

    private func reset(_ next: State) {
        generation &+= 1
        if next != .detected && next != .quiet { explicitUID = nil }
        meter?.stop()
        meter = nil
        consecutive = 0
        receivedLevel = false
        detected = false
        reading = SoundReading()
        state = next
    }
}
