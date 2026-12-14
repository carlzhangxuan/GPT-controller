import XCTest
@testable import SenseControl

final class AzothArtworkTests: XCTestCase {
    func testANSIKeysOnlyOfferRealShortcutCodes() {
        let keys = AzothLayout.keys
        XCTAssertEqual(keys.count, 81)
        XCTAssertEqual(keys.compactMap(\.code).count, 71)
        XCTAssertEqual(Set(keys.compactMap(\.code)), Set(Shortcut.names.keys).subtracting([115, 119])) // Home, End
        XCTAssertEqual(keys.filter { $0.code == nil }.map(\.name),
            ["Ins", "Caps", "Shift", "RShift", "Ctrl", "Win", "Alt", "Opt", "Fn", "RCtrl"])
        XCTAssertTrue(keys.allSatisfy { (0..<16).contains($0.column) })
        XCTAssertEqual(keys.first { $0.name == "Delete" }?.code, 51)
        XCTAssertEqual(keys.first { $0.name == "Del" }?.code, 117)
    }

    func testArtworkAndHitTargetsUseTheSameScaledFrame() {
        for size in [CGSize(width: 805, height: 375), CGSize(width: 560, height: 198)] {
            let layout = AzothLayout(size: size)
            for key in AzothLayout.keys {
                let center = CGPoint(x: key.box.midX * layout.scale + layout.origin.x,
                    y: key.box.midY * layout.scale + layout.origin.y)
                XCTAssertEqual(layout.code(at: center), key.code, key.name)
            }
            XCTAssertNil(layout.code(at: .zero))
            let oled = CGPoint(x: 887 * layout.scale + layout.origin.x, y: 46 * layout.scale + layout.origin.y)
            XCTAssertNil(layout.code(at: oled))
        }
        XCTAssertNil(AzothLayout(size: .zero).code(at: .zero))
    }

    func testOffsetArrowsAndSeparatedFunctionRowHaveNoOverlaps() {
        for (index, key) in AzothLayout.keys.enumerated() {
            for other in AzothLayout.keys.dropFirst(index + 1) {
                XCTAssertFalse(other.box.intersects(key.box), "\(key.name) overlaps \(other.name)")
            }
        }
    }
}
