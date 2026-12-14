import XCTest

@testable import SenseControl

final class MicrophoneTests: XCTestCase {
    private final class Meter: InputMeter {
        var opened: [String] = []
        var stops = 0
        var emit: ((MeterEvent) -> Void)?
        func start(_ uid: String, report: @escaping (MeterEvent) -> Void) {
            opened.append(uid)
            emit = report
            report(.started)
        }
        func stop() { stops += 1 }
    }

    private let first = MacInput(uid: "one", name: "USB microphone")
    private let second = MacInput(uid: "two", name: "USB microphone")

    func testExplicitTestUsesSelectedUIDAndKeepsDefaultForNextOrdinaryTest() {
        var requests = 0
        let meter = Meter()
        let check = MicrophoneCheck(
            route: { self.first }, request: { allowed in
                requests += 1
                allowed(true)
            }, makeMeter: { meter }, available: { $0 == self.second.uid })
        check.refresh()
        check.clearResult()
        XCTAssertEqual(requests, 0)
        // The names match. Only the selected UID distinguishes these devices.
        check.start(selected: second)
        XCTAssertEqual(check.input, first)
        XCTAssertEqual(meter.opened, [second.uid])
        for _ in 0..<3 { meter.emit?(.level(-20)) }
        meter.emit?(.finished)
        XCTAssertEqual(check.state, .detected)
        check.clearResult()
        XCTAssertEqual(check.state, .idle)
        check.start()
        XCTAssertEqual(check.input, first)
        XCTAssertEqual(meter.opened, [second.uid, first.uid])
        XCTAssertEqual(requests, 2)
    }

    func testMissingSelectedInputNeverRequestsPermissionOrFallsBack() {
        let check = MicrophoneCheck(
            route: { self.first }, request: { _ in XCTFail("Unexpected permission prompt") },
            makeMeter: {
                XCTFail("Unexpected capture")
                return Meter()
            }, available: { _ in false })
        check.start(selected: second)
        XCTAssertEqual(check.state, .changed)
        XCTAssertEqual(check.input, first)
        XCTAssertFalse(check.running)
    }

    func testExplicitTargetOrDefaultChangingDuringPermissionCancels() {
        for unplug in [false, true] {
            var current = first
            var connected = true
            var complete: ((Bool) -> Void)?
            let meter = Meter()
            let check = MicrophoneCheck(
                route: { current }, request: { complete = $0 }, makeMeter: { meter },
                available: { _ in connected })
            check.start(selected: second)
            XCTAssertEqual(check.state, .starting)
            if unplug { connected = false } else { current = second }
            complete?(true)
            XCTAssertEqual(check.state, .changed)
            XCTAssertTrue(meter.opened.isEmpty)
            XCTAssertEqual(check.input, current)
        }
    }

    func testSelectingAnotherMicInvalidatesLateAuthorizationAndLevels() {
        var complete: ((Bool) -> Void)?
        let meter = Meter()
        let check = MicrophoneCheck(
            route: { self.first }, request: { complete = $0 }, makeMeter: { meter }, available: { _ in true })
        check.start(selected: second)
        let staleAuthorization = complete
        check.clearResult()
        check.start(selected: first)
        staleAuthorization?(true)
        XCTAssertTrue(meter.opened.isEmpty)
        complete?(true)
        let staleLevels = meter.emit
        check.clearResult()
        XCTAssertEqual(meter.stops, 1)
        check.start(selected: second)
        complete?(true)
        staleLevels?(.level(-1))
        staleLevels?(.finished)
        XCTAssertEqual(meter.opened, [first.uid, second.uid])
        XCTAssertEqual(check.state, .listening)
        XCTAssertEqual(check.level, 0)
    }

    func testNonDefaultUnplugStopsCaptureAndClearsOldResult() {
        for finished in [false, true] {
            var connected = true
            let meter = Meter()
            let check = MicrophoneCheck(
                route: { self.first }, request: { $0(true) }, makeMeter: { meter },
                available: { _ in connected })
            check.start(selected: second)
            for _ in 0..<3 { meter.emit?(.level(-10)) }
            if finished {
                meter.emit?(.finished)
                XCTAssertEqual(check.state, .detected)
            }
            connected = false
            check.refresh()
            meter.emit?(.finished)
            XCTAssertEqual(check.state, .changed)
            XCTAssertEqual(check.input, first)
            XCTAssertEqual(check.level, 0)
            XCTAssertFalse(check.detected)
            XCTAssertEqual(meter.stops, 1)
            XCTAssertEqual(meter.opened, [second.uid])
        }
    }

    func testShowingInputAndNoDeviceNeverRequestPermission() {
        var route: MacInput?
        let check = MicrophoneCheck(
            route: { route }, request: { _ in XCTFail("Unexpected permission prompt") })
        XCTAssertNil(check.input)
        check.start()
        XCTAssertFalse(check.running)
        route = first
        check.refresh()
        XCTAssertEqual(check.input, first)
        XCTAssertEqual(check.state, .idle)
    }

    func testDeniedAccessNeverOpensAnInput() {
        let check = MicrophoneCheck(
            route: { self.first }, request: { $0(false) },
            makeMeter: {
                XCTFail("Unexpected capture")
                return Meter()
            })
        check.start()
        XCTAssertEqual(check.state, .denied)
        XCTAssertEqual(check.input?.name, first.name)
        XCTAssertFalse(check.running)
    }

    func testLateAuthorizationDoesNotRestartACanceledTest() {
        var complete: ((Bool) -> Void)?
        let meter = Meter()
        let check = MicrophoneCheck(route: { self.first }, request: { complete = $0 }, makeMeter: { meter })
        check.start()
        XCTAssertEqual(check.state, .starting)
        check.cancel()
        complete?(true)
        XCTAssertTrue(meter.opened.isEmpty)
        XCTAssertEqual(check.state, .idle)
    }

    func testChangedDeviceBeforeClickOrWhileWaitingCannotBeOpenedSilently() {
        var current = first
        var complete: ((Bool) -> Void)?
        let meter = Meter()
        let check = MicrophoneCheck(route: { current }, request: { complete = $0 }, makeMeter: { meter })
        current = second
        check.start()
        XCTAssertEqual(check.state, .changed)
        XCTAssertNil(complete)
        check.start()
        current = first
        complete?(true)
        XCTAssertEqual(check.state, .changed)
        XCTAssertTrue(meter.opened.isEmpty)
    }

    func testSignalMovesMeterAndResultPersistsUntilInputChanges() {
        var route = first
        let meter = Meter()
        let check = MicrophoneCheck(route: { route }, request: { $0(true) }, makeMeter: { meter })
        check.start()
        check.start()
        XCTAssertEqual(meter.opened, ["one"])
        XCTAssertEqual(check.state, .listening)
        meter.emit?(.level(-30))
        XCTAssertEqual(check.level, 0.5, accuracy: 0.001)
        meter.emit?(.level(-20))
        meter.emit?(.level(1))
        XCTAssertEqual(check.level, 1)
        XCTAssertTrue(check.detected)
        meter.emit?(.level(-80))
        XCTAssertEqual(check.level, 0)
        meter.emit?(.finished)
        check.refresh()
        XCTAssertEqual(check.state, .detected)
        XCTAssertFalse(check.running)
        XCTAssertEqual(meter.stops, 1)
        route = second
        check.refresh()
        XCTAssertEqual(check.state, .idle)
        XCTAssertEqual(check.input?.uid, "two")
    }

    func testSilenceAndBriefPopsDoNotPass() {
        let meter = Meter()
        let check = MicrophoneCheck(route: { self.first }, request: { $0(true) }, makeMeter: { meter })
        check.start()
        for db: Float in [-.infinity, -30, -20, -90, -10, -150] { meter.emit?(.level(db)) }
        meter.emit?(.finished)
        XCTAssertEqual(check.state, .quiet)
        XCTAssertEqual(check.level, 0)
        XCTAssertFalse(check.running)
    }

    func testMissingDataAndSessionFailureAreDistinctFromSilence() {
        let meter = Meter()
        let check = MicrophoneCheck(route: { self.first }, request: { $0(true) }, makeMeter: { meter })
        check.start()
        meter.emit?(.level(.nan))
        meter.emit?(.level(.infinity))
        meter.emit?(.finished)
        XCTAssertEqual(check.state, .failed)
        check.start()
        for _ in 0..<4 { meter.emit?(.level(-30)) }
        meter.emit?(.failed)
        XCTAssertEqual(check.state, .failed)
        XCTAssertFalse(check.detected)
    }

    func testSwitchAndUnplugStopMeterAndInvalidateOldCallbacks() {
        var current: MacInput? = first
        let meter = Meter()
        let check = MicrophoneCheck(route: { current }, request: { $0(true) }, makeMeter: { meter })
        check.start()
        let stale = meter.emit
        current = second
        check.refresh()
        XCTAssertEqual(check.state, .changed)
        XCTAssertEqual(meter.stops, 1)
        check.start()
        stale?(.level(-1))
        stale?(.finished)
        XCTAssertEqual(check.level, 0)
        XCTAssertEqual(check.state, .listening)
        current = nil
        meter.emit?(.finished)
        XCTAssertEqual(meter.stops, 2)
        XCTAssertEqual(meter.opened, ["one", "two"])
        XCTAssertNil(check.input)
        XCTAssertEqual(check.state, .idle)
    }

    func testManualStopDiscardsPartialResultAndClosesInputOnce() {
        let meter = Meter()
        let check = MicrophoneCheck(route: { self.first }, request: { $0(true) }, makeMeter: { meter })
        check.start()
        for _ in 0..<4 { meter.emit?(.level(-30)) }
        check.cancel()
        check.cancel()
        meter.emit?(.finished)
        XCTAssertEqual(check.state, .idle)
        XCTAssertEqual(check.level, 0)
        XCTAssertFalse(check.detected)
        XCTAssertEqual(meter.stops, 1)
    }
}
