import SwiftUI

/// A local three-quarter product view. Highlights use DesktopTrigger’s
/// middle, back, forward, Haptic Sense and gesture identifiers.
struct MasterMouseArtwork: View {
    var highlight: Int? = nil

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 408, size.height / 306)
            context.translateBy(x: (size.width - 408 * scale) / 2, y: (size.height - 306 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            MasterDrawing(context: context, highlight: highlight).draw()
        }
        .accessibilityLabel("MX Master 4")
    }
}

private struct MasterDrawing {
    let context: GraphicsContext
    let highlight: Int?

    private typealias Curve = (CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)
    private func shape(_ x: CGFloat, _ y: CGFloat, _ curves: Curve...) -> Path {
        Path { path in
            path.move(to: CGPoint(x: x, y: y))
            for (a, b, c, d, e, f) in curves {
                path.addCurve(to: CGPoint(x: e, y: f), control1: CGPoint(x: a, y: b), control2: CGPoint(x: c, y: d))
            }
        }
    }

    private func graphite(_ level: Int) -> Color {
        let v = Double(level) / 255
        return Color(red: v * 0.958, green: v, blue: v * 1.049)
    }

    private func finish(_ shape: Path, _ start: CGPoint, _ end: CGPoint, _ levels: Int...) {
        context.fill(shape, with: .linearGradient(Gradient(colors: levels.map(graphite)), startPoint: start, endPoint: end))
    }

    private func shade(_ shape: Path, _ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ levels: Int...) {
        context.fill(shape, with: .radialGradient(Gradient(colors: levels.map(graphite)), center: CGPoint(x: x, y: y),
            startRadius: 0, endRadius: radius))
    }

    private func seam(_ shape: Path, _ width: CGFloat = 1.5, _ gleam: Double = 0.18) {
        context.stroke(shape.offsetBy(dx: 0, dy: 1), with: .color(.white.opacity(gleam)), lineWidth: width)
        context.stroke(shape, with: .color(graphite(12)), lineWidth: width)
    }

    func draw() {
        let shell = shape(49, 94,
            (46, 73, 103, 39, 158, 34), (227, 26, 318, 65, 352, 148),
            (379, 215, 301, 260, 236, 270), (191, 279, 91, 242, 49, 197),
            (29, 175, 51, 140, 49, 94))
        var shadow = context
        shadow.addFilter(.blur(radius: 9))
        shadow.fill(shell.offsetBy(dx: 3, dy: 10), with: .color(.black.opacity(0.34)))
        shade(shell, 148, 120, 179, 58, 27, 11)
        let base = shape(51, 96, (53, 144, 31, 170, 53, 194), (92, 236, 186, 273, 236, 265),
            (291, 257, 371, 210, 354, 158), (309, 82, 113, 49, 51, 96))
        shade(base, 104, 202, 134, 95, 53, 23)
        context.stroke(base, with: .color(.white.opacity(0.2)), lineWidth: 0.85)
        thumbRest()
        palm()
        keys()
        sideButtons()
    }

    private func thumbRest() {
        let panel = shape(64, 117, (78, 154, 51, 167, 66, 189), (90, 219, 170, 249, 204, 244),
            (209, 213, 185, 180, 168, 148), (129, 133, 87, 116, 64, 117))
        finish(panel, .init(x: 108, y: 145), .init(x: 72, y: 220), 19, 33, 74, 92)
        seam(panel, 1.1)
        var grain = context
        grain.clip(to: panel)
        var dimples = Path()
        for row in 0..<32 {
            for col in 0..<33 {
                let x = CGFloat(col) * 4.9 + 58 + CGFloat(row % 2) * 2.45
                let y = CGFloat(row) * 4.1 + 104 + 0.4 * (x - 53)
                dimples.addEllipse(in: CGRect(x: x, y: y, width: 1.6, height: 1.15))
            }
        }
        grain.fill(dimples.offsetBy(dx: 0, dy: 0.75), with: .color(.white.opacity(0.10)))
        grain.fill(dimples, with: .color(.black.opacity(0.36)))
        if highlight == 5 { illuminate(panel, in: context) }
        for i in 0..<12 {
            let a = CGFloat(i) * .pi / 6
            let x = 111 + 11 * cos(a)
            let y = 184 + 8 * sin(a) + 3 * cos(a)
            context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 2.25, height: 2.05)),
                with: .color(highlight == 5 ? .white : graphite(115)))
        }
    }

    private func palm() {
        let body = shape(50, 94,
            (51, 72, 107, 38, 156, 34), (223, 25, 305, 61, 343, 135),
            (383, 211, 294, 252, 243, 257), (206, 259, 186, 233, 184, 197),
            (181, 169, 169, 161, 135, 147), (89, 129, 55, 129, 50, 94))
        shade(body, 195, 70, 188, 120, 99, 78, 46, 19)
        var finish = context
        finish.clip(to: body)
        finish.fill(body, with: .linearGradient(Gradient(colors: [.clear, .clear, .black.opacity(0.54)]),
            startPoint: .init(x: 245, y: 107), endPoint: .init(x: 160, y: 172)))
        finish.fill(body, with: .radialGradient(Gradient(colors: [.white.opacity(0.12), .clear]),
            center: .init(x: 244, y: 93), startRadius: 0, endRadius: 85))
        context.stroke(body, with: .color(.white.opacity(0.13)), lineWidth: 1)
        let breakLine = shape(192, 229, (186, 211, 215, 184, 155, 142),
            (179, 112, 209, 87, 240, 73), (276, 64, 300, 84, 319, 101))
        seam(breakLine, 1.1)
        var logo = context
        logo.translateBy(x: 266, y: 137)
        logo.rotate(by: .degrees(-36))
        logo.scaleBy(x: 1, y: 0.83)
        logo.draw(Text("logi").font(.system(size: 24.5, weight: .semibold, design: .rounded))
            .kerning(-1.1).foregroundColor(graphite(165)), at: .zero)
    }

    private func keys() {
        let shell = shape(49, 94, (43, 67, 97, 38, 157, 33), (210, 27, 282, 49, 317, 99),
            (281, 62, 230, 50, 155, 142), (103, 117, 49, 134, 49, 94))
        shade(shell, 103, 39, 154, 76, 51, 13)
        let left = shape(50, 90, (49, 76, 72, 57, 101, 49),
            (129, 46, 167, 67, 192, 99), (180, 110, 166, 124, 155, 138),
            (107, 108, 51, 122, 50, 90))
        finish(left, .init(x: 126, y: 56), .init(x: 93, y: 117), 101, 119, 109, 71)
        context.stroke(left, with: .color(.white.opacity(0.21)), lineWidth: 0.85)
        let right = shape(112, 45, (175, 20, 258, 39, 306, 87), (276, 63, 244, 60, 221, 81),
            (181, 51, 145, 43, 112, 45))
        finish(right, .init(x: 208, y: 24), .init(x: 196, y: 76), 45, 75, 98)
        context.stroke(right, with: .color(.white.opacity(0.16)), lineWidth: 0.8)
        let spine = shape(105, 47, (140, 39, 192, 61, 211, 77), (226, 89, 204, 102, 196, 94),
            (171, 65, 133, 48, 105, 47))
        shade(spine, 207, 89, 109, 49, 40, 22)
        let mode = shape(185, 79, (180, 74, 190, 68, 197, 72), (202, 75, 208, 79, 209, 82),
            (211, 85, 204, 91, 200, 88), (195, 85, 191, 82, 185, 79))
        finish(mode, .init(x: 199, y: 73), .init(x: 193, y: 86), 95, 65)
        seam(mode, 1)
        wheel(x: 154, y: 54, angle: 22, length: 47, width: 17, main: true)
        wheel(x: 131, y: 123, angle: 21, length: 47, width: 18, main: false)
        let led = Path(ellipseIn: CGRect(x: 198, y: 125, width: 4.7, height: 4))
        context.fill(led, with: .color(Color(red: 0.52, green: 1, blue: 0.65)))
        context.stroke(led, with: .color(graphite(47)), lineWidth: 0.6)
    }

    private func wheel(x: CGFloat, y: CGFloat, angle: Double, length: CGFloat, width: CGFloat, main: Bool) {
        var metal = context
        metal.translateBy(x: x, y: y)
        metal.rotate(by: .degrees(angle))
        let rim = CGRect(x: -length/2, y: -width/2, width: length, height: width)
        let seat = rim.insetBy(dx: -3.8, dy: -3.3).offsetBy(dx: 0, dy: main ? 7 : 0)
        let outline = Path(roundedRect: seat, cornerRadius: 8)
        metal.fill(outline.offsetBy(dx: 0, dy: 1.1), with: .color(.white.opacity(0.3)))
        metal.fill(outline, with: .color(graphite(14)))
        let wheel: Path
        if main {
            wheel = shape(-24, 4, (-20, -17, 18, -20, 24, -3),
                (24, 3, 23, 8, 22, 13), (18, 6, -11, 4, -23, 18), (-24, 16, -24, 9, -24, 4))
            let hub = shape(-23, 18, (-15, 2, 20, 4, 22, 13), (11, 20, -13, 20, -23, 18))
            metal.fill(hub, with: .linearGradient(Gradient(colors: [65, 116, 87, 40].map(graphite)),
                startPoint: .init(x: -18, y: 8), endPoint: .init(x: 19, y: 15)))
            metal.stroke(hub, with: .color(.black.opacity(0.7)), lineWidth: 0.6)
        } else {
            wheel = Path(roundedRect: rim, cornerRadius: 4)
        }
        let housing = metal
        metal.clip(to: wheel)
        let axis = main ? CGPoint(x: length / 2, y: 0) : CGPoint(x: 0, y: width / 2)
        metal.fill(wheel, with: .linearGradient(Gradient(colors: [62, 116, 215, 245, 176, 89, 63, 117, 84].map(graphite)),
            startPoint: .init(x: -axis.x, y: -axis.y), endPoint: axis))
        var ribs = Path()
        for i in -9...9 {
            let position = sin(CGFloat(i) * .pi / 20)
            if main {
                let dx = position * length / 2
                let edge = 10 - 7 * sqrt(1 - position * position) - 3 * position
                ribs.move(to: .init(x: dx, y: edge - 14))
                ribs.addLine(to: .init(x: dx, y: edge + 2))
            } else {
                let dy = position * width / 2
                ribs.move(to: .init(x: rim.minX + 2, y: dy))
                ribs.addLine(to: .init(x: rim.maxX - 2, y: dy))
            }
        }
        metal.stroke(ribs.offsetBy(dx: 0.6, dy: 0.5), with: .color(.white.opacity(0.45)), lineWidth: 0.8)
        metal.stroke(ribs, with: .color(.black.opacity(0.67)), lineWidth: 0.88)
        metal.stroke(wheel, with: .color(.white.opacity(0.33)), lineWidth: 1.2)
        if main {
            if highlight == 2 { illuminate(wheel, in: housing) }
        } else {
            let hub = Path(ellipseIn: CGRect(x: rim.maxX - 6, y: rim.minY, width: 6.5, height: width))
            housing.fill(hub, with: .color(graphite(50)))
            housing.stroke(hub, with: .color(.white.opacity(0.26)), lineWidth: 0.85)
        }
    }

    private func sideButtons() {
        let gesture = shape(76, 123, (83, 126, 89, 127, 96, 128), (99, 137, 95, 143, 92, 144),
            (85, 143, 77, 139, 76, 123))
        let forward = shape(99, 129, (109, 131, 121, 135, 133, 139), (133, 144, 130, 150, 126, 152),
            (114, 148, 104, 144, 96, 143), (100, 141, 101, 133, 99, 129))
        let back = shape(135, 140, (149, 145, 161, 151, 169, 159), (176, 168, 167, 173, 159, 168),
            (148, 161, 137, 156, 128, 153), (133, 150, 135, 145, 135, 140))
        for (id, shape) in [(6, gesture), (4, forward), (3, back)] {
            let bounds = shape.boundingRect
            finish(shape, .init(x: bounds.midX, y: bounds.minY), .init(x: bounds.midX - 6, y: bounds.maxY),
                92, 49, 32)
            seam(shape, 1.25)
            if id == highlight { illuminate(shape, in: context) }
        }
    }

    private func illuminate(_ shape: Path, in context: GraphicsContext) {
        var glow = context
        glow.addFilter(.blur(radius: 6))
        glow.fill(shape, with: .color(.cyan.opacity(0.9)))
        context.fill(shape, with: .color(.cyan.opacity(0.6)))
        context.stroke(shape, with: .color(.white.opacity(0.95)), lineWidth: 1.5)
    }
}
