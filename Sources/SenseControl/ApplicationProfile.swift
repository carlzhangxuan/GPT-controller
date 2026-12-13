import ControllerCore
import Foundation

enum ApplicationProfile: String, Codable, CaseIterable, Identifiable {
    case chatGPT, googleMeet

    var id: String { rawValue }
    var name: String {
        switch self {
        case .chatGPT: return "ChatGPT"
        case .googleMeet: return "Google Meet"
        }
    }
    var fileName: String { name.replacingOccurrences(of: " ", with: "") + ".json" }
    var actions: [PadAction] { PadAction.allCases.filter(accepts) }
    func accepts(_ action: PadAction) -> Bool {
        switch self {
        case .chatGPT: return !action.isMeet
        case .googleMeet: return action == .none || action.isMeet
        }
    }

    func bundledData() -> Data? {
        var resource = Bundle.main.url(forResource: fileName, withExtension: nil)
        #if SWIFT_PACKAGE
            if resource == nil { resource = Bundle.module.url(forResource: fileName, withExtension: nil) }
        #else
            if resource == nil {
                resource = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                    .appendingPathComponent(fileName)
            }
        #endif
        return resource.flatMap { try? Data(contentsOf: $0) }
    }
}

// A Meet profile can reassign preview actions. It never supplies a browser,
// a URL, a shortcut, a selector, or permission to automate an active meeting.
struct MeetMapping: Codable, Equatable {
    let schema: Int
    let application: ApplicationProfile
    var name: String
    var buttons: [String: PadAction]

    static let builtIn: MeetMapping = {
        guard let data = ApplicationProfile.googleMeet.bundledData(), let mapping = try? decode(data)
        else { fatalError("Missing or invalid Google Meet mapping.") }
        return mapping
    }()

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 262144 else { throw MappingProfile.Invalid(reason: "Mapping exceeds 256 KB.") }
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.schema == 1, value.application == .googleMeet,
            !value.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            value.name.count <= 64, Set(value.buttons.keys) == Set(PadKey.allCases.map(\.rawValue)),
            value.buttons.values.allSatisfy(ApplicationProfile.googleMeet.accepts)
        else {
            throw MappingProfile.Invalid(reason: "Use a Google Meet profile with all 17 controller buttons.")
        }
        return value
    }
}

extension Preferences {
    var meetProfile: MeetMapping { importedMeet ?? .builtIn }
    var mappingName: String { application == .chatGPT ? profile.name : meetProfile.name }
    var hasImportedMapping: Bool { application == .chatGPT ? importedProfile != nil : importedMeet != nil }
    var launchName: String { application == .chatGPT ? appName(openApp) : application.name }
    var activityName: String { application == .chatGPT ? "ChatGPT dictation" : "Meet preview" }

    mutating func importActiveProfile(_ data: Data) throws {
        switch application {
        case .chatGPT: applyProfile(try MappingProfile.decode(data))
        case .googleMeet: importedMeet = try MeetMapping.decode(data)
        }
    }

    mutating func useActiveBuiltIn() {
        switch application {
        case .chatGPT: applyProfile(nil)
        case .googleMeet: importedMeet = nil
        }
    }

    func exportActiveProfile() throws -> Data {
        switch application {
        case .chatGPT: return try exportProfile().encoded()
        case .googleMeet:
            var result = meetProfile
            for key in PadKey.allCases { result.buttons[key.rawValue] = self[key] }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(result)
            _ = try MeetMapping.decode(data)
            return data
        }
    }
}
