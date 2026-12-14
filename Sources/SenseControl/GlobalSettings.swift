import ControllerCore
import SwiftUI

enum SettingsSection: String, CaseIterable {
    case general = "General", controller = "Controller", keyboard = "Keyboard", mouse = "Mouse"
    case sound = "Sound", speaker = "Speaker", camera = "Camera"

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .controller: return "gamecontroller"
        case .keyboard: return "keyboard"
        case .mouse: return "computermouse"
        case .sound: return InputKind.microphone.symbol
        case .speaker: return InputKind.speaker.symbol
        case .camera: return InputKind.camera.symbol
        }
    }
    var subtitle: String {
        switch self {
        case .general: return "Startup, shortcuts & access"
        case .controller: return "Light bar and sticks"
        case .keyboard: return "Backlight and OLED"
        case .mouse: return "Buttons and scrolling"
        case .sound: return "Input and output levels"
        case .speaker: return "Shared audio output"
        case .camera: return "Preview and quality"
        }
    }

    static func available(in snapshot: InputSnapshot, controller: Bool, microphone: Bool,
                          speaker: SpeakerChoice) -> [Self] {
        let connected = snapshot.available(controller: controller, microphone: microphone)
        return allCases.filter { item in
            switch item {
            case .general: return true
            case .controller: return connected.contains(.controller)
            case .keyboard: return PeripheralModel.connected(.azothExtreme, in: snapshot) != nil
            case .mouse: return PeripheralModel.connected(.mxMaster4, in: snapshot) != nil
            case .sound: return connected.contains(.microphone)
            // Keep the saved preference editable even when its device is unplugged.
            case .speaker: return connected.contains(.speaker) || speaker != .system
            case .camera: return connected.contains(.camera)
            }
        }
    }
}

/// Give both control columns the same width and baseline even as their contents change.
struct SettingsTile<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.headline).frame(height: 24)
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.primary.opacity(0.08)))
    }
}

private struct DeviceSettings<Preview: View, Controls: View>: View {
    var controlHeight: CGFloat = 228
    @ViewBuilder let preview: () -> Preview
    @ViewBuilder let controls: () -> Controls

    var body: some View {
        VStack(spacing: 16) {
            Card { preview() }
            HStack(alignment: .top, spacing: 16) { controls() }
                .frame(height: controlHeight)
        }
    }
}

struct GlobalSettings: View {
    @ObservedObject var service: Service
    @ObservedObject var devices: InputDevices
    @ObservedObject var speakers: SpeakerRouter
    let updates: AppUpdates
    @Binding var section: SettingsSection
    @State private var cameraID = ""
    @State private var hasInput = false

    private var keyboard: DesktopHID? { PeripheralModel.connected(.azothExtreme, in: devices.current) }
    private var mouse: DesktopHID? { PeripheralModel.connected(.mxMaster4, in: devices.current) }
    private var availableSections: [SettingsSection] {
        var snapshot = devices.current
        snapshot.audioOutputName = speakers.outputName
        return SettingsSection.available(in: snapshot, controller: service.controller != nil,
            microphone: hasInput, speaker: speakers.choice(for: nil))
    }

    var body: some View {
        let available = availableSections
        let active = available.contains(section) ? section : .general
        HStack(alignment: .top, spacing: 18) {
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Global Settings").font(.title3.bold())
                    Text("Shared across profiles").font(.callout).foregroundStyle(.secondary)
                }
                Divider()
                VStack(spacing: 4) {
                    ForEach(SettingsSection.allCases, id: \.self) { item in
                        let selected = active == item
                        let connected = available.contains(item)
                        Button { section = item } label: {
                            HStack(spacing: 9) {
                                Image(systemName: item.symbol).font(.system(size: 18, weight: .medium))
                                    .frame(width: 30).foregroundStyle(selected ? Color.accentColor : .secondary)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.rawValue).font(.headline)
                                    Text(connected ? item.subtitle : "Not connected")
                                        .font(.callout).foregroundStyle(.secondary)
                                }.lineLimit(1)
                                Spacer(minLength: 0)
                            }.padding(.horizontal, 8).frame(minHeight: 44, idealHeight: 58, maxHeight: 62)
                            .background(selected ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(!connected)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 9) {
                    Divider()
                    Button("Bluetooth settings", systemImage: "antenna.radiowaves.left.and.right") {
                        Service.settings("com.apple.BluetoothSettings")
                    }.buttonStyle(.link)
                }
            }.frame(width: 264)
            Group {
                switch active {
                case .general: general
                case .controller: controller
                case .keyboard:
                    if let keyboard {
                        KeyboardSettings(light: service.keyboardLight, keyboard: keyboard, enabled: service.prefs.enabled)
                    }
                case .mouse:
                    if let mouse { mouseSettings(mouse) }
                case .sound: SoundCard(service: service)
                case .speaker: SpeakerPage(router: speakers, profile: nil)
                case .camera:
                    Card {
                        Label("Camera", systemImage: InputKind.camera.symbol)
                            .font(.title2.weight(.semibold)).padding(.bottom, 4)
                        CameraDeviceControls(cameras: devices.current.cameras, selection: $cameraID)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear { service.refreshInputs(force: true) }
        .onReceive(service.microphone.$input) { hasInput = $0 != nil }
    }

    private var general: some View {
        VStack(spacing: 16) {
            GeneralSettings(updates: updates)
            controllerShortcuts
            Card {
                Label("macOS permissions", systemImage: "lock.shield").font(.headline)
                    .frame(height: 24)
                Divider()
                VStack(spacing: 0) {
                    permission("Accessibility", detail: "Send your mapped shortcuts and pointer actions.", allowed: service.access) {
                        service.openAccessibility()
                    }
                    permission("Microphone", detail: "Use dictation and test your input level.") {
                        Service.settings("com.apple.preference.security?Privacy_Microphone")
                    }
                    permission("Speech Recognition", detail: "Transcribe speech with Apple Speech.") {
                        Service.settings("com.apple.preference.security?Privacy_SpeechRecognition")
                    }
                    permission("Camera", detail: "Preview video on this Mac.") {
                        Service.settings("com.apple.preference.security?Privacy_Camera")
                    }
                }
            }
        }
    }

    private var controllerShortcuts: some View {
        let shortcuts = service.prefs.globalShortcuts
        return Card {
            HStack {
                Label("Controller shortcuts", systemImage: "gamecontroller").font(.headline)
                Spacer()
                Text("Assigned buttons stay reserved across profiles, including Off.")
                    .font(.callout).foregroundStyle(.secondary)
            }.frame(height: 24)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    shortcut("Profile wheel", gesture: "Hold", selection: $service.prefs.globalShortcuts.wheel,
                        other: shortcuts.openPanel)
                    Spacer(minLength: 12)
                    shortcut("Open Overview", gesture: "Press", selection: $service.prefs.globalShortcuts.openPanel,
                        other: shortcuts.wheel)
                }
                HStack(spacing: 12) {
                    Text("Wheel stick").fontWeight(.medium).frame(width: 144, alignment: .leading)
                    Picker("Wheel stick", selection: $service.prefs.globalShortcuts.wheelStick) {
                        ForEach(WheelStick.allCases, id: \.self) { mode in
                            Text(mode.rawValue.capitalized).tag(mode)
                        }
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 186)
                    .disabled(shortcuts.wheel == nil)
                    .help("Choose which stick can select a profile. The D-pad always works.")
                    Group {
                        if let wheel = shortcuts.wheel {
                            Text("Hold \(wheel.name) for 0.45 s. Use the D-pad or stick, then release.")
                        } else {
                            Text("Assign a Profile wheel button to enable selection.")
                        }
                    }.font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func shortcut(_ title: String, gesture: String, selection: Binding<PadKey?>, other: PadKey?) -> some View {
        HStack(spacing: 12) {
            Text(title).fontWeight(.medium).frame(width: 144, alignment: .leading)
            Text(gesture).foregroundStyle(.secondary)
            Picker(title, selection: selection) {
                Text("None").tag(PadKey?.none)
                Divider()
                ForEach(GlobalShortcuts.availableKeys) { key in
                    Text(key == other ? "\(key.name) · Swap" : key.name).tag(Optional(key))
                }
            }
            .labelsHidden().frame(width: 118)
            .accessibilityLabel("\(title) · \(gesture)")
            .help("Choose None to release the button to app mappings. Choosing the other shortcut’s button swaps the assignments.")
        }
    }

    private func permission(_ title: String, detail: String, allowed: Bool? = nil, open: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Text(title).fontWeight(.medium).frame(width: 144, alignment: .leading)
            Text(detail).font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if let allowed {
                Label(allowed ? "Allowed" : "Not allowed",
                      systemImage: allowed ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .font(.callout).foregroundStyle(allowed ? Color.connected : Color.secondary)
                    .help("Current access reported by macOS for this running app.")
            }
            Button("Open Settings", action: open).accessibilityLabel("Open " + title + " Settings")
        }.frame(maxHeight: .infinity)
    }

    private var controller: some View {
        DeviceSettings {
            ControllerSettingsPreview(display: service.display, light: service.lightBar, keys: service.keys)
        } controls: {
            LightBarOptions(lightBar: service.lightBar)
            SettingsTile(title: "Thumbsticks", symbol: "gamecontroller") {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 12) {
                    GridRow {
                        Text("Speed")
                        Slider(value: $service.prefs.pointerSpeed, in: 200...1900).accessibilityLabel("Pointer speed")
                        Text("\(Int(service.prefs.pointerSpeed))").monospacedDigit().frame(width: 42, alignment: .trailing)
                    }
                    GridRow {
                        Text("Dead zone")
                        Slider(value: $service.prefs.deadZone, in: 0.08...0.40).accessibilityLabel("Dead zone")
                        Text(service.prefs.deadZone, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit().frame(width: 42, alignment: .trailing)
                    }
                }
                Toggle("Reverse scrolling", isOn: $service.prefs.invertScroll)
                Spacer(minLength: 0)
                Divider()
                Text("ChatGPT · Left stick moves the pointer, right scrolls.")
                    .font(.callout).foregroundStyle(.secondary).frame(minHeight: 24)
            }
        }
    }

    private func mouseSettings(_ device: DesktopHID) -> some View {
        DeviceSettings(controlHeight: 156) {
            ProductHeader(model: .mxMaster4, device: device) {
                Link("Logitech ↗", destination: MasterMousePhoto.productPage).font(.callout)
            }
            MasterMousePhoto()
        } controls: {
            SettingsTile(title: "Button mapping", symbol: "cursorarrow.click") {
                Text("Assign buttons in each profile’s Mouse overview. Haptic Sense and Gesture require Logi Bolt.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text("Off and Quit release temporary controls.").font(.callout).frame(height: 24)
            }
            SettingsTile(title: "Tracking and scrolling", symbol: "computermouse") {
                Text("Adjust tracking and scrolling in macOS. Use Logi Options+ for haptics and the thumb wheel.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                HStack {
                    Button("macOS Mouse") { Service.settings("com.apple.Mouse-Settings.extension") }
                    VendorButton(model: .mxMaster4)
                }.frame(height: 24)
            }
        }
    }
}

private struct VendorButton: View {
    let model: PeripheralModel
    var body: some View {
        if let url = model.vendorAppURL {
            Button(model.vendorAppName, systemImage: "arrow.up.right") { NSWorkspace.shared.open(url) }
        }
    }
}

private struct KeyboardSettings: View {
    @ObservedObject var light: KeyboardLight
    let keyboard: DesktopHID
    let enabled: Bool
    @State private var showEditor = false
    private let swatches = [0.0, 0.075, 0.15, 0.36, 0.5, 0.6, 0.75, 0.92]

    var body: some View {
        DeviceSettings {
            ProductHeader(model: .azothExtreme, device: keyboard) {
                VendorButton(model: .azothExtreme)
            }
            KeyboardImage(light: light).padding(.bottom, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } controls: {
            SettingsTile(title: "Backlight", symbol: "sun.max") {
                Picker("Backlight mode", selection: $light.effect) {
                    ForEach(KeyboardEffect.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).disabled(!light.available)
                if light.effect == .solid || light.effect == .breathe {
                    HStack(spacing: 13) {
                        ForEach(swatches, id: \.self) { hue in
                            Button { light.hue = hue } label: {
                                Circle().fill(Color(hue: hue, saturation: 0.88, brightness: 0.96))
                                    .frame(width: 19, height: 19)
                                    .overlay(Circle().stroke(.primary.opacity(0.2)))
                                    .padding(3)
                                    .overlay(Circle().stroke(Color.primary.opacity(light.hue == hue ? 0.75 : 0), lineWidth: 1.5))
                            }.buttonStyle(.plain).accessibilityLabel("Hue \(Int(hue * 360)) degrees")
                        }
                    }.disabled(!light.available)
                }
                if light.effect != .device {
                    HStack {
                        Text("Brightness")
                        Slider(value: $light.brightness, in: 0...1, step: 0.05).accessibilityLabel("Keyboard brightness")
                        Text(light.brightness, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit().frame(width: 42, alignment: .trailing)
                    }.disabled(!light.available)
                } else {
                    Text("The preview shows sample colors. Use Fn + ← / → for effects and Fn + ↓ / ↑ for brightness.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Divider()
                HStack {
                    Text(!enabled ? "Select a profile to control lighting." : light.status)
                        .font(.callout).foregroundStyle(light.failure == nil ? Color.secondary : .orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if light.failure != nil {
                        Button("Retry") { light.retry() }.disabled(!light.available)
                    } else {
                        Button(light.testing ? "Stop test" : "Test lights") { light.test() }.disabled(!light.available)
                    }
                }.frame(minHeight: 24)
            }
            SettingsTile(title: "OLED display", symbol: "display") {
                HStack(spacing: 13) {
                    AzothOLEDArt().frame(width: 110, height: 58).clipShape(RoundedRectangle(cornerRadius: 7))
                    Text("Preview and export a 368 × 194 PNG. This does not write to the display.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Text("Swipe to change views. Double-tap for status icons.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Divider()
                HStack {
                    Text("Fn + [ / ]  ·  Brightness").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Design image…") { showEditor.toggle() }
                        .popover(isPresented: $showEditor) { AzothOLEDEditor() }
                }.frame(minHeight: 24)
            }
        }
    }
}
