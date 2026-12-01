import Foundation

/// Round 49: "Your circle" (the people from your eight most recent 1:1 chats), worked out once
/// per inbox change. The inbox asked for it three times per render (toolbar toggle, header check,
/// the row itself), and each time sorted every conversation. Now it filters to 1:1 chats first,
/// sorts only those, and memoises the answer on the main actor.
@MainActor
enum InboxCircle {
    struct Value {
        let people: [(ConversationID, ConversationParticipant)]
        /// Circle chats with unread messages (the face gets an accent dot).
        let unread: Set<ConversationID>
    }

    static let size = 8
    private static var last: (source: [Conversation], value: Value)?
    private(set) static var builds = 0

    static func compute(_ conversations: [Conversation]) -> Value {
        if let last, last.source == conversations { return last.value }
        let direct = conversations.filter { $0.kind == .direct && $0.participants.count == 1 }
        let top = MessagingOrdering.conversationsNewestFirst(direct).prefix(size)
        let value = Value(
            people: top.map { ($0.id, $0.participants[0]) },
            unread: Set(top.filter(\.isUnread).map(\.id))
        )
        builds += 1
        last = (conversations, value)
        return value
    }

    static func reset() { last = nil }
}
