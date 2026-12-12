import SwiftUI

/// Round 15: pinned chats as big avatars at the top of the inbox (like system Messages),
/// with the newest unread message floating above in a small glass bubble.
/// Settings: Messages › "Pinned chats as avatars" (`MessagesPinnedGridPreference`).
enum MessagesPinnedGridPreference {
    static let key = "messages.pinnedAsGrid.v1"
    /// Short preview for the bubble: one line of text, never empty.
    static func bubbleText(_ preview: MessagePreview?) -> String? {
        guard let body = preview?.body.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty else { return nil }
        // Find 253a B1: redact before taking the first line, so cutting
        // the raw text cannot drop a closing marker and expose a spoiler.
        let safe = ModulaRichText.redactingHiddenContent(in: body)
        let firstLine = safe.split(whereSeparator: \.isNewline).first.map(String.init) ?? safe
        let visible = ModulaRichText.plainText(firstLine).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !visible.isEmpty else { return nil }
        return visible.count > 40 ? String(visible.prefix(39)) + "…" : visible
    }
}

struct MessagesPinnedGrid: View {
    let conversations: [Conversation]
    var onOpen: (Conversation) -> Void
    var onUnpin: (Conversation) -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var appeared = false

    private var avatarSize: CGFloat { dynamicTypeSize.isAccessibilitySize ? 56 : 66 }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 120 : 92), spacing: ModulaSpacing.sm)],
                  spacing: ModulaSpacing.md) {
            ForEach(Array(conversations.enumerated()), id: \.element.id) { index, conversation in
                tile(conversation)
                    .scaleEffect(appeared || reduceMotion ? 1 : 0.82)
                    .opacity(appeared ? 1 : 0)
                    .animation(reduceMotion ? .easeOut(duration: 0.15)
                               : .spring(response: 0.45, dampingFraction: 0.72).delay(Double(index) * 0.04),
                               value: appeared)
            }
        }
        .padding(.vertical, ModulaSpacing.xs)
        .onAppear { appeared = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pinned chats")
        .accessibilityIdentifier("messages.pinnedGrid")
    }

    private func tile(_ conversation: Conversation) -> some View {
        let unread = conversation.isUnread || MessagingExtras.shared.isMarkedUnread(conversation.id)
        let title = app.messaging.title(for: conversation)
        return Button {
            HapticEngine.shared.play(.selection)
            onOpen(conversation)
        } label: {
            VStack(spacing: ModulaSpacing.xxs) {
                ZStack(alignment: .top) {
                    ConversationAvatar(participants: conversation.participants, unread: unread, size: avatarSize)
                        .padding(.top, unread ? 22 : 0)
                        .overlay(alignment: .topTrailing) {
                            if conversation.unreadCount > 0 {
                                Text(conversation.unreadCount > 99 ? "99+" : "\(conversation.unreadCount)")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(Color(uiColor: .systemBackground))
                                    .padding(.horizontal, 6)
                                    .frame(minWidth: 22, minHeight: 22)
                                    .background(Color.primary, in: Capsule())
                                    .offset(x: 4, y: unread ? 20 : -2)
                                    .contentTransition(.numericText())
                                    .accessibilityHidden(true)
                            }
                        }
                    if unread, let bubble = MessagesPinnedGridPreference.bubbleText(conversation.lastMessage) {
                        Text(bubble)
                            .font(.caption2)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .frame(minHeight: 22)
                            .frame(maxWidth: avatarSize + 24)
                            .modulaGlass(in: Capsule(), interactive: false)
                            .transition(.opacity)
                            .accessibilityHidden(true)
                    }
                }
                Text(title)
                    .font(.caption.weight(unread ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
        .contextMenu {
            Button("Unpin", systemImage: "pin.slash") { onUnpin(conversation) }
        }
        .accessibilityLabel(unread ? "\(title), unread" : title)
        .accessibilityHint("Opens the chat")
        .accessibilityAction(named: "Unpin") { onUnpin(conversation) }
        .accessibilityIdentifier("messages.pinnedGrid.\(conversation.id)")
    }
}
