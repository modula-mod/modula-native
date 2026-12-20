import LocalAuthentication
import Photos
import SwiftUI
import UIKit
import UserNotifications

// MARK: - Face ID / device passcode for hidden chats (device-local only)

enum MessagePrivacyAuth {
    /// Unlocks the hidden-chats folder with Face ID, Touch ID, or the iPhone passcode.
    /// If the device has no protection enrolled, this returns false so chats are not "hidden" behind nothing.
    static func confirm(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }

    static var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }
}

/// Find 455: what locking a chat does to its notifications, pure so
/// the combinations are testable. The server is told a notification
/// level, never that the chat is locked. Locking NEVER widens what
/// arrives: `none` stays silent, `generic` stays generic, `all`
/// becomes `generic` (or silence on a server without it), and
/// `mentions` goes silent, because the only unnamed level would
/// otherwise notify for every message instead of mentions alone.
/// nil means protection cannot be put in place, and the caller must
/// refuse to hide rather than claim notifications name nobody.
/// Unlocking restores the level the chat had before, when the server
/// still offers it.
enum LockedChatPolicy {
    static func levelOnLock(prior: String, offered: [String]) -> String? {
        switch prior {
        case "none", "generic":
            // Already silent or already unnamed: no change needed,
            // and no change may be made.
            return prior
        case "all":
            if offered.contains("generic") { return "generic" }
            return offered.contains("none") ? "none" : nil
        case "mentions":
            return offered.contains("none") ? "none" : nil
        default:
            // A level this build does not know: do not guess at its
            // width, and do not hide on a guess.
            return nil
        }
    }

    static func levelOnUnlock(prior: String?, offered: [String]) -> String? {
        guard let prior, offered.contains(prior) else { return nil }
        return prior
    }

    /// Every route into a thread asks this, not only the folder: a
    /// push tap or a deep link must not walk past the lock.
    static func mayOpen(hidden: Bool, unlockedThisSession: Bool) -> Bool {
        !hidden || unlockedThisSession
    }

    static let honestLimits = "Hidden chats are locked on this iPhone with Face ID or your device passcode, and stay out of the chat list and search. Notifications name nobody; a chat set to mentions only goes silent while hidden, and a silent chat stays silent. This is not encryption and not a secret from anyone who can unlock this iPhone: calls can still arrive, the other person still has their copy, and there is no Modula code to forget or recover."
}

/// Identifies a batch of conversations for a sheet presentation.
struct IdentifiedIDList: Identifiable {
    let ids: [ConversationID]
    var id: String { ids.joined(separator: ",") }
}


// MARK: - Delivery ticks (honest states only)

enum MessageDeliveryTicks {
    /// iMessage-style marks: one check for sent, two for delivered, two in accent for read.
    @ViewBuilder
    static func view(for delivery: MessageDeliveryState, showRead: Bool, accent: Color, failed: Bool = false) -> some View {
        if delivery == .failed {
            EmptyView()
        } else if delivery == .sending {
            HStack(spacing: ModulaSpacing.xxs) {
                ProgressView().controlSize(.mini)
                Text("Sending…").font(.caption2).foregroundStyle(.secondary)
            }
        } else {
            HStack(spacing: 3) {
                ticks(for: delivery, showRead: showRead, accent: accent)
                if let label = MessageTimeline.status(for: delivery) ?? (delivery == .read && showRead ? "Read" : nil) {
                    Text(label).font(.caption2).foregroundStyle(delivery == .read && showRead ? accent : Color.secondary)
                }
            }
            // Round 28: a single pop when the message is read.
            .modifier(MessageReadPop(isRead: delivery == .read && showRead))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("messages.bubble.status")
        }
    }

    @ViewBuilder
    private static func ticks(for delivery: MessageDeliveryState, showRead: Bool, accent: Color) -> some View {
        let tint: Color = (delivery == .read && showRead) ? accent : Color.secondary
        Image(systemName: "checkmark")
            .font(.caption2.weight(.bold))
            .foregroundStyle(tint)
            .overlay(alignment: .leading) {
                if delivery == .delivered || delivery == .read {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(tint)
                        .offset(x: 4)
                }
            }
            .padding(.trailing, (delivery == .delivered || delivery == .read) ? 4 : 0)
            .accessibilityHidden(true)
    }
}

// MARK: - Inbox search refinement (loaded chats only)

enum InboxSearchKind: String, CaseIterable, Identifiable {
    case all, links, images, voice, starred
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "All"
        case .links: "Links"
        case .images: "Photos"
        case .voice: "Voice"
        case .starred: "Starred"
        }
    }

    func matches(_ conversation: Conversation, query: String, starredIDs: Set<MessageID>, messages: [Message]) -> Bool {
        switch self {
        case .all:
            return true
        case .links:
            if let body = conversation.lastMessage?.body, MessageInlineContent.firstURL(in: body) != nil { return true }
            return messages.contains { MessageInlineContent.firstURL(in: $0.body.text) != nil }
        case .images:
            let hit: (String) -> Bool = { text in
                guard let url = MessageInlineContent.firstURL(in: text) else { return false }
                if case .image = MessageInlineContent.classify(url) { return true }
                return false
            }
            if let body = conversation.lastMessage?.body, hit(body) { return true }
            return messages.contains { hit($0.body.text) }
        case .voice:
            if conversation.lastMessage?.kind == .voice { return true }
            return messages.contains { $0.kind == .voice && !$0.isDeleted }
        case .starred:
            return messages.contains { starredIDs.contains($0.id) }
        }
    }
}

// MARK: - Archived / hidden / folder lists

struct ArchivedChatsView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var onOpen: (Conversation) -> Void

    var body: some View {
        let items = app.messaging.archivedConversations
        Group {
            if items.isEmpty {
                ContentUnavailableView("No archived chats", systemImage: "archivebox",
                                       description: Text("Archived chats stay on this device so you can unarchive them."))
            } else {
                List(items) { conversation in
                    Button { onOpen(conversation) } label: {
                        ConversationRow(conversation: conversation, pinned: app.messaging.isPinned(conversation.id),
                                        draft: app.messaging.draftPreview(for: conversation.id))
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button {
                            Task { await app.messaging.unarchive(conversation.id) }
                        } label: { Label("Unarchive", systemImage: "arrow.uturn.backward") }
                        .tint(ModulaSwipeTint.indigo.color)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: ModulaLayout.contentInset, bottom: 6, trailing: ModulaLayout.contentInset))
                    .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle("Archived")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("messages.archived")
    }
}

struct HiddenChatsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var notice: String?
    var onOpen: (Conversation) -> Void

    var body: some View {
        let items = app.messaging.hiddenConversations
        Group {
            if items.isEmpty {
                ContentUnavailableView("No hidden chats", systemImage: "eye.slash",
                                       description: Text(LockedChatPolicy.honestLimits))
            } else {
                List(items) { conversation in
                    Button { onOpen(conversation) } label: {
                        ConversationRow(conversation: conversation, pinned: app.messaging.isPinned(conversation.id),
                                        draft: app.messaging.draftPreview(for: conversation.id))
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button {
                            Task {
                                if !(await app.messaging.unhide(conversation.id)) {
                                    notice = app.messaging.actionError ?? "This chat is still hidden."
                                    app.messaging.clearActionError()
                                }
                            }
                        } label: { Label("Unhide", systemImage: "eye") }
                        .tint(ModulaSwipeTint.blue.color)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: ModulaLayout.contentInset, bottom: 6, trailing: ModulaLayout.contentInset))
                    .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle("Hidden")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("messages.hidden")
        .alert("Still hidden", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) { notice = nil }
        } message: {
            Text(notice ?? "")
        }
    }
}

struct FolderChatsView: View {
    let name: String
    @Environment(AppEnvironment.self) private var app
    var onOpen: (Conversation) -> Void

    var body: some View {
        let items = app.messaging.conversations(inFolder: name)
        Group {
            if items.isEmpty {
                ContentUnavailableView("Nothing in \(name)", systemImage: "folder",
                                       description: Text("Move a chat here from its context menu. Folders stay on this iPhone."))
            } else {
                List(items) { conversation in
                    Button { onOpen(conversation) } label: {
                        ConversationRow(conversation: conversation, pinned: app.messaging.isPinned(conversation.id),
                                        draft: app.messaging.draftPreview(for: conversation.id))
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: ModulaLayout.contentInset, bottom: 6, trailing: ModulaLayout.contentInset))
                    .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("messages.folder.\(name)")
    }
}

struct MoveToFolderSheet: View {
    let ids: [ConversationID]
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                if !app.messaging.folderNames.isEmpty {
                    Section("Folders on this iPhone") {
                        ForEach(app.messaging.folderNames, id: \.self) { name in
                            Button(name) { assign(name) }
                        }
                    }
                }
                Section("New folder") {
                    TextField("Folder name", text: $newName)
                        .textInputAutocapitalization(.words)
                    Button("Create and move") { assign(newName) }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Section {
                    Button("Remove from folder", role: .destructive) { assign(nil) }
                }
            }
            .navigationTitle(ids.count == 1 ? "Move chat" : "Move \(ids.count) chats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .accessibilityIdentifier("messages.folder.sheet")
    }

    private func assign(_ name: String?) {
        for id in ids { app.messaging.setFolder(name, for: id) }
        HapticEngine.shared.play(.confirmation)
        dismiss()
    }
}

struct TimedMuteSheet: View {
    let ids: [ConversationID]
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(MessageMuteDuration.allCases) { duration in
                Button(duration.title) {
                    Task {
                        for id in ids { await app.messaging.mute(id: id, for: duration) }
                        dismiss()
                    }
                }
            }
            .navigationTitle(ids.count == 1 ? "Mute" : "Mute \(ids.count) chats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .accessibilityIdentifier("messages.mute.sheet")
    }
}

// MARK: - Thread search

struct ConversationSearchBar: View {
    @Binding var query: String
    @Binding var scope: MessageThreadSearchScope
    var fromCount: Int
    var total: Int
    var index: Int
    var onPrevious: () -> Void
    var onNext: () -> Void
    var onClose: () -> Void
    /// Compact one-line status for server history (never a large empty card).
    var historyCaption: String? = nil
    var historyLoading = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: ModulaSpacing.xxs) {
                MessagesGlassSearchField(text: $query, prompt: "Search this chat", showsClear: false)
                    .focused($focused)
                if total > 0 {
                    Text("\(index + 1)/\(total)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .accessibilityLabel("Match \(index + 1) of \(total)")
                }
                Button(action: onPrevious) { Image(systemName: "chevron.up") }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .disabled(total == 0)
                    .accessibilityLabel("Previous match")
                Button(action: onNext) { Image(systemName: "chevron.down") }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .disabled(total == 0)
                    .accessibilityLabel("Next match")
                Menu {
                    ForEach(MessageThreadSearchScope.allCases) { item in
                        Button {
                            scope = item
                        } label: {
                            if scope == item {
                                Label(item.title, systemImage: "checkmark")
                            } else {
                                Text(item.title)
                            }
                        }
                        .accessibilityIdentifier("messages.thread-search.scope.\(item.title)")
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Search filters, \(scope.title)")
                .accessibilityIdentifier("messages.thread-search.filters")
                Button("Cancel", action: onClose)
                    .font(.body.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityLabel("Cancel search")
            }
            if let historyCaption, !historyCaption.isEmpty {
                HStack(spacing: 8) {
                    if historyLoading { ProgressView().controlSize(.small) }
                    Text(historyCaption)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("messages.thread.search.historyCaption")
            }
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.vertical, ModulaSpacing.xs)
        .onAppear { focused = true }
        .accessibilityIdentifier("messages.thread.search")
    }
}

// MARK: - Recent tokens, GIF sheet, reaction picker

struct MessageRecentTokensRow: View {
    let tokens: [String]
    var onPick: (String) -> Void

    var body: some View {
        if !tokens.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: ModulaSpacing.xs) {
                    ForEach(tokens, id: \.self) { token in
                        Button {
                            onPick(token)
                        } label: {
                            recentLabel(token)
                                .frame(minWidth: 36, minHeight: 36)
                                .padding(.horizontal, 6)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: .selection))
                        .modulaGlass(in: Capsule(), interactive: true)
                        .accessibilityLabel("Insert \(token)")
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
            }
            .modulaHorizontalRail()
            .padding(.bottom, ModulaSpacing.xxs)
            .accessibilityIdentifier("messages.recentTokens")
        }
    }

    @ViewBuilder
    private func recentLabel(_ token: String) -> some View {
        MessageRecentTokenLabel(token: token)
    }
}

struct MessageReactionPickerSheet: View {
    var onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: ModulaSpacing.xs) {
                    TextField("Type or paste an emoji", text: $typed)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($typing)
                        .onSubmit(submitTyped)
                    Button("Add", action: submitTyped)
                        .disabled(extractedEmoji == nil)
                }
                .padding(.horizontal, ModulaSpacing.md)
                .padding(.vertical, 10)
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 10) {
                        ForEach(PostEmojiReaction.catalog, id: \.0) { item in
                            Button {
                                HapticEngine.shared.play(.selection)
                                onPick(item.0)
                                dismiss()
                            } label: {
                                Text(item.0)
                                    .font(.system(size: 32))
                                    .frame(width: 52, height: 52)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(item.1.split(separator: " ").first.map(String.init) ?? item.0)
                        }
                    }
                    .padding(ModulaSpacing.md)
                }
            }
            .navigationTitle("Reactions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
        .accessibilityIdentifier("messages.reaction.picker")
    }

    private var extractedEmoji: String? {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first, first.isEmoji else { return nil }
        return String(first)
    }

    private func submitTyped() {
        guard let emoji = extractedEmoji else { return }
        onPick(emoji)
        dismiss()
    }
}

private extension Character {
    var isEmoji: Bool {
        unicodeScalars.contains { $0.properties.isEmoji && $0.value > 0x2F }
    }
}

// MARK: - Reply stack on a source message (loaded messages only)

struct MessageReplyStack: View {
    let count: Int
    var onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            Text(count == 1 ? "1 reply" : "\(count) replies")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the replies loaded in this chat")
        .accessibilityIdentifier("messages.replyStack")
    }
}

enum MessageReplyGrouping {
    static func counts(in items: [Message]) -> [MessageID: Int] {
        var result: [MessageID: Int] = [:]
        for message in items {
            if let id = message.replyTo?.id, !id.isEmpty {
                result[id, default: 0] += 1
            }
        }
        return result
    }

    static func replies(to id: MessageID, in items: [Message]) -> [Message] {
        items.filter { $0.replyTo?.id == id }
    }
}

// MARK: - Multi-select messages

struct MessageSelectionBar: View {
    let count: Int
    var onCopy: () -> Void
    var onForward: () -> Void
    var onDelete: () -> Void
    var onStar: () -> Void
    var onCancel: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text(count == 1 ? "1 selected" : "\(count) selected")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 0) {
                action("Copy", "doc.on.doc", onCopy)
                action("Forward", "arrowshape.turn.up.right", onForward)
                action("Delete", "trash", onDelete, destructive: true)
                action("Star", "star", onStar)
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .accessibilityAction(.escape, onCancel)
        .accessibilityIdentifier("messages.selection.bar")
    }

    private func action(_ title: String, _ symbol: String, _ run: @escaping () -> Void, destructive: Bool = false) -> some View {
        Button(action: run) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                    .frame(width: 28, height: 28)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .fixedSize()
            }
            .foregroundStyle(destructive ? Color.red : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(count == 0)
        .accessibilityLabel(title)
    }
}

// MARK: - Chat lock (per chat, Face ID / passcode), message reminders, quick reactions (t235u)

/// Chats locked on this iPhone. Unlocks last until the app goes to the background.
@MainActor @Observable
final class ChatLockStore {
    static let shared = ChatLockStore()
    private static let key = "messages.lockedChats.v1"
    private(set) var locked: Set<ConversationID>
    private(set) var unlocked: Set<ConversationID> = []

    private init() {
        locked = Set(UserDefaults.standard.stringArray(forKey: Self.key) ?? [])
    }

    func isLocked(_ id: ConversationID) -> Bool { locked.contains(id) }
    func needsUnlock(_ id: ConversationID) -> Bool { locked.contains(id) && !unlocked.contains(id) }

    func setLocked(_ on: Bool, _ id: ConversationID) async -> Bool {
        if !on {
            // Turning it off needs the owner too.
            guard await Self.authenticate(reason: "Remove the lock from this chat") else { return false }
        }
        if on { locked.insert(id); unlocked.insert(id) } else { locked.remove(id) }
        UserDefaults.standard.set(Array(locked), forKey: Self.key)
        return true
    }

    func unlock(_ id: ConversationID) async -> Bool {
        guard await Self.authenticate(reason: "Unlock this chat") else { return false }
        unlocked.insert(id)
        return true
    }

    func relockAll() { unlocked = [] }

    /// Account change: the central purge removes the key, but this
    /// singleton kept the previous account's locked chats -- and which of
    /// them were unlocked -- in memory, so a conversation both accounts
    /// belong to arrived pre-locked or pre-unlocked, and the next lock
    /// change wrote the old ids back.
    func resetForAccountChange() {
        locked = []
        unlocked = []
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    static func authenticate(reason: String) async -> Bool {
        await MessagePrivacyAuth.confirm(reason: reason)
    }

    static var biometryTitle: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "Passcode"
        }
    }
}

/// Glass cover over a locked chat until Face ID / passcode succeeds.
struct ChatLockOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let conversationID: ConversationID
    let title: String
    @State private var failed = false
    @State private var bounce = 0

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.fill")
                .font(.system(size: 44, weight: .semibold))
                .symbolEffect(.bounce, value: bounce)
            VStack(spacing: 6) {
                Text(title).font(.title2.bold()).multilineTextAlignment(.center)
                Text("This chat is locked.").font(.subheadline).foregroundStyle(.secondary)
            }
            Button { attempt() } label: {
                Label("Unlock with \(ChatLockStore.biometryTitle)", systemImage: "faceid")
                    .frame(maxWidth: 280)
            }
            .buttonStyle(.modulaPrimary)
            if failed {
                Text("Couldn't unlock. Try again.").font(.footnote).foregroundStyle(.secondary)
                    .transition(.opacity)
            }
        }
        .padding(ModulaSpacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
        .background(Color(uiColor: .systemBackground).opacity(0.55))
        .ignoresSafeArea()
        .task { attempt() }
        .accessibilityIdentifier("messages.chatLock")
    }

    private func attempt() {
        Task {
            let ok = await ChatLockStore.shared.unlock(conversationID)
            withAnimation(reduceMotion ? nil : .snappy) { failed = !ok }
            if !ok { bounce += 1; HapticEngine.shared.play(.warning) } else { HapticEngine.shared.play(.success) }
        }
    }
}

/// "Remind me" on a message: a local notification that opens the chat.
@MainActor
enum MessageReminders {
    enum When: String, CaseIterable, Identifiable {
        case twentyMinutes, hour, tonight, tomorrow
        var id: Self { self }
        var title: String {
            switch self {
            case .twentyMinutes: "In 20 minutes"
            case .hour: "In 1 hour"
            case .tonight: "Tonight (20:00)"
            case .tomorrow: "Tomorrow morning (09:00)"
            }
        }
        func date(from now: Date = Date()) -> Date {
            let cal = Calendar.current
            switch self {
            case .twentyMinutes: return now.addingTimeInterval(20 * 60)
            case .hour: return now.addingTimeInterval(3600)
            case .tonight:
                let tonight = cal.date(bySettingHour: 20, minute: 0, second: 0, of: now) ?? now
                return tonight > now ? tonight : now.addingTimeInterval(3 * 3600)
            case .tomorrow:
                let next = cal.date(byAdding: .day, value: 1, to: now) ?? now
                return cal.date(bySettingHour: 9, minute: 0, second: 0, of: next) ?? next
            }
        }
    }

    static func schedule(_ message: Message, chatTitle: String, when: When, app: AppEnvironment) {
        Task {
            let center = UNUserNotificationCenter.current()
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else {
                app.navigation.flash("Allow notifications to get reminders", symbol: "bell.slash")
                return
            }
            // One planner for both reminder paths: the account's
            // server-backed preview choice and the encrypted-chat rule
            // apply here exactly as in MessagingExtras, instead of this
            // path always copying 160 characters into Notification Centre.
            let content = MessageReminderPlanner.content(
                messageText: message.kind == .voice ? "Voice note" : message.body.text,
                senderName: message.isOwn ? "You" : message.sender.displayName,
                chatTitle: chatTitle,
                conversationID: message.conversationID,
                preview: MessageReminderPlanner.effectivePreview(
                    controlsAvailable: app.messaging.capabilities.privacyControls,
                    loaded: app.messaging.privacyState == .loaded,
                    setting: app.messaging.privacy.notificationPreview),
                encrypted: app.messaging.isTreatedAsEncrypted(message.conversationID)
                    || message.id.hasPrefix("e2ee-"))
            let fire = when.date()
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
            let request = UNNotificationRequest(identifier: MessageReminderPlanner.identifier(for: message.id),
                                                content: content,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
            do {
                try await center.add(request)
                app.navigation.flash("I'll remind you \(fire.formatted(date: .omitted, time: .shortened))", symbol: "alarm")
            } catch {
                app.navigation.flash("Couldn't set the reminder", symbol: "exclamationmark.triangle")
            }
        }
    }
}

/// Your six hold-to-react emoji (Chats › title menu › Quick Reactions).
enum QuickReactionPrefs {
    static let key = "messages.quickReactions.v1"
    static let defaults = ["❤️", "👍", "😂", "😮", "😢", "🔥"]
    static var current: [String] {
        let saved = UserDefaults.standard.stringArray(forKey: key) ?? []
        return saved.count == 6 ? saved : defaults
    }
    static func save(_ emoji: [String]) { UserDefaults.standard.set(Array(emoji.prefix(6)), forKey: key) }
}

struct QuickReactionsEditor: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @State private var picks = QuickReactionPrefs.current
    @State private var slot = 0
    private static let palette = ["❤️", "👍", "😂", "😮", "😢", "🔥", "🙏", "👏", "🎉", "💯", "😍", "🥹", "😅", "🤔", "👀", "😡",
                                  "🤯", "🥳", "😴", "🤝", "💪", "✨", "✅", "❌", "🙌", "😎", "🫶", "💀", "🤣", "😭", "👌", "⚡️"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Tap a slot, then pick an emoji.").font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing: ModulaSpacing.xs) {
                        ForEach(0..<6, id: \.self) { i in
                            Button {
                                HapticEngine.shared.play(.selection)
                                withAnimation(reduceMotion ? nil : .snappy) { slot = i }
                            } label: {
                                Text(picks[i]).font(.system(size: 30))
                                    .scaleEffect(slot == i ? 1.12 : 1)
                                    .frame(maxWidth: .infinity, minHeight: 56)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
                                            .strokeBorder(Color.primary, lineWidth: slot == i ? 2 : 0)
                                    }
                                    .contentTransition(.opacity)
                            }
                            .buttonStyle(.plain)
                            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: true)
                            .accessibilityLabel("Slot \(i + 1), \(picks[i])")
                            .accessibilityAddTraits(slot == i ? .isSelected : [])
                        }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 8), spacing: 8) {
                        ForEach(Self.palette, id: \.self) { emoji in
                            Button {
                                HapticEngine.shared.play(.selection)
                                withAnimation(reduceMotion ? nil : .snappy) {
                                    if let existing = picks.firstIndex(of: emoji) { picks.swapAt(existing, slot) } else { picks[slot] = emoji }
                                    slot = (slot + 1) % 6
                                }
                            } label: {
                                Text(emoji).font(.system(size: 26)).frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
                        }
                    }
                    Button("Restore default") { withAnimation(reduceMotion ? nil : .snappy) { picks = QuickReactionPrefs.defaults } }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        .padding(.horizontal, ModulaSpacing.md).frame(minHeight: 44)
                        .modulaGlass(in: Capsule(), interactive: true)
                }
                .padding(20)
            }
            .navigationTitle("Quick Reactions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    MessagesDoneButton {
                        QuickReactionPrefs.save(picks)
                        dismiss()
                    }
                }
            }
        }
    }
}
