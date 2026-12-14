import SwiftUI
import GlowCore

private extension Color {
    init(_ pixel: Pixel) {
        self.init(.sRGB, red: Double(pixel.r) / 255, green: Double(pixel.g) / 255, blue: Double(pixel.b) / 255)
    }
}

struct GlowPanel: View {
    @ObservedObject var session: Session
    @ObservedObject var live: LiveSync
    private let colors: [(String,Double)] = [("Amber",0.075),("Coral",0.02),("Rose",0.94),("Violet",0.76),
                                              ("Blue",0.63),("Ice",0.53),("Mint",0.43),("Lime",0.27)]
    private var title: String {
        if session.testing { return ["Red", "Green", "Blue"][min(2, session.testStage)] }
        if session.connected && !session.powered { return "Lights off" }
        if live.active { return live.mode.rawValue + " Sync" }
        return session.settings.effect.rawValue
    }
    private var caption: String {
        if session.testing { return "RGB TEST  ·  \(session.testStage + 1) / 3" }
        if !session.connected { return "PREVIEW" }
        if live.active {
            if !live.started { return live.mode == .screen ? "CHOOSE DISPLAY" : "STARTING" }
            if live.quiet { return "NO SIGNAL" }
            return live.received ? "LIVE  ·  54 LEDS" : "WAITING FOR SIGNAL"
        }
        return session.powered ? "54 LEDS  ·  USB" : "USB CONNECTED"
    }
    private var hint: String {
        switch session.state {
        case .ready: return "Connect to verify your SK0124 and apply this look."
        case .connecting: return "Verifying the strip before sending colors…"
        case .busy: return "Quit SkyDimo or the app using this USB port."
        case .multiple: return "Connect only one compatible USB controller."
        case .missing: return "Connect the strip with a USB data cable."
        case .unknown: return "SK0124 not confirmed. No colors were sent."
        case .failed: return "Check the USB cable and try connecting again."
        case .connected:
            if session.testing { return "Each color lasts 4 seconds. Your effect resumes automatically." }
            if !session.powered { return "Turn on Power to light the strip. Sync stays off until you start it." }
            if let message = live.message { return message }
            if live.quiet {
                return live.mode == .mic ? "Speak into the selected microphone or increase sensitivity." :
                    "Play audio or check Screen & System Audio Recording in System Settings."
            }
            if live.active {
                if !live.started {
                    return live.mode == .screen ? "Choose the display behind your lights in the macOS picker." :
                        "Allow access in macOS if prompted. Use Cancel to stop."
                }
                return "Live on this Mac. Nothing is saved. Closing this window keeps sync running."
            }
            switch live.mode {
            case .effects: return "Release USB before switching back to SkyDimo."
            case .screen: return "Choose one display to match its left, top and right edges. Audio stays off."
            case .mic: return "Start Sync to follow the selected microphone. Input stays on this Mac."
            case .output: return "Start Sync to follow audio playing on this Mac. The microphone stays off."
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            preview
            HStack(spacing: 3) {
                ForEach(LightMode.allCases, id: \.self) { mode in
                    let selected = live.mode == mode
                    Button { live.select(mode) } label: {
                        HStack(spacing: 5) {
                            Image(systemName: mode.icon)
                            Text(mode.rawValue)
                        }
                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                        .frame(maxWidth: .infinity).frame(height: 30)
                        .foregroundStyle(selected ? Color.primary : .secondary)
                        .background(selected ? Color(nsColor: .controlBackgroundColor) : .clear,
                                    in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(mode.rawValue)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(3).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                .disabled(session.testing)
            VStack(alignment: .leading, spacing: 12) {
                sourceRow.frame(height: 28)
                if live.mode == .screen {
                    HStack {
                        Label("14 left   ·   26 top   ·   14 right", systemImage: "light.strip.2")
                            .foregroundStyle(.secondary).font(.callout)
                        Spacer()
                        Toggle("Mirror sides", isOn: $live.mirrored).toggleStyle(.checkbox)
                    }.frame(height: 33)
                } else {
                    palette
                }
                sliders
            }.disabled(session.testing || (session.connected && !session.powered))
            Divider()
            HStack {
                if live.mode == .effects || session.testing {
                    Button(session.testing ? "Stop test" : "Test RGB") { session.test() }
                        .disabled(!session.powered).help("Red, green and blue for four seconds each at 16%.")
                } else {
                    Button(live.active ? (live.started ? "Stop Sync" : "Cancel") :
                            (live.mode == .screen ? "Choose Display…" : "Start Sync")) { session.toggleSync() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!session.powered || (!live.active &&
                            ((live.mode == .mic && live.inputID.isEmpty) || (live.mode == .output && live.route == nil))))
                }
                if session.connected {
                    Button("Release USB") { session.releasePort() }.help("Turn off the strip and close the port.")
                } else {
                    Button("Refresh") { session.refresh() }.disabled(session.state == .connecting)
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.link).foregroundStyle(.secondary)
            }
            Text(hint).font(.callout)
                .foregroundStyle(live.message != nil ? Color.orange : .secondary)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading).help(hint)
        }.padding(.horizontal, 21).padding(.top, 7).padding(.bottom, 10)
            .frame(width: 428)
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("SkyDimo SK0124").font(.system(size: 18, weight: .semibold, design: .rounded))
                HStack(spacing: 5) {
                    Circle().fill(session.connected ? Color.green : session.state == .ready ? .cyan : .orange)
                        .frame(width: 7, height: 7)
                    Text(session.state.label).font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if session.connected {
                Toggle("Power", isOn: Binding(get: { session.powered }, set: { _ in session.togglePower() }))
                    .toggleStyle(.switch).fixedSize()
            } else {
                Button("Connect") { session.connect() }
                    .buttonStyle(.borderedProminent).disabled(!session.canConnect)
            }
        }.frame(height: 42)
    }

    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16).fill(Color(red: 0.045, green: 0.055, blue: 0.094))
            StripPreview(model: session.preview)
            VStack(spacing: 6) {
                Text(title).foregroundStyle(.white).font(.system(size: 23, weight: .medium, design: .rounded))
                Text(caption).font(.system(size: 10, weight: .semibold)).tracking(1.5)
                    .foregroundStyle(live.active && live.received && !live.quiet ? .mint : .white.opacity(0.64))
                if live.mode.isAudio && live.active {
                    LevelMeter(model: session.preview)
                }
            }.offset(y: 10)
        }.frame(height: 146).clipShape(RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder private var sourceRow: some View {
        switch live.mode {
        case .effects:
            Picker("Effect", selection: $session.settings.effect) {
                ForEach(Effect.allCases, id: \.self) { effect in Text(effect.rawValue).tag(effect) }
            }.labelsHidden().pickerStyle(.segmented)
                .onChange(of: session.settings.effect) { _,_ in session.effectChanged() }
        case .screen:
            HStack {
                Label(live.screenName ?? "Select a display in macOS", systemImage: live.mode.icon)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("24 fps").font(.callout).foregroundStyle(.secondary)
            }
        case .mic:
            HStack {
                Text("Microphone")
                Picker("Microphone", selection: $live.inputID) {
                    if live.inputs.isEmpty { Text("No microphone").tag("") }
                    ForEach(live.inputs) { device in Text(device.name).tag(device.id) }
                }.labelsHidden().disabled(live.active || live.inputs.isEmpty)
            }
        case .output:
            HStack {
                Label("Mac audio", systemImage: live.mode.icon)
                Spacer()
                Text(live.route?.name ?? "No output").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }
        }
    }

    private var palette: some View {
        HStack(spacing: 0) {
            ForEach(colors.indices, id: \.self) { index in
                let choice = colors[index]
                let chosen = abs(session.settings.hue - choice.1) < 0.001
                Button { session.settings.hue = choice.1 } label: {
                    Circle().fill(Color(hue: choice.1, saturation: 0.88, brightness: 0.96))
                        .frame(width: 25, height: 25)
                        .overlay(Circle().stroke(.primary.opacity(0.12)))
                        .padding(4)
                        .overlay(Circle().stroke(chosen ? Color.primary.opacity(0.8) : Color.clear, lineWidth: 1.5))
                }.buttonStyle(.plain).help(choice.0).accessibilityLabel(choice.0)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                if index < colors.count - 1 { Spacer(minLength: 0) }
            }
        }
    }

    private var sliders: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                Text("Brightness")
                Slider(value: $session.settings.brightness, in: 0.01...0.50)
                    .accessibilityLabel("Brightness").help("Limited to 50% for this USB strip.")
                Text(session.settings.brightness, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit().frame(width: 46, alignment: .trailing)
            }
            if live.mode == .screen {
                GridRow {
                    Text("Source")
                    Text("Screen edges only").foregroundStyle(.secondary).gridCellColumns(2)
                }.frame(height: 20)
            } else {
                let audio = live.mode.isAudio
                let gain = live.mode == .mic ? $live.micGain : $live.outputGain
                let binding = audio ? gain : $session.settings.speed
                GridRow {
                    Text(audio ? "Sensitivity" : "Speed")
                    Slider(value: binding, in: 0.25...(audio ? 3 : 2), step: 0.25)
                        .accessibilityLabel(audio ? "Sensitivity" : "Speed")
                    Text(binding.wrappedValue.formatted(.number.precision(.fractionLength(0...2))) + "×")
                        .monospacedDigit().frame(width: 46, alignment: .trailing)
                }.disabled(!audio && session.settings.effect == .solid)
                    .opacity(!audio && session.settings.effect == .solid ? 0.45 : 1)
            }
        }.tint(live.mode == .screen ? .accentColor : Color(hue: session.settings.hue, saturation: 0.8, brightness: 0.89))
    }
}

private struct LevelMeter: View {
    @ObservedObject var model: LightPreview
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<18, id: \.self) { i in
                Capsule().fill(Double(i) < model.level * 18 ? Color.mint : .white.opacity(0.15))
                    .frame(width: 4, height: 8)
            }
        }.accessibilityElement().accessibilityLabel("Signal level")
            .accessibilityValue(model.level.formatted(.percent.precision(.fractionLength(0))))
    }
}

/// Address order on the 24-inch three-sided strip runs up the left edge,
/// across the top and down the right. The preview uses the outgoing RGB values.
private struct StripPreview: View {
    @ObservedObject var model: LightPreview
    var body: some View {
        let frame = model.frame
        Canvas { context, size in
            let x = size.width * 0.19, y: CGFloat = 23
            let w = size.width - 2 * x, h = size.height - y * 2
            let points: [CGPoint] = (0..<StripFrame.count).map { index in
                if index < 14 { return CGPoint(x: x, y: y + (13.5 - CGFloat(index)) * h/14) }
                if index < 40 { return CGPoint(x: x + (CGFloat(index) - 13.5) * w/26, y: y) }
                return CGPoint(x: x + w, y: y + (CGFloat(index) - 39.5) * h/14)
            }
            context.drawLayer { glow in
                glow.addFilter(.blur(radius: 15))
                for (p, c) in zip(points, frame.pixels) {
                    let rect = CGRect(x: p.x - 11, y: p.y - 11, width: 22, height: 22)
                    glow.fill(Path(ellipseIn: rect), with: .color(Color(c).opacity(0.8)))
                }
            }
            for (p, c) in zip(points, frame.pixels) {
                let gain = max(Double(max(c.r,c.g,c.b)), 1)
                let radiant = Color(.sRGB, red: Double(c.r)/gain, green: Double(c.g)/gain, blue: Double(c.b)/gain)
                let rect = CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)
                context.fill(Path(ellipseIn: rect), with: .color(c == .black ? .white.opacity(0.16) :
                    radiant.opacity(min(1,0.46 + gain/125))))
            }
        }.accessibilityHidden(true)
    }
}
