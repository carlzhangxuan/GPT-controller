import ControllerCore
import XCTest

@testable import SenseControl

final class SteerTests: XCTestCase {
    func testTapThenHoldResolvesOnceEach() {
        var press = TimedPress<String>()
        let tap = press.begin(.cross, now: 1, duration: 0.5, context: "chat")
        XCTAssertEqual(press.release(.cross, now: 1.07)?.gesture, .tap)
        let hold = press.begin(.cross, now: 1.16, duration: 0.5, context: "chat")
        XCTAssertNil(press.timeout(tap))
        XCTAssertNil(press.release(.r2, now: 1.25))
        let result = press.timeout(hold)
        XCTAssertEqual(result?.gesture, .hold)
        XCTAssertEqual(result?.context, "chat")
        XCTAssertNil(press.timeout(hold))
        XCTAssertNil(press.release(.cross, now: 2.8))
    }

    func testLateTimerNeverTurnsHoldIntoSend() {
        for offset in [0.5, 0.51, 2.0] {
            var press = TimedPress<Int>()
            let token = press.begin(.r1, now: 2, duration: 0.5, context: 42)
            XCTAssertEqual(press.release(.r1, now: 2 + offset)?.gesture, .hold)
            XCTAssertNil(press.timeout(token))
        }
    }

    func testCancelAndRepressIgnoreStaleTimerAndRelease() {
        var press = TimedPress<String>()
        let old = press.begin(.cross, now: 0, duration: 0.5, context: "previous")
        press.cancel()
        XCTAssertNil(press.release(.cross, now: 0.1))
        let fresh = press.begin(.cross, now: 0.2, duration: 0.5, context: "new")
        XCTAssertNil(press.timeout(old))
        XCTAssertEqual(press.timeout(fresh)?.context, "new")
        let pending = press.begin(.cross, now: 1, duration: 0.5, context: "disconnected")
        press.cancel()
        XCTAssertNil(press.timeout(pending))
        XCTAssertNil(press.release(.cross, now: 2))
    }

    func testSearchAndRemapSteerWithSendOrUseDedicatedButton() throws {
        var p = Preferences()
        let map = ChatKeymap()
        XCTAssertEqual(p.holdSendMilliseconds, 0)
        XCTAssertEqual(p[.square], .steer)
        XCTAssertEqual(p[.cross], .send)
        XCTAssertFalse(map.matches("steer", key: .cross, prefs: p))
        for query in ["steer", "queue", "square", "□"] {
            XCTAssertTrue(map.matches(query, key: .square, prefs: p))
        }
        p.holdSendMilliseconds = 500
        for query in ["steer", "queue", "X", "×", "send"] {
            XCTAssertTrue(map.matches(query, key: .cross, prefs: p))
        }
        p.moveDictation(to: .cross)
        XCTAssertFalse(map.matches("steer", key: .cross, prefs: p))
        XCTAssertTrue(map.matches("steer", key: .r2, prefs: p))
        p.holdSendMilliseconds = 0
        XCTAssertFalse(map.matches("steer", key: .r2, prefs: p))
        p[.r3] = .steer
        XCTAssertTrue(map.matches("steer", key: .r3, prefs: p))
        XCTAssertNil(map.shortcut(.steer, p))
        let roundTrip = try MappingProfile.decode(p.exportProfile().encoded())
        XCTAssertEqual(roundTrip.buttons["r3"], .steer)
        XCTAssertEqual(roundTrip.steering.holdSendMilliseconds, 0)
        p.restoreDefaults()
        XCTAssertEqual(p[.cross], .send)
        XCTAssertEqual(p.holdSendMilliseconds, 0)
    }

    func testLegacyProfileAndCustomDelaySurviveImport() throws {
        var profile = MappingProfile.builtIn
        profile.queuedMessage = nil
        var p = Preferences()
        p.applyProfile(try MappingProfile.decode(profile.encoded()))
        XCTAssertEqual(p.holdSendMilliseconds, 0)
        p.holdSendMilliseconds = 750
        let saved = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(saved.holdSendMilliseconds, 750)
        let exported = try MappingProfile.decode(saved.exportProfile().encoded())
        XCTAssertEqual(exported.steering.holdSendMilliseconds, 750)
        XCTAssertTrue(exported.steering.steerLabels.contains("Steer"))
    }

    func testRejectUnsafeQueueSettings() {
        var p = MappingProfile.builtIn
        for label in ["Send", "Submit prompt", "Delete queued message", "Retry", " ", "Cancel"] {
            p.queuedMessage?.steerLabels = [label]
            XCTAssertThrowsError(try p.validate())
        }
        p = .builtIn
        for delay in [-1, 20, 2001] {
            p.queuedMessage?.holdSendMilliseconds = delay
            XCTAssertThrowsError(try p.validate())
        }
        p = .builtIn
        p.queuedMessage?.rowLabels = []
        XCTAssertThrowsError(try p.validate())
    }

    private typealias Controls = ChatControls<Int>
    private func item(_ node: Int, _ label: String, _ x: CGFloat, _ y: CGFloat) -> Controls.Control {
        Controls.Control(node: node, names: [label], frame: CGRect(x: x, y: y, width: 50, height: 26))
    }

    func testOnlyExactQueuedButtonCanSteer() {
        var c = Controls(profile: .builtIn)
        c.buttons = [item(1, "Steer", 620, 710), item(2, "Delete queued message", 665, 465)]
        for name in ["Send", "Steer draft", "Queue", "Submit", "Retry", "Transcribe and send"] {
            c.buttons.append(item(3, name, 610, 465))
        }
        XCTAssertNil(c.queuedAction)
        c.buttons.append(item(4, " STEER ", 595, 466))
        XCTAssertEqual(c.queuedAction?.node, 4)
    }

    func testDisabledLatestSteerDoesNotSkipToEarlierMessage() {
        var c = Controls(profile: .builtIn)
        c.buttons = [
            item(1, "Steer", 630, 490), item(2, "Steer", 630, 420),
            item(3, "Queued message actions", 680, 490), item(4, "Delete queued message", 680, 420),
        ]
        c.buttons[0].enabled = false
        XCTAssertEqual(c.queuedAction?.node, 1)
        XCTAssertEqual(c.queuedAction?.enabled, false)
    }

    func testSeparateTooltipWrappersWithNoGeometry() {
        var c = Controls(profile: .builtIn)
        c.buttons = [
            .init(node: 1, names: ["Steer"], ancestors: [100, 101, 102]),
            .init(node: 2, names: ["Queued message actions"], ancestors: [100, 104]),
        ]
        XCTAssertEqual(c.queuedAction?.node, 1)
        c.buttons[1].ancestors = [200, 201]
        XCTAssertNil(c.queuedAction)
        c.buttons[0].help = "Submit without interrupting the model"
        XCTAssertEqual(c.queuedAction?.node, 1)
    }

    func testHiddenRowActionsAndDraftSteer() {
        var c = Controls(profile: .builtIn)
        c.fields = [
            .init(node: 10, names: ["prompt-textarea"], frame: CGRect(x: 100, y: 520, width: 600, height: 80))
        ]
        c.buttons = [item(1, "Steer", 630, 650), item(2, "Dictate", 570, 650)]
        XCTAssertNil(c.queuedAction)
        c.buttons.append(item(3, "Steer", 630, 450))
        XCTAssertEqual(c.queuedAction?.node, 3)
        c.buttons[2].frame = CGRect(x: 630, y: 30, width: 60, height: 30)
        XCTAssertNil(c.queuedAction)
    }

    func testNoAccidentalPressOfComposerSubmitOrDelete() {
        var c = Controls(profile: .builtIn)
        c.buttons = [
            item(1, "Send", 10, 10), item(2, "Steer", 60, 10), item(3, "Dictate", 120, 10),
            item(4, "Delete queued message", 50, 10),
        ]
        XCTAssertNil(c.queuedAction)
        c.buttons[1].names = ["Submit"]
        c.buttons[1].help = "Steer"
        XCTAssertNil(c.queuedAction)
    }

    func testFocusChoosesOnlyUnambiguousEditor() {
        var c = Controls(profile: .builtIn)
        c.fields = [.init(node: 1, names: ["Search"]), .init(node: 2, names: ["Ask ChatGPT"])]
        c.focused = 1
        XCTAssertEqual(c.editor?.node, 2)
        c.fields.append(.init(node: 3, names: ["Message ChatGPT"]))
        XCTAssertNil(c.editor)
        c.focused = 3
        XCTAssertEqual(c.editor?.node, 3)
        c.fields[2].enabled = false
        XCTAssertEqual(c.editor?.node, 2)
    }

    func testAnonymousEditorByMicAndGeometry() {
        var c = Controls(profile: .builtIn)
        c.fields = [
            .init(node: 1, frame: CGRect(x: 30, y: 5, width: 600, height: 20), multiline: true),
            .init(node: 2, frame: CGRect(x: 30, y: 440, width: 600, height: 120), multiline: true),
        ]
        XCTAssertNil(c.editor)
        c.buttons = [item(3, "Dictate", 490, 575)]
        XCTAssertEqual(c.editor?.node, 2)
        c.fields[1].multiline = false
        XCTAssertNil(c.editor)
    }

    func testQueueAndFieldLabelsCanChangeWithoutRebuilding() throws {
        var profile = MappingProfile.builtIn
        profile.queuedMessage?.steerLabels = ["Insert now"]
        profile.queuedMessage?.rowLabels = ["Queue options"]
        profile.composerFields?.labels = ["Write a follow-up"]
        var c = Controls(profile: try MappingProfile.decode(profile.encoded()))
        c.buttons = [item(1, "Insert now", 300, 400), item(2, "Queue options", 390, 400)]
        c.fields = [.init(node: 3, names: ["Write a follow-up"])]
        XCTAssertEqual(c.queuedAction?.node, 1)
        XCTAssertEqual(c.editor?.node, 3)
    }

    func testSingleSquarePressAndRepeatedLevelsOnlySteerOnce() {
        var tracker = PressTracker<PadAction>()
        let prefs = Preferences()
        let actions = [Float](arrayLiteral: 1, 1, 0.97, 1, 0, 0).compactMap {
            tracker.change(.square, value: $0, binding: prefs[.square])
        }.filter { $0.1 }.map { $0.0 }
        XCTAssertEqual(actions, [.steer])
        XCTAssertFalse(PadAction.steer.usesShortcut)
        XCTAssertNil(ChatKeymap().shortcut(.steer, prefs))
    }
}
