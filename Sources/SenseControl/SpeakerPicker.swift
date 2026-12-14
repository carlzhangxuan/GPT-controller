import SwiftUI

struct SpeakerOption {
    let choice: SpeakerChoice
    let label: String
    let profile: ApplicationProfile?
    let selected: Bool
    let available: Bool
    let startsDevices: Bool
}

extension SpeakerRouter {
    func title(for output: OutputDevice) -> String {
        // Distinguish identically named devices without exposing hardware UIDs.
        let matches = devices.filter { $0.speakerName == output.speakerName }.sorted { $0.id < $1.id }
        guard matches.count > 1, let index = matches.firstIndex(of: output) else { return output.speakerName }
        return "\(output.speakerName) (\(index + 1))"
    }

    func options(for profile: ApplicationProfile?) -> [SpeakerOption] {
        let preference = choice(for: profile)
        func row(_ value: SpeakerChoice, _ name: String, available: Bool = true, startsDevices: Bool = false) -> SpeakerOption {
            SpeakerOption(choice: value, label: name, profile: profile, selected: preference == value,
                available: available, startsDevices: startsDevices)
        }
        var items: [SpeakerOption] = []
        if profile != nil { items.append(row(.global, "Use Global Setting")) }
        items.append(row(.system, "Mac Default"))
        if case .device(let token) = preference, device(token) == nil {
            items.append(row(preference, "Saved output unavailable", available: false))
        }
        for (index, output) in devices.enumerated() {
            items.append(row(.device(output.speakerID), title(for: output), startsDevices: index == 0))
        }
        return items
    }
}

/// The same compact menu fits below the device list and in Global Settings.
struct SpeakerPicker: View {
    @ObservedObject var router: SpeakerRouter
    let profile: ApplicationProfile?

    private var applies: Bool {
        guard let active = router.active else { return false }
        return profile == active || (profile == nil && router.choice(for: active) == .global)
    }

    private var chosenDevice: OutputDevice? {
        guard case .device(let token) = router.effectiveChoice(for: profile) else { return nil }
        return router.device(token)
    }

    private var failed: Bool {
        router.failed(for: profile) || (applies && profile != nil && router.choice(for: profile) == .global
            && router.failed(for: nil))
    }

    private var subtitle: String {
        if failed { return "Switch failed" }
        if case .device = router.effectiveChoice(for: profile) {
            guard let chosenDevice else { return "Unavailable" }
            if applies && chosenDevice != router.current { return "Mac override" }
        }
        switch router.choice(for: profile) {
        case .global: return "Global"
        case .system: return "Mac Default"
        case .device: return profile == nil ? "Global" : "Profile"
        }
    }

    private var value: String {
        if !applies {
            if let chosenDevice { return router.title(for: chosenDevice) }
            return router.effectiveChoice(for: profile) == .system ? "Mac Default" : "Choose an output"
        }
        return router.current.map(router.title(for:)) ?? "No output available"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label("Speaker", systemImage: "speaker.wave.2.fill").font(.headline)
                Spacer(minLength: 2)
                Text(subtitle).font(.callout).lineLimit(1)
                    .foregroundStyle(failed ? Color.orange : .secondary)
            }
            Menu {
                ForEach(router.options(for: profile), id: \.choice) { item in
                    if item.startsDevices { Divider() }
                    Button {
                        guard profile == nil || router.active == profile else { return }
                        router.choose(item.choice, for: profile)
                    } label: {
                        if item.selected { Label(item.label, systemImage: "checkmark") }
                        else { Text(item.label) }
                    }.disabled(!item.available)
                }
            } label: {
                Text(value).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityLabel(profile.map { $0.name + " speaker" } ?? "Global speaker")
            .accessibilityValue(value + ", " + subtitle)
            .help("Switch the Mac output for apps using the system default. Profile choices override Global Settings.")
        }
        .onAppear { router.refresh() }
    }
}
