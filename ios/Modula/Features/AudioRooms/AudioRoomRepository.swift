import Foundation

/// REST side of live audio rooms (P5). Every lifecycle command carries a fresh
/// `Idempotency-Key`, so a retry after a dropped response replays instead of
/// acting twice (same pattern as `CallRepository`).
///
/// Paths code against the FEATURES.md §12 P5 contract (see the assumptions in
/// `AudioRoomModels.swift`): the server room service is built in parallel on
/// the calls signalling/ICE stack, so a 404 here today means "not built yet",
/// never a client bug — the store turns it into the honest disabled state.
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
        static func handRaise(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/hand-raise" }
        static func handLower(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/hand-lower" }
        static func invite(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/invite" }
        static func inviteResponse(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/invite-response" }
        static func speakersMute(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/speakers/mute" }
        static func speakersRemove(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/speakers/remove" }
        static func reactions(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/reactions" }
        static func recording(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/recording" }
        static func clips(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/clips" }
        static func ticket(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/signalling-ticket" }
        static func signalling(_ id: AudioRoomID) -> String { "/v1/audio-rooms/\(escape(id))/signalling" }

        static func list(state: AudioRoomState) -> String {
            "/v1/audio-rooms?state=\(state.rawValue)"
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
        let value: JSONValue = try await client.authenticatedJSON("GET", path: Paths.list(state: .live))
        return AudioRoomPayloadDecoder.list(value)
    }

    func scheduledRooms() async throws -> [AudioRoom] {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: Paths.list(state: .scheduled))
        return AudioRoomPayloadDecoder.list(value)
    }

    func room(_ id: AudioRoomID) async throws -> AudioRoom {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: Paths.room(id))
        guard let room = AudioRoomPayloadDecoder.room(value["room"]) else { throw APIError.invalidResponse }
        return room
    }

    /// Creates a room. Pass `scheduledStartAt: nil` to go live now; a future
    /// date schedules it instead. The creator is the host.
    func create(title: String, description: String?, scheduledStartAt: Date?, record: Bool) async throws -> AudioRoom {
        var body: [String: JSONValue] = [
            "title": .string(title),
            "record": .bool(record),
        ]
        if let description, !description.isEmpty { body["description"] = .string(description) }
        if let scheduledStartAt {
            body["scheduledStartAt"] = .string(iso8601(scheduledStartAt))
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

    /// Ends the room for everyone (host only).
    func end(_ id: AudioRoomID) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.end(id), body: .object([:]), idempotencyKey: CallIdempotency.key()
        )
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

    /// Invites a listener (from the hand-raised queue) to speak (host/co-host).
    func inviteToSpeak(_ id: AudioRoomID, actorID: String) async throws -> AudioRoom {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.invite(id),
            body: .object(["actorId": .string(actorID)]), idempotencyKey: CallIdempotency.key()
        )
        guard let room = AudioRoomPayloadDecoder.room(value["room"]) else { throw APIError.invalidResponse }
        return room
    }

    /// Answers a pending invite to speak (the invited listener).
    func respondToInvite(_ id: AudioRoomID, accept: Bool) async throws -> AudioRoom {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.inviteResponse(id),
            body: .object(["accept": .bool(accept)]), idempotencyKey: CallIdempotency.key()
        )
        guard let room = AudioRoomPayloadDecoder.room(value["room"]) else { throw APIError.invalidResponse }
        return room
    }

    /// Mutes or unmutes a speaker (host/co-host). Muting tells the server to
    /// stop forwarding that speaker — it is a room control, not a local cut.
    func setSpeakerMuted(_ id: AudioRoomID, actorID: String, muted: Bool) async throws -> AudioRoom {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.speakersMute(id),
            body: .object(["actorId": .string(actorID), "muted": .bool(muted)]),
            idempotencyKey: CallIdempotency.key()
        )
        guard let room = AudioRoomPayloadDecoder.room(value["room"]) else { throw APIError.invalidResponse }
        return room
    }

    /// Moves a speaker back to listener (host/co-host).
    func removeSpeaker(_ id: AudioRoomID, actorID: String) async throws -> AudioRoom {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.speakersRemove(id),
            body: .object(["actorId": .string(actorID)]), idempotencyKey: CallIdempotency.key()
        )
        guard let room = AudioRoomPayloadDecoder.room(value["room"]) else { throw APIError.invalidResponse }
        return room
    }

    func sendReaction(_ id: AudioRoomID, kind: AudioRoomReactionKind) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.reactions(id),
            body: .object(["kind": .string(kind.rawValue)]), idempotencyKey: CallIdempotency.key()
        )
    }

    func setRecording(_ id: AudioRoomID, recording: Bool) async throws -> AudioRoom {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST", path: Paths.recording(id),
            body: .object(["recording": .bool(recording)]), idempotencyKey: CallIdempotency.key()
        )
        guard let room = AudioRoomPayloadDecoder.room(value["room"]) else { throw APIError.invalidResponse }
        return room
    }

    func clips(_ id: AudioRoomID) async throws -> [AudioRoomClip] {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: Paths.clips(id))
        return AudioRoomPayloadDecoder.clips(value)
    }

    /// Ticket-authenticated socket request. The ticket is single use and
    /// expires quickly (same pattern as calls — see `CallRepository`).
    func signallingRequest(roomID: AudioRoomID, ticket: CallSignallingTicket) async throws -> URLRequest {
        try await client.callSignallingRequest(path: Paths.signalling(roomID), ticket: ticket.ticket)
    }

    func signallingTicket(roomID: AudioRoomID) async throws -> CallSignallingTicket {
        let value: JSONValue = try await client.authenticatedJSON("POST", path: Paths.ticket(roomID), body: .object([:]))
        guard let ticket = CallPayloadDecoder.ticket(value) else { throw APIError.invalidResponse }
        return ticket
    }

    private func iso8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
