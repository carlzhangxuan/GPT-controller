import AudioToolbox
import CoreAudio
import Foundation

protocol TonePlayer: AnyObject {
    func start(_ device: OutputDevice, completion: @escaping (Bool) -> Void)
    func start(_ device: OutputDevice, level: @escaping (Double, Double) -> Void,
               completion: @escaping (Bool) -> Void)
    func stop()
}

extension TonePlayer {
    // Players that only report completion can still perform the output check.
    func start(_ device: OutputDevice, level: @escaping (Double, Double) -> Void,
               completion: @escaping (Bool) -> Void) {
        start(device, completion: completion)
    }
}

/// The HAL callback and progress checks share one serial queue. All device
/// discovery, setup and teardown run on a different, non-realtime queue.
final class OutputTone: TonePlayer {
    private let work = DispatchQueue(label: "SenseControl.output.test", qos: .userInitiated)
    private var cancellation: DispatchSemaphore?

    func start(_ device: OutputDevice, completion: @escaping (Bool) -> Void) {
        start(device, level: { _, _ in }, completion: completion)
    }

    func start(_ device: OutputDevice, level: @escaping (Double, Double) -> Void,
               completion: @escaping (Bool) -> Void) {
        stop()
        let token = DispatchSemaphore(value: 0)
        cancellation = token
        work.async { [weak self] in
            let sent = Self.play(device, cancel: token) { rms, peak in
                DispatchQueue.main.async { [weak self] in
                    guard self?.cancellation === token else { return }
                    level(rms, peak)
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.cancellation === token else { return }
                self.cancellation = nil
                completion(sent)
            }
        }
    }

    func stop() {
        cancellation?.signal()
        cancellation = nil
    }

    deinit { cancellation?.signal() }

    private static func play(_ device: OutputDevice, cancel: DispatchSemaphore,
                             level: (Double, Double) -> Void) -> Bool {
        guard cancel.wait(timeout: .now()) == .timedOut, device.isCurrentDevice else { return false }
        let id = device.id
        func output(_ selector: AudioObjectPropertySelector) -> AudioProperty {
            AudioProperty(id, selector, kAudioDevicePropertyScopeOutput)
        }
        let streams = output(kAudioDevicePropertyStreams).objects
        let formats = streams.compactMap {
            AudioProperty($0, kAudioStreamPropertyVirtualFormat).read(AudioStreamBasicDescription())
        }
        guard formats.count == streams.count,
            output(kAudioDevicePropertyMute).read(UInt32(0)) != 1,
            output(kAudioDevicePropertyVolumeScalar).read(Float32(0)) != 0,
            let tone = StereoTone(formats: formats,
                preferred: output(kAudioDevicePropertyPreferredChannelsForStereo).objects,
                dualSense: device.name.localizedCaseInsensitiveContains("DualSense"),
                decibels: output(kAudioDevicePropertyVolumeDecibels).read(Float32(0)))
        else { return false }

        let renderQueue = DispatchQueue(label: "SenseControl.output.render", qos: .userInteractive)
        var procID: AudioDeviceIOProcID?
        let result = AudioDeviceCreateIOProcIDWithBlock(&procID, id, renderQueue) { _, _, _, buffers, _ in
            tone.render(UnsafeMutableAudioBufferListPointer(buffers))
        }
        guard result == noErr, let procID else { return false }
        defer { AudioDeviceDestroyIOProcID(id, procID) }
        guard disableInputs(id, unsafeBitCast(procID, to: UnsafeMutableRawPointer.self)), device.isCurrentDevice,
            cancel.wait(timeout: .now()) == .timedOut, AudioDeviceStart(id, procID) == noErr
        else { return false }
        defer { AudioDeviceStop(id, procID) }

        let deadline = DispatchTime.now() + 5
        while cancel.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
            guard DispatchTime.now() < deadline, device.isCurrentDevice else { return false }
            // Snapshot scalar sums on the existing render queue. Convert to dBFS
            // and enqueue UI updates here, outside the HAL callback.
            let (done, window) = renderQueue.sync { (tone.result, tone.takeWindow()) }
            if let (rms, peak) = window.levels { level(rms, peak) }
            if let done { return done }
        }
        return false
    }

    // On a duplex device turn off input streams for our IOProc alone. Never
    // start this test if we cannot isolate playback from the input hardware.
    private static func disableInputs(_ id: AudioDeviceID, _ proc: UnsafeMutableRawPointer) -> Bool {
        let inputs = AudioProperty(id, kAudioDevicePropertyStreams, kAudioDevicePropertyScopeInput)
        guard let count = inputs.objectList?.count else { return false }
        guard count > 0 else { return true }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyIOProcStreamUsage,
            mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        let bytes = MemoryLayout<AudioHardwareIOProcStreamUsage>.size + (count - 1) * MemoryLayout<UInt32>.size
        let data = UnsafeMutableRawPointer.allocate(byteCount: bytes,
            alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment)
        defer { data.deallocate() }
        memset(data, 0, bytes)
        let usage = data.bindMemory(to: AudioHardwareIOProcStreamUsage.self, capacity: 1)
        usage.pointee.mIOProc = proc
        usage.pointee.mNumberStreams = UInt32(count)
        return AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(bytes), data) == noErr
    }
}

/// Digital samples supplied to HAL, before the output device applies its gain.
/// Include silent frames in each channel's RMS. Mono uses a single accumulator.
struct ToneWindow {
    var frames = 0
    var leftEnergy = 0.0
    var rightEnergy = 0.0
    var peak = 0.0

    var levels: (rms: Double, peak: Double)? {
        guard frames > 0 else { return nil }
        let rms = sqrt(max(leftEnergy, rightEnergy) / Double(frames))
        return (LevelWindow.db(rms), LevelWindow.db(peak))
    }
}

/// HAL stream channel numbers are one-based. Render only the selected pair,
/// including silent lead-in, 50 ms ramps and trailing silence for device latency.
final class StereoTone {
    private let layout: [Int]
    let left: Int
    let right: Int
    let peak: Float
    let rate: Double
    private let section: Int
    private var cursor = 0
    private(set) var result: Bool?
    private var window = ToneWindow()

    // Accessed serially with render().
    func takeWindow() -> ToneWindow {
        defer { window = ToneWindow() }
        return window
    }

    init?(formats: [AudioStreamBasicDescription], preferred: [UInt32], dualSense: Bool, decibels: Float?) {
        guard let rate = formats.first?.mSampleRate, (8000...384000).contains(rate),
            formats.count <= 64, formats.allSatisfy({ format in
                format.mSampleRate == rate && format.mFormatID == kAudioFormatLinearPCM
                    && format.mFormatFlags == kAudioFormatFlagsNativeFloatPacked
                    && format.mBitsPerChannel == 32 && (1...64).contains(format.mChannelsPerFrame)
                    && format.mBytesPerFrame == 4 * format.mChannelsPerFrame
            })
        else { return nil }
        let counts = formats.map { Int($0.mChannelsPerFrame) }
        let total = counts.reduce(0, +)
        guard total <= 64 else { return nil }
        if dualSense {
            // 3 and 4 can drive the haptic actuators. Never route sound there.
            guard total >= 2, preferred.isEmpty || preferred == [1, 2] else { return nil }
            (left, right) = (1, 2)
        } else if total == 1 {
            (left, right) = (1, 1)
        } else if preferred.isEmpty && total == 2 {
            (left, right) = (1, 2)
        } else {
            guard preferred.count == 2, preferred[0] != preferred[1],
                preferred.allSatisfy({ (1...UInt32(total)).contains($0) })
            else { return nil }
            (left, right) = (Int(preferred[0]), Int(preferred[1]))
        }
        self.rate = rate
        layout = counts
        section = Int(rate * 1.2)
        // Aim for -40 dBFS after known attenuation. Without a gain reading
        // assume unity. Never raise the user's volume or remove a mute.
        let gain = decibels.flatMap { $0.isFinite ? max(-26.0, Double($0)) : nil } ?? 0
        peak = Float(0.01 * pow(10, -gain / 20))
    }

    func render(_ buffers: UnsafeMutableAudioBufferListPointer) {
        for buffer in buffers {
            if let base = buffer.mData { memset(base, 0, Int(buffer.mDataByteSize)) }
        }
        guard result == nil else { return }
        guard buffers.count == layout.count else { result = false; return }
        let frames = Int(buffers[0].mDataByteSize) / (4 * layout[0])
        guard frames > 0 else { return }
        for i in layout.indices {
            let buffer = buffers[i]
            guard Int(buffer.mNumberChannels) == layout[i], buffer.mData != nil,
                Int(buffer.mDataByteSize) == frames * 4 * layout[i]
            else { result = false; return }
        }
        var measured = window
        measured.frames += frames
        var first = 1
        for i in layout.indices {
            let width = layout[i]
            let samples = buffers[i].mData!.assumingMemoryBound(to: Float.self)
            for frame in 0..<frames {
                let index = cursor + frame
                let channel = (index < section ? left : right) - first
                guard channel >= 0, channel < width, index < 2 * section else { continue }
                let position = index % section - Int(rate * 0.2)
                let tail = Int(rate * 0.6) - 1 - position
                guard position >= 0, tail >= 0 else { continue }
                let ramp = min(1, Double(min(position, tail)) / (0.05 * rate))
                let frequency = index < section ? 440.0 : 660.0
                let sample = sin(2 * .pi * frequency * Double(position) / rate)
                let value = peak * Float(ramp * sample)
                samples[frame * width + channel] = value
                let amplitude = Double(value)
                measured.peak = max(measured.peak, abs(amplitude))
                if first + channel == left { measured.leftEnergy += amplitude * amplitude }
                else { measured.rightEnergy += amplitude * amplitude }
            }
            first += width
        }
        window = measured
        cursor += frames
        if cursor >= 2 * section { result = true }
    }
}
