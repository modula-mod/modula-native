import XCTest
@testable import Modula

@MainActor
final class Round23Tests: XCTestCase {
    func testChipDefaultsAndVariants() {
        let plain = ModulaChip(title: "All") {}
        XCTAssertFalse(plain.selected)
        XCTAssertEqual(plain.size, .regular)
        XCTAssertNil(plain.symbol)
        let info = ModulaChip(title: "Private by default", symbol: "lock", size: .large)
        XCTAssertNil(info.action, "no action renders a static info pill")
        var tapped = false
        let reply = ModulaChip(title: "Reply", selected: true, symbol: "arrowshape.turn.up.left.fill", size: .small) { tapped = true }
        reply.action?()
        XCTAssertTrue(tapped)
        XCTAssertEqual(reply.size, .small)
    }

    func testPageTitleOptionalParts() {
        let title = ModulaPageTitle(title: "Storage", subtitle: "More room for what matters.")
        XCTAssertEqual(title.title, "Storage")
        XCTAssertFalse(title.showsWordmark)
        XCTAssertNil(title.note)
        let community = ModulaPageTitle(title: "Communities", note: "Preview", showsWordmark: true)
        XCTAssertTrue(community.showsWordmark)
        XCTAssertEqual(community.note, "Preview")
    }

    func testListRowInsetsAndStaticRows() {
        let row = ModulaListRow(title: "Muted words", subtitle: nil, symbol: "text.badge.xmark", insets: true, action: {})
        XCTAssertTrue(row.insets)
        XCTAssertNotNil(row.action)
        let still = ModulaListRow(title: "Static", subtitle: "No action", symbol: "info.circle")
        XCTAssertFalse(still.insets)
        XCTAssertNil(still.action)
    }

    func testSettingsTileRowsAreTheSharedRow() {
        // Phase 2: the Settings tile family (SettingsTileRow, also spelled
        // SettingsNavigationRow) folded into ModulaListRow as the
        // .settingsTile style — same arguments, one shared type.
        let row = ModulaListRow(title: "Privacy", symbol: "hand.raised", action: {}, style: .settingsTile)
        XCTAssertEqual(row.style, .settingsTile)
        XCTAssertNil(row.subtitle)
        XCTAssertNil(row.showsChevron, "nil keeps the style's own chevron rule (shown for tiles)")
        XCTAssertNotNil(row.action)
    }

    func testBackToTopVisibilityStillHysteretic() {
        XCTAssertTrue(ModulaBackToTopVisibility.next(visible: false, offset: 1700, viewport: 800))
        XCTAssertTrue(ModulaBackToTopVisibility.next(visible: true, offset: 900, viewport: 800))
    }
}
