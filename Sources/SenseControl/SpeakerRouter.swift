import Combine
import CoreAudio
import CryptoKit
import Foundation

extension SoundDevice where Port == OutputPort {
    // A Core Audio UID can include a serial number. Save only a local matching
    // token. Names, order and numeric IDs are not stable across reconnects.
    var speakerID: String { Data(SHA256.hash(data: Data(uid.utf8))).base64EncodedString() }
    var speakerName: String { isController ? "DualSense · USB" : name }
}

enum SpeakerChoice: Hashable {
    case global, system, device(String)
}

/// A profile sets the Mac output at activation. A later choice in macOS wins
/// until another profile is activated or a speaker is explicitly selected.
final class SpeakerRouter: ObservableObject {
    @Published private(set) var devices: [OutputDevice] = []
    @Published private(set) var current: OutputDevice?
    @Published private var failedScope: String?
    var failed: Bool { failedScope != nil }
    func failed(for profile: ApplicationProfile?) -> Bool { failedScope == (profile?.rawValue ?? "global") }
    @Published private(set) var active: ApplicationProfile?
    @Published private var saved: [String: String]
    private let defaults: UserDefaults
    private static let key = "SenseControl.speakers.v1"
    private let inventory: () -> [OutputDevice]
    private let currentID: () -> AudioDeviceID?
    private let select: (OutputDevice) -> Bool
    private var owned: (before: String, selected: String)?
    private var listener: AudioObjectPropertyListenerBlock?
    private var outputAddress = AudioProperty(AudioObjectID(kAudioObjectSystemObject),
        kAudioHardwarePropertyDefaultOutputDevice).address

    init(defaults: UserDefaults = .standard,
         devices: @escaping () -> [OutputDevice] = OutputDevice.available,
         current: @escaping () -> AudioDeviceID? = { OutputDevice.defaultID },
         select: @escaping (OutputDevice) -> Bool = { $0.apply(.select, selected: $0) }) {
        self.defaults = defaults
        saved = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        inventory = devices
        currentID = current
        self.select = select
    }

    // Watch external switches even while the window is closed. Subscribing
    // to this property neither starts a stream nor requests recording access.
    func observe() {
        guard listener == nil else { return }
        let changed: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),
            &outputAddress, .main, changed) == noErr {
            listener = changed
        }
    }

    deinit {
        if let listener {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),
                &outputAddress, .main, listener)
        }
    }

    func choice(for profile: ApplicationProfile?) -> SpeakerChoice {
        guard let token = saved[profile?.rawValue ?? "global"] else {
            return profile == nil ? .system : .global
        }
        return token == "system" ? .system : .device(token)
    }

    func effectiveChoice(for profile: ApplicationProfile?) -> SpeakerChoice {
        let value = choice(for: profile)
        return value == .global ? choice(for: nil) : value
    }

    func device(_ token: String) -> OutputDevice? {
        devices.first { $0.speakerID == token }
    }

    // Refresh is read-only, including when the menu opens or a device disappears.
    func refresh() {
        let list = inventory()
        if devices != list { devices = list }
        readCurrent()
    }

    private func readCurrent() {
        let id = currentID()
        let value = devices.first { $0.id == id }
        guard current != value else { return }
        // A later manual change relinquishes ownership, even if the user
        // switches back to the same device before leaving the profile.
        if owned?.selected != value?.speakerID { owned = nil }
        current = value
    }

    func activate(_ selection: ControlSelection) {
        active = selection.application
        refresh()
        failedScope = nil
        if !apply() { failedScope = active?.rawValue ?? "global" }
    }

    func choose(_ choice: SpeakerChoice, for profile: ApplicationProfile?) {
        refresh()
        let key = profile?.rawValue ?? "global"
        let previous = saved[key]
        switch choice {
        case .global:
            guard profile != nil else { return }
            saved[key] = nil
        case .system:
            saved[key] = profile == nil ? nil : "system"
        case .device(let token):
            // Re-resolve after opening the menu. A device ID can be reused.
            guard device(token) != nil else { failedScope = key; return }
            saved[key] = token
        }
        failedScope = nil
        if let active, profile == active || (profile == nil && self.choice(for: active) == .global), !apply() {
            saved[key] = previous
            failedScope = key
            return
        }
        defaults.set(saved, forKey: Self.key)
    }

    private func apply() -> Bool {
        // Never undo a manual output switch, including Sound → Make default.
        if owned?.selected != current?.speakerID { owned = nil }
        if let active, case .device(let token) = effectiveChoice(for: active),
            let target = device(token) {
            guard current != target else { return true }
            let before = owned?.before ?? current?.speakerID
            guard select(target) else { return false }
            owned = before.map { ($0, token) }
        } else {
            // Mac Default, Off, quit, or an unavailable target. Restore only
            // our own change, and only if the original device is still here.
            guard let original = owned?.before else { return true }
            guard let target = device(original), target != current else { owned = nil; return true }
            guard select(target) else { return false }
            owned = nil
        }
        readCurrent()
        return true
    }
}

struct SpeakerOption {
    let choice: SpeakerChoice
    let label: String
    let profile: ApplicationProfile?
    let selected: Bool
    let available: Bool
    let startsDevices: Bool
}

extension SpeakerRouter {
    var outputName: String? {
        if let current { return title(for: current) }
        return devices.isEmpty ? nil : "Choose an output"
    }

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
