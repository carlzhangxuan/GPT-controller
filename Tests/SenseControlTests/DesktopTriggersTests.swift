import XCTest

@testable import SenseControl

final class DesktopTriggersTests: XCTestCase {
    func testMouseOnlyClaimsTheMappedPair() {
        var filter = DesktopTriggerFilter([.mouse(3)])
        XCTAssertEqual(filter.route(.mouse(3), down: false), .pass)
        for button in [0, 1, 2, 4, 5] {
            XCTAssertEqual(filter.route(.mouse(button), down: true), .pass)
            XCTAssertEqual(filter.route(.mouse(button), down: false), .pass)
        }
        XCTAssertEqual(filter.route(.mouse(3), down: true), .deliver)
        XCTAssertEqual(filter.route(.mouse(3), down: true), .consume)
        XCTAssertEqual(filter.route(.mouse(3), down: false), .deliver)
        XCTAssertEqual(filter.route(.mouse(3), down: false), .pass)
        XCTAssertTrue(filter.held.isEmpty)
    }

    func testEvenMalformedMappingsCannotCaptureLeftRightOrExtraButtons() {
        for button in [-1, 0, 1, 5, 15] {
            var filter = DesktopTriggerFilter([.mouse(button)])
            XCTAssertEqual(filter.route(.mouse(button), down: true), .pass)
            XCTAssertEqual(filter.route(.mouse(button), down: false), .pass)
            XCTAssertTrue(filter.held.isEmpty)
        }
    }

    func testSyntheticAndUnregisteredPressesDoNotStartAnAction() {
        var filter = DesktopTriggerFilter([.key(45)])
        XCTAssertEqual(filter.route(.key(45), down: true, physical: false), .pass)
        XCTAssertEqual(filter.route(.key(45), down: false), .pass)
        XCTAssertEqual(filter.route(.key(44), down: true), .pass)
        XCTAssertTrue(filter.held.isEmpty)
        XCTAssertEqual(filter.route(.key(45), down: true), .deliver)
        XCTAssertEqual(filter.route(.key(45), down: false, physical: false), .pass)
        XCTAssertEqual(filter.route(.key(45), down: false), .deliver)
    }

    func testIndependentButtonAndKeyPairsNeverRepeatOrCrossIntoNewRegistration() {
        let mapped: Set<DesktopTrigger> = [.key(2), .mouse(2), .mouse(3), .mouse(4)]
        var filter = DesktopTriggerFilter(mapped)
        for trigger in mapped {
            XCTAssertEqual(filter.route(trigger, down: true), .deliver)
            XCTAssertEqual(filter.route(trigger, down: true), .consume)
        }
        XCTAssertEqual(filter.held, mapped)
        XCTAssertEqual(filter.route(.key(2), down: false), .deliver)
        XCTAssertEqual(filter.route(.key(2), down: true), .deliver)
        filter = DesktopTriggerFilter(mapped)
        for trigger in mapped {
            XCTAssertEqual(filter.route(trigger, down: false), .pass)
        }
    }
}
