import SwiftUI

// MARK: - Round 61: chat-row long-press preview (Messenger-style)
//
// The row's context menu shows a read-only card with the chat's header and its last few
// messages, built only from data already on the device (no network). The card is built lazily
// (SwiftUI evaluates `preview:` only when the menu opens) and its rows are memoised per chat
// in a small main-actor cache keyed by the newest message, so a second long-press is instant.

/// One line of the preview: just what the card draws.
struct InboxChatPreviewLine: Identifiable, Hashable, Sendable {
    let id: String
    let text: String
    let isOwn: Bool
}

@MainActor
enum InboxChatPreviewCache {
    static let maxLines = 8
    private static let capacity = 24
    private static var entries: [ConversationID: (key: String, lines: [InboxChatPreviewLine])] = [:]
    private static var order: [ConversationID] = []

    /// Cached lines for a chat; rebuilt only when its newest message changes.
    static func lines(for conversation: Conversation, messages: [Message]) -> [InboxChatPreviewLine] {
        let key = messages.last?.id ?? conversation.lastMessage?.id ?? "empty"
        if let hit = entries[conversation.id], hit.key == key { return hit.lines }
        let lines = build(conversation: conversation, messages: messages)
        entries[conversation.id] = (key, lines)
        order.removeAll { $0 == conversation.id }
        order.append(conversation.id)
        if order.count > capacity { entries[order.removeFirst()] = nil }
        return lines
    }

    static func build(conversation: Conversation, messages: [Message]) -> [InboxChatPreviewLine] {
        let recent = messages.filter { !$0.isDeleted }.suffix(maxLines)
        if !recent.isEmpty {
            return recent.map { message in
                let raw = MessagePreviewText.plain(message.previewText)
                let text: String
                switch message.kind {
                case .voice: text = "Voice note"
                case .media: text = raw.isEmpty ? "Photo or video" : raw
                default: text = raw.isEmpty ? "Attachment" : raw
                }
                return InboxChatPreviewLine(id: message.id, text: text, isOwn: message.isOwn)
            }
        }
        // Thread not loaded yet: the inbox row's last message is all we have locally.
        guard let last = conversation.lastMessage else { return [] }
        let raw = MessagePreviewText.plain(last.body)
        return [InboxChatPreviewLine(id: last.id, text: last.kind == .voice ? "Voice note" : (raw.isEmpty ? "Attachment" : raw),
                                     isOwn: false)]
    }

    static func clear() { entries = [:]; order = [] }
}

struct InboxChatPreviewCard: View {
    let conversation: Conversation
    var viewerID: String?
    @Environment(AppEnvironment.self) private var app

    static let size = CGSize(width: 340, height: 420)

    var body: some View {
        let lines = linesWithOwnership
        VStack(spacing: 0) {
            AnyView(header)
            Divider().opacity(0.5)
            if lines.isEmpty {
                ModulaEmptyState(title: "No messages yet", message: "Say hello when you open the chat.", symbol: "bubble.left")
                    .frame(maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Spacer(minLength: 0)
                    // Index-keyed: a duplicated message id can't trip ForEach identity.
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in bubble(line) }
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .clipped()
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(uiColor: .systemBackground))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preview of \(app.messaging.title(for: conversation))")
    }

    /// Thread messages know `isOwn`; the inbox-only fallback uses the last sender id.
    private var linesWithOwnership: [InboxChatPreviewLine] {
        let lines = InboxChatPreviewCache.lines(for: conversation, messages: app.messaging.messages(for: conversation.id))
        guard app.messaging.messages(for: conversation.id).isEmpty, let line = lines.first,
              let sender = conversation.lastMessage?.senderID, let viewerID else { return lines }
        return [InboxChatPreviewLine(id: line.id, text: line.text, isOwn: sender == viewerID)]
    }

    private var header: some View {
        HStack(spacing: 10) {
            ConversationAvatar(participants: conversation.participants, size: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.messaging.title(for: conversation))
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                if conversation.kind == .direct, app.messaging.capabilities.presence {
                    MessagePresenceLabel(
                        item: conversation.participants.first.flatMap { app.messaging.presence(for: $0.id) },
                        hiddenByPrivacy: app.messaging.capabilities.privacyControls && app.messaging.privacy.presenceVisibility == .nobody
                    )
                } else if let handle = conversation.handleLabel {
                    Text(handle).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
    }

    private func bubble(_ line: InboxChatPreviewLine) -> some View {
        HStack {
            if line.isOwn { Spacer(minLength: 48) }
            Text(line.text)
                .font(.subheadline)
                .foregroundStyle(line.isOwn ? Color.modulaOnPrimary : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(line.isOwn ? Color.modulaPrimaryFill : Color.primary.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if !line.isOwn { Spacer(minLength: 48) }
        }
    }
}

// MARK: - Round 61: select-mode action bar (replaces the dock while selecting chats)

struct InboxSelectionBar: View {
    let count: Int
    var canMarkRead: Bool
    var canMute: Bool
    var canArchive: Bool
    var onRead: () -> Void
    var onPin: () -> Void
    var onMute: () -> Void
    var onArchive: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            if canMarkRead { item("Read", symbol: "checkmark.message", action: onRead) }
            item("Pin", symbol: "pin", action: onPin)
            if canMute { item("Mute", symbol: "bell.slash", action: onMute) }
            item(canArchive ? "Archive" : "Hide", symbol: canArchive ? "archivebox" : "eye.slash", action: onArchive)
        }
        .disabled(count == 0)
        .opacity(count == 0 ? 0.45 : 1)
        .padding(5)
        .modulaGlass(in: Capsule(), interactive: false)
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.bottom, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(count == 1 ? "1 chat selected" : "\(count) chats selected")
        .accessibilityIdentifier("messages.inbox.selectionBar")
    }

    private func item(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
                Text(title).font(.caption2.weight(.semibold)).fixedSize()
            }
            .foregroundStyle(Color.primary)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
        .accessibilityLabel(title)
    }
}
