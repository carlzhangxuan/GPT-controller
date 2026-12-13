import ControllerCore
import SwiftUI

extension Color {
    static let connected = Color(nsColor: .systemGreen)
}

struct PadDiagram: View {
    @Environment(\.colorScheme) private var scheme
    var keys: Set<PadKey>
    var left: Stick
    var right: Stick
    var connected: Bool
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 360, size.height / 218)
            context.translateBy(x: (size.width - 360 * scale) / 2, y: (size.height - 218 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            let dark = scheme == .dark
            let ink = Color(white: dark ? 0.07 : 0.15)
            let slate = Color(white: dark ? 0.28 : 0.36)
            let lit = Color.accentColor
            let white = Color(white: dark ? 0.42 : 0.985)
            let glyph = dark ? Color.white : slate
            let shadow = Color(white: dark ? 0.22 : 0.82)
            let line = Color(white: dark ? 0.55 : 0.69)
            func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> Path {
                Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
            }
            func circle(_ x: Double, _ y: Double, _ r: Double) -> Path {
                Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
            }
            func label(_ label: String, _ x: Double, _ y: Double, _ color: Color, _ size: Double) {
                let text = Text(label).font(.system(size: size, weight: .bold, design: .rounded)).foregroundColor(
                    color)
                context.draw(text, at: CGPoint(x: x, y: y))
            }
            for side in [true, false] {
                let x: Double = side ? 89 : 271
                let trigger: PadKey = side ? .l2 : .r2
                let shoulder: PadKey = side ? .l1 : .r1
                context.fill(rect(x - 22, 4, 44, 29, 10), with: .color(keys.contains(trigger) ? lit : ink))
                label(trigger.name, x, 14, .white, 11)
                context.fill(rect(x - 30, 23, 60, 22, 9), with: .color(keys.contains(shoulder) ? lit : slate))
                label(shoulder.name, x, 29, .white, 10)
            }
            var outer = Path()
            outer.move(to: CGPoint(x: 85, y: 37))
            outer.addCurve(
                to: CGPoint(x: 275, y: 37), control1: CGPoint(x: 130, y: 28), control2: CGPoint(x: 230, y: 28))
            outer.addCurve(
                to: CGPoint(x: 344, y: 189), control1: CGPoint(x: 318, y: 40), control2: CGPoint(x: 343, y: 115))
            outer.addCurve(
                to: CGPoint(x: 305, y: 202), control1: CGPoint(x: 344, y: 214), control2: CGPoint(x: 324, y: 219))
            outer.addLine(to: CGPoint(x: 257, y: 151))
            outer.addLine(to: CGPoint(x: 103, y: 151))
            outer.addLine(to: CGPoint(x: 55, y: 202))
            outer.addCurve(
                to: CGPoint(x: 16, y: 189), control1: CGPoint(x: 36, y: 219), control2: CGPoint(x: 16, y: 214))
            outer.addCurve(
                to: CGPoint(x: 85, y: 37), control1: CGPoint(x: 17, y: 115), control2: CGPoint(x: 42, y: 40))
            context.fill(
                outer,
                with: .linearGradient(
                    Gradient(colors: [white, Color(white: dark ? 0.32 : 0.94), shadow]),
                    startPoint: CGPoint(x: 180, y: 35), endPoint: CGPoint(x: 180, y: 212)))
            context.stroke(outer, with: .color(line), lineWidth: 1)
            var center = Path()
            center.move(to: CGPoint(x: 109, y: 44))
            center.addLine(to: CGPoint(x: 251, y: 44))
            center.addLine(to: CGPoint(x: 247, y: 87))
            center.addCurve(
                to: CGPoint(x: 295, y: 188), control1: CGPoint(x: 246, y: 110), control2: CGPoint(x: 276, y: 137))
            center.addLine(to: CGPoint(x: 257, y: 152))
            center.addLine(to: CGPoint(x: 103, y: 152))
            center.addLine(to: CGPoint(x: 65, y: 188))
            center.addCurve(
                to: CGPoint(x: 113, y: 87), control1: CGPoint(x: 84, y: 137), control2: CGPoint(x: 114, y: 110))
            center.closeSubpath()
            context.fill(center, with: .color(ink))
            context.fill(rect(115, 41, 130, 57, 12), with: .color(connected ? lit : line))
            context.fill(rect(118, 40, 124, 54, 10), with: .color(keys.contains(.touch) ? lit : white))
            for i in 0..<9 {
                let h: Double = [5, 12, 20, 11, 29, 19, 9, 16, 5][i]
                context.fill(
                    rect(Double(154 + 6 * i), 67 - h / 2, 3.6, h, 1.8),
                    with: .color(keys.contains(.touch) ? .white : (connected ? (dark ? .white : lit) : line)))
            }
            for i in 0..<7 {
                context.fill(circle(Double(165 + i * 5), 104, 1.2), with: .color(slate))
            }
            context.fill(rect(171, 127, 18, 4, 2), with: .color(connected ? lit : slate))
            for (key, x) in [(PadKey.create, 104.0), (.options, 256.0)] {
                context.fill(rect(x - 3.5, 51, 7, 14, 3.5), with: .color(keys.contains(key) ? lit : line))
            }
            for (key, x, y) in [(PadKey.up, 78.0, 68.0), (.left, 60, 86), (.down, 78, 104), (.right, 96, 86)] {
                let active = keys.contains(key)
                context.fill(rect(x - 8.5, y - 8.5, 17, 17, 4), with: .color(active ? lit : shadow))
                label(key.name, x, y, active ? .white : glyph, 12)
            }
            for (key, x, y) in [
                (PadKey.triangle, 282.0, 65.0), (.square, 261, 86), (.cross, 282, 107), (.circle, 303, 86),
            ] {
                let active = keys.contains(key)
                context.fill(circle(x, y, 12), with: .color(active ? lit : white))
                context.stroke(circle(x, y, 12), with: .color(active ? lit : line), lineWidth: 1)
                label(key.name, x, y, active ? .white : glyph, key == .cross ? 19 : 14)
            }
            for (key, x, axis) in [(PadKey.l3, 127.0, left), (.r3, 233.0, right)] {
                let cx = x + axis.x * 8
                let cy = 130 - axis.y * 8
                context.fill(circle(x, 130, 27), with: .color(ink))
                context.fill(circle(x, 130, 22), with: .color(.black.opacity(0.6)))
                context.fill(circle(cx, cy, 18), with: .color(keys.contains(key) ? lit : slate))
                context.stroke(circle(cx, cy, 14), with: .color(.white.opacity(0.22)), lineWidth: 1)
            }
        }
        .accessibilityLabel("Live controller input")
    }
}
