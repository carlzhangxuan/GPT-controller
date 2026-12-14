import AppKit
import Carbon.HIToolbox

// General Input never activates an application. Bind the entire gesture to
// one window and one element without reading its contents or the clipboard.
struct VoiceDestination {
    let isCurrent: () -> Bool
    let insert: (String) -> Bool
    let key: (PadAction) -> Bool

    static func stroke(_ action: PadAction) -> KeyStroke? {
        switch action {
        case .send: return KeyStroke(kVK_Return)
        case .up: return KeyStroke(kVK_UpArrow)
        case .down: return KeyStroke(kVK_DownArrow)
        case .left: return KeyStroke(kVK_LeftArrow)
        case .right: return KeyStroke(kVK_RightArrow)
        default: return nil
        }
    }

    static func accepts(role: String, subrole: String?, enabled: Bool, writable: Bool,
        terminal: Bool, secure: Bool, editable: Bool? = nil) -> Bool {
        guard !secure, enabled, subrole != "AXSecureTextField" else { return false }
        guard terminal || writable || editable != false else { return false }
        switch role {
        case kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole: return true
        case kAXGroupRole, "AXScrollArea": return writable || editable == true || terminal
        default: return writable || editable == true
        }
    }

    static func focused() -> VoiceDestination? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
            let app = NSWorkspace.shared.frontmostApplication, app.isActive,
            app.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { return nil }
        let pid = app.processIdentifier
        let terminal = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
            "org.alacritty", "net.kovidgoyal.kitty", "com.github.wez.wezterm"].contains(app.bundleIdentifier)
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.12)
        guard let window = AXRead.element(root, kAXFocusedWindowAttribute),
            let field = AXRead.element(root, kAXFocusedUIElementAttribute)
        else { return nil }
        var settable = DarwinBoolean(false)
        let direct = !terminal
            && AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &settable) == .success
            && settable.boolValue
        func current() -> Bool {
            guard AXIsProcessTrusted(), app.isActive, !app.isTerminated,
                NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                AXRead.element(root, kAXFocusedWindowAttribute) == window,
                AXRead.element(root, kAXFocusedUIElementAttribute) == field,
                let role = AXRead.read(field, kAXRoleAttribute) as? String else { return false }
            return accepts(role: role, subrole: AXRead.read(field, kAXSubroleAttribute) as? String,
                enabled: AXRead.read(field, kAXEnabledAttribute) as? Bool != false,
                writable: direct, terminal: terminal, secure: IsSecureEventInputEnabled(),
                editable: AXRead.read(field, "AXEditable") as? Bool)
        }
        return VoiceDestination(isCurrent: current, insert: { text in
            guard !text.isEmpty, current() else { return false }
            if direct {
                // Replace only the selection. An ambiguous timeout must never
                // trigger a second insertion into an already modified field.
                let result = AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString)
                if result == .success { return true }
                guard result == .attributeUnsupported || result == .notImplemented else { return false }
            }
            guard let chunks = chunks(text) else { return false }
            for chunk in chunks {
                guard current(), let pair = events(chunk) else { return false }
                for event in pair { event.postToPid(pid) }
            }
            return true
        }, key: { action in
            guard let key = stroke(action), current() else { return false }
            return key.post(to: pid)
        })
    }

    // Keep extended grapheme clusters intact across bounded Quartz events.
    static func chunks(_ text: String) -> [[UInt16]]? {
        var result = [[UInt16]]()
        var buffer = [UInt16]()
        for character in text {
            let units = String(character).utf16
            guard units.count <= 20 else { return nil }
            if buffer.count + units.count > 20 {
                result.append(buffer)
                buffer.removeAll(keepingCapacity: true)
            }
            buffer.append(contentsOf: units)
        }
        if !buffer.isEmpty { result.append(buffer) }
        return result
    }

    static func events(_ utf16: [UInt16]) -> [CGEvent]? {
        guard !utf16.isEmpty, utf16.count <= 20,
            let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
            let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else { return nil }
        for event in [down, up] {
            event.flags = []
            event.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
        }
        return [down, up]
    }
}
