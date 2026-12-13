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
        XCTAssertEqual(p.holdSendMilliseconds, 500)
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
        XCTAssertEqual(p.holdSendMilliseconds, 500)
    }

    func testLegacyProfileAndCustomDelaySurviveImport() throws {
        var profile = MappingProfile.builtIn
        profile.queuedMessage = nil
        var p = Preferences()
        p.applyProfile(try MappingProfile.decode(profile.encoded()))
        XCTAssertEqual(p.holdSendMilliseconds, 500)
        p.holdSendMilliseconds = 750
        let saved = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(saved.holdSendMilliseconds, 750)
        let exported = try MappingProfile.decode(saved.exportProfile().encoded())
        XCTAssertEqual(exported.steering.holdSendMilliseconds, 750)
        XCTAssertEqual(exported.steering.steerLabels, ["Steer"])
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

    func testOnlyExactQueuedButtonCanSteer() {
        var controls = QueueControls<Int>(MappingProfile.builtIn.steering)
        XCTAssertNil(controls.visit(1, names: ["Steer"], enabled: true, group: 100))
        XCTAssertNil(controls.visit(2, names: ["Delete queued message"], enabled: true, group: 200))
        for label in ["Send", "Steer draft", "Queue", "Submit", "Retry", "Transcribe and send"] {
            XCTAssertNil(controls.visit(3, names: [label], enabled: true, group: 200))
        }
        guard case .enabled(4) = controls.visit(4, names: [" STEER "], enabled: true, group: 200)
        else { return XCTFail("Expected the queued action, never the draft button") }
    }

    func testDisabledButtonAndReverseOrder() {
        var controls = QueueControls<Int>(MappingProfile.builtIn.steering)
        XCTAssertNil(controls.visit(1, names: ["Steer"], enabled: false, group: 100))
        guard case .disabled = controls.visit(2, names: ["Queued message actions"], enabled: true, group: 100)
        else { return XCTFail("Disabled action should stop the search") }
    }

    func testQueueLabelsCanChangeWithoutRebuilding() throws {
        var profile = MappingProfile.builtIn
        profile.queuedMessage?.steerLabels = ["Insert now"]
        profile.queuedMessage?.rowLabels = ["Queue options"]
        let decoded = try MappingProfile.decode(profile.encoded())
        var controls = QueueControls<Int>(decoded.steering)
        XCTAssertNil(controls.visit(9, names: ["Insert now"], enabled: true, group: 300))
        guard case .enabled(9) = controls.visit(10, names: ["Queue options"], enabled: true, group: 300)
        else { return XCTFail("Profile was ignored") }
    }
}
