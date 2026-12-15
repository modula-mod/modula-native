import Foundation

/// REST side of P1 LIVE streaming. Routes follow ~/workspace/live-streaming/
/// DESIGN.md §5 (`/v1/live/*`); the server side is built in parallel, so every
/// response is decoded tolerantly by LivePayloadDecoder and every call maps
/// server error codes onto LiveError for plain en-GB UI copy.
///
/// Two things the client cannot know until the server lands:
/// - the exact token-response shape (decoded from several aliases; see
///   LivePayloadDecoder.token) and whether the LiveKit URL rides with the
///   token or with capabilities;
/// - the reactions endpoint path (assumed `POST /v1/live/streams/:id/reactions`).
/// Reactions are best-effort either way: a failure never blocks the room.
actor LiveRepository {
    private let client: GreenfieldClient
    /// Last LiveKit URL reported by capabilities; fallback when a token
    /// response carries no URL.
    private var cachedLiveKitURL: String?

    init(client: GreenfieldClient) {
        self.client = client
    }

    enum Paths {
        static let capabilities = "/v1/live/capabilities"
        static let streams = "/v1/live/streams"
        static func stream(_ id: String) -> String { "/v1/live/streams/\(escape(id))" }
        static func goLive(_ id: String) -> String { "/v1/live/streams/\(escape(id))/go-live" }
        static func end(_ id: String) -> String { "/v1/live/streams/\(escape(id))/end" }
        static func cancel(_ id: String) -> String { "/v1/live/streams/\(escape(id))/cancel" }
        static func token(_ id: String) -> String { "/v1/live/streams/\(escape(id))/token" }
        static func heartbeat(_ id: String) -> String { "/v1/live/streams/\(escape(id))/heartbeat" }
        static func viewers(_ id: String) -> String { "/v1/live/streams/\(escape(id))/viewers" }
        static func chat(_ id: String) -> String { "/v1/live/streams/\(escape(id))/chat" }
        static func chatMessage(_ id: String, messageId: String) -> String {
            "/v1/live/streams/\(escape(id))/chat/\(escape(messageId))"
        }
        static func reactions(_ id: String) -> String { "/v1/live/streams/\(escape(id))/reactions" }
        static func mute(_ id: String) -> String { "/v1/live/streams/\(escape(id))/mute" }
        static func ban(_ id: String) -> String { "/v1/live/streams/\(escape(id))/ban" }
        static func report(_ id: String) -> String { "/v1/live/streams/\(escape(id))/report" }
        static func moderators(_ id: String) -> String { "/v1/live/streams/\(escape(id))/moderators" }
        static func moderator(_ id: String, actorId: String) -> String {
            "/v1/live/streams/\(escape(id))/moderators/\(escape(actorId))"
        }
        static func followProfile(_ actorId: String) -> String { "/v1/profiles/\(escape(actorId))/follow" }

        static func list(status: LiveStreamStatus? = nil, cursor: String?, limit: Int = 30) -> String {
            var items = [URLQueryItem(name: "limit", value: String(limit))]
            // The server defaults status=live when omitted; scheduled
            // streams need an explicit status=scheduled call.
            if let status { items.append(URLQueryItem(name: "status", value: status.rawValue)) }
            if let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
            var components = URLComponents()
            components.path = streams
            components.queryItems = items
            return components.string ?? streams
        }

        static func chatHistory(_ id: String, cursor: String?, limit: Int = 50) -> String {
            var items = [URLQueryItem(name: "limit", value: String(limit))]
            if let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
            var components = URLComponents()
            components.path = chat(id)
            components.queryItems = items
            return components.string ?? chat(id)
        }

        private static func escape(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? value
        }
    }

    // MARK: - Capabilities

    /// Only an answer that means off is disabled: enabled=false, a
    /// missing route, or CAPABILITY_UNAVAILABLE. Offline, a 5xx or an
    /// account change throw, so the UI can offer a retry instead of
    /// claiming the streaming service is still being set up.
    func capabilities() async throws -> LiveCapabilities {
        do {
            let value: JSONValue = try await client.authenticatedJSON("GET", path: Paths.capabilities)
            let capabilities = LivePayloadDecoder.capabilities(from: value)
            if let url = capabilities.liveKitURL { cachedLiveKitURL = url }
            return capabilities
        } catch let error as APIError {
            switch error {
            case .routeNotFound, .rejected(404, _), .reasonRejected(404, _, _),
                 .rejected(_, "CAPABILITY_UNAVAILABLE"),
                 .reasonRejected(_, "CAPABILITY_UNAVAILABLE", _):
                return .disabled
            default:
                throw LiveError.underlying(error)
            }
        }
    }

    // MARK: - Lifecycle

    func createStream(title: String, scheduledFor: Date? = nil) async throws -> LiveStream {
        var body: [String: JSONValue] = ["title": .string(title)]
        if let scheduledFor {
            body["scheduledFor"] = .string(ISO8601DateFormatter().string(from: scheduledFor))
        }
        // NOTE: create takes no birthdate and no chatMode — the server
        // ignores both (chat_mode is always 'open' at create). The
        // birthdate is declared at first go-live (goLive below, DESIGN.md
        // D3) and the chat mode is applied with updateStream right after
        // create (see LiveBroadcasterView.startLive).
        do {
            let value: JSONValue = try await client.authenticatedJSON(
                "POST", path: Paths.streams, body: .object(body), idempotencyKey: LiveIdempotency.key()
            )
            guard let stream = LivePayloadDecoder.stream(from: value) else { throw APIError.invalidResponse }
            return stream
        } catch {
            throw LiveError.from(error)
        }
    }

    func stream(id: String) async throws -> LiveStream {
        do {
            let value: JSONValue = try await client.authenticatedJSON("GET", path: Paths.stream(id))
            guard let stream = LivePayloadDecoder.stream(from: value) else { throw APIError.invalidResponse }
            return stream
        } catch {
            throw LiveError.from(error)
        }
    }

    func listStreams(status: LiveStreamStatus? = nil, cursor: String? = nil) async throws -> (streams: [LiveStream], nextCursor: String?) {
        do {
            let value: JSONValue = try await client.json("GET", path: Paths.list(status: status, cursor: cursor))
            return LivePayloadDecoder.streamsPage(from: value)
        } catch {
            throw LiveError.from(error)
        }
    }

    func updateStream(id: String, title: String? = nil, chatMode: LiveChatMode? = nil) async throws -> LiveStream {
        var body: [String: JSONValue] = [:]
        if let title { body["title"] = .string(title) }
        if let chatMode { body["chatMode"] = .string(chatMode.rawValue) }
        do {
            let value: JSONValue = try await client.authenticatedJSON("PATCH", path: Paths.stream(id), body: .object(body))
            guard let stream = LivePayloadDecoder.stream(from: value) else { throw APIError.invalidResponse }
            return stream
        } catch {
            throw LiveError.from(error)
        }
    }

    /// Go live. The self-declared birthdate (DESIGN.md §3, v1 option a)
    /// belongs HERE, at first go-live — the server requires `birthdate`
    /// (yyyy-MM-dd) in this body when no declaration is on file for the
    /// account (400 LIVE_AGE_DECLARATION_REQUIRED) and stores it
    /// immutably; there is no separate age-declaration route. Pass the
    /// host's confirmed birthdate on the first go-live; on later go-lives
    /// the server uses the declaration on file, so it may be omitted.
    /// If the account already carries a declaration (e.g. declared from
    /// another device) that differs from the one sent, the server answers
    /// 409 LIVE_AGE_DECLARATION_EXISTS — retry once without a birthdate so
    /// the on-file declaration is used instead of failing the go-live.
    func goLive(id: String, birthdate: Date? = nil) async throws -> LiveStream {
        var body: [String: JSONValue] = [:]
        if let birthdate {
            body["birthdate"] = .string(LivePayloadDecoder.birthdateString(from: birthdate))
        }
        do {
            let value: JSONValue = try await client.authenticatedJSON(
                "POST", path: Paths.goLive(id), body: .object(body), idempotencyKey: LiveIdempotency.key()
            )
            guard let stream = LivePayloadDecoder.stream(from: value) else { throw APIError.invalidResponse }
            return stream
        } catch let error as APIError {
            // The real shape is CONFLICT + details.reason; a top-level
            // Live code is accepted defensively.
            let declarationExists: Bool = {
                if case .reasonRejected(_, _, let reason) = error {
                    return reason.reason == "LIVE_AGE_DECLARATION_EXISTS"
                }
                if case .rejected(_, "LIVE_AGE_DECLARATION_EXISTS") = error { return true }
                return false
            }()
            if declarationExists, birthdate != nil {
                return try await goLiveWithoutBirthdate(id: id)
            }
            throw LiveError.from(error)
        } catch {
            throw LiveError.from(error)
        }
    }

    private func goLiveWithoutBirthdate(id: String) async throws -> LiveStream {
        do {
            let value: JSONValue = try await client.authenticatedJSON(
                "POST", path: Paths.goLive(id), body: .object([:]), idempotencyKey: LiveIdempotency.key()
            )
            guard let stream = LivePayloadDecoder.stream(from: value) else { throw APIError.invalidResponse }
            return stream
        } catch {
            throw LiveError.from(error)
        }
    }

    func endStream(id: String) async throws -> LiveStream {
        do {
            let value: JSONValue = try await client.authenticatedJSON(
                "POST", path: Paths.end(id), body: .object([:]), idempotencyKey: LiveIdempotency.key()
            )
            guard let stream = LivePayloadDecoder.stream(from: value) else { throw APIError.invalidResponse }
            return stream
        } catch {
            throw LiveError.from(error)
        }
    }

    func cancelStream(id: String) async throws {
        do {
            let _: JSONValue = try await client.authenticatedJSON(
                "POST", path: Paths.cancel(id), body: .object([:]), idempotencyKey: LiveIdempotency.key()
            )
        } catch {
            throw LiveError.from(error)
        }
    }

    // MARK: - Media token + presence

    /// Mint a LiveKit token for one room and one role. The publisher token is
    /// for the host; viewers mint subscriber tokens.
    func token(id: String, role: String) async throws -> LiveToken {
        do {
            let value: JSONValue = try await client.authenticatedJSON(
                "POST", path: Paths.token(id), body: .object(["role": .string(role)])
            )
            guard let token = LivePayloadDecoder.token(from: value, fallbackURL: cachedLiveKitURL) else {
                throw LiveError.missingLiveKitURL
            }
            return token
        } catch let error as LiveError {
            throw error
        } catch {
            throw LiveError.from(error)
        }
    }

    /// Viewer heartbeat (every 30 s). Returns the current approximate viewer
    /// count; a missing count keeps the last known value.
    func heartbeat(id: String) async throws -> Int {
        do {
            let value: JSONValue = try await client.authenticatedJSON("POST", path: Paths.heartbeat(id), body: .object([:]))
            return LivePayloadDecoder.viewerCount(from: value)
        } catch {
            throw LiveError.from(error)
        }
    }

    /// Host-side viewer count + sampled viewer list.
    func viewers(id: String) async throws -> (count: Int, viewers: [LiveViewerEntry]) {
        do {
            let value: JSONValue = try await client.authenticatedJSON("GET", path: Paths.viewers(id))
            return LivePayloadDecoder.viewersPage(from: value)
        } catch {
            throw LiveError.from(error)
        }
    }

    // MARK: - Chat + reactions

    func sendChat(id: String, body: String) async throws -> LiveChatMessage {
        do {
            let value: JSONValue = try await client.authenticatedJSON(
                "POST", path: Paths.chat(id), body: .object(["body": .string(body)])
            )
            guard let message = LivePayloadDecoder.chatMessage(from: value["message"] ?? value) else {
                throw APIError.invalidResponse
            }
            return message
        } catch {
            throw LiveError.from(error)
        }
    }

    func chatHistory(id: String, cursor: String? = nil) async throws -> (messages: [LiveChatMessage], nextCursor: String?) {
        do {
            let value: JSONValue = try await client.authenticatedJSON("GET", path: Paths.chatHistory(id, cursor: cursor))
            return LivePayloadDecoder.chatPage(from: value)
        } catch {
            throw LiveError.from(error)
        }
    }

    func deleteChatMessage(id: String, messageId: String) async throws {
        do {
            let _: JSONValue = try await client.authenticatedJSON("DELETE", path: Paths.chatMessage(id, messageId: messageId))
        } catch {
            throw LiveError.from(error)
        }
    }

    /// Free reactions are aggregated server-side (DESIGN.md §5) and best-effort:
    /// callers ignore failures so a dropped heart never breaks the room.
    func sendReaction(id: String, emoji: String) async {
        do {
            let _: JSONValue = try await client.authenticatedJSON(
                "POST", path: Paths.reactions(id), body: .object(["emoji": .string(emoji)])
            )
        } catch {
            // Best-effort only; the floating heart already rendered locally.
        }
    }

    // MARK: - Host moderation

    /// Mute a viewer. The server reads `minutes` (default 10, max 1440);
    /// a `durationSeconds` field would be silently ignored.
    func muteViewer(id: String, actorId: String, durationMinutes: Int = 10) async throws {
        do {
            let _: JSONValue = try await client.authenticatedJSON(
                "POST", path: Paths.mute(id),
                body: .object(["actorId": .string(actorId), "minutes": .number(Double(durationMinutes))])
            )
        } catch {
            throw LiveError.from(error)
        }
    }

    func banViewer(id: String, actorId: String) async throws {
        do {
            let _: JSONValue = try await client.authenticatedJSON(
                "POST", path: Paths.ban(id), body: .object(["actorId": .string(actorId)])
            )
        } catch {
            throw LiveError.from(error)
        }
    }

    // MARK: - Moderators (find 431; host-appointed, server-enforced)

    func moderators(id: String) async throws -> [LiveModerator] {
        do {
            let value: JSONValue = try await client.authenticatedJSON("GET", path: Paths.moderators(id))
            return LivePayloadDecoder.moderators(from: value)
        } catch {
            throw LiveError.from(error)
        }
    }

    /// The server answers the whole updated list, so the sheet shows
    /// confirmed moderators only. Only the host may appoint; the host
    /// themself is rejected server-side.
    func addModerator(id: String, actorId: String) async throws -> [LiveModerator] {
        do {
            let value: JSONValue = try await client.authenticatedJSON(
                "POST", path: Paths.moderators(id), body: .object(["actorId": .string(actorId)])
            )
            return LivePayloadDecoder.moderators(from: value)
        } catch {
            throw LiveError.from(error)
        }
    }

    func removeModerator(id: String, actorId: String) async throws -> [LiveModerator] {
        do {
            let value: JSONValue = try await client.authenticatedJSON("DELETE", path: Paths.moderator(id, actorId: actorId))
            return LivePayloadDecoder.moderators(from: value)
        } catch {
            throw LiveError.from(error)
        }
    }

    // MARK: - Follow + report (reuse the app-wide profile/report routes)

    /// Follows the host; returns the resulting following state when the server
    /// reports it, nil when it does not.
    func followHost(actorId: String) async throws -> Bool? {
        do {
            let value: JSONValue = try await client.authenticatedJSON(
                "POST", path: Paths.followProfile(actorId), body: .object([:])
            )
            return LivePayloadDecoder.isFollowing(from: value) ?? true
        } catch {
            throw LiveError.from(error)
        }
    }

    func unfollowHost(actorId: String) async throws -> Bool? {
        do {
            let value: JSONValue = try await client.authenticatedJSON("DELETE", path: Paths.followProfile(actorId))
            return LivePayloadDecoder.isFollowing(from: value) ?? false
        } catch {
            throw LiveError.from(error)
        }
    }

    /// Reports the stream through the dedicated live report route
    /// (DESIGN.md §5). The app-wide /v1/reports route is NOT used: it
    /// accepts targetType "live-stream" (hyphen) and only the categories
    /// {spam, harassment, impersonation, illegal-content, privacy, other}.
    func reportStream(id: String, category: String, details: String? = nil) async throws {
        var body: [String: JSONValue] = [
            "category": .string(category),
        ]
        if let details { body["details"] = .string(details) }
        do {
            let _: JSONValue = try await client.authenticatedJSON("POST", path: Paths.report(id), body: .object(body))
        } catch {
            throw LiveError.from(error)
        }
    }
}

enum LiveIdempotency {
    /// Fresh key per lifecycle call, like CallIdempotency: a retry after a
    /// dropped response replays instead of acting twice.
    static func key() -> String {
        "live-\(UUID().uuidString.lowercased())"
    }
}
