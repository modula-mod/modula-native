import Foundation

// P4 — Broadcast channels repository. Reads are publicly readable like the
// home feed, so they go through client.json; follow / post / react / vote
// mutate per-account state and need a Greenfield session (authenticatedJSON).
// Contract verified against sibling server PR #360 (migration 143, head
// 4b0270ad) — see ChannelModels.swift. Key points: messages live under
// /messages (not /posts); media is one inline object with an https URL (not
// attachment ids); a poll is attached to a message in a second call; reacting
// is a single POST /react with { type } or { type: null } over the shared
// reaction set; the server returns the full updated message DTO for react.

/// One media attachment for a channel message, as the server expects it:
/// a stored https URL plus its mime type, with a duration in whole seconds
/// for voice notes (required) and video (optional); photos carry none.
struct ChannelMediaUpload: Hashable, Sendable {
    let url: String
    let mimeType: String
    let durationSeconds: Int?
}

protocol ChannelsRepository: Sendable {
    func listChannels() async throws -> [BroadcastChannel]
    func channel(id: String) async throws -> BroadcastChannel
    func createChannel(title: String, description: String?) async throws -> BroadcastChannel
    func follow(channelID: String) async throws -> Bool
    func unfollow(channelID: String) async throws -> Bool
    func posts(channelID: String, cursor: String?) async throws -> ChannelPostsPage
    func postAnnouncement(
        channelID: String,
        text: String?,
        kind: ChannelPostKind,
        media: ChannelMediaUpload?,
        poll: ChannelPollDraft?
    ) async throws -> ChannelPost
    /// Sets the viewer's reaction (`nil` clears it). The server toggles the
    /// same type off and returns the full updated message, so the caller
    /// applies the returned post's reactions as the source of truth.
    func setReaction(channelID: String, postID: String, type: String?) async throws -> ChannelPost
    func vote(channelID: String, postID: String, optionID: String) async throws -> SocialPostPoll
    /// Uploads and returns the file's stored https URL (what the server
    /// wants in `media.url`), not the attachment id.
    func uploadMediaURL(data: Data, kind: CreationMedia.Kind, mimeType: String, filename: String) async throws -> String
    func uploadMediaFileURL(url: URL, kind: CreationMedia.Kind, mimeType: String, filename: String, byteCount: Int, duration: TimeInterval?) async throws -> String
}

actor GreenfieldChannelsRepository: ChannelsRepository {
    private let client: GreenfieldClient
    private let uploader: GreenfieldMediaUploader

    init(client: GreenfieldClient) {
        self.client = client
        self.uploader = GreenfieldMediaUploader(client: client)
    }

    func listChannels() async throws -> [BroadcastChannel] {
        let value = try await client.json("GET", path: "/v1/channels")
        let items = value["items"]?.array ?? value["channels"]?.array ?? value.array ?? []
        return items.compactMap(BroadcastChannel.init(json:))
    }

    func channel(id: String) async throws -> BroadcastChannel {
        let value = try await client.json("GET", path: "/v1/channels/\(Self.pathEscaped(id))")
        guard let channel = BroadcastChannel(json: value["channel"] ?? value) else {
            throw APIError.invalidResponse
        }
        return channel
    }

    func createChannel(title: String, description: String?) async throws -> BroadcastChannel {
        var body: [String: JSONValue] = ["title": .string(title)]
        if let description, !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body["description"] = .string(description)
        }
        let value = try await client.authenticatedJSON("POST", path: "/v1/channels", body: .object(body))
        guard let channel = BroadcastChannel(json: value["channel"] ?? value) else {
            throw APIError.invalidResponse
        }
        return channel
    }

    func follow(channelID: String) async throws -> Bool {
        let value = try await client.authenticatedJSON(
            "POST",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/follow",
            body: .object([:])
        )
        return value["followed"]?.bool ?? value["following"]?.bool ?? value["isFollowing"]?.bool ?? true
    }

    func unfollow(channelID: String) async throws -> Bool {
        let value = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/follow",
            body: nil
        )
        return value["followed"]?.bool ?? value["following"]?.bool ?? value["isFollowing"]?.bool ?? false
    }

    func posts(channelID: String, cursor: String?) async throws -> ChannelPostsPage {
        var path = "/v1/channels/\(Self.pathEscaped(channelID))/messages?limit=20"
        if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "&cursor=\(encoded)"
        }
        let value = try await client.json("GET", path: path)
        let items = value["items"]?.array ?? value["posts"]?.array ?? value.array ?? []
        return ChannelPostsPage(
            items: items.compactMap { ChannelPost(json: $0, channelID: channelID) },
            nextCursor: value["nextCursor"]?.string ?? value["next_cursor"]?.string
        )
    }

    func postAnnouncement(
        channelID: String,
        text: String?,
        kind: ChannelPostKind,
        media: ChannelMediaUpload?,
        poll: ChannelPollDraft?
    ) async throws -> ChannelPost {
        // A poll rides on a text message carrying the question; the poll is
        // attached afterwards (POST /messages/:id/poll). Text messages carry
        // text only, media messages carry exactly one media object.
        var body: [String: JSONValue] = ["kind": .string(kind.serverValue)]
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body["text"] = .string(text)
        }
        if let media {
            var mediaObject: [String: JSONValue] = [
                "kind": .string(kind.serverValue),
                "url": .string(media.url),
                "mimeType": .string(media.mimeType),
            ]
            if let durationSeconds = media.durationSeconds {
                mediaObject["durationSeconds"] = .number(Double(durationSeconds))
            }
            body["media"] = .object(mediaObject)
        }
        let value = try await client.authenticatedJSON(
            "POST",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/messages",
            body: .object(body)
        )
        guard var post = ChannelPost(json: value, channelID: channelID) else {
            throw APIError.invalidResponse
        }
        if let poll {
            let pollValue = try await client.authenticatedJSON(
                "POST",
                path: "/v1/channels/\(Self.pathEscaped(channelID))/messages/\(Self.pathEscaped(post.id))/poll",
                body: .object([
                    "question": .string(poll.trimmedQuestion),
                    "options": .array(poll.trimmedOptions.map(JSONValue.string)),
                    "closesAt": .string(Self.isoString(poll.closesAt)),
                ])
            )
            guard let attached = SocialPostPoll(json: pollValue) else {
                throw APIError.invalidResponse
            }
            post.poll = attached
            post.kind = .poll
        }
        return post
    }

    func setReaction(channelID: String, postID: String, type: String?) async throws -> ChannelPost {
        let body: [String: JSONValue] = ["type": type.map(JSONValue.string) ?? .null]
        let value = try await client.authenticatedJSON(
            "POST",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/messages/\(Self.pathEscaped(postID))/react",
            body: .object(body)
        )
        guard let post = ChannelPost(json: value, channelID: channelID) else {
            throw APIError.invalidResponse
        }
        return post
    }

    func vote(channelID: String, postID: String, optionID: String) async throws -> SocialPostPoll {
        let value = try await client.authenticatedJSON(
            "POST",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/messages/\(Self.pathEscaped(postID))/poll/vote",
            body: .object(["optionId": .string(optionID)])
        )
        let pollJSON = value["poll"] ?? value
        guard let poll = SocialPostPoll(json: pollJSON) else {
            throw APIError.invalidResponse
        }
        return poll
    }

    func uploadMediaURL(data: Data, kind: CreationMedia.Kind, mimeType: String, filename: String) async throws -> String {
        let prepared = PreparedMedia(
            id: UUID().uuidString,
            kind: kind,
            data: data,
            mimeType: mimeType,
            filename: filename,
            altText: ""
        )
        let uploaded = try await uploader.upload(prepared, progress: { _ in }, sessionCreated: { _, _ in })
        guard let url = uploaded.url else { throw APIError.invalidResponse }
        return url.absoluteString
    }

    func uploadMediaFileURL(url: URL, kind: CreationMedia.Kind, mimeType: String, filename: String, byteCount: Int, duration: TimeInterval?) async throws -> String {
        let prepared = PreparedMedia(
            id: UUID().uuidString,
            kind: kind,
            fileURL: url,
            mimeType: mimeType,
            filename: filename,
            altText: "",
            byteCount: byteCount,
            checksum: nil,
            width: nil,
            height: nil,
            duration: duration,
            pageCount: nil
        )
        let uploaded = try await uploader.upload(prepared, progress: { _ in }, sessionCreated: { _, _ in })
        guard let url = uploaded.url else { throw APIError.invalidResponse }
        return url.absoluteString
    }

    nonisolated private static func pathEscaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    nonisolated private static func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
