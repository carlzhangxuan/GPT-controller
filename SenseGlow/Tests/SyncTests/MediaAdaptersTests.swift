import XCTest
import AVFoundation
import ScreenCaptureKit
import GlowCore
@testable import SenseGlow

/// In-memory Apple media buffers. No screen, mic, output tap or USB is opened.
final class MediaAdaptersTests: XCTestCase {
    private func read(_ feed: SyncBuffer) -> SyncBuffer.Snapshot {
        feed.snapshot(brightness: 0.22, hue: 0.53, sensitivity: 1, mirror: false)
    }

    func testScreenFirstFrameIdleBlankAndStop() throws {
        var raw: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 312, 168, kCVPixelFormatType_32BGRA, nil, &raw), 0)
        let image = try XCTUnwrap(raw)
        XCTAssertEqual(CVPixelBufferLockBaseAddress(image, []), 0)
        let address = try XCTUnwrap(CVPixelBufferGetBaseAddress(image))
        for row in 0..<168 {
            let start = address.advanced(by: row * CVPixelBufferGetBytesPerRow(image))
            for x in 0..<312 {
                start.storeBytes(of: UInt32(0xff11cc44), toByteOffset: x * 4, as: UInt32.self)
            }
        }
        CVPixelBufferUnlockBaseAddress(image, [])
        let signal = SyncBuffer(.screen)
        let source = ScreenSource(colors: { signal.accept(frame: $0) },
                                  selected: { _ in XCTFail() }, failure: { _ in XCTFail() })
        source.process(image: image, status: .started)
        let first = read(signal)
        XCTAssertTrue(first.received)
        XCTAssertEqual(Array(first.frame.bytes.prefix(9)), [65,100,97,0,0,54,4,45,15])
        source.process(image: nil, status: .idle)
        XCTAssertEqual(read(signal).frame, first.frame)
        source.process(image: nil, status: .blank)
        XCTAssertEqual(read(signal).frame, .off)
        source.process(image: image, status: .complete)
        XCTAssertEqual(read(signal).frame, first.frame)
        signal.clear()
        source.process(image: image, status: .complete)
        XCTAssertEqual(read(signal).frame, .off)
    }

    func testMicrophonePCMFeedsStrip() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2048))
        buffer.frameLength = 2048
        let data = try XCTUnwrap(buffer.floatChannelData?[0])
        for i in 0..<2048 { data[i] = Float(0.1 * sin(2 * .pi * 440 * Double(i) / 48000)) }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48000),
                                        presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var raw: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false,
                        makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription,
                        sampleCount: 2048, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                        sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &raw), 0)
        let sample = try XCTUnwrap(raw)
        XCTAssertEqual(CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil,
                        blockBufferMemoryAllocator: nil, flags: 0, bufferList: buffer.audioBufferList), 0)
        XCTAssertEqual(CMSampleBufferSetDataReady(sample), 0)
        let signal = SyncBuffer(.mic)
        let mic = MicSource(samples: { signal.accept(samples: $0, rate: $1) }, failure: { XCTFail($0) })
        mic.process(sample)
        let snapshot = read(signal)
        XCTAssertTrue(snapshot.received)
        XCTAssertGreaterThan(snapshot.level, 0.1)
        XCTAssertNotEqual(snapshot.frame, .off)
        XCTAssertEqual(snapshot.frame.bytes.count, 168)
    }

    func testTapBufferIsBoundedAndRejectsAChangedFormat() {
        var pending = OutputTap.Pending()
        var sound = (0..<8192).map { Float($0 % 11) / 11 }
        sound.withUnsafeMutableBytes { bytes in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 1, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            XCTAssertTrue(pending.append(list))
            let (samples, error) = pending.drain()
            XCTAssertFalse(error)
            XCTAssertEqual(samples.count, 4096)
            XCTAssertTrue(pending.drain().0.isEmpty)
            let signal = SyncBuffer(.output)
            signal.accept(samples: samples, rate: 48000)
            XCTAssertNotEqual(read(signal).frame, .off)
            list.mBuffers.mNumberChannels = 2
            XCTAssertTrue(pending.append(list))
            XCTAssertTrue(pending.drain().1)
            XCTAssertFalse(pending.drain().1)
        }
    }
}

final class LightPreviewTests: XCTestCase {
    func testHiddenWindowsKeepOnlyLatestFrameAndReopenImmediately() throws {
        let preview = LightPreview()
        let red = try XCTUnwrap(StripFrame.test(at: 0))
        let blue = try XCTUnwrap(StripFrame.test(at: 9))
        preview.accept(red, level: 0.2, now: 0, animated: true)
        XCTAssertEqual(preview.frame, .off)
        preview.visible = true
        XCTAssertEqual(preview.frame, red)
        preview.visible = false
        preview.accept(blue, level: 0.5, now: 1, animated: true)
        XCTAssertEqual(preview.frame, red)
        preview.visible = true
        XCTAssertEqual(preview.frame, blue)
        XCTAssertEqual(preview.level, 0.5)
        preview.accept(.off, level: 0, now: 1.005, animated: false)
        XCTAssertEqual(preview.frame, .off)
    }
}
