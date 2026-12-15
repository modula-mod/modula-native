import Foundation

// MARK: - P1 LIVE streaming: models + payload decoding
//
// Client side of the design in ~/workspace/live-streaming/DESIGN.md §5.
// The server API is built in parallel (branch server/p1-live-streaming); every
// decoder below is deliberately tolerant: unknown fields are ignored, optional
// fields fall back, and the stream object is accepted at the response root or
// under a "stream" key, so the client survives the server's exact field naming.
//
// Assumptions (see LiveRepository): route shapes follow DESIGN.md §5 verbatim;
// the token response carries the LiveKit URL (or capabilities does).

enum LiveStreamStatus: String, Codable, Equatable, Sendable {
    case scheduled, live, ended, cancelled
}

enum LiveChatMode: String, Codable, Equatable, Sendable {
    case open, slow, followers, off

    var title: String {
        switch self {
        case .open: "Everyone can comment"
        case .slow: "Slow mode"
        case .followers: "Followers only"
        case .off: "Comments off"
        }
    }
}

enum LiveAudience: String, Codable, Equatable, Sendable {
    /// v1 only ships public lives (DESIGN.md §3). The other cases are reserved
    /// for later; the setup UI offers Everyone only.
    case everyone, followers, closeFriends

    var title: String {
        switch self {
        case .everyone: "Everyone"
        case .followers: "Followers"
        case .closeFriends: "Close friends"
        }
    }
}

struct LiveHost: Equatable, Sendable {
    var actorId: String
    var handle: String
    var displayName: String?
    var avatarURL: URL?
    var isFollowing: Bool?

    init(actorId: String, handle: String, displayName: String? = nil, avatarURL: URL? = nil, isFollowing: Bool? = nil) {
        self.actorId = actorId
        self.handle = handle
        self.displayName = displayName
        self.avatarURL = avatarURL
        self.isFollowing = isFollowing
    }
}

/// The viewer context the server returns ONLY on GET one stream
/// (domains/live service getStream/viewerContext; list, PATCH and
/// go-live DTOs omit it). Optional on the stream so "not reported"
/// never overwrites a known role with false. Note the server sets
/// isModerator for the host too.
struct LiveViewerContext: Equatable, Sendable {
    var isHost: Bool
    var isModerator: Bool
    var isMuted: Bool
    var isBanned: Bool
}

struct LiveStream: Identifiable, Equatable, Sendable {
    var id: String
    var host: LiveHost
    var title: String
    var status: LiveStreamStatus
    var audience: String?
    var scheduledFor: Date?
    var startedAt: Date?
    var endedAt: Date?
    var viewerCount: Int
    var peakViewers: Int
    var chatMode: LiveChatMode
    var recordingURL: URL?
    var replayReelId: String?
    var createdAt: Date?
    var updatedAt: Date?
    var viewerContext: LiveViewerContext? = nil

    var isHost: Bool { viewerContext?.isHost ?? false }
    var isModerator: Bool { viewerContext?.isModerator ?? false }
    var isMuted: Bool { viewerContext?.isMuted ?? false }
    var isBanned: Bool { viewerContext?.isBanned ?? false }

    var displayTitle: String { title.isEmpty ? "Untitled live" : title }
    var isLive: Bool { status == .live }
    var hasReplay: Bool { replayReelId != nil }
}

struct LiveChatMessage: Identifiable, Equatable, Sendable {
    var id: String
    var streamId: String
    var actorId: String
    var authorHandle: String
    var authorDisplayName: String?
    var body: String
    var createdAt: Date?
    var deletedAt: Date?
    var deletedBy: String?

    var isDeleted: Bool { deletedAt != nil }
}

/// I07: one live-chat send owns its words from the tap to the outcome, and a
/// failure keeps them instead of dropping them into an error string.
///
/// The draft is handed over synchronously in `begin`, so anything typed while
/// the request is away is the next comment from the first keystroke; no
/// completion ever writes the live draft. Sends are serialised (the server
/// rate-limits chat anyway), but failures accumulate: resolving one is never
/// the price of sending the next, and a second failure cannot overwrite the
/// first.
///
/// There is deliberately no blind retry. Server check 2026-12-10 (modula-latest
/// main 8832137c, register-live-routes + domains/live/service): `POST
/// /v1/live/streams/:id/chat` takes a body only, mints a fresh uuidv7 per call
/// and has no client id, idempotency key or dedupe lookup, so re-sending after
/// a lost response would post the comment twice. "Send again" and "Edit" are
/// therefore offered only for failures the server is known to have refused;
/// an unconfirmed outcome keeps the text visible and copyable and says it may
/// already be in the chat.
struct LiveChatSendState: Equatable {
    struct Attempt: Identifiable, Equatable, Sendable {
        var id: UUID
        var streamId: String
        var text: String
    }

    struct Failed: Identifiable, Equatable, Sendable {
        var id: UUID
        var streamId: String
        var text: String
        /// Plain copy for what happened (never the only thing kept).
        var message: String
        /// True when the comment may have landed and only the answer was lost.
        var outcomeUnknown: Bool
    }

    var draft = ""
    private(set) var inFlight: Attempt?
    private(set) var failed: [Failed] = []

    init(draft: String = "") { self.draft = draft }

    var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canSend: Bool { inFlight == nil && !trimmedDraft.isEmpty }

    /// Takes the draft into an attempt, or nil leaving everything exactly as
    /// it was (nothing to send, or a send already away).
    mutating func begin(streamId: String, id: UUID = UUID()) -> Attempt? {
        guard canSend else { return nil }
        let attempt = Attempt(id: id, streamId: streamId, text: trimmedDraft)
        draft = ""
        inFlight = attempt
        return attempt
    }

    /// Re-sends a failure the server is known to have refused, exactly as
    /// written. The live draft is neither read nor touched, and an unconfirmed
    /// outcome can never come through here.
    mutating func beginAgain(failedId: UUID, id: UUID = UUID()) -> Attempt? {
        guard inFlight == nil,
              let index = failed.firstIndex(where: { $0.id == failedId }),
              !failed[index].outcomeUnknown else { return nil }
        let held = failed.remove(at: index)
        let attempt = Attempt(id: id, streamId: held.streamId, text: held.text)
        inFlight = attempt
        return attempt
    }

    /// True only for the attempt still in flight, so a stale completion can
    /// neither clear a newer send nor count as an acknowledgement.
    mutating func succeed(_ attempt: Attempt) -> Bool {
        guard inFlight == attempt else { return false }
        inFlight = nil
        return true
    }

    mutating func fail(_ attempt: Attempt, message: String, outcomeUnknown: Bool) -> Bool {
        guard inFlight == attempt else { return false }
        inFlight = nil
        failed.append(Failed(id: attempt.id, streamId: attempt.streamId, text: attempt.text,
                             message: message, outcomeUnknown: outcomeUnknown))
        return true
    }

    /// Puts a refused comment back for editing, only into an empty field: words
    /// typed since are never replaced, and an unconfirmed comment is not
    /// quietly turned back into a sendable draft.
    mutating func restoreForEditing(failedId: UUID) -> Bool {
        guard trimmedDraft.isEmpty,
              let index = failed.firstIndex(where: { $0.id == failedId }),
              !failed[index].outcomeUnknown else { return false }
        draft = failed.remove(at: index).text
        return true
    }

    mutating func discard(failedId: UUID) {
        failed.removeAll { $0.id == failedId }
    }
}

struct LiveModerator: Identifiable, Equatable, Sendable {
    var id: String { actorId }
    var actorId: String
    var handle: String
    var displayName: String?
}

/// Find 431: the host's mid-stream safety state. It only ever holds what
/// the server confirmed -- a title or chat-mode change is adopted from
/// the PATCH response (server updateStream allows both while scheduled
/// OR live, and sendChat enforces open/slow/followers/off, with the host
/// and moderators exempt from "off"), never optimistically at the tap.
/// Pausing remembers the mode it interrupted so resuming restores slow or
/// followers-only instead of silently reopening the room to everyone.
struct LiveControlState: Equatable, Sendable {
    private(set) var stream: LiveStream
    private(set) var modeBeforePause: LiveChatMode?

    init(stream: LiveStream) { self.stream = stream }

    var resumeMode: LiveChatMode { modeBeforePause ?? .open }

    /// Adopts a server-confirmed stream -- a PATCH response, an
    /// immediate refetch after an unknown-outcome failure, or the
    /// host's 15-second poll, so the host can never diverge from the
    /// server indefinitely. A different stream's response, or one
    /// the server stamped before the state already held (a GET that
    /// raced a PATCH), changes nothing; the next poll self-heals.
    /// A response without viewer context (PATCH) keeps the known role.
    @discardableResult
    mutating func confirm(_ fresh: LiveStream) -> Bool {
        guard fresh.id == stream.id, !LiveSafetyPolicy.isStale(fresh: fresh, current: stream) else { return false }
        if fresh.chatMode == .off, stream.chatMode != .off {
            modeBeforePause = stream.chatMode
        } else if fresh.chatMode != .off {
            modeBeforePause = nil
        }
        stream = LiveSafetyPolicy.preservingContext(fresh: fresh, current: stream)
        return true
    }
}

enum LiveSafetyPolicy {
    /// Every mode the server enforces (live_streams.chat_mode CHECK).
    static let modes: [LiveChatMode] = [.open, .slow, .followers, .off]
    /// Server title bounds (LIVE_TITLE_MIN/MAX_LENGTH); the server
    /// re-checks, this only stops a doomed round-trip.
    static let titleMaxLength = 140

    static func validatedTitle(_ raw: String) -> String? {
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= titleMaxLength else { return nil }
        return title
    }

    /// The server stamps updated_at on every stream change (PATCH,
    /// lifecycle, heartbeat count), so a strictly older stamp is a
    /// response that raced a newer one. Equal or missing stamps are
    /// adopted, so reconciliation can never wedge.
    static func isStale(fresh: LiveStream, current: LiveStream) -> Bool {
        guard let freshAt = fresh.updatedAt, let currentAt = current.updatedAt else { return false }
        return freshAt < currentAt
    }

    static func preservingContext(fresh: LiveStream, current: LiveStream) -> LiveStream {
        var fresh = fresh
        if fresh.viewerContext == nil { fresh.viewerContext = current.viewerContext }
        return fresh
    }

    /// A viewer's poll adopts the whole fresh stream -- title correction,
    /// chat pause and the viewer context (moderator/muted/banned)
    /// included -- not only the ended state. A response for another
    /// stream, or a stale one, is ignored.
    static func adopted(fresh: LiveStream, current: LiveStream) -> LiveStream {
        guard fresh.id == current.id, !isStale(fresh: fresh, current: current) else { return current }
        return preservingContext(fresh: fresh, current: current)
    }

    /// Exactly the server's sendChat gate the client can know: a ban
    /// or mute stops everyone (mute is checked before the exemption),
    /// and "off" exempts the host and moderators. Followers-only and
    /// slow mode stay server-enforced on send, with its own error.
    static func canComment(_ stream: LiveStream) -> Bool {
        guard !stream.isBanned, !stream.isMuted else { return false }
        return stream.chatMode != .off || stream.isHost || stream.isModerator
    }

    /// Delete/mute/ban are host-or-moderator on the server
    /// (chatGuard/requireHostOrMod); a ban removes the power, a mute
    /// does not. The server re-checks every call.
    static func canModerate(_ stream: LiveStream) -> Bool {
        (stream.isHost || stream.isModerator) && !stream.isBanned
    }
}

struct LiveViewerEntry: Identifiable, Equatable, Sendable {
    var id: String { actorId }
    var actorId: String
    var handle: String
    var displayName: String?
}

struct LiveCapabilities: Equatable, Sendable {
    var enabled: Bool
    /// LiveKit server URL, when the server reports one. The token response is
    /// the primary source; this is the fallback.
    var liveKitURL: String?
    var maxDurationSeconds: Int
    var maxCoHosts: Int
    /// Server-stated follower threshold to broadcast, from the capability
    /// probe (0 = the server states no threshold). Never a local constant.
    var minFollowers: Int
    /// Server-stated minimum age to broadcast, from the capability probe
    /// (0 = not reported). Never a local constant.
    var minAge: Int

    static let disabled = LiveCapabilities(enabled: false, liveKitURL: nil, maxDurationSeconds: 4 * 3600, maxCoHosts: 0, minFollowers: 0, minAge: 0)
    // Deliberately no enabled `default`: only the server probe can say Live is on.

    var maxDurationText: String {
        let hours = maxDurationSeconds / 3600
        return hours >= 1 ? "up to \(hours)h" : "up to \(maxDurationSeconds / 60) minutes"
    }

    /// The broadcast requirements exactly as the server stated them in the
    /// capability probe, for surfacing in the broadcaster setup. Nil when
    /// the server states no follower or age requirement.
    var requirementsText: String? {
        var parts: [String] = []
        if minFollowers > 0 { parts.append("You need \(minFollowers.formatted()) followers to go live.") }
        if minAge > 0 { parts.append("You must be \(minAge) or over to go live.") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

struct LiveToken: Equatable, Sendable {
    var token: String
    var url: String
}

/// Errors surfaced to the host/viewer UI. Server codes are mapped to plain
/// en-GB copy; unknown codes fall back to the generic message.
enum LiveError: Error, LocalizedError, Equatable {
    /// The status is carried, not discarded: this is reached from a 503 (or
    /// any 5xx CAPABILITY_UNAVAILABLE), and a chat send must still be able to
    /// tell that the outcome is unconfirmed (see chatOutcomeUnknown).
    case capabilityUnavailable(status: Int)
    case notEligible(String, minFollowers: Int?)
    case alreadyActive
    case streamEnded
    case invalidState
    case chatForbidden
    case chatOff
    case chatSlowMode
    case notFound
    case rateLimited
    case missingLiveKitURL
    case refused(String)
    case underlying(APIError)

    var errorDescription: String? { userFacingMessage }

    var userFacingMessage: String { userFacingMessage(capabilities: nil) }

    /// Eligibility numbers come only from the server: the follower
    /// refusal's own counts first, then the probe that admitted the
    /// flow. A missing/zero threshold stays number-free, and a bare
    /// FORBIDDEN is never guessed to be eligibility at all.
    func userFacingMessage(capabilities: LiveCapabilities?) -> String {
        switch self {
        case .capabilityUnavailable(_):
            "Live isn't available yet. The streaming service is still being set up."
        case .notEligible(let code, let errorMinFollowers):
            switch code {
            case "LIVE_MIN_FOLLOWERS":
                if let n = errorMinFollowers ?? capabilities?.minFollowers, n > 0 {
                    "You need \(n.formatted()) followers to go live."
                } else {
                    "You don't have enough followers to go live yet."
                }
            case "LIVE_UNDERAGE":
                if let n = capabilities?.minAge, n > 0 {
                    "You must be \(n) or over to go live."
                } else {
                    "You don't meet the minimum age to go live."
                }
            case "LIVE_AGE_DECLARATION_REQUIRED":
                "Confirm your date of birth to go live."
            case "LIVE_AGE_DECLARATION_EXISTS":
                "Your date of birth is already set on your identity and can't be changed."
            case "LIVE_AGE_DECLARATION_INVALID":
                "That date of birth couldn't be accepted. Check it and try again."
            default:
                "Your identity can't go live yet."
            }
        case .alreadyActive:
            "You're already live. End your current live before starting another."
        case .streamEnded:
            "This live has ended."
        case .invalidState:
            "This live can't be changed right now."
        case .chatForbidden:
            "You can't send messages in this live."
        case .chatOff:
            "Comments are off for this live."
        case .chatSlowMode:
            "Slow mode is on — wait a moment before sending again."
        case .notFound:
            "This live couldn't be found. It may have ended."
        case .rateLimited:
            "You're going live too often. Try again in a bit."
        case .missingLiveKitURL:
            "Live isn't available yet. The streaming service is still being set up."
        case .refused(let reason):
            switch reason {
            case "LIVE_VIEWER_BANNED": "You can't watch or comment in this live."
            case "LIVE_VIEWER_LIMIT": "This live is full right now."
            case "LIVE_CHAT_EXPIRED": "Comments for this live are no longer available."
            default: "Unable to complete the request. Try again."
            }
        case .underlying(let error):
            error.userFacingMessage
        }
    }

    /// I07: whether a chat send may have landed with only the answer lost.
    /// The server has no client id or dedupe for chat, so anything that
    /// cannot rule out a posted comment must never be offered as Send again.
    ///
    /// Unknown: `invalidResponse` (`LiveError.from` folds transport errors
    /// into it, and an undecodable success lands there too);
    /// `accountChanged`, which GreenfieldClient can throw after the send
    /// itself succeeded when the account epoch changed mid-request, so the
    /// comment may already be posted under the previous account; and any
    /// status of 500 or above, because a 502/503 from a proxy or a 500 after
    /// the insert can mean the row exists. `LiveError.from` classifies those
    /// statuses before code mapping can discard them.
    ///
    /// Known not to have posted, so retryable: the mapped refusals (only
    /// mapped below 500, apart from `capabilityUnavailable`, which carries
    /// its status), other 4xx rejections, and the local pre-flight refusals.
    var chatOutcomeUnknown: Bool {
        switch self {
        case .capabilityUnavailable(let status):
            return status >= 500
        case .underlying(.invalidResponse), .underlying(.accountChanged):
            return true
        case .underlying(.rejected(let status, _)),
             .underlying(.dependencyRejected(let status, _, _)),
             .underlying(.reasonRejected(let status, _, _)):
            return status >= 500
        default:
            return false
        }
    }

    /// The same unknown-outcome rule for a safety or moderation change:
    /// a lost answer may mean the change landed, so it is reconciled
    /// by refetch, never reported as a known old state.
    var outcomeUnknown: Bool { chatOutcomeUnknown }

    /// Copy for a call that is not a chat send. The server reuses
    /// LIVE_CHAT_FORBIDDEN for permission refusals on moderation and
    /// moderator routes, and RATE_LIMITED is not about going live here.
    func nonChatUserFacingMessage(change: Bool = true) -> String {
        if change, outcomeUnknown {
            return "Couldn't confirm that change. It may have taken effect."
        }
        switch self {
        case .chatForbidden: return "You don't have permission to do that in this live."
        case .rateLimited: return "Too many requests — wait a moment and try again."
        default: return userFacingMessage
        }
    }

    /// Chat copy for a failed send. The shared `rateLimited` line is about
    /// going live, but chat hits the same code at one message per two seconds.
    var chatUserFacingMessage: String {
        if chatOutcomeUnknown {
            return "Couldn't confirm this comment. It may already be in the chat, so it won't be sent again."
        }
        if case .rateLimited = self {
            return "You're sending messages too quickly — wait a moment."
        }
        return userFacingMessage
    }

    /// Map a rejected API call onto a LiveError. Unknown codes stay as the
    /// underlying APIError so diagnostics keep the status + code.
    static func from(_ error: Error) -> LiveError {
        guard let api = error as? APIError else { return .underlying(.invalidResponse) }
        let status: Int
        let code: String
        var reason: APIErrorReason?
        switch api {
        case .rejected(let value, let name): status = value; code = name
        case .reasonRejected(let value, let name, let carried):
            status = value; code = name; reason = carried
        default: return .underlying(api)
        }
        // A 5xx is never a known refusal, so settle it before any mapping
        // can discard the status: 503 and 5xx CAPABILITY_UNAVAILABLE keep
        // the capability copy with the status carried, every other 5xx
        // stays underlying, reason or not.
        if status >= 500 {
            if code == "CAPABILITY_UNAVAILABLE" || status == 503 {
                return .capabilityUnavailable(status: status)
            }
            return .underlying(api)
        }
        if code == "CAPABILITY_UNAVAILABLE" { return .capabilityUnavailable(status: status) }
        // The server's Live meaning travels in details.reason under a
        // frozen top-level code (FORBIDDEN + LIVE_MIN_FOLLOWERS, …).
        // A top-level LIVE_ code is accepted defensively, but a bare
        // FORBIDDEN is never guessed to be eligibility.
        let live = reason?.reason ?? (code.hasPrefix("LIVE_") ? code : nil)
        switch live {
        case "LIVE_UNAVAILABLE": return .capabilityUnavailable(status: status)
        case "LIVE_ALREADY_ACTIVE": return .alreadyActive
        case "LIVE_MIN_FOLLOWERS", "LIVE_UNDERAGE", "LIVE_AGE_DECLARATION_REQUIRED",
             "LIVE_AGE_DECLARATION_EXISTS", "LIVE_AGE_DECLARATION_INVALID":
            return .notEligible(live!, minFollowers: reason?.minFollowers)
        case "LIVE_ALREADY_TERMINAL", "LIVE_STREAM_ENDED": return .streamEnded
        case "LIVE_INVALID_STATE": return .invalidState
        case "LIVE_CHAT_FORBIDDEN": return .chatForbidden
        case "LIVE_CHAT_OFF": return .chatOff
        case "LIVE_CHAT_SLOW_MODE": return .chatSlowMode
        case "LIVE_NOT_FOUND": return .notFound
        case "LIVE_RATE_LIMITED": return .rateLimited
        case "LIVE_VIEWER_BANNED", "LIVE_VIEWER_LIMIT", "LIVE_CHAT_EXPIRED":
            return .refused(live!)
        default: break
        }
        switch code {
        case "RATE_LIMITED", "TOO_MANY_REQUESTS": return .rateLimited
        case "NOT_FOUND": return .notFound
        default:
            if status == 404 { return .notFound }
            return .underlying(api)
        }
    }
}

// MARK: - CM3 chat / motion policies (pure, tested)

enum LiveChatScrollPolicy {
    static func isAtBottom(offsetY: Double, containerHeight: Double, contentHeight: Double, bottomInset: Double = 0, threshold: Double = 48) -> Bool {
        contentHeight <= containerHeight || offsetY + containerHeight >= contentHeight + bottomInset - threshold
    }
    /// Identity, never count: at the 100-comment cap every poll trims
    /// as it adds, so the count stops changing exactly when chat is
    /// busiest.
    static func newlySeenIDs(old: [String], new: [String]) -> Set<String> {
        Set(new).subtracting(old)
    }
    /// Follow only growth the reader is already watching; never yank
    /// someone reading older chat to the bottom.
    static func shouldFollow(atBottom: Bool, old: [String], new: [String]) -> Bool {
        atBottom && !newlySeenIDs(old: old, new: new).isEmpty
    }
}

/// Chat reconciliation. A poll is the newest page (deleted rows
/// excluded server-side), so deletion is window-aware: a comment
/// absent inside the polled window was deleted, one older than the
/// window proves nothing, and one newer than the page (an own send
/// that landed while the poll was away) is never removed by it. A
/// page with no next cursor is the whole history. An own acknowledged
/// send is an upsert only, never an authoritative page.
enum LiveChatMerge {
    static let cap = 100

    private static func key(_ message: LiveChatMessage) -> (Date, String) {
        (message.createdAt ?? .distantPast, message.id)
    }
    private static func sorted(_ messages: [LiveChatMessage]) -> [LiveChatMessage] {
        Array(messages.sorted { key($0) < key($1) }.suffix(cap))
    }

    static func polled(
        existing: [LiveChatMessage], page: [LiveChatMessage], isComplete: Bool,
        pollStartedAt: Date = .distantFuture
    ) -> [LiveChatMessage] {
        let page = page.filter { !$0.isDeleted }
        // A comment created after this poll began (an own send the page
        // could not have seen) is never removed by it, empty page or not;
        // the next poll reconciles it properly.
        let raced = existing.filter { ($0.createdAt ?? .distantPast) > pollStartedAt }
        guard let oldest = page.min(by: { key($0) < key($1) }),
              let newest = page.max(by: { key($0) < key($1) }) else {
            return sorted(raced)
        }
        let pageIDs = Set(page.map(\.id))
        let kept = existing.filter { message in
            if pageIDs.contains(message.id) { return false }
            if raced.contains(where: { $0.id == message.id }) { return true }
            if key(message) > key(newest) { return true }
            return !isComplete && key(message) < key(oldest)
        }
        return sorted(kept + page)
    }

    static func own(existing: [LiveChatMessage], message: LiveChatMessage) -> [LiveChatMessage] {
        sorted(existing.filter { $0.id != message.id } + [message])
    }
}

struct LiveHeartMotion: Equatable {
    var offsetX: Double; var offsetY: Double; var scale: Double; var opacity: Double
    static func make(reduceMotion: Bool, risen: Bool, xJitter: Double, drift: Double) -> LiveHeartMotion {
        if reduceMotion {
            // Opacity only: no travel or scale.
            return LiveHeartMotion(offsetX: xJitter, offsetY: 0, scale: 1, opacity: risen ? 0 : 1)
        }
        return LiveHeartMotion(offsetX: xJitter + (risen ? drift : 0),
                               offsetY: risen ? -260 : 0,
                               scale: risen ? 1.2 : 0.6,
                               opacity: risen ? 0 : 1)
    }
}

// MARK: - Payload decoding (tolerant; see header)

enum LivePayloadDecoder {
    nonisolated(unsafe) private static let isoWithFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    nonisolated(unsafe) private static let isoPlain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// Bare "yyyy-MM-dd" dates (what LiveBirthdateDefaults stores). The ISO
    /// formatters above reject date-only strings, so without this the stored
    /// birthdate never reads back and the host is asked again every go-live.
    nonisolated(unsafe) private static let dateOnly: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func date(from value: JSONValue?) -> Date? {
        guard let raw = value?.string, !raw.isEmpty else { return nil }
        return isoWithFractional.date(from: raw) ?? isoPlain.date(from: raw) ?? dateOnly.date(from: raw)
    }

    /// "2026-12-04" for the self-declared birthdate sent at first go-live.
    static func birthdateString(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// A stream object is accepted at the response root or under "stream".
    static func stream(from value: JSONValue?) -> LiveStream? {
        let object = value?["stream"] ?? value
        guard let object,
              let id = object["id"]?.string ?? object["streamId"]?.string,
              let host = host(from: object) else { return nil }
        // Present only on GET one stream; absent stays nil (see
        // LiveViewerContext), never a fabricated all-false role.
        let flags = [object["isHost"]?.bool, object["isModerator"]?.bool,
                     object["isMuted"]?.bool, object["isBanned"]?.bool]
        let context = flags.contains(where: { $0 != nil })
            ? LiveViewerContext(isHost: flags[0] ?? false, isModerator: flags[1] ?? false,
                                isMuted: flags[2] ?? false, isBanned: flags[3] ?? false)
            : nil
        return LiveStream(
            id: id,
            host: host,
            title: object["title"]?.string ?? "",
            status: LiveStreamStatus(rawValue: object["status"]?.string ?? "") ?? .ended,
            audience: object["audience"]?.string,
            scheduledFor: date(from: object["scheduledFor"]),
            startedAt: date(from: object["startedAt"]),
            endedAt: date(from: object["endedAt"]),
            viewerCount: object["viewerCount"]?.int ?? object["viewers"]?.int ?? 0,
            peakViewers: object["peakViewers"]?.int ?? 0,
            chatMode: LiveChatMode(rawValue: object["chatMode"]?.string ?? "") ?? .open,
            recordingURL: object["recordingUrl"]?.string.flatMap(URL.init(string:))
                ?? object["recordingURL"]?.string.flatMap(URL.init(string:)),
            replayReelId: object["replayReelId"]?.string ?? object["replayReelID"]?.string,
            createdAt: date(from: object["createdAt"]),
            updatedAt: date(from: object["updatedAt"]),
            viewerContext: context
        )
    }

    /// Host fields may be nested under "host" or flattened onto the stream.
    static func host(from object: JSONValue) -> LiveHost? {
        let nested = object["host"]
        let source = nested ?? object
        // "id" is a host id only inside the nested host object; on a
        // flattened stream it is the STREAM id, and taking it invented
        // a host for a host-less payload instead of failing closed.
        guard let actorId = source["actorId"]?.string ?? source["hostActorId"]?.string
                ?? (nested != nil ? source["id"]?.string : nil) else {
            return nil
        }
        let handle = source["handle"]?.string ?? source["hostHandle"]?.string ?? source["primaryHandle"]?.string ?? ""
        return LiveHost(
            actorId: actorId,
            handle: handle,
            displayName: source["displayName"]?.string,
            avatarURL: source["avatarUrl"]?.string.flatMap(URL.init(string:))
                ?? source["avatarURL"]?.string.flatMap(URL.init(string:)),
            isFollowing: source["isFollowing"]?.bool
        )
    }

    /// The list response may use "streams" or "items"; cursor may be
    /// "nextCursor" or "cursor".
    static func streamsPage(from value: JSONValue?) -> (streams: [LiveStream], nextCursor: String?) {
        let items = value?["streams"]?.array ?? value?["items"]?.array ?? value?.array ?? []
        let streams = items.compactMap { stream(from: $0) }
        let cursor = value?["nextCursor"]?.string ?? value?["cursor"]?.string
        return (streams, cursor)
    }

    static func capabilities(from value: JSONValue?) -> LiveCapabilities {
        // The capability flag may sit under "live" or at the root.
        let live = value?["live"] ?? value
        let enabled = live?["enabled"]?.bool ?? value?["liveEnabled"]?.bool ?? false
        let url = live?["livekitUrl"]?.string ?? live?["liveKitUrl"]?.string
            ?? live?["url"]?.string ?? value?["livekitUrl"]?.string
        // Server reports minutes (LiveCapabilitiesDto.maxDurationMinutes);
        // seconds is kept as a fallback alias.
        let maxDuration = live?["maxDurationMinutes"]?.int.map { $0 * 60 }
            ?? live?["maxDurationSeconds"]?.int ?? live?["maxDuration"]?.int ?? 4 * 3600
        let maxCoHosts = live?["maxCoHosts"]?.int ?? 0
        // Eligibility rules ride with the probe (LiveCapabilitiesDto
        // minFollowers / minAge); the app surfaces these numbers instead
        // of keeping its own.
        let minFollowers = live?["minFollowers"]?.int ?? value?["minFollowers"]?.int ?? 0
        let minAge = live?["minAge"]?.int ?? value?["minAge"]?.int ?? 0
        return LiveCapabilities(enabled: enabled, liveKitURL: url, maxDurationSeconds: maxDuration, maxCoHosts: maxCoHosts, minFollowers: minFollowers, minAge: minAge)
    }

    static func token(from value: JSONValue?, fallbackURL: String?) -> LiveToken? {
        let nested = value?["token"]
        // Token may be a bare string at the root, under "token", or nested
        // inside a "token" object alongside the URL.
        let tokenString = value?["token"]?.string
            ?? nested?["token"]?.string
            ?? value?["livekitToken"]?.string
        guard let token = tokenString, !token.isEmpty else { return nil }
        let url = value?["url"]?.string
            ?? value?["livekitUrl"]?.string
            ?? value?["liveKitUrl"]?.string
            ?? value?["wsUrl"]?.string
            ?? nested?["url"]?.string
            ?? nested?["livekitUrl"]?.string
            ?? fallbackURL
        guard let url, !url.isEmpty else { return nil }
        return LiveToken(token: token, url: url)
    }

    static func chatMessage(from value: JSONValue?) -> LiveChatMessage? {
        guard let value,
              let id = value["id"]?.string ?? value["messageId"]?.string else { return nil }
        // Server shape (server/p1-live-streaming, LiveChatMessageDto): the
        // author rides under "actor" ({actorId, handle, displayName,
        // avatarUrl}). Flat/author shapes are kept only as a fallback for
        // older payloads — actor wins when present.
        let actor = value["actor"] ?? value["author"]
        return LiveChatMessage(
            id: id,
            streamId: value["streamId"]?.string ?? "",
            actorId: actor?["actorId"]?.string ?? value["actorId"]?.string ?? "",
            authorHandle: actor?["handle"]?.string ?? value["authorHandle"]?.string ?? "",
            authorDisplayName: actor?["displayName"]?.string ?? value["authorDisplayName"]?.string,
            body: value["body"]?.string ?? value["text"]?.string ?? "",
            createdAt: date(from: value["createdAt"]),
            deletedAt: date(from: value["deletedAt"]),
            deletedBy: value["deletedBy"]?.string
        )
    }

    static func chatPage(from value: JSONValue?) -> (messages: [LiveChatMessage], nextCursor: String?) {
        let items = value?["messages"]?.array ?? value?["items"]?.array ?? value?.array ?? []
        let messages = items.compactMap { chatMessage(from: $0) }
        let cursor = value?["nextCursor"]?.string ?? value?["cursor"]?.string
        return (messages, cursor)
    }

    static func viewerCount(from value: JSONValue?) -> Int {
        value?["viewerCount"]?.int ?? value?["viewers"]?.int ?? value?["count"]?.int ?? 0
    }

    static func viewersPage(from value: JSONValue?) -> (count: Int, viewers: [LiveViewerEntry]) {
        let count = viewerCount(from: value)
        let items = value?["viewers"]?.array ?? value?["items"]?.array ?? []
        let viewers = items.compactMap { item -> LiveViewerEntry? in
            guard let actorId = item["actorId"]?.string ?? item["id"]?.string else { return nil }
            return LiveViewerEntry(
                actorId: actorId,
                handle: item["handle"]?.string ?? "",
                displayName: item["displayName"]?.string
            )
        }
        return (count, viewers)
    }

    /// Server shape: {moderators: [{actorId, handle, displayName,
    /// avatarUrl, grantedBy, grantedAt}]}. Entries without an actor id
    /// are dropped, never invented.
    static func moderators(from value: JSONValue?) -> [LiveModerator] {
        let items = value?["moderators"]?.array ?? value?["items"]?.array ?? []
        return items.compactMap { item in
            guard let actorId = item["actorId"]?.string, !actorId.isEmpty else { return nil }
            return LiveModerator(
                actorId: actorId,
                handle: item["handle"]?.string ?? "",
                displayName: item["displayName"]?.string
            )
        }
    }

    static func isFollowing(from value: JSONValue?) -> Bool? {
        value?["profile"]?["isFollowing"]?.bool ?? value?["isFollowing"]?.bool
    }
}
