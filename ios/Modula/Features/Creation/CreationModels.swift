import Foundation

enum CreationKind: String, Codable, Sendable, Hashable, CaseIterable {
    case post
    case photo
    case video
    case link
    case poll
    case carousel
    case audio
    case movie
    case story
    case reel

    init(_ route: ComposeRoute) {
        switch route {
        case .post: self = .post
        case .photo: self = .photo
        case .video: self = .video
        case .link: self = .link
        case .poll: self = .poll
        case .carousel: self = .carousel
        case .audio: self = .audio
        case .movie: self = .movie
        }
    }

    var composeRoute: ComposeRoute? {
        switch self {
        case .post: .post
        case .photo: .photo
        case .video: .video
        case .link: .link
        case .poll: .poll
        case .carousel: .carousel
        case .audio: .audio
        case .movie: .movie
        case .story, .reel: nil
        }
    }

    var title: String {
        switch self {
        case .post: "Post"
        case .photo: "Photo"
        case .video: "Video"
        case .link: "Link"
        case .poll: "Poll"
        case .carousel: "Carousel"
        case .audio: "Audio"
        case .movie: "Movie"
        case .story: "Story"
        case .reel: "Reel"
        }
    }

    var publishLabel: String {
        switch self {
        case .story: "Share"
        case .reel: "Post"
        default: "Post"
        }
    }
}

enum CreationState: String, Codable, Sendable, Hashable {
    case editing
    case saved
    case preparing
    case uploading
    case processing
    case publishing
    case published
    case failed
    case cancelled
    case discarded
}

enum AudienceSelection: String, Codable, Sendable, Hashable, CaseIterable {
    case everyone = "public"
    case followers
    case onlyMe = "private"

    var greenfieldValue: String { rawValue }

    var title: String {
        switch self {
        case .everyone: "Everyone"
        case .followers: "Followers"
        case .onlyMe: "Only Me"
        }
    }

    var explanation: String {
        switch self {
        case .everyone: "Anyone on Modula can see this post."
        case .followers: "People who follow you can see this post."
        case .onlyMe: "Only you can see this post."
        }
    }

    /// The server post, draft and scheduled-post enum, verified read-only
    /// against modula-latest main: exactly public, followers or private.
    /// There is no post close-friends audience, so close is unknown here
    /// and must never be widened to Followers. The two legacy spellings
    /// below only ever meant Only Me, so keeping them cannot widen
    /// anything; every other spelling, case included, is unknown.
    /// Display code uses this and shows no audience for nil.
    static func known(greenfield raw: String?) -> AudienceSelection? {
        switch raw {
        case "public": .everyone
        case "followers": .followers
        case "private", "only-me", "only_me": .onlyMe
        default: nil
        }
    }

    /// Fail closed for a choice or a publish: missing, empty, unknown,
    /// wrongly-cased or a future audience this build cannot represent
    /// becomes Only Me, never Everyone. The picker shows Only Me before
    /// anything is sent, so widening is always the person picking it.
    /// This used to fail open, which reached the remembered composer
    /// audience, draft conversion and sync, and the article editor.
    init(greenfield raw: String?) {
        self = AudienceSelection.known(greenfield: raw) ?? .onlyMe
    }
}

/// Find 402: who may reply, separate from who may see the post.
/// Exactly the server enum (posts.reply_permission, enforced on every
/// comment path by server #451): everyone / followers / mentioned /
/// none. There is no verified-only choice and no region choice: the
/// server holds no coarse, audited region for an identity, so a region
/// limit would have to guess from network or device signals. That is
/// gated plainly in docs/design/x402-region-reply-scope-gate.md, never
/// shipped as a silent filter. The audience still applies first, and
/// the author may always reply to their own post (server rule).
enum ReplyPermissionSelection: String, Codable, Sendable, Hashable, CaseIterable {
    case everyone
    case followers
    case mentioned
    // Named nobody, not none: on an optional draft field, .none
    // would silently mean nil instead of this choice.
    case nobody = "none"

    var greenfieldValue: String { rawValue }

    var title: String {
        switch self {
        case .everyone: "Everyone"
        case .followers: "Followers"
        case .mentioned: "Mentioned"
        case .nobody: "No one"
        }
    }

    var explanation: String {
        switch self {
        case .everyone: "Anyone who can see this post can reply."
        case .followers: "Identities that follow you, if they can see this post. You can always reply."
        case .mentioned: "Identities mentioned in this post, if they can see it. You can always reply."
        case .nobody: "Replies are off. You can still reply to your own post."
        }
    }

    /// Fail closed: a missing or unknown stored value from a draft that
    /// named one becomes No one, never Everyone. Callers that know the
    /// field was simply absent (an old local draft) keep the server
    /// default explicitly instead of coming through here.
    static func known(greenfield raw: String?) -> ReplyPermissionSelection? {
        raw.flatMap { ReplyPermissionSelection(rawValue: $0) }
    }

    init(greenfield raw: String?) {
        self = ReplyPermissionSelection.known(greenfield: raw) ?? .nobody
    }
}

struct CreationMedia: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String
    var kind: Kind
    var filename: String
    var altText: String
    var pixelWidth: Int?
    var pixelHeight: Int?
    var byteCount: Int?
    var duration: TimeInterval?
    var sensitive: Bool
    var mimeType: String? = nil
    var originalFilename: String? = nil
    var checksum: String? = nil
    var remoteAttachmentID: String? = nil
    var uploadState: DraftAttachmentState? = nil
    var uploadProgress: Double? = nil
    var uploadError: String? = nil
    var pageCount: Int? = nil
    var uploadSessionID: String? = nil
    var pendingAttachmentID: String? = nil

    enum Kind: String, Codable, Sendable, Hashable {
        case image
        case video
        case audio
        case pdf
        case document
        case unknown
    }

    var hasAltText: Bool {
        !altText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Find 91: the description rides the post body as the attachment's
    /// `caption`, capped at this many characters on the wire. One constant
    /// for the editor and the wire, so the editor can say so instead of the
    /// post silently truncating what someone wrote.
    static let descriptionLimit = 500

    static func descriptionWithinLimit(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).count <= descriptionLimit
    }

    /// Visual media with no description. Video counts: its description is
    /// sent the same way and spoken by the player, so an images-only
    /// reminder quietly skipped it. Audio and documents are not nagged
    /// about — their description stays available in the attachment menu.
    var needsDescriptionReminder: Bool {
        (kind == .image || kind == .video) && !hasAltText
    }
}

/// Find 91: one key for the composer reminder and its Settings switch, so
/// "Don't Ask Again" is reversible. A device preference (like dock sort
/// and playback rate), not account content, so it is not account-purged.
enum MediaDescriptionReminder {
    static let offStorageKey = "compose.altTextPrompt.off"
}

enum DraftAttachmentState: String, Codable, Sendable, Hashable {
    case local, preparing, readyToUpload, uploading, processing, ready, failed, cancelled
}

/// Early UX mirror of Greenfield's authoritative attachment policy.
enum CreationAttachmentPolicy {
    private static let MiB = 1_024 * 1_024

    static func maximumBytes(for mimeType: String) -> Int? {
        switch mimeType.lowercased().split(separator: ";", maxSplits: 1).first.map(String.init) {
        case "image/jpeg", "image/png", "image/webp", "image/heic": 20 * MiB
        case "video/mp4", "video/quicktime": 100 * MiB
        case "audio/mpeg", "audio/mp4", "audio/wav": 50 * MiB
        case "application/pdf": 50 * MiB
        case "text/plain", "text/rtf", "application/rtf", "application/msword",
             "application/vnd.ms-powerpoint", "application/vnd.ms-excel",
             "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
             "application/vnd.openxmlformats-officedocument.presentationml.presentation",
             "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", "application/zip": 25 * MiB
        default: nil
        }
    }

    static func accepts(mimeType: String, byteCount: Int) -> Bool {
        guard let maximum = maximumBytes(for: mimeType) else { return false }
        return byteCount > 0 && byteCount <= maximum
    }
}

struct LinkDraft: Codable, Equatable, Hashable, Sendable {
    var urlString: String
    var title: String?
    var description: String?
    var domain: String?
    var imageURLString: String?
    var previewFromServer: Bool

    var url: URL? { URL(string: urlString) }
}

struct PollDraft: Codable, Equatable, Hashable, Sendable {
    var question: String
    var options: [PollOptionDraft]
    var durationHours: Int
    var allowsMultiple: Bool

    struct PollOptionDraft: Identifiable, Codable, Equatable, Hashable, Sendable {
        var id: String
        var text: String
    }

    static let minimumOptions = 2

    static func blank(optionLimit: Int = 4) -> PollDraft {
        let count = max(minimumOptions, min(optionLimit, 4))
        return PollDraft(
            question: "",
            options: (0..<count).map { _ in .init(id: UUID().uuidString, text: "") },
            durationHours: 24,
            allowsMultiple: false
        )
    }
}

struct MentionDraft: Codable, Equatable, Hashable, Sendable {
    var handle: String
    var accountID: String?
    var displayName: String?
}

struct LocationAttachment: Codable, Equatable, Hashable, Sendable {
    var placeID: String
    var name: String
    var subtitle: String?
}

struct MediaAccessibilityMetadata: Codable, Equatable, Hashable, Sendable {
    var altTextByMediaID: [String: String]
    var contentWarning: String?
    var sensitive: Bool

    static let empty = MediaAccessibilityMetadata(altTextByMediaID: [:], contentWarning: nil, sensitive: false)
}

struct CreationDraft: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String
    var accountID: String
    var kind: CreationKind
    var text: String
    var media: [CreationMedia]
    var link: LinkDraft?
    var poll: PollDraft?
    var audience: AudienceSelection
    var mentions: [MentionDraft]
    var topics: [String]
    var location: LocationAttachment?
    var accessibility: MediaAccessibilityMetadata
    var state: CreationState
    var lastEdited: Date
    /// P13: when set, publishing schedules the post for this time instead of posting
    /// immediately. Nil means post now. Persisted with the draft so a scheduled
    /// draft survives the app closing before it is scheduled.
    var scheduledAt: Date? = nil
    var idempotencyKey: String
    var publishError: String?
    var originPath: String?
    /// Company Pages §3.3: the acting actor this draft was composed
    /// under — per-actor client state keyed by actor id. Nil means the
    /// account's primary actor. A draft composed as a page publishes
    /// as that page (direct post create, which resolves the acting
    /// header server-side) and never silently as the primary actor.
    /// Optional + defaulted so drafts persisted before this field
    /// decode as primary drafts.
    var actingActorId: String? = nil
    /// Find 402: who may reply, chosen beside the audience before
    /// typing. Optional + defaulted so a draft persisted before this
    /// field decodes; nil is the server default (everyone who can see
    /// it), which is what those drafts would have published as. A
    /// stored draft that names a value always arrives set, through
    /// `PostDraft.asCreationDraft`, unknown values failing closed.
    var replyPermission: ReplyPermissionSelection? = nil

    var effectiveReplyPermission: ReplyPermissionSelection { replyPermission ?? .everyone }

    static func fresh(
        kind: CreationKind,
        accountID: String,
        audience: AudienceSelection,
        originPath: String? = nil
    ) -> CreationDraft {
        CreationDraft(
            id: UUID().uuidString,
            accountID: accountID,
            kind: kind,
            text: "",
            media: [],
            link: nil,
            poll: kind == .poll ? PollDraft.blank(optionLimit: 4) : nil,
            audience: audience,
            mentions: [],
            topics: [],
            location: nil,
            accessibility: .empty,
            state: .editing,
            lastEdited: Date(),
            idempotencyKey: UUID().uuidString,
            publishError: nil,
            originPath: originPath
        )
    }

    /// Share Extension / pasteboard entry — architecture only in N4F (no extension target).
    static func fromShare(text: String?, url: URL?, imageIDs: [String], accountID: String) -> CreationDraft {
        var draft = CreationDraft.fresh(kind: url != nil ? .link : (imageIDs.isEmpty ? .post : .photo), accountID: accountID, audience: ModulaPreferences.creatorDefaultAudience)
        draft.text = text ?? ""
        if let url {
            draft.link = LinkDraft(urlString: url.absoluteString, title: nil, description: nil, domain: url.host, imageURLString: nil, previewFromServer: false)
        }
        draft.media = imageIDs.map {
            CreationMedia(id: $0, kind: .image, filename: $0, altText: "", pixelWidth: nil, pixelHeight: nil, byteCount: nil, duration: nil, sensitive: false)
        }
        return draft
    }

    var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasContent: Bool {
        !trimmedText.isEmpty
            || !media.isEmpty
            || !(link?.urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            || !(poll?.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    var preview: String {
        if !trimmedText.isEmpty { return String(trimmedText.prefix(80)) }
        if let link, !link.urlString.isEmpty { return link.title ?? link.urlString }
        if !media.isEmpty { return media.count == 1 ? "Photo draft" : "Media draft" }
        if let poll, !poll.question.isEmpty { return poll.question }
        return "Empty draft"
    }

    var isPublishing: Bool {
        switch state {
        case .preparing, .uploading, .processing, .publishing: true
        default: false
        }
    }
}

enum CreationValidation: Equatable, Sendable {
    case empty
    case kindUnavailable(CreationKind)
    case unsupportedMedia
    case tooManyFiles(limit: Int)
    case invalidURL
    case pollTooFewOptions
    case pollMissingQuestion
    case pollQuestionTooLong
    case pollOptionTooLong
    case pollDuplicateOptions
    case missingAccount
    case offlinePublishDisabled
    /// P13: the scheduled time is earlier than the schedule policy allows
    /// (1 minute out under the server policy, 5 minutes on fallback).
    case scheduledTooSoon
    /// P13: the scheduled time is more than 30 days from now.
    case scheduledTooFar
    /// P13: scheduling is off on this build (server P13 not deployed yet).
    case schedulingUnavailable
    /// I11: the scheduled-posts contract has no poll field and rejects
    /// unknown fields, and the worker publishes no poll. A poll can only be
    /// attached to a post that already exists, so poll plus schedule is a
    /// conflict to name in the composer, never a poll to drop quietly.
    case pollCannotBeScheduled

    var accessibilityHint: String {
        switch self {
        case .empty: "Write something to publish."
        case .kindUnavailable(let kind): "\(kind.title) publishing isn’t available yet."
        case .unsupportedMedia: "This media type can’t be published yet."
        case .tooManyFiles(let limit):
            limit > 0 ? "You can attach up to \(limit) \(limit == 1 ? "item" : "items")."
                      : "Attachments aren’t available for this draft."
        case .invalidURL: "Enter a valid link."
        case .pollTooFewOptions: "Polls need at least two options."
        case .pollMissingQuestion: "Add a poll question."
        case .pollQuestionTooLong: "Poll questions can be up to 200 characters."
        case .pollOptionTooLong: "Poll options can be up to 25 characters each."
        case .pollDuplicateOptions: "Poll options must be different from each other."
        case .missingAccount: "Sign in to publish."
        case .offlinePublishDisabled: "Publishing needs a connection. Your draft is safe."
        case .scheduledTooSoon: "Choose a time further in the future."
        case .scheduledTooFar: "Schedule up to 30 days ahead."
        case .schedulingUnavailable: "Scheduling isn’t available yet. Your draft is safe."
        case .pollCannotBeScheduled: "Polls can’t be scheduled yet. Remove the schedule to post now, or remove the poll. Your draft is safe."
        }
    }
}

enum CreationValidator {
    static func problem(for draft: CreationDraft, capabilities: CreationCapabilities) -> CreationValidation? {
        if draft.accountID.isEmpty { return .missingAccount }
        if !capabilities.canPublish(draft.kind) { return .kindUnavailable(draft.kind) }
        // Scheduling off is the plainer fact for any scheduled draft, so
        // it wins here, before the poll conflict and before poll, media
        // or empty-draft checks: a blank poll or an empty draft must not
        // be sent away to fix that first when no schedule can happen.
        if draft.scheduledAt != nil, !capabilities.scheduledPublish {
            return .schedulingUnavailable
        }
        // I11: refuse poll plus schedule synchronously, before the poll is
        // even filled in and long before schedulePost uploads any pending
        // media. The server cannot carry the poll (see the case above), so
        // letting the person finish the poll and the upload first would
        // waste both and then blame a generic unavailable error.
        if draft.scheduledAt != nil, draft.poll != nil || draft.kind == .poll {
            return .pollCannotBeScheduled
        }
        if draft.kind == .link {
            guard let link = draft.link, let url = link.url, url.scheme == "https" || url.scheme == "http" else {
                return .invalidURL
            }
        }
        // A poll can ride on a poll post or on a post with media — validate it whenever
        // the draft carries one, against the server's X-model limits (migration 137).
        if draft.kind == .poll || draft.poll != nil {
            let question = draft.poll?.question.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let options = draft.poll?.options.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } ?? []
            if question.isEmpty {
                return .pollMissingQuestion
            }
            if question.count > 200 { return .pollQuestionTooLong }
            if options.count < PollDraft.minimumOptions { return .pollTooFewOptions }
            if options.contains(where: { $0.count > 25 }) { return .pollOptionTooLong }
            if Set(options.map { $0.lowercased() }).count != options.count { return .pollDuplicateOptions }
        }
        if !draft.media.isEmpty {
            if draft.media.contains(where: { $0.kind == .video }) && !capabilities.videoPost {
                return .unsupportedMedia
            }
            if draft.media.contains(where: { $0.kind == .audio }) && !capabilities.audioPost {
                return .unsupportedMedia
            }
            if draft.media.contains(where: { $0.kind == .image }) && !capabilities.photoPost && draft.kind != .story {
                return .unsupportedMedia
            }
            // The same shared capacity the store enforces at attach
            // time (carousel off = 1, stated count, or uncapped), so
            // a draft the store filled can never be refused here for
            // a different number. A restored draft over the limit is
            // still refused whole, never trimmed.
            if let limit = capabilities.mediaLimit, draft.media.count > limit {
                return .tooManyFiles(limit: limit)
            }
        }
        if !draft.hasContent { return .empty }
        // P13: a scheduled post must sit inside the schedule policy window
        // (server: 1 minute out when capabilities were fetched; 5 minutes on
        // fallback; 30 days out either way). The window is checked here (not
        // only in the picker) so a stale draft restored after its time passed
        // cannot be scheduled in the past.
        if let scheduledAt = draft.scheduledAt {
            // Scheduling-off was already refused at the top.
            if scheduledAt < Date().addingTimeInterval(capabilities.schedulePolicy.minimumLeadSeconds) {
                return .scheduledTooSoon
            }
            if scheduledAt > Date().addingTimeInterval(capabilities.schedulePolicy.maximumLeadSeconds) {
                return .scheduledTooFar
            }
        }
        return nil
    }
}

/// P13 scheduling window, shared by the validator, the picker and the edit policy's
/// sibling rules. The values come from GET /v1/composer/capabilities when the
/// composer fetched them (server: 1 minute – 30 days, max 50 pending); until
/// then the hardcoded fallback stands. The fallback (5 minutes) is a stricter
/// subset of the server policy, so it is always safe to schedule under.
struct PostSchedulePolicy: Sendable, Equatable {
    /// A scheduled time must be at least this far in the future.
    var minimumLeadSeconds: TimeInterval
    /// A scheduled time must be no further out than this.
    var maximumLeadSeconds: TimeInterval
    /// At most this many pending scheduled posts per account.
    var maxPending: Int

    static let fallback = PostSchedulePolicy(
        minimumLeadSeconds: 5 * 60,
        maximumLeadSeconds: 30 * 24 * 3_600,
        maxPending: 50
    )

    static func server(minLeadSeconds: TimeInterval, maxLeadDays: TimeInterval, maxPending: Int) -> PostSchedulePolicy {
        PostSchedulePolicy(
            minimumLeadSeconds: minLeadSeconds,
            maximumLeadSeconds: maxLeadDays * 24 * 3_600,
            maxPending: maxPending
        )
    }

    func earliest(now: Date = Date()) -> Date {
        now.addingTimeInterval(minimumLeadSeconds)
    }

    func latest(now: Date = Date()) -> Date {
        now.addingTimeInterval(maximumLeadSeconds)
    }

    func isValid(_ date: Date, now: Date = Date()) -> Bool {
        date >= earliest(now: now) && date <= latest(now: now)
    }

    /// "1 minute" / "5 minutes" for the picker's invalid-date copy.
    var minimumLeadDescription: String {
        let minutes = Int(minimumLeadSeconds / 60)
        return minutes <= 1 ? "1 minute" : "\(minutes) minutes"
    }
}

enum CreationEntityParser {
    static func mentions(in text: String) -> [MentionDraft] {
        handles(in: text, prefix: "@").map { MentionDraft(handle: $0) }
    }

    static func topics(in text: String) -> [String] {
        handles(in: text, prefix: "#")
    }

    static func firstURL(in text: String) -> URL? {
        // Find 253a B1: a hidden link in the author's own draft must not
        // be suggested as the post's structured link.
        let text = ModulaRichText.redactingHiddenContent(in: text)
        let detector = ModulaLinkDetector.shared
        let range = NSRange(text.startIndex..., in: text)
        guard let match = detector?.firstMatch(in: text, options: [], range: range), let url = match.url else {
            return nil
        }
        return url
    }

    private static func handles(in text: String, prefix: Character) -> [String] {
        // Find 253a B1: hidden mentions and topics stay out of the draft's
        // structured entities.
        let text = ModulaRichText.redactingHiddenContent(in: text)
        var result: [String] = []
        let tokens = text.split { $0.isWhitespace || $0.isNewline }
        for token in tokens {
            guard token.first == prefix else { continue }
            let value = token.dropFirst().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            if !value.isEmpty { result.append(String(value)) }
        }
        return result
    }
}

enum CreationPayloadEncoder {
    /// Fields documented for `POST /v1/posts`. No guessed keys.
    static func textPostBody(from draft: CreationDraft) -> JSONValue {
        .object([
            "text": .string(draft.trimmedText),
            "kind": .string("text"),
            "audience": .string(draft.audience.greenfieldValue),
            "replyPermission": .string(draft.effectiveReplyPermission.greenfieldValue),
            "idempotencyKey": .string(draft.idempotencyKey)
        ])
    }

    static func postBody(from draft: CreationDraft) -> JSONValue {
        .object(postBodyObject(from: draft))
    }

    /// Schedule body: the post body plus `publishAt` (server P13 contract,
    /// POST /v1/me/scheduled-posts, migration 151). There is no `scheduledAt`
    /// anywhere on the wire: the server ignores it on POST /v1/posts (the post
    /// publishes immediately) and rejects it as an unknown field in the draft
    /// sync body. The draft's stable idempotency key rides along, so a retried
    /// schedule cannot double-post.
    static func scheduleBody(from draft: CreationDraft) -> JSONValue? {
        guard let publishAt = draft.scheduledAt else { return nil }
        // I11 defence in depth at the wire boundary: this body has no poll
        // field to put a poll in, so it must not be built for one at all.
        // The validator names the conflict in the composer; this stops any
        // other caller from scheduling the post and losing the poll.
        guard draft.poll == nil, draft.kind != .poll else { return nil }
        var body = postBodyObject(from: draft)
        body["publishAt"] = .string(ModulaISODate.string(publishAt))
        return .object(body)
    }

    private static func postBodyObject(from draft: CreationDraft) -> [String: JSONValue] {
        var body: [String: JSONValue] = [
            "text": .string(draft.trimmedText),
            "audience": .string(draft.audience.greenfieldValue),
            // Find 402: post create and scheduled posts both take this
            // exact field server-side, so the pill is never decorative.
            "replyPermission": .string(draft.effectiveReplyPermission.greenfieldValue),
            "idempotencyKey": .string(draft.idempotencyKey)
        ]
        if !draft.media.isEmpty {
            body["content"] = .array(draft.media.enumerated().compactMap { _, item in
                guard let attachmentID = item.remoteAttachmentID else { return nil }
                var entry: [String: JSONValue] = [
                    "type": .string(item.kind.attachmentType),
                    "attachmentId": .string(attachmentID)
                ]
                // Greenfield rejects `caption: null` with 400 VALIDATION_FAILED
                // ("Invalid attachment caption"): the key must be a string or absent.
                let caption = item.altText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !caption.isEmpty { entry["caption"] = .string(String(caption.prefix(CreationMedia.descriptionLimit))) }
                return .object(entry)
            })
        }
        return body
    }

    static func keys(in body: JSONValue) -> [String] {
        guard case .object(let object) = body else { return [] }
        return object.keys.sorted()
    }
}

private extension CreationMedia.Kind {
    var attachmentType: String {
        switch self {
        case .image: "image"
        case .video: "video"
        case .audio: "audio"
        case .pdf: "pdf"
        case .document, .unknown: "document"
        }
    }
}

/// The live account/identity a publish is checked against.
struct ComposerIdentityContext: Equatable, Sendable {
    var accountID: String?
    var actorID: String?
}

/// Fail-closed publish guard (PR #757 review blockers 2-3), with the
/// same name, cases, copy and semantics as #749's ComposerIdentityGuard
/// so the rebase (slices first, #757 last) deduplicates to one guard
/// rather than reconciling two different rules. Every publish entry
/// funnels through CreationStudioView.startPublishing and again
/// through the store, so a warning can never be bypassed by Post,
/// Retry, Post Anyway or Schedule.
enum ComposerIdentityGuard {
    enum Problem: Equatable, Sendable {
        case identityChanged
        case scheduledAsNonPrimary
        case accountChanged

        var message: String {
            switch self {
            case .identityChanged:
                "This draft was written under a different identity than the one you are acting as now. Switch back to that identity to post it — it will not be posted under the wrong name. Your draft is safe."
            case .scheduledAsNonPrimary:
                "Scheduling does not carry the identity you are acting as yet, so this would go out under your main identity. Remove the schedule to post it as this identity now. Your draft is safe."
            case .accountChanged:
                "This draft belongs to a different account. It will not be posted from this one. Your draft is safe."
            }
        }
    }

    static func problem(
        draftAccountID: String,
        currentAccountID: String?,
        draftActorID: String?,
        currentActorID: String?,
        scheduled: Bool
    ) -> Problem? {
        guard !draftAccountID.isEmpty, draftAccountID == currentAccountID else { return .accountChanged }
        let draft = (draftActorID?.isEmpty == false) ? draftActorID : nil
        let current = (currentActorID?.isEmpty == false) ? currentActorID : nil
        if draft != current { return .identityChanged }
        if scheduled, draft != nil { return .scheduledAsNonPrimary }
        return nil
    }

    static func problem(for draft: CreationDraft, context: ComposerIdentityContext, scheduled: Bool) -> Problem? {
        problem(draftAccountID: draft.accountID, currentAccountID: context.accountID,
                draftActorID: draft.actingActorId, currentActorID: context.actorID,
                scheduled: scheduled)
    }
}
