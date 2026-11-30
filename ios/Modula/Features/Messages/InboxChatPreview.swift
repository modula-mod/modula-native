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

/// Layout for the long-press preview card. A tall fixed frame with a spacer used to leave a
/// huge empty white area when only the inbox last-message snippet was available.
enum InboxChatPreviewLayout {
    static let width: CGFloat = 340
    static let maxHeight: CGFloat = 420
    static let headerHeight: CGFloat = 72
    static let rowEstimate: CGFloat = 36
    static let rowSpacing: CGFloat = 6
    static let bodyPadding: CGFloat = 24
    static let emptyBody: CGFloat = 140

    static func height(lineCount: Int, empty: Bool) -> CGFloat {
        if empty { return min(maxHeight, headerHeight + emptyBody) }
        let rows = CGFloat(max(lineCount, 1))
        let body = rows * rowEstimate + max(rows - 1, 0) * rowSpacing + bodyPadding
        return min(maxHeight, headerHeight + body)
    }

    static func needsScroll(lineCount: Int) -> Bool {
        !((lineCount == 0) || height(lineCount: lineCount, empty: false) < maxHeight)
    }
}

@MainActor
enum InboxChatPreviewCache {
    static let maxLines = 8
    private static let capacity = 24
    private static let persistKey = "messages.inbox.previewLines.v1"
    private static var entries: [ConversationID: (key: String, lines: [InboxChatPreviewLine])] = [:]
    private static var order: [ConversationID] = []
    private static var disk: [ConversationID: [InboxChatPreviewLine]] = loadDisk()

    /// Cached lines for a chat; rebuilt only when its newest message changes.
    /// In-memory thread first, then a disk snapshot from the last time the thread was on
    /// this device (so a long-press still shows recent messages after the thread is evicted),
    /// then the inbox last-message snippet. A newer inbox snippet is appended onto a snapshot
    /// so a message that arrived without opening the chat still appears.
    static func lines(for conversation: Conversation, messages: [Message]) -> [InboxChatPreviewLine] {
        let key = messages.last?.id ?? conversation.lastMessage?.id ?? "empty"
        if let hit = entries[conversation.id], hit.key == key { return hit.lines }
        let lines = build(conversation: conversation, messages: messages)
        remember(conversation.id, key: key, lines: lines, persist: !messages.isEmpty || disk[conversation.id] != nil)
        return lines
    }

    /// Persist the latest thread so a later long-press can show more than the inbox snippet.
    static func remember(conversationID: ConversationID, messages: [Message]) {
        let recent = messages.filter { !$0.isDeleted }
        guard let last = recent.last else { return }
        let lines = recent.suffix(maxLines).map(line(from:))
        remember(conversationID, key: last.id, lines: lines, persist: true)
    }

    static func build(conversation: Conversation, messages: [Message]) -> [InboxChatPreviewLine] {
        let recent = messages.filter { !$0.isDeleted }.suffix(maxLines)
        if !recent.isEmpty {
            return recent.map(line(from:))
        }
        var stored = disk[conversation.id] ?? []
        if let last = conversation.lastMessage {
            let snippet = line(from: last)
            if stored.last?.id != last.id {
                stored = Array((stored + [snippet]).suffix(maxLines))
            } else if stored.isEmpty {
                stored = [snippet]
            }
            return stored
        }
        return stored
    }

    private static func line(from message: Message) -> InboxChatPreviewLine {
        let raw = MessagePreviewText.plain(message.previewText)
        let text: String
        switch message.kind {
        case .voice: text = "Voice note"
        case .media: text = raw.isEmpty ? "Photo or video" : raw
        default: text = raw.isEmpty ? "Attachment" : raw
        }
        return InboxChatPreviewLine(id: message.id, text: text, isOwn: message.isOwn)
    }

    private static func line(from last: MessagePreview) -> InboxChatPreviewLine {
        let raw = MessagePreviewText.plain(last.body)
        let text = last.kind == .voice ? "Voice note" : (raw.isEmpty ? "Attachment" : raw)
        return InboxChatPreviewLine(id: last.id, text: text, isOwn: false)
    }

    private static func remember(_ id: ConversationID, key: String, lines: [InboxChatPreviewLine], persist: Bool) {
        if let hit = entries[id], hit.key == key, hit.lines == lines { return }
        entries[id] = (key, lines)
        order.removeAll { $0 == id }
        order.append(id)
        if order.count > capacity {
            let evicted = order.removeFirst()
            entries[evicted] = nil
        }
        guard persist, !lines.isEmpty else { return }
        disk[id] = lines
        if disk.count > capacity {
            let extra = disk.keys.filter { !order.contains($0) }
            for key in extra.prefix(disk.count - capacity) { disk[key] = nil }
        }
        saveDisk()
    }

    static func clear() {
        entries = [:]
        order = []
        disk = [:]
        UserDefaults.standard.removeObject(forKey: persistKey)
    }

    /// Drops the in-memory table only, so tests can prove the disk snapshot is what fills a later preview.
    static func clearMemoryForTests() {
        entries = [:]
        order = []
    }

    private static func loadDisk() -> [ConversationID: [InboxChatPreviewLine]] {
        guard let data = UserDefaults.standard.data(forKey: persistKey),
              let raw = try? JSONDecoder().decode([String: [LineDTO]].self, from: data) else { return [:] }
        return raw.mapValues { $0.map(\.line) }
    }

    private static func saveDisk() {
        let raw = Dictionary(uniqueKeysWithValues: disk.map { ($0.key, $0.value.map(LineDTO.init)) })
        UserDefaults.standard.set(try? JSONEncoder().encode(raw), forKey: persistKey)
    }

    private struct LineDTO: Codable {
        var id: String
        var text: String
        var isOwn: Bool
        init(_ line: InboxChatPreviewLine) { id = line.id; text = line.text; isOwn = line.isOwn }
        var line: InboxChatPreviewLine { InboxChatPreviewLine(id: id, text: text, isOwn: isOwn) }
    }
}

struct InboxChatPreviewCard: View {
    let conversation: Conversation
    var viewerID: String?
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let lines = linesWithOwnership
        let height = InboxChatPreviewLayout.height(lineCount: lines.count, empty: lines.isEmpty)
        let scroll = InboxChatPreviewLayout.needsScroll(lineCount: lines.count)
        VStack(spacing: 0) {
            AnyView(header)
            Divider().opacity(0.5)
            if lines.isEmpty {
                ModulaEmptyState(title: "No messages yet", message: "Say hello when you open the chat.", symbol: "bubble.left")
                    .padding(.vertical, 12)
            } else if scroll {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        thread(lines)
                            .padding(12)
                    }
                    .defaultScrollAnchor(.bottom)
                    .onAppear { proxy.scrollTo("preview-last", anchor: .bottom) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                thread(lines)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .bottom)
            }
        }
        .frame(width: InboxChatPreviewLayout.width)
        .frame(height: height, alignment: .top)
        .background { previewBackdrop }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preview of \(app.messaging.title(for: conversation))")
    }

    /// Thread messages know `isOwn`; the last inbox snippet (when the thread is not loaded)
    /// uses the last sender id. Earlier snapshot lines keep the ownership they were saved with.
    private var linesWithOwnership: [InboxChatPreviewLine] {
        let live = app.messaging.messages(for: conversation.id)
        var lines = InboxChatPreviewCache.lines(for: conversation, messages: live)
        if live.isEmpty, let last = conversation.lastMessage, let sender = last.senderID, let viewerID,
           let index = lines.lastIndex(where: { $0.id == last.id }) {
            let line = lines[index]
            lines[index] = InboxChatPreviewLine(id: line.id, text: line.text, isOwn: sender == viewerID)
        }
        return lines
    }

    private func thread(_ lines: [InboxChatPreviewLine]) -> some View {
        VStack(alignment: .leading, spacing: InboxChatPreviewLayout.rowSpacing) {
            // Index-keyed: a duplicated message id can't trip ForEach identity.
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                bubble(line)
                    .id(index == lines.count - 1 ? "preview-last" : "preview-\(index)")
            }
        }
    }

    /// Same backdrop as the open chat: theme, then this chat's wallpaper, then the app canvas.
    /// A solid systemBackground made a short thread look like a blank white card.
    @ViewBuilder
    private var previewBackdrop: some View {
        if let theme = app.messaging.theme(for: conversation.id), !ChatThemePalette.background(theme).isEmpty {
            ChatThemeBackground(theme: theme)
        } else if app.messaging.wallpaper(for: conversation.id) != .none {
            MessagesWallpaper(conversationID: conversation.id)
        } else {
            Color(uiColor: .systemGroupedBackground)
        }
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
