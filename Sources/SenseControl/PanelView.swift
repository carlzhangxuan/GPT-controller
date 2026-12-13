import AVFoundation
import Speech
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
    private var p: Permissions { service.permissions }
    private var voiceOK: Bool {
        p.ready && service.microphone != nil && (!prefs.offline || service.localSupported)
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
                Text(service.microphone ?? "No microphone").lineLimit(1).truncationMode(.middle)
                Text("·").foregroundStyle(.secondary)
                Text(prefs.offline ? "On-device only" : "Online recognition allowed").foregroundStyle(.secondary)
                Spacer()
                Button("Open " + Preferences.appName(prefs.openApp)) { service.openGPT() }
                    .buttonStyle(.link)
                Divider().frame(height: 13)
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.plain).foregroundStyle(.secondary)
            }.font(.callout).padding(.horizontal, 26).frame(height: 43)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(width: 798, height: 548)
        .onReceive(tick) { _ in if NSApp.isActive && !busy { service.refresh() } }
        .onChange(of: service.prefs.language) { _, _ in service.refresh() }
        .onChange(of: service.tab) { _, _ in service.stopPreview() }
    }
    private var overview: some View {
        HStack(alignment: .top, spacing: 16) {
            Card {
                HStack {
                    Text("DualSense").font(.system(size: 18, weight: .semibold, design: .rounded))
                    Circle().fill(connected ? Color.connected : .secondary).frame(width: 7, height: 7)
                    Text(connected ? "Connected" : "Disconnected").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Bluetooth") { Permissions.settings("com.apple.BluetoothSettings") }.buttonStyle(.link)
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
                    hint(.talk, "Hold to talk")
                    Spacer()
                    hint(.send, "Send")
                    Spacer()
                    hint(.cancel, "Cancel")
                }
                Text("In ChatGPT, release to insert text. Review it before sending.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.9)
            }.frame(width: 407)
            VStack(spacing: 14) {
                Card {
                    HStack {
                        Text("Permissions").font(.headline)
                        Spacer()
                        Text("\([p.mic == .authorized,p.speech == .authorized,p.access].filter{$0}.count) / 3")
                            .font(.system(.callout, design: .rounded)).foregroundStyle(.secondary)
                    }
                    permission(0, "mic", "Microphone", p.mic == .authorized, p.mic == .notDetermined)
                    permission(
                        1, "waveform", "Speech Recognition", p.speech == .authorized, p.speech == .notDetermined)
                    permission(2, "accessibility", "Accessibility", p.access, false)
                    Text("Accessibility allows pasting, key presses and pointer control.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Card {
                    HStack {
                        Text("Mic test").font(.headline)
                        Text(prefs.language).foregroundStyle(.secondary).font(.callout)
                        Spacer()
                        if !service.preview.isEmpty && !busy {
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(service.preview, forType: .string)
                            }.buttonStyle(.link)
                            Button("Clear") { service.preview = "" }.buttonStyle(.link)
                        }
                    }
                    ScrollView {
                        Text(service.preview.isEmpty ? testHint : service.preview)
                            .font(.system(size: 13)).lineSpacing(4).textSelection(.enabled)
                            .foregroundStyle(service.preview.isEmpty ? .secondary : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: .infinity)
                    Button {
                        service.testVoice()
                    } label: {
                        Label(
                            busy
                                ? (service.phase == .finishing ? "Transcribing" : "Stop mic test")
                                : "Start mic test",
                            systemImage: busy ? "stop.fill" : "mic.fill"
                        )
                        .frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(!voiceOK || service.phase == .finishing)
                }
            }
        }
    }
    private var testHint: String {
        if !p.ready {
            return "Allow Microphone and Speech Recognition to try dictation here. Nothing will be sent."
        }
        if service.microphone == nil { return "Select a microphone in Sound settings." }
        if prefs.offline && !service.localSupported {
            return "On-device speech is unavailable. Check your dictation language in Settings."
        }
        if !service.status.isEmpty {
            return service.status
        }
        if connected, prefs.enabled, let key = prefs.key(.talk) {
            return
                "Hold \(key) to talk, then release to preview. You can also use the button below. Nothing is sent to ChatGPT."
        }
        return "Start the test, speak, then click again to stop. Nothing will be sent to ChatGPT."
    }
    private func hint(_ action: PadAction, _ message: String) -> some View {
        HStack(spacing: 6) {
            KeyCap(title: prefs.key(action) ?? "—")
            Text(message).font(.callout)
        }
    }
    private func permission(_ i: Int, _ icon: String, _ title: String, _ ok: Bool, _ ask: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 18)
            Text(title)
            Spacer()
            if ok {
                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(Color.connected).font(
                    .callout)
            } else {
                Button(ask ? "Allow" : "Open Settings") { service.request(i) }.controlSize(.regular)
            }
        }.frame(height: 24)
    }
    private var mapping: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(prefs.bindings.isEmpty ? "GPT defaults" : "Custom mapping").font(.headline)
                Text("Changes save automatically").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Restore defaults") { service.prefs.bindings = [:] }.disabled(prefs.bindings.isEmpty)
            }
            HStack(alignment: .top, spacing: 16) {
                bindingList(Array(PadKey.allCases.prefix(9)))
                VStack(alignment: .leading, spacing: 12) {
                    bindingList(Array(PadKey.allCases.dropFirst(9)))
                    Text("Hold the open button for 0.8 s from any app.")
                        .font(.callout).foregroundStyle(.secondary).padding(.leading, 4)
                }
            }
            Text("Hold the pointer button to move with the left stick, scroll with the right stick or click.")
                .font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }
    private func bindingList(_ keys: [PadKey]) -> some View {
        Card {
            VStack(spacing: 8) {
                ForEach(keys) { key in
                    HStack {
                        KeyCap(title: key.name, active: service.keys.contains(key))
                        Spacer()
                        Picker(
                            key.name,
                            selection: Binding(get: { service.prefs[key] }, set: { service.prefs[key] = $0 })
                        ) {
                            ForEach(PadAction.allCases) { item in Text(item.name).tag(item) }
                        }.labelsHidden().frame(width: 202).accessibilityLabel(key.name)
                    }.frame(height: 26)
                }
            }
        }
    }
    private var preferences: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 14) {
                Card {
                    Text("Speech Recognition").font(.headline)
                    Picker("Language", selection: $service.prefs.language) {
                        ForEach(Dictation.languages, id: \.self) { language in
                            Text(Dictation.displayName(language)).tag(language)
                        }
                    }
                    Toggle("On-device recognition only", isOn: $service.prefs.offline)
                    Text(
                        prefs.offline
                            ? (service.localSupported
                                ? "Available offline on this Mac."
                                : "Offline speech unavailable. Check Dictation settings.")
                            : "Apple may process audio on its servers."
                    )
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Audio input") { Permissions.settings("com.apple.Sound-Settings.extension") }
                        Button("Dictation") { Permissions.settings("com.apple.Keyboard-Settings.extension") }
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
                    ForEach(Preferences.apps, id: \.self) { app in Text(Preferences.appName(app)).tag(app) }
                }
                Toggle("Enable both ChatGPT apps", isOn: $service.prefs.allowBoth)
                Text("Turn this off to use only the selected app. Switching apps cancels dictation.")
                    .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                Divider()
                Picker("Send key", selection: $service.prefs.sendKey) {
                    ForEach(SendKey.allCases, id: \.self) { key in Text(key.rawValue).tag(key) }
                }
                Toggle("Require a focused text field", isOn: $service.prefs.checkFocus)
                Text(
                    "If ChatGPT misses a focused field, you can turn this off. Check the cursor before you dictate or send."
                )
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                Divider()
                Text(
                    "Dictation uses the local clipboard briefly and restores it after pasting. Each recording lasts up to 55 seconds."
                )
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
