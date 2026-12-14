import AVFoundation
import ControllerCore
import Speech

enum VoiceAccess: Equatable {
    case ready, setup, microphone, speech

    static var current: Self {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        let speech = SFSpeechRecognizer.authorizationStatus()
        if speech == .denied || speech == .restricted { return .speech }
        if mic == .denied || mic == .restricted { return .microphone }
        return speech == .authorized && mic == .authorized ? .ready : .setup
    }

    // Setup is an explicit panel action. Never make a first-run permission
    // dialog change focus halfway through a dictation gesture.
    static func request(_ done: @escaping () -> Void) {
        guard current == .setup else { return done() }
        LocalSpeech.requestSpeech { allowed in
            guard allowed else { return done() }
            MicrophoneCheck.requestAccess { _ in done() }
        }
    }
}

// Speech revises each segment in place. Only commit once, after endAudio.
struct VoiceDraft {
    private var segments = [(id: String, text: String)]()
    mutating func receive(_ update: MeetCaption) {
        if let index = segments.firstIndex(where: { $0.id == update.id }) {
            segments[index].text = update.text
        } else {
            segments.append((update.id, update.text))
        }
    }

    func line(language: VoiceLanguage) -> String {
        let separator = language == .english ? " " : ""
        return segments.map { Self.singleLine($0.text) }.filter { !$0.isEmpty }.joined(separator: separator)
    }

    // Never turn spoken punctuation, line breaks, tabs or escape sequences
    // into terminal control input. Only an independent Send can post Return.
    static func singleLine(_ text: String) -> String {
        var result = ""
        let separators = CharacterSet.newlines.union(.controlCharacters)
        for scalar in text.unicodeScalars {
            if separators.contains(scalar) && scalar.value != 0x200d {
                if !result.hasSuffix(" ") { result.append(" ") }
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

final class VoiceInputSession {
    private let speech: LocalSpeech
    private let destination: () -> VoiceDestination?
    private let ready: () -> Bool
    private var session = 0
    private var owner: ChatInput?
    private var target: VoiceDestination?
    private var language: VoiceLanguage = .chinese
    private var draft = VoiceDraft()
    private(set) var phase = VoicePhase.idle
    var notify: (VoicePhase, String) -> Void = { _, _ in }

    init(speech: LocalSpeech = LocalSpeech(), destination: @escaping () -> VoiceDestination? = VoiceDestination.focused,
        ready: @escaping () -> Bool = { VoiceAccess.current == .ready }) {
        self.speech = speech
        self.destination = destination
        self.ready = ready
    }

    func press(_ key: PadKey, action: PadAction, language: VoiceLanguage) {
        press(source: .pad(key), action: action, language: language)
    }

    func press(source: ChatInput, action: PadAction, language: VoiceLanguage) {
        guard action == .talk || action == .send || action.isArrow else { return }
        guard phase == .idle else {
            if action == .send { notify(phase, "Wait for text, then press Return again.") }
            return
        }
        if action == .talk && !ready() {
            notify(.idle, "Set up General Input in Overview first.")
            return
        }
        guard let field = destination(), field.isCurrent() else {
            notify(.idle, "Focus a text field or terminal first.")
            return
        }
        if action != .talk {
            if !field.key(action) { notify(.idle, "Focus changed. Key canceled.") }
            return
        }

        session &+= 1
        let token = session
        owner = source
        target = field
        self.language = language
        phase = .opening
        notify(phase, "Starting Apple Speech…")
        speech.start(locale: language.locale, voiceInput: true) { [weak self] in
            guard let self, self.session == token, self.phase == .opening else { return }
            guard field.isCurrent() else { return self.focusLost() }
            self.phase = .listening
            self.notify(.listening, "Listening · " + language.shortName)
        } onUpdate: { [weak self] caption in
            guard let self, self.session == token else { return }
            self.draft.receive(caption)
        } onFailure: { [weak self] message in
            guard let self, self.session == token else { return }
            self.cancel(message)
        }
        monitor(token)
    }

    func release(_ key: PadKey) { release(source: .pad(key)) }

    func release(source: ChatInput) {
        guard source == owner, let field = target else { return }
        owner = nil
        guard field.isCurrent() else { return focusLost() }
        let token = session
        phase = .finishing
        notify(phase, "Finishing dictation…")
        speech.finish { [weak self] in
            guard let self, self.session == token, self.phase == .finishing else { return }
            guard field.isCurrent() else { return self.focusLost() }
            let line = self.draft.line(language: self.language)
            guard !line.isEmpty else { return self.cancel("No speech detected.") }
            let sent = field.insert(line)
            self.cancel(sent ? "Review the text before pressing Return." : "Check the text field. Input unconfirmed.")
        }
    }

    private func monitor(_ token: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) { [weak self] in
            guard let self, self.session == token, self.phase != .idle else { return }
            guard self.target?.isCurrent() == true else { return self.focusLost() }
            self.monitor(token)
        }
    }

    // Unregistering a desktop trigger can discard its release event. Other
    // devices and a recognition already finishing after a release remain valid.
    func cancelHold(source: ChatInput) {
        if owner == source { cancel() }
    }

    func cancelDesktopHold() {
        if case .desktop = owner { cancel() }
    }

    func focusLost() { cancel("Focus changed. Dictation canceled.") }

    func cancel(_ message: String = "") {
        guard phase != .idle else { return }
        session &+= 1
        owner = nil
        target = nil
        draft = VoiceDraft()
        phase = .idle
        speech.stop()
        notify(.idle, message)
    }
}
