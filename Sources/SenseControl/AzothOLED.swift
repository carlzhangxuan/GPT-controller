import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The product mockup, editor and exporter use the same 368 × 194 composition.
// Store the design once for this Mac, independently of application mappings.
private struct OLEDPreferences: DynamicProperty {
    @AppStorage("azoth.oled.style") var style = AzothDesign.Style.wave
    @AppStorage("azoth.oled.caption") var caption = ""
    var design: AzothDesign { AzothDesign(style: style, caption: caption) }
}

struct AzothOLEDArt: View {
    private var preferences = OLEDPreferences()
    var body: some View { preferences.design.aspectRatio(AzothDesign.ratio, contentMode: .fit) }
}

struct AzothOLEDEditor: View {
    private var preferences = OLEDPreferences()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("OLED designer").font(.headline)
                Spacer()
                Text("368 × 194 px").foregroundStyle(.secondary)
            }
            preferences.design.aspectRatio(AzothDesign.ratio, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Picker("Design", selection: preferences.$style) {
                ForEach(AzothDesign.Style.allCases, id: \.self) { style in Text(style.rawValue).tag(style) }
            }.labelsHidden().pickerStyle(.segmented)
            TextField("Optional text", text: Binding(get: { preferences.caption }, set: {
                preferences.caption = AzothDesign.singleLine($0)
            }))
            .textFieldStyle(.roundedBorder).accessibilityLabel("OLED text")
            HStack {
                Text("Local preview only").foregroundStyle(.secondary)
                Spacer()
                Button("Save PNG…") { save(preferences.design) }.buttonStyle(.borderedProminent)
            }
        }
        .font(.callout).padding(16).frame(width: 286)
    }

    @MainActor private func save(_ design: AzothDesign) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Azoth-\(design.style.rawValue).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try design.png().write(to: url, options: .atomic)
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "Couldn’t save the OLED image."
            alert.runModal()
        }
    }
}

struct AzothDesign: View {
    enum Style: String, CaseIterable { case wave = "Wave", halo = "Halo", spectrum = "Spectrum" }
    static let ratio = CGFloat(368) / 194
    let style: Style
    let caption: String

    static func singleLine(_ text: String) -> String {
        String(text.prefix(18).map { character in
            character.isNewline || character.unicodeScalars.contains { $0.properties.generalCategory == .control }
                ? Character(" ") : character
        })
    }

    @MainActor func png() throws -> Data {
        let renderer = ImageRenderer(content: frame(width: 368, height: 194))
        renderer.scale = 1
        renderer.isOpaque = true
        guard let image = renderer.cgImage,
            let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        return data
    }

    var body: some View {
        GeometryReader { bounds in
            ZStack {
                Color.black
                Canvas { context, _ in
                    context.translateBy(x: 184, y: 97)
                    if !caption.isEmpty && style != .halo { context.translateBy(x: 0, y: -19) }
                    context.blendMode = .plusLighter
                    context.drawLayer { glow in
                        glow.addFilter(.blur(radius: 9))
                        glow.opacity = 0.72
                        draw(in: &glow)
                    }
                    draw(in: &context)
                }
                if !caption.isEmpty {
                    Text(verbatim: caption).lineLimit(1).minimumScaleFactor(0.35)
                        .font(.system(size: 31, weight: .bold, design: .rounded))
                        .foregroundStyle(.white).shadow(color: .black, radius: 4)
                        .frame(width: style == .halo ? 155 : 328)
                        .offset(y: style == .halo ? 0 : 63)
                }
            }
            .frame(width: 368, height: 194).clipped()
            .scaleEffect(bounds.size.width / 368, anchor: .topLeading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(style.rawValue) OLED preview \(caption)")
    }

    private func draw(in context: inout GraphicsContext) {
        let cyan = Color(red: 0, green: 0.95, blue: 1)
        let violet = Color(red: 0.42, green: 0.15, blue: 1)
        let pink = Color(red: 1, green: 0.04, blue: 0.51)
        switch style {
        case .wave:
            let gradient = Gradient(colors: [cyan, .blue, violet, pink, .orange])
            for i in 0...28 {
                let t = Double(i) / 28
                var path = Path()
                path.move(to: CGPoint(x: -190, y: 12 - 20 * t))
                path.addCurve(to: CGPoint(x: 0, y: 17 - 28 * t),
                    control1: CGPoint(x: -128, y: 106 - 226 * t),
                    control2: CGPoint(x: -97, y: -169 + 310 * t))
                path.addCurve(to: CGPoint(x: 190, y: 8 - 23 * t),
                    control1: CGPoint(x: 79, y: 154 - 316 * t),
                    control2: CGPoint(x: 107, y: -129 + 251 * t))
                context.stroke(path, with: .linearGradient(gradient, startPoint: CGPoint(x: -184, y: 0),
                    endPoint: CGPoint(x: 184, y: 0)), lineWidth: i.isMultiple(of: 14) ? 2.6 : 0.95)
            }
        case .halo:
            let gradient = Gradient(colors: [.orange, pink, violet, cyan, .orange])
            for i in 0...19 {
                let t = Double(i) / 19
                var ring = context
                ring.rotate(by: .degrees(-24 + 48 * t))
                let r = 98 + 41 * t
                let ellipse = Path(ellipseIn: CGRect(x: -r, y: -74 + 32 * t, width: 2 * r, height: 148 - 64 * t))
                ring.stroke(ellipse, with: .conicGradient(gradient, center: .zero, angle: .degrees(-53)),
                    lineWidth: i == 0 || i == 19 ? 2.2 : 0.95)
            }
        case .spectrum:
            for i in -20...20 {
                let x = Double(i) / 20
                let envelope = 1 - pow(abs(x), 1.7)
                let height = 3 + envelope * (37 + 20 * sin(x * 13) + 12 * cos(x * 36))
                let hue = 0.45 + 0.46 * (x + 1) / 2
                let color = Color(hue: hue, saturation: 0.9, brightness: 1)
                let bar = CGRect(x: Double(i) * 8.5 - 2.8, y: -height, width: 5.6, height: 2 * height)
                context.fill(Path(roundedRect: bar, cornerRadius: 2.8), with: .color(color))
            }
        }
    }
}
