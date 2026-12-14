import AppKit
import ControllerCore
import UniformTypeIdentifiers

enum TriggerMode: String, Codable { case toggle, hold, buttons }

enum SteerActivation: String, Codable { case click, press }

struct QueueMapping: Codable, Equatable {
    var activation: SteerActivation?
    var holdSendMilliseconds: Int
    var steerLabels: [String]
    var rowLabels: [String]
    var steerHelp: [String]?

    func validate() throws {
        let labels = steerLabels + rowLabels + (steerHelp ?? [])
        guard holdSendMilliseconds == 0 || (250...2000).contains(holdSendMilliseconds),
            !steerLabels.isEmpty, !rowLabels.isEmpty, labels.count <= 64,
            labels.allSatisfy({
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count < 120
            }),
            Set(labels.map { $0.lowercased() }).count == labels.count,
            steerLabels.allSatisfy({ name in
                !["send", "submit", "delete", "cancel", "retry", "dictate"].contains {
                    name.lowercased().contains($0)
                }
            })
        else {
            throw MappingProfile.Invalid(reason: "Check the Steer delay and queued message button names.")
        }
    }
}

struct ComposerFields: Codable, Equatable {
    var identifiers: [String]
    var labels: [String]
    var sendLabels: [String]?
}

struct MappingProfile: Codable, Equatable {
    var schema: Int
    var name: String
    var primaryBundle: String
    var classicBundle: String
    var voiceMode: TriggerMode
    var classicVoiceMode: TriggerMode
    var buttons: [String: PadAction]
    var shortcuts: [String: String]
    var commands: [String: PadAction]
    var dictationLabels: [String: [String]]
    // Profiles exported before 1.3 inherit the bundled queue controls.
    var questionCard: QuestionMapping?
    var questions: QuestionMapping { questionCard ?? Self.builtIn.questionCard! }
    var composerFields: ComposerFields?
    var fields: ComposerFields { composerFields ?? Self.builtIn.composerFields! }
    var queuedMessage: QueueMapping?
    var steering: QueueMapping { queuedMessage ?? Self.builtIn.queuedMessage! }

    static let builtIn: MappingProfile = {
        guard let data = ApplicationProfile.chatGPT.bundledData(),
            let profile = try? JSONDecoder().decode(Self.self, from: data),
            (try? profile.validate()) != nil,
            profile.queuedMessage != nil, profile.composerFields != nil, profile.questionCard != nil
        else {
            fatalError("Missing or invalid bundled mapping profile.")
        }
        return profile
    }()

    struct Invalid: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }
    static func decode(_ data: Data) throws -> MappingProfile {
        guard data.count <= 262144 else { throw Invalid(reason: "Mapping exceeds 256 KB.") }
        let p = try JSONDecoder().decode(Self.self, from: data).withPickerDefaults()
        try p.validate()
        return p
    }
    // Accept pre-1.7 profiles as a pair. Keep intentional button assignments
    // (including pointer-only L2) and never silently repair a partial edit.
    func withPickerDefaults() -> Self {
        guard shortcuts["modelPicker"] == nil, shortcuts["effortPicker"] == nil else { return self }
        var copy = self
        let defaults = Self.builtIn
        for action in [PadAction.modelPicker, .effortPicker] {
            copy.shortcuts[action.rawValue] = defaults.shortcuts[action.rawValue]
        }
        for (command, action) in defaults.commands where action.isPicker && copy.commands[command] == nil {
            copy.commands[command] = action
        }
        return copy
    }
    func validate() throws {
        guard schema == 1, !name.isEmpty, name.count <= 64, primaryBundle != classicBundle,
            [primaryBundle, classicBundle].allSatisfy({ $0.hasPrefix("com.openai.") && $0.count < 128 })
        else {
            throw Invalid(reason: "Check the schema, profile name and OpenAI app identifiers.")
        }
        guard Set(buttons.keys) == Set(PadKey.allCases.map(\.rawValue)),
            buttons.values.allSatisfy(ApplicationProfile.chatGPT.accepts)
        else {
            throw Invalid(reason: "Use ChatGPT actions for all 17 buttons in a ChatGPT profile.")
        }
        let keyboardActions = Set(PadAction.allCases.filter(\.usesShortcut).map(\.rawValue))
        guard Set(shortcuts.keys) == keyboardActions, commands.values.allSatisfy(\.usesShortcut) else {
            throw Invalid(reason: "The profile must include every keyboard action.")
        }
        for (id, raw) in shortcuts {
            guard let action = PadAction(rawValue: id), let key = Shortcut(accelerator: raw),
                key.valid(for: action)
            else {
                throw Invalid(reason: "Invalid shortcut for " + id)
            }
        }
        guard shortcut(.talk) != shortcut(.send), shortcut(.cancel) != shortcut(.send) else {
            throw Invalid(reason: "Dictation and cancel cannot use the send shortcut.")
        }
        try queuedMessage?.validate()
        try questionCard?.validate()
        if let composerFields {
            let names = composerFields.identifiers + composerFields.labels
            guard !names.isEmpty, names.count <= 64, names.allSatisfy({ !$0.isEmpty && $0.count < 120 })
            else { throw Invalid(reason: "Check the message field names.") }
            if let labels = composerFields.sendLabels {
                guard labels.count <= 32, labels.allSatisfy({ name in
                    let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    return !normalized.isEmpty && normalized.count < 80
                        && !["steer", "delete", "approve", "allow", "cancel", "transcribe", "stop", "run"]
                            .contains(where: normalized.contains)
                }) else { throw Invalid(reason: "Check the draft Send button names.") }
            }
        }
        for (raw, labels) in dictationLabels {
            guard DictationButton(rawValue: raw) != nil,
                labels.allSatisfy({ label in
                    !label.isEmpty && label.count < 120
                        && !["send", "submit", "发送", "送信", "傳送"].contains { label.lowercased().contains($0) }
                })
            else { throw Invalid(reason: "Check the dictation button labels.") }
        }
    }
    func shortcut(_ action: PadAction) -> Shortcut? {
        shortcuts[action.rawValue].flatMap(Shortcut.init(accelerator:))
    }
    func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

extension PadAction {
    var usesShortcut: Bool {
        // Only ChatGPT actions belong to the configurable shortcut table.
        guard ApplicationProfile.chatGPT.accepts(self) else { return false }
        switch self {
        case .open, .click, .pointer, .none, .steer, .modelLayer:
            return false
        default: return true
        }
    }
}

extension Preferences {
    func dictationMode(for appID: String) -> TriggerMode {
        appID == profile.classicBundle ? profile.classicVoiceMode : profile.voiceMode
    }
    mutating func applyProfile(_ profile: MappingProfile?, keepOverrides: Bool = true) {
        let classic = openApp == self.profile.classicBundle
        importedProfile = profile
        openApp = classic ? self.profile.classicBundle : self.profile.primaryBundle
        if !keepOverrides { restoreDefaults() }
    }
    func exportProfile() -> MappingProfile {
        var result = profile
        result.questionCard = profile.questions
        result.composerFields = profile.fields
        result.queuedMessage = profile.steering
        result.queuedMessage?.holdSendMilliseconds = holdSendMilliseconds
        result.queuedMessage?.activation = steerActivation
        for key in PadKey.allCases {
            if let override = bindings[key.rawValue] { result.buttons[key.rawValue] = override }
        }
        for action in PadAction.allCases where action.usesShortcut {
            if let custom = shortcutOverrides?[action.rawValue] {
                result.shortcuts[action.rawValue] = custom.text
            }
        }
        if sendKey != .enter, let send = ChatKeymap().shortcut(.send, self) {
            result.shortcuts["send"] = send.text
        }
        return result
    }
}

extension Service {
    func importMapping() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.json]
        open.prompt = "Load mapping"
        open.message = "Choose a trusted \(prefs.application.name) profile. Local overrides stay in effect."
        guard open.runModal() == .OK, let url = open.url else { return }
        do {
            try prefs.importActiveProfile(Data(contentsOf: url))
            if prefs.application == .chatGPT { rescan() }
            status = "Loaded " + prefs.mappingName + ". Local overrides kept."
        } catch { profileError(error) }
    }
    func exportMapping() {
        let save = NSSavePanel()
        save.allowedContentTypes = [.json]
        save.nameFieldStringValue = prefs.application.fileName
        save.prompt = "Export"
        if prefs.application == .voiceInput {
            save.message = "Only standard controller actions are portable. Custom actions stay on this Mac and export as unassigned."
        }
        guard save.runModal() == .OK, let url = save.url else { return }
        do {
            try prefs.exportActiveProfile().write(to: url, options: .atomic)
            status = "Exported " + prefs.application.name + " mapping."
        } catch { profileError(error) }
    }
    func useBuiltInMapping() {
        prefs.useActiveBuiltIn()
        if prefs.application == .chatGPT { rescan() }
        status = "Using the built-in " + prefs.application.name + " profile."
    }
    private func profileError(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.messageText = "Mapping was not changed"
        alert.runModal()
    }
}
