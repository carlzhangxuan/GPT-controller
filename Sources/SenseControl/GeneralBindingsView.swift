import ControllerCore
import SwiftUI

struct GeneralTestEvent: Identifiable {
    let id = UUID()
    let source: ChatInput
    let title: String
    let detail: String
    let steps: [GeneralStep]
}

extension Preferences {
    func generalLabel(for source: ChatInput) -> String {
        if case .pad(let key) = source, let reserved = globalShortcuts.title(for: key) { return reserved }
        if let custom = generalAction(for: source) { return custom.title }
        let item = action(for: source)
        return item == .none && source.padKey == nil ? "System default" : application.actionTitle(item)
    }

    func generalDetail(for source: ChatInput) -> String {
        if case .pad(let key) = source, globalShortcuts.reserves(key) { return "Global shortcut" }
        if let custom = generalAction(for: source) { return custom.detail }
        let item = action(for: source)
        return item == .talk ? "Apple Speech" : VoiceDestination.stroke(item).map { Shortcut($0).title } ?? "—"
    }

    var generalTestSources: [ChatInput] {
        let mouse = (DesktopTrigger.mouseButtons + DesktopTrigger.boltButtons).map(DesktopTrigger.mouse)
        let keys = DesktopTrigger.generalKeyCodes.map(DesktopTrigger.key)
        let mapped = (keys + mouse).filter { desktopAction($0) != .none }
        let functions = keys.filter { trigger in
            guard case .key(let code) = trigger else { return false }
            return GeneralHotkey.choices(for: code).contains([]) && desktopAction(trigger) == .none
        }
        return PadKey.allCases.map(ChatInput.pad) + (mapped + functions).map(ChatInput.desktop)
    }

    func testEvent(for source: ChatInput) -> GeneralTestEvent {
        let title = generalLabel(for: source)
        func display(_ text: String, _ steps: [GeneralStep] = []) -> GeneralTestEvent {
            GeneralTestEvent(source: source, title: title, detail: text, steps: steps)
        }
        if case .pad(let key) = source, globalShortcuts.reserves(key) {
            return display("Reserved in Global Settings → General")
        }
        if case .desktop(.key(let code)) = source, generalOutputs.contains(code), action(for: source) != .none {
            return display("Unavailable. This shortcut is also an output. Choose different trigger modifiers.")
        }
        if let custom = generalAction(for: source) {
            switch custom {
            case .script(let file): return display("Run script\n" + file.path)
            case .application(let path): return display("Open app\n" + path)
            default: return display(custom.detail, custom.steps)
            }
        }
        let item = action(for: source)
        if item == .talk { return display("Hold to dictate with Apple Speech. The microphone stays off in this test.") }
        if let key = VoiceDestination.stroke(item) { return display("", [.init(shortcut: Shortcut(key), delayMS: 0)]) }
        return display("No action assigned")
    }
}

extension Service {
    func previewGeneral(_ source: ChatInput) {
        guard testingGeneral, prefs.controlSelection == .voiceInput else { return }
        generalTest = prefs.testEvent(for: source)
    }
}

struct GeneralTestButton: View {
    @ObservedObject var service: Service
    var body: some View {
        Button("Test mappings", systemImage: "play.circle") { service.testingGeneral = true }
            .help("Try a mapping without running it")
    }
}

struct GeneralActionButton: View {
    @ObservedObject var service: Service
    let source: ChatInput
    var body: some View {
        let label = service.prefs.generalLabel(for: source)
        let detail = service.prefs.generalDetail(for: source)
        let trigger = service.prefs.generalInputName(source)
        Button {
            service.generalEditor = source
        } label: {
            HStack(spacing: 5) {
                Text(label).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel("Map " + trigger).accessibilityValue(label)
        .help(trigger + "  ·  " + label + "  " + detail + "\nChoose a preset, shortcut, sequence, app or script.")
    }
}

enum GeneralChoice: Equatable {
    case standard(PadAction)
    case custom(GeneralAction)
}

struct GeneralLibrary: View {
    @Binding var choice: GeneralChoice?
    let desktop: Bool
    @State private var category: GeneralCategory?
    @State private var search = ""
    private let symbols = ["Editing": "scissors", "Text Selection": "selection.pin.in.out",
        "Navigation": "arrow.left.arrow.right", "Windows & Tabs": "macwindow.on.rectangle",
        "System": "command", "Finder": "folder", "Browser": "globe", "Terminal": "terminal"]

    private var matchingPresets: [GeneralPreset] {
        GeneralPreset.allCases.filter { item in
            search.isEmpty ? (category == nil || item.category == category)
                : GeneralAction.preset(item).searchTerms.contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }
    private var basic: [PadAction] {
        ApplicationProfile.voiceInput.actions.filter {
            let key = VoiceDestination.stroke($0).map { Shortcut($0).title } ?? ""
            let title = ($0 == .talk ? "Apple Speech Voice Dictation " : "")
                + ($0 == .none ? "System default " : "") + ApplicationProfile.voiceInput.actionTitle($0)
            return search.isEmpty ? category == nil : (title + " " + key).localizedCaseInsensitiveContains(search)
        }
    }
    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 2) {
                group(nil, title: "All actions", icon: "square.grid.2x2")
                ForEach(GeneralCategory.allCases) { item in
                    group(item, title: item.rawValue, icon: symbols[item.rawValue] ?? "command")
                }
                Spacer(minLength: 0)
            }.frame(width: 158)
            Divider()
            VStack(spacing: 8) {
                TextField("Search actions and shortcuts", text: $search).textFieldStyle(.roundedBorder)
                let actions = basic
                let presets = matchingPresets
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(actions) { action in
                            row(.standard(action), title: action == .none && desktop ? "System default"
                                : ApplicationProfile.voiceInput.actionTitle(action),
                                key: VoiceDestination.stroke(action).map { Shortcut($0).title } ?? "")
                        }
                        ForEach(presets) { preset in
                            row(.custom(.preset(preset)), title: preset.title, key: preset.shortcut.title)
                        }
                        if actions.isEmpty && presets.isEmpty {
                            Text("No matching actions").foregroundStyle(.secondary).padding()
                        }
                    }
                }
                .id((category?.rawValue ?? "") + search)
            }
        }
    }
    private func group(_ item: GeneralCategory?, title: String, icon: String) -> some View {
        Button {
            category = item
            search = ""
        } label: {
            HStack(spacing: 7) {
                Image(systemName: icon).frame(width: 18).foregroundStyle(Color.accentColor)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
            }.padding(.horizontal, 7).frame(height: 30)
                .background(category == item && search.isEmpty ? Color.accentColor.opacity(0.15) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func row(_ value: GeneralChoice, title: String, key: String) -> some View {
        Button { choice = value } label: {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").foregroundStyle(Color.accentColor).opacity(choice == value ? 1 : 0)
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                Text(key).foregroundStyle(.secondary).lineLimit(1)
            }.padding(.horizontal, 8).frame(height: 29)
                .background(choice == value ? Color.accentColor.opacity(0.13) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(key)
    }
}

extension Preferences {
    mutating func applyGeneral(_ choice: GeneralChoice, to source: ChatInput) {
        guard controlSelection == .voiceInput else { return }
        if let key = source.padKey, globalShortcuts.reserves(key) { return }
        switch choice {
        case .custom(let action): assignGeneral(action, to: source)
        case .standard(let item):
            switch source {
            case .pad(let key): self[key] = item
            case .desktop(let trigger): assign(item, to: trigger)
            }
        }
    }
}
