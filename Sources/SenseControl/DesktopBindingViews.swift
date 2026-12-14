import SwiftUI

private struct DeviceSearch: View {
    @Binding var query: String
    let placeholder: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(placeholder, text: $query).textFieldStyle(.plain)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }.padding(.horizontal, 10).frame(height: 30)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct KeyboardOverview: View {
    @ObservedObject var service: Service
    let keyboards: [DesktopHID]
    @State private var query = ""

    private var matches: [PadAction] {
        PadAction.allCases.filter { action in
            guard action.usesShortcut else { return false }
            let key = service.keymap.shortcut(action, service.prefs)
            return query.isEmpty || [action.name, key?.text ?? "", key?.title ?? "", action == .talk ? "voice" : ""]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        Card {
            HStack {
                Text("ChatGPT shortcuts").font(.title2.weight(.semibold))
                Spacer()
                Button("Rescan ChatGPT") { service.rescan() }
                Button("Map keys") { service.tab = 1 }.buttonStyle(.borderedProminent)
            }
            HStack {
                Text(keyboards.map { $0.name + " · " + $0.transport }.joined(separator: "   /   "))
                    .foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                if keyboards.contains(where: { $0.id.contains(":0b05:") }),
                    let gear = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.asus.acgearmac") {
                    Button("Armoury Crate Gear") { NSWorkspace.shared.open(gear) }.buttonStyle(.link)
                }
            }
            Text("These shortcuts are sent to ChatGPT. Use Map keys to add your own keyboard controls.")
                .font(.callout).foregroundStyle(.secondary)
            DeviceSearch(query: $query, placeholder: "Search actions or shortcuts")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(matches) { action in
                        HStack {
                            Text(action == .talk ? "Dictation" : action.name)
                            Spacer()
                            Text(service.keymap.source(action, service.prefs)).font(.callout).foregroundStyle(.secondary)
                            Button(service.keymap.shortcut(action, service.prefs)?.title ?? "Set shortcut") {
                                service.editing = action
                            }
                            .frame(width: 126, alignment: .trailing)
                            .accessibilityLabel("Edit " + action.name + " shortcut")
                        }.padding(.horizontal, 6).frame(height: 37)
                        Divider()
                    }
                    if matches.isEmpty { Text("No matching shortcuts").foregroundStyle(.secondary).padding() }
                }
            }
        }
    }
}

struct DesktopBindingsView: View {
    @ObservedObject var service: Service
    let mouse: Bool
    var mice: [DesktopHID] = []
    @State private var query = ""
    @State private var assignedOnly = false
    private var logiOptions: URL? {
        guard mice.contains(where: { $0.id.contains(":046d:") }) else { return nil }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.logi.optionsplus")
    }
    private var items: [DesktopTrigger] {
        if mouse { return DesktopTrigger.mouseButtons.map(DesktopTrigger.mouse) }
        return DesktopTrigger.keyCodes.map(DesktopTrigger.key).filter { trigger in
            let action = service.prefs.desktopAction(trigger)
            if assignedOnly && action == .none { return false }
            return query.isEmpty || [trigger.title, action.name, action == .talk ? "voice" : ""]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        Card {
            HStack {
                Text(mouse ? "Mouse buttons" : "Keyboard mapping").font(.title2.weight(.semibold))
                Spacer()
                if !mouse {
                    Button("ChatGPT shortcuts") { service.tab = 0 }
                } else if let options = logiOptions {
                    Button("Open Logi Options+") { NSWorkspace.shared.open(options) }
                }
                Button("Restore defaults") { service.prefs.restoreDesktop(mouse: mouse) }
            }
            if mouse {
                ForEach(mice) { item in
                    HStack {
                        Label(item.name, systemImage: "computermouse")
                        Spacer()
                        Text(item.transport).foregroundStyle(.secondary)
                    }
                }
                Text("Mappings apply to all mice while ChatGPT is in front. Other apps keep their usual controls.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Text("Hold Control and Option with a key to trigger its action in ChatGPT. Typing alone stays unchanged.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 18) {
                    DeviceSearch(query: $query, placeholder: "Search keys or actions")
                    Toggle("Assigned only", isOn: $assignedOnly).fixedSize()
                }
            }
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items, id: \.self) { trigger in row(trigger) }
                    if mouse {
                        ForEach(["Left click", "Right click", "Scroll wheel"], id: \.self) { label in
                            HStack {
                                Text(label)
                                Spacer()
                                Text("System default").foregroundStyle(.secondary)
                                    .frame(width: 174, alignment: .leading)
                            }.frame(height: 38).padding(.horizontal, 6)
                            Divider()
                        }
                    } else if items.isEmpty {
                        Text("No matching keys").foregroundStyle(.secondary).padding()
                    }
                }
            }
            if mouse, logiOptions != nil {
                Text("Use Logi Options+ for pointer speed and scrolling. If a side button opens Actions Ring, assign it to Back or Forward there first.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(mouse ? "Side buttons must send standard Back and Forward clicks."
                    : "These bindings apply to all keyboards on this Mac while ChatGPT is in front.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ trigger: DesktopTrigger) -> some View {
        let action = service.prefs.desktopAction(trigger)
        let conflict = service.unavailableTriggers.contains(trigger)
        return VStack(spacing: 0) {
            HStack {
                Text(trigger.title).font(.system(size: 13, weight: .medium))
                Spacer()
                if action != .none {
                    if conflict {
                        Label("Unavailable", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                    } else {
                        Text(action == .talk ? "Hold & release" : "Press").foregroundStyle(.secondary)
                    }
                }
                Picker(trigger.title, selection: Binding(
                    get: { service.prefs.desktopAction(trigger) },
                    set: { service.prefs.assign($0, to: trigger) }
                )) {
                    ForEach(DesktopTrigger.actions) { item in
                        Text(item == .none ? "System default" : item.name).tag(item)
                    }
                }.labelsHidden().frame(width: 178).accessibilityLabel(trigger.title)
            }.frame(height: 38).padding(.horizontal, 6)
            Divider()
        }
    }
}
