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

    // MARK: "A little hello." overhaul (2026-12-16)

    func testHelloRecentIsDirectChatsNewestFirstWhateverTheInboxOrder() {
        let list = [convo("old", minutesAgo: 500), convo("grp", minutesAgo: 1, group: true),
                    convo("mid", minutesAgo: 60), convo("new", minutesAgo: 2)]
        XCTAssertEqual(HelloPickerRules.recent(list).map(\.id), ["new", "mid", "old"])
        XCTAssertTrue(HelloPickerRules.recent([]).isEmpty)
    }

    func testHelloSearchMatchesNameHandleAndNickname() {
        XCTAssertTrue(HelloPickerRules.matches(query: "@muse", name: "Matei", handle: "muse"))
        XCTAssertTrue(HelloPickerRules.matches(query: "jose", name: "José Milea", handle: "jm"))
        XCTAssertTrue(HelloPickerRules.matches(query: "bro", name: "Brother", handle: "dani", also: "Daniel"))
        XCTAssertTrue(HelloPickerRules.matches(query: "daniel", name: "Brother", handle: "dani", also: "Daniel"))
        XCTAssertFalse(HelloPickerRules.matches(query: "zzz", name: "Matei", handle: "muse"))
        XCTAssertFalse(HelloPickerRules.matches(query: "  ", name: "Matei", handle: "muse"))
        XCTAssertFalse(HelloPickerRules.matches(query: "@", name: "Matei", handle: "muse"))
    }

    func testHelloColourIsStablePerHandle() {
        let a = HelloPickerRules.colourIndex(for: "muse", count: HelloAvatar.colours.count)
        XCTAssertEqual(a, HelloPickerRules.colourIndex(for: "MUSE", count: HelloAvatar.colours.count))
        XCTAssertTrue((0..<HelloAvatar.colours.count).contains(a))
        XCTAssertEqual(HelloPickerRules.colourIndex(for: "muse", count: 0), 0)
    }

    func testHelloKindLabelOnlyFromPayloadKind() {
        XCTAssertNil(HelloPickerRules.kindLabel(kind: nil, isPage: false, pageCategory: nil))
        XCTAssertNil(HelloPickerRules.kindLabel(kind: "personal", isPage: false, pageCategory: nil))
        XCTAssertEqual(HelloPickerRules.kindLabel(kind: "team", isPage: false, pageCategory: nil), "Team")
        XCTAssertEqual(HelloPickerRules.kindLabel(kind: "organisation", isPage: false, pageCategory: nil),
                       "Organisation")
        XCTAssertEqual(HelloPickerRules.kindLabel(kind: nil, isPage: true, pageCategory: "company"),
                       "Company · Page")
        XCTAssertEqual(HelloPickerRules.kindLabel(kind: nil, isPage: true, pageCategory: nil), "Page")
        XCTAssertFalse(HelloPickerRules.isOrganisation(kind: nil, isPage: false))
        XCTAssertTrue(HelloPickerRules.isOrganisation(kind: "service", isPage: false))
    }

    func testHelloSuggestionReasonIsOnlyRealData() {
        XCTAssertEqual(HelloPickerRules.personContext(followsViewer: true, isFollowing: true, bio: "Hi"),
                       "You follow each other")
        XCTAssertEqual(HelloPickerRules.personContext(followsViewer: true, isFollowing: false, bio: "Hi"),
                       "Follows you")
        XCTAssertEqual(HelloPickerRules.personContext(followsViewer: false, isFollowing: true, bio: nil),
                       "You follow")
        XCTAssertEqual(HelloPickerRules.personContext(followsViewer: false, isFollowing: false,
                                                      bio: "  Builds\n  gardens. "),
                       "Builds gardens.")
        XCTAssertNil(HelloPickerRules.personContext(followsViewer: false, isFollowing: false, bio: "  "))
        XCTAssertNil(HelloPickerRules.personContext(followsViewer: false, isFollowing: false, bio: nil))
    }

    func testHelloChatContextPriority() {
        XCTAssertEqual(HelloPickerRules.chatContext(typing: true, unreadCount: 3, markedUnread: false,
                                                    online: true, hasMessages: true), "Typing…")
        XCTAssertEqual(HelloPickerRules.chatContext(typing: false, unreadCount: 1, markedUnread: false,
                                                    online: true, hasMessages: true), "1 unread")
        XCTAssertEqual(HelloPickerRules.chatContext(typing: false, unreadCount: 4, markedUnread: false,
                                                    online: false, hasMessages: true), "4 unread")
        XCTAssertEqual(HelloPickerRules.chatContext(typing: false, unreadCount: 0, markedUnread: true,
                                                    online: true, hasMessages: true), "Marked unread")
        XCTAssertEqual(HelloPickerRules.chatContext(typing: false, unreadCount: 0, markedUnread: false,
                                                    online: true, hasMessages: true), "Online now")
        XCTAssertEqual(HelloPickerRules.chatContext(typing: false, unreadCount: 0, markedUnread: false,
                                                    online: false, hasMessages: false), "No messages yet")
        XCTAssertNil(HelloPickerRules.chatContext(typing: false, unreadCount: 0, markedUnread: false,
                                                  online: false, hasMessages: true))
    }
}
