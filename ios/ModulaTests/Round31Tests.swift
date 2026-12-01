import XCTest
@testable import Modula

@MainActor
final class Round31Tests: XCTestCase {
    func testHandleCopyText() {
        XCTAssertEqual(ProfileHandleCopy.text(handle: "andy"), "@andy")
        XCTAssertGreaterThan(ProfileHandleCopy.confirmSeconds, 0.5)
    }

    func testExactCountText() {
        let text = ProfileCountExact.text(12_431, label: "Followers")
        XCTAssertTrue(text.hasSuffix("Followers · Copy"))
        XCTAssertTrue(text.contains("12"))
        XCTAssertTrue(text.contains("431"))
    }

    func testBioCacheReturnsSameValue() {
        let bio = "Hello #modula @andy"
        let a = ProfileBioCache.attributed(bio)
        let b = ProfileBioCache.attributed(bio)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a, PostTextLinks.attributed(bio))
        XCTAssertEqual(String(ProfileBioCache.attributed("Other").characters), "Other")
    }

    func testInlineToastDefaults() {
        let toast = ModulaInlineToast(text: "Saved")
        XCTAssertNil(toast.symbol)
        XCTAssertEqual(toast.minHeight, 38)
        XCTAssertTrue(toast.announces)
    }
}
