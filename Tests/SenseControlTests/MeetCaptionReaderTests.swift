import AppKit
import XCTest

@testable import SenseControl

final class MeetCaptionReaderTests: XCTestCase {
    private typealias Failure = MeetCaptionReader.Failure
    private final class Page {
        var source = MeetCaptionSource<Int>()
        var window = 1
        var url = URL(string: "https://meet.google.com/abc-defg-hij?authuser=1")!
        var visitedText = [Int]()
        var hidden = Set<Int>()
        var offscreen = Set<Int>()
        var nodes: [Int: [String: Any]] = [
            1: ["AXRole": "AXWindow", "AXChildren": [2]],
            2: ["AXRole": "AXWebArea", "AXChildren": [3, 4]],
            3: ["AXRole": "AXToolbar", "AXChildren": [5]],
            4: ["AXRole": "AXGroup", "AXSubrole": "AXLandmarkRegion", "AXDescription": "Captions",
                "AXChildren": [10, 20, 30]],
            5: ["AXRole": "AXButton", "AXDescription": "Leave call"],
            10: ["AXRole": "AXGroup", "AXChildren": [11, 12]],
            11: ["AXRole": "AXGroup", "AXChildren": [13, 14]],
            12: ["AXRole": "AXGroup", "AXChildren": [15]],
            13: ["AXRole": "AXImage"],
            14: ["AXRole": "AXStaticText", "AXValue": "Alex"],
            15: ["AXRole": "AXStaticText", "AXValue": "Can you  hear\nme?"],
            20: ["AXRole": "AXGroup", "AXChildren": [21, 22]],
            21: ["AXRole": "AXStaticText", "AXValue": "你"],
            22: ["AXRole": "AXStaticText", "AXValue": "谢谢。"],
            30: ["AXRole": "AXGroup", "AXChildren": [31]],
            31: ["AXRole": "AXButton", "AXTitle": "Jump to bottom"],
        ]

        func read(afterText: () -> Void = {}) throws -> [MeetCaption] {
            try source.snapshot(
                window: { self.window }, address: { _ in self.url },
                attribute: { node, key -> Any? in
                    if key == "AXValue" {
                        self.visitedText.append(node)
                        afterText()
                    }
                    if key == "AXHidden" { return self.hidden.contains(node) }
                    return self.nodes[node]?[key]
                }, frame: { node in
                    CGRect(x: 0, y: self.offscreen.contains(node) ? 1000 : 0, width: 300, height: 80)
                })
        }
    }

    func testOnlyVisibleSpeakerTurnsAreReadAcrossBothLanguages() throws {
        let page = Page()
        let turns = try page.read()
        XCTAssertEqual(turns.map(\.speaker), ["Alex", "你"])
        XCTAssertEqual(turns.map(\.text), ["Can you hear me?", "谢谢。"])
        XCTAssertNotEqual(turns[0].id, turns[1].id)
        page.nodes[4]?["AXSubrole"] = "AXDocumentRegion"
        page.nodes[4]?["AXDescription"] = "字幕"
        page.nodes[5]?["AXDescription"] = "退出通话"
        page.offscreen.insert(10)
        page.visitedText = []
        XCTAssertEqual(try page.read(), [turns[1]])
        XCTAssertEqual(page.visitedText, [21, 22])
        page.hidden.insert(20)
        XCTAssertTrue(try page.read().isEmpty)
    }

    func testMultipleFlattenedTurnsNeedCompletePairs() throws {
        let page = Page()
        page.nodes[4]?["AXChildren"] = [14, 15, 21, 22]
        let turns = try page.read()
        XCTAssertEqual(turns.map(\.speaker), ["Alex", "你"])
        page.nodes[4]?["AXChildren"] = [14, 15, 21]
        XCTAssertTrue(try page.read().isEmpty)
    }

    func testStableIdentityForCorrectionsAndNewIdentityForNewSpeakerOrTurn() throws {
        let page = Page()
        let first = try page.read()
        page.nodes[12]?["AXChildren"] = [16]
        page.nodes[16] = ["AXRole": "AXStaticText", "AXValue": "Can you hear us?"]
        let corrected = try page.read()
        XCTAssertEqual(first.map(\.id), corrected.map(\.id))
        XCTAssertEqual(corrected.first?.text, "Can you hear us?")
        page.nodes[14]?["AXValue"] = "Other person"
        XCTAssertNotEqual(try page.read().first?.id, first.first?.id)
        page.nodes[40] = page.nodes[20]
        page.nodes[4]?["AXChildren"] = [20, 40]
        let separate = try page.read()
        XCTAssertEqual(separate.map(\.speaker), ["你", "你"])
        XCTAssertNotEqual(separate.first?.id, separate.last?.id)
    }

    func testChatOrdinaryTextEmbeddedFramesAndOtherRegionsAreNeverRead() throws {
        for attributes in [
            ["AXRole": "AXWebArea"],
            ["AXRole": "AXGroup", "AXSubrole": "AXApplicationLog", "AXDescription": "Captions"],
            ["AXRole": "AXGroup", "AXSubrole": "AXLandmarkRegion", "AXDescription": "In-call messages"],
            ["AXRole": "AXGroup", "AXSubrole": "AXLandmarkRegion",
                "AXDescription": "In-call messages", "AXTitle": "Captions"],
            ["AXRole": "AXGroup", "AXDescription": "Captions", "AXARIALive": "polite"],
            ["AXRole": "AXTextArea", "AXDescription": "Captions"],
            ["AXRole": "AXButton", "AXDescription": "Captions"],
        ] {
            let page = Page()
            page.nodes[4] = attributes
            page.nodes[4]?["AXChildren"] = [10, 20]
            XCTAssertTrue(try page.read().isEmpty)
            XCTAssertTrue(page.visitedText.isEmpty)
        }
        let page = Page()
        page.nodes[2]?["AXChildren"] = [3, 10, 20]
        XCTAssertTrue(try page.read().isEmpty)
        XCTAssertTrue(page.visitedText.isEmpty)
    }

    func testNestedWidgetsAndEditableTextAreExcludedEvenInsideTheCaptionsRegion() throws {
        let page = Page()
        page.nodes[41] = ["AXRole": "AXWebArea", "AXChildren": [10]]
        page.nodes[42] = ["AXRole": "AXGroup", "AXSubrole": "AXApplicationLog", "AXChildren": [10]]
        page.nodes[43] = ["AXRole": "AXGroup", "AXEditable": true, "AXChildren": [10]]
        page.nodes[44] = ["AXRole": "AXTextField", "AXChildren": [10]]
        page.nodes[4]?["AXChildren"] = [41, 42, 43, 44, 20]
        XCTAssertEqual(try page.read().map(\.text), ["谢谢。"])
        XCTAssertEqual(page.visitedText, [21, 22])
    }

    func testFailedScanKeepsIdentityButAnEmptyPanelEndsTheTurn() throws {
        let page = Page()
        let original = try page.read()
        page.nodes[2]?["AXChildren"] = [4]
        XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .call) }
        page.nodes[2]?["AXChildren"] = [3, 4]
        XCTAssertEqual(try page.read(), original)
        page.nodes[4]?["AXChildren"] = [30]
        XCTAssertTrue(try page.read().isEmpty)
        page.nodes[4]?["AXChildren"] = [10]
        XCTAssertNotEqual(try page.read().first?.id, original.first?.id)
    }

    func testRejectsDuplicatePanelsNoCallAndMultipleDocumentsBeforeReadingText() {
        let page = Page()
        page.nodes[41] = page.nodes[4]
        page.nodes[2]?["AXChildren"] = [3, 4, 41]
        XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .ambiguous) }
        page.nodes[2]?["AXChildren"] = [4]
        XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .call) }
        page.nodes[8] = ["AXRole": "AXWebArea"]
        page.nodes[1]?["AXChildren"] = [2, 8]
        XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .document) }
        XCTAssertTrue(page.visitedText.isEmpty)
    }

    func testNeverRebindsToAnotherTabWindowRoomOrAccount() throws {
        let page = Page()
        _ = try page.read()
        page.visitedText = []
        page.window = 9
        XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .changed) }
        page.window = 1
        page.nodes[8] = page.nodes[2]
        page.nodes[1]?["AXChildren"] = [8]
        XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .changed) }
        page.nodes[1]?["AXChildren"] = [2]
        for url in ["https://meet.google.com/zzz-zzzz-zzz?authuser=1",
            "https://meet.google.com/abc-defg-hij?authuser=2", "https://example.com/abc-defg-hij"]
        {
            page.url = URL(string: url)!
            XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .changed) }
        }
        XCTAssertTrue(page.visitedText.isEmpty)
    }

    func testSwitchDuringReadDiscardsSnapshot() {
        let page = Page()
        XCTAssertThrowsError(try page.read { page.window = 9 }) { XCTAssertEqual($0 as? Failure, .changed) }
    }
}
