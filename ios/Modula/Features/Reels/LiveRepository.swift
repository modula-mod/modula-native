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
        static func followProfile(_ actorId: String) -> String { "/v1/profiles/\(escape(actorId))/follow" }

        static func list(cursor: String?, limit: Int = 30) -> String {
            var items = [URLQueryItem(name: "limit", value: String(limit))]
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

    /// A 404 (routes not deployed yet) or 503 (capability off) both mean the
    /// feature is unavailable; the UI hides Live instead of erroring.
    func capabilities() async -> LiveCapabilities {
        do {
            let value: JSONValue = try await client.authenticatedJSON("GET", path: Paths.capabilities)
            let capabilities = LivePayloadDecoder.capabilities(from: value)
            if let url = capabilities.liveKitURL { cachedLiveKitURL = url }
            return capabilities
        } catch {
            return .disabled
        }
    }

    // MARK: - Lifecycle

    func createStream(title: String, scheduledFor: Date? = nil, dateOfBirth: Date? = nil) async throws -> LiveStream {
        var body: [String: JSONValue] = ["title": .string(title)]
        if let scheduledFor {
            body["scheduledFor"] = .string(ISO8601DateFormatter().string(from: scheduledFor))
        }
        // Self-declared birthdate at first go-live (DESIGN.md §3, v1 option a).
        // Sent only when the host confirms it in the setup sheet; the server
        // stores it and enforces 18+ on the honour system until verified age
        // is a launch decision.
        if let dateOfBirth {
            body["dateOfBirth"] = .string(LivePayloadDecoder.birthdateString(from: dateOfBirth))
        }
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

    func listStreams(cursor: String? = nil) async throws -> (streams: [LiveStream], nextCursor: String?) {
        do {
            let value: JSONValue = try await client.json("GET", path: Paths.list(cursor: cursor))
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

    func goLive(id: String) async throws -> LiveStream {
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

    func muteViewer(id: String, actorId: String, durationSeconds: Int = 600) async throws {
        do {
            let _: JSONValue = try await client.authenticatedJSON(
                "POST", path: Paths.mute(id),
                body: .object(["actorId": .string(actorId), "durationSeconds": .number(Double(durationSeconds))])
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

    /// Reports the stream through the app-wide moderation route. The server
    /// maps targetType "live_stream" onto the moderation repository
    /// (DESIGN.md §5); a dedicated live report route can replace this later
    /// without changing the viewer UI.
    func reportStream(id: String, category: String, details: String? = nil) async throws {
        var body: [String: JSONValue] = [
            "targetType": .string("live_stream"),
            "targetId": .string(id),
            "category": .string(category),
        ]
        if let details { body["details"] = .string(details) }
        do {
            let _: JSONValue = try await client.authenticatedJSON("POST", path: "/v1/reports", body: .object(body))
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
