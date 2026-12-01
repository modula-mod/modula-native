import XCTest
@testable import Modula

@MainActor
final class Round21Tests: XCTestCase {
    func testSectionHeaderDefaultsToTitleStyleWithNoExtras() {
        let header = ModulaSectionHeader(title: "Trending")
        XCTAssertEqual(header.style, .title)
        XCTAssertNil(header.symbol)
        XCTAssertNil(header.count)
        XCTAssertNil(header.action)
        XCTAssertNil(header.actionTitle)
    }

    func testSectionHeaderCarriesCapsuleCountAndAction() {
        var tapped = false
        let chip = ModulaSectionHeader(title: "Pinned", symbol: "pin.fill", count: 3, style: .capsule)
        XCTAssertEqual(chip.style, .capsule)
        XCTAssertEqual(chip.count, 3)
        let rail = ModulaSectionHeader(title: "Featured", symbol: "shippingbox.fill", action: { tapped = true })
        rail.action?()
        XCTAssertTrue(tapped)
    }

    func testEmptyStateKeepsPositionalPrefixAndDefaults() {
        let empty = ModulaEmptyState(title: "Nothing", message: "Yet", symbol: "tray")
        XCTAssertTrue(empty.fillsHeight)
        XCTAssertNil(empty.primaryTitle)
        XCTAssertNil(empty.primaryIdentifier)
        XCTAssertNil(empty.mood)
    }

    func testEmptyMoodStillFollowsSymbol() {
        XCTAssertEqual(MolibooEmptyMood.mood(for: "magnifyingglass"), .curious)
        XCTAssertEqual(MolibooEmptyMood.mood(for: "tray"), .sleepy)
        XCTAssertEqual(MolibooEmptyMood.mood(for: "bubble.left.and.bubble.right.fill"), .wave)
    }
}
