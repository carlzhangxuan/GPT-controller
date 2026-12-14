import SwiftUI
import UniformTypeIdentifiers

struct GeneralActionEditor: View {
    private enum Mode: String, CaseIterable {
        case library = "Actions", shortcut = "Shortcut", sequence = "Sequence", app = "Open App", script = "Script"
    }

    // An unfinished step has no key. Saving a new mapping always requires a choice.
    private struct Draft {
        var code: CGKeyCode?
        var modifiers: CGEventFlags
        var delayMS: Int

        init(_ shortcut: Shortcut? = nil, delayMS: Int = 0) {
            code = shortcut?.code
            modifiers = shortcut?.stroke.modifiers ?? []
            self.delayMS = delayMS
        }
        var shortcut: Shortcut? { code.map { Shortcut(KeyStroke(Int($0), modifiers)) } }
    }

    @Environment(\.dismiss) private var dismiss
    private let inputName: String
    private let desktop: Bool
    let save: (GeneralChoice) -> Void
    @State private var choice: GeneralChoice?
    @State private var mode: Mode = .shortcut
    @State private var steps = [Draft()]
    @State private var selected = 0
    @State private var application: String?
    @State private var script: GeneralScript?
    @State private var trusted = false
    @State private var monitor: Any?
    @State private var error = ""
    @State private var preview = false

    init(source: ChatInput, initial: GeneralAction?, standard: PadAction, inputName: String? = nil,
        save: @escaping (GeneralChoice) -> Void) {
        desktop = source.padKey == nil
        self.inputName = inputName ?? source.name
        self.save = save
        switch initial {
        case .none, .preset:
            _mode = State(initialValue: .library)
            _choice = State(initialValue: initial.map(GeneralChoice.custom) ?? .standard(standard))
            _steps = State(initialValue: [Draft(initial?.shortcuts.first)])
        case .sequence(let items) where !items.isEmpty:
            _mode = State(initialValue: .sequence)
            _steps = State(initialValue: items.map { Draft($0.shortcut, delayMS: $0.delayMS) })
        case .application(let path):
            _mode = State(initialValue: .app)
            _application = State(initialValue: path)
        case .script(let script):
            _mode = State(initialValue: .script)
            _script = State(initialValue: script)
        default:
            _steps = State(initialValue: [Draft(initial?.shortcuts.first)])
        }
    }

    private var index: Int { mode == .sequence ? min(selected, steps.count - 1) : 0 }
    // SwiftUI can read the old controls after a move or deletion. Resolve the
    // selected step on each access instead of retaining a stale array index.
    private var current: Binding<Draft> {
        Binding(get: { steps[index] }, set: { steps[index] = $0 })
    }
    private var recording: Bool { monitor != nil }
    private var action: GeneralAction? {
        switch mode {
        case .library: return nil
        case .shortcut: return steps[0].shortcut.map(GeneralAction.shortcut)
        case .sequence:
            let sequence = steps.compactMap { draft in
                draft.shortcut.map { GeneralStep(shortcut: $0, delayMS: draft.delayMS) }
            }
            return sequence.count == steps.count ? .sequence(sequence) : nil
        case .app: return application.map(GeneralAction.application)
        case .script: return trusted ? script.map(GeneralAction.script) : nil
        }
    }

    private var previewSteps: [GeneralStep] {
        if mode != .library { return action?.steps ?? [] }
        switch choice {
        case .custom(let item): return item.steps
        case .standard(let item):
            if let key = VoiceDestination.stroke(item) { return [.init(shortcut: Shortcut(key), delayMS: 0)] }
            return []
        case nil: return []
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Map \(inputName)").font(.title2.bold())
                Spacer()
                Text("General Input").foregroundStyle(.secondary)
            }
            Picker("Action", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented)
            switch mode {
            case .library: GeneralLibrary(choice: $choice, desktop: desktop)
            case .shortcut, .sequence:
                if mode == .sequence {
                    sequenceList.disabled(recording)
                } else {
                    Spacer(minLength: 0)
                    Text(recording ? "Press a shortcut…" : steps[0].shortcut?.title ?? "Choose a key")
                        .font(.system(size: 24, weight: .medium, design: .rounded))
                        .frame(maxWidth: .infinity, minHeight: 78)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                }
                keyControls
            case .app, .script: fileControls
            }
            Spacer(minLength: 0)
            if !error.isEmpty {
                Text(error).font(.callout).foregroundStyle(.orange).lineLimit(2).help(error)
            }
            Divider()
            HStack {
                if !previewSteps.isEmpty {
                    Button("Preview", systemImage: "play.circle") { preview = true }
                        .disabled(recording)
                        .popover(isPresented: $preview) {
                            VStack(alignment: .leading, spacing: 14) {
                                Label("Preview only · No keys sent", systemImage: "shield.lefthalf.filled")
                                    .foregroundStyle(.secondary)
                                if !previewSteps.isEmpty { GeneralTestView.Playback(steps: previewSteps) }
                            }.padding(18).frame(width: 444, height: 224)
                        }
                }
                Spacer()
                Button("Cancel") { stop(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: commit)
                    .buttonStyle(.borderedProminent).disabled(recording || (mode == .library ? choice == nil : action?.isValid != true))
            }
        }
        .padding(22).frame(width: 600, height: 486)
        .onChange(of: mode) { _, _ in stop(); error = "" }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
        .onDisappear { stop() }
    }

    private func commit() {
        guard !recording else { return }
        if mode == .library {
            if let choice { save(choice); dismiss() }
            return
        }
        guard let action, action.isValid else { return }
        if case let .script(selected) = action {
            do {
                let file = try GeneralScript.select(URL(fileURLWithPath: selected.path))
                guard selected == file else { throw GeneralScript.Failure.changed }
            } catch let failure {
                trusted = false
                self.error = failure.localizedDescription
                return
            }
        }
        save(.custom(action))
        dismiss()
    }

    private var sequenceList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Steps · \(steps.count) of 12").font(.headline)
                Spacer()
                Menu("Load example") {
                    ForEach(GeneralTemplate.allCases) { template in
                        Button(template.rawValue) {
                            steps = template.steps.map { Draft($0.shortcut, delayMS: $0.delayMS) }
                            selected = 0
                        }
                    }
                }.fixedSize().help("Replace the draft steps with an editable example")
                Button {
                    steps.append(Draft(delayMS: 100))
                    selected = steps.count - 1
                } label: { Label("Add step", systemImage: "plus") }.disabled(steps.count >= 12)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(steps.indices, id: \.self) { row in stepRow(row).id(row) }
                    }.padding(5)
                }
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                .onChange(of: selected) { _, row in proxy.scrollTo(row) }
            }
            HStack {
                Text("Step \(index + 1)").fontWeight(.medium)
                Spacer()
                Stepper(value: current.delayMS, in: 0...2000, step: 50) {
                    Text("Wait before key · \(steps[index].delayMS) ms").monospacedDigit()
                }.fixedSize()
            }
        }
    }

    private func stepRow(_ row: Int) -> some View {
        HStack(spacing: 12) {
            Button {
                selected = row
            } label: {
                HStack {
                    Text("\(row + 1)").monospacedDigit().foregroundStyle(.secondary).frame(width: 22)
                    Text(steps[row].shortcut?.title ?? "Choose a key").fontWeight(.medium)
                    Spacer()
                    Text("\(steps[row].delayMS) ms").monospacedDigit().foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button("Move up", systemImage: "chevron.up") {
                steps.swapAt(row, row - 1)
                selected = row - 1
            }.disabled(row == 0)
            Button("Move down", systemImage: "chevron.down") {
                steps.swapAt(row, row + 1)
                selected = row + 1
            }.disabled(row + 1 == steps.count)
            Button("Remove step", systemImage: "minus.circle") {
                steps.remove(at: row)
                selected = min(row, steps.count - 1)
            }.disabled(steps.count == 1)
        }
        .labelStyle(.iconOnly).buttonStyle(.borderless)
        .padding(.horizontal, 10).frame(height: 30)
        .background(Color.accentColor.opacity(row == selected ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 6))
    }

    private var keyControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Group {
                    modifier("⌃", "Control", .maskControl)
                    modifier("⌥", "Option", .maskAlternate)
                    modifier("⇧", "Shift", .maskShift)
                    modifier("⌘", "Command", .maskCommand)
                    Picker("Key", selection: current.code) {
                        Text("Choose key").tag(CGKeyCode?.none)
                        ForEach(DesktopTrigger.generalKeyCodes, id: \.self) { code in
                            Text(Shortcut.generalNames[code] ?? "").tag(Optional(code))
                        }
                    }.labelsHidden().frame(width: 132)
                }.disabled(recording)
                Spacer()
                Button(recording ? "Stop recording" : "Record shortcut") { recording ? stop() : record() }
            }
            Text(recording ? "Press the keys now. Use Esc to stop recording."
                 : "Choose modifiers and a key, or record a shortcut. Use the picker for system shortcuts.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func modifier(_ symbol: String, _ name: String, _ flag: CGEventFlags) -> some View {
        Toggle(isOn: Binding(
            get: { steps[index].modifiers.contains(flag) },
            set: { on in
                if on { steps[index].modifiers.insert(flag) } else { steps[index].modifiers.remove(flag) }
            }
        )) { Text(symbol).frame(width: 18) }
        .toggleStyle(.button).accessibilityLabel(name).help(name)
    }

    private func record() {
        guard let window = NSApp.keyWindow, !recording else { return }
        error = ""
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window] event in
            guard let window, window.isKeyWindow, event.window === window else { return event }
            guard !event.isARepeat else { return nil }
            defer { stop() }
            let flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
                .intersection([.maskCommand, .maskControl, .maskShift, .maskAlternate])
            if event.keyCode == 53 && flags.isEmpty { return nil }
            guard Shortcut.generalNames[event.keyCode] != nil else {
                error = "Unsupported key. Choose one from the list."
                return nil
            }
            steps[index].code = event.keyCode
            steps[index].modifiers = flags
            return nil
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
    }

    private var fileControls: some View {
        let isScript = mode == .script
        let path = isScript ? script?.path : application
        return VStack(alignment: .leading, spacing: 14) {
            Card {
                HStack {
                    Image(systemName: isScript ? "terminal" : "app.dashed")
                        .font(.title2).foregroundStyle(Color.accentColor)
                    Text(path.map { URL(fileURLWithPath: $0).lastPathComponent }
                         ?? (isScript ? "No script selected" : "No app selected"))
                        .font(.headline).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button(isScript ? "Choose script…" : "Choose app…") { chooseFile(script: isScript) }
                }
                if let path {
                    Text(path).font(.callout.monospaced()).foregroundStyle(.secondary)
                        .lineLimit(3).truncationMode(.middle).help(path)
                }
            }
            if isScript {
                Text("Choose a local shell script or AppleScript. Each press runs it with your user permissions. Saving never runs a test. If the file changes, select it again.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle("I trust this script and want to run it from \(inputName).", isOn: $trusted)
                    .disabled(script == nil)
            } else {
                Text("Press \(inputName) to launch this app or bring it to the front.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func chooseFile(script isScript: Bool) {
        guard let window = NSApp.keyWindow else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = isScript
            ? ["sh", "command", "zsh", "bash", "scpt", "applescript"].compactMap { UTType(filenameExtension: $0) }
            : [.applicationBundle]
        if !isScript { panel.directoryURL = URL(fileURLWithPath: "/Applications") }
        panel.beginSheetModal(for: window) { result in
            guard result == .OK, let url = panel.url else { return }
            error = ""
            if isScript {
                trusted = false
                script = nil
                do { script = try GeneralScript.select(url) }
                catch let failure { self.error = failure.localizedDescription }
            } else {
                application = url.standardizedFileURL.path
            }
        }
    }
}
