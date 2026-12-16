import Foundation

/// Thoughts domain: one short-lived thought per identity, separate
/// from Focus/presence and from Stories.
///
/// Server contract: draft PR #559 in modula-mod/modula-latest
/// (branch feat/thought-domain-1216, head
/// 7ed7a3e31b144f71036156c717dc23753af1f911, read read-only on
/// 2026-12-16). That server work is PR-only, server merging is held,
/// and its migration is provisional, so nothing here is live. The
/// native surface is therefore capability-gated and completely
/// invisible until `GET /v1/thoughts/capabilities` succeeds with the
/// exact shape below; any failure, including a route that does not
/// exist yet, fails closed.
///
/// Contract (packages/api-contracts/src/thoughts.ts and
/// register-thoughts-routes.ts in that PR):
/// - `GET /v1/thoughts/capabilities` → version 1, enabled, text and
///   emoji caps, durations, audiences, server-owned feeling ids, and
///   gif/reactions/replies/music flags. Music is disabled and has no
///   field in any write or read shape, so this client can build no
///   music request and the UI shows no music at all.
/// - `GET /v1/me/thought` → `{thought}` where thought may be null.
/// - `PUT /v1/me/thought` creates or replaces; audience is required.
/// - `PATCH /v1/me/thought` edits in place with `thoughtId` and
///   `expectedVersion`; explicit null clears a content field and
///   expiry moves only when a duration is sent.
/// - `DELETE /v1/me/thought` → `{ok: true}`, idempotent.
/// - `GET /v1/thoughts?actorIds=` (up to 50, optional auth) and
///   `GET /v1/thoughts/rail?limit=` → `{items}`; expired, deleted or
///   invisible thoughts are simply absent.
/// - `PUT`/`DELETE /v1/thoughts/:thoughtId/reaction`, owner-only
///   `GET /v1/thoughts/:thoughtId/reactions` → `{items, summary}`.
/// - `POST /v1/thoughts/:thoughtId/replies` `{text, idempotencyKey}`
///   sends a real direct message and refuses an encrypted
///   conversation with CONVERSATION_ENCRYPTED.

// MARK: - Audiences

enum ThoughtAudience: String, CaseIterable, Equatable, Hashable, Sendable, Identifiable {
    case `public`, followers, close, `private`

    var id: String { rawValue }

    var title: String {
        switch self {
        case .public: "Everyone"
        case .followers: "Followers"
        case .close: "Close Friends"
        case .private: "Only me"
        }
    }

    var detail: String {
        switch self {
        case .public: "Anyone who can see your identity"
        case .followers: "People who follow you"
        case .close: "Your Close Friends list"
        case .private: "Nobody else"
        }
    }

    var symbol: String {
        switch self {
        case .public: "globe"
        case .followers: "person.2"
        case .close: "star"
        case .private: "lock"
        }
    }
}

// MARK: - Capabilities

struct ThoughtCapabilities: Equatable, Sendable {
    var textMaxGraphemes: Int
    var emojiMax: Int
    var durationsSeconds: [Int]
    var defaultDurationSeconds: Int
    var audiences: [ThoughtAudience]
    /// Server-owned ids, in server order. The client never invents a
    /// feeling; it only labels the ids the server advertised.
    var feelingIds: [String]
    var gifEnabled: Bool
    var reactionsEnabled: Bool
    var repliesEnabled: Bool
    /// Recorded for honesty only. The contract has no music field,
    /// so there is no music UI in this slice whatever this says.
    var musicEnabled: Bool

    /// Strict parse: anything missing, mistyped or from another
    /// contract version returns nil and the whole surface stays
    /// invisible. A GIF provider other than the contracted one
    /// disables GIFs rather than guessing at another pipeline.
    static func from(_ value: JSONValue) -> ThoughtCapabilities? {
        guard value["version"]?.int == 1,
              value["enabled"]?.bool == true,
              let textMax = value["textMaxGraphemes"]?.int, textMax > 0,
              let emojiMax = value["emojiMax"]?.int, emojiMax >= 0,
              let defaultDuration = value["defaultDurationSeconds"]?.int,
              let gifFlag = value["gif"]?["enabled"]?.bool,
              let reactions = value["reactions"]?["enabled"]?.bool,
              let replies = value["replies"]?["enabled"]?.bool,
              let music = value["music"]?["enabled"]?.bool else { return nil }
        let durations = (value["durationsSeconds"]?.array ?? []).compactMap(\.int).filter { $0 > 0 }
        let audiences = (value["audiences"]?.array ?? [])
            .compactMap(\.string)
            .compactMap { ThoughtAudience(rawValue: $0) }
        let feelings = (value["feelingIds"]?.array ?? []).compactMap(\.string).filter { !$0.isEmpty }
        guard !durations.isEmpty, durations.contains(defaultDuration),
              !audiences.isEmpty, !feelings.isEmpty else { return nil }
        return ThoughtCapabilities(
            textMaxGraphemes: textMax,
            emojiMax: emojiMax,
            durationsSeconds: durations,
            defaultDurationSeconds: defaultDuration,
            audiences: audiences,
            feelingIds: feelings,
            gifEnabled: gifFlag && value["gif"]?["provider"]?.string == "giphy",
            reactionsEnabled: reactions,
            repliesEnabled: replies,
            musicEnabled: music
        )
    }
}

/// en-GB labels for the server's feeling ids. An id this build does
/// not know is shown as the server named it, never dropped and never
/// relabelled as something else.
enum ThoughtFeelingLabel {
    static func title(for id: String) -> String {
        switch id {
        case "calm": "Calm"
        case "happy": "Happy"
        case "grateful": "Grateful"
        case "excited": "Excited"
        case "hopeful": "Hopeful"
        case "focused": "Focused"
        case "creative": "Creative"
        case "playful": "Playful"
        case "thoughtful": "Thoughtful"
        case "quiet": "Quiet"
        case "tired": "Tired"
        case "celebrating": "Celebrating"
        default:
            id.replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")
                .capitalized
        }
    }
}

enum ThoughtDurationLabel {
    static func title(seconds: Int) -> String {
        switch seconds {
        case 14_400: return "4 hours"
        case 86_400: return "24 hours"
        case 259_200: return "3 days"
        default:
            if seconds % 86_400 == 0 { return "\(seconds / 86_400) days" }
            if seconds % 3_600 == 0 { return "\(seconds / 3_600) hours" }
            return "\(max(1, seconds / 60)) minutes"
        }
    }
}

// MARK: - DTOs (field-for-field with api-contracts thoughts.ts)

struct ThoughtGifDto: Equatable, Hashable, Sendable {
    var id: String
    var url: String
    var previewUrl: String?
    var width: Int?
    var height: Int?
    var title: String?

    var displayURL: URL? { URL(string: previewUrl ?? url) }

    static func from(_ value: JSONValue) -> ThoughtGifDto? {
        guard value["provider"]?.string == "giphy",
              let id = value["id"]?.string, !id.isEmpty,
              let url = value["url"]?.string, !url.isEmpty else { return nil }
        return ThoughtGifDto(
            id: id, url: url,
            previewUrl: value["previewUrl"]?.string,
            width: value["width"]?.int,
            height: value["height"]?.int,
            title: value["title"]?.string
        )
    }

    var jsonValue: JSONValue {
        var body: [String: JSONValue] = [
            "provider": .string("giphy"),
            "id": .string(id),
            "url": .string(url),
        ]
        body["previewUrl"] = previewUrl.map(JSONValue.string) ?? .null
        body["width"] = width.map { .number(Double($0)) } ?? .null
        body["height"] = height.map { .number(Double($0)) } ?? .null
        body["title"] = title.map(JSONValue.string) ?? .null
        return .object(body)
    }
}

struct ThoughtOwnerDto: Equatable, Hashable, Sendable {
    var actorId: String
    var profileId: String
    var handle: String
    var displayName: String
    var avatarUrl: String?

    static func from(_ value: JSONValue) -> ThoughtOwnerDto? {
        guard let actorId = value["actorId"]?.string, !actorId.isEmpty,
              let handle = value["handle"]?.string else { return nil }
        return ThoughtOwnerDto(
            actorId: actorId,
            profileId: value["profileId"]?.string ?? "",
            handle: handle,
            displayName: value["displayName"]?.string ?? handle,
            avatarUrl: value["avatarUrl"]?.string
        )
    }
}

struct ThoughtDto: Equatable, Hashable, Sendable, Identifiable {
    var thoughtId: String
    var owner: ThoughtOwnerDto
    var text: String?
    var feelingId: String?
    var emojis: [String]
    var gif: ThoughtGifDto?
    var audience: ThoughtAudience
    var createdAt: String
    var editedAt: String?
    var expiresAt: String
    var version: Int
    var isOwner: Bool
    var viewerReaction: String?
    /// Owner-only on the server; every other viewer receives null.
    var reactionCount: Int?

    var id: String { thoughtId }
    var expiryDate: Date? { ModulaISODate.parse(expiresAt) }

    /// No stale-thought leakage on the client either: a thought the
    /// clock has passed is absent, even if it was loaded while live.
    func isLive(at date: Date = Date()) -> Bool {
        guard let expiryDate else { return false }
        return expiryDate > date
    }

    static func from(_ value: JSONValue) -> ThoughtDto? {
        guard let thoughtId = value["thoughtId"]?.string, !thoughtId.isEmpty,
              let ownerValue = value["owner"], let owner = ThoughtOwnerDto.from(ownerValue),
              let audienceRaw = value["audience"]?.string,
              let audience = ThoughtAudience(rawValue: audienceRaw),
              let expiresAt = value["expiresAt"]?.string,
              ModulaISODate.parse(expiresAt) != nil,
              let version = value["version"]?.int else { return nil }
        return ThoughtDto(
            thoughtId: thoughtId,
            owner: owner,
            text: value["text"]?.string,
            feelingId: value["feelingId"]?.string,
            emojis: (value["emojis"]?.array ?? []).compactMap(\.string),
            gif: value["gif"].flatMap(ThoughtGifDto.from),
            audience: audience,
            createdAt: value["createdAt"]?.string ?? "",
            editedAt: value["editedAt"]?.string,
            expiresAt: expiresAt,
            version: version,
            isOwner: value["isOwner"]?.bool ?? false,
            viewerReaction: value["viewerReaction"]?.string,
            reactionCount: value["reactionCount"]?.int
        )
    }
}

struct ThoughtReactionDto: Equatable, Hashable, Sendable, Identifiable {
    var actorId: String
    var handle: String
    var displayName: String
    var avatarUrl: String?
    var emoji: String
    var reactedAt: String

    var id: String { actorId }

    static func from(_ value: JSONValue) -> ThoughtReactionDto? {
        guard let actorId = value["actorId"]?.string, !actorId.isEmpty,
              let emoji = value["emoji"]?.string, !emoji.isEmpty else { return nil }
        let handle = value["handle"]?.string ?? ""
        return ThoughtReactionDto(
            actorId: actorId,
            handle: handle,
            displayName: value["displayName"]?.string ?? handle,
            avatarUrl: value["avatarUrl"]?.string,
            emoji: emoji,
            reactedAt: value["reactedAt"]?.string ?? ""
        )
    }
}

struct ThoughtReactionSummary: Equatable, Hashable, Sendable, Identifiable {
    var emoji: String
    var count: Int
    var id: String { emoji }
}

struct ThoughtReactions: Equatable, Sendable {
    var items: [ThoughtReactionDto]
    var summary: [ThoughtReactionSummary]

    static func from(_ value: JSONValue) -> ThoughtReactions {
        ThoughtReactions(
            items: (value["items"]?.array ?? []).compactMap(ThoughtReactionDto.from),
            summary: (value["summary"]?.array ?? []).compactMap { entry in
                guard let emoji = entry["emoji"]?.string,
                      let count = entry["count"]?.int else { return nil }
                return ThoughtReactionSummary(emoji: emoji, count: count)
            }
        )
    }
}

struct ThoughtReplyResult: Equatable, Sendable {
    var conversationId: String
    var messageId: String
    var created: Bool
    var conversationCreated: Bool

    static func from(_ value: JSONValue) -> ThoughtReplyResult? {
        guard let conversationId = value["conversationId"]?.string,
              let messageId = value["messageId"]?.string else { return nil }
        return ThoughtReplyResult(
            conversationId: conversationId,
            messageId: messageId,
            created: value["created"]?.bool ?? false,
            conversationCreated: value["conversationCreated"]?.bool ?? false
        )
    }
}

// MARK: - Request bodies (the fence — pure and testable)

/// What the composer can ask for. There is no music, no owner and no
/// expiry instant in this type: the actor comes from the session and
/// the server turns a duration into an expiry. Audience is not
/// optional, so no call site can publish by forgetting to choose.
struct ThoughtWriteInput: Equatable, Sendable {
    var text: String?
    var feelingId: String?
    var emojis: [String]
    var gif: ThoughtGifDto?
    var audience: ThoughtAudience
    /// Nil on create means the server default; nil on edit means the
    /// current expiry stays exactly where it is.
    var durationSeconds: Int?
}

enum ThoughtRequestBodies {
    private static func content(_ input: ThoughtWriteInput) -> [String: JSONValue] {
        var body: [String: JSONValue] = [
            "text": input.text.map(JSONValue.string) ?? .null,
            "feelingId": input.feelingId.map(JSONValue.string) ?? .null,
            "emojis": .array(input.emojis.map(JSONValue.string)),
            "gif": input.gif?.jsonValue ?? .null,
            "audience": .string(input.audience.rawValue),
        ]
        if let duration = input.durationSeconds {
            body["durationSeconds"] = .number(Double(duration))
        }
        return body
    }

    static func put(_ input: ThoughtWriteInput) -> JSONValue {
        .object(content(input))
    }

    /// The composer always shows the whole thought, so an edit sends
    /// every content field explicitly: a cleared field is null, never
    /// an omission the server would read as "keep it".
    static func patch(thoughtId: String, expectedVersion: Int, input: ThoughtWriteInput) -> JSONValue {
        var body = content(input)
        body["thoughtId"] = .string(thoughtId)
        body["expectedVersion"] = .number(Double(expectedVersion))
        return .object(body)
    }

    static func reaction(emoji: String) -> JSONValue {
        .object(["emoji": .string(emoji)])
    }

    static func reply(text: String, idempotencyKey: String) -> JSONValue {
        .object(["text": .string(text), "idempotencyKey": .string(idempotencyKey)])
    }
}

/// Honest copy for the refusals this domain can actually return.
/// A thought that is expired, deleted or not visible is NOT_FOUND
/// on purpose, and the copy never says which.
enum ThoughtErrorCopy {
    static func message(for error: Error) -> String {
        if case APIError.rejected(_, let code) = error {
            switch code {
            case "CONVERSATION_ENCRYPTED":
                return "Your chat with this person is encrypted, so a thought reply can’t be sent from here. Open the chat to message them."
            case "CONFLICT":
                return "This thought changed somewhere else. Close this and open it again before saving."
            case "NOT_FOUND":
                return "This thought isn’t available any more."
            case "CAPABILITY_DISABLED":
                return "Thoughts aren’t switched on for this server yet."
            case "VALIDATION_FAILED":
                return "That thought couldn’t be saved as written. Check the text, emoji and GIF, then try again."
            default:
                break
            }
        }
        if let apiError = error as? APIError { return apiError.userFacingMessage }
        return "Something went wrong. Try again."
    }
}

// MARK: - Endpoints

extension GreenfieldClient {
    private static func thoughtPathComponent(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? raw
    }

    /// The gate for the whole surface. Optional auth on the server,
    /// so a restored session is used when there is one. Throws on
    /// any failure or unrecognised shape; callers stay invisible.
    func thoughtCapabilities() async throws -> ThoughtCapabilities {
        let value = try await json("GET", path: "/v1/thoughts/capabilities")
        guard let capabilities = ThoughtCapabilities.from(value) else {
            throw APIError.invalidResponse
        }
        return capabilities
    }

    func myThought() async throws -> ThoughtDto? {
        let value = try await authenticatedJSON("GET", path: "/v1/me/thought")
        guard let thoughtValue = value["thought"] else { throw APIError.invalidResponse }
        if thoughtValue == .null { return nil }
        guard let thought = ThoughtDto.from(thoughtValue) else { throw APIError.invalidResponse }
        return thought.isLive() ? thought : nil
    }

    /// Visible live thoughts for up to 50 actors, in requested order.
    /// Invisible and expired thoughts are absent from the response.
    func thoughts(actorIds: [String]) async throws -> [ThoughtDto] {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let ids = actorIds.prefix(50)
            .map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }
            .joined(separator: ",")
        let value = try await json("GET", path: "/v1/thoughts?actorIds=\(ids)")
        return (value["items"]?.array ?? []).compactMap(ThoughtDto.from).filter { $0.isLive() }
    }

    /// Own plus followed, visible only, newest first. No Home or chat
    /// surface reads this yet; the call exists so that slice starts
    /// from the contracted shape rather than a guess.
    func thoughtRail(limit: Int = 50) async throws -> [ThoughtDto] {
        let value = try await authenticatedJSON("GET", path: "/v1/thoughts/rail?limit=\(min(max(limit, 1), 50))")
        return (value["items"]?.array ?? []).compactMap(ThoughtDto.from).filter { $0.isLive() }
    }

    func putThought(_ input: ThoughtWriteInput) async throws -> ThoughtDto {
        let value = try await authenticatedJSON("PUT", path: "/v1/me/thought", body: ThoughtRequestBodies.put(input))
        guard let thoughtValue = value["thought"], let thought = ThoughtDto.from(thoughtValue) else {
            throw APIError.invalidResponse
        }
        return thought
    }

    func patchThought(thoughtId: String, expectedVersion: Int, input: ThoughtWriteInput) async throws -> ThoughtDto {
        let value = try await authenticatedJSON(
            "PATCH", path: "/v1/me/thought",
            body: ThoughtRequestBodies.patch(thoughtId: thoughtId, expectedVersion: expectedVersion, input: input)
        )
        guard let thoughtValue = value["thought"], let thought = ThoughtDto.from(thoughtValue) else {
            throw APIError.invalidResponse
        }
        return thought
    }

    func deleteThought() async throws {
        let _: JSONValue = try await authenticatedJSON("DELETE", path: "/v1/me/thought")
    }

    func reactToThought(thoughtId: String, emoji: String) async throws {
        let _: JSONValue = try await authenticatedJSON(
            "PUT", path: "/v1/thoughts/\(Self.thoughtPathComponent(thoughtId))/reaction",
            body: ThoughtRequestBodies.reaction(emoji: emoji)
        )
    }

    func removeThoughtReaction(thoughtId: String) async throws {
        let _: JSONValue = try await authenticatedJSON(
            "DELETE", path: "/v1/thoughts/\(Self.thoughtPathComponent(thoughtId))/reaction"
        )
    }

    /// Owner-only on the server.
    func thoughtReactions(thoughtId: String) async throws -> ThoughtReactions {
        let value = try await authenticatedJSON(
            "GET", path: "/v1/thoughts/\(Self.thoughtPathComponent(thoughtId))/reactions"
        )
        return ThoughtReactions.from(value)
    }

    /// A real direct message. The caller generates one idempotency
    /// key per reply intent and reuses it across retries of that
    /// exact text, so a retry never sends the message twice.
    func replyToThought(thoughtId: String, text: String, idempotencyKey: String) async throws -> ThoughtReplyResult {
        let value = try await authenticatedJSON(
            "POST", path: "/v1/thoughts/\(Self.thoughtPathComponent(thoughtId))/replies",
            body: ThoughtRequestBodies.reply(text: text, idempotencyKey: idempotencyKey)
        )
        guard let result = ThoughtReplyResult.from(value) else { throw APIError.invalidResponse }
        return result
    }
}
