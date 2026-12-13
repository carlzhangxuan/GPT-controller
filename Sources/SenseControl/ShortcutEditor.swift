import SwiftUI

struct ShortcutEditor: View {
    @ObservedObject var service: Service
    let action: PadAction
    @State private var code: CGKeyCode
    @State private var modifiers: CGEventFlags
    @State private var recording = false
    @State private var monitor: Any?
    @State private var error = ""

    init(service: Service, action: PadAction) {
        self.service = service
        self.action = action
        let initial =
            (service.keymap.shortcut(action, service.prefs) ?? ChatKeymap().shortcut(action, Preferences()))?
            .stroke ?? MappingProfile.builtIn.shortcut(.talk)!.stroke
        _code = State(initialValue: initial.code)
        _modifiers = State(initialValue: initial.modifiers)
    }
    private var value: Shortcut { Shortcut(KeyStroke(Int(code), modifiers)) }
    private var invalid: Bool {
        if !value.valid(for: action) { return true }
        if action == .talk && value == service.keymap.shortcut(.send, service.prefs) { return true }
        if action == .send && value == service.keymap.shortcut(.talk, service.prefs) { return true }
        if action.isPicker {
            let others: [PadAction] = [
                .send, .talk, .cancel, action == .modelPicker ? .effortPicker : .modelPicker,
            ]
            if others.contains(where: { service.keymap.shortcut($0, service.prefs) == value }) { return true }
        }
        return false
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(action == .talk ? "ChatGPT dictation shortcut" : action.name + " shortcut").font(
                .title2.bold())
            Text(
                action == .talk
                    ? "Match the shortcut for “Toggle composer inline dictation” in ChatGPT. Press and release both use this shortcut. Never choose a command that sends a message."
                    : "This changes the Mac shortcut for every controller button assigned to this action. ChatGPT settings stay unchanged."
            )
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(recording ? "Press a shortcut…" : value.title).font(
                    .system(size: 20, weight: .medium, design: .rounded)
                )
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                Button(recording ? "Stop" : "Record shortcut") { recording ? stop() : record() }
            }
            HStack {
                ForEach(["⌃", "⌥", "⇧", "⌘"], id: \.self) { symbol in
                    let flag: CGEventFlags = [
                        "⌃": .maskControl, "⌥": .maskAlternate, "⇧": .maskShift, "⌘": .maskCommand,
                    ][symbol]!
                    Toggle(
                        symbol,
                        isOn: Binding(
                            get: { modifiers.contains(flag) },
                            set: { active in
                                if active { modifiers.insert(flag) } else { modifiers.remove(flag) }
                            })
                    ).toggleStyle(.button)
                }
                Picker("Key", selection: $code) {
                    ForEach(
                        Shortcut.names.keys.sorted { Shortcut.names[$0]! < Shortcut.names[$1]! }, id: \.self
                    ) { key in
                        Text(Shortcut.names[key]!).tag(key)
                    }
                }.frame(width: 147)
            }.disabled(recording)
            if invalid || !error.isEmpty {
                Text(
                    invalid
                        ? "Choose a distinct shortcut with a modifier or function key. Return and Esc are reserved."
                        : error
                )
                .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Button("Use automatic") { apply(nil) }
                Spacer()
                Button("Cancel") {
                    stop()
                    service.editing = nil
                }.keyboardShortcut(.cancelAction)
                Button("Save") { apply(value) }.keyboardShortcut(.defaultAction).disabled(
                    recording || invalid)
            }
        }.padding(24).frame(width: 460).onDisappear { stop() }
    }
    private func apply(_ shortcut: Shortcut?) {
        stop()
        service.prefs.setShortcut(shortcut, for: action)
        service.status = ""
        service.editing = nil
    }
    // Only listen to this app's own key events while its explicit recording sheet is active.
    private func record() {
        recording = true
        error = ""
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard !event.isARepeat else { return nil }
            if Shortcut.names[event.keyCode] != nil {
                code = event.keyCode
                modifiers = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
                    .intersection([.maskCommand, .maskControl, .maskShift, .maskAlternate])
            } else {
                error = "Choose a supported key from the list."
            }
            stop()
            return nil
        }
    }
    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }
}
