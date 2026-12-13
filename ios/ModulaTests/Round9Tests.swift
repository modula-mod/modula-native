import XCTest
@testable import Modula

/// Round 9: chat UI cleanup — trimmed long-press menu, search highlight, animated emoji, optics.
@MainActor
final class Round9Tests: XCTestCase {

    // MARK: Long-press menu

    func testMenuDedupesTranslateAndPutsReplyFirst() {
        let raw = duplicateMenu()
        let translates = raw.filter { $0.id == "translate" }
        XCTAssertEqual(translates.count, 2, "fixture should reproduce the duplicated Translate Andy saw")

        let result = MessageThreadMenu.organize(raw)
        let ids = result.menuItems.map(\.id)
        XCTAssertEqual(ids.filter { $0 == "translate" }.count, 0, "Translate belongs in More, once")
        XCTAssertEqual(result.more.filter { $0.id == "translate" }.count, 1)
        XCTAssertEqual(result.primary.first?.id, "reply")
        XCTAssertTrue(MessageThreadMenu.replyIsFirst(result.menuItems))
        XCTAssertEqual(ids.last, MessageThreadMenu.Result.moreID)
        XCTAssertFalse(ids.contains("react"), "React lives on the bar, not the card")
        // Essentials stay on the first screen.
        XCTAssertEqual(result.primary.map(\.id), ["reply", "copy", "forward", "pinMessage", "star", "delete"])
        XCTAssertEqual(result.more.map(\.id), ["selectText", "translate", "speak", "remind", "shareMessage", "edit"])
        // 6 essentials + More — short enough to fit on a phone without clipping.
        XCTAssertEqual(result.layoutCount, 7)
        XCTAssertLessThan(result.layoutCount, 12)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testMenuKeepsRetryAndReportInPrimaryAndDropsEmptyMore() {
        var caps = MessagingBackendCapabilities()
        caps.report = true
        caps.reply = false
        caps.quoteReply = false
        var items = MessageContextActions.other(capabilities: caps)
        items.insert(.init(id: "retry", title: "Retry", systemImage: "arrow.clockwise"), at: 0)
        let result = MessageThreadMenu.organize(items)
        XCTAssertEqual(result.primary.map(\.id), ["retry", "copy", "forward", "report"])
        XCTAssertTrue(result.more.map(\.id).contains("translate"))
        XCTAssertTrue(result.more.map(\.id).contains("speak"))
        XCTAssertTrue(result.more.map(\.id).contains("remind"))
    }

    func testFocusLayoutStillClampsAShortMenu() {
        let screen = CGRect(x: 0, y: 0, width: 400, height: 800)
        let menuCount = MessageThreadMenu.organize(duplicateMenu()).layoutCount
        let bottom = MessageFocusLayout.resolve(
            bubble: CGRect(x: 0, y: 700, width: 220, height: 60),
            menuCount: menuCount,
            hasBar: true,
            container: screen,
            safeTop: 50,
            safeBottom: 30
        )
        let menuBottom = 700 + bottom.shift + 60 + MessageFocusLayout.gap + CGFloat(menuCount) * MessageFocusLayout.rowHeight
        XCTAssertLessThanOrEqual(menuBottom, 800 - 30 - 8 + 0.5)
    }

    // MARK: Thread search

    func testThreadSearchIsAccentInsensitiveAndSkipsLowercasedCopies() {
        let message = Message(
            id: "m-jose",
            conversationID: "c1",
            sender: ConversationParticipant(id: "u-jose", handle: "jose", displayName: "José", avatarURL: nil),
            body: .text("Café tomorrow?"),
            sentAt: MessagingFixtures.now,
            delivery: .sent,
            isOwn: false,
            localDraft: nil
        )
        XCTAssertTrue(MessageThreadSearchScope.all.matches(message, query: "jose", starredIDs: [], senderNeedle: nil))
        XCTAssertTrue(MessageThreadSearchScope.all.matches(message, query: "cafe", starredIDs: [], senderNeedle: nil))
        XCTAssertTrue(MessageThreadSearchScope.from.matches(message, query: "José", starredIDs: [], senderNeedle: nil))
        XCTAssertFalse(MessageThreadSearchScope.all.matches(message, query: "pizza", starredIDs: [], senderNeedle: nil))
        XCTAssertTrue(MessageThreadSearchScope.starred.matches(message, query: "cafe", starredIDs: ["m-jose"], senderNeedle: nil))
        XCTAssertFalse(MessageThreadSearchScope.starred.matches(message, query: "cafe", starredIDs: [], senderNeedle: nil))
    }

    func testSearchHighlightTintIsSubtle() {
        // The row no longer uses a full-width 2 pt outline; current-match fill is 14%, others 7%.
        XCTAssertEqual(MessageSearchHighlight.rowFillOpacity(isCurrent: true), 0.14, accuracy: 0.001)
        XCTAssertEqual(MessageSearchHighlight.rowFillOpacity(isCurrent: false), 0.07, accuracy: 0.001)
        let marked = MessageSearchHighlight.attributed("Hello José", query: "jose", accent: .red)
        let text = String(marked.characters)
        XCTAssertEqual(text, "Hello José")
    }

    // MARK: Animated emoji + optics

    func testJumboCatalogCoversTheCuratedSetAndRespectsMotionGates() {
        XCTAssertGreaterThanOrEqual(MessageAnimatedEmoji.catalog.count, 30)
        XCTAssertEqual(MessageAnimatedEmoji.motion(for: "❤️"), .beat)
        XCTAssertEqual(MessageAnimatedEmoji.motion(for: "😂"), .shake)
        XCTAssertEqual(MessageAnimatedEmoji.motion(for: "👍"), .bounce)
        XCTAssertEqual(MessageAnimatedEmoji.motion(for: "🚀"), .float)
        XCTAssertEqual(MessageAnimatedEmoji.motion(for: "🎉"), .pop)
        XCTAssertNil(MessageAnimatedEmoji.motion(for: "🪴"), "uncurated emoji stay still")
        XCTAssertTrue(MessageAnimatedEmoji.shouldAnimate(reduceMotion: false, lowPower: false, visible: true))
        XCTAssertFalse(MessageAnimatedEmoji.shouldAnimate(reduceMotion: true, lowPower: false, visible: true))
        XCTAssertFalse(MessageAnimatedEmoji.shouldAnimate(reduceMotion: false, lowPower: true, visible: true))
        XCTAssertFalse(MessageAnimatedEmoji.shouldAnimate(reduceMotion: false, lowPower: false, visible: false))
        XCTAssertGreaterThan(MessageEmojiOptics.baselineOffset(for: 28), 0)
        XCTAssertLessThan(MessageEmojiOptics.baselineOffset(for: 28), 4)
        // Pose comes to rest at the end of the play (progress = 1).
        let rest = MessageAnimatedEmojiGlyph.pose(1, motion: .bounce)
        XCTAssertEqual(rest.sx, 1, accuracy: 0.08)
        XCTAssertEqual(rest.y, 0, accuracy: 0.2)
        let mid = MessageAnimatedEmojiGlyph.pose(0.2, motion: .bounce)
        XCTAssertGreaterThan(mid.sx, 1)
    }

    func testJumboPointSizeStillHoldsFromRound3() {
        XCTAssertEqual(MessageJumboEmoji.pointSize(for: "👍"), 48)
        XCTAssertEqual(MessageJumboEmoji.pointSize(for: " ❤️🔥 "), 40)
        XCTAssertNil(MessageJumboEmoji.pointSize(for: "ok 👍"))
    }

    // MARK: Inbox / header helpers

    func testThreadMenuPrimaryOrderIsStable() {
        XCTAssertEqual(MessageThreadMenu.primaryOrder, ["reply", "retry", "copy", "forward", "pinMessage", "star", "delete", "report"])
        XCTAssertEqual(MessageThreadMenu.moreOrder.first, "selectText")
        XCTAssertTrue(MessageThreadMenu.moreOrder.contains("translate"))
    }

    // MARK: Fixtures

    private func duplicateMenu() -> [ModulaContextAction] {
        var caps = MessagingBackendCapabilities()
        caps.reply = true
        caps.quoteReply = true
        caps.deleteOwn = true
        caps.edit = true
        var items = MessageContextActions.own(capabilities: caps, delivery: .sent)
        items.insert(.init(id: "star", title: "Star", systemImage: "star"), at: 1)
        items.append(.init(id: "pinMessage", title: "Pin", systemImage: "pin"))
        items.insert(contentsOf: MessageExtraActions.items(for: hello, local: false), at: min(2, items.count))
        items.insert(.init(id: "react", title: "React", systemImage: "face.smiling",
                           children: ["❤️", "👍"].map { ModulaContextAction(id: "react:\($0)", title: $0) }), at: 0)
        return items
    }

    private var hello: Message {
        Message(
            id: "m-hello",
            conversationID: "convo-sophia",
            sender: MessagingFixtures.me,
            body: .text("Hello"),
            sentAt: MessagingFixtures.now,
            delivery: .sent,
            isOwn: true,
            localDraft: nil
        )
    }
}
