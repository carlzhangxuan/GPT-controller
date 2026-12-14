import ControllerCore
import Foundation

enum ApplicationProfile: String, Codable, CaseIterable, Identifiable {
    case chatGPT, googleMeet, voiceInput, appleMusic

    var id: String { rawValue }
    var name: String {
        switch self {
        case .chatGPT: return "ChatGPT"
        case .googleMeet: return "Google Meet"
        case .voiceInput: return "General Input"
        case .appleMusic: return "Apple Music"
        }
    }
    var fileName: String { name.replacingOccurrences(of: " ", with: "") + ".json" }
    var actions: [PadAction] { PadAction.allCases.filter(accepts) }
    func accepts(_ action: PadAction) -> Bool {
        switch self {
        case .chatGPT: return action != .generalAction && !action.isMeet && !action.isMusic
        case .googleMeet: return action == .none || action.isMeet
        case .voiceInput: return action == .none || action == .talk || action == .send || action.isArrow
        case .appleMusic: return action == .none || action.isMusic
        }
    }

    func bundledData() -> Data? {
        // The built-in resource and serialized profile ID predate the display name.
        let resourceName = self == .voiceInput ? "VoiceInput.json" : fileName
        var resource = Bundle.main.url(forResource: resourceName, withExtension: nil)
        #if SWIFT_PACKAGE
            if resource == nil { resource = Bundle.module.url(forResource: resourceName, withExtension: nil) }
        #else
            if resource == nil {
                resource = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                    .appendingPathComponent(resourceName)
            }
        #endif
        return resource.flatMap { try? Data(contentsOf: $0) }
    }
}

enum VoiceLanguage: String, Codable, CaseIterable, Identifiable {
    case chinese = "zh-CN"
    case english = "en-US"
    case japanese = "ja-JP"

    var id: String { rawValue }
    var locale: Locale { Locale(identifier: rawValue) }
    var name: String { self == .chinese ? "Chinese (Simplified)" : shortName }
    var shortName: String {
        switch self {
        case .chinese: return "Chinese"
        case .english: return "English"
        case .japanese: return "Japanese"
        }
    }
}

// Button-only profiles can remap a fixed set of actions. They can't supply
// custom keystrokes, commands, apps, URLs or accessibility selectors.
protocol ButtonMapping: Codable, Equatable {
    static var target: ApplicationProfile { get }
    var schema: Int { get }
    var application: ApplicationProfile { get }
    var name: String { get }
    var buttons: [String: PadAction] { get set }
}

struct MeetMapping: ButtonMapping {
    static let target = ApplicationProfile.googleMeet
    static let builtIn = loadBuiltIn()

    let schema: Int
    let application: ApplicationProfile
    var name: String
    var buttons: [String: PadAction]
}

struct VoiceInputMapping: ButtonMapping {
    static let target = ApplicationProfile.voiceInput
    static let builtIn = loadBuiltIn()

    let schema: Int
    let application: ApplicationProfile
    var name: String
    var buttons: [String: PadAction]
}

struct MusicMapping: ButtonMapping {
    static let target = ApplicationProfile.appleMusic
    static let builtIn = loadBuiltIn()

    let schema: Int
    let application: ApplicationProfile
    var name: String
    var buttons: [String: PadAction]
}

extension ButtonMapping {
    fileprivate static func loadBuiltIn() -> Self {
        guard let data = target.bundledData(), let mapping = try? decode(data)
        else { fatalError("Missing or invalid \(target.name) mapping.") }
        return mapping
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 262144 else { throw MappingProfile.Invalid(reason: "Mapping exceeds 256 KB.") }
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.schema == 1, value.application == target,
            !value.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            value.name.count <= 64, Set(value.buttons.keys) == Set(PadKey.allCases.map(\.rawValue)),
            value.buttons.values.allSatisfy(target.accepts)
        else {
            throw MappingProfile.Invalid(reason: "Use a \(target.name) profile with all 17 controller buttons.")
        }
        return value
    }

    fileprivate func encoded(using prefs: Preferences) throws -> Data {
        var result = self
        for key in PadKey.allCases {
            let action = prefs[key]
            result.buttons[key.rawValue] = action == .generalAction ? PadAction.none : action
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(result)
        _ = try Self.decode(data)
        return data
    }
}

extension Preferences {
    var meetProfile: MeetMapping { importedMeet ?? .builtIn }
    var musicProfile: MusicMapping { importedMusic ?? .builtIn }
    var voiceProfile: VoiceInputMapping {
        guard var mapping = importedVoice else { return .builtIn }
        if mapping.name == "Voice Input" { mapping.name = ApplicationProfile.voiceInput.name }
        return mapping
    }
    var mappingName: String {
        switch application {
        case .chatGPT: return profile.name
        case .googleMeet: return meetProfile.name
        case .voiceInput: return voiceProfile.name
        case .appleMusic: return musicProfile.name
        }
    }
    var hasImportedMapping: Bool {
        switch application {
        case .chatGPT: return importedProfile != nil
        case .googleMeet: return importedMeet != nil
        case .voiceInput: return importedVoice != nil
        case .appleMusic: return importedMusic != nil
        }
    }
    var launchName: String { application == .chatGPT ? appName(openApp) : application.name }
    var activityName: String { application == .chatGPT ? "ChatGPT dictation" : application.name }

    mutating func importActiveProfile(_ data: Data) throws {
        switch application {
        case .chatGPT: applyProfile(try MappingProfile.decode(data))
        case .googleMeet: importedMeet = try MeetMapping.decode(data)
        case .voiceInput: importedVoice = try VoiceInputMapping.decode(data)
        case .appleMusic: importedMusic = try MusicMapping.decode(data)
        }
    }

    mutating func useActiveBuiltIn() {
        switch application {
        case .chatGPT: applyProfile(nil)
        case .googleMeet: importedMeet = nil
        case .voiceInput: importedVoice = nil
        case .appleMusic: importedMusic = nil
        }
    }

    func exportActiveProfile() throws -> Data {
        switch application {
        case .chatGPT: return try exportProfile().encoded()
        case .googleMeet: return try meetProfile.encoded(using: self)
        case .voiceInput: return try voiceProfile.encoded(using: self)
        case .appleMusic: return try musicProfile.encoded(using: self)
        }
    }
}
