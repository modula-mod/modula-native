import Foundation

// MARK: - Composer slice C: draft time machine, offline queue, capture inbox
//
// What already existed (audited 2026-12-14, native main 3318e343, server
// main 03185d78) and is reused, never duplicated:
//   * Cross-device drafts: `DraftStore` syncs post / In-Mail / story
//     drafts through `/v1/me/drafts`, `/v1/me/inmail/drafts` and
//     `/v1/me/story-drafts` with version conflicts preserved. A branch
//     made here is an ordinary post draft, so it syncs through that same
//     engine; the current draft was already cross-device.
//   * Scheduling: `POST /v1/me/scheduled-posts` plus the Drafts →
//     Scheduled list (send now / reschedule / cancel / failed retry).
//     Server PR #455 (failed scheduled-post recovery) is not touched.
//   * Quiet Hours: the canonical `/v1/push/preferences` window, mirrored
//     locally as `QuietHoursWindow`. Slice C only reads it.
//
// What is deliberately local, and said so in the UI: version history,
// recently deleted drafts, the offline publish queue, captures and
// finish-reminders live in the account-scoped drafts file domain on this
// iPhone. There is no server table for any of them, and a migration is
// not available to this slice (the fenced migration-tip tests pin 187
// and several provisional PRs queue behind it), so nothing here invents
// a server contract. The drafts domain is deleted wholesale by the
// account-change purge, so the archive cannot outlive its account.
//
// Post expiry is NOT built here: `posts` has no `expires_at`, and a real
// expiry needs that column, read-path filtering everywhere a post can
// appear, and a worker sweep — a migration plus server work, blocked on
// the queue above. A client-only "expiry" would be a fake.

/// One saved checkpoint of a post draft. The snapshot is the whole
/// `PostDraft`, so restoring brings back media references, poll, link,
/// audience and schedule intent together, not just the text.
struct DraftVersion: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var draftID: String
    var createdAt: Date
    /// "Autosave", "Saved by you", "Before restoring", "Before deleting".
    var reason: String
    var snapshot: PostDraft
}

/// A/B branch bookkeeping. The branch itself is a normal synced post
/// draft with its own id and idempotency key; this only records which
/// draft it forked from and the letter it is shown with.
struct DraftBranchMeta: Codable, Equatable, Sendable {
    var draftID: String
    var rootID: String
    var label: String
    var createdAt: Date
}

enum DeletedDraftPayload: Codable, Equatable, Sendable {
    case post(PostDraft)
    case inMail(PersistedInMailDraft)
    case story(StoryDraft)

    var kind: DraftKind {
        switch self {
        case .post: .post
        case .inMail: .inMail
        case .story: .story
        }
    }

    var preview: String {
        switch self {
        case .post(let draft): draft.preview
        case .inMail(let draft): draft.preview
        case .story(let draft): draft.preview
        }
    }

    var draftID: String {
        switch self {
        case .post(let draft): draft.id
        case .inMail(let draft): draft.id
        case .story(let draft): draft.id
        }
    }
}

/// A discarded draft kept for recovery. Discarding still deletes the
/// server copy through the existing replay queue; restoring therefore
/// creates a fresh server draft (new idempotency key, no server binding)
/// rather than pretending the deleted row came back.
struct DeletedDraft: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var deletedAt: Date
    var payload: DeletedDraftPayload
}

/// A post the person asked to publish that could not go out. The frozen
/// snapshot, its stable idempotency key and the acting identity are all
/// kept: a retry can never publish different words, under a different
/// name, or twice. If the live draft is edited after queueing the item
/// stops and asks, instead of overwriting the edit or publishing stale
/// text silently.
struct OfflinePublishItem: Identifiable, Codable, Equatable, Sendable {
    /// The draft id — one queued publish per draft.
    var id: String
    var snapshot: PostDraft
    var actingActorId: String?
    var queuedAt: Date
    var attempts: Int
    var nextAttemptAt: Date
    var lastError: String?
    /// Set when a retry must not run on its own (the draft changed, the
    /// server refused it for a reason retrying will not fix).
    var blockedReason: String?
}

/// One thing caught for later: a link, shared or pasted text, or a
/// screenshot/photo copied into private draft media. Clipboard is read
/// only when the person taps the paste button — never on launch, focus
/// or screen entry.
struct CaptureItem: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var createdAt: Date
    var text: String
    var urlString: String?
    var media: CreationMedia?
    /// "Link", "Text", "Pasted", "Photo".
    var source: String

    var preview: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return String(trimmed.prefix(120)) }
        if let urlString, !urlString.isEmpty { return urlString }
        return media == nil ? "Capture" : "Photo capture"
    }
}

struct DraftFinishReminder: Codable, Equatable, Sendable {
    var draftID: String
    var fireAt: Date
    var identifier: String
}

/// The whole slice-C archive, one file beside `draft-index.json` in the
/// same account folder. Every field decodes if present so a file written
/// by an older build of this slice still loads.
struct DraftTimeArchive: Codable, Equatable, Sendable {
    var versions: [DraftVersion] = []
    var branches: [DraftBranchMeta] = []
    var deleted: [DeletedDraft] = []
    var queue: [OfflinePublishItem] = []
    var captures: [CaptureItem] = []
    var reminders: [DraftFinishReminder] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        versions = try c.decodeIfPresent([DraftVersion].self, forKey: .versions) ?? []
        branches = try c.decodeIfPresent([DraftBranchMeta].self, forKey: .branches) ?? []
        deleted = try c.decodeIfPresent([DeletedDraft].self, forKey: .deleted) ?? []
        queue = try c.decodeIfPresent([OfflinePublishItem].self, forKey: .queue) ?? []
        captures = try c.decodeIfPresent([CaptureItem].self, forKey: .captures) ?? []
        reminders = try c.decodeIfPresent([DraftFinishReminder].self, forKey: .reminders) ?? []
    }

    var isEmpty: Bool {
        versions.isEmpty && branches.isEmpty && deleted.isEmpty
            && queue.isEmpty && captures.isEmpty && reminders.isEmpty
    }

    /// Every local media id the archive still needs, so orphan cleanup
    /// can never delete the photo out of a version, a deleted draft, a
    /// queued post or a capture.
    var referencedMediaIDs: Set<String> {
        var ids: Set<String> = []
        func add(_ draft: PostDraft) {
            ids.formUnion(draft.media.map(\.id))
            ids.formUnion(draft.mediaReferences)
        }
        versions.forEach { add($0.snapshot) }
        queue.forEach { add($0.snapshot) }
        for item in deleted {
            switch item.payload {
            case .post(let draft): add(draft)
            case .story(let draft):
                ids.formUnion(draft.mediaAssetIDs)
                if let media = draft.media { ids.insert(media.id) }
            case .inMail: break
            }
        }
        for capture in captures {
            if let media = capture.media { ids.insert(media.id) }
        }
        return ids
    }
}

enum DraftTimeMachineLogic {
    /// Autosave checkpoints at most this often per draft; "Save version
    /// now" and the before-restore / before-delete checkpoints ignore it.
    static let checkpointInterval: TimeInterval = 120
    static let maximumVersionsPerDraft = 50
    static let deletedRetention: TimeInterval = 30 * 24 * 3_600

    /// Content identity for "did anything the person can see change?".
    /// Sync bookkeeping, timestamps and upload progress are stripped, so
    /// a sync landing or an upload finishing is never a "version", and
    /// an edited-after-queue check is not tripped by bookkeeping.
    static func normalized(_ draft: PostDraft) -> PostDraft {
        var copy = draft
        copy.lastEdited = Date(timeIntervalSince1970: 0)
        copy.state = ""
        copy.serverID = nil
        copy.serverVersion = nil
        copy.serverUpdatedAt = nil
        copy.publishedPostID = nil
        copy.syncState = .localOnly
        copy.syncConflict = nil
        copy.media = draft.media.map { item in
            var media = item
            media.remoteAttachmentID = nil
            media.uploadState = nil
            media.uploadProgress = nil
            media.uploadError = nil
            media.uploadSessionID = nil
            media.pendingAttachmentID = nil
            return media
        }
        return copy
    }

    static func sameContent(_ lhs: PostDraft, _ rhs: PostDraft) -> Bool {
        normalized(lhs) == normalized(rhs)
    }

    static func shouldCheckpoint(
        previous: PostDraft, next: PostDraft,
        lastVersionAt: Date?, now: Date
    ) -> Bool {
        guard previous.hasContent, !sameContent(previous, next) else { return false }
        guard let lastVersionAt else { return true }
        return now.timeIntervalSince(lastVersionAt) >= checkpointInterval
    }

    /// Keeps the newest `maximumVersionsPerDraft` per draft.
    static func trimmedVersions(_ versions: [DraftVersion]) -> [DraftVersion] {
        var kept: [String: Int] = [:]
        return versions
            .sorted { $0.createdAt > $1.createdAt }
            .filter { version in
                let count = kept[version.draftID, default: 0]
                guard count < maximumVersionsPerDraft else { return false }
                kept[version.draftID] = count + 1
                return true
            }
    }

    static func retainedDeleted(_ deleted: [DeletedDraft], now: Date) -> [DeletedDraft] {
        deleted.filter { now.timeIntervalSince($0.deletedAt) < deletedRetention }
    }

    /// Next branch letter for a root: the root is A, branches are B, C…
    static func branchLabel(existingBranchCount: Int) -> String {
        let letters = Array("BCDEFGHIJKLMNOPQRSTUVWXYZ")
        guard existingBranchCount < letters.count else { return "B\(existingBranchCount + 1)" }
        return String(letters[existingBranchCount])
    }

    // MARK: Offline queue

    /// Only failures a later attempt can plausibly fix are queued or
    /// retried. A validation refusal, an auth failure or a conflict is
    /// the person's to resolve, and retrying it in the background would
    /// only hide it.
    static func isRetryable(_ error: any Error) -> Bool {
        if let url = error as? URLError {
            return url.code != .cancelled && url.code != .badURL
                && url.code != .unsupportedURL && url.code != .userCancelledAuthentication
        }
        if let sync = error as? DraftSyncError {
            if case .waiting = sync { return true }
            return false
        }
        if let upload = error as? MediaUploadError {
            return upload == .failed
        }
        if let api = error as? APIError {
            switch api {
            case .rejected(let status, let code), .dependencyRejected(let status, let code, _),
                 .reasonRejected(let status, let code, _):
                // A validation refusal is the person's to fix whatever
                // status carried it.
                if code.contains("VALIDATION") { return false }
                return status == 408 || status == 425 || status == 429 || status >= 500
            case .invalidResponse:
                // The answer was unusable; the idempotency key makes a
                // retry safe even if the server did commit.
                return true
            default:
                return false
            }
        }
        return false
    }

    /// 1, 2, 4, 8… minutes, capped at an hour. `attempts` is the count
    /// of failures so far, including the one just seen.
    static func backoff(attempts: Int) -> TimeInterval {
        let exponent = min(max(attempts - 1, 0), 6)
        return min(60 * pow(2, Double(exponent)), 3_600)
    }

    /// A poll attaches through a second endpoint after the post lands,
    /// owned by the composer store. Queueing one here would publish the
    /// post without its poll, so polls are refused plainly.
    static func queueRefusal(for draft: PostDraft) -> String? {
        if draft.poll != nil || draft.creationKind == CreationKind.poll.rawValue {
            return "Polls can’t wait in the offline queue yet — the poll attaches after the post, so open the draft and post it when you’re back online."
        }
        if !draft.hasContent { return "This draft is empty." }
        return nil
    }

    // MARK: Quiet Hours

    /// The first instant at or after `date` that is outside the person's
    /// Quiet Hours. The window is evaluated in its saved time zone by
    /// `QuietHoursWindow` itself (the same reading the server uses for
    /// push), and stepping by whole minutes keeps daylight-saving edges
    /// honest instead of doing wall-clock arithmetic that can land in a
    /// skipped hour. A manual "until I turn it off" has no known end, so
    /// it never moves a post; the screen says so.
    static func quietAdjusted(_ date: Date, window: QuietHoursWindow) -> Date {
        var candidate = date
        if window.manualActive, let until = window.manualUntil,
           candidate < until, window.manualActiveNow(candidate) {
            candidate = until
        }
        guard window.enabled, window.contains(candidate) else { return candidate }
        // Start from the top of the current minute so the result is the
        // exact end of the window, not end-plus-the-seconds picked.
        candidate = Date(timeIntervalSince1970: (candidate.timeIntervalSince1970 / 60).rounded(.down) * 60)
        var steps = 0
        while window.contains(candidate), steps < 48 * 60 {
            candidate = candidate.addingTimeInterval(60)
            steps += 1
        }
        return candidate
    }

    static func isQuiet(_ date: Date, window: QuietHoursWindow) -> Bool {
        quietAdjusted(date, window: window) != date
    }

    // MARK: Captures

    /// Splits captured text into words plus the first real http(s) link.
    /// Only http(s) is kept as a link — a pasted `javascript:` or file
    /// URL stays plain text and is never offered as a post link.
    static func captureParts(_ raw: String) -> (text: String, urlString: String?)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let words = trimmed.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).map(String.init)
        let link = words.first { word in
            guard let url = URL(string: word), let scheme = url.scheme?.lowercased(),
                  scheme == "https" || scheme == "http", url.host != nil else { return false }
            return true
        }
        guard let link else { return (trimmed, nil) }
        let rest = words.filter { $0 != link }.joined(separator: " ")
        return (rest, link)
    }
}
