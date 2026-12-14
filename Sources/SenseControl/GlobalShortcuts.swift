import ControllerCore

/// Stored once per Mac, outside the portable per-application mapping files.
struct GlobalShortcuts: Equatable, Codable {
    // Reserve all four directions for the wheel itself.
    static let availableKeys = PadKey.allCases.filter { ![.up, .down, .left, .right].contains($0) }
    private var wheelKey: PadKey? = .l1
    private var panelKey: PadKey? = .options

    var wheel: PadKey? {
        get { wheelKey.flatMap { Self.availableKeys.contains($0) ? $0 : nil } }
        set {
            if let newValue, !Self.availableKeys.contains(newValue) { return }
            if let newValue, newValue == panelKey { panelKey = wheel }
            wheelKey = newValue
        }
    }
    var openPanel: PadKey? {
        get {
            guard let panelKey, panelKey != wheel, Self.availableKeys.contains(panelKey) else { return nil }
            return panelKey
        }
        set {
            if let newValue, !Self.availableKeys.contains(newValue) { return }
            if let newValue, newValue == wheel { wheelKey = openPanel }
            panelKey = newValue
        }
    }
    var offKey: PadKey {
        // Two assignments can reserve at most two of these three buttons.
        if !reserves(.circle) { return .circle }
        return reserves(.cross) ? .square : .cross
    }
    func reserves(_ key: PadKey) -> Bool { wheel == key || openPanel == key }
    func title(for key: PadKey) -> String? {
        if key == wheel { return "Profile wheel" }
        if key == openPanel { return "Open Overview" }
        return nil
    }
}

/// Receives physical press edges before app mappings. The wheel takes ownership
/// immediately so navigating during the hold delay never sends an app command.
struct ProfileWheelInput {
    static let holdDuration = 0.45
    enum Effect: Equatable {
        case passThrough, consumed, arm(UInt64), redraw, dismiss(ControlSelection?), openOverview
    }
    private(set) var trigger: PadKey?
    private(set) var visible = false
    private(set) var highlighted: ControlSelection?
    private var serial: UInt64 = 0
    private var consumed = Set<PadKey>()
    private var stickSector: ControlSelection?

    mutating func button(_ key: PadKey, down: Bool, shortcuts: GlobalShortcuts, canSwitch: Bool) -> Effect {
        if !down {
            guard consumed.remove(key) != nil else { return .passThrough }
            guard key == trigger else { return .consumed }
            let selection = visible && canSwitch ? highlighted : nil
            clearHold()
            return .dismiss(selection)
        }

        if key == shortcuts.openPanel {
            consumed.insert(key)
            clearHold()
            return .openOverview
        }
        if key == shortcuts.wheel {
            consumed.insert(key)
            guard canSwitch else { return .consumed }
            serial &+= 1
            trigger = key
            return .arm(serial)
        }
        guard trigger != nil else { return .passThrough }
        consumed.insert(key)
        switch key {
        case .up: return select(.chatGPT)
        case .right: return select(.googleMeet)
        case .down: return select(.voiceInput)
        case .left: return select(.appleMusic)
        case shortcuts.offKey: return select(.off)
        default: return .consumed
        }
    }

    mutating func reveal(_ id: UInt64) -> Bool {
        guard trigger != nil, serial == id, !visible else { return false }
        visible = true
        return true
    }

    mutating func leftStick(_ value: Stick) -> Effect {
        guard trigger != nil else { return .passThrough }
        let x = abs(value.x), y = abs(value.y)
        guard x.isFinite, y.isFinite else { return .consumed }
        // Returning to center rearms the stick without losing a selection.
        // A narrow diagonal gap prevents flicker and preserves D-pad input.
        if max(x, y) < 0.30 { stickSector = nil }
        guard max(x, y) >= 0.55, abs(x - y) >= 0.10 else { return .consumed }
        let sector: ControlSelection = x > y
            ? (value.x > 0 ? .googleMeet : .appleMusic)
            : (value.y > 0 ? .chatGPT : .voiceInput)
        guard sector != stickSector else { return .consumed }
        stickSector = sector
        return select(sector)
    }

    private mutating func select(_ profile: ControlSelection) -> Effect {
        guard highlighted != profile else { return .consumed }
        highlighted = profile
        return visible ? .redraw : .consumed
    }

    private mutating func clearHold() {
        trigger = nil
        visible = false
        highlighted = nil
        stickSector = nil
    }

    mutating func reset(held: Set<PadKey>) {
        clearHold()
        // Never send an up edge to the newly selected application.
        consumed = held
    }
}
