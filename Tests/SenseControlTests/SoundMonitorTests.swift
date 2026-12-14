import AVFoundation
import XCTest
@testable import SenseControl

final class SoundMonitorTests: XCTestCase {
    private final class Meter: InputMeter {
        var callbacks: [(MeterEvent) -> Void] = []
        var opened: [String] = []
        var stops = 0
        func start(_ uid: String, report: @escaping (MeterEvent) -> Void) {
            opened.append(uid)
            callbacks.append(report)
            report(.started)
        }
        func stop() { stops += 1 }
    }

    private let usb = MacInput(uid: "usb", name: "Mic")

    func testManualSessionDoesNotRetargetAndDropsOldUpdates() {
        let meter = Meter()
        let monitor = SoundMonitor(request: { $0(true) }, available: { _ in true }, makeMeter: { meter })
        XCTAssertEqual(monitor.state, .off)
        XCTAssertTrue(meter.opened.isEmpty)
        monitor.start(usb)
        monitor.start(MacInput(uid: "other", name: usb.name))
        XCTAssertEqual(meter.opened, ["usb"])
        XCTAssertEqual(monitor.state, .starting)
        meter.callbacks[0](.level(-20, peak: -12))
        XCTAssertEqual(monitor.state, .live)
        XCTAssertEqual(monitor.reading.rms, -20)
        XCTAssertEqual(monitor.reading.peak, -12)
        monitor.stop()
        monitor.stop()
        XCTAssertEqual(meter.stops, 1)
        XCTAssertNil(monitor.input)
        XCTAssertEqual(monitor.reading, SoundReading())
        monitor.start(usb)
        meter.callbacks[0](.level(-3))
        meter.callbacks[0](.failed)
        XCTAssertEqual(monitor.state, .starting)
        XCTAssertEqual(monitor.reading, SoundReading())
        meter.callbacks[1](.level(-.infinity))
        XCTAssertEqual(monitor.state, .live)
        XCTAssertEqual(monitor.reading.label, "—")
        meter.callbacks[1](.failed)
        XCTAssertEqual(monitor.state, .failed)
        XCTAssertFalse(monitor.running)
        XCTAssertNil(monitor.input)
        XCTAssertEqual(meter.stops, 2)
    }

    func testPendingStopDenialAndDisconnectNeverOpenAnotherInput() {
        let meter = Meter()
        var allowed: ((Bool) -> Void)?
        var plugged = true
        let monitor = SoundMonitor(request: { allowed = $0 }, available: { _ in plugged }, makeMeter: { meter })
        monitor.start(usb)
        monitor.stop()
        allowed?(true)
        XCTAssertFalse(monitor.running)
        monitor.start(usb)
        allowed?(false)
        XCTAssertEqual(monitor.state, .denied)
        monitor.start(usb)
        plugged = false
        allowed?(true)
        XCTAssertEqual(monitor.state, .failed)
        XCTAssertTrue(meter.opened.isEmpty)
    }

    func testChangingProfilesClosingThePanelAndPausingMappingsKeepMonitorUntilQuit() {
        let meter = Meter()
        let monitor = SoundMonitor(request: { $0(true) }, available: { _ in true }, makeMeter: { meter })
        let service = Service(monitor: monitor, preferences: Preferences(), save: { _ in })
        monitor.start(usb)
        for tab in [1, 2, 0] {
            service.tab = tab
            service.suspendPanel()
            XCTAssertTrue(monitor.running)
        }
        service.prefs.controlSelection = .appleMusic
        service.prefs.controlSelection = .off
        XCTAssertTrue(monitor.running)
        XCTAssertEqual(meter.stops, 0)
        XCTAssertEqual(meter.opened, ["usb"])
        service.stop()
        XCTAssertFalse(monitor.running)
        XCTAssertEqual(meter.stops, 1)
    }

    func testPeakHoldFalloffClippingAndNonfiniteData() {
        var view = SoundReading()
        view.push(-30, -8, at: 0)
        XCTAssertEqual(SoundReading.fraction(view.rms), 0.5)
        view.push(-60, -44, at: 0.65)
        XCTAssertEqual(view.peak, -8, accuracy: 0.001)
        view.push(-60, -42, at: 1.15)
        XCTAssertEqual(view.peak, -23, accuracy: 0.001)
        view.push(3, 6, at: 2)
        XCTAssertEqual(view.label, "0")
        XCTAssertEqual(view.peak, 0)
        let valid = view
        view.push(.nan, .nan, at: 6)
        XCTAssertEqual(view, valid)
        for i in 1...32 { view.push(-70, -66, at: Double(i + 2)) }
        XCTAssertEqual(view.history, Array(repeating: -70, count: 32))
        XCTAssertEqual(view.label, "—")
    }

    func testRMSAndSamplePeakAcrossInterleavedBufferBoundaries() throws {
        var window = LevelWindow()
        var levels = [(Double,Double)]()
        func feed(_ range: Range<Int>) {
            var interleaved = range.flatMap { index -> [Float] in
                [0, Float(sin(2 * Double.pi * Double(index) / 48))]
            }
            interleaved.withUnsafeMutableBytes { bytes in
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                    mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
                withUnsafeMutablePointer(to: &list) {
                    XCTAssertTrue(window.consume(UnsafeMutableAudioBufferListPointer($0), count: range.count,
                        rate: 48000) { levels.append(($0, $1)) })
                }
            }
        }
        feed(0..<128)
        XCTAssertTrue(levels.isEmpty)
        feed(128..<4800)
        XCTAssertEqual(levels.count, 2)
        for (rms, peak) in levels {
            XCTAssertEqual(rms, -3.0103, accuracy: 0.001)
            XCTAssertEqual(peak, 0, accuracy: 0.001)
        }
    }
}
