import Foundation

public enum PadKey: String, Codable, CaseIterable, Identifiable {
    case r2, cross, circle, square, triangle, l1, l2, r1, touch, up, down, left, right, l3, r3, create, options
    public var id: String { rawValue }
    public var name: String {
        switch self {
        case .r2: return "R2"
        case .cross: return "×"
        case .circle: return "○"
        case .square: return "□"
        case .triangle: return "△"
        case .l1: return "L1"
        case .l2: return "L2"
        case .r1: return "R1"
        case .touch: return "Touchpad"
        case .up: return "↑"
        case .down: return "↓"
        case .left: return "←"
        case .right: return "→"
        case .l3: return "L3"
        case .r3: return "R3"
        case .create: return "Create"
        case .options: return "Options"
        }
    }
}

// Remember the action at press time, so a remap never turns a release into a different action.
public struct PressTracker<Action> {
    public init() {}
    public private(set) var held = [PadKey: Action]()
    public mutating func change(_ key: PadKey, value: Float, binding: @autoclosure () -> Action) -> (
        Action, Bool
    )? {
        let trigger = key == .l2 || key == .r2
        if let action = held[key] {
            guard value <= (trigger ? 0.16 : 0.4) else { return nil }
            held[key] = nil
            return (action, false)
        }
        guard value >= (trigger ? 0.38 : 0.5) else { return nil }
        let action = binding()
        held[key] = action
        return (action, true)
    }
}

public struct Stick {
    public init(x: Double = 0, y: Double = 0) {
        self.x = x
        self.y = y
    }
    public var x = 0.0, y = 0.0
    public func velocity(deadZone: Double, speed: Double) -> Stick {
        let r = hypot(x, y)
        guard r.isFinite, r > deadZone, r > 0, deadZone < 1 else { return Stick() }
        let amplitude = (min(r, 1) - deadZone) / (1 - deadZone)
        let factor = (0.12 * amplitude + 0.88 * amplitude * amplitude) * speed / r
        return Stick(x: x * factor, y: y * factor)
    }
}

// A tap resolves on release. A hold resolves at the deadline even if its timer runs late.
// Tokens isolate a new press from callbacks left over from a previous press or a disconnect.
public struct TimedPressBySource<Source: Equatable, Context> {
    public enum Gesture: Equatable { case tap, hold }
    public struct Result {
        public let gesture: Gesture
        public let context: Context
    }
    private var pending: (key: Source, deadline: Double, context: Context)?
    private var token: UInt64 = 0
    public init() {}
    public mutating func begin(_ key: Source, now: Double, duration: Double, context: Context) -> UInt64 {
        token &+= 1
        pending = (key, now + duration, context)
        return token
    }
    public mutating func release(_ key: Source, now: Double) -> Result? {
        guard let press = pending, press.key == key else { return nil }
        pending = nil
        return Result(gesture: now >= press.deadline ? .hold : .tap, context: press.context)
    }
    public mutating func timeout(_ id: UInt64) -> Result? {
        guard id == token, let press = pending else { return nil }
        pending = nil
        return Result(gesture: .hold, context: press.context)
    }
    public mutating func cancel() { pending = nil }
}

public typealias TimedPress<Context> = TimedPressBySource<PadKey, Context>
