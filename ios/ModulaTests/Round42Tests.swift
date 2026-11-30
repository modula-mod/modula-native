import XCTest
@testable import Modula

@MainActor
final class Round42Tests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testDividerSitsAboveFirstOldPost() {
        let cutoff = now.addingTimeInterval(-3600)
        let posts: [(id: String, createdAt: Date)] = [
            ("a", now.addingTimeInterval(-60)),
            ("b", now.addingTimeInterval(-1800)),
            ("c", now.addingTimeInterval(-7200)),
            ("d", now.addingTimeInterval(-9000)),
        ]
        XCTAssertEqual(HomeLastVisit.dividerID(in: posts, cutoff: cutoff), "c")
    }

    func testNoDividerWhenNothingNewOrNoCutoff() {
        let posts: [(id: String, createdAt: Date)] = [("a", now.addingTimeInterval(-7200))]
        XCTAssertNil(HomeLastVisit.dividerID(in: posts, cutoff: now.addingTimeInterval(-3600)))
        XCTAssertNil(HomeLastVisit.dividerID(in: posts, cutoff: nil))
        let allNew: [(id: String, createdAt: Date)] = [("a", now)]
        XCTAssertNil(HomeLastVisit.dividerID(in: allNew, cutoff: now.addingTimeInterval(-3600)))
    }

    func testPreviousIgnoresStaleStamps() {
        let defaults = UserDefaults(suiteName: "Round42Tests")!
        defaults.removePersistentDomain(forName: "Round42Tests")
        XCTAssertNil(HomeLastVisit.previous(defaults: defaults, now: now))
        defaults.set(now.addingTimeInterval(-3600).timeIntervalSince1970, forKey: HomeLastVisit.key)
        XCTAssertNotNil(HomeLastVisit.previous(defaults: defaults, now: now))
        defaults.set(now.addingTimeInterval(-20 * 86_400).timeIntervalSince1970, forKey: HomeLastVisit.key)
        XCTAssertNil(HomeLastVisit.previous(defaults: defaults, now: now))
    }

    @MainActor
    func testSharedDividerBuilds() {
        _ = ModulaLabeledDivider(title: "New messages", symbol: "sparkles").body
        _ = ModulaLabeledDivider(title: "Today 14:32", style: .quiet).body
        _ = MessageSeparatorRule(leading: true).body
    }
}
