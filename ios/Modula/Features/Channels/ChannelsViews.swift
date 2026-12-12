import SwiftUI
import PhotosUI
import AVFoundation
import AVKit
import UIKit

// P4 — Broadcast channels views: list, detail, composer, create.
// Followers react and vote but cannot reply: there is no reply composer,
// comment field or reply affordance anywhere in this file — that is the
// product rule, not a missing piece.

struct ChannelRouteView: View {
    let route: ChannelRoute

    var body: some View {
        if !ChannelFeatureFlags.isEnabled {
            DevelopmentRouteView(title: "Channels", symbol: "megaphone")
        } else {
            switch route {
            case .list:
                ChannelsScreen()
            case .channel(let id):
                ChannelDetailView(channelID: id)
            case .create:
                ChannelCreateView()
            }
        }
    }
}

// MARK: - Channels list

struct ChannelsScreen: View {
    @Environment(AppEnvironment.self) private var app
    @State private var showCreate = false

    private var store: ChannelsStore { app.channels }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                header
                if !ChannelAPIFeatureFlags.isEnabled {
                    ModulaEmptyState(
                        title: "Broadcast channels are not available yet.",
                        message: "The server side is still being built. This screen will light up when the channel routes land — nothing here is placeholder data.",
                        symbol: "megaphone"
                    )
                    .padding(.top, 28)
                    .accessibilityIdentifier("channels.unavailable")
                } else {
                    switch store.channelsState {
                    case .loading where store.channels.isEmpty:
                        ProgressView()
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 40)
                            .accessibilityIdentifier("channels.loading")
                    case .failed(let message) where store.channels.isEmpty:
                        ModulaErrorState(message: message) {
                            Task { await store.refreshChannels() }
                        }
                        .padding(.top, 40)
                        .accessibilityIdentifier("channels.error")
                    case _ where store.channels.isEmpty:
                        ModulaEmptyState(
                            title: "No channels yet.",
                            message: "Be the first to open a broadcast channel.",
                            symbol: "megaphone"
                        )
                        .padding(.top, 28)
                        .accessibilityIdentifier("channels.empty")
                    default:
                        channelSections
                    }
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 24)
        }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .navigationTitle("Channels")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showCreate = true
                } label: {
                    Label("New channel", systemImage: "plus")
                }
                .disabled(!ChannelAPIFeatureFlags.isEnabled)
                .accessibilityIdentifier("channels.create")
            }
        }
        .task { await store.loadChannelsIfNeeded() }
        .refreshable { await store.refreshChannels() }
        .sheet(isPresented: $showCreate) {
            NavigationStack {
                ChannelCreateView()
            }
        }
        .overlay(alignment: .bottom) {
            if let message = store.actionError {
                ModulaErrorBanner(message: message, identifier: "channels.banner") {
                    store.clearActionError()
                }
            }
        }
        .accessibilityIdentifier("channels.list")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Channels")
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Text("Announcements from creators you follow. React and vote — replies are off by design.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var channelSections: some View {
        VStack(alignment: .leading, spacing: 24) {
            let mine = store.channels.filter { $0.isOwner }
            let following = store.channels.filter { !$0.isOwner && $0.isFollowing }
            let discover = store.channels.filter { !$0.isOwner && !$0.isFollowing }
            if !mine.isEmpty {
                channelSection(title: "Your channels", channels: mine)
            }
            if !following.isEmpty {
                channelSection(title: "Following", channels: following)
            }
            if !discover.isEmpty {
                channelSection(title: "Discover", channels: discover)
            }
        }
    }

    private func channelSection(title: String, channels: [BroadcastChannel]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            ForEach(channels) { channel in
                ChannelRow(channel: channel)
            }
        }
    }
}

struct ChannelRow: View {
    @Environment(AppEnvironment.self) private var app
    let channel: BroadcastChannel

    var body: some View {
        Button {
            app.navigation.open(.channel(.channel(channel.id)))
        } label: {
            HStack(alignment: .top, spacing: 12) {
                ChannelAvatar(channel: channel, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    if let description = channel.description {
                        Text(description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    HStack(spacing: 8) {
                        Label("\(channel.followerCount) followers", systemImage: "person.2")
                        if channel.isOwner {
                            Text("Yours")
                                .font(.caption.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.15))
                                .clipShape(Capsule())
                        } else if channel.isFollowing {
                            Text("Following")
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("channels.row.\(channel.id)")
    }
}

struct ChannelAvatar: View {
    let channel: BroadcastChannel
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.accentColor.opacity(0.18))
                .frame(width: size, height: size)
            Image(systemName: "megaphone.fill")
                .font(.system(size: size * 0.4))
                .foregroundStyle(.accent)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Channel detail

struct ChannelDetailView: View {
    @Environment(AppEnvironment.self) private var app
    let channelID: String
    @State private var showComposer = false

    private var store: ChannelsStore { app.channels }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if let channel = store.channel(id: channelID) {
                    detailHeader(channel)
                }
                if ChannelAPIFeatureFlags.isEnabled {
                    postsSection
                } else {
                    ModulaEmptyState(
                        title: "Broadcast channels are not available yet.",
                        message: "The server side is still being built.",
                        symbol: "megaphone"
                    )
                    .padding(.top, 28)
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 24)
        }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .navigationTitle(store.channel(id: channelID)?.title ?? "Channel")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await store.loadChannelIfNeeded(channelID)
            await store.loadPostsIfNeeded(channelID)
        }
        .refreshable {
            await store.loadChannelIfNeeded(channelID)
            await store.refreshPosts(channelID)
        }
        .sheet(isPresented: $showComposer) {
            if let channel = store.channel(id: channelID) {
                NavigationStack {
                    ChannelComposerSheet(channel: channel)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let message = store.actionError {
                ModulaErrorBanner(message: message, identifier: "channels.banner") {
                    store.clearActionError()
                }
            }
        }
        .accessibilityIdentifier("channels.detail")
    }

    private func detailHeader(_ channel: BroadcastChannel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                ChannelAvatar(channel: channel, size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.title)
                        .font(.title3.bold())
                        .accessibilityAddTraits(.isHeader)
                    if let owner = channel.owner {
                        Text("by \(owner.displayName) (@\(owner.handle))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        Label("Public channel", systemImage: "globe")
                        Text("·")
                            .accessibilityHidden(true)
                        Text("\(channel.followerCount) followers")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
            }
            if let description = channel.description {
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                if channel.isOwner {
                    Text("This is your channel")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                } else {
                    Button {
                        Task { await store.toggleFollow(channel) }
                    } label: {
                        Label(channel.isFollowing ? "Following" : "Follow", systemImage: channel.isFollowing ? "checkmark" : "plus")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.modulaOnPrimary)
                    .modulaPrimaryCTA()
                    .disabled(store.followBusyID == channel.id)
                    .accessibilityIdentifier("channels.follow")
                }
                Spacer()
                if channel.canPost {
                    Button {
                        showComposer = true
                    } label: {
                        Label("Post", systemImage: "square.and.pencil")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("channels.compose")
                }
            }
            if !channel.canPost && !channel.isOwner {
                Text("Only the channel owner can post here. Followers react and vote.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var postsSection: some View {
        let state = store.postsState(for: channelID)
        return VStack(alignment: .leading, spacing: 12) {
            switch state.loadState {
            case .loading where state.posts.isEmpty:
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 40)
                    .accessibilityIdentifier("channels.posts.loading")
            case .failed(let message) where state.posts.isEmpty:
                ModulaErrorState(message: message) {
                    Task { await store.refreshPosts(channelID) }
                }
                .padding(.top, 40)
                .accessibilityIdentifier("channels.posts.error")
            case _ where state.posts.isEmpty:
                ModulaEmptyState(
                    title: "No announcements yet.",
                    message: "When the creator posts, it will show up here.",
                    symbol: "megaphone"
                )
                .padding(.top, 28)
                .accessibilityIdentifier("channels.posts.empty")
            default:
                ForEach(state.posts) { post in
                    ChannelPostRow(channelID: channelID, post: post)
                    Divider()
                }
                if state.nextCursor != nil {
                    Button("Load more") {
                        Task { await store.loadMorePosts(channelID) }
                    }
                    .disabled(state.loadState == .loadingMore)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .accessibilityIdentifier("channels.posts.more")
                }
            }
        }
    }
}

// MARK: - Channel post row (react / vote only — no replies)

struct ChannelPostRow: View {
    @Environment(AppEnvironment.self) private var app
    let channelID: String
    let post: ChannelPost

    private var store: ChannelsStore { app.channels }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let author = post.author {
                    Text(author.displayName)
                        .font(.subheadline.bold())
                    Text("@\(author.handle)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Label(post.kind.title, systemImage: post.kind.symbol)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let createdAt = post.createdAt {
                Text(createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            if let text = post.text {
                Text(text)
                    .font(.body)
            }
            ForEach(post.media) { media in
                ChannelMediaView(media: media)
            }
            if let poll = post.poll {
                ChannelPollView(channelID: channelID, post: post, poll: poll)
            }
            reactionRow
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("channels.post.\(post.id)")
    }

    private var reactionRow: some View {
        HStack(spacing: 6) {
            ForEach(ChannelReaction.allCases, id: \.self) { reaction in
                let count = post.reactionCount(for: reaction.rawValue)
                let selected = post.viewerReaction == reaction.rawValue
                Button {
                    Task { await store.toggleReaction(channelID: channelID, postID: post.id, type: reaction.rawValue) }
                } label: {
                    HStack(spacing: 4) {
                        Text(reaction.glyph)
                        if count > 0 {
                            Text("\(count)")
                                .font(.caption.bold())
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(selected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.1))
                    .clipShape(Capsule())
                    .overlay(
                        Capsule().stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .disabled(store.reactBusyID == post.id)
                .accessibilityLabel("\(reaction.label) reaction\(count > 0 ? ", \(count)" : "")")
            }
            Spacer()
            if post.totalReactions > 0 {
                Text("\(post.totalReactions) reactions")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Poll (reuses the P6 SocialPostPoll model and its tallies)

struct ChannelPollView: View {
    @Environment(AppEnvironment.self) private var app
    let channelID: String
    let post: ChannelPost
    let poll: SocialPostPoll

    private var store: ChannelsStore { app.channels }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let question = poll.question, question != post.text {
                Text(question)
                    .font(.subheadline.bold())
            }
            let percentages = poll.percentages()
            ForEach(poll.options) { option in
                let percent = percentages[option.id] ?? 0
                let voted = poll.viewerVotes.contains(option.id)
                let isLeader = poll.leaders.contains(option.id)
                Button {
                    guard canVote else { return }
                    Task { await store.vote(channelID: channelID, postID: post.id, optionID: option.id) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(option.text)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                if voted {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.accent)
                                }
                                if isLeader && poll.totalVotes > 0 {
                                    Image(systemName: "crown.fill")
                                        .foregroundStyle(.secondary)
                                }
                            }
                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.secondary.opacity(0.15))
                                    Capsule()
                                        .fill(voted ? Color.accentColor : Color.accentColor.opacity(0.55))
                                        .frame(width: max(4, proxy.size.width * poll.fraction(for: option)))
                                }
                            }
                            .frame(height: 6)
                        }
                        Text("\(percent)%")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }
                    .padding(10)
                    .background(Color.secondary.opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .disabled(!canVote || store.voteBusyID == post.id)
            }
            HStack {
                Text("\(poll.totalVotes) votes")
                if poll.isClosed() {
                    Text("· Final results")
                } else if let closesAt = poll.closesAt {
                    Text("· Closes \(closesAt.formatted(date: .abbreviated, time: .shortened))")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("channels.poll.\(post.id)")
    }

    private var canVote: Bool {
        ChannelAPIFeatureFlags.isEnabled && !poll.isClosed()
    }
}

// MARK: - Media (photo / video / voice note)

struct ChannelMediaView: View {
    let media: SocialPostMedia

    var body: some View {
        switch media.kind.lowercased() {
        case let kind where kind.contains("audio"):
            if let url = media.url {
                ChannelVoiceNoteRow(url: url, duration: media.duration)
            }
        case let kind where kind.contains("video"):
            ChannelVideoView(media: media)
        default:
            if let url = media.url ?? media.thumbnailURL {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    case .failure:
                        Label("Photo unavailable", systemImage: "photo")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    default:
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    }
                }
                .accessibilityLabel(media.altText ?? "Channel photo")
            }
        }
    }
}

struct ChannelVideoView: View {
    let media: SocialPostMedia
    @State private var player: AVPlayer?
    @State private var isPlaying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let player, isPlaying {
                VideoPlayer(player: player)
                    .frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else if let thumbnail = media.thumbnailURL {
                AsyncImage(url: thumbnail) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    default:
                        Rectangle()
                            .fill(Color.secondary.opacity(0.15))
                            .frame(height: 180)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                .overlay(alignment: .center) {
                    playButton
                }
            } else {
                playButton
                    .frame(maxWidth: .infinity)
                    .frame(height: 120)
                    .background(Color.secondary.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            if let duration = media.duration {
                Text("Video · \(Self.durationLabel(duration))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var playButton: some View {
        Button {
            guard let url = media.url else { return }
            let player = AVPlayer(url: url)
            self.player = player
            isPlaying = true
            player.play()
        } label: {
            Image(systemName: "play.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.white)
                .shadow(radius: 4)
        }
        .buttonStyle(.plain)
        .disabled(media.url == nil)
        .accessibilityLabel("Play video")
    }

    static func durationLabel(_ duration: TimeInterval) -> String {
        let total = Int(duration.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

@MainActor @Observable
final class ChannelVoiceNotePlayer {
    private var player: AVPlayer?
    private(set) var isPlaying = false
    private(set) var elapsed: TimeInterval = 0
    private var timeObserver: Any?

    func toggle(url: URL) {
        if isPlaying {
            player?.pause()
            isPlaying = false
            return
        }
        if player == nil {
            let player = AVPlayer(url: url)
            self.player = player
            // End-of-playback is detected in the periodic observer below, not
            // via a NotificationCenter observer: the observer token would
            // otherwise live in the notification centre for the process life
            // (one registration per player, never removed).
            timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
                Task { @MainActor in
                    guard let self else { return }
                    self.elapsed = time.seconds
                    if let duration = self.player?.currentItem?.duration.seconds,
                       duration.isFinite, duration > 0, time.seconds >= duration {
                        self.isPlaying = false
                        self.elapsed = 0
                        self.player?.seek(to: .zero)
                    }
                }
            }
        }
        player?.play()
        isPlaying = true
    }

    func stop() {
        player?.pause()
        isPlaying = false
    }
}

struct ChannelVoiceNoteRow: View {
    let url: URL
    let duration: TimeInterval?
    @State private var player = ChannelVoiceNotePlayer()

    var body: some View {
        HStack(spacing: 10) {
            Button {
                player.toggle(url: url)
            } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "Pause voice note" : "Play voice note")
            Image(systemName: "waveform")
                .foregroundStyle(.secondary)
            Text("Voice note")
                .font(.subheadline)
            Spacer()
            Text(durationLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(10)
        .background(Color.secondary.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var durationLabel: String {
        if player.isPlaying, player.elapsed > 0 {
            return ChannelVideoView.durationLabel(player.elapsed)
        }
        guard let duration else { return "" }
        return ChannelVideoView.durationLabel(duration)
    }
}

// MARK: - Voice recording (composer)

@MainActor @Observable
final class ChannelVoiceRecorder {
    private(set) var isRecording = false
    private(set) var elapsed: TimeInterval = 0
    private(set) var recordingURL: URL?
    private(set) var errorMessage: String?
    private var recorder: AVAudioRecorder?
    private var timer: Timer?

    func startRecording() {
        errorMessage = nil
        let session = AVAudioSession.sharedInstance()
        session.requestRecordPermission { [weak self] granted in
            Task { @MainActor in
                guard let self else { return }
                guard granted else {
                    self.errorMessage = "Microphone access is needed to record a voice note."
                    return
                }
                self.beginRecording(session: session)
            }
        }
    }

    private func beginRecording(session: AVAudioSession) {
        do {
            try session.setCategory(.playAndRecord, mode: .default)
            try session.setActive(true)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("channel-voice-\(UUID().uuidString).m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            ]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            self.recorder = recorder
            recordingURL = url
            elapsed = 0
            recorder.record()
            isRecording = true
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let recorder = self.recorder else { return }
                    self.elapsed = recorder.currentTime
                }
            }
        } catch {
            errorMessage = "Could not start recording. Try again."
        }
    }

    func stopRecording() {
        timer?.invalidate()
        timer = nil
        recorder?.stop()
        recorder = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false)
    }

    func discard() {
        stopRecording()
        if let url = recordingURL {
            try? FileManager.default.removeItem(at: url)
        }
        recordingURL = nil
        elapsed = 0
    }
}

// MARK: - Create channel

struct ChannelCreateView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var description = ""
    @State private var isCreating = false

    private var store: ChannelsStore { app.channels }
    private var canCreate: Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.count <= 80 && description.count <= 280 && !isCreating
    }

    var body: some View {
        Form {
            Section("Channel") {
                TextField("Channel name", text: $title)
                    .accessibilityIdentifier("channels.create.title")
                TextField("What is this channel about? (optional)", text: $description, axis: .vertical)
                    .lineLimit(3...)
                    .accessibilityIdentifier("channels.create.description")
            }
            Section {
                Text("This is a public channel: anyone can read it, even without following or signing in. It is not private and not end-to-end encrypted. Only you can post; followers react and vote, they cannot reply. Followers are not shown to each other or to you — only the follower count.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let message = store.actionError {
                Section {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("New channel")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Create") {
                    Task {
                        isCreating = true
                        defer { isCreating = false }
                        let created = await store.createChannel(
                            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                            description: description.trimmingCharacters(in: .whitespacesAndNewlines)
                        )
                        if let created {
                            dismiss()
                            app.navigation.open(.channel(.channel(created.id)))
                        }
                    }
                }
                .disabled(!canCreate)
                .accessibilityIdentifier("channels.create.confirm")
            }
        }
    }
}

// MARK: - Composer (owner only)

struct ChannelComposerSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    let channel: BroadcastChannel

    @State private var kind: ChannelPostKind = .text
    @State private var text = ""
    @State private var pollDraft = ChannelPollDraft.empty()
    @State private var pollDuration: TimeInterval = 24 * 60 * 60
    @State private var photoSelection: PhotosPickerItem?
    @State private var videoSelection: PhotosPickerItem?
    @State private var attachments: [ChannelComposerAttachment] = []
    @State private var recorder = ChannelVoiceRecorder()
    @State private var isPosting = false
    @State private var postError: String?

    private var store: ChannelsStore { app.channels }

    private var textLimit: Int { kind == .poll ? 200 : 5000 }

    private var canPost: Bool {
        guard !isPosting else { return false }
        switch kind {
        case .text:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && trimmed.count <= 5000
        case .photo, .video:
            return !attachments.isEmpty && text.count <= 5000
        case .voiceNote:
            return recorder.recordingURL != nil && text.count <= 5000
        case .poll:
            var draft = pollDraft
            draft.question = text
            return draft.isValid
        }
    }

    var body: some View {
        Form {
            Section("Announce to \(channel.title)") {
                ModulaSegmentedControl(
                    "Post type", selection: $kind,
                    options: [ChannelPostKind.text, .photo, .video, .voiceNote, .poll],
                    symbol: { $0.symbol },
                    title: { $0.title }
                )
                .accessibilityIdentifier("channels.composer.kind")
                Label("Public — anyone can read this", systemImage: "globe")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("channels.composer.public")
                TextEditor(text: $text)
                    .frame(minHeight: 90)
                    .accessibilityIdentifier("channels.composer.text")
                Text("\(text.count)/\(textLimit)")
                    .font(.caption)
                    .foregroundStyle(text.count > textLimit ? .red : .secondary)
            }
            if kind == .poll {
                pollEditor
            }
            if kind == .photo || kind == .video {
                mediaSection
            }
            if kind == .voiceNote {
                voiceSection
            }
            if let postError {
                Section {
                    Text(postError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("New announcement")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            recorder.stopRecording()
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Post") {
                    Task { await post() }
                }
                .disabled(!canPost)
                .accessibilityIdentifier("channels.composer.post")
            }
        }
        .onChange(of: photoSelection) { _, item in
            guard let item else { return }
            Task { await loadAttachment(item, kind: .image) }
        }
        .onChange(of: videoSelection) { _, item in
            guard let item else { return }
            Task { await loadAttachment(item, kind: .video) }
        }
    }

    private var pollEditor: some View {
        Section("Poll options") {
            ForEach(pollDraft.options.indices, id: \.self) { index in
                TextField("Option \(index + 1) (max 25 characters)", text: $pollDraft.options[index])
                    .accessibilityIdentifier("channels.composer.poll.option.\(index)")
            }
            .onDelete { offsets in
                guard pollDraft.options.count > 2 else { return }
                pollDraft.options.remove(atOffsets: offsets)
            }
            if pollDraft.options.count < 4 {
                Button("Add option") {
                    pollDraft.options.append("")
                }
            }
            ModulaSegmentedControl(
                "Closes in", selection: $pollDuration,
                segments: [
                    (60 * 60, "1 hour"),
                    (24 * 60 * 60, "1 day"),
                    (3 * 24 * 60 * 60, "3 days"),
                    (7 * 24 * 60 * 60, "7 days"),
                ]
            )
            Text("2–4 options, 25 characters each. Followers can change their vote until the poll closes.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var mediaSection: some View {
        Section(kind == .photo ? "Photo" : "Video") {
            if kind == .photo {
                PhotosPicker(selection: $photoSelection, matching: .images) {
                    Label("Choose a photo", systemImage: "photo")
                }
                .accessibilityIdentifier("channels.composer.photo")
            } else {
                PhotosPicker(selection: $videoSelection, matching: .videos) {
                    Label("Choose a video", systemImage: "video")
                }
                .accessibilityIdentifier("channels.composer.video")
            }
            ForEach(attachments) { attachment in
                HStack {
                    if let image = attachment.previewImage {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    Text(attachment.filename)
                        .font(.subheadline)
                    Spacer()
                    Button {
                        attachments.removeAll { $0.id == attachment.id }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Photos and videos are uploaded when you post.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var voiceSection: some View {
        Section("Voice note") {
            HStack {
                Button {
                    if recorder.isRecording {
                        recorder.stopRecording()
                    } else {
                        recorder.startRecording()
                    }
                } label: {
                    Label(
                        recorder.isRecording ? "Stop recording" : (recorder.recordingURL == nil ? "Record" : "Record again"),
                        systemImage: recorder.isRecording ? "stop.circle.fill" : "mic.circle.fill"
                    )
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("channels.composer.voice.record")
                Spacer()
                if recorder.isRecording || recorder.elapsed > 0 {
                    Text(ChannelVideoView.durationLabel(recorder.elapsed))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if let error = recorder.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if recorder.recordingURL != nil && !recorder.isRecording {
                Button("Discard recording", role: .destructive) {
                    recorder.discard()
                }
            }
            Text("Voice notes play inline in the channel. Keep it short — the server caps audio at 50 MB.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func loadAttachment(_ item: PhotosPickerItem, kind: CreationMedia.Kind) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self), !data.isEmpty else {
                postError = "Could not read that file. Try another one."
                return
            }
            let filename = kind == .image ? "channel-photo.jpg" : "channel-video.mp4"
            let mimeType = kind == .image ? "image/jpeg" : "video/mp4"
            // One media object per announcement (the server model): a new
            // pick replaces the previous one rather than accumulating.
            attachments = [ChannelComposerAttachment(data: data, kind: kind, mimeType: mimeType, filename: filename)]
        } catch {
            postError = "Could not read that file. Try another one."
        }
    }

    private func post() async {
        postError = nil
        isPosting = true
        defer { isPosting = false }
        do {
            var media: ChannelMediaUpload?
            if let attachment = attachments.first {
                let url = try await store.uploadMediaURL(
                    data: attachment.data, kind: attachment.kind,
                    mimeType: attachment.mimeType, filename: attachment.filename
                )
                media = ChannelMediaUpload(url: url, mimeType: attachment.mimeType, durationSeconds: nil)
            }
            if let voiceURL = recorder.recordingURL, kind == .voiceNote {
                let byteCount = (try? FileManager.default.attributesOfItem(atPath: voiceURL.path)[.size] as? Int) ?? 0
                let url = try await store.uploadMediaFileURL(
                    url: voiceURL, kind: .audio, mimeType: "audio/mp4",
                    filename: "voice-note.m4a", byteCount: byteCount, duration: recorder.elapsed
                )
                // Voice notes require a whole-second duration of at least 1.
                media = ChannelMediaUpload(url: url, mimeType: "audio/mp4", durationSeconds: max(1, Int(recorder.elapsed.rounded())))
            }
            var poll: ChannelPollDraft?
            if kind == .poll {
                pollDraft.question = text
                pollDraft.closesAt = Date().addingTimeInterval(pollDuration)
                poll = pollDraft
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let posted = await store.postAnnouncement(
                channelID: channel.id,
                text: trimmed.isEmpty ? nil : trimmed,
                kind: kind,
                media: media,
                poll: poll
            )
            if posted != nil {
                recorder.discard()
                dismiss()
            } else {
                postError = store.actionError ?? "Could not post. Try again."
            }
        } catch {
            postError = (error as? APIError)?.userFacingMessage ?? "Upload failed. Try again."
        }
    }
}

struct ChannelComposerAttachment: Identifiable {
    let id = UUID()
    let data: Data
    let kind: CreationMedia.Kind
    let mimeType: String
    let filename: String

    var previewImage: UIImage? {
        kind == .image ? UIImage(data: data) : nil
    }
}
