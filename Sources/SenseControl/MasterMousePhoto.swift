import SwiftUI

/// The original Logitech front three-quarter product image is bundled for offline use.
/// Points are in the gallery image's 560 pt reference width, including its transparent margins.
struct MasterMousePhoto: View {
    var highlight: Int?
    static let productPage = URL(string: "https://www.logitech.com/en-ca/shop/p/mx-master-4.910-007565")!
    static let image = AppResource.url("MXMaster4.png").flatMap { NSImage(contentsOf: $0) }
    static let centers: [Int: CGPoint] = [
        2: CGPoint(x: 180, y: 226), // scroll wheel
        3: CGPoint(x: 367, y: 198), // Back
        4: CGPoint(x: 339, y: 225), // Forward
        5: CGPoint(x: 342, y: 273), // Haptic Sense
        6: CGPoint(x: 303, y: 256), // Gesture
    ]

    var body: some View {
        GeometryReader { proxy in
            if let image = Self.image {
                // Size the visible product, leaving the original pixels unchanged.
                let scale = min(proxy.size.width / 420, proxy.size.height / 282)
                let reference = CGSize(width: 560, height: 560 * 2160 / 2500.0)
                let mid = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2 + 8 * scale)
                Image(nsImage: image)
                    .resizable().interpolation(.high)
                    .frame(width: reference.width * scale, height: reference.height * scale)
                    .shadow(color: .black.opacity(0.22), radius: 9, y: 10)
                    .position(mid)
                if let highlight, let center = Self.centers[highlight] {
                    let size = markerSize(highlight)
                    Capsule()
                        .fill(.cyan.opacity(0.22))
                        .overlay(Capsule().stroke(.white, lineWidth: 1.5))
                        .overlay(Capsule().inset(by: 2).stroke(.cyan, lineWidth: 2))
                        .frame(width: size.width * scale, height: size.height * scale)
                        .rotationEffect(.degrees(-42))
                        .shadow(color: .cyan.opacity(0.7), radius: 5)
                        .position(x: mid.x + (center.x - reference.width / 2) * scale,
                                  y: mid.y + (center.y - reference.height / 2) * scale)
                }
            } else {
                Text("Product image unavailable").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Logitech MX Master 4 in graphite")
    }

    private func markerSize(_ number: Int) -> CGSize {
        switch number {
        case 2: return CGSize(width: 86, height: 33)
        case 5: return CGSize(width: 44, height: 44)
        default: return CGSize(width: 45, height: 18)
        }
    }
}
