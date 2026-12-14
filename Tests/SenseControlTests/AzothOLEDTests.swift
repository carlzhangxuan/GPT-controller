import AppKit
import XCTest
@testable import SenseControl

final class AzothOLEDTests: XCTestCase {
    func testCaptionIsShortSingleLineAndPreservesComposedCharacters() {
        XCTAssertEqual(AzothDesign.singleLine("Hello\nTokyo\t🕹️"), "Hello Tokyo 🕹️")
        XCTAssertEqual(AzothDesign.singleLine(String(repeating: "👩‍💻", count: 20)), String(repeating: "👩‍💻", count: 18))
    }

    @MainActor func testEachDesignExportsDistinctNativeSizePNGWithOptionalCaption() throws {
        var exports = Set<Data>()
        for style in AzothDesign.Style.allCases {
            for caption in ["", "Sense"] {
                let data = try AzothDesign(style: style, caption: caption).png()
                XCTAssertEqual(Array(data.prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10])
                let image = try XCTUnwrap(NSBitmapImageRep(data: data))
                XCTAssertEqual(image.pixelsWide, 368)
                XCTAssertEqual(image.pixelsHigh, 194)
                XCTAssertTrue(exports.insert(data).inserted)
            }
        }
    }
}
