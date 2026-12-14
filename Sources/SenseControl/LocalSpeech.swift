import AVFoundation
import Speech

enum LocalSpeechEvent {
    case ready, caption(MeetCaption), failed(String)
}

protocol SpeechStream: AnyObject {
    func start(uid: String, locale: Locale, report: @escaping (LocalSpeechEvent) -> Void)
    func finish(_ completion: @escaping () -> Void)
    func stop()
}

extension SpeechStream {
    // A stream without buffered audio has no final revision to wait for.
    func finish(_ completion: @escaping () -> Void) { completion() }
}

// Start, stop and all outward callbacks run on the main queue. Invalidate even
// pending permission callbacks when the user leaves the tab or changes source.
final class LocalSpeech {
    typealias Permission = (@escaping (Bool) -> Void) -> Void
    private let route: () -> MacInput?
    private let speechAccess: Permission
    private let micAccess: Permission
    private let makeStream: (() -> SpeechStream)?
    private let finishTimeout: TimeInterval
    private var stream: SpeechStream?
    private var generation = 0
    private var starting = false
    private var completion: (() -> Void)?

    init(
        route: @escaping () -> MacInput? = MacInput.current,
        speechAccess: @escaping Permission = LocalSpeech.requestSpeech,
        micAccess: @escaping Permission = MicrophoneCheck.requestAccess,
        finishTimeout: TimeInterval = 5,
        makeStream: (() -> SpeechStream)? = nil
    ) {
        self.route = route
        self.speechAccess = speechAccess
        self.micAccess = micAccess
        self.finishTimeout = finishTimeout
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
        locale: Locale, voiceInput: Bool = false, onReady: @escaping () -> Void, onUpdate: @escaping (MeetCaption) -> Void,
        onFailure: @escaping (String) -> Void
    ) {
        stop()
        let token = generation
        guard let uid = route()?.uid else { return onFailure("Select a microphone in Sound settings.") }
        starting = true
        let fail: (String) -> Void = { [weak self] message in
            guard let self, token == self.generation else { return }
            self.stop()
            onFailure(message)
        }
        speechAccess { [weak self] allowed in
            guard let self, token == self.generation else { return }
            guard allowed else { return fail("Allow Speech Recognition in Privacy & Security.") }
            guard self.route()?.uid == uid else { return fail(Self.changed) }
            self.micAccess { [weak self] allowed in
                guard let self, token == self.generation else { return }
                guard allowed else { return fail("Allow Microphone access in Privacy & Security.") }
                guard self.route()?.uid == uid else { return fail(Self.changed) }
                self.starting = false
                let stream = self.makeStream?() ?? OnDeviceStream(voiceInput: voiceInput)
                self.stream = stream
                stream.start(uid: uid, locale: locale) { [weak self] event in
                    guard let self, token == self.generation else { return }
                    switch event {
                    case .ready: if self.completion == nil { onReady() }
                    case .caption(let caption): onUpdate(caption)
                    case .failed(let message): fail(message)
                    }
                }
            }
        }
    }

    // R2 release stops capture but keeps the current generation alive so the
    // final hypothesis can replace its partial. Cancel and replacement never commit.
    func finish(_ completion: @escaping () -> Void) {
        guard self.completion == nil else { return }
        guard let stream else {
            guard starting else { return }
            stop()
            return completion()
        }
        self.completion = completion
        let token = generation
        let complete = { [weak self] in
            guard let self, token == self.generation, let done = self.completion else { return }
            self.stop()
            done()
        }
        stream.finish(complete)
        // At the segment boundary the previous request can take up to three
        // seconds to drain before Speech sees the buffered tail.
        DispatchQueue.main.asyncAfter(deadline: .now() + finishTimeout, execute: complete)
    }

    func stop() {
        generation &+= 1
        starting = false
        completion = nil
        stream?.stop()
        stream = nil
    }

    fileprivate static let changed = "The Mac input changed. Check the device and start again."

    static func request(voiceInput: Bool = false) -> SFSpeechAudioBufferRecognitionRequest {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = !voiceInput
        request.taskHint = .dictation
        return request
    }

    static func failure(for error: NSError, voiceInput: Bool = false) -> String? {
        switch (error.domain, error.code) {
        case ("kAFAssistantErrorDomain", 1110): return nil // A silent segment. Keep listening.
        case ("kLSRErrorDomain", 102): return "Install this Dictation language in Keyboard settings."
        case ("kLSRErrorDomain", 201): return "Enable Dictation in Keyboard settings."
        default: return voiceInput ? "On-device recognition stopped. Try again."
            : "On-device recognition stopped. Try again or use Meet captions."
        }
    }
}

// Pin capture to the input selected at Start. A single serial queue owns all
// capture and recognition state, including segment changes and cancellation.
private final class OnDeviceStream: NSObject, SpeechStream, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let queue = DispatchQueue(label: "SenseControl.localSpeech")
    private let session = AVCaptureSession()
    private let voiceInput: Bool
    private var report: ((LocalSpeechEvent) -> Void)?
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var nextRequest: SFSpeechAudioBufferRecognitionRequest?
    private var finishing: (() -> Void)?
    private var segment = ""
    private var lastAudio: TimeInterval?
    private let inputError = "Cannot read the Mac input. Check your microphone and try again."
    private var unavailable: String {
        voiceInput ? "On-device recognition is unavailable. Check this language in Keyboard settings."
            : "On-device recognition is unavailable for this language. Try Meet captions."
    }

    init(voiceInput: Bool) {
        self.voiceInput = voiceInput
    }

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
            let first = LocalSpeech.request(voiceInput: self.voiceInput)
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
            guard let self, self.report != nil, self.finishing == nil else { return }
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
        guard finishing == nil, let request = nextRequest ?? request,
            CMSampleBufferGetNumSamples(sampleBuffer) > 0 else { return }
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
        nextRequest = nil
        task = recognizer.recognitionTask(with: active) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let final = result?.isFinal == true
            self?.queue.async { [weak self] in
                guard let self, self.segment == id else { return }
                if !text.isEmpty {
                    self.report?(.caption(MeetCaption(id: id, speaker: "Mac input", text: text)))
                }
                if let error, let message = LocalSpeech.failure(for: error as NSError, voiceInput: self.voiceInput) {
                    return self.end(message)
                }
                guard final || error != nil else { return }
                if let next = self.nextRequest {
                    self.begin(next)
                } else if let done = self.finishing {
                    self.end(nil)
                    DispatchQueue.main.async { done() }
                } else {
                    self.request?.endAudio()
                    self.begin(LocalSpeech.request(voiceInput: self.voiceInput))
                }
            }
        }
        if finishing != nil {
            // Release during rollover. Deliver only the samples already
            // buffered for this segment, then wait for its final correction.
            active.endAudio()
            return
        }
        // Finish below the one-minute limit. Feed incoming samples to the next
        // local request while waiting for the final correction on this one.
        queue.asyncAfter(deadline: .now() + 50) { [weak self] in
            guard let self, self.segment == id, self.finishing == nil, let previous = self.request else { return }
            self.nextRequest = LocalSpeech.request(voiceInput: self.voiceInput)
            previous.endAudio()
            self.queue.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, self.segment == id, let next = self.nextRequest else { return }
                self.task?.cancel()
                self.begin(next)
            }
        }
    }

    func finish(_ completion: @escaping () -> Void) {
        queue.async {
            guard self.report != nil, self.finishing == nil else { return }
            self.finishing = completion
            if self.nextRequest == nil { self.request?.endAudio() }
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func stop() { queue.async { self.end(nil) } }

    private func end(_ message: String?) {
        segment = ""
        if let nextRequest { nextRequest.endAudio() }
        else if finishing == nil { request?.endAudio() }
        finishing = nil
        nextRequest = nil
        request = nil
        task?.cancel()
        task = nil
        recognizer = nil
        if session.isRunning { session.stopRunning() }
        if let message { report?(.failed(message)) }
        report = nil
    }
}
