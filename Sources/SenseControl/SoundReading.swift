import AVFoundation

/// The history and scale keep only level values. Hold the peak marker for 650 ms.
struct SoundReading: Equatable {
    private(set) var rms = -120.0
    private(set) var peak = -120.0
    private var holdUntil = 0.0
    private var previous: Double?
    private(set) var history = Array(repeating: -120.0, count: 32)

    static func fraction(_ db: Double) -> Double { min(1, max(0, (db + 60) / 60)) }
    var label: String {
        guard rms >= -60 else { return "—" }
        let rounded = Int(rms.rounded())
        return rounded == 0 ? "0" : "−\(-rounded)"
    }
    mutating func push(_ level: Double, _ crest: Double, at now: Double = ProcessInfo.processInfo.systemUptime) {
        guard level.isFinite || level == -.infinity, crest.isFinite || crest == -.infinity, now.isFinite else { return }
        let step = max(0, now - (previous ?? now))
        rms = max(-120, min(0, level))
        let samplePeak = max(rms, min(0, crest))
        if samplePeak >= peak {
            peak = samplePeak
            holdUntil = now + 0.65
        } else {
            let elapsed = min(step, max(0, now - holdUntil))
            peak = max(samplePeak, peak - elapsed * 30)
        }
        previous = now
        history.removeFirst()
        history.append(rms)
    }
}

// A fixed 50 ms window, independent of callback boundaries. Sum each channel
// separately so a mono input exposed as stereo cannot cancel or dilute itself.
struct LevelWindow {
    private var energy: [Double] = []
    private var rate = 0.0
    private var samples = 0
    private var peak = 0.0

    static func db(_ amplitude: Double) -> Double {
        min(0, 20 * log10(max(0.000001, amplitude)))
    }

    mutating func consume(_ buffers: UnsafeMutableAudioBufferListPointer, count: Int,
                          rate: Double, emit: (Double, Double) -> Void) -> Bool {
        guard rate.isFinite, (1...1_000_000).contains(rate), count > 0, !buffers.isEmpty else { return false }
        var channels = 0
        for b in buffers {
            let n = Int(b.mNumberChannels)
            guard n > 0, b.mData != nil, Int(b.mDataByteSize) / 4 / n >= count else { return false }
            channels += n
        }
        if channels != energy.count || self.rate != rate {
            energy = Array(repeating: 0, count: channels)
            self.rate = rate
            samples = 0
            peak = 0
        }
        let window = max(1, Int((rate * 0.05).rounded()))
        var offset = 0
        while offset < count {
            let frames = min(window - samples, count - offset)
            var channel = 0
            for buffer in buffers {
                let n = Int(buffer.mNumberChannels)
                let values = buffer.mData!.assumingMemoryBound(to: Float.self)
                for i in (offset * n)..<((offset + frames) * n) {
                    let x = Double(values[i])
                    guard x.isFinite else { continue }
                    energy[channel + i % n] += x * x
                    peak = max(peak, abs(x))
                }
                channel += n
            }
            samples += frames
            offset += frames
            if samples == window {
                emit(Self.db(sqrt((energy.max() ?? 0) / Double(window))), Self.db(peak))
                for c in energy.indices { energy[c] = 0 }
                peak = 0
                samples = 0
            }
        }
        return true
    }
}
