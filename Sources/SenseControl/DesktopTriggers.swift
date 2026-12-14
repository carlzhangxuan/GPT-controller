import AppKit
import Carbon.HIToolbox

enum DesktopTrigger: Hashable {
    case key(UInt16), mouse(Int)
}

// Only claim an up event if its down belonged to this registration. This also
// prevents held keys repeating an action or an unmatched release firing Send.
struct DesktopTriggerFilter {
    enum Result: Equatable { case pass, consume, deliver }
    let mapped: Set<DesktopTrigger>
    private(set) var held: Set<DesktopTrigger> = []

    init(_ mapped: Set<DesktopTrigger>) { self.mapped = mapped }

    mutating func route(_ trigger: DesktopTrigger, down: Bool, physical: Bool = true) -> Result {
        guard physical, mapped.contains(trigger) else { return .pass }
        if case .mouse(let button) = trigger, !(2...4).contains(button) { return .pass }
        if down {
            return held.insert(trigger).inserted ? .deliver : .consume
        }
        return held.remove(trigger) == nil ? .pass : .deliver
    }
}

final class DesktopTriggers {
    private static let signature: OSType = 0x53435452 // SCTR
    private var nextID: UInt32 = 0
    private var keys: [UInt32: UInt16] = [:]
    private var registrations: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private var keyboard = DesktopTriggerFilter([])
    private var mouseTap: MouseButtonTap?
    private var receive: ((DesktopTrigger, Bool) -> Void)?
    private var generation: UInt64 = 0

    // Called on main only while the mapped application is in front.
    func configure(
        keys: Set<UInt16>, mouse: Set<Int>, modifiers: [UInt16: CGEventFlags] = [:],
        receive: @escaping (DesktopTrigger, Bool) -> Void
    ) -> Set<DesktopTrigger> {
        precondition(Thread.isMainThread)
        stop()
        var failed = Set(keys.map(DesktopTrigger.key) + mouse.map(DesktopTrigger.mouse))
        guard !failed.isEmpty, AXIsProcessTrusted() else { return failed }
        self.receive = receive
        if !keys.isEmpty, installHandler() {
            for code in keys where code < 128 {
                let flags = modifiers[code] ?? GeneralHotkey.defaultFlags
                guard let carbon = GeneralHotkey.carbon(flags, for: code) else { continue }
                nextID &+= 1
                let id = EventHotKeyID(signature: Self.signature, id: nextID)
                var ref: EventHotKeyRef?
                guard RegisterEventHotKey(
                    UInt32(code), carbon, id, GetApplicationEventTarget(),
                    OptionBits(kEventHotKeyExclusive), &ref
                ) == noErr, let ref else { continue }
                self.keys[nextID] = code
                registrations.append(ref)
                failed.remove(.key(code))
            }
            keyboard = DesktopTriggerFilter(Set(self.keys.values.map(DesktopTrigger.key)))
        }
        let buttons = Set(mouse.filter { (2...4).contains($0) }.map(DesktopTrigger.mouse))
        if !buttons.isEmpty {
            let token = generation
            let tap = MouseButtonTap(buttons) { [weak self] trigger, down in
                guard let self, self.generation == token else { return }
                self.receive?(trigger, down)
            }
            if tap.start() {
                mouseTap = tap
                failed.subtract(buttons)
            }
        }
        if registrations.isEmpty && mouseTap == nil { stop() }
        return failed
    }

    func stop() {
        generation &+= 1
        receive = nil
        mouseTap?.stop()
        mouseTap = nil
        for ref in registrations { UnregisterEventHotKey(ref) }
        registrations.removeAll()
        keys.removeAll()
        keyboard = DesktopTriggerFilter([])
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    deinit { stop() }

    private func installHandler() -> Bool {
        var types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        return InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                return Unmanaged<DesktopTriggers>.fromOpaque(context).takeUnretainedValue().handle(event)
            },
            types.count, &types, Unmanaged.passUnretained(self).toOpaque(), &handler
        ) == noErr
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var id = EventHotKeyID()
        guard GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            nil, MemoryLayout<EventHotKeyID>.size, nil, &id
        ) == noErr, id.signature == Self.signature, let key = keys[id.id] else {
            return OSStatus(eventNotHandledErr)
        }

        let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
        // Carbon already matched the chord. A live key-state query can miss a
        // fast tap if the AX work on the main thread delayed event delivery.
        let source = CopyEventCGEvent(event)?.takeRetainedValue()
        let generated = (source?.type == .keyDown || source?.type == .keyUp)
            && source?.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid())
        if keyboard.route(.key(key), down: down, physical: !generated) == .deliver {
            let token = generation
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                self.receive?(.key(key), down)
            }
        }
        return noErr
    }
}

// A dedicated run loop returns the mouse event immediately, even if a slow
// accessibility call is occupying the UI thread. Only mapped buttons are consumed.
private final class MouseButtonTap {
    private var filter: DesktopTriggerFilter
    private let receive: (DesktopTrigger, Bool) -> Void
    private var port: CFMachPort?

    init(_ buttons: Set<DesktopTrigger>, receive: @escaping (DesktopTrigger, Bool) -> Void) {
        filter = DesktopTriggerFilter(buttons)
        self.receive = receive
    }

    func start() -> Bool {
        let mask = CGEventMask(1) << CGEventType.otherMouseDown.rawValue
            | CGEventMask(1) << CGEventType.otherMouseUp.rawValue
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let tap = Unmanaged<MouseButtonTap>.fromOpaque(context).takeUnretainedValue()
                return tap.handle(type, event: event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            CFMachPortInvalidate(port)
            return false
        }
        self.port = port
        Thread.detachNewThread { [self] in
            // The run loop owns the sole consumer of filter state. Keep the
            // callback context alive until invalidation removes the source.
            withExtendedLifetime(self) {
                CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
                while CFMachPortIsValid(port) {
                    CFRunLoopRunInMode(.defaultMode, 1, false)
                }
                CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .defaultMode)
            }
        }
        return true
    }

    func stop() {
        if let port { CFMachPortInvalidate(port) }
    }

    private func handle(_ type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            for trigger in filter.held { emit(trigger, down: false) }
            filter = DesktopTriggerFilter(filter.mapped)
            if type == .tapDisabledByTimeout, let port, CFMachPortIsValid(port) {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }
        guard type == .otherMouseDown || type == .otherMouseUp else { return Unmanaged.passUnretained(event) }
        let trigger = DesktopTrigger.mouse(Int(event.getIntegerValueField(.mouseEventButtonNumber)))
        let down = type == .otherMouseDown
        switch filter.route(trigger, down: down) {
        case .pass: return Unmanaged.passUnretained(event)
        case .consume: return nil
        case .deliver:
            emit(trigger, down: down)
            return nil
        }
    }

    private func emit(_ trigger: DesktopTrigger, down: Bool) {
        DispatchQueue.main.async { [receive] in receive(trigger, down) }
    }
}

// General Input restricts dictation and typing to editable fields. Music releases its bindings during text entry.
// Observe the focused element, never text or key events. The periodic device
// check also handles editors that do not support AX notifications.
final class DesktopFocusObserver {
    private var observer: AXObserver?
    private var pid: pid_t?
    private var changed: (() -> Void)?

    func follow(_ target: pid_t?, changed: @escaping () -> Void) {
        let next = target == getpid() ? nil : target
        guard next != pid else { return }
        stop()
        guard let next else { return }
        pid = next
        var result: AXObserver?
        let status = AXObserverCreate(next, { _, _, _, context in
            guard let context else { return }
            let owner = Unmanaged<DesktopFocusObserver>.fromOpaque(context).takeUnretainedValue()
            owner.changed?()
        }, &result)
        guard status == .success, let result,
            AXObserverAddNotification(result, AXUIElementCreateApplication(next),
                kAXFocusedUIElementChangedNotification as CFString, Unmanaged.passUnretained(self).toOpaque()) == .success
        else { return }
        self.changed = changed
        observer = result
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(result), .commonModes)
    }

    private func stop() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        changed = nil
        pid = nil
    }

    deinit { stop() }
}
