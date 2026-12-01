import XCTest
@testable import Modula

@MainActor
final class Round38Tests: XCTestCase {
    func testFold() {
        XCTAssertFalse(CommentFold.isLong("Nice post!"))
        XCTAssertTrue(CommentFold.isLong(String(repeating: "word ", count: 90)))
        XCTAssertTrue(CommentFold.isLong((1...9).map(String.init).joined(separator: "\n")))
        XCTAssertFalse(CommentFold.isLong((1...8).map(String.init).joined(separator: "\n")))
    }

    func testFlashTiming() {
        XCTAssertGreaterThan(CommentFlashTiming.holdSeconds, 0.5)
        XCTAssertLessThan(CommentFlashTiming.holdSeconds, 3)
    }
}
