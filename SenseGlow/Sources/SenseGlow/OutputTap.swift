import CoreAudio
import Foundation
import os

/// Output only. The private aggregate contains just the tap, never a physical
/// input or output, and playback continues on the user's existing route.
/// Call start and stop on a single control queue, distinct from audio delivery.
final class OutputTap {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var delivery: DispatchSourceUserDataAdd?

    private struct TapError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    func start(samples: @escaping ([Float], Double) -> Void,
               failure: @escaping (String) -> Void) throws {
        stop()
        guard #available(macOS 14.2, *) else {
            throw TapError("Output sync requires macOS 14.2 or later.")
        }
        do {
            // Core Audio performs the mixdown, independent of physical channel
            // count or Bluetooth device format. No processes are excluded.
            let description = CATapDescription(monoGlobalTapButExcludeProcesses: [])
            description.name = "Sense Glow Output"
            description.uuid = UUID()
            description.isPrivate = true
            description.muteBehavior = .unmuted
            try check(AudioHardwareCreateProcessTap(description, &tap), "create the audio tap")
            let composition: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Sense Glow Output",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceTapAutoStartKey: false,
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: true
                ]]
            ]
            try check(AudioHardwareCreateAggregateDevice(composition as CFDictionary, &device),
                      "create the output listener")

            let rate = try monoSampleRate()
            let queue = DispatchQueue(label: "SenseGlow.OutputPCM", qos: .userInitiated)
            let source = DispatchSource.makeUserDataAddSource(queue: queue)
            let pending = OSAllocatedUnfairLock(initialState: Pending())
            source.setEventHandler {
                let (chunk, invalid) = pending.withLock { $0.drain() }
                if invalid { failure("Output format changed. Restart output sync.") }
                else if !chunk.isEmpty { samples(chunk, rate) }
            }
            delivery = source
            source.activate()

            // The HAL invokes this block synchronously. Never enqueue unbounded
            // buffers, wait for DSP, or pass the transient input pointer on.
            let status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { _, input, _, _, _ in
                let signal = pending.withLockIfAvailableUnchecked { $0.append(input.pointee) }
                if signal == true { source.add(data: 1) }
            }
            try check(status, "attach the output listener")
            guard let proc else { throw TapError("Output sync is unavailable.") }
            try check(AudioDeviceStart(device, proc), "start output sync")
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        delivery?.cancel()
        delivery = nil
        if let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
            self.proc = nil
        }
        if device != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(device)
            device = AudioObjectID(kAudioObjectUnknown)
        }
        if #available(macOS 14.2, *), tap != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tap)
            tap = AudioObjectID(kAudioObjectUnknown)
        }
    }

    deinit { stop() }

    private func check(_ status: OSStatus, _ action: String) throws {
        if status != noErr {
            throw TapError("Could not \(action) (\(status)). Check System Audio Recording access.")
        }
    }

    private func monoSampleRate() throws -> Double {
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: format))
        try check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format),
                  "read the audio format")
        guard format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
              format.mChannelsPerFrame == 1, format.mBitsPerChannel == 32,
              format.mBytesPerFrame == 4, format.mSampleRate.isFinite, format.mSampleRate > 0
        else { throw TapError("The current output does not support a mono audio tap.") }
        // The private aggregate can run at a different rate from the source.
        // Use its clock for analysis without changing either device's rate.
        address.mSelector = kAudioDevicePropertyNominalSampleRate
        var rate = Float64(0)
        size = UInt32(MemoryLayout.size(ofValue: rate))
        if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate) != noErr || rate <= 0 {
            rate = format.mSampleRate
        }
        guard (8_000...384_000).contains(rate) else {
            throw TapError("This output sample rate is unsupported.")
        }
        return rate
    }

    struct Pending {
        var buffer = [Float](repeating: 0, count: 4096)
        var count = 0
        var invalid = false
        var notified = false

        mutating func append(_ list: AudioBufferList) -> Bool {
            guard !invalid, list.mNumberBuffers > 0 else { return false }
            let input = list.mBuffers
            guard let data = input.mData, input.mDataByteSize > 0 else { return false }
            let stride = MemoryLayout<Float>.stride
            guard list.mNumberBuffers == 1, input.mNumberChannels == 1,
                  Int(input.mDataByteSize) % stride == 0 else {
                invalid = true
                return true
            }
            let incoming = Int(input.mDataByteSize) / stride
            let size = min(incoming, buffer.count)
            if count + size > buffer.count { count = 0 }
            let start = data.assumingMemoryBound(to: Float.self).advanced(by: incoming - size)
            buffer.withUnsafeMutableBufferPointer { destination in
                destination.baseAddress!.advanced(by: count).update(from: start, count: size)
            }
            count += size
            return true
        }

        mutating func drain() -> ([Float], Bool) {
            defer { count = 0 }
            if invalid {
                defer { notified = true }
                return ([], !notified)
            }
            // Copy on the worker so the producer never pays for array CoW.
            let chunk = buffer.withUnsafeBufferPointer { Array($0.prefix(count)) }
            return (chunk, false)
        }
    }
}
