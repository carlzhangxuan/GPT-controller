import SwiftUI

struct ProductHeader<Actions: View>: View {
    let model: PeripheralModel
    let device: DesktopHID
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(spacing: 10) {
            Text(model.name).font(.system(size: 20, weight: .semibold, design: .rounded))
            Circle().fill(Color.connected).frame(width: 7, height: 7)
            Text(device.transport).font(.callout).foregroundStyle(.secondary)
            Spacer()
            actions()
        }
    }
}

struct KeyboardImage: View {
    @ObservedObject var light: KeyboardLight
    var selected: UInt16?
    var assigned: Set<UInt16> = []
    var select: ((UInt16) -> Void)?
    var body: some View {
        let palette = light.colors.map {
            Color(.sRGB, red: Double($0.red)/255, green: Double($0.green)/255, blue: Double($0.blue)/255)
        }
        AzothArtwork(colors: palette, selected: selected, assigned: assigned, select: select)
            .shadow(color: .black.opacity(0.20), radius: 9, y: 9)
    }
}

struct DesktopActionPicker: View {
    @ObservedObject var service: Service
    let trigger: DesktopTrigger

    var body: some View {
        if service.prefs.application == .voiceInput {
            GeneralActionButton(service: service, source: .desktop(trigger)).frame(width: 178)
        } else {
            standardPicker
        }
    }

    private var standardPicker: some View {
        Picker(trigger.title, selection: Binding(
            get: { service.prefs.desktopAction(trigger) },
            set: { service.prefs.assign($0, to: trigger) }
        )) {
            let profile = service.prefs.application
            ForEach(profile.desktopActions) { item in
                Text(item == .none ? "System default" : profile.actionTitle(item)).tag(item)
            }
        }.labelsHidden().frame(width: 178).accessibilityLabel(trigger.title)
    }
}

struct AzothOverview: View {
    @ObservedObject var service: Service
    let keyboard: DesktopHID
    let settings: () -> Void
    @State private var key: UInt16?
    @State private var shortcuts = false
    private var assigned: Set<UInt16> {
        Set(DesktopTrigger.keyCodes.filter { service.prefs.desktopAction(.key($0)) != .none })
    }

    var body: some View {
        if shortcuts {
            KeyboardOverview(service: service, keyboards: service.inputs.current.keyboards) { shortcuts = false }
        } else {
            Card {
                ProductHeader(model: .azothExtreme, device: keyboard) {
                    Button("Lighting & OLED", systemImage: "light.max", action: settings)
                    Button(service.prefs.application.name + " shortcuts") { shortcuts = true }
                    Button("Map keys") { service.tab = 1 }.buttonStyle(.borderedProminent)
                }
                KeyboardImage(light: service.keyboardLight, selected: key, assigned: assigned) { key = $0 }
                    .padding(.horizontal, 8).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack {
                    Image(systemName: "circle.fill").foregroundStyle(.cyan).font(.system(size: 8))
                    Text("\(assigned.count) assigned")
                    Spacer()
                    Text("US layout · Lighting and OLED preview")
                }.font(.callout).foregroundStyle(.secondary)
                Divider()
                HStack(spacing: 14) {
                    if let key {
                        let trigger = DesktopTrigger.key(key)
                        Text(service.prefs.generalInputName(.desktop(trigger)))
                            .font(.system(size: 18, weight: .semibold, design: .rounded))
                        if service.prefs.application == .voiceInput { GeneralModifierPicker(service: service, code: key) }
                        if service.unavailableTriggers.contains(trigger) {
                            Label("Unavailable", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                        } else if service.prefs.application != .voiceInput {
                            Text("Hold Control and Option with this key.").foregroundStyle(.secondary)
                        }
                        Spacer()
                        DesktopActionPicker(service: service, trigger: trigger)
                        Button("Done") { self.key = nil }
                    } else {
                        Image(systemName: "cursorarrow.click").foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Click a key to assign a shortcut").font(.headline)
                            Text(service.prefs.application == .voiceInput ? "Choose trigger modifiers or use a function key on its own." : "Control + Option + key  ·  Regular typing stays unchanged.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(service.prefs.application.name).foregroundStyle(.secondary)
                    }
                }.frame(height: 48)
            }
        }
    }
}

struct MasterOverview: View {
    @ObservedObject var service: Service
    let mouse: DesktopHID
    let direct: Bool
    let settings: () -> Void
    @State private var highlight: Int?

    private var buttons: [Int] { DesktopTrigger.mouseButtons + (direct ? DesktopTrigger.boltButtons : []) }

    var body: some View {
        Card {
            ProductHeader(model: .mxMaster4, device: mouse) {
                Button("Mouse settings", systemImage: "slider.horizontal.3", action: settings)
                Button("Map buttons") { service.tab = 1 }.buttonStyle(.borderedProminent)
            }
            HStack(spacing: 22) {
                VStack {
                    MasterMousePhoto(highlight: highlight)
                    Text("Hover over a button name to locate it.").foregroundStyle(.secondary).font(.callout)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(service.prefs.application.name + " buttons").font(.headline)
                    ForEach(buttons, id: \.self) { n in
                        let trigger = DesktopTrigger.mouse(n)
                        HStack(spacing: 5) {
                            Text(trigger.title)
                            Spacer()
                            if service.unavailableTriggers.contains(trigger) {
                                Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                                    .help("This control is unavailable or already assigned in another app.")
                            }
                            DesktopActionPicker(service: service, trigger: trigger)
                        }
                        .frame(height: 37).padding(.horizontal, 7)
                        .background(highlight == n ? Color.accentColor.opacity(0.12) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                        .onHover { over in
                            if over { highlight = n }
                            else if highlight == n { highlight = nil }
                        }
                    }
                    Text(direct ? "Bolt mappings are temporary. If another app also handles a button, both actions may run."
                         : "Connect through Logi Bolt for Haptic Sense and Gesture mappings.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.frame(width: 359)
            }.frame(maxHeight: .infinity)
            Divider()
            Label("Left click, right click and scrolling keep their usual behavior.", systemImage: "computermouse")
                .foregroundStyle(.secondary).font(.callout)
        }
    }
}
