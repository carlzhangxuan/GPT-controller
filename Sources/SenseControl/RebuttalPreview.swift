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

// These controls are deliberately separate from the live transcript. No
// meeting content or selected text passes to the model or voice previews.
struct TonePreview: View {
    @State private var wording = RebuttalTone.gentle
    @State private var voice = RebuttalTone.firm

    var body: some View {
        Card {
            row("Wording", $wording)
            row("Voice", $voice)
        }.help("Preview independent tones for the words and the way they sound.")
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

struct ResponsePreview: View {
    @State private var model = "ChatGPT · Basic"
    @State private var voiceModel = "Standard"
    @State private var timbre = "Warm"
    @State private var playInMeet = false

    var body: some View {
        Card {
            HStack {
                Text("Reply settings").font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                Text("PREVIEW").font(.system(size: 10, weight: .bold)).tracking(0.7)
                    .padding(.vertical, 3).padding(.horizontal, 8)
                    .background(.secondary.opacity(0.12), in: Capsule())
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 7) {
                GridRow {
                    Text("Language model")
                    Picker("Language model", selection: $model) {
                        Text("ChatGPT · Basic").tag("ChatGPT · Basic")
                        Text("ChatGPT · Reasoning").tag("ChatGPT · Reasoning")
                    }.labelsHidden().frame(maxWidth: .infinity)
                }
                GridRow {
                    Text("Voice model")
                    Picker("Voice model", selection: $voiceModel) {
                        Text("Standard").tag("Standard")
                        Text("Expressive").tag("Expressive")
                    }.labelsHidden().frame(maxWidth: .infinity)
                }
                GridRow {
                    Text("Voice timbre")
                    Picker("Voice timbre", selection: $timbre) {
                        ForEach(["Warm", "Bright", "Deep", "Clear"], id: \.self) { Text($0) }
                    }.labelsHidden().frame(maxWidth: .infinity)
                }
            }
            Picker("Reply output", selection: $playInMeet) {
                Text("Text only").tag(false)
                Text("Play in Meet").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
            Label("Generation and playback are off.", systemImage: "speaker.slash")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}
