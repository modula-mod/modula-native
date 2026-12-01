import XCTest
@testable import Modula

@MainActor
final class Round50Tests: XCTestCase {
    func testCommentFilterCopy() {
        XCTAssertEqual(CommentFilter.allCases, [.everyone, .author, .mine])
        XCTAssertEqual(CommentFilter.author.title, "Post Author")
        XCTAssertFalse(CommentFilter.mine.symbol.isEmpty)
    }

    func testMemoTracksFilter() {
        let memo = CommentListMemo()
        XCTAssertEqual(memo.filter, .everyone)
        memo.filter = .mine
        XCTAssertEqual(memo.filter, .mine)
    }
}
