import SwiftUI

extension ApplicationProfile {
    var inputKinds: [InputKind] {
        self == .appleMusic ? [.controller, .keyboard, .mouse, .speaker] : InputKind.allCases
    }

    func availableInputs(in snapshot: InputSnapshot, controller: Bool, microphone: Bool) -> [InputKind] {
        let connected = snapshot.available(controller: controller, microphone: microphone)
        return inputKinds.filter(connected.contains)
    }
}

/// The device rail stays in place when a user moves between overview and mapping.
/// Device presence is separate from stored bindings, which survive unplugging.
struct DeviceDashboard<Application: View, Overview: View, Mapping: View>: View {
    @ObservedObject var service: Service
    @ObservedObject var devices: InputDevices
    @ObservedObject var microphone: MicrophoneCheck
    @ObservedObject var speakers: SpeakerRouter
    @Binding var selected: InputKind?
    let settings: (SettingsSection) -> Void
    @ViewBuilder var application: () -> Application
    @ViewBuilder var controller: () -> Overview
    @ViewBuilder var mapping: () -> Mapping

    @State private var cameraID = ""
    private var snapshot: InputSnapshot {
        // Use the live route, so an output change never waits for the next HID scan.
        var value = devices.current
        value.audioOutputName = speakers.outputName
        return value
    }
    private var profile: ApplicationProfile { service.prefs.application }
    private var available: [InputKind] {
        profile.availableInputs(in: snapshot, controller: service.controller != nil, microphone: microphone.input != nil)
    }
    private var focus: InputKind? { InputKind.selection(selected, in: available) }
    private var camera: CameraChoice? {
        snapshot.cameras.first { $0.id == cameraID } ?? snapshot.cameras.first
    }
    private var isMapping: Bool { service.tab == 1 }
    private var bindable: [InputKind] { available.filter(\.supportsMapping) }

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 9) {
                application()
                Divider()
                HStack {
                    Text("DEVICES").font(.caption.weight(.semibold)).tracking(1.1)
                    Spacer()
                    Text("\(available.count) of \(profile.inputKinds.count)").font(.callout).monospacedDigit()
                    Button { service.refreshInputs(force: true) } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.plain).disabled(devices.refreshing)
                    .accessibilityLabel("Refresh devices").help("Check connected devices")
                }.foregroundStyle(.secondary)
                VStack(spacing: 4) {
                    ForEach(profile.inputKinds) { kind in deviceButton(kind) }
                }
                Spacer(minLength: 0)
                Divider()
                HStack {
                    Image(systemName: "accessibility")
                    Text("Accessibility")
                    Spacer()
                    if service.access {
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(Color.connected)
                    } else {
                        Label("Not allowed", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.secondary)
                    }
                }.font(.callout)
            }
            .padding(16).frame(width: 264)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(.primary.opacity(0.08)))
            Group {
                if isMapping && bindable.isEmpty {
                    ContentUnavailableView("No controls connected", systemImage: "keyboard",
                        description: Text("Connect a controller, keyboard or mouse to edit its mapping."))
                } else {
                    inspector
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear { reconcile() }
        .onChange(of: available) { _, _ in reconcile() }
    }

    private func reconcile() {
        if let selected, !available.contains(selected) { self.selected = nil }
    }

    @ViewBuilder private var inspector: some View {
        switch isMapping ? InputKind.selection(selected, in: bindable) : focus {
        case .controller:
            if isMapping { mapping() } else { controller() }
        case .keyboard:
            if !isMapping, let keyboard = PeripheralModel.connected(.azothExtreme, in: snapshot) {
                AzothOverview(service: service, keyboard: keyboard) { settings(.keyboard) }
            } else if !isMapping {
                KeyboardOverview(service: service, keyboards: snapshot.keyboards)
            } else {
                DesktopBindingsView(service: service, mouse: false, keyboards: snapshot.keyboards)
            }
        case .mouse:
            if !isMapping, let mouse = PeripheralModel.connected(.mxMaster4, in: snapshot) {
                MasterOverview(service: service, mouse: mouse,
                    direct: snapshot.mice.filter { MasterSlot($0) != nil }.count == 1) { settings(.mouse) }
            } else {
                DesktopBindingsView(service: service, mouse: true, mice: snapshot.mice)
            }
        case .microphone:
            Card {
                heading("Microphone & Output", symbol: "waveform")
                AudioDeviceControls(check: microphone, outputCheck: service.outputCheck, busy: service.phase != .idle)
            }
        case .speaker:
            SpeakerPage(router: speakers, profile: profile)
        case .camera:
            Card {
                heading("Camera", symbol: "video.fill")
                CameraDeviceControls(cameras: snapshot.cameras, selection: $cameraID)
            }
        case nil:
            if devices.refreshing {
                ProgressView("Checking devices…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("No devices connected", systemImage: "cable.connector",
                    description: Text("Connect a device, then click Refresh devices."))
            }
        }
    }

    private func heading(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.title2.weight(.semibold)).padding(.bottom, 4)
    }

    private func detail(_ kind: InputKind) -> String {
        func name(_ items: [DesktopHID]) -> String? {
            guard let first = items.first else { return nil }
            return first.name + (items.count > 1 ? " +\(items.count - 1)" : "")
        }
        switch kind {
        case .controller:
            guard let name = service.controller else { return "Not connected" }
            return name.replacingOccurrences(of: " Wireless Controller", with: "")
        case .keyboard: return PeripheralModel.connected(.azothExtreme, in: snapshot)?.name ?? name(snapshot.keyboards) ?? "Not connected"
        case .mouse: return PeripheralModel.connected(.mxMaster4, in: snapshot)?.name ?? name(snapshot.mice) ?? (snapshot.receivers ? "Receiver only" : "Not connected")
        case .microphone: return microphone.input?.name ?? snapshot.audioOutputName ?? "No audio device"
        case .speaker: return snapshot.audioOutputName ?? "Not connected"
        case .camera: return camera?.name ?? "Not connected"
        }
    }

    private func deviceButton(_ kind: InputKind) -> some View {
        let connected = available.contains(kind)
        let active = (isMapping ? InputKind.selection(selected, in: bindable) : focus) == kind
        return Button {
            selected = kind
            if !kind.supportsMapping { service.tab = 0 }
        } label: {
            HStack(spacing: 11) {
                Image(systemName: kind.symbol).font(.system(size: 18, weight: .medium))
                    .foregroundStyle(active ? Color.accentColor : .secondary)
                    .frame(width: 34, height: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text(kind.rawValue).font(.system(size: 14, weight: .semibold))
                    Text(detail(kind)).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                Circle().fill(connected ? Color.connected : Color.secondary.opacity(0.36))
                    .frame(width: 7, height: 7)
            }
            .padding(.horizontal, 10).frame(minHeight: 50, idealHeight: 65, maxHeight: 65)
            .background(active ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 11))
            .contentShape(Rectangle())
        }.disabled(!connected).buttonStyle(.plain)
            .opacity(connected ? 1 : 0.55)
            .accessibilityValue(connected ? "Connected" : "Disconnected")
            .accessibilityAddTraits(active ? .isSelected : [])
            .help(detail(kind))
    }
}
