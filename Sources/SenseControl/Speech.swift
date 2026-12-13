import AVFoundation
import AppKit
import CoreAudio
import Speech

enum Microphone {
    // Read only the current input name. The engine follows the system's input selection on each new recording.
    static func defaultName() -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id: AudioDeviceID = 0
        var size = UInt32(MemoryLayout.size(ofValue: id))
        guard
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
                == noErr,
            id != kAudioObjectUnknown
        else { return nil }
        address.mSelector = kAudioObjectPropertyName
        var name: Unmanaged<CFString>?
        size = UInt32(MemoryLayout.size(ofValue: name))
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }
}

struct Permissions: Equatable {
    var mic = AVCaptureDevice.authorizationStatus(for: .audio)
    var speech = SFSpeechRecognizer.authorizationStatus()
    var access = AXIsProcessTrusted()
    var ready: Bool { mic == .authorized && speech == .authorized }
    static func settings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
    }
    static func request(_ item: Int, done: @escaping () -> Void) {
        switch item {
        case 0:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { done() } }
            } else {
                settings("com.apple.preference.security?Privacy_Microphone")
            }
        case 1:
            if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                SFSpeechRecognizer.requestAuthorization { _ in DispatchQueue.main.async { done() } }
            } else {
                settings("com.apple.preference.security?Privacy_SpeechRecognition")
            }
        default:
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
            _ = AXIsProcessTrustedWithOptions(opts as CFDictionary)
            settings("com.apple.preference.security?Privacy_Accessibility")
        }
    }
}

enum VoiceIssue: Error {
    case reason(String)
}
final class Dictation {
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var session = 0
    private var routeObserver: NSObjectProtocol?
    private var timeout: DispatchWorkItem?
    private var latest = ""
    private var finalText: String?
    private var ending = false
    var onPartial: (String) -> Void = { _ in }
    var onResult: (Int, Result<String, VoiceIssue>) -> Void = { _, _ in }

    static func displayName(_ identifier: String) -> String {
        switch identifier {
        case "zh-CN": return "Mandarin (Simplified)"
        case "zh-TW": return "Mandarin (Traditional)"
        case "zh-HK": return "Cantonese (Hong Kong)"
        case "en-US": return "English (US)"
        default: return Locale(identifier: "en_US").localizedString(forIdentifier: identifier) ?? identifier
        }
    }
    static let languages: [String] = {
        let common = ["en-US", "zh-CN", "zh-TW", "zh-HK", "ja-JP"]
        let supported = Set(
            SFSpeechRecognizer.supportedLocales().map { $0.identifier.replacingOccurrences(of: "_", with: "-") })
        return common + supported.subtracting(common).sorted { displayName($0) < displayName($1) }
    }()

    static func recognizer(for language: String) -> SFSpeechRecognizer? {
        SFSpeechRecognizer(locale: Locale(identifier: language))
    }
    func begin(token: Int, prefs: Preferences) throws {
        guard Permissions().ready else {
            throw VoiceIssue.reason("Allow Microphone and Speech Recognition in Sense control.")
        }
        guard let recognizer = Self.recognizer(for: prefs.language) else {
            throw VoiceIssue.reason("Choose another dictation language in Settings.")
        }
        if prefs.offline && !recognizer.supportsOnDeviceRecognition {
            throw VoiceIssue.reason(
                "On-device speech is unavailable for this language. Check Dictation settings.")
        }
        guard recognizer.isAvailable else {
            throw VoiceIssue.reason("Speech recognition is unavailable. Check Dictation settings.")
        }
        guard Microphone.defaultName() != nil else {
            throw VoiceIssue.reason("Select a microphone in Sound settings.")
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw VoiceIssue.reason("Microphone unavailable. Check Sound settings.")
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = prefs.offline
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.contextualStrings = ["ChatGPT", "Codex", "OpenAI", "GitHub", "macOS", "Swift", "Python"]
        self.engine = engine
        self.request = request
        self.recognizer = recognizer
        session = token
        latest = ""
        finalText = nil
        ending = false
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            cancel()
            throw VoiceIssue.reason("Could not start recording. Check your audio input.")
        }
        routeObserver = Foundation.NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine, queue: Foundation.OperationQueue.main
        ) { [weak self] _ in
            guard let self, self.session == token, self.engine != nil else { return }
            self.finish(.failure(.reason("Audio input changed. Please try again.")))
        }
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.session == token, self.finalText == nil else { return }
                if let result {
                    let text = result.bestTranscription.formattedString.trimmingCharacters(
                        in: .whitespacesAndNewlines)
                    self.latest = text
                    self.onPartial(text)
                    if result.isFinal {
                        self.finalText = text
                        self.stopAudio()
                        if self.ending { self.deliver() }
                        return
                    }
                }
                if let error {
                    let ns = error as NSError
                    let message =
                        ns.code == 1110
                        ? "No speech detected. Try again."
                        : "Speech error (\(ns.code)). Check your microphone and language."
                    self.finish(.failure(.reason(message)))
                }
            }
        }
    }
    func end() {
        guard session != 0, !ending else { return }
        ending = true
        stopAudio()
        if finalText != nil {
            deliver()
            return
        }
        request?.endAudio()
        let token = session
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.session == token else { return }
            self.deliver()
        }
        timeout = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: item)
    }
    private func deliver() {
        let text = finalText ?? latest
        if text.isEmpty {
            finish(.failure(.reason("No speech detected. Try again.")))
        } else {
            finish(.success(text))
        }
    }
    private func finish(_ result: Result<String, VoiceIssue>) {
        let token = session
        guard token != 0 else { return }
        cancel()
        onResult(token, result)
    }
    private func stopAudio() {
        if let routeObserver { Foundation.NotificationCenter.default.removeObserver(routeObserver) }
        routeObserver = nil
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
    }
    func cancel() {
        session = 0
        timeout?.cancel()
        timeout = nil
        stopAudio()
        request?.endAudio()
        task?.cancel()
        task = nil
        recognizer = nil
        request = nil
        latest = ""
        finalText = nil
    }
}
