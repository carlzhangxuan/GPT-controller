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

struct TranscriptSelection {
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
    @Published var selection = TranscriptSelection()
    private var transcript = MeetTranscript()
    private var polling: Task<Void, Never>?
    private var speech: LocalSpeech?
    private var panelEvents = Set<AnyCancellable>()

    var active: Bool { state == .starting || state == .waiting || state == .live }
    var excerpt: TranscriptExcerpt? { selection.excerpt(in: lines) }

    // Closing the panel does not terminate a menu bar application. Restrict
    // cleanup to this window so dismissing a sheet cannot wipe the transcript.
    func observePanel(_ panel: NSWindow) {
        let center = NotificationCenter.default
        center.publisher(for: NSWindow.willCloseNotification, object: panel)
            .sink { [weak self] _ in self?.clear() }.store(in: &panelEvents)
        center.publisher(for: NSWindow.willMiniaturizeNotification, object: panel)
            .merge(with: center.publisher(for: NSApplication.didHideNotification))
            .sink { [weak self] _ in self?.stop() }.store(in: &panelEvents)
    }

    func startMeet(
        read: @escaping () async throws -> [MeetCaption] = {
            [reader = MeetCaptionReader()] in try await reader.read()
        }
    ) {
        guard !active, source == .meet else { return }
        clear()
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
        if selection.anchor != nil && excerpt == nil { selection = TranscriptSelection() }
    }

    private func fail(_ message: String) {
        stop()
        state = .failed(message)
    }

    func stop() {
        polling?.cancel()
        polling = nil
        speech?.stop()
        speech = nil
        transcript = MeetTranscript()
        if active { state = .idle }
    }

    func clear() {
        stop()
        state = .idle
        lines = []
        selection = TranscriptSelection()
    }

    deinit {
        polling?.cancel()
        speech?.stop()
    }
}
