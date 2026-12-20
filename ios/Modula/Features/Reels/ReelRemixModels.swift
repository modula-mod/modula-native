import Foundation
import Observation

// MARK: - P7 Reels completion: Duet / Stitch / Remix / Series / Templates / Trial / retention
//
// The viewer, editor and templates in this file work against the FEATURES.md §12
// P7 contract. CM2 truth slice: the composer does NOT compose a duet, stitch or
// remix — it publishes the person's own standalone video, and the server can
// only link that video back to the original. No layout, template timing, clip
// slot, caption or attribution is applied by the composer, so nothing here may
// promise otherwise. Server outcomes are typed (never flattened to Bool), a
// local series is labelled device-only (there is no outbox, so it will not
// sync), and retention stays on this device.

// MARK: - Remix kinds

enum ReelRemixKind: String, Codable, CaseIterable, Sendable {
    case duet
    case stitch
    case remix

    var title: String {
        switch self {
        case .duet: "Duet"
        case .stitch: "Stitch"
        case .remix: "Remix"
        }
    }

    var symbol: String {
        switch self {
        case .duet: "rectangle.split.2x1"
        case .stitch: "scissors"
        case .remix: "arrow.triangle.2.circlepath"
        }
    }

    /// What actually happens today, not the TikTok / Instagram sense. The
    /// composer publishes a standalone video; only the server link carries
    /// the kind. Stitch cannot even link yet: the server requires a clip
    /// window from the original, and no clip is taken.
    var explainer: String {
        switch self {
        case .duet: "Link your own standalone video to this reel as a duet. The original is not added to your video, and nothing plays side by side."
        case .stitch: "A stitch needs a clip from the original. The composer cannot take that clip yet, so a stitch cannot be published today."
        case .remix: "Link your own standalone video to this reel as a remix. The original is not added to your video."
        }
    }

    /// Suggested attribution text for the draft note only. It is NOT
    /// prepended to anything the composer publishes.
    func attributionLine(creatorHandle: String) -> String {
        let handle = creatorHandle.isEmpty ? "the creator" : "@\(creatorHandle)"
        return switch self {
        case .duet: "Duet with \(handle)"
        case .stitch: "Stitch with \(handle)"
        case .remix: "Remix of \(handle)’s reel"
        }
    }
}

// MARK: - Published provenance (finds 427/428)

/// What the server itself says a published reel is linked to
/// (`remixOf` on the reel DTO). The app used to drop this field, so a
/// linked duet or remix showed no credit at all once published. Only
/// the server's word is carried: it names the source reel and the
/// kind, and — when the server sends it — the exact clip window a
/// stitch reuses. It does not name the source creator, so no name is
/// invented here; opening the original shows its identity. Absence
/// means no provenance is shown, which is also how a withdrawn or
/// no-longer-public source stops being pointed at: the server simply
/// stops sending the field, and nothing cached in this value can
/// resurrect it on the next load.
struct ReelProvenance: Hashable, Sendable {
    let sourceReelID: String
    let kind: ReelRemixKind
    /// Both set or both nil: a half or impossible window is not shown.
    let clipStartMs: Int?
    let clipEndMs: Int?

    static func decode(from value: JSONValue?, ownReelID: String) -> ReelProvenance? {
        guard let value,
              let source = value["sourceReelId"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !source.isEmpty, source != ownReelID,
              let raw = value["kind"]?.string,
              let kind = ReelRemixKind(rawValue: raw) else { return nil }
        var start: Int?
        var end: Int?
        if let s = value["clipStartMs"]?.int, let e = value["clipEndMs"]?.int,
           s >= 0, e > s {
            start = s; end = e
        }
        return ReelProvenance(sourceReelID: source, kind: kind, clipStartMs: start, clipEndMs: end)
    }

    /// 0:05, 12:34, 1:02:03 — whole seconds, truncated, never rounded
    /// up past the moment the server named.
    static func timestamp(ms: Int) -> String {
        let total = max(0, ms) / 1_000
        let h = total / 3_600, m = (total % 3_600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s)
                     : String(format: "%d:%02d", m, s)
    }

    var label: String {
        if let clipStartMs, let clipEndMs {
            return "\(kind.title) · original \(Self.timestamp(ms: clipStartMs))–\(Self.timestamp(ms: clipEndMs))"
        }
        return "\(kind.title) · linked to the original reel"
    }

    var accessibilityLabel: String {
        if let clipStartMs, let clipEndMs {
            return "\(kind.title), using the original reel from \(Self.timestamp(ms: clipStartMs)) to \(Self.timestamp(ms: clipEndMs)). Opens the original reel."
        }
        return "\(kind.title), linked to the original reel. Opens the original reel."
    }
}

// MARK: - Typed server outcomes (CM2)

/// Why a remix / trial / series call did not land. These used to flatten to
/// `false` / `nil`, so "the creator said no", "already a remix", "the details
/// were rejected" and "you are offline" all read as "it will sync later".
enum ReelServerFailure: String, Codable, Hashable, Sendable {
    case forbidden
    case conflict
    case validation
    case notFound
    /// The route is not on this server build at all.
    case unavailable
    case offline
    case unauthenticated
    case server
    case invalidResponse
    case rateLimited
    /// The account/session changed mid-call. Never writable: nothing from
    /// the previous account may be stored under the new one.
    case accountChanged
    /// Timeout / connection lost after the request may have been sent.
    case outcomeUnknown
    /// Local refusal, never sent: the link candidate is too old to confirm.
    case candidateExpired
    case unknown

    /// Plain reason, to follow "… because ".
    var reason: String {
        switch self {
        case .forbidden: "the server did not allow it"
        case .conflict: "it conflicts with what is already on the server"
        case .validation: "the server rejected the details"
        case .notFound: "it was not found on the server"
        case .unavailable: "this is not available on the server yet"
        case .offline: "you appear to be offline"
        case .unauthenticated: "you need to sign in again"
        case .server: "the server had a problem"
        case .invalidResponse: "the server returned something the app could not read"
        case .rateLimited: "too many requests were made — wait a moment"
        case .accountChanged: "the account changed"
        case .outcomeUnknown: "the connection was lost before the server answered"
        case .candidateExpired: "the 24-hour confirmation window has ended"
        case .unknown: "something went wrong"
        }
    }

    /// Only a request that never reached a live route may fall back to
    /// device-only storage: not-connected / DNS (`.offline`) or a missing
    /// route. A timeout, lost connection, 5xx or unreadable answer may
    /// still have been applied, so a local copy could duplicate it.
    var allowsDeviceOnlyFallback: Bool {
        self == .offline || self == .unavailable
    }

    /// True when a mutation may have landed despite the error. Copy for
    /// these must say the outcome is unknown, never that it did not happen.
    var mayHaveLanded: Bool {
        switch self {
        case .outcomeUnknown, .server, .invalidResponse, .unknown: true
        case .forbidden, .conflict, .validation, .notFound, .unavailable,
             .offline, .unauthenticated, .rateLimited, .accountChanged,
             .candidateExpired: false
        }
    }

    static func from(_ error: Error) -> ReelServerFailure {
        if let network = error as? URLError {
            switch network.code {
            case .notConnectedToInternet, .cannotFindHost, .dnsLookupFailed:
                return .offline
            case .timedOut, .networkConnectionLost, .cannotConnectToHost:
                return .outcomeUnknown
            default:
                return .unknown
            }
        }
        guard let api = error as? APIError else { return .unknown }
        switch api {
        case .routeNotFound:
            return .unavailable
        case .unauthenticated:
            return .unauthenticated
        case .invalidResponse:
            return .invalidResponse
        case .accountChanged:
            return .accountChanged
        case .rejected(let status, let code), .dependencyRejected(let status, let code, _),
             .reasonRejected(let status, let code, _):
            // Only codes the server actually sends (ApiErrorCode).
            switch code {
            case "FORBIDDEN", "PERMISSION_DENIED": return .forbidden
            case "CONFLICT": return .conflict
            case "VALIDATION_FAILED", "BAD_REQUEST": return .validation
            case "NOT_FOUND": return .notFound
            case "UNAUTHENTICATED": return .unauthenticated
            case "CAPABILITY_DISABLED", "CAPABILITY_UNAVAILABLE": return .unavailable
            case "RATE_LIMITED": return .rateLimited
            case "SERVER_ERROR": return .server
            default: break
            }
            switch status {
            case 401: return .unauthenticated
            case 403: return .forbidden
            case 404: return .notFound
            case 409: return .conflict
            case 400, 422: return .validation
            case 429: return .rateLimited
            case 500...599: return .server
            default: return .unknown
            }
        case .unconfigured, .secureStorage, .stepUpRequired:
            return .unknown
        }
    }
}

enum ReelActionOutcome: Equatable, Sendable {
    case success
    case failed(ReelServerFailure)

    var succeeded: Bool { self == .success }
    var failure: ReelServerFailure? {
        if case .failed(let failure) = self { return failure }
        return nil
    }
}

enum ReelValueOutcome<Value: Sendable>: Sendable {
    case success(Value)
    case failed(ReelServerFailure)
}

/// The source creator's per-kind permission, from
/// GET /v1/reels/:id/remix-settings (server main: allowDuet / allowStitch /
/// allowRemix, default allowed only when the server says so). Decoded
/// strictly: a missing flag is not permission.
struct ReelRemixSettings: Equatable, Sendable {
    let allowDuet: Bool
    let allowStitch: Bool
    let allowRemix: Bool

    func allows(_ kind: ReelRemixKind) -> Bool {
        switch kind {
        case .duet: allowDuet
        case .stitch: allowStitch
        case .remix: allowRemix
        }
    }

    static func decode(from value: JSONValue, expectedReelID: String) -> ReelRemixSettings? {
        guard value["reelId"]?.string == expectedReelID else { return nil }
        guard let allowDuet = value["allowDuet"]?.bool,
              let allowStitch = value["allowStitch"]?.bool,
              let allowRemix = value["allowRemix"]?.bool else { return nil }
        return ReelRemixSettings(allowDuet: allowDuet, allowStitch: allowStitch, allowRemix: allowRemix)
    }
}

/// Whether the editor may hand off to the composer at all. Fail closed:
/// permission not checked, or not checkable, is not permission. Saving a
/// draft note on this device stays allowed in every state.
enum ReelRemixSettingsState: Equatable, Sendable {
    case checking
    case loaded(ReelRemixSettings)
    case failed(ReelServerFailure)

    func continueBlockReason(kind: ReelRemixKind) -> String? {
        // The server requires clipStartMs/clipEndMs for a stitch and the
        // composer takes no clip from the original, so this link could only
        // ever fail validation — or worse, claim a clip that is not there.
        if kind == .stitch {
            return "Stitch is not available yet: the composer cannot take a clip from the original. You can save this as a draft note."
        }
        switch self {
        case .checking:
            return "Checking whether the creator allows this…"
        case .failed(let failure):
            return "Could not check whether the creator allows this, because \(failure.reason). You can save a draft note, but not continue until the check succeeds."
        case .loaded(let settings):
            return settings.allows(kind)
                ? nil
                : "The creator does not allow a \(kind.title.lowercased()) of this reel."
        }
    }

    func canContinue(kind: ReelRemixKind) -> Bool {
        continueBlockReason(kind: kind) == nil
    }
}

/// What became of a draft's Trial request, recorded on the draft itself so
/// the outcome is visible in Remix drafts instead of silently dropped.
enum ReelTrialState: String, Codable, Hashable, Sendable {
    case started
    case notStarted
    /// The remix link did not land, so no trial was ever requested.
    case notAttempted
}

/// Account identity captured before an await: the store generation (moved
/// on every account reset) plus the client session binding. A completion
/// may write local state only while both still match, so a switch or purge
/// during a call can never resurrect the previous account's draft/series.
struct ReelAccountScope: Equatable, Sendable {
    let generation: Int
    let binding: GreenfieldClient.AccountBinding?

    func matches(generation: Int, binding: GreenfieldClient.AccountBinding?) -> Bool {
        self.generation == generation && self.binding == binding
    }
}

// MARK: - Templates

struct ReelTemplate: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let title: String
    let detail: String
    /// Built-ins declare a kind. The server DTO has no kind at all, so a
    /// server template stores a placeholder here (an owned caller reads
    /// this non-optional) with `kindIsDeclared == false`; UI must use
    /// `declaredKind`, never label it, and picking one never changes the
    /// editor's kind.
    let kind: ReelRemixKind
    var kindIsDeclared: Bool? = nil
    let slotCount: Int
    let suggestedDurationSeconds: Int
    let captionPrompt: String
    let musicHint: String

    var declaredKind: ReelRemixKind? { kindIsDeclared == false ? nil : kind }

    var durationLabel: String {
        if suggestedDurationSeconds < 60 { return "\(suggestedDurationSeconds) sec" }
        return "\(suggestedDurationSeconds / 60) min"
    }

    /// Built-in note ideas only. Nothing here composes, lays out, reuses
    /// audio or takes a clip: the composer publishes a standalone video
    /// and does not receive the template, so no row may promise otherwise.
    static let builtIn: [ReelTemplate] = [
        ReelTemplate(
            id: "reaction-note", title: "Reaction note",
            detail: "Plan your own standalone reaction video. The original is not added to it.",
            kind: .duet, slotCount: 1, suggestedDurationSeconds: 15,
            captionPrompt: "My honest reaction", musicHint: ""
        ),
        ReelTemplate(
            id: "response-note", title: "Response note",
            detail: "Note the point you want to answer in your own standalone video.",
            kind: .duet, slotCount: 1, suggestedDurationSeconds: 30,
            captionPrompt: "Here is my take", musicHint: ""
        ),
        ReelTemplate(
            id: "stitch-plan", title: "Stitch plan (note only)",
            detail: "Plan a response for later. No clip can be taken from the original today, so this cannot be published as a stitch.",
            kind: .stitch, slotCount: 1, suggestedDurationSeconds: 30,
            captionPrompt: "Here is what I think", musicHint: ""
        ),
        ReelTemplate(
            id: "before-after", title: "Before / After",
            detail: "Plan your own before-and-after video, in your own clips.",
            kind: .remix, slotCount: 2, suggestedDurationSeconds: 20,
            captionPrompt: "Before and after", musicHint: ""
        ),
        ReelTemplate(
            id: "countdown", title: "Countdown",
            detail: "Plan three beats, then the payoff, in your own video.",
            kind: .remix, slotCount: 3, suggestedDurationSeconds: 15,
            captionPrompt: "Wait for it", musicHint: ""
        ),
    ]

    /// Strict server ReelTemplateDto: every core field present and
    /// consistent, no invented kind/slots/duration. A malformed row fails
    /// the whole list rather than becoming partial success.
    static func decode(from value: JSONValue) -> ReelTemplate? {
        guard let id = value["id"]?.string, !id.isEmpty,
              let title = value["title"]?.string, !title.isEmpty,
              let clipCount = value["clipCount"]?.int, clipCount > 0,
              value["slotCount"]?.int == clipCount,
              let durations = value["clipDurationsMs"]?.array,
              durations.count == clipCount,
              durations.allSatisfy({ ($0.int ?? 0) > 0 }),
              let seconds = value["suggestedDurationSeconds"]?.int, seconds > 0,
              value["description"] != nil,
              value["description"]?.string != nil || value["description"] == .null
        else { return nil }
        return ReelTemplate(
            id: id, title: title,
            detail: value["description"]?.string ?? "",
            kind: .remix, kindIsDeclared: false,
            slotCount: clipCount, suggestedDurationSeconds: seconds,
            captionPrompt: "", musicHint: ""
        )
    }

    static func decodeList(from value: JSONValue) -> [ReelTemplate]? {
        guard let items = value["items"]?.array else { return nil }
        let decoded = items.map(decode(from:))
        guard decoded.allSatisfy({ $0 != nil }) else { return nil }
        let templates = decoded.compactMap { $0 }
        guard Set(templates.map(\.id)).count == templates.count else { return nil }
        return templates
    }
}

// MARK: - Remix drafts (on-device until the server can link them)

enum ReelRemixDraftStatus: String, Codable, Sendable {
    case draft
    case published
    case serverPending

    var label: String {
        switch self {
        case .draft: "Draft"
        case .published: "Published"
        // No retry queue exists, so "pending" would be a promise.
        case .serverPending: "Published — link not confirmed"
        }
    }
}

/// The exact public video recorded after a handoff, snapshotted from the
/// published post at publish time so Remix drafts can identify it (caption,
/// publish time, thumbnail when the server already had one, duration) and
/// open it, instead of asking the person to confirm a bare id. A candidate
/// with no snapshot is never recorded, and a pre-snapshot persisted id is
/// ignored on decode rather than offered for linking. Confirmation is
/// bounded to 24 hours: after that the draft cannot link it, so a trial is
/// never requested days after publish as if it were fresh.
struct ReelLinkCandidate: Codable, Hashable, Sendable {
    let postID: String
    let caption: String?
    let publishedAt: Date
    let recordedAt: Date
    let thumbnailURL: URL?
    let duration: TimeInterval?

    static let confirmationWindow: TimeInterval = 24 * 60 * 60
    var expiresAt: Date { recordedAt.addingTimeInterval(Self.confirmationWindow) }
    func isExpired(now: Date = Date()) -> Bool { now >= expiresAt }
}

extension ReelLinkCandidate {
    init(reel: Reel, recordedAt: Date = Date()) {
        // The selected, resolved media only, as in `Reel.attachment`:
        // the canonical post may hold a different video first and keeps
        // unresolved payload URLs, and this snapshot is persisted.
        self.init(
            postID: reel.id,
            caption: reel.caption,
            publishedAt: reel.createdAt,
            recordedAt: recordedAt,
            thumbnailURL: reel.media?.posterURL,
            duration: reel.media?.duration
        )
    }
}

struct ReelRemixDraft: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let sourceReelID: String
    let sourceCaption: String?
    let sourceCreatorName: String
    let sourceCreatorHandle: String
    var kind: ReelRemixKind
    var templateID: String?
    /// Snapshot of the picked template, so a draft saved with a
    /// server-catalogue template reopens with it (built-ins alone cannot
    /// resolve server ids).
    var templateSnapshot: ReelTemplate?
    var caption: String
    /// Trial asked for on this draft. Requested only after a successful
    /// server link; `trialState` records what actually became of it.
    var trial: Bool
    let createdAt: Date
    var status: ReelRemixDraftStatus
    var publishedPostID: String?
    /// True once POST /v1/reels/:id/remixes has linked this draft to its source.
    var serverLinked: Bool
    /// Why the link did not land, when it was attempted and failed.
    /// Optional so drafts saved before CM2 still decode.
    var linkFailure: ReelServerFailure? = nil
    var trialState: ReelTrialState? = nil
    var trialFailure: ReelServerFailure? = nil
    /// When the server confirmed the trial, so copy never stays
    /// present-tense after its 24 hours.
    var trialStartedAt: Date? = nil
    /// A public video published after handoff, awaiting the person's
    /// explicit confirmation before any link is attempted. The owned
    /// composer only reports public publishes, so a private/scheduled
    /// publish followed by an unrelated public one must never auto-link.
    var linkCandidate: ReelLinkCandidate? = nil

    /// Published (or awaiting link confirmation) drafts are records, not
    /// editable notes: kind/caption/trial must not rewrite the outcome.
    var isImmutable: Bool { status != .draft || linkCandidate != nil }

    var outcomeNotes: [String] { outcomeNotes(now: Date()) }

    func outcomeNotes(now: Date) -> [String] {
        if status == .draft {
            guard let candidate = linkCandidate else { return [] }
            let published = candidate.publishedAt.formatted(date: .abbreviated, time: .shortened)
            let expiry = candidate.expiresAt.formatted(date: .abbreviated, time: .shortened)
            if candidate.isExpired(now: now) {
                return ["A public video published \(published) was recorded after this handoff, but its confirmation window ended \(expiry). Nothing was linked, and it can no longer be linked from this draft. Dismiss it in Remix drafts to edit this draft again."]
            }
            var notes = ["A public video published \(published) was recorded after this handoff. Nothing is linked yet — Remix drafts shows that video and can open it; confirm only if it is the video for this draft, by \(expiry). After that it cannot be linked from this draft. Private or scheduled videos are never linked."]
            if trial {
                notes.append("If you confirm and the link lands, the trial is requested at confirmation time, not backdated to when the video was published.")
            }
            return notes
        }
        var notes: [String] = []
        if serverLinked {
            notes.append("Linked to the original reel on the server. Your video itself is standalone — the original is not in it.")
        } else if let linkFailure, linkFailure.mayHaveLanded {
            notes.append("Published as a standalone video. Whether the link landed is unknown, because \(linkFailure.reason). Check the reel before assuming either way; nothing will retry automatically.")
        } else if let linkFailure {
            notes.append("Published as a standalone video — not linked to the original, because \(linkFailure.reason). Nothing will retry this link.")
        } else {
            notes.append("Published — whether it linked to the original was not recorded.")
        }
        if trial {
            switch trialState {
            case .started:
                if let trialStartedAt {
                    let end = trialStartedAt.addingTimeInterval(24 * 60 * 60)
                    notes.append(now < end
                        ? "A 24-hour trial was started; it was due to run until \(end.formatted(date: .abbreviated, time: .shortened)), showing the reel to non-followers first."
                        : "A 24-hour trial was started and its 24 hours have passed.")
                } else {
                    notes.append("A trial was started at publish time; whether it is still running was not recorded.")
                }
            case .notStarted:
                if let trialFailure, trialFailure.mayHaveLanded {
                    notes.append("Whether the trial started is unknown, because \(trialFailure.reason).")
                } else {
                    let because = trialFailure.map { ", because \($0.reason)" } ?? ""
                    notes.append("Trial did not start\(because). The reel published normally.")
                }
            case .notAttempted:
                notes.append(linkFailure?.mayHaveLanded == true
                    ? "Trial was not requested, because the link outcome is unknown."
                    : "Trial was not requested, because the remix link did not land. The reel published normally.")
            case nil:
                notes.append("Whether the trial started was not recorded.")
            }
        }
        return notes
    }

    var template: ReelTemplate? {
        if let templateSnapshot { return templateSnapshot }
        guard let templateID else { return nil }
        return ReelTemplate.builtIn.first { $0.id == templateID }
    }

    /// Suggested caption text kept with the draft note: attribution first,
    /// then the creator's own words. The composer never receives it, so it
    /// is not the published caption unless the person types it there.
    var attributionCaption: String {
        let line = kind.attributionLine(creatorHandle: sourceCreatorHandle)
        let trimmed = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return line }
        return "\(line)\n\(trimmed)"
    }

    static func fresh(source: Reel, kind: ReelRemixKind, template: ReelTemplate?) -> ReelRemixDraft {
        ReelRemixDraft(
            id: UUID().uuidString,
            sourceReelID: source.id,
            sourceCaption: source.caption,
            sourceCreatorName: source.creator.displayName,
            sourceCreatorHandle: source.creator.handle,
            kind: kind,
            templateID: template?.id,
            templateSnapshot: template,
            caption: template?.captionPrompt ?? "",
            trial: false,
            createdAt: Date(),
            status: .draft,
            publishedPostID: nil,
            serverLinked: false
        )
    }
}

@MainActor @Observable
final class ReelRemixDraftStore {
    static let shared = ReelRemixDraftStore()
    private let key = "reels.remix.drafts.v1"
    private(set) var drafts: [ReelRemixDraft] = []

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([ReelRemixDraft].self, from: data) {
            drafts = decoded.sorted { $0.createdAt > $1.createdAt }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(drafts) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// Settings audit S01: remix drafts are account content, memory and defaults alike.
    func resetForAccountChange() {
        drafts = []
        UserDefaults.standard.removeObject(forKey: key)
    }

    func upsert(_ draft: ReelRemixDraft) {
        if let index = drafts.firstIndex(where: { $0.id == draft.id }) {
            drafts[index] = draft
        } else {
            drafts.insert(draft, at: 0)
        }
        drafts.sort { $0.createdAt > $1.createdAt }
        save()
    }

    func remove(_ draft: ReelRemixDraft) {
        drafts.removeAll { $0.id == draft.id }
        save()
    }

    func draft(id: String) -> ReelRemixDraft? { drafts.first { $0.id == id } }

    func drafts(forSourceReelID id: String) -> [ReelRemixDraft] {
        drafts.filter { $0.sourceReelID == id }
    }
}

// MARK: - Series (grouped episodic reels — YouTube Shorts Series model)

struct ReelSeries: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var title: String
    var detail: String
    var creatorID: String
    var reelIDs: [String]
    let createdAt: Date
    var updatedAt: Date
    /// True only for a series the server returned; false for one created on
    /// this device. Nil for series stored before CM2, whose origin was not
    /// recorded. There is no outbox: a device-only series will not sync.
    var serverConfirmed: Bool? = nil

    var storageLabel: String {
        switch serverConfirmed {
        case true: "On the server"
        case false: "On this device only — it will not sync"
        case nil: "Sync status unknown — treat it as on this device only"
        }
    }

    var episodeCount: Int { reelIDs.count }

    func episodeNumber(of reelID: String) -> Int? {
        reelIDs.firstIndex(of: reelID).map { $0 + 1 }
    }

    var label: String {
        episodeCount == 1 ? "Series · 1 episode" : "Series · \(episodeCount) episodes"
    }

    /// Strict ReelSeriesDto; a malformed row fails the whole list.
    static func decode(from value: JSONValue) -> ReelSeries? {
        guard let id = value["id"]?.string, !id.isEmpty,
              let title = value["title"]?.string,
              let owner = value["ownerActorId"]?.string, !owner.isEmpty,
              let reelIDs = value["reelIds"]?.array,
              reelIDs.allSatisfy({ $0.string != nil }),
              value["description"] != nil,
              value["description"]?.string != nil || value["description"] == .null,
              let created = MessagingPayloadDecoder.decodeDate(value["createdAt"]?.string),
              let updated = MessagingPayloadDecoder.decodeDate(value["updatedAt"]?.string)
        else { return nil }
        let ids = reelIDs.compactMap(\.string)
        guard Set(ids).count == ids.count else { return nil }
        return ReelSeries(
            id: id, title: title, detail: value["description"]?.string ?? "",
            creatorID: owner, reelIDs: ids, createdAt: created, updatedAt: updated,
            serverConfirmed: true
        )
    }

    static func decodeList(from value: JSONValue) -> [ReelSeries]? {
        guard let items = value["items"]?.array else { return nil }
        let decoded = items.map(decode(from:))
        guard decoded.allSatisfy({ $0 != nil }) else { return nil }
        let series = decoded.compactMap { $0 }
        guard Set(series.map(\.id)).count == series.count else { return nil }
        return series
    }

    /// Reconcile a successful, complete server list: server copies win,
    /// server-confirmed series the server no longer returns are dropped
    /// (deleted elsewhere), device-only stay, and legacy-unknown resolve
    /// (present = server copy above, absent = device-only).
    static func reconciled(local: [ReelSeries], server: [ReelSeries]) -> [ReelSeries] {
        let serverIDs = Set(server.map(\.id))
        var result = server
        for item in local where !serverIDs.contains(item.id) {
            switch item.serverConfirmed {
            case true: continue
            case false: result.append(item)
            case nil:
                var resolved = item; resolved.serverConfirmed = false; result.append(resolved)
            }
        }
        return result.sorted { $0.updatedAt > $1.updatedAt }
    }
}

@MainActor @Observable
final class ReelSeriesStore {
    static let shared = ReelSeriesStore()
    private let key = "reels.series.v1"
    private(set) var series: [ReelSeries] = []
    /// Moved on every local mutation, so a sync fetched before a quick
    /// add/remove can be discarded and refetched instead of erasing it.
    private(set) var mutationGeneration = 0

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([ReelSeries].self, from: data) {
            series = decoded.sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    private func save() {
        mutationGeneration += 1
        if let data = try? JSONEncoder().encode(series) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func resetForAccountChange() {
        mutationGeneration += 1
        series = []
        UserDefaults.standard.removeObject(forKey: key)
    }

    @discardableResult
    func create(title: String, detail: String, creatorID: String, firstReelID: String?) -> ReelSeries {
        let item = ReelSeries(
            id: UUID().uuidString,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            detail: detail.trimmingCharacters(in: .whitespacesAndNewlines),
            creatorID: creatorID,
            reelIDs: firstReelID.map { [$0] } ?? [],
            createdAt: Date(),
            updatedAt: Date(),
            serverConfirmed: false
        )
        series.insert(item, at: 0)
        save()
        return item
    }

    func upsert(_ item: ReelSeries) {
        if let index = series.firstIndex(where: { $0.id == item.id }) {
            series[index] = item
        } else {
            series.insert(item, at: 0)
        }
        series.sort { $0.updatedAt > $1.updatedAt }
        save()
    }

    func remove(_ item: ReelSeries) {
        series.removeAll { $0.id == item.id }
        save()
    }

    func add(reelID: String, to item: ReelSeries) {
        guard var current = series.first(where: { $0.id == item.id }),
              !current.reelIDs.contains(reelID) else { return }
        current.reelIDs.append(reelID)
        current.updatedAt = Date()
        upsert(current)
    }

    func remove(reelID: String, from item: ReelSeries) {
        guard var current = series.first(where: { $0.id == item.id }) else { return }
        current.reelIDs.removeAll { $0 == reelID }
        current.updatedAt = Date()
        upsert(current)
    }

    func replaceAll(_ items: [ReelSeries]) {
        series = items
        save()
    }

    func series(containing reelID: String) -> ReelSeries? {
        series.first { $0.reelIDs.contains(reelID) }
    }

    func series(id: String) -> ReelSeries? { series.first { $0.id == id } }
}

// MARK: - Retention metrics (client-side watch data, Instagram model)
//
// The server sibling owns aggregate retention; the app records what it can see
// directly — starts, watch time, completions and the quartile where viewers
// drop off — and shows it to the creator in Reel insights. No data leaves the
// device in this step.

struct ReelRetentionSnapshot: Codable, Hashable, Sendable {
    let reelID: String
    var views: Int
    var starts: Int
    var completions: Int
    var totalWatchSeconds: Double
    /// Viewers whose watch ended in each quartile of the reel.
    var dropOffQuarters: [Int]

    static let empty = ReelRetentionSnapshot(
        reelID: "", views: 0, starts: 0, completions: 0, totalWatchSeconds: 0, dropOffQuarters: [0, 0, 0, 0]
    )

    var completionRate: Double {
        guard starts > 0 else { return 0 }
        return Double(completions) / Double(starts)
    }

    var averageWatchSeconds: Double {
        guard views > 0 else { return 0 }
        return totalWatchSeconds / Double(views)
    }

    var completionPercentLabel: String {
        "\(Int((completionRate * 100).rounded()))%"
    }
}

@MainActor @Observable
final class ReelRetentionStore {
    static let shared = ReelRetentionStore()
    private let key = "reels.retention.v1"
    private(set) var snapshots: [String: ReelRetentionSnapshot] = [:]

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([String: ReelRetentionSnapshot].self, from: data) {
            snapshots = decoded
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(snapshots) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func resetForAccountChange() {
        snapshots = [:]
        UserDefaults.standard.removeObject(forKey: key)
    }

    func snapshot(for reelID: String) -> ReelRetentionSnapshot {
        snapshots[reelID] ?? ReelRetentionSnapshot(
            reelID: reelID, views: 0, starts: 0, completions: 0,
            totalWatchSeconds: 0, dropOffQuarters: [0, 0, 0, 0]
        )
    }

    func recordStart(reelID: String) {
        var current = snapshot(for: reelID)
        current.views += 1
        current.starts += 1
        snapshots[reelID] = current
        save()
    }

    /// fractionWatched is 0...1 of the reel's duration at the moment viewing ended.
    func recordWatch(reelID: String, watchedSeconds: Double, fractionWatched: Double) {
        var current = snapshot(for: reelID)
        current.totalWatchSeconds += max(0, watchedSeconds)
        let clamped = min(max(fractionWatched, 0), 1)
        let bucket = min(3, Int(clamped * 4))
        if current.dropOffQuarters.count == 4 {
            current.dropOffQuarters[bucket] += 1
        }
        if clamped >= 0.9 { current.completions += 1 }
        snapshots[reelID] = current
        save()
    }

}
