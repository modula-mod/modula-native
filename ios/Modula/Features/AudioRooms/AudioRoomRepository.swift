import Foundation

/// REST side of live audio rooms (P5). Every lifecycle command carries a fresh
/// `Idempotency-Key`, so a retry after a dropped response replays instead of
/// acting twice (same pattern as `CallRepository`).
///
/// Paths and bodies code against server PR #357 (migration 144) — see the
/// contract notes in `AudioRoomModels.swift`. The server rejects unknown body
/// fields (`strictBody`), so every body below sends exactly the fields the
/// server allows.
actor AudioRoomRepository {
    private let client: GreenfieldClient

    init(client: GreenfieldClient) {
        self.client = client
    }

    enum Paths {
        static let capabilities = "/v1/audio-rooms/capabilities"
        static let rooms = "/v1/audio-rooms"
        static func room(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))" }
        static func join(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/join" }
        static func leave(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/leave" }
        static func start(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/start" }
        static func end(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/end" }
        static func cancel(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/cancel" }
        static func handRaise(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/hand-raise" }
        static func handLower(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/hand-lower" }
        static func invites(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/invites" }
        static func inviteRespond(_ id: AudioRoomID, inviteID: String) -> String { "/v1/audio-rooms/\(escape(id))/invites/\(escape(inviteID))/respond" }
        static func participantRole(_ id: AudioRoomID, actorID: String) -> String { "/v1/audio-rooms/\(escape(id))/participants/\(escape(actorID))/role" }
        static func participantMute(_ id: AudioRoomID, actorID: String) -> String { "/v1/audio-rooms/\(escape(id))/participants/\(escape(actorID))/mute" }
        static func participantRemove(_ id: AudioRoomID, actorID: String) -> String { "/v1/audio-rooms/\(escape(id))/participants/\(escape(actorID))/remove" }
        static func reactions(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/reactions" }
        static func recordingsStart(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/recordings/start" }
        static func recordingsStop(_ id: AudioRoomID, recordingID: String) -> String { "/v1/audio-rooms/\(escape(id))/recordings/\(escape(recordingID))/stop" }
        static func recordings(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/recordings" }
        static func clips(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/clips" }
        static func ticket(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/signalling-ticket" }
        static func signalling(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/signalling" }

        static func list(status: AudioRoomState) -> String {
            "/v1/audio-rooms?status=\(status.rawValue)&limit=50"
        }

        private static func escape(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? value
        }
    }

    func capabilities() async throws -> AudioRoomCapabilities {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: Paths.capabilities)
        return AudioRoomPayloadDecoder.capabilities(value)
    }

    func liveRooms() async throws -> [AudioRoom] {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: Paths.list(status: .live))
        return AudioRoomPayloadDecoder.list(value)
    }

    func scheduledRooms() async throws -> [AudioRoom] {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: Paths.list(status: .scheduled))
        return AudioRoomPayloadDecoder.list(value)
    }

    func room(_ id: AudioRoomID) async throws -> AudioRoom {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: Paths.room(id))
        guard let room = AudioRoomPayloadDecoder.room(value["room"]) else { throw APIError.invalidResponse }
        return room
    }

    /// Creates a room. Pass `scheduledAt: nil` to go live now; a future date
    /// (at most 30 days out, server-enforced) schedules it instead. The
    /// creator is the host. Server body: title, description, scheduledAt,
    /// recordingEnabled — nothing else.
    func create(title: String, description: String?, scheduledAt: Date?, recordingEnabled: Bool) async throws -> AudioRoom {
        var body: [String: JSONValue] = [
            "title": .string(title),
            "recordingEnabled": .bool(recordingEnabled),
        ]
        if let description, !description.isEmpty { body["description"] = .string(description) }
        if let scheduledAt {
            body["scheduledAt"] = .string(iso8601(scheduledAt))
        }
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.rooms, body: .object(body), idempotencyKey: CallIdempotency.key()
        )
        guard let room = AudioRoomPayloadDecoder.room(value["room"]) else { throw APIError.invalidResponse }
        return room
    }

    func join(_ id: AudioRoomID) async throws -> AudioRoom {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.join(id), body: .object([:]), idempotencyKey: CallIdempotency.key()
        )
        guard let room = AudioRoomPayloadDecoder.room(value["room"]) else { throw APIError.invalidResponse }
        return room
    }

    func leave(_ id: AudioRoomID) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.leave(id), body: .object([:]), idempotencyKey: CallIdempotency.key()
        )
    }

    /// Starts a scheduled room now (host only).
    func start(_ id: AudioRoomID) async throws -> AudioRoom {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.start(id), body: .object([:]), idempotencyKey: CallIdempotency.key()
        )
        guard let room = AudioRoomPayloadDecoder.room(value["room"]) else { throw APIError.invalidResponse }
        return room
    }

    /// Ends the room for everyone (host or co-host).
    func end(_ id: AudioRoomID) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.end(id), body: .object([:]), idempotencyKey: CallIdempotency.key()
        )
    }

    /// Cancels a scheduled room (host only).
    func cancel(_ id: AudioRoomID) async throws -> AudioRoom {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.cancel(id), body: .object([:]), idempotencyKey: CallIdempotency.key()
        )
        guard let room = AudioRoomPayloadDecoder.room(value["room"]) else { throw APIError.invalidResponse }
        return room
    }

    func raiseHand(_ id: AudioRoomID) async throws -> AudioRoom {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.handRaise(id), body: .object([:]), idempotencyKey: CallIdempotency.key()
        )
        guard let room = AudioRoomPayloadDecoder.room(value["room"]) else { throw APIError.invalidResponse }
        return room
    }

    func lowerHand(_ id: AudioRoomID) async throws -> AudioRoom {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.handLower(id), body: .object([:]), idempotencyKey: CallIdempotency.key()
        )
        guard let room = AudioRoomPayloadDecoder.room(value["room"]) else { throw APIError.invalidResponse }
        return room
    }

    /// Invites someone to speak (host/co-host). The server returns the
    /// invite, not the room. The invitee answers at
    /// `POST .../invites/:inviteId/respond`.
    ///
    /// NOTE: the server exposes no hand-raised queue and no participant list,
    /// so today no UI can pick whom to invite — this stays mapped correctly
    /// for when the server exposes raisers (models C8).
    func inviteToSpeak(_ id: AudioRoomID, actorID: String, role: AudioRoomRole = .speaker) async throws -> AudioRoomInvite {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.invites(id),
            body: .object(["actorId": .string(actorID), "role": .string(role.rawValue)]),
            idempotencyKey: CallIdempotency.key()
        )
        guard let invite = AudioRoomPayloadDecoder.invite(value["invite"]) else { throw APIError.invalidResponse }
        return invite
    }

    /// Answers a pending invite to speak (the invited listener). The server
    /// returns the room. No UI calls this yet: the invitee cannot discover
    /// their pending invite from the server (models C8).
    func respondToInvite(_ id: AudioRoomID, inviteID: String, accept: Bool) async throws -> AudioRoom {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.inviteRespond(id, inviteID: inviteID),
            body: .object(["accept": .bool(accept)]), idempotencyKey: CallIdempotency.key()
        )
        guard let room = AudioRoomPayloadDecoder.room(value["room"]) else { throw APIError.invalidResponse }
        return room
    }

    /// Promotes or demotes a participant (host/co-host). Only the host can
    /// set or change a co-host; `listener` moves a speaker back to
    /// listening. The server returns the room.
    func setRole(_ id: AudioRoomID, actorID: String, role: AudioRoomRole) async throws -> AudioRoom {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.participantRole(id, actorID: actorID),
            body: .object(["role": .string(role.rawValue)]), idempotencyKey: CallIdempotency.key()
        )
        guard let room = AudioRoomPayloadDecoder.room(value["room"]) else { throw APIError.invalidResponse }
        return room
    }

    /// Mutes or unmutes a speaker (host/co-host). The actor id travels in
    /// the path; the body carries only `muted`. The server returns the room.
    func setSpeakerMuted(_ id: AudioRoomID, actorID: String, muted: Bool) async throws -> AudioRoom {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.participantMute(id, actorID: actorID),
            body: .object(["muted": .bool(muted)]),
            idempotencyKey: CallIdempotency.key()
        )
        guard let room = AudioRoomPayloadDecoder.room(value["room"]) else { throw APIError.invalidResponse }
        return room
    }

    /// Removes a participant from the room (host/co-host). Removed people
    /// cannot rejoin directly; the server returns the room.
    func removeSpeaker(_ id: AudioRoomID, actorID: String) async throws -> AudioRoom {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.participantRemove(id, actorID: actorID),
            body: .object([:]), idempotencyKey: CallIdempotency.key()
        )
        guard let room = AudioRoomPayloadDecoder.room(value["room"]) else { throw APIError.invalidResponse }
        return room
    }

    /// Sends a reaction. The server returns the fresh totals.
    func sendReaction(_ id: AudioRoomID, kind: AudioRoomReactionKind) async throws -> AudioRoomReactionSummary {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.reactions(id),
            body: .object(["kind": .string(kind.rawValue)]), idempotencyKey: CallIdempotency.key()
        )
        return AudioRoomPayloadDecoder.reactions(value)
    }

    func reactionSummary(_ id: AudioRoomID) async throws -> AudioRoomReactionSummary {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: Paths.reactions(id))
        return AudioRoomPayloadDecoder.reactions(value)
    }

    /// Starts a recording (host only, room must have recording enabled).
    /// The server returns the recording; the client never completes one —
    /// it uploads no audio (models C4).
    func startRecording(_ id: AudioRoomID) async throws -> AudioRoomRecording {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.recordingsStart(id), body: .object([:]), idempotencyKey: CallIdempotency.key()
        )
        guard let recording = AudioRoomPayloadDecoder.recording(value["recording"]) else { throw APIError.invalidResponse }
        return recording
    }

    /// Stops a recording (host only). Stop sets `endedAt`; the recording
    /// leaves status `recording` only when completed by the uploader.
    func stopRecording(_ id: AudioRoomID, recordingID: String) async throws -> AudioRoomRecording {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.recordingsStop(id, recordingID: recordingID), body: .object([:]),
            idempotencyKey: CallIdempotency.key()
        )
        guard let recording = AudioRoomPayloadDecoder.recording(value["recording"]) else { throw APIError.invalidResponse }
        return recording
    }

    func recordings(_ id: AudioRoomID) async throws -> [AudioRoomRecording] {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: Paths.recordings(id))
        return AudioRoomPayloadDecoder.recordings(value)
    }

    func clips(_ id: AudioRoomID) async throws -> [AudioRoomClip] {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: Paths.clips(id))
        return AudioRoomPayloadDecoder.clips(value)
    }

    /// Ticket-authenticated socket request. The ticket is single use and
    /// expires quickly (same pattern as calls — see `CallRepository`).
    /// Note: this deliberately does NOT reuse `callSignallingRequest` — that
    /// guard only accepts `/v1/calls/.../signalling` paths and would reject
    /// the audio-room path.
    func signallingRequest(roomID: AudioRoomID, ticket: CallSignallingTicket) async throws -> URLRequest {
        try await client.audioRoomSignallingRequest(path: Paths.signalling(roomID), ticket: ticket.ticket)
    }

    /// Fetches a signalling ticket and refuses to connect when the server's
    /// protocol version is not the v1 this build speaks.
    func signallingTicket(roomID: AudioRoomID) async throws -> CallSignallingTicket {
        let value: JSONValue = try await client.authenticatedJSON("POST", path: Paths.ticket(roomID), body: .object([:]))
        guard let ticket = CallPayloadDecoder.ticket(value),
              value["protocolVersion"]?.int == CallSignalling.protocolVersion
        else { throw APIError.invalidResponse }
        return ticket
    }

    private func iso8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
