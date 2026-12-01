import XCTest
@testable import Modula

@MainActor
final class Round27Tests: XCTestCase {
    func testJumpSectionsFollowPageOrder() {
        let sections = DiscoverDashboardSection.available(topics: true, people: false, reels: true, mosaic: true, modules: false, posts: true)
        XCTAssertEqual(sections, [.topics, .reels, .mosaic, .posts])
        XCTAssertEqual(DiscoverDashboardSection.people.scrollID, "discover.section.people")
        XCTAssertTrue(DiscoverDashboardSection.available(topics: false, people: false, reels: false, mosaic: false, modules: false, posts: false).isEmpty)
    }

    func testJumpTitlesAreUnique() {
        XCTAssertEqual(Set(DiscoverDashboardSection.allCases.map(\.title)).count, DiscoverDashboardSection.allCases.count)
    }

    func testSeenAppendDedupesAndCaps() {
        XCTAssertEqual(ProfileHighlightSeen.appending("a", to: ["a", "b"]), ["b", "a"])
        let long = (0..<ProfileHighlightSeen.cap).map(String.init)
        let out = ProfileHighlightSeen.appending("x", to: long)
        XCTAssertEqual(out.count, ProfileHighlightSeen.cap)
        XCTAssertEqual(out.last, "x")
        XCTAssertEqual(out.first, "1")
    }

    func testNewCountIgnoresSeenAndPlaceholders() {
        let defaults = UserDefaults(suiteName: "Round27Tests")!
        defaults.removePersistentDomain(forName: "Round27Tests")
        let store = ProfileHighlightSeen(defaults: defaults)
        let url = URL(string: "https://example.com/a.jpg")
        let items = [
            ProfileHighlightItem(id: "new", title: "New", symbol: "plus", action: {}),
            ProfileHighlightItem(id: "s1", title: "Trip", imageURL: url, action: {}),
            ProfileHighlightItem(id: "s2", title: "Food", imageURL: url, action: {}),
            ProfileHighlightItem(id: "album", title: "Album", symbol: "star", action: {}),
        ]
        XCTAssertEqual(store.newCount(items), 2)
        store.markSeen("s1")
        store.markSeen("new")
        XCTAssertEqual(store.newCount(items), 1)
        XCTAssertTrue(store.isSeen("s1"))
        XCTAssertFalse(store.isSeen("new"))
    }
}
