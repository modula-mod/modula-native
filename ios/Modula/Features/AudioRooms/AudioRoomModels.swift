import Foundation

// MARK: - P5 Live audio rooms ("Spaces" module)
//
// Client-side contract for the audio-room service (FEATURES.md §12 P5: X Spaces
// model — host + co-hosts + speakers, 13 speaking, unlimited listeners,
// recording + clips, scheduling, listener reactions).
//
// CONTRACT — server PR #357 (migration 144), verified field-by-field against
// its api-contracts, route registration and room service. The client codes
// against THAT contract, not the A1–A8 assumptions the first version guessed:
//   C1  REST base is `/v1/audio-rooms`; capabilities at
//       `GET /v1/audio-rooms/capabilities` returning `{capabilities: {...}}`
//       — a flat DTO (`enabled`, `maxSpeakers`, `maxCoHosts`,
//       `maxDurationMs`, `maxScheduleAheadMs`, `reactionKinds`, `recording`).
//       The server sends no `signallingProtocolVersion` here: the socket
//       speaks protocol v1 (see `CallSignalling.protocolVersion`), and the
//       ticket response carries the server's `protocolVersion`, which the
//       repository checks before connecting.
//   C2  A room DTO carries `id`/`title`/`description`/`status`/`version`, a
//       host object, `coHosts` and `speakers` participant arrays, a
//       `speakerCount` and a `listenerCount`, `scheduledAt`/`startedAt`/
//       `endedAt`, `recordingEnabled` and the viewer's `viewerRole`
//       (`host` / `co_host` / `speaker` / `listener`, null when not a
//       participant). It carries NO listeners array, NO hand-raised queue,
//       NO `myActorId`, NO `myInvitePending`, NO `isRecording` and NO
//       reactions — those come from elsewhere (see C4–C7) or do not exist.
//   C3  Roles are `host` / `co_host` / `speaker` / `listener`. At most 13
//       people speak at once (host + co-hosts + speakers); listeners are
//       unlimited.
//   C4  Whether a recording is running is NOT on the room DTO: it is derived
//       from `GET .../recordings` (a recording with status `recording` and
//       no `endedAt`). Recording is host-controlled via
//       `POST .../recordings/start|stop|complete`; the client never uploads
//       audio, so it never completes a recording — completion is the
//       uploader's job.
//   C5  Reactions are NOT on the room DTO: totals live on
//       `GET .../reactions` (`{reactions: {totals, total}}`). Reaction kinds
//       are the server's six: love, applause, fire, celebrate, thumbs_up,
//       laugh.
//   C6  Clips carry `startMs`/`endMs`/`storageKey` under `data.clips`, not a
//       URL and duration seconds. There is no playable URL: clips are shown
//       as title + duration + status, never opened.
//   C7  The signalling socket speaks the shared calls hub protocol:
//       the server sends `server.ready` (payload: `actorId`, `heartbeatMs`,
//       `ticketTtlMs`, `room`), `audio-room.snapshot` (payload: `room`),
//       `server.ack`, `pong` and `error`. The client sends `client.ready`
//       and `ping` only, with `protocolVersion` 1, a `messageId` and the
//       room id as `callId`. There are NO `room.mute` / `room.hand_raise` /
//       `room.reaction` frames — mute, hand-raise and reactions are REST.
//       My own actor id is learned from `server.ready`'s `actorId`
//       (the room DTO never sends it).
//   C8  What the server does NOT expose (so the client honestly does not
//       show it): who raised a hand — the room DTO has no hand-raised queue
//       and no participant list, so the host cannot be shown a queue to
//       invite from; and a pending invite for me — the invite list is only
//       visible to host/co-host/speaker, so the invitee cannot discover
//       theirs. The invite endpoints are mapped correctly in the repository
//       for when the server exposes raisers; the UI shows no fake queue and
//       no fake invite banner. Own hand-raise state is a local bridge until
//       the server reports it.
//   C9  There is no SFU client SDK in this build (P1's LiveKit decision does
//       not cover audio rooms; the server decides the media plane). The client
//       configures a voice-chat audio session and renders mute state from the
//       server-sent `mutedByHost` flags — it never invents audio,
//       participants or a speaking indicator (the server sends no speaking
//       flag). Until a media client lands, rooms are therefore a labelled
//       preview of real server state only: no Listen in, create/start,
//       hand-raise, mute, speaker or recording control is offered, and the
//       store refuses those actions too (see `AudioRoomAvailability`). The
//       server capabilities DTO carries no media field, so nothing the
//       server says — including `recording: true` — can turn audio on here.
//   C10 No age / follower gate was found in the audio-room service or in
//       route registration naming audio rooms (2026-12-12 audit), so the
//       client must not claim one exists. It invents no local gate either;
//       server errors at create/join are surfaced as they are.
//   C11 Reactions are free (paid gifts come later, after P2).

typealias AudioRoomID = String

/// Server-owned room lifecycle. `scheduled -> live -> ended`, or `cancelled`
/// for a scheduled room the host called off.
enum AudioRoomState: String, Sendable, Equatable, Hashable {
    case scheduled, live, ended, cancelled

    init?(parsing raw: String?) {
        guard let raw, let value = AudioRoomState(rawValue: raw) else { return nil }
        self = value
    }

    var isLive: Bool { self == .live }
}

/// One person's seat in a room. The host is 1 person; co-hosts help run the
/// room; speakers hold one of the 13 speaking slots; listeners only listen
/// (and raise a hand / react).
enum AudioRoomRole: String, Sendable, Equatable, Hashable {
    case host
    case coHost = "co_host"
    case speaker
    case listener

    init?(parsing raw: String?) {
        guard let raw else { return nil }
        switch raw {
        case "host": self = .host
        case "co_host", "co-host", "coHost": self = .coHost
        case "speaker": self = .speaker
        case "listener": self = .listener
        // An unknown role is no role, never a listener: mapping it to
        // listener would invent a participant the server did not name.
        default: return nil
        }
    }

    var label: String {
        switch self {
        case .host: "Host"
        case .coHost: "Co-host"
        case .speaker: "Speaker"
        case .listener: "Listener"
        }
    }

    var canSpeak: Bool { self != .listener }
    var canManage: Bool { self == .host || self == .coHost }
}

enum AudioRoomLimits {
    /// FEATURES.md §12 P5: 13 speaking (host + co-hosts + speakers).
    static let maxSpeakers = 13
    static let maxTitleLength = 140
    static let maxDescriptionLength = 280
}

// MARK: - Create-form field errors (X find 467)

/// A field of the audio-room create form, in form order.
enum AudioRoomCreateField: String, CaseIterable, Equatable, Hashable, Sendable {
    case title, description, starts
    var title: String {
        switch self {
        case .title: "Title"
        case .description: "Description"
        case .starts: "Starts"
        }
    }
}

/// One correction, beside its field. `code` is the stable identity
/// localised copy hangs off; it says only what is wrong with what
/// the person entered, so no rule here can leak whether an account
/// or a private record exists.
struct AudioRoomCreateFieldError: Equatable, Identifiable, Sendable {
    let field: AudioRoomCreateField
    let code: String
    let message: String
    var id: String { code }
}

/// The create form's client rules, in one place. They are the limits
/// the form already applied silently (an empty title disabled the
/// button with no explanation; over-long text was truncated without
/// a word) plus a scheduled start that is still in the future. The
/// server stays authoritative: passing these never promises the
/// room will be created, and a server refusal is shown as itself
/// with the entered work kept. Callers validate on blur and on
/// submit only, never while a value is still being typed.
enum AudioRoomCreateValidation {
    static func error(for field: AudioRoomCreateField,
                      title: String, description: String,
                      schedule: Bool, startsAt: Date,
                      now: Date = Date()) -> AudioRoomCreateFieldError? {
        switch field {
        case .title:
            if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .init(field: .title, code: "audioRoom.title.required",
                             message: "Give the room a title.")
            }
            if title.count > AudioRoomLimits.maxTitleLength {
                return .init(field: .title, code: "audioRoom.title.tooLong",
                             message: "Titles can be up to \(AudioRoomLimits.maxTitleLength) characters. This one is \(title.count).")
            }
            return nil
        case .description:
            guard description.count > AudioRoomLimits.maxDescriptionLength else { return nil }
            return .init(field: .description, code: "audioRoom.description.tooLong",
                         message: "Descriptions can be up to \(AudioRoomLimits.maxDescriptionLength) characters. This one is \(description.count).")
        case .starts:
            guard schedule, startsAt <= now else { return nil }
            return .init(field: .starts, code: "audioRoom.starts.inPast",
                         message: "Choose a start time in the future, or turn off scheduling to start straight away.")
        }
    }

    /// Every remaining correction, in form order, for the submit
    /// summary. Empty means the client rules pass, nothing more.
    static func errors(title: String, description: String,
                       schedule: Bool, startsAt: Date,
                       now: Date = Date()) -> [AudioRoomCreateFieldError] {
        AudioRoomCreateField.allCases.compactMap {
            error(for: $0, title: title, description: description,
                  schedule: schedule, startsAt: startsAt, now: now)
        }
    }
}

/// Free listener reactions (X Spaces model) — exactly the server's six kinds.
/// Paid gifts come later, after P2.
enum AudioRoomReactionKind: String, Sendable, Equatable, Hashable, CaseIterable {
    case love, applause, fire, celebrate, thumbsUp = "thumbs_up", laugh

    var label: String {
        switch self {
        case .love: "Love"
        case .applause: "Applause"
        case .fire: "Cheer"
        case .celebrate: "Celebrate"
        case .thumbsUp: "Thumbs up"
        case .laugh: "Laugh"
        }
    }

    var symbol: String {
        switch self {
        case .love: "heart.fill"
        case .applause: "hands.clap.fill"
        case .fire: "flame.fill"
        case .celebrate: "party.popper.fill"
        case .thumbsUp: "hand.thumbsup.fill"
        case .laugh: "face.smiling"
        }
    }
}

/// One speaking/listening seat. `party` reuses the calls `CallParty` shape
/// (id/handle/displayName/avatarUrl), so avatars and initials match calls.
/// The server sends no speaking flag and no hand-raised time — only whether
/// the host muted this seat and whether this listener raised a hand.
struct AudioRoomParticipant: Identifiable, Sendable, Equatable, Hashable {
    let party: CallParty
    var role: AudioRoomRole
    /// Set by the host/co-host via `POST .../participants/:actorId/mute`.
    var isMuted: Bool
    /// Server `handRaised` flag on the participant DTO.
    var handRaised: Bool

    var id: String { party.id }
}

/// `audioRoom` DTO from the API (server `AudioRoomDto`).
///
/// The server sends no listeners array (only `listenerCount`), no
/// hand-raised queue, no `myActorId`, no pending-invite flag and no
/// reactions on the room — see C2/C8. `isRecording` / `recordingStartedAt`
/// are NOT decoded from the room: the store derives them from the
/// recordings list (C4). `reactionCounts` is NOT decoded from the room:
/// the store fills it from `GET .../reactions` (C5).
struct AudioRoom: Identifiable, Sendable, Equatable, Hashable {
    let id: AudioRoomID
    var title: String
    var description: String?
    var state: AudioRoomState
    var revision: Int
    let host: CallParty
    var coHosts: [CallParty]
    /// Invited speakers only (host and co-hosts are not in here).
    var speakers: [AudioRoomParticipant]
    /// True total; the server never sends listener identities.
    var listenerCount: Int
    /// Whether the room was created with recording enabled (server
    /// `recordingEnabled`). Whether a recording is actually running right
    /// now is `isRecording`, derived from the recordings list.
    var recordingEnabled: Bool
    /// Derived from `GET .../recordings`, not from the room DTO (C4).
    var isRecording: Bool
    var recordingStartedAt: Date?
    var scheduledStartAt: Date?
    var startedAt: Date?
    var endedAt: Date?
    let createdAt: Date
    /// The signed-in user's role in this room (server `viewerRole`).
    /// Nil when the server reports no joined participant row (or a role
    /// this build does not know) — never a listener by default, or the
    /// client could not tell a real participant from a bystander.
    var myRole: AudioRoomRole?
    /// Filled from `GET .../reactions`, not from the room DTO (C5).
    var reactionCounts: [AudioRoomReactionKind: Int]

    /// Host + co-hosts + speakers currently holding a speaking slot.
    var speakingCount: Int { 1 + coHosts.count + speakers.count }
    var speakersFull: Bool { speakingCount >= AudioRoomLimits.maxSpeakers }
    var speakingSlotsLeft: Int { max(AudioRoomLimits.maxSpeakers - speakingCount, 0) }

    /// Everyone on stage, host first, in stage order. The server sends no
    /// speaking flag, so stage tiles never show a speaking indicator.
    var stage: [AudioRoomParticipant] {
        var stage: [AudioRoomParticipant] = [
            AudioRoomParticipant(party: host, role: .host, isMuted: false, handRaised: false)
        ]
        stage += coHosts.map { AudioRoomParticipant(party: $0, role: .coHost, isMuted: false, handRaised: false) }
        stage += speakers
        return stage
    }

    var totalReactions: Int { reactionCounts.values.reduce(0, +) }

    var isParticipant: Bool { myRole != nil }

    /// The honest way out of this room, from the server's lifecycle:
    /// a host leaving a live room ends it for everyone, so that is
    /// End, never a plain Leave; a scheduled host cancels; any other
    /// joined participant leaves. Ended and cancelled rooms offer
    /// nothing (the server keeps participant rows after the end), and
    /// a non-participant has nothing to leave.
    var exitAction: AudioRoomExitAction? {
        guard let myRole else { return nil }
        switch state {
        case .live: return myRole == .host ? .end : .leave
        case .scheduled: return myRole == .host ? .cancel : .leave
        case .ended, .cancelled: return nil
        }
    }
}

enum AudioRoomExitAction: Sendable, Equatable {
    case leave, end, cancel
}

/// Clips are room-scoped and request-scoped: loading and failure are
/// states of their own, so "no clips" can only be said after the server
/// actually answered for this room, and a slow room-A response can
/// never land under room B.
enum AudioRoomClipsState: Sendable, Equatable {
    case idle
    case loading(roomID: AudioRoomID, request: Int)
    case failed(roomID: AudioRoomID, request: Int, message: String)
    case loaded(roomID: AudioRoomID, request: Int, clips: [AudioRoomClip])

    func isCurrent(roomID: AudioRoomID, request: Int) -> Bool {
        switch self {
        case .idle: false
        case .loading(let id, let token), .failed(let id, let token, _),
             .loaded(let id, let token, _):
            id == roomID && token == request
        }
    }

    /// The state as it applies to one room; another room's clips,
    /// failure or loading are simply not this room's.
    func forRoom(_ roomID: AudioRoomID) -> AudioRoomClipsState {
        switch self {
        case .loading(let id, _) where id != roomID,
             .failed(let id, _, _) where id != roomID,
             .loaded(let id, _, _) where id != roomID:
            .idle
        default: self
        }
    }
}

/// A recorded clip of a room (server `AudioRoomClipDto`). Clips carry a
/// `storageKey`, not a playable URL (C6): the UI shows title + duration +
/// status and never tries to open one.
struct AudioRoomClip: Identifiable, Sendable, Equatable, Hashable {
    let id: String
    var title: String
    var startMs: Int
    var endMs: Int
    var storageKey: String?
    var status: String
    let createdAt: Date

    var durationSeconds: Int { max((endMs - startMs) / 1000, 0) }

    var durationLabel: String {
        let minutes = durationSeconds / 60
        let seconds = durationSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    var isReady: Bool { status == "ready" }
}

/// A room recording (server `AudioRoomRecordingDto`). `status` is
/// `recording` / `ready` / `failed`; a recording is still running while its
/// status is `recording` and `endedAt` is nil (stop sets `endedAt` but the
/// status only leaves `recording` on complete).
struct AudioRoomRecording: Identifiable, Sendable, Equatable, Hashable {
    let id: String
    var status: String
    var storageKey: String?
    var durationMs: Int?
    var startedAt: Date?
    var endedAt: Date?
    let createdAt: Date

    var isActive: Bool { status == "recording" && endedAt == nil }
}

/// A speaker invite (server `AudioRoomInviteDto`). Created by
/// `POST .../invites`, answered at `POST .../invites/:inviteId/respond`.
struct AudioRoomInvite: Identifiable, Sendable, Equatable, Hashable {
    let id: String
    var roomID: String
    var actorID: String
    var role: AudioRoomRole
    var status: String
}

/// Reaction totals (server `AudioRoomReactionSummaryDto`, under `data.reactions`).
struct AudioRoomReactionSummary: Sendable, Equatable {
    var totals: [AudioRoomReactionKind: Int]
    var total: Int

    static let empty = AudioRoomReactionSummary(totals: [:], total: 0)
}

/// What this build can honestly offer for audio rooms. `previewOnly` is
/// the state until a media client lands (models C9): real rooms, seats and
/// counts from the server, with no control that pretends sound exists.
enum AudioRoomAvailability: Sendable, Equatable {
    case unavailable
    case previewOnly
    case liveAudio
}

/// `capabilities` block of `GET /v1/audio-rooms/capabilities` (server
/// `AudioRoomCapabilitiesDto`, flat — no `audioRooms` wrapper, C1).
/// Everything defaults off: room UI only appears when the server says rooms
/// are enabled (no fake rooms, no fake capability).
struct AudioRoomCapabilities: Sendable, Equatable {
    var enabled = false
    /// The server's recording claim, kept as reported. It is NOT permission
    /// to record: `canRecord` also requires a media client in this build,
    /// because today there is no audio path and no playable clip (C6/C9).
    var recordingEnabled = false
    var schedulingEnabled = false
    var maxSpeakers = AudioRoomLimits.maxSpeakers
    var maxCoHosts = 0
    var reactionKinds: [AudioRoomReactionKind] = AudioRoomReactionKind.allCases
    /// Whether THIS build contains a live audio (SFU) client. The decoder
    /// never sets this — the server DTO has no media field, and a server
    /// flag could not conjure a client anyway. Only landing the media
    /// client changes it.
    var hasMediaClient = false

    static let disabled = AudioRoomCapabilities()

    /// Real rooms can be browsed when the server has them enabled. There is
    /// no protocol-version gate here: the server sends no version in this
    /// DTO and the socket speaks v1, checked against the ticket at connect
    /// time. Browsing is not joining — see `canJoinAudio`.
    var canBrowse: Bool {
        enabled && maxSpeakers >= 2
    }

    var availability: AudioRoomAvailability {
        guard canBrowse else { return .unavailable }
        return hasMediaClient ? .liveAudio : .previewOnly
    }

    /// Listening, speaking, creating or starting a room all need sound.
    var canJoinAudio: Bool { availability == .liveAudio }

    var canRecord: Bool { canJoinAudio && recordingEnabled }
}

/// User-facing honesty copy for audio rooms, in one place so the list, the
/// room and the store's refusals cannot drift apart.
enum AudioRoomCopy {
    static let previewTitle = "Preview — live audio isn’t here yet"
    static let previewMessage = "These are real rooms from the server, but this build has no live audio yet: you can’t listen, speak or record, and rooms can’t be started from here. Room details, stage seats and counts are shown as the server reports them."
    static let mediaUnavailable = "Live audio isn’t available in this build yet, so rooms are preview only."

    /// Join refusal copy. The server answers a removed participant and a
    /// blocked join with the same `FORBIDDEN` code, and the client only
    /// receives the code — so this must not assert which one happened, and
    /// must not fall through to the generic module-permissions wording.
    static func joinErrorMessage(_ error: Error) -> String {
        if let apiError = error as? APIError, case .rejected(_, "FORBIDDEN") = apiError {
            return "You can’t join this room — you may have been removed from it, or joining isn’t available to you."
        }
        return error.localizedDescription
    }
}

enum AudioRoomClientError: Error, LocalizedError {
    case mediaUnavailable

    var errorDescription: String? { AudioRoomCopy.mediaUnavailable }
}

// MARK: - Decoding

enum AudioRoomPayloadDecoder {
    static func capabilities(_ value: JSONValue?) -> AudioRoomCapabilities {
        guard let value = value?["capabilities"], value["enabled"]?.bool == true else { return .disabled }
        var caps = AudioRoomCapabilities()
        caps.enabled = true
        caps.recordingEnabled = value["recording"]?.bool ?? false
        caps.schedulingEnabled = (value["maxScheduleAheadMs"]?.int ?? 0) > 0
        caps.maxSpeakers = value["maxSpeakers"]?.int ?? AudioRoomLimits.maxSpeakers
        caps.maxCoHosts = value["maxCoHosts"]?.int ?? 0
        if let kinds = value["reactionKinds"]?.array?.compactMap({ $0.string.flatMap(AudioRoomReactionKind.init(rawValue:)) }),
           !kinds.isEmpty {
            caps.reactionKinds = kinds
        }
        return caps
    }

    static func room(_ value: JSONValue?) -> AudioRoom? {
        guard let value,
              let id = value["id"]?.string, UUID(uuidString: id) != nil,
              let title = value["title"]?.string,
              let state = AudioRoomState(parsing: value["status"]?.string),
              let hostValue = value["host"],
              let host = party(hostValue)
        else { return nil }
        return AudioRoom(
            id: id.lowercased(),
            title: title,
            description: value["description"]?.string,
            state: state,
            revision: value["version"]?.int ?? 0,
            host: host,
            coHosts: (value["coHosts"]?.array ?? []).compactMap { party($0) },
            speakers: (value["speakers"]?.array ?? []).compactMap { participant($0, role: .speaker) },
            listenerCount: value["listenerCount"]?.int ?? 0,
            recordingEnabled: value["recordingEnabled"]?.bool ?? false,
            isRecording: false,
            recordingStartedAt: nil,
            scheduledStartAt: date(value["scheduledAt"]),
            startedAt: date(value["startedAt"]),
            endedAt: date(value["endedAt"]),
            createdAt: date(value["createdAt"]) ?? Date(),
            myRole: AudioRoomRole(parsing: value["viewerRole"]?.string),
            reactionCounts: [:]
        )
    }

    static func list(_ value: JSONValue) -> [AudioRoom] {
        (value["rooms"]?.array ?? []).compactMap { room($0) }
    }

    static func clips(_ value: JSONValue) -> [AudioRoomClip] {
        (value["clips"]?.array ?? []).compactMap { item in
            guard let id = item["id"]?.string else { return nil }
            return AudioRoomClip(
                id: id,
                title: item["title"]?.string ?? "Recording",
                startMs: item["startMs"]?.int ?? 0,
                endMs: item["endMs"]?.int ?? 0,
                storageKey: item["storageKey"]?.string,
                status: item["status"]?.string ?? "processing",
                createdAt: date(item["createdAt"]) ?? Date()
            )
        }
    }

    static func recordings(_ value: JSONValue) -> [AudioRoomRecording] {
        (value["recordings"]?.array ?? []).compactMap { item in
            guard let id = item["id"]?.string else { return nil }
            return AudioRoomRecording(
                id: id,
                status: item["status"]?.string ?? "recording",
                storageKey: item["storageKey"]?.string,
                durationMs: item["durationMs"]?.int,
                startedAt: date(item["startedAt"]),
                endedAt: date(item["endedAt"]),
                createdAt: date(item["createdAt"]) ?? Date()
            )
        }
    }

    static func recording(_ value: JSONValue?) -> AudioRoomRecording? {
        guard let value, let id = value["id"]?.string else { return nil }
        return AudioRoomRecording(
            id: id,
            status: value["status"]?.string ?? "recording",
            storageKey: value["storageKey"]?.string,
            durationMs: value["durationMs"]?.int,
            startedAt: date(value["startedAt"]),
            endedAt: date(value["endedAt"]),
            createdAt: date(value["createdAt"]) ?? Date()
        )
    }

    static func invite(_ value: JSONValue?) -> AudioRoomInvite? {
        guard let value,
              let id = value["id"]?.string,
              let roomID = value["roomId"]?.string,
              let actorID = value["actorId"]?.string
        else { return nil }
        return AudioRoomInvite(
            id: id,
            roomID: roomID,
            actorID: actorID,
            role: AudioRoomRole(parsing: value["role"]?.string) ?? .speaker,
            status: value["status"]?.string ?? "pending"
        )
    }

    static func reactions(_ value: JSONValue?) -> AudioRoomReactionSummary {
        guard let totalsValue = value?["reactions"]?["totals"] else { return .empty }
        var totals: [AudioRoomReactionKind: Int] = [:]
        for kind in AudioRoomReactionKind.allCases {
            if let count = totalsValue[kind.rawValue]?.int { totals[kind] = count }
        }
        return AudioRoomReactionSummary(
            totals: totals,
            total: value?["reactions"]?["total"]?.int ?? totals.values.reduce(0, +)
        )
    }

    static func party(_ value: JSONValue?, fallbackID: String? = nil) -> CallParty? {
        guard let value, let id = value["id"]?.string ?? fallbackID else { return nil }
        return CallParty(
            id: id,
            handle: value["handle"]?.string ?? "",
            displayName: value["displayName"]?.string ?? "",
            avatarURL: value["avatarUrl"]?.string.flatMap(URL.init(string:))
        )
    }

    private static func participant(_ value: JSONValue?, role: AudioRoomRole) -> AudioRoomParticipant? {
        guard let party = party(value) else { return nil }
        return AudioRoomParticipant(
            party: party,
            role: AudioRoomRole(parsing: value?["role"]?.string) ?? role,
            isMuted: value?["mutedByHost"]?.bool ?? false,
            handRaised: value?["handRaised"]?.bool ?? false
        )
    }

    private static func date(_ value: JSONValue?) -> Date? {
        MessagingPayloadDecoder.decodeDate(value?.string)
    }
}
