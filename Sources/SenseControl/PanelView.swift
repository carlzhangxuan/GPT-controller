import ControllerCore
import SwiftUI

private struct Card<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 13, content: content)
            .padding(18).frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(.primary.opacity(0.08), lineWidth: 1))
    }
}
private struct KeyCap: View {
    let title: String
    var active = false
    var body: some View {
        Text(title).font(.system(size: title.count == 1 ? 16 : 12, weight: .semibold, design: .rounded))
            .foregroundStyle(active ? .white : Color.primary)
            .frame(minWidth: 32, minHeight: 25)
            .padding(.horizontal, title.count > 2 ? 5 : 0)
            .background(
                active ? Color.accentColor : Color.secondary.opacity(0.11), in: RoundedRectangle(cornerRadius: 7))
    }
}

struct PanelView: View {
    @ObservedObject var service: Service
    private let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()
    private var prefs: Preferences { service.prefs }
    private var connected: Bool { service.controller != nil }
    private var busy: Bool { service.phase != .idle }
    @State private var query = ""
    private var talkKey: PadKey? { PadKey.allCases.first { prefs[$0] == .talk } }
    private var voiceShortcut: String {
        if prefs.dictationMode(for: prefs.openApp) == .buttons
            && prefs.shortcutOverrides?[PadAction.talk.rawValue] == nil
        {
            return "Dictate button"
        }
        return service.keymap.shortcut(.talk, prefs)?.title ?? "Dictate button"
    }
    private var source: String { service.keymap.source(.talk, prefs) }
    private var steerHint: String {
        if let key = prefs.key(.send), let steer = prefs.key(.steer) {
            return "Tap \(key) to send. If queued, tap \(steer) to Steer."
        }
        if let key = prefs.key(.send), prefs.holdSendMilliseconds > 0 {
            return "Tap \(key) to send. If queued, hold \(key) again to Steer."
        }
        return "Release to stop dictation. Check the draft before sending."
    }
    private var steerSetting: some View {
        HStack {
            Text("Hold Send to Steer")
            Spacer()
            Picker("Hold Send to Steer", selection: $service.prefs.holdSendMilliseconds) {
                Text("Off").tag(0)
                ForEach(
                    Set([350, 500, 750, 1000, prefs.holdSendMilliseconds]).sorted().filter { $0 > 0 }, id: \.self
                ) { ms in
                    Text("\(ms) ms").tag(ms)
                }
            }.labelsHidden().frame(width: 104)
        }.frame(height: 26).help("Press the Steer button on a queued message in ChatGPT.")
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "waveform").font(.system(size: 20, weight: .semibold))
                    .frame(width: 36, height: 36).foregroundStyle(.white)
                    .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 10))
                Text("Sense control").font(.system(size: 21, weight: .bold, design: .rounded))
                Spacer()
                Picker("View", selection: $service.tab) {
                    Text("Overview").tag(0)
                    Text("Mapping").tag(1)
                    Text("Settings").tag(2)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 301)
                Spacer()
                Toggle(prefs.enabled ? "Enabled" : "Paused", isOn: $service.prefs.enabled)
                    .toggleStyle(.switch).controlSize(.small).font(.callout)
            }.padding(.horizontal, 24).frame(height: 62)
            Divider()
            Group {
                switch service.tab {
                case 1: mapping
                case 2: preferences
                default: overview
                }
            }.padding(.horizontal, 22).padding(.vertical, 18).frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 9) {
                Image(systemName: "mic.fill").foregroundStyle(.secondary)
                Text("ChatGPT dictation")
                Text("·").foregroundStyle(.secondary)
                Text(service.status.isEmpty ? service.phase.rawValue : service.status).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.tail)
                Spacer()
                Button("Open " + prefs.appName(prefs.openApp)) { service.openGPT() }
                    .buttonStyle(.link)
                Divider().frame(height: 13)
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.plain).foregroundStyle(.secondary)
            }.font(.callout).padding(.horizontal, 26).frame(height: 43)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(width: 798, height: 548)
        .onReceive(tick) { _ in if NSApp.isActive && !busy { service.refresh() } }
        .sheet(item: $service.editing) { action in ShortcutEditor(service: service, action: action) }
    }
    private var overview: some View {
        HStack(alignment: .top, spacing: 16) {
            Card {
                HStack {
                    Text("DualSense").font(.system(size: 18, weight: .semibold, design: .rounded))
                    Circle().fill(connected ? Color.connected : .secondary).frame(width: 7, height: 7)
                    Text(connected ? "Connected" : "Disconnected").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Bluetooth") { Service.settings("com.apple.BluetoothSettings") }.buttonStyle(.link)
                }
                PadDiagram(keys: service.keys, left: service.left, right: service.right, connected: connected)
                    .frame(maxWidth: .infinity, minHeight: 173, maxHeight: .infinity)
                    .shadow(color: .black.opacity(0.08), radius: 7, y: 6)
                HStack(spacing: 8) {
                    if let key = service.lastKey {
                        KeyCap(title: key.name, active: service.keys.contains(key))
                        Text(prefs[key].name).fontWeight(.medium)
                        Spacer()
                        Text(service.keys.contains(key) ? "Pressed" : "Released").foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "gamecontroller").foregroundStyle(Color.accentColor)
                        Text(
                            connected
                                ? "Press any button to see its action"
                                : "Connect by USB or hold PS + Create to pair"
                        )
                        .font(.callout).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, minHeight: 27)
                Divider()
                HStack(spacing: 8) {
                    hint(.talk, "Dictate")
                    Spacer()
                    hint(.send, "Send")
                    Spacer()
                    if prefs.key(.steer) != nil {
                        hint(.steer, "Steer")
                        Spacer()
                    }
                    hint(.cancel, "Cancel")
                }
                Text(steerHint)
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.9)
            }.frame(width: 407)
            VStack(spacing: 14) {
                Card {
                    HStack {
                        Image(systemName: "waveform").foregroundStyle(Color.accentColor)
                        Text("ChatGPT dictation").font(.headline)
                        Spacer()
                        Button {
                            service.rescan()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.plain).help("Scan ChatGPT shortcuts")
                    }
                    HStack {
                        Text("Hold to talk")
                        Spacer()
                        Picker(
                            "Voice button",
                            selection: Binding(
                                get: { talkKey },
                                set: { if let key = $0 { service.prefs.moveDictation(to: key) } })
                        ) {
                            if talkKey == nil { Text("Unassigned").tag(PadKey?.none) }
                            ForEach(PadKey.allCases) { key in Text(key.name).tag(Optional(key)) }
                        }.labelsHidden().frame(width: 128)
                    }
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Mac shortcut")
                            Text(source).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(voiceShortcut) { service.editing = .talk }.help("Edit the dictation shortcut")
                    }
                    Divider()
                    Text(
                        "Hold to start dictating in ChatGPT. Release to stop and review the draft. Press Send when ready."
                    )
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button {
                        query = "voice"
                        service.tab = 1
                    } label: {
                        Label("Find voice mapping", systemImage: "magnifyingglass").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                }
                Card {
                    HStack {
                        Image(systemName: "accessibility").foregroundStyle(.secondary)
                        Text("Accessibility").font(.headline)
                        Spacer()
                        if service.access {
                            Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(
                                Color.connected
                            ).font(.callout)
                        } else {
                            Button("Open Settings") { service.openAccessibility() }
                        }
                    }
                    Text(
                        service.access
                            ? "ChatGPT records and transcribes your voice. Sense control handles the button presses."
                            : "Allow Sense control in System Settings to control ChatGPT with your DualSense."
                    )
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
    }
    private func hint(_ action: PadAction, _ message: String) -> some View {
        HStack(spacing: 6) {
            KeyCap(title: prefs.key(action) ?? "—")
            Text(message).font(.callout)
        }
    }
    private var matchedKeys: [PadKey] {
        PadKey.allCases.filter { service.keymap.matches(query, key: $0, prefs: prefs) }
    }
    private var mapping: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search buttons, actions or shortcuts", text: $query)
                        .textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 9).frame(width: 280, height: 28)
                    .background(.background, in: RoundedRectangle(cornerRadius: 7))
                Text("\(matchedKeys.count) of 17").foregroundStyle(.secondary).font(.callout)
                Spacer()
                Menu("Profile") {
                    Text(prefs.profile.name + (prefs.importedProfile == nil ? " · Built in" : " · Imported"))
                    Divider()
                    Button("Import JSON…") { service.importMapping() }
                    Button("Export JSON…") { service.exportMapping() }
                    Button("Use built-in profile") { service.useBuiltInMapping() }.disabled(
                        prefs.importedProfile == nil)
                }.fixedSize()
                Button("Rescan ChatGPT") { service.rescan() }
                Button("Restore defaults") {
                    service.prefs.restoreDefaults()
                    query = ""
                    service.status = ""
                }
            }
            if matchedKeys.isEmpty {
                Spacer()
                Text("No matching controls").font(.headline).frame(maxWidth: .infinity)
                Button("Show all buttons") { query = "" }.frame(maxWidth: .infinity)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    bindingList(Array(matchedKeys.prefix(9)))
                    if matchedKeys.count > 9 {
                        bindingList(Array(matchedKeys.dropFirst(9)), showSteer: true)
                    } else {
                        Card {
                            if matchedKeys.contains(where: { prefs[$0] == .send || prefs[$0] == .steer }) {
                                steerSetting
                                Text(steerHint).font(.callout).foregroundStyle(.secondary)
                                Divider()
                            }
                            Text("Edit a mapping").font(.headline)
                            Text(
                                "Pick a new action from the menu or click its shortcut to change what Sense control sends to ChatGPT."
                            )
                            .font(.callout).foregroundStyle(.secondary).fixedSize(
                                horizontal: false, vertical: true)
                            Button("Show all buttons") { query = "" }
                        }
                    }
                }
                Text("Choose an action, then click its Mac shortcut to edit it. Changes save automatically.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
    private func bindingList(_ keys: [PadKey], showSteer: Bool = false) -> some View {
        Card {
            VStack(spacing: 8) {
                ForEach(keys) { key in
                    let action = prefs[key]
                    HStack(spacing: 6) {
                        KeyCap(title: key.name, active: service.keys.contains(key)).frame(
                            width: 72, alignment: .leading)
                        Picker(
                            key.name,
                            selection: Binding(
                                get: { service.prefs[key] },
                                set: {
                                    service.prefs[key] = $0
                                    service.status = ""
                                })
                        ) {
                            ForEach(PadAction.allCases) { item in
                                Text(item == .send && prefs.holdSendMilliseconds > 0 ? "Send / Steer" : item.name)
                                    .tag(item)
                            }
                        }.labelsHidden().frame(width: 152).accessibilityLabel(key.name)
                        Spacer(minLength: 0)
                        if action.usesShortcut {
                            let name =
                                action == .talk
                                ? voiceShortcut : (service.keymap.shortcut(action, prefs)?.title ?? "Set key")
                            Button {
                                service.editing = action
                            } label: {
                                Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                    .minimumScaleFactor(0.70)
                            }.buttonStyle(.link).help("Edit shortcut for " + action.name).frame(
                                maxWidth: 88, alignment: .trailing)
                        } else if action == .steer {
                            Picker("Steer method", selection: $service.prefs.steerActivation) {
                                Text("Click").tag(SteerActivation.click)
                                Text("AX press").tag(SteerActivation.press)
                            }.labelsHidden().frame(width: 88)
                                .help(
                                    "Click moves the pointer to the verified Steer button. AX press uses the Accessibility action."
                                )
                        } else {
                            Text(detail(action)).font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(height: 26)
                }
                if showSteer { steerSetting }
            }
        }
    }
    private func detail(_ action: PadAction) -> String {
        switch action {
        case .pointer: return "Sticks"
        case .click: return "Mouse"
        case .open: return "Hold 0.8 s"
        default: return "—"
        }
    }
    private var preferences: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 14) {
                Card {
                    Text("Native dictation").font(.headline)
                    Toggle(
                        "Bring ChatGPT forward from other apps",
                        isOn: Binding(get: { prefs.canSummon }, set: { service.prefs.summonForDictation = $0 }))
                    Text("Dictate and Steer can bring ChatGPT forward. Turn this off while gaming.")
                        .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Audio input") { Service.settings("com.apple.Sound-Settings.extension") }
                        Button("Microphone access") {
                            Service.settings("com.apple.preference.security?Privacy_Microphone")
                        }
                    }
                }
                Card {
                    Text("Thumbsticks").font(.headline)
                    HStack {
                        Text("Speed")
                        Slider(value: $service.prefs.pointerSpeed, in: 200...1900)
                        Text("\(Int(prefs.pointerSpeed))").monospacedDigit().frame(width: 40)
                    }
                    HStack {
                        Text("Dead zone")
                        Slider(value: $service.prefs.deadZone, in: 0.08...0.40)
                        Text("\(Int((prefs.deadZone*100).rounded()))%").monospacedDigit().frame(width: 40)
                    }
                    Toggle("Reverse scrolling", isOn: $service.prefs.invertScroll)
                }
                Spacer(minLength: 0)
            }
            Card {
                Text("App and input").font(.headline)
                Picker("Open", selection: $service.prefs.openApp) {
                    ForEach(prefs.apps, id: \.self) { app in Text(prefs.appName(app)).tag(app) }
                }
                Toggle("Enable both ChatGPT apps", isOn: $service.prefs.allowBoth)
                Text("Turn this off to use only the selected app. Switching apps cancels dictation.")
                    .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                Divider()
                HStack {
                    Text("Send key")
                    Spacer()
                    Button(service.keymap.shortcut(.send, prefs)?.title ?? "Set key") { service.editing = .send }
                }
                steerSetting
                Text("Use the Steer button for queued messages. You can also enable a long press on Send.")
                    .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                Toggle("Require a focused text field", isOn: $service.prefs.checkFocus)
                Text(
                    "Send uses the active question card first. Otherwise it focuses the ChatGPT message field."
                )
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                Divider()
                Text(
                    "ChatGPT processes your audio. Sense control does not record, transcribe or paste your speech."
                )
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
