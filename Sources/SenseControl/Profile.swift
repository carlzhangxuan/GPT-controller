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
            labels.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count < 120 }),
            Set(labels.map { $0.lowercased() }).count == labels.count,
            steerLabels.allSatisfy({ name in
                !["send", "submit", "delete", "cancel", "retry", "dictate"].contains {
                    name.lowercased().contains($0)
                }
            })
        else { throw MappingProfile.Invalid(reason: "Check the Steer delay and queued message button names.") }
    }
}

struct ComposerFields: Codable, Equatable {
    var identifiers: [String]
    var labels: [String]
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
        var resource = Bundle.main.url(forResource: "ChatGPT", withExtension: "json")
        #if SWIFT_PACKAGE
            if resource == nil { resource = Bundle.module.url(forResource: "ChatGPT", withExtension: "json") }
        #else
            if resource == nil {
                resource = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(
                    "ChatGPT.json")
            }
        #endif
        guard let resource, let data = try? Data(contentsOf: resource), let profile = try? decode(data),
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
        let p = try JSONDecoder().decode(Self.self, from: data)
        try p.validate()
        return p
    }
    func validate() throws {
        guard schema == 1, !name.isEmpty, name.count <= 64, primaryBundle != classicBundle,
            [primaryBundle, classicBundle].allSatisfy({ $0.hasPrefix("com.openai.") && $0.count < 128 })
        else {
            throw Invalid(reason: "Check the schema, profile name and OpenAI app identifiers.")
        }
        guard Set(buttons.keys) == Set(PadKey.allCases.map(\.rawValue)) else {
            throw Invalid(reason: "The profile must include all 17 controller buttons.")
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
        switch self {
        case .open, .click, .pointer, .none, .steer: return false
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
        for key in PadKey.allCases { result.buttons[key.rawValue] = self[key] }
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
        open.message = "Choose a trusted profile. Local button and shortcut overrides stay in effect."
        guard open.runModal() == .OK, let url = open.url else { return }
        do {
            let next = try MappingProfile.decode(Data(contentsOf: url))
            prefs.applyProfile(next)
            rescan()
            status = "Loaded " + next.name + ". Local overrides kept."
        } catch { profileError(error) }
    }
    func exportMapping() {
        let save = NSSavePanel()
        save.allowedContentTypes = [.json]
        save.nameFieldStringValue = "ChatGPT.json"
        save.prompt = "Export"
        guard save.runModal() == .OK, let url = save.url else { return }
        do {
            try prefs.exportProfile().encoded().write(to: url, options: .atomic)
            status = "Exported controller and shortcut mappings."
        } catch { profileError(error) }
    }
    func useBuiltInMapping() {
        prefs.applyProfile(nil)
        rescan()
        status = "Using the built-in ChatGPT profile."
    }
    private func profileError(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.messageText = "Mapping was not changed"
        alert.runModal()
    }
}
