import Foundation

/// Honest map of what Greenfield can publish today. Not a wishlist.
struct CreationCapabilities: Sendable, Equatable {
    var textPost = true
    var photoPost = false
    var carouselPost = false
    var videoPost = false
    var linkPost = false
    var linkPreview = false
    var pollPost = false
    var audioPost = false
    var moviePost = false
    var storyPhoto = false
    var storyText = false
    var reelPost = false
    var mentionsLookup = false
    var structuredMentions = false
    var topicsLookup = false
    var locationAttach = false
    var mediaUpload = false
    var backgroundUpload = false
    var scheduledPublish = false
    /// P13: schedule window from GET /v1/composer/capabilities. Starts at the
    /// hardcoded fallback; the composer replaces it with the server numbers at
    /// launch (see CreationStudioStore.refreshComposerCapabilities).
    var schedulePolicy: PostSchedulePolicy = .fallback
    /// False until the composer has read the live capabilities.
    var schedulePolicyIsServerProvided = false
    var serverDrafts = false
    var characterLimit: Int? = nil
    var maxMediaCount: Int? = nil
    var maxPollOptions: Int? = nil
    var maxPollDurationHours: Int? = nil
    var sensitiveMediaControls = false

    /// Production defaults from repository contracts. Live VPS re-audit may widen.
    static var production: CreationCapabilities {
        var value = CreationCapabilities()
        value.photoPost = true
        value.carouselPost = true
        value.videoPost = true
        value.audioPost = true
        value.mediaUpload = true
        value.maxMediaCount = 10
        value.serverDrafts = CollectionDraftSyncFeatureFlags.isEnabled
        // P13: scheduled posts (POST /v1/me/scheduled-posts with `publishAt`,
        // server migration 151). Do not merge this client before that server
        // deploy: the schedule path refuses to run when the server answers
        // without a pending scheduled post (see
        // GreenfieldPublishingRepository.schedule), so a pre-deploy schedule fails
        // safely with the draft kept — but scheduling only works end to end after it.
        value.scheduledPublish = true
        // P6: post polls are live in Greenfield (migration 137, PR #338) — the composer
        // attaches a poll after the post is created, and voting is POST /v1/posts/:id/poll/vote.
        value.pollPost = true
        value.maxPollOptions = 4
        value.maxPollDurationHours = 168
        // Character limit stays nil: creation-backend.md marks it MISSING (hide the counter; do not invent one).
        // (Restores #272, lost when Collections/Drafts sync was ported onto main.)
        // Same Greenfield search / suggest paths comments already use.
        value.mentionsLookup = true
        value.topicsLookup = true
        return value
    }

    static let developerPreview: CreationCapabilities = {
        var value = CreationCapabilities()
        value.textPost = true
        return value
    }()

    /// The one draft-media capacity, shared by the store, the picker
    /// and `CreationValidator` so they can never disagree. Carousel
    /// off means one item; a stated `maxMediaCount` caps the draft at
    /// that many; carousel on with no stated count is genuinely
    /// uncapped (`nil`) -- no server limit is invented here. A stated
    /// count of zero or less is normalised to zero, never a negative
    /// limit and never quietly turned into an allowance: attachments
    /// are unavailable for that draft, and the store, picker,
    /// validator and messages all say that rather than naming a
    /// nonsensical count. A picker may still bound one pick for its
    /// own UI, but that is a batch size, never a draft limit, and
    /// repeated picks stay open.
    var mediaLimit: Int? {
        let stated = maxMediaCount.map { max(0, $0) }
        guard carouselPost else { return min(1, stated ?? 1) }
        return stated
    }

    /// Slots left in a draft already holding `existingCount` items,
    /// or `nil` when the draft is uncapped. Never negative: a draft
    /// restored over the limit has no slots, and nothing is removed
    /// behind the person's back to make room.
    func remainingMediaSlots(existingCount: Int) -> Int? {
        mediaLimit.map { max(0, $0 - max(0, existingCount)) }
    }

    /// Why a draft can take nothing more, when it cannot: `nil`
    /// while a slot is left or the draft is uncapped. One copy for
    /// the media stage, the dock hints and the refusal banner, so
    /// they can never disagree -- and it is true over the limit as
    /// well as at it. A restored draft with 11 items at limit 10 is
    /// not told to "remove one to add another": removing one only
    /// brings it within the limit, and the copy says how many a free slot
    /// really takes.
    func mediaCapacityNotice(existingCount: Int) -> CreationMediaCapacityNotice? {
        guard let limit = mediaLimit else { return nil }
        let existing = max(0, existingCount)
        guard existing >= limit else { return nil }
        if limit == 0 {
            return CreationMediaCapacityNotice(
                title: "Attachments aren't available.",
                detail: existing == 0
                    ? "This draft can't hold attachments."
                    : "This draft can't hold attachments. Remove its \(existing) \(existing == 1 ? "item" : "items") before posting.")
        }
        let held = "up to \(limit) \(limit == 1 ? "item" : "items")"
        guard existing > limit else {
            return CreationMediaCapacityNotice(
                title: "This draft is full.",
                detail: "It can hold \(held). Remove one to add another.")
        }
        // Over the limit, so at least two items and an excess of at
        // least one: a free slot takes one removal past the limit.
        let excess = existing - limit
        return CreationMediaCapacityNotice(
            title: "This draft is over the limit.",
            detail: "It has \(existing) items, but it can hold \(held). "
                + "Remove \(excess) \(excess == 1 ? "item" : "items") to bring it within the limit, "
                + "or \(excess + 1) items to add another.")
    }

    func canPublish(_ kind: CreationKind) -> Bool {
        switch kind {
        case .post: textPost
        case .photo: photoPost
        case .video: videoPost
        case .link: linkPost
        case .poll: pollPost
        case .carousel: carouselPost
        case .audio: audioPost
        case .movie: moviePost
        case .story: storyPhoto || storyText
        case .reel: reelPost
        }
    }

    func toolVisible(_ tool: CreationTool, kind: CreationKind, developerMode: Bool) -> Bool {
        let enabled = toolEnabled(tool)
        if developerMode { return tool.applies(to: kind) }
        return enabled && tool.applies(to: kind)
    }

    func toolEnabled(_ tool: CreationTool) -> Bool {
        switch tool {
        case .photo: photoPost || storyPhoto
        case .video: videoPost || reelPost
        case .link: linkPost
        case .poll: pollPost
        case .more: mediaUpload
        }
    }

    var unavailableReason: [CreationKind: String] {
        [
            .photo: "Photo posts aren’t available yet.",
            .carousel: "Carousel publishing is off until multi-image upload is verified.",
            .video: "Video posts aren’t available yet.",
            .link: "Link posts aren’t available yet.",
            .poll: "Polls aren’t available yet.",
            .audio: "Audio posts aren’t available yet.",
            .movie: "Movie is a distinct future kind — not ordinary video upload.",
            .story: "Story publishing is not enabled on this client.",
            .reel: "Post reels from Reels → Create: a public video post, which GET /v1/reels lists once processed."
        ]
    }
}

/// The full-draft notice as a heading and its detail, so the media
/// stage can show both and a banner or accessibility hint can say
/// the same thing in one sentence.
struct CreationMediaCapacityNotice: Equatable, Sendable {
    let title: String
    let detail: String

    var message: String { title + " " + detail }
}

enum CreationTool: String, CaseIterable, Identifiable, Sendable, Hashable {
    case photo
    case video
    case link
    case poll
    case more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .photo: "Photo"
        case .video: "Video"
        case .link: "Link"
        case .poll: "Poll"
        case .more: "More"
        }
    }

    var symbol: String {
        switch self {
        case .photo: "photo.on.rectangle.angled"
        case .video: "video.fill"
        case .link: "link"
        case .poll: "chart.bar.fill"
        case .more: "ellipsis.circle"
        }
    }

    func applies(to kind: CreationKind) -> Bool {
        switch kind {
        case .post, .photo, .carousel, .link:
            return true
        case .poll:
            return self == .poll
        case .story:
            return self == .photo
        case .reel, .video:
            return self == .video
        case .audio, .movie:
            return self == .more
        }
    }
}

/// GET /v1/composer/capabilities (server P13, migration 151). Decoded from the
/// response `data` — `authenticatedJSON` already unwraps the envelope.
struct ComposerCapabilities: Sendable, Equatable {
    var scheduledPostsEnabled: Bool
    var schedulePolicy: PostSchedulePolicy
    var editWindowSeconds: TimeInterval
    var editMaxCount: Int

    static let fallback = ComposerCapabilities(
        scheduledPostsEnabled: true,
        schedulePolicy: .fallback,
        editWindowSeconds: 3_600,
        editMaxCount: 5
    )

    static func decode(_ value: JSONValue) -> ComposerCapabilities? {
        guard let scheduled = value["scheduledPosts"] else { return nil }
        let edits = value["postEdits"]
        return ComposerCapabilities(
            scheduledPostsEnabled: scheduled["enabled"]?.bool ?? true,
            schedulePolicy: .server(
                minLeadSeconds: scheduled["minLeadSeconds"]?.number ?? PostSchedulePolicy.fallback.minimumLeadSeconds,
                maxLeadDays: scheduled["maxLeadDays"]?.number ?? 30,
                maxPending: scheduled["maxPending"]?.int ?? PostSchedulePolicy.fallback.maxPending
            ),
            editWindowSeconds: edits?["windowSeconds"]?.number ?? 3_600,
            editMaxCount: edits?["maxEdits"]?.int ?? 5
        )
    }
}

/// What one attach action actually did, whole. Every store attach
/// path counts into this instead of overwriting one error per item,
/// so a mixed pick is reported once, with exact numbers: what was
/// added, what the draft had no room for, what was unsupported and
/// what simply failed. Nothing is skipped silently.
struct CreationAttachOutcome: Equatable, Sendable {
    var added = 0
    var skippedForCapacity = 0
    var unsupported = 0
    var failed = 0
    /// The draft limit the capacity refusals were made against, so
    /// the message names the real number. `nil` only when uncapped,
    /// in which case there are no capacity refusals to explain.
    var limit: Int?

    var total: Int { added + skippedForCapacity + unsupported + failed }

    mutating func merge(_ other: CreationAttachOutcome) {
        added += other.added
        skippedForCapacity += other.skippedForCapacity
        unsupported += other.unsupported
        failed += other.failed
        if limit == nil { limit = other.limit }
    }

    /// `nil` when everything picked was added; otherwise one honest
    /// sentence per thing that happened, counts included.
    var message: String? {
        guard skippedForCapacity + unsupported + failed > 0 else { return nil }
        var parts: [String] = []
        if added > 0 { parts.append("Added \(added) of \(total).") }
        if skippedForCapacity > 0 {
            let items = skippedForCapacity == 1 ? "1 item wasn't" : "\(skippedForCapacity) items weren't"
            if let limit, limit > 0 {
                parts.append("\(items) added because this draft can hold up to \(limit) \(limit == 1 ? "item" : "items").")
            } else if limit != nil {
                parts.append("\(items) added because attachments aren't available for this draft.")
            } else {
                parts.append("\(items) added because this draft is full.")
            }
        }
        if unsupported > 0 {
            parts.append(unsupported == 1
                ? "1 item had an unsupported type or size."
                : "\(unsupported) items had an unsupported type or size.")
        }
        if failed > 0 {
            parts.append(failed == 1 ? "1 item couldn't be added." : "\(failed) items couldn't be added.")
        }
        parts.append("Your draft is safe.")
        return parts.joined(separator: " ")
    }
}
