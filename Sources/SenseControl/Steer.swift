import AppKit

// Observe structural changes only. A successful OS request is never a delivery receipt.
struct QueueObservation<Node: Hashable> {
    enum State: Equatable { case pending, unchanged, changed, inconclusive }
    let selected: Node
    let initialCount: Int
    private(set) var state: State = .pending
    private var consecutive = 0

    init(selected: Node, count: Int) {
        self.selected = selected
        initialCount = count
    }

    mutating func observe(_ controls: ChatControls<Node>, originalInvalid: Bool, last: Bool) {
        guard state == .pending else { return }
        let actions = controls.queuedActions
        let stillPresent = controls.buttons.contains { $0.node == selected }
        let hasContext =
            controls.editor != nil
            || controls.buttons.contains {
                $0.matches(controls.profile.dictationLabels["start"] ?? [])
            }
        let reduced = actions.count < initialCount && !stillPresent && originalInvalid && hasContext
        consecutive = reduced ? consecutive + 1 : 0
        if consecutive >= 2 {
            state = .changed
        } else if last {
            state = stillPresent ? .unchanged : .inconclusive
        }
    }
}

struct ButtonPoint {
    let location: CGPoint
    let previous: CGPoint

    init?(bounds: CGRect, previous: CGPoint) {
        guard bounds.width >= 4, bounds.height >= 4, bounds.midX.isFinite, bounds.midY.isFinite else {
            return nil
        }
        self.previous = previous
        location = CGPoint(x: bounds.midX.rounded(), y: bounds.midY.rounded())
    }

    func atTarget(_ position: CGPoint) -> Bool {
        hypot(position.x - location.x, position.y - location.y) <= 1.5
    }

    func canClick(bounds: CGRect, position: CGPoint, matchingHit: Bool, mouseFree: Bool) -> Bool {
        matchingHit && mouseFree && atTarget(position) && bounds.insetBy(dx: 1, dy: 1).contains(location)
    }

    static var mouseFree: Bool {
        ![CGMouseButton.left, .right, .center].contains {
            CGEventSource.buttonState(.combinedSessionState, button: $0)
        }
    }

    private func move(to point: CGPoint) -> Bool {
        guard Self.mouseFree,
            let event = CGEvent(
                mouseEventSource: nil, mouseType: .mouseMoved,
                mouseCursorPosition: point, mouseButton: .left)
        else { return false }
        event.post(tap: .cghidEventTap)
        return true
    }

    func hover() -> Bool { move(to: location) }

    func restore() {
        guard let current = CGEvent(source: nil)?.location, atTarget(current), !atTarget(previous) else {
            return
        }
        _ = move(to: previous)
    }

    func clickEvents(bounds: CGRect, position: CGPoint, matchingHit: Bool, mouseFree: Bool) -> [CGEvent] {
        guard canClick(bounds: bounds, position: position, matchingHit: matchingHit, mouseFree: mouseFree)
        else { return [] }
        return buttonEvents()
    }

    func buttonEvents() -> [CGEvent] {
        guard
            let down = CGEvent(
                mouseEventSource: nil, mouseType: .leftMouseDown,
                mouseCursorPosition: location, mouseButton: .left),
            let up = CGEvent(
                mouseEventSource: nil, mouseType: .leftMouseUp,
                mouseCursorPosition: location, mouseButton: .left)
        else { return [] }
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState, value: 1)
        }
        return [down, up]
    }

    func click(bounds: CGRect, matchingHit: Bool) -> Bool {
        guard let current = CGEvent(source: nil)?.location else { return false }
        let events = clickEvents(
            bounds: bounds, position: current, matchingHit: matchingHit, mouseFree: Self.mouseFree)
        guard events.count == 2 else { return false }
        for event in events { event.post(tap: .cghidEventTap) }
        return true
    }
}

extension Composer {
    typealias Observation = QueueObservation<AXUIElement>
    struct SteerTarget {
        let node: AXUIElement
        let observation: Observation
        let point: ButtonPoint?
    }
    enum Preparation {
        case ready(SteerTarget)
        case unavailable, missingControls, disabled, busy, changed, obscured
    }

    func prepareSteer(_ method: SteerActivation) -> Preparation {
        guard app.bundleIdentifier == profile.primaryBundle, hasOriginalWindow else { return .changed }
        let snapshot = controls(queue: true)
        let actions = snapshot.queuedActions
        guard let action = actions.first else {
            return snapshot.editor == nil && snapshot.buttons.isEmpty ? .missingControls : .unavailable
        }
        guard action.enabled else { return .disabled }
        guard !inspect().busy else { return .busy }
        guard hasOriginalWindow, isSteerButton(action.node) else { return .changed }
        let observation = Observation(selected: action.node, count: actions.count)
        if method == .press {
            return .ready(SteerTarget(node: action.node, observation: observation, point: nil))
        }
        guard let point = hoverButton(action.node) else { return .obscured }
        return .ready(SteerTarget(node: action.node, observation: observation, point: point))
    }

    func hoverButton(_ node: AXUIElement) -> ButtonPoint? {
        guard let frame = Self.controlFrame(node), let current = CGEvent(source: nil)?.location,
            let point = ButtonPoint(bounds: frame, previous: current),
            ownedHit(at: point.location) != nil, hasOriginalWindow, point.hover()
        else { return nil }
        return point
    }

    private func clickButton(_ node: AXUIElement, point: ButtonPoint) -> Bool {
        guard let frame = Self.controlFrame(node) else { return false }
        let matches = hitsButton(node, at: point.location)
        return hasOriginalWindow && point.click(bounds: frame, matchingHit: matches)
    }

    // Target the window directly. Unlike a hover click this must not move
    // the system pointer, even when the controller stick is off center.
    func clickModelButton(_ node: AXUIElement, point: ButtonPoint) -> Bool {
        guard hasOriginalWindow, app.isActive, let bounds = Self.controlFrame(node),
            Self.read(node, kAXEnabledAttribute) as? Bool != false,
            bounds.insetBy(dx: 1, dy: 1).contains(point.location),
            hitsButton(node, at: point.location), ButtonPoint.mouseFree
        else { return false }
        let events = point.buttonEvents()
        guard events.count == 2, hasOriginalWindow, app.isActive else { return false }
        for event in events { event.postToPid(pid) }
        return true
    }

    func clickQuestionButton(_ action: Controls.Control, point: ButtonPoint) -> Bool {
        guard hasOriginalWindow, Self.read(action.node, kAXEnabledAttribute) as? Bool != false else {
            return false
        }
        let labels = Controls.buttonNames(action.node) { Self.read($0, $1) }
        let current = Controls.Control(node: action.node, names: labels)
        let originals = profile.questions.actions.filter { action.matchesCardLabel([$0]) }
        guard current.matchesCardLabel(originals) else { return false }
        return clickButton(action.node, point: point)
    }

    // Only used when Return could not be targeted. Never send Return as a
    // retry after an AX press, including when Electron times out.
    func pressDraftSend(_ action: Controls.Control) -> Bool {
        guard hasOriginalWindow, action.enabled, let frame = Self.controlFrame(action.node),
            let point = ButtonPoint(bounds: frame, previous: .zero),
            hitsButton(action.node, at: point.location),
            Self.read(action.node, kAXEnabledAttribute) as? Bool == true,
            Self.read(action.node, kAXRoleAttribute) as? String == kAXButtonRole,
            let labels = profile.fields.sendLabels else { return false }
        let current = Controls.Control(node: action.node,
            names: Controls.buttonNames(action.node) { Self.read($0, $1) })
        guard current.matchesCardLabel(labels.filter { action.matchesCardLabel([$0]) }), hasOriginalWindow
        else { return false }
        let result = AXUIElementPerformAction(action.node, kAXPressAction as CFString)
        return result == .success || result == .cannotComplete
    }

    private func ownedHit(at point: CGPoint) -> AXUIElement? {
        var hit: AXUIElement?
        var owner: pid_t = 0
        guard
            AXUIElementCopyElementAtPosition(
                AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit)
                == .success,
            let hit, AXUIElementGetPid(hit, &owner) == .success, owner == pid
        else { return nil }
        return hit
    }

    private func isSteerButton(_ node: AXUIElement) -> Bool {
        let label = Controls.buttonNames(node) { Self.read($0, $1) }
        return Controls.Control(node: node, names: label).matchesCardLabel(profile.steering.steerLabels)
            && Self.read(node, kAXEnabledAttribute) as? Bool != false
    }

    private func hitsButton(_ button: AXUIElement, at point: CGPoint) -> Bool {
        guard var hit = ownedHit(at: point) else { return false }
        // The hit can be the label or icon inside the button. A sibling never qualifies.
        for _ in 0..<7 {
            if CFEqual(hit, button) { return true }
            guard let parent = Self.element(hit, kAXParentAttribute), !CFEqual(parent, root) else { break }
            hit = parent
        }
        return false
    }

    func activateSteer(_ action: SteerTarget) -> Bool {
        guard hasOriginalWindow, isSteerButton(action.node) else { return false }
        if let point = action.point {
            return clickButton(action.node, point: point)
        }
        let result = AXUIElementPerformAction(action.node, kAXPressAction as CFString)
        return result == .success || result == .cannotComplete
    }

    func observeSteer(_ prior: Observation, last: Bool) -> Observation {
        var result = prior
        let snapshot = controls(queue: true)
        var role: CFTypeRef?
        let invalid =
            AXUIElementCopyAttributeValue(prior.selected, kAXRoleAttribute as CFString, &role)
            == .invalidUIElement
        result.observe(snapshot, originalInvalid: invalid, last: last)
        return result
    }
}
