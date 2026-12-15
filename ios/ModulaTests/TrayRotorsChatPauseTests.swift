import XCTest
@testable import Modula

/// Finds 488-491: the notification tray decoder, zero-results search
/// recovery, loaded-record rotors, and the chat auto-scroll tracker.
@MainActor
final class TrayRotorsChatPauseTests: XCTestCase {

    // MARK: - 491 tracker

    func testFirstLoadIsABaselineAndABatchCountsEachIDOnce() {
        var tracker = ChatAutoScrollTracker()
        XCTAssertEqual(tracker.observe(ids: ["a", "b"]), [])
        XCTAssertEqual(tracker.observe(ids: ["a", "b", "c", "d", "e"]), ["c", "d", "e"])
        tracker.noteNew(["c", "d", "e"])
        tracker.noteNew(["c", "d", "e"])
        XCTAssertEqual(tracker.newCount, 3)
        // Re-rendering the same thread is not news.
        XCTAssertEqual(tracker.observe(ids: ["a", "b", "c", "d", "e"]), [])
        XCTAssertEqual(tracker.newCount, 3)
    }

    func testEditsDeletionsAndPrependedHistoryAreNeverNew() {
        var tracker = ChatAutoScrollTracker()
        _ = tracker.observe(ids: ["b", "c"])
        // Older history paged in at the top.
        XCTAssertEqual(tracker.observe(ids: ["x", "y", "b", "c"]), [])
        // An edit keeps its ID; the list is unchanged.
        XCTAssertEqual(tracker.observe(ids: ["x", "y", "b", "c"]), [])
        // The newest message deleted: the tail falls back, nothing is new.
        XCTAssertEqual(tracker.observe(ids: ["x", "y", "b"]), [])
        XCTAssertEqual(tracker.newCount, 0)
    }

    func testNewMessageDeletedBeforeReturnLeavesThePill() {
        var tracker = ChatAutoScrollTracker()
        _ = tracker.observe(ids: ["a"])
        tracker.noteNew(tracker.observe(ids: ["a", "b", "c"]))
        XCTAssertEqual(tracker.newCount, 2)
        _ = tracker.observe(ids: ["a", "b"])
        XCTAssertEqual(tracker.newIDs, ["b"])
    }

    func testPauseHoldsUntilLatestAndReplacementRebaselines() {
        var tracker = ChatAutoScrollTracker()
        _ = tracker.observe(ids: ["a"])
        tracker.pause()
        tracker.noteNew(tracker.observe(ids: ["a", "b"]))
        tracker.reachedBottom()
        XCTAssertTrue(tracker.isPaused)
        XCTAssertEqual(tracker.newCount, 1)
        tracker.resume()
        XCTAssertFalse(tracker.isPaused)
        XCTAssertEqual(tracker.newCount, 0)
        // No known ID left (account reset): not a thread full of news.
        XCTAssertEqual(tracker.observe(ids: ["p", "q"]), [])
        XCTAssertEqual(tracker.observe(ids: ["p", "q", "r"]), ["r"])
    }

    // MARK: - 490 rotors from loaded records

    private func message(_ id: String, deleted: Bool = false, media: Bool = false, mention: Bool = false) -> Message {
        var m = Message(
            id: id, conversationID: "chat",
            sender: ConversationParticipant(id: "s", handle: "sam", displayName: "Sam", avatarURL: nil),
            body: .text("words \(id)"), sentAt: Date(), delivery: .sent, isOwn: false)
        m.isDeleted = deleted
        if media {
            m.attachments = [MessageAttachment(id: "att-\(id)", kind: .image, mimeType: "image/jpeg",
                                               byteSize: 1, durationMs: nil, waveform: [], width: nil, height: nil, url: nil)]
        }
        if mention { m.mentions = [MessageMention(actorId: "me", handle: "me")] }
        return m
    }

    func testChatRotorsHoldLoadedLiveRecordsOnly() {
        let items = [message("1"), message("2", media: true), message("3", mention: true),
                     message("4", deleted: true, media: true, mention: true)]
        XCTAssertEqual(ChatRotors.media(items).map(\.id), ["2"])
        XCTAssertEqual(ChatRotors.mentions(items).map(\.id), ["3"])
        XCTAssertTrue(ChatRotors.label(items[2]).hasPrefix("Sam: "))
    }

    func testActivityRotorsFollowDisplayedClusters() {
        func event(_ id: String, _ kind: ActivityEventKind, read: Bool) -> ActivityEvent {
            ActivityEvent(id: id, kind: kind, actor: nil, actors: [], createdAt: Date(), isRead: read,
                          subject: nil, preview: nil, destination: .none, descriptionText: "did a thing",
                          groupHint: nil, requestID: nil)
        }
        let clusters = [ActivityCluster(events: [event("1", .mention, read: false)]),
                        ActivityCluster(events: [event("2", .like, read: true)]),
                        ActivityCluster(events: [event("3", .comment, read: true)])]
        XCTAssertEqual(ActivityRotorModifier.unread(clusters).map(\.id), ["1"])
        XCTAssertEqual(ActivityRotorModifier.mentions(clusters).map(\.id), ["1", "3"])
        XCTAssertTrue(ActivityRotorModifier.unread([]).isEmpty)
    }

    // MARK: - 488 tray decoder

    func testTrayDecoderNeedsARealTray() {
        XCTAssertNil(NotificationTrayDecoder.tray(from: .object(["items": .array([])])))
        let value: JSONValue = .object([
            "historyEnabled": .bool(true),
            "retentionHours": .number(24),
            "recentlyCleared": .array([.object([
                "id": .string("n1"), "type": .string("mention"), "body": .string("mentioned you"),
                "createdAt": .string("2026-12-15T00:00:00.000Z"),
                "dismissedAt": .string("2026-12-15T01:00:00.000Z")])]),
            "snoozed": .array([.object([
                "id": .string("n2"), "type": .string("like"), "body": .string("liked your post"),
                "createdAt": .string("2026-12-15T00:00:00.000Z"),
                "snoozedUntil": .string("2026-12-16T01:00:00.000Z")])]),
        ])
        let tray = NotificationTrayDecoder.tray(from: value)
        XCTAssertEqual(tray?.retentionHours, 24)
        XCTAssertEqual(tray?.recentlyCleared.map(\.id), ["n1"])
        XCTAssertNotNil(tray?.recentlyCleared.first?.dismissedAt)
        XCTAssertEqual(tray?.snoozed.map(\.id), ["n2"])
        XCTAssertNotNil(tray?.snoozed.first?.snoozedUntil)
    }

    // MARK: - 489 recovery decoder

    func testRecoveryDistinguishesOldServerEmptyAndCounted() {
        let old = DiscoverPayloadDecoder.searchPage(from: .object(["results": .array([])]))
        XCTAssertNil(old.recovery)

        let none = DiscoverPayloadDecoder.searchPage(from: .object([
            "results": .array([]),
            "recovery": .object(["query": .string("x"), "options": .array([])])]))
        XCTAssertEqual(none.recovery, [])

        let counted = DiscoverPayloadDecoder.searchPage(from: .object([
            "results": .array([]),
            "recovery": .object(["query": .string("x"), "options": .array([
                .object(["remove": .string("entityTypes"), "count": .number(3), "countIsExact": .bool(true)]),
                .object(["remove": .string("tag"), "value": .string("t"), "count": .number(0), "countIsExact": .bool(true)]),
            ])])]))
        // A zero option is dropped rather than shown.
        XCTAssertEqual(counted.recovery?.count, 1)
        XCTAssertEqual(counted.recovery?.first?.countLabel, "3 results")
        XCTAssertEqual(SearchRecoveryOption(remove: "entityTypes", value: nil, count: 100, countIsExact: false).countLabel,
                       "at least 100 results")
        XCTAssertEqual(SearchRecoveryOption(remove: "entityTypes", value: nil, count: 1, countIsExact: true).countLabel,
                       "1 result")
    }
}
