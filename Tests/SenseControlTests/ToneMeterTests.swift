import AudioToolbox
import XCTest

@testable import SenseControl

final class ToneMeterTests: XCTestCase {
    private func makeTone(channels: Int, gain: Float = 0) throws -> StereoTone {
        var format = AudioStreamBasicDescription()
        format.mFormatID = kAudioFormatLinearPCM
        format.mFormatFlags = kAudioFormatFlagsNativeFloatPacked
        format.mSampleRate = 48_000
        format.mBitsPerChannel = 32
        format.mChannelsPerFrame = UInt32(channels)
        format.mBytesPerFrame = 4 * format.mChannelsPerFrame
        return try XCTUnwrap(StereoTone(formats: [format], preferred: [], dualSense: channels == 4,
                                        decibels: gain))
    }

    @discardableResult
    private func render(_ tone: StereoTone, frames: Int, channels: Int) -> [Float] {
        var values = [Float](repeating: .nan, count: frames * channels)
        values.withUnsafeMutableBytes { data in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: UInt32(channels), mDataByteSize: UInt32(data.count), mData: data.baseAddress))
            withUnsafeMutablePointer(to: &list) { tone.render(UnsafeMutableAudioBufferListPointer($0)) }
        }
        return values
    }

    func testSilentLeadRampAndSteadyWindowAcrossCallbacks() throws {
        let tone = try makeTone(channels: 4)
        XCTAssertNil(tone.takeWindow().levels)
        render(tone, frames: 9_600, channels: 4)
        let silence = try XCTUnwrap(tone.takeWindow().levels)
        XCTAssertEqual(silence.rms, -120, accuracy: 0.001)
        XCTAssertEqual(silence.peak, -120, accuracy: 0.001)

        render(tone, frames: 2_400, channels: 4)
        let ramp = try XCTUnwrap(tone.takeWindow().levels)
        render(tone, frames: 512, channels: 4)
        render(tone, frames: 1_888, channels: 4)
        let steady = try XCTUnwrap(tone.takeWindow().levels)
        XCTAssertLessThan(ramp.rms, steady.rms)
        // 22 periods of a 440 Hz sine. Extra silent channels do not dilute RMS.
        XCTAssertEqual(steady.rms, -43.0103, accuracy: 0.001)
        XCTAssertEqual(steady.peak, -40, accuracy: 0.001)
        XCTAssertNil(tone.takeWindow().levels)
    }

    func testWholeToneLoudestChannelAndMonoMatchActualSamplesBeforeDeviceGain() throws {
        for channels in [1, 2] {
            let tone = try makeTone(channels: channels, gain: -12)
            let samples = render(tone, frames: 115_200, channels: channels)
            let reading = try XCTUnwrap(tone.takeWindow().levels)
            var energy = [Double](repeating: 0, count: channels)
            var peak = 0.0
            for (index, sample) in samples.enumerated() {
                energy[index % channels] += Double(sample) * Double(sample)
                peak = max(peak, abs(Double(sample)))
            }
            XCTAssertEqual(reading.rms, 10 * log10(try XCTUnwrap(energy.max()) / 115_200), accuracy: 0.0001)
            XCTAssertEqual(reading.peak, 20 * log10(peak), accuracy: 0.0001)
            XCTAssertEqual(reading.peak, -28, accuracy: 0.001)
            XCTAssertEqual(tone.result, true)
            render(tone, frames: 512, channels: channels)
            XCTAssertNil(tone.takeWindow().levels)
        }
    }

    private final class Player: TonePlayer {
        var levels: [(Double, Double) -> Void] = []
        var finishes: [(Bool) -> Void] = []
        func start(_ device: OutputDevice, completion: @escaping (Bool) -> Void) {
            XCTFail("OutputCheck must request tone levels.")
        }
        func start(_ device: OutputDevice, level: @escaping (Double, Double) -> Void,
                   completion: @escaping (Bool) -> Void) {
            levels.append(level)
            finishes.append(completion)
        }
        func stop() {}
    }

    func testOutputCheckClearsForCancelFailureAndSuccessAndDropsStaleLevels() {
        let player = Player()
        let check = OutputCheck(player: player)
        let device = OutputDevice(id: 1, uid: "test", name: "Test")
        func assertClear() {
            let idle = SoundReading()
            XCTAssertEqual(check.reading.rms, idle.rms)
            XCTAssertEqual(check.reading.peak, idle.peak)
            XCTAssertEqual(check.reading.history, idle.history)
        }
        assertClear()
        for i in 0..<3 {
            check.start(device)
            if i > 0 { player.levels[i - 1](-6, -2) }
            assertClear()
            player.levels[i](-32, -27)
            XCTAssertNotEqual(check.reading.history, SoundReading().history)
            if i == 0 { check.cancel() } else { player.finishes[i](i == 2) }
            assertClear()
            player.levels[i](-8, -4)
            assertClear()
        }
    }
}
