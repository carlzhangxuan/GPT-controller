import Foundation

public enum Effect: String, Codable, CaseIterable {
    case solid = "Solid"
    case breathe = "Breathe"
    case drift = "Drift"
    case spectrum = "Spectrum"
}

public struct GlowSettings: Codable, Equatable {
    public var effect: Effect = .drift
    public var hue = 0.53
    public var brightness = 0.22
    public var speed = 1.0

    public init() {}

    public func sanitized() -> Self {
        var s = self
        s.hue = hue.isFinite ? min(1, max(0, hue)) : 0.53
        s.brightness = brightness.isFinite ? min(0.50, max(0.01, brightness)) : 0.22
        s.speed = speed.isFinite ? min(2, max(0.25, speed)) : 1
        return s
    }
}

public struct Pixel: Equatable {
    public let r, g, b: UInt8
    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }
    public static let black = Pixel(r: 0, g: 0, b: 0)

    public static func color(_ hue: Double, level: Double) -> Pixel {
        guard hue.isFinite, level.isFinite else { return .black }
        let h = (hue - floor(hue)) * 6
        let value = min(1, max(0, level)) * 255
        func channel(_ offset: Double) -> UInt8 {
            let x = (h + offset).truncatingRemainder(dividingBy: 6)
            return UInt8(clamping: Int((value * min(1, max(0, abs(x - 3) - 1))).rounded()))
        }
        return Pixel(r: channel(0), g: channel(4), b: channel(2))
    }
}

public struct StripFrame: Equatable {
    public static let sides = 14, top = 26
    public static let count = 2 * sides + top
    public static let testDuration: TimeInterval = 12
    public let pixels: [Pixel]
    public init(pixels: [Pixel]) {
        precondition(pixels.count == Self.count)
        self.pixels = pixels
    }

    /// Live sources produce unscaled RGB. Apply the same USB limit as local effects.
    public func dimmed(to brightness: Double) -> StripFrame {
        guard brightness.isFinite, brightness > 0 else { return .off }
        let scale = min(0.50, brightness)
        func channel(_ c: UInt8) -> UInt8 { UInt8((Double(c) * scale).rounded()) }
        return StripFrame(pixels: pixels.map { Pixel(r: channel($0.r), g: channel($0.g), b: channel($0.b)) })
    }

    public static let off = StripFrame(pixels: Array(repeating: .black, count: count))

    public static func test(at seconds: TimeInterval) -> StripFrame? {
        guard (0..<testDuration).contains(seconds) else { return nil }
        let hue = floor(seconds / 4) / 3
        return StripFrame(pixels: Array(repeating: .color(hue, level: 0.16), count: count))
    }

    public static func render(_ settings: GlowSettings, seconds: TimeInterval) -> StripFrame {
        let s = settings.sanitized()
        let t = seconds.isFinite ? seconds.truncatingRemainder(dividingBy: 3600) * s.speed : 0
        return StripFrame(pixels: (0..<count).map { i in
            let fraction = Double(i) / Double(count)
            var hue = s.hue
            var gain = 1.0
            switch s.effect {
            case .solid: break
            case .breathe:
                gain = 0.58 + 0.42 * cos(2 * .pi * t / 6)
            case .drift:
                let wave = 2 * .pi * (fraction - t / 15)
                hue += 0.14 * (1 + sin(wave))
                gain = 0.82 + 0.18 * cos(wave)
            case .spectrum:
                hue += fraction - t / 18
            }
            return .color(hue, level: s.brightness * gain)
        })
    }

    // SkyDimo uses the actual pixel count and no Adalight XOR byte.
    // https://github.com/hyperion-project/hyperion.ng/blob/master/libsrc/leddevice/dev_serial/LedDeviceSkydimo.cpp
    public var bytes: [UInt8] {
        var buffer: [UInt8] = [0x41, 0x64, 0x61, 0, 0, UInt8(Self.count)]
        buffer.reserveCapacity(6 + 3 * Self.count)
        for pixel in pixels { buffer.append(contentsOf: [pixel.r, pixel.g, pixel.b]) }
        return buffer
    }
}
