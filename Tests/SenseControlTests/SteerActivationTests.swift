import AppKit
import XCTest

@testable import SenseControl

final class SteerActivationTests: XCTestCase {
    private let frame = CGRect(x: -450, y: -80, width: 90, height: 24)
    private let start = CGPoint(x: 110, y: 190)

    func testOneRealMousePairAtVerifiedCenterOnSecondDisplay() throws {
        let p = try XCTUnwrap(ButtonPoint(bounds: frame, previous: start))
        XCTAssertEqual(p.location, CGPoint(x: -405, y: -68))
        let pair = p.clickEvents(bounds: frame, position: p.location, matchingHit: true, mouseFree: true)
        XCTAssertEqual(pair.map(\.type), [.leftMouseDown, .leftMouseUp])
        for event in pair {
            XCTAssertEqual(event.location, p.location)
            XCTAssertEqual(event.getIntegerValueField(.mouseEventClickState), 1)
            XCTAssertTrue(event.flags.isEmpty)
        }
    }

    func testNoClickOnCoverDragMotionOrStaleFrame() throws {
        let p = try XCTUnwrap(ButtonPoint(bounds: frame, previous: start))
        XCTAssertNil(ButtonPoint(bounds: .zero, previous: start))
        XCTAssertTrue(
            p.clickEvents(bounds: frame, position: p.location, matchingHit: false, mouseFree: true).isEmpty)
        XCTAssertTrue(
            p.clickEvents(bounds: frame, position: p.location, matchingHit: true, mouseFree: false).isEmpty)
        XCTAssertTrue(p.clickEvents(bounds: frame, position: start, matchingHit: true, mouseFree: true).isEmpty)
        XCTAssertTrue(
            p.clickEvents(
                bounds: frame.offsetBy(dx: 0, dy: 60), position: p.location, matchingHit: true, mouseFree: true
            ).isEmpty)
    }

    private func snapshot(buttons: [Int]) -> ChatControls<Int> {
        var c = ChatControls<Int>(profile: .builtIn)
        c.fields = [.init(node: 99, names: ["prompt-textarea"])]
        c.buttons = buttons.map {
            .init(node: $0, names: ["Steer"], help: "Submit without interrupting the model")
        }
        return c
    }

    func testOSAcknowledgementWithSameButtonStillPresentIsNotSuccess() {
        var result = QueueObservation(selected: 1, count: 1)
        result.observe(snapshot(buttons: [1]), originalInvalid: false, last: false)
        XCTAssertEqual(result.state, .pending)
        result.observe(snapshot(buttons: [1]), originalInvalid: false, last: true)
        XCTAssertEqual(result.state, .unchanged)
    }

    func testDisappearanceRequiresTwoConsistentSamplesAndAnInvalidOldControl() {
        var result = QueueObservation(selected: 1, count: 2)
        result.observe(snapshot(buttons: [2]), originalInvalid: true, last: false)
        XCTAssertEqual(result.state, .pending)
        result.observe(snapshot(buttons: [2]), originalInvalid: false, last: false)
        result.observe(snapshot(buttons: [2]), originalInvalid: true, last: false)
        XCTAssertEqual(result.state, .pending)
        result.observe(snapshot(buttons: [2]), originalInvalid: true, last: true)
        XCTAssertEqual(result.state, .changed)
    }

    func testTemporaryDisappearanceDoesNotConfirmSteer() {
        var result = QueueObservation(selected: 1, count: 1)
        result.observe(snapshot(buttons: []), originalInvalid: true, last: false)
        result.observe(snapshot(buttons: [1]), originalInvalid: false, last: true)
        XCTAssertEqual(result.state, .unchanged)
    }

    func testMissingTreeAndRecreatedButtonsCannotConfirmDelivery() {
        for snapshot in [ChatControls<Int>(profile: .builtIn), snapshot(buttons: [3])] {
            var result = QueueObservation(selected: 1, count: 1)
            result.observe(snapshot, originalInvalid: true, last: false)
            result.observe(snapshot, originalInvalid: true, last: true)
            XCTAssertEqual(result.state, .inconclusive)
        }
    }

    func testDefaultClickAndLegacyProfileRoundTrip() throws {
        var p = Preferences()
        XCTAssertEqual(p.steerActivation, .click)
        var legacy = MappingProfile.builtIn
        legacy.queuedMessage?.activation = nil
        p.applyProfile(try MappingProfile.decode(legacy.encoded()))
        XCTAssertEqual(p.steerActivation, .click)
        p.steerActivation = .press
        let imported = try MappingProfile.decode(p.exportProfile().encoded())
        XCTAssertEqual(imported.steering.activation, .press)
        p.restoreDefaults()
        XCTAssertEqual(p.steerActivation, .click)
    }
}
