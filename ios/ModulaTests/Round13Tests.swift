import XCTest
@testable import Modula

final class Round13Tests: XCTestCase {
    // MARK: Back to top

    func testBackToTopShowsPastTwoScreensAndHidesUnderOne() {
        XCTAssertFalse(ModulaBackToTopVisibility.next(visible: false, offset: 0, viewport: 800))
        XCTAssertFalse(ModulaBackToTopVisibility.next(visible: false, offset: 1500, viewport: 800))
        XCTAssertTrue(ModulaBackToTopVisibility.next(visible: false, offset: 1700, viewport: 800))
        // Hysteresis: once shown it stays until you're back within one screen.
        XCTAssertTrue(ModulaBackToTopVisibility.next(visible: true, offset: 1000, viewport: 800))
        XCTAssertFalse(ModulaBackToTopVisibility.next(visible: true, offset: 700, viewport: 800))
        XCTAssertFalse(ModulaBackToTopVisibility.next(visible: true, offset: 5000, viewport: 0))
    }

    // MARK: Reading time

    func testReadingTimeLabelsOnlyLongPostsAndRoundsUp() {
        XCTAssertNil(PostReadingTime.label(for: "Short post with a few words."))
        let words = Array(repeating: "word", count: 460).joined(separator: " ")
        XCTAssertEqual(PostReadingTime.wordCount(words), 460)
        XCTAssertEqual(PostReadingTime.minutes(for: words), 2)
        let more = Array(repeating: "word", count: 470).joined(separator: " ")
        XCTAssertEqual(PostReadingTime.label(for: more), "3 min read")
        let threshold = Array(repeating: "w", count: PostReadingTime.minimumWords).joined(separator: " ")
        XCTAssertEqual(PostReadingTime.minutes(for: threshold), 1)
    }

    // MARK: Search recents cache

    func testSearchRecentsCacheStaysInSyncWithStorage() {
        DiscoverSearchRecents.clear()
        DiscoverSearchRecents.record("liquid glass")
        DiscoverSearchRecents.record("Moliboo")
        DiscoverSearchRecents.record("LIQUID GLASS")
        XCTAssertEqual(DiscoverSearchRecents.load(), ["LIQUID GLASS", "Moliboo"])
        DiscoverSearchRecents.resetCacheForTesting()
        XCTAssertEqual(DiscoverSearchRecents.load(), ["LIQUID GLASS", "Moliboo"], "storage matches the cache")
        DiscoverSearchRecents.remove("Moliboo")
        XCTAssertEqual(DiscoverSearchRecents.load(), ["LIQUID GLASS"])
        DiscoverSearchRecents.clear()
        XCTAssertEqual(DiscoverSearchRecents.load(), [])
        DiscoverSearchRecents.resetCacheForTesting()
        XCTAssertEqual(DiscoverSearchRecents.load(), [])
    }
}
