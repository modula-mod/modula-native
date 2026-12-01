import XCTest
@testable import Modula

@MainActor
final class Round58Tests: XCTestCase {
    func testHideThenUndoRestoresPost() {
        let store = PostStateStore()
        store.hideLocally("p1")
        XCTAssertTrue(store.isHidden("p1"))
        store.unhide("p1")
        XCTAssertFalse(store.isHidden("p1"))
    }
}
