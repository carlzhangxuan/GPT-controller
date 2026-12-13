import SwiftUI

struct RebuttalView: View {
    @ObservedObject var session: RebuttalSession
    @ObservedObject var microphone: MicrophoneCheck
    let enabled: Bool
    let link: MeetLink
    let useTab: (MeetTabIdentity) -> Void
    let refresh: () -> Void
    @State private var confirmNew = false
    @State private var confirmClear = false

    var body: some View {
        VStack(spacing: 12) {
            toolbar
            if case .failed(let reason) = session.state {
                Label(reason, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 12) {
                    TonePreview(wording: $session.wording)
                    Timeline(session: session, confirmClear: $confirmClear)
                }
                VStack(spacing: 12) {
                    ExcerptView(session: session)
                    ReplyPreview(session: session)
                }.frame(width: 380)
            }
        }
        .alert("Start a new transcript?", isPresented: $confirmNew) {
            Button("Cancel", role: .cancel) {}
            Button("Clear and Start", role: .destructive) { start() }
        } message: {
            Text("This removes the previous transcript from memory.")
        }
        .alert("Clear this transcript?", isPresented: $confirmClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) { session.clear() }
        } message: {
            Text("This removes all lines and your selection.")
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Picker("Source", selection: $session.source) {
                ForEach(TranscriptSource.allCases, id: \.self) { Text($0.rawValue) }
            }.labelsHidden().pickerStyle(.segmented).frame(width: 222).disabled(session.active)
            if session.source == .mac {
                Picker("Language", selection: $session.language) {
                    ForEach(SpeechLanguage.allCases, id: \.self) { Text($0.rawValue) }
                }.labelsHidden().frame(width: 160).disabled(session.active)
                Label(microphone.input?.name ?? "No input device", systemImage: "mic")
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    .help("Uses the default Mac input, even when you are muted in Meet.")
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(enabled ? link.title : "Controls paused").font(.headline)
                    Text(enabled ? link.guidance : "Enable controls to check Meet.")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                        .help(link.guidance)
                }
                if link.changed, let candidate = link.current {
                    Button("Use tab") { useTab(candidate.identity) }.disabled(session.active)
                        .help("Switch controls and new captions to this exact Chrome tab.")
                } else {
                    Button(action: refresh) { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless).help("Check the selected tab in Chrome again")
                        .accessibilityLabel("Refresh meeting")
                }
            }
            Spacer(minLength: 2)
            HStack(spacing: 6) {
                Circle().fill(session.state == .live ? Color.green : .secondary).frame(width: 7, height: 7)
                Text(status).font(.callout.weight(.medium))
            }
            Button {
                if session.active { session.stop() }
                else if session.lines.isEmpty { start() }
                else { confirmNew = true }
            } label: {
                Label(session.active ? "Stop" : "Start", systemImage: session.active ? "stop.fill" : "play.fill")
                    .frame(width: 70)
            }
            .buttonStyle(.borderedProminent).tint(session.active ? Color.red : .accentColor)
            .disabled(!session.active && !canStart)
            .help(session.active ? "Stop capture and keep the transcript" :
                session.source == .meet ? link.guidance : "Transcribe the default Mac input")
        }.frame(height: 42)
    }

    private var canStart: Bool {
        enabled && (session.source == .mac ? microphone.input != nil : link.captureTarget != nil)
    }

    private var status: String {
        if !enabled { return "Paused" }
        switch session.state {
        case .idle:
            if !canStart { return "Not ready" }
            return session.lines.isEmpty ? "Ready to start" : "Stopped"
        case .starting: return "Starting…"
        case .waiting: return "Waiting for captions"
        case .live: return session.source == .meet ? "Reading captions" : "Listening"
        case .failed: return canStart ? "Ready to retry" : "Stopped"
        }
    }

    private func start() {
        guard canStart else { return }
        microphone.cancel()
        switch session.source {
        case .meet:
            guard let target = link.captureTarget else { return }
            session.startMeet(in: target)
        case .mac:
            let shown = microphone.input
            microphone.refresh()
            guard shown != nil, shown == microphone.input else { return }
            session.startMac()
        }
    }
}

private struct Timeline: View {
    @ObservedObject var session: RebuttalSession
    @Binding var confirmClear: Bool
    @State private var follow = true

    var body: some View {
        Card {
            HStack {
                Text("Transcript").font(.system(size: 16, weight: .bold, design: .rounded))
                if !session.lines.isEmpty {
                    if let tab = session.capturedTab {
                        Text(tab.code).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Text(session.lines.count.formatted()).font(.caption.monospacedDigit())
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(.secondary.opacity(0.11), in: Capsule())
                }
                Spacer()
                if session.active {
                    Toggle("Follow live", isOn: $follow).toggleStyle(.switch).controlSize(.small)
                } else if !session.lines.isEmpty {
                    Button("Clear", systemImage: "trash") { confirmClear = true }.buttonStyle(.link)
                }
            }
            if session.lines.isEmpty {
                emptyState
            } else {
                rows
            }
            Divider()
            Label(session.lines.isEmpty ? "In memory only. Start with everyone’s consent."
                : "Click a line to select it. Shift-click to select a range.",
                systemImage: session.lines.isEmpty ? "lock" : "cursorarrow.click")
                .font(.callout).foregroundStyle(.secondary)
        }
        .onChange(of: session.lines.isEmpty) { _, empty in if empty { follow = true } }
    }

    private var emptyState: some View {
        let meet = session.source == .meet
        return VStack(spacing: 10) {
            Image(systemName: meet ? "captions.bubble" : "waveform")
                .font(.system(size: 28, weight: .medium)).foregroundStyle(Color.accentColor)
                .frame(width: 58, height: 58).background(Color.accentColor.opacity(0.1), in: Circle())
            Text(session.active ? (meet ? "Waiting for captions" : "Waiting for speech")
                : (meet ? "Use live captions in Chrome" : "Transcribe on this Mac"))
                .font(.system(size: 16, weight: .semibold, design: .rounded))
            Text(meet
                ? (session.active
                    ? "Listening for visible speaker captions. Keep this call selected in Chrome."
                    : "Join the call, turn on CC and keep that tab selected. Click Start here when ready. The controller works in Chrome and this panel.")
                : "Only your Mac input is transcribed. It can hear you even when you’re muted in Meet. Speakers are labeled Mac input.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 354)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var rows: some View {
        let selection = session.excerpt
        let selectedIDs = Set(selection?.selected.map(\.id) ?? [])
        let contextIDs = Set(selection?.context.map(\.id) ?? [])
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(session.lines) { line in
                        let selected = selectedIDs.contains(line.id)
                        let context = contextIDs.contains(line.id)
                        Button {
                            session.selection.select(line.id, extending: NSEvent.modifierFlags.contains(.shift))
                            follow = false
                        } label: {
                            TranscriptRow(line: line, selected: selected, context: context)
                        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }.padding(.horizontal, 2).padding(.vertical, 1)
            }
            .onChange(of: session.lines.last, initial: true) { _, last in
                if follow, let last { scroll.scrollTo(last.id, anchor: .bottom) }
            }
            .onChange(of: follow) { _, on in
                if on, let last = session.lines.last { scroll.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }
}

private struct TranscriptRow: View {
    let line: MeetUtterance
    let selected: Bool
    let context: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        HStack(alignment: .top, spacing: 10) {
            Text(String(line.speaker.prefix(1)).uppercased()).font(.headline)
                .frame(width: 28, height: 28)
                .foregroundStyle(Color.accentColor).background(Color.accentColor.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(line.speaker).font(.headline).lineLimit(1)
                    Text(line.clock).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .fixedSize()
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                    } else if context {
                        Text("Context").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(line.text).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Color.accentColor.opacity(0.11) : .secondary.opacity(context ? 0.07 : 0), in: shape)
        .overlay(shape.strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.5))
        .contentShape(shape)
    }
}

private struct ExcerptView: View {
    @ObservedObject var session: RebuttalSession
    @State private var copied = false

    var body: some View {
        let excerpt = session.excerpt
        Card {
            HStack {
                Text("Excerpt").font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    guard let text = excerpt?.text else { return }
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(text, forType: .string)
                }.disabled(excerpt == nil).controlSize(.small)
                    .help("Copy the selected lines and preceding context with speaker names and times.")
                    .task(id: copied) {
                        guard copied else { return }
                        try? await Task.sleep(for: .seconds(1.6))
                        copied = false
                    }
            }
            HStack {
                Text("Previous lines")
                Slider(value: Binding(
                    get: { Double(session.selection.preceding) },
                    set: { session.selection.preceding = Int($0) }
                ), in: 0...10, step: 1).labelsHidden().accessibilityLabel("Previous lines")
                Text(String(session.selection.preceding)).monospacedDigit()
                    .frame(width: 20, alignment: .trailing)
            }
            Divider()
            if let excerpt {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(excerpt.context) { line in quote(line).foregroundStyle(.secondary) }
                        ForEach(excerpt.selected) { line in quote(line).fontWeight(.medium) }
                    }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "text.quote").font(.title).foregroundStyle(.secondary)
                    Text("Select a passage to review it with the lines that came before it.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.onChange(of: excerpt?.text) { _, _ in copied = false }
    }

    private func quote(_ line: MeetUtterance) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(line.speaker).font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
            Text(line.text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
