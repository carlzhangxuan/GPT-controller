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
                        Label("Set up General Input", systemImage: "mic").frame(maxWidth: .infinity)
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
    private var prefs: Preferences { service.prefs }
    private var connected: Bool { service.controller != nil }
    private var busy: Bool { service.phase != .idle }
    @State private var foregroundPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
    @State private var query = ""
    @State private var showAppOptions = false
    @State private var selectedInput: InputKind?
    private var dashboard: Bool { (0...1).contains(service.tab) }
    @State private var settingsSection: SettingsSection = .general
    private func openSettings(_ section: SettingsSection) {
        settingsSection = section
        service.tab = 2
    }
    private let panelSize: CGSize = {
        let available = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1240, height: 800)
        return CGSize(width: min(1240, max(1084, available.width - 32)),
                      height: min(756, max(664, available.height - 58)))
    }()
    private var isMeet: Bool { prefs.application == .googleMeet }
    private var isVoice: Bool { prefs.application == .voiceInput }
    private var isMusic: Bool { prefs.application == .appleMusic }
    private var musicFocus: String {
        service.musicFrontmost ? "Music is in front" : "Bring Music to the front for playback controls."
    }
    private var meetFocus: String {
        guard prefs.enabled else { return "Controls paused" }
        guard let tab = service.meetLink.current else { return "Controls · Select Meet in Chrome" }
        if service.meetLink.changed { return "Controls · Confirm tab" }
        if tab.stage == .unavailable { return "Controls · Check Meet tab" }
        if foregroundPID == tab.identity.pid { return "Controls · Chrome" }
        if !connected { return "Controls · Focus the linked Meet tab" }
        if foregroundPID == ProcessInfo.processInfo.processIdentifier { return "Controller · Sense control" }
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
                Picker("Profile", selection: $service.prefs.controlSelection) {
                    ForEach(ControlSelection.allCases) { option in
                        Text(option.name).tag(option)
                    }
                }.frame(width: 190).disabled(service.editing != nil)
            }.overlay {
                Picker("View", selection: $service.tab) {
                    Text("Overview").tag(0)
                    if prefs.enabled { Text("Mapping").tag(1) }
                    if prefs.enabled && isMeet { Text("Rebuttal").tag(3) }
                    Text("Global Settings").tag(2)
                }.labelsHidden().pickerStyle(.segmented).frame(width: isMeet ? 401 : 325)
            }.padding(.horizontal, 24).frame(height: 62)
            Divider()
            Group {
                switch service.tab {
                case 2:
                    GlobalSettings(service: service, devices: service.inputs, updates: updates, section: $settingsSection)
                case _ where !prefs.enabled:
                    ContentUnavailableView {
                        Label("Sense Control is off", systemImage: "power")
                    } description: {
                        Text("Your devices use their usual controls. Your mappings and light preferences are saved.")
                    } actions: {
                        Button("Resume " + prefs.application.name) { service.prefs.enabled = true }
                            .buttonStyle(.borderedProminent)
                    }
                case 3 where isMeet:
                    RebuttalView(session: service.rebuttal, microphone: service.microphone,
                        enabled: prefs.enabled, link: service.meetLink, useTab: service.useMeetTab,
                        refresh: service.refreshMeet)
                default:
                    DeviceDashboard(service: service, devices: service.inputs, microphone: service.microphone,
                        selected: $selectedInput, settings: openSettings, application: { applicationPicker },
                        controller: { overview }, mapping: { mapping })
                        .id(prefs.application)
                }
            }.padding(.horizontal, 22).padding(.vertical, 18).frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 9) {
                if !prefs.enabled {
                    Label("Off", systemImage: "power").foregroundStyle(.secondary)
                    Spacer()
                } else if service.tab == 2 {
                    Label("Applies to all profiles", systemImage: "gearshape").foregroundStyle(.secondary)
                    Spacer()
                } else {
                    Image(systemName: isMusic ? "music.note" : isMeet ? "video.fill" : "mic.fill")
                        .foregroundStyle(.secondary)
                    Text(isMeet ? meetFocus : prefs.activityName).lineLimit(1).fixedSize()
                    if !isMeet || !service.status.isEmpty {
                        Text("·").foregroundStyle(.secondary)
                        Text(service.status.isEmpty ? (isMusic ? musicFocus : service.phase.rawValue) : service.status)
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    }
                    Spacer()
                    if isVoice && dashboard {
                        Button(prefs.voiceLanguage.shortName) { showAppOptions.toggle() }
                            .buttonStyle(.link).help("Choose a language or set up Apple Speech.")
                    } else if isVoice {
                        Text(prefs.voiceLanguage.shortName).foregroundStyle(.secondary)
                    } else {
                        if isMeet && dashboard {
                            Button("Meet controls") { showAppOptions.toggle() }
                                .buttonStyle(.link).help("Check the linked Meet tab in Chrome.")
                            Divider().frame(height: 13)
                        }
                        Button("Open " + prefs.launchName) { service.openSelectedApp() }
                            .buttonStyle(.link)
                    }
                    Divider().frame(height: 13)
                }
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.plain).foregroundStyle(.secondary)
            }.font(.callout).padding(.horizontal, 26).frame(height: 43)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(width: panelSize.width, height: panelSize.height)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(
            for: NSWorkspace.didActivateApplicationNotification)
        ) { notification in
            foregroundPID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                .processIdentifier
        }
        .onChange(of: service.tab) { _, _ in service.refreshMeet() }
        .sheet(item: $service.editing) { action in ShortcutEditor(service: service, action: action) }
        .onChange(of: prefs.controlSelection) { _, _ in
            query = ""
            showAppOptions = false
            service.refreshInputs(force: true)
            service.refreshMeet()
        }
    }
    private var applicationPicker: some View {
        Button {
            showAppOptions.toggle()
        } label: {
            HStack {
                Text(prefs.application.name + " options").font(.headline)
                Spacer()
                Image(systemName: "slider.horizontal.3").foregroundStyle(Color.accentColor)
            }.frame(height: 26).contentShape(Rectangle())
        }.buttonStyle(.plain).popover(isPresented: $showAppOptions) { applicationOptions }
    }

    private var overview: some View {
        HStack(alignment: .top, spacing: 16) {
            Card {
                ControllerOverview(display: service.display, lightBar: service.lightBar, keys: service.keys, connected: connected) { openSettings(.controller) }
                HStack(spacing: 8) {
                    if let key = service.lastKey {
                        KeyCap(title: key.name, active: service.keys.contains(key))
                        Text(prefs.application.actionTitle(prefs[key])).fontWeight(.medium)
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
                    if isMusic {
                        hint(.musicPrevious, "Previous")
                        Spacer()
                        hint(.musicPlayPause, "Play / Pause")
                        Spacer()
                        hint(.musicNext, "Next")
                    } else if isMeet {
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
                Text(controllerHint)
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.9)
            }.frame(width: panelSize.width * 0.39)
            VStack(spacing: 12) {
                Card {
                    if isMusic {
                        musicControls
                    } else if isMeet {
                        Label("Google Meet", systemImage: "video").font(.headline)
                        meetTabControls
                    } else if isVoice {
                        Label("General Input", systemImage: "waveform").font(.headline)
                        VoiceOptions(language: $service.prefs.voiceLanguage)
                    } else {
                        Label("Dictation", systemImage: "waveform").font(.headline)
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
                if !isMusic {
                    Card {
                        HStack {
                            Label("Mac default input", systemImage: "mic").font(.headline)
                            Spacer()
                            Button("Microphone") { selectedInput = .microphone }
                                .disabled(service.microphone.input == nil)
                        }
                        Text(service.microphone.input?.name ?? "No microphone connected").foregroundStyle(.secondary)
                    }
                }
                Card {
                    HStack {
                        Label("Controller mapping", systemImage: "gamecontroller").font(.headline)
                        Spacer()
                        Button("Edit") { query = ""; service.tab = 1 }
                    }
                    if isMusic {
                        musicMappingSummary
                    } else if isMeet {
                        Text("With the linked tab in front, use ⌘D for the mic and ⌘E for the camera. The controller also works with Sense control in front.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else if isVoice {
                        Text("Return works across apps. In a terminal, it can run a command. Check the text first.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(steerHint).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !isMusic { Spacer(minLength: 0) }
                }
            }
        }
    }
    private var controllerHint: String {
        switch prefs.application {
        case .appleMusic:
            guard let key = prefs.key(.musicOpen) else { return musicFocus }
            return "Press \(key) to bring Music to the front."
        case .googleMeet: return meetHint
        case .voiceInput: return "Hold to speak. Release to type in the focused field."
        case .chatGPT: return modelHint ?? steerHint
        }
    }

    @ViewBuilder private var musicControls: some View {
        HStack {
            Label("Apple Music", systemImage: "music.note").font(.headline)
            Spacer()
            Button("Open Music") {
                showAppOptions = false
                service.openSelectedApp()
            }
        }
        Label(musicFocus, systemImage: service.musicFrontmost ? "checkmark.circle.fill" : "macwindow")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Text("Volume controls adjust Music only. Your Mac’s output volume stays the same.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var musicMappingSummary: some View {
        let assigned = PadKey.allCases.filter { prefs[$0] != .none }
        if assigned.isEmpty {
            Text("Choose Edit to assign playback controls.").font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        } else {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(assigned) { key in
                        let action = prefs[key]
                        HStack(spacing: 6) {
                            KeyCap(title: key.name, active: service.keys.contains(key))
                                .frame(width: 68, alignment: .leading)
                            Text(action.name).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(action.musicShortcut?.title ?? "App")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }.padding(.trailing, 8)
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
                            Text(mappingInstructions)
                            .font(.callout).foregroundStyle(.secondary).fixedSize(
                                horizontal: false, vertical: true)
                            Button("Show all buttons") { query = "" }
                        }
                    }
                }
                Text(mappingHint)
                .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
    private var mappingInstructions: String {
        switch prefs.application {
        case .appleMusic: return "Choose a Music action for any button. Its native shortcut appears on the right."
        case .voiceInput: return "Assign dictation, Return or an arrow key to any button."
        case .googleMeet: return "Choose an action for any button. Select the meeting tab in Chrome."
        case .chatGPT:
            return "Pick a new action from the menu or click its shortcut to change what Sense control sends to ChatGPT."
        }
    }

    private var mappingHint: String {
        switch prefs.application {
        case .appleMusic: return "Open Music works from any app. Other controls apply only when Music is in front."
        case .voiceInput: return "Return and the arrow keys work just like the keyboard in the focused app."
        case .googleMeet:
            return "Google Chrome · Mic and camera work in preview and in calls. Join is available in preview only."
        case .chatGPT: return "Choose an action, then click its Mac shortcut to edit it. Changes save automatically."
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
                                        ? "Send / Steer" : prefs.application.actionTitle(item)
                                )
                                .tag(item)
                            }
                        }.labelsHidden().frame(width: 152).accessibilityLabel(key.name)
                        Spacer(minLength: 0)
                        if isMusic {
                            Text(action.musicShortcut?.title ?? (action == .musicOpen ? "App" : "—"))
                                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        } else if isVoice {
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

    @ViewBuilder private var meetTabControls: some View {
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
        Button("Check tab") { service.checkMeetTab() }
            .help("Check the selected meeting in Chrome without changing any controls.")
    }

    private var applicationOptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !isMusic { Text(prefs.application.name + " options").font(.headline) }
            if isMusic {
                musicControls
                Divider()
                Text("Use Control + Option with a mapped key. Choose Keyboard or Mouse to adjust each device’s controls.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Edit mapping") {
                    showAppOptions = false
                    query = ""
                    service.tab = 1
                }
            } else if isVoice {
                VoiceOptions(language: $service.prefs.voiceLanguage)
                Text("Hold to dictate in the focused app. Changing focus cancels dictation.")
                Text("Review the text before pressing Return. It can run a command in a terminal.")
                Button("Edit mapping") {
                    showAppOptions = false
                    query = ""
                    service.tab = 1
                }
            } else if isMeet {
                meetTabControls
                Divider()
                Text(
                    "Use the controller with Chrome or Sense control in front. Keyboard and mouse mappings work only when the linked Meet tab is in front."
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

}
