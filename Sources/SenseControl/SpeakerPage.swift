import CoreAudio
import SwiftUI

private extension SoundDevice where Port == OutputPort {
    var connection: (icon: String, name: String) {
        if isController { return ("gamecontroller.fill", "USB") }
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return ("speaker.wave.2.fill", "Built-in")
        case kAudioDeviceTransportTypeUSB: return ("cable.connector", "USB")
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return ("wave.3.right", "Bluetooth")
        case kAudioDeviceTransportTypeHDMI: return ("display", "HDMI")
        case kAudioDeviceTransportTypeDisplayPort: return ("display", "DisplayPort")
        case kAudioDeviceTransportTypeAirPlay: return ("airplayaudio", "AirPlay")
        case kAudioDeviceTransportTypeVirtual: return ("waveform", "Virtual")
        case kAudioDeviceTransportTypeThunderbolt: return ("bolt.fill", "Thunderbolt")
        default: return ("speaker.wave.2", "")
        }
    }
}

/// The checked preference and the live macOS route can differ. Opening this
/// page only reads them. Only a user selection may change the output.
struct SpeakerPage: View {
    @ObservedObject var router: SpeakerRouter
    let profile: ApplicationProfile?

    private var preference: SpeakerChoice { router.choice(for: profile) }
    private var globalName: String {
        guard case .device(let token) = router.choice(for: nil) else { return "Mac Default" }
        return router.device(token).map(router.title(for:)) ?? "Saved output unavailable"
    }

    private var notice: (text: String, warning: Bool) {
        if router.failed(for: profile) || (preference == .global && router.failed(for: nil)) {
            return ("Couldn’t switch the output. Check the connection and try again.", true)
        }
        if case .device(let token) = router.effectiveChoice(for: profile), router.device(token) == nil {
            return ("Saved output unavailable. Reconnect it or choose another output.", true)
        }
        if profile == nil {
            guard let active = router.active else { return ("This setting takes effect when controls resume.", false) }
            if router.choice(for: active) != .global {
                return ("\(active.name) has its own setting. Changes here apply to profiles using the global setting.", false)
            }
        }
        return ("Choosing a device changes the Mac output for all apps that follow the system default.", false)
    }

    var body: some View {
        Card {
            HStack(spacing: 12) {
                Label("Speaker", systemImage: InputKind.speaker.symbol).font(.title2.weight(.semibold))
                Spacer()
                Text(profile?.name ?? "Global Settings").font(.callout.weight(.medium)).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                if profile != nil {
                    mode(.global, title: "Use Global Setting", detail: globalName, symbol: "gearshape")
                }
                mode(.system, title: "Mac Default", detail: "Follow the output selected in macOS.", symbol: "desktopcomputer")
            }
            Divider()
            HStack(spacing: 8) {
                Text("Output devices").font(.headline)
                Text("\(router.devices.count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                if router.current == nil {
                    Text("No active output").font(.callout).foregroundStyle(.secondary)
                }
            }
            GeometryReader { area in
                let height = min(54, max(40, (area.size.height - 20) / 6))
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(router.devices, id: \.speakerID) { device in
                            outputRow(device).frame(height: height)
                        }
                    }.padding(.trailing, 4)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            Divider()
            Label(notice.text, systemImage: notice.warning ? "exclamationmark.triangle" : "info.circle")
                .font(.callout).foregroundStyle(notice.warning ? Color.orange : .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { router.refresh() }
    }

    private func choose(_ choice: SpeakerChoice) {
        guard profile == nil || router.active == profile else { return }
        router.choose(choice, for: profile)
    }

    private func mode(_ choice: SpeakerChoice, title: String, detail: String, symbol: String) -> some View {
        let selected = preference == choice
        return Button { choose(choice) } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.title2).frame(width: 24)
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                indicator(selected)
            }
            .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 64)
            .background(selected ? Color.accentColor.opacity(0.1) : .primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .stroke(selected ? Color.accentColor.opacity(0.55) : .primary.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(detail)
    }

    private func outputRow(_ device: OutputDevice) -> some View {
        let choice = SpeakerChoice.device(device.speakerID)
        let selected = preference == choice
        let inUse = router.current == device
        let title = router.title(for: device)
        return Button { choose(choice) } label: {
            HStack(spacing: 12) {
                Image(systemName: device.connection.icon).font(.system(size: 16, weight: .medium))
                    .frame(width: 24).foregroundStyle(selected ? Color.accentColor : .secondary)
                Text(title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                if inUse {
                    HStack(spacing: 5) {
                        Circle().fill(Color.connected).frame(width: 6, height: 6)
                        Text("In use").font(.caption.weight(.medium))
                    }.fixedSize().padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.connected.opacity(0.12), in: Capsule())
                }
                Spacer(minLength: 4)
                Text(device.connection.name).font(.callout).foregroundStyle(.secondary)
                indicator(selected)
            }
            .padding(.horizontal, 14).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(selected ? Color.accentColor.opacity(0.11) : .primary.opacity(0.03),
                in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title)
        .accessibilityValue(inUse ? "In use" : device.connection.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(title)
    }

    private func indicator(_ selected: Bool) -> some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 16)).foregroundStyle(selected ? Color.accentColor : .secondary.opacity(0.55))
            .accessibilityHidden(true)
    }
}
