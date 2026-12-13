import Combine
import XCTest

@testable import SenseControl

final class RebuttalSessionTests: XCTestCase {
    private final class Stream: SpeechStream {
        var send: ((LocalSpeechEvent) -> Void)?
        var locale: Locale?
        var stopped = false

        func start(uid: String, locale: Locale, report: @escaping (LocalSpeechEvent) -> Void) {
            self.locale = locale
            send = report
        }

        func stop() { stopped = true }

        func speak(_ text: String) {
            send?(.caption(MeetCaption(id: "same", speaker: "Mac input", text: text)))
        }

        func connect(_ session: RebuttalSession) {
            session.source = .mac
            session.startMac(using: LocalSpeech(
                route: { MacInput(uid: "test", name: "Sample") },
                speechAccess: { $0(true) }, micAccess: { $0(true) }, makeStream: { self }))
            send?(.ready)
        }
    }

    func testSelectedRangeInBothDirectionsWithOnlyEarlierContext() throws {
        let lines = ["First", "Second", "Third", "Fourth", "Fifth", "Later"].map {
            MeetUtterance(id: UUID(), speaker: "Alex", time: Date(), text: $0)
        }
        var selection = TranscriptSelection()
        XCTAssertNil(selection.excerpt(in: lines))
        selection.select(lines[4].id)
        selection.select(lines[3].id, extending: true)
        let excerpt = try XCTUnwrap(selection.excerpt(in: lines))
        XCTAssertEqual(excerpt.context.map(\.text), ["Second", "Third"])
        XCTAssertEqual(excerpt.selected.map(\.text), ["Fourth", "Fifth"])
        XCTAssertTrue(excerpt.text.contains("[\(lines[3].clock)] Alex"))
        XCTAssertFalse(excerpt.text.contains("Later"))
        XCTAssertFalse(excerpt.text.contains("First"))
        selection.select(lines[3].id)
        selection.select(lines[4].id, extending: true)
        XCTAssertEqual(selection.excerpt(in: lines)?.text, excerpt.text)
        selection.preceding = 0
        XCTAssertEqual(selection.excerpt(in: lines)?.context.count, 0)
        selection.preceding = 10
        XCTAssertEqual(selection.excerpt(in: lines)?.context.count, 3)
        XCTAssertNil(selection.excerpt(in: Array(lines.dropFirst(4))))
    }

    func testSelectedLineFollowsCorrectionsUntilStop() throws {
        let session = RebuttalSession()
        XCTAssertEqual(session.source, .meet)
        XCTAssertEqual(session.language.locale.identifier, "en-US")
        session.language = .mandarin
        let stream = Stream()
        stream.connect(session)
        XCTAssertEqual(stream.locale?.identifier, "zh-CN")
        XCTAssertEqual(session.state, .live)
        stream.speak("两项建议。第一")
        session.selection.select(try XCTUnwrap(session.lines.last).id)
        stream.speak("两项建议。第一项是成本。")
        XCTAssertEqual(session.excerpt?.selected.first?.text, "第一项是成本。")
        session.stop()
        stream.speak("Late update.")
        XCTAssertTrue(stream.stopped)
        XCTAssertEqual(session.excerpt?.selected.first?.text, "第一项是成本。")
        session.clear()
        XCTAssertTrue(session.lines.isEmpty)
        XCTAssertNil(session.excerpt)
    }

    func testSessionReplacementAndFailureNeverMergeAcrossInputs() {
        let session = RebuttalSession()
        let old = Stream()
        old.connect(session)
        old.speak("Previous call.")
        session.source = .meet
        XCTAssertTrue(old.stopped)
        let new = Stream()
        new.connect(session)
        new.speak("Second call.")
        old.speak("Wrong call.")
        new.send?(.failed("Input changed."))
        XCTAssertEqual(session.state, .failed("Input changed."))
        XCTAssertTrue(new.stopped)
        XCTAssertEqual(session.lines.map(\.text), ["Second call."])
    }

    func testLeavingTabHidingAndPausingStopCaptureAndProfileChangeClearsText() {
        var prefs = Preferences()
        prefs.application = .googleMeet
        let service = Service(preferences: prefs, save: { _ in })
        for event in 0...3 {
            service.tab = 3
            service.prefs.enabled = true
            let stream = Stream()
            stream.connect(service.rebuttal)
            stream.speak("Test.")
            switch event {
            case 0: service.tab = 1
            case 1: service.suspendPanel()
            case 2: service.prefs.enabled = false
            default: service.prefs.application = .chatGPT
            }
            XCTAssertTrue(stream.stopped)
            XCTAssertFalse(service.rebuttal.active)
            XCTAssertEqual(service.rebuttal.lines.isEmpty, event == 3)
        }
    }

    @MainActor
    func testMeetReadAfterSourceChangeIsDiscarded() async {
        let session = RebuttalSession()
        let waiting = expectation(description: "reader started")
        let released = expectation(description: "reader finished")
        let (values, writer) = AsyncStream.makeStream(of: [MeetCaption].self)
        session.startMeet {
            waiting.fulfill()
            var reader = values.makeAsyncIterator()
            _ = await reader.next()
            released.fulfill()
            return [MeetCaption(id: "0", speaker: "A", text: "Wrong meeting.")]
        }
        await fulfillment(of: [waiting], timeout: 2)
        let stream = Stream()
        stream.connect(session)
        stream.speak("Correct.")
        writer.finish()
        await fulfillment(of: [released], timeout: 2)
        await Task.yield()
        XCTAssertEqual(session.lines.map(\.text), ["Correct."])
        XCTAssertEqual(session.state, .live)
        session.stop()
    }

    @MainActor
    func testMeetingErrorStopsInsteadOfFallingBackToMicrophone() async {
        let session = RebuttalSession()
        let failed = expectation(description: "failure reported")
        let subscription = session.$state.sink { state in
            if case .failed = state { failed.fulfill() }
        }
        session.startMeet { throw MeetCaptionReader.Failure.changed }
        await fulfillment(of: [failed], timeout: 2)
        subscription.cancel()
        XCTAssertEqual(session.source, .meet)
        XCTAssertFalse(session.active)
        XCTAssertTrue(session.lines.isEmpty)
    }

    func testToneChoicesRetainDistinctNonColorCues() {
        XCTAssertEqual(RebuttalTone.allCases.map(\.rawValue), ["Gentle", "Firm", "Furious", "Unhinged"])
        XCTAssertEqual(Set(RebuttalTone.allCases.map { $0.badge.face }).count, 4)
    }
}
