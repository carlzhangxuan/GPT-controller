import SwiftUI

private struct DeviceSearch: View {
    @Binding var query: String
    let placeholder: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(placeholder, text: $query).textFieldStyle(.plain)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }.padding(.horizontal, 10).frame(height: 30)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct KeyboardSummary: View {
    let keyboards: [DesktopHID]

    var body: some View {
        HStack {
            Text(keyboards.map { $0.name + " · " + $0.transport }.joined(separator: "   /   "))
                .foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            if keyboards.contains(where: { $0.id.contains(":0b05:") && PeripheralModel.match($0, kind: .keyboard) == nil }),
                let gear = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.asus.acgearmac") {
                Button("Armoury Crate Gear") { NSWorkspace.shared.open(gear) }.buttonStyle(.link)
            }
        }
    }
}

struct KeyboardOverview: View {
    @ObservedObject var service: Service
    let keyboards: [DesktopHID]
    var back: (() -> Void)? = nil
    @State private var query = ""

    private var profile: ApplicationProfile { service.prefs.application }

    private func output(_ action: PadAction) -> (source: String, title: String, search: String) {
        switch profile {
        case .chatGPT:
            let key = service.keymap.shortcut(action, service.prefs)
            return (service.keymap.source(action, service.prefs), key?.title ?? "Set shortcut", key?.text ?? "")
        case .googleMeet:
            if let device = action.meetDevice {
                return (action.temporary ? "Hold and release" : "Toggle", device.shortcut.title, device.shortcut.text)
            }
            return action == .meetJoin ? ("Hold 1 s", "Join button", "preview") : ("Meet audio", "Check mic", "test")
        case .voiceInput:
            guard let stroke = VoiceDestination.stroke(action) else {
                return ("On this Mac", "Apple Speech", "voice")
            }
            let key = Shortcut(stroke)
            return ("Focused field", key.title, key.text)
        case .appleMusic:
            let key = action.musicShortcut
            let triggers = DesktopTrigger.keyCodes.map(DesktopTrigger.key)
                .filter { service.prefs.desktopAction($0) == action }.map(\.title)
            let assigned = triggers.isEmpty ? "—" : triggers.joined(separator: " · ")
            return (assigned, key?.title ?? "—", key?.text ?? "")
        }
    }

    private var matches: [PadAction] {
        let actions = profile == .chatGPT ? PadAction.allCases.filter(\.usesShortcut) :
            profile.desktopActions.filter { $0 != .none }
        guard !query.isEmpty else { return actions }
        return actions.filter { action in
            let result = output(action)
            return [profile.actionTitle(action), result.source, result.search, result.title,
                action == .talk ? "voice" : ""].contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    private var presets: [GeneralPreset] {
        guard profile == .voiceInput else { return [] }
        return GeneralPreset.allCases.filter { preset in
            query.isEmpty || GeneralAction.preset(preset).searchTerms.contains {
                $0.localizedCaseInsensitiveContains(query)
            }
        }
    }

    private var hint: String {
        switch profile {
        case .chatGPT: return "These shortcuts are sent to ChatGPT. Use Map keys to add your own keyboard controls."
        case .googleMeet: return "Meet uses these controls in Chrome. Use Map keys to add shortcuts for the linked tab."
        case .voiceInput: return "Use Map keys for system actions, custom shortcuts, sequences, apps and scripts."
        case .appleMusic: return "Use your mapped keys or the native shortcuts on the right while Music is in front."
        }
    }

    var body: some View {
        Card {
            HStack {
                if let back {
                    Button(action: back) { Image(systemName: "chevron.left") }.accessibilityLabel("Keyboard overview")
                }
                Text(profile.name + " shortcuts").font(.title2.weight(.semibold))
                Spacer()
                if profile == .chatGPT { Button("Rescan ChatGPT") { service.rescan() } }
                Button("Map keys") { service.tab = 1 }.buttonStyle(.borderedProminent)
            }
            KeyboardSummary(keyboards: keyboards)
            Text(hint)
                .font(.callout).foregroundStyle(.secondary)
            DeviceSearch(query: $query, placeholder: "Search actions or shortcuts")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(matches) { action in
                        let result = output(action)
                        HStack {
                            Text(action == .talk ? "Dictation" : profile.actionTitle(action))
                            Spacer()
                            Text(result.source).font(.callout).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.tail).help(result.source)
                            if profile == .chatGPT {
                                Button(result.title) { service.editing = action }
                                    .frame(width: 126, alignment: .trailing)
                                    .accessibilityLabel("Edit " + action.name + " shortcut")
                            } else {
                                Text(result.title).font(.body.weight(.medium)).frame(width: 126, alignment: .trailing)
                            }
                        }.padding(.horizontal, 6).frame(height: 37)
                        Divider()
                    }
                    ForEach(presets) { preset in
                        HStack {
                            Text(preset.title)
                            Spacer()
                            Text(preset.category.rawValue).font(.callout).foregroundStyle(.secondary)
                            Text(preset.shortcut.title).font(.body.weight(.medium))
                                .frame(width: 126, alignment: .trailing)
                        }.padding(.horizontal, 6).frame(height: 37)
                        Divider()
                    }
                    if matches.isEmpty && presets.isEmpty {
                        Text("No matching shortcuts").foregroundStyle(.secondary).padding()
                    }
                }
            }
        }
    }
}

extension ApplicationProfile {
    func actionTitle(_ action: PadAction) -> String {
        self == .voiceInput && action == .send ? "Return" : action.name
    }
}

struct DesktopBindingsView: View {
    @ObservedObject var service: Service
    let mouse: Bool
    var mice: [DesktopHID] = []
    var keyboards: [DesktopHID] = []
    @State private var query = ""
    @State private var assignedOnly = false
    @State private var functionKeysOnly = false
    private var profile: ApplicationProfile { service.prefs.application }
    private var scopeHint: String {
        let devices = mouse ? "mice" : "keyboards"
        switch profile {
        case .chatGPT:
            return "Mappings apply to all \(devices) while ChatGPT is in front. Other apps keep their usual controls."
        case .googleMeet:
            return "All \(devices) use these mappings only when Chrome is active and the linked Meet tab is selected."
        case .voiceInput:
            return "Shortcuts, apps and scripts work across apps. Dictation, Return and arrows need a text field or terminal."
        case .appleMusic:
            return "These mappings apply to all \(devices) while Music is in front. Text fields keep their usual controls."
        }
    }
    private var logiOptions: URL? {
        guard mice.contains(where: { $0.id.contains(":046d:") }) else { return nil }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.logi.optionsplus")
    }
    private var items: [DesktopTrigger] {
        if mouse {
            let direct = mice.filter { MasterSlot($0) != nil }.count == 1
            return (DesktopTrigger.mouseButtons + (direct ? DesktopTrigger.boltButtons : [])).map(DesktopTrigger.mouse)
        }
        let codes = profile == .voiceInput ? DesktopTrigger.generalKeyCodes : DesktopTrigger.keyCodes
        let keys = codes.map(DesktopTrigger.key).filter { trigger in
            let action = service.prefs.desktopAction(trigger)
            if assignedOnly && action == .none { return false }
            if profile == .voiceInput && functionKeysOnly, case .key(let code) = trigger,
                !GeneralHotkey.choices(for: code).contains([]) { return false }
            if !query.isEmpty, profile == .voiceInput {
                let terms = [service.prefs.generalInputName(.desktop(trigger))]
                    + (service.prefs.generalAction(for: .desktop(trigger))?.searchTerms ?? [])
                if terms.contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return true }
            }
            return query.isEmpty || [service.prefs.generalInputName(.desktop(trigger)), profile.actionTitle(action), action.name,
                action == .talk ? "voice" : "", action == .none ? "system default" : "",
                action.musicShortcut?.title ?? "", action.musicShortcut?.text ?? ""]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
        guard profile == .appleMusic, !assignedOnly else { return keys }
        // Bring Music's preset shortcuts into view without hiding unassigned keys.
        return keys.filter { service.prefs.desktopAction($0) != .none }
            + keys.filter { service.prefs.desktopAction($0) == .none }
    }

    var body: some View {
        Card {
            HStack {
                Text(mouse ? "Mouse buttons" : "Keyboard mapping").font(.title2.weight(.semibold))
                Spacer()
                if !mouse {
                    let hasPreview = keyboards.contains { PeripheralModel.match($0, kind: .keyboard) == .azothExtreme }
                    Button(hasPreview ? "Keyboard overview" : profile.name + " shortcuts") { service.tab = 0 }
                } else if mouse, let options = logiOptions, !mice.contains(where: { PeripheralModel.match($0, kind: .mouse) == .mxMaster4 }) {
                    Button("Open Logi Options+") { NSWorkspace.shared.open(options) }
                }
                if profile == .voiceInput { GeneralTestButton(service: service) }
                Button("Restore defaults") { service.prefs.restoreDesktop(mouse: mouse) }
            }
            if mouse {
                ForEach(mice) { item in
                    HStack {
                        Label(item.name, systemImage: "computermouse")
                        Spacer()
                        Text(item.transport).foregroundStyle(.secondary)
                    }
                }
            } else if profile != .chatGPT {
                KeyboardSummary(keyboards: keyboards)
            }
            Text(scopeHint).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !mouse {
                HStack(spacing: 18) {
                    DeviceSearch(query: $query, placeholder: "Search keys or actions")
                    if profile == .voiceInput { Toggle("Function keys", isOn: $functionKeysOnly).fixedSize() }
                    Toggle("Assigned only", isOn: $assignedOnly).fixedSize()
                }
            }
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items, id: \.self) { trigger in row(trigger) }
                    if mouse {
                        ForEach(["Left click", "Right click", "Scroll wheel"], id: \.self) { label in
                            HStack {
                                Text(label)
                                Spacer()
                                Text("System default").foregroundStyle(.secondary)
                                    .frame(width: 174, alignment: .leading)
                            }.frame(height: 38).padding(.horizontal, 6)
                            Divider()
                        }
                    } else if items.isEmpty {
                        Text("No matching keys").foregroundStyle(.secondary).padding()
                    }
                }
            }
            if mouse, logiOptions != nil {
                Text("Middle, Back and Forward use macOS events. Haptic Sense and Gesture require an available Logi Bolt connection.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if !mouse && profile == .voiceInput {
                Text("Choose modifiers on the left and an action on the right. F1–F20 also support Key only. Your Mac may require Fn.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(mouse ? "Side buttons must send standard Back and Forward clicks."
                    : "Hold Control and Option with a mapped key. Typing without those modifiers stays unchanged.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func gesture(_ action: PadAction) -> String {
        if let key = action.musicShortcut { return key.title }
        if action == .meetJoin { return "Hold 1 s" }
        if action == .talk || action.temporary { return "Hold & release" }
        return "Press"
    }

    private func row(_ trigger: DesktopTrigger) -> some View {
        let action = service.prefs.desktopAction(trigger)
        let conflict = service.unavailableTriggers.contains(trigger) || {
            if case .key(let code) = trigger { return service.prefs.generalOutputs.contains(code) }
            return false
        }()
        return VStack(spacing: 0) {
            HStack {
                if profile == .voiceInput, case .key(let code) = trigger {
                    GeneralModifierPicker(service: service, code: code)
                    Text(Shortcut.generalNames[code] ?? "").font(.system(size: 13, weight: .medium))
                } else {
                    Text(trigger.title).font(.system(size: 13, weight: .medium))
                }
                Spacer()
                if action != .none {
                    if conflict {
                        Label("Unavailable", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                    } else {
                        Text(profile == .voiceInput ? service.prefs.generalDetail(for: .desktop(trigger)) : gesture(action))
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    }
                }
                DesktopActionPicker(service: service, trigger: trigger)
            }.frame(height: 38).padding(.horizontal, 6)
            Divider()
        }
    }
}
