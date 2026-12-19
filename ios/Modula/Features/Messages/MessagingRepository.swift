import Foundation

protocol MessagingRepository: Sendable {
    func conversations(cursor: String?) async throws -> ConversationPage
    func conversation(_ id: ConversationID, cursor: String?) async throws -> MessagePage
    func send(conversation: ConversationID, message: MessageDraft) async throws -> Message
    func startConversation(handle: String, text: String?) async throws -> Conversation
    func startTempoConversation(handle: String, ttlSeconds: Int) async throws -> Conversation
    func tempoKeep(conversation: ConversationID, action: String) async throws -> Conversation
    func markRead(conversation: ConversationID) async throws
    func messageRequests() async throws -> [MessageRequest]
    func acceptRequest(id: String) async throws -> Conversation
    func declineRequest(id: String) async throws
    func unreadSummary() async throws -> Int?
}

actor GreenfieldMessagingRepository: MessagingRepository {
    private let client: GreenfieldClient
    let capabilities: MessagingBackendCapabilities
    private var conversationMemory: [ConversationID: ConversationPage] = [:]
    /// First pages kept in memory, each with the account it was
    /// fetched under: the repository outlives a session, so an
    /// unscoped page could be handed to the next account as its
    /// cached fallback.
    private var messageMemory: [ConversationID: (account: String?, page: MessagePage)] = [:]
    /// Newest thread-load sequence seen per chat. A load that timed
    /// out in the store may still deliver its page here after a
    /// fresher load landed; only the newest sequence may write the
    /// memory or warm caches, so the late page cannot regress them.
    private var latestThreadLoadSequence: [ConversationID: Int] = [:]

    init(client: GreenfieldClient, capabilities: MessagingBackendCapabilities = .production) {
        self.client = client
        self.capabilities = capabilities
    }

    func cachedConversations() -> ConversationPage? { conversationMemory["root"] }
    func cachedMessages(for id: ConversationID) async -> MessagePage? {
        guard let kept = messageMemory[id], kept.account == (await client.currentAccountID()) else { return nil }
        return kept.page
    }

    /// On-disk cache name for a thread's first page. The id is sanitised to
    /// alphanumerics and "-", because the name becomes a filename.
    static func threadCacheName(_ id: ConversationID) -> String {
        let safe = id.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" }
        return "thread-" + String(safe.prefix(100).map { Character($0) })
    }

    /// First page of a thread from the on-disk warm cache (nil when absent or
    /// empty). The `account` parameter is a test seam: production callers leave
    /// it nil and the current account is used.
    func warmMessages(for id: ConversationID, account: String? = nil) async -> MessagePage? {
        let resolvedAccount: String?
        if let account {
            resolvedAccount = account
        } else {
            resolvedAccount = await client.currentAccountID()
        }
        guard let value = await ModulaWarmCache.load(name: Self.threadCacheName(id), account: resolvedAccount) else { return nil }
        let page = MessagingPayloadDecoder.messagePage(from: value, conversationID: id, viewerID: nil)
        return page.items.isEmpty ? nil : page
    }

    func conversations(cursor: String?) async throws -> ConversationPage {
        guard capabilities.listConversations else {
            throw APIError.unavailable("Couldn't load messages.")
        }
        let started = Date()
        let value: JSONValue = try await client.authenticatedJSON(
            "GET",
            path: MessagingBackendCapabilities.Paths.conversations(cursor: cursor)
        )
        log(op: "conversations", id: nil, started: started)
        let page = MessagingPayloadDecoder.conversationPage(from: value)
        if cursor == nil {
            conversationMemory["root"] = page
            ModulaWarmCache.store(value, name: "inbox", account: await client.currentAccountID())
        }
        return page
    }

    /// Inbox first page saved by the previous launch (this account only).
    func warmConversations() async -> ConversationPage? {
        if let cached = conversationMemory["root"] { return cached }
        guard let value = await ModulaWarmCache.load(name: "inbox", account: await client.currentAccountID()) else { return nil }
        let page = MessagingPayloadDecoder.conversationPage(from: value)
        return page.items.isEmpty ? nil : page
    }

    func conversation(_ id: ConversationID, cursor: String?) async throws -> MessagePage {
        try await conversation(id, cursor: cursor, freshRequest: false, loadSequence: nil)
    }

    /// `freshRequest` is the retry after a hung or failed load: it
    /// must not rejoin the identical coalesced GET still in flight
    /// from that load, so the client starts its own request.
    /// `loadSequence` is the store's thread-load ticket sequence;
    /// see `latestThreadLoadSequence`.
    func conversation(_ id: ConversationID, cursor: String?, freshRequest: Bool,
                      loadSequence: Int?) async throws -> MessagePage {
        guard capabilities.listMessages else {
            throw APIError.unavailable("Couldn't load messages.")
        }
        if let loadSequence {
            latestThreadLoadSequence[id] = max(latestThreadLoadSequence[id] ?? loadSequence, loadSequence)
        }
        let started = Date()
        let value: JSONValue = try await client.authenticatedJSON(
            "GET",
            path: MessagingBackendCapabilities.Paths.messages(conversationID: id, cursor: cursor),
            coalesceGET: !freshRequest
        )
        log(op: "messages", id: id, started: started)
        let page = MessagingPayloadDecoder.messagePage(from: value, conversationID: id, viewerID: nil)
        // The client already refuses a page whose account changed
        // mid-flight; the sequence refuses one a newer load replaced.
        if cursor == nil, loadSequence == nil || loadSequence == latestThreadLoadSequence[id] {
            let account = await client.currentAccountID()
            messageMemory[id] = (account: account, page: page)
            // Item 13: warm the on-disk thread cache, mirroring the inbox path, so a
            // cold open can render cached messages instantly instead of showing the
            // skeleton until the network round trip completes.
            ModulaWarmCache.store(value, name: Self.threadCacheName(id), account: account)
        }
        return page
    }

    func send(conversation: ConversationID, message: MessageDraft) async throws -> Message {
        guard capabilities.send else {
            throw APIError.unavailable("Couldn't send message.")
        }
        let started = Date()
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: MessagingBackendCapabilities.Paths.send(conversationID: conversation),
            body: .object(Self.sendBody(message))
        )
        log(op: "send", id: conversation, started: started)
        let payload = value["message"] ?? value
        if let decoded = MessagingPayloadDecoder.message(payload, conversationID: conversation, viewerID: nil) {
            return decoded
        }
        throw APIError.invalidResponse
    }

    /// Starts (or reuses) the direct conversation with `handle`. When `text` is set the server
    /// sends it as the first message in the same request.
    func startConversation(handle: String, text: String?) async throws -> Conversation {
        guard capabilities.startConversation else {
            throw APIError.unavailable("Couldn't start this chat.")
        }
        let started = Date()
        var body: [String: JSONValue] = ["handle": .string(handle)]
        if let text, !text.isEmpty { body["text"] = .string(text) }
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: MessagingBackendCapabilities.Paths.startConversation,
            body: .object(body)
        )
        log(op: "start", id: nil, started: started)
        if let conversation = MessagingPayloadDecoder.conversation(value["conversation"] ?? value) {
            conversationMemory["root"] = nil
            return conversation
        }
        throw APIError.invalidResponse
    }

    /// Tempo Chat creation (spec v1): the same start route, with the
    /// kind and the lifetime named in the body. A server without
    /// Tempo answers routeNotFound / UNAVAILABLE, which the store
    /// turns into an honest "not available yet" — never a local
    /// pretend chat with a fake timer.
    func startTempoConversation(handle: String, ttlSeconds: Int) async throws -> Conversation {
        guard capabilities.startConversation else {
            throw APIError.unavailable("Couldn't start this chat.")
        }
        let started = Date()
        let body: [String: JSONValue] = [
            "handle": .string(handle),
            "kind": .string("tempo"),
            "ttlSeconds": .number(Double(ttlSeconds)),
        ]
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: MessagingBackendCapabilities.Paths.startConversation,
            body: .object(body)
        )
        log(op: "start-tempo", id: nil, started: started)
        if let conversation = MessagingPayloadDecoder.conversation(value["conversation"] ?? value) {
            conversationMemory["root"] = nil
            return conversation
        }
        throw APIError.invalidResponse
    }

    /// Tempo keep handshake (spec v1): "request" asks, "confirm"
    /// converts the chat to a normal conversation (the returned
    /// record says so — kind direct, expiry gone), "decline" clears
    /// the request and the timer keeps running.
    func tempoKeep(conversation: ConversationID, action: String) async throws -> Conversation {
        let started = Date()
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: MessagingBackendCapabilities.Paths.tempoKeep(conversation),
            body: .object(["action": .string(action)])
        )
        log(op: "tempo-keep", id: conversation, started: started)
        if let updated = MessagingPayloadDecoder.conversation(value["conversation"] ?? value) {
            conversationMemory["root"] = nil
            return updated
        }
        throw APIError.invalidResponse
    }

    func markRead(conversation: ConversationID) async throws {
        guard capabilities.markRead else { return }
        let started = Date()
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: MessagingBackendCapabilities.Paths.read(conversationID: conversation),
            body: .object([:])
        )
        log(op: "read", id: conversation, started: started)
    }

    func messageRequests() async throws -> [MessageRequest] {
        guard capabilities.messageRequests else {
            throw APIError.unavailable("Couldn't load messages.")
        }
        let value: JSONValue = try await client.authenticatedJSON("GET", path: MessagingBackendCapabilities.Paths.requests)
        return (value["items"]?.array ?? value.array ?? []).compactMap(MessagingPayloadDecoder.request)
    }

    func acceptRequest(id: String) async throws -> Conversation {
        guard capabilities.acceptRequest else {
            throw APIError.unavailable("Couldn't update this request.")
        }
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: MessagingBackendCapabilities.Paths.acceptRequest(id: id),
            body: .object([:])
        )
        if let conversation = MessagingPayloadDecoder.conversation(value["conversation"] ?? value) {
            return conversation
        }
        throw APIError.invalidResponse
    }

    func declineRequest(id: String) async throws {
        guard capabilities.declineRequest else {
            throw APIError.unavailable("Couldn't update this request.")
        }
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: MessagingBackendCapabilities.Paths.declineRequest(id: id),
            body: .object([:])
        )
    }

    func unreadSummary() async throws -> Int? {
        guard capabilities.unreadSummary else { return nil }
        let value: JSONValue = try await client.authenticatedJSON(
            "GET",
            path: MessagingBackendCapabilities.Paths.unreadSummary
        )
        let messages = value["unreadCount"]?.int ?? value["count"]?.int
        // Conversations marked unread with zero unread messages (additive; 0 on older servers).
        let marked = value["markedUnreadCount"]?.int ?? 0
        return messages.map { $0 + marked }
    }

    // MARK: Messaging v2

    /// Is the messaging v2 API deployed? A made-up chat id gets the API's own NOT_FOUND envelope when the
    /// route exists; an unknown route gets a non-envelope 404 (decoded as `routeNotFound`, never NOT_FOUND).
    func probeV2() async -> Bool {
        do {
            let _: JSONValue = try await client.authenticatedJSON("GET", path: "/v1/conversations/modula-route-probe/typing")
            return true
        } catch APIError.rejected(404, "NOT_FOUND") {
            return true
        } catch APIError.rejected(403, _) {
            return true
        } catch {
            return false
        }
    }

    private static func esc(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    private static func messagePath(_ conversation: ConversationID, _ message: MessageID) -> String {
        "/v1/conversations/\(esc(conversation))/messages/\(esc(message))"
    }

    func react(conversation: ConversationID, message: MessageID, emoji: String, on: Bool) async throws -> [MessageReaction] {
        let base = Self.messagePath(conversation, message) + "/reactions"
        let value: JSONValue
        if on {
            value = try await client.authenticatedJSON("PUT", path: base, body: .object(["emoji": .string(emoji)]))
        } else {
            let q = emoji.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? emoji
            value = try await client.authenticatedJSON("DELETE", path: base + "?emoji=\(q)", body: nil)
        }
        return (value["reactions"]?.array ?? []).compactMap { r in
            r["emoji"]?.string.map { MessageReaction(emoji: $0, count: r["count"]?.int ?? 1, mine: r["mine"]?.bool ?? false) }
        }
    }

    func edit(conversation: ConversationID, message: MessageID, text: String) async throws -> Message {
        let value: JSONValue = try await client.authenticatedJSON(
            "PATCH", path: Self.messagePath(conversation, message), body: .object(["text": .string(text)])
        )
        guard let decoded = MessagingPayloadDecoder.message(value["message"] ?? value, conversationID: conversation, viewerID: nil) else {
            throw APIError.invalidResponse
        }
        return decoded
    }

    func unsend(conversation: ConversationID, message: MessageID) async throws {
        let _: JSONValue = try await client.authenticatedJSON("DELETE", path: Self.messagePath(conversation, message), body: nil)
    }

    func pingTyping(conversation: ConversationID) async throws {
        let _: JSONValue = try await client.authenticatedJSON("POST", path: "/v1/conversations/\(Self.esc(conversation))/typing", body: .object([:]))
    }

    func typing(conversation: ConversationID) async throws -> [ConversationParticipant] {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: "/v1/conversations/\(Self.esc(conversation))/typing")
        return (value["typing"]?.array ?? []).compactMap(MessagingPayloadDecoder.participant)
    }

    func setMuted(conversation: ConversationID, muted: Bool) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST", path: "/v1/conversations/\(Self.esc(conversation))/mute", body: .object(["muted": .bool(muted)])
        )
    }

    func setArchived(conversation: ConversationID, archived: Bool) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST", path: "/v1/conversations/\(Self.esc(conversation))/archive", body: .object(["archived": .bool(archived)])
        )
    }

    /// Live routes (already deployed): block a profile and report a message or profile.
    func block(profile: String) async throws {
        let _: JSONValue = try await client.authenticatedJSON("POST", path: "/v1/profiles/\(Self.esc(profile))/block", body: .object([:]))
    }

    func report(targetType: String, targetID: String, category: String) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST", path: "/v1/reports",
            body: .object(["targetType": .string(targetType), "targetId": .string(targetID), "category": .string(category)])
        )
    }


    /// Probe messaging v3 (`GET /v1/messaging/capabilities`). Nil means the route is not deployed yet
    /// (current production, no migration 089). A 401 is not treated as "missing".
    func probeV3() async -> MessagingBackendCapabilities? {
        do {
            let value: JSONValue = try await client.authenticatedJSON("GET", path: MessagingBackendCapabilities.Paths.capabilities)
            return MessagingPayloadDecoder.capabilitiesV3(from: value)
        } catch {
            return nil
        }
    }

    static func sendBody(_ message: MessageDraft) -> [String: JSONValue] {
        // A media message's caption is optional on the wire: media-only
        // sends no text key, rather than an empty caption the server
        // would have to guess at. Text and voice keep their exact
        // existing shape.
        var body: [String: JSONValue] = [:]
        if message.kind != .media || !message.text.isEmpty {
            body["text"] = .string(message.text)
        }
        if let reply = message.replyToID { body["replyToMessageId"] = .string(reply) }
        if let client = message.clientMessageId, (8...64).contains(client.count) {
            body["clientMessageId"] = .string(client)
        }
        if message.kind != .text {
            body["kind"] = .string(message.kind.rawValue)
        }
        if !message.attachments.isEmpty {
            body["attachments"] = .array(message.attachments.map { item in
                var object: [String: JSONValue] = [
                    "attachmentId": .string(item.attachmentId),
                ]
                // Server #489: durationMs on media is 1...900000 and
                // only for video and audio (the caller knows the kind
                // and passes nil otherwise); a waveform on media is a
                // 400, so it is never sent there.
                if let durationMs = item.durationMs,
                   message.kind != .media || (1...900_000).contains(durationMs),
                   durationMs > 0 {
                    object["durationMs"] = .number(Double(durationMs))
                }
                if message.kind != .media, !item.waveform.isEmpty {
                    object["waveform"] = .array(item.waveform.prefix(128).map { .number(min(1, max(0, $0))) })
                }
                return .object(object)
            })
        }
        return body
    }

    func privacy() async throws -> MessagingPrivacy {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: MessagingBackendCapabilities.Paths.privacy)
        return MessagingPayloadDecoder.privacy(value["privacy"] ?? value)
    }

    func updatePrivacy(_ patch: [String: JSONValue]) async throws -> MessagingPrivacy {
        let value: JSONValue = try await client.authenticatedJSON("PATCH", path: MessagingBackendCapabilities.Paths.privacy, body: .object(patch))
        return MessagingPayloadDecoder.privacy(value["privacy"] ?? value)
    }

    func createGroup(title: String, description: String?, handles: [String]) async throws -> Conversation {
        var body: [String: JSONValue] = ["title": .string(title), "handles": .array(handles.map { .string($0) })]
        if let description, !description.isEmpty { body["description"] = .string(description) }
        let value: JSONValue = try await client.authenticatedJSON("POST", path: MessagingBackendCapabilities.Paths.groups, body: .object(body))
        if let conversation = MessagingPayloadDecoder.conversation(value["conversation"] ?? value) {
            return conversation
        }
        throw APIError.invalidResponse
    }

    func group(_ id: ConversationID) async throws -> GroupDetail {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: MessagingBackendCapabilities.Paths.group(id))
        if let detail = MessagingPayloadDecoder.groupDetail(value["group"] ?? value) { return detail }
        throw APIError.invalidResponse
    }

    func updateGroup(_ id: ConversationID, title: String?, description: String?) async throws -> GroupDetail {
        var body: [String: JSONValue] = [:]
        if let title { body["title"] = .string(title) }
        if let description { body["description"] = .string(description) }
        let value: JSONValue = try await client.authenticatedJSON("PATCH", path: MessagingBackendCapabilities.Paths.group(id), body: .object(body))
        if let detail = MessagingPayloadDecoder.groupDetail(value["group"] ?? value) { return detail }
        throw APIError.invalidResponse
    }

    func addGroupMembers(_ id: ConversationID, handles: [String]) async throws -> (added: [String], group: GroupDetail) {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: MessagingBackendCapabilities.Paths.groupMembers(id),
            body: .object(["handles": .array(handles.map { .string($0) })])
        )
        guard let group = MessagingPayloadDecoder.groupDetail(value["group"] ?? value) else { throw APIError.invalidResponse }
        let added = (value["added"]?.array ?? []).compactMap(\.string)
        return (added, group)
    }

    func removeGroupMember(_ id: ConversationID, actor: String) async throws {
        let _: JSONValue = try await client.authenticatedJSON("DELETE", path: MessagingBackendCapabilities.Paths.groupMember(id, actor: actor), body: nil)
    }

    func setGroupRole(_ id: ConversationID, actor: String, role: GroupRole) async throws -> GroupDetail {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: MessagingBackendCapabilities.Paths.groupMemberRole(id, actor: actor),
            body: .object(["role": .string(role.rawValue)])
        )
        if let group = MessagingPayloadDecoder.groupDetail(value["group"] ?? value) { return group }
        throw APIError.invalidResponse
    }

    func leaveGroup(_ id: ConversationID) async throws {
        let _: JSONValue = try await client.authenticatedJSON("POST", path: MessagingBackendCapabilities.Paths.groupLeave(id), body: .object([:]))
    }

    func reactionDetails(conversation: ConversationID, message: MessageID) async throws -> [MessageReactionDetail] {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: MessagingBackendCapabilities.Paths.reactions(conversation, message))
        return MessagingPayloadDecoder.reactionDetails(value)
    }

    func receipts(conversation: ConversationID, message: MessageID) async throws -> MessageReceipts {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: MessagingBackendCapabilities.Paths.receipts(conversation, message))
        return MessagingPayloadDecoder.receipts(value)
    }

    func searchMessages(query: String, conversationID: ConversationID?, cursor: String?, limit: Int = 30) async throws -> HistorySearchPage {
        var path = MessagingBackendCapabilities.Paths.historySearch + "?limit=\(min(50, max(1, limit)))"
        if let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "&q=\(encoded)"
        }
        if let conversationID, let encoded = conversationID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "&conversationId=\(encoded)"
        }
        if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "&cursor=\(encoded)"
        }
        let value: JSONValue = try await client.authenticatedJSON("GET", path: path)
        return MessagingPayloadDecoder.searchPage(from: value)
    }

    /// `POST /v1/conversations/:id/unread {unread}` (store checks the `markUnread` capability).
    func setMarkedUnread(conversation: ConversationID, unread: Bool) async throws -> Bool {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: MessagingBackendCapabilities.Paths.markUnread(conversationID: conversation),
            body: .object(["unread": .bool(unread)])
        )
        return value["markedUnread"]?.bool ?? unread
    }

    // MARK: Messaging features 4 (store checks `capabilities.features4` first)

    func setMessagePinned(conversation: ConversationID, message: MessageID, pinned: Bool) async throws {
        _ = try await client.authenticatedJSON(pinned ? "POST" : "DELETE",
                                               path: MessagingBackendCapabilities.Paths.messagePin(conversation, message))
    }

    func setMessageSaved(conversation: ConversationID, message: MessageID, saved: Bool) async throws {
        _ = try await client.authenticatedJSON(saved ? "PUT" : "DELETE",
                                               path: MessagingBackendCapabilities.Paths.messageSaved(conversation, message))
    }

    func editHistory(conversation: ConversationID, message: MessageID) async throws -> [MessageEditVersion] {
        let value = try await client.authenticatedJSON("GET", path: MessagingBackendCapabilities.Paths.messageEdits(conversation, message))
        var versions = (value["versions"]?.array ?? []).map {
            MessageEditVersion(text: $0["text"]?.string ?? "", at: MessagingPayloadDecoder.decodeDate($0["replacedAt"]?.string), current: false)
        }
        if let current = value["current"] {
            versions.append(MessageEditVersion(text: current["text"]?.string ?? "",
                                               at: MessagingPayloadDecoder.decodeDate(current["editedAt"]?.string), current: true))
        }
        return versions
    }

    func pinnedMessages(conversation: ConversationID) async throws -> [PinnedMessagePreview] {
        let value = try await client.authenticatedJSON("GET", path: MessagingBackendCapabilities.Paths.conversationPins(conversation))
        return (value["items"]?.array ?? []).compactMap(MessagingFeatures4Decoder.pin)
    }

    // Scheduled messages
    func scheduledMessages(conversation: ConversationID) async throws -> [ScheduledMessage] {
        let value = try await client.authenticatedJSON("GET", path: MessagingBackendCapabilities.Paths.scheduled(conversation))
        return (value["items"]?.array ?? []).compactMap(MessagingFeatures4Decoder.scheduled)
    }

    func schedule(conversation: ConversationID, text: String, sendAt: Date) async throws -> ScheduledMessage? {
        let value = try await client.authenticatedJSON("POST", path: MessagingBackendCapabilities.Paths.scheduled(conversation),
                                                       body: .object(["text": .string(text), "sendAt": .string(Self.iso(sendAt))]))
        return value["scheduled"].flatMap(MessagingFeatures4Decoder.scheduled)
    }

    func updateScheduled(conversation: ConversationID, id: String, text: String?, sendAt: Date?) async throws -> ScheduledMessage? {
        var body: [String: JSONValue] = [:]
        if let text { body["text"] = .string(text) }
        if let sendAt { body["sendAt"] = .string(Self.iso(sendAt)) }
        let value = try await client.authenticatedJSON("PATCH", path: MessagingBackendCapabilities.Paths.scheduledItem(conversation, id), body: .object(body))
        return value["scheduled"].flatMap(MessagingFeatures4Decoder.scheduled)
    }

    func cancelScheduled(conversation: ConversationID, id: String) async throws {
        _ = try await client.authenticatedJSON("DELETE", path: MessagingBackendCapabilities.Paths.scheduledItem(conversation, id))
    }

    func sendScheduledNow(conversation: ConversationID, id: String) async throws -> ScheduledMessage? {
        let value = try await client.authenticatedJSON("POST", path: MessagingBackendCapabilities.Paths.scheduledSendNow(conversation, id))
        return value["scheduled"].flatMap(MessagingFeatures4Decoder.scheduled)
    }

    // Chat folders
    func folders() async throws -> [ChatFolder] {
        let value = try await client.authenticatedJSON("GET", path: MessagingBackendCapabilities.Paths.folders)
        return (value["items"]?.array ?? []).compactMap(MessagingFeatures4Decoder.folder)
    }

    func createFolder(name: String, emoji: String?, conversationIDs: [ConversationID], sortOrder: Int) async throws -> ChatFolder? {
        var body: [String: JSONValue] = ["name": .string(name), "conversationIds": .array(conversationIDs.map { .string($0) }),
                                         "sortOrder": .number(Double(sortOrder))]
        if let emoji, !emoji.isEmpty { body["emoji"] = .string(emoji) }
        let value = try await client.authenticatedJSON("POST", path: MessagingBackendCapabilities.Paths.folders, body: .object(body))
        return value["folder"].flatMap(MessagingFeatures4Decoder.folder)
    }

    func updateFolder(id: String, name: String? = nil, emoji: String?? = nil, conversationIDs: [ConversationID]? = nil,
                      sortOrder: Int? = nil) async throws -> ChatFolder? {
        var body: [String: JSONValue] = [:]
        if let name { body["name"] = .string(name) }
        if let emoji { body["emoji"] = emoji.map { .string($0) } ?? .null }
        if let conversationIDs { body["conversationIds"] = .array(conversationIDs.map { .string($0) }) }
        if let sortOrder { body["sortOrder"] = .number(Double(sortOrder)) }
        let value = try await client.authenticatedJSON("PATCH", path: MessagingBackendCapabilities.Paths.folder(id), body: .object(body))
        return value["folder"].flatMap(MessagingFeatures4Decoder.folder)
    }

    func deleteFolder(id: String) async throws {
        _ = try await client.authenticatedJSON("DELETE", path: MessagingBackendCapabilities.Paths.folder(id))
    }

    // Quick replies
    func quickReplies() async throws -> [QuickReply] {
        let value = try await client.authenticatedJSON("GET", path: MessagingBackendCapabilities.Paths.quickReplies)
        return (value["items"]?.array ?? []).compactMap(MessagingFeatures4Decoder.quickReply)
    }

    func saveQuickReply(id: String?, shortcut: String, text: String) async throws -> QuickReply? {
        let body: JSONValue = .object(["shortcut": .string(shortcut.lowercased()), "text": .string(text)])
        let value = try await client.authenticatedJSON(id == nil ? "POST" : "PATCH",
                                                       path: id.map(MessagingBackendCapabilities.Paths.quickReply) ?? MessagingBackendCapabilities.Paths.quickReplies,
                                                       body: body)
        return value["quickReply"].flatMap(MessagingFeatures4Decoder.quickReply)
    }

    func deleteQuickReply(id: String) async throws {
        _ = try await client.authenticatedJSON("DELETE", path: MessagingBackendCapabilities.Paths.quickReply(id))
    }

    // Forward / theme / saved list
    func forward(conversation: ConversationID, message: MessageID, to targets: [ConversationID]) async throws -> [ForwardResult] {
        let value = try await client.authenticatedJSON("POST", path: MessagingBackendCapabilities.Paths.forward(conversation, message),
                                                       body: .object(["conversationIds": .array(targets.map { .string($0) })]))
        return MessagingFeatures4Decoder.forwardResults(value)
    }

    func setTheme(conversation: ConversationID, theme: String?) async throws -> String? {
        let value = try await client.authenticatedJSON("POST", path: MessagingBackendCapabilities.Paths.theme(conversation),
                                                       body: .object(["theme": theme.map { .string($0) } ?? .null]))
        return value["theme"]?.string
    }

    func savedMessages(cursor: String?) async throws -> (items: [SavedMessageItem], next: String?) {
        let value = try await client.authenticatedJSON("GET", path: MessagingBackendCapabilities.Paths.savedMessages(cursor: cursor))
        let more = value["hasMore"]?.bool ?? false
        return ((value["items"]?.array ?? []).compactMap(MessagingFeatures4Decoder.saved), more ? value["nextCursor"]?.string : nil)
    }

    private static func iso(_ date: Date) -> String {
        ModulaISODate.string(date)
    }

    func setChatPinned(conversation: ConversationID, pinned: Bool) async throws -> Bool {
        let value = try await client.authenticatedJSON("POST", path: MessagingBackendCapabilities.Paths.chatPin(conversation),
                                                       body: .object(["pinned": .bool(pinned)]))
        return value["pinned"]?.bool ?? pinned
    }

    func setNotificationLevel(conversation: ConversationID, level: String) async throws -> String {
        let value = try await client.authenticatedJSON("POST", path: MessagingBackendCapabilities.Paths.notificationLevel(conversation),
                                                       body: .object(["level": .string(level)]))
        return value["level"]?.string ?? level
    }

    func setDisappearing(conversation: ConversationID, ttlSeconds: Int?) async throws -> Int? {
        let value = try await client.authenticatedJSON("POST", path: MessagingBackendCapabilities.Paths.disappearing(conversation),
                                                       body: .object(["ttlSeconds": ttlSeconds.map { .number(Double($0)) } ?? .null]))
        return value["ttlSeconds"]?.int
    }

    func presenceHeartbeat() async throws -> Int {
        let value: JSONValue = try await client.authenticatedJSON("POST", path: MessagingBackendCapabilities.Paths.presenceHeartbeat, body: .object([:]))
        return value["onlineWindowMs"]?.int ?? 70_000
    }

    func presence(actorIDs: [String]) async throws -> [PresenceItem] {
        let clipped = Array(actorIDs.prefix(50))
        guard !clipped.isEmpty else { return [] }
        let query = clipped.map { $0.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0 }.joined(separator: ",")
        let value: JSONValue = try await client.authenticatedJSON("GET", path: MessagingBackendCapabilities.Paths.presence + "?actorIds=\(query)")
        return MessagingPayloadDecoder.presenceItems(value)
    }

    private func log(op: String, id: String?, started: Date) {
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        if let id {
            ModulaLog.network.debug("messaging \(op, privacy: .public) id=\(id, privacy: .public) \(ms, privacy: .public)ms")
        } else {
            ModulaLog.network.debug("messaging \(op, privacy: .public) \(ms, privacy: .public)ms")
        }
    }
}
