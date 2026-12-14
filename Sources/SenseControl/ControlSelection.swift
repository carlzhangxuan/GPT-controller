// Off pauses the last profile without creating an extra mapping or changing
// the saved application identifiers in existing installations.
enum ControlSelection: String, CaseIterable, Identifiable {
    case off, chatGPT, googleMeet, voiceInput, appleMusic

    var id: String { rawValue }
    var application: ApplicationProfile? { ApplicationProfile(rawValue: rawValue) }
    var name: String { application?.name ?? "Off" }

    init(_ application: ApplicationProfile) {
        switch application {
        case .chatGPT: self = .chatGPT
        case .googleMeet: self = .googleMeet
        case .voiceInput: self = .voiceInput
        case .appleMusic: self = .appleMusic
        }
    }
}

extension Preferences {
    // Write both fields through one value mutation so Service never activates
    // the previous profile momentarily when switching out of Off.
    var controlSelection: ControlSelection {
        get { enabled ? ControlSelection(application) : .off }
        set {
            if let profile = newValue.application {
                if application != profile { application = profile }
                enabled = true
            } else {
                enabled = false
            }
        }
    }
}
