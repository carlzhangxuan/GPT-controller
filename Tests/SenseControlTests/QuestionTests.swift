import XCTest

@testable import SenseControl

final class QuestionTests: XCTestCase {
    typealias Controls = ChatControls<Int>
    func item(_ id: Int, _ name: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat = 60) -> Controls.Control {
        .init(node: id, names: [name], frame: CGRect(x: x, y: y, width: width, height: 30))
    }

    private var main: Controls {
        var c = Controls(profile: .builtIn)
        c.fields = [item(1, "Ask ChatGPT", 100, 600, 500)]
        c.buttons = [item(2, "Dictate", 540, 650), item(3, "Send", 610, 650)]
        c.focused = 1
        return c
    }

    func testMainEditorAndQuestionSendCoexist() {
        var c = main
        c.fields.append(item(4, "Type here", 100, 410, 500))
        c.buttons += [item(5, "Skip", 100, 480), item(6, "Send", 595, 480)]
        XCTAssertEqual(c.editor?.node, 1)
        XCTAssertEqual(c.question?.field?.node, 4)
        XCTAssertEqual(c.question?.action?.node, 6)
        c.buttons[3].enabled = false
        XCTAssertEqual(c.question?.action?.enabled, false)
        XCTAssertNotEqual(c.question?.action?.node, 3)
    }

    func testAnswerFieldSurvivesDisappearingPlaceholder() {
        var c = main
        c.fields.append(item(4, "", 100, 410, 500))
        c.buttons.append(item(5, "Skip", 120, 480))
        XCTAssertEqual(c.question?.field?.node, 4)
        XCTAssertNil(c.question?.action)
        c.answerField = c.question?.field?.node
        c.buttons[2] = item(6, "Submit ⏎", 590, 480)
        XCTAssertEqual(c.question?.action?.node, 6)
        c.answerField = nil
        XCTAssertNil(c.question)
    }

    func testQuestionActionsIncludeKeyboardHintAndMultipleSteps() {
        for name in ["Submit ⏎", "Send", "Continue", "Next", "Send answer", "Submit answers", "SUBMIT ↩"] {
            var c = main
            c.fields.append(item(4, "Type your answer", 100, 410, 510))
            c.buttons.append(item(5, name, 580, 480))
            XCTAssertEqual(c.question?.action?.node, 5, name)
        }
    }

    func testNeverUseRegularSendWhenCardNotReady() {
        var c = main
        c.fields.append(item(4, "Type here", 100, 410, 500))
        for name in [
            "Skip", "Dismiss", "Next question", "Always allow", "Approve", "Delete", "Send and run", "Steer",
        ] {
            c.buttons.append(item(5, name, 580, 490))
        }
        XCTAssertEqual(c.question?.field?.node, 4)
        XCTAssertNil(c.question?.action)
    }

    func testPlainSendAndUnrelatedControlsAreNotQuestions() {
        var c = main
        c.buttons += [item(7, "Dismiss", 120, 240), item(8, "Continue", 580, 90), item(9, "Skip", 700, 650)]
        XCTAssertNil(c.question)
        XCTAssertEqual(c.editor?.node, 1)
    }

    func testUnclearQuestionActionsRemainBlocked() {
        var c = main
        c.fields.append(item(4, "Type here", 100, 410, 500))
        c.buttons += [item(5, "Submit", 510, 480), item(6, "Send", 600, 480)]
        XCTAssertNotNil(c.question)
        XCTAssertNil(c.question?.action)
    }

    func testProfileMigrationAndRejectOverlappingControls() throws {
        var profile = MappingProfile.builtIn
        profile.questionCard = nil
        let legacy = try MappingProfile.decode(profile.encoded())
        XCTAssertTrue(legacy.questions.actions.contains("Submit"))
        var p = Preferences()
        p.applyProfile(legacy)
        XCTAssertNotNil(p.exportProfile().questionCard)
        profile = .builtIn
        for wrong in ["Approve", "Cancel", "Skip", "Delete", "Allow", "Steer", ""] {
            profile.questionCard?.actions = [wrong]
            XCTAssertThrowsError(try profile.validate())
        }
    }

    func testDelayOnlyProtectsExplicitSendAfterRelease() {
        var gate = VoiceGate()
        gate.lockAfterDictation(now: 1)
        XCTAssertEqual(gate.remainingSettleTime(now: 1.05), 0.35, accuracy: 0.001)
        XCTAssertFalse(gate.allowSend(now: 1.1))
        XCTAssertEqual(gate.remainingSettleTime(now: 1.45), 0)
        XCTAssertTrue(gate.allowSend(now: 1.45))
        XCTAssertFalse(gate.allowSend(now: 1.5))
        XCTAssertEqual(gate.remainingSettleTime(now: 1.5), 0)
    }
}
