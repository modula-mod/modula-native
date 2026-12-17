import SwiftUI

// MARK: - Audio rooms (P5) — room UI: speaker stage, reactions, listener
// count. All state comes from `AudioRoomStore` (server truth); the UI never
// invents rooms, speakers or listeners.
//
// Deliberately absent, because the server (PR #357) exposes neither: a
// hand-raised queue for the host to invite from, and a pending-invite banner
// for the invitee (models C8). Listeners are shown as a count only — the
// server sends no listener identities — and clips are listed, never opened
// (they carry a storage key, not a URL).
//
// This build has no media client (models C9), so rooms are a labelled
// preview of real server state: the list, room details, stage seats and
// counts are real, and no Listen in, create/start, hand-raise, mute,
// speaker or recording control is shown. Cancelling your own scheduled
// room and leaving a room stay, because those are real server state.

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
            if !store.capabilities.canBrowse && store.loadFailed {
                // A failed probe is not a disabled service.
                VStack(spacing: ModulaSpacing.sm) {
                    ModulaEmptyState(
                        title: "Audio rooms couldn’t be loaded",
                        message: store.errorMessage ?? "Something went wrong loading audio rooms.",
                        symbol: "waveform.slash"
                    )
                    Button("Try again") { Task { await store.load() } }
                        .buttonStyle(.bordered)
                }
            } else if !store.capabilities.canBrowse {
                AudioRoomsUnavailableView()
            } else {
                roomsList
            }
        }
        .navigationTitle("Audio rooms")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if store.capabilities.canJoinAudio {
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
        .modulaRefreshable { await store.load() }
    }

    private var roomsList: some View {
        List {
            if let error = store.errorMessage {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(.red)
            }
            if store.capabilities.availability == .previewOnly {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(AudioRoomCopy.previewTitle)
                            .font(.subheadline.weight(.semibold))
                        Text(AudioRoomCopy.previewMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section("Live now") {
                if store.isLoading && store.liveRooms.isEmpty {
                    ProgressView("Loading rooms…")
                } else if store.liveRooms.isEmpty {
                    Text(store.capabilities.canJoinAudio ? "No live rooms right now. Start one and invite people to listen in." : "No live rooms right now.")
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
            if store.capabilities.canJoinAudio {
                Section {
                    Text("Audio rooms are live voice conversations: a host and up to 13 speakers on stage, with unlimited listeners. Listeners raise a hand to speak and react while they listen.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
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
            message: "Live audio rooms aren’t available in this build yet. When live audio arrives, you’ll be able to host a room, invite speakers and listen in from here.",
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
                        AudioRoomStateBadge(state: room.state, isRecording: room.isRecording && app.audioRooms.capabilities.canJoinAudio)
                    }
                    Text("Hosted by \(room.host.name)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        Label("\(room.speakingCount) on stage", systemImage: "person.3.fill")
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
            } else if state == .cancelled {
                Text("CANCELLED")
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

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.accentColor.opacity(0.2))
                .frame(width: size, height: size)
            Text(party.initials)
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(.primary)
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
    /// X find 467: corrections beside their fields. Filled on blur
    /// and on submit only, never while a value is being typed, and
    /// an error never clears what was entered.
    @State private var fieldErrors: [AudioRoomCreateField: AudioRoomCreateFieldError] = [:]
    /// The summary exists only after a submit that found work left;
    /// the token moves on every such submit so the form can scroll
    /// to it again.
    @State private var showsSummary = false
    @State private var summaryToken = 0
    @FocusState private var focused: AudioRoomCreateField?

    private var store: AudioRoomStore { app.audioRooms }

    var body: some View {
        // Audit 13: a scrollable form, so the shared sheet owns the
        // sizing. .form is [.medium, .large] — the detents this sheet
        // already had — and the title, Cancel and confirm actions stay
        // in its own navigation bar.
        ModulaSheet(sizing: .form, contentScrolls: true) {
            NavigationStack {
                ScrollViewReader { proxy in
                Form {
                    if showsSummary, !fieldErrors.isEmpty {
                        Section("Before this room can start") {
                            ForEach(AudioRoomCreateField.allCases, id: \.self) { field in
                                if let fieldError = fieldErrors[field] {
                                    Button {
                                        withAnimation { proxy.scrollTo(field, anchor: .center) }
                                        if field != .starts { focused = field }
                                    } label: {
                                        Label("\(field.title): \(fieldError.message)",
                                              systemImage: "exclamationmark.circle")
                                            .multilineTextAlignment(.leading)
                                    }
                                    .accessibilityIdentifier("audioRooms.create.summary.\(field.rawValue)")
                                }
                            }
                        }
                        .id("audioRooms.create.summary")
                    }
                    Section("Room") {
                        TextField("Title", text: $title)
                            .focused($focused, equals: .title)
                            .accessibilityHint(fieldErrors[.title]?.message ?? "")
                            .accessibilityIdentifier("audioRooms.create.title")
                            .id(AudioRoomCreateField.title)
                        fieldErrorRow(.title)
                        TextField("Description (optional)", text: $description, axis: .vertical)
                            .lineLimit(3...6)
                            .focused($focused, equals: .description)
                            .accessibilityHint(fieldErrors[.description]?.message ?? "")
                            .accessibilityIdentifier("audioRooms.create.description")
                            .id(AudioRoomCreateField.description)
                        fieldErrorRow(.description)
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
                            .id(AudioRoomCreateField.starts)
                            fieldErrorRow(.starts)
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
                            .disabled(!store.capabilities.canRecord)
                        Text(store.capabilities.canRecord ? "Listeners are told when a room is being recorded. Clips are listed after the room ends." : "Recording isn’t available in this build yet.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let error {
                        Section {
                            Label(error, systemImage: "exclamationmark.circle")
                                .foregroundStyle(.red).font(.subheadline)
                        }
                    }
                    Section {
                        Text("You’re the host. Up to 13 people can speak at once; listeners are unlimited. Listeners raise a hand when they’d like to speak.")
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
                        // Never disabled for a form rule: submit is
                        // what shows the summary, instead of a grey
                        // button with no explanation.
                        .disabled(isCreating)
                        .accessibilityIdentifier("audioRooms.create.confirm")
                    }
                }
                .onChange(of: summaryToken) { _, _ in
                    withAnimation { proxy.scrollTo("audioRooms.create.summary", anchor: .top) }
                }
                .onChange(of: focused) { previous, _ in
                    // Blur is the moment a field is checked; typing
                    // in it never is.
                    if let previous { validate(previous) }
                }
                .onChange(of: schedule) { _, isScheduled in
                    if !isScheduled { fieldErrors[.starts] = nil }
                }
                }
            }
        }
        .modulaSheetStyle()
    }

    /// The correction beside its field: icon and words, never
    /// colour alone, with room to wrap at large Dynamic Type.
    @ViewBuilder
    private func fieldErrorRow(_ field: AudioRoomCreateField) -> some View {
        if let fieldError = fieldErrors[field] {
            Label(fieldError.message, systemImage: "exclamationmark.circle")
                .font(.footnote)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("audioRooms.create.error.\(field.rawValue)")
        }
    }

    private func validate(_ field: AudioRoomCreateField) {
        let found = AudioRoomCreateValidation.error(
            for: field, title: title, description: description,
            schedule: schedule, startsAt: startsAt)
        let previous = fieldErrors[field]
        fieldErrors[field] = found
        // Announced once, when it first appears or changes; the row
        // itself stays readable beside the field afterwards.
        if let found, found != previous {
            AccessibilityNotification.Announcement("\(field.title): \(found.message)").post()
        }
    }

    private func create() async {
        let remaining = AudioRoomCreateValidation.errors(
            title: title, description: description,
            schedule: schedule, startsAt: startsAt)
        fieldErrors = Dictionary(uniqueKeysWithValues: remaining.map { ($0.field, $0) })
        guard remaining.isEmpty else {
            showsSummary = true
            summaryToken += 1
            AccessibilityNotification.Announcement(
                remaining.count == 1 ? "One thing to fix before this room can start."
                                     : "\(remaining.count) things to fix before this room can start.").post()
            return
        }
        showsSummary = false
        isCreating = true
        error = nil
        defer { isCreating = false }
        do {
            // Exactly what was entered: over-long text is a field
            // error above now, never a silent truncation. The
            // server remains authoritative either way.
            let room = try await store.create(
                title: title,
                description: description.isEmpty ? nil : description,
                scheduledAt: schedule ? startsAt : nil,
                recordingEnabled: record && store.capabilities.canRecord
            )
            onCreated(room)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: Room detail — stage, reactions, listener count

struct AudioRoomDetailView: View {
    @Environment(AppEnvironment.self) private var app
    let roomID: AudioRoomID

    @State private var showsEndConfirmation = false

    private var store: AudioRoomStore { app.audioRooms }

    /// The room I am in (live) takes priority over the preview.
    private var room: AudioRoom? {
        if let current = store.currentRoom, current.id == roomID { return current }
        // Never show another room's preview under this room's route.
        return store.previewRoom?.id == roomID ? store.previewRoom : nil
    }

    private var inRoom: Bool { store.currentRoom?.id == roomID }

    var body: some View {
        Group {
            if let room {
                roomView(room)
            } else if store.isJoining {
                ProgressView("Joining room…")
            } else if store.isLoading {
                ProgressView("Loading room…")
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
            // Always, even for the room I am in: current state never
            // bypasses the capabilities probe.
            await store.loadPreview(roomID: roomID)
        }
        .onDisappear {
            store.clearPreview()
        }
        .modulaRefreshable {
            if inRoom { await store.refreshCurrentRoom() }
            else { await store.loadPreview(roomID: roomID) }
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
                if room.state == .ended || room.state == .cancelled {
                    endedView(room)
                } else if !inRoom || !store.capabilities.canJoinAudio {
                    // Preview covers a room I am somehow already in as well:
                    // without media there are no in-room audio controls to
                    // show, only the real state and a way to leave.
                    previewView(room)
                } else {
                    stageView(room)
                    listenersView(room)
                    reactionsView(room)
                    controlsView(room)
                }
            }
            .padding(ModulaSpacing.md)
        }
        .modulaSoftScrollEdge()
        .confirmationDialog("End this room?", isPresented: $showsEndConfirmation, titleVisibility: .visible) {
            Button("End room", role: .destructive) { Task { await store.endRoom(roomID: room.id) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Ending the room removes everyone. Leaving as host would end it too, so there is no plain Leave for the host of a live room.")
        }
    }

    // MARK: Header

    private func header(_ room: AudioRoom) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            HStack(spacing: 8) {
                AudioRoomStateBadge(state: room.state, isRecording: room.isRecording && store.capabilities.canJoinAudio)
                if room.isRecording && store.capabilities.canJoinAudio {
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
                Text(store.capabilities.canJoinAudio
                    ? "This room is being recorded. By staying, you agree your voice may be recorded and replayed."
                    : "The server marks this room as recording. Live audio and recording aren’t available in this build, so nothing is played or captured here.")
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
            if store.capabilities.availability == .previewOnly {
                VStack(alignment: .leading, spacing: 4) {
                    Text(AudioRoomCopy.previewTitle)
                        .font(.subheadline.weight(.semibold))
                    Text(AudioRoomCopy.previewMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Text(room.state == .live ? "On stage now" : "On stage")
                .font(.headline)
            stageTiles(room)
            // A joined participant (the server's viewerRole, including
            // someone who joined from another client) gets the honest
            // way out; navigation only follows server success, so a
            // failed leave/cancel stays here with its error.
            if room.state == .scheduled, room.myRole == .host, store.capabilities.canJoinAudio {
                Button {
                    Task { await store.startScheduledRoom(roomID: room.id) }
                } label: {
                    Label("Start now", systemImage: "play.fill")
                }
                .buttonStyle(.modulaPrimaryWide)
                .disabled(store.isJoining)
            }
            if room.state == .live, store.capabilities.canJoinAudio, !inRoom {
                Button {
                    Task { await store.join(roomID: room.id) }
                } label: {
                    Label("Listen in", systemImage: "ear")
                }
                .buttonStyle(.modulaPrimaryWide)
                .disabled(store.isJoining)
                .accessibilityIdentifier("audioRoom.join")
            }
            switch room.exitAction {
            case .leave:
                Button("Leave") {
                    Task {
                        if await store.leave(roomID: room.id) {
                            app.navigation.open(.audioRooms(.list))
                        }
                    }
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
                .disabled(store.isWorking)
            case .end:
                Button("End room") { showsEndConfirmation = true }
                    .buttonStyle(.bordered)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity)
                    .disabled(store.isWorking)
            case .cancel:
                Button("Cancel room") {
                    Task {
                        if await store.cancelScheduledRoom(roomID: room.id) {
                            app.navigation.open(.audioRooms(.list))
                        }
                    }
                }
                .buttonStyle(.bordered)
                .foregroundStyle(.red)
                .disabled(store.isWorking)
            case nil:
                if inRoom {
                    // Local state without a server participant row:
                    // closing it locally is all that can be claimed.
                    Button("Close") {
                        store.dismissRoom()
                        app.navigation.open(.audioRooms(.list))
                    }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                } else if room.state == .scheduled {
                    Text(store.capabilities.canJoinAudio ? "This room hasn’t started yet. Come back when it’s live." : "This room hasn’t started yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            if room.state == .scheduled, room.isParticipant, room.myRole != .host {
                Text("This room hasn’t started yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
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
                Text("The stage is full — all 13 seats are taken.")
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
                    isMe: participant.party.id == store.myActorID,
                    canManage: store.capabilities.canJoinAudio && store.canManage && participant.party.id != room.host.id && participant.party.id != store.myActorID,
                    canPromote: store.capabilities.canJoinAudio && store.myRole == .host && participant.role != .host && participant.party.id != store.myActorID,
                    showsMuteState: store.capabilities.canJoinAudio,
                    onMute: { Task { await store.muteSpeaker(actorID: participant.party.id, muted: !participant.isMuted) } },
                    onRemove: { Task { await store.removeSpeaker(actorID: participant.party.id) } },
                    onToggleCoHost: {
                        Task {
                            await store.setRole(
                                actorID: participant.party.id,
                                role: participant.role == .coHost ? .speaker : .coHost
                            )
                        }
                    }
                )
            }
        }
    }

    // MARK: Listeners

    /// The server sends only a listener count, never listener identities
    /// (models C2), so this is a count — never a faked list of names.
    private func listenersView(_ room: AudioRoom) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Listeners")
                .font(.headline)
            if room.listenerCount == 0 {
                Text("No listeners yet — share the room to bring people in.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Label(listenerLabel(room), systemImage: "ear")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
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
                if room.myRole?.canSpeak == true {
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
                    .buttonStyle(.modulaPrimaryWide)
                    .disabled(room.speakersFull && !store.handRaised)
                    .accessibilityIdentifier("audioRoom.handRaise.large")
                }
            }
            if room.myRole == .host && store.capabilities.canRecord && room.recordingEnabled {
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
                if room.exitAction == .leave {
                    Button("Leave") {
                        Task {
                            if await store.leave(roomID: room.id) {
                                app.navigation.open(.audioRooms(.list))
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: Ended

    private func endedView(_ room: AudioRoom) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            if store.capabilities.availability == .previewOnly {
                VStack(alignment: .leading, spacing: 4) {
                    Text(AudioRoomCopy.previewTitle)
                        .font(.subheadline.weight(.semibold))
                    Text(AudioRoomCopy.previewMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Text(room.state == .cancelled ? "This room was cancelled." : "This room has ended.")
                .font(.subheadline.weight(.semibold))
            // "No clips" and "wasn't recorded" are claims about the
            // server's answer for this room, so they wait for it.
            switch store.clipsState.forRoom(room.id) {
            case .idle, .loading:
                ProgressView("Loading recording…")
            case .failed(_, _, let message):
                Text("The recording couldn’t be loaded. \(message)")
                    .font(.subheadline)
                    .foregroundStyle(.red)
                Button("Try again") { Task { await store.loadClips(roomID: room.id) } }
                    .buttonStyle(.bordered)
            case .loaded(_, _, let clips):
                if clips.isEmpty {
                    Text(room.recordingEnabled
                        ? "No clips were saved from this room."
                        : "This room wasn’t recorded.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Recording")
                        .font(.headline)
                    Text("Clips can’t be played in this build yet — they are listed as the server reports them.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    ForEach(clips) { clip in
                        HStack {
                            Image(systemName: clip.isReady ? "waveform" : "clock")
                                .foregroundStyle(clip.isReady ? .primary : .secondary)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(clip.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text(clip.isReady ? clip.durationLabel : "\(clip.durationLabel) · Preparing")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
            Button("Back to audio rooms") {
                store.dismissRoom()
                app.navigation.open(.audioRooms(.list))
            }
            .buttonStyle(.modulaPrimaryWide)
        }
        .task { await store.loadClips(roomID: room.id) }
    }
}

// MARK: Speaker tile

struct AudioRoomSpeakerTile: View {
    let participant: AudioRoomParticipant
    var isMe = false
    var canManage = false
    /// Host-only: promote a speaker to co-host, or demote a co-host back to
    /// speaker. The server only lets the host change co-host roles.
    var canPromote = false
    /// Host-mute flags are only shown when sound exists; in preview a
    /// "Muted" label would imply a microphone this build does not have.
    var showsMuteState = true
    var onMute: () -> Void = {}
    var onRemove: () -> Void = {}
    var onToggleCoHost: () -> Void = {}

    var body: some View {
        VStack(spacing: 6) {
            AudioRoomAvatar(party: participant.party, size: 56)
            Text(isMe ? "You" : participant.party.name)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            Text(participant.role.label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            if showsMuteState && participant.isMuted {
                Label("Muted", systemImage: "mic.slash.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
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
            if canPromote {
                Button(participant.role == .coHost ? "Make speaker" : "Make co-host", action: onToggleCoHost)
                    .font(.caption2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }
}
