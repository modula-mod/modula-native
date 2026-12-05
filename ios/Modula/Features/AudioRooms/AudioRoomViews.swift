import SwiftUI

// MARK: - Audio rooms (P5) — room UI: speaker list, hand-raise, reactions,
// listener view. All state comes from `AudioRoomStore` (server truth); the
// UI never invents rooms, speakers or listeners.

// MARK: Route

struct AudioRoomsRouteView: View {
    let route: AudioRoomsRoute

    var body: some View {
        switch route {
        case .list:
            AudioRoomsListView()
        case .room(let id):
            AudioRoomDetailView(roomID: id)
        }
    }
}

// MARK: List — live now + scheduled

struct AudioRoomsListView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var showsCreate = false

    private var store: AudioRoomStore { app.audioRooms }

    var body: some View {
        Group {
            if !store.capabilities.canUse {
                AudioRoomsUnavailableView()
            } else {
                roomsList
            }
        }
        .navigationTitle("Audio rooms")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if store.capabilities.canUse {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showsCreate = true
                    } label: {
                        Label("Start a room", systemImage: "plus")
                    }
                    .accessibilityIdentifier("audioRooms.create")
                }
            }
        }
        .sheet(isPresented: $showsCreate) {
            AudioRoomCreateSheet { room in
                showsCreate = false
                if room.state.isLive {
                    app.navigation.push(.audioRooms(.room(room.id)))
                }
            }
        }
        .task { await store.load() }
        .refreshable { await store.load() }
    }

    private var roomsList: some View {
        List {
            if let error = store.errorMessage {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(.red)
            }
            Section("Live now") {
                if store.isLoading && store.liveRooms.isEmpty {
                    ProgressView("Loading rooms…")
                } else if store.liveRooms.isEmpty {
                    Text("No live rooms right now. Start one and invite people to listen in.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.liveRooms) { room in
                        AudioRoomRow(room: room)
                    }
                }
            }
            Section("Scheduled") {
                if store.scheduledRooms.isEmpty {
                    Text("Nothing scheduled yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.scheduledRooms) { room in
                        AudioRoomRow(room: room)
                    }
                }
            }
            Section {
                Text("Audio rooms are live voice conversations: a host and up to 13 speakers on stage, with unlimited listeners. Listeners raise a hand to speak and react while they listen.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .modulaSoftScrollEdge()
    }
}

/// Shown when the server says rooms are not enabled (or the service is not
/// built yet): an honest empty state, never a fake room list.
struct AudioRoomsUnavailableView: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        ModulaEmptyState(
            title: "Audio rooms aren’t available yet",
            message: "Live audio rooms are still being built on the server. When they arrive, you’ll be able to host a room, invite speakers and listen in from here.",
            symbol: "waveform"
        )
        .task { await app.audioRooms.load() }
    }
}

struct AudioRoomRow: View {
    @Environment(AppEnvironment.self) private var app
    let room: AudioRoom

    var body: some View {
        Button {
            app.navigation.push(.audioRooms(.room(room.id)))
        } label: {
            HStack(spacing: ModulaSpacing.sm) {
                AudioRoomAvatar(party: room.host, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(room.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        AudioRoomStateBadge(state: room.state, isRecording: room.isRecording)
                    }
                    Text("Hosted by \(room.host.name)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        Label("\(room.speakingCount) speaking", systemImage: "mic.fill")
                        Label(listenerLabel, systemImage: "ear")
                        if let starts = room.scheduledStartAt, room.state == .scheduled {
                            Label(starts.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("audioRoom.row.\(room.id)")
    }

    private var listenerLabel: String {
        room.listenerCount == 1 ? "1 listener" : "\(room.listenerCount) listeners"
    }
}

struct AudioRoomStateBadge: View {
    let state: AudioRoomState
    var isRecording = false

    var body: some View {
        HStack(spacing: 4) {
            if state.isLive {
                Text("LIVE")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.red, in: Capsule())
                if isRecording {
                    Image(systemName: "record.circle.fill")
                        .foregroundStyle(.red)
                        .font(.caption)
                        .accessibilityLabel("Recording")
                }
            } else if state == .scheduled {
                Text("SCHEDULED")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.2), in: Capsule())
            } else {
                Text("ENDED")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.2), in: Capsule())
            }
        }
    }
}

struct AudioRoomAvatar: View {
    let party: CallParty
    var size: CGFloat = 44
    var isSpeaking = false

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.accentColor.opacity(0.2))
                .frame(width: size, height: size)
            Text(party.initials)
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(.primary)
        }
        .overlay {
            if isSpeaking {
                Circle()
                    .stroke(Color.green, lineWidth: 3)
                    .frame(width: size + 4, height: size + 4)
            }
        }
        .accessibilityLabel(party.name)
    }
}

// MARK: Create / schedule

struct AudioRoomCreateSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    var onCreated: (AudioRoom) -> Void

    @State private var title = ""
    @State private var description = ""
    @State private var schedule = false
    @State private var startsAt = Date().addingTimeInterval(3600)
    @State private var record = false
    @State private var isCreating = false
    @State private var error: String?

    private var store: AudioRoomStore { app.audioRooms }

    var body: some View {
        NavigationStack {
            Form {
                Section("Room") {
                    TextField("Title", text: $title)
                        .accessibilityIdentifier("audioRooms.create.title")
                    TextField("Description (optional)", text: $description, axis: .vertical)
                        .lineLimit(3...)
                }
                Section("When") {
                    Toggle("Schedule for later", isOn: $schedule)
                        .disabled(!store.capabilities.schedulingEnabled)
                    if schedule {
                        DatePicker(
                            "Starts",
                            selection: $startsAt,
                            in: Date()...,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                    } else {
                        Text("Goes live as soon as you create it.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if !store.capabilities.schedulingEnabled {
                        Text("Scheduling isn’t enabled on the server yet — rooms start straight away.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Recording") {
                    Toggle("Record this room", isOn: $record)
                        .disabled(!store.capabilities.recordingEnabled)
                    Text("Listeners are told when a room is being recorded. Clips can be replayed afterwards.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let error {
                    Section {
                        Text(error).foregroundStyle(.red).font(.subheadline)
                    }
                }
                Section {
                    Text("You’re the host. Up to 13 people can speak at once; listeners are unlimited. Listeners raise a hand and you invite them to speak.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Start an audio room")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(schedule ? "Schedule room" : "Start room") {
                        Task { await create() }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || isCreating)
                    .accessibilityIdentifier("audioRooms.create.confirm")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .modulaSheetStyle()
    }

    private func create() async {
        isCreating = true
        error = nil
        defer { isCreating = false }
        do {
            let room = try await store.create(
                title: String(title.prefix(AudioRoomLimits.maxTitleLength)),
                description: description.isEmpty ? nil : String(description.prefix(AudioRoomLimits.maxDescriptionLength)),
                scheduledStartAt: schedule ? startsAt : nil,
                record: record && store.capabilities.recordingEnabled
            )
            onCreated(room)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: Room detail — stage, hand-raise, reactions, listener view

struct AudioRoomDetailView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.openURL) private var openURL
    let roomID: AudioRoomID

    @State private var showsEndConfirmation = false

    private var store: AudioRoomStore { app.audioRooms }

    /// The room I am in (live) takes priority over the preview.
    private var room: AudioRoom? {
        if let current = store.currentRoom, current.id == roomID { return current }
        return store.previewRoom
    }

    private var inRoom: Bool { store.currentRoom?.id == roomID }

    var body: some View {
        Group {
            if let room {
                roomView(room)
            } else if store.isJoining {
                ProgressView("Joining room…")
            } else {
                ModulaEmptyState(
                    title: "Room unavailable",
                    message: store.errorMessage ?? "This room couldn’t be loaded. It may have ended or been removed.",
                    symbol: "waveform.slash"
                )
            }
        }
        .navigationTitle(room?.title ?? "Audio room")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if store.currentRoom?.id != roomID {
                await store.loadPreview(roomID: roomID)
            }
        }
        .onDisappear {
            store.clearPreview()
        }
        .refreshable {
            await store.refreshCurrentRoom()
        }
    }

    @ViewBuilder
    private func roomView(_ room: AudioRoom) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                header(room)
                if let error = store.errorMessage {
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                }
                if room.state == .ended {
                    endedView(room)
                } else if !inRoom {
                    previewView(room)
                } else {
                    if room.myInvitePending {
                        inviteBanner(room)
                    }
                    stageView(room)
                    handRaiseView(room)
                    listenersView(room)
                    reactionsView(room)
                    controlsView(room)
                }
            }
            .padding(ModulaSpacing.md)
        }
        .modulaSoftScrollEdge()
    }

    // MARK: Header

    private func header(_ room: AudioRoom) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            HStack(spacing: 8) {
                AudioRoomStateBadge(state: room.state, isRecording: room.isRecording)
                if room.isRecording {
                    Label("Recording", systemImage: "record.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                }
                Spacer(minLength: 0)
                Label(listenerLabel(room), systemImage: "ear")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(room.title)
                .font(.title3.weight(.bold))
            if let description = room.description, !description.isEmpty {
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text("Hosted by \(room.host.name)")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let starts = room.scheduledStartAt, room.state == .scheduled {
                Label("Starts \(starts.formatted(date: .abbreviated, time: .shortened))", systemImage: "calendar")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if room.isRecording {
                Text("This room is being recorded. By staying, you agree your voice may be recorded and replayed.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func listenerLabel(_ room: AudioRoom) -> String {
        room.listenerCount == 1 ? "1 listener" : "\(room.listenerCount) listeners"
    }

    // MARK: Preview (not joined yet)

    private func previewView(_ room: AudioRoom) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("On stage now")
                .font(.headline)
            stageTiles(room)
            if room.state == .live {
                Button {
                    Task { await store.join(roomID: room.id) }
                } label: {
                    Label("Listen in", systemImage: "ear")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isJoining)
                .accessibilityIdentifier("audioRoom.join")
            } else if room.state == .scheduled {
                if room.myRole == .host {
                    Button {
                        Task { await store.startScheduledRoom(roomID: room.id) }
                    } label: {
                        Label("Start now", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isJoining)
                } else {
                    Text("This room hasn’t started yet. Come back when it’s live.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Invite banner

    private func inviteBanner(_ room: AudioRoom) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Text("You’re invited to speak")
                .font(.subheadline.weight(.semibold))
            Text("The host invited you on stage. Accept to unmute and join the speakers.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: ModulaSpacing.sm) {
                Button("Accept") { Task { await store.respondToInvite(accept: true) } }
                    .buttonStyle(.borderedProminent)
                Button("Decline") { Task { await store.respondToInvite(accept: false) } }
                    .buttonStyle(.bordered)
            }
        }
        .padding(ModulaSpacing.sm)
        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: Stage (speakers)

    private func stageView(_ room: AudioRoom) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack {
                Text("On stage")
                    .font(.headline)
                Text("\(room.speakingCount) of \(AudioRoomLimits.maxSpeakers)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            stageTiles(room)
            if room.speakersFull {
                Text("The stage is full — 13 people are speaking.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func stageTiles(_ room: AudioRoom) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: ModulaSpacing.sm), count: 3), spacing: ModulaSpacing.sm) {
            ForEach(room.stage) { participant in
                AudioRoomSpeakerTile(
                    participant: participant,
                    isMe: participant.party.id == room.myActorID,
                    canManage: store.canManage && participant.party.id != room.host.id && participant.party.id != room.myActorID,
                    onMute: { Task { await store.muteSpeaker(actorID: participant.party.id, muted: !participant.isMuted) } },
                    onRemove: { Task { await store.removeSpeaker(actorID: participant.party.id) } }
                )
            }
        }
    }

    // MARK: Hand raise

    private func handRaiseView(_ room: AudioRoom) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack {
                Text("Hands raised")
                    .font(.headline)
                Text("\(room.handRaised.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if room.myRole == .listener {
                    Button(store.handRaised ? "Lower hand" : "Raise hand") {
                        Task {
                            if store.handRaised { await store.lowerHand() } else { await store.raiseHand() }
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(room.speakersFull && !store.handRaised)
                    .accessibilityIdentifier("audioRoom.handRaise")
                }
            }
            if room.handRaised.isEmpty {
                Text("No hands raised. Listeners raise a hand when they’d like to speak.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(room.handRaised, id: \.id) { party in
                    HStack(spacing: ModulaSpacing.sm) {
                        AudioRoomAvatar(party: party, size: 32)
                        Text(party.name)
                            .font(.subheadline)
                        Spacer(minLength: 0)
                        if store.canManage {
                            Button("Invite to speak") {
                                Task { await store.inviteToSpeak(actorID: party.id) }
                            }
                            .buttonStyle(.bordered)
                            .disabled(room.speakersFull)
                        }
                    }
                }
            }
        }
    }

    // MARK: Listeners

    private func listenersView(_ room: AudioRoom) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Listeners")
                .font(.headline)
            if room.listeners.isEmpty && room.listenerCount == 0 {
                Text("No listeners yet — share the room to bring people in.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(room.listeners.prefix(8)) { listener in
                    HStack(spacing: ModulaSpacing.sm) {
                        AudioRoomAvatar(party: listener.party, size: 32)
                        Text(listener.party.name)
                            .font(.subheadline)
                        Spacer(minLength: 0)
                        if listener.handRaised {
                            Label("Hand raised", systemImage: "hand.raised.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                let remaining = room.listenerCount - room.listeners.prefix(8).count
                if remaining > 0 {
                    Text("and \(remaining) more listeners")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Reactions

    private func reactionsView(_ room: AudioRoom) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Reactions")
                .font(.headline)
            HStack(spacing: ModulaSpacing.sm) {
                ForEach(AudioRoomReactionKind.allCases, id: \.self) { kind in
                    Button {
                        store.sendReaction(kind)
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: kind.symbol)
                                .font(.title3)
                            Text("\(room.reactionCounts[kind] ?? 0)")
                                .font(.caption.monospacedDigit())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(kind.label), \(room.reactionCounts[kind] ?? 0)")
                }
            }
        }
    }

    // MARK: Controls

    private func controlsView(_ room: AudioRoom) -> some View {
        VStack(spacing: ModulaSpacing.sm) {
            HStack(spacing: ModulaSpacing.sm) {
                if room.myRole.canSpeak {
                    Button {
                        store.toggleMute()
                    } label: {
                        Label(store.isMuted ? "Unmute" : "Mute", systemImage: store.isMuted ? "mic.slash.fill" : "mic.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("audioRoom.mute")
                    Button {
                        store.toggleSpeaker()
                    } label: {
                        Label("Speaker", systemImage: store.isSpeakerOn ? "speaker.wave.3.fill" : "speaker.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button(store.handRaised ? "Lower hand" : "Raise hand") {
                        Task {
                            if store.handRaised { await store.lowerHand() } else { await store.raiseHand() }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
                    .disabled(room.speakersFull && !store.handRaised)
                    .accessibilityIdentifier("audioRoom.handRaise.large")
                }
            }
            if room.myRole == .host && store.capabilities.recordingEnabled {
                Button(room.isRecording ? "Stop recording" : "Start recording") {
                    Task { await store.toggleRecording() }
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
                .disabled(store.isWorking)
            }
            HStack(spacing: ModulaSpacing.sm) {
                if room.myRole == .host {
                    Button("End room") { showsEndConfirmation = true }
                        .buttonStyle(.bordered)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity)
                }
                Button("Leave") {
                    Task {
                        await store.leave()
                        app.navigation.open(.audioRooms(.list))
                    }
                }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
            }
        }
        .confirmationDialog("End this room?", isPresented: $showsEndConfirmation, titleVisibility: .visible) {
            Button("End room", role: .destructive) { Task { await store.endRoom() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Ending the room removes everyone. The recording, if any, is kept as clips.")
        }
    }

    // MARK: Ended

    private func endedView(_ room: AudioRoom) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("This room has ended.")
                .font(.subheadline.weight(.semibold))
            if room.isRecording || !store.clips.isEmpty {
                Text("Recording")
                    .font(.headline)
                if store.clips.isEmpty {
                    Text("The recording is being prepared. Check back shortly.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.clips) { clip in
                        Button {
                            if let url = clip.url { openURL(url) }
                        } label: {
                            HStack {
                                Image(systemName: "play.circle.fill")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(clip.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(clip.durationLabel)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(clip.url == nil)
                    }
                }
            } else {
                Text("This room wasn’t recorded, so there’s nothing to replay.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Button("Back to audio rooms") {
                store.dismissRoom()
                app.navigation.open(.audioRooms(.list))
            }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity)
        }
        .task { await store.loadClips() }
    }
}

// MARK: Speaker tile

struct AudioRoomSpeakerTile: View {
    let participant: AudioRoomParticipant
    var isMe = false
    var canManage = false
    var onMute: () -> Void = {}
    var onRemove: () -> Void = {}

    var body: some View {
        VStack(spacing: 6) {
            AudioRoomAvatar(party: participant.party, size: 56, isSpeaking: participant.isSpeaking)
            Text(isMe ? "You" : participant.party.name)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            Text(participant.role.label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            if participant.isMuted {
                Label("Muted", systemImage: "mic.slash.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else if participant.isSpeaking {
                Label("Speaking", systemImage: "waveform")
                    .font(.caption2)
                    .foregroundStyle(.green)
            }
            if canManage {
                HStack(spacing: 8) {
                    Button(participant.isMuted ? "Unmute" : "Mute", action: onMute)
                        .font(.caption2)
                    Button("Remove", action: onRemove)
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }
}
