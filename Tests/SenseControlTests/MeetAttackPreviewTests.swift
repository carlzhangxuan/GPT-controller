import XCTest

@testable import SenseControl

final class MeetAttackPreviewTests: XCTestCase {
    func testDistinctIntensityAndNonColorCues() {
        XCTAssertEqual(ComebackTone.allCases.map { $0.badge.power }, [1, 2, 3, 4])
        XCTAssertEqual(Set(ComebackTone.allCases.map { $0.badge.face }).count, 4)
    }

    func testEveryLanguageHasACompleteExchangeAtEachLevel() {
        XCTAssertEqual(Set(DemoLanguage.allCases.map(\.attack)).count, DemoLanguage.allCases.count)
        for language in DemoLanguage.allCases {
            let samples = ComebackTone.allCases.map { language.reply($0) }
            XCTAssertFalse(language.attack.isEmpty)
            XCTAssertEqual(Set(samples).count, 4)
            XCTAssertTrue(samples.allSatisfy { !$0.isEmpty && $0 != language.attack })
        }
    }
}
