import Carbon.HIToolbox
import SwiftUI

enum GeneralHotkey {
    static let defaultFlags: CGEventFlags = [.maskControl, .maskAlternate]
    // Keep plain typing and Shift-only shortcuts available to the frontmost app.
    private static let chords: [CGEventFlags] = [
        .maskControl, .maskAlternate, .maskCommand,
        defaultFlags, [.maskControl, .maskShift], [.maskControl, .maskCommand],
        [.maskAlternate, .maskShift], [.maskAlternate, .maskCommand], [.maskShift, .maskCommand],
        [.maskControl, .maskAlternate, .maskShift], [.maskControl, .maskAlternate, .maskCommand],
        [.maskControl, .maskShift, .maskCommand], [.maskAlternate, .maskShift, .maskCommand],
        [.maskControl, .maskAlternate, .maskShift, .maskCommand],
    ]

    private static let parts: [(flag: CGEventFlags, carbon: Int, symbol: String, name: String)] = [
        (.maskControl, controlKey, "⌃", "Control"), (.maskAlternate, optionKey, "⌥", "Option"),
        (.maskShift, shiftKey, "⇧", "Shift"), (.maskCommand, cmdKey, "⌘", "Command"),
    ]

    static func choices(for code: UInt16) -> [CGEventFlags] {
        guard let name = Shortcut.generalNames[code] else { return [] }
        if name.first == "F", let number = Int(name.dropFirst()), (1...20).contains(number) {
            return [[], .maskShift] + chords
        }
        return chords
    }

    static func carbon(_ flags: CGEventFlags, for code: UInt16) -> UInt32? {
        guard choices(for: code).contains(flags) else { return nil }
        return parts.filter { flags.contains($0.flag) }.reduce(0) { $0 | UInt32($1.carbon) }
    }

    static func title(_ flags: CGEventFlags, symbols: Bool = true) -> String {
        if flags.isEmpty { return "Key only" }
        return parts.filter { flags.contains($0.flag) }.map { symbols ? $0.symbol : $0.name }
            .joined(separator: symbols ? "" : " + ")
    }
}

extension Preferences {
    func generalModifiers(_ code: UInt16) -> CGEventFlags {
        guard application == .voiceInput, Shortcut.generalNames[code] != nil,
            let raw = generalHotkeys?[DesktopTrigger.key(code).id],
            GeneralHotkey.choices(for: code).contains(CGEventFlags(rawValue: raw))
        else { return GeneralHotkey.defaultFlags }
        return CGEventFlags(rawValue: raw)
    }

    mutating func setGeneralModifiers(_ flags: CGEventFlags, for code: UInt16) {
        guard application == .voiceInput, Shortcut.generalNames[code] != nil, GeneralHotkey.choices(for: code).contains(flags)
        else { return }
        var overrides = generalHotkeys ?? [:]
        overrides[DesktopTrigger.key(code).id] = flags == GeneralHotkey.defaultFlags ? nil : flags.rawValue
        generalHotkeys = overrides.isEmpty ? nil : overrides
    }

    func generalInputName(_ source: ChatInput) -> String {
        guard application == .voiceInput, case .desktop(.key(let code)) = source, let name = Shortcut.generalNames[code]
        else { return source.name }
        let flags = generalModifiers(code)
        return flags.isEmpty ? name : GeneralHotkey.title(flags) + name
    }
}

struct GeneralModifierPicker: View {
    @ObservedObject var service: Service
    let code: UInt16

    var body: some View {
        let current = service.prefs.generalModifiers(code)
        let key = Shortcut.generalNames[code] ?? ""
        Menu {
            ForEach(GeneralHotkey.choices(for: code), id: \.rawValue) { flags in
                Button {
                    service.prefs.setGeneralModifiers(flags, for: code)
                } label: {
                    let name = flags.isEmpty ? "Key only"
                        : GeneralHotkey.title(flags) + "   " + GeneralHotkey.title(flags, symbols: false)
                    if flags == current { Label(name, systemImage: "checkmark") }
                    else { Text(name) }
                }
            }
        } label: {
            Text(GeneralHotkey.title(current)).lineLimit(1)
        }
        .controlSize(.small).frame(width: 72)
        .accessibilityLabel("Trigger modifiers for " + key)
        .accessibilityValue(GeneralHotkey.title(current, symbols: false))
        .help(current.isEmpty ? "Press " + key + " alone to trigger this mapping in General Input."
            : "Hold these modifiers with " + key + " to trigger this mapping in General Input.")
    }
}
