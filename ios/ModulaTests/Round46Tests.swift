import XCTest
@testable import Modula

@MainActor
final class Round46Tests: XCTestCase {
    func testMainActorMemosStillAnswer() {
        XCTAssertEqual(MessageOneTimeCode.extract("Your code is 123456"), "123456")
        XCTAssertNil(MessageOneTimeCode.extract("no digits here"))
        let a = MessageLinkText.attributed("see modula.app/help")
        XCTAssertEqual(MessageLinkText.attributed("see modula.app/help"), a)
    }

    func testLastVisitHelpers() {
        HomeLastVisit.installObserverIfNeeded()
        HomeLastVisit.installObserverIfNeeded() // idempotent
        let now = Date()
        XCTAssertFalse(HomeLastVisit.detail(since: now.addingTimeInterval(-7200), now: now).isEmpty)
    }

    func testActivitySignatureNoticesNewPost() {
        let base: [(id: String, createdAt: Date)] = [("x", .now), ("y", .now), ("z", .now)]
        let first = ProfileActivity.grid(for: "r46", posts: base)
        let second = ProfileActivity.grid(for: "r46", posts: [("w", .now)] + base)
        XCTAssertEqual(first.total, 3)
        XCTAssertEqual(second.total, 4)
    }
}
