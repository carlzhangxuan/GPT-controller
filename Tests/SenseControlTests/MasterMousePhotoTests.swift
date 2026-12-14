import XCTest
@testable import SenseControl

final class MasterMousePhotoTests: XCTestCase {
    @MainActor func testImageIsBundledAtTheExpectedResolution() throws {
        let image = try XCTUnwrap(MasterMousePhoto.image)
        let rep = try XCTUnwrap(image.representations.first)
        XCTAssertEqual(rep.pixelsWide, 2500)
        XCTAssertEqual(rep.pixelsHigh, 2160)
        XCTAssertTrue(rep.hasAlpha)
    }

    @MainActor func testEverySupportedButtonHasADistinctPositionOnTheProduct() {
        let points = MasterMousePhoto.centers
        XCTAssertEqual(Set(points.keys), Set(DesktopTrigger.mouseButtons + DesktopTrigger.boltButtons))
        for (key, point) in points {
            XCTAssertTrue(CGRect(x: 84, y: 110, width: 390, height: 249).contains(point))
            XCTAssertFalse(points.contains { $0.key != key && $0.value == point })
        }
    }
}
