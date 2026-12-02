import XCTest
@testable import Modula

@MainActor
final class Round60Tests: XCTestCase {
    /// The reaction badge row may only tuck into a bubble's bottom padding (≈9–10 pt), never its text.
    func testReactionBadgeNeverCoversText() {
        let stackSpacing: CGFloat = 6
        let overlap = -(MessageReactionsRow.tuck + stackSpacing)
        XCTAssertGreaterThanOrEqual(overlap, 0)
        XCTAssertLessThanOrEqual(overlap, 6)
        XCTAssertGreaterThan(MessageReactionsRow.cornerInset, 0)
    }

    /// Phone and options share one glyph cell size inside the header's glass group.
    func testHeaderGlyphCellsMatch() {
        XCTAssertEqual(CallHeaderButtons.cell, 40)
    }

    /// The shared header group standardises on the same 40 pt cell.
    func testSharedHeaderActionGroupCellIs40() {
        XCTAssertEqual(ModulaHeaderActionGroup.cell, 40)
    }

    func testSharedHeaderActionGroupItemSpacingIs4() {
        XCTAssertEqual(ModulaHeaderActionGroup.itemSpacing, 4)
    }

    func testReactionAccessibilityLabels() {
        let mine = MessageReaction(emoji: "👍", count: 1, mine: true)
        XCTAssertEqual(MessageReactionsRow.accessibilityLabel(mine), "Your 👍 reaction")
    }
}
