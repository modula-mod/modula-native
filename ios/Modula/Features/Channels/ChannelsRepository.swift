import Foundation

// P4 — Broadcast channels repository. Reads are publicly readable like the
// home feed, so they go through client.json; follow / post / react / vote
// mutate per-account state and need a Greenfield session (authenticatedJSON).
// See ChannelModels.swift for the assumed server contract.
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
        mediaIDs: [String],
        poll: ChannelPollDraft?
    ) async throws -> ChannelPost
    func react(channelID: String, postID: String, type: String) async throws -> [ChannelReactionCount]
    func unreact(channelID: String, postID: String) async throws -> [ChannelReactionCount]
    func vote(channelID: String, postID: String, optionID: String) async throws -> SocialPostPoll
    func uploadMedia(data: Data, kind: CreationMedia.Kind, mimeType: String, filename: String) async throws -> String
    func uploadMediaFile(url: URL, kind: CreationMedia.Kind, mimeType: String, filename: String, byteCount: Int, duration: TimeInterval?) async throws -> String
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
        let items = value["channels"]?.array ?? value["items"]?.array ?? value.array ?? []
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
        return value["following"]?.bool ?? value["isFollowing"]?.bool ?? true
    }

    func unfollow(channelID: String) async throws -> Bool {
        let value = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/follow",
            body: nil
        )
        return value["following"]?.bool ?? value["isFollowing"]?.bool ?? false
    }

    func posts(channelID: String, cursor: String?) async throws -> ChannelPostsPage {
        var path = "/v1/channels/\(Self.pathEscaped(channelID))/posts?limit=20"
        if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "&cursor=\(encoded)"
        }
        let value = try await client.json("GET", path: path)
        let items = value["posts"]?.array ?? value["items"]?.array ?? value.array ?? []
        return ChannelPostsPage(
            items: items.compactMap { ChannelPost(json: $0, channelID: channelID) },
            nextCursor: value["nextCursor"]?.string ?? value["next_cursor"]?.string
        )
    }

    func postAnnouncement(
        channelID: String,
        text: String?,
        kind: ChannelPostKind,
        mediaIDs: [String],
        poll: ChannelPollDraft?
    ) async throws -> ChannelPost {
        var body: [String: JSONValue] = ["kind": .string(kind.serverValue)]
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body["text"] = .string(text)
        }
        if !mediaIDs.isEmpty {
            body["mediaIds"] = .array(mediaIDs.map(JSONValue.string))
        }
        if let poll {
            body["poll"] = .object([
                "question": .string(poll.trimmedQuestion),
                "options": .array(poll.trimmedOptions.map(JSONValue.string)),
                "closesAt": .string(Self.isoString(poll.closesAt)),
            ])
        }
        let value = try await client.authenticatedJSON(
            "POST",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/posts",
            body: .object(body)
        )
        guard let post = ChannelPost(json: value["post"] ?? value, channelID: channelID) else {
            throw APIError.invalidResponse
        }
        return post
    }

    func react(channelID: String, postID: String, type: String) async throws -> [ChannelReactionCount] {
        let value = try await client.authenticatedJSON(
            "PUT",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/posts/\(Self.pathEscaped(postID))/reaction",
            body: .object(["type": .string(type)])
        )
        return ChannelPost.reactionCounts(
            from: value["reactions"],
            viewerReaction: value["viewerReaction"]?.string
        )
    }

    func unreact(channelID: String, postID: String) async throws -> [ChannelReactionCount] {
        let value = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/posts/\(Self.pathEscaped(postID))/reaction",
            body: nil
        )
        return ChannelPost.reactionCounts(
            from: value["reactions"],
            viewerReaction: value["viewerReaction"]?.string
        )
    }

    func vote(channelID: String, postID: String, optionID: String) async throws -> SocialPostPoll {
        let value = try await client.authenticatedJSON(
            "POST",
            path: "/v1/channels/\(Self.pathEscaped(channelID))/posts/\(Self.pathEscaped(postID))/poll/vote",
            body: .object(["optionId": .string(optionID)])
        )
        let pollJSON = value["poll"] ?? value
        guard let poll = SocialPostPoll(json: pollJSON) else {
            throw APIError.invalidResponse
        }
        return poll
    }

    func uploadMedia(data: Data, kind: CreationMedia.Kind, mimeType: String, filename: String) async throws -> String {
        let prepared = PreparedMedia(
            id: UUID().uuidString,
            kind: kind,
            data: data,
            mimeType: mimeType,
            filename: filename,
            altText: ""
        )
        let uploaded = try await uploader.upload(prepared, progress: { _ in }, sessionCreated: { _, _ in })
        return uploaded.remoteID
    }

    func uploadMediaFile(url: URL, kind: CreationMedia.Kind, mimeType: String, filename: String, byteCount: Int, duration: TimeInterval?) async throws -> String {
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
        return uploaded.remoteID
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
