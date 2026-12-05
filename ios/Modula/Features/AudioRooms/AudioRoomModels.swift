import Foundation

// MARK: - P5 Live audio rooms ("Spaces" module)
//
// Client-side contract for the audio-room service (FEATURES.md §12 P5: X Spaces
// model — host + co-hosts + speakers, 13 speaking, unlimited listeners,
// recording + clips, scheduling, listener reactions).
//
// CONTRACT ASSUMPTIONS (the server room service is being built in parallel on
// the calls signalling/ICE stack, migration 144 — these are the shapes this
// client codes against; if the server lands different field names, only
// `AudioRoomPayloadDecoder` and `AudioRoomRepository.Paths` change):
//   A1  REST base is `/v1/audio-rooms`; capabilities at
//       `GET /v1/audio-rooms/capabilities` returning an `audioRooms` block.
//   A2  A room DTO carries id/title/description/state/revision, a host object,
//       co-hosts, speakers and listeners arrays, a listenerCount total,
//       a hand-raised queue (actor order), recording state, schedule times,
//       `myRole` and `myInvitePending` for the signed-in user.
//   A3  Roles are `host` / `co-host` (also accepted as `coHost`) / `speaker` /
//       `listener`. At most 13 people speak at once (host + co-hosts +
//       speakers); listeners are unlimited.
//   A4  Live updates arrive on the room signalling socket
//       (`/v1/audio-rooms/:id/signalling`, ticket from
//       `POST .../signalling-ticket`, protocol v1, same frame shape as calls:
//       `{"type": ..., "payload": {...}}`). The store ALSO polls the room
//       every 5 s while inside it, so the UI stays correct if the socket is
//       not live yet.
//   A5  There is no SFU client SDK in this build (P1's LiveKit decision does
//       not cover audio rooms; the server decides the media plane). The client
//       configures a voice-chat audio session, mutes by telling the server to
//       stop forwarding (`room.mute`), and renders speaker activity from the
//       server-sent `speaking` flags — it never invents audio or participants.
//   A6  Recording is host-controlled; clips are server-hosted and opened by URL.
//   A7  Eligibility (age / follower gates) is enforced by the server at
//       create/join; the client surfaces the server's error, it does not
//       invent a local gate.
//   A8  Reactions are free (paid gifts come later, after P2).

typealias AudioRoomID = String

/// Server-owned room lifecycle. `scheduled -> live -> ended`.
enum AudioRoomState: String, Sendable, Equatable, Hashable {
    case scheduled, live, ended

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
    case coHost = "co-host"
    case speaker
    case listener

    init?(parsing raw: String?) {
        guard let raw else { return nil }
        switch raw {
        case "host": self = .host
        case "co-host", "coHost": self = .coHost
        case "speaker": self = .speaker
        default: self = .listener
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

/// Free listener reactions (X Spaces model). Paid gifts come later, after P2.
enum AudioRoomReactionKind: String, Sendable, Equatable, Hashable, CaseIterable {
    case love, clap, laugh, fire, agree

    var label: String {
        switch self {
        case .love: "Love"
        case .clap: "Clap"
        case .laugh: "Laugh"
        case .fire: "Cheer"
        case .agree: "Agree"
        }
    }

    var symbol: String {
        switch self {
        case .love: "heart.fill"
        case .clap: "hands.clap.fill"
        case .laugh: "face.smiling"
        case .fire: "flame.fill"
        case .agree: "hand.thumbsup.fill"
        }
    }
}

/// One speaking/listening seat. `party` reuses the calls `CallParty` shape
/// (id/handle/displayName/avatarUrl), so avatars and initials match calls.
struct AudioRoomParticipant: Identifiable, Sendable, Equatable, Hashable {
    let party: CallParty
    var role: AudioRoomRole
    var isMuted: Bool
    var isSpeaking: Bool
    /// When this listener raised a hand (nil when not raised).
    var handRaisedAt: Date?

    var id: String { party.id }
    var handRaised: Bool { handRaisedAt != nil }
}

/// `audioRoom` DTO from the API.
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
    /// Listeners the server included on this page (may be capped); the true
    /// total is `listenerCount`.
    var listeners: [AudioRoomParticipant]
    var listenerCount: Int
    /// Hand-raised queue in the order hands went up.
    var handRaised: [CallParty]
    var isRecording: Bool
    var recordingStartedAt: Date?
    var scheduledStartAt: Date?
    var startedAt: Date?
    var endedAt: Date?
    let createdAt: Date
    /// The signed-in user's role in this room.
    var myRole: AudioRoomRole
    /// The signed-in user's actor id (so the client can tell its own hand
    /// raise / seat apart from everyone else's).
    var myActorID: String?
    /// The server invited me to speak and is waiting for my answer.
    var myInvitePending: Bool
    var reactionCounts: [AudioRoomReactionKind: Int]

    /// Host + co-hosts + speakers currently holding a speaking slot.
    var speakingCount: Int { 1 + coHosts.count + speakers.count }
    var speakersFull: Bool { speakingCount >= AudioRoomLimits.maxSpeakers }
    var speakingSlotsLeft: Int { max(AudioRoomLimits.maxSpeakers - speakingCount, 0) }

    /// Everyone on stage, host first, in stage order.
    var stage: [AudioRoomParticipant] {
        var stage: [AudioRoomParticipant] = [
            AudioRoomParticipant(party: host, role: .host, isMuted: false, isSpeaking: false, handRaisedAt: nil)
        ]
        stage += coHosts.map { AudioRoomParticipant(party: $0, role: .coHost, isMuted: false, isSpeaking: false, handRaisedAt: nil) }
        stage += speakers
        return stage
    }

    var totalReactions: Int { reactionCounts.values.reduce(0, +) }
}

/// A recorded clip of a room (server-hosted; played by opening its URL).
struct AudioRoomClip: Identifiable, Sendable, Equatable, Hashable {
    let id: String
    var title: String
    var durationSeconds: Int
    var url: URL?
    let createdAt: Date

    var durationLabel: String {
        let minutes = durationSeconds / 60
        let seconds = durationSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

/// `audioRooms` block of `GET /v1/audio-rooms/capabilities`. Everything
/// defaults off: room UI only appears when the server says rooms are enabled
/// (no fake rooms, no fake capability).
struct AudioRoomCapabilities: Sendable, Equatable {
    var enabled = false
    var recordingEnabled = false
    var schedulingEnabled = false
    var maxSpeakers = AudioRoomLimits.maxSpeakers
    var signallingProtocolVersion = 0

    static let disabled = AudioRoomCapabilities()
    static let supportedProtocolVersion = 1

    /// Rooms are offered only for a protocol this build speaks.
    var canUse: Bool {
        enabled && signallingProtocolVersion == Self.supportedProtocolVersion && maxSpeakers >= 2
    }
}

// MARK: - Decoding

enum AudioRoomPayloadDecoder {
    static func capabilities(_ value: JSONValue?) -> AudioRoomCapabilities {
        guard let value = value?["audioRooms"], value["enabled"]?.bool == true else { return .disabled }
        var caps = AudioRoomCapabilities()
        caps.enabled = true
        caps.recordingEnabled = value["recordingEnabled"]?.bool ?? false
        caps.schedulingEnabled = value["schedulingEnabled"]?.bool ?? false
        caps.maxSpeakers = value["maxSpeakers"]?.int ?? AudioRoomLimits.maxSpeakers
        caps.signallingProtocolVersion = value["signallingProtocolVersion"]?.int ?? 0
        return caps
    }

    static func room(_ value: JSONValue?) -> AudioRoom? {
        guard let value,
              let id = value["id"]?.string, UUID(uuidString: id) != nil,
              let title = value["title"]?.string,
              let state = AudioRoomState(parsing: value["state"]?.string),
              let hostValue = value["host"],
              let host = party(hostValue)
        else { return nil }
        return AudioRoom(
            id: id.lowercased(),
            title: title,
            description: value["description"]?.string,
            state: state,
            revision: value["revision"]?.int ?? 0,
            host: host,
            coHosts: (value["coHosts"]?.array ?? []).compactMap { party($0) },
            speakers: (value["speakers"]?.array ?? []).compactMap { participant($0, role: .speaker) },
            listeners: (value["listeners"]?.array ?? []).compactMap { participant($0, role: .listener) },
            listenerCount: value["listenerCount"]?.int ?? 0,
            handRaised: (value["handRaised"]?.array ?? []).compactMap { party($0) },
            isRecording: value["isRecording"]?.bool ?? false,
            recordingStartedAt: date(value["recordingStartedAt"]),
            scheduledStartAt: date(value["scheduledStartAt"]),
            startedAt: date(value["startedAt"]),
            endedAt: date(value["endedAt"]),
            createdAt: date(value["createdAt"]) ?? Date(),
            myRole: AudioRoomRole(parsing: value["myRole"]?.string) ?? .listener,
            myActorID: value["myActorId"]?.string,
            myInvitePending: value["myInvitePending"]?.bool ?? false,
            reactionCounts: reactionCounts(value["reactions"])
        )
    }

    static func list(_ value: JSONValue) -> [AudioRoom] {
        (value["items"]?.array ?? []).compactMap { room($0) }
    }

    static func clips(_ value: JSONValue) -> [AudioRoomClip] {
        (value["items"]?.array ?? []).compactMap { item in
            guard let id = item["id"]?.string else { return nil }
            return AudioRoomClip(
                id: id,
                title: item["title"]?.string ?? "Recording",
                durationSeconds: item["durationSeconds"]?.int ?? 0,
                url: item["url"]?.string.flatMap(URL.init(string:)),
                createdAt: date(item["createdAt"]) ?? Date()
            )
        }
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
            isMuted: value?["isMuted"]?.bool ?? false,
            isSpeaking: value?["isSpeaking"]?.bool ?? false,
            handRaisedAt: date(value?["handRaisedAt"])
        )
    }

    private static func reactionCounts(_ value: JSONValue?) -> [AudioRoomReactionKind: Int] {
        guard let value else { return [:] }
        var counts: [AudioRoomReactionKind: Int] = [:]
        for kind in AudioRoomReactionKind.allCases {
            if let count = value[kind.rawValue]?.int { counts[kind] = count }
        }
        return counts
    }

    private static func date(_ value: JSONValue?) -> Date? {
        MessagingPayloadDecoder.decodeDate(value?.string)
    }
}
