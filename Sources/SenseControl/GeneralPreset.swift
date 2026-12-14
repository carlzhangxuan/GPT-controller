import Carbon.HIToolbox
import CoreGraphics

enum GeneralCategory: String, CaseIterable, Identifiable {
    case editing = "Editing"
    case selection = "Text Selection"
    case navigation = "Navigation"
    case windows = "Windows & Tabs"
    case system = "System"
    case finder = "Finder"
    case browser = "Browser"
    case terminal = "Terminal"

    var id: String { rawValue }
}

// Persist stable names independently of the labels shown in the action picker.
// These are default shortcuts. The foreground app or macOS may remap them.
// https://support.apple.com/en-us/102650
// https://support.apple.com/guide/mac-help/mh35798/mac
// https://support.apple.com/guide/safari/cpsh003/mac
enum GeneralPreset: String, CaseIterable, Codable, Identifiable {
    case cut, copy, paste, pasteMatchingStyle, selectAll, undo, redo, find, findNext, findPrevious
    case bold, italic, underline, lookUp
    case selectLeft, selectRight, selectUp, selectDown, selectPreviousWord, selectNextWord
    case selectLineStart, selectLineEnd, selectParagraphStart, selectParagraphEnd, selectDocumentStart, selectDocumentEnd
    case escape, tab, backTab, pageUp, pageDown, previousWord, nextWord, lineStart, lineEnd, documentStart, documentEnd
    case newTab, previousTab, nextTab, switchWindow, minimize, fullScreen, hideApp, appSettings, save
    case newWindow, previousWindow, minimizeAll, hideOthers
    case spotlight, missionControl, appWindows, previousDesktop, nextDesktop, switchApp, emoji
    case screenshotScreen, screenshotArea, screenshotTools
    case copyScreen, copySelection, toggleDock, previousInput, finderSearch
    case quickLook, homeFolder, desktopFolder, downloadsFolder, documentsFolder, utilitiesFolder, recents, iCloudDrive
    case previewPane, pathBar, viewOptions, iconView, listView, columnView, galleryView
    case addressBar, reload, browserBack, browserForward, reopenTab, zoomIn, zoomOut, resetZoom, safariReader
    case interrupt, clearScreen, searchHistory, commandStart, commandEnd
    case previousCommand, nextCommand, backwardCharacter, forwardCharacter

    var id: String { rawValue }
    var category: GeneralCategory { definition.category }
    var title: String { definition.title }
    var shortcut: Shortcut {
        let item = definition
        return Shortcut(KeyStroke(item.key, item.flags))
    }

    private var definition: (category: GeneralCategory, title: String, key: Int, flags: CGEventFlags) {
        switch self {
        case .cut: return (.editing, "Cut", kVK_ANSI_X, .maskCommand)
        case .copy: return (.editing, "Copy", kVK_ANSI_C, .maskCommand)
        case .paste: return (.editing, "Paste", kVK_ANSI_V, .maskCommand)
        case .pasteMatchingStyle:
            return (.editing, "Paste and match style", kVK_ANSI_V, [.maskCommand, .maskAlternate, .maskShift])
        case .selectAll: return (.editing, "Select all", kVK_ANSI_A, .maskCommand)
        case .undo: return (.editing, "Undo", kVK_ANSI_Z, .maskCommand)
        case .redo: return (.editing, "Redo", kVK_ANSI_Z, [.maskCommand, .maskShift])
        case .find: return (.editing, "Find", kVK_ANSI_F, .maskCommand)
        case .findNext: return (.editing, "Find next", kVK_ANSI_G, .maskCommand)
        case .findPrevious: return (.editing, "Find previous", kVK_ANSI_G, [.maskCommand, .maskShift])
        case .bold: return (.editing, "Bold", kVK_ANSI_B, .maskCommand)
        case .italic: return (.editing, "Italic", kVK_ANSI_I, .maskCommand)
        case .underline: return (.editing, "Underline", kVK_ANSI_U, .maskCommand)
        case .lookUp: return (.editing, "Look up word", kVK_ANSI_D, [.maskCommand, .maskControl])

        case .selectLeft: return (.selection, "Select left", kVK_LeftArrow, .maskShift)
        case .selectRight: return (.selection, "Select right", kVK_RightArrow, .maskShift)
        case .selectUp: return (.selection, "Select up", kVK_UpArrow, .maskShift)
        case .selectDown: return (.selection, "Select down", kVK_DownArrow, .maskShift)
        case .selectPreviousWord: return (.selection, "Select word left", kVK_LeftArrow, [.maskAlternate, .maskShift])
        case .selectNextWord: return (.selection, "Select word right", kVK_RightArrow, [.maskAlternate, .maskShift])
        case .selectLineStart: return (.selection, "Select to line start", kVK_LeftArrow, [.maskCommand, .maskShift])
        case .selectLineEnd: return (.selection, "Select to line end", kVK_RightArrow, [.maskCommand, .maskShift])
        case .selectParagraphStart:
            return (.selection, "Select to paragraph start", kVK_UpArrow, [.maskAlternate, .maskShift])
        case .selectParagraphEnd:
            return (.selection, "Select to paragraph end", kVK_DownArrow, [.maskAlternate, .maskShift])
        case .selectDocumentStart:
            return (.selection, "Select to document start", kVK_UpArrow, [.maskCommand, .maskShift])
        case .selectDocumentEnd:
            return (.selection, "Select to document end", kVK_DownArrow, [.maskCommand, .maskShift])

        case .escape: return (.navigation, "Escape", kVK_Escape, [])
        case .tab: return (.navigation, "Tab", kVK_Tab, [])
        case .backTab: return (.navigation, "Back tab", kVK_Tab, .maskShift)
        case .pageUp: return (.navigation, "Page up", kVK_PageUp, [])
        case .pageDown: return (.navigation, "Page down", kVK_PageDown, [])
        case .previousWord: return (.navigation, "Previous word", kVK_LeftArrow, .maskAlternate)
        case .nextWord: return (.navigation, "Next word", kVK_RightArrow, .maskAlternate)
        case .lineStart: return (.navigation, "Start of line", kVK_LeftArrow, .maskCommand)
        case .lineEnd: return (.navigation, "End of line", kVK_RightArrow, .maskCommand)
        case .documentStart: return (.navigation, "Start of document", kVK_UpArrow, .maskCommand)
        case .documentEnd: return (.navigation, "End of document", kVK_DownArrow, .maskCommand)

        case .newWindow: return (.windows, "New window", kVK_ANSI_N, .maskCommand)
        case .newTab: return (.windows, "New tab", kVK_ANSI_T, .maskCommand)
        case .previousTab: return (.windows, "Previous tab", kVK_Tab, [.maskControl, .maskShift])
        case .nextTab: return (.windows, "Next tab", kVK_Tab, .maskControl)
        case .switchWindow: return (.windows, "Next app window", kVK_ANSI_Grave, .maskCommand)
        case .previousWindow: return (.windows, "Previous app window", kVK_ANSI_Grave, [.maskCommand, .maskShift])
        case .minimizeAll: return (.windows, "Minimize all app windows", kVK_ANSI_M, [.maskCommand, .maskAlternate])
        case .hideOthers: return (.windows, "Hide other apps", kVK_ANSI_H, [.maskCommand, .maskAlternate])
        case .minimize: return (.windows, "Minimize window", kVK_ANSI_M, .maskCommand)
        case .fullScreen: return (.windows, "Toggle full screen", kVK_ANSI_F, [.maskControl, .maskCommand])
        case .hideApp: return (.windows, "Hide app", kVK_ANSI_H, .maskCommand)
        case .appSettings: return (.windows, "App settings", kVK_ANSI_Comma, .maskCommand)
        case .save: return (.windows, "Save document", kVK_ANSI_S, .maskCommand)

        case .spotlight: return (.system, "Spotlight", kVK_Space, .maskCommand)
        case .missionControl: return (.system, "Mission Control", kVK_UpArrow, .maskControl)
        case .appWindows: return (.system, "Show app windows", kVK_DownArrow, .maskControl)
        case .previousDesktop: return (.system, "Previous desktop", kVK_LeftArrow, .maskControl)
        case .nextDesktop: return (.system, "Next desktop", kVK_RightArrow, .maskControl)
        case .switchApp: return (.system, "Switch apps", kVK_Tab, .maskCommand)
        case .emoji: return (.system, "Emoji & symbols", kVK_Space, [.maskCommand, .maskControl])
        case .screenshotScreen: return (.system, "Capture screen", kVK_ANSI_3, [.maskCommand, .maskShift])
        case .screenshotArea: return (.system, "Capture selection", kVK_ANSI_4, [.maskCommand, .maskShift])
        case .screenshotTools: return (.system, "Screenshot toolbar", kVK_ANSI_5, [.maskCommand, .maskShift])
        case .copyScreen:
            return (.system, "Copy screen to clipboard", kVK_ANSI_3, [.maskCommand, .maskControl, .maskShift])
        case .copySelection:
            return (.system, "Copy area to clipboard", kVK_ANSI_4, [.maskCommand, .maskControl, .maskShift])
        case .toggleDock: return (.system, "Toggle Dock", kVK_ANSI_D, [.maskCommand, .maskAlternate])
        case .previousInput: return (.system, "Previous input source", kVK_Space, .maskControl)
        case .finderSearch: return (.system, "Search in Finder", kVK_Space, [.maskCommand, .maskAlternate])

        case .quickLook: return (.finder, "Quick Look", kVK_Space, [])
        case .homeFolder: return (.finder, "Home folder", kVK_ANSI_H, [.maskShift, .maskCommand])
        case .desktopFolder: return (.finder, "Desktop folder", kVK_ANSI_D, [.maskShift, .maskCommand])
        case .downloadsFolder: return (.finder, "Downloads folder", kVK_ANSI_L, [.maskAlternate, .maskCommand])
        case .documentsFolder: return (.finder, "Documents folder", kVK_ANSI_O, [.maskShift, .maskCommand])
        case .utilitiesFolder: return (.finder, "Utilities folder", kVK_ANSI_U, [.maskShift, .maskCommand])
        case .recents: return (.finder, "Recents", kVK_ANSI_F, [.maskShift, .maskCommand])
        case .iCloudDrive: return (.finder, "iCloud Drive", kVK_ANSI_I, [.maskShift, .maskCommand])
        case .previewPane: return (.finder, "Toggle preview pane", kVK_ANSI_P, [.maskShift, .maskCommand])
        case .pathBar: return (.finder, "Toggle path bar", kVK_ANSI_P, [.maskAlternate, .maskCommand])
        case .viewOptions: return (.finder, "View options", kVK_ANSI_J, .maskCommand)
        case .iconView: return (.finder, "Icon view", kVK_ANSI_1, .maskCommand)
        case .listView: return (.finder, "List view", kVK_ANSI_2, .maskCommand)
        case .columnView: return (.finder, "Column view", kVK_ANSI_3, .maskCommand)
        case .galleryView: return (.finder, "Gallery view", kVK_ANSI_4, .maskCommand)

        case .addressBar: return (.browser, "Focus address bar", kVK_ANSI_L, .maskCommand)
        case .reload: return (.browser, "Reload page", kVK_ANSI_R, .maskCommand)
        case .browserBack: return (.browser, "Go back", kVK_ANSI_LeftBracket, .maskCommand)
        case .browserForward: return (.browser, "Go forward", kVK_ANSI_RightBracket, .maskCommand)
        case .reopenTab: return (.browser, "Reopen closed tab", kVK_ANSI_T, [.maskCommand, .maskShift])
        case .zoomIn: return (.browser, "Zoom in", kVK_ANSI_Equal, [.maskCommand, .maskShift])
        case .zoomOut: return (.browser, "Zoom out", kVK_ANSI_Minus, .maskCommand)
        case .resetZoom: return (.browser, "Reset zoom", kVK_ANSI_0, .maskCommand)
        case .safariReader: return (.browser, "Safari Reader", kVK_ANSI_R, [.maskCommand, .maskShift])

        // Send only a control chord. Its meaning depends on the shell's key bindings.
        case .interrupt: return (.terminal, "Interrupt", kVK_ANSI_C, .maskControl)
        case .clearScreen: return (.terminal, "Clear screen", kVK_ANSI_L, .maskControl)
        case .searchHistory: return (.terminal, "Search command history", kVK_ANSI_R, .maskControl)
        case .commandStart: return (.terminal, "Start of command", kVK_ANSI_A, .maskControl)
        case .previousCommand: return (.terminal, "Previous command", kVK_ANSI_P, .maskControl)
        case .nextCommand: return (.terminal, "Next command", kVK_ANSI_N, .maskControl)
        case .backwardCharacter: return (.terminal, "Backward one character", kVK_ANSI_B, .maskControl)
        case .forwardCharacter: return (.terminal, "Forward one character", kVK_ANSI_F, .maskControl)
        case .commandEnd: return (.terminal, "End of command", kVK_ANSI_E, .maskControl)
        }
    }
}
