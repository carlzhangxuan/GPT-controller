import AppKit
import Combine

enum TranscriptSource: String, CaseIterable {
    case meet = "Meet captions"
    case mac = "Mac input"
}

enum SpeechLanguage: String, CaseIterable {
    case english = "English"
    case mandarin = "Chinese (Mandarin)"

    var locale: Locale { Locale(identifier: self == .english ? "en-US" : "zh-CN") }
}

struct TranscriptSelection: Equatable {
    private(set) var anchor: UUID?
    private(set) var end: UUID?
    var preceding = 2

    mutating func select(_ id: UUID, extending: Bool = false) {
        if !extending || anchor == nil { anchor = id }
        end = id
    }

    // Resolve against the latest text. Corrections keep their IDs. If either
    // endpoint expired, never copy a different sentence at the old index.
    func excerpt(in lines: [MeetUtterance]) -> TranscriptExcerpt? {
        guard let first = lines.firstIndex(where: { $0.id == anchor }),
            let last = lines.firstIndex(where: { $0.id == end }) else { return nil }
        let start = min(first, last)
        return TranscriptExcerpt(
            context: lines[max(0, start - preceding)..<start],
            selected: lines[start...max(first, last)])
    }
}

struct TranscriptExcerpt {
    let context: ArraySlice<MeetUtterance>
    let selected: ArraySlice<MeetUtterance>

    var text: String {
        func render(_ lines: ArraySlice<MeetUtterance>) -> String {
            lines.map { "[\($0.clock)] \($0.speaker)  \($0.text)" }.joined(separator: "\n")
        }
        return context.isEmpty ? render(selected) : render(context) + "\n\n" + render(selected)
    }
}

extension MeetUtterance {
    var clock: String {
        time.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
    }
}

// Owned by the control panel. All mutations and speech callbacks run on the
// main thread. The reader actor performs potentially slow Chrome AX calls.
final class RebuttalSession: ObservableObject {
    enum State: Equatable { case idle, starting, waiting, live, failed(String) }
    @Published private(set) var state = State.idle
    @Published private(set) var lines: [MeetUtterance] = []
    @Published var source = TranscriptSource.meet {
        didSet {
            if source != oldValue {
                stop()
                state = .idle
            }
        }
    }
    @Published var language = SpeechLanguage.english
    @Published var selection = TranscriptSelection() {
        didSet { if selection != oldValue { resetReply() } }
    }
    @Published var wording = RebuttalTone.gentle {
        didSet { if wording != oldValue { resetReply() } }
    }
    @Published var model = ReplyModel.standard {
        didSet { if model != oldValue { resetReply() } }
    }
    @Published private(set) var reply = ReplyState.idle
    private var replyTask: Task<Void, Never>?
    private var requested: ReplyInput?
    private(set) var capturedTab: MeetTabIdentity?
    var replyInput: ReplyInput? {
        excerpt.map { ReplyInput(excerpt: $0, wording: wording, model: model) }
    }
    typealias Generate = (String, String?) async throws -> String

    // Explicit generation only. A correction to the quoted text invalidates
    // the draft. Unrelated new speech must not interrupt an in-flight reply.
    func generate(using generate: @escaping Generate = CodexReplyClient().generate) {
        guard reply != .generating, let input = replyInput else { return }
        requested = input
        reply = .generating
        replyTask = Task { @MainActor [weak self] in
            do {
                try Task.checkCancellation()
                let answer = try await generate(input.prompt(), input.model.cliName)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                try Task.checkCancellation()
                guard !answer.isEmpty else { throw ReplyError.empty }
                self?.reply = .ready(answer)
            } catch {
                guard !Task.isCancelled else { return }
                self?.reply = .failed(error.localizedDescription)
            }
        }
    }

    func resetReply() {
        replyTask?.cancel()
        replyTask = nil
        requested = nil
        if reply != .idle { reply = .idle }
    }

    private var transcript = MeetTranscript()
    private var polling: Task<Void, Never>?
    private var speech: LocalSpeech?

    var active: Bool { state == .starting || state == .waiting || state == .live }
    var excerpt: TranscriptExcerpt? { selection.excerpt(in: lines) }

    func startMeet(in target: MeetTabIdentity) {
        let reader = MeetCaptionReader(expected: target)
        startMeet(target: target) { try await reader.read() }
    }

    func startMeet(target: MeetTabIdentity? = nil, read: @escaping () async throws -> [MeetCaption]) {
        guard !active, source == .meet else { return }
        clear()
        capturedTab = target
        state = .starting
        polling = Task { @MainActor [weak self] in
            do {
                while !Task.isCancelled {
                    let snapshot = try await read()
                    try Task.checkCancellation()
                    guard self != nil else { return }
                    self?.receive(snapshot)
                    try await Task.sleep(for: .milliseconds(750))
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.fail(error.localizedDescription)
            }
        }
    }

    func startMac(using input: LocalSpeech = LocalSpeech()) {
        guard !active, source == .mac else { return }
        clear()
        state = .starting
        speech = input
        input.start(
            locale: language.locale,
            onReady: { [weak self] in self?.state = .live },
            onUpdate: { [weak self] caption in self?.receive([caption]) },
            onFailure: { [weak self] message in self?.fail(message) })
    }

    private func receive(_ snapshot: [MeetCaption]) {
        let next: State = snapshot.isEmpty ? .waiting : .live
        if state != next { state = next }
        transcript.ingest(snapshot, at: Date())
        guard lines != transcript.lines else { return }
        lines = transcript.lines
        if let requested, requested != replyInput { resetReply() }
        if selection.anchor != nil && excerpt == nil { selection = TranscriptSelection() }
    }

    private func fail(_ message: String) {
        stop()
        state = .failed(message)
    }

    func stop() {
        if reply == .generating { resetReply() }
        polling?.cancel()
        polling = nil
        speech?.stop()
        speech = nil
        transcript = MeetTranscript()
        if active { state = .idle }
    }

    func clear() {
        stop()
        resetReply()
        capturedTab = nil
        state = .idle
        lines = []
        selection = TranscriptSelection()
    }

    deinit {
        replyTask?.cancel()
        polling?.cancel()
        speech?.stop()
    }
}
