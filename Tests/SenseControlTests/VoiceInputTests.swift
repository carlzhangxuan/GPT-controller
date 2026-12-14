import Carbon.HIToolbox
import ControllerCore
import XCTest

@testable import SenseControl

final class VoiceInputTests: XCTestCase {
    private final class Stream: SpeechStream {
        var locales = [String]()
        var report: ((LocalSpeechEvent) -> Void)?
        var complete: (() -> Void)?
        var stops = 0

        func start(uid: String, locale: Locale, report: @escaping (LocalSpeechEvent) -> Void) {
            locales.append(locale.identifier)
            self.report = report
        }
        func caption(_ text: String, id: String = "first") {
            report?(.caption(MeetCaption(id: id, speaker: "Mac input", text: text)))
        }
        func finish(_ completion: @escaping () -> Void) { complete = completion }
        func stop() { stops += 1 }
    }

    private let stream = Stream()
    private var focused = true
    private var inserted = [String]()
    private var keys = [PadAction]()

    private func session(ready: Bool = true, hasField: Bool = true) -> VoiceInputSession {
        let speech = LocalSpeech(
            route: { MacInput(uid: "fake", name: "Test input") },
            speechAccess: { $0(true) }, micAccess: { $0(true) }, makeStream: { [stream] in stream })
        let field = VoiceDestination(
            isCurrent: { [unowned self] in focused },
            insert: { [unowned self] text in inserted.append(text); return true },
            key: { [unowned self] key in keys.append(key); return true })
        return VoiceInputSession(speech: speech, destination: { hasField ? field : nil }, ready: { ready })
    }

    func testOnlyOwnerReleaseCommitsFinalRevisionAndNeverQueuesReturn() {
        let input = session()
        input.press(.r2, action: .talk, language: .english)
        XCTAssertEqual(input.phase, .opening)
        stream.report?(.ready)
        XCTAssertEqual(input.phase, .listening)
        stream.caption("git star")
        input.press(.cross, action: .send, language: .english)
        input.press(.l2, action: .talk, language: .japanese)
        input.release(.l2)
        XCTAssertNil(stream.complete)
        XCTAssertEqual(stream.locales, ["en-US"])
        input.release(.r2)
        XCTAssertEqual(input.phase, .finishing)
        input.press(.cross, action: .send, language: .english)
        input.press(.up, action: .up, language: .english)
        stream.caption("git status")
        stream.caption("--short", id: "tail")
        XCTAssertTrue(inserted.isEmpty)
        stream.complete?()
        stream.complete?()
        input.release(.r2)
        XCTAssertEqual(input.phase, .idle)
        XCTAssertEqual(inserted, ["git status --short"])
        XCTAssertTrue(keys.isEmpty)
        input.press(.cross, action: .send, language: .english)
        XCTAssertEqual(keys, [.send])
    }

    func testOnlyOriginalGeneralInputSourceCanFinishDictation() {
        let input = session()
        let sources: [ChatInput] = [.pad(.r2), .desktop(.key(2)), .desktop(.mouse(2)), .desktop(.mouse(3))]
        for (index, owner) in sources.enumerated() {
            stream.complete = nil
            input.press(source: owner, action: .talk, language: .english)
            stream.report?(.ready)
            stream.caption("draft \(index)")
            for other in sources where other != owner {
                input.press(source: other, action: .talk, language: .chinese)
                input.release(source: other)
                input.press(source: other, action: .send, language: .english)
                XCTAssertNil(stream.complete)
                XCTAssertEqual(input.phase, .listening)
            }
            input.release(source: owner)
            XCTAssertEqual(input.phase, .finishing)
            input.cancelDesktopHold()
            stream.complete?()
            XCTAssertEqual(input.phase, .idle)
            XCTAssertEqual(inserted.count, index + 1)
            XCTAssertEqual(inserted.last, "draft \(index)")
        }
        XCTAssertTrue(keys.isEmpty)
    }

    func testDesktopReconfigurationDiscardsOnlyUnreleasedDesktopSpeech() {
        let input = session()
        for trigger in [DesktopTrigger.mouse(2), .key(2)] {
            input.press(source: .desktop(trigger), action: .talk, language: .english)
            if trigger == .mouse(2) { stream.report?(.ready) }
            stream.caption("unreleased")
            let late = stream.report
            input.cancelDesktopHold()
            late?(.ready)
            input.release(source: .desktop(trigger))
            XCTAssertEqual(input.phase, .idle)
            XCTAssertNil(stream.complete)
        }
        XCTAssertEqual(stream.stops, 2)
        XCTAssertTrue(inserted.isEmpty)
        input.press(.r2, action: .talk, language: .english)
        stream.report?(.ready)
        stream.caption("controller")
        input.cancelDesktopHold()
        XCTAssertEqual(input.phase, .listening)
        input.release(.r2)
        stream.complete?()
        XCTAssertEqual(inserted, ["controller"])
        XCTAssertTrue(keys.isEmpty)
    }

    func testFocusChangesAtStartReleaseAndFinalRevisionDiscardSpeech() {
        let input = session()
        for stage in [VoicePhase.opening, .listening, .finishing] {
            focused = true
            input.press(.r2, action: .talk, language: .chinese)
            if stage != .opening { stream.report?(.ready) }
            stream.caption("不要输入")
            if stage == .finishing { input.release(.r2) }
            focused = false
            switch stage {
            case .opening: stream.report?(.ready)
            case .listening: input.release(.r2)
            case .finishing: stream.complete?()
            case .idle: XCTFail("Unexpected idle stage")
            }
            XCTAssertEqual(input.phase, .idle)
        }
        XCTAssertEqual(stream.stops, 3)
        XCTAssertTrue(inserted.isEmpty)
        XCTAssertTrue(keys.isEmpty)
    }

    func testCancelThenRestartRejectsOldRecognitionAndCompletion() {
        let input = session()
        input.press(.r2, action: .talk, language: .chinese)
        stream.report?(.ready)
        stream.caption("旧内容")
        input.release(.r2)
        let late = stream.report
        let complete = stream.complete
        input.cancel()
        input.press(.r2, action: .talk, language: .japanese)
        stream.report?(.ready)
        stream.caption("おはよう")
        input.release(.r2)
        late?(.caption(MeetCaption(id: "late", speaker: "Mac input", text: "stale")))
        complete?()
        XCTAssertTrue(inserted.isEmpty)
        XCTAssertEqual(input.phase, .finishing)
        stream.caption("ございます", id: "tail")
        stream.complete?()
        XCTAssertEqual(stream.locales, ["zh-CN", "ja-JP"])
        XCTAssertEqual(inserted, ["おはようございます"])
    }

    func testFailureAndSilenceLeaveNoPartialText() {
        let input = session()
        input.press(.r2, action: .talk, language: .chinese)
        stream.report?(.ready)
        stream.caption("partial")
        input.release(.r2)
        stream.report?(.failed("Input changed"))
        stream.complete?()
        XCTAssertEqual(input.phase, .idle)
        input.press(.r2, action: .talk, language: .chinese)
        input.release(.r2)
        stream.complete?()
        XCTAssertEqual(input.phase, .idle)
        XCTAssertTrue(inserted.isEmpty)
        XCTAssertTrue(keys.isEmpty)
    }

    func testNoPermissionOrNoFieldPreventsCapture() {
        let unconfigured = session(ready: false)
        unconfigured.press(.r2, action: .talk, language: .chinese)
        XCTAssertEqual(unconfigured.phase, .idle)
        let missing = session(hasField: false)
        missing.press(.r2, action: .talk, language: .english)
        missing.press(.cross, action: .send, language: .english)
        missing.press(.left, action: .left, language: .english)
        XCTAssertEqual(missing.phase, .idle)
        XCTAssertTrue(stream.locales.isEmpty)
        XCTAssertTrue(keys.isEmpty)
    }

    func testNativeArrowsAndReturnAreIndependentOfSpeechPermissions() throws {
        let input = session(ready: false)
        let expected: [(PadKey, PadAction, Int)] = [
            (.up, .up, kVK_UpArrow), (.down, .down, kVK_DownArrow),
            (.left, .left, kVK_LeftArrow), (.right, .right, kVK_RightArrow),
            (.cross, .send, kVK_Return),
        ]
        for (key, action, code) in expected {
            input.press(key, action: action, language: .english)
            input.release(key)
            let stroke = try XCTUnwrap(VoiceDestination.stroke(action))
            XCTAssertEqual(Int(stroke.code), code)
            XCTAssertTrue(stroke.modifiers.isEmpty)
        }
        input.press(.square, action: .steer, language: .english)
        XCTAssertNil(VoiceDestination.stroke(.steer))
        XCTAssertEqual(keys, expected.map { $0.1 })
        XCTAssertTrue(stream.locales.isEmpty)
    }

    func testDraftKeepsSegmentOrderAndRemovesTerminalControls() {
        var draft = VoiceDraft()
        draft.receive(MeetCaption(id: "one", speaker: "Mac input", text: "你好"))
        draft.receive(MeetCaption(id: "two", speaker: "Mac input", text: "世界\r\n"))
        draft.receive(MeetCaption(id: "one", speaker: "Mac input", text: "您好"))
        XCTAssertEqual(draft.line(language: .chinese), "您好世界")
        XCTAssertEqual(VoiceDraft.singleLine("\tescape\u{1b}\r\nnext\u{2028}line\u{0}"), "escape next line")
        XCTAssertEqual(VoiceDraft.singleLine("\n\r\u{3}\t"), "")
        XCTAssertEqual(VoiceDraft.singleLine("👩‍💻"), "👩‍💻")
    }

    func testUnicodeChunksPreserveGraphemesAndBoundEventLength() throws {
        let prefix = String(repeating: "中", count: 19)
        let sample = prefix + "👩‍💻かなe\u{301}" + prefix
        let chunks = try XCTUnwrap(VoiceDestination.chunks(sample))
        XCTAssertEqual(chunks.first, Array(prefix.utf16))
        XCTAssertTrue(chunks.allSatisfy { (1...20).contains($0.count) })
        XCTAssertEqual(chunks.flatMap { $0 }, Array(sample.utf16))
        XCTAssertNil(VoiceDestination.chunks("a" + String(repeating: "\u{301}", count: 25)))
    }

    func testSecureOrDisabledControlsOverrideTerminalAndEditability() {
        func accepts(_ role: String, password: Bool = false, enabled: Bool = true,
            writable: Bool = false, terminal: Bool = false, secure: Bool = false) -> Bool {
            VoiceDestination.accepts(role: role, subrole: password ? "AXSecureTextField" : nil,
                enabled: enabled, writable: writable, terminal: terminal, secure: secure)
        }
        XCTAssertTrue(accepts("AXTextArea"))
        XCTAssertFalse(VoiceDestination.accepts(role: "AXTextArea", subrole: nil, enabled: true,
            writable: false, terminal: false, secure: false, editable: false))
        XCTAssertTrue(accepts("AXGroup", terminal: true))
        XCTAssertTrue(accepts("AXScrollArea", writable: true))
        XCTAssertFalse(accepts("AXGroup"))
        XCTAssertFalse(accepts("AXButton", terminal: true))
        XCTAssertFalse(accepts("AXTextField", password: true, writable: true))
        XCTAssertFalse(accepts("AXGroup", writable: true, terminal: true, secure: true))
        XCTAssertFalse(accepts("AXTextArea", enabled: false, writable: true))
    }
}
