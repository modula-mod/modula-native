import XCTest
@testable import Modula

@MainActor
final class Round39Tests: XCTestCase {
    func testCardStatePriority() {
        XCTAssertEqual(MolibooMarketCardState.resolve(updateVersion: "2.1.0", installed: true, owned: true), .update("2.1.0"))
        XCTAssertEqual(MolibooMarketCardState.resolve(updateVersion: nil, installed: true, owned: false), .installed)
        XCTAssertEqual(MolibooMarketCardState.resolve(updateVersion: nil, installed: false, owned: true), .owned)
        XCTAssertEqual(MolibooMarketCardState.resolve(updateVersion: nil, installed: false, owned: false), .locked)
    }

    func testCardStateCopy() {
        XCTAssertEqual(MolibooMarketCardState.update("1.2.0").label, "Update 1.2.0")
        XCTAssertEqual(MolibooMarketCardState.owned.label, "Owned · ready to install")
        XCTAssertEqual(MolibooMarketCardState.locked.symbol, "lock")
        XCTAssertEqual(MolibooMarketCardState.installed.symbol, "checkmark.circle.fill")
    }

    func testSelectionCounter() {
        XCTAssertNil(ComposeSelectionCounter.text(count: 0, max: 10))
        XCTAssertNil(ComposeSelectionCounter.text(count: 1, max: 1))
        XCTAssertEqual(ComposeSelectionCounter.text(count: 3, max: 10), "3/10")
    }
}
