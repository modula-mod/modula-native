import XCTest
@testable import Modula

@MainActor
final class Round24Tests: XCTestCase {
    func testSeekZones() {
        XCTAssertEqual(ReelSeekZone.side(for: 10, width: 400), .back)
        XCTAssertEqual(ReelSeekZone.side(for: 390, width: 400), .forward)
        XCTAssertNil(ReelSeekZone.side(for: 200, width: 400), "the middle still likes")
        XCTAssertNil(ReelSeekZone.side(for: 10, width: 0))
        XCTAssertEqual(ReelSeekSide.back.seconds, -5)
        XCTAssertEqual(ReelSeekSide.forward.seconds, 5)
    }

    func testReelTimeFormat() {
        XCTAssertEqual(ReelTime.format(5), "0:05")
        XCTAssertEqual(ReelTime.format(75.9), "1:15")
        XCTAssertEqual(ReelTime.format(3725), "1:02:05")
        XCTAssertEqual(ReelTime.format(-3), "0:00")
        XCTAssertEqual(ReelTime.format(.nan), "0:00")
    }
}
