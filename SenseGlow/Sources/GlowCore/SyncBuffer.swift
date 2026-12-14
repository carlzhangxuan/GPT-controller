import Foundation

/// A fresh buffer is used for each Start action. Late callbacks from an old
/// device cannot contribute to its successor, even when the mode is identical.
public final class SyncBuffer: @unchecked Sendable {
    public enum Source { case screen, mic, output }
    public struct Snapshot {
        public let frame: StripFrame
        public let level: Double
        public let received: Bool
    }

    public let source: Source
    private let lock = NSLock()
    private var enabled = true
    private var display = StripFrame.off
    private var audio = AudioLights()
    private var received = false

    public init(_ source: Source) { self.source = source }
    public var open: Bool { lock.withLock { enabled } }

    public func clear() {
        lock.withLock {
            enabled = false
            received = false
            display = .off
            audio.reset()
        }
    }

    public func accept(frame: StripFrame) {
        lock.withLock {
            guard enabled, source == .screen else { return }
            display = frame
            received = true
        }
    }

    public func accept(samples: [Float], rate: Double) {
        lock.withLock {
            guard enabled, source != .screen, !samples.isEmpty, (8000...384000).contains(rate) else { return }
            audio.analyze(samples: samples, sampleRate: rate)
            received = true
        }
    }

    public func snapshot(brightness: Double, hue: Double, sensitivity: Double, mirror: Bool) -> Snapshot {
        lock.withLock {
            let frame: StripFrame
            if source == .screen {
                frame = mirror ? StripFrame(pixels: display.pixels.reversed()) : display
            } else {
                frame = audio.render(hue: hue, sensitivity: sensitivity)
            }
            return Snapshot(frame: frame.dimmed(to: brightness), level: audio.level, received: received)
        }
    }
}
