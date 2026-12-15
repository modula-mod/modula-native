import SwiftUI
import OSLog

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
    /// Disappearing deadline carried WITH the line, so a remembered line is
    /// dropped on read once it passes — not only when the thread is rebuilt.
    var expiresAt: Date? = nil
}

/// Layout for the long-press preview card. A tall fixed frame with a spacer used to leave a
/// huge empty white area when only the inbox last-message snippet was available.
enum InboxChatPreviewLayout {
    static let width: CGFloat = 340
    static let maxHeight: CGFloat = 520
    static let headerHeight: CGFloat = 72
    static let rowEstimate: CGFloat = 36
    static let rowSpacing: CGFloat = 6
    static let bodyPadding: CGFloat = 24
    static let emptyBody: CGFloat = 140
    static let loadingHeight: CGFloat = 320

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
    static let maxLines = 15
    private static let capacity = 24
    private static var entries: [ConversationID: (key: String, lines: [InboxChatPreviewLine])] = [:]
    private static var order: [ConversationID] = []
    /// Ids this session has SEEN deleted or expired, per chat (bounded, newest
    /// last). The inbox snippet (`MessagePreview`) carries no deleted/expiresAt
    /// flag, so without this an all-expired thread would clear the lines and the
    /// stale snippet would walk straight back in. What this cannot know: a
    /// deletion in a chat never loaded this session, in a snippet the server
    /// has not refreshed — the server blanks deleted bodies and excludes
    /// expired rows at fetch, and the card fetches the real thread on open.
    private static var retiredIDs: [ConversationID: [MessageID]] = [:]
    private static let retiredCapacity = 64
    private static var purgedLegacyDiskCache = false

    /// Settings audit S01: this cache used to persist the last 15 lines of up to 24 chats as
    /// plaintext JSON in UserDefaults — and because decrypted E2EE messages are merged into
    /// the same thread model, decrypted (and disappearing) text landed on disk in the clear,
    /// where the old device-settings export also picked it up. The cache is now memory-only:
    /// the preview card already fetches the real thread when only the inbox snippet is loaded,
    /// so nothing is lost but a plaintext copy. The legacy key is deleted on the deferred
    /// launch task (`purgeLegacyDiskCache()`, off the first-frame path) and, belt and
    /// braces, on first cache use.
    static func purgeLegacyDiskCache() {
        purgeLegacyDiskCacheIfNeeded()
    }

    private static func purgeLegacyDiskCacheIfNeeded() {
        guard !purgedLegacyDiskCache else { return }
        purgedLegacyDiskCache = true
        UserDefaults.standard.removeObject(forKey: "messages.inbox.previewLines.v1")
    }

    /// Lines for a chat, revalidated against `now` on every read. A loaded thread
    /// is authoritative (including "nothing visible left" — no entry or snippet
    /// fallback) and memoised only while its visible tail is unchanged; with no
    /// thread loaded, the remembered lines are pruned of anything expired or
    /// known-deleted and the inbox snippet is checked the same way, so a cache
    /// hit can never return text built before it disappeared.
    static func lines(for conversation: Conversation, messages: [Message], now: Date = Date()) -> [InboxChatPreviewLine] {
        purgeLegacyDiskCacheIfNeeded()
        let key = Self.cacheKey(messages: messages, conversation: conversation, now: now)
        if !messages.isEmpty, let hit = entries[conversation.id], hit.key == key {
            return revalidated(hit.lines, conversationID: conversation.id, now: now)
        }
        let lines = build(conversation: conversation, messages: messages, now: now)
        if lines.isEmpty {
            forget(conversation.id)
        } else {
            remember(conversation.id, key: key, lines: lines)
        }
        return lines
    }

    /// Keyed by the VISIBLE tail (ids + expiry), so a deletion or an expiry
    /// changes the key even when the newest raw message and the raw count do
    /// not, and a 1-line snippet cannot shadow a later full thread ending on
    /// the same last-message id (the bug behind the "only Hey ya" preview).
    static func cacheKey(messages: [Message], conversation: Conversation, now: Date = Date()) -> String {
        guard !messages.isEmpty else {
            return "snippet#\(conversation.lastMessage?.id ?? "empty")"
        }
        return threadKey(visible: visible(messages, now: now))
    }

    private static func threadKey(visible: [Message]) -> String {
        let tail = visible.suffix(maxLines)
            .map { "\($0.id)@\($0.expiresAt?.timeIntervalSince1970 ?? 0)" }
            .joined(separator: ",")
        return "thread#\(visible.count)#\(tail)"
    }

    /// `messages` is the unfiltered loaded thread: deleted/expired ids are
    /// recorded, and a thread with nothing visible left CLEARS the entry
    /// instead of leaving the old lines standing.
    static func remember(conversationID: ConversationID, messages: [Message], now: Date = Date()) {
        purgeLegacyDiskCacheIfNeeded()
        recordRetired(messages, conversationID: conversationID, now: now)
        let recent = visible(messages, now: now)
        guard !recent.isEmpty else {
            forget(conversationID)
            return
        }
        remember(conversationID, key: threadKey(visible: recent),
                 lines: recent.suffix(maxLines).map(line(from:)))
    }

    static func build(conversation: Conversation, messages: [Message], now: Date = Date()) -> [InboxChatPreviewLine] {
        if !messages.isEmpty {
            // Authoritative: all-expired/all-deleted previews as empty, never
            // as the remembered lines or the snippet the thread just disproved.
            recordRetired(messages, conversationID: conversation.id, now: now)
            let recent = visible(messages, now: now).suffix(maxLines)
            if recent.isEmpty { forget(conversation.id) }
            return recent.map(line(from:))
        }
        // A snippet the server has since blanked (deleted) or whose timer has
        // run out also retires a remembered line for the same message.
        if let last = conversation.lastMessage,
           (last.kind == .text && MessagePreviewText.plain(last.body).isEmpty)
            || (inferredExpiry(last, conversation: conversation).map { $0 <= now } ?? false) {
            retire(last.id, conversationID: conversation.id)
        }
        let stored = revalidated(entries[conversation.id]?.lines ?? [],
                                 conversationID: conversation.id, now: now)
        guard let last = conversation.lastMessage,
              !stored.contains(where: { $0.id == last.id }),
              let snippet = snippetLine(last, conversation: conversation, now: now) else {
            return stored
        }
        // A newer inbox snippet is appended so a message that arrived without
        // opening the chat still appears.
        return Array((stored + [snippet]).suffix(maxLines))
    }

    /// The snippet, or nil when this session knows it is gone: its id was seen
    /// deleted/expired, the server blanked a deleted text body, or the chat's
    /// disappearing timer has run out since it was sent. The timer is the
    /// CURRENT one (the snippet carries no deadline of its own), so a
    /// pre-timer message can be hidden here until the card's thread fetch
    /// restores it — privacy first, and it self-heals on open.
    private static func snippetLine(_ last: MessagePreview, conversation: Conversation, now: Date) -> InboxChatPreviewLine? {
        guard !(retiredIDs[conversation.id]?.contains(last.id) ?? false) else { return nil }
        if last.kind == .text, MessagePreviewText.plain(last.body).isEmpty { return nil }
        let expiry = inferredExpiry(last, conversation: conversation)
        if let expiry, expiry <= now { return nil }
        var snippet = line(from: last)
        snippet.expiresAt = expiry
        return snippet
    }

    private static func inferredExpiry(_ last: MessagePreview, conversation: Conversation) -> Date? {
        conversation.disappearingTtlSeconds.flatMap { ttl -> Date? in
            ttl > 0 ? last.sentAt.addingTimeInterval(TimeInterval(ttl)) : nil
        }
    }

    /// Deleted and expired disappearing messages never enter even the in-memory preview.
    private static func visible(_ messages: [Message], now: Date = Date()) -> [Message] {
        messages.filter { !$0.isDeleted && ($0.expiresAt.map { $0 > now } ?? true) }
    }

    /// Drops lines whose deadline has passed or whose id is known retired;
    /// a line dropped for expiry retires its id, so the snippet for the same
    /// message cannot re-append the text the line just lost.
    private static func revalidated(_ lines: [InboxChatPreviewLine], conversationID: ConversationID, now: Date) -> [InboxChatPreviewLine] {
        for line in lines where (line.expiresAt.map { $0 <= now } ?? false) {
            retire(line.id, conversationID: conversationID)
        }
        let retired = Set(retiredIDs[conversationID] ?? [])
        return lines.filter { !retired.contains($0.id) && ($0.expiresAt.map { $0 > now } ?? true) }
    }

    private static func recordRetired(_ messages: [Message], conversationID: ConversationID, now: Date) {
        for message in messages where message.isDeleted || (message.expiresAt.map { $0 <= now } ?? false) {
            retire(message.id, conversationID: conversationID)
        }
    }

    private static func retire(_ id: MessageID, conversationID: ConversationID) {
        var retired = retiredIDs[conversationID] ?? []
        guard !retired.contains(id) else { return }
        retired.append(id)
        retiredIDs[conversationID] = Array(retired.suffix(retiredCapacity))
    }

    private static func forget(_ id: ConversationID) {
        entries[id] = nil
        order.removeAll { $0 == id }
    }

    private static func line(from message: Message) -> InboxChatPreviewLine {
        let raw = MessagePreviewText.plain(message.previewText)
        let text: String
        switch message.kind {
        case .voice: text = "Voice note"
        case .media: text = raw.isEmpty ? "Attachment" : raw
        default: text = raw.isEmpty ? "Attachment" : raw
        }
        return InboxChatPreviewLine(id: message.id, text: text, isOwn: message.isOwn, expiresAt: message.expiresAt)
    }

    private static func line(from last: MessagePreview) -> InboxChatPreviewLine {
        let raw = MessagePreviewText.plain(last.body)
        let text = last.kind == .voice ? "Voice note"
            : last.attachmentSummary.map { raw.isEmpty ? $0 : "\($0) · \(raw)" }
            ?? (raw.isEmpty ? "Attachment" : raw)
        return InboxChatPreviewLine(id: last.id, text: text, isOwn: false)
    }

    private static func remember(_ id: ConversationID, key: String, lines: [InboxChatPreviewLine]) {
        guard !lines.isEmpty else { return }
        if let hit = entries[id], hit.key == key, hit.lines == lines { return }
        entries[id] = (key, lines)
        order.removeAll { $0 == id }
        order.append(id)
        if order.count > capacity {
            let evicted = order.removeFirst()
            entries[evicted] = nil
        }
    }

    static func clear() {
        entries = [:]
        order = []
        retiredIDs = [:]
        purgedLegacyDiskCache = true
        UserDefaults.standard.removeObject(forKey: "messages.inbox.previewLines.v1")
    }

    /// Drops the in-memory table, so tests can prove a later preview is rebuilt from the
    /// loaded thread rather than a stored snapshot.
    static func clearMemoryForTests() {
        entries = [:]
        order = []
        retiredIDs = [:]
    }
}

struct InboxChatPreviewCard: View {
    let conversation: Conversation
    var viewerID: String?
    @Environment(AppEnvironment.self) private var app
    @State private var loading = false

    var body: some View {
        let lines = linesWithOwnership
        let waiting = loading && lines.count <= 1
        let height = waiting
            ? InboxChatPreviewLayout.loadingHeight
            : InboxChatPreviewLayout.height(lineCount: max(lines.count, waiting ? 3 : 0), empty: lines.isEmpty && !waiting)
        let scroll = InboxChatPreviewLayout.needsScroll(lineCount: lines.count) || waiting
        VStack(spacing: 0) {
            AnyView(header)
            Divider().opacity(0.5)
            if waiting {
                VStack(spacing: 10) {
                    if !lines.isEmpty { thread(lines).padding(.horizontal, 12).padding(.top, 8) }
                    Spacer(minLength: 0)
                    ProgressView()
                    Text("Loading messages")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if lines.isEmpty {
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
                    .onChange(of: lines.count) { _, _ in
                        proxy.scrollTo("preview-last", anchor: .bottom)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                thread(lines)
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
        .frame(width: InboxChatPreviewLayout.width)
        .frame(height: height, alignment: .top)
        .background { previewBackdrop }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .task { await loadIfNeeded() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preview of \(app.messaging.title(for: conversation))")
    }

    /// Fetches the real thread without marking it read when we only have the inbox snippet.
    private func loadIfNeeded() async {
        let live = app.messaging.messages(for: conversation.id)
        let snapshotCount = InboxChatPreviewCache.lines(for: conversation, messages: live).count
        #if DEBUG
        Logger(subsystem: "digital.modula.app.native", category: "InboxPreview")
            .debug("preview id=\(self.conversation.id, privacy: .public) live=\(live.count) snapshot=\(snapshotCount) last=\(self.conversation.lastMessage?.id ?? "-", privacy: .public)")
        #endif
        guard live.count < 2 else { return }
        loading = true
        await app.messaging.loadThreadPreservingReadState(conversation.id)
        loading = false
    }

    /// Thread messages know `isOwn`; the last inbox snippet (when the thread is not loaded)
    /// uses the last sender id. Earlier snapshot lines keep the ownership they were saved with.
    private var linesWithOwnership: [InboxChatPreviewLine] {
        let live = app.messaging.messages(for: conversation.id)
        var lines = InboxChatPreviewCache.lines(for: conversation, messages: live)
        if live.isEmpty, let last = conversation.lastMessage, let sender = last.senderID, let viewerID,
           let index = lines.lastIndex(where: { $0.id == last.id }) {
            let line = lines[index]
            lines[index] = InboxChatPreviewLine(id: line.id, text: line.text, isOwn: sender == viewerID, expiresAt: line.expiresAt)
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
        let emojiOnly = line.text.unicodeScalars.allSatisfy { $0.properties.isEmoji || $0.properties.isWhitespace } && !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && line.text.count <= 4
        let fill = line.isOwn ? (app.messaging.bubbleAccent(for: conversation.id) ?? Color.modulaPrimaryFill) : Color.primary.opacity(0.12)
        let ink: Color = line.isOwn ? (app.messaging.bubbleAccent(for: conversation.id) == nil ? Color.modulaOnPrimary : .white) : Color.primary
        return HStack {
            if line.isOwn { Spacer(minLength: 48) }
            Text(line.text)
                .font(emojiOnly ? .system(size: 36) : .subheadline)
                .foregroundStyle(emojiOnly && !line.isOwn ? Color.primary : ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, emojiOnly ? 6 : 12)
                .padding(.vertical, emojiOnly ? 2 : 7)
                .background {
                    if !emojiOnly {
                        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(fill)
                    }
                }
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
