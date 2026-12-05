import Foundation
import Observation

/// Owns audio-room list + in-room state. The server is the source of truth:
/// the store polls the room every 5 s while inside it and applies signalling
/// snapshots when they arrive (assumption A4), so the UI stays correct even
/// before the room socket lands. Nothing here is faked — an empty list means
/// no rooms, a disabled capability means the service is not live yet.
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
    private(set) var clips: [AudioRoomClip] = []
    private(set) var isLoading = false
    private(set) var isJoining = false
    private(set) var isWorking = false
    private(set) var errorMessage: String?
    /// My mic state in this room (server-enforced via `room.mute`).
    private(set) var isMuted = false
    private(set) var isSpeakerOn = false

    init(client: GreenfieldClient) {
        repository = AudioRoomRepository(client: client)
        signalling.onEvent = { [weak self] event in
            Task { @MainActor in self?.handleSignalling(event) }
        }
    }

    var isInRoom: Bool { currentRoom != nil && currentRoom?.state == .live }
    var myRole: AudioRoomRole { currentRoom?.myRole ?? .listener }
    var myActorID: String? { currentRoom?.myActorID }
    var canManage: Bool { myRole.canManage }
    var handRaised: Bool {
        guard let room = currentRoom else { return false }
        // The server is the source of truth; the local flag only bridges the
        // gap until the next poll/snapshot.
        if let myActorID, room.handRaised.contains(where: { $0.id == myActorID }) { return true }
        return localHandRaised
    }

    /// Local hand-raise bridge (see `handRaised`). Cleared on every snapshot.
    private var localHandRaised = false

    // MARK: - Discovery

    func load() async {
        isLoading = true
        errorMessage = nil
        do {
            capabilities = try await repository.capabilities()
            guard capabilities.canUse else {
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
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func refreshCurrentRoom() async {
        guard let id = currentRoom?.id else { return }
        do {
            let room = try await repository.room(id)
            apply(room)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Loads a room for preview without joining it.
    func loadPreview(roomID: AudioRoomID) async {
        do {
            previewRoom = try await repository.room(roomID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearPreview() {
        previewRoom = nil
    }

    // MARK: - Create / join / leave / end

    /// Creates a room and, when it is live now, enters it. Returns the room
    /// so the caller can navigate to it (scheduled rooms open in detail).
    @discardableResult
    func create(title: String, description: String?, scheduledStartAt: Date?, record: Bool) async throws -> AudioRoom {
        let room = try await repository.create(
            title: title, description: description, scheduledStartAt: scheduledStartAt, record: record
        )
        if room.state.isLive {
            await enter(room)
        } else {
            scheduledRooms.insert(room, at: 0)
        }
        return room
    }

    func join(roomID: AudioRoomID) async {
        isJoining = true
        errorMessage = nil
        defer { isJoining = false }
        do {
            let room = try await repository.join(roomID)
            await enter(room)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Starts a scheduled room now (host only) and enters it.
    func startScheduledRoom(roomID: AudioRoomID) async {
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

    func leave() async {
        guard let room = currentRoom else { return }
        let id = room.id
        stopPolling()
        signalling.close()
        AudioRoomAudioSession.deactivate()
        currentRoom = nil
        clips = []
        isMuted = false
        isSpeakerOn = false
        localHandRaised = false
        do {
            try await repository.leave(id)
        } catch {
            errorMessage = error.localizedDescription
        }
        await load()
    }

    /// Ends the room for everyone (host only). The ended room stays on
    /// screen with its clips until the user dismisses it.
    func endRoom() async {
        guard let room = currentRoom else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await repository.end(room.id)
            stopPolling()
            signalling.close()
            AudioRoomAudioSession.deactivate()
            let ended = try await repository.room(room.id)
            apply(ended)
            clips = try await repository.clips(room.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Dismisses the ended-room summary.
    func dismissRoom() {
        currentRoom = nil
        clips = []
        localHandRaised = false
    }

    // MARK: - Hand raise / invites

    func raiseHand() async {
        guard let room = currentRoom else { return }
        localHandRaised = true
        signalling.sendHandRaise(true)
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
        signalling.sendHandRaise(false)
        do {
            apply(try await repository.lowerHand(room.id))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func inviteToSpeak(actorID: String) async {
        guard let room = currentRoom else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            apply(try await repository.inviteToSpeak(room.id, actorID: actorID))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func respondToInvite(accept: Bool) async {
        guard let room = currentRoom else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            apply(try await repository.respondToInvite(room.id, accept: accept))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Speakers / mic / recording

    func muteSpeaker(actorID: String, muted: Bool) async {
        guard let room = currentRoom else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            apply(try await repository.setSpeakerMuted(room.id, actorID: actorID, muted: muted))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeSpeaker(actorID: String) async {
        guard let room = currentRoom else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            apply(try await repository.removeSpeaker(room.id, actorID: actorID))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// My own mic. Tells the server to stop forwarding me (`room.mute`) —
    /// muting is enforced room-side, not by cutting local audio (assumption A5).
    func toggleMute() {
        isMuted.toggle()
        signalling.sendMute(isMuted)
    }

    func toggleSpeaker() {
        isSpeakerOn.toggle()
        try? AudioRoomAudioSession.setSpeaker(isSpeakerOn)
    }

    func toggleRecording() async {
        guard let room = currentRoom else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            apply(try await repository.setRecording(room.id, recording: !room.isRecording))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Reactions

    /// Optimistic local count; the next poll/snapshot corrects it.
    func sendReaction(_ kind: AudioRoomReactionKind) {
        guard var room = currentRoom else { return }
        room.reactionCounts[kind, default: 0] += 1
        currentRoom = room
        signalling.sendReaction(kind)
        let id = room.id
        Task {
            try? await repository.sendReaction(id, kind: kind)
        }
    }

    func loadClips() async {
        guard let room = currentRoom else { return }
        do {
            clips = try await repository.clips(room.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Private

    private func enter(_ room: AudioRoom) async {
        currentRoom = room
        localHandRaised = false
        do {
            try AudioRoomAudioSession.activate()
        } catch {
            errorMessage = error.localizedDescription
        }
        isMuted = false
        isSpeakerOn = false
        startPolling(roomID: room.id)
        await connectSignalling(roomID: room.id)
    }

    private func apply(_ room: AudioRoom) {
        currentRoom = room
        localHandRaised = false
        if room.state == .ended {
            stopPolling()
            signalling.close()
            AudioRoomAudioSession.deactivate()
            Task { await loadClips() }
        }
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
            signalling.connect(request)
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
        case .ended:
            Task { await refreshCurrentRoom() }
        case .error(let message):
            errorMessage = message
        case .closed:
            break
        }
    }
}
