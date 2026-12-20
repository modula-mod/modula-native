import LiveKit
import SwiftUI

// MARK: - P1 LIVE broadcaster (host)
//
// Setup -> live -> summary. The setup preview still uses the local
// AVFoundation camera (LiveCameraModel); once live, the picture is the
// host's own LiveKit publish (LiveRoomEngine.localVideoTrack), so what the
// host sees is what viewers see.
//
// Eligibility is enforced server-side (minimum age and follower
// threshold as reported by the capability probe, one live per host, rate
// limits — DESIGN.md §3). The client captures the self-declared birthdate
// once, checks the server-stated minimum age locally before calling the
// API, and maps the server's rejection codes onto plain copy (LiveError).

struct LiveBroadcasterView: View {
    let client: GreenfieldClient
    /// Capabilities from the server probe that admitted this flow
    /// (LiveHostFlow); its eligibility numbers are the ones shown and
    /// pre-checked here.
    let capabilities: LiveCapabilities
    var onDone: () -> Void

    @State private var phase: Phase = .setup
    @State private var title = ""
    @State private var chatMode: LiveChatMode = .open
    @State private var engine = LiveRoomEngine()
    @State private var repository: LiveRepository
    @State private var stream: LiveStream?
    @State private var errorMessage: String?
    @State private var isStarting = false
    @State private var birthdate = Calendar.current.date(byAdding: .year, value: -25, to: Date()) ?? Date()
    @State private var birthdateConfirmed: Bool = UserDefaults.standard.bool(forKey: LiveBirthdateDefaults.confirmedKey)
    @State private var stats = LiveSessionStats()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Phase { case setup, live, summary }

    init(client: GreenfieldClient, capabilities: LiveCapabilities, onDone: @escaping () -> Void) {
        self.client = client
        self.capabilities = capabilities
        self.onDone = onDone
        _repository = State(initialValue: LiveRepository(client: client))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch phase {
            case .setup:
                LiveBroadcasterSetupView(
                    capabilities: capabilities,
                    title: $title,
                    chatMode: $chatMode,
                    birthdate: $birthdate,
                    birthdateConfirmed: $birthdateConfirmed,
                    errorMessage: errorMessage,
                    isStarting: isStarting,
                    onCancel: onDone,
                    onStart: startLive
                )
            case .live:
                if let stream {
                    LiveBroadcasterRoomView(
                        stream: stream,
                        engine: engine,
                        repository: repository,
                        stats: $stats,
                        onEnd: endLive
                    )
                }
            case .summary:
                LiveSummaryView(title: title, stats: stats, onDone: onDone)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private func startLive() async {
        guard !isStarting else { return }
        isStarting = true
        errorMessage = nil
        defer { isStarting = false }
        var created: LiveStream?
        do {
            // The server-stated minimum age is checked locally first so
            // a too-young host gets the answer without a round-trip; the
            // server still enforces it.
            let confirmedBirthdate: Date?
            if birthdateConfirmed, let stored = LiveBirthdateDefaults.storedDate() {
                confirmedBirthdate = stored
            } else {
                guard LiveBirthdateDefaults.isAdult(birthdate, minAge: capabilities.minAge) else {
                    errorMessage = "You must be \(capabilities.minAge) or over to go live."
                    return
                }
                LiveBirthdateDefaults.store(birthdate)
                birthdateConfirmed = true
                confirmedBirthdate = birthdate
            }
            created = try await repository.createStream(
                title: title.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            guard let created else { return }
            // Create ignores chatMode (server always starts 'open'), so the
            // setup picker's choice is applied here with PATCH before going
            // live — otherwise "Comments off" would leave the server open.
            if chatMode != .open {
                _ = try await repository.updateStream(id: created.id, chatMode: chatMode)
            }
            // Go live BEFORE publishing: the self-declared birthdate is
            // declared at first go-live (server requires `birthdate` in the
            // go-live body when no declaration is on file, DESIGN.md D3),
            // and go-live also enforces the follower threshold and rate
            // limits. Validating first means a rejection cancels the stream
            // before the host has published anything to LiveKit.
            let live = try await repository.goLive(id: created.id, birthdate: confirmedBirthdate)
            let token = try await repository.token(id: created.id, role: "publisher")
            try await engine.connect(url: token.url, token: token.token, publish: true)
            stream = live
            stats.startedAt = Date()
            withAnimation(reduceMotion ? nil : .default) { phase = .live }
        } catch {
            // A failed start must not leave a half-connected room or an
            // orphaned scheduled stream behind.
            await engine.disconnect()
            if let created { try? await repository.cancelStream(id: created.id) }
            errorMessage = (error as? LiveError)?.userFacingMessage(capabilities: capabilities)
                ?? (error as? LocalizedError)?.errorDescription
                ?? "Couldn't start your live. Try again."
        }
    }

    private func endLive() async {
        guard let stream else { return }
        do {
            let ended = try await repository.endStream(id: stream.id)
            self.stream = ended
        } catch {
            // Ending still proceeds locally: the stream is over for this
            // device even if the end call failed; the server ends over-long
            // streams itself (4h cap, DESIGN.md §5).
        }
        stats.duration = Date().timeIntervalSince(stats.startedAt ?? Date())
        await engine.disconnect()
        withAnimation(reduceMotion ? nil : .default) { phase = .summary }
    }
}

enum LiveBirthdateDefaults {
    static let confirmedKey = "live.birthdateConfirmed"
    static let dateKey = "live.birthdate"

    /// The minAge-th birthday must be today or earlier. minAge comes
    /// from the server capability probe — the broadcaster always passes
    /// the probed value; the default only covers callers with no probe
    /// at hand and matches the server's own default. A minAge of 0 (the
    /// probe reported none) imposes no local check; the server still
    /// enforces its rule at go-live.
    static func isAdult(_ date: Date, minAge: Int = 18) -> Bool {
        guard minAge > 0 else { return true }
        guard let threshold = Calendar.current.date(byAdding: .year, value: -minAge, to: Date()) else { return false }
        return date <= threshold
    }

    static func storedDate() -> Date? {
        guard let raw = UserDefaults.standard.string(forKey: dateKey) else { return nil }
        return LivePayloadDecoder.date(from: .string(raw))
    }

    static func store(_ date: Date) {
        UserDefaults.standard.set(LivePayloadDecoder.birthdateString(from: date), forKey: dateKey)
        UserDefaults.standard.set(true, forKey: confirmedKey)
    }
}

// MARK: - Setup

private struct LiveBroadcasterSetupView: View {
    let capabilities: LiveCapabilities
    @Binding var title: String
    @Binding var chatMode: LiveChatMode
    @Binding var birthdate: Date
    @Binding var birthdateConfirmed: Bool
    var errorMessage: String?
    var isStarting: Bool
    var onCancel: () -> Void
    var onStart: () async -> Void

    @State private var camera = LiveCameraModel()
    @State private var countdown: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            LiveCameraPreview(session: camera.session)
                .ignoresSafeArea()
                .overlay { if !camera.authorized { cameraDenied } }
            LinearGradient(colors: [.black.opacity(0.35), .clear, .clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)

            VStack(spacing: ModulaSpacing.md) {
                HStack {
                    ModulaCloseButton(foreground: .white, action: onCancel)
                    Spacer()
                    Text("LIVE")
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, ModulaSpacing.xs).padding(.vertical, ModulaSpacing.xxs)
                        .background(Color.red, in: RoundedRectangle(cornerRadius: 5))
                    Spacer()
                    ModulaGlassIconButton(title: "Flip camera", systemImage: "arrow.triangle.2.circlepath.camera", foreground: .white) {
                        camera.flip()
                        HapticEngine.shared.play(.selection)
                    }
                    .accessibilityIdentifier("live.setup.flip")
                }
                .padding(.horizontal, 14)

                Spacer()

                if !birthdateConfirmed {
                    birthdateCard
                }

                setupControls

                TextField("Add a title…", text: $title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, ModulaLayout.contentInset).padding(.vertical, ModulaSpacing.sm)
                    .modulaGlass(in: Capsule(), interactive: false)
                    .padding(.horizontal, ModulaSpacing.lg)
                    .accessibilityIdentifier("live.setup.title")

                if let errorMessage {
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, ModulaSpacing.lg)
                        .accessibilityIdentifier("live.setup.error")
                }

                Button {
                    startCountdown()
                } label: {
                    if isStarting {
                        ProgressView().tint(.white)
                    } else {
                        Label("Go Live", systemImage: "dot.radiowaves.left.and.right")
                            .font(.headline)
                            .foregroundStyle(.white)
                    }
                }
                .padding(.horizontal, 28)
                .frame(height: 54)
                .modulaGlass(in: Capsule(), tint: .red, prominent: true, specular: true)
                .buttonStyle(.plain)
                .disabled(countdown != nil || isStarting)
                .accessibilityIdentifier("live.setup.go")
                Text(footerText)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.bottom, ModulaSpacing.sm)
            }

            if let countdown {
                Text("\(countdown)")
                    .font(.system(size: 120, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText(countsDown: true))
                    .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                    .accessibilityLabel("Going live in \(countdown)")
            }
        }
        .task { await camera.start() }
        .onDisappear { camera.stop() }
    }

    /// Duration and eligibility stated by the server capability probe,
    /// not local constants.
    private var footerText: String {
        var text = "Everyone can watch. Lives last \(capabilities.maxDurationText)."
        if let requirements = capabilities.requirementsText { text += " " + requirements }
        return text
    }

    private var birthdateCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(capabilities.minAge > 0 ? "You must be \(capabilities.minAge) or over to go live." : "Confirm your date of birth to go live.")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            Text("Your date of birth is only used to check your age. It is stored with your account.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
            DatePicker("Date of birth", selection: $birthdate, displayedComponents: .date)
                .datePickerStyle(.compact)
                .colorScheme(.dark)
                .tint(.white)
        }
        .padding(ModulaSpacing.md)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false)
        .padding(.horizontal, ModulaSpacing.lg)
        .accessibilityIdentifier("live.setup.birthdate")
    }

    /// Filter/Beauty were removed (no-fakes pass): they only tinted this
    /// local setup preview — no video-processing pipeline applies them to
    /// the published LiveKit track, so viewers never saw either effect.
    /// The Comments picker below is real (it drives `chatMode`) and stays.
    private var setupControls: some View {
        ModulaGlassGroup(spacing: 8) {
            HStack(spacing: ModulaSpacing.xs) {
                Menu {
                    Picker("Comments", selection: $chatMode) {
                        ForEach(LiveSafetyPolicy.modes, id: \.self) { Text($0.title).tag($0) }
                    }
                } label: {
                    controlChip(chatMode == .open ? "Comments" : chatMode.title, symbol: "bubble.left", on: chatMode != .open)
                }
                Text("Everyone")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 10)
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .modulaGlass(in: Capsule(), interactive: false)
                    .accessibilityLabel("Everyone can watch this live")
            }
        }
        .padding(.horizontal, 14)
    }

    private func controlChip(_ title: String, symbol: String, on: Bool) -> some View {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(minHeight: ModulaLayout.minimumTouch)
            .modulaGlass(in: Capsule(), interactive: true, tint: on ? .white.opacity(0.25) : nil)
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var cameraDenied: some View {
        ContentUnavailableView("Camera unavailable", systemImage: "video.slash", description: Text("Allow camera access in Settings to go live."))
    }

    private func startCountdown() {
        HapticEngine.shared.play(.confirmation)
        Task { @MainActor in
            for n in stride(from: 3, through: 1, by: -1) {
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7)) { countdown = n }
                HapticEngine.shared.play(.lightImpact)
                try? await Task.sleep(for: .seconds(1))
            }
            countdown = nil
            HapticEngine.shared.play(.success)
            await onStart()
        }
    }
}

// MARK: - Live room (host)

private struct LiveBroadcasterRoomView: View {
    let engine: LiveRoomEngine
    let repository: LiveRepository
    @Binding var stats: LiveSessionStats
    var onEnd: () async -> Void

    /// Find 431: server-confirmed stream state, changeable during the
    /// stream. Seeded from the go-live response (which already carries
    /// the setup chat mode the PATCH applied), never from local picks.
    @State private var control: LiveControlState
    @State private var showSafety = false
    private var stream: LiveStream { control.stream }

    init(stream: LiveStream, engine: LiveRoomEngine, repository: LiveRepository,
         stats: Binding<LiveSessionStats>, onEnd: @escaping () async -> Void) {
        self.engine = engine
        self.repository = repository
        _stats = stats
        self.onEnd = onEnd
        _control = State(initialValue: LiveControlState(stream: stream))
    }

    @State private var comments: [LiveChatMessage] = []
    @State private var hearts: [FloatingHeart] = []
    @State private var chat = LiveChatSendState()
    @State private var viewerCount: Int?
    @State private var peakViewers = 0
    @State private var confirmEnd = false
    @State private var modTarget: LiveChatMessage?
    @State private var modError: String?
    @State private var modNotice: String?
    @State private var elapsed: TimeInterval = 0
    @State private var endedRemotely = false
    @State private var chatAtBottom = true
    @State private var newCommentIDs: Set<String> = []
    @State private var pendingOwnScrollID: String?
    /// At-bottom as it was when a merge began, before new content can
    /// change the scroll geometry and flip it to false.
    @State private var mergeWasAtBottom: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let track = engine.localVideoTrack {
                SwiftUIVideoView(track)
                    .ignoresSafeArea()
            } else {
                Color.black.ignoresSafeArea()
            }
            LinearGradient(colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                if let modError {
                    Text(modError)
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.red.opacity(0.7), in: Capsule())
                }
                if let modNotice {
                    Text(modNotice)
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.black.opacity(0.7), in: Capsule())
                }
                Spacer()
                HStack(alignment: .bottom) {
                    commentsList
                    Spacer(minLength: 12)
                    sideActions
                }
                .padding(.horizontal, ModulaSpacing.sm)
                if stream.chatMode != .open {
                    Text(stream.chatMode == .off
                         ? "Comments paused for viewers — you and your moderators can still post."
                         : stream.chatMode.title)
                        .font(.caption.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.black.opacity(0.55), in: Capsule())
                        .accessibilityIdentifier("live.chatMode.banner")
                }
                inputBar
            }

            ForEach(hearts) { heart in
                FloatingHeartView(heart: heart, reduceMotion: reduceMotion)
            }
            .allowsHitTesting(false)
        }
        .task { await pollLoop() }
        .task { await clockLoop() }
        .task { await viewerLoop() }
        .onDisappear { stats.peakViewers = peakViewers }
        .confirmationDialog("End your live?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End Live", role: .destructive) { Task { await onEnd() } }
        }
        .alert("This live ended", isPresented: $endedRemotely) {
            Button("OK") { Task { await onEnd() } }
        } message: {
            Text("The live ended — it may have reached the 4 hour limit.")
        }
        .sheet(item: $modTarget) { message in
            LiveModerationSheet(
                message: message, hostActorId: stream.host.actorId,
                onDelete: { await deleteMessage(message) },
                onMute: { await muteViewer(message) },
                onBan: { await banViewer(message) },
                onAppointModerator: { await appointModerator(message) }
            )
        }
        .sheet(isPresented: $showSafety) {
            LiveSafetySheet(control: $control, repository: repository)
        }
        .statusBarHidden(true)
        .accessibilityIdentifier("live.room.host")
    }

    private var topBar: some View {
        HStack(spacing: ModulaSpacing.xs) {
            Text("LIVE")
                .font(.caption.weight(.heavy))
                .foregroundStyle(.white)
                .padding(.horizontal, ModulaSpacing.xs).padding(.vertical, ModulaSpacing.xxs)
                .background(Color.red, in: RoundedRectangle(cornerRadius: 5))
            Label(viewerLabel, systemImage: "eye.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .modulaGlass(in: Capsule(), interactive: false, tint: .black.opacity(0.2))
                .accessibilityLabel("Viewer count, approximate: \(viewerLabel)")
            Text(elapsedText)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .modulaGlass(in: Capsule(), interactive: false, tint: .black.opacity(0.2))
                .accessibilityLabel("Live for \(elapsedText)")
            Spacer()
            Text(stream.displayTitle).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
            ModulaCloseButton(title: "End live", foreground: .white, identifier: "live.end") {
                confirmEnd = true
            }
        }
        .padding(.horizontal, ModulaSpacing.sm)
        .padding(.top, ModulaSpacing.xs)
    }

    private var viewerLabel: String {
        guard let viewerCount else { return "— watching" }
        return "\(viewerCount) watching"
    }

    private var elapsedText: String {
        Duration.seconds(elapsed).formatted(.time(pattern: .hourMinuteSecond))
    }

    private var commentsList: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(comments.filter { !$0.isDeleted }) { comment in
                        HStack(alignment: .center, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(comment.authorHandle.isEmpty ? "viewer" : comment.authorHandle)
                                    .font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.8))
                                Text(comment.body).font(.subheadline).foregroundStyle(.white)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
                            Button { modTarget = comment } label: {
                                Image(systemName: "ellipsis.circle")
                                    .foregroundStyle(.white)
                                    .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Moderate comment from \(comment.authorHandle.isEmpty ? "viewer" : comment.authorHandle)")
                        }
                        .id(comment.id)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .frame(maxWidth: 280, maxHeight: 260)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.3)], startPoint: .top, endPoint: .bottom))
            .onScrollGeometryChange(for: Bool.self) { geo in
                LiveChatScrollPolicy.isAtBottom(offsetY: Double(geo.contentOffset.y), containerHeight: Double(geo.containerSize.height), contentHeight: Double(geo.contentSize.height), bottomInset: Double(geo.contentInsets.bottom))
            } action: { _, atBottom in
                chatAtBottom = atBottom
                if atBottom { newCommentIDs = [] }
            }
            .onChange(of: comments.map(\.id)) { old, new in
                // Identity, not count: at the cap the count never changes.
                newCommentIDs.formIntersection(new)
                let wasAtBottom = mergeWasAtBottom ?? chatAtBottom
                mergeWasAtBottom = nil
                if let own = pendingOwnScrollID, new.contains(own) {
                    pendingOwnScrollID = nil
                    newCommentIDs = []
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo(own, anchor: .bottom) }
                } else if LiveChatScrollPolicy.shouldFollow(atBottom: wasAtBottom, old: old, new: new),
                          let last = comments.last {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo(last.id, anchor: .bottom) }
                } else if !wasAtBottom {
                    newCommentIDs.formUnion(LiveChatScrollPolicy.newlySeenIDs(old: old, new: new))
                }
            }
            .overlay(alignment: .bottomLeading) {
                if !newCommentIDs.isEmpty {
                    Button("New comments") {
                        newCommentIDs = []
                        if let last = comments.filter({ !$0.isDeleted }).last {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo(last.id, anchor: .bottom) }
                        }
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(minHeight: ModulaLayout.minimumTouch)
                    .modulaGlass(in: Capsule(), interactive: true)
                    .accessibilityIdentifier("live.comments.new")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Live comments")
    }

    private var sideActions: some View {
        VStack(spacing: 14) {
            ModulaGlassIconButton(title: "Send heart", systemImage: "heart.fill", foreground: .pink) {
                sendHeart()
            }
            .accessibilityIdentifier("live.heart")
            ModulaGlassIconButton(
                title: engine.isMicrophoneEnabled ? "Mute microphone" : "Unmute microphone",
                systemImage: engine.isMicrophoneEnabled ? "mic.fill" : "mic.slash.fill",
                foreground: .white
            ) {
                Task {
                    do { try await engine.setMicrophoneEnabled(!engine.isMicrophoneEnabled); modError = nil }
                    catch { modError = engine.isMicrophoneEnabled ? "Couldn't mute the microphone. It is still on." : "Couldn't unmute the microphone. It is still off." }
                }
            }
            ModulaGlassIconButton(
                title: engine.isCameraEnabled ? "Turn camera off" : "Turn camera on",
                systemImage: engine.isCameraEnabled ? "video.fill" : "video.slash.fill",
                foreground: .white
            ) {
                Task {
                    do { try await engine.setCameraEnabled(!engine.isCameraEnabled); modError = nil }
                    catch { modError = engine.isCameraEnabled ? "Couldn't turn the camera off. It is still on." : "Couldn't turn the camera on. It is still off." }
                }
            }
            ModulaGlassIconButton(title: "Flip camera", systemImage: "arrow.triangle.2.circlepath.camera", foreground: .white) {
                Task { await engine.flipCamera() }
            }
            ModulaGlassIconButton(title: "Live safety", systemImage: "shield.fill", foreground: .white) {
                showSafety = true
            }
            .accessibilityIdentifier("live.safety")
        }
        .padding(.bottom, ModulaSpacing.xs)
    }

    private var inputBar: some View {
        LiveChatInputBar(
            state: $chat,
            // The server exempts the host and moderators from "off"
            // (sendChat), so pausing viewers never silences the host.
            enabled: true,
            showsCommentsOff: false,
            inputIdentifier: "live.comment.input",
            sendIdentifier: "live.comment.send",
            onSend: sendComment,
            onSendAgain: sendCommentAgain
        )
    }

    private func sendComment() {
        guard let attempt = chat.begin(streamId: stream.id) else { return }
        HapticEngine.shared.play(.selection)
        deliver(attempt)
    }

    private func sendCommentAgain(_ failedId: UUID) {
        guard let attempt = chat.beginAgain(failedId: failedId) else { return }
        HapticEngine.shared.play(.selection)
        deliver(attempt)
    }

    /// I07: the attempt owns the words, the summary counts the comment only
    /// once the server has acknowledged it (it used to count at the tap and
    /// never undo), and a failure holds the comment in the bar instead of
    /// replacing it with an error string.
    private func deliver(_ attempt: LiveChatSendState.Attempt) {
        Task {
            do {
                let message = try await repository.sendChat(id: attempt.streamId, body: attempt.text)
                if chat.succeed(attempt) {
                    stats.comments += 1
                    mergeOwn(message)
                }
            } catch {
                let failure = (error as? LiveError) ?? .underlying(.invalidResponse)
                if chat.fail(attempt, message: failure.chatUserFacingMessage,
                             outcomeUnknown: failure.chatOutcomeUnknown) {
                    HapticEngine.shared.play(.failure)
                }
            }
        }
    }

    private func sendHeart() {
        stats.hearts += 1
        HapticEngine.shared.play(.lightImpact)
        let heart = FloatingHeart(xJitter: CGFloat.random(in: -24...24))
        hearts.append(heart)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            hearts.removeAll { $0.id == heart.id }
        }
        Task { await repository.sendReaction(id: stream.id, emoji: "❤️") }
    }

    private func mergePolled(page: [LiveChatMessage], isComplete: Bool, pollStartedAt: Date) {
        mergeWasAtBottom = chatAtBottom
        let merged = LiveChatMerge.polled(existing: comments, page: page, isComplete: isComplete, pollStartedAt: pollStartedAt)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { comments = merged }
    }

    private func mergeOwn(_ message: LiveChatMessage) {
        mergeWasAtBottom = chatAtBottom
        pendingOwnScrollID = message.id
        let merged = LiveChatMerge.own(existing: comments, message: message)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { comments = merged }
    }

    private func pollLoop() async {
        while !Task.isCancelled {
            do {
                let pollStartedAt = Date()
                let page = try await repository.chatHistory(id: stream.id)
                mergePolled(page: page.messages, isComplete: page.nextCursor == nil, pollStartedAt: pollStartedAt)
            } catch {
                // Chat polling is best-effort; the room stays live on errors.
            }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func clockLoop() async {
        let started = stats.startedAt ?? Date()
        while !Task.isCancelled {
            elapsed = Date().timeIntervalSince(started)
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func viewerLoop() async {
        while !Task.isCancelled {
            do {
                let page = try await repository.viewers(id: stream.id)
                viewerCount = page.count
                peakViewers = max(peakViewers, page.count)
            } catch {
                // Viewer count is approximate and best-effort; its
                // failure must not block safety reconciliation below.
            }
            do {
                // Adopt the whole confirmed stream, not only "ended":
                // a PATCH whose answer was lost (it may have landed)
                // self-heals here within about 15 seconds instead of
                // showing a paused banner over open comments, or the
                // mirror. A stale-stamped response is refused by
                // confirm and the next poll settles it. The server
                // also ends over-long streams (4h cap).
                control.confirm(try await repository.stream(id: stream.id))
                if stream.status == .ended {
                    endedRemotely = true
                    return
                }
            } catch {
                // State polling is best-effort; the next poll retries.
            }
            try? await Task.sleep(for: .seconds(15))
        }
    }

    // Each returns the error to show in the sheet, nil on the
    // server's acknowledgement, so a refusal never dismisses as
    // success and a success is actually confirmed on screen.

    private func deleteMessage(_ message: LiveChatMessage) async -> String? {
        do {
            try await repository.deleteChatMessage(id: stream.id, messageId: message.id)
            comments.removeAll { $0.id == message.id }
            modNotice = "Comment deleted."
            return nil
        } catch {
            return (error as? LiveError)?.nonChatUserFacingMessage() ?? "Couldn't delete that comment."
        }
    }

    private func muteViewer(_ message: LiveChatMessage) async -> String? {
        do {
            try await repository.muteViewer(id: stream.id, actorId: message.actorId)
            modNotice = "Muted for 10 minutes."
            return nil
        } catch {
            return (error as? LiveError)?.nonChatUserFacingMessage() ?? "Couldn't mute that viewer."
        }
    }

    private func appointModerator(_ message: LiveChatMessage) async -> String? {
        do {
            _ = try await repository.addModerator(id: stream.id, actorId: message.actorId)
            modNotice = "Moderator added. They can post during a pause and delete, mute or ban."
            return nil
        } catch {
            return (error as? LiveError)?.nonChatUserFacingMessage() ?? "Couldn't make that viewer a moderator."
        }
    }

    private func banViewer(_ message: LiveChatMessage) async -> String? {
        do {
            try await repository.banViewer(id: stream.id, actorId: message.actorId)
            modNotice = "Banned from this live."
            return nil
        } catch {
            return (error as? LiveError)?.nonChatUserFacingMessage() ?? "Couldn't ban that viewer."
        }
    }
}

/// Delete/mute/ban for the host and for appointed moderators (the
/// server routes are host-or-moderator and re-check every call);
/// appointing is host-only, so the viewer passes no appoint action.
/// Every action is confirmed first, a failure stays in the sheet as
/// an error, and only the server's acknowledgement dismisses it.
struct LiveModerationSheet: View {
    let message: LiveChatMessage
    let hostActorId: String
    var onDelete: () async -> String?
    var onMute: () async -> String?
    var onBan: () async -> String?
    var onAppointModerator: (() async -> String?)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var pending: Action?
    @State private var busy = false
    @State private var errorMessage: String?

    private enum Action: String, Identifiable {
        case delete, mute, ban, appoint
        var id: String { rawValue }
        var confirmTitle: String {
            switch self {
            case .delete: "Delete comment"
            case .mute: "Mute for 10 minutes"
            case .ban: "Ban from this live"
            case .appoint: "Make moderator"
            }
        }
        var isDestructive: Bool { self == .delete || self == .ban }
    }

    private var author: String { message.authorHandle.isEmpty ? "this viewer" : message.authorHandle }

    private func question(for action: Action) -> String {
        switch action {
        case .delete: "Delete this comment?"
        case .mute: "Mute \(author) for 10 minutes?"
        case .ban: "Ban \(author) from this live?"
        case .appoint: "Make \(author) a moderator?"
        }
    }

    var body: some View {
        // Audit 13: a scrollable list whose comment text has no length
        // cap, so .form rather than a measured sizing (a List is greedy
        // and cannot be measured). It still opens at .medium; .large is
        // now reachable for a long comment or larger text, and the
        // shared chrome replaces the bare system sheet.
        ModulaSheet(sizing: .form, contentScrolls: true) {
            NavigationStack {
                List {
                    if let errorMessage {
                        Section { Text(errorMessage).foregroundStyle(.red) }
                    }
                    Section {
                        Text(message.body)
                        Text(message.authorHandle.isEmpty ? "viewer" : message.authorHandle)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section {
                        Button("Delete comment", role: .destructive) { pending = .delete }
                            .accessibilityIdentifier("live.moderate.delete")
                        // The server rejects the host as a mute/ban
                        // target; deleting the host's comment stays.
                        if message.actorId != hostActorId {
                            Button("Mute for 10 minutes") { pending = .mute }
                                .accessibilityIdentifier("live.moderate.mute")
                            Button("Ban from this live", role: .destructive) { pending = .ban }
                                .accessibilityIdentifier("live.moderate.ban")
                            if onAppointModerator != nil {
                                Button("Make moderator") { pending = .appoint }
                                    .accessibilityIdentifier("live.moderate.appoint")
                            }
                        }
                    }
                    .disabled(busy)
                }
                .navigationTitle("Moderate")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
        .modulaSheetStyle()
        .confirmationDialog(pending.map(question(for:)) ?? "Moderate",
                            isPresented: Binding(get: { pending != nil },
                                                 set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible) {
            if let pending {
                Button(pending.confirmTitle, role: pending.isDestructive ? .destructive : nil) {
                    let action = pending
                    self.pending = nil
                    Task { await perform(action) }
                }
            }
            Button("Cancel", role: .cancel) { pending = nil }
        }
    }

    private func perform(_ action: Action) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let failure: String?
        switch action {
        case .delete: failure = await onDelete()
        case .mute: failure = await onMute()
        case .ban: failure = await onBan()
        case .appoint:
            if let onAppointModerator {
                failure = await onAppointModerator()
            } else {
                failure = "Only the host can make moderators."
            }
        }
        errorMessage = failure
        if failure == nil { dismiss() }
    }
}

// MARK: - Live safety, changeable during the stream (find 431)

/// Only controls the server already enforces on a live stream: title
/// correction and chat mode (PATCH, allowed while live), an emergency
/// pause that is exactly chat mode "off", and host-appointed moderators.
/// Deliberately absent, because the backend has none of them: audience
/// changes (live_streams.audience is public-only), a pinned agenda,
/// recording or replay (no egress; recording_url is never set), and
/// analytics beyond the approximate heartbeat count already on screen.
/// Every change is adopted from the server response; a known
/// refusal keeps the confirmed state, an unknown outcome is
/// refetched at once and the host poll keeps reconciling it.
private struct LiveSafetySheet: View {
    @Binding var control: LiveControlState
    let repository: LiveRepository

    @State private var draftTitle: String
    @State private var moderators: [LiveModerator]?
    @State private var moderatorsFailed = false
    @State private var busy = false
    @State private var errorMessage: String?
    @Environment(\.dismiss) private var dismiss

    init(control: Binding<LiveControlState>, repository: LiveRepository) {
        _control = control
        self.repository = repository
        _draftTitle = State(initialValue: control.wrappedValue.stream.title)
    }

    var body: some View {
        ModulaSheet(sizing: .form, contentScrolls: true) {
            NavigationStack {
                List {
                    if let errorMessage {
                        Section { Text(errorMessage).foregroundStyle(.red) }
                    }
                    Section("Comments") {
                        ForEach(LiveSafetyPolicy.modes, id: \.self) { mode in
                            Button {
                                Task { await apply(mode: mode) }
                            } label: {
                                HStack {
                                    Text(mode.title)
                                    Spacer()
                                    if control.stream.chatMode == mode {
                                        Image(systemName: "checkmark")
                                            .accessibilityLabel("Current")
                                    }
                                }
                            }
                            .disabled(busy || control.stream.chatMode == mode)
                            .accessibilityIdentifier("live.safety.mode.\(mode.rawValue)")
                        }
                        if control.stream.chatMode == .off {
                            Button("Resume comments") {
                                Task { await apply(mode: control.resumeMode) }
                            }
                            .disabled(busy)
                            .accessibilityIdentifier("live.safety.resume")
                        } else {
                            Button("Pause comments now", role: .destructive) {
                                Task { await apply(mode: .off) }
                            }
                            .disabled(busy)
                            .accessibilityIdentifier("live.safety.pause")
                        }
                    }
                    Section {
                        TextField("Title", text: $draftTitle)
                            .accessibilityIdentifier("live.safety.title")
                        Button("Save title") { Task { await saveTitle() } }
                            .disabled(busy || LiveSafetyPolicy.validatedTitle(draftTitle) == nil
                                      || LiveSafetyPolicy.validatedTitle(draftTitle) == control.stream.title)
                            .accessibilityIdentifier("live.safety.title.save")
                    } header: {
                        Text("Title")
                    } footer: {
                        Text("Viewers see the correction on their next update, within about 15 seconds.")
                    }
                    Section {
                        if let moderators {
                            if moderators.isEmpty {
                                Text("No moderators yet. Make someone a moderator from their comment.")
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(moderators) { moderator in
                                HStack {
                                    Text(moderator.handle.isEmpty ? "moderator" : moderator.handle)
                                    Spacer()
                                    Button("Remove", role: .destructive) {
                                        Task { await remove(moderator) }
                                    }
                                    .disabled(busy)
                                }
                            }
                        } else if moderatorsFailed {
                            Text("Moderators could not be loaded.").foregroundStyle(.secondary)
                        } else {
                            Text("Loading moderators…").foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("Moderators")
                    } footer: {
                        Text("Everyone can watch this live; the audience cannot be changed. No recording or replay is started from here, and viewer counts are approximate.")
                    }
                }
                .navigationTitle("Live safety")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
        .modulaSheetStyle()
        .task { await loadModerators() }
    }

    private func apply(mode: LiveChatMode) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            control.confirm(try await repository.updateStream(id: control.stream.id, chatMode: mode))
            errorMessage = nil
        } catch {
            await reconcile(after: error, what: "comments")
        }
    }

    private func saveTitle() async {
        guard !busy, let title = LiveSafetyPolicy.validatedTitle(draftTitle) else { return }
        busy = true
        defer { busy = false }
        do {
            control.confirm(try await repository.updateStream(id: control.stream.id, title: title))
            draftTitle = control.stream.title
            errorMessage = nil
        } catch {
            // The draft stays as typed: if the change did not land it
            // can be saved again, and if it did, Save disables itself
            // against the reconciled title.
            await reconcile(after: error, what: "the title")
        }
    }

    /// A known refusal keeps the confirmed state and says why. An
    /// unknown outcome (lost answer, 5xx, transport) may have landed,
    /// so it is never reported as the old state: refetch at once and
    /// adopt the server's stream, and if even that fails the host
    /// poll adopts it within about 15 seconds.
    private func reconcile(after error: Error, what: String) async {
        let failure = (error as? LiveError) ?? .underlying(.invalidResponse)
        guard failure.outcomeUnknown else {
            errorMessage = failure.nonChatUserFacingMessage()
            return
        }
        if let fresh = try? await repository.stream(id: control.stream.id),
           control.confirm(fresh) {
            errorMessage = "Couldn't confirm the change to \(what) directly. This is the live as the server has it now."
        } else {
            errorMessage = "Couldn't confirm the change to \(what). It may have taken effect; this refreshes within about 15 seconds."
        }
    }

    private func loadModerators() async {
        do {
            moderators = try await repository.moderators(id: control.stream.id)
        } catch {
            moderatorsFailed = true
            errorMessage = (error as? LiveError)?.nonChatUserFacingMessage(change: false) ?? "Couldn't load moderators."
        }
    }

    private func remove(_ moderator: LiveModerator) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            moderators = try await repository.removeModerator(id: control.stream.id, actorId: moderator.actorId)
            errorMessage = nil
        } catch {
            errorMessage = (error as? LiveError)?.nonChatUserFacingMessage() ?? "Couldn't remove that moderator."
        }
    }
}
