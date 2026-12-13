import AppKit
import XCTest
@testable import SenseControl

final class ChatScanTests: XCTestCase {
    typealias Snapshot = ChatControls<Int>
    private final class Chat {
        var focus = 2
        var hints = [5, 7]
        var reads = Set<Int>()
        var values = Set<Int>()
        var nodes: [Int: [String: Any]] = [
            1: ["AXRole": "AXWindow", "AXChildren": [2]],
            2: ["AXRole": "AXWebArea", "AXChildren": [3], "AXParent": 1],
            3: ["AXRole": "AXGroup", "AXChildren": [4, 5, 6], "AXParent": 2],
            4: ["AXRole": "AXButton", "AXChildren": [9], "AXParent": 3],
            5: ["AXRole": "AXTextArea", "AXParent": 3],
            6: ["AXRole": "AXToolbar", "AXChildren": [7, 8], "AXParent": 3],
            7: ["AXRole": "AXButton", "AXHelp": "Dictate", "AXParent": 6],
            8: ["AXRole": "AXButton", "AXDescription": "Send message", "AXParent": 6],
            9: ["AXRole": "AXStaticText", "AXValue": "Steer", "AXParent": 4],
        ]
        var frames: [Int: CGRect] = [
            4: CGRect(x: 570, y: 490, width: 70, height: 24),
            5: CGRect(x: 80, y: 545, width: 640, height: 36),
            7: CGRect(x: 630, y: 590, width: 30, height: 30),
            8: CGRect(x: 670, y: 590, width: 30, height: 30),
        ]
        func snapshot(queue: Bool = false, expired: Bool = false) -> Snapshot {
            Snapshot.scan(profile: .builtIn, queue: queue, window: 1, focus: focus, answer: nil,
                hint: { self.hints.indices.contains($0) ? self.hints[$0] : nil }, attribute: { id, key in
                    self.reads.insert(id)
                    if key == "AXValue" { self.values.insert(id) }
                    return self.nodes[id]?[key]
                }, frame: { self.frames[$0] }, expired: { expired })
        }
    }

    func testFocusedWebAreaWithHugeThreadStillFindsSendAndSteer() {
        let chat = Chat()
        chat.nodes[2]?["AXChildren"] = [3] + Array(20...149)
        for i in 20...149 { chat.nodes[i] = ["AXRole": "AXGroup", "AXChildren": Array(i*100...i*100+30)] }
        chat.hints = []
        XCTAssertNil(chat.snapshot().editor)
        XCTAssertNil(chat.snapshot(queue: true).queuedAction)
        chat.hints = [5, 7]
        let draft = chat.snapshot()
        XCTAssertEqual(draft.editor?.node, 5)
        XCTAssertEqual(draft.draftSend?.node, 8)
        XCTAssertNil(draft.question)
        XCTAssertEqual(chat.snapshot(queue: true).queuedAction?.node, 4)
        XCTAssertEqual(chat.values, [9], "Only unnamed button captions, never drafts or messages")
    }

    func testContentEditableGroupAndUnnamedToolbarButton() {
        let chat = Chat()
        chat.nodes[5] = ["AXRole": "AXGroup", "AXDOMIdentifier": "prompt-textarea", "AXParent": 3]
        chat.nodes[8] = ["AXRole": "AXButton", "AXHelp": "Queue message", "AXParent": 6]
        let result = chat.snapshot()
        XCTAssertEqual(result.editor?.node, 5)
        XCTAssertEqual(result.draftSend?.node, 8)
        XCTAssertEqual(chat.snapshot(queue: true).queuedAction?.node, 4)
    }

    func testNoEditorDuringRepaintStillRequiresDistinctRows() {
        let chat = Chat()
        chat.nodes[3]?["AXChildren"] = [4, 6]
        chat.nodes[5] = nil
        XCTAssertNil(chat.snapshot().editor)
        XCTAssertEqual(chat.snapshot().draftSend?.node, 8)
        XCTAssertEqual(chat.snapshot(queue: true).queuedAction?.node, 4)
        chat.frames[4] = chat.frames[8]
        XCTAssertNil(chat.snapshot(queue: true).queuedAction)
        chat.frames[4] = CGRect(x: 570, y: 10, width: 70, height: 24)
        XCTAssertNil(chat.snapshot(queue: true).queuedAction)
        chat.nodes[7]?["AXHelp"] = "Stop dictation"
        XCTAssertNil(chat.snapshot().draftSend)
    }

    func testIgnoreForeignWindowHintAndExpiredScan() {
        let chat = Chat()
        chat.nodes[2]?["AXChildren"] = [20]
        chat.nodes[20] = ["AXRole": "AXStaticText"]
        chat.nodes[3]?["AXParent"] = 10
        chat.nodes[10] = ["AXRole": "AXWindow"]
        XCTAssertNil(chat.snapshot().draftSend)
        XCTAssertNil(chat.snapshot(queue: true).queuedAction)
        XCTAssertTrue(chat.values.isEmpty)
        let expired = chat.snapshot(expired: true)
        XCTAssertTrue(expired.truncated)
        XCTAssertNil(expired.editor)
        XCTAssertNil(expired.draftSend)
    }

    func testDoNotSteerFromTooltipsOnOtherActionsOrCompoundCaptions() {
        let chat = Chat()
        chat.nodes[4]?["AXHelp"] = "Steer"
        chat.nodes[4]?["AXTitle"] = "Delete queued message"
        XCTAssertNil(chat.snapshot(queue: true).queuedAction)
        chat.nodes[4]?["AXTitle"] = nil
        chat.nodes[4]?["AXHelp"] = nil
        chat.nodes[4]?["AXChildren"] = [9, 10]
        XCTAssertNil(chat.snapshot(queue: true).queuedAction)
        chat.nodes[10] = ["AXRole": "AXImage"]
        XCTAssertEqual(chat.snapshot(queue: true).queuedAction?.node, 4)
        chat.nodes[4]?["AXTitle"] = "Steer ⏎"
        XCTAssertEqual(chat.snapshot(queue: true).queuedAction?.node, 4)
        chat.nodes[4]?["AXHidden"] = true
        XCTAssertNil(chat.snapshot(queue: true).queuedAction)
    }

    func testNeverUseAmbiguousOrUnrelatedSendOrQuestionAction() {
        let chat = Chat()
        for name in ["Delete", "Steer", "Transcribe and send", "Approve", "Continue", "Send answer"] {
            chat.nodes[8]?["AXDescription"] = name
            XCTAssertNil(chat.snapshot().draftSend, name)
        }
        chat.nodes[8]?["AXDescription"] = "Send"
        chat.nodes[8]?["AXEnabled"] = false
        XCTAssertEqual(chat.snapshot().draftSend?.enabled, false)
        chat.nodes[8]?["AXEnabled"] = true
        chat.nodes[10] = ["AXRole": "AXButton", "AXTitle": "Send", "AXParent": 6]
        chat.nodes[6]?["AXChildren"] = [7, 8, 10]
        chat.frames[10] = chat.frames[8]?.offsetBy(dx: 40, dy: 0)
        XCTAssertNil(chat.snapshot().draftSend)
        chat.nodes[10]?["AXTitle"] = "Dismiss"
        let ordinary = chat.snapshot()
        XCTAssertNil(ordinary.question, "A disappearing editor placeholder is not a new Question")
        XCTAssertEqual(ordinary.draftSend?.node, 8)
        chat.nodes[5]?["AXPlaceholderValue"] = "Type your answer"
        XCTAssertNotNil(chat.snapshot().question)
        XCTAssertNil(chat.snapshot().draftSend)
    }

    func testFallbackRespectsOverridesAndProfiles() throws {
        var prefs = Preferences()
        var map = ChatKeymap()
        XCTAssertTrue(map.canPressDraftSend(prefs))
        prefs.setShortcut(Shortcut(accelerator: "Cmd+Return"), for: .send)
        XCTAssertFalse(map.canPressDraftSend(prefs))
        prefs.restoreDefaults()
        map.unavailable.insert(.send)
        XCTAssertFalse(map.canPressDraftSend(prefs))
        map.unavailable.removeAll()
        map.overrides[.send] = Shortcut(accelerator: "Ctrl+Return")
        XCTAssertFalse(map.canPressDraftSend(prefs))
        prefs.application = .googleMeet
        XCTAssertFalse(ChatKeymap().canPressDraftSend(prefs))
        var old = MappingProfile.builtIn
        old.composerFields?.sendLabels = nil
        XCTAssertNil(try MappingProfile.decode(old.encoded()).fields.sendLabels)
        old.composerFields?.sendLabels = ["Transcribe and send"]
        XCTAssertThrowsError(try old.validate())
    }

    func testNoFallbackToSearchPasswordOrDisabledInput() {
        let chat = Chat()
        chat.focus = 5
        for subrole in ["AXSecureTextField", "AXSearchField"] {
            chat.nodes[5]?["AXSubrole"] = subrole
            XCTAssertNil(chat.snapshot().editor)
            XCTAssertTrue(chat.snapshot().blockedFocus)
            XCTAssertNil(chat.snapshot().draftSend)
        }
        chat.nodes[5]?["AXSubrole"] = nil
        chat.nodes[5]?["AXEnabled"] = false
        XCTAssertNil(chat.snapshot().editor)
        XCTAssertNil(chat.snapshot().draftSend)
    }

    func testAnotherTextFieldCannotReceiveDraftReturn() {
        let chat = Chat()
        chat.nodes[13] = ["AXRole": "AXTextField", "AXParent": 2, "AXTitle": "Rename"]
        chat.focus = 13
        XCTAssertTrue(chat.snapshot().otherFieldFocused)
        XCTAssertNil(chat.snapshot().draftSend)
    }
}
