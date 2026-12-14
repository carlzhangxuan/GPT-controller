import SwiftUI

/// Top view of the US model in a 1000 × 420 design space. All interaction
/// is local to this picture. No input events are read from the keyboard.
struct AzothArtwork: View {
    var colors: [Color]
    var selected: UInt16? = nil
    var assigned: Set<UInt16> = []
    var select: ((UInt16) -> Void)? = nil
    @State private var hovered: UInt16?

    var body: some View {
        GeometryReader { frame in
            let layout = AzothLayout(size: frame.size)
            Canvas { context, _ in
                context.translateBy(x: layout.origin.x, y: layout.origin.y)
                context.scaleBy(x: layout.scale, y: layout.scale)
                let paint = AzothPaint(context: context)
                paint.casework()
                for key in AzothLayout.keys {
                    let tint = colors.indices.contains(key.column) ? colors[key.column] : .clear
                    paint.keycap(key, tint: tint, selected: selected != nil && selected == key.code,
                        hovered: hovered != nil && hovered == key.code,
                        assigned: key.code.map(assigned.contains) ?? false)
                }
            }
            .overlay {
                AzothOLEDArt()
                    .frame(width: 91 * layout.scale, height: 48 * layout.scale)
                    .clipShape(RoundedRectangle(cornerRadius: 3 * layout.scale))
                    .position(x: layout.origin.x + 887 * layout.scale, y: layout.origin.y + 46 * layout.scale)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onContinuousHover { state in
                if select != nil, case .active(let point) = state {
                    hovered = layout.code(at: point)
                } else {
                    hovered = nil
                }
            }
            .onTapGesture { point in
                if let code = layout.code(at: point) { select?(code) }
            }
            .accessibilityRepresentation {
                if let select {
                    ForEach(AzothLayout.keys.compactMap(\.code), id: \.self) { code in
                        Button(Shortcut.names[code] ?? "") { select(code) }
                            .accessibilityAddTraits(selected == code ? .isSelected : [])
                    }
                } else {
                    Text("ROG Azoth Extreme")
                }
            }
        }
    }
}

struct AzothLayout {
    struct Key {
        let name: String
        let code: UInt16?
        let column: Int
        let box: CGRect
    }

    let origin: CGPoint
    let scale: CGFloat
    init(size: CGSize) {
        scale = min(size.width / 1000, size.height / 420)
        origin = CGPoint(x: (size.width - 1000 * scale) / 2, y: (size.height - 420 * scale) / 2)
    }

    func code(at point: CGPoint) -> UInt16? {
        guard scale > 0 else { return nil }
        let local = CGPoint(x: (point.x - origin.x) / scale, y: (point.y - origin.y) / scale)
        return Self.keys.first { $0.box.contains(local) }?.code
    }

    static let keys: [Key] = {
        let codes = Dictionary(uniqueKeysWithValues: Shortcut.names.map { ($1, $0) })
        var keys: [Key] = []
        let pitch: CGFloat = 58
        func row(_ index: Int, _ names: String, widths: [String: CGFloat] = [:]) {
            var column: CGFloat = 0
            for name in names.split(separator: " ").map(String.init) {
                if name == "F1" { column += 0.5 }
                if ["F5", "F9"].contains(name) { column += 0.25 }
                if ["Ins", "Del", "PageUp", "PageDown"].contains(name) { column = 15.375 }
                if ["↑", "←"].contains(name) { column += 0.125 }
                let width = widths[name] ?? 1
                let offset: CGFloat = ["←", "↑", "↓", "→"].contains(name) ? 9 : 0
                let y = index == 0 ? 17 : CGFloat(index) * pitch + 32 + offset
                let box = CGRect(x: 25 + column * pitch, y: y, width: width * pitch, height: pitch)
                    .insetBy(dx: 1.65, dy: 1.65)
                keys.append(Key(name: name, code: codes[name], column: min(15, Int(column + width / 2)), box: box))
                column += width
            }
        }
        row(0, "Esc F1 F2 F3 F4 F5 F6 F7 F8 F9 F10 F11 F12")
        row(1, "` 1 2 3 4 5 6 7 8 9 0 - = Delete Ins", widths: ["Delete": 2])
        row(2, "Tab Q W E R T Y U I O P [ ] \\ Del", widths: ["Tab": 1.5, "\\": 1.5])
        row(3, "Caps A S D F G H J K L ; ' Return PageUp", widths: ["Caps": 1.75, "Return": 2.25])
        row(4, "Shift Z X C V B N M , . / RShift ↑ PageDown", widths: ["Shift": 2.25, "RShift": 1.75])
        row(5, "Ctrl Win Alt Space Opt Fn RCtrl ← ↓ →", widths: ["Ctrl": 1.25, "Win": 1.25, "Alt": 1.25, "Space": 6.25])
        return keys
    }()
}

private struct AzothPaint {
    let context: GraphicsContext
    private func gray(_ tone: Int) -> Color {
        let value = Double(tone) / 255
        return Color(red: value * 0.967, green: value, blue: value * 1.06)
    }

    private func finish(_ path: Path, _ levels: [Int], horizontal: Bool = false) {
        let box = path.boundingRect
        let start = CGPoint(x: box.minX, y: box.minY)
        let end = horizontal ? CGPoint(x: box.maxX, y: box.minY) : CGPoint(x: box.minX, y: box.maxY)
        context.fill(path, with: .linearGradient(Gradient(colors: levels.map(gray)), startPoint: start, endPoint: end))
    }

    func casework() {
        let aluminum = CGRect(x: 10, y: 5, width: 980, height: 395)
        let plate = Path(roundedRect: aluminum, cornerRadius: 13)
        var shade = context
        shade.addFilter(.blur(radius: 6))
        shade.fill(plate.offsetBy(dx: 0, dy: 10), with: .color(.black.opacity(0.37)))
        finish(plate.offsetBy(dx: 0, dy: 7), [22, 51, 23, 34, 19], horizontal: true)
        finish(plate, [75, 46, 36, 32, 46, 28])
        context.stroke(plate, with: .color(gray(20)), lineWidth: 1.5)
        let inset = Path(roundedRect: aluminum.insetBy(dx: 2.5, dy: 2.5), cornerRadius: 11)
        context.stroke(inset, with: .color(.white.opacity(0.34)), lineWidth: 1.2)
        for x: CGFloat in [13, 975] {
            let rail = CGRect(x: x, y: 18, width: 12, height: 366)
            finish(Path(roundedRect: rail, cornerRadius: 3), [18, 61, 45, 21], horizontal: true)
            var grooves = Path()
            for y in stride(from: rail.minY + 4, to: rail.maxY - 10, by: 5.5) {
                grooves.move(to: CGPoint(x: x + 1, y: y))
                grooves.addLine(to: CGPoint(x: x + 11, y: y + 7))
            }
            context.stroke(grooves.offsetBy(dx: 0, dy: 1.5), with: .color(.white.opacity(0.28)), lineWidth: 1)
            context.stroke(grooves, with: .color(.black.opacity(0.77)), lineWidth: 1.3)
        }
        let deck = Path(roundedRect: CGRect(x: 25, y: 15, width: 951, height: 376), cornerRadius: 7)
        finish(deck, [14, 23, 17, 11])
        context.stroke(deck, with: .color(.black), lineWidth: 1.5)
        let bezel = Path(roundedRect: CGRect(x: 839, y: 17, width: 96, height: 58), cornerRadius: 7)
        context.fill(bezel, with: .color(.black))
        context.stroke(bezel, with: .color(gray(82)), lineWidth: 1)
        let rocker = CGRect(x: 939, y: 18, width: 28, height: 56)
        finish(Path(roundedRect: rocker, cornerRadius: 4), [111, 70, 36, 23, 60, 21])
        for i in 0..<9 {
            let ridge = CGRect(x: 942, y: 30 + i * 4, width: 22, height: 2)
            finish(Path(roundedRect: ridge, cornerRadius: 1), [129, 14])
        }
    }

    private static let labels = ["Delete": "⌫", "PageUp": "PgUp", "PageDown": "PgDn", "Opt": "Alt",
        "RCtrl": "Ctrl", "RShift": "Shift", "Return": "Enter", "Win": "⊞", "Space": "—"]
    private static let shifted = Dictionary(uniqueKeysWithValues:
        zip("`1234567890-=[]\\;',./", "~!@#$%^&*()_+{}|:\"<>?").map { (String($0), String($1)) })

    func keycap(_ key: AzothLayout.Key, tint: Color, selected: Bool, hovered: Bool, assigned: Bool) {
        let box = key.box
        let light: Color = selected ? .cyan : tint
        let base = Path(roundedRect: box, cornerRadius: 6)
        let top = CGRect(x: box.minX + 4.4, y: box.minY + 2.1, width: box.width - 8.8, height: box.height - 10)
        let face = Path(roundedRect: top, cornerRadius: 4.5)
        // Soft switch light falls off into the exposed gaps of the deck.
        context.stroke(base, with: .color(light.opacity(selected ? 0.30 : 0.08)), lineWidth: 9)
        context.stroke(base, with: .color(light.opacity(selected ? 0.8 : 0.26)), lineWidth: 5.6)
        context.stroke(base, with: .color(light.opacity(0.56)), lineWidth: 2.5)
        finish(base, [88, 45, 29, 14, 22])
        let lip = Path(roundedRect: box.insetBy(dx: 1.4, dy: 1.35), cornerRadius: 5)
        finish(lip, [43, 64, 34, 60, 24], horizontal: true)
        let front = Path { path in
            path.move(to: CGPoint(x: top.minX, y: top.maxY - 3))
            path.addLine(to: CGPoint(x: box.minX + 2, y: box.maxY - 2))
            path.addLine(to: CGPoint(x: box.maxX - 2, y: box.maxY - 2))
            path.addLine(to: CGPoint(x: top.maxX, y: top.maxY - 3))
            path.closeSubpath()
        }
        finish(front, [44, 25, 16])
        let alt = key.name.count > 1 && !key.name.hasPrefix("F") && key.name != "Space"
        finish(face, alt ? [45, 33, 39] : [67, 47, 57])
        context.stroke(face, with: .color(.white.opacity(0.16)), lineWidth: 0.9)
        context.stroke(face.offsetBy(dx: 0, dy: 1), with: .color(light.opacity(0.21)), lineWidth: 0.8)
        if hovered || selected {
            context.fill(face, with: .color((selected ? light : .white).opacity(selected ? 0.38 : 0.14)))
            context.stroke(base, with: .color(.white.opacity(selected ? 1 : 0.62)), lineWidth: 2.5)
        }
        let center = CGPoint(x: top.midX, y: top.midY)
        let label = Self.labels[key.name] ?? key.name
        let secondary = Self.shifted[key.name]
        let size: CGFloat = secondary != nil ? 15 : label.count >= 4 ? 13 : label.count > 1 ? 15 : 20
        func legend(_ name: String, _ size: CGFloat, dy: CGFloat) {
            let location = CGPoint(x: center.x, y: center.y + dy)
            var text = context.resolve(Text(name).font(.system(size: size, weight: .semibold, design: .rounded)))
            text.shading = .color(.white)
            context.draw(text, at: location)
            text.shading = .color(light.opacity(selected ? 0 : 0.49))
            context.draw(text, at: location)
        }
        legend(label, size, dy: secondary == nil ? 0 : 8)
        if let secondary { legend(secondary, 14, dy: -9) }
        if assigned {
            let dot = Path(ellipseIn: CGRect(x: top.maxX - 10, y: top.minY + 3, width: 7, height: 7))
            context.fill(dot, with: .color(.cyan))
            context.stroke(dot, with: .color(.white), lineWidth: 1)
        }
    }
}
