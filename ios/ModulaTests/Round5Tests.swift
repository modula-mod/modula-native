import XCTest
@testable import Modula

/// Round 5: Settings, App Lock, Browser, Product Hub, Moliboo 2D, onboarding and app-wide speed.
final class Round5Tests: XCTestCase {
    // MARK: Browser — Resume reading

    func testReadingPositionPageKeyIgnoresFragmentWwwAndTrailingSlash() {
        let a = ModulaBrowserReadingPosition.pageKey(URL(string: "https://www.Example.com/news/story/#comments")!)
        let b = ModulaBrowserReadingPosition.pageKey(URL(string: "https://example.com/news/story")!)
        XCTAssertEqual(a, b)
        XCTAssertEqual(b, "example.com/news/story")
        XCTAssertNotEqual(
            ModulaBrowserReadingPosition.pageKey(URL(string: "https://example.com/a?page=2")!),
            ModulaBrowserReadingPosition.pageKey(URL(string: "https://example.com/a?page=3")!)
        )
        XCTAssertNil(ModulaBrowserReadingPosition.pageKey(URL(string: "mailto:hi@example.com")!))
    }

    func testReadingPositionKeepsDeepOffsetsMostRecentFirstAndForgetsTheTop() {
        typealias R = ModulaBrowserReadingPosition
        var list = R.updated([], page: "a", offset: 1_200, contentHeight: 4_000)
        list = R.updated(list, page: "b", offset: 3_000, contentHeight: 6_000)
        XCTAssertEqual(list.map(\.page), ["b", "a"])
        XCTAssertEqual(list[0].fraction, 0.5, accuracy: 0.001)
        // Back near the top: forgotten.
        list = R.updated(list, page: "b", offset: 120, contentHeight: 6_000)
        XCTAssertEqual(list.map(\.page), ["a"])
    }

    func testReadingPositionIsCapped() {
        typealias R = ModulaBrowserReadingPosition
        var list: [R.Entry] = []
        for i in 0..<(R.capacity + 10) { list = R.updated(list, page: "p\(i)", offset: 900, contentHeight: 2_000) }
        XCTAssertEqual(list.count, R.capacity)
        XCTAssertEqual(list.first?.page, "p\(R.capacity + 9)")
    }

    func testReadingPositionRoundTripsThroughDefaults() {
        let defaults = UserDefaults(suiteName: "round5.reading.\(UUID().uuidString)")!
        let url = URL(string: "https://example.com/long-read")!
        ModulaBrowserReadingPosition.save(url, offset: 2_400, contentHeight: 8_000, defaults)
        XCTAssertEqual(ModulaBrowserReadingPosition.entry(for: url, defaults)?.offset, 2_400)
        ModulaBrowserReadingPosition.clearAll(defaults)
        XCTAssertNil(ModulaBrowserReadingPosition.entry(for: url, defaults))
    }
}
