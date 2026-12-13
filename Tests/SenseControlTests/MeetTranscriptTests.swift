import XCTest

@testable import SenseControl

final class MeetTranscriptTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 100)
    private let later = Date(timeIntervalSince1970: 101)
    private var transcript = MeetTranscript()

    private func caption(_ text: String, _ id: String = "a", _ speaker: String = "Alex") -> MeetCaption {
        MeetCaption(id: id, speaker: speaker, text: text)
    }

    private var text: [String] { transcript.lines.map(\.text) }

    func testGrowingCaptionKeepsIdentityThroughCorrections() throws {
        transcript.ingest([caption("We need four")], at: start)
        let original = try XCTUnwrap(transcript.lines.first)
        transcript.ingest([caption("We need more. Is it ready")], at: later)
        let second = try XCTUnwrap(transcript.lines.last)
        transcript.ingest([caption("We need more. Is it ready?")], at: later.addingTimeInterval(1))
        XCTAssertEqual(text, ["We need more.", "Is it ready?"])
        XCTAssertEqual(transcript.lines.map(\.id), [original.id, second.id])
        XCTAssertEqual(transcript.lines.map(\.time), [start, later])
    }

    func testRepeatedSnapshotAndWhitespaceDoNotAddLines() {
        transcript.ingest([caption("  First.\n Second. ")], at: start)
        let original = transcript.lines
        transcript.ingest([caption("First. Second."), caption("  ", "b")], at: later)
        XCTAssertEqual(transcript.lines, original)
        XCTAssertEqual(text, ["First.", "Second."])
    }

    func testMixedPunctuationAndQuotedSpeech() {
        transcript.ingest([caption("Dr. Lee paid 2.50. OK?! “Yes.” 他说：「收到！」明天呢？确定。")], at: start)
        XCTAssertEqual(text, ["Dr. Lee paid 2.50.", "OK?!", "“Yes.”", "他说：「收到！」", "明天呢？", "确定。"])
    }

    func testScrolledSentencesKeepHistoryAndTimestamps() {
        transcript.ingest([caption("First. Second. Third")], at: start)
        let ids = transcript.lines.map(\.id)
        transcript.ingest([caption("Second. Third. Fourth.")], at: later)
        XCTAssertEqual(text, ["First.", "Second.", "Third.", "Fourth."])
        XCTAssertEqual(Array(transcript.lines.prefix(3).map(\.id)), ids)
        XCTAssertEqual(transcript.lines.map(\.time), [start, start, start, later])
    }

    func testScrollInMiddleOfSentenceAndReviseTail() {
        transcript.ingest([caption("First. Go to the blue room")], at: start)
        let id = transcript.lines.last?.id
        transcript.ingest([caption("blue room on Tuesday")], at: later)
        transcript.ingest([caption("blue room on Wednesday.")], at: later)
        XCTAssertEqual(text, ["First.", "Go to the blue room on Wednesday."])
        XCTAssertEqual(transcript.lines.last?.id, id)
        XCTAssertEqual(transcript.lines.last?.time, start)
    }

    func testChinesePartialRollAndNewStatementWithNoOverlap() {
        transcript.ingest([caption("计划明天上午")], at: start)
        transcript.ingest([caption("明天上午出发。")], at: later)
        transcript.ingest([caption("车票买好了！")], at: later)
        XCTAssertEqual(text, ["计划明天上午出发。", "车票买好了！"])
        XCTAssertEqual(transcript.lines.map(\.time), [start, later])
    }

    func testRepeatedWordsInDistinctTurnsRemainDistinct() {
        transcript.ingest([caption("Right. Right.")], at: start)
        transcript.ingest([], at: start)
        transcript.ingest([caption("Right.")], at: later)
        transcript.ingest([caption("Right.", "b")], at: later)
        transcript.ingest([caption("Right.", "b", "Taylor")], at: later)
        XCTAssertEqual(text, Array(repeating: "Right.", count: 5))
        XCTAssertEqual(Set(transcript.lines.map(\.id)).count, 5)
        XCTAssertEqual(transcript.lines.last?.speaker, "Taylor")
    }

    func testConcurrentSpeakersCanReviseWithoutReordering() {
        let reply = caption("Fine.", "b", "Taylor")
        transcript.ingest([caption("How"), reply], at: start)
        let original = transcript.lines
        transcript.ingest([caption("How are you?"), reply], at: later)
        XCTAssertEqual(text, ["How are you?", "Fine."])
        XCTAssertEqual(transcript.lines.map(\.id), original.map(\.id))
        XCTAssertEqual(transcript.lines.last, original.last)
    }

    func testRingOfRecentTurnsAndIndependentTranscript() {
        for i in 0..<320 {
            transcript.ingest([caption("Line \(i).", String(i))], at: start)
        }
        XCTAssertEqual(transcript.lines.count, 300)
        XCTAssertEqual(text.first, "Line 20.")
        XCTAssertEqual(text.last, "Line 319.")
        XCTAssertTrue(MeetTranscript().lines.isEmpty)
    }

    func testLongCumulativeCaptionDoesNotRecycleIdsFromExpiredLines() {
        let initial = (0...300).map { "Sentence \($0)." }.joined(separator: " ")
        transcript.ingest([caption(initial)], at: start)
        let kept = Array(transcript.lines.dropFirst())
        transcript.ingest([caption(initial + " Sentence 301.")], at: later)
        XCTAssertEqual(transcript.lines.count, 300)
        XCTAssertEqual(Array(transcript.lines.dropLast()), kept)
        XCTAssertEqual(transcript.lines.last?.time, later)
    }
}
