import XCTest
@testable import Modula

@MainActor
final class Round49Tests: XCTestCase {
    private func convo(_ id: String, minutesAgo: Double, unread: Int = 0, group: Bool = false) -> Conversation {
        let people = group
            ? [ConversationParticipant(id: "a", handle: "a", displayName: "A A", avatarURL: nil),
               ConversationParticipant(id: "b", handle: "b", displayName: "B B", avatarURL: nil)]
            : [ConversationParticipant(id: "p\(id)", handle: "p\(id)", displayName: "Person \(id)", avatarURL: nil)]
        return Conversation(id: id, kind: group ? .group : .direct, participants: people, lastMessage: nil,
                            unreadCount: unread, updatedAt: Date().addingTimeInterval(-minutesAgo * 60), titleOverride: nil)
    }

    func testCircleIsNewestDirectChatsAndMemoised() {
        InboxCircle.reset()
        let list = [convo("old", minutesAgo: 50), convo("grp", minutesAgo: 1, group: true), convo("new", minutesAgo: 2, unread: 3)]
        let value = InboxCircle.compute(list)
        XCTAssertEqual(value.people.map(\.0), ["new", "old"])
        XCTAssertEqual(value.unread, ["new"])
        let builds = InboxCircle.builds
        _ = InboxCircle.compute(list)
        XCTAssertEqual(InboxCircle.builds, builds)
    }

    func testSearchSyntax() {
        XCTAssertEqual(SearchQuerySyntax.hint("@ann"), .people)
        XCTAssertEqual(SearchQuerySyntax.term("@ann"), "ann")
        XCTAssertEqual(SearchQuerySyntax.hint("#design"), .topics)
        XCTAssertEqual(SearchQuerySyntax.term("#design"), "design")
        XCTAssertNil(SearchQuerySyntax.hint("@"))
        XCTAssertEqual(SearchQuerySyntax.term("plain"), "plain")
    }

    func testTypeGroupsCacheReusesValue() {
        ActivityTypeGroupsCache.reset()
        var calls = 0
        _ = ActivityTypeGroupsCache.groups(events: []) { calls += 1; return [] }
        _ = ActivityTypeGroupsCache.groups(events: []) { calls += 1; return [] }
        XCTAssertEqual(calls, 1)
    }
}
