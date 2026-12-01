import XCTest
@testable import Modula

@MainActor
final class Round33Tests: XCTestCase {
    func testCountFormatUnchanged() {
        XCTAssertEqual(PostActions.formatCount(0), "0")
        XCTAssertEqual(PostActions.formatCount(999), "999")
        XCTAssertEqual(PostActions.formatCount(1_000), "1.0K")
        XCTAssertEqual(PostActions.formatCount(1_260), "1.3K")
        XCTAssertEqual(PostActions.formatCount(10_000), "10K")
        XCTAssertEqual(PostActions.formatCount(12_400), "12.4K")
    }

    func testBurstGeometry() {
        let start = PostLikeBurst.offset(index: 0, progress: 0)
        XCTAssertEqual(start.width, 0, accuracy: 0.001)
        XCTAssertEqual(start.height, 0, accuracy: 0.001)
        let up = PostLikeBurst.offset(index: 0, progress: 1)
        XCTAssertEqual(up.width, 0, accuracy: 0.001)
        XCTAssertEqual(up.height, -PostLikeBurst.radius, accuracy: 0.001)
    }

    func testBurstOpacityIsZeroAtRest() {
        XCTAssertEqual(PostLikeBurst.opacity(0), 0, accuracy: 0.0001)
        XCTAssertEqual(PostLikeBurst.opacity(1), 0, accuracy: 0.0001)
        XCTAssertEqual(PostLikeBurst.opacity(0.5), 1, accuracy: 0.0001)
    }
}
