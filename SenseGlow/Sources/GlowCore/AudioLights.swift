import Foundation

/// A streaming mono meter and four-band light display. Call analyze and render
/// on the same queue. Only filter states and aggregate energies survive a callback.
public struct AudioLights {
    private typealias Bands = SIMD4<Double>
    private var rate = 0.0
    private var coefficients = Bands.zero
    private var lowPass = Bands.zero
    private var energy = Bands.zero
    private var totalEnergy = 0.0
    private var count = 0
    private var bands = Bands.zero
    private var pulses = [Double](repeating: 0, count: 8)
    public private(set) var level = 0.0

    public init() {}
    public mutating func reset() { self = Self() }

    /// Accumulate all PCM callbacks between light frames, weighting by sample count.
    public mutating func analyze(samples: [Float], sampleRate: Double) {
        guard !samples.isEmpty, (8_000...384_000).contains(sampleRate) else { return }
        if sampleRate != rate {
            reset()
            rate = sampleRate
            // Adjacent low-pass differences give overlapping bands for bass,
            // voice, presence and treble. Remove subsonic and DC energy first.
            let cutoffs = Bands(28, 180, 800, 3_200)
            for i in 0..<4 {
                coefficients[i] = 1 - exp(-2 * .pi * cutoffs[i] / rate)
            }
        }
        for sample in samples {
            let x = sample.isFinite ? Double(min(1, max(-1, sample))) : 0
            lowPass += coefficients * (Bands(repeating: x) - lowPass)
            let output = Bands(lowPass[1], lowPass[2], lowPass[3], x) - lowPass
            energy += output * output
            let signal = x - lowPass[0]
            totalEnergy += signal * signal
        }
        count += samples.count
    }

    /// Render at about 24 Hz. Silent or paused sources decay even when no new
    /// callbacks arrive. Values here precede the strip-wide brightness limit.
    public mutating func render(hue: Double, sensitivity: Double) -> StripFrame {
        let gain = sensitivity.isFinite ? min(3, max(0.25, sensitivity)) : 1
        let n = Double(max(count, 1))
        func intensity(_ sum: Double) -> Double {
            // Soft compression keeps both speech and loud music responsive.
            let amplitude = max(0, sqrt(sum / n) * gain - 0.002)
            return amplitude / (amplitude + 0.075)
        }
        func follow(_ old: Double, _ target: Double) -> Double {
            let value = target > old ? 0.82 * target + 0.18 * old : 0.74 * old + 0.26 * target
            return value < 0.002 ? 0 : value
        }

        let next = intensity(totalEnergy)
        let attack = max(next - level, intensity(energy[0]) - bands[0])
        level = follow(level, next)
        for i in 0..<4 { bands[i] = follow(bands[i], intensity(energy[i])) }
        energy = .zero
        totalEnergy = 0
        count = 0

        // Each onset travels from the top center towards both lower corners.
        pulses.removeLast()
        pulses.insert(min(1, max(0, attack - 0.06) * 1.8), at: 0)
        if level == 0 && bands == .zero && pulses.allSatisfy({ $0 == 0 }) { return .off }
        let base = hue.isFinite ? hue - floor(hue) : 0.53
        let half = StripFrame.count / 2
        var pixels = [Pixel](repeating: .black, count: StripFrame.count)
        for i in 0..<half {
            let x = Double(i) / Double(half - 1)
            func blend(_ a: Double, _ b: Double, _ fraction: Double) -> Double {
                a + (b - a) * fraction
            }
            let bin = min(2, Int(x * 3))
            let band = blend(bands[bin], bands[bin + 1], x * 3 - Double(bin))
            let t = x * Double(pulses.count - 1)
            let j = min(pulses.count - 2, Int(t))
            let pulse = blend(pulses[j], pulses[j + 1], t - Double(j))
            let color = Pixel.color(base + 0.18 * x + 0.08 * pulse,
                                    level: 0.84 * band + 0.16 * level + 0.33 * pulse)
            pixels[half - 1 - i] = color
            pixels[half + i] = color
        }
        return StripFrame(pixels: pixels)
    }
}
