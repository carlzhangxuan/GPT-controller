import SwiftUI

struct GeneralTestView: View {
    @ObservedObject var service: Service
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID = ""

    private var sources: [ChatInput] { service.prefs.generalTestSources }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Test mappings").font(.title2.bold())
                Spacer()
                Label("Preview only", systemImage: "shield.lefthalf.filled")
                    .foregroundStyle(Color.accentColor).font(.callout.weight(.medium))
            }
            Text("Press a controller button, use a mapped keyboard or mouse input, or choose a trigger below.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            simulation
            VStack(spacing: 16) {
                if let event = service.generalTest {
                    HStack(spacing: 12) {
                        Label(service.prefs.generalInputName(event.source), systemImage: symbol(event.source))
                            .fontWeight(.semibold).foregroundStyle(Color.accentColor)
                        Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                        Text(event.title).font(.headline).lineLimit(1).truncationMode(.middle).help(event.title)
                        Spacer(minLength: 0)
                    }
                    Divider()
                    if event.steps.isEmpty {
                        Text(event.detail).font(.title3.weight(.medium)).multilineTextAlignment(.center)
                            .lineLimit(4).truncationMode(.middle).help(event.detail)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        Playback(steps: event.steps).id(event.id)
                    }
                } else {
                    HStack(spacing: 22) {
                        Image(systemName: "gamecontroller")
                        Image(systemName: "keyboard")
                        Image(systemName: "computermouse")
                    }.font(.system(size: 28)).foregroundStyle(.secondary)
                    Text("Waiting for input").font(.headline)
                }
            }
            .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.primary.opacity(0.08)))
            HStack {
                Text("Tests stay in this window. No keystrokes are sent, apps opened or scripts run.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 16)
                Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
            }
        }
        .padding(22).frame(width: 580, height: 460)
        .onChange(of: service.generalTest?.id, initial: true) { _, _ in
            if let source = service.generalTest?.source { selectedID = source.id }
        }
    }

    private var simulation: some View {
        let choices = sources
        let selected = choices.first { $0.id == selectedID } ?? choices.first
        return HStack(spacing: 12) {
            Picker("Trigger", selection: Binding(get: { selected?.id ?? "" }, set: { selectedID = $0 })) {
                ForEach(choices) { item in
                    let input = service.prefs.generalInputName(item)
                    Label(input + "  ·  " + service.prefs.generalLabel(for: item), systemImage: symbol(item))
                        .tag(item.id)
                }
            }.lineLimit(1)
            Button(selected == service.generalTest?.source ? "Replay" : "Test") {
                if let selected { service.previewGeneral(selected) }
            }.disabled(selected == nil)
        }
    }

    private func symbol(_ source: ChatInput) -> String {
        switch source {
        case .pad: return "gamecontroller"
        case .desktop(.mouse): return "computermouse"
        case .desktop(.key): return "keyboard"
        }
    }

    // A new event identity cancels the previous animation, even on Replay.
    struct Playback: View {
        let steps: [GeneralStep]
        @State private var index = 0
        @State private var waiting = true
        @State private var progress = 0.0
        private var step: GeneralStep { steps[index] }
        private var elapsed: Int { steps.prefix(index + 1).reduce(0) { $0 + $1.delayMS } }

        var body: some View {
            VStack(spacing: 10) {
                HStack {
                    Text("Step \(index + 1) of \(steps.count)").fontWeight(.medium)
                    Spacer()
                    Text("Wait \(step.delayMS) ms  ·  Total delay \(elapsed) ms")
                        .monospacedDigit().foregroundStyle(.secondary)
                }.font(.callout)
                HStack(spacing: 9) {
                    let flags = step.shortcut.stroke.modifiers
                    if flags.contains(.maskControl) { cap("⌃") }
                    if flags.contains(.maskAlternate) { cap("⌥") }
                    if flags.contains(.maskShift) { cap("⇧") }
                    if flags.contains(.maskCommand) { cap("⌘") }
                    cap(Shortcut.generalNames[step.shortcut.code] ?? "?", primary: true)
                }
                .frame(maxHeight: .infinity)
                .opacity(waiting ? 0.45 : 1)
                .accessibilityElement(children: .ignore).accessibilityLabel(step.shortcut.text)
                ProgressView(value: progress).progressViewStyle(.linear)
                Text(waiting ? "Waiting before key…" : (index + 1 == steps.count ? "Preview complete" : "Previewing sequence…"))
                    .foregroundStyle(.secondary).font(.callout)
            }
            .task {
                for (i, item) in steps.enumerated() {
                    guard !Task.isCancelled else { return }
                    index = i
                    waiting = item.delayMS > 0
                    withAnimation(.linear(duration: Double(item.delayMS) / 1000)) {
                        progress = Double(i + 1) / Double(steps.count)
                    }
                    if waiting {
                        do { try await Task.sleep(for: .milliseconds(item.delayMS)) } catch { return }
                        waiting = false
                    }
                    // Leave each chord on screen long enough to read, even for back-to-back steps.
                    if i + 1 < steps.count {
                        do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
                    }
                }
            }
        }

        private func cap(_ title: String, primary: Bool = false) -> some View {
            Text(title)
                .font(.system(size: title.count > 1 ? 19 : 26, weight: .semibold, design: .rounded))
                .padding(.horizontal, 13).frame(minWidth: 58, minHeight: 54)
                .foregroundStyle(primary ? Color.white : Color.primary)
                .background(primary ? Color.accentColor : Color.secondary.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 10))
                .shadow(color: .black.opacity(0.12), radius: 1, y: 2)
        }
    }
}
