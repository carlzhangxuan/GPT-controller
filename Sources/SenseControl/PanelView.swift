import ControllerCore
import SwiftUI

struct Card<Content: View>: View {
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
                active ? Color.accentColor : Color.secondary.opacity(0.11),
                in: RoundedRectangle(cornerRadius: 7))
    }
}

private struct VoiceOptions: View {
    @Binding var language: VoiceLanguage
    @State private var access = VoiceAccess.current
    @State private var requesting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Apple Speech", systemImage: "waveform").fontWeight(.medium)
                Spacer()
                Text("On this Mac").foregroundStyle(.secondary)
            }.font(.callout)
            Picker("Language", selection: $language) {
                ForEach(VoiceLanguage.allCases) { value in Text(value.shortName).tag(value) }
            }.labelsHidden().pickerStyle(.segmented)
            Group {
                switch access {
                case .ready:
                    Label("Focus a text field or terminal to dictate.", systemImage: "text.cursor")
                        .font(.callout).foregroundStyle(.secondary)
                case .setup:
                    Button {
                        requesting = true
                        VoiceAccess.request {
                            access = .current
                            requesting = false
                        }
                    } label: {
                        Label("Set up Voice Input", systemImage: "mic").frame(maxWidth: .infinity)
                    }.disabled(requesting).help("Allow Speech Recognition and Microphone access.")
                case .speech, .microphone:
                    Button(access == .speech ? "Allow Speech Recognition…" : "Allow Microphone…") {
                        Service.settings("com.apple.preference.security?Privacy_" +
                            (access == .speech ? "SpeechRecognition" : "Microphone"))
                    }
                }
            }.frame(height: 24)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            access = .current
        }
    }
}

struct PanelView: View {
    @ObservedObject var service: Service
    let updates: AppUpdates
    private let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()
    private var prefs: Preferences { service.prefs }
    private var connected: Bool { service.controller != nil }
    private var busy: Bool { service.phase != .idle }
    @State private var foregroundPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
    @State private var query = ""
    @State private var showAppOptions = false
    @State private var selectedInput: InputKind?
    private var dashboard: Bool { prefs.application == .chatGPT && (0...1).contains(service.tab) }
    private var isRebuttal: Bool { isMeet && service.tab == 3 }
    private var isMeet: Bool { prefs.application == .googleMeet }
    private var isVoice: Bool { prefs.application == .voiceInput }
    private var meetFocus: String {
        guard prefs.enabled else { return "Controls paused" }
        guard let tab = service.meetLink.current else { return "Controls · Select Meet in Chrome" }
        if service.meetLink.changed { return "Controls · Confirm tab" }
        if foregroundPID == tab.identity.pid { return "Controls · Chrome" }
        if foregroundPID == ProcessInfo.processInfo.processIdentifier { return "Controls · Sense control" }
        return "Controls · Focus Chrome or Sense control"
    }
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
                    Set([350, 500, 750, 1000, prefs.holdSendMilliseconds]).sorted().filter { $0 > 0 },
                    id: \.self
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
                HStack(spacing: 7) {
                    Text("Sense Control").font(.system(size: 21, weight: .bold, design: .rounded))
                    Text("PRO").font(.system(size: 10, weight: .bold)).tracking(0.8)
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                }
                Spacer()
                Picker("View", selection: $service.tab) {
                    Text("Overview").tag(0)
                    Text("Mapping").tag(1)
                    if isMeet { Text("Rebuttal").tag(3) }
                    Text("Settings").tag(2)
                }.labelsHidden().pickerStyle(.segmented).frame(width: isMeet ? 372 : 301)
                Spacer()
                Toggle(prefs.enabled ? "Enabled" : "Paused", isOn: $service.prefs.enabled)
                    .toggleStyle(.switch).controlSize(.small).font(.callout)
            }.padding(.horizontal, 24).frame(height: 62)
            Divider()
            Group {
                switch service.tab {
                case 0 where dashboard, 1 where dashboard:
                    DeviceDashboard(service: service, devices: service.inputs, microphone: service.microphone,
                        selected: $selectedInput, application: { applicationPicker },
                        controller: { overview }, mapping: { mapping })
                case 1: mapping
                case 2: preferences
                case 3 where isMeet:
                    RebuttalView(session: service.rebuttal, microphone: service.microphone,
                        enabled: prefs.enabled, link: service.meetLink, useTab: service.useMeetTab,
                        refresh: service.refreshMeet)
                default: overview
                }
            }.padding(.horizontal, 22).padding(.vertical, 18).frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 9) {
                Image(systemName: isMeet ? "video.fill" : "mic.fill").foregroundStyle(.secondary)
                Text(isMeet ? meetFocus : prefs.activityName).lineLimit(1).fixedSize()
                if !isMeet || !service.status.isEmpty {
                    Text("·").foregroundStyle(.secondary)
                    Text(service.status.isEmpty ? service.phase.rawValue : service.status)
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                }
                Spacer()
                if isVoice {
                    Text(prefs.voiceLanguage.shortName).foregroundStyle(.secondary)
                } else {
                    Button("Open " + prefs.launchName) { service.openSelectedApp() }
                        .buttonStyle(.link)
                }
                Divider().frame(height: 13)
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.plain).foregroundStyle(.secondary)
            }.font(.callout).padding(.horizontal, 26).frame(height: 43)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(width: dashboard ? 1084 : (isRebuttal ? 1024 : 798),
            height: dashboard ? 664 : (isRebuttal ? 694 : 548))
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(
            for: NSWorkspace.didActivateApplicationNotification)
        ) { notification in
            foregroundPID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                .processIdentifier
        }
        .onChange(of: service.tab) { _, _ in service.refreshMeet() }
        .onReceive(tick) { _ in
            if isMeet { service.refreshMeet() }
            if prefs.application == .chatGPT { service.refreshInputs() }
            if service.tab == 0 && connected { service.refreshBattery() }
            if NSApp.isActive && !busy {
                service.refresh()
                service.microphone.refresh()
            }
        }
        .sheet(item: $service.editing) { action in ShortcutEditor(service: service, action: action) }
        .onChange(of: prefs.application) { _, _ in
            query = ""
            showAppOptions = false
            if prefs.application == .chatGPT { service.refreshInputs(force: true) }
            service.refreshMeet()
        }
    }
    private var applicationPicker: some View {
        HStack(spacing: 8) {
            Text(dashboard ? "Profile" : "Application").font(.headline)
            Spacer()
            Picker("Application", selection: $service.prefs.application) {
                ForEach(ApplicationProfile.allCases) { app in
                    Text(app.name).tag(app)
                }
            }.labelsHidden().frame(width: dashboard ? 136 : 151)
            Button {
                showAppOptions.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
            }.buttonStyle(.plain)
                .help(prefs.application.name + " options")
                .accessibilityLabel(prefs.application.name + " options")
                .popover(isPresented: $showAppOptions) { applicationOptions }
        }
    }

    private var overview: some View {
        HStack(alignment: .top, spacing: 16) {
            Card {
                ControllerOverview(display: service.display, lightBar: service.lightBar, keys: service.keys, connected: connected)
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
                    if isMeet {
                        hint(.meetMic, "Mic")
                        Spacer()
                        hint(.meetCamera, "Camera")
                        Spacer()
                        hint(.meetHoldMic, "Talk")
                        Spacer()
                        hint(.meetHoldCamera, "Video")
                    } else if isVoice {
                        hint(.talk, "Dictate")
                        Spacer()
                        hint(.send, "Return")
                        Spacer()
                        if prefs[.up] == .up && prefs[.down] == .down
                            && prefs[.left] == .left && prefs[.right] == .right {
                            KeyCap(title: "D-pad")
                            Text("Arrows").font(.callout)
                        }
                    } else {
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
                }
                Text(isVoice ? "Hold to speak. Release to type in the focused field." : (isMeet ? meetHint : modelHint ?? steerHint))
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.9)
            }.frame(width: 407)
            VStack(spacing: 12) {
                Card {
                    if !dashboard { applicationPicker }
                    else { Label("Voice input", systemImage: "waveform").font(.headline) }
                    if isMeet {
                        HStack {
                            Image(systemName: "globe").foregroundStyle(.secondary)
                            Text(prefs.enabled ? service.meetLink.title : "Controls paused")
                                .font(.callout.weight(.medium)).lineLimit(1)
                            Spacer()
                            if service.meetLink.changed, let selected = service.meetLink.current {
                                Button("Use tab") { service.useMeetTab(selected.identity) }.controlSize(.small)
                            }
                        }
                        Text(prefs.enabled ? service.meetLink.guidance : "Enable controls to check Meet.")
                            .font(.callout).foregroundStyle(.secondary).lineLimit(2).fixedSize(
                                horizontal: false, vertical: true).frame(minHeight: 30, alignment: .topLeading)
                        HStack {
                            Button("Check tab") { service.checkMeetTab() }
                                .help("Check the selected meeting in Chrome without changing any controls.")
                            Button {
                                query = ""
                                service.tab = 1
                            } label: {
                                Label("Edit mapping", systemImage: "gamecontroller").frame(maxWidth: .infinity)
                            }
                        }
                    } else if isVoice {
                        VoiceOptions(language: $service.prefs.voiceLanguage)
                    } else {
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
                            Button {
                                service.rescan()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .buttonStyle(.plain).help("Scan ChatGPT shortcuts")
                            Button(voiceShortcut) { service.editing = .talk }.help(
                                "Edit the dictation shortcut")
                        }
                        Button {
                            query = "voice"
                            service.tab = 1
                        } label: {
                            Label("Find voice mapping", systemImage: "magnifyingglass").frame(
                                maxWidth: .infinity)
                        }.buttonStyle(.bordered).controlSize(.regular)
                    }
                }
                Card {
                    MicrophonePanel(check: service.microphone, busy: busy)
                }
                if dashboard {
                    Card {
                        HStack {
                            Label("Controller mapping", systemImage: "gamecontroller").font(.headline)
                            Spacer()
                            Button("Edit") { query = ""; service.tab = 1 }
                        }
                        Text(steerHint).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        steerSetting
                        Spacer(minLength: 0)
                    }
                } else {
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
                                ? "Enables controls for the selected app."
                                : "Allow Sense control to operate apps."
                        )
                        .font(.callout).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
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
                    TextField(
                        isMeet ? "Search buttons or Meet actions" : "Search buttons, actions or shortcuts",
                        text: $query
                    )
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
                Menu(prefs.application.name) {
                    Text(prefs.mappingName + (prefs.hasImportedMapping ? " · Imported" : " · Built in"))
                    Divider()
                    Button("Import JSON…") { service.importMapping() }
                    Button("Export JSON…") { service.exportMapping() }
                    Button("Use built-in profile") { service.useBuiltInMapping() }.disabled(
                        !prefs.hasImportedMapping)
                }.fixedSize()
                if prefs.application == .chatGPT { Button("Rescan ChatGPT") { service.rescan() } }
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
                            if prefs.application == .chatGPT && matchedKeys.contains(where: { prefs[$0] == .send || prefs[$0] == .steer }) {
                                steerSetting
                                Text(steerHint).font(.callout).foregroundStyle(.secondary)
                                Divider()
                            }
                            Text("Edit a mapping").font(.headline)
                            Text(
                                isVoice ? "Assign dictation, Return or an arrow key to any button." : isMeet
                                    ? "Choose an action for any button. Select the meeting tab in Chrome."
                                    : "Pick a new action from the menu or click its shortcut to change what Sense control sends to ChatGPT."
                            )
                            .font(.callout).foregroundStyle(.secondary).fixedSize(
                                horizontal: false, vertical: true)
                            Button("Show all buttons") { query = "" }
                        }
                    }
                }
                Text(
                    isVoice ? "Return and the arrow keys work just like the keyboard in the focused app." : isMeet
                        ? "Google Chrome · Mic and camera work in preview and in calls. Join is available in preview only."
                        : "Choose an action, then click its Mac shortcut to edit it. Changes save automatically."
                )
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
                            ForEach(prefs.application.actions) { item in
                                Text(
                                    item == .send && prefs.application == .chatGPT && prefs.holdSendMilliseconds > 0
                                        ? "Send / Steer" : item.name
                                )
                                .tag(item)
                            }
                        }.labelsHidden().frame(width: 152).accessibilityLabel(key.name)
                        Spacer(minLength: 0)
                        if isVoice {
                            Text(action == .talk ? "Apple Speech" : VoiceDestination.stroke(action).map { Shortcut($0).title } ?? "—")
                                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        } else if action == .modelLayer {
                            Button(service.keymap.shortcut(.effortPicker, prefs)?.title ?? "Set key") {
                                service.editing = .effortPicker
                            }.buttonStyle(.link).help("Edit the effort panel shortcut")
                        } else if action.usesShortcut {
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
                if showSteer && prefs.application == .chatGPT { steerSetting }
                if showSteer && isMeet {
                    Label("Preview and in-call controls", systemImage: "video")
                        .font(.callout).foregroundStyle(.secondary).frame(height: 26)
                }
            }
        }
    }
    private func detail(_ action: PadAction) -> String {
        switch action {
        case .pointer: return "Sticks"
        case .click: return "Mouse"
        case .open: return "Hold 0.8 s"
        case .meetJoin: return "Hold 1 s"
        case .meetCheck: return "Meet audio"
        case .meetMic, .meetCamera, .meetHoldMic, .meetHoldCamera:
            return (action.temporary ? "Hold · " : "Tap · ") + (action.meetDevice?.shortcut.title ?? "")
        default: return "—"
        }
    }
    private var meetHint: String {
        var items = [String]()
        if let check = prefs.key(.meetCheck) { items.append("\(check) Check mic") }
        if let join = prefs.key(.meetJoin) { items.append("Hold \(join) 1 s to join in preview") }
        return items.joined(separator: "  ·  ")
    }
    private var joinHint: String {
        guard let join = prefs.key(.meetJoin) else { return "Assign Join meeting in Mapping to use it." }
        return "Hold \(join) for 1 second to join or ask to join."
    }
    private var modelHint: String? {
        guard let key = prefs.key(.modelLayer) else { return nil }
        return "\(key) · Left stick / ←→ Effort · ↑ Models · × Confirm"
    }

    private var applicationOptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(prefs.application.name + " options").font(.headline)
            if isVoice {
                Text("Focus a text field or terminal. Hold the dictate button until you finish speaking. Changing focus cancels dictation.")
                Text("Review the text before pressing Send. It presses Return, which can run a command in a terminal.")
                Button("Edit mapping") {
                    showAppOptions = false
                    query = ""
                    service.tab = 1
                }
            } else if isMeet {
                Label("Google Chrome · Preview & in call", systemImage: "video")
                Text(
                    "Keep either Chrome or Sense control in front. Meet uses ⌘D and ⌘E when focused. With this panel in front, the app presses the selected room’s controls directly."
                )
                Text(
                    "Check mic uses Meet’s preview or opens its audio settings in a call. Test mic checks the Mac default input separately."
                )
                Text(joinHint)
                Button("Edit Meet mapping") {
                    showAppOptions = false
                    query = ""
                    service.tab = 1
                }
            } else {
                Toggle(
                    "Bring ChatGPT forward from other apps",
                    isOn: Binding(get: { prefs.canSummon }, set: { service.prefs.summonForDictation = $0 }))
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
                    Button(service.keymap.shortcut(.send, prefs)?.title ?? "Set key") {
                        showAppOptions = false
                        service.editing = .send
                    }
                }
                steerSetting
                Text("Use the Steer button for queued messages. You can also enable a long press on Send.")
                    .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                Toggle("Require a focused text field", isOn: $service.prefs.checkFocus)
                Text(
                    "Send uses the active question card first. Otherwise it focuses the ChatGPT message field."
                )
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }.fixedSize(horizontal: false, vertical: true).padding(18).frame(width: 352)
    }

    private var preferences: some View {
        VStack(spacing: 14) {
            GeneralSettings(updates: updates)
            HStack(alignment: .top, spacing: 16) {
                Card {
                    HStack {
                        Label("Controller", systemImage: "gamecontroller").font(.headline)
                        Spacer()
                        Button("Bluetooth settings") { Service.settings("com.apple.BluetoothSettings") }
                    }
                    HStack {
                        Toggle("Enable input mappings", isOn: $service.prefs.enabled)
                        Spacer()
                        LightBarButton(lightBar: service.lightBar)
                    }
                    Text("Pause all profiles while gaming. Overview still shows button activity.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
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
                VStack(spacing: 14) {
                    Card {
                        Label("Sound input", systemImage: "mic").font(.headline)
                        Text("Test mic checks the default input for five seconds without saving audio.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("Audio input") { Service.settings("com.apple.Sound-Settings.extension") }
                            Button("Microphone access") {
                                Service.settings("com.apple.preference.security?Privacy_Microphone")
                            }
                        }
                    }
                    Card {
                        Label("Accessibility", systemImage: "accessibility").font(.headline)
                        Text("Allow Sense control to operate the selected app.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("Open Settings") { service.openAccessibility() }
                            Spacer()
                            if service.access {
                                Label("Allowed", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(Color.connected).font(.callout)
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}
