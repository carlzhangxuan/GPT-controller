import AudioToolbox
import XCTest

@testable import SenseControl

final class OutputToneTests: XCTestCase {
    private func format(_ channels: UInt32, rate: Double = 48_000) -> AudioStreamBasicDescription {
        var format = AudioStreamBasicDescription()
        format.mFormatID = kAudioFormatLinearPCM
        format.mFormatFlags = kAudioFormatFlagsNativeFloatPacked
        format.mSampleRate = rate
        format.mBitsPerChannel = 32
        format.mChannelsPerFrame = channels
        format.mBytesPerFrame = 4 * channels
        return format
    }

    // Exercise the real render callback with memory only, never opening an audio device.
    private func render(_ tone: StereoTone, frames: Int, channels: Int) -> [Float] {
        var samples = [Float](repeating: 1, count: frames * channels)
        samples.withUnsafeMutableBytes { bytes in
            let buffer = AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(bytes.count),
                mData: bytes.baseAddress)
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: buffer)
            withUnsafeMutablePointer(to: &list) { tone.render(UnsafeMutableAudioBufferListPointer($0)) }
        }
        return samples
    }

    func testUSBControllerSendsLeftThenRightAndNeverDrivesHapticChannels() throws {
        let tone = try XCTUnwrap(StereoTone(formats: [format(4)], preferred: [1, 2],
            dualSense: true, decibels: -26))
        let left = render(tone, frames: 57_600, channels: 4)
        XCTAssertNil(tone.result)
        let right = render(tone, frames: 57_600, channels: 4)
        XCTAssertEqual(tone.result, true)
        for (index, samples) in [left, right].enumerated() {
            XCTAssertTrue(samples.prefix(9_600 * 4).allSatisfy { $0 == 0 })
            XCTAssertTrue(samples.suffix(19_200 * 4).allSatisfy { $0 == 0 })
            XCTAssertTrue(samples.enumerated().allSatisfy { $0.offset % 4 == index || $0.element == 0 })
            XCTAssertEqual(try XCTUnwrap(samples.max()), 0.2, accuracy: 0.002)
            XCTAssertTrue(samples[(9_600 * 4)..<(9_840 * 4)].allSatisfy { abs($0) < 0.021 })
        }
        XCTAssertTrue(render(tone, frames: 500, channels: 4).allSatisfy { $0 == 0 })
        XCTAssertNil(StereoTone(formats: [format(4)], preferred: [3, 4], dualSense: true, decibels: -26))
    }

    func testMonoAndPreferredPairOnOtherDevices() throws {
        let mono = try XCTUnwrap(StereoTone(formats: [format(1, rate: 44_100)], preferred: [],
            dualSense: false, decibels: 0))
        XCTAssertEqual(mono.left, 1)
        XCTAssertEqual(mono.right, 1)
        XCTAssertTrue(render(mono, frames: 25_000, channels: 1).contains { $0 != 0 })
        let surround = try XCTUnwrap(StereoTone(formats: [format(6)], preferred: [5, 2],
            dualSense: false, decibels: nil))
        let samples = render(surround, frames: 25_000, channels: 6)
        XCTAssertTrue(samples.enumerated().allSatisfy { $0.offset % 6 == 4 || $0.element == 0 })
        XCTAssertTrue(samples.contains { $0 != 0 })
    }

    func testHighGainAndUnknownLevelsNeverUseBoostedPeak() throws {
        for gain: Float? in [nil, 0, 8, .nan, -.infinity] {
            let tone = try XCTUnwrap(StereoTone(formats: [format(2)], preferred: [], dualSense: false, decibels: gain))
            XCTAssertLessThanOrEqual(tone.peak, 0.01)
        }
    }

    func testInvalidRoutesFormatsAndChangedBuffersFailClosed() throws {
        for channels: [UInt32] in [[], [1], [0, 2], [2, 2], [1, 5]] {
            XCTAssertNil(StereoTone(formats: [format(4)], preferred: channels, dualSense: false, decibels: 0))
        }
        var packedInteger = format(2)
        packedInteger.mFormatFlags = kAudioFormatFlagIsSignedInteger
        for formats in [[], [format(0)], [format(2, rate: .nan)], [format(1), format(1, rate: 44_100)], [packedInteger]] {
            XCTAssertNil(StereoTone(formats: formats, preferred: [], dualSense: false, decibels: 0))
        }
        let tone = try XCTUnwrap(StereoTone(formats: [format(4)], preferred: [], dualSense: true, decibels: nil))
        XCTAssertTrue(render(tone, frames: 1024, channels: 2).allSatisfy { $0 == 0 })
        XCTAssertEqual(tone.result, false)
    }
}
