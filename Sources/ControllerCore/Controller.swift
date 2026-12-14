import Foundation
import GameController

public final class ControllerHub {
    public init() {}
    public var onConnection: (String?) -> Void = { _ in }
    public var onDevicesChanged: () -> Void = {}
    public var battery: GCDeviceBattery? { current?.battery }
    public private(set) var lightBar: LightBarOutput?
    public var onButton: (PadKey, Float) -> Void = { _, _ in }
    public var onStick: (Bool, Stick) -> Void = { _, _ in }
    private var current: GCController?
    private var observations: [NSObjectProtocol] = []
    private var inputs: [(PadKey, GCControllerButtonInput)] = []

    // Create can be bound to a system long press. Ask for immediate input
    // only while the user reserves such a button for a global shortcut.
    private var gestureDefaults: [PadKey: GCControllerElement.SystemGestureState] = [:]
    public func reserveButtons(_ keys: Set<PadKey>) {
        for (key, button) in inputs {
            if keys.contains(key) {
                if gestureDefaults[key] == nil, button.isBoundToSystemGesture {
                    gestureDefaults[key] = button.preferredSystemGestureState
                    button.preferredSystemGestureState = .disabled
                }
            } else if let original = gestureDefaults.removeValue(forKey: key) {
                button.preferredSystemGestureState = original
            }
        }
    }

    public func start() {
        GCController.shouldMonitorBackgroundEvents = true
        let center = Foundation.NotificationCenter.default
        for event in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            observations.append(
                center.addObserver(forName: event, object: nil, queue: Foundation.OperationQueue.main) {
                    [weak self] note in
                    guard let self, let pad = note.object as? GCController else { return }
                    let previous = self.current
                    if event == .GCControllerDidConnect {
                        self.scan()
                    } else if pad === self.current {
                        self.detach()
                        self.scan(excluding: pad)
                    }
                    if previous === self.current, Self.isDualSense(pad) {
                        self.onDevicesChanged()
                    }
                })
        }
        scan()
    }
    static func isDualSense(_ pad: GCController) -> Bool {
        pad.extendedGamepad is GCDualSenseGamepad
            || pad.productCategory == GCProductCategoryDualSense
            || pad.productCategory.localizedCaseInsensitiveContains("DualSense")
            || pad.vendorName?.localizedCaseInsensitiveContains("DualSense") == true
    }

    private func scan(excluding removed: GCController? = nil) {
        guard current == nil else { return }
        for pad in GCController.controllers() where pad !== removed {
            guard let profile = pad.extendedGamepad, Self.isDualSense(pad) else { continue }
            attach(pad, profile)
            return
        }
    }
    func attach(_ pad: GCController, _ gamepad: GCExtendedGamepad) {
        current = pad
        lightBar = pad.light.map(LightBarOutput.init)
        pad.handlerQueue = .main
        inputs = Self.buttonTable(gamepad)
        for (key, button) in inputs {
            button.valueChangedHandler = { [weak self, weak pad] _, value, _ in
                guard let self, let pad, pad === self.current else { return }
                self.onButton(key, value)
            }
        }
        for (left, stick) in [(true, gamepad.leftThumbstick), (false, gamepad.rightThumbstick)] {
            stick.valueChangedHandler = { [weak self, weak pad] _, x, y in
                guard let self, let pad, pad === self.current else { return }
                self.onStick(left, Stick(x: Double(x), y: Double(y)))
            }
        }
        onConnection(pad.vendorName ?? "DualSense")
    }
    static func buttonTable(_ p: GCExtendedGamepad) -> [(PadKey, GCControllerButtonInput)] {
        var list: [(PadKey, GCControllerButtonInput)] = [
            (.cross, p.buttonA), (.circle, p.buttonB), (.square, p.buttonX), (.triangle, p.buttonY),
            (.r2, p.rightTrigger), (.l2, p.leftTrigger), (.r1, p.rightShoulder), (.l1, p.leftShoulder),
            (.up, p.dpad.up), (.down, p.dpad.down), (.left, p.dpad.left), (.right, p.dpad.right),
            (.options, p.buttonMenu),
        ]
        if let button = p.buttonOptions { list.append((.create, button)) }
        if let button = p.leftThumbstickButton { list.append((.l3, button)) }
        if let button = p.rightThumbstickButton { list.append((.r3, button)) }
        if let dual = p as? GCDualSenseGamepad { list.append((.touch, dual.touchpadButton)) }
        return list
    }
    func detach() {
        reserveButtons([])
        lightBar?.apply(nil)
        lightBar = nil
        for (_, button) in inputs { button.valueChangedHandler = nil }
        current?.extendedGamepad?.leftThumbstick.valueChangedHandler = nil
        current?.extendedGamepad?.rightThumbstick.valueChangedHandler = nil
        current = nil
        inputs.removeAll()
        onConnection(nil)
    }
    deinit { observations.forEach(Foundation.NotificationCenter.default.removeObserver) }
}
