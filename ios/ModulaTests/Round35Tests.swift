import XCTest
@testable import Modula

@MainActor
final class Round35Tests: XCTestCase {
    private func hit(_ id: String, _ type: String) -> SearchHit {
        SearchHit(id: id, entityType: type, title: id, excerpt: nil, score: nil, handle: nil,
                  person: nil, post: nil, moduleID: nil, topic: nil)
    }

    func testGroupsKeepFirstAppearanceOrder() {
        let hits = [hit("p1", "post"), hit("u1", "profile"), hit("p2", "post"), hit("m1", "module-release"), hit("x", "event")]
        let groups = SearchResultGrouping.groups(hits)
        XCTAssertEqual(groups.map(\.key), ["posts", "people", "modules", "other"])
        XCTAssertEqual(groups[0].hits.map(\.id), ["p1", "p2"])
        XCTAssertEqual(groups[3].title, "More")
    }

    func testSeeAllOnlyWhenMoreThanPreview() {
        let small = SearchResultGroup(key: "posts", hits: (0..<3).map { hit("p\($0)", "post") })
        let big = SearchResultGroup(key: "posts", hits: (0..<4).map { hit("p\($0)", "post") })
        let other = SearchResultGroup(key: "other", hits: (0..<9).map { hit("x\($0)", "event") })
        XCTAssertFalse(SearchResultGrouping.showsSeeAll(small))
        XCTAssertTrue(SearchResultGrouping.showsSeeAll(big))
        XCTAssertFalse(SearchResultGrouping.showsSeeAll(other))
    }

    func testKeys() {
        XCTAssertEqual(SearchResultGrouping.key(for: "profile"), "people")
        XCTAssertEqual(SearchResultGrouping.key(for: "topic"), "topics")
        XCTAssertEqual(SearchResultGrouping.key(for: "module"), "modules")
    }
}
