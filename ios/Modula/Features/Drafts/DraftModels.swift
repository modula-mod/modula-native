import Foundation

enum DraftKind: String, Codable, Sendable, Hashable, CaseIterable {
    case post
    case inMail
    case story
}

enum DraftSyncState: String, Codable, Sendable, Hashable {
    case localOnly
    case pending
    case synced
    case conflict
    case failed
}

enum DraftSyncError: Error, LocalizedError, Sendable {
    case localSave(String)
    case conflict
    case waiting(String)

    var errorDescription: String? {
        switch self {
        case .localSave(let message), .waiting(let message): message
        case .conflict: "This draft changed on another device. Resolve the conflict before publishing."
        }
    }
}

struct GreenfieldDraftContent: Codable, Equatable, Hashable, Sendable {
    var type: String
    var attachmentID: String
    var caption: String?
}

struct GreenfieldPostDraft: Codable, Equatable, Hashable, Sendable, Identifiable {
    var id: String
    var idempotencyKey: String?
    var text: String
    var feed: String
    var audience: String
    var replyPermission: String
    var content: [GreenfieldDraftContent]
    var publishToATProto: Bool
    var state: String
    var publishedPostID: String?
    /// P13: when the server draft is a scheduled post, when it goes out.
    var scheduledAt: Date? = nil
    var version: Int
    var createdAt: Date
    var updatedAt: Date
}

struct DraftSyncConflict: Codable, Equatable, Hashable, Sendable {
    var server: GreenfieldPostDraft
    var detectedAt: Date
}

/// Drafts Sync (DESIGN.md §1.1): the In-Mail draft wire DTO. Mirrors
/// `GreenfieldPostDraft`'s shape — integer `version` revision counter,
/// idempotency-key create, `state`/`sentMessageID` terminal invariant.
/// The native model carries no reply/thread linkage, so the DTO's
/// threadId/replyToMessageId fields are dropped rather than invented
/// (DESIGN.md §1.1 build-time rule).
struct GreenfieldInMailDraftAttachment: Codable, Equatable, Hashable, Sendable {
    var attachmentID: String
    var position: Int
}

struct GreenfieldInMailDraft: Codable, Equatable, Hashable, Sendable, Identifiable {
    var id: String
    var idempotencyKey: String?
    var recipients: [String]
    var subject: String?
    var body: String
    var attachments: [GreenfieldInMailDraftAttachment]
    var state: String
    var sentMessageID: String?
    var version: Int
    var createdAt: Date
    var updatedAt: Date
}

struct InMailDraftSyncConflict: Codable, Equatable, Hashable, Sendable {
    var server: GreenfieldInMailDraft
    var detectedAt: Date
}

/// Drafts Sync (DESIGN.md §1.2): the Story draft wire DTO. Exactly one
/// primary media item (an attachments-service reference, never bytes);
/// the overlay state travels as one versioned JSON document — v1 of the
/// overlay document carries the native model's caption + visibility.
struct GreenfieldStoryDraft: Codable, Equatable, Hashable, Sendable, Identifiable {
    var id: String
    var idempotencyKey: String?
    var mediaAttachmentID: String
    var mediaKind: String
    var overlaySchemaVersion: Int
    var overlayCaption: String?
    var overlayVisibility: String?
    var state: String
    var publishedStoryID: String?
    var version: Int
    var createdAt: Date
    var updatedAt: Date
}

struct StoryDraftSyncConflict: Codable, Equatable, Hashable, Sendable {
    var server: GreenfieldStoryDraft
    var detectedAt: Date
}

protocol DraftRecord: Identifiable, Sendable {
    var id: String { get }
    var kind: DraftKind { get }
    var lastEdited: Date { get }
    var preview: String { get }
}

struct PostDraft: Codable, Equatable, Hashable, DraftRecord {
    var id: String
    var kind: DraftKind { .post }
    var accountID: String?
    var creationKind: String
    var text: String
    var mediaReferences: [String]
    var media: [CreationMedia]
    var linkURL: String?
    var linkTitle: String?
    var linkDescription: String?
    var poll: PollDraft?
    var audience: String
    var mentions: [MentionDraft]
    var topics: [String]
    var altTextByMediaID: [String: String]
    var lastEdited: Date
    var state: String
    var idempotencyKey: String
    var originPath: String?
    var feed: String
    var replyPermission: String
    var publishToATProto: Bool
    var serverID: String?
    var serverVersion: Int?
    var serverUpdatedAt: Date?
    var publishedPostID: String?
    /// P13: the time this draft is scheduled for, if the user set one.
    /// Local-only: it stays on the draft on this device, but it is stripped
    /// from the draft sync body (the server rejects it as an unknown field),
    /// so a scheduled draft that moves devices loses its schedule intent.
    /// Scheduling sends `publishAt` on POST /v1/me/scheduled-posts instead.
    var scheduledAt: Date? = nil
    /// Local-only draft binding (PR #757 review blocker 1): the identity
    /// this draft was composed under, nil = primary. The server draft
    /// contract has no such field (and its publish always authors as
    /// primary), so this is deliberately absent from the sync body
    /// (GreenfieldDraftRepository.bodyObject builds an allow-list) and
    /// a non-primary draft publishes through direct post create.
    /// Shape is a plain optional actor id so #750's offline queue can
    /// compare it in sameContent / invalidate on switch after rebase.
    var actingActorId: String? = nil
    /// Also local-only, and previously dropped by the same conversion.
    var location: LocationAttachment? = nil
    var contentWarning: String? = nil
    var sensitive: Bool = false
    var syncState: DraftSyncState
    var syncConflict: DraftSyncConflict?

    init(
        id: String,
        accountID: String? = nil,
        creationKind: String = CreationKind.post.rawValue,
        text: String,
        mediaReferences: [String],
        media: [CreationMedia] = [],
        linkURL: String? = nil,
        linkTitle: String? = nil,
        linkDescription: String? = nil,
        poll: PollDraft? = nil,
        audience: String = "",
        mentions: [MentionDraft] = [],
        topics: [String] = [],
        altTextByMediaID: [String: String] = [:],
        lastEdited: Date,
        state: String = CreationState.editing.rawValue,
        idempotencyKey: String = UUID().uuidString,
        originPath: String? = nil,
        feed: String = "following",
        replyPermission: String = "everyone",
        publishToATProto: Bool = false,
        serverID: String? = nil,
        serverVersion: Int? = nil,
        serverUpdatedAt: Date? = nil,
        publishedPostID: String? = nil,
        scheduledAt: Date? = nil,
        actingActorId: String? = nil,
        location: LocationAttachment? = nil,
        contentWarning: String? = nil,
        sensitive: Bool = false,
        syncState: DraftSyncState = .localOnly,
        syncConflict: DraftSyncConflict? = nil
    ) {
        self.id = id
        self.accountID = accountID
        self.creationKind = creationKind
        self.text = text
        self.mediaReferences = mediaReferences
        self.media = media
        self.linkURL = linkURL
        self.linkTitle = linkTitle
        self.linkDescription = linkDescription
        self.poll = poll
        self.audience = audience
        self.mentions = mentions
        self.topics = topics
        self.altTextByMediaID = altTextByMediaID
        self.lastEdited = lastEdited
        self.state = state
        self.idempotencyKey = idempotencyKey
        self.originPath = originPath
        self.feed = feed
        self.replyPermission = replyPermission
        self.publishToATProto = publishToATProto
        self.serverID = serverID
        self.serverVersion = serverVersion
        self.serverUpdatedAt = serverUpdatedAt
        self.publishedPostID = publishedPostID
        self.scheduledAt = scheduledAt
        self.actingActorId = actingActorId
        self.location = location
        self.contentWarning = contentWarning
        self.sensitive = sensitive
        self.syncState = syncState
        self.syncConflict = syncConflict
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        accountID = try c.decodeIfPresent(String.self, forKey: .accountID)
        creationKind = try c.decodeIfPresent(String.self, forKey: .creationKind) ?? CreationKind.post.rawValue
        text = try c.decode(String.self, forKey: .text)
        mediaReferences = try c.decodeIfPresent([String].self, forKey: .mediaReferences) ?? []
        media = try c.decodeIfPresent([CreationMedia].self, forKey: .media) ?? []
        linkURL = try c.decodeIfPresent(String.self, forKey: .linkURL)
        linkTitle = try c.decodeIfPresent(String.self, forKey: .linkTitle)
        linkDescription = try c.decodeIfPresent(String.self, forKey: .linkDescription)
        poll = try c.decodeIfPresent(PollDraft.self, forKey: .poll)
        // Missing or wrongly typed stays unknown (empty): no audience
        // label in the library, Only Me in the composer and on the wire.
        // It was Everyone, so a damaged draft file published publicly.
        audience = ((try? c.decodeIfPresent(String.self, forKey: .audience)) ?? nil) ?? ""
        mentions = try c.decodeIfPresent([MentionDraft].self, forKey: .mentions) ?? []
        topics = try c.decodeIfPresent([String].self, forKey: .topics) ?? []
        altTextByMediaID = try c.decodeIfPresent([String: String].self, forKey: .altTextByMediaID) ?? [:]
        lastEdited = try c.decode(Date.self, forKey: .lastEdited)
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? CreationState.editing.rawValue
        idempotencyKey = try c.decodeIfPresent(String.self, forKey: .idempotencyKey) ?? UUID().uuidString
        originPath = try c.decodeIfPresent(String.self, forKey: .originPath)
        feed = try c.decodeIfPresent(String.self, forKey: .feed) ?? "following"
        replyPermission = try c.decodeIfPresent(String.self, forKey: .replyPermission) ?? "everyone"
        publishToATProto = try c.decodeIfPresent(Bool.self, forKey: .publishToATProto) ?? false
        serverID = try c.decodeIfPresent(String.self, forKey: .serverID)
        serverVersion = try c.decodeIfPresent(Int.self, forKey: .serverVersion)
        serverUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .serverUpdatedAt)
        publishedPostID = try c.decodeIfPresent(String.self, forKey: .publishedPostID)
        scheduledAt = try c.decodeIfPresent(Date.self, forKey: .scheduledAt)
        // decodeIfPresent: draft files written before these fields
        // decode as a primary draft with no place or warning.
        actingActorId = try c.decodeIfPresent(String.self, forKey: .actingActorId)
        location = try c.decodeIfPresent(LocationAttachment.self, forKey: .location)
        contentWarning = try c.decodeIfPresent(String.self, forKey: .contentWarning)
        sensitive = try c.decodeIfPresent(Bool.self, forKey: .sensitive) ?? false
        syncState = try c.decodeIfPresent(DraftSyncState.self, forKey: .syncState) ?? .localOnly
        syncConflict = try c.decodeIfPresent(DraftSyncConflict.self, forKey: .syncConflict)
    }

    var preview: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return mediaReferences.isEmpty && media.isEmpty ? "Empty post draft" : "Media draft" }
        return String(trimmed.prefix(80))
    }

    var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !mediaReferences.isEmpty
            || !media.isEmpty
            || !(linkURL?.isEmpty ?? true)
            || !(poll?.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    func asCreationDraft(fallbackAccount: String) -> CreationDraft {
        var accessibility = MediaAccessibilityMetadata.empty
        accessibility.altTextByMediaID = altTextByMediaID
        accessibility.contentWarning = contentWarning
        accessibility.sensitive = sensitive
        for item in media where item.hasAltText {
            accessibility.altTextByMediaID[item.id] = item.altText
        }
        let link: LinkDraft? = {
            guard let linkURL, !linkURL.isEmpty else { return nil }
            return LinkDraft(
                urlString: linkURL,
                title: linkTitle,
                description: linkDescription,
                domain: URL(string: linkURL)?.host,
                imageURLString: nil,
                previewFromServer: false
            )
        }()
        return CreationDraft(
            id: id,
            accountID: accountID ?? fallbackAccount,
            kind: CreationKind(rawValue: creationKind) ?? .post,
            text: text,
            media: media,
            link: link,
            poll: poll,
            audience: AudienceSelection(greenfield: audience),
            mentions: mentions,
            topics: topics,
            location: location,
            accessibility: accessibility,
            state: CreationState(rawValue: state) ?? .editing,
            lastEdited: lastEdited,
            scheduledAt: scheduledAt,
            idempotencyKey: idempotencyKey,
            publishError: nil,
            originPath: originPath,
            actingActorId: actingActorId,
            // Find 402: this conversion used to drop the reply limit,
            // so a synced draft that named one reopened unrestricted.
            // Unknown stored values fail closed to No one.
            replyPermission: ReplyPermissionSelection(greenfield: replyPermission)
        )
    }

    init(_ draft: CreationDraft) {
        self.init(
            id: draft.id,
            accountID: draft.accountID,
            creationKind: draft.kind.rawValue,
            text: draft.text,
            mediaReferences: draft.media.map(\.id),
            media: draft.media,
            linkURL: draft.link?.urlString,
            linkTitle: draft.link?.title,
            linkDescription: draft.link?.description,
            poll: draft.poll,
            audience: draft.audience.greenfieldValue,
            mentions: draft.mentions,
            topics: draft.topics,
            altTextByMediaID: draft.accessibility.altTextByMediaID,
            lastEdited: draft.lastEdited,
            state: draft.state.rawValue,
            idempotencyKey: draft.idempotencyKey,
            originPath: draft.originPath,
            replyPermission: draft.effectiveReplyPermission.greenfieldValue,
            scheduledAt: draft.scheduledAt,
            actingActorId: draft.actingActorId,
            location: draft.location,
            contentWarning: draft.accessibility.contentWarning,
            sensitive: draft.accessibility.sensitive
        )
    }
}

struct PersistedInMailDraft: Codable, Equatable, Hashable, DraftRecord {
    var id: String
    var kind: DraftKind { .inMail }
    var toHandle: String
    var subject: String
    var body: String
    var lastEdited: Date
    /// Send-as fields (piece (c)). Defaulted so drafts saved before them
    /// still decode.
    var isExternal: Bool = false
    var toEmailText: String = ""
    var ccEmailText: String = ""
    /// Drafts Sync bookkeeping (DESIGN.md §4.1), mirroring `PostDraft`:
    /// server attachment references (position = array order), the server
    /// identity + last acknowledged revision, and the conflict slot the
    /// DraftsView resolution UI reads. Defaulted, and decoded with
    /// `decodeIfPresent` below, so pre-sync draft files still load.
    var attachmentIDs: [String] = []
    var serverID: String? = nil
    var serverVersion: Int? = nil
    var serverUpdatedAt: Date? = nil
    var state: String = "editing"
    var sentMessageID: String? = nil
    var idempotencyKey: String = UUID().uuidString
    var syncState: DraftSyncState = .localOnly
    var syncConflict: InMailDraftSyncConflict? = nil

    init(
        id: String,
        toHandle: String,
        subject: String,
        body: String,
        lastEdited: Date,
        isExternal: Bool = false,
        toEmailText: String = "",
        ccEmailText: String = "",
        attachmentIDs: [String] = [],
        serverID: String? = nil,
        serverVersion: Int? = nil,
        serverUpdatedAt: Date? = nil,
        state: String = "editing",
        sentMessageID: String? = nil,
        idempotencyKey: String = UUID().uuidString,
        syncState: DraftSyncState = .localOnly,
        syncConflict: InMailDraftSyncConflict? = nil
    ) {
        self.id = id
        self.toHandle = toHandle
        self.subject = subject
        self.body = body
        self.lastEdited = lastEdited
        self.isExternal = isExternal
        self.toEmailText = toEmailText
        self.ccEmailText = ccEmailText
        self.attachmentIDs = attachmentIDs
        self.serverID = serverID
        self.serverVersion = serverVersion
        self.serverUpdatedAt = serverUpdatedAt
        self.state = state
        self.sentMessageID = sentMessageID
        self.idempotencyKey = idempotencyKey
        self.syncState = syncState
        self.syncConflict = syncConflict
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        toHandle = try c.decode(String.self, forKey: .toHandle)
        subject = try c.decode(String.self, forKey: .subject)
        body = try c.decode(String.self, forKey: .body)
        lastEdited = try c.decode(Date.self, forKey: .lastEdited)
        isExternal = try c.decodeIfPresent(Bool.self, forKey: .isExternal) ?? false
        toEmailText = try c.decodeIfPresent(String.self, forKey: .toEmailText) ?? ""
        ccEmailText = try c.decodeIfPresent(String.self, forKey: .ccEmailText) ?? ""
        attachmentIDs = try c.decodeIfPresent([String].self, forKey: .attachmentIDs) ?? []
        serverID = try c.decodeIfPresent(String.self, forKey: .serverID)
        serverVersion = try c.decodeIfPresent(Int.self, forKey: .serverVersion)
        serverUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .serverUpdatedAt)
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? "editing"
        sentMessageID = try c.decodeIfPresent(String.self, forKey: .sentMessageID)
        idempotencyKey = try c.decodeIfPresent(String.self, forKey: .idempotencyKey) ?? UUID().uuidString
        syncState = try c.decodeIfPresent(DraftSyncState.self, forKey: .syncState) ?? .localOnly
        syncConflict = try c.decodeIfPresent(InMailDraftSyncConflict.self, forKey: .syncConflict)
    }

    var preview: String {
        let subjectTrim = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        if !subjectTrim.isEmpty { return String(subjectTrim.prefix(80)) }
        let bodyTrim = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return bodyTrim.isEmpty ? "Empty In-Mail draft" : String(bodyTrim.prefix(80))
    }

    var hasContent: Bool {
        !toHandle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !toEmailText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !ccEmailText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func asComposerDraft() -> InMailDraft {
        InMailDraft(
            toHandle: toHandle, subject: subject, body: body,
            isExternal: isExternal, toEmailText: toEmailText, ccEmailText: ccEmailText
        )
    }
}

struct StoryDraft: Codable, Equatable, Hashable, DraftRecord {
    var id: String
    var kind: DraftKind { .story }
    /// Stable app-owned media identifiers only — never ephemeral picker URLs.
    var mediaAssetIDs: [String]
    var caption: String
    var lastEdited: Date
    var media: CreationMedia? = nil
    var visibility: String? = nil
    /// Drafts Sync bookkeeping (DESIGN.md §4.1), mirroring `PostDraft`.
    /// The server binding for the media lives on `media.remoteAttachmentID`
    /// (upload-then-bind, §4.2); these fields carry the draft's own server
    /// identity + last acknowledged revision. Defaulted, and decoded with
    /// `decodeIfPresent` below, so pre-sync draft files still load.
    var serverID: String? = nil
    var serverVersion: Int? = nil
    var serverUpdatedAt: Date? = nil
    var state: String = "editing"
    var publishedStoryID: String? = nil
    var idempotencyKey: String = UUID().uuidString
    var syncState: DraftSyncState = .localOnly
    var syncConflict: StoryDraftSyncConflict? = nil

    init(
        id: String,
        mediaAssetIDs: [String],
        caption: String,
        lastEdited: Date,
        media: CreationMedia? = nil,
        visibility: String? = nil,
        serverID: String? = nil,
        serverVersion: Int? = nil,
        serverUpdatedAt: Date? = nil,
        state: String = "editing",
        publishedStoryID: String? = nil,
        idempotencyKey: String = UUID().uuidString,
        syncState: DraftSyncState = .localOnly,
        syncConflict: StoryDraftSyncConflict? = nil
    ) {
        self.id = id
        self.mediaAssetIDs = mediaAssetIDs
        self.caption = caption
        self.lastEdited = lastEdited
        self.media = media
        self.visibility = visibility
        self.serverID = serverID
        self.serverVersion = serverVersion
        self.serverUpdatedAt = serverUpdatedAt
        self.state = state
        self.publishedStoryID = publishedStoryID
        self.idempotencyKey = idempotencyKey
        self.syncState = syncState
        self.syncConflict = syncConflict
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        mediaAssetIDs = try c.decode([String].self, forKey: .mediaAssetIDs)
        caption = try c.decode(String.self, forKey: .caption)
        lastEdited = try c.decode(Date.self, forKey: .lastEdited)
        media = try c.decodeIfPresent(CreationMedia.self, forKey: .media)
        visibility = try c.decodeIfPresent(String.self, forKey: .visibility)
        serverID = try c.decodeIfPresent(String.self, forKey: .serverID)
        serverVersion = try c.decodeIfPresent(Int.self, forKey: .serverVersion)
        serverUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .serverUpdatedAt)
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? "editing"
        publishedStoryID = try c.decodeIfPresent(String.self, forKey: .publishedStoryID)
        idempotencyKey = try c.decodeIfPresent(String.self, forKey: .idempotencyKey) ?? UUID().uuidString
        syncState = try c.decodeIfPresent(DraftSyncState.self, forKey: .syncState) ?? .localOnly
        syncConflict = try c.decodeIfPresent(StoryDraftSyncConflict.self, forKey: .syncConflict)
    }

    var preview: String {
        let captionTrim = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        if !captionTrim.isEmpty { return String(captionTrim.prefix(80)) }
        return mediaAssetIDs.isEmpty ? "Empty story draft" : "Story media draft"
    }

    var hasContent: Bool {
        media != nil || !mediaAssetIDs.isEmpty || !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct DraftIndex: Codable, Sendable, Equatable {
    var posts: [PostDraft]
    var inMails: [PersistedInMailDraft]
    var stories: [StoryDraft]
}

struct DraftBackendCapabilities: Sendable, Equatable {
    var serverPostDrafts = false
    /// Drafts Sync (DESIGN.md §1.1/§1.2): the two families that were
    /// local-only until their server contracts landed. Same feature flag
    /// as post drafts — one drafts-sync surface, one mental model.
    var serverInMailDrafts = false
    var serverStoryDrafts = false
    var localCache = true
    var offlineReplay = true

    var anyServerDraftSync: Bool { serverPostDrafts || serverInMailDrafts || serverStoryDrafts }

    static var production: DraftBackendCapabilities {
        var value = DraftBackendCapabilities()
        value.serverPostDrafts = CollectionDraftSyncFeatureFlags.isEnabled
        value.serverInMailDrafts = CollectionDraftSyncFeatureFlags.isEnabled
        value.serverStoryDrafts = CollectionDraftSyncFeatureFlags.isEnabled
        return value
    }
}

/// One row in the Drafts library. Post drafts merge the account server revision with the private local cache.
struct DraftLibraryItem: Identifiable, Equatable, Sendable {
    var id: String
    var kind: DraftKind
    var preview: String
    var lastEdited: Date
    var mediaCount: Int
    var audienceTitle: String?
    var syncState: DraftSyncState = .localOnly
    /// True only while this item's own write is actually in flight.
    /// Pending is waiting, never relabelled as syncing, and synced is set
    /// by the store only after the server confirms the revision.
    var isSyncing: Bool = false

    /// Known audience values only, through the one parser. An empty,
    /// unknown or wrongly-cased string shows no label at all rather
    /// than a guessed one; a story close draft also shows none here,
    /// because this list has no close-friends title to give it.
    static func audienceTitle(for raw: String?) -> String? {
        AudienceSelection.known(greenfield: raw)?.title
    }
}
