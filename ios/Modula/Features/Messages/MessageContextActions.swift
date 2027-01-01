import Foundation
import SwiftUI

enum MessageContextActions {
    static func own(
        capabilities: MessagingBackendCapabilities,
        delivery: MessageDeliveryState
    ) -> [ModulaContextAction] {
        var items = [ModulaContextAction(id: "copy", title: "Copy", systemImage: "doc.on.doc"),
                     ModulaContextAction(id: "forward", title: "Forward", systemImage: "arrowshape.turn.up.right"),
                     ModulaContextAction(id: "speak", title: "Read Aloud", systemImage: "speaker.wave.2"),
                     ModulaContextAction(id: "translate", title: "Translate", systemImage: "translate"),
                     ModulaContextAction(id: "remind", title: "Remind Me", systemImage: "alarm")]
        if capabilities.reply || capabilities.quoteReply {
            items.append(.init(id: "reply", title: "Reply", systemImage: "arrowshape.turn.up.left"))
        }
        if capabilities.edit {
            items.append(.init(id: "edit", title: "Edit", systemImage: "pencil"))
        }
        if capabilities.deleteOwn {
            items.append(.init(id: "delete", title: "Unsend", systemImage: "arrow.uturn.backward", role: .destructive))
        }
        if delivery == .failed {
            items.append(.init(id: "retry", title: "Retry", systemImage: "arrow.clockwise"))
        }
        return items
    }

    static func other(capabilities: MessagingBackendCapabilities) -> [ModulaContextAction] {
        var items = [ModulaContextAction(id: "copy", title: "Copy", systemImage: "doc.on.doc"),
                     ModulaContextAction(id: "forward", title: "Forward", systemImage: "arrowshape.turn.up.right"),
                     ModulaContextAction(id: "speak", title: "Read Aloud", systemImage: "speaker.wave.2"),
                     ModulaContextAction(id: "translate", title: "Translate", systemImage: "translate"),
                     ModulaContextAction(id: "remind", title: "Remind Me", systemImage: "alarm")]
        if capabilities.reply || capabilities.quoteReply {
            items.append(.init(id: "reply", title: "Reply", systemImage: "arrowshape.turn.up.left"))
        }
        if capabilities.report {
            items.append(.init(id: "report", title: "Report", systemImage: "exclamationmark.bubble", role: .destructive))
        }
        return items
    }

    static func conversation(capabilities: MessagingBackendCapabilities) -> [ModulaContextAction] {
        var items: [ModulaContextAction] = []
        if capabilities.mute {
            items.append(.init(id: "mute", title: "Mute", systemImage: "bell.slash"))
        }
        if capabilities.archive {
            items.append(.init(id: "archive", title: "Archive", systemImage: "archivebox"))
        }
        return items
    }
}

enum MessagingFixtures {
    static let now = Date(timeIntervalSince1970: 1_784_000_000)

    static let sophia = ConversationParticipant(
        id: "user-sophia",
        handle: "sophia.chen",
        displayName: "Sophia Chen",
        avatarURL: nil
    )
    static let marcus = ConversationParticipant(
        id: "user-marcus",
        handle: "marcus",
        displayName: "Marcus",
        avatarURL: nil
    )
    static let alex = ConversationParticipant(
        id: "user-alex",
        handle: "alex",
        displayName: "Alex",
        avatarURL: nil
    )
    static let me = ConversationParticipant(
        id: "user-me",
        handle: "me",
        displayName: "You",
        avatarURL: nil
    )

    static let unreadConversation = Conversation(
        id: "convo-sophia",
        kind: .direct,
        participants: [sophia],
        lastMessage: MessagePreview(
            id: "m-s-1",
            body: "Are you still working on the module SDK?",
            sentAt: now.addingTimeInterval(-120),
            senderID: sophia.id
        ),
        unreadCount: 2,
        updatedAt: now.addingTimeInterval(-120),
        titleOverride: nil
    )

    static let readConversation = Conversation(
        id: "convo-marcus",
        kind: .direct,
        participants: [marcus],
        lastMessage: MessagePreview(
            id: "m-m-1",
            body: "Sounds good.",
            sentAt: now.addingTimeInterval(-1260),
            senderID: marcus.id
        ),
        unreadCount: 0,
        updatedAt: now.addingTimeInterval(-1260),
        titleOverride: nil
    )

    static let request = MessageRequest(
        id: "req-alex",
        conversationID: "convo-alex",
        sender: alex,
        preview: "Wants to send you a message.",
        createdAt: now.addingTimeInterval(-3600)
    )

    static func thread(conversationID: ConversationID = "convo-sophia") -> [Message] {
        [
            Message(
                id: "m1",
                conversationID: conversationID,
                sender: sophia,
                body: .text("Are you still working on the module SDK?"),
                sentAt: now.addingTimeInterval(-3600),
                delivery: .sent,
                isOwn: false,
                localDraft: nil
            ),
            Message(
                id: "m2",
                conversationID: conversationID,
                sender: me,
                body: .text("Yes — native messaging is next."),
                sentAt: now.addingTimeInterval(-3000),
                delivery: .sent,
                isOwn: true,
                localDraft: nil
            ),
            Message(
                id: "m3",
                conversationID: conversationID,
                sender: sophia,
                body: .text("Sounds good. See you tomorrow."),
                sentAt: now.addingTimeInterval(-120),
                delivery: .sent,
                isOwn: false,
                localDraft: nil
            ),
            Message(
                id: "m-long",
                conversationID: conversationID,
                sender: sophia,
                body: .text(String(repeating: "This is a long message for Dynamic Type wrapping. ", count: 6)),
                sentAt: now.addingTimeInterval(-60),
                delivery: .sent,
                isOwn: false,
                localDraft: nil
            ),
            Message(
                id: "m-fail",
                conversationID: conversationID,
                sender: me,
                body: .text("This send failed and must be retryable."),
                sentAt: now.addingTimeInterval(-30),
                delivery: .failed,
                isOwn: true,
                localDraft: "This send failed and must be retryable."
            )
        ]
    }
}

#if DEBUG
/// DEBUG-only screenshot seed (`--debug-messages-fixture`). Never compiled into Release,
/// never sent to the server. Times are relative to launch so labels read naturally.
enum MessagingDebugFixture {
    static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("--debug-messages-fixture") }
    static let viewerID = "uitest-local-modules"

    static let sophia = ConversationParticipant(id: "fx-sophia", handle: "sophia.chen", displayName: "Sophia Chen", avatarURL: nil)
    static let marcus = ConversationParticipant(id: "fx-marcus", handle: "marcus", displayName: "Marcus Lee", avatarURL: nil)
    static let noor = ConversationParticipant(id: "fx-noor", handle: "noor", displayName: "Noor Haddad", avatarURL: nil)
    static let kai = ConversationParticipant(id: "fx-kai", handle: "kaij", displayName: "Kai Jensen", avatarURL: nil)
    static let me = ConversationParticipant(id: viewerID, handle: "modules", displayName: "You", avatarURL: nil)

    static func requests(now: Date = Date()) -> [MessageRequest] {
        let zoe = ConversationParticipant(id: "fx-zoe", handle: "zoe.adler", displayName: "Zoe Adler", avatarURL: nil)
        let ravi = ConversationParticipant(id: "fx-ravi", handle: "ravi", displayName: "Ravi Patel", avatarURL: nil)
        return [
            MessageRequest(id: "fx-req-zoe", conversationID: nil, sender: zoe,
                           preview: "Hi! Loved your Vault Notes module. Could I ask a couple of questions about the sync?",
                           createdAt: now.addingTimeInterval(-15 * 60)),
            MessageRequest(id: "fx-req-ravi", conversationID: nil, sender: ravi,
                           preview: "Hey, are you open to collaborating on a Moliboo outfit pack?",
                           createdAt: now.addingTimeInterval(-3 * 3600)),
        ]
    }

    static func inbox(now: Date = Date()) -> [Conversation] {
        func c(_ id: String, _ kind: ConversationKind, _ people: [ConversationParticipant], _ body: String, from: String?,
               minutes: Double, unread: Int, title: String? = nil) -> Conversation {
            let at = now.addingTimeInterval(-minutes * 60)
            return Conversation(id: id, kind: kind, participants: people,
                                lastMessage: MessagePreview(id: "\(id)-last", body: body, sentAt: at, senderID: from),
                                unreadCount: unread, updatedAt: at, titleOverride: title)
        }
        return [
            c("fx-sophia", .direct, [sophia], "Are you still working on the module SDK? I have a few ideas for the bridge.", from: sophia.id, minutes: 2, unread: 2),
            c("fx-crew", .group, [marcus, noor, kai], "Shipping the glass header tonight!", from: marcus.id, minutes: 24, unread: 5, title: "Design crew"),
            c("fx-marcus", .direct, [marcus], "Sounds good, see you tomorrow.", from: viewerID, minutes: 70, unread: 0),
            c("fx-noor", .direct, [noor], "Sent you the Vault Notes build notes.", from: noor.id, minutes: 60 * 26, unread: 0),
            c("fx-kai", .direct, [kai], "Haha that Moliboo is adorable", from: kai.id, minutes: 60 * 24 * 4, unread: 0),
        ]
    }

    static func thread(_ id: ConversationID, now: Date = Date()) -> [Message] {
        func m(_ mid: String, _ who: ConversationParticipant, _ text: String, minutes: Double, _ state: MessageDeliveryState = .sent) -> Message {
            Message(id: mid, conversationID: id, sender: who, body: .text(text), sentAt: now.addingTimeInterval(-minutes * 60),
                    delivery: state, isOwn: who.id == viewerID, localDraft: state == .failed ? text : nil)
        }
        let lines = ["Morning!", "Did the build go out?", "Yes, TestFlight is processing.", "Nice — the glass sidebar looks great.",
                     "Can you check the reels scrubber?", "On it.", "Buffered bar shows now.", "Love it"]
        var history: [Message] = []
        for day in stride(from: 14, through: 2, by: -1) {
            for (i, text) in lines.enumerated() {
                history.append(m("h\(day)-\(i)", i.isMultiple(of: 2) ? sophia : me, text, minutes: Double(day * 1440 - i * 7), .read))
            }
        }
        return history + [
            m("t1", sophia, "Hey! Did you see the new Activity tab?", minutes: 60 * 25),
            m("t2", me, "Yes, the glass chips came out really nice.", minutes: 60 * 25 - 2, .read),
            m("t3", sophia, "Are you still working on the module SDK?", minutes: 6),
            m("t4", sophia, "I have a few ideas for the bridge — mostly around permissions.", minutes: 5),
            m("t5", me, "Always. Send them over and I'll take a look tonight.", minutes: 4, .read),
            m("t6", me, "Also: https://modula.digital", minutes: 3, .delivered),
            m("t7", sophia, "Perfect, writing it up now", minutes: 2),
            m("t8", me, "This one didn't go through.", minutes: 1, .failed),
        ]
    }
}
#endif


// MARK: - Hold to react (iMessage-style focus)

/// What the long-pressed bubble hands to the conversation: the message, where its row sits on
/// screen, and the actions its menu offers (reactions come from the bar, not a submenu).
struct MessageFocusRequest: Identifiable, Equatable {
    var id: MessageID { message.id }
    let message: Message
    let position: MessageGroupPosition
    let frame: CGRect
    let actions: [ModulaContextAction]
    let canReact: Bool

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && lhs.frame == rhs.frame }
}

/// Places the reaction bar above and the menu below the lifted bubble, clamped to the screen.
/// Pure so it can be unit-tested.
enum MessageFocusLayout {
    static let barHeight: CGFloat = 52
    static let rowHeight: CGFloat = 46
    static let gap: CGFloat = 10
    /// One control group in the grouped card: its caption header + its row
    /// of icon buttons. The card adds `menuVerticalPadding` in total.
    static let groupHeaderHeight: CGFloat = 26
    static let groupRowHeight: CGFloat = 58
    static let menuVerticalPadding: CGFloat = 8
    /// The Back row at the top of the More submenu (minHeight 44, not a
    /// full `rowHeight` row).
    static let submenuBackRowHeight: CGFloat = 44

    struct Result: Equatable {
        /// Vertical shift applied to the bubble (and the bar/menu attached to it).
        var shift: CGFloat
        /// Height the bubble preview is clipped to (very long messages).
        var bubbleHeight: CGFloat
    }

    /// Height of the grouped card: one header + one button row per group,
    /// hairlines between groups, and the More row underneath when present.
    /// The More submenu is plain rows — use `submenuHeight(childCount:)`.
    static func groupedMenuHeight(groupCount: Int, hasMore: Bool, hasInfo: Bool = false) -> CGFloat {
        guard groupCount > 0 || hasMore || hasInfo else { return 0 }
        let groups = CGFloat(groupCount) * (groupHeaderHeight + groupRowHeight)
        var dividers = CGFloat(max(0, groupCount - 1)) + (hasMore && groupCount > 0 ? 1 : 0)
        if hasInfo && (groupCount > 0 || hasMore) { dividers += 1 }
        let more = hasMore ? rowHeight : 0
        let info = hasInfo ? rowHeight : 0
        return groups + dividers + more + info + menuVerticalPadding
    }

    /// Find 413: the info expansion inside the same tray. Fixed so the
    /// clamp in `resolve` can keep it on screen; the rows scroll inside
    /// it at accessibility sizes instead of growing past the screen.
    static let infoPanelHeight: CGFloat = 304

    /// Height of the More submenu: Back row + one plain row per child,
    /// plus one divider after Back and one between each pair of children
    /// (a divider is 1 pt, as in groupedMenuHeight).
    static func submenuHeight(childCount: Int) -> CGFloat {
        menuVerticalPadding + submenuBackRowHeight + CGFloat(childCount) * rowHeight
            + CGFloat(max(1, childCount))
    }

    static func resolve(bubble: CGRect, menuCount: Int, hasBar: Bool, container: CGRect, safeTop: CGFloat, safeBottom: CGFloat) -> Result {
        resolve(bubble: bubble, menuHeight: CGFloat(menuCount) * rowHeight, hasBar: hasBar,
                container: container, safeTop: safeTop, safeBottom: safeBottom)
    }

    static func resolve(bubble: CGRect, menuHeight: CGFloat, hasBar: Bool, container: CGRect, safeTop: CGFloat, safeBottom: CGFloat) -> Result {
        let top = container.minY + safeTop + 8
        let bottom = container.maxY - safeBottom - 8
        let above = hasBar ? barHeight + gap : 0
        let below = menuHeight > 0 ? menuHeight + gap : 0
        let available = max(80, bottom - top - above - below)
        let bubbleHeight = min(bubble.height, available)
        var minY = bubble.minY
        if minY - above < top { minY = top + above }
        if minY + bubbleHeight + below > bottom { minY = bottom - below - bubbleHeight }
        return Result(shift: minY - bubble.minY, bubbleHeight: bubbleHeight)
    }
}

/// Find 413: what the tray's info expansion may truthfully say about one
/// message. Pure so the honesty rules are unit-tested.
///
/// Encryption is per message, never per chat label: only an `e2ee-`
/// envelope id proves this message travelled as ciphertext. A plain
/// message in a chat treated as encrypted is named as plain, a local
/// bubble has not been sent at all, and everything else is plainly not
/// end-to-end encrypted. Receipts keep find 168's bargain: read is
/// shown only when the server offers receipts and this person has them
/// shown, and the tray never names who read it or when — no seen-by
/// pressure in a menu opened to react.
enum MessageTrayInfo {
    struct Row: Equatable, Identifiable, Sendable {
        let id: String
        let title: String
        let value: String
        let symbol: String
    }

    static func rows(message: Message, treatedAsEncrypted: Bool,
                     receiptsAvailable: Bool, receiptsShown: Bool) -> [Row] {
        var rows: [Row] = []
        let sender = message.isOwn ? "You" : message.sender.displayName
        let handle = message.sender.handle.trimmingCharacters(in: .whitespaces)
        rows.append(Row(id: "sender", title: "From",
                        value: !message.isOwn && !handle.isEmpty ? "\(sender) (@\(handle))" : sender,
                        symbol: "person.crop.circle"))
        rows.append(Row(id: "sent", title: message.id.hasPrefix("local-") ? "Written" : "Sent",
                        value: message.sentAt.formatted(date: .abbreviated, time: .shortened),
                        symbol: "clock"))
        if let editedAt = message.editedAt {
            rows.append(Row(id: "edited", title: "Edited",
                            value: editedAt.formatted(date: .abbreviated, time: .shortened),
                            symbol: "pencil"))
        }
        rows.append(encryptionRow(message: message, treatedAsEncrypted: treatedAsEncrypted))
        if message.isOwn, let delivery = deliveryRow(message: message, receiptsAvailable: receiptsAvailable,
                                                     receiptsShown: receiptsShown) {
            rows.append(delivery)
        }
        if let expiresAt = message.expiresAt {
            rows.append(Row(id: "expires", title: "Disappears",
                            value: expiresAt.formatted(date: .abbreviated, time: .shortened),
                            symbol: "timer"))
        }
        if message.isForwarded {
            rows.append(Row(id: "forwarded", title: "Forwarded",
                            value: message.forwardedName ?? "Original sender hidden",
                            symbol: "arrowshape.turn.up.right"))
        }
        return rows
    }

    static func encryptionRow(message: Message, treatedAsEncrypted: Bool) -> Row {
        if message.id.hasPrefix("local-") {
            return Row(id: "encryption", title: "Encryption",
                       value: "Not sent yet, so nothing has travelled anywhere.", symbol: "clock")
        }
        if message.id.hasPrefix("e2ee-") {
            return Row(id: "encryption", title: "Encryption",
                       value: "Encrypted envelope. Modula relayed ciphertext, not readable text.",
                       symbol: "lock.fill")
        }
        if treatedAsEncrypted {
            return Row(id: "encryption", title: "Encryption",
                       value: "Not encrypted. This is a standard message in a chat that is encrypted now.",
                       symbol: "lock.open")
        }
        return Row(id: "encryption", title: "Encryption",
                   value: "Not end-to-end encrypted.", symbol: "lock.open")
    }

    static func deliveryRow(message: Message, receiptsAvailable: Bool, receiptsShown: Bool) -> Row? {
        let value: String
        switch message.delivery {
        case .sending: value = "Sending"
        case .failed: value = "Not sent"
        case .sent: value = "Sent"
        case .delivered: value = "Delivered"
        case .read:
            // Read implies delivered; with receipts off or unavailable
            // the tray stops at delivered and says why, never who/when.
            if receiptsAvailable && receiptsShown {
                value = "Read"
            } else if receiptsAvailable {
                value = "Delivered. Read receipts are not shown."
            } else {
                value = "Delivered"
            }
        case .unknown: return nil
        }
        return Row(id: "delivery", title: "Delivery", value: value, symbol: "checkmark.message")
    }
}

struct MessageFocusOverlay: View {
    let request: MessageFocusRequest
    var currentReaction: String?
    var onSelect: (ModulaContextAction) -> Void
    var onMoreReactions: () -> Void
    var onDismiss: () -> Void

    static var quickReactions: [String] { QuickReactionPrefs.current }

    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var shown = false
    @State private var showingMore = false
    @State private var showingInfo = false

    var body: some View {
        GeometryReader { proxy in
            let container = proxy.frame(in: .global)
            // The More submenu is plain rows (Back + children); the grouped
            // card measures from its groups + the More row underneath.
            // (A ternary: ViewBuilder treats an if/else statement as views.)
            let menuHeight: CGFloat = showingInfo
                ? MessageFocusLayout.infoPanelHeight
                : showingMore
                    ? MessageFocusLayout.submenuHeight(childCount: visibleMenuActions.count)
                    : MessageFocusLayout.groupedMenuHeight(groupCount: focusGroups.count, hasMore: hasMoreRow, hasInfo: true)
            let layout = MessageFocusLayout.resolve(
                bubble: request.frame,
                menuHeight: menuHeight,
                hasBar: request.canReact,
                container: container,
                safeTop: proxy.safeAreaInsets.top,
                safeBottom: proxy.safeAreaInsets.bottom
            )
            let origin = CGPoint(x: request.frame.minX - container.minX, y: request.frame.minY - container.minY + layout.shift)
            let alignment: HorizontalAlignment = request.message.isOwn ? .trailing : .leading
            ZStack(alignment: .topLeading) {
                backdrop
                VStack(alignment: alignment, spacing: MessageFocusLayout.gap) {
                    if request.canReact { reactionBar.scaleEffect(shown ? 1 : 0.6, anchor: request.message.isOwn ? .bottomTrailing : .bottomLeading) }
                    MessageBubble(message: request.message, position: request.position, showsStatus: false, isPreview: true) { _ in }
                        .frame(width: request.frame.width, height: layout.bubbleHeight, alignment: .top)
                        .clipped()
                        .scaleEffect(shown && !reduceMotion ? 1.03 : 1, anchor: request.message.isOwn ? .trailing : .leading)
                        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
                        .allowsHitTesting(false)
                    actionMenu.scaleEffect(shown ? 1 : 0.6, anchor: request.message.isOwn ? .topTrailing : .topLeading)
                }
                .frame(width: request.frame.width, alignment: request.message.isOwn ? .trailing : .leading)
                .offset(x: origin.x, y: origin.y - (request.canReact ? MessageFocusLayout.barHeight + MessageFocusLayout.gap : 0))
                .opacity(shown ? 1 : 0)
            }
            .frame(width: container.width, height: container.height, alignment: .topLeading)
        }
        .ignoresSafeArea()
        .onAppear {
            HapticEngine.shared.play(.contextOpen)
            withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.32, dampingFraction: 0.78)) { shown = true }
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
        .accessibilityAction(.escape) { dismiss() }
        .accessibilityIdentifier("messages.focus")
    }

    private var backdrop: some View {
        Group {
            if reduceTransparency {
                Color.black.opacity(0.55)
            } else {
                Rectangle().fill(.ultraThinMaterial).overlay(Color.black.opacity(0.18))
            }
        }
        .opacity(shown ? 1 : 0)
        .contentShape(Rectangle())
        .onTapGesture { dismiss() }
        .accessibilityLabel("Close message menu")
        .accessibilityAddTraits(.isButton)
    }

    /// Round 62: the shared ModulaReactionPicker (same component and emoji rendering as posts,
    /// comments and Reels). Picking your current reaction again removes it.
    private var reactionBar: some View {
        ModulaReactionPicker(
            options: app.messaging.quickReactions(for: request.message.conversationID).map { emoji in
                ModulaEmojiReactionOption(id: emoji, emoji: emoji,
                                          title: currentReaction == emoji ? "Remove \(emoji) reaction" : "React \(emoji)")
            },
            selectedID: currentReaction,
            onPick: { option in select(.init(id: "react:\(option.emoji)", title: option.emoji)) },
            onMore: { onMoreReactions() }
        )
        .frame(height: MessageFocusLayout.barHeight)
        .accessibilityIdentifier("messages.focus.reactions")
    }

    private var visibleMenuActions: [ModulaContextAction] {
        if showingMore, let more = request.actions.first(where: { $0.id == MessageThreadMenu.Result.moreID }) {
            return more.children
        }
        return request.actions
    }

    /// Primary rows (everything except the More overflow) in their three
    /// control groups. Empty groups are omitted.
    private var focusGroups: [ModulaContextActionGroup] {
        MessageFocusGroups.groups(for: request.actions.filter { $0.id != MessageThreadMenu.Result.moreID })
    }

    private var hasMoreRow: Bool {
        request.actions.contains { $0.id == MessageThreadMenu.Result.moreID }
    }

    private var moreAction: ModulaContextAction? {
        request.actions.first { $0.id == MessageThreadMenu.Result.moreID }
    }

    private var actionMenu: some View {
        VStack(spacing: 0) {
            if showingInfo {
                infoPanel
            } else if showingMore {
                Button {
                    HapticEngine.shared.play(.selection)
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                        showingMore = false
                    }
                } label: {
                    HStack {
                        Image(systemName: "chevron.left")
                        Text("Back")
                        Spacer(minLength: 16)
                    }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to message actions")
                .accessibilityIdentifier("messages.focus.action.more.back")
                Divider().padding(.leading, 16)
                ForEach(Array(visibleMenuActions.enumerated()), id: \.element.id) { index, action in
                    menuRowButton(action)
                    if index < visibleMenuActions.count - 1 { Divider().padding(.leading, ModulaSpacing.md) }
                }
            } else {
                ForEach(Array(focusGroups.enumerated()), id: \.element.id) { index, group in
                    groupSection(group)
                    if index < focusGroups.count - 1 || hasMoreRow { Divider().padding(.leading, 16) }
                }
                if let more = moreAction { menuRowButton(more) }
                if !focusGroups.isEmpty || hasMoreRow { Divider().padding(.leading, 16) }
                Button {
                    HapticEngine.shared.play(.selection)
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                        showingInfo = true
                    }
                } label: {
                    HStack {
                        Text("Info")
                        Spacer(minLength: 16)
                        Image(systemName: "info.circle")
                    }
                    .font(.body)
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, ModulaSpacing.md)
                    .frame(minHeight: 44)
                    .frame(height: MessageFocusLayout.rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Message info")
                .accessibilityIdentifier("messages.focus.action.info")
            }
        }
        .padding(.vertical, 4)
        .frame(width: showingInfo ? 280 : 240)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false)
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: showingInfo)
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: showingMore)
        .accessibilityIdentifier("messages.focus.menu")
    }

    /// Find 413: info expands inside the same tray — back returns to
    /// react/act, nothing opens a second menu or sheet.
    private var infoPanel: some View {
        VStack(spacing: 0) {
            Button {
                HapticEngine.shared.play(.selection)
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                    showingInfo = false
                }
            } label: {
                HStack {
                    Image(systemName: "chevron.left")
                    Text("Back")
                    Spacer(minLength: 16)
                }
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to message actions")
            .accessibilityIdentifier("messages.focus.info.back")
            Divider().padding(.leading, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(MessageTrayInfo.rows(
                        message: request.message,
                        treatedAsEncrypted: app.messaging.isTreatedAsEncrypted(request.message.conversationID),
                        receiptsAvailable: app.messaging.capabilities.readReceipts,
                        receiptsShown: ModulaPreferences.chatShowReadReceipts)) { row in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: row.symbol)
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .frame(width: 22)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.title)
                                    .font(.caption2.weight(.semibold))
                                    .textCase(.uppercase)
                                    .foregroundStyle(.secondary)
                                Text(row.value)
                                    .font(.subheadline)
                                    .foregroundStyle(Color.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("messages.focus.info.\(row.id)")
                    }
                }
                .padding(16)
            }
        }
        .frame(height: MessageFocusLayout.infoPanelHeight - MessageFocusLayout.menuVerticalPadding)
        .accessibilityIdentifier("messages.focus.info")
    }

    /// One control group: a small caption and a row of icon buttons, each a
    /// tinted circle with its label underneath. Destructive actions keep
    /// their red treatment inside the group.
    private func groupSection(_ group: ModulaContextActionGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(group.title ?? "")
                .font(.caption2.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .frame(height: MessageFocusLayout.groupHeaderHeight)
                .accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(group.actions) { action in
                    groupButton(action)
                }
            }
            .frame(height: MessageFocusLayout.groupRowHeight)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(group.title ?? "") actions")
        .accessibilityIdentifier("messages.focus.group.\(group.id)")
    }

    private func groupButton(_ action: ModulaContextAction) -> some View {
        let destructive = action.role == .destructive
        return Button {
            guard action.isInteractive else { return }
            select(action)
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    Circle()
                        .fill(destructive ? Color.red.opacity(0.12) : Color.primary.opacity(0.08))
                        .frame(width: 38, height: 38)
                    if let symbol = action.systemImage {
                        Image(systemName: symbol)
                            .font(.system(size: 17, weight: .semibold))
                    }
                }
                Text(action.title)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(destructive ? Color.red : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: MessageFocusLayout.groupRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.93, haptic: .selection))
        .disabled(!action.isInteractive)
        .opacity(action.isInteractive ? 1 : 0.4)
        .accessibilityIdentifier("messages.focus.action.\(action.id)")
        .accessibilityLabel(action.resolvedAccessibilityLabel)
    }

    /// The old flat list row, unchanged: the More row below the groups and
    /// every row of the More submenu.
    private func menuRowButton(_ action: ModulaContextAction) -> some View {
        Button {
            guard action.isInteractive else { return }
            if action.id == MessageThreadMenu.Result.moreID, !action.children.isEmpty {
                HapticEngine.shared.play(.selection)
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                    showingMore = true
                }
            } else {
                select(action)
            }
        } label: {
            HStack {
                Text(action.title)
                Spacer(minLength: 16)
                if let symbol = action.systemImage { Image(systemName: symbol) }
            }
            .font(.body)
            .foregroundStyle(action.role == .destructive ? Color.red : Color.primary)
            .padding(.horizontal, ModulaSpacing.md)
            .frame(minHeight: 44)
            .frame(height: MessageFocusLayout.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: nil))
        .disabled(!action.isInteractive)
        .opacity(action.isInteractive ? 1 : 0.4)
        .accessibilityIdentifier("messages.focus.action.\(action.id)")
    }

    private func select(_ action: ModulaContextAction) {
        onSelect(action)
        dismiss()
    }

    private func dismiss() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { shown = false }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 140))
            onDismiss()
        }
    }
}
