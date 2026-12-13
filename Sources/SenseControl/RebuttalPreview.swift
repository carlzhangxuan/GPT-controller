import SwiftUI

enum RebuttalTone: String, CaseIterable {
    case gentle = "Gentle"
    case firm = "Firm"
    case furious = "Furious"
    case unhinged = "Unhinged"

    var badge: (face: String, color: Color) {
        switch self {
        case .gentle: return ("😇", .green)
        case .firm: return ("😤", .blue)
        case .furious: return ("🤬", .orange)
        case .unhinged: return ("🤯", .purple)
        }
    }
}

struct TonePreview: View {
    @Binding var wording: RebuttalTone
    @State private var voice = RebuttalTone.firm

    var body: some View {
        Card {
            row("Wording", $wording)
            row("Voice", $voice)
        }.help("Wording changes GPT replies. Voice only previews the speaking style.")
    }

    private func row(_ label: String, _ selection: Binding<RebuttalTone>) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.headline).frame(width: 64, alignment: .leading)
            ForEach(RebuttalTone.allCases, id: \.self) { tone in
                let selected = selection.wrappedValue == tone
                let color = tone.badge.color
                let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                Button { selection.wrappedValue = tone } label: {
                    HStack(spacing: 5) {
                        Text(tone.badge.face).font(.system(size: 22))
                        Text(tone.rawValue).font(.system(size: 12, weight: selected ? .bold : .medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(color.opacity(selected ? 0.17 : 0.055), in: shape)
                    .overlay(shape.stroke(color.opacity(selected ? 1 : 0.2), lineWidth: selected ? 2 : 1))
                    .contentShape(shape)
                }.buttonStyle(.plain)
                    .accessibilityLabel("\(label) tone, \(tone.rawValue)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

struct ReplyPreview: View {
    @ObservedObject var session: RebuttalSession
    @State private var copied = false
    @State private var showVoice = false
    @State private var voiceModel = "Standard"
    @State private var timbre = "Warm"
    @State private var playInMeet = false

    var body: some View {
        Card {
            HStack {
                Text("Reply preview").font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                Picker("GPT model", selection: $session.model) {
                    ForEach(ReplyModel.allCases, id: \.self) { Text($0.rawValue) }
                }.labelsHidden().frame(width: 148)
                    .help("Uses your ChatGPT sign-in with Codex CLI. Available models depend on your account.")
            }
            output.frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(10).background(Color.accentColor.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 8) {
                if session.reply == .generating {
                    Button("Cancel") { session.resetReply() }
                } else {
                    Button {
                        session.generate()
                    } label: {
                        Label(session.reply == .idle ? "Generate" : "Regenerate", systemImage: "sparkles")
                    }
                    .buttonStyle(.borderedProminent).disabled(session.excerpt == nil)
                    .help("Send this excerpt and wording to GPT for a text draft.")
                }
                if case .ready(let text) = session.reply {
                    Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(text, forType: .string)
                    }.task(id: copied) {
                        guard copied else { return }
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                }
                Spacer()
                Button("Voice", systemImage: "speaker.slash") { showVoice.toggle() }
                    .buttonStyle(.link).popover(isPresented: $showVoice) { voiceOptions }
            }
            Text("Generate sends excerpt text to GPT via Codex. Text only.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: session.reply) { _, _ in copied = false }
    }

    @ViewBuilder private var output: some View {
        switch session.reply {
        case .idle:
            Text(session.excerpt == nil ? "Select a line to draft your reply." :
                "Generate a \(session.wording.rawValue.lowercased()) response to the selected passage.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
        case .generating:
            HStack {
                ProgressView().controlSize(.small)
                Text("Drafting with GPT…").foregroundStyle(.secondary)
            }
        case .failed(let reason):
            Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        case .ready(let reply):
            ScrollView {
                Text(verbatim: reply).font(.system(size: 15)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var voiceOptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Voice preview").font(.headline)
            Picker("Voice model", selection: $voiceModel) {
                ForEach(["Standard", "Expressive"], id: \.self) { Text($0) }
            }
            Picker("Voice timbre", selection: $timbre) {
                ForEach(["Warm", "Bright", "Deep", "Clear"], id: \.self) { Text($0) }
            }
            Picker("Output", selection: $playInMeet) {
                Text("Text only").tag(false)
                Text("Play in Meet").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
            Text("Preview only. No audio is generated or played.").font(.callout).foregroundStyle(.secondary)
        }.padding(18).frame(width: 284)
    }
}
