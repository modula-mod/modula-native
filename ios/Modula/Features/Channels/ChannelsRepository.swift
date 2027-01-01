import Foundation

// Broadcast channels repository, real v1. Reads are public, so they go
// through client.json (the session rides along when there is one, which is
// what populates followed/owned and the viewer's reactions and votes).
// Every mutation needs a session AND the primary identity: the server
// routes never resolve X-Acting-Actor, and the plain authenticatedJSON
// overload never sends it, so a write made while acting as a page would
// silently land under the primary's name. `requirePrimarySession` refuses
// that before any request leaves the device — the UI explains it first,
// this is the backstop that also covers an identity switch mid-sheet.
//
// Media announcements upload through the shared attachments pipeline
// (GreenfieldMediaUploader — the same machinery the posts composer uses),
// never a channel-specific uploader. The uploaded attachment's HTTPS
// originalURL is what the message stores, exactly as web posts channel
// media live.

protocol ChannelsRepository: Sendable {
    func listChannels(filter: ChannelListFilter, cursor: String?) async throws -> ChannelPage
    func channel(id: String) async throws -> BroadcastChannel
    func createChannel(title: String, description: String) async throws -> BroadcastChannel
    func updateChannel(id: String, title: String, description: String, expectedVersion: Int) async throws -> BroadcastChannel
    func deleteChannel(id: String) async throws
    func follow(channelID: String) async throws -> ChannelFollowState
    func unfollow(channelID: String) async throws -> ChannelFollowState
    /// The viewer's notification preference for a channel they follow.
    /// The server answers 403 for owners and non-followers, 404 when the
    /// channel is not visible to the viewer.
    func notificationPreference(channelID: String) async throws -> ChannelNotificationPreference
    /// Partial update: only the fields passed are sent, and the server
    /// answers the full preference after the write.
    func updateNotificationPreference(channelID: String, level: ChannelNotificationLevel?, muted: Bool?) async throws -> ChannelNotificationPreference
    func posts(channelID: String, cursor: String?) async throws -> ChannelPostsPage
    func postText(channelID: String, text: String) async throws -> ChannelPost
    /// Posts one already-uploaded media item as an announcement; the
    /// caption is optional and empty means no caption.
    func postMedia(channelID: String, caption: String, media: ChannelMediaAttachment) async throws -> ChannelPost
    /// Uploads one picked/recorded item through the shared attachments
    /// pipeline and returns what `postMedia` needs. Throws on failure —
    /// the caller keeps the local item and the caption, so a retry is
    /// always possible.
    func uploadMedia(_ prepared: PreparedMedia, kind: ChannelMediaKind) async throws -> ChannelMediaAttachment
    /// Attaches a poll to an already-posted message. A 409 ("already has a
    /// poll") means an earlier attempt actually landed and only its answer
    /// was lost, so the existing poll is fetched and returned — retrying
    /// can never duplicate the message or the poll.
    func attachPoll(channelID: String, postID: String, draft: ChannelPollDraft) async throws -> ChannelPollUpdate
    func deleteMessage(channelID: String, postID: String) async throws
    /// Pins this announcement (server PR #665). One pin per channel:
    /// pinning replaces any previous pin. Owner only on the server. The
    /// server returns the full updated message, with `pinnedAt` set.
    func pinMessage(channelID: String, postID: String) async throws -> ChannelPost
    /// Removes this announcement's pin (server PR #665). Idempotent on
    /// the server. The returned message has `pinnedAt` null.
    func unpinMessage(channelID: String, postID: String) async throws -> ChannelPost
    /// Records that the signed-in viewer saw this announcement (server
    /// PR #663). Best-effort by design: callers treat every failure as
    /// silent, because reading must never depend on it.
    func recordView(channelID: String, postID: String) async throws -> ChannelMessageViewResult
    /// Sets the viewer's reaction (`nil` clears it). The server returns the
    /// full updated message, which is the source of truth for the counts.
    func setReaction(channelID: String, postID: String, type: String?) async throws -> ChannelPost
    func vote(channelID: String, postID: String, optionID: String) async throws -> ChannelPollUpdate
    /// The owner's real cancel: PATCH { status: "cancelled", expectedVersion }.
    /// Voting stops; the announcement and its stored results rule stay.
    func cancelPoll(channelID: String, postID: String, expectedVersion: Int) async throws -> ChannelPollUpdate
}

actor GreenfieldChannelsRepository: ChannelsRepository {
    private let client: GreenfieldClient

    init(client: GreenfieldClient) {
        self.client = client
    }

    private func requirePrimarySession() async throws {
        guard await client.hasSession() else { throw ChannelsClientError.signedOut }
        guard await client.currentActingActorId() == nil else { throw ChannelsClientError.actingAsNonPrimary }
    }

    func listChannels(filter: ChannelListFilter, cursor: String?) async throws -> ChannelPage {
        var path = "/v1/channels?filter=\(filter.serverValue)&limit=20"
        if let cursor { path += "&cursor=\(Self.queryEscaped(cursor))" }
        let value = try await client.json("GET", path: path)
        return ChannelPage(
            items: (value["items"]?.array ?? []).compactMap(BroadcastChannel.init(json:)),
            nextCursor: value["nextCursor"]?.string
        )
    }

    func channel(id: String) async throws -> BroadcastChannel {
        let value = try await client.json("GET", path: "/v1/channels/\(Self.pathEscaped(id))")
        guard let channel = BroadcastChannel(json: value) else { throw APIError.invalidResponse }
        return channel
    }

    func createChannel(title: String, description: String) async throws -> BroadcastChannel {
        try await requirePrimarySession()
        var body: [String: JSONValue] = ["title": .string(title)]
        if !description.isEmpty { body["description"] = .string(description) }
        let value = try await client.authenticatedJSON("POST", path: "/v1/channels", body: .object(body))
        guard let channel = BroadcastChannel(json: value) else { throw APIError.invalidResponse }
        return channel
    }

    func updateChannel(id: String, title: String, description: String, expectedVersion: Int) async throws -> BroadcastChannel {
        try await requirePrimarySession()
        // Description is always sent, empty included: clearing it is a real
        // edit. Icon is never sent: it is an opaque string with no defined
        // semantics, and omitting it preserves whatever the server holds.
        let value = try await client.authenticatedJSON(
            "PATCH",
            path: "/v1/channels/\(Self.pathEscaped(id))",
            body: .object([
                "title": .string(title),
                "description": .string(description),
                "expectedVersion": .number(Double(expectedVersion)),
            ])
        )
        guard let channel = BroadcastChannel(json: value) else { throw APIError.invalidResponse }
        return channel
    }

    func deleteChannel(id: String) async throws {
        try await requirePrimarySession()
        _ = try await client.authenticatedJSON("DELETE", path: "/v1/channels/\(Self.pathEscaped(id))", body: nil)
    }

    func follow(channelID: String) async throws -> ChannelFollowState {
        try await requirePrimarySession()
        let value = try await client.authenticatedJSON(
            "POST",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/follow",
            body: .object([:])
        )
        return try Self.followState(from: value, channelID: channelID)
    }

    func unfollow(channelID: String) async throws -> ChannelFollowState {
        try await requirePrimarySession()
        let value = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/follow",
            body: nil
        )
        return try Self.followState(from: value, channelID: channelID)
    }

    /// No guessed counts: if the server did not say the follower count, the
    /// call failed and the store reverts its optimistic flip.
    private static func followState(from value: JSONValue, channelID: String) throws -> ChannelFollowState {
        guard let followed = value["followed"]?.bool, let count = value["followerCount"]?.int else {
            throw APIError.invalidResponse
        }
        return ChannelFollowState(
            channelId: value["channelId"]?.string ?? channelID,
            followed: followed,
            followerCount: max(0, count),
            notificationPreference: value["notificationPreference"].flatMap {
                ChannelNotificationPreference(json: $0, fallbackChannelID: channelID)
            }
        )
    }

    func notificationPreference(channelID: String) async throws -> ChannelNotificationPreference {
        try await requirePrimarySession()
        let value = try await client.authenticatedJSON(
            "GET",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/notification-preference"
        )
        guard let preference = ChannelNotificationPreference(json: value, fallbackChannelID: channelID) else {
            throw APIError.invalidResponse
        }
        return preference
    }

    func updateNotificationPreference(channelID: String, level: ChannelNotificationLevel?, muted: Bool?) async throws -> ChannelNotificationPreference {
        try await requirePrimarySession()
        let value = try await client.authenticatedJSON(
            "PUT",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/notification-preference",
            body: .object(Self.notificationPreferenceUpdateBody(level: level, muted: muted))
        )
        guard let preference = ChannelNotificationPreference(json: value, fallbackChannelID: channelID) else {
            throw APIError.invalidResponse
        }
        return preference
    }

    /// The PUT body is a partial update by contract: a level change must
    /// not restate `muted`, and a mute toggle must not restate `level`.
    static func notificationPreferenceUpdateBody(level: ChannelNotificationLevel?, muted: Bool?) -> [String: JSONValue] {
        var body: [String: JSONValue] = [:]
        if let level { body["level"] = .string(level.rawValue) }
        if let muted { body["muted"] = .bool(muted) }
        return body
    }

    func posts(channelID: String, cursor: String?) async throws -> ChannelPostsPage {
        var path = "/v1/channels/\(Self.pathEscaped(channelID))/messages?limit=20"
        if let cursor { path += "&cursor=\(Self.queryEscaped(cursor))" }
        let value = try await client.json("GET", path: path)
        return ChannelPostsPage(
            items: (value["items"]?.array ?? []).compactMap { ChannelPost(json: $0, channelID: channelID) },
            nextCursor: value["nextCursor"]?.string
        )
    }

    func postText(channelID: String, text: String) async throws -> ChannelPost {
        try await requirePrimarySession()
        let value = try await client.authenticatedJSON(
            "POST",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/messages",
            body: .object(ChannelMessagePayload.textBody(text: text))
        )
        guard let post = ChannelPost(json: value, channelID: channelID) else { throw APIError.invalidResponse }
        return post
    }

    func postMedia(channelID: String, caption: String, media: ChannelMediaAttachment) async throws -> ChannelPost {
        try await requirePrimarySession()
        if let reason = media.validationError { throw ChannelsClientError.invalidMedia(reason) }
        guard let body = ChannelMessagePayload.mediaBody(caption: caption, media: media) else {
            throw ChannelsClientError.invalidMedia(media.validationError ?? "That media cannot be posted.")
        }
        let value = try await client.authenticatedJSON(
            "POST",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/messages",
            body: .object(body)
        )
        guard let post = ChannelPost(json: value, channelID: channelID) else { throw APIError.invalidResponse }
        return post
    }

    func uploadMedia(_ prepared: PreparedMedia, kind: ChannelMediaKind) async throws -> ChannelMediaAttachment {
        try await requirePrimarySession()
        // The posts composer's own uploader: POST /v1/attachments/uploads,
        // then PUT …/:uploadId/content, with its lost-answer recovery.
        let uploaded = try await GreenfieldMediaUploader(client: client).upload(
            prepared, progress: { _ in }, sessionCreated: { _, _ in }
        )
        // The uploader hands back the attachment's originalURL; if a
        // recovered session ever omits it, the client's own protected
        // content URL for that attachment id is the same address.
        var url = uploaded.url
        if url == nil {
            url = await client.attachmentURL(id: uploaded.remoteID, variant: "content")
        }
        guard let url else { throw APIError.invalidResponse }
        let attachment = ChannelMediaAttachment(
            kind: kind,
            url: url,
            mimeType: prepared.mimeType,
            durationSeconds: kind == .photo ? nil : ChannelMediaAttachment.durationSeconds(from: prepared.duration)
        )
        if let reason = attachment.validationError { throw ChannelsClientError.invalidMedia(reason) }
        return attachment
    }

    func attachPoll(channelID: String, postID: String, draft: ChannelPollDraft) async throws -> ChannelPollUpdate {
        try await requirePrimarySession()
        let path = "/v1/channels/\(Self.pathEscaped(channelID))/messages/\(Self.pathEscaped(postID))/poll"
        do {
            let value = try await client.authenticatedJSON(
                "POST",
                path: path,
                body: .object([
                    "question": .string(draft.trimmedQuestion),
                    "options": .array(draft.trimmedOptions.map(JSONValue.string)),
                    "closesAt": .string(Self.isoString(draft.closesAt)),
                    "allowVoteChanges": .bool(draft.allowsVoteChanges),
                    "resultsVisibility": .string(draft.resultsVisibility.rawValue),
                ])
            )
            guard let update = ChannelPollUpdate(json: value) else { throw APIError.invalidResponse }
            return update
        } catch {
            // 409 = this message already has a poll. That is the lost-answer
            // case, not a failure: read the poll that exists.
            guard case .rejected(409, _) = error as? APIError else { throw error }
            let value = try await client.json("GET", path: path)
            guard let update = ChannelPollUpdate(json: value) else { throw APIError.invalidResponse }
            return update
        }
    }

    func deleteMessage(channelID: String, postID: String) async throws {
        try await requirePrimarySession()
        _ = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/messages/\(Self.pathEscaped(postID))",
            body: nil
        )
    }

    func pinMessage(channelID: String, postID: String) async throws -> ChannelPost {
        try await requirePrimarySession()
        let value = try await client.authenticatedJSON(
            "POST",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/messages/\(Self.pathEscaped(postID))/pin",
            body: nil
        )
        guard let post = ChannelPost(json: value, channelID: channelID) else { throw APIError.invalidResponse }
        return post
    }

    func unpinMessage(channelID: String, postID: String) async throws -> ChannelPost {
        try await requirePrimarySession()
        let value = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/messages/\(Self.pathEscaped(postID))/pin",
            body: nil
        )
        guard let post = ChannelPost(json: value, channelID: channelID) else { throw APIError.invalidResponse }
        return post
    }

    func recordView(channelID: String, postID: String) async throws -> ChannelMessageViewResult {
        try await requirePrimarySession()
        let value = try await client.authenticatedJSON(
            "POST",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/messages/\(Self.pathEscaped(postID))/view",
            body: nil
        )
        return ChannelMessageViewResult(
            channelId: value["channelId"]?.string ?? channelID,
            messageId: value["messageId"]?.string ?? postID,
            viewed: value["viewed"]?.bool ?? false,
            counted: value["counted"]?.bool ?? false,
            viewCount: value["viewCount"]?.int.map { max(0, $0) }
        )
    }

    func setReaction(channelID: String, postID: String, type: String?) async throws -> ChannelPost {
        try await requirePrimarySession()
        let value = try await client.authenticatedJSON(
            "POST",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/messages/\(Self.pathEscaped(postID))/react",
            body: .object(["type": type.map(JSONValue.string) ?? .null])
        )
        guard let post = ChannelPost(json: value, channelID: channelID) else { throw APIError.invalidResponse }
        return post
    }

    func vote(channelID: String, postID: String, optionID: String) async throws -> ChannelPollUpdate {
        try await requirePrimarySession()
        let value = try await client.authenticatedJSON(
            "POST",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/messages/\(Self.pathEscaped(postID))/poll/vote",
            body: .object(["optionId": .string(optionID)])
        )
        guard let update = ChannelPollUpdate(json: value) else { throw APIError.invalidResponse }
        return update
    }

    func cancelPoll(channelID: String, postID: String, expectedVersion: Int) async throws -> ChannelPollUpdate {
        try await requirePrimarySession()
        let value = try await client.authenticatedJSON(
            "PATCH",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/messages/\(Self.pathEscaped(postID))/poll",
            body: .object([
                "status": .string("cancelled"),
                "expectedVersion": .number(Double(expectedVersion)),
            ])
        )
        guard let update = ChannelPollUpdate(json: value) else { throw APIError.invalidResponse }
        return update
    }

    nonisolated private static func pathEscaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    /// Cursors are opaque: escape everything outside the unreserved set, so
    /// a `+`, `/` or `=` inside one can never be read as query syntax.
    nonisolated private static func queryEscaped(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    nonisolated private static func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
