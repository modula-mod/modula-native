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

    // MARK: Discover search recents (find 262B)

    /// One throwaway suite per test, so nothing here touches the real
    /// recents or another test's terms.
    private func recentsDefaults() throws -> (UserDefaults, String) {
        let suite = "find262b.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return (defaults, suite)
    }

    /// Find 262B: the central purge always removed the key, but a static
    /// in-memory cache kept the departing identity's Discover terms for
    /// the rest of the launch, showed them again, and wrote them back on
    /// the next recorded search. The store is cache-free now, so the purge
    /// is the whole story: nothing is shown afterwards and the next
    /// identity's first search stores only its own term. The exact key is
    /// pinned against the purge, exactly once.
    func testAccountPurgeLeavesNoDiscoverRecentsToShowOrWriteBack() throws {
        let (defaults, _) = try recentsDefaults()
        XCTAssertEqual(DiscoverSearchRecents.key, "discover.search.recents.v1")
        XCTAssertEqual(
            AccountScopedDefaultsPurge.accountKeys.filter { $0 == DiscoverSearchRecents.key }.count, 1,
            "the Discover recent-search key must be in the purge exactly once")
        DiscoverSearchRecents.record("departing first", defaults: defaults)
        DiscoverSearchRecents.record("departing second", defaults: defaults)
        XCTAssertEqual(DiscoverSearchRecents.load(defaults: defaults),
                       ["departing second", "departing first"])
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("find262b-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: tempRoot) }

        AccountScopedDefaultsPurge.purge(
            defaults: defaults,
            widgetDefaults: nil,
            diskDirectories: [],
            temporaryDirectory: tempRoot
        )

        XCTAssertNil(defaults.object(forKey: DiscoverSearchRecents.key))
        XCTAssertEqual(DiscoverSearchRecents.load(defaults: defaults), [],
                       "no in-memory copy may outlive the purged key")
        // The next identity searches: only its own term is stored, with no
        // stale list written back alongside it.
        DiscoverSearchRecents.record("next term", defaults: defaults)
        XCTAssertEqual(DiscoverSearchRecents.load(defaults: defaults), ["next term"])
        XCTAssertEqual(defaults.stringArray(forKey: DiscoverSearchRecents.key), ["next term"])
    }

    /// The recents behave exactly as they did with the cache: trimmed,
    /// two characters minimum, newest first, a repeat in any case moves
    /// to the front, twelve at most, exact remove, and clear leaves no
    /// key behind.
    func testDiscoverRecentsKeepTheirExistingBehaviour() throws {
        let (defaults, _) = try recentsDefaults()
        DiscoverSearchRecents.record(" x ", defaults: defaults)
        XCTAssertNil(defaults.object(forKey: DiscoverSearchRecents.key))
        DiscoverSearchRecents.record("  liquid glass  ", defaults: defaults)
        DiscoverSearchRecents.record("Moliboo", defaults: defaults)
        DiscoverSearchRecents.record("LIQUID GLASS", defaults: defaults)
        XCTAssertEqual(DiscoverSearchRecents.load(defaults: defaults), ["LIQUID GLASS", "Moliboo"])
        for index in 1...13 {
            DiscoverSearchRecents.record("term \(index)", defaults: defaults)
        }
        XCTAssertEqual(DiscoverSearchRecents.load(defaults: defaults).count, 12)
        XCTAssertEqual(DiscoverSearchRecents.load(defaults: defaults).first, "term 13")
        XCTAssertEqual(DiscoverSearchRecents.load(defaults: defaults).last, "term 2")
        DiscoverSearchRecents.remove("TERM 13", defaults: defaults)
        XCTAssertEqual(DiscoverSearchRecents.load(defaults: defaults).first, "term 13",
                       "remove stays exact, as before")
        DiscoverSearchRecents.remove("term 13", defaults: defaults)
        XCTAssertEqual(DiscoverSearchRecents.load(defaults: defaults).first, "term 12")
        DiscoverSearchRecents.clear(defaults: defaults)
        XCTAssertEqual(DiscoverSearchRecents.load(defaults: defaults), [])
        XCTAssertNil(defaults.object(forKey: DiscoverSearchRecents.key))
    }
}
