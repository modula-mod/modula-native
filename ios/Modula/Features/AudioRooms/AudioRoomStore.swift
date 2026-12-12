import Foundation
import Observation

/// Owns audio-room list + in-room state. The server is the source of truth:
/// the store polls the room every 5 s while inside it and applies signalling
/// snapshots when they arrive (models C7), so the UI stays correct even
/// before the room socket lands. Nothing here is faked — an empty list means
/// no rooms, a disabled capability means the service is not live yet.
///
/// The room DTO carries no recording state, no reaction totals and no actor
/// id for me (models C2/C4/C5/C7), so those are layered on: recording state
/// from `GET .../recordings`, reaction totals from `GET .../reactions`, and
/// my actor id from the socket's `server.ready` frame.
@MainActor @Observable
final class AudioRoomStore {
    private let repository: AudioRoomRepository
    private let signalling = AudioRoomSignallingClient()
    private var pollTask: Task<Void, Never>?

    private(set) var capabilities = AudioRoomCapabilities.disabled
    private(set) var liveRooms: [AudioRoom] = []
    private(set) var scheduledRooms: [AudioRoom] = []
    private(set) var currentRoom: AudioRoom?
    /// A room being previewed (scheduled, or before joining). Separate from
    /// `currentRoom`, which is only set once I have joined.
    private(set) var previewRoom: AudioRoom?
    private(set) var clipsState: AudioRoomClipsState = .idle
    /// A capabilities/list load that failed, as opposed to a server
    /// that answered "not enabled": the list must not call a network
    /// failure unavailability.
    private(set) var loadFailed = false
    private var previewRequest = 0
    private var clipsRequest = 0
    private(set) var isLoading = false
    private(set) var isJoining = false
    private(set) var isWorking = false
    private(set) var errorMessage: String?
    /// My mic state in this room. Local-only: there is no server mute frame
    /// for self-mute and no REST self-mute endpoint (models C7/C9). A host
    /// mute of me arrives via the room DTO's `mutedByHost` flag instead.
    private(set) var isMuted = false
    private(set) var isSpeakerOn = false
    /// My actor id, learned from the socket's `server.ready` frame — the
    /// room DTO never sends it (models C7). Nil until the socket is ready.
    private(set) var myActorID: String?
    /// The recording currently running in this room, if any.
    private var activeRecordingID: String?

    init(client: GreenfieldClient) {
        repository = AudioRoomRepository(client: client)
        signalling.onEvent = { [weak self] event in
            Task { @MainActor in self?.handleSignalling(event) }
        }
    }

    var isInRoom: Bool { currentRoom != nil && currentRoom?.state == .live }
    var myRole: AudioRoomRole? { currentRoom?.myRole }
    var canManage: Bool { myRole?.canManage == true }
    /// Own hand-raise state. The server reports no hand state for me on the
    /// room DTO, so this is a local bridge: set on a successful raise, cleared
    /// on lower / leave / end. It is deliberately NOT cleared by snapshots —
    /// a snapshot carries no hand information and would wipe it within 5 s.
    var handRaised: Bool { currentRoom != nil && localHandRaised }

    private var localHandRaised = false

    // MARK: - Discovery

    func load() async {
        isLoading = true
        errorMessage = nil
        loadFailed = false
        do {
            capabilities = try await repository.capabilities()
            guard capabilities.canBrowse else {
                liveRooms = []
                scheduledRooms = []
                isLoading = false
                return
            }
            async let live = repository.liveRooms()
            async let scheduled = repository.scheduledRooms()
            liveRooms = try await live
            scheduledRooms = try await scheduled
        } catch {
            loadFailed = true
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func refreshCurrentRoom() async {
        guard let id = currentRoom?.id else { return }
        do {
            async let roomTask = repository.room(id)
            async let summaryTask = repository.reactionSummary(id)
            let room = try await roomTask
            let summary = try? await summaryTask
            apply(room)
            if let summary, var current = currentRoom, current.id == id {
                current.reactionCounts = summary.totals
                currentRoom = current
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Loads a room for preview without joining it. Capabilities are
    /// fetched first, so a room opened directly (never through the list)
    /// is gated exactly like one opened from the list — a disabled service
    /// shows no room, and a build without media stays preview only.
    func loadPreview(roomID: AudioRoomID) async {
        // Tokenised, with stale state cleared first: a slow room A can
        // neither overwrite room B nor keep A's room or error on B's
        // route, and a failed load never leaves the previous room up.
        previewRequest += 1
        let request = previewRequest
        previewRoom = nil
        errorMessage = nil
        isLoading = true
        defer { if request == previewRequest { isLoading = false } }
        do {
            let caps = try await repository.capabilities()
            guard request == previewRequest else { return }
            capabilities = caps
            loadFailed = false
            guard caps.canBrowse else {
                previewRoom = nil
                // A room I am in does not bypass capabilities: if the
                // server says rooms are off, local in-room state goes.
                if currentRoom?.id == roomID { clearLocalRoomState() }
                return
            }
            let room = try await repository.room(roomID)
            guard request == previewRequest else { return }
            previewRoom = room
        } catch {
            guard request == previewRequest else { return }
            previewRoom = nil
            loadFailed = true
            errorMessage = error.localizedDescription
        }
    }

    func clearPreview() {
        previewRequest += 1
        previewRoom = nil
    }

    // MARK: - Create / join / leave / end

    /// Creates a room and, when it is live now, enters it. Returns the room
    /// so the caller can navigate to it (scheduled rooms open in detail).
    @discardableResult
    func create(title: String, description: String?, scheduledAt: Date?, recordingEnabled: Bool) async throws -> AudioRoom {
        // No media client, no room to host (models C9). The UI hides the
        // create action in preview; the store refuses it as well.
        guard capabilities.canJoinAudio else { throw AudioRoomClientError.mediaUnavailable }
        let room = try await repository.create(
            title: title, description: description, scheduledAt: scheduledAt, recordingEnabled: recordingEnabled && capabilities.canRecord
        )
        if room.state.isLive {
            await enter(room)
        } else {
            scheduledRooms.insert(room, at: 0)
        }
        return room
    }

    func join(roomID: AudioRoomID) async {
        guard capabilities.canJoinAudio else {
            errorMessage = AudioRoomCopy.mediaUnavailable
            return
        }
        isJoining = true
        errorMessage = nil
        defer { isJoining = false }
        do {
            let room = try await repository.join(roomID)
            await enter(room)
        } catch {
            errorMessage = AudioRoomCopy.joinErrorMessage(error)
        }
    }

    /// Starts a scheduled room now (host only) and enters it.
    func startScheduledRoom(roomID: AudioRoomID) async {
        guard capabilities.canJoinAudio else {
            errorMessage = AudioRoomCopy.mediaUnavailable
            return
        }
        isJoining = true
        errorMessage = nil
        defer { isJoining = false }
        do {
            let room = try await repository.start(roomID)
            await enter(room)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Cancels a scheduled room (host only) and drops it from the list.
    /// True only when the server cancelled it; the caller navigates
    /// only then, so a failure stays on screen with its error.
    @discardableResult
    func cancelScheduledRoom(roomID: AudioRoomID) async -> Bool {
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await repository.cancel(roomID)
            scheduledRooms.removeAll { $0.id == roomID }
            if previewRoom?.id == roomID { previewRoom = nil }
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Leaves the room. The leave call runs FIRST: local state is only
    /// cleared once the server has processed the leave, so a failed leave
    /// leaves the user in the room (where they still are, server-side)
    /// with the error, instead of silently dropping them from the UI.
    /// Leaves a room I am a joined participant in — the room I am in,
    /// or one only previewed (joined from another client; the server's
    /// `viewerRole` is what says so). True only on server success.
    @discardableResult
    func leave(roomID: AudioRoomID? = nil) async -> Bool {
        guard let id = roomID ?? currentRoom?.id else { return false }
        isWorking = true
        defer { isWorking = false }
        do {
            try await repository.leave(id)
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
        errorMessage = nil
        if currentRoom?.id == id {
            clearLocalRoomState()
            await load()
        } else if previewRoom?.id == id {
            previewRoom?.myRole = nil
        }
        return true
    }

    /// Ends the room for everyone (host or co-host, live only — the
    /// server decides). This is real server state, not a media
    /// control, so it stays available in preview: a host whose live
    /// room would end on leave must be able to end it by that name.
    /// The ended room stays on screen; true only on server success.
    @discardableResult
    func endRoom(roomID: AudioRoomID? = nil) async -> Bool {
        guard let id = roomID ?? currentRoom?.id else { return false }
        isWorking = true
        defer { isWorking = false }
        do {
            try await repository.end(id)
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
        errorMessage = nil
        // The server confirmed the end; mark exactly that, rather than
        // letting a failed refetch resurrect a live room.
        if currentRoom?.id == id {
            stopPolling()
            signalling.close()
            AudioRoomAudioSession.deactivate()
            localHandRaised = false
            currentRoom?.state = .ended
        }
        if previewRoom?.id == id { previewRoom?.state = .ended }
        return true
    }

    /// Dismisses the ended-room summary.
    func dismissRoom() {
        clearLocalRoomState()
    }

    /// Sign-out / account switch: tear down the previous account's in-room
    /// state so the next account never finds itself inside the previous
    /// account's room (stores outlive the session). Unlike `leave()`, local
    /// state is cleared FIRST and unconditionally — keeping it when the
    /// leave fails is exactly the leak — while the server leave itself
    /// (the same `repository.leave` call `leave()` makes) runs best-effort
    /// in the background: on routes where the old session is already gone
    /// it cannot succeed, but the local teardown must not wait on it.
    /// `clearLocalRoomState()` also cancels the poll task, closes the
    /// signalling connection and deactivates the audio session. The room
    /// lists and preview are dropped too, and capabilities return to
    /// `.disabled` until the next account's first `load()` re-probes them.
    func resetForAccountChange() {
        if let id = currentRoom?.id {
            Task { try? await repository.leave(id) }
        }
        clearLocalRoomState()
        previewRoom = nil
        liveRooms = []
        scheduledRooms = []
        capabilities = .disabled
        loadFailed = false
        previewRequest += 1
        clipsRequest += 1
        isLoading = false
        isJoining = false
        isWorking = false
        errorMessage = nil
    }

    // MARK: - Hand raise / invites

    func raiseHand() async {
        // Raising a hand to speak into a room with no audio is theatre.
        // Lowering stays allowed, so a hand raised earlier can be cleared.
        guard capabilities.canJoinAudio, let room = currentRoom else { return }
        localHandRaised = true
        do {
            apply(try await repository.raiseHand(room.id))
        } catch {
            localHandRaised = false
            errorMessage = error.localizedDescription
        }
    }

    func lowerHand() async {
        guard let room = currentRoom else { return }
        localHandRaised = false
        do {
            apply(try await repository.lowerHand(room.id))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Invites someone to speak (host/co-host). No UI calls this yet: the
    /// server exposes no hand-raised queue to pick from (models C8).
    func inviteToSpeak(actorID: String, role: AudioRoomRole = .speaker) async {
        // Store refusal, not UI-hiding only: no media, no room action.
        guard capabilities.canJoinAudio, let room = currentRoom else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await repository.inviteToSpeak(room.id, actorID: actorID, role: role)
            await refreshCurrentRoom()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Speakers / mic / recording

    func muteSpeaker(actorID: String, muted: Bool) async {
        // Store refusal, not UI-hiding only: no media, no room action.
        guard capabilities.canJoinAudio, let room = currentRoom else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            apply(try await repository.setSpeakerMuted(room.id, actorID: actorID, muted: muted))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeSpeaker(actorID: String) async {
        // Store refusal, not UI-hiding only: no media, no room action.
        guard capabilities.canJoinAudio, let room = currentRoom else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            apply(try await repository.removeSpeaker(room.id, actorID: actorID))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Promotes or demotes a participant (host only for co-host changes).
    func setRole(actorID: String, role: AudioRoomRole) async {
        // Store refusal, not UI-hiding only: no media, no room action.
        guard capabilities.canJoinAudio, let room = currentRoom else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            apply(try await repository.setRole(room.id, actorID: actorID, role: role))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// My own mic. Refused without a media client: toggling a flag that
    /// controls nothing audible is exactly the fake control preview exists
    /// to remove (models C9).
    func toggleMute() {
        guard capabilities.canJoinAudio else { return }
        isMuted.toggle()
    }

    func toggleSpeaker() {
        guard capabilities.canJoinAudio else { return }
        isSpeakerOn.toggle()
        try? AudioRoomAudioSession.setSpeaker(isSpeakerOn)
    }

    /// Starts or stops the room recording (host only). Recording must have
    /// been enabled when the room was created. The client never completes a
    /// recording — it uploads no audio (models C4).
    func toggleRecording() async {
        // The server's `recording: true` claim is not a recording path:
        // without media there is nothing to capture and no playable clip.
        guard capabilities.canRecord, let room = currentRoom else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            if room.isRecording {
                let recordingID = try await currentRecordingID(for: room.id)
                _ = try await repository.stopRecording(room.id, recordingID: recordingID)
            } else {
                _ = try await repository.startRecording(room.id)
            }
            await refreshRecordingState()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Reactions

    /// Optimistic local count; the POST returns the server totals, which
    /// replace it, and the next poll corrects any drift.
    func sendReaction(_ kind: AudioRoomReactionKind) {
        guard capabilities.canJoinAudio, var room = currentRoom else { return }
        room.reactionCounts[kind, default: 0] += 1
        currentRoom = room
        let id = room.id
        Task {
            do {
                let summary = try await repository.sendReaction(id, kind: kind)
                if var current = currentRoom, current.id == id {
                    current.reactionCounts = summary.totals
                    currentRoom = current
                }
            } catch {
                // The next poll fetches the true totals.
            }
        }
    }

    /// Clips for a room, joined or only previewed. Defaulting to the
    /// current room alone made an ended room opened from the list claim
    /// "No clips were saved" without ever asking the server.
    func loadClips(roomID: AudioRoomID? = nil) async {
        guard let id = roomID ?? currentRoom?.id else { return }
        clipsRequest += 1
        let request = clipsRequest
        clipsState = .loading(roomID: id, request: request)
        do {
            let clips = try await repository.clips(id)
            guard clipsState.isCurrent(roomID: id, request: request) else { return }
            clipsState = .loaded(roomID: id, request: request, clips: clips)
        } catch {
            guard clipsState.isCurrent(roomID: id, request: request) else { return }
            clipsState = .failed(roomID: id, request: request, message: error.localizedDescription)
        }
    }

    // MARK: - Private

    private func enter(_ room: AudioRoom) async {
        currentRoom = room
        localHandRaised = false
        myActorID = nil
        activeRecordingID = nil
        do {
            try AudioRoomAudioSession.activate()
        } catch {
            errorMessage = error.localizedDescription
        }
        isMuted = false
        isSpeakerOn = false
        startPolling(roomID: room.id)
        await connectSignalling(roomID: room.id)
        await refreshRecordingState()
        await refreshReactionCounts()
    }

    /// Applies a room snapshot, preserving the state the room DTO does not
    /// carry: recording state (from the recordings list) and reaction
    /// totals (from the reactions endpoint). Without this the 5 s poll
    /// would wipe both every refresh.
    private func apply(_ room: AudioRoom) {
        var room = room
        if let current = currentRoom, current.id == room.id {
            room.isRecording = current.isRecording
            room.recordingStartedAt = current.recordingStartedAt
            room.reactionCounts = current.reactionCounts
        }
        currentRoom = room
        if room.state == .ended {
            localHandRaised = false
            stopPolling()
            signalling.close()
            AudioRoomAudioSession.deactivate()
            Task { await loadClips() }
        }
    }

    private func clearLocalRoomState() {
        stopPolling()
        signalling.close()
        AudioRoomAudioSession.deactivate()
        currentRoom = nil
        clipsState = .idle
        isMuted = false
        isSpeakerOn = false
        localHandRaised = false
        myActorID = nil
        activeRecordingID = nil
    }

    /// Derives recording state from the recordings list (models C4).
    /// Failures are silent: recording state is enrichment, and a failed
    /// fetch must not look like the room itself failed.
    private func refreshRecordingState() async {
        guard let id = currentRoom?.id else { return }
        do {
            let recordings = try await repository.recordings(id)
            guard var room = currentRoom, room.id == id else { return }
            if let active = recordings.first(where: { $0.isActive }) {
                room.isRecording = true
                room.recordingStartedAt = active.startedAt
                activeRecordingID = active.id
            } else {
                room.isRecording = false
                room.recordingStartedAt = nil
                activeRecordingID = nil
            }
            currentRoom = room
        } catch {
            // Enrichment only; the room stays as it is.
        }
    }

    private func refreshReactionCounts() async {
        guard let id = currentRoom?.id else { return }
        do {
            let summary = try await repository.reactionSummary(id)
            guard var room = currentRoom, room.id == id else { return }
            room.reactionCounts = summary.totals
            currentRoom = room
        } catch {
            // Enrichment only; the poll retries.
        }
    }

    private func currentRecordingID(for roomID: AudioRoomID) async throws -> String {
        if let activeRecordingID { return activeRecordingID }
        let recordings = try await repository.recordings(roomID)
        guard let active = recordings.first(where: { $0.isActive }) else { throw APIError.invalidResponse }
        return active.id
    }

    private func startPolling(roomID: AudioRoomID) {
        stopPolling()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                await self?.refreshCurrentRoom()
                if self?.currentRoom?.state == .ended { return }
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func connectSignalling(roomID: AudioRoomID) async {
        do {
            let ticket = try await repository.signallingTicket(roomID: roomID)
            let request = try await repository.signallingRequest(roomID: roomID, ticket: ticket)
            signalling.connect(request, roomID: roomID)
        } catch {
            // The socket is a live-update optimisation, not the room itself:
            // the 5 s poll already keeps the room correct, so a missing
            // ticket is silently tolerated — it must not look like a failed
            // join in the UI.
        }
    }

    private func handleSignalling(_ event: AudioRoomSignallingClient.Event) {
        switch event {
        case .snapshot(let value):
            if let room = AudioRoomPayloadDecoder.room(value) { apply(room) }
        case .ready(let actorID, _, let roomValue):
            if !actorID.isEmpty { myActorID = actorID }
            if let roomValue, let room = AudioRoomPayloadDecoder.room(roomValue) { apply(room) }
        case .error(let message):
            errorMessage = message
        case .closed:
            // The server closes room sockets when a room ends; a refresh
            // picks up the ended state (the 5 s poll would too).
            Task { await refreshCurrentRoom() }
        }
    }
}
