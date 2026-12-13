import AVFoundation
import Speech

enum LocalSpeechEvent {
    case ready, caption(MeetCaption), failed(String)
}

protocol SpeechStream: AnyObject {
    func start(uid: String, locale: Locale, report: @escaping (LocalSpeechEvent) -> Void)
    func stop()
}

// Start, stop and all outward callbacks run on the main queue. Invalidate even
// pending permission callbacks when the user leaves the tab or changes source.
final class LocalSpeech {
    typealias Permission = (@escaping (Bool) -> Void) -> Void
    private let route: () -> MacInput?
    private let speechAccess: Permission
    private let micAccess: Permission
    private let makeStream: () -> SpeechStream
    private var stream: SpeechStream?
    private var generation = 0

    init(
        route: @escaping () -> MacInput? = MacInput.current,
        speechAccess: @escaping Permission = LocalSpeech.requestSpeech,
        micAccess: @escaping Permission = MicrophoneCheck.requestAccess,
        makeStream: @escaping () -> SpeechStream = { OnDeviceStream() }
    ) {
        self.route = route
        self.speechAccess = speechAccess
        self.micAccess = micAccess
        self.makeStream = makeStream
    }

    deinit { stream?.stop() }

    private static func requestSpeech(_ completion: @escaping (Bool) -> Void) {
        guard Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil
        else { return completion(false) }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: completion(true)
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { status in
                DispatchQueue.main.async { completion(status == .authorized) }
            }
        default: completion(false)
        }
    }

    func start(
        locale: Locale, onReady: @escaping () -> Void, onUpdate: @escaping (MeetCaption) -> Void,
        onFailure: @escaping (String) -> Void
    ) {
        stop()
        let token = generation
        guard let uid = route()?.uid else { return onFailure("Select a microphone in Sound settings.") }
        speechAccess { [weak self] allowed in
            guard let self, token == self.generation else { return }
            guard allowed else { return onFailure("Allow Speech Recognition in Privacy & Security.") }
            guard self.route()?.uid == uid else { return onFailure(Self.changed) }
            self.micAccess { [weak self] allowed in
                guard let self, token == self.generation else { return }
                guard allowed else { return onFailure("Allow Microphone access in Privacy & Security.") }
                guard self.route()?.uid == uid else { return onFailure(Self.changed) }
                let stream = self.makeStream()
                self.stream = stream
                stream.start(uid: uid, locale: locale) { [weak self] event in
                    guard let self, token == self.generation else { return }
                    switch event {
                    case .ready: onReady()
                    case .caption(let caption): onUpdate(caption)
                    case .failed(let message):
                        self.stop()
                        onFailure(message)
                    }
                }
            }
        }
    }

    func stop() {
        generation &+= 1
        stream?.stop()
        stream = nil
    }

    fileprivate static let changed = "The Mac input changed. Check the device and start again."

    static func request() -> SFSpeechAudioBufferRecognitionRequest {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        return request
    }

    static func failure(for error: NSError) -> String? {
        switch (error.domain, error.code) {
        case ("kAFAssistantErrorDomain", 1110): return nil // A silent segment. Keep listening.
        case ("kLSRErrorDomain", 102): return "Install this Dictation language in Keyboard settings."
        case ("kLSRErrorDomain", 201): return "Enable Dictation in Keyboard settings."
        default: return "On-device recognition stopped. Try again or use Meet captions."
        }
    }
}

// Pin capture to the input selected at Start. A single serial queue owns all
// capture and recognition state, including segment changes and cancellation.
private final class OnDeviceStream: NSObject, SpeechStream, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let queue = DispatchQueue(label: "SenseControl.localSpeech")
    private let session = AVCaptureSession()
    private var report: ((LocalSpeechEvent) -> Void)?
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var segment = ""
    private var lastAudio: TimeInterval?
    private let inputError = "Cannot read the Mac input. Check your microphone and try again."
    private let unavailable = "On-device recognition is unavailable for this language. Try Meet captions."

    func start(uid: String, locale: Locale, report: @escaping (LocalSpeechEvent) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.report = { event in DispatchQueue.main.async { report(event) } }
            guard let recognizer = SFSpeechRecognizer(locale: locale),
                recognizer.supportsOnDeviceRecognition, recognizer.isAvailable
            else { return self.end(self.unavailable) }
            self.recognizer = recognizer
            guard MacInput.current()?.uid == uid else { return self.end(LocalSpeech.changed) }
            guard let device = AVCaptureDevice(uniqueID: uid), device.hasMediaType(.audio),
                let input = try? AVCaptureDeviceInput(device: device), self.session.canAddInput(input)
            else { return self.end(self.inputError) }
            self.session.addInput(input)
            let output = AVCaptureAudioDataOutput()
            guard self.session.canAddOutput(output) else { return self.end(self.inputError) }
            // Let capture convert multichannel USB devices to Speech's preferred format.
            let first = LocalSpeech.request()
            output.audioSettings = first.nativeAudioFormat.settings
            output.setSampleBufferDelegate(self, queue: self.queue)
            self.session.addOutput(output)
            self.session.startRunning()
            guard self.session.isRunning else { return self.end(self.inputError) }
            self.begin(first)
            self.checkInput(uid, started: ProcessInfo.processInfo.systemUptime)
        }
    }

    private func checkInput(_ uid: String, started: TimeInterval) {
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.report != nil else { return }
            guard MacInput.current()?.uid == uid else { return self.end(LocalSpeech.changed) }
            guard self.session.isRunning, ProcessInfo.processInfo.systemUptime - (self.lastAudio ?? started) < 4
            else { return self.end(self.inputError) }
            self.checkInput(uid, started: started)
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let request, CMSampleBufferGetNumSamples(sampleBuffer) > 0 else { return }
        request.appendAudioSampleBuffer(sampleBuffer)
        if lastAudio == nil { report?(.ready) }
        lastAudio = ProcessInfo.processInfo.systemUptime
    }

    private func begin(_ active: SFSpeechAudioBufferRecognitionRequest) {
        guard let recognizer, recognizer.supportsOnDeviceRecognition, recognizer.isAvailable
        else { return end(unavailable) }
        let id = UUID().uuidString
        segment = id
        request = active
        task = recognizer.recognitionTask(with: active) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let final = result?.isFinal == true
            self?.queue.async { [weak self] in
                guard let self, self.segment == id, let receiving = self.request else { return }
                if !text.isEmpty {
                    self.report?(.caption(MeetCaption(id: id, speaker: "Mac input", text: text)))
                }
                if let error, let message = LocalSpeech.failure(for: error as NSError) {
                    return self.end(message)
                }
                guard final || error != nil else { return }
                if receiving === active { active.endAudio() }
                self.begin(receiving === active ? LocalSpeech.request() : receiving)
            }
        }
        // Finish below the one-minute limit. Feed incoming samples to the next
        // local request while waiting for the final correction on this one.
        queue.asyncAfter(deadline: .now() + 50) { [weak self] in
            guard let self, self.segment == id, let previous = self.request else { return }
            self.request = LocalSpeech.request()
            previous.endAudio()
            self.queue.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, self.segment == id, let next = self.request else { return }
                self.task?.cancel()
                self.begin(next)
            }
        }
    }

    func stop() { queue.async { self.end(nil) } }

    private func end(_ message: String?) {
        segment = ""
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
        recognizer = nil
        if session.isRunning { session.stopRunning() }
        if let message { report?(.failed(message)) }
        report = nil
    }
}
