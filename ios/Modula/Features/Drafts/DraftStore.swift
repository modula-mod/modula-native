import Foundation
import Observation
import UserNotifications

struct DraftPublishOutcome: Sendable {
    let draft: GreenfieldPostDraft
    let postID: String
}

/// Result of an atomic send/publish-from-draft attempt (DESIGN.md §1.3).
/// `.notApplicable` means the draft has no server-side send path (sync
/// off, send-as external mail, or no such draft) and the caller falls
/// back to the direct composer path; `.failed` means the atomic path was
/// attempted and failed — the caller must NOT fall back, or a send whose
/// response was lost could duplicate.
enum DraftAtomicSendOutcome: Sendable {
    case sent(String)
    case notApplicable
    case failed
}

actor GreenfieldDraftRepository {
    private let client: GreenfieldClient

    init(client: GreenfieldClient) { self.client = client }

    func allDrafts(expectedAccountID: String? = nil) async throws -> [GreenfieldPostDraft] {
        let binding = try await client.accountBinding(expectedAccountID: expectedAccountID)
        var result: [GreenfieldPostDraft] = []
        var cursor: String?
        repeat {
            var components = URLComponents()
            components.queryItems = [URLQueryItem(name: "limit", value: "50"), URLQueryItem(name: "cursor", value: cursor)]
                .filter { $0.value != nil }
            let path = "/v1/me/drafts?\(components.percentEncodedQuery ?? "limit=50")"
            let value = try await client.authenticatedJSON("GET", path: path, expectedAccount: binding)
            result.append(contentsOf: try (value["items"]?.array ?? []).map(Self.decode))
            cursor = value["nextCursor"]?.string
        } while cursor != nil
        return result
    }

    func draft(id: String, expectedAccountID: String? = nil) async throws -> GreenfieldPostDraft {
        let binding = try await client.accountBinding(expectedAccountID: expectedAccountID)
        let value = try await client.authenticatedJSON("GET", path: Self.path(id), expectedAccount: binding)
        return try Self.decode(value["draft"] ?? value)
    }

    func create(_ draft: PostDraft, expectedAccountID: String? = nil) async throws -> GreenfieldPostDraft {
        let binding = try await client.accountBinding(expectedAccountID: expectedAccountID)
        let value = try await client.authenticatedJSON("POST", path: "/v1/me/drafts", body: Self.body(draft, creating: true), expectedAccount: binding)
        return try Self.decode(value["draft"] ?? value)
    }

    func update(_ draft: PostDraft, expectedAccountID: String? = nil) async throws -> GreenfieldPostDraft {
        guard let id = draft.serverID, let version = draft.serverVersion else { throw APIError.invalidResponse }
        let binding = try await client.accountBinding(expectedAccountID: expectedAccountID)
        var body = Self.bodyObject(draft)
        body["expectedVersion"] = .number(Double(version))
        let value = try await client.authenticatedJSON("PATCH", path: Self.path(id), body: .object(body), expectedAccount: binding)
        return try Self.decode(value["draft"] ?? value)
    }

    func delete(id: String, expectedVersion: Int) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE", path: "\(Self.path(id))?expectedVersion=\(expectedVersion)"
        )
    }

    func publish(id: String, expectedVersion: Int, expectedAccountID: String? = nil) async throws -> DraftPublishOutcome {
        let binding = try await client.accountBinding(expectedAccountID: expectedAccountID)
        let value = try await client.authenticatedJSON("POST", path: "\(Self.path(id))/publish", body: .object([
            "expectedVersion": .number(Double(expectedVersion)),
        ]), expectedAccount: binding)
        guard let postID = value["postId"]?.string else { throw APIError.invalidResponse }
        return DraftPublishOutcome(draft: try Self.decode(value["draft"] ?? value), postID: postID)
    }

    func post(id: String, expectedAccountID: String? = nil) async throws -> SocialPost {
        let binding = try await client.accountBinding(expectedAccountID: expectedAccountID)
        let escaped = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let value = try await client.authenticatedJSON("GET", path: "/v1/posts/\(escaped)", expectedAccount: binding)
        guard let post = SocialPayloadDecoder.post(value["post"] ?? value) else { throw APIError.invalidResponse }
        return post
    }

    nonisolated static func payload(_ draft: PostDraft) -> DraftPayloadIdentity {
        DraftPayloadIdentity(
            text: draft.text.trimmingCharacters(in: .whitespacesAndNewlines),
            feed: draft.feed,
            audience: AudienceSelection(greenfield: draft.audience).greenfieldValue,
            replyPermission: draft.replyPermission,
            content: content(draft),
            publishToATProto: draft.publishToATProto
        )
    }

    nonisolated static func payload(_ draft: GreenfieldPostDraft) -> DraftPayloadIdentity {
        DraftPayloadIdentity(
            text: draft.text,
            feed: draft.feed,
            audience: draft.audience,
            replyPermission: draft.replyPermission,
            content: draft.content,
            publishToATProto: draft.publishToATProto
        )
    }

    nonisolated private static func body(_ draft: PostDraft, creating: Bool) -> JSONValue {
        var result = bodyObject(draft)
        if creating { result["idempotencyKey"] = .string(draft.idempotencyKey) }
        return .object(result)
    }

    nonisolated static func bodyObject(_ draft: PostDraft) -> [String: JSONValue] {
        let payload = payload(draft)
        var result: [String: JSONValue] = [
            "text": .string(payload.text),
            "feed": .string(payload.feed),
            "audience": .string(payload.audience),
            "replyPermission": .string(payload.replyPermission),
            "content": .array(payload.content.map { item in
                var object: [String: JSONValue] = [
                    "type": .string(item.type), "attachmentId": .string(item.attachmentID),
                ]
                if let caption = item.caption { object["caption"] = .string(caption) }
                return .object(object)
            }),
            "publishToAtproto": .bool(payload.publishToATProto),
        ]
        // P13: `scheduledAt` is local-only: it stays on the draft on this
        // device, but it is stripped from the wire body — the server rejects
        // it as an unknown field (VALIDATION_FAILED). Scheduling sends
        // `publishAt` on POST /v1/me/scheduled-posts instead
        // (see PublishingRepository). actingActorId, location,
        // contentWarning and sensitive are local-only for the same
        // reason: the server draft contract does not carry them, and
        // this allow-list body must never gain them by accident.
        return result
    }

    nonisolated private static func content(_ draft: PostDraft) -> [GreenfieldDraftContent] {
        draft.media.compactMap { media in
            guard let attachmentID = media.remoteAttachmentID else { return nil }
            let caption = media.altText.trimmingCharacters(in: .whitespacesAndNewlines)
            return GreenfieldDraftContent(
                type: media.kind.greenfieldDraftType,
                attachmentID: attachmentID,
                caption: caption.isEmpty ? nil : String(caption.prefix(1_000))
            )
        }
    }

    nonisolated private static func decode(_ value: JSONValue) throws -> GreenfieldPostDraft {
        guard let id = value["id"]?.string, let text = value["text"]?.string,
              let feed = value["feed"]?.string, let audience = value["audience"]?.string,
              let replyPermission = value["replyPermission"]?.string,
              let state = value["state"]?.string, let version = value["version"]?.int,
              let createdAt = SocialPayloadDecoder.decodeDate(value["createdAt"]?.string),
              let updatedAt = SocialPayloadDecoder.decodeDate(value["updatedAt"]?.string) else {
            throw APIError.invalidResponse
        }
        let content = try (value["content"]?.array ?? []).map { item -> GreenfieldDraftContent in
            guard let type = item["type"]?.string, let attachmentID = item["attachmentId"]?.string else {
                throw APIError.invalidResponse
            }
            return GreenfieldDraftContent(type: type, attachmentID: attachmentID, caption: item["caption"]?.string)
        }
        return GreenfieldPostDraft(
            id: id, idempotencyKey: value["idempotencyKey"]?.string, text: text,
            feed: feed, audience: audience, replyPermission: replyPermission, content: content,
            publishToATProto: value["publishToAtproto"]?.bool ?? false, state: state,
            publishedPostID: value["publishedPostId"]?.string,
            scheduledAt: SocialPayloadDecoder.decodeDate(value["scheduledAt"]?.string),
            version: version,
            createdAt: createdAt, updatedAt: updatedAt
        )
    }

    nonisolated private static func path(_ id: String) -> String {
        let escaped = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return "/v1/me/drafts/\(escaped)"
    }
}

/// The remote surface the Drafts Sync families need (DESIGN.md §1.1/§1.2),
/// plus the attachments-service upload used by upload-then-bind (§4.2).
/// A protocol so the sync engine's isolation behaviour is testable with an
/// in-memory server; production uses `GreenfieldFamilyDraftRepository`.
protocol DraftFamilyRemote: Sendable {
    func allInMailDrafts() async throws -> [GreenfieldInMailDraft]
    func inMailDraft(id: String) async throws -> GreenfieldInMailDraft
    func createInMail(_ draft: PersistedInMailDraft) async throws -> GreenfieldInMailDraft
    func updateInMail(_ draft: PersistedInMailDraft) async throws -> GreenfieldInMailDraft
    func deleteInMail(id: String, expectedVersion: Int) async throws
    func sendInMail(id: String, expectedVersion: Int) async throws -> GreenfieldInMailDraft
    func allStoryDrafts() async throws -> [GreenfieldStoryDraft]
    func storyDraft(id: String) async throws -> GreenfieldStoryDraft
    func createStory(_ draft: StoryDraft) async throws -> GreenfieldStoryDraft
    func updateStory(_ draft: StoryDraft) async throws -> GreenfieldStoryDraft
    func deleteStory(id: String, expectedVersion: Int) async throws
    func publishStory(id: String, expectedVersion: Int) async throws -> GreenfieldStoryDraft
    func uploadAttachment(media: CreationMedia, fileURL: URL, expectedAccountID: String) async throws -> String
}

/// API client for the In-Mail and Story draft families, mirroring
/// `GreenfieldDraftRepository` (the post-draft client): same envelope,
/// same cursor pagination, same `expectedVersion` optimistic concurrency,
/// same idempotency-key create. A version mismatch surfaces as the
/// client's 409 rejection; the current server DTO is then fetched and
/// carried on the local conflict (DESIGN.md §1.4).
actor GreenfieldFamilyDraftRepository: DraftFamilyRemote {
    private let client: GreenfieldClient

    init(client: GreenfieldClient) { self.client = client }

    // MARK: In-Mail

    func allInMailDrafts() async throws -> [GreenfieldInMailDraft] {
        var result: [GreenfieldInMailDraft] = []
        var cursor: String?
        repeat {
            var components = URLComponents()
            components.queryItems = [URLQueryItem(name: "limit", value: "50"), URLQueryItem(name: "cursor", value: cursor)]
                .filter { $0.value != nil }
            let path = "/v1/me/inmail/drafts?\(components.percentEncodedQuery ?? "limit=50")"
            let value = try await client.authenticatedJSON("GET", path: path)
            result.append(contentsOf: try (value["items"]?.array ?? []).map(Self.decodeInMail))
            cursor = value["nextCursor"]?.string
        } while cursor != nil
        return result
    }

    func inMailDraft(id: String) async throws -> GreenfieldInMailDraft {
        let value = try await client.authenticatedJSON("GET", path: Self.inMailPath(id))
        return try Self.decodeInMail(value["draft"] ?? value)
    }

    func createInMail(_ draft: PersistedInMailDraft) async throws -> GreenfieldInMailDraft {
        var body = Self.inMailBodyObject(draft)
        body["idempotencyKey"] = .string(draft.idempotencyKey)
        let value = try await client.authenticatedJSON("POST", path: "/v1/me/inmail/drafts", body: .object(body))
        return try Self.decodeInMail(value["draft"] ?? value)
    }

    func updateInMail(_ draft: PersistedInMailDraft) async throws -> GreenfieldInMailDraft {
        guard let id = draft.serverID, let version = draft.serverVersion else { throw APIError.invalidResponse }
        var body = Self.inMailBodyObject(draft)
        body["expectedVersion"] = .number(Double(version))
        let value = try await client.authenticatedJSON("PATCH", path: Self.inMailPath(id), body: .object(body))
        return try Self.decodeInMail(value["draft"] ?? value)
    }

    func deleteInMail(id: String, expectedVersion: Int) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE", path: "\(Self.inMailPath(id))?expectedVersion=\(expectedVersion)"
        )
    }

    /// Atomic send-from-draft (DESIGN.md §1.3): the server hands the
    /// draft's content to the In-Mail send service and flips the draft to
    /// `sent` in one transaction — no client-side send-then-delete.
    func sendInMail(id: String, expectedVersion: Int) async throws -> GreenfieldInMailDraft {
        let value = try await client.authenticatedJSON("POST", path: "\(Self.inMailPath(id))/send", body: .object([
            "expectedVersion": .number(Double(expectedVersion)),
        ]))
        return try Self.decodeInMail(value["draft"] ?? value)
    }

    // MARK: Story

    func allStoryDrafts() async throws -> [GreenfieldStoryDraft] {
        var result: [GreenfieldStoryDraft] = []
        var cursor: String?
        repeat {
            var components = URLComponents()
            components.queryItems = [URLQueryItem(name: "limit", value: "50"), URLQueryItem(name: "cursor", value: cursor)]
                .filter { $0.value != nil }
            let path = "/v1/me/story-drafts?\(components.percentEncodedQuery ?? "limit=50")"
            let value = try await client.authenticatedJSON("GET", path: path)
            result.append(contentsOf: try (value["items"]?.array ?? []).map(Self.decodeStory))
            cursor = value["nextCursor"]?.string
        } while cursor != nil
        return result
    }

    func storyDraft(id: String) async throws -> GreenfieldStoryDraft {
        let value = try await client.authenticatedJSON("GET", path: Self.storyPath(id))
        return try Self.decodeStory(value["draft"] ?? value)
    }

    func createStory(_ draft: StoryDraft) async throws -> GreenfieldStoryDraft {
        guard var body = Self.storyBodyObject(draft) else { throw APIError.invalidResponse }
        body["idempotencyKey"] = .string(draft.idempotencyKey)
        let value = try await client.authenticatedJSON("POST", path: "/v1/me/story-drafts", body: .object(body))
        return try Self.decodeStory(value["draft"] ?? value)
    }

    func updateStory(_ draft: StoryDraft) async throws -> GreenfieldStoryDraft {
        guard let id = draft.serverID, let version = draft.serverVersion,
              var body = Self.storyBodyObject(draft) else { throw APIError.invalidResponse }
        body["expectedVersion"] = .number(Double(version))
        let value = try await client.authenticatedJSON("PATCH", path: Self.storyPath(id), body: .object(body))
        return try Self.decodeStory(value["draft"] ?? value)
    }

    func deleteStory(id: String, expectedVersion: Int) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE", path: "\(Self.storyPath(id))?expectedVersion=\(expectedVersion)"
        )
    }

    /// Atomic publish-from-draft (DESIGN.md §1.3), the post-draft publish
    /// treatment for stories.
    func publishStory(id: String, expectedVersion: Int) async throws -> GreenfieldStoryDraft {
        let value = try await client.authenticatedJSON("POST", path: "\(Self.storyPath(id))/publish", body: .object([
            "expectedVersion": .number(Double(expectedVersion)),
        ]))
        return try Self.decodeStory(value["draft"] ?? value)
    }

    // MARK: Media upload-then-bind (§4.2)

    /// Uploads local draft media through the existing attachments service
    /// and returns the server `attachment_id` the draft then binds. The
    /// caller replaces the local ref with the returned id before the
    /// draft is marked synced — never a half-synced draft. Bound to
    /// `expectedAccountID`, the account the media was queued or
    /// drafted under: the binding is resolved before any request is
    /// built, and the uploader threads it through session creation,
    /// the status reads and the content PUT and its retries, so a
    /// switch that completes between those awaits refuses the next
    /// request instead of uploading the previous account's bytes
    /// under the new session.
    func uploadAttachment(media: CreationMedia, fileURL: URL, expectedAccountID: String) async throws -> String {
        let binding = try await client.accountBinding(expectedAccountID: expectedAccountID)
        let uploader = GreenfieldMediaUploader(client: client, expectedAccount: binding)
        let prepared = PreparedMedia(
            id: media.id, kind: media.kind, fileURL: fileURL,
            mimeType: media.mimeType ?? "application/octet-stream",
            filename: media.originalFilename ?? URL(fileURLWithPath: media.filename).lastPathComponent,
            altText: media.altText, byteCount: media.byteCount ?? 0, checksum: media.checksum,
            width: media.pixelWidth, height: media.pixelHeight, duration: media.duration, pageCount: media.pageCount,
            uploadSessionID: media.uploadSessionID, pendingAttachmentID: media.pendingAttachmentID
        )
        let uploaded = try await uploader.upload(prepared, progress: { _ in }, sessionCreated: { _, _ in })
        return uploaded.remoteID
    }

    // MARK: Payloads

    /// Recipients as the composer holds them (DESIGN.md §1.1): internal
    /// drafts carry the single handle; send-as drafts carry the To then
    /// Cc addresses in order (the v1 DTO has no separate Cc field, and
    /// there is no BCC, exactly as in send v1).
    nonisolated static func recipients(of draft: PersistedInMailDraft) -> [String] {
        if draft.isExternal {
            return InMailValidation.emailList(draft.toEmailText) + InMailValidation.emailList(draft.ccEmailText)
        }
        let handle = draft.toHandle.trimmingCharacters(in: .whitespacesAndNewlines)
        return handle.isEmpty ? [] : [handle]
    }

    nonisolated static func inMailBodyObject(_ draft: PersistedInMailDraft) -> [String: JSONValue] {
        [
            "recipients": .array(recipients(of: draft).map(JSONValue.string)),
            "subject": draft.subject.isEmpty ? .null : .string(draft.subject),
            "body": .string(draft.body),
            "attachments": .array(draft.attachmentIDs.enumerated().map { index, attachmentID in
                .object(["attachmentId": .string(attachmentID), "position": .number(Double(index))])
            }),
        ]
    }

    /// Nil until the draft's media is bound server-side (§4.2): a story
    /// draft with only local media has no valid wire body yet.
    nonisolated static func storyBodyObject(_ draft: StoryDraft) -> [String: JSONValue]? {
        guard let attachmentID = draft.media?.remoteAttachmentID else { return nil }
        var document: [String: JSONValue] = ["caption": .string(draft.caption)]
        var body: [String: JSONValue] = [
            "media": .object([
                "attachmentId": .string(attachmentID),
                "mediaKind": .string(draft.media?.kind == .video ? "video" : "image"),
            ]),
        ]
        // Audit 14: a known audience travels top-level (authoritative at
        // atomic publish, server #430) as well as in the document, so the
        // Drafts-library publish can never fall through to a server
        // default. The caption stays in the document, which #430 carries
        // into the story. An unknown audience is sent as neither: the
        // draft still syncs, but publishing it is blocked until chosen.
        if let visibility = draft.visibility, StoryPublishAudience.known.contains(visibility) {
            document["visibility"] = .string(visibility)
            body["visibility"] = .string(visibility)
        }
        body["overlay"] = .object([
            "schemaVersion": .number(1),
            "document": .object(document),
        ])
        return body
    }

    nonisolated static func decodeInMail(_ value: JSONValue) throws -> GreenfieldInMailDraft {
        guard let id = value["id"]?.string, let body = value["body"]?.string,
              let state = value["state"]?.string, let version = value["version"]?.int,
              let createdAt = SocialPayloadDecoder.decodeDate(value["createdAt"]?.string),
              let updatedAt = SocialPayloadDecoder.decodeDate(value["updatedAt"]?.string) else {
            throw APIError.invalidResponse
        }
        let attachments = (value["attachments"]?.array ?? []).compactMap { item -> GreenfieldInMailDraftAttachment? in
            guard let attachmentID = item["attachmentId"]?.string else { return nil }
            return GreenfieldInMailDraftAttachment(attachmentID: attachmentID, position: item["position"]?.int ?? 0)
        }.sorted { $0.position < $1.position }
        return GreenfieldInMailDraft(
            id: id, idempotencyKey: value["idempotencyKey"]?.string,
            recipients: (value["recipients"]?.array ?? []).compactMap { $0.string },
            subject: value["subject"]?.string, body: body, attachments: attachments,
            state: state,
            sentMessageID: value["sentMessageId"]?.string ?? value["sentMessageID"]?.string,
            version: version, createdAt: createdAt, updatedAt: updatedAt
        )
    }

    nonisolated static func decodeStory(_ value: JSONValue) throws -> GreenfieldStoryDraft {
        guard let id = value["id"]?.string,
              let attachmentID = value["media"]?["attachmentId"]?.string,
              let mediaKind = value["media"]?["mediaKind"]?.string,
              let state = value["state"]?.string, let version = value["version"]?.int,
              let createdAt = SocialPayloadDecoder.decodeDate(value["createdAt"]?.string),
              let updatedAt = SocialPayloadDecoder.decodeDate(value["updatedAt"]?.string) else {
            throw APIError.invalidResponse
        }
        let document = value["overlay"]?["document"]
        return GreenfieldStoryDraft(
            id: id, idempotencyKey: value["idempotencyKey"]?.string,
            mediaAttachmentID: attachmentID, mediaKind: mediaKind,
            overlaySchemaVersion: value["overlay"]?["schemaVersion"]?.int ?? 1,
            overlayCaption: document?["caption"]?.string,
            // Top-level visibility wins over a stale document value (#430).
            overlayVisibility: value["visibility"]?.string ?? document?["visibility"]?.string,
            state: state,
            publishedStoryID: value["publishedStoryId"]?.string ?? value["publishedStoryID"]?.string,
            version: version, createdAt: createdAt, updatedAt: updatedAt
        )
    }

    nonisolated private static func inMailPath(_ id: String) -> String {
        let escaped = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return "/v1/me/inmail/drafts/\(escaped)"
    }

    nonisolated private static func storyPath(_ id: String) -> String {
        let escaped = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return "/v1/me/story-drafts/\(escaped)"
    }
}

struct DraftConflictField: Identifiable, Equatable, Sendable {
    let name: String
    let onThisPhone: String
    let onServer: String
    var id: String { name }
}

/// Find 61 field-level conflict detail over the contracts that already
/// exist: integer server revisions, expectedVersion writes, and the
/// captured server copy in each draft's conflict slot. Comparison uses
/// the same payload identity the sync engine pushes, so a field is shown
/// only when the pushed value would really differ. This is display only:
/// resolution stays the existing Use Server / Keep Both, no three-way
/// merge is claimed (there is no stored common ancestor to merge from),
/// and no text is discarded here.
enum DraftConflictSummary {
    private static func shown(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Empty" : value
    }
    private static func audience(_ raw: String) -> String {
        DraftLibraryItem.audienceTitle(for: raw) ?? shown(raw)
    }
    private static func field(_ name: String, _ local: String, _ server: String) -> DraftConflictField? {
        local == server ? nil : DraftConflictField(name: name, onThisPhone: shown(local), onServer: shown(server))
    }

    static func fields(local: PostDraft, server: GreenfieldPostDraft) -> [DraftConflictField] {
        let mine = GreenfieldDraftRepository.payload(local)
        let theirs = GreenfieldDraftRepository.payload(server)
        return [
            field("Text", mine.text, theirs.text),
            mine.audience == theirs.audience ? nil
                : .init(name: "Audience", onThisPhone: audience(mine.audience), onServer: audience(theirs.audience)),
            field("Feed", mine.feed, theirs.feed),
            field("Who can reply", mine.replyPermission, theirs.replyPermission),
            mine.content == theirs.content ? nil
                : .init(name: "Attachments",
                        onThisPhone: "\(mine.content.count) attached",
                        onServer: "\(theirs.content.count) attached"),
            mine.publishToATProto == theirs.publishToATProto ? nil
                : .init(name: "Share beyond Modula",
                        onThisPhone: mine.publishToATProto ? "On" : "Off",
                        onServer: theirs.publishToATProto ? "On" : "Off"),
        ].compactMap { $0 }
    }

    static func fields(local: PersistedInMailDraft, server: GreenfieldInMailDraft) -> [DraftConflictField] {
        let recipients = GreenfieldFamilyDraftRepository.recipients(of: local)
        return [
            recipients == server.recipients ? nil
                : .init(name: "To", onThisPhone: shown(recipients.joined(separator: ", ")),
                        onServer: shown(server.recipients.joined(separator: ", "))),
            field("Subject", local.subject, server.subject ?? ""),
            field("Letter", local.body, server.body),
            local.attachmentIDs == server.attachments.map(\.attachmentID) ? nil
                : .init(name: "Attachments",
                        onThisPhone: "\(local.attachmentIDs.count) attached",
                        onServer: "\(server.attachments.count) attached"),
        ].compactMap { $0 }
    }

    static func fields(local: StoryDraft, server: GreenfieldStoryDraft) -> [DraftConflictField] {
        [
            field("Caption", local.caption, server.overlayCaption ?? ""),
            (local.visibility ?? "") == (server.overlayVisibility ?? "") ? nil
                : .init(name: "Audience",
                        onThisPhone: audience(local.visibility ?? ""),
                        onServer: audience(server.overlayVisibility ?? "")),
            local.media?.remoteAttachmentID == server.mediaAttachmentID ? nil
                : .init(name: "Photo or video",
                        onThisPhone: local.media?.remoteAttachmentID == nil ? "Not uploaded yet" : "A different item",
                        onServer: "The item saved on the server"),
        ].compactMap { $0 }
    }
}

struct DraftPayloadIdentity: Equatable, Sendable {
    let text: String
    let feed: String
    let audience: String
    let replyPermission: String
    let content: [GreenfieldDraftContent]
    let publishToATProto: Bool
}

struct InMailPayloadIdentity: Equatable, Sendable {
    let recipients: [String]
    let subject: String?
    let body: String
    let attachmentIDs: [String]
}

struct StoryPayloadIdentity: Equatable, Sendable {
    let attachmentID: String
    let mediaKind: String
    let caption: String
    let visibility: String?
}

private extension CreationMedia.Kind {
    var greenfieldDraftType: String {
        switch self {
        case .image: "image"
        case .video: "video"
        case .audio: "audio"
        case .pdf: "pdf"
        case .document, .unknown: "document"
        }
    }
}

/// Private local cache plus GreenField synchronization for all three
/// draft families. Post drafts sync through `GreenfieldDraftRepository`;
/// In-Mail and Story drafts — local-only until the Drafts Sync programme
/// (DESIGN.md §1) gave them server contracts — sync through the family
/// adapters below, inside this same engine and the same `draft-sync.json`
/// state file (DESIGN.md §4.1). No second engine.
@MainActor @Observable
final class DraftStore {
    private struct DeleteMutation: Codable, Sendable, Equatable {
        var serverID: String
        var expectedVersion: Int
        /// "post" | "inmail" | "story" — one pending-delete queue for all
        /// three families (DESIGN.md §4.1). Defaulted in decoding so
        /// pre-family `draft-sync.json` files still load as post deletes.
        var family: String

        init(serverID: String, expectedVersion: Int, family: String = "post") {
            self.serverID = serverID
            self.expectedVersion = expectedVersion
            self.family = family
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            serverID = try c.decode(String.self, forKey: .serverID)
            expectedVersion = try c.decode(Int.self, forKey: .expectedVersion)
            family = try c.decodeIfPresent(String.self, forKey: .family) ?? "post"
        }
    }
    private struct SyncCache: Codable { var deletes: [DeleteMutation] }

    private let fileStore: PrivateFileStore
    private let mediaStore: DraftMediaStore
    private let defaults: UserDefaults
    private let repository: GreenfieldDraftRepository?
    private let familyRemote: (any DraftFamilyRemote)?
    private var lastPullAt: Date?
    private var autosaveTasks: [String: Task<Void, Never>] = [:]
    private var pendingWrites: [String: @MainActor () -> Void] = [:]
    private var pendingPosts: [String: PostDraft] = [:]
    private var pendingDeletes: [DeleteMutation] = []
    private var syncingIDs: Set<String> = []
    private let autosaveNanoseconds: UInt64

    private let configuredCapabilities: DraftBackendCapabilities?
    var capabilities: DraftBackendCapabilities { configuredCapabilities ?? .production }
    private var syncEnabled: Bool { capabilities.serverPostDrafts }
    private var inMailSyncEnabled: Bool { capabilities.serverInMailDrafts && familyRemote != nil }
    private var storySyncEnabled: Bool { capabilities.serverStoryDrafts && familyRemote != nil }
    private(set) var accountID: String?
    private(set) var posts: [PostDraft] = []
    private(set) var inMails: [PersistedInMailDraft] = []
    private(set) var stories: [StoryDraft] = []
    private(set) var lastSavedAt: Date?
    private(set) var showSavedIndicator = false
    private(set) var saveError: String?
    private(set) var syncError: String?
    private(set) var isRefreshing = false
    var pendingResumeID: String?
    /// Slice C: versions, branches, recently deleted, the offline
    /// publish queue, captures and finish-reminders, in the same
    /// account folder as the drafts (see `DraftTimeMachine.swift`).
    private(set) var timeArchive = DraftTimeArchive()
    /// Token, not a flag: a retry left in flight by an account switch
    /// must not clear the next account's retry when it finally returns.
    private var queueRetryToken: UUID?

    init(
        client: GreenfieldClient? = nil,
        capabilities: DraftBackendCapabilities? = nil,
        fileStore: PrivateFileStore = PrivateFileStore(domain: .drafts),
        mediaStore: DraftMediaStore = DraftMediaStore(),
        autosaveMilliseconds: UInt64 = 600,
        defaults: UserDefaults = .standard,
        familyRemote: (any DraftFamilyRemote)? = nil
    ) {
        repository = client.map { GreenfieldDraftRepository(client: $0) }
        self.familyRemote = familyRemote ?? client.map { GreenfieldFamilyDraftRepository(client: $0) }
        self.configuredCapabilities = capabilities
        self.fileStore = fileStore
        self.mediaStore = mediaStore
        self.autosaveNanoseconds = autosaveMilliseconds * 1_000_000
        self.defaults = defaults
        load()
    }

    var allPreviews: [(id: String, kind: DraftKind, preview: String, lastEdited: Date)] {
        let mapped = posts.map { ($0.id, $0.kind, $0.preview, $0.lastEdited) }
            + inMails.map { ($0.id, $0.kind, $0.preview, $0.lastEdited) }
            + stories.map { ($0.id, $0.kind, $0.preview, $0.lastEdited) }
        return mapped.sorted { $0.3 > $1.3 }
    }

    var libraryItems: [DraftLibraryItem] {
        let postItems = posts.map {
            DraftLibraryItem(
                id: $0.id, kind: .post, preview: $0.preview, lastEdited: $0.lastEdited,
                mediaCount: $0.media.count, audienceTitle: DraftLibraryItem.audienceTitle(for: $0.audience),
                syncState: $0.syncState, isSyncing: syncingIDs.contains($0.id)
            )
        }
        let mailItems = inMails.map {
            DraftLibraryItem(
                id: $0.id, kind: .inMail, preview: $0.preview, lastEdited: $0.lastEdited,
                mediaCount: $0.attachmentIDs.count, audienceTitle: nil, syncState: $0.syncState,
                isSyncing: syncingIDs.contains("inmail:\($0.id)")
            )
        }
        let storyItems = stories.map {
            DraftLibraryItem(
                id: $0.id, kind: .story, preview: $0.preview, lastEdited: $0.lastEdited,
                mediaCount: max($0.mediaAssetIDs.count, $0.media == nil ? 0 : 1),
                audienceTitle: DraftLibraryItem.audienceTitle(for: $0.visibility),
                syncState: $0.syncState, isSyncing: syncingIDs.contains("story:\($0.id)")
            )
        }
        return (postItems + mailItems + storyItems).sorted { $0.lastEdited > $1.lastEdited }
    }

    /// Find 61: the fields that actually differ between the copy on this
    /// phone and the server copy captured when the conflict was detected.
    /// Empty when there is no captured conflict; the screen then says so
    /// rather than inventing a diff.
    func conflictFields(for item: DraftLibraryItem) -> [DraftConflictField] {
        switch item.kind {
        case .post:
            guard let local = posts.first(where: { $0.id == item.id }),
                  let server = local.syncConflict?.server else { return [] }
            return DraftConflictSummary.fields(local: local, server: server)
        case .inMail:
            guard let local = inMails.first(where: { $0.id == item.id }),
                  let server = local.syncConflict?.server else { return [] }
            return DraftConflictSummary.fields(local: local, server: server)
        case .story:
            guard let local = stories.first(where: { $0.id == item.id }),
                  let server = local.syncConflict?.server else { return [] }
            return DraftConflictSummary.fields(local: local, server: server)
        }
    }

    var countsByKind: [DraftKind: Int] { [.post: posts.count, .inMail: inMails.count, .story: stories.count] }
    var draftMediaBytes: Int64 { mediaStore.byteCount(accountID: accountID) }

    func setAccountID(_ id: String?) {
        let normalized = id?.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = (normalized?.isEmpty == false) ? normalized : nil
        guard accountID != next else { return }
        _ = flush()
        let legacyPosts = accountID == nil ? posts : []
        let legacyMail = accountID == nil ? inMails : []
        let legacyStories = accountID == nil ? stories : []
        let legacyArchive = accountID == nil ? timeArchive : DraftTimeArchive()
        accountID = next
        load()
        // Signed-out history follows the signed-out drafts it belongs
        // to, only into an account folder that has none of its own.
        // Sign-out purges the whole drafts domain and resets memory, so
        // a previous account's archive can never be the legacy one.
        if next != nil, timeArchive.isEmpty, !legacyArchive.isEmpty,
           !legacyPosts.isEmpty || !legacyMail.isEmpty || !legacyStories.isEmpty {
            timeArchive = legacyArchive
        }
        if next != nil, syncEnabled || inMailSyncEnabled || storySyncEnabled,
           posts.isEmpty, inMails.isEmpty, stories.isEmpty,
           !legacyPosts.isEmpty || !legacyMail.isEmpty || !legacyStories.isEmpty {
            posts = legacyPosts.map { value in
                var migrated = value
                migrated.accountID = next
                migrated.syncState = .pending
                return migrated
            }
            // Legacy signed-out drafts migrate as local drafts of the new
            // account and push as creates on first sync (DESIGN.md §4.3).
            inMails = legacyMail.map { value in
                var migrated = value
                migrated.syncState = inMailSyncEnabled ? .pending : .localOnly
                return migrated
            }
            stories = legacyStories.map { value in
                var migrated = value
                migrated.syncState = storySyncEnabled ? .pending : .localOnly
                return migrated
            }
            _ = persist()
        }
        guard next != nil, syncEnabled || inMailSyncEnabled || storySyncEnabled else { return }
        Task { [weak self] in await self?.refresh() }
    }

    /// Account change: the shared purge deletes every account's draft files,
    /// so the in-memory copies must go too — otherwise the next persist
    /// would resurrect them. Pending debounced writes are cancelled, NOT
    /// flushed. Server-synced drafts re-download on the next refresh;
    /// a draft that never synced — an offline edit whose sign-out push
    /// failed — is destroyed (the approved trade-off recorded in
    /// `SignOutRetentionPolicy`; DESIGN.md §5 names this residual).
    func resetForAccountChange() {
        for task in autosaveTasks.values { task.cancel() }
        autosaveTasks.removeAll()
        pendingWrites.removeAll()
        pendingPosts.removeAll()
        pendingDeletes.removeAll()
        syncingIDs.removeAll()
        posts = []
        inMails = []
        stories = []
        lastSavedAt = nil
        showSavedIndicator = false
        saveError = nil
        syncError = nil
        isRefreshing = false
        pendingResumeID = nil
        lastPullAt = nil
        // Slice C: pending finish-reminders are removed, not just
        // forgotten, so one can never fire under the next account.
        cancelAllFinishReminders()
        timeArchive = DraftTimeArchive()
        queueRetryToken = nil
    }

    func lastAudience() -> AudienceSelection {
        if UserDefaults.standard.object(forKey: ModulaPreferences.Key.creatorDefaultAudience) != nil {
            return ModulaPreferences.creatorDefaultAudience
        }
        // Never chosen is the shipped Everyone, as in Settings. Anything
        // stored is read fail closed: a wrongly-typed value is not a
        // string, so the parser sees nil and answers Only Me.
        guard let accountID, let object = defaults.object(forKey: Self.audienceKey(accountID)) else { return .everyone }
        return AudienceSelection(greenfield: object as? String)
    }

    func rememberAudience(_ audience: AudienceSelection) {
        guard let accountID else { return }
        defaults.set(audience.greenfieldValue, forKey: Self.audienceKey(accountID))
    }

    // MARK: - Post / Creation

    /// A draft that names an account may only land while that
    /// account is the current one. A composer held across an account
    /// change — a slow panel media download finishing after a
    /// sign-out and sign-in, say — must not resurrect the previous
    /// account's draft, text and media included, into the new
    /// account's store (where sync would push it) or into the
    /// signed-out legacy store (which the next sign-in migrates).
    /// An unnamed draft is the local signed-out kind and still lands.
    private func belongsToCurrentAccount(_ draftAccountID: String?) -> Bool {
        guard let draftAccountID, !draftAccountID.isEmpty else { return true }
        return draftAccountID == accountID
    }

    /// Work bound to the account it started under refuses to land —
    /// post, mutate or persist — once a different account is current.
    private func requireAccount(_ boundAccountID: String?) throws {
        guard accountID == boundAccountID else { throw APIError.accountChanged }
    }

    func upsertPost(_ draft: PostDraft, debounce: Bool = true) {
        var scoped = draft
        scoped.accountID = scoped.accountID ?? accountID
        guard belongsToCurrentAccount(scoped.accountID) else { return }
        guard scoped.hasContent else { return }
        if let existing = postDraft(id: scoped.id) {
            scoped.feed = existing.feed
            // Find 402: replyPermission is NOT preserved from the old
            // copy any more. The composer carries the real choice now,
            // and every other caller passes a whole draft (a restore
            // should restore its snapshot limit, a branch its own), so
            // keeping the existing value would silently undo the pill.
            scoped.publishToATProto = existing.publishToATProto
            scoped.serverID = existing.serverID
            scoped.serverVersion = existing.serverVersion
            scoped.serverUpdatedAt = existing.serverUpdatedAt
            scoped.publishedPostID = existing.publishedPostID
            scoped.syncConflict = existing.syncConflict
            scoped.syncState = existing.syncState == .conflict ? .conflict : (accountID == nil || !syncEnabled ? .localOnly : .pending)
        } else {
            scoped.syncState = accountID == nil || !syncEnabled ? .localOnly : .pending
        }
        pendingPosts[scoped.id] = scoped
        schedule(id: scoped.id, debounce: debounce) { [weak self] in
            self?.writePost(scoped)
            self?.pendingPosts[scoped.id] = nil
        }
    }

    func upsertCreation(_ draft: CreationDraft, debounce: Bool = true) {
        guard draft.state != .published, draft.state != .discarded else { return }
        upsertPost(PostDraft(draft), debounce: debounce)
    }

    func postDraft(id: String = "post-primary") -> PostDraft? {
        pendingPosts[id] ?? posts.first { $0.id == id }
    }

    func latestPostDraft() -> PostDraft? {
        if let pending = pendingPosts.values.max(by: { $0.lastEdited < $1.lastEdited }) { return pending }
        return posts.max(by: { $0.lastEdited < $1.lastEdited })
    }

    func creationDraft(id: String) -> CreationDraft? {
        postDraft(id: id)?.asCreationDraft(fallbackAccount: accountID ?? "")
    }

    func discardPost(id: String = "post-primary", keepForRecovery: Bool = true) {
        cancelPending(id: id)
        let existing = posts.first { $0.id == id } ?? pendingPosts[id]
        if syncEnabled, let serverID = existing?.serverID, let version = existing?.serverVersion {
            pendingDeletes.removeAll { $0.serverID == serverID }
            pendingDeletes.append(DeleteMutation(serverID: serverID, expectedVersion: version))
        }
        // Slice C: the server copy is still really deleted; a local
        // copy is kept for 30 days so the discard can be undone. Its
        // history and media stay referenced until it is restored or
        // deleted forever.
        if keepForRecovery, let existing, existing.hasContent {
            self.keepForRecovery(.post(existing))
        } else {
            forgetTimeMachine(draftID: id)
        }
        timeArchive.queue.removeAll { $0.id == id }
        removeLocalPost(id: id, removeMedia: !keepForRecovery)
        _ = persist()
        replayDeletesSoon()
        ModulaLog.app.info("draft.discard kind=post count=\(self.posts.count, privacy: .public)")
    }

    func markPublished(id: String) {
        forgetTimeMachine(draftID: id)
        removeLocalPost(id: id, removeMedia: true)
        _ = persist()
    }

    func publish(_ creation: CreationDraft, fallback: PublishingRepository) async throws -> SocialPost {
        // Bound to the account current at entry, rechecked after every
        // await before anything mutates or persists: a publish that
        // spans an account switch (an offline-queue retry, say) must
        // never land in, or clear drafts from, the next account.
        let boundAccountID = accountID
        upsertCreation(creation, debounce: false)
        guard flush() else { throw DraftSyncError.localSave(saveError ?? "The draft could not be saved locally.") }
        // Company Pages §3/§8 rule 3: the draft-sync publish endpoint
        // does NOT resolve `X-Acting-Actor` — it always authors as the
        // primary actor. A draft composed as a non-primary identity
        // therefore publishes through the direct post create (which
        // does resolve it), never silently under the wrong name.
        if let actingActorId = creation.actingActorId, !actingActorId.isEmpty {
            let post = try await fallback.publish(creation)
            try requireAccount(boundAccountID)
            markPublished(id: creation.id)
            return post
        }
        guard syncEnabled, let repository, accountID != nil else {
            // Direct create with a nil acting actor: the repository
            // sends it as the primary actor explicitly, so this can
            // never adopt a company or page switched to meanwhile.
            let post = try await fallback.publish(creation)
            try requireAccount(boundAccountID)
            markPublished(id: creation.id)
            return post
        }
        for _ in 0..<3 {
            let synced = await syncPost(id: creation.id)
            try requireAccount(boundAccountID)
            if synced, postDraft(id: creation.id)?.syncState == .synced { break }
            if postDraft(id: creation.id)?.syncState == .conflict { break }
            try? await Task.sleep(for: .milliseconds(80))
            try requireAccount(boundAccountID)
        }
        guard let local = postDraft(id: creation.id) else { throw APIError.invalidResponse }
        guard local.syncConflict == nil else {
            throw DraftSyncError.conflict
        }
        guard let serverID = local.serverID, let version = local.serverVersion, local.syncState == .synced else {
            throw DraftSyncError.waiting(syncError ?? "The draft is saved locally and will publish after it syncs.")
        }
        let post: SocialPost
        do {
            let outcome = try await repository.publish(id: serverID, expectedVersion: version, expectedAccountID: boundAccountID)
            post = try await repository.post(id: outcome.postID, expectedAccountID: boundAccountID)
        } catch {
            // The publish endpoint is exactly-once. If its response was lost after commit,
            // recover the published identity instead of issuing a second logical publish.
            guard let recovered = try? await repository.draft(id: serverID, expectedAccountID: boundAccountID),
                  recovered.state == "published", let postID = recovered.publishedPostID else {
                throw error
            }
            post = try await repository.post(id: postID, expectedAccountID: boundAccountID)
        }
        try requireAccount(boundAccountID)
        forgetTimeMachine(draftID: creation.id)
        removeLocalPost(id: creation.id, removeMedia: true)
        syncError = nil
        _ = persist()
        return post
    }

    func resolveConflictUsingServer(id: String) {
        guard let index = posts.firstIndex(where: { $0.id == id }), let conflict = posts[index].syncConflict else { return }
        posts[index] = localDraft(from: conflict.server, localID: id, preserving: posts[index])
        syncError = nil
        _ = persist()
    }

    func resolveConflictKeepingLocal(id: String) {
        guard let index = posts.firstIndex(where: { $0.id == id }), let conflict = posts[index].syncConflict else { return }
        let serverCopy = localDraft(from: conflict.server, localID: conflict.server.id, preserving: nil)
        var local = posts[index]
        local.serverID = nil
        local.serverVersion = nil
        local.serverUpdatedAt = nil
        local.publishedPostID = nil
        local.idempotencyKey = UUID().uuidString
        local.syncConflict = nil
        local.syncState = .pending
        posts[index] = local
        if !posts.contains(where: { $0.id == serverCopy.id || $0.serverID == serverCopy.serverID }) {
            posts.append(serverCopy)
        }
        syncError = nil
        _ = persist()
        Task { [weak self] in _ = await self?.syncPost(id: id) }
    }

    func refresh() async {
        guard accountID != nil, !isRefreshing else { return }
        guard syncEnabled || inMailSyncEnabled || storySyncEnabled else { return }
        isRefreshing = true
        defer { isRefreshing = false; lastPullAt = Date() }
        await replayDeletes()
        if syncEnabled, repository != nil { await refreshPosts() }
        if inMailSyncEnabled { await refreshInMails() }
        if storySyncEnabled { await refreshStories() }
    }

    /// Foreground pull (DESIGN.md §4.2): list-reconcile when the last pull
    /// is stale, so a draft changed on another device appears without the
    /// user opening the Drafts library first.
    func refreshIfStale(minimumInterval: TimeInterval = 120) async {
        if let lastPullAt, Date().timeIntervalSince(lastPullAt) < minimumInterval { return }
        await refresh()
    }

    private func refreshPosts() async {
        guard let repository else { return }
        for id in posts.filter({ $0.syncState == .pending }).map(\.id) { _ = await syncPost(id: id) }
        do {
            let serverDrafts = try await repository.allDrafts()
            // Duplicate-tolerant (first wins): uniqueKeysWithValues traps if
            // the server ever repeats a draft id in one payload.
            let byID = Dictionary(serverDrafts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let suppressed = Set(pendingDeletes.filter { $0.family == "post" }.map(\.serverID))
            var merged: [PostDraft] = []
            var seen: Set<String> = []
            for local in posts {
                guard let serverID = local.serverID else { merged.append(local); continue }
                seen.insert(serverID)
                guard let server = byID[serverID] else {
                    if local.syncState != .synced { merged.append(local) }
                    continue
                }
                if local.syncState == .conflict {
                    merged.append(local)
                } else if local.syncState == .pending, local.serverVersion != server.version {
                    var conflict = local
                    conflict.syncState = .conflict
                    conflict.syncConflict = DraftSyncConflict(server: server, detectedAt: Date())
                    merged.append(conflict)
                } else if local.syncState == .pending {
                    merged.append(local)
                } else {
                    merged.append(localDraft(from: server, localID: local.id, preserving: local))
                }
            }
            for server in serverDrafts where !seen.contains(server.id) && !suppressed.contains(server.id) {
                merged.append(localDraft(from: server, localID: server.id, preserving: nil))
            }
            posts = merged
            syncError = nil
            _ = persist()
        } catch {
            syncError = (error as? APIError)?.userFacingMessage ?? "Drafts will refresh when the connection recovers."
        }
    }

    /// List-reconcile for In-Mail drafts (DESIGN.md §4.2/§4.3): new server
    /// drafts materialise, clean local copies take the server state,
    /// tombstoned ids are removed, dirty local copies are NOT overwritten
    /// — they conflict on next push (§1.4).
    private func refreshInMails() async {
        guard let familyRemote else { return }
        for id in inMails.filter({ $0.syncState == .pending || $0.syncState == .failed }).map(\.id) { _ = await syncInMail(id: id) }
        do {
            let serverDrafts = try await familyRemote.allInMailDrafts()
            let byID = Dictionary(serverDrafts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let suppressed = Set(pendingDeletes.filter { $0.family == "inmail" }.map(\.serverID))
            var merged: [PersistedInMailDraft] = []
            var seen: Set<String> = []
            for local in inMails {
                guard let serverID = local.serverID else { merged.append(local); continue }
                seen.insert(serverID)
                guard let server = byID[serverID] else {
                    if local.syncState != .synced { merged.append(local) }
                    continue
                }
                if local.syncState == .conflict {
                    merged.append(local)
                } else if local.syncState == .pending || local.syncState == .failed, local.serverVersion != server.version {
                    var conflict = local
                    conflict.syncState = .conflict
                    conflict.syncConflict = InMailDraftSyncConflict(server: server, detectedAt: Date())
                    merged.append(conflict)
                } else if local.syncState == .pending || local.syncState == .failed {
                    merged.append(local)
                } else {
                    merged.append(localInMail(from: server, localID: local.id, preserving: local))
                }
            }
            // First wins on a duplicate server id, as in byID above:
            // two copies of one draft must not both materialise, let
            // alone both take the primary identity below.
            var unseenIDs: Set<String> = []
            let unseen = serverDrafts.filter {
                !seen.contains($0.id) && !suppressed.contains($0.id) && unseenIDs.insert($0.id).inserted
            }
            // The composer resumes "inmail-primary". A draft restored
            // from the server alone (sign-out purge, second device)
            // used to materialise under its server id, so the composer
            // never found it and the restore looked lost. When no local
            // primary survives, the most recently edited unseen draft
            // takes that identity; the rest keep their server ids.
            let primaryServerID = merged.contains { $0.id == "inmail-primary" }
                ? nil
                : unseen.max { $0.updatedAt < $1.updatedAt }?.id
            for server in unseen {
                merged.append(localInMail(
                    from: server,
                    localID: server.id == primaryServerID ? "inmail-primary" : server.id,
                    preserving: nil
                ))
            }
            inMails = merged
            _ = persist()
        } catch {
            syncError = (error as? APIError)?.userFacingMessage ?? "Drafts will refresh when the connection recovers."
        }
    }

    private func refreshStories() async {
        guard let familyRemote else { return }
        for id in stories.filter({ $0.syncState == .pending || $0.syncState == .failed }).map(\.id) { _ = await syncStory(id: id) }
        do {
            let serverDrafts = try await familyRemote.allStoryDrafts()
            let byID = Dictionary(serverDrafts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let suppressed = Set(pendingDeletes.filter { $0.family == "story" }.map(\.serverID))
            var merged: [StoryDraft] = []
            var seen: Set<String> = []
            for local in stories {
                guard let serverID = local.serverID else { merged.append(local); continue }
                seen.insert(serverID)
                guard let server = byID[serverID] else {
                    if local.syncState != .synced { merged.append(local) }
                    continue
                }
                if local.syncState == .conflict {
                    merged.append(local)
                } else if local.syncState == .pending || local.syncState == .failed, local.serverVersion != server.version {
                    var conflict = local
                    conflict.syncState = .conflict
                    conflict.syncConflict = StoryDraftSyncConflict(server: server, detectedAt: Date())
                    merged.append(conflict)
                } else if local.syncState == .pending || local.syncState == .failed {
                    merged.append(local)
                } else {
                    merged.append(localStory(from: server, localID: local.id, preserving: local))
                }
            }
            for server in serverDrafts where !seen.contains(server.id) && !suppressed.contains(server.id) {
                merged.append(localStory(from: server, localID: server.id, preserving: nil))
            }
            stories = merged
            _ = persist()
        } catch {
            syncError = (error as? APIError)?.userFacingMessage ?? "Drafts will refresh when the connection recovers."
        }
    }

    // MARK: - In-Mail and Story

    func upsertInMail(_ draft: InMailDraft, id: String = "inmail-primary", debounce: Bool = true) {
        var record = PersistedInMailDraft(
            id: id, toHandle: draft.toHandle, subject: draft.subject, body: draft.body, lastEdited: Date(),
            isExternal: draft.isExternal, toEmailText: draft.toEmailText, ccEmailText: draft.ccEmailText
        )
        // The composer model carries no attachment state; keep the draft's
        // existing server attachment bindings across edits.
        if let existing = inMails.first(where: { $0.id == id }) {
            record.attachmentIDs = existing.attachmentIDs
        }
        guard record.hasContent else { return }
        schedule(id: id, debounce: debounce) { [weak self] in self?.writeInMail(record) }
    }

    func inMailDraft(id: String = "inmail-primary") -> PersistedInMailDraft? { inMails.first { $0.id == id } }

    func discardInMail(id: String = "inmail-primary", keepForRecovery: Bool = true) {
        cancelPending(id: id)
        // A sent letter is discarded with `keepForRecovery: false`:
        // recovery is for drafts the person threw away, never a hidden
        // copy of mail that went out.
        if keepForRecovery, let existing = inMails.first(where: { $0.id == id }), existing.hasContent {
            self.keepForRecovery(.inMail(existing))
        }
        if inMailSyncEnabled, let existing = inMails.first(where: { $0.id == id }),
           let serverID = existing.serverID, let version = existing.serverVersion {
            pendingDeletes.removeAll { $0.serverID == serverID && $0.family == "inmail" }
            pendingDeletes.append(DeleteMutation(serverID: serverID, expectedVersion: version, family: "inmail"))
        }
        let previous = inMails
        inMails.removeAll { $0.id == id }
        guard persist() else { inMails = previous; return }
        replayDeletesSoon()
    }

    func upsertStory(_ draft: StoryDraft, debounce: Bool = true) {
        guard draft.hasContent else { return }
        var safe = draft
        safe.mediaAssetIDs = draft.mediaAssetIDs.filter { !$0.hasPrefix("file:") && !$0.hasPrefix("/") }
        schedule(id: draft.id, debounce: debounce) { [weak self] in self?.writeStory(safe) }
    }

    func discardStory(id: String, keepForRecovery: Bool = true) {
        cancelPending(id: id)
        if keepForRecovery, let existing = stories.first(where: { $0.id == id }), existing.hasContent {
            self.keepForRecovery(.story(existing))
        }
        if storySyncEnabled, let existing = stories.first(where: { $0.id == id }),
           let serverID = existing.serverID, let version = existing.serverVersion {
            pendingDeletes.removeAll { $0.serverID == serverID && $0.family == "story" }
            pendingDeletes.append(DeleteMutation(serverID: serverID, expectedVersion: version, family: "story"))
        }
        let previous = stories
        stories.removeAll { $0.id == id }
        guard persist() else { stories = previous; return }
        if !keepForRecovery, let media = previous.first(where: { $0.id == id })?.media { mediaStore.remove(media) }
        replayDeletesSoon()
    }

    func discard(kind: DraftKind, id: String) {
        switch kind {
        case .post: discardPost(id: id)
        case .inMail: discardInMail(id: id)
        case .story: discardStory(id: id)
        }
    }

    @discardableResult
    func flush() -> Bool {
        for task in autosaveTasks.values { task.cancel() }
        autosaveTasks.removeAll()
        let writes = Array(pendingWrites.values)
        pendingWrites.removeAll()
        for write in writes { write() }
        pendingPosts.removeAll()
        return persist()
    }

    // MARK: - Synchronization

    @discardableResult
    private func syncPost(id: String) async -> Bool {
        guard syncEnabled, let repository, accountID != nil else { return true }
        let boundAccountID = accountID
        guard !syncingIDs.contains(id), let snapshot = postDraft(id: id), snapshot.syncState != .conflict else { return false }
        let payload = GreenfieldDraftRepository.payload(snapshot)
        guard !payload.text.isEmpty || !payload.content.isEmpty else { return false }
        syncingIDs.insert(id)
        defer { syncingIDs.remove(id) }
        do {
            let server = snapshot.serverID == nil
                ? try await repository.create(snapshot, expectedAccountID: boundAccountID)
                : try await repository.update(snapshot, expectedAccountID: boundAccountID)
            guard accountID == boundAccountID else { return false }
            guard let index = posts.firstIndex(where: { $0.id == id }) else {
                // The user discarded this draft while creation was in flight. Remove the
                // just-created server record through the authenticated replay queue.
                pendingDeletes.removeAll { $0.serverID == server.id }
                pendingDeletes.append(DeleteMutation(serverID: server.id, expectedVersion: server.version))
                _ = persist()
                replayDeletesSoon()
                return true
            }
            let currentPayload = GreenfieldDraftRepository.payload(posts[index])
            posts[index].serverID = server.id
            posts[index].serverVersion = server.version
            posts[index].serverUpdatedAt = server.updatedAt
            posts[index].publishedPostID = server.publishedPostID
            posts[index].syncConflict = nil
            posts[index].syncState = currentPayload == payload ? .synced : .pending
            syncError = nil
            _ = persist()
            if currentPayload != payload {
                Task { [weak self] in _ = await self?.syncPost(id: id) }
            }
            return currentPayload == payload
        } catch let api as APIError where Self.isConflict(api) {
            if snapshot.serverID == nil,
               let recovered = (try? await repository.allDrafts(expectedAccountID: boundAccountID))?.first(where: { $0.idempotencyKey == snapshot.idempotencyKey }),
               accountID == boundAccountID,
               let index = posts.firstIndex(where: { $0.id == id }) {
                posts[index].serverID = recovered.id
                posts[index].serverVersion = recovered.version
                posts[index].serverUpdatedAt = recovered.updatedAt
                posts[index].syncState = .pending
                _ = persist()
                Task { [weak self] in _ = await self?.syncPost(id: id) }
                return false
            }
            guard accountID == boundAccountID else { return false }
            if let serverID = snapshot.serverID, let server = try? await repository.draft(id: serverID, expectedAccountID: boundAccountID),
               accountID == boundAccountID,
               let index = posts.firstIndex(where: { $0.id == id }) {
                if server.state == "editing", GreenfieldDraftRepository.payload(server) == payload {
                    posts[index].serverVersion = server.version
                    posts[index].serverUpdatedAt = server.updatedAt
                    posts[index].syncConflict = nil
                    posts[index].syncState = .synced
                    syncError = nil
                    _ = persist()
                    return true
                }
                posts[index].syncState = .conflict
                posts[index].syncConflict = DraftSyncConflict(server: server, detectedAt: Date())
                syncError = "This draft has a newer server revision. Your local edit has been preserved."
                _ = persist()
            } else if accountID == boundAccountID {
                syncError = api.userFacingMessage
            }
            return false
        } catch {
            guard accountID == boundAccountID else { return false }
            if let index = posts.firstIndex(where: { $0.id == id }), posts[index].syncState != .conflict {
                posts[index].syncState = .pending
            }
            syncError = (error as? APIError)?.userFacingMessage ?? "Drafts will sync when the connection recovers."
            _ = persist()
            return false
        }
    }

    private func replayDeletesSoon() {
        guard syncEnabled || inMailSyncEnabled || storySyncEnabled, accountID != nil else { return }
        Task { [weak self] in await self?.replayDeletes() }
    }

    private func replayDeletes() async {
        guard accountID != nil else { return }
        while let mutation = pendingDeletes.first {
            do {
                switch mutation.family {
                case "inmail":
                    guard inMailSyncEnabled, let familyRemote else { return }
                    try await familyRemote.deleteInMail(id: mutation.serverID, expectedVersion: mutation.expectedVersion)
                case "story":
                    guard storySyncEnabled, let familyRemote else { return }
                    try await familyRemote.deleteStory(id: mutation.serverID, expectedVersion: mutation.expectedVersion)
                default:
                    guard syncEnabled, let repository else { return }
                    try await repository.delete(id: mutation.serverID, expectedVersion: mutation.expectedVersion)
                }
                pendingDeletes.removeFirst()
                syncError = nil
                _ = persist()
            } catch let api as APIError where Self.isNotFound(api) {
                pendingDeletes.removeFirst()
                _ = persist()
            } catch {
                syncError = (error as? APIError)?.userFacingMessage ?? "Draft deletion will retry when the connection recovers."
                _ = persist()
                return
            }
        }
    }

    // MARK: - In-Mail / Story synchronization (Drafts Sync §4)

    private static func inMailPayload(_ draft: PersistedInMailDraft) -> InMailPayloadIdentity {
        InMailPayloadIdentity(
            recipients: GreenfieldFamilyDraftRepository.recipients(of: draft),
            subject: draft.subject.isEmpty ? nil : draft.subject,
            body: draft.body,
            attachmentIDs: draft.attachmentIDs
        )
    }

    private static func inMailPayload(_ server: GreenfieldInMailDraft) -> InMailPayloadIdentity {
        InMailPayloadIdentity(
            recipients: server.recipients,
            subject: server.subject,
            body: server.body,
            attachmentIDs: server.attachments.map(\.attachmentID)
        )
    }

    private static func storyPayload(_ draft: StoryDraft) -> StoryPayloadIdentity? {
        guard let attachmentID = draft.media?.remoteAttachmentID else { return nil }
        return StoryPayloadIdentity(
            attachmentID: attachmentID,
            mediaKind: draft.media?.kind == .video ? "video" : "image",
            caption: draft.caption,
            visibility: draft.visibility
        )
    }

    private static func storyPayload(_ server: GreenfieldStoryDraft) -> StoryPayloadIdentity {
        StoryPayloadIdentity(
            attachmentID: server.mediaAttachmentID,
            mediaKind: server.mediaKind,
            caption: server.overlayCaption ?? "",
            visibility: server.overlayVisibility
        )
    }

    /// Push one In-Mail draft, mirroring `syncPost`: create assigns the
    /// server id via the idempotency key; updates chain `expectedVersion`
    /// from the last acknowledged response, so a healthy single-device
    /// flow never self-conflicts (DESIGN.md §1.4).
    @discardableResult
    private func syncInMail(id: String) async -> Bool {
        guard inMailSyncEnabled, let familyRemote, accountID != nil else { return true }
        let key = "inmail:\(id)"
        guard !syncingIDs.contains(key), let snapshot = inMails.first(where: { $0.id == id }),
              snapshot.syncState != .conflict else { return false }
        let payload = Self.inMailPayload(snapshot)
        syncingIDs.insert(key)
        defer { syncingIDs.remove(key) }
        do {
            let server = snapshot.serverID == nil ? try await familyRemote.createInMail(snapshot) : try await familyRemote.updateInMail(snapshot)
            guard let index = inMails.firstIndex(where: { $0.id == id }) else {
                // Discarded while the write was in flight: remove the
                // just-created server record through the replay queue.
                pendingDeletes.removeAll { $0.serverID == server.id && $0.family == "inmail" }
                pendingDeletes.append(DeleteMutation(serverID: server.id, expectedVersion: server.version, family: "inmail"))
                _ = persist()
                replayDeletesSoon()
                return true
            }
            let currentPayload = Self.inMailPayload(inMails[index])
            inMails[index].serverID = server.id
            inMails[index].serverVersion = server.version
            inMails[index].serverUpdatedAt = server.updatedAt
            inMails[index].state = server.state
            inMails[index].sentMessageID = server.sentMessageID
            inMails[index].syncConflict = nil
            inMails[index].syncState = currentPayload == payload ? .synced : .pending
            syncError = nil
            _ = persist()
            if currentPayload != payload {
                Task { [weak self] in _ = await self?.syncInMail(id: id) }
            }
            return currentPayload == payload
        } catch let api as APIError where Self.isConflict(api) {
            if snapshot.serverID == nil,
               let recovered = (try? await familyRemote.allInMailDrafts())?.first(where: { $0.idempotencyKey == snapshot.idempotencyKey }),
               let index = inMails.firstIndex(where: { $0.id == id }) {
                inMails[index].serverID = recovered.id
                inMails[index].serverVersion = recovered.version
                inMails[index].serverUpdatedAt = recovered.updatedAt
                inMails[index].syncState = .pending
                _ = persist()
                Task { [weak self] in _ = await self?.syncInMail(id: id) }
                return false
            }
            if let serverID = snapshot.serverID, let server = try? await familyRemote.inMailDraft(id: serverID),
               let index = inMails.firstIndex(where: { $0.id == id }) {
                if server.state == "editing", Self.inMailPayload(server) == payload {
                    inMails[index].serverVersion = server.version
                    inMails[index].serverUpdatedAt = server.updatedAt
                    inMails[index].syncConflict = nil
                    inMails[index].syncState = .synced
                    syncError = nil
                    _ = persist()
                    return true
                }
                inMails[index].syncState = .conflict
                inMails[index].syncConflict = InMailDraftSyncConflict(server: server, detectedAt: Date())
                syncError = "This draft has a newer server revision. Your local edit has been preserved."
                _ = persist()
            } else {
                // Includes the per-account cap (200, DESIGN.md §3): the
                // server's message names it and surfaces here honestly.
                syncError = api.userFacingMessage
            }
            return false
        } catch {
            if let index = inMails.firstIndex(where: { $0.id == id }), inMails[index].syncState != .conflict {
                inMails[index].syncState = .pending
            }
            syncError = (error as? APIError)?.userFacingMessage ?? "Drafts will sync when the connection recovers."
            _ = persist()
            return false
        }
    }

    /// Push one Story draft. Media first (§4.2): local-only media uploads
    /// through the attachments service and the local ref is replaced by
    /// the returned attachment_id; only then is the draft pushed and
    /// marked synced. An upload failure leaves the draft dirty with a
    /// surfaced sync error — never a half-synced draft.
    @discardableResult
    private func syncStory(id: String) async -> Bool {
        guard storySyncEnabled, let familyRemote, let boundAccountID = accountID else { return true }
        let key = "story:\(id)"
        guard !syncingIDs.contains(key), let snapshot = stories.first(where: { $0.id == id }),
              snapshot.syncState != .conflict else { return false }
        syncingIDs.insert(key)
        defer { syncingIDs.remove(key) }
        var current = snapshot
        if let media = current.media, media.remoteAttachmentID == nil {
            do {
                let attachmentID = try await familyRemote.uploadAttachment(
                    media: media, fileURL: mediaStore.fileURL(media), expectedAccountID: boundAccountID)
                guard let index = stories.firstIndex(where: { $0.id == id }) else { return false }
                var bound = media
                bound.remoteAttachmentID = attachmentID
                bound.uploadState = .ready
                bound.uploadSessionID = nil
                bound.pendingAttachmentID = nil
                stories[index].media = bound
                _ = persist()
                current = stories[index]
            } catch {
                if let index = stories.firstIndex(where: { $0.id == id }), stories[index].syncState != .conflict {
                    stories[index].syncState = .failed
                }
                syncError = "Story media couldn’t upload. The draft stays on this device and will retry."
                _ = persist()
                return false
            }
        }
        guard let payload = Self.storyPayload(current) else {
            // No media at all: the §1.2 contract requires exactly one
            // media item, so a caption-only story draft has no server
            // representation in v1 and stays local-only.
            if current.serverID == nil, let index = stories.firstIndex(where: { $0.id == id }) {
                stories[index].syncState = .localOnly
                _ = persist()
            }
            return false
        }
        do {
            let server = current.serverID == nil ? try await familyRemote.createStory(current) : try await familyRemote.updateStory(current)
            guard let index = stories.firstIndex(where: { $0.id == id }) else {
                pendingDeletes.removeAll { $0.serverID == server.id && $0.family == "story" }
                pendingDeletes.append(DeleteMutation(serverID: server.id, expectedVersion: server.version, family: "story"))
                _ = persist()
                replayDeletesSoon()
                return true
            }
            let currentPayload = Self.storyPayload(stories[index])
            stories[index].serverID = server.id
            stories[index].serverVersion = server.version
            stories[index].serverUpdatedAt = server.updatedAt
            stories[index].state = server.state
            stories[index].publishedStoryID = server.publishedStoryID
            stories[index].syncConflict = nil
            stories[index].syncState = currentPayload == payload ? .synced : .pending
            syncError = nil
            _ = persist()
            if currentPayload != payload {
                Task { [weak self] in _ = await self?.syncStory(id: id) }
            }
            return currentPayload == payload
        } catch let api as APIError where Self.isConflict(api) {
            if current.serverID == nil,
               let recovered = (try? await familyRemote.allStoryDrafts())?.first(where: { $0.idempotencyKey == current.idempotencyKey }),
               let index = stories.firstIndex(where: { $0.id == id }) {
                stories[index].serverID = recovered.id
                stories[index].serverVersion = recovered.version
                stories[index].serverUpdatedAt = recovered.updatedAt
                stories[index].syncState = .pending
                _ = persist()
                Task { [weak self] in _ = await self?.syncStory(id: id) }
                return false
            }
            if let serverID = current.serverID, let server = try? await familyRemote.storyDraft(id: serverID),
               let index = stories.firstIndex(where: { $0.id == id }) {
                if server.state == "editing", Self.storyPayload(server) == payload {
                    stories[index].serverVersion = server.version
                    stories[index].serverUpdatedAt = server.updatedAt
                    stories[index].syncConflict = nil
                    stories[index].syncState = .synced
                    syncError = nil
                    _ = persist()
                    return true
                }
                stories[index].syncState = .conflict
                stories[index].syncConflict = StoryDraftSyncConflict(server: server, detectedAt: Date())
                syncError = "This draft has a newer server revision. Your local edit has been preserved."
                _ = persist()
            } else {
                // Includes the per-account cap (100, DESIGN.md §3).
                syncError = api.userFacingMessage
            }
            return false
        } catch {
            if let index = stories.firstIndex(where: { $0.id == id }), stories[index].syncState != .conflict {
                stories[index].syncState = .pending
            }
            syncError = (error as? APIError)?.userFacingMessage ?? "Drafts will sync when the connection recovers."
            _ = persist()
            return false
        }
    }

    // MARK: Conflict resolution (families)

    func resolveInMailConflictUsingServer(id: String) {
        guard let index = inMails.firstIndex(where: { $0.id == id }), let conflict = inMails[index].syncConflict else { return }
        inMails[index] = localInMail(from: conflict.server, localID: id, preserving: inMails[index])
        syncError = nil
        _ = persist()
    }

    func resolveInMailConflictKeepingLocal(id: String) {
        guard let index = inMails.firstIndex(where: { $0.id == id }), let conflict = inMails[index].syncConflict else { return }
        let serverCopy = localInMail(from: conflict.server, localID: conflict.server.id, preserving: nil)
        var local = inMails[index]
        local.serverID = nil
        local.serverVersion = nil
        local.serverUpdatedAt = nil
        local.state = "editing"
        local.sentMessageID = nil
        local.idempotencyKey = UUID().uuidString
        local.syncConflict = nil
        local.syncState = .pending
        inMails[index] = local
        if !inMails.contains(where: { $0.id == serverCopy.id || $0.serverID == serverCopy.serverID }) {
            inMails.append(serverCopy)
        }
        syncError = nil
        _ = persist()
        Task { [weak self] in _ = await self?.syncInMail(id: id) }
    }

    func resolveStoryConflictUsingServer(id: String) {
        guard let index = stories.firstIndex(where: { $0.id == id }), let conflict = stories[index].syncConflict else { return }
        stories[index] = localStory(from: conflict.server, localID: id, preserving: stories[index])
        syncError = nil
        _ = persist()
    }

    func resolveStoryConflictKeepingLocal(id: String) {
        guard let index = stories.firstIndex(where: { $0.id == id }), let conflict = stories[index].syncConflict else { return }
        let serverCopy = localStory(from: conflict.server, localID: conflict.server.id, preserving: nil)
        var local = stories[index]
        local.serverID = nil
        local.serverVersion = nil
        local.serverUpdatedAt = nil
        local.state = "editing"
        local.publishedStoryID = nil
        local.idempotencyKey = UUID().uuidString
        local.syncConflict = nil
        local.syncState = .pending
        stories[index] = local
        if !stories.contains(where: { $0.id == serverCopy.id || $0.serverID == serverCopy.serverID }) {
            stories.append(serverCopy)
        }
        syncError = nil
        _ = persist()
        Task { [weak self] in _ = await self?.syncStory(id: id) }
    }

    // MARK: Atomic send / publish from draft (§1.3)

    /// Sends a synced In-Mail draft through the server's atomic
    /// send-from-draft endpoint — never send-then-delete. Send-as
    /// (external) drafts return `.notApplicable`: they keep the existing
    /// direct send path, whose mailbox-credential flow the draft contract
    /// does not cover.
    func sendInMailDraft(id: String) async -> DraftAtomicSendOutcome {
        guard inMailSyncEnabled, let familyRemote, accountID != nil,
              let draft = inMails.first(where: { $0.id == id }), !draft.isExternal else { return .notApplicable }
        _ = flush()
        for _ in 0..<3 {
            if await syncInMail(id: id), inMails.first(where: { $0.id == id })?.syncState == .synced { break }
            if inMails.first(where: { $0.id == id })?.syncState == .conflict { break }
            try? await Task.sleep(for: .milliseconds(80))
        }
        guard let local = inMails.first(where: { $0.id == id }) else { return .failed }
        guard local.syncConflict == nil else {
            syncError = DraftSyncError.conflict.errorDescription
            return .failed
        }
        guard let serverID = local.serverID, let version = local.serverVersion, local.syncState == .synced else {
            return .failed
        }
        do {
            let sent = try await familyRemote.sendInMail(id: serverID, expectedVersion: version)
            inMails.removeAll { $0.id == id }
            syncError = nil
            _ = persist()
            return .sent(sent.sentMessageID ?? "")
        } catch {
            // The send endpoint is exactly-once: if its response was lost
            // after commit, recover the terminal state instead of
            // issuing a second send.
            guard let recovered = try? await familyRemote.inMailDraft(id: serverID),
                  recovered.state == "sent", let messageID = recovered.sentMessageID else {
                syncError = (error as? APIError)?.userFacingMessage ?? "Couldn’t send the draft."
                return .failed
            }
            inMails.removeAll { $0.id == id }
            syncError = nil
            _ = persist()
            return .sent(messageID)
        }
    }

    /// Publishes a synced Story draft through the server's atomic
    /// publish-from-draft endpoint. (The story editor's own publish keeps
    /// its baked-image path — overlays are rendered into the image
    /// client-side and the draft model does not persist overlay layers;
    /// this path publishes the draft exactly as synced.)
    func publishStoryDraft(id: String, closeFriendsEnabled: Bool = false) async -> DraftAtomicSendOutcome {
        guard storySyncEnabled, let familyRemote, accountID != nil,
              let draft = stories.first(where: { $0.id == id }) else { return .notApplicable }
        // Audit 14: the same fail-closed decision as the composer, before
        // any sync or publish request. The sync below always PATCHes, so a
        // draft synced by an older build gains its top-level audience (and
        // keeps its document caption) before the atomic publish.
        if let message = StoryPublishAudience.decision(visibility: draft.visibility, closeFriendsEnabled: closeFriendsEnabled).blockedMessage {
            syncError = message
            return .failed
        }
        _ = flush()
        for _ in 0..<3 {
            if await syncStory(id: id), stories.first(where: { $0.id == id })?.syncState == .synced { break }
            if stories.first(where: { $0.id == id })?.syncState == .conflict { break }
            try? await Task.sleep(for: .milliseconds(80))
        }
        guard let local = stories.first(where: { $0.id == id }) else { return .failed }
        guard local.syncConflict == nil else {
            syncError = DraftSyncError.conflict.errorDescription
            return .failed
        }
        guard let serverID = local.serverID, let version = local.serverVersion, local.syncState == .synced else {
            return .failed
        }
        do {
            let published = try await familyRemote.publishStory(id: serverID, expectedVersion: version)
            removeLocalStory(id: id)
            syncError = nil
            _ = persist()
            return .sent(published.publishedStoryID ?? "")
        } catch {
            guard let recovered = try? await familyRemote.storyDraft(id: serverID),
                  recovered.state == "published", let storyID = recovered.publishedStoryID else {
                syncError = (error as? APIError)?.userFacingMessage ?? "Couldn’t publish the draft."
                return .failed
            }
            removeLocalStory(id: id)
            syncError = nil
            _ = persist()
            return .sent(storyID)
        }
    }

    // MARK: Sign-out push (§5)

    /// Pushes every dirty draft in all three families plus the pending
    /// deletes. Used by the sign-out path's time-boxed flush; ordinary
    /// sync stays opportunistic (§4.2).
    func pushAllDirtyDrafts() async {
        guard accountID != nil else { return }
        await replayDeletes()
        for id in posts.filter({ $0.syncState == .pending }).map(\.id) {
            if Task.isCancelled { return }
            _ = await syncPost(id: id)
        }
        for id in inMails.filter({ $0.syncState == .pending || $0.syncState == .failed }).map(\.id) {
            if Task.isCancelled { return }
            _ = await syncInMail(id: id)
        }
        for id in stories.filter({ $0.syncState == .pending || $0.syncState == .failed }).map(\.id) {
            if Task.isCancelled { return }
            _ = await syncStory(id: id)
        }
    }

    /// The sign-out flush's new step (DESIGN.md §5): a time-boxed
    /// best-effort push of dirty drafts ahead of the account-change
    /// purge. Bounded, cancellable by the funnel's sequencing, silent on
    /// failure — the purge itself is unchanged, and an edit that never
    /// pushed is still lost there (the named §5 residual).
    func pushDirtyDraftsBeforeSignOut(timeoutSeconds: TimeInterval = 5) async {
        _ = flush()
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [weak self] in await self?.pushAllDirtyDrafts() }
            group.addTask { try? await Task.sleep(for: .seconds(timeoutSeconds)) }
            _ = await group.next()
            group.cancelAll()
        }
    }

    // MARK: Materialisation (§4.3)

    private func localInMail(from server: GreenfieldInMailDraft, localID: String, preserving existing: PersistedInMailDraft?) -> PersistedInMailDraft {
        var toHandle = ""
        var isExternal = false
        var toEmailText = ""
        var ccEmailText = ""
        if let existing, GreenfieldFamilyDraftRepository.recipients(of: existing) == server.recipients {
            // The server holds the same addressing: keep the composer's
            // own To/Cc split, which the flat recipients list cannot
            // represent.
            toHandle = existing.toHandle
            isExternal = existing.isExternal
            toEmailText = existing.toEmailText
            ccEmailText = existing.ccEmailText
        } else if server.recipients.count == 1, !server.recipients[0].contains("@") {
            toHandle = server.recipients[0]
        } else if !server.recipients.isEmpty {
            isExternal = true
            toEmailText = server.recipients.joined(separator: ", ")
        }
        return PersistedInMailDraft(
            id: localID, toHandle: toHandle, subject: server.subject ?? "", body: server.body,
            lastEdited: server.updatedAt, isExternal: isExternal, toEmailText: toEmailText, ccEmailText: ccEmailText,
            attachmentIDs: server.attachments.map(\.attachmentID),
            serverID: server.id, serverVersion: server.version, serverUpdatedAt: server.updatedAt,
            state: server.state, sentMessageID: server.sentMessageID,
            idempotencyKey: server.idempotencyKey ?? existing?.idempotencyKey ?? UUID().uuidString,
            syncState: .synced
        )
    }

    private func localStory(from server: GreenfieldStoryDraft, localID: String, preserving existing: StoryDraft?) -> StoryDraft {
        let media: CreationMedia = {
            if let cached = existing?.media, cached.remoteAttachmentID == server.mediaAttachmentID { return cached }
            return CreationMedia(
                id: server.mediaAttachmentID,
                kind: server.mediaKind == "video" ? .video : .image,
                filename: "greenfield-\(server.mediaAttachmentID)", altText: "",
                pixelWidth: nil, pixelHeight: nil, byteCount: nil, duration: nil,
                sensitive: false, remoteAttachmentID: server.mediaAttachmentID, uploadState: .ready
            )
        }()
        return StoryDraft(
            id: localID, mediaAssetIDs: [server.mediaAttachmentID],
            caption: server.overlayCaption ?? "", lastEdited: server.updatedAt,
            media: media, visibility: server.overlayVisibility,
            serverID: server.id, serverVersion: server.version, serverUpdatedAt: server.updatedAt,
            state: server.state, publishedStoryID: server.publishedStoryID,
            idempotencyKey: server.idempotencyKey ?? existing?.idempotencyKey ?? UUID().uuidString,
            syncState: .synced
        )
    }

    private func removeLocalStory(id: String) {
        if let existing = stories.first(where: { $0.id == id }), let media = existing.media,
           !media.filename.hasPrefix("greenfield-") {
            mediaStore.remove(media)
        }
        stories.removeAll { $0.id == id }
        cleanupMedia()
    }

    private func localDraft(from server: GreenfieldPostDraft, localID: String, preserving existing: PostDraft?) -> PostDraft {
        let media = server.content.map { content -> CreationMedia in
            if let cached = existing?.media.first(where: { $0.remoteAttachmentID == content.attachmentID }) { return cached }
            return CreationMedia(
                id: content.attachmentID,
                kind: CreationMedia.Kind(rawValue: content.type) ?? .document,
                filename: "greenfield-\(content.attachmentID)", altText: content.caption ?? "",
                pixelWidth: nil, pixelHeight: nil, byteCount: nil, duration: nil,
                sensitive: false, remoteAttachmentID: content.attachmentID, uploadState: .ready
            )
        }
        let kind: CreationKind = media.count > 1 ? .carousel : {
            switch media.first?.kind {
            case .image: return .photo
            case .video: return .video
            case .audio: return .audio
            default: return .post
            }
        }()
        return PostDraft(
            id: localID, accountID: accountID, creationKind: kind.rawValue, text: server.text,
            mediaReferences: media.map(\.id), media: media,
            audience: server.audience, altTextByMediaID: Dictionary(media.map { ($0.id, $0.altText) }, uniquingKeysWith: { first, _ in first }),
            lastEdited: server.updatedAt, state: server.state,
            idempotencyKey: server.idempotencyKey ?? existing?.idempotencyKey ?? UUID().uuidString,
            originPath: existing?.originPath, feed: server.feed, replyPermission: server.replyPermission,
            publishToATProto: server.publishToATProto, serverID: server.id, serverVersion: server.version,
            serverUpdatedAt: server.updatedAt, publishedPostID: server.publishedPostID,
            scheduledAt: server.scheduledAt,
            // A server copy replacing a known local draft keeps that
            // draft's local identity binding and place/warning; a
            // genuinely new server draft was authored as primary.
            actingActorId: existing?.actingActorId, location: existing?.location,
            contentWarning: existing?.contentWarning, sensitive: existing?.sensitive ?? false,
            syncState: .synced
        )
    }

    // MARK: - Persistence

    private var filename: String {
        if let accountID, !accountID.isEmpty { return "accounts/\(sanitize(accountID))/draft-index.json" }
        return "draft-index.json"
    }

    private var syncFilename: String {
        if let accountID, !accountID.isEmpty { return "accounts/\(sanitize(accountID))/draft-sync.json" }
        return "draft-sync.json"
    }

    private func schedule(id: String, debounce: Bool, work: @escaping @MainActor () -> Void) {
        cancelPending(id: id)
        showSavedIndicator = false
        if !debounce { work(); return }
        pendingWrites[id] = work
        autosaveTasks[id] = Task { @MainActor in
            try? await Task.sleep(nanoseconds: autosaveNanoseconds)
            guard !Task.isCancelled else { return }
            work()
            pendingWrites[id] = nil
            autosaveTasks[id] = nil
        }
    }

    private func cancelPending(id: String) {
        autosaveTasks.removeValue(forKey: id)?.cancel()
        pendingWrites[id] = nil
    }

    private func writePost(_ draft: PostDraft) {
        var next = draft
        next.lastEdited = Date()
        if next.accountID == nil { next.accountID = accountID }
        guard belongsToCurrentAccount(next.accountID) else { return }
        if let existing = posts.first(where: { $0.id == next.id }) {
            // Feed and the ATProto flag have no composer setter, and
            // the server and sync fields below are store-owned, so
            // those are preserved from the stored copy. Find 402:
            // replyPermission is NOT -- the composer carries the real
            // choice, and preserving it here silently undid the pill
            // on every autosave even after upsertPost stopped doing so.
            next.feed = existing.feed
            next.publishToATProto = existing.publishToATProto
            next.serverID = existing.serverID
            next.serverVersion = existing.serverVersion
            next.serverUpdatedAt = existing.serverUpdatedAt
            next.publishedPostID = existing.publishedPostID
            next.syncConflict = existing.syncConflict
            next.syncState = existing.syncState == .conflict ? .conflict : (accountID == nil || !syncEnabled ? .localOnly : .pending)
        }
        checkpointIfDue(previous: posts.first { $0.id == next.id }, next: next)
        if let index = posts.firstIndex(where: { $0.id == next.id }) { posts[index] = next } else { posts.append(next) }
        if persist() { markSaved() }
        if syncEnabled, next.syncState == .pending { Task { [weak self] in _ = await self?.syncPost(id: next.id) } }
        ModulaLog.app.info("draft.autosave kind=post count=\(self.posts.count, privacy: .public)")
    }

    private func writeInMail(_ draft: PersistedInMailDraft) {
        var next = draft
        next.lastEdited = Date()
        if let existing = inMails.first(where: { $0.id == next.id }) {
            next.serverID = existing.serverID
            next.serverVersion = existing.serverVersion
            next.serverUpdatedAt = existing.serverUpdatedAt
            next.state = existing.state
            next.sentMessageID = existing.sentMessageID
            next.idempotencyKey = existing.idempotencyKey
            next.syncConflict = existing.syncConflict
            next.syncState = existing.syncState == .conflict ? .conflict : (accountID == nil || !inMailSyncEnabled ? .localOnly : .pending)
        } else {
            next.syncState = accountID == nil || !inMailSyncEnabled ? .localOnly : .pending
        }
        if let index = inMails.firstIndex(where: { $0.id == next.id }) { inMails[index] = next } else { inMails.append(next) }
        if persist() { markSaved() }
        if inMailSyncEnabled, next.syncState == .pending { Task { [weak self] in _ = await self?.syncInMail(id: next.id) } }
        ModulaLog.app.info("draft.autosave kind=inmail count=\(self.inMails.count, privacy: .public)")
    }

    private func writeStory(_ draft: StoryDraft) {
        var next = draft
        next.lastEdited = Date()
        if let existing = stories.first(where: { $0.id == next.id }) {
            next.serverID = existing.serverID
            next.serverVersion = existing.serverVersion
            next.serverUpdatedAt = existing.serverUpdatedAt
            next.state = existing.state
            next.publishedStoryID = existing.publishedStoryID
            next.idempotencyKey = existing.idempotencyKey
            next.syncConflict = existing.syncConflict
            // A restored draft's media binding lives on the server copy's
            // CreationMedia; if the editor hands back media without the
            // binding, carry it over so the draft stays pushable.
            if next.media?.remoteAttachmentID == nil, let bound = existing.media?.remoteAttachmentID {
                next.media?.remoteAttachmentID = bound
                next.media?.uploadState = .ready
            }
            next.syncState = existing.syncState == .conflict ? .conflict : (accountID == nil || !storySyncEnabled ? .localOnly : .pending)
        } else {
            next.syncState = accountID == nil || !storySyncEnabled ? .localOnly : .pending
        }
        if let index = stories.firstIndex(where: { $0.id == next.id }) { stories[index] = next } else { stories.append(next) }
        if persist() { markSaved() }
        if storySyncEnabled, next.syncState == .pending { Task { [weak self] in _ = await self?.syncStory(id: next.id) } }
        ModulaLog.app.info("draft.autosave kind=story count=\(self.stories.count, privacy: .public)")
    }

    private func markSaved() {
        lastSavedAt = Date()
        showSavedIndicator = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            showSavedIndicator = false
        }
    }

    private func load() {
        if let data = try? fileStore.loadData(filename: filename),
           let decoded = try? JSONDecoder().decode(DraftIndex.self, from: data) {
            posts = accountID.map { id in decoded.posts.filter { $0.accountID == nil || $0.accountID == id } } ?? decoded.posts
            inMails = decoded.inMails
            stories = decoded.stories
        } else { posts = []; inMails = []; stories = [] }
        if let data = try? fileStore.loadData(filename: syncFilename),
           let decoded = try? JSONDecoder().decode(SyncCache.self, from: data) {
            pendingDeletes = decoded.deletes
        } else { pendingDeletes = [] }
        loadTimeArchive()
    }

    @discardableResult
    private func persist() -> Bool {
        let index = DraftIndex(posts: posts, inMails: inMails, stories: stories)
        do {
            try fileStore.saveData(try JSONEncoder().encode(index), filename: filename)
            try fileStore.saveData(try JSONEncoder().encode(SyncCache(deletes: pendingDeletes)), filename: syncFilename)
            try fileStore.saveData(try JSONEncoder().encode(timeArchive), filename: timeFilename)
            saveError = nil
            return true
        } catch {
            showSavedIndicator = false
            saveError = "Couldn’t save your draft cache on this iPhone. Free up storage and try again."
            return false
        }
    }

    private func removeLocalPost(id: String, removeMedia: Bool) {
        let existing = posts.first { $0.id == id } ?? pendingPosts[id]
        posts.removeAll { $0.id == id }
        pendingPosts[id] = nil
        if removeMedia, let existing {
            let localMedia = existing.media.filter { $0.filename.hasPrefix("greenfield-") == false }
            mediaStore.remove(ids: localMedia.map(\.id) + existing.mediaReferences, from: localMedia)
        }
        cleanupMedia()
    }

    private func cleanupMedia() {
        guard let accountID else { return }
        let referenced = Set((posts + Array(pendingPosts.values)).flatMap { $0.media.map(\.id) + $0.mediaReferences }
            + stories.flatMap { $0.mediaAssetIDs + ($0.media.map { [$0.id] } ?? []) })
            .union(timeArchive.referencedMediaIDs)
        mediaStore.cleanupOrphans(referenced: referenced, accountID: accountID)
    }

    private func sanitize(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let filtered = value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let result = String(filtered)
        return result.isEmpty ? "_unknown" : result
    }

    private static func audienceKey(_ accountID: String) -> String { "modula.creation.lastAudience.\(accountID)" }
    private static func isConflict(_ error: APIError) -> Bool {
        if case .rejected(409, _) = error { return true }
        return false
    }
    private static func isNotFound(_ error: APIError) -> Bool {
        if case .rejected(404, _) = error { return true }
        return false
    }
}

// MARK: - Slice C: time machine, offline queue, captures, reminders
//
// In this file on purpose: these methods are part of the one draft
// engine (the same account folder, the same persist, the same media
// cleanup and the same sync), not a second store beside it. Models and
// pure logic live in `DraftTimeMachine.swift`.

struct DraftBranchResult: Equatable, Sendable {
    var draftID: String
    var label: String
    /// Media that only existed as a server attachment of the original
    /// draft. A branch cannot share that attachment — the server
    /// reserves it for one draft — so it is left behind and named.
    var droppedMediaCount: Int
}

extension DraftStore {

    var timeFilename: String {
        if let accountID, !accountID.isEmpty { return "accounts/\(sanitize(accountID))/draft-time.json" }
        return "draft-time.json"
    }

    func loadTimeArchive() {
        if let data = try? fileStore.loadData(filename: timeFilename),
           let decoded = try? JSONDecoder().decode(DraftTimeArchive.self, from: data) {
            timeArchive = decoded
            timeArchive.deleted = DraftTimeMachineLogic.retainedDeleted(decoded.deleted, now: Date())
        } else {
            timeArchive = DraftTimeArchive()
        }
    }

    // MARK: Versions

    func versions(for draftID: String) -> [DraftVersion] {
        timeArchive.versions.filter { $0.draftID == draftID }.sorted { $0.createdAt > $1.createdAt }
    }

    /// Records `draft` as a checkpoint unless the newest checkpoint
    /// already holds exactly this content.
    func checkpoint(_ draft: PostDraft, reason: String, now: Date = Date()) {
        guard draft.hasContent else { return }
        if let latest = versions(for: draft.id).first,
           DraftTimeMachineLogic.sameContent(latest.snapshot, draft) { return }
        timeArchive.versions.append(DraftVersion(
            id: UUID().uuidString, draftID: draft.id, createdAt: now,
            reason: reason, snapshot: draft
        ))
        timeArchive.versions = DraftTimeMachineLogic.trimmedVersions(timeArchive.versions)
    }

    /// The autosave hook: the words being replaced are checkpointed, at
    /// most every two minutes, so history is useful rather than a
    /// keystroke log.
    func checkpointIfDue(previous: PostDraft?, next: PostDraft, now: Date = Date()) {
        guard let previous,
              DraftTimeMachineLogic.shouldCheckpoint(
                previous: previous, next: next,
                lastVersionAt: versions(for: next.id).first?.createdAt, now: now
              ) else { return }
        checkpoint(previous, reason: "Autosave", now: now)
    }

    @discardableResult
    func saveVersionNow(id: String) -> Bool {
        guard let draft = postDraft(id: id), draft.hasContent else { return false }
        checkpoint(draft, reason: "Saved by you")
        return persist()
    }

    /// Restoring is itself undoable: the current words are checkpointed
    /// first, and the draft keeps its server binding and idempotency key
    /// so sync updates the same server draft instead of forking it.
    @discardableResult
    func restoreVersion(_ version: DraftVersion) -> Bool {
        guard let current = postDraft(id: version.draftID) else { return false }
        checkpoint(current, reason: "Before restoring")
        var restored = version.snapshot
        restored.id = current.id
        restored.accountID = current.accountID
        restored.idempotencyKey = current.idempotencyKey
        restored.state = CreationState.editing.rawValue
        restored.syncConflict = current.syncConflict
        upsertPost(restored, debounce: false)
        return persist()
    }

    // MARK: Branches

    func branchMeta(for draftID: String) -> DraftBranchMeta? {
        timeArchive.branches.first { $0.draftID == draftID }
    }

    /// "Version B of …" for a branch, nil for an ordinary draft.
    func branchLabel(for draftID: String) -> String? {
        branchMeta(for: draftID).map { "Version \($0.label)" }
    }

    func branches(of draftID: String) -> [DraftBranchMeta] {
        let root = branchMeta(for: draftID)?.rootID ?? draftID
        return timeArchive.branches.filter { $0.rootID == root }.sorted { $0.createdAt < $1.createdAt }
    }

    /// Forks a post draft into an independent draft that syncs on its
    /// own. Local media files are copied under new ids — sharing a file
    /// or a server attachment would let deleting one version break the
    /// other — and server-only media is dropped and counted, never
    /// silently shared.
    func createBranch(from draftID: String) -> DraftBranchResult? {
        guard let source = postDraft(id: draftID), source.hasContent, let accountID else { return nil }
        var copied: [CreationMedia] = []
        var dropped = 0
        for item in source.media {
            guard !item.filename.hasPrefix("greenfield-"),
                  let data = try? mediaStore.read(item),
                  var copy = try? mediaStore.importData(
                    data, accountID: accountID, kind: item.kind,
                    mimeType: item.mimeType ?? "application/octet-stream",
                    originalFilename: item.originalFilename ?? URL(fileURLWithPath: item.filename).lastPathComponent,
                    width: item.pixelWidth, height: item.pixelHeight,
                    duration: item.duration, pageCount: item.pageCount
                  ) else {
                dropped += 1
                continue
            }
            copy.altText = item.altText
            copy.sensitive = item.sensitive
            copied.append(copy)
        }
        var branch = source
        branch.id = UUID().uuidString
        branch.idempotencyKey = UUID().uuidString
        branch.serverID = nil
        branch.serverVersion = nil
        branch.serverUpdatedAt = nil
        branch.publishedPostID = nil
        branch.syncConflict = nil
        branch.scheduledAt = nil
        branch.state = CreationState.editing.rawValue
        branch.media = copied
        branch.mediaReferences = copied.map(\.id)
        branch.altTextByMediaID = Dictionary(uniqueKeysWithValues: copied.compactMap {
            $0.hasAltText ? ($0.id, $0.altText) : nil
        })
        branch.lastEdited = Date()
        // A media-only draft whose media only exists on the server has
        // nothing a branch can hold; refuse rather than record a branch
        // that was never stored.
        guard branch.hasContent else { return nil }
        let root = branchMeta(for: draftID)?.rootID ?? draftID
        let label = DraftTimeMachineLogic.branchLabel(
            existingBranchCount: timeArchive.branches.filter { $0.rootID == root }.count
        )
        timeArchive.branches.append(DraftBranchMeta(
            draftID: branch.id, rootID: root, label: label, createdAt: Date()
        ))
        upsertPost(branch, debounce: false)
        _ = persist()
        return DraftBranchResult(draftID: branch.id, label: label, droppedMediaCount: dropped)
    }

    // MARK: Recently deleted

    var deletedDrafts: [DeletedDraft] {
        timeArchive.deleted.sorted { $0.deletedAt > $1.deletedAt }
    }

    func keepForRecovery(_ payload: DeletedDraftPayload, now: Date = Date()) {
        timeArchive.deleted.removeAll { $0.payload.draftID == payload.draftID && $0.payload.kind == payload.kind }
        timeArchive.deleted.append(DeletedDraft(id: UUID().uuidString, deletedAt: now, payload: payload))
        timeArchive.deleted = DraftTimeMachineLogic.retainedDeleted(timeArchive.deleted, now: now)
    }

    /// Restores a deleted draft as a fresh draft. The server copy was
    /// really deleted, so the restored draft gets a new idempotency key
    /// and no server binding, and media that only existed on the server
    /// is not pretended back into existence.
    @discardableResult
    func restoreDeleted(id: String) -> Bool {
        guard let item = timeArchive.deleted.first(where: { $0.id == id }) else { return false }
        timeArchive.deleted.removeAll { $0.id == id }
        switch item.payload {
        case .post(var draft):
            if posts.contains(where: { $0.id == draft.id }) { draft.id = UUID().uuidString }
            draft.idempotencyKey = UUID().uuidString
            draft.serverID = nil
            draft.serverVersion = nil
            draft.serverUpdatedAt = nil
            draft.publishedPostID = nil
            draft.syncConflict = nil
            draft.state = CreationState.editing.rawValue
            draft.media = draft.media.filter { !$0.filename.hasPrefix("greenfield-") }.map { media in
                var media = media
                media.remoteAttachmentID = nil
                media.uploadSessionID = nil
                media.pendingAttachmentID = nil
                media.uploadState = .readyToUpload
                return media
            }
            draft.mediaReferences = draft.media.map(\.id)
            upsertPost(draft, debounce: false)
        case .inMail(var draft):
            if inMails.contains(where: { $0.id == draft.id }) { draft.id = UUID().uuidString }
            draft.idempotencyKey = UUID().uuidString
            draft.serverID = nil
            draft.serverVersion = nil
            draft.serverUpdatedAt = nil
            draft.sentMessageID = nil
            draft.syncConflict = nil
            draft.state = "editing"
            draft.attachmentIDs = []
            inMails.append(draft)
        case .story(var draft):
            if stories.contains(where: { $0.id == draft.id }) { draft.id = UUID().uuidString }
            draft.idempotencyKey = UUID().uuidString
            draft.serverID = nil
            draft.serverVersion = nil
            draft.serverUpdatedAt = nil
            draft.publishedStoryID = nil
            draft.syncConflict = nil
            draft.state = "editing"
            draft.media?.remoteAttachmentID = nil
            draft.media?.uploadSessionID = nil
            draft.media?.pendingAttachmentID = nil
            stories.append(draft)
        }
        return persist()
    }

    func deleteForever(id: String) {
        timeArchive.deleted.removeAll { $0.id == id }
        _ = persist()
        cleanupMedia()
    }

    /// A draft that published or was scheduled leaves no history behind:
    /// its versions, queue item and reminder go with it, so local media
    /// is not held for a draft that no longer exists.
    func forgetTimeMachine(draftID: String) {
        timeArchive.versions.removeAll { $0.draftID == draftID }
        timeArchive.queue.removeAll { $0.id == draftID }
        if let reminder = timeArchive.reminders.first(where: { $0.draftID == draftID }) {
            UNUserNotificationCenter.current()
                .removePendingNotificationRequests(withIdentifiers: [reminder.identifier])
        }
        timeArchive.reminders.removeAll { $0.draftID == draftID }
    }

    // MARK: Offline publish queue

    var offlineQueue: [OfflinePublishItem] {
        timeArchive.queue.sorted { $0.queuedAt < $1.queuedAt }
    }

    func queuedItem(for draftID: String) -> OfflinePublishItem? {
        timeArchive.queue.first { $0.id == draftID }
    }

    /// Queues a publish that failed for a retryable reason. Returns the
    /// plain refusal when it must not queue (a poll, an empty draft, a
    /// failure retrying cannot fix), nil on success.
    func enqueueOfflinePublish(_ creation: CreationDraft, error: (any Error)?, now: Date = Date()) -> String? {
        if let error, !DraftTimeMachineLogic.isRetryable(error) {
            return "This couldn’t be queued — retrying on its own wouldn’t fix it."
        }
        guard accountID != nil, belongsToCurrentAccount(creation.accountID) else {
            return "Sign in to queue this post."
        }
        let snapshot = postDraft(id: creation.id) ?? PostDraft(creation)
        if let refusal = DraftTimeMachineLogic.queueRefusal(for: snapshot) { return refusal }
        timeArchive.queue.removeAll { $0.id == creation.id }
        timeArchive.queue.append(OfflinePublishItem(
            id: creation.id, snapshot: snapshot, actingActorId: creation.actingActorId,
            queuedAt: now, attempts: 1,
            nextAttemptAt: now.addingTimeInterval(DraftTimeMachineLogic.backoff(attempts: 1)),
            lastError: error.map { ($0 as? APIError)?.userFacingMessage ?? "The connection didn’t get through." },
            blockedReason: nil
        ))
        return persist() ? nil : (saveError ?? "The queue couldn’t be saved on this iPhone.")
    }

    func removeFromOfflineQueue(id: String) {
        timeArchive.queue.removeAll { $0.id == id }
        _ = persist()
    }

    /// Retries due queue items through the ordinary publish path — the
    /// same draft-sync publish or direct create, the same idempotency
    /// key, the same acting identity. Missing media uploads first.
    /// Returns how many posts went out.
    @discardableResult
    func retryOfflineQueue(publisher: PublishingRepository, force: Bool = false, now: Date = Date()) async -> Int {
        guard let boundAccountID = accountID, queueRetryToken == nil else { return 0 }
        let token = UUID()
        queueRetryToken = token
        defer { if queueRetryToken == token { queueRetryToken = nil } }
        var published = 0
        for item in offlineQueue {
            // Bound to the account the retry started under, rechecked
            // at every item and after every await below: a switch
            // mid-retry stops it where it is — nothing posts, blocks,
            // backs off or persists under the next account, and the
            // queued posts stay exactly as they were for their own.
            guard accountID == boundAccountID else { return published }
            guard item.blockedReason == nil, force || item.nextAttemptAt <= now else { continue }
            if let snapshotAccountID = item.snapshot.accountID, !snapshotAccountID.isEmpty,
               snapshotAccountID != boundAccountID {
                blockQueueItem(item.id, reason: "This post belongs to another account, so it wasn’t posted.")
                continue
            }
            guard let current = postDraft(id: item.id) else {
                blockQueueItem(item.id, reason: "The draft is no longer in Drafts, so this wasn’t posted.")
                continue
            }
            if let currentAccountID = current.accountID, !currentAccountID.isEmpty,
               currentAccountID != boundAccountID {
                blockQueueItem(item.id, reason: "This post belongs to another account, so it wasn’t posted.")
                continue
            }
            guard DraftTimeMachineLogic.sameContent(current, item.snapshot) else {
                blockQueueItem(item.id, reason: "You edited this draft after queueing it, so nothing was posted. Open it and post the version you want.")
                continue
            }
            do {
                try await uploadQueuedMedia(draftID: item.id, boundAccountID: boundAccountID)
                guard accountID == boundAccountID else { return published }
                guard let ready = postDraft(id: item.id) else { continue }
                var creation = ready.asCreationDraft(fallbackAccount: boundAccountID)
                creation.accountID = boundAccountID
                creation.idempotencyKey = item.snapshot.idempotencyKey
                // Nil here is the primary actor, recorded at queue time;
                // the direct create sends it as primary explicitly and
                // the draft-sync publish always authors as primary, so
                // a later company or page switch cannot adopt it.
                creation.actingActorId = item.actingActorId
                creation.scheduledAt = nil
                creation.state = .editing
                _ = try await publish(creation, fallback: publisher)
                guard accountID == boundAccountID else { return published }
                timeArchive.queue.removeAll { $0.id == item.id }
                published += 1
            } catch {
                guard accountID == boundAccountID else { return published }
                if let api = error as? APIError, api == .accountChanged { return published }
                if DraftTimeMachineLogic.isRetryable(error) {
                    if let index = timeArchive.queue.firstIndex(where: { $0.id == item.id }) {
                        timeArchive.queue[index].attempts += 1
                        timeArchive.queue[index].nextAttemptAt = Date().addingTimeInterval(
                            DraftTimeMachineLogic.backoff(attempts: timeArchive.queue[index].attempts)
                        )
                        timeArchive.queue[index].lastError =
                            (error as? APIError)?.userFacingMessage ?? "The connection didn’t get through."
                    }
                } else {
                    blockQueueItem(item.id, reason: (error as? APIError)?.userFacingMessage
                        ?? (error as? DraftSyncError)?.localizedDescription
                        ?? "This post needs your attention before it can go out.")
                }
            }
            guard accountID == boundAccountID else { return published }
            _ = persist()
        }
        return published
    }

    private func blockQueueItem(_ id: String, reason: String) {
        guard let index = timeArchive.queue.firstIndex(where: { $0.id == id }) else { return }
        timeArchive.queue[index].blockedReason = reason
        _ = persist()
    }

    private func uploadQueuedMedia(draftID: String, boundAccountID: String) async throws {
        guard let index = posts.firstIndex(where: { $0.id == draftID }) else { return }
        for media in posts[index].media where media.remoteAttachmentID == nil {
            guard !media.filename.hasPrefix("greenfield-"), let familyRemote else {
                throw MediaUploadError.failed
            }
            // Rechecked before the upload as well as after it, and the
            // bound account travels into the uploader: a switch that
            // completes between session creation, a status read and
            // the content PUT refuses the next request on the client
            // actor, so the previous account's queued bytes can never
            // go out under the next session.
            try requireAccount(boundAccountID)
            let attachmentID = try await familyRemote.uploadAttachment(
                media: media, fileURL: mediaStore.fileURL(media), expectedAccountID: boundAccountID
            )
            try requireAccount(boundAccountID)
            guard let at = posts.firstIndex(where: { $0.id == draftID }),
                  let mediaAt = posts[at].media.firstIndex(where: { $0.id == media.id }) else { return }
            posts[at].media[mediaAt].remoteAttachmentID = attachmentID
            posts[at].media[mediaAt].uploadState = .ready
            _ = persist()
        }
    }

    // MARK: Capture inbox

    var captures: [CaptureItem] {
        timeArchive.captures.sorted { $0.createdAt > $1.createdAt }
    }

    @discardableResult
    func addCapture(rawText: String, source: String) -> Bool {
        guard accountID != nil, let parts = DraftTimeMachineLogic.captureParts(rawText) else { return false }
        timeArchive.captures.append(CaptureItem(
            id: UUID().uuidString, createdAt: Date(), text: parts.text,
            urlString: parts.urlString, media: nil,
            source: parts.urlString != nil && source == "Text" ? "Link" : source
        ))
        return persist()
    }

    @discardableResult
    func addCapturePhoto(jpeg: Data, width: Int?, height: Int?, caption: String = "") -> Bool {
        guard let accountID,
              let media = try? mediaStore.importJPEG(jpeg, accountID: accountID, width: width, height: height)
        else { return false }
        timeArchive.captures.append(CaptureItem(
            id: UUID().uuidString, createdAt: Date(),
            text: caption.trimmingCharacters(in: .whitespacesAndNewlines),
            urlString: nil, media: media, source: "Photo"
        ))
        return persist()
    }

    func deleteCapture(id: String) {
        timeArchive.captures.removeAll { $0.id == id }
        _ = persist()
        cleanupMedia()
    }

    /// Turns a capture into an ordinary synced draft and removes it from
    /// the inbox only once the draft is stored. The photo file moves
    /// with it — same private media id, now referenced by the draft.
    func draftFromCapture(id: String) -> String? {
        guard let capture = timeArchive.captures.first(where: { $0.id == id }), let accountID else { return nil }
        let draft = PostDraft(
            id: UUID().uuidString, accountID: accountID,
            creationKind: capture.media == nil ? CreationKind.post.rawValue : CreationKind.photo.rawValue,
            text: capture.text,
            mediaReferences: capture.media.map { [$0.id] } ?? [],
            media: capture.media.map { [$0] } ?? [],
            linkURL: capture.urlString,
            audience: lastAudience().greenfieldValue,
            lastEdited: Date()
        )
        guard draft.hasContent else { return nil }
        upsertPost(draft, debounce: false)
        guard postDraft(id: draft.id) != nil else { return nil }
        timeArchive.captures.removeAll { $0.id == id }
        _ = persist()
        return draft.id
    }

    // MARK: Remind me to finish

    func reminder(for draftID: String) -> DraftFinishReminder? {
        timeArchive.reminders.first { $0.draftID == draftID }
    }

    /// A local notification, asked for only when the person sets a
    /// reminder. The identifier is account-scoped and the account-change
    /// reset removes every pending one, so a reminder can never surface
    /// under the next account. Returns a plain refusal or nil.
    func setFinishReminder(draftID: String, fireAt: Date) async -> String? {
        guard let accountID, let draft = postDraft(id: draftID) else { return "That draft is no longer here." }
        guard fireAt > Date() else { return "Choose a time in the future." }
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        guard granted else {
            return "Notifications are off for Modula, so a reminder can’t reach you. Turn them on in iOS Settings."
        }
        cancelFinishReminder(draftID: draftID)
        let identifier = "draft-finish.\(sanitize(accountID)).\(draftID)"
        let content = UNMutableNotificationContent()
        content.title = "Finish your draft"
        // Never the draft's words: a lock-screen notification is not
        // where an unpublished post belongs.
        content.body = "Your draft is waiting in Drafts."
        _ = draft
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: fireAt
            ),
            repeats: false
        )
        do {
            try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        } catch {
            return "The reminder couldn’t be set on this iPhone."
        }
        timeArchive.reminders.append(DraftFinishReminder(draftID: draftID, fireAt: fireAt, identifier: identifier))
        return persist() ? nil : (saveError ?? "The reminder couldn’t be saved.")
    }

    func cancelFinishReminder(draftID: String) {
        if let existing = reminder(for: draftID) {
            UNUserNotificationCenter.current()
                .removePendingNotificationRequests(withIdentifiers: [existing.identifier])
        }
        timeArchive.reminders.removeAll { $0.draftID == draftID }
        _ = persist()
    }

    func cancelAllFinishReminders() {
        let identifiers = timeArchive.reminders.map(\.identifier)
        if !identifiers.isEmpty {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
        }
    }
}
