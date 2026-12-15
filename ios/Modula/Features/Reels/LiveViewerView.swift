import LiveKit
import SwiftUI

// MARK: - P1 LIVE viewer
//
// Subscribes to the host's room as a viewer (no local tracks), polls chat
// every 3 s, heartbeats every 30 s (presence-based viewer count —
// approximate by design, DESIGN.md §5), and offers follow + report on the
// host. Reactions are free and best-effort; paid gifts land with P2.
//
// When the host ends the stream the view shows the ended state, with a link
// to the replay Reel when the server has published one (`replayReelId`).

/// Find 376: theatre mode sheds chrome in independent layers, never
/// all-or-nothing. The top controls and the social panel (comments,
/// reactions, comment field) each hide and restore on their own; the
/// choice is device-local layout state, and an anchored restore control
/// stays where the hidden layer was, so nothing is ever lost.
struct LiveTheatreLayout: Equatable, Sendable {
    var showsControls = true
    var showsSocialPanel = true

    static let controlsKey = "live.theatre.showsControls"
    static let socialPanelKey = "live.theatre.showsSocialPanel"

    var isFull: Bool { showsControls && showsSocialPanel }

    mutating func hideControls() { showsControls = false }
    mutating func showControls() { showsControls = true }
    mutating func setSocialPanel(_ shown: Bool) { showsSocialPanel = shown }
    mutating func showEverything() { self = LiveTheatreLayout() }
}


/// Find 435: the honest shape of joining a live. Every phase is set by
/// the real join path (server token, then the room connection, then the
/// host's video track arriving) — there is no invented percentage and
/// no stage the app cannot actually observe.
enum LiveJoinPhase: Equatable, Sendable {
    case notStarted, requestingAccess, connecting, joined, failedAccess, failedConnection
}

struct LiveWaitingRoomState: Equatable, Sendable {
    enum StepState: Equatable, Sendable { case done, current, pending, failed }
    struct Step: Equatable, Sendable, Identifiable {
        var id: String { title }
        let title: String
        let state: StepState
    }

    let headline: String
    let detail: String
    let steps: [Step]
    let canRetry: Bool

    /// `roomFailed` is the room engine reporting a lost or refused
    /// connection, so it outranks a stale `joined` rather than leaving
    /// a calm room over a dead socket. It outranks nothing else: on a
    /// retry the engine stays failed until the new connection starts,
    /// and that old failure must not relabel the fresh token request
    /// (or its own access failure) as a connection failure with
    /// access already done.
    static func make(phase: LiveJoinPhase, roomFailed: Bool, hostName: String) -> LiveWaitingRoomState {
        let effective: LiveJoinPhase = roomFailed && phase == .joined ? .failedConnection : phase
        switch effective {
        case .notStarted, .requestingAccess:
            return LiveWaitingRoomState(
                headline: "Asking to join",
                detail: "Modula is requesting access to \(hostName)'s live. Nothing is playing yet.",
                steps: [Step(title: "Access", state: .current),
                        Step(title: "Connection", state: .pending),
                        Step(title: "Video", state: .pending)],
                canRetry: false)
        case .connecting:
            return LiveWaitingRoomState(
                headline: "Connecting",
                detail: "Access granted. Joining the room now.",
                steps: [Step(title: "Access", state: .done),
                        Step(title: "Connection", state: .current),
                        Step(title: "Video", state: .pending)],
                canRetry: false)
        case .joined:
            return LiveWaitingRoomState(
                headline: "You are in",
                detail: "Connected to the room, but \(hostName)'s video has not arrived yet. Their camera may be off, or the connection may still be settling.",
                steps: [Step(title: "Access", state: .done),
                        Step(title: "Connection", state: .done),
                        Step(title: "Video", state: .current)],
                canRetry: false)
        case .failedAccess, .failedConnection:
            let accessFailed = effective == .failedAccess
            return LiveWaitingRoomState(
                headline: "This live did not connect",
                detail: accessFailed
                    ? "Access to the live was not granted, so there is no video to show. You can try again or leave."
                    : "The room connection did not finish, or was lost, so there is no video to show. You can try again or leave.",
                steps: [Step(title: "Access", state: accessFailed ? .failed : .done),
                        Step(title: "Connection", state: accessFailed ? .pending : .failed),
                        Step(title: "Video", state: .pending)],
                canRetry: true)
        }
    }
}

struct LiveViewerView: View {
    let stream: LiveStream
    let client: GreenfieldClient
    /// Opens the replay Reel from the ended state (nil hides the button).
    /// Wired by the presenting view, which owns navigation.
    var onOpenReplay: ((String) -> Void)? = nil
    var onClose: () -> Void

    @State private var engine = LiveRoomEngine()
    @State private var repository: LiveRepository
    @State private var currentStream: LiveStream
    @State private var comments: [LiveChatMessage] = []
    @State private var hearts: [FloatingHeart] = []
    @State private var chat = LiveChatSendState()
    @State private var viewerCount: Int?
    /// Find 435: the join phase the waiting room reports, set only by
    /// `join()` as each real step finishes.
    @State private var joinPhase: LiveJoinPhase = .notStarted
    @State private var waitingSince: Date?
    @State private var isFollowing: Bool?
    @State private var errorMessage: String?
    @State private var showReport = false
    @State private var reportSent = false
    @State private var followBusy = false
    @State private var modTarget: LiveChatMessage?
    @State private var noticeMessage: String?
    @State private var chatAtBottom = true
    @State private var newCommentIDs: Set<String> = []
    @State private var pendingOwnScrollID: String?
    /// At-bottom as it was when a merge began, before new content can
    /// change the scroll geometry and flip it to false.
    @State private var mergeWasAtBottom: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Find 376: remembered on this device, so a person who watches
    /// without comments is not re-hiding them at every live.
    @AppStorage(LiveTheatreLayout.controlsKey) private var theatreShowsControls = true
    @AppStorage(LiveTheatreLayout.socialPanelKey) private var theatreShowsSocialPanel = true
    private var theatre: LiveTheatreLayout {
        get { LiveTheatreLayout(showsControls: theatreShowsControls, showsSocialPanel: theatreShowsSocialPanel) }
        nonmutating set {
            theatreShowsControls = newValue.showsControls
            theatreShowsSocialPanel = newValue.showsSocialPanel
        }
    }

    private static let reactionEmojis = ["❤️", "👏", "🔥", "😂", "🎉"]

    init(stream: LiveStream, client: GreenfieldClient, onOpenReplay: ((String) -> Void)? = nil, onClose: @escaping () -> Void) {
        self.stream = stream
        self.client = client
        self.onOpenReplay = onOpenReplay
        self.onClose = onClose
        _repository = State(initialValue: LiveRepository(client: client))
        _currentStream = State(initialValue: stream)
        _isFollowing = State(initialValue: stream.host.isFollowing)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if currentStream.isLive {
                liveBody
            } else {
                endedBody
            }
        }
        .environment(\.colorScheme, .dark)
        .task { await join() }
        .onDisappear { Task { await engine.disconnect() } }
        .confirmationDialog("Report this live", isPresented: $showReport, titleVisibility: .visible) {
            ForEach(LiveReportCategory.allCases) { category in
                Button(category.title) { Task { await report(category: category) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your report goes to Modula moderation. The host won't see who reported.")
        }
        .alert("Report sent", isPresented: $reportSent) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Thanks — moderation will review this live.")
        }
        .sheet(item: $modTarget) { message in
            // The same real delete/mute/ban sheet the host uses; only
            // shown when the server-reported context says moderator
            // (or host), and the server re-checks every call. No
            // appointing: that route is host-only.
            LiveModerationSheet(
                message: message, hostActorId: currentStream.host.actorId,
                onDelete: { await deleteMessage(message) },
                onMute: { await muteViewer(message) },
                onBan: { await banViewer(message) }
            )
        }
        .statusBarHidden(currentStream.isLive)
        .accessibilityIdentifier("live.viewer")
        .engagementPauseAlert()
    }

    // MARK: - Live

    private var liveBody: some View {
        ZStack {
            if let track = engine.remoteVideoTrack {
                SwiftUIVideoView(track)
                    .ignoresSafeArea()
            } else {
                LiveWaitingRoomView(
                    stream: currentStream,
                    state: LiveWaitingRoomState.make(
                        phase: joinPhase,
                        roomFailed: { if case .failed = engine.state { return true }; return false }(),
                        hostName: currentStream.host.displayName ?? currentStream.host.handle),
                    viewerCount: viewerCount,
                    remoteParticipantCount: engine.remoteParticipantCount,
                    isConnected: engine.state == .connected,
                    waitingSince: waitingSince,
                    onRetry: { Task { await join() } },
                    onLeave: onClose)
            }
            // The scrim exists to keep chrome legible over video; over
            // the waiting room it would only dim its own controls.
            if engine.remoteVideoTrack != nil {
                LinearGradient(colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea().allowsHitTesting(false)
            }

            VStack(spacing: 0) {
                // Find 376: each layer hides on its own. A hidden layer
                // leaves its restore control anchored in its own corner;
                // errors are in neither layer and always show.
                if theatre.showsControls {
                    topBar.transition(.opacity)
                } else {
                    theatreRestore(title: "Controls", symbol: "eye", identifier: "live.theatre.showControls") {
                        var layout = theatre; layout.showControls(); theatre = layout
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, ModulaSpacing.sm)
                    .padding(.top, ModulaSpacing.xs)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.red.opacity(0.7), in: Capsule())
                }
                if let noticeMessage {
                    Text(noticeMessage)
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.black.opacity(0.7), in: Capsule())
                }
                Spacer()
                // With no remote video the waiting room owns the screen:
                // comments, reactions and the chat field are not drawn
                // over it, so Try again and Leave can never sit obscured
                // or unreachable beneath them, at any Dynamic Type. Chat
                // keeps polling underneath and the panel returns with
                // the video, in whatever state theatre mode left it.
                if engine.remoteVideoTrack == nil {
                    EmptyView()
                } else if theatre.showsSocialPanel {
                    HStack(alignment: .bottom) {
                        commentsList
                        Spacer(minLength: 12)
                        reactionBar
                    }
                    .padding(.horizontal, ModulaSpacing.sm)
                    inputBar
                } else {
                    theatreRestore(title: "Comments", symbol: "bubble.left", identifier: "live.theatre.showComments") {
                        var layout = theatre; layout.setSocialPanel(true); theatre = layout
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, ModulaSpacing.sm)
                    .padding(.bottom, ModulaSpacing.xs)
                }
            }

            ForEach(hearts) { heart in
                FloatingHeartView(heart: heart, reduceMotion: reduceMotion)
            }
            .allowsHitTesting(false)
        }
        .task { await pollLoop() }
        .task { await heartbeatLoop() }
        .task { await stateLoop() }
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
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(currentStream.host.displayName ?? currentStream.host.handle)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                if !currentStream.host.handle.isEmpty {
                    Text("@\(currentStream.host.handle)")
                        .font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
            }
            followButton
            Menu {
                // Find 376: visible taps, one layer at a time.
                Button("Hide controls", systemImage: "eye.slash") {
                    setTheatre { $0.hideControls() }
                }
                Button {
                    setTheatre { $0.setSocialPanel(!theatre.showsSocialPanel) }
                } label: {
                    Label(theatre.showsSocialPanel ? "Hide comments and reactions" : "Show comments and reactions",
                          systemImage: theatre.showsSocialPanel ? "bubble.left" : "bubble.left.fill")
                }
                if !theatre.isFull {
                    Button("Show everything", systemImage: "rectangle.inset.filled") {
                        setTheatre { $0.showEverything() }
                    }
                }
                Divider()
                Button("Report this live", systemImage: "flag") { showReport = true }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                    .modulaGlass(in: Circle(), interactive: true)
            }
            .accessibilityIdentifier("live.viewer.more")
            ModulaCloseButton(title: "Close", foreground: .white, identifier: "live.viewer.close", action: onClose)
        }
        .padding(.horizontal, ModulaSpacing.sm)
        .padding(.top, ModulaSpacing.xs)
    }

    private func setTheatre(_ change: (inout LiveTheatreLayout) -> Void) {
        var layout = theatre
        change(&layout)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { theatre = layout }
    }

    /// The one control a hidden layer leaves behind: labelled, 44 pt, in
    /// the layer's own corner, so restore is never a hidden gesture.
    private func theatreRestore(title: String, symbol: String, identifier: String,
                                action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { action() }
        } label: {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minHeight: ModulaLayout.minimumTouch)
                .modulaGlass(in: Capsule(), interactive: true, tint: .black.opacity(0.2))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show \(title.lowercased())")
        .accessibilityIdentifier(identifier)
    }

    private var followButton: some View {
        Button {
            Task { await toggleFollow() }
        } label: {
            Text(isFollowing == true ? "Following" : "Follow")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minHeight: ModulaLayout.minimumTouch)
                .modulaGlass(in: Capsule(), interactive: true, tint: isFollowing == true ? .white.opacity(0.25) : .red)
        }
        .buttonStyle(.plain)
        .disabled(followBusy)
        .accessibilityIdentifier("live.viewer.follow")
    }

    private var viewerLabel: String {
        guard let viewerCount else { return "— watching" }
        return "\(viewerCount) watching"
    }

    private var commentsList: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(comments.filter { !$0.isDeleted }) { comment in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(comment.authorHandle.isEmpty ? "viewer" : comment.authorHandle)
                                .font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.8))
                            Text(comment.body).font(.subheadline).foregroundStyle(.white)
                            if LiveSafetyPolicy.canModerate(currentStream) {
                                Button { modTarget = comment } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .foregroundStyle(.white)
                                        .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Moderate comment from \(comment.authorHandle.isEmpty ? "viewer" : comment.authorHandle)")
                            }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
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

    private var reactionBar: some View {
        VStack(spacing: 10) {
            ForEach(Self.reactionEmojis, id: \.self) { emoji in
                Button {
                    sendReaction(emoji)
                } label: {
                    Text(emoji)
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .modulaGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("React with \(emoji)")
            }
        }
        .padding(.bottom, ModulaSpacing.xs)
    }

    private var inputBar: some View {
        VStack(spacing: ModulaSpacing.xs) {
            if let chatNotice {
                Text(chatNotice)
                    .font(.caption.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.black.opacity(0.55), in: Capsule())
                    .accessibilityIdentifier("live.viewer.chatMode.banner")
            }
            LiveChatInputBar(
                state: $chat,
                // Server sendChat: host/moderators are exempt from
                // "off"; a mute or ban stops everyone.
                enabled: LiveSafetyPolicy.canComment(currentStream),
                showsCommentsOff: currentStream.chatMode == .off
                    && !LiveSafetyPolicy.canComment(currentStream)
                    && !currentStream.isMuted && !currentStream.isBanned,
                inputIdentifier: "live.viewer.comment.input",
                sendIdentifier: "live.viewer.comment.send",
                onSend: sendComment,
                onSendAgain: sendCommentAgain
            )
        }
    }

    private var chatNotice: String? {
        if currentStream.isBanned { return "You can't comment in this live." }
        if currentStream.isMuted { return "You are muted in this live." }
        if currentStream.chatMode == .off, LiveSafetyPolicy.canComment(currentStream) {
            return "Comments paused for viewers — you can still post as a moderator."
        }
        return nil
    }

    // MARK: - Ended

    private var endedBody: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: ModulaSystemSymbol.validated("dot.radiowaves.left.and.right.slash", fallback: "dot.radiowaves.left.and.right")).font(.system(size: 56)).foregroundStyle(.white.opacity(0.8))
            Text("This live has ended")
                .font(.title.bold()).foregroundStyle(.white)
            if !currentStream.displayTitle.isEmpty {
                Text(currentStream.displayTitle).foregroundStyle(.white.opacity(0.7))
            }
            if currentStream.peakViewers > 0 {
                Text("Peak viewers: \(currentStream.peakViewers)")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.7))
            }
            if currentStream.hasReplay {
                Text("A replay was saved as a Reel.")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.7))
                if let replayID = currentStream.replayReelId, let onOpenReplay {
                    Button {
                        onOpenReplay(replayID)
                    } label: {
                        Label("Watch replay", systemImage: "play.rectangle.fill")
                            .font(.headline).foregroundStyle(.white)
                            .padding(.horizontal, 24).frame(height: 50)
                            .modulaGlass(in: Capsule(), tint: .white.opacity(0.2), specular: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("live.viewer.ended.replay")
                }
            }
            Spacer()
            Button(action: onClose) {
                Text("Done").font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .modulaGlass(in: Capsule(), tint: .white.opacity(0.2), specular: true)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, ModulaSpacing.lg)
            .accessibilityIdentifier("live.viewer.ended.done")
        }
        .padding(.bottom, 20)
        .accessibilityIdentifier("live.viewer.ended")
    }

    // MARK: - Actions

    private func join() async {
        // One join at a time: a retry tap during a join already running
        // must not mint a second token or race the room connection.
        guard joinPhase != .requestingAccess, joinPhase != .connecting else { return }
        errorMessage = nil
        waitingSince = Date()
        joinPhase = .requestingAccess
        // The list DTO carries no viewer context, so refresh the one
        // stream first: a moderator gets their role (and posting
        // during a pause) at join, not 15 seconds in. Best-effort --
        // the state poll adopts the same response if this fails.
        if let fresh = try? await repository.stream(id: currentStream.id) {
            currentStream = LiveSafetyPolicy.adopted(fresh: fresh, current: currentStream)
            guard currentStream.isLive else { joinPhase = .notStarted; return }
        }
        do {
            let token = try await repository.token(id: currentStream.id, role: "subscriber")
            joinPhase = .connecting
            try await engine.connect(url: token.url, token: token.token, publish: false)
            joinPhase = .joined
            viewerCount = try await repository.heartbeat(id: currentStream.id)
        } catch {
            // A heartbeat failure after connecting is presence going
            // stale, not a failed join: the room is real either way.
            if joinPhase == .joined { return }
            joinPhase = joinPhase == .connecting ? .failedConnection : .failedAccess
            errorMessage = (error as? LiveError)?.userFacingMessage
                ?? "Couldn't join this live. Try again."
        }
    }

    private func pollLoop() async {
        while !Task.isCancelled, currentStream.isLive {
            do {
                let pollStartedAt = Date()
                let page = try await repository.chatHistory(id: currentStream.id)
                mergePolled(page: page.messages, isComplete: page.nextCursor == nil, pollStartedAt: pollStartedAt)
            } catch {
                // Chat polling is best-effort.
            }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func heartbeatLoop() async {
        while !Task.isCancelled, currentStream.isLive {
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, currentStream.isLive else { return }
            do {
                viewerCount = try await repository.heartbeat(id: currentStream.id)
            } catch {
                // Presence is best-effort; the count just goes stale.
            }
        }
    }

    private func stateLoop() async {
        while !Task.isCancelled, currentStream.isLive {
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled else { return }
            do {
                let fresh = try await repository.stream(id: currentStream.id)
                // Find 431: adopt the whole confirmed stream while live,
                // so a host's title correction or emergency chat pause
                // reaches viewers on this poll -- the server already
                // enforces the mode on send, this makes it visible.
                currentStream = LiveSafetyPolicy.adopted(fresh: fresh, current: currentStream)
                if currentStream.status != .live {
                    await engine.disconnect()
                    return
                }
                // The stream object may not carry a maintained count; only
                // adopt it when the server reports one.
                if fresh.viewerCount > 0 { viewerCount = fresh.viewerCount }
            } catch {
                // State polling is best-effort.
            }
        }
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

    private func sendComment() {
        guard let attempt = chat.begin(streamId: currentStream.id) else { return }
        HapticEngine.shared.play(.selection)
        deliver(attempt)
    }

    private func sendCommentAgain(_ failedId: UUID) {
        guard let attempt = chat.beginAgain(failedId: failedId) else { return }
        HapticEngine.shared.play(.selection)
        deliver(attempt)
    }

    /// I07: the attempt owns the words, so the outcome can only settle that
    /// attempt. A failure holds the comment in the bar (no error string where
    /// the text used to be) and nothing typed since is read or written.
    private func deliver(_ attempt: LiveChatSendState.Attempt) {
        Task {
            do {
                let message = try await repository.sendChat(id: attempt.streamId, body: attempt.text)
                if chat.succeed(attempt) { mergeOwn(message) }
            } catch {
                let failure = (error as? LiveError) ?? .underlying(.invalidResponse)
                if chat.fail(attempt, message: failure.chatUserFacingMessage,
                             outcomeUnknown: failure.chatOutcomeUnknown) {
                    HapticEngine.shared.play(.failure)
                }
            }
        }
    }

    private func sendReaction(_ emoji: String) {
        HapticEngine.shared.play(.lightImpact)
        if emoji == "❤️" {
            let heart = FloatingHeart(xJitter: CGFloat.random(in: -24...24))
            hearts.append(heart)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                hearts.removeAll { $0.id == heart.id }
            }
        }
        Task { await repository.sendReaction(id: currentStream.id, emoji: emoji) }
    }

    private func toggleFollow() async {
        guard !followBusy else { return }
        guard !(await client.primaryOnlyEngagementIsPaused(.follow)) else { return }
        followBusy = true
        defer { followBusy = false }
        let following = isFollowing == true
        // Optimistic toggle; revert on failure.
        isFollowing = !following
        do {
            if following {
                isFollowing = try await repository.unfollowHost(actorId: currentStream.host.actorId) ?? false
            } else {
                isFollowing = try await repository.followHost(actorId: currentStream.host.actorId) ?? true
            }
        } catch {
            isFollowing = following
            errorMessage = (error as? LiveError)?.userFacingMessage ?? "Couldn't update the follow."
        }
    }

    // Moderation (moderator only; the sheet confirms first and shows
    // the returned error, so a refusal never dismisses as success).
    // Delete/mute/ban are the real server routes; there is no local
    // shadow state -- a deleted comment leaves the list only on the
    // server's acknowledgement, and the chat poll reconciles anyway.

    private func deleteMessage(_ message: LiveChatMessage) async -> String? {
        do {
            try await repository.deleteChatMessage(id: currentStream.id, messageId: message.id)
            comments.removeAll { $0.id == message.id }
            noticeMessage = "Comment deleted."
            return nil
        } catch {
            return (error as? LiveError)?.nonChatUserFacingMessage() ?? "Couldn't delete that comment."
        }
    }

    private func muteViewer(_ message: LiveChatMessage) async -> String? {
        do {
            try await repository.muteViewer(id: currentStream.id, actorId: message.actorId)
            noticeMessage = "Muted for 10 minutes."
            return nil
        } catch {
            return (error as? LiveError)?.nonChatUserFacingMessage() ?? "Couldn't mute that viewer."
        }
    }

    private func banViewer(_ message: LiveChatMessage) async -> String? {
        do {
            try await repository.banViewer(id: currentStream.id, actorId: message.actorId)
            noticeMessage = "Banned from this live."
            return nil
        } catch {
            return (error as? LiveError)?.nonChatUserFacingMessage() ?? "Couldn't ban that viewer."
        }
    }

    private func report(category: LiveReportCategory) async {
        do {
            try await repository.reportStream(id: currentStream.id, category: category.rawValue)
            reportSent = true
        } catch {
            errorMessage = (error as? LiveError)?.userFacingMessage ?? "Couldn't send that report."
        }
    }
}

/// Report categories accepted by the server (moderation repository
/// REPORT_CATEGORIES; the dedicated POST /v1/live/streams/:id/report
/// forwards them verbatim). "inappropriate" is NOT a server category.
enum LiveReportCategory: String, CaseIterable, Identifiable {
    case spam, harassment, impersonation, illegalContent = "illegal-content", privacy, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .spam: "Spam or scam"
        case .harassment: "Harassment or bullying"
        case .impersonation: "Impersonation"
        case .illegalContent: "Illegal content"
        case .privacy: "Privacy concern"
        case .other: "Something else"
        }
    }
}

// MARK: - Live chat bar (I07, viewer and host)

/// The one live-comment bar both rooms use: a field, a real tap Send beside
/// the keyboard's, and a card for every comment that did not get an
/// acknowledgement. The rules live in `LiveChatSendState`; this only draws
/// them, so the viewer and the host cannot drift apart again. No attach tray
/// and no dock: a live bar offering what live does not accept would be a lie.
struct LiveChatInputBar: View {
    @Binding var state: LiveChatSendState
    /// False while comments are off: the field and both sends stop, but a held
    /// comment stays readable and discardable.
    var enabled: Bool
    var showsCommentsOff = false
    var inputIdentifier: String
    var sendIdentifier: String
    var onSend: () -> Void
    var onSendAgain: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            ForEach(state.failed) { held in
                failedCard(held)
            }
            HStack(spacing: ModulaSpacing.xs) {
                TextField("Add a comment…", text: Binding(get: { state.draft }, set: { state.draft = $0 }))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    // A minimum, not the old fixed 42 pt: larger text grows the
                    // field instead of clipping inside it.
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .modulaGlass(in: Capsule(), interactive: false)
                    .submitLabel(.send)
                    .onSubmit { if enabled { onSend() } }
                    .disabled(!enabled)
                    .accessibilityIdentifier(inputIdentifier)
                if showsCommentsOff {
                    Text("Comments off")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                } else {
                    sendButton
                }
            }
        }
        .padding(.horizontal, ModulaSpacing.sm)
        .padding(.bottom, 10)
        .padding(.top, ModulaSpacing.xs)
    }

    private var sendButton: some View {
        Button(action: onSend) {
            ZStack {
                Circle().fill(Color.white.opacity(state.canSend && enabled ? 1 : 0.3))
                if state.inFlight != nil {
                    ProgressView().tint(.black).controlSize(.small)
                } else {
                    Image(systemName: "arrow.up")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                }
            }
            .frame(width: 36, height: 36)
            .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled || !state.canSend)
        .accessibilityLabel(state.inFlight != nil ? "Sending comment" : "Send comment")
        .accessibilityIdentifier(sendIdentifier)
    }

    private func failedCard(_ held: LiveChatSendState.Failed) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
            Text(held.text)
                .font(.subheadline)
                .foregroundStyle(.white)
                .textSelection(.enabled)
            Text(held.message)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.8))
            HStack(spacing: ModulaSpacing.sm) {
                if !held.outcomeUnknown {
                    Button("Send again") { onSendAgain(held.id) }
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .disabled(!enabled || state.inFlight != nil)
                    // Only into an empty field, so this can never be the tap
                    // that loses the next comment.
                    Button("Edit") { _ = state.restoreForEditing(failedId: held.id) }
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .disabled(!enabled || !state.trimmedDraft.isEmpty)
                }
                Button("Discard", role: .destructive) { state.discard(failedId: held.id) }
                    .frame(minHeight: ModulaLayout.minimumTouch)
                Spacer(minLength: 0)
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.plain)
            .foregroundStyle(.white)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, ModulaSpacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.comment.failed")
    }
}

/// Find 435: an ambient waiting room in place of a bare spinner, built
/// only from signals this screen really holds — the join phase, the
/// room's own participant count, the heartbeat viewer count when the
/// server has reported one, and how long the wait has actually lasted.
/// A count the server has not reported is said to be unreported, never
/// shown as zero people watching.
struct LiveWaitingRoomView: View {
    let stream: LiveStream
    let state: LiveWaitingRoomState
    let viewerCount: Int?
    let remoteParticipantCount: Int
    let isConnected: Bool
    let waitingSince: Date?
    var onRetry: () -> Void
    var onLeave: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hostName: String { stream.host.displayName ?? stream.host.handle }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // A still, soft field under Reduce Motion; the slow drift is
            // decoration only and carries no information.
            TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: reduceMotion)) { context in
                let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
                Circle()
                    .fill(RadialGradient(colors: [Color.indigo.opacity(0.55), Color.teal.opacity(0.18), .clear],
                                         center: .center, startRadius: 10, endRadius: 240))
                    .frame(width: 480, height: 480)
                    .offset(x: reduceMotion ? 0 : sin(t / 7) * 26,
                            y: reduceMotion ? -40 : -40 + cos(t / 9) * 18)
                    .blur(radius: 30)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            ScrollView {
                VStack(spacing: ModulaSpacing.md) {
                    Spacer(minLength: 46)
                    VStack(spacing: ModulaSpacing.xs) {
                        Text(stream.displayTitle)
                            .font(.title3.weight(.semibold)).foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                        Text(stream.host.handle.isEmpty ? hostName : "\(hostName) · @\(stream.host.handle)")
                            .font(.subheadline).foregroundStyle(.white.opacity(0.75))
                        if let startedAt = stream.startedAt {
                            Text("Live since \(startedAt.formatted(date: .omitted, time: .shortened))")
                                .font(.caption).foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    VStack(spacing: ModulaSpacing.xs) {
                        Text(state.headline).font(.headline).foregroundStyle(.white)
                        Text(state.detail)
                            .font(.subheadline).foregroundStyle(.white.opacity(0.8))
                            .multilineTextAlignment(.center)
                    }
                    .accessibilityElement(children: .combine)
                    // Outside the combined element: a per-second text
                    // inside it would keep re-announcing the whole room.
                    if let waitingSince, !state.canRetry {
                        TimelineView(.periodic(from: waitingSince, by: 1)) { context in
                            let seconds = max(0, Int(context.date.timeIntervalSince(waitingSince)))
                            Text(seconds < 5 ? "Just started" : "Waiting \(seconds) seconds")
                                .font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                        }
                    }

                    HStack(spacing: ModulaSpacing.sm) {
                        ForEach(state.steps) { step in
                            VStack(spacing: 5) {
                                Image(systemName: symbol(step.state))
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(colour(step.state))
                                Text(step.title).font(.caption2.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.8))
                            }
                            .frame(maxWidth: .infinity)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(step.title): \(spoken(step.state))")
                        }
                    }
                    .padding(ModulaSpacing.sm)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                        Label(presenceLine, systemImage: "person.2")
                        Label(viewerLine, systemImage: "eye")
                    }
                    .font(.subheadline).foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(ModulaSpacing.sm)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    if state.canRetry {
                        Button("Try again", action: onRetry)
                            .buttonStyle(.modulaPrimary)
                            .frame(minHeight: ModulaLayout.minimumTouch)
                            .accessibilityIdentifier("live.waiting.retry")
                    }
                    Button("Leave", role: .cancel, action: onLeave)
                        .buttonStyle(.bordered)
                        .tint(.white)
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .accessibilityIdentifier("live.waiting.leave")
                    Spacer(minLength: 40)
                }
                .padding(.horizontal, ModulaSpacing.md)
            }
        }
        .accessibilityIdentifier("live.waiting")
    }

    private var presenceLine: String {
        guard isConnected else { return "Room presence is known once you are connected" }
        switch remoteParticipantCount {
        case 0: return "No one else is connected to the room yet"
        case 1: return "1 other person is connected to the room"
        default: return "\(remoteParticipantCount) other people are connected to the room"
        }
    }

    private var viewerLine: String {
        guard let viewerCount else { return "Viewer count not reported yet" }
        return viewerCount == 1 ? "About 1 watching" : "About \(viewerCount) watching"
    }

    private func symbol(_ state: LiveWaitingRoomState.StepState) -> String {
        switch state {
        case .done: "checkmark.circle.fill"
        case .current: "circle.dotted"
        case .pending: "circle"
        case .failed: "exclamationmark.circle.fill"
        }
    }

    private func colour(_ state: LiveWaitingRoomState.StepState) -> Color {
        switch state {
        case .done: .teal
        case .current: .white
        case .pending: .white.opacity(0.35)
        case .failed: .red
        }
    }

    private func spoken(_ state: LiveWaitingRoomState.StepState) -> String {
        switch state {
        case .done: "done"
        case .current: "in progress"
        case .pending: "not yet"
        case .failed: "failed"
        }
    }
}
