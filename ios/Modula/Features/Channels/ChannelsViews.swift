import SwiftUI
import AVFoundation
import AVKit

// Broadcast channels, real v1: list, channel page, composer, create, edit.
// Followers react and vote but cannot reply: there is no reply composer,
// comment field or reply affordance anywhere in this file — that is the
// product rule, not a missing piece.
//
// What v1 deliberately does not offer, because the server does not have it
// or it is not production-real: private channels, search, unread, mute,
// channel notifications, and uploading photo/video/voice announcements
// (a media message that already exists still renders). No decorative
// motion either, so there is nothing for Reduce Motion to undo.

extension AppEnvironment {
    /// Why channel writes are paused right now, or nil when they are not.
    /// The repository refuses the same writes again before any request, so
    /// an identity switch mid-sheet can never misattribute one.
    var channelsMutationBlock: String? {
        if !auth.isSignedIn { return ChannelsClientError.signedOut.message }
        if actingActor.isActingAsNonPrimary { return ChannelsClientError.actingAsNonPrimary.message }
        return nil
    }
}

func channelCountLabel(_ count: Int, _ singular: String, _ plural: String) -> String {
    "\(count) \(count == 1 ? singular : plural)"
}

struct ChannelRouteView: View {
    let route: ChannelRoute

    var body: some View {
        if !ChannelFeatureFlags.isEnabled || !ChannelAPIFeatureFlags.isEnabled {
            ScrollView {
                ModulaEmptyState(
                    title: "Channels are turned off on this device.",
                    message: "A local switch is keeping Channels off. Nothing has been deleted — turn the switch back on and your channels are as you left them.",
                    symbol: "megaphone"
                )
                .padding(.top, 40)
                .accessibilityIdentifier("channels.turnedOff")
            }
            .modulaCanvas()
            .navigationTitle("Channels")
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

/// The primary-identity notice, shown wherever the acting identity would
/// otherwise make Channels look like somebody else's.
struct ChannelActingNotice: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        if app.actingActor.isActingAsNonPrimary {
            Label {
                Text("Channels currently act as your primary identity, so this is your primary identity's view. Posting, following, reacting and voting are paused until you switch back.")
            } icon: {
                Image(systemName: "person.crop.circle.badge.exclamationmark")
            }
            .font(.subheadline)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .accessibilityIdentifier("channels.actingNotice")
        }
    }
}

// MARK: - Channels list

struct ChannelsScreen: View {
    @Environment(AppEnvironment.self) private var app
    @State private var filter: ChannelListFilter = .discover
    @State private var showCreate = false
    @State private var blockMessage = ""
    @State private var showBlockAlert = false

    private var store: ChannelsStore { app.channels }
    private var state: ChannelListState { store.listState(for: filter) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                // One title: the navigation bar's. This line is the promise,
                // not a second "Channels" under the first.
                Text("Announcements from people you follow. React and vote — replies are off by design.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                ChannelActingNotice()
                ModulaSegmentedControl(
                    "Channels", selection: $filter,
                    options: ChannelListFilter.allCases,
                    identifier: { "channels.filter.\($0.rawValue)" },
                    title: { $0.title }
                )
                content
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
                    if let block = app.channelsMutationBlock {
                        blockMessage = block
                        showBlockAlert = true
                    } else {
                        showCreate = true
                    }
                } label: {
                    Label("New channel", systemImage: "plus")
                }
                .accessibilityIdentifier("channels.create")
            }
        }
        .task(id: "\(filter.rawValue)-\(app.auth.isSignedIn)") {
            guard !filter.needsSession || app.auth.isSignedIn else { return }
            await store.loadListIfNeeded(filter)
        }
        .refreshable {
            guard !filter.needsSession || app.auth.isSignedIn else { return }
            await store.refreshList(filter)
        }
        .sheet(isPresented: $showCreate) {
            NavigationStack { ChannelCreateView() }
        }
        .alert("Channels", isPresented: $showBlockAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(blockMessage)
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

    @ViewBuilder
    private var content: some View {
        if filter.needsSession && !app.auth.isSignedIn {
            ModulaEmptyState(
                title: "Sign in to see this.",
                message: filter == .owned
                    ? "Your channels belong to your account. Discover is open to everyone."
                    : "The channels you follow belong to your account. Discover is open to everyone.",
                symbol: "person.crop.circle"
            )
            .padding(.top, 28)
            .accessibilityIdentifier("channels.signedOut")
        } else if state.channels.isEmpty {
            switch state.loadState {
            case .failed(let message):
                ModulaErrorState(message: message) {
                    Task { await store.refreshList(filter) }
                }
                .padding(.top, 40)
                .accessibilityIdentifier("channels.error")
            case .loaded:
                emptyState
            default:
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 40)
                    .accessibilityIdentifier("channels.loading")
            }
        } else {
            if let error = state.lastError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(state.channels) { channel in
                ChannelRow(channel: channel)
                    .onAppear {
                        if channel.id == state.channels.last?.id {
                            Task { await store.loadMoreList(filter) }
                        }
                    }
            }
            if state.loadState == .loadingMore {
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("channels.loadingMore")
            } else if state.nextCursor != nil {
                Button("Load more channels") {
                    Task { await store.loadMoreList(filter) }
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityIdentifier("channels.more")
            }
        }
    }

    private var emptyState: some View {
        let canCreate = app.channelsMutationBlock == nil
        return ModulaEmptyState(
            title: emptyTitle,
            message: emptyMessage,
            symbol: "megaphone",
            primaryTitle: canCreate && filter != .followed ? "New channel" : nil,
            primarySymbol: "plus",
            primaryAction: canCreate && filter != .followed ? { showCreate = true } : nil,
            primaryIdentifier: "channels.empty.create"
        )
        .padding(.top, 28)
        .accessibilityIdentifier("channels.empty")
    }

    private var emptyTitle: String {
        switch filter {
        case .discover: "No channels yet."
        case .owned: "You have no channels yet."
        case .followed: "You are not following any channels."
        }
    }

    private var emptyMessage: String {
        switch filter {
        case .discover: "Be the first to open a public channel and post an announcement."
        case .owned: "Open a public channel, post announcements and polls, and people can follow, react and vote."
        case .followed: "Find one in Discover and follow it — its announcements will be waiting here."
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
                ChannelAvatar(channel: channel, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    if let handle = channel.ownerHandle {
                        Text("@\(handle)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if let description = channel.description {
                        Text(description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    Text("\(channelCountLabel(channel.followerCount, "follower", "followers")) · \(channelCountLabel(channel.messageCount, "announcement", "announcements"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if channel.isOwner {
                        channelBadge("Yours")
                    } else if channel.isFollowing {
                        channelBadge("Following")
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("channels.row.\(channel.id)")
    }

    private func channelBadge(_ text: String) -> some View {
        Text(text)
            .font(.caption.bold())
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.16))
            .clipShape(Capsule())
    }
}

/// The channel's own initial. The server sends no channel image and no
/// owner avatar, so this is a monogram, never a pretend photo.
struct ChannelAvatar: View {
    let channel: BroadcastChannel
    var size: CGFloat = 48
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    private var diameter: CGFloat { size * min(scale, 1.6) }

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(
                    colors: [Color.accentColor.opacity(0.34), Color.accentColor.opacity(0.14)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
            if let initial = channel.title.first {
                Text(String(initial).uppercased())
                    .font(.system(size: diameter * 0.42, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
            } else {
                Image(systemName: "megaphone.fill")
                    .font(.system(size: diameter * 0.38))
                    .foregroundStyle(.accent)
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}

// MARK: - Channel page

struct ChannelDetailView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    let channelID: String
    @State private var showComposer = false
    @State private var showEdit = false
    @State private var confirmDeleteChannel = false
    @State private var postToDelete: ChannelPost?
    @State private var blockMessage = ""
    @State private var showBlockAlert = false

    private var store: ChannelsStore { app.channels }
    private var channel: BroadcastChannel? { store.channel(id: channelID) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                ChannelActingNotice()
                if let channel {
                    detailHeader(channel)
                    if let pending = store.pendingPolls[channelID] {
                        pendingPollCard(pending)
                    }
                    postsSection(channel)
                } else if let error = store.detailErrors[channelID] {
                    ModulaErrorState(message: error) {
                        Task { await load() }
                    }
                    .padding(.top, 40)
                    .accessibilityIdentifier("channels.detail.error")
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 40)
                        .accessibilityIdentifier("channels.detail.loading")
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 24)
        }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .navigationTitle(channel?.title ?? "Channel")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $showComposer) {
            if let channel {
                NavigationStack { ChannelComposerSheet(channel: channel) }
            }
        }
        .sheet(isPresented: $showEdit) {
            if let channel {
                NavigationStack { ChannelEditView(channel: channel) }
            }
        }
        .alert("Channels", isPresented: $showBlockAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(blockMessage)
        }
        .confirmationDialog(
            "Delete this channel?",
            isPresented: $confirmDeleteChannel,
            titleVisibility: .visible
        ) {
            Button("Delete channel", role: .destructive) {
                Task {
                    if await store.deleteChannel(id: channelID) { dismiss() }
                }
            }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text("The channel and its announcements will no longer be available to anyone. This cannot be undone.")
        }
        .confirmationDialog(
            "Delete this announcement?",
            isPresented: Binding(get: { postToDelete != nil }, set: { if !$0 { postToDelete = nil } }),
            titleVisibility: .visible,
            presenting: postToDelete
        ) { post in
            Button("Delete announcement", role: .destructive) {
                Task { await store.deleteMessage(channelID: channelID, postID: post.id) }
            }
            Button("Keep it", role: .cancel) {}
        } message: { _ in
            Text("It will no longer be available to anyone. This cannot be undone.")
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

    private func load() async {
        await store.refreshChannel(channelID)
        guard store.channel(id: channelID) != nil else { return }
        await store.refreshPosts(channelID)
    }

    private func explainBlock(_ block: String) {
        blockMessage = block
        showBlockAlert = true
    }

    private func detailHeader(_ channel: BroadcastChannel) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                ChannelAvatar(channel: channel, size: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.title)
                        .font(.title3.bold())
                        .accessibilityAddTraits(.isHeader)
                    if let handle = channel.ownerHandle {
                        Text("by @\(handle)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Label("Public channel", systemImage: "globe")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if channel.isOwner && app.channelsMutationBlock == nil {
                    Menu {
                        Button {
                            showEdit = true
                        } label: {
                            Label("Edit channel", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            confirmDeleteChannel = true
                        } label: {
                            Label("Delete channel", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                            .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Channel options")
                    .accessibilityIdentifier("channels.options")
                }
            }
            if let description = channel.description {
                Text(description)
                    .font(.subheadline)
            }
            Text("\(channelCountLabel(channel.followerCount, "follower", "followers")) · \(channelCountLabel(channel.messageCount, "announcement", "announcements"))")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("channels.counts")
            if let error = store.detailErrors[channelID] {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            headerActions(channel)
            Text(headerNote(channel))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder
    private func headerActions(_ channel: BroadcastChannel) -> some View {
        if channel.isOwner {
            Button {
                if let block = app.channelsMutationBlock { explainBlock(block) } else { showComposer = true }
            } label: {
                Label("New announcement", systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.modulaOnPrimary)
            .modulaPrimaryCTA()
            .accessibilityIdentifier("channels.compose")
        } else {
            Button {
                if let block = app.channelsMutationBlock {
                    explainBlock(block)
                } else {
                    Task { await store.toggleFollow(channel) }
                }
            } label: {
                Label(
                    channel.isFollowing ? "Following" : "Follow",
                    systemImage: channel.isFollowing ? "checkmark" : "plus"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.modulaOnPrimary)
            .modulaPrimaryCTA()
            .disabled(store.followBusyIDs.contains(channel.id))
            .accessibilityLabel(channel.isFollowing ? "Following. Tap to unfollow \(channel.title)" : "Follow \(channel.title)")
            .accessibilityIdentifier("channels.follow")
        }
    }

    private func headerNote(_ channel: BroadcastChannel) -> String {
        if channel.isOwner {
            return "This is your channel. Only you can post; followers react and vote, they cannot reply."
        }
        if !app.auth.isSignedIn {
            return "Anyone can read this public channel. Sign in and follow it to react and vote."
        }
        if app.actingActor.isActingAsNonPrimary {
            return "Only the channel owner can post here."
        }
        return channel.isFollowing
            ? "Only the channel owner can post here. You can react and vote."
            : "Only the channel owner can post here. Follow this channel to react and vote."
    }

    private func pendingPollCard(_ pending: PendingChannelPoll) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Your poll did not attach", systemImage: "chart.bar.xaxis")
                .font(.subheadline.bold())
            Text("The question is live as a text announcement, so nothing was posted twice. Retry to add the poll to that same announcement, or keep it as text.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if !pending.lastError.isEmpty {
                Text(pending.lastError)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button("Retry poll") {
                    if let block = app.channelsMutationBlock {
                        explainBlock(block)
                    } else {
                        Task { await store.retryPendingPoll(channelID: channelID) }
                    }
                }
                .buttonStyle(.modulaPrimary)
                .accessibilityIdentifier("channels.poll.retry")
                Button("Keep as text") {
                    store.keepPendingPollAsText(channelID: channelID)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("channels.poll.keepText")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityIdentifier("channels.poll.pending")
    }

    private func postsSection(_ channel: BroadcastChannel) -> some View {
        let state = store.postsState(for: channelID)
        let canInteract = app.channelsMutationBlock == nil && (channel.isOwner || channel.isFollowing)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Announcements")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if state.posts.isEmpty {
                switch state.loadState {
                case .failed(let message):
                    ModulaErrorState(message: message) {
                        Task { await store.refreshPosts(channelID) }
                    }
                    .padding(.top, 24)
                    .accessibilityIdentifier("channels.posts.error")
                case .loaded:
                    ModulaEmptyState(
                        title: "No announcements yet.",
                        message: channel.isOwner
                            ? "Post the first announcement or poll and it will show up here for everyone."
                            : "When the owner posts, it will show up here.",
                        symbol: "megaphone"
                    )
                    .padding(.top, 16)
                    .accessibilityIdentifier("channels.posts.empty")
                default:
                    ProgressView()
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 24)
                        .accessibilityIdentifier("channels.posts.loading")
                }
            } else {
                if let error = state.lastError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(state.posts) { post in
                    ChannelPostRow(
                        channel: channel,
                        post: post,
                        canInteract: canInteract,
                        onDelete: { postToDelete = $0 }
                    )
                    .onAppear {
                        if post.id == state.posts.last?.id {
                            Task { await store.loadMorePosts(channelID) }
                        }
                    }
                }
                if state.loadState == .loadingMore {
                    ProgressView()
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 8)
                } else if state.nextCursor != nil {
                    Button("Load more announcements") {
                        Task { await store.loadMorePosts(channelID) }
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .accessibilityIdentifier("channels.posts.more")
                }
            }
        }
    }
}

// MARK: - Announcement (react / vote only — no replies)

struct ChannelPostRow: View {
    @Environment(AppEnvironment.self) private var app
    let channel: BroadcastChannel
    let post: ChannelPost
    /// Signed in, primary identity, and the owner or a follower — exactly
    /// who the server lets react and vote.
    let canInteract: Bool
    var onDelete: (ChannelPost) -> Void = { _ in }

    private var store: ChannelsStore { app.channels }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    // The owner posts every announcement and the message DTO
                    // carries no author, so the byline is the channel's.
                    Text(channel.title)
                        .font(.subheadline.bold())
                    if let createdAt = post.createdAt {
                        Text(createdAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                Label(post.kind.title, systemImage: post.kind.symbol)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if channel.isOwner && app.channelsMutationBlock == nil {
                    Menu {
                        Button(role: .destructive) {
                            onDelete(post)
                        } label: {
                            Label("Delete announcement", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Announcement options")
                    .accessibilityIdentifier("channels.post.options.\(post.id)")
                }
            }
            if let text = post.text {
                Text(text)
                    .font(.body)
                    .textSelection(.enabled)
            }
            ForEach(post.media) { media in
                ChannelMediaView(media: media, channelTitle: channel.title)
            }
            if let poll = post.poll {
                ChannelPollView(channelID: channel.id, post: post, poll: poll, canInteract: canInteract)
            }
            reactionRow
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityIdentifier("channels.post.\(post.id)")
    }

    /// Every type when the viewer may react; only the counts that exist
    /// when they may not, so a read-only page never shows eight dead
    /// buttons. A wrapping flow, not a fixed row: at large Dynamic Type
    /// the capsules take another line instead of squeezing.
    @ViewBuilder
    private var reactionRow: some View {
        let shown = ChannelReaction.allCases.filter { canInteract || post.reactionCount(for: $0.rawValue) > 0 }
        if !shown.isEmpty {
            ModulaFlowLayout(spacing: 6) {
                ForEach(shown, id: \.self) { reaction in
                    reactionCapsule(reaction)
                }
            }
        }
        if post.totalReactions > 0 {
            Text(channelCountLabel(post.totalReactions, "reaction", "reactions"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func reactionCapsule(_ reaction: ChannelReaction) -> some View {
        let count = post.reactionCount(for: reaction.rawValue)
        let selected = post.viewerReaction == reaction.rawValue
        return Button {
            Task { await store.toggleReaction(channelID: channel.id, postID: post.id, type: reaction.rawValue) }
        } label: {
            HStack(spacing: 4) {
                Text(reaction.glyph)
                if count > 0 {
                    Text("\(count)")
                        .font(.caption.bold())
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: ModulaLayout.minimumTouch)
            .background(selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.07))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!canInteract || store.reactBusyIDs.contains(post.id))
        .accessibilityLabel("\(reaction.label) reaction\(count > 0 ? ", \(count)" : "")\(selected ? ", yours" : "")")
        .accessibilityIdentifier("channels.react.\(reaction.rawValue).\(post.id)")
    }
}

// MARK: - Poll

struct ChannelPollView: View {
    @Environment(AppEnvironment.self) private var app
    let channelID: String
    let post: ChannelPost
    let poll: SocialPostPoll
    let canInteract: Bool

    private var store: ChannelsStore { app.channels }
    private var canVote: Bool { canInteract && !poll.isClosed() }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let question = poll.question, question != post.text {
                Text(question)
                    .font(.subheadline.bold())
            }
            let percentages = poll.percentages()
            ForEach(poll.options) { option in
                optionButton(option, percent: percentages[option.id] ?? 0)
            }
            Text(pollFooter)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("channels.poll.\(post.id)")
    }

    private var pollFooter: String {
        var parts: [String] = []
        if post.pollResultsVisible {
            parts.append(channelCountLabel(poll.totalVotes, "vote", "votes"))
        } else {
            parts.append("Results are hidden for now")
        }
        if poll.isClosed() {
            parts.append(post.pollResultsVisible ? "Final results" : "Closed")
        } else if let closesAt = poll.closesAt {
            parts.append("Closes \(closesAt.formatted(date: .abbreviated, time: .shortened))")
        }
        // Only when following is actually the missing step — not when the
        // viewer is signed out or acting as another identity, which the
        // channel header already explains.
        if !canInteract && !poll.isClosed() && app.channelsMutationBlock == nil {
            parts.append("Follow this channel to vote")
        }
        return parts.joined(separator: " · ")
    }

    private func optionButton(_ option: SocialPostPoll.Option, percent: Int) -> some View {
        let voted = poll.viewerVotes.contains(option.id)
        let isLeader = post.pollResultsVisible && poll.leaders.contains(option.id) && poll.totalVotes > 0
        return Button {
            guard canVote else { return }
            Task { await store.vote(channelID: channelID, postID: post.id, optionID: option.id) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(option.text)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    if voted {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.accent)
                            .accessibilityHidden(true)
                    }
                    if isLeader {
                        Image(systemName: "crown.fill")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: 4)
                    if post.pollResultsVisible {
                        Text("\(percent)%")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                if post.pollResultsVisible {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.10))
                            Capsule()
                                .fill(voted ? Color.accentColor : Color.accentColor.opacity(0.55))
                                .frame(width: poll.fraction(for: option) > 0 ? max(4, proxy.size.width * poll.fraction(for: option)) : 0)
                        }
                    }
                    .frame(height: 6)
                    .accessibilityHidden(true)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(voted ? Color.accentColor : Color.clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(!canVote || store.voteBusyIDs.contains(post.id))
        .accessibilityLabel(optionAccessibilityLabel(option, percent: percent, voted: voted))
        .accessibilityIdentifier("channels.poll.option.\(option.id)")
    }

    private func optionAccessibilityLabel(_ option: SocialPostPoll.Option, percent: Int, voted: Bool) -> String {
        var label = option.text
        if post.pollResultsVisible { label += ", \(percent) percent" }
        if voted { label += ", your vote" }
        return label
    }
}

// MARK: - Existing media (render only in v1)

struct ChannelMediaView: View {
    let media: SocialPostMedia
    var channelTitle = ""

    var body: some View {
        switch media.kind.lowercased() {
        case let kind where kind.contains("audio"):
            if let url = media.url {
                ChannelVoiceNoteRow(url: url, duration: media.duration, channelTitle: channelTitle)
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
            } else {
                playButton
                    .frame(maxWidth: .infinity)
                    .frame(height: 120)
                    .background(Color.primary.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            if let duration = media.duration {
                Text("Video · \(Self.durationLabel(duration))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onDisappear {
            // Scrolled away or left the channel: nothing keeps playing
            // from a card nobody can see.
            player?.pause()
            isPlaying = false
        }
    }

    private var playButton: some View {
        Button {
            guard let url = media.url else { return }
            let player = player ?? AVPlayer(url: url)
            self.player = player
            isPlaying = true
            player.play()
        } label: {
            Image(systemName: "play.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.accent)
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
    var channelTitle = ""
    @Environment(AppEnvironment.self) private var app
    @State private var player = ChannelVoiceNotePlayer()

    var body: some View {
        HStack(spacing: 10) {
            Button {
                player.toggle(url: url)
            } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.accent)
                    .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "Pause voice note" : "Play voice note")
            Image(systemName: "waveform")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Voice note")
                .font(.subheadline)
            Spacer()
            Text(durationLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            // Find 446: keep this real note playing while browsing. The
            // dock starts at the position this row had reached and is
            // fenced to the current account and acting identity; without
            // one it refuses and the row keeps playing here.
            Button {
                let key = ModulaRecordingIdentity.key(
                    accountId: app.auth.account?.accountId,
                    actingActorId: app.actingActor.actingActorId)
                if ModulaAudioDock.shared.play(
                    url: url, title: "Voice note",
                    subtitle: channelTitle.isEmpty ? "Channel" : channelTitle,
                    durationHint: duration, startAt: player.elapsed, identityKey: key) {
                    player.stop()
                }
            } label: {
                Image(systemName: "rectangle.inset.bottomright.filled")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Keep playing while you browse")
            .accessibilityIdentifier("channels.voiceNote.keepPlaying")
        }
        .padding(10)
        .background(Color.primary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .onDisappear { player.stop() }
    }

    private var durationLabel: String {
        if player.isPlaying, player.elapsed > 0 {
            return ChannelVideoView.durationLabel(player.elapsed)
        }
        guard let duration else { return "" }
        return ChannelVideoView.durationLabel(duration)
    }
}

// MARK: - Create and edit

/// The honest small print, the same in create and edit. Followers really
/// are not listed anywhere: the server sends a count, never a roster.
struct ChannelPublicNote: View {
    var body: some View {
        Text("This is a public channel: anyone can read it, even without following or signing in. It is not private and not end-to-end encrypted. Only you can post; followers react and vote, they cannot reply. Followers are not shown to each other or to you — only the follower count.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

struct ChannelCreateView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var description = ""
    @State private var isCreating = false
    @State private var createError: String?

    private var store: ChannelsStore { app.channels }
    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedDescription: String { description.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canCreate: Bool {
        !trimmedTitle.isEmpty && trimmedTitle.count <= 80 && trimmedDescription.count <= 280 && !isCreating
    }

    var body: some View {
        Group {
            if let block = app.channelsMutationBlock {
                ScrollView {
                    ModulaEmptyState(
                        title: "Not right now.",
                        message: block,
                        symbol: "megaphone"
                    )
                    .padding(.top, 40)
                    .accessibilityIdentifier("channels.create.blocked")
                }
                .modulaCanvas()
            } else {
                form
            }
        }
        .navigationTitle("New channel")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            if app.channelsMutationBlock == nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        Task { await create() }
                    }
                    .disabled(!canCreate)
                    .accessibilityIdentifier("channels.create.confirm")
                }
            }
        }
    }

    private var form: some View {
        Form {
            Section("Channel") {
                TextField("Channel name", text: $title)
                    .accessibilityIdentifier("channels.create.title")
                Text("\(trimmedTitle.count)/80")
                    .font(.caption)
                    .foregroundStyle(trimmedTitle.count > 80 ? .red : .secondary)
                TextField("What is this channel about? (optional)", text: $description, axis: .vertical)
                    .lineLimit(3...)
                    .accessibilityIdentifier("channels.create.description")
                Text("\(trimmedDescription.count)/280")
                    .font(.caption)
                    .foregroundStyle(trimmedDescription.count > 280 ? .red : .secondary)
            }
            Section { ChannelPublicNote() }
            if let createError {
                Section {
                    Text(createError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private func create() async {
        isCreating = true
        createError = nil
        defer { isCreating = false }
        store.clearActionError()
        if let created = await store.createChannel(title: trimmedTitle, description: trimmedDescription) {
            dismiss()
            app.navigation.open(.channel(.channel(created.id)))
        } else {
            createError = store.actionError ?? "Could not create the channel. Try again."
            store.clearActionError()
        }
    }
}

struct ChannelEditView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    let channel: BroadcastChannel
    @State private var title: String
    @State private var description: String
    @State private var baseVersion: Int
    @State private var isSaving = false
    @State private var editError: String?
    /// The version that won a 409, kept so the owner can look at it and
    /// choose — their own edits are never silently thrown away.
    @State private var conflictLatest: BroadcastChannel?

    init(channel: BroadcastChannel) {
        self.channel = channel
        _title = State(initialValue: channel.title)
        _description = State(initialValue: channel.description ?? "")
        _baseVersion = State(initialValue: channel.version)
    }

    private var store: ChannelsStore { app.channels }
    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedDescription: String { description.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool {
        !trimmedTitle.isEmpty && trimmedTitle.count <= 80 && trimmedDescription.count <= 280 && !isSaving
    }

    var body: some View {
        Form {
            Section("Channel") {
                TextField("Channel name", text: $title)
                    .accessibilityIdentifier("channels.edit.title")
                Text("\(trimmedTitle.count)/80")
                    .font(.caption)
                    .foregroundStyle(trimmedTitle.count > 80 ? .red : .secondary)
                TextField("What is this channel about? (optional)", text: $description, axis: .vertical)
                    .lineLimit(3...)
                    .accessibilityIdentifier("channels.edit.description")
                Text("\(trimmedDescription.count)/280")
                    .font(.caption)
                    .foregroundStyle(trimmedDescription.count > 280 ? .red : .secondary)
            }
            if let conflictLatest {
                Section("Changed somewhere else") {
                    Text("This channel was saved from somewhere else while you were editing, so your save did not go through. The latest version is called “\(conflictLatest.title)”\(conflictLatest.description.map { " — \($0)" } ?? ""). Your edits are still above: save again to use them, or take the latest.")
                        .font(.subheadline)
                    Button("Use the latest") {
                        title = conflictLatest.title
                        description = conflictLatest.description ?? ""
                        self.conflictLatest = nil
                    }
                    .accessibilityIdentifier("channels.edit.useLatest")
                }
            }
            Section { ChannelPublicNote() }
            if let editError {
                Section {
                    Text(editError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Edit channel")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    Task { await save() }
                }
                .disabled(!canSave)
                .accessibilityIdentifier("channels.edit.save")
            }
        }
    }

    private func save() async {
        isSaving = true
        editError = nil
        defer { isSaving = false }
        store.clearActionError()
        switch await store.updateChannel(
            id: channel.id, title: trimmedTitle,
            description: trimmedDescription, expectedVersion: baseVersion
        ) {
        case .saved:
            dismiss()
        case .conflict:
            if let latest = store.channel(id: channel.id) {
                // A second save must carry the version that won.
                baseVersion = latest.version
                conflictLatest = latest
            } else {
                editError = "This channel changed while you were editing. Close this and open the channel again."
            }
        case .failed:
            editError = store.actionError ?? "Could not save the channel. Try again."
            store.clearActionError()
        }
    }
}

// MARK: - Composer (owner only, text and polls)

enum ChannelComposerKind: String, Hashable, CaseIterable {
    case text
    case poll

    var title: String {
        switch self {
        case .text: "Announcement"
        case .poll: "Poll"
        }
    }

    var symbol: String {
        switch self {
        case .text: "text.quote"
        case .poll: "chart.bar"
        }
    }
}

struct ChannelComposerSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    let channel: BroadcastChannel

    @State private var kind: ChannelComposerKind = .text
    @State private var text = ""
    @State private var pollDraft = ChannelPollDraft.empty()
    @State private var pollDuration: TimeInterval = 24 * 60 * 60
    @State private var isPosting = false
    @State private var postError: String?
    /// The question posted and the poll did not: the form locks and the
    /// only ways forward are retrying the attach or keeping the text.
    @State private var attachFailed = false

    private var store: ChannelsStore { app.channels }
    private var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var textLimit: Int { kind == .poll ? 200 : 5000 }

    private var canPost: Bool {
        guard !isPosting, !attachFailed else { return false }
        switch kind {
        case .text:
            return !trimmedText.isEmpty && trimmedText.count <= 5000
        case .poll:
            return draftForPosting.isValid
        }
    }

    private var draftForPosting: ChannelPollDraft {
        var draft = pollDraft
        draft.question = trimmedText
        draft.closesAt = Date().addingTimeInterval(pollDuration)
        return draft
    }

    var body: some View {
        Form {
            Section("Announce to \(channel.title)") {
                ModulaSegmentedControl(
                    "Post type", selection: $kind,
                    options: ChannelComposerKind.allCases,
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
                    .accessibilityLabel(kind == .poll ? "Poll question" : "Announcement")
                    .accessibilityIdentifier("channels.composer.text")
                Text("\(trimmedText.count)/\(textLimit)")
                    .font(.caption)
                    .foregroundStyle(trimmedText.count > textLimit ? .red : .secondary)
            }
            .disabled(attachFailed)
            if kind == .poll {
                pollEditor.disabled(attachFailed)
            }
            Section {
                // Said plainly instead of offering pickers whose uploads
                // followers could not actually open.
                Text("Announcements and polls for now. Photo, video and voice announcements are not offered yet, because uploaded channel media is not reliably readable by followers.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if attachFailed {
                Section("Your poll did not attach") {
                    Text("The question is live as a text announcement, so nothing was posted twice. Retry to add the poll to that same announcement, or keep it as text.")
                        .font(.subheadline)
                    if let error = store.pendingPolls[channel.id]?.lastError, !error.isEmpty {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button("Retry poll") {
                        Task {
                            isPosting = true
                            defer { isPosting = false }
                            if await store.retryPendingPoll(channelID: channel.id) { dismiss() }
                        }
                    }
                    .disabled(isPosting)
                    .accessibilityIdentifier("channels.composer.poll.retry")
                    Button("Keep as text") {
                        store.keepPendingPollAsText(channelID: channel.id)
                        dismiss()
                    }
                    .accessibilityIdentifier("channels.composer.poll.keepText")
                }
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
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(attachFailed ? "Close" : "Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Post") {
                    Task { await post() }
                }
                .disabled(!canPost)
                .accessibilityIdentifier("channels.composer.post")
            }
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
                Button("Add option") { pollDraft.options.append("") }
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
            Text("2–4 options, 25 characters each, all different. Followers can change their vote until the poll closes.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func post() async {
        postError = nil
        isPosting = true
        defer { isPosting = false }
        store.clearActionError()
        switch kind {
        case .text:
            if await store.postText(channelID: channel.id, text: trimmedText) {
                dismiss()
            } else {
                postError = store.actionError ?? "Could not post. Try again."
                store.clearActionError()
            }
        case .poll:
            switch await store.postPoll(channelID: channel.id, draft: draftForPosting, duration: pollDuration) {
            case .posted:
                dismiss()
            case .attachFailed:
                attachFailed = true
            case .failed:
                postError = store.actionError ?? "Could not post. Try again."
                store.clearActionError()
            }
        }
    }
}
