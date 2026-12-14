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
        var ccValueReads = 0
        var microphoneOn: Bool?
        var visitedChildren = Set<Int>()
        var hidden = Set<Int>()
        var offscreen = Set<Int>()
        var onWindowRead: (() -> Void)?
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

        private func attribute(_ node: Int, _ key: String) -> Any? {
            if key == "AXValue" {
                if node == 6 { ccValueReads += 1 } else { visitedText.append(node) }
            }
            if key == "AXChildren" { visitedChildren.insert(node) }
            if key == "AXHidden" { return hidden.contains(node) }
            return nodes[node]?[key]
        }

        private func frame(_ node: Int) -> CGRect {
            CGRect(x: 0, y: offscreen.contains(node) ? 1000 : 0, width: 300, height: 80)
        }

        func probe() throws -> MeetReadiness.Stage {
            let result = try source.scan(capture: false,
                window: { self.window }, address: { _ in self.url }, attribute: attribute, frame: frame)
            XCTAssertTrue(result.rows.isEmpty)
            XCTAssertTrue(visitedText.isEmpty)
            microphoneOn = result.microphoneOn
            return result.stage
        }

        func read(afterText: () -> Void = {}) throws -> [MeetCaption] {
            try source.snapshot(window: {
                self.onWindowRead?()
                return self.window
            }, address: { _ in self.url },
                attribute: { node, key in
                    if key == "AXValue" && node != 6 { afterText() }
                    return self.attribute(node, key)
                }, frame: frame)
        }

        func cc(_ name: String, role: String = "AXButton") {
            nodes[3]?["AXChildren"] = [5, 6]
            nodes[6] = ["AXRole": role, "AXDescription": name]
        }

        func mic(_ name: String) {
            nodes[3]?["AXChildren"] = [5, 7]
            nodes[7] = ["AXRole": "AXButton", "AXDescription": name, "AXEnabled": true]
        }
    }

    func testMicrophoneProbeFollowsLocalizedActionsWithoutReadingCaptions() throws {
        let page = Page()
        page.nodes[3] = ["AXRole": "AXRegion", "AXTitle": "通话控件"]
        for (name, expected) in [
            ("Turn on microphone (⌘ + D)", false), ("关闭麦克风（⌘D）", true),
            ("开启麦克风", false), ("マイクをオフにする", true),
        ] {
            page.mic(name)
            XCTAssertEqual(try page.probe(), .ready)
            XCTAssertEqual(page.microphoneOn, expected)
        }
        page.nodes[2]?["AXChildren"] = [3]
        page.nodes[7]?["AXDescription"] = nil
        page.nodes[7]?["AXHelp"] = "Unmute microphone"
        XCTAssertEqual(try page.probe(), .captionsUnknown)
        XCTAssertEqual(page.microphoneOn, false)
        XCTAssertFalse(page.visitedChildren.contains(4))
        XCTAssertTrue(page.visitedText.isEmpty)
    }

    func testMicrophoneProbeAllowsPreviewControlsAndRejectsParticipantButtons() throws {
        let page = Page()
        page.mic("Turn off microphone")
        page.nodes[3]?["AXRole"] = "AXGroup"
        page.nodes[5]?["AXDescription"] = "立即加入"
        XCTAssertEqual(try page.probe(), .preview)
        XCTAssertEqual(page.microphoneOn, true)
        page.nodes[5]?["AXDescription"] = "Leave call"
        XCTAssertEqual(try page.probe(), .ready)
        XCTAssertNil(page.microphoneOn)
        page.nodes[3]?["AXRole"] = "AXToolbar"
        page.nodes[3]?["AXChildren"] = [7]
        XCTAssertEqual(try page.probe(), .unavailable)
        XCTAssertNil(page.microphoneOn)
        page.nodes[3]?["AXChildren"] = [5, 7, 8]
        page.nodes[8] = ["AXRole": "AXButton", "AXTitle": "Join now"]
        XCTAssertEqual(try page.probe(), .unavailable)
        XCTAssertNil(page.microphoneOn)
    }

    func testMicrophoneProbeDropsStaleAmbiguousOrUnavailableControls() throws {
        let page = Page()
        page.mic("Turn on microphone")
        XCTAssertEqual(try page.probe(), .ready)
        XCTAssertEqual(page.microphoneOn, false)
        for (key, value) in [
            ("AXEnabled", false), ("AXEditable", true), ("AXRole", "AXPopUpButton"),
            ("AXTitle", "Audio settings"), ("AXHelp", "Mute microphone"),
        ] as [(String, Any)] {
            page.mic("Turn on microphone")
            page.nodes[7]?[key] = value
            XCTAssertEqual(try page.probe(), .ready)
            XCTAssertNil(page.microphoneOn)
        }
        page.mic("Turn on microphone")
        page.offscreen.insert(7)
        XCTAssertEqual(try page.probe(), .ready)
        XCTAssertNil(page.microphoneOn)
        page.offscreen.remove(7)
        page.hidden.insert(7)
        XCTAssertEqual(try page.probe(), .ready)
        XCTAssertNil(page.microphoneOn)
        page.hidden.remove(7)
        page.nodes[3]?["AXChildren"] = [5, 7, 8]
        page.nodes[8] = page.nodes[7]
        XCTAssertEqual(try page.probe(), .ready)
        XCTAssertNil(page.microphoneOn)
        XCTAssertTrue(page.visitedText.isEmpty)
        XCTAssertFalse(page.visitedChildren.contains(4))
    }

    func testProbeReadsOnlyMetadataAndNeverBindsOrOpensThePanel() throws {
        let page = Page()
        XCTAssertEqual(try page.probe(), .ready)
        XCTAssertFalse(page.visitedChildren.contains(4))
        XCTAssertFalse(page.visitedChildren.contains(10))
        page.url = URL(string: "https://meet.google.com/xyz-uvwx-rst")!
        XCTAssertEqual(try page.probe(), .ready)
        page.url = URL(string: "https://example.com/abc-defg-hij")!
        XCTAssertThrowsError(try page.probe()) { XCTAssertEqual($0 as? Failure, .address) }
        XCTAssertTrue(page.visitedText.isEmpty)
    }

    func testStartRejectsChangedTabBeforeFirstCaptionValue() {
        for change in 0..<3 {
            let page = Page()
            page.source = .init(expected: .init(window: 1, document: 2, url: page.url))
            switch change {
            case 0: page.window = 9
            case 1:
                page.nodes[8] = page.nodes[2]
                page.nodes[1]?["AXChildren"] = [8]
            default: page.url = URL(string: "https://meet.google.com/abc-defg-hij?authuser=2")!
            }
            XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .changed) }
            XCTAssertTrue(page.visitedText.isEmpty)
        }
    }

    func testPreviewAndUnrecognizedCallHaveDistinctResults() throws {
        for label in ["Join now", "Ask to join", "立即加入", "申请加入", "Switch here"] {
            let page = Page()
            page.nodes[5]?["AXDescription"] = label
            XCTAssertEqual(try page.probe(), .preview)
            XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .preview) }
            XCTAssertTrue(page.visitedText.isEmpty)
        }
        let page = Page()
        page.nodes[5]?["AXDescription"] = "Meeting settings"
        XCTAssertEqual(try page.probe(), .unavailable)
        XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .call) }
        XCTAssertTrue(page.visitedText.isEmpty)
    }

    func testCaptionsOffStopsCaptureEvenWithStaleVisibleRows() throws {
        for label in ["Turn on captions (c)", "Show captions", "开启字幕（C）", "打开字幕", "開啟字幕"] {
            let page = Page()
            _ = try page.read()
            page.visitedText = []
            page.cc(label)
            XCTAssertEqual(try page.probe(), .captionsOff)
            XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .captionsOff) }
            XCTAssertTrue(page.visitedText.isEmpty)
        }
    }

    func testEnabledCaptionsCanWaitForSpeechBeforeARegionAppears() throws {
        for (leave, control) in [
            ("Leave call (⌘ + Option + q)", "Turn off captions (c)"),
            ("退出通话", "关闭字幕（c）"), ("離開會議", "關閉字幕"), ("End call", "Hide captions"),
        ] {
            let page = Page()
            page.nodes[2]?["AXChildren"] = [3]
            page.nodes[5]?["AXDescription"] = leave
            page.cc(control, role: "AXCheckBox")
            XCTAssertEqual(try page.probe(), .ready)
            XCTAssertTrue(try page.read().isEmpty)
            XCTAssertTrue(page.visitedText.isEmpty)
            page.nodes[2]?["AXChildren"] = [3, 4]
            XCTAssertEqual(try page.read().count, 2)
        }
    }

    func testAmbiguousOrHiddenCCDoesNotClaimReadiness() throws {
        let page = Page()
        page.nodes[2]?["AXChildren"] = [3]
        page.cc("Captions")
        XCTAssertEqual(try page.probe(), .captionsUnknown)
        page.cc("Turn off captions")
        page.nodes[6]?["AXHelp"] = "Turn on captions"
        XCTAssertEqual(try page.probe(), .captionsUnknown)
        page.cc("Turn off captions")
        page.offscreen.insert(6)
        XCTAssertEqual(try page.probe(), .captionsUnknown)
        page.offscreen.remove(6)
        page.hidden.insert(6)
        XCTAssertEqual(try page.probe(), .captionsUnknown)
        XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .unavailable) }
        XCTAssertTrue(page.visitedText.isEmpty)
    }

    func testChineseCallControlsRegionAndIndependentCaptionsPanel() throws {
        let page = Page()
        page.nodes[3] = ["AXRole": "AXGroup", "AXSubrole": "AXLandmarkRegion", "AXDescription": "通话控件"]
        page.nodes[5]?["AXDescription"] = "退出通话"
        page.cc("字幕和翻译")
        page.nodes[6]?["AXPressed"] = true
        page.nodes[4]?["AXDescription"] = "字幕"
        XCTAssertEqual(try page.probe(), .ready)
        XCTAssertFalse(page.visitedChildren.contains(4))
        XCTAssertEqual(page.ccValueReads, 0)
        XCTAssertEqual(try page.read().map(\.text), ["Can you hear me?", "谢谢。"])
        page.visitedText = []
        page.nodes[6]?["AXPressed"] = false
        XCTAssertEqual(try page.probe(), .captionsOff)
        XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .captionsOff) }
        XCTAssertTrue(page.visitedText.isEmpty)
    }

    func testNeutralToggleNeedsBooleanStateOrAVisiblePanel() throws {
        for (region, label, attribute) in [
            ("通话控件", "字幕和翻译", "AXPressed"),
            ("通話控制項", "字幕與翻譯", "AXPressed"),
            ("Call controls", "Captions and translations", "AXValue"),
            ("In-call controls", "Captions and translation (c)", "AXValue"),
            ("Meeting controls", "Captions & translations", "AXPressed"),
        ] {
            let page = Page()
            page.nodes[2]?["AXChildren"] = [3]
            page.nodes[3] = ["AXRole": "AXRegion", "AXTitle": region]
            page.cc(label, role: attribute == "AXValue" ? "AXCheckBox" : "AXButton")
            XCTAssertEqual(try page.probe(), .captionsUnknown)
            page.ccValueReads = 0
            page.nodes[6]?[attribute] = NSNumber(value: 1)
            XCTAssertEqual(try page.probe(), .ready)
            XCTAssertEqual(page.ccValueReads, attribute == "AXValue" ? 1 : 0)
            XCTAssertTrue(try page.read().isEmpty)
            page.nodes[6]?[attribute] = NSNumber(value: 0)
            XCTAssertEqual(try page.probe(), .captionsOff)
        }
    }

    func testCombinedMenuOpenOrSelectedDoesNotEnableCaptions() throws {
        for name in ["字幕和翻译", "Captions and translations"] {
            let page = Page()
            page.cc(name)
            page.nodes[6]?["AXSelected"] = true
            page.nodes[6]?["AXExpanded"] = true
            page.nodes[6]?["AXValue"] = 1
            page.hidden.insert(4)
            XCTAssertEqual(try page.probe(), .captionsUnknown)
            XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .unavailable) }
            XCTAssertTrue(page.visitedText.isEmpty)
            XCTAssertEqual(page.ccValueReads, 0)
        }
    }

    func testUnselectedTranslationMenuCannotHideTheVisibleCaptionRegion() throws {
        for order in [[3, 4], [4, 3]] {
            let page = Page()
            page.nodes[2]?["AXChildren"] = order
            page.nodes[3] = ["AXRole": "AXGroup", "AXSubrole": "AXLandmarkRegion", "AXDescription": "通话控件"]
            page.nodes[5]?["AXDescription"] = "退出通话"
            page.nodes[4]?["AXDescription"] = "字幕"
            page.cc("字幕和翻译")
            page.nodes[6]?["AXSelected"] = false
            page.nodes[6]?["AXExpanded"] = false
            page.nodes[6]?["AXValue"] = 0
            XCTAssertEqual(try page.probe(), .ready)
            XCTAssertFalse(page.visitedChildren.contains(4))
            XCTAssertEqual(page.ccValueReads, 0)
            page.nodes[6]?["AXHelp"] = "开启字幕（C）"
            XCTAssertEqual(try page.probe(), .captionsOff)
            XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .captionsOff) }
            XCTAssertTrue(page.visitedText.isEmpty)
        }
    }

    func testSelectionDoesNotOverrideCheckboxOrPressedState() throws {
        let page = Page()
        page.nodes[2]?["AXChildren"] = [3]
        page.cc("字幕和翻译", role: "AXCheckBox")
        page.nodes[6]?["AXSelected"] = false
        page.nodes[6]?["AXValue"] = 1
        XCTAssertEqual(try page.probe(), .ready)
        page.nodes[6]?["AXValue"] = 0
        page.nodes[6]?["AXSelected"] = true
        XCTAssertEqual(try page.probe(), .captionsOff)
        page.cc("Captions")
        page.nodes[6]?["AXSelected"] = true
        XCTAssertEqual(try page.probe(), .captionsUnknown)
        page.nodes[6]?["AXSelected"] = false
        page.nodes[6]?["AXPressed"] = true
        XCTAssertEqual(try page.probe(), .ready)
        page.nodes[6]?["AXEnabled"] = false
        XCTAssertEqual(try page.probe(), .captionsUnknown)
    }

    func testInvalidAndContradictoryCCStatesNeverAuthorizeCapture() throws {
        let page = Page()
        page.nodes[2]?["AXChildren"] = [3]
        page.cc("字幕和翻译", role: "AXCheckBox")
        for invalid in ["true", "1", "false", "0", -1, 2, 0.5] as [Any] {
            page.nodes[6]?["AXValue"] = invalid
            XCTAssertEqual(try page.probe(), .captionsUnknown)
        }
        page.nodes[6]?["AXPressed"] = true
        page.nodes[6]?["AXHelp"] = "Turn on captions"
        page.nodes[2]?["AXChildren"] = [3, 4]
        XCTAssertEqual(try page.probe(), .captionsUnknown)
        XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .unavailable) }
        XCTAssertTrue(page.visitedText.isEmpty)
    }

    func testOnlyTheExactVisibleCCToggleMaySupplyANumericValue() throws {
        let page = Page()
        page.nodes[2]?["AXChildren"] = [3]
        for (role, label) in [
            ("AXButton", "Settings"), ("AXButton", "Captions and translations settings"),
            ("AXPopUpButton", "字幕和翻译"), ("AXTextField", "字幕"), ("AXStaticText", "Captions"),
        ] {
            page.cc(label, role: role)
            page.nodes[6]?["AXHelp"] = "Captions"
            page.nodes[6]?["AXValue"] = 1
            XCTAssertEqual(try page.probe(), .captionsUnknown)
        }
        page.cc("Captions")
        page.nodes[6]?["AXTitle"] = "Meeting chat"
        page.nodes[6]?["AXValue"] = 1
        XCTAssertEqual(try page.probe(), .captionsUnknown)
        page.nodes[6]?["AXTitle"] = nil
        page.hidden.insert(6)
        XCTAssertEqual(try page.probe(), .captionsUnknown)
        page.hidden.remove(6)
        page.offscreen.insert(6)
        XCTAssertEqual(try page.probe(), .captionsUnknown)
        XCTAssertEqual(page.ccValueReads, 0)
    }

    func testCaptionToggleNeverSubstitutesForCallMarker() throws {
        let page = Page()
        page.cc("字幕和翻译")
        page.nodes[6]?["AXPressed"] = true
        page.nodes[3]?["AXChildren"] = [6]
        XCTAssertEqual(try page.probe(), .unavailable)
        page.nodes[3]?["AXChildren"] = [5, 6, 7]
        page.nodes[7] = ["AXRole": "AXButton", "AXTitle": "Join now"]
        XCTAssertEqual(try page.probe(), .unavailable)
        XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .call) }
        XCTAssertTrue(page.visitedText.isEmpty)
    }

    func testRegionRolesAndCaptionTextSplitAcrossStaticRuns() throws {
        for (role, subrole, name) in [
            ("AXGroup", "AXLandmarkRegion", "Live captions"),
            ("AXScrollArea", "AXDocumentRegion", "实时字幕"),
            ("AXRegion", "AXUnknown", "Closed Captions"),
        ] {
            let page = Page()
            page.nodes[2]?["AXChildren"] = [40, 4]
            page.nodes[40] = ["AXRole": "AXGroup", "AXSubrole": "AXLandmarkRegion",
                "AXTitle": "Meeting controls", "AXChildren": [3]]
            page.nodes[4]?["AXRole"] = role
            page.nodes[4]?["AXSubrole"] = subrole
            page.nodes[4]?["AXDescription"] = name
            page.nodes[12]?["AXChildren"] = [15, 16]
            page.nodes[16] = ["AXRole": "AXStaticText", "AXValue": "Anyone?"]
            XCTAssertEqual(try page.probe(), .ready)
            XCTAssertEqual(try page.read().first?.text, "Can you hear me? Anyone?")
        }
    }

    func testRegionRelabeledAsChatAfterDiscoveryIsNotRead() {
        let page = Page()
        var checks = 0
        page.onWindowRead = { [weak page] in
            checks += 1
            if checks == 2 { page?.nodes[4]?["AXDescription"] = "In-call messages" }
        }
        XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .busy) }
        XCTAssertTrue(page.visitedText.isEmpty)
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
        XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .structure) }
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
            XCTAssertEqual(try page.probe(), .captionsUnknown)
            XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .unavailable) }
            XCTAssertTrue(page.visitedText.isEmpty)
        }
        let page = Page()
        page.nodes[2]?["AXChildren"] = [3, 10, 20]
        XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .unavailable) }
        page.nodes[2]?["AXChildren"] = [3, 40]
        page.nodes[40] = ["AXRole": "AXGroup", "AXSubrole": "AXLandmarkRegion",
            "AXTitle": "In-call messages", "AXChildren": [4]]
        XCTAssertThrowsError(try page.read()) { XCTAssertEqual($0 as? Failure, .unavailable) }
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

    func testChromeWindowReportsMissingPageDialogOrSplitViewSeparately() {
        let page = Page()
        page.nodes[1]?["AXChildren"] = [Int]()
        XCTAssertThrowsError(try page.probe()) { XCTAssertEqual($0 as? Failure, .noPage) }
        page.nodes[1]?["AXChildren"] = [2, 8]
        for role in ["AXSheet", "AXDialog", "AXAlert"] {
            page.nodes[8] = ["AXRole": role]
            XCTAssertThrowsError(try page.probe()) { XCTAssertEqual($0 as? Failure, .blocked) }
        }
        page.nodes[8] = ["AXRole": "AXWebArea"]
        XCTAssertThrowsError(try page.probe()) { XCTAssertEqual($0 as? Failure, .document) }
        XCTAssertFalse(page.visitedChildren.contains(2))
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
