import GameController

/// Only the paired GameController light is written. Keep its pre-session
/// color per attachment so it can be handed back when the service pauses.
public final class LightBarOutput {
    public typealias RGB = SIMD3<Float>
    private let read: () -> RGB
    private let write: (RGB) -> Void
    private var previous: RGB?
    private var last: RGB?
    public var currentColor: RGB { read() }

    public convenience init(_ light: GCDeviceLight) {
        self.init(read: {
            let color = light.color
            return RGB(color.red, color.green, color.blue)
        }, write: {
            light.color = GCColor(red: $0.x, green: $0.y, blue: $0.z)
        })
    }

    init(read: @escaping () -> RGB, write: @escaping (RGB) -> Void) {
        self.read = read
        self.write = write
    }

    public func apply(_ value: RGB?) {
        guard let value else {
            if let previous { write(previous) }
            previous = nil
            last = nil
            return
        }
        guard value.x.isFinite, value.y.isFinite, value.z.isFinite else { return }
        let color = value.clamped(lowerBound: .zero, upperBound: RGB(repeating: 1))
        guard color != last else { return }
        if previous == nil { previous = read() }
        write(color)
        last = color
    }

    deinit { apply(nil) }
}
