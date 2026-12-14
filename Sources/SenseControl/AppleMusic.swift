import AppKit
import Carbon.HIToolbox

// Keep native Music shortcuts separate from ChatGPT's editable shortcut table.
// https://support.apple.com/guide/music/keyboard-shortcuts-mus1019/mac
extension PadAction {
    var musicShortcut: Shortcut? {
        let stroke: KeyStroke
        switch self {
        case .musicPlayPause: stroke = KeyStroke(kVK_Space)
        case .musicPrevious: stroke = KeyStroke(kVK_LeftArrow)
        case .musicNext: stroke = KeyStroke(kVK_RightArrow)
        case .musicVolumeUp: stroke = KeyStroke(kVK_UpArrow, .maskCommand)
        case .musicVolumeDown: stroke = KeyStroke(kVK_DownArrow, .maskCommand)
        case .musicSeekBack: stroke = KeyStroke(kVK_LeftArrow, [.maskAlternate, .maskCommand])
        case .musicSeekForward: stroke = KeyStroke(kVK_RightArrow, [.maskAlternate, .maskCommand])
        case .musicStop: stroke = KeyStroke(kVK_ANSI_Period, .maskCommand)
        case .musicQueue: stroke = KeyStroke(kVK_ANSI_U, [.maskAlternate, .maskCommand])
        case .musicNowPlaying: stroke = KeyStroke(kVK_ANSI_L, .maskCommand)
        case .musicMiniPlayer: stroke = KeyStroke(kVK_ANSI_M, [.maskShift, .maskCommand])
        case .musicVisualizer: stroke = KeyStroke(kVK_ANSI_T, .maskCommand)
        case .musicSearch: stroke = KeyStroke(kVK_ANSI_F, .maskCommand)
        default: return nil
        }
        return Shortcut(stroke)
    }
}

enum AppleMusic {
    static let bundle = "com.apple.Music"

    static var foreground: NSRunningApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.isActive,
            app.bundleIdentifier == bundle, !app.isTerminated else { return nil }
        return app
    }

    static func blocksControls(role: String?, subrole: String?, writable: Bool, editable: Bool) -> Bool {
        if writable || editable || subrole == "AXSearchField" || subrole == "AXSecureTextField" { return true }
        switch role {
        case kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, kAXSheetRole, kAXMenuRole: return true
        default: return false
        }
    }

    // Space and the arrow keys edit text in the search field and playlist editor.
    // Inspect roles and editability only. Never read the user's text or library.
    static func acceptsPlayback(in app: NSRunningApplication) -> Bool {
        guard app.bundleIdentifier == bundle, app.isActive, !app.isTerminated,
            !IsSecureEventInputEnabled(), AXIsProcessTrusted() else { return false }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.12)
        guard let window = AXRead.element(root, kAXFocusedWindowAttribute),
            AXRead.read(window, kAXRoleAttribute) as? String == kAXWindowRole,
            AXRead.read(window, kAXModalAttribute) as? Bool != true
        else { return false }
        let subrole = AXRead.read(window, kAXSubroleAttribute) as? String
        if subrole == kAXDialogSubrole || subrole == kAXSystemDialogSubrole { return false }
        var focus: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &focus)
        // A Music window can have no selected control. Never treat AX timeouts as a clear focus.
        if result == .noValue { return true }
        guard result == .success, let focus, CFGetTypeID(focus) == AXUIElementGetTypeID() else { return false }
        let field = focus as! AXUIElement
        guard let role = AXRead.read(field, kAXRoleAttribute) as? String else { return false }
        var settable = DarwinBoolean(false)
        AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &settable)
        return !blocksControls(role: role, subrole: AXRead.read(field, kAXSubroleAttribute) as? String,
            writable: settable.boolValue, editable: AXRead.read(field, "AXEditable") as? Bool == true)
    }

    /// The caller checks accessibility before inspecting focus. Check the same
    /// foreground process again at delivery, even for a desktop hotkey.
    static func send(_ action: PadAction, to pid: pid_t,
        current: () -> pid_t? = { foreground?.processIdentifier },
        post: (KeyStroke, pid_t) -> Bool = { $0.post(to: $1) }) -> Bool {
        guard pid > 0, let shortcut = action.musicShortcut, current() == pid else { return false }
        return post(shortcut.stroke, pid)
    }
}
