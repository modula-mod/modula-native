import XCTest
@testable import Modula

/// Item 14: the long-press menu groups its primary rows into three
/// icon-button control groups (Respond / Keep / Manage) above the More row.
/// Grouping is pure and total: every primary action lands in exactly one
/// group, empty groups are omitted, and nothing is ever dropped.
@MainActor
final class MessageMenuGroupsTests: XCTestCase {

    // MARK: Grouping

    func testOwnFailedMessageGroupsRetryIntoRespondAndOmitsEmptyManage() {
        let result = MessageThreadMenu.organize(duplicateMenu(delivery: .failed))
        XCTAssertEqual(result.primary.map(\.id), ["reply", "retry", "copy", "forward", "pinMessage", "star", "delete"])
        let groups = MessageFocusGroups.groups(for: result.primary)
        XCTAssertEqual(groups.map(\.id), ["respond", "keep", "manage"])
        XCTAssertEqual(groups[0].actions.map(\.id), ["reply", "forward", "retry"])
        XCTAssertEqual(groups[1].actions.map(\.id), ["copy", "pinMessage", "star"])
        XCTAssertEqual(groups[2].actions.map(\.id), ["delete"])
        XCTAssertEqual(groups[0].title, "Respond")
        XCTAssertEqual(groups[1].title, "Keep")
        XCTAssertEqual(groups[2].title, "Manage")
    }

    func testOtherMessageGroupsReportIntoManage() {
        var caps = MessagingBackendCapabilities()
        caps.report = true
        var items = MessageContextActions.other(capabilities: caps)
        items.insert(.init(id: "star", title: "Star", systemImage: "star"), at: 1)
        items.append(.init(id: "pinMessage", title: "Pin", systemImage: "pin"))
        items.insert(contentsOf: MessageExtraActions.items(for: hello, local: false), at: min(2, items.count))
        let result = MessageThreadMenu.organize(items)
        XCTAssertEqual(result.primary.map(\.id), ["reply", "copy", "forward", "pinMessage", "star", "report"])
        let groups = MessageFocusGroups.groups(for: result.primary)
        XCTAssertEqual(groups.map(\.id), ["respond", "keep", "manage"])
        XCTAssertEqual(groups[0].actions.map(\.id), ["reply", "forward"])
        XCTAssertEqual(groups[1].actions.map(\.id), ["copy", "pinMessage", "star"])
        XCTAssertEqual(groups[2].actions.map(\.id), ["report"])
    }

    func testGroupingKeepsEveryPrimaryActionExactlyOnce() {
        let result = MessageThreadMenu.organize(duplicateMenu(delivery: .sent))
        let groups = MessageFocusGroups.groups(for: result.primary)
        let grouped = groups.flatMap(\.actions).map(\.id)
        XCTAssertEqual(grouped.sorted(), result.primary.map(\.id).sorted(), "no action dropped or invented")
        XCTAssertEqual(Set(grouped).count, grouped.count, "no action in two groups")
    }

    func testUnknownPrimaryActionFallsIntoManageInsteadOfDropping() {
        let items = [
            ModulaContextAction(id: "reply", title: "Reply"),
            ModulaContextAction(id: "future-action", title: "Future"),
        ]
        let groups = MessageFocusGroups.groups(for: items)
        XCTAssertEqual(groups.map(\.id), ["respond", "manage"])
        XCTAssertEqual(groups[1].actions.map(\.id), ["future-action"])
    }

    func testEmptyPrimaryProducesNoGroups() {
        XCTAssertTrue(MessageFocusGroups.groups(for: []).isEmpty)
    }

    func testReplyStaysFirstInsideItsGroup() {
        let groups = MessageFocusGroups.groups(for: MessageThreadMenu.organize(duplicateMenu(delivery: .sent)).primary)
        XCTAssertEqual(groups.first?.actions.first?.id, "reply")
    }

    // MARK: Grouped menu height

    func testGroupedMenuHeightThreeGroupsPlusMore() {
        // 3 × (26 header + 58 button row) + 2 group dividers + 1 More
        // divider + 46 More row + 8 vertical padding.
        XCTAssertEqual(MessageFocusLayout.groupedMenuHeight(groupCount: 3, hasMore: true), 309, accuracy: 0.001)
    }

    func testGroupedMenuHeightTwoGroupsPlusMore() {
        XCTAssertEqual(MessageFocusLayout.groupedMenuHeight(groupCount: 2, hasMore: true), 224, accuracy: 0.001)
    }

    func testGroupedMenuHeightMoreOnly() {
        XCTAssertEqual(MessageFocusLayout.groupedMenuHeight(groupCount: 0, hasMore: true), 54, accuracy: 0.001)
    }

    func testGroupedMenuHeightEmpty() {
        XCTAssertEqual(MessageFocusLayout.groupedMenuHeight(groupCount: 0, hasMore: false), 0, accuracy: 0.001)
    }

    func testSubmenuHeightIsBackRowPlusChildren() {
        // 8 vertical padding + 44 Back row + 1 Back divider + 5 children × 46 + 4 dividers between children.
        XCTAssertEqual(MessageFocusLayout.submenuHeight(childCount: 5), 287, accuracy: 0.001)
    }

    func testResolveWithMenuHeightMatchesRowCountResolve() {
        let screen = CGRect(x: 0, y: 0, width: 400, height: 800)
        let bubble = CGRect(x: 0, y: 700, width: 220, height: 60)
        let byCount = MessageFocusLayout.resolve(bubble: bubble, menuCount: 7, hasBar: true,
                                                 container: screen, safeTop: 50, safeBottom: 30)
        let byHeight = MessageFocusLayout.resolve(bubble: bubble, menuHeight: 7 * MessageFocusLayout.rowHeight,
                                                  hasBar: true, container: screen, safeTop: 50, safeBottom: 30)
        XCTAssertEqual(byCount, byHeight, "the height overload must not change existing layout")
    }

    func testResolveWithGroupedHeightStillClampsAShortMenu() {
        let screen = CGRect(x: 0, y: 0, width: 400, height: 800)
        let height = MessageFocusLayout.groupedMenuHeight(groupCount: 3, hasMore: true)
        let bottom = MessageFocusLayout.resolve(bubble: CGRect(x: 0, y: 700, width: 220, height: 60),
                                                menuHeight: height, hasBar: true,
                                                container: screen, safeTop: 50, safeBottom: 30)
        let menuBottom = 700 + bottom.shift + 60 + MessageFocusLayout.gap + height
        XCTAssertLessThanOrEqual(menuBottom, 800 - 30 - 8 + 0.5)
    }

    // MARK: Find 413 tray info honesty

    private func trayMessage(id: String = "m1", own: Bool = true,
                             delivery: MessageDeliveryState = .sent) -> Message {
        Message(id: id, conversationID: "convo-sophia",
                sender: own ? MessagingFixtures.me : MessagingFixtures.sophia,
                body: .text("Hello"), sentAt: MessagingFixtures.now,
                delivery: delivery, isOwn: own, localDraft: nil)
    }

    private func row(_ id: String, _ message: Message, treated: Bool = false,
                     available: Bool = true, shown: Bool = true) -> MessageTrayInfo.Row? {
        MessageTrayInfo.rows(message: message, treatedAsEncrypted: treated,
                             receiptsAvailable: available, receiptsShown: shown)
            .first { $0.id == id }
    }

    func testTrayInfoOnlyEnvelopeIdProvesEncryption() {
        XCTAssertEqual(row("encryption", trayMessage(id: "e2ee-abc"), treated: true)?.value,
                       "Encrypted envelope. Modula relayed ciphertext, not readable text.")
        XCTAssertEqual(row("encryption", trayMessage(), treated: true)?.value,
                       "Not encrypted. This arrived as a plain message in an encrypted chat.")
        XCTAssertEqual(row("encryption", trayMessage())?.value, "Not end-to-end encrypted.")
        XCTAssertEqual(row("encryption", trayMessage(id: "local-1", delivery: .failed), treated: true)?.value,
                       "Not sent yet, so nothing has travelled anywhere.")
    }

    func testTrayInfoReceiptsNeverLeakReadWhenOffOrUnavailable() {
        let read = trayMessage(delivery: .read)
        XCTAssertEqual(row("delivery", read)?.value, "Read")
        XCTAssertEqual(row("delivery", read, shown: false)?.value,
                       "Delivered. Read receipts are not shown.")
        XCTAssertEqual(row("delivery", read, available: false)?.value, "Delivered")
        // No who, no when: seen-by pressure stays out of the tray.
        XCTAssertFalse((row("delivery", read)?.value ?? "").contains("Sophia"))
    }

    func testTrayInfoOtherMessageHasNoDeliveryRowAndNamesSender() {
        let other = trayMessage(own: false, delivery: .read)
        XCTAssertNil(row("delivery", other))
        XCTAssertEqual(row("sender", other)?.value, "Sophia Chen (@sophia.chen)")
        XCTAssertEqual(row("sender", trayMessage())?.value, "You")
    }

    func testTrayInfoFailedAndUnknownDelivery() {
        XCTAssertEqual(row("delivery", trayMessage(id: "local-1", delivery: .failed))?.value, "Not sent")
        XCTAssertNil(row("delivery", trayMessage(delivery: .unknown)))
    }

    func testGroupedMenuHeightWithInfoRow() {
        // Existing 309 for three groups plus More, plus one divider and
        // the 46 pt Info row.
        XCTAssertEqual(MessageFocusLayout.groupedMenuHeight(groupCount: 3, hasMore: true, hasInfo: true),
                       356, accuracy: 0.001)
        XCTAssertEqual(MessageFocusLayout.groupedMenuHeight(groupCount: 0, hasMore: false, hasInfo: true),
                       54, accuracy: 0.001)
    }

    func testInfoPanelClampsOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 400, height: 800)
        let result = MessageFocusLayout.resolve(
            bubble: CGRect(x: 0, y: 700, width: 220, height: 60),
            menuHeight: MessageFocusLayout.infoPanelHeight, hasBar: true,
            container: screen, safeTop: 50, safeBottom: 30)
        XCTAssertLessThanOrEqual(700 + result.shift + result.bubbleHeight + MessageFocusLayout.gap
                                 + MessageFocusLayout.infoPanelHeight, 800 - 30 - 8 + 0.5)
    }

    // MARK: Fixtures (mirrors Round9Tests.duplicateMenu)

    private func duplicateMenu(delivery: MessageDeliveryState) -> [ModulaContextAction] {
        var caps = MessagingBackendCapabilities()
        caps.reply = true
        caps.quoteReply = true
        caps.deleteOwn = true
        caps.edit = true
        var items = MessageContextActions.own(capabilities: caps, delivery: delivery)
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
