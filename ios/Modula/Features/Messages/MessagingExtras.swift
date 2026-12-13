import Foundation
import Observation
import UserNotifications

// Messaging batch 1: device-local chat tools. None of these call a new server route.
// Pinned messages, manual unread marks, quick replies and reminders live only on this iPhone.
// Scheduled messages are held on this iPhone and then sent with the real
// `POST /v1/conversations/:id/messages` route (via `MessagingStore.sendPrepared`).

// MARK: - Pinned messages (per chat, local)

struct PinnedChatMessage: Codable, Hashable, Sendable, Identifiable {
    var id: MessageID
    var conversationID: ConversationID
    var excerpt: String
    var senderName: String
    var pinnedAt: Date
}

enum MessagePinnedStore {
    static let key = "messages.pinnedMessages.v1"
    static let perChatLimit = 3
    static let excerptLength = 140

    static func load(_ defaults: UserDefaults = .standard) -> [ConversationID: [PinnedChatMessage]] {
        guard let data = defaults.data(forKey: key),
              let value = try? JSONDecoder().decode([ConversationID: [PinnedChatMessage]].self, from: data) else { return [:] }
        return value
    }

    static func save(_ value: [ConversationID: [PinnedChatMessage]], _ defaults: UserDefaults = .standard) {
        let trimmed = value.filter { !$0.value.isEmpty }
        if trimmed.isEmpty { defaults.removeObject(forKey: key); return }
        if let data = try? JSONEncoder().encode(trimmed) { defaults.set(data, forKey: key) }
    }

    /// Pins (newest first) or unpins. A fourth pin drops the oldest one.
    static func toggling(_ pin: PinnedChatMessage, in all: [ConversationID: [PinnedChatMessage]]) -> [ConversationID: [PinnedChatMessage]] {
        var all = all
        var items = all[pin.conversationID] ?? []
        if items.contains(where: { $0.id == pin.id }) {
            items.removeAll { $0.id == pin.id }
        } else {
            items.insert(pin, at: 0)
            if items.count > perChatLimit { items = Array(items.prefix(perChatLimit)) }
        }
        all[pin.conversationID] = items.isEmpty ? nil : items
        return all
    }

    static func excerpt(_ text: String) -> String {
        let plain = MessagePreviewText.plain(text).trimmingCharacters(in: .whitespacesAndNewlines)
        if plain.count <= excerptLength { return plain }
        return String(plain.prefix(excerptLength - 1)) + "…"
    }
}

// MARK: - Manual "Mark as unread" (local)

enum MessageManualUnreadStore {
    static let key = "messages.manualUnread.v1"
    static func load(_ defaults: UserDefaults = .standard) -> Set<ConversationID> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }
    static func save(_ ids: Set<ConversationID>, _ defaults: UserDefaults = .standard) {
        if ids.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(ids.sorted(), forKey: key) }
    }
}

// MARK: - Scheduled messages (held locally, sent with the real send route)

struct ScheduledChatMessage: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var conversationID: ConversationID
    var text: String
    var sendAt: Date
    var createdAt: Date
    var attempts: Int = 0
    var failed = false
    /// When the last send attempt failed, for the retry backoff. Optional
    /// so queues written by earlier builds decode unchanged.
    var lastAttemptAt: Date?
}

enum ScheduleValidation: Equatable, Sendable {
    case ok, empty, tooLong, tooSoon, tooFar, queueFull

    var message: String? {
        switch self {
        case .ok: nil
        case .empty: "Write a message to schedule."
        case .tooLong: "That message is too long to schedule."
        case .tooSoon: "Pick a time at least a minute from now."
        case .tooFar: "You can schedule up to 30 days ahead."
        case .queueFull: "You already have the most scheduled messages allowed."
        }
    }
}

enum MessageScheduleStore {
    static let key = "messages.scheduled.v1"
    static let maxPending = 50
    static let maxLength = 4000
    static let minLead: TimeInterval = 60
    static let maxLead: TimeInterval = 30 * 24 * 60 * 60
    static let maxAttempts = 3

    static func load(_ defaults: UserDefaults = .standard) -> [ScheduledChatMessage] {
        guard let data = defaults.data(forKey: key),
              let value = try? JSONDecoder().decode([ScheduledChatMessage].self, from: data) else { return [] }
        return value.sorted { $0.sendAt < $1.sendAt }
    }

    static func save(_ items: [ScheduledChatMessage], _ defaults: UserDefaults = .standard) {
        if items.isEmpty { defaults.removeObject(forKey: key); return }
        if let data = try? JSONEncoder().encode(items) { defaults.set(data, forKey: key) }
    }

    static func validate(text: String, sendAt: Date, now: Date, pendingCount: Int) -> ScheduleValidation {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .empty }
        if trimmed.count > maxLength { return .tooLong }
        if sendAt.timeIntervalSince(now) < minLead { return .tooSoon }
        if sendAt.timeIntervalSince(now) > maxLead { return .tooFar }
        if pendingCount >= maxPending { return .queueFull }
        return .ok
    }

    /// How long a failed attempt rests before the next one, by attempts
    /// already made. The dispatcher ticks every 15 seconds, so without
    /// this a 45-second tunnel or lift burned all three attempts and
    /// marked the message failed for good (find 57).
    static func retryDelay(afterAttempts attempts: Int) -> TimeInterval {
        switch attempts {
        case ..<1: 0
        case 1: 60
        default: 300
        }
    }

    static func isDue(_ item: ScheduledChatMessage, now: Date) -> Bool {
        guard !item.failed, item.sendAt <= now else { return false }
        guard let last = item.lastAttemptAt else { return true }
        return now >= last.addingTimeInterval(retryDelay(afterAttempts: item.attempts))
    }

    /// Messages whose time has come, that have not given up after repeated
    /// failures, and whose retry backoff has elapsed.
    static func due(_ items: [ScheduledChatMessage], now: Date) -> [ScheduledChatMessage] {
        items.filter { isDue($0, now: now) }.sorted { $0.sendAt < $1.sendAt }
    }

    /// How long the app-wide dispatcher may sleep after a pass. An empty
    /// or far-off queue wakes once a minute, not every 15 seconds for the
    /// whole session; a newly scheduled message is at least minLead out,
    /// so a minute can never sleep past its time. Something still due
    /// after a pass (sending unavailable) retries at the old 15 seconds
    /// rather than spinning.
    static func nextDispatchDelay(_ items: [ScheduledChatMessage], now: Date) -> TimeInterval {
        let next = items.filter { !$0.failed }.map { item in
            item.lastAttemptAt.map { max(item.sendAt, $0.addingTimeInterval(retryDelay(afterAttempts: item.attempts))) }
                ?? item.sendAt
        }.min()
        guard let next else { return 60 }
        let wait = next.timeIntervalSince(now)
        return wait <= 0 ? 15 : min(60, max(1, wait))
    }
}

// MARK: - Quick replies (local text snippets, "/" in the composer)

enum MessageQuickReplyStore {
    static let key = "messages.quickReplies.v1"
    static let limit = 20
    static let maxLength = 500
    static let defaults = ["On my way!", "Sounds good 👍", "Can I call you later?", "Thanks so much!", "Running 5 minutes late"]

    static func load(_ store: UserDefaults = .standard) -> [String] {
        store.stringArray(forKey: key) ?? defaults
    }

    static func save(_ items: [String], _ store: UserDefaults = .standard) {
        store.set(Array(items.prefix(limit)), forKey: key)
    }

    /// Adds to the front, ignoring blanks and case-insensitive duplicates.
    static func adding(_ raw: String, to items: [String]) -> [String] {
        let text = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxLength))
        guard !text.isEmpty else { return items }
        var next = items.filter { $0.caseInsensitiveCompare(text) != .orderedSame }
        next.insert(text, at: 0)
        return Array(next.prefix(limit))
    }

    /// Composer text that starts with "/" filters quick replies; nil when the shortcut isn't active.
    static func matches(for composerText: String, in items: [String]) -> [String]? {
        guard composerText.hasPrefix("/"), !composerText.contains("\n") else { return nil }
        let needle = composerText.dropFirst().trimmingCharacters(in: .whitespaces).lowercased()
        if needle.isEmpty { return items }
        return items.filter { $0.lowercased().contains(needle) }
    }
}

// MARK: - Message reminders (local notifications)

enum MessageReminderOption: String, CaseIterable, Identifiable, Sendable {
    case in20Minutes, in1Hour, in3Hours, tomorrowMorning
    var id: String { rawValue }

    var title: String {
        switch self {
        case .in20Minutes: "In 20 minutes"
        case .in1Hour: "In 1 hour"
        case .in3Hours: "In 3 hours"
        case .tomorrowMorning: "Tomorrow at 9 AM"
        }
    }

    func fireDate(from now: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .in20Minutes: return now.addingTimeInterval(20 * 60)
        case .in1Hour: return now.addingTimeInterval(60 * 60)
        case .in3Hours: return now.addingTimeInterval(3 * 60 * 60)
        case .tomorrowMorning:
            let start = calendar.startOfDay(for: now)
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: start) ?? now.addingTimeInterval(86_400)
            return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
        }
    }
}

enum MessageReminderPlanner {
    static let identifierPrefix = "messages.reminder."
    /// The inbox-tools reminder path used this family before both paths
    /// shared this planner; the account-change purge still sweeps it, so a
    /// reminder scheduled by an older build cannot outlive its account.
    static let legacyIdentifierPrefix = "reminder."
    static func identifier(for messageID: MessageID) -> String { identifierPrefix + messageID }

    static func isReminderIdentifier(_ identifier: String) -> Bool {
        identifier.hasPrefix(identifierPrefix) || identifier.hasPrefix(legacyIdentifierPrefix)
    }

    /// The server-backed notification-preview choice, fail-closed. The
    /// server push plan already honours full / name-only / none, but a
    /// local reminder is a second copy of the message held by iOS, so it
    /// must apply the same choice. Until this account's privacy has
    /// actually loaded, "none" -- the in-memory default is "full", which
    /// would leak a preview the person may have switched off. A server
    /// with no privacy controls offers no such choice, so reminders keep
    /// their context there.
    static func effectivePreview(controlsAvailable: Bool, loaded: Bool,
                                 setting: NotificationPreviewSetting) -> NotificationPreviewSetting {
        guard controlsAvailable else { return .full }
        return loaded ? setting : .none
    }

    /// Whether a reminder must carry no names or words at all: an
    /// encrypted message, or any message in a conversation treated as
    /// encrypted under the same audit-R1 rule the send path applies.
    static func isEncrypted(messageID: MessageID, conversationID: ConversationID) -> Bool {
        messageID.hasPrefix("e2ee-") || E2EERoutingRule.isTreatedAsEncrypted(
            serverEncryption: E2EEServerEncryptionStore.encryption(for: conversationID),
            localEnabled: E2EEEnabledStore.isEnabled(conversationID: conversationID))
    }

    /// Account change: iOS, not Modula, holds pending reminder requests
    /// and delivered notifications, so purging UserDefaults and memory
    /// left the previous account's chat titles, excerpts and deep links
    /// in Notification Centre -- and a pending reminder would have fired
    /// under the next account. Pending requests are swept by family
    /// (never another feature's requests); every delivered
    /// Modula notification goes, push previews included.
    static func purgeForAccountChange(center: UNUserNotificationCenter = .current()) async {
        let pending = await center.pendingNotificationRequests()
            .map(\.identifier).filter(isReminderIdentifier)
        if !pending.isEmpty { center.removePendingNotificationRequests(withIdentifiers: pending) }
        center.removeAllDeliveredNotifications()
    }

    /// Opening the reminder goes back to the chat through the normal deep link handling.
    static func deepLink(for conversationID: ConversationID) -> String {
        let path = RouteSerializer.serialize(.messages(.conversation(conversationID)))
        return "modula://" + (path.hasPrefix("/") ? String(path.dropFirst()) : path)
    }

    static func content(messageText: String, senderName: String, chatTitle: String,
                        conversationID: ConversationID,
                        preview: NotificationPreviewSetting = .full,
                        encrypted: Bool = false) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        if encrypted || preview == .none {
            // No title, sender or words: the deep link below still opens
            // the chat for the signed-in account that set the reminder.
            content.title = "Reminder"
            content.body = "A message you wanted to come back to."
        } else if preview == .nameOnly {
            content.title = "Reminder: \(chatTitle)"
            content.body = "A message from \(senderName)"
        } else {
            content.title = "Reminder: \(chatTitle)"
            let excerpt = MessagePinnedStore.excerpt(messageText)
            content.body = excerpt.isEmpty ? "A message from \(senderName)" : "\(senderName): \(excerpt)"
        }
        content.sound = .default
        content.userInfo = ["modula": ["deepLink": deepLink(for: conversationID), "conversationId": conversationID]]
        return content
    }

    static func seconds(until date: Date, now: Date) -> TimeInterval { max(5, date.timeIntervalSince(now)) }
}

// MARK: - Chat export

enum ChatTranscriptExporter {
    static func transcript(title: String, messages: [Message], timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = timeZone
        formatter.dateFormat = "d MMM yyyy, HH:mm"
        var lines = ["Chat with \(title)", "Exported from Modula · \(messages.count) messages", ""]
        for message in messages {
            let who = message.isOwn ? "You" : message.sender.displayName
            let body: String
            if message.isDeleted { body = "(unsent)" }
            else if message.kind == .voice { body = "(voice note)" }
            else { body = MessagePreviewText.humanText(message.body.text) }
            lines.append("[\(formatter.string(from: message.sentAt))] \(who): \(body)")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Observable state

@MainActor @Observable
final class MessagingExtras {
    static let shared = MessagingExtras()

    private let defaults: UserDefaults
    private(set) var pinnedMessages: [ConversationID: [PinnedChatMessage]]
    private(set) var manualUnreadIDs: Set<ConversationID>
    private(set) var scheduled: [ScheduledChatMessage]
    private(set) var quickReplies: [String]
    var toast: String?
    private var dispatching = false
    /// Bumped on account change so an in-flight send cannot write the
    /// departed account's queue back over the next account's.
    private var generation = 0
    private var toastTask: Task<Void, Never>?
    /// This account's effective notification-preview choice, learned from
    /// the messaging store on every dispatcher pass (see
    /// `dispatchDue(using:)`). Fail-closed until then.
    private(set) var notificationPreview: NotificationPreviewSetting = .none

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        pinnedMessages = MessagePinnedStore.load(defaults)
        manualUnreadIDs = MessageManualUnreadStore.load(defaults)
        scheduled = MessageScheduleStore.load(defaults)
        quickReplies = MessageQuickReplyStore.load(defaults)
    }

    /// The defaults keys were already purged on account change, but this
    /// singleton kept pins, manual unread marks, scheduled message text
    /// and quick replies in memory -- and a due scheduled message could
    /// have been sent under the next account. Drop it all; quick replies
    /// return to the generic defaults a fresh install would show.
    func resetForAccountChange() {
        generation += 1
        pinnedMessages = [:]
        manualUnreadIDs = []
        scheduled = []
        quickReplies = MessageQuickReplyStore.defaults
        toastTask?.cancel()
        toast = nil
        notificationPreview = .none
        // The other communication singletons whose keys the central purge
        // removes kept their in-memory copies, so a later save resurrected
        // the previous account's chat locks, played voice notes, call
        // favourites and hidden recents (and Recents itself was still on
        // screen). This is the shared-singleton communication call in
        // the account-change purge, so they are dropped here; pending and
        // delivered notifications go with them. Only for the shared
        // instance -- a test's own extras must not clear the app's.
        if self === Self.shared {
            ChatLockStore.shared.resetForAccountChange()
            MessageVoicePlayedStore.shared.resetForAccountChange()
            CallManager.shared.resetForAccountChange()
            Task { await MessageReminderPlanner.purgeForAccountChange() }
        }
    }

    // Pins
    func pins(for id: ConversationID) -> [PinnedChatMessage] { pinnedMessages[id] ?? [] }
    func isMessagePinned(_ messageID: MessageID, in id: ConversationID) -> Bool {
        pins(for: id).contains { $0.id == messageID }
    }

    func togglePin(_ message: Message, now: Date = Date()) {
        let wasPinned = isMessagePinned(message.id, in: message.conversationID)
        let pin = PinnedChatMessage(
            id: message.id,
            conversationID: message.conversationID,
            excerpt: MessagePinnedStore.excerpt(message.kind == .voice ? "Voice note" : message.body.text),
            senderName: message.isOwn ? "You" : message.sender.displayName,
            pinnedAt: now
        )
        pinnedMessages = MessagePinnedStore.toggling(pin, in: pinnedMessages)
        MessagePinnedStore.save(pinnedMessages, defaults)
        show(wasPinned ? "Unpinned" : "Pinned in this chat")
    }

    func unpin(_ messageID: MessageID, in id: ConversationID) {
        var items = pins(for: id)
        items.removeAll { $0.id == messageID }
        pinnedMessages[id] = items.isEmpty ? nil : items
        MessagePinnedStore.save(pinnedMessages, defaults)
    }

    // Manual unread
    func isMarkedUnread(_ id: ConversationID) -> Bool { manualUnreadIDs.contains(id) }
    func markUnread(_ id: ConversationID) {
        manualUnreadIDs.insert(id)
        MessageManualUnreadStore.save(manualUnreadIDs, defaults)
    }
    func clearUnreadMark(_ id: ConversationID) {
        guard manualUnreadIDs.remove(id) != nil else { return }
        MessageManualUnreadStore.save(manualUnreadIDs, defaults)
    }

    // Scheduled
    func scheduled(for id: ConversationID) -> [ScheduledChatMessage] {
        scheduled.filter { $0.conversationID == id }.sorted { $0.sendAt < $1.sendAt }
    }

    @discardableResult
    func schedule(text: String, at date: Date, in id: ConversationID, now: Date = Date()) -> ScheduleValidation {
        let pending = scheduled.filter { !$0.failed }.count
        let result = MessageScheduleStore.validate(text: text, sendAt: date, now: now, pendingCount: pending)
        guard result == .ok else { return result }
        scheduled.append(ScheduledChatMessage(
            id: UUID().uuidString,
            conversationID: id,
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            sendAt: date,
            createdAt: now
        ))
        scheduled.sort { $0.sendAt < $1.sendAt }
        MessageScheduleStore.save(scheduled, defaults)
        return .ok
    }

    /// Moves one queued message to a new time (find 57: the queue could be
    /// cancelled or sent now, but not rescheduled without retyping it).
    /// The same time rules as scheduling; the queue does not grow, so its
    /// size is not re-judged. A fresh time is a fresh start: attempts, the
    /// failed flag and the backoff all reset. Nil when the item is gone.
    @discardableResult
    func reschedule(_ itemID: String, at date: Date, now: Date = Date()) -> ScheduleValidation? {
        guard let index = scheduled.firstIndex(where: { $0.id == itemID }) else { return nil }
        let result = MessageScheduleStore.validate(
            text: scheduled[index].text, sendAt: date, now: now, pendingCount: 0)
        guard result == .ok else { return result }
        scheduled[index].sendAt = date
        scheduled[index].attempts = 0
        scheduled[index].failed = false
        scheduled[index].lastAttemptAt = nil
        scheduled.sort { $0.sendAt < $1.sendAt }
        MessageScheduleStore.save(scheduled, defaults)
        return .ok
    }

    func cancelScheduled(_ itemID: String) {
        scheduled.removeAll { $0.id == itemID }
        MessageScheduleStore.save(scheduled, defaults)
    }

    /// Audit R1 (fix round, blocker B2): flag every not-yet-failed
    /// scheduled item for one conversation as failed WITHOUT sending it,
    /// and return how many were flagged. Used when a conversation has
    /// become treated as encrypted after its items were scheduled: those
    /// items must not go out as plaintext messages, and the flag is what
    /// the chat UI surfaces as "scheduled message needs attention".
    @discardableResult
    func flagScheduledAsUndeliverable(in conversationID: ConversationID) -> Int {
        var flagged = 0
        for index in scheduled.indices where scheduled[index].conversationID == conversationID && !scheduled[index].failed {
            scheduled[index].failed = true
            flagged += 1
        }
        if flagged > 0 { MessageScheduleStore.save(scheduled, defaults) }
        return flagged
    }

    func retryScheduled(_ itemID: String) {
        guard let index = scheduled.firstIndex(where: { $0.id == itemID }) else { return }
        scheduled[index].failed = false
        scheduled[index].attempts = 0
        scheduled[index].lastAttemptAt = nil
        if scheduled[index].sendAt > Date() { scheduled[index].sendAt = Date() }
        MessageScheduleStore.save(scheduled, defaults)
    }

    /// Sends every due message with the given sender (production: `MessagingStore.sendPrepared`).
    @discardableResult
    func dispatchDue(now: Date = Date(), send: (String, ConversationID) async -> Bool) async -> Int {
        guard !dispatching else { return 0 }
        dispatching = true
        defer { dispatching = false }
        let startedGeneration = generation
        var sent = 0
        for item in MessageScheduleStore.due(scheduled, now: now) {
            let ok = await send(item.text, item.conversationID)
            guard generation == startedGeneration else { return sent }
            guard let index = scheduled.firstIndex(where: { $0.id == item.id }) else { continue }
            if ok {
                scheduled.remove(at: index)
                sent += 1
            } else {
                scheduled[index].attempts += 1
                scheduled[index].lastAttemptAt = now
                if scheduled[index].attempts >= MessageScheduleStore.maxAttempts { scheduled[index].failed = true }
            }
        }
        MessageScheduleStore.save(scheduled, defaults)
        if sent > 0 { show(sent == 1 ? "Scheduled message sent" : "\(sent) scheduled messages sent") }
        return sent
    }

    func dispatchDue(using messaging: MessagingStore) async {
        // Before the empty-queue guard: the dispatcher is also how this
        // singleton learns the account's preview choice for reminders.
        notificationPreview = MessageReminderPlanner.effectivePreview(
            controlsAvailable: messaging.capabilities.privacyControls,
            loaded: messaging.privacyState == .loaded,
            setting: messaging.privacy.notificationPreview)
        guard messaging.capabilities.send, !scheduled.isEmpty else { return }
        // Audit R1 (fix round, blocker B2): an item scheduled before its
        // conversation became treated as encrypted must not be delivered
        // as a plaintext message now. Flag it for the user's attention
        // instead of sending it; the due-message pass below skips failed
        // items, so flagged items never reach the send closure.
        let treatedConversations = Set(scheduled.map(\.conversationID).filter { messaging.isTreatedAsEncrypted($0) })
        var flagged = 0
        for id in treatedConversations { flagged += flagScheduledAsUndeliverable(in: id) }
        if flagged > 0 {
            show(flagged == 1 ? "A scheduled message wasn't sent because its chat is now encrypted" : "Scheduled messages weren't sent because their chats are now encrypted")
        }
        await dispatchDue { text, id in await messaging.sendPrepared(text: text, conversation: id) }
    }

    // Quick replies
    func addQuickReply(_ text: String) {
        quickReplies = MessageQuickReplyStore.adding(text, to: quickReplies)
        MessageQuickReplyStore.save(quickReplies, defaults)
    }
    func removeQuickReplies(at offsets: IndexSet) {
        quickReplies = quickReplies.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        MessageQuickReplyStore.save(quickReplies, defaults)
    }
    func moveQuickReplies(from source: IndexSet, to destination: Int) {
        var items = quickReplies
        let moving = source.sorted().map { items[$0] }
        for index in source.sorted(by: >) { items.remove(at: index) }
        let before = source.filter { $0 < destination }.count
        items.insert(contentsOf: moving, at: max(0, min(items.count, destination - before)))
        quickReplies = items
        MessageQuickReplyStore.save(quickReplies, defaults)
    }

    // Reminders
    func remind(about message: Message, chatTitle: String, option: MessageReminderOption, now: Date = Date()) async {
        let center = UNUserNotificationCenter.current()
        var status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            status = await center.notificationSettings().authorizationStatus
        }
        guard status == .authorized || status == .provisional || status == .ephemeral else {
            show("Turn on notifications for Modula to get reminders")
            return
        }
        let content = MessageReminderPlanner.content(
            messageText: message.kind == .voice ? "Voice note" : message.body.text,
            senderName: message.isOwn ? "You" : message.sender.displayName,
            chatTitle: chatTitle,
            conversationID: message.conversationID,
            preview: notificationPreview,
            encrypted: MessageReminderPlanner.isEncrypted(
                messageID: message.id, conversationID: message.conversationID)
        )
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: MessageReminderPlanner.seconds(until: option.fireDate(from: now), now: now), repeats: false
        )
        let request = UNNotificationRequest(identifier: MessageReminderPlanner.identifier(for: message.id), content: content, trigger: trigger)
        do {
            try await center.add(request)
            show("Reminder set · \(option.title.lowercased())")
        } catch {
            show("Couldn't set the reminder")
        }
    }

    // Toast
    func show(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }
}
