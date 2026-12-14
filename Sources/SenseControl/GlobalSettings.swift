import SwiftUI

enum SettingsSection: String, CaseIterable {
    case general = "General", controller = "Controller", keyboard = "Keyboard", mouse = "Mouse"

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .controller: return "gamecontroller"
        case .keyboard: return "keyboard"
        case .mouse: return "computermouse"
        }
    }
    var subtitle: String {
        switch self {
        case .general: return "Startup, updates and access"
        case .controller: return "Light bar and sticks"
        case .keyboard: return "Backlight and OLED"
        case .mouse: return "Buttons and scrolling"
        }
    }
}

struct GlobalSettings: View {
    @ObservedObject var service: Service
    @ObservedObject var devices: InputDevices
    let updates: AppUpdates
    @Binding var section: SettingsSection

    private var keyboard: DesktopHID? { PeripheralModel.connected(.azothExtreme, in: devices.current) }
    private var mouse: DesktopHID? { PeripheralModel.connected(.mxMaster4, in: devices.current) }
    private func connected(_ item: SettingsSection) -> Bool {
        switch item {
        case .general: return true
        case .controller: return service.controller != nil
        case .keyboard: return keyboard != nil
        case .mouse: return mouse != nil
        }
    }
    private var active: SettingsSection { connected(section) ? section : .general }

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            Card {
                Text("Global settings").font(.title3.bold())
                Text("Shared across profiles").font(.callout).foregroundStyle(.secondary)
                Divider()
                ForEach(SettingsSection.allCases, id: \.self) { item in
                    let selected = active == item
                    Button { section = item } label: {
                        HStack(spacing: 9) {
                            Image(systemName: item.symbol).font(.system(size: 18, weight: .medium))
                                .frame(width: 30).foregroundStyle(selected ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.rawValue).font(.headline)
                                Text(connected(item) ? item.subtitle : "Not connected")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }.padding(.horizontal, 8).frame(height: 60)
                        .background(selected ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(!connected(item))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
                Spacer()
                Divider()
                Button("Bluetooth settings", systemImage: "antenna.radiowaves.left.and.right") {
                    Service.settings("com.apple.BluetoothSettings")
                }.buttonStyle(.link)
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
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear { service.refreshInputs(force: true) }
    }

    private var general: some View {
        VStack(spacing: 16) {
            GeneralSettings(updates: updates)
            Card {
                Label("macOS permissions", systemImage: "lock.shield").font(.headline)
                HStack {
                    Text("Accessibility")
                    Spacer()
                    if service.access {
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(Color.connected)
                    }
                    Button("Open Settings") { service.openAccessibility() }
                }
                Text("Allow Sense Control to use your mappings in the focused app.")
                    .font(.callout).foregroundStyle(.secondary)
                Divider()
                Text("Microphone, speech and camera access is requested only when you use those features.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Microphone") { Service.settings("com.apple.preference.security?Privacy_Microphone") }
                    Button("Speech Recognition") { Service.settings("com.apple.preference.security?Privacy_SpeechRecognition") }
                    Button("Camera") { Service.settings("com.apple.preference.security?Privacy_Camera") }
                }
            }
            Card {
                Label("Off at any time", systemImage: "power").font(.headline)
                Text("Choose Off in the profile menu to release mapped buttons and lighting. Your assignments stay saved. Select a profile to resume.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private var controller: some View {
        HStack(alignment: .top, spacing: 16) {
            LightBarOptions(lightBar: service.lightBar)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
            Card {
                Label("Thumbsticks", systemImage: "gamecontroller").font(.headline)
                Text("Pointer controls are used by the ChatGPT profile.").foregroundStyle(.secondary)
                HStack {
                    Text("Speed")
                    Slider(value: $service.prefs.pointerSpeed, in: 200...1900).accessibilityLabel("Pointer speed")
                    Text("\(Int(service.prefs.pointerSpeed))").monospacedDigit().frame(width: 42)
                }
                HStack {
                    Text("Dead zone")
                    Slider(value: $service.prefs.deadZone, in: 0.08...0.40).accessibilityLabel("Dead zone")
                    Text(service.prefs.deadZone, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit().frame(width: 42)
                }
                Toggle("Reverse scrolling", isOn: $service.prefs.invertScroll)
            }
        }
    }

    private func mouseSettings(_ device: DesktopHID) -> some View {
        Card {
            ProductHeader(model: .mxMaster4, device: device) {
                Button("macOS Mouse") { Service.settings("com.apple.Mouse-Settings.extension") }
                VendorButton(model: .mxMaster4)
            }
            MasterMouseArtwork().frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            Label("Button control", systemImage: "cursorarrow.click").font(.headline)
            Text("Map middle click, Back and Forward in each profile. Haptic Sense and Gesture require an available Bolt connection. Off and Quit return temporary controls to the mouse.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Use macOS for tracking and scrolling or Logi Options+ for haptics and the thumb wheel.")
                .font(.callout).foregroundStyle(.secondary)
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
        VStack(spacing: 14) {
            Card {
                ProductHeader(model: .azothExtreme, device: keyboard) {
                    VendorButton(model: .azothExtreme)
                }
                KeyboardImage(light: light).padding(.bottom, 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(alignment: .top, spacing: 14) {
                Card {
                    HStack {
                        Label("Backlight", systemImage: "sun.max").font(.headline)
                        Spacer()
                        if light.failure != nil { Button("Retry") { light.retry() }.disabled(!light.available) }
                        Button(light.testing ? "Stop test" : "Test lights") { light.test() }
                            .disabled(!light.available)
                    }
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
                                .monospacedDigit().frame(width: 42)
                        }.disabled(!light.available)
                    }
                    Text(!enabled ? "Select a profile to control the lights." : light.status)
                        .font(.callout).foregroundStyle(light.failure == nil ? Color.secondary : .orange)
                    Text(light.effect == .device
                         ? "Sample colors shown. On the keyboard, use Fn + ← / → for effects and Fn + ↓ / ↑ for brightness."
                         : "Choose Keyboard to return control to the built-in lighting.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Card {
                    HStack {
                        Label("OLED display", systemImage: "display").font(.headline)
                        Spacer()
                        Button("Design image…") { showEditor.toggle() }
                            .popover(isPresented: $showEditor) { AzothOLEDEditor() }
                    }
                    HStack(spacing: 13) {
                        AzothOLEDArt().frame(width: 110, height: 58).clipShape(RoundedRectangle(cornerRadius: 7))
                        Text("Preview and export a 368 × 194 PNG. This does not write to the display.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                    Text("Fn + [ / ]  ·  Screen brightness")
                    Text("Swipe the OLED to change views. Double-tap for status icons.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: 390)
            }
        }
    }
}
