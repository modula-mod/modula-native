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
    @State private var draft = ""
    @State private var viewerCount: Int?
    @State private var isFollowing: Bool?
    @State private var errorMessage: String?
    @State private var showReport = false
    @State private var reportSent = false
    @State private var followBusy = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        .statusBarHidden(currentStream.isLive)
        .accessibilityIdentifier("live.viewer")
    }

    // MARK: - Live

    private var liveBody: some View {
        ZStack {
            if let track = engine.remoteVideoTrack {
                SwiftUIVideoView(track)
                    .ignoresSafeArea()
            } else {
                Color.black.ignoresSafeArea()
                ProgressView("Joining live…")
                    .tint(.white)
                    .foregroundStyle(.white)
            }
            LinearGradient(colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.red.opacity(0.7), in: Capsule())
                }
                Spacer()
                HStack(alignment: .bottom) {
                    commentsList
                    Spacer(minLength: 12)
                    reactionBar
                }
                .padding(.horizontal, ModulaSpacing.sm)
                inputBar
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
                Button("Report this live", systemImage: "flag") { showReport = true }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .modulaGlass(in: Circle(), interactive: true)
            }
            .accessibilityIdentifier("live.viewer.more")
            ModulaCloseButton(title: "Close", foreground: .white, identifier: "live.viewer.close", action: onClose)
        }
        .padding(.horizontal, ModulaSpacing.sm)
        .padding(.top, ModulaSpacing.xs)
    }

    private var followButton: some View {
        Button {
            Task { await toggleFollow() }
        } label: {
            Text(isFollowing == true ? "Following" : "Follow")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 30)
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
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
                        .id(comment.id)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .frame(maxWidth: 280, maxHeight: 260)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.3)], startPoint: .top, endPoint: .bottom))
            .onChange(of: comments.count) { _, _ in
                if let last = comments.filter({ !$0.isDeleted }).last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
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
        HStack(spacing: ModulaSpacing.xs) {
            TextField("Add a comment…", text: $draft)
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 42)
                .modulaGlass(in: Capsule(), interactive: false)
                .submitLabel(.send)
                .onSubmit(sendComment)
                .disabled(currentStream.chatMode == .off)
                .accessibilityIdentifier("live.viewer.comment.input")
            if currentStream.chatMode == .off {
                Text("Comments off")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .padding(.horizontal, ModulaSpacing.sm)
        .padding(.bottom, 10)
        .padding(.top, ModulaSpacing.xs)
    }

    // MARK: - Ended

    private var endedBody: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "dot.radiowaves.left.and.right.slash").font(.system(size: 56)).foregroundStyle(.white.opacity(0.8))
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
        do {
            let token = try await repository.token(id: currentStream.id, role: "subscriber")
            try await engine.connect(url: token.url, token: token.token, publish: false)
            viewerCount = try await repository.heartbeat(id: currentStream.id)
        } catch {
            errorMessage = (error as? LiveError)?.userFacingMessage
                ?? "Couldn't join this live. Try again."
        }
    }

    private func pollLoop() async {
        while !Task.isCancelled, currentStream.isLive {
            do {
                let page = try await repository.chatHistory(id: currentStream.id)
                merge(messages: page.messages)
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
                if fresh.status != .live {
                    currentStream = fresh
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

    private func merge(messages: [LiveChatMessage]) {
        var byId = Dictionary(uniqueKeysWithValues: comments.map { ($0.id, $0) })
        for message in messages { byId[message.id] = message }
        var merged = Array(byId.values)
        merged.sort { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
        if merged.count > 100 { merged.removeFirst(merged.count - 100) }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { comments = merged }
    }

    private func sendComment() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        Task {
            do {
                let message = try await repository.sendChat(id: currentStream.id, body: text)
                merge(messages: [message])
            } catch {
                errorMessage = (error as? LiveError)?.userFacingMessage ?? "Couldn't send that comment."
            }
        }
        HapticEngine.shared.play(.selection)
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
