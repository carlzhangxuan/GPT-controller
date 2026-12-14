import CoreAudio
import XCTest

@testable import SenseControl

final class AudioDeviceControlsTests: XCTestCase {
    private let device = InputDevice(id: 9, uid: "one", name: "USB Mic")
    private let current = InputDevice(id: 9, uid: "one", name: "USB Mic")
    private let other = InputDevice(id: 10, uid: "two", name: "USB Mic")

    func testVolumeAndMuteStayOnOriginalInput() {
        for change in [InputDevice.Change.mute(true), .mute(false), .volume(0.6)] {
            XCTAssertTrue(change.accepts(device, selected: current, liveUID: "one"))
            XCTAssertFalse(change.accepts(device, selected: other, liveUID: "one"))
            XCTAssertFalse(change.accepts(device, selected: nil, liveUID: "one"))
            XCTAssertFalse(change.accepts(device, selected: current, liveUID: "two"))
            XCTAssertFalse(change.accepts(device, selected: current, liveUID: nil))
        }
    }

    func testSelectionRequiresTheSameLiveDeviceEvenIfNameMatches() {
        let select = InputDevice.Change.select
        XCTAssertTrue(select.accepts(device, selected: current, liveUID: "one"))
        XCTAssertFalse(select.accepts(device, selected: other, liveUID: "one"))
        XCTAssertFalse(select.accepts(device, selected: nil, liveUID: "one"))
        XCTAssertFalse(select.accepts(device, selected: current, liveUID: nil))
        XCTAssertFalse(select.accepts(device, selected: current, liveUID: "two"))
    }

    func testVolumeRejectsOutOfRangeAndNonfiniteValues() {
        for value: Float32 in [-1, 1.1, .nan, .infinity, -.infinity] {
            XCTAssertFalse(InputDevice.Change.volume(value).accepts(device, selected: current, liveUID: "one"))
        }
        for value: Float32 in [0, 1] {
            XCTAssertTrue(InputDevice.Change.volume(value).accepts(device, selected: current, liveUID: "one"))
        }
    }

    func testPhysicalFormatUsesReportedBitDepthAndChannelCount() {
        XCTAssertEqual(InputDevice.describe(nil), "Unavailable")
        var format = AudioStreamBasicDescription()
        XCTAssertEqual(InputDevice.describe(format), "Unavailable")
        format.mSampleRate = 48_000
        format.mFormatID = kAudioFormatLinearPCM
        format.mBitsPerChannel = 16
        format.mChannelsPerFrame = 1
        XCTAssertEqual(InputDevice.describe(format), "48 kHz · 16-bit · Mono")
        format.mSampleRate = 44_100
        format.mBitsPerChannel = 0
        format.mChannelsPerFrame = 2
        XCTAssertEqual(InputDevice.describe(format), "44.1 kHz · Stereo")
        format.mChannelsPerFrame = 6
        XCTAssertEqual(InputDevice.describe(format), "44.1 kHz · 6 channels")
        format.mSampleRate = .nan
        XCTAssertEqual(InputDevice.describe(format), "Unavailable")
    }
}
