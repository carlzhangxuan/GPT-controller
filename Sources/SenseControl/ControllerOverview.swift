import ControllerCore
import SwiftUI

struct ControllerOverview: View {
    @ObservedObject var display: ControllerDisplay
    @ObservedObject var lightBar: ControllerLight
    let keys: Set<PadKey>
    let connected: Bool
    let settings: () -> Void
    @State private var showDetails = false
    @State private var showColors = false
    @AppStorage("showControllerProductPhoto") private var showProductPhoto = false
    @State private var angles = SIMD2<Float>.zero
    @GestureState private var drag = CGSize.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var finish: PadColor? { display.finish }
    private var idle: Bool {
        keys.isEmpty && display.sticks == .zero && display.triggers == .zero && drag == .zero
            && angles == .zero
    }
    private var activePose: PadPose {
        var pose = display.pose(keys: keys, connected: connected)
        pose.lightBar = lightBar.color ?? lightBar.originalColor ?? .zero
        pose.angles = rotation(drag)
        pose.reduceMotion = reduceMotion
        return pose
    }

    private func rotation(_ translation: CGSize) -> SIMD2<Float> {
        SIMD2(
            (angles.x - Float(translation.width) / 88).truncatingRemainder(dividingBy: .pi * 2),
            min(1.2, max(-1.5, angles.y + Float(translation.height) / 100)))
    }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                Text(display.model.rawValue)
                    .font(.system(size: 18, weight: .semibold, design: .rounded)).fixedSize()
                Circle().fill(connected ? Color.connected : .secondary).frame(width: 7, height: 7)
                if connected {
                    Text(display.info?.transport ?? "Connected").font(.callout).foregroundStyle(.secondary)
                } else {
                    Text("Disconnected").foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                if connected {
                    battery
                } else {
                    Button("Bluetooth") { Service.settings("com.apple.BluetoothSettings") }.buttonStyle(.link)
                }
                Button {
                    showDetails.toggle()
                } label: {
                    Image(systemName: "info.circle")
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel("Controller details").help("Controller details")
                .popover(isPresented: $showDetails) { details }
            }
            ZStack {
                Ellipse().fill(.black.opacity(0.14)).frame(width: 175, height: 7)
                    .blur(radius: 6).frame(maxHeight: .infinity, alignment: .bottom)
                if display.visible {
                    PadImage(pose: activePose)
                        .shadow(color: .black.opacity(0.14), radius: 6, y: 4)
                        .overlay {
                            if showProductPhoto, let finish {
                                AsyncImage(url: finish.image) { phase in
                                    if let photo = phase.image {
                                        photo.resizable().scaledToFit()
                                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                                            .background(Color(nsColor: .controlBackgroundColor))
                                            .accessibilityLabel("PlayStation product photo of " + finish.name)
                                    }
                                }.id(finish.id).opacity(idle && !lightBar.testing ? 1 : 0)
                            }
                        }
                }
                HStack {
                    travel("L2", display.triggers.x)
                    Spacer()
                    travel("R2", display.triggers.y)
                }.frame(maxHeight: .infinity, alignment: .top).padding(.top, 8)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2).updating($drag) { value, state, _ in
                    state = value.translation
                }.onEnded { angles = rotation($0.translation) }
            )
            .onTapGesture(count: 2) { angles = .zero }
            .help("Drag to rotate. Double-click to reset.")
            .frame(maxWidth: .infinity, minHeight: 147, maxHeight: .infinity)
            HStack(spacing: 8) {
                Button {
                    showColors.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Circle().fill(finish?.swatch ?? Color.secondary.opacity(0.15))
                            .overlay(Circle().stroke(.primary.opacity(0.19))).frame(width: 12, height: 12)
                        Text(finish?.name ?? (display.reading ? "Detecting…" : "Choose color"))
                            .lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                }.buttonStyle(.plain).help("Controller colors and official photos")
                    .popover(isPresented: $showColors) { PadGallery(display: display) }
                if display.manual != nil {
                    Button("Auto") { display.manual = nil }.buttonStyle(.link)
                }
                Spacer(minLength: 3)
                Button(action: settings) {
                    Label(lightBar.status, systemImage: "light.strip.2")
                }.buttonStyle(.link).help("Light bar · Global Settings")
                    .accessibilityLabel("Light bar · " + lightBar.status)
                if finish != nil {
                    Button {
                        angles = .zero
                        showProductPhoto.toggle()
                    } label: {
                        Image(systemName: showProductPhoto ? "cube" : "photo")
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help(
                        showProductPhoto
                            ? "Use the live 3D view"
                            : "Show the PlayStation product photo when idle. Loads from PlayStation servers."
                    )
                    .accessibilityLabel(showProductPhoto ? "Use 3D view" : "Load PlayStation photo")
                }
                Button {
                    angles = .zero
                } label: {
                    Image(systemName: "rotate.3d")
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Reset 3D view")
                .accessibilityLabel("Reset 3D view")
            }.font(.callout).frame(height: 20)
        }
        .onChange(of: connected) { _, _ in angles = .zero }
    }

    private var battery: some View {
        HStack(spacing: 4) {
            if let n = display.charge {
                let quarter = Int((Double(n) / 25).rounded()) * 25
                Image(systemName: display.charging ? "battery.100percent.bolt" : "battery.\(quarter)percent")
                Text("\(n)%").monospacedDigit()
            } else {
                Image(systemName: "battery.0percent")
                Text("—")
            }
        }.font(.callout).foregroundStyle(display.charge.map { $0 <= 15 } == true ? Color.orange : .secondary)
            .fixedSize().help(
                display.charge == nil ? "Battery unavailable" : display.charging ? "Charging" : "Battery")
    }

    private func travel(_ name: String, _ amount: Float) -> some View {
        VStack(spacing: 4) {
            Text(name).font(.caption.weight(.semibold))
                .foregroundStyle(amount > 0 ? Color.accentColor : .secondary)
            Capsule().fill(.primary.opacity(0.09)).frame(width: 32, height: 3)
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.accentColor).frame(width: 32 * CGFloat(amount), height: 3)
                }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(Int((amount * 100).rounded())) percent")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Controller details").font(.headline)
            LabeledContent("Model", value: connected ? display.model.rawValue : "Disconnected")
            LabeledContent("Connection", value: display.info?.transport ?? "—")
            LabeledContent("Battery") { battery }
            LabeledContent("Firmware", value: display.info?.firmware ?? "—")
            LabeledContent("Hardware", value: display.info?.hardware ?? "—")
            LabeledContent("Factory color", value: display.detected?.name ?? "Unknown")
            Text("Factory color is estimated on this Mac. The serial number is never saved or uploaded.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Check again") { display.refreshInfo() }.disabled(!connected || display.reading)
                Spacer()
                Button("Bluetooth settings") { Service.settings("com.apple.BluetoothSettings") }.buttonStyle(
                    .link)
            }
            Divider()
            Text(
                "[PS5 Controller](https://sketchfab.com/3d-models/ps5-controller-b7bb9c5102a04cb0b1966c6d02bad7d6) by Taohid Animation · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)"
            )
            Text(
                "Adapted from [DualSense Studio](https://github.com/SafaElmali/dualsense-studio) with new materials, motion and illustrative Edge details."
            )
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.font(.callout).padding(16).frame(width: 322)
    }
}

struct ControllerSettingsPreview: View {
    @ObservedObject var display: ControllerDisplay
    @ObservedObject var light: ControllerLight
    let keys: Set<PadKey>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var pose: PadPose {
        var value = display.pose(keys: keys, connected: true)
        value.lightBar = light.color ?? light.originalColor ?? .zero
        value.reduceMotion = reduceMotion
        return value
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(display.model.rawValue).font(.system(size: 20, weight: .semibold, design: .rounded))
            Circle().fill(Color.connected).frame(width: 7, height: 7)
            Text(display.info?.transport ?? "Connected").font(.callout).foregroundStyle(.secondary)
            Spacer()
            if let finish = display.finish {
                Circle().fill(finish.swatch).frame(width: 12, height: 12)
                    .overlay(Circle().stroke(.primary.opacity(0.2)))
                Text(finish.name).font(.callout)
            }
        }
        Color.clear.overlay {
            if display.visible {
                PadImage(pose: pose).shadow(color: .black.opacity(0.16), radius: 6, y: 4)
            }
        }
    }
}

private struct PadImage: View {
    let pose: PadPose
    var thumbnail: String? = nil
    @State private var image: CGImage?
    @State private var unavailable = false
    @State private var input: AsyncStream<PadPose>.Continuation?
    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2).resizable().interpolation(.high).scaledToFit()
            } else if unavailable {
                PadDiagram(
                    keys: pose.keys,
                    left: Stick(x: Double(pose.sticks.x), y: Double(pose.sticks.y)),
                    right: Stick(x: Double(pose.sticks.z), y: Double(pose.sticks.w)),
                    connected: pose.connected)
            } else {
                Color.clear
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Live controller input")
        .onChange(of: pose) { _, next in input?.yield(next) }
        .task {
            // Finish the current frame during continuous motion, then render only
            // the most recent input. No pending queue of stale stick positions.
            let (frames, continuation) = AsyncStream<PadPose>.makeStream(bufferingPolicy: .bufferingNewest(1))
            input = continuation
            continuation.yield(pose)
            let size = thumbnail == nil ? (800, 470) : (240, 142)
            for await frame in frames {
                let result = await PadRenderer.shared.image(
                    frame, width: size.0, height: size.1, thumbnail: thumbnail)
                guard !Task.isCancelled else { return }
                image = result
                unavailable = result == nil
            }
        }
    }
}

struct PadGallery: View {
    @ObservedObject var display: ControllerDisplay
    @State private var edge = false
    @State private var photos = false
    @State private var search = ""
    private var choices: [PadColor] {
        PadColor.catalog.filter {
            $0.edge == edge && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Controller finish").font(.headline)
                Spacer()
                Button("Use automatic color") {
                    display.manual = nil
                    edge = display.model == .edge
                }.disabled(display.manual == nil && edge == (display.model == .edge))
            }
            Text(
                display.detected.map { "Detected · " + $0.name }
                    ?? "Factory color unavailable. Choose a preview below."
            )
            .font(.callout).foregroundStyle(.secondary)
            Picker("Controller", selection: $edge) {
                Text("DualSense").tag(false)
                Text("DualSense Edge").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            HStack {
                TextField("Search colors and editions", text: $search)
                Toggle("Sony photos", isOn: $photos).toggleStyle(.switch).controlSize(.small)
                    .help("Load official product photos from PlayStation servers")
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 10) {
                    ForEach(choices) { finish in
                        let selected = display.finish == finish
                        VStack(spacing: 3) {
                            Button {
                                display.manual = finish
                            } label: {
                                VStack(spacing: 4) {
                                    Group {
                                        if photos {
                                            AsyncImage(url: finish.image) { phase in
                                                if let photo = phase.image {
                                                    photo.resizable().scaledToFit()
                                                } else {
                                                    thumbnail(finish)
                                                }
                                            }
                                        } else {
                                            thumbnail(finish)
                                        }
                                    }.frame(height: 64)
                                    Text(finish.name).font(.caption.weight(.medium)).lineLimit(2)
                                        .multilineTextAlignment(.center).frame(height: 29)
                                }.frame(maxWidth: .infinity).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityLabel(finish.name)
                            Link("PlayStation ↗", destination: finish.page).font(.caption2)
                        }.padding(6).background(
                            selected ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.035),
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10).stroke(
                                selected ? Color.accentColor : Color.clear, lineWidth: 2))
                    }
                }.padding(3)
                if choices.isEmpty { Text("No matching finishes.").foregroundStyle(.secondary).padding() }
            }.frame(height: edge ? 146 : 286)
            Text(
                photos
                    ? "Photos load from PlayStation. A local preview appears if a photo is unavailable."
                    : "3D colors are approximate. Choose Sony photos to see the original artwork. Manual choices reset on reconnect."
            )
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(16).frame(width: 450)
            .onAppear { edge = display.finish?.edge ?? (display.model == .edge) }
            .onChange(of: edge) { _, _ in search = "" }
    }
    private func thumbnail(_ color: PadColor) -> some View {
        PadImage(pose: PadPose(connected: true, edge: color.edge, paint: color.paint), thumbnail: color.id)
    }
}
