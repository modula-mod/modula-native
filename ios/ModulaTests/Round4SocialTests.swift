import XCTest
@testable import Modula

/// Round 4: feed / stories / profile / Discover / Community / Search.
final class Round4SocialTests: XCTestCase {
    // MARK: Story viewer prefetch

    private func story(_ id: String, kind: StoryKind = .image, withMedia: Bool = true) -> StoryItem {
        let media = withMedia ? MediaResource(id: "m-\(id)", kind: kind == .video ? .video : .image, url: URL(string: "https://example.invalid/\(id).jpg")) : nil
        return StoryItem(id: id, author: MessagingFixtures.me, createdAt: Date(), expiresAt: nil, kind: kind, media: media,
                         text: nil, background: nil, seen: false, isOwn: false, viewerCount: nil)
    }

    func testStoryPrefetchTakesTheNextTwoPhotosOnly() {
        let items = [story("a"), story("b"), story("t", kind: .text, withMedia: false), story("v", kind: .video), story("c"), story("d")]
        XCTAssertEqual(StoryPrefetchPlan.upcomingImages(in: items, after: 0).map(\.id), ["b", "c"])
        XCTAssertEqual(StoryPrefetchPlan.upcomingImages(in: items, after: 4).map(\.id), ["d"])
        XCTAssertTrue(StoryPrefetchPlan.upcomingImages(in: items, after: 5).isEmpty, "last item: nothing ahead")
        XCTAssertTrue(StoryPrefetchPlan.upcomingImages(in: items, after: 99).isEmpty, "out of range never traps")
    }

    // MARK: Search: recently viewed people

    private func person(_ id: String) -> SearchRecentPerson {
        SearchRecentPerson(id: id, routeID: "h\(id)", displayName: "Person \(id)", handle: "h\(id)", avatarURL: nil)
    }

    func testRecentPeopleAreNewestFirstDedupedAndCapped() {
        var list: [SearchRecentPerson] = []
        for i in 0..<14 { list = SearchRecentPeople.merged(list, adding: person("\(i)")) }
        XCTAssertEqual(list.count, SearchRecentPeople.limit)
        XCTAssertEqual(list.first?.id, "13")
        list = SearchRecentPeople.merged(list, adding: person("10"))
        XCTAssertEqual(list.first?.id, "10", "re-opening someone moves them to the front")
        XCTAssertEqual(list.filter { $0.id == "10" }.count, 1, "never listed twice")
    }

    func testRecentPeoplePersistRemoveAndClear() throws {
        let suite = "round4.recentPeople.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        SearchRecentPeople.record(person("a"), defaults: defaults)
        SearchRecentPeople.record(person("b"), defaults: defaults)
        XCTAssertEqual(SearchRecentPeople.load(defaults: defaults).map(\.id), ["b", "a"])
        XCTAssertEqual(SearchRecentPeople.remove(id: "b", defaults: defaults).map(\.id), ["a"])
        SearchRecentPeople.clear(defaults: defaults)
        XCTAssertTrue(SearchRecentPeople.load(defaults: defaults).isEmpty)
        XCTAssertEqual(person("x").initials, "PX")
        XCTAssertEqual(person("x").firstName, "Person")
    }
}
