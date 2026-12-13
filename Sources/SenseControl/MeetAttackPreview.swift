import SwiftUI

// Sample dialogue only. This view has no access to the controller service,
// Chrome, a microphone or a speech synthesizer.
enum ComebackTone: String, CaseIterable {
    case gentle = "Gentle"
    case firm = "Firm"
    case furious = "Furious"
    case unhinged = "Unhinged"

    var badge: (face: String, color: Color, power: Int) {
        switch self {
        case .gentle: return ("😇", .green, 1)
        case .firm: return ("😤", .blue, 2)
        case .furious: return ("🤬", .orange, 3)
        case .unhinged: return ("🤯", .purple, 4)
        }
    }
}

enum DemoLanguage: String, CaseIterable {
    case english = "English"
    case spanish = "Spanish"
    case french = "French"
    case japanese = "Japanese"

    var attack: String {
        switch self {
        case .english: return "You clearly don’t understand these numbers."
        case .spanish: return "Está claro que no entiendes estas cifras."
        case .french: return "Tu ne comprends visiblement rien à ces chiffres."
        case .japanese: return "この数字の意味、全然わかってないよね。"
        }
    }

    func reply(_ tone: ComebackTone) -> String {
        switch (self, tone) {
        case (.english, .gentle): return "Which number would you like me to walk you through?"
        case (.english, .firm): return "Let’s keep this professional. Which figure do you dispute?"
        case (.english, .furious): return "Enough with the insults. Show me the error."
        case (.english, .unhinged): return "A bold claim! Pick a cell, any cell. The spreadsheet awaits."
        case (.spanish, .gentle): return "¿Qué cifra te gustaría que repasáramos?"
        case (.spanish, .firm): return "Mantengamos el respeto. ¿Qué cifra cuestionas?"
        case (.spanish, .furious): return "¡Basta de insultos! Señala el error."
        case (.spanish, .unhinged): return "¡Qué audacia! Elige una celda. La hoja de cálculo te espera."
        case (.french, .gentle): return "Quel chiffre veux-tu qu’on regarde ensemble ?"
        case (.french, .firm): return "Restons courtois. Quel chiffre contestes-tu ?"
        case (.french, .furious): return "Assez d’insultes ! Montre-moi l’erreur."
        case (.french, .unhinged): return "Quel aplomb ! Choisis une cellule. Le tableur t’attend."
        case (.japanese, .gentle): return "どの数字を一緒に確認しましょうか？"
        case (.japanese, .firm): return "冷静に話しましょう。どの数字に異論がありますか？"
        case (.japanese, .furious): return "失礼な発言はそこまで。間違いを具体的に指摘してください。"
        case (.japanese, .unhinged): return "すごい自信ですね！さあ、好きなセルをどうぞ。表計算の舞台は整いました。"
        }
    }
}

struct MeetAttackPreview: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tone = ComebackTone.gentle
    @State private var language = DemoLanguage.english
    @State private var replay = 0
    @State private var showReply = true
    @State private var speaking = false
    private var accent: Color { tone.badge.color }

    var body: some View {
        HStack(spacing: 16) {
            Card {
                Text("Comeback intensity").font(.system(size: 18, weight: .bold, design: .rounded))
                Grid(horizontalSpacing: 11, verticalSpacing: 11) {
                    GridRow {
                        tile(.gentle)
                        tile(.firm)
                    }
                    GridRow {
                        tile(.furious)
                        tile(.unhinged)
                    }
                }
            }.frame(width: 316)
            Card {
                HStack(spacing: 8) {
                    Image(systemName: "video.fill").foregroundStyle(.secondary)
                    Text("Google Meet").font(.system(size: 17, weight: .bold, design: .rounded))
                    Spacer()
                    Text("PREVIEW").font(.system(size: 10, weight: .bold)).tracking(0.8)
                        .padding(.vertical, 4).padding(.horizontal, 8)
                        .background(.secondary.opacity(0.12), in: Capsule())
                }
                HStack {
                    Text("Meeting language")
                    Spacer()
                    Picker("Meeting language", selection: $language) {
                        ForEach(DemoLanguage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().frame(width: 135)
                }.help("Applies to both sides of the sample conversation.")
                Divider()
                exchange
                Divider()
                HStack(spacing: 6) {
                    Image(systemName: "speaker.slash.fill")
                    Text("Silent demo · No audio access").font(.callout)
                    Spacer()
                    Button {
                        replay += 1
                    } label: {
                        Label("Replay", systemImage: "arrow.clockwise")
                    }.help("Replay the sample exchange silently.")
                }.foregroundStyle(.secondary)
            }
        }
        .task(id: replay) {
            guard replay > 0 else { return }
            speaking = false
            showReply = false
            do { try await Task.sleep(for: .seconds(1.25)) } catch { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { showReply = true }
            guard !reduceMotion else { return }
            speaking = true
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            speaking = false
        }
    }

    private func tile(_ level: ComebackTone) -> some View {
        let selected = level == tone
        let badge = level.badge
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            tone = level
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    ForEach(0..<12, id: \.self) { i in
                        Capsule().fill(badge.color.opacity(0.45)).frame(
                            width: 2.5, height: i.isMultiple(of: 2) ? 9 : 5
                        )
                        .offset(y: -35).rotationEffect(.degrees(Double(i) * 30 + 15))
                    }
                    Text(badge.face).font(.system(size: 48))
                        .shadow(color: badge.color.opacity(0.23), radius: 5, y: 4)
                }.frame(height: 80)
                Text(level.rawValue).font(.system(size: 15, weight: .bold, design: .rounded))
                HStack(spacing: 3) {
                    ForEach(1...4, id: \.self) { n in
                        Capsule().fill(n <= badge.power ? badge.color : Color.secondary.opacity(0.18))
                            .frame(width: 11, height: 4)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(badge.color.opacity(selected ? 0.17 : 0.07), in: shape)
            .overlay(shape.stroke(badge.color.opacity(selected ? 1 : 0.22), lineWidth: selected ? 2 : 1))
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 16))
                        .foregroundStyle(.white, badge.color).padding(8)
                }
            }
            .contentShape(shape)
        }.buttonStyle(.plain)
            .accessibilityLabel(level.rawValue)
            .accessibilityValue("Level \(badge.power) of 4")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var exchange: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "exclamationmark.bubble.fill").foregroundStyle(.red)
                Text("Personal attack detected").font(.headline)
            }
            Text("“\(language.attack)”").font(.system(size: 15))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 9) {
                Image(systemName: "arrow.down").foregroundStyle(.secondary)
                Rectangle().fill(.quaternary).frame(height: 1)
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Image(systemName: "waveform").foregroundStyle(accent)
                    Text(showReply ? "Voice reply · " + tone.rawValue : "Preparing reply…").font(.headline)
                    Spacer()
                    HStack(spacing: 2) {
                        ForEach(0..<16, id: \.self) { i in
                            Capsule().fill(accent)
                                .frame(width: 3, height: CGFloat([5, 12, 18, 9, 5, 10, 7, 15][i % 8]))
                                .scaleEffect(x: 1, y: speaking ? 0.3 : 1)
                                .animation(
                                    speaking
                                        ? .easeInOut(duration: 0.22 + 0.06 * Double(i % 4)).repeatForever()
                                        : nil, value: speaking)
                        }
                    }.accessibilityHidden(true).opacity(showReply ? 1 : 0)
                }
                Text("“\(language.reply(tone))”").font(.system(size: 16, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(showReply ? 1 : 0).accessibilityHidden(!showReply)
            }.padding(14).frame(maxWidth: .infinity, minHeight: 108, alignment: .leading)
                .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
