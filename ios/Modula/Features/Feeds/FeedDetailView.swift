import AVFoundation
import SwiftUI

// One feed timeline (design section 4). Items reuse the cards that exist:
// PostCard for posts, the Discover rows for topics, modules, people and
// media, the Reels viewer for video. No new card types in phase 1.
// The rows live in FeedItemsTimeline so Home's feed slot renders the
// same rows; this view owns the header (like/pin/follow/share/edit).
struct FeedDetailView: View {
    @Environment(AppEnvironment.self) private var app
    let feedID: String

    @State private var showingBuilder = false
    @State private var showingDeleteConfirm = false

    private var state: FeedDetailState { app.feeds.detailState(for: feedID) }
    private var feed: ModulaFeed? { app.feeds.feed(id: feedID) }
    /// The owner is the account that created the feed. Edit/delete are
    /// owner-only and fail closed when the owner is unknown.
    private var isOwner: Bool {
        guard let feed, let owner = feed.ownerAccountId, let account = app.auth.account?.accountId else { return false }
        return owner == account
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if let feed {
                    detailHeader(feed)
                }
                switch state.loadState {
                case .loading where state.items.isEmpty:
                    ProgressView()
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 40)
                        .accessibilityIdentifier("feeds.detail.loading")
                case .failed(let message) where state.items.isEmpty:
                    ModulaErrorState(message: message) {
                        Task { await app.feeds.refreshFeed(feedID) }
                    }
                    .padding(.top, 40)
                    .accessibilityIdentifier("feeds.detail.error")
                case _ where state.items.isEmpty:
                    if app.feeds.myFeedsState == .loaded, feed == nil {
                        // No retry: this feed does not exist, so there is
                        // nothing to retry — a Try Again button here would be dead.
                        ModulaErrorState(message: "This feed does not exist.")
                            .padding(.top, 40)
                            .accessibilityIdentifier("feeds.detail.missing")
                    } else {
                        ModulaEmptyState(
                            title: "Nothing here yet.",
                            message: "New posts will show up here.",
                            symbol: "rectangle.stack"
                        )
                        .padding(.top, 28)
                        .accessibilityIdentifier("feeds.detail.empty")
                    }
                default:
                    timeline
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 24)
        }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .navigationTitle(feed?.title ?? "Feed")
        .task {
            await app.feeds.loadMyFeedsIfNeeded()
            await app.feeds.loadFeedDetailIfNeeded(feedID)
            await app.feeds.loadFeedIfNeeded(feedID)
        }
        .modulaRefreshable {
            await app.feeds.refreshMyFeeds()
            await app.feeds.refreshFeed(feedID)
        }
        .overlay(alignment: .bottom) {
            if let message = app.feeds.actionError {
                ModulaErrorBanner(message: message, identifier: "feeds.detail.banner") {
                    app.feeds.clearActionError()
                }
            }
        }
        .sheet(isPresented: $showingBuilder) {
            Group {
                ModulaSheet(sizing: .form) {
                    if let feed {
                        FeedBuilderView(feed: feed)
                            .modulaSheetStyle()
                    }
                }
            }
            .modulaSheetStyle()
        }
        .confirmationDialog(
            "Delete this feed?",
            isPresented: $showingDeleteConfirm,
            titleVisibility: .visible,
            presenting: feed
        ) { feed in
            Button("Delete feed", role: .destructive) {
                Task {
                    if await app.feeds.deleteFeed(feed) {
                        app.navigation.close()
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("People following this feed will no longer see it. This cannot be undone.")
        }
        .accessibilityIdentifier("feeds.detail.\(feedID)")
    }

    private func detailHeader(_ feed: ModulaFeed) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: feed.symbol)
                    .font(.title3)
                    .foregroundStyle(app.appearance.liveAccent)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(app.appearance.liveAccent.opacity(0.12)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(feed.title)
                        .font(.title3.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Feed by \(feed.author)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                likeButton(feed)
                pinButton(feed)
            }
            if !feed.description.isEmpty {
                Text(feed.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let likeLabel = feed.likeCountLabel {
                Text(likeLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let followerLabel = feed.followerCountLabel {
                Text(followerLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            actionsRow(feed)
        }
        .padding(.top, 8)
    }

    /// Follow (custom feeds, non-owners), share (link + QR + preview via
    /// the universal share sheet), edit/delete (owners). Built-ins cannot
    /// be followed or edited — the server rejects both, and the buttons
    /// never appear for them.
    private func actionsRow(_ feed: ModulaFeed) -> some View {
        HStack(spacing: 8) {
            if feed.isCustom, !isOwner {
                followButton(feed)
            }
            shareButton(feed)
            if isOwner {
                editButton
                deleteButton
            }
        }
    }

    private func followButton(_ feed: ModulaFeed) -> some View {
        Button {
            guardSignedIn {
                Task { await app.feeds.toggleFollow(feed) }
                HapticEngine.shared.play(.selection)
            }
        } label: {
            Label(feed.followed ? "Following" : "Follow", systemImage: feed.followed ? "checkmark" : "plus")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(feed.followed ? Color.primary : Color.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .disabled(app.feeds.followBusyID == feed.id)
        .background(feed.followed ? Color.secondary.opacity(0.12) : app.appearance.liveAccent, in: Capsule())
        .accessibilityLabel(feed.followed ? "Unfollow \(feed.title)" : "Follow \(feed.title)")
        .accessibilityIdentifier("feeds.detail.\(feed.id).follow")
    }

    private func shareButton(_ feed: ModulaFeed) -> some View {
        Button {
            // The universal share sheet: copy link, system share, QR code
            // and a preview — the shared link opens this feed, and
            // following it from the link is the P3 done-looks-like step.
            // Feeds are public by design (no private-feed model), so
            // there is no audience to check here.
            app.navigation.presented = .universalShare(.content(.init(
                kind: .feed, title: feed.title,
                subtitle: feed.description.isEmpty ? nil : feed.description,
                url: ModulaShareLink.feed(feed.id), access: .link)))
            HapticEngine.shared.play(.selection)
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .modulaGlass(in: Capsule(), interactive: true)
        .accessibilityLabel("Share \(feed.title)")
        .accessibilityIdentifier("feeds.detail.\(feed.id).share")
    }

    private var editButton: some View {
        Button {
            showingBuilder = true
            HapticEngine.shared.play(.selection)
        } label: {
            Label("Edit", systemImage: "pencil")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .modulaGlass(in: Capsule(), interactive: true)
        .accessibilityLabel("Edit this feed")
        .accessibilityIdentifier("feeds.detail.\(feedID).edit")
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            showingDeleteConfirm = true
            HapticEngine.shared.play(.selection)
        } label: {
            Label("Delete", systemImage: "trash")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.red)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .modulaGlass(in: Capsule(), interactive: true)
        .accessibilityLabel("Delete this feed")
        .accessibilityIdentifier("feeds.detail.\(feedID).delete")
    }

    private func likeButton(_ feed: ModulaFeed) -> some View {
        Button {
            guardSignedIn {
                Task { await app.feeds.toggleLike(feed) }
                HapticEngine.shared.play(.selection)
            }
        } label: {
            Label(feed.liked ? "Liked" : "Like", systemImage: feed.liked ? "heart.fill" : "heart")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(feed.liked ? .red : .primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .disabled(app.feeds.likeBusyID == feed.id)
        .modulaGlass(in: Capsule(), interactive: true)
        .accessibilityLabel(feed.liked ? "Unlike \(feed.title)" : "Like \(feed.title)")
        .accessibilityIdentifier("feeds.detail.\(feed.id).like")
    }

    private func pinButton(_ feed: ModulaFeed) -> some View {
        // The pin reflects segment membership, like the sheet and list —
        // not the server pin, which the server never seeds for the launch
        // feeds. One tap adds or removes the feed from the segments.
        let pinned = app.feeds.isSegmentMember(feed)
        return Button {
            guardSignedIn {
                Task { await app.feeds.toggleSegmentMembership(feed) }
                HapticEngine.shared.play(.selection)
            }
        } label: {
            Label(pinned ? "Pinned" : "Pin feed", systemImage: pinned ? "pin.fill" : "pin")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .disabled(app.feeds.pinBusyID == feed.id)
        .modulaGlass(in: Capsule(), interactive: true)
        .accessibilityLabel(pinned ? "Unpin \(feed.title)" : "Pin \(feed.title)")
        .accessibilityIdentifier("feeds.detail.\(feed.id).pin")
    }

    private func guardSignedIn(_ action: () -> Void) {
        if app.auth.isSignedIn {
            action()
        } else {
            app.navigation.requestAuthentication(returningTo: .feeds(.feed(feedID)))
            HapticEngine.shared.play(.navigation)
        }
    }

    private var timeline: some View {
        FeedItemsTimeline(feedID: feedID, items: state.items)
    }
}

/// A feed's items as rows — shared by `FeedDetailView` and Home's feed
/// slot, so a post looks the same on Home and on a deep-linked feed
/// screen. The detail header stays on the detail view only; Home's slot
/// shows the rows without it.
struct FeedItemsTimeline: View {
    @Environment(AppEnvironment.self) private var app
    let feedID: String
    let items: [FeedItem]
    /// The Video feed's playback coordinator (Home passes its own): the
    /// most visible video plays, the rest hold their posters — the same
    /// pipeline the social timelines use. Nil keeps every other feed
    /// exactly as it was.
    var videoCoordinator: FeedVideoCoordinator? = nil
    /// Video-first rows (the Video feed in Home): reels become
    /// full-width playing cells instead of thumbnail rows.
    var videoFirst: Bool = false

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(items, id: \.stableID) { item in
                FeedItemRow(item: item, feedID: feedID, videoCoordinator: videoCoordinator, videoFirst: videoFirst)
                    .onAppear {
                        if item.stableID == items.last?.stableID {
                            Task { await app.feeds.loadMoreFeed(feedID) }
                        }
                    }
            }
            if app.feeds.detailState(for: feedID).loadState == .loadingMore {
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            }
        }
        .onChange(of: items) { _, items in
            // Keep engagement consistent when returning to a post: the
            // canonical Post Detail reads the same store.
            app.postActions.ingest(items.compactMap { item in
                if case .post(let post) = item.payload { return post }
                return nil
            })
        }
    }
}

struct FeedItemRow: View {
    @Environment(AppEnvironment.self) private var app
    let item: FeedItem
    let feedID: String
    var videoCoordinator: FeedVideoCoordinator? = nil
    var videoFirst: Bool = false

    var body: some View {
        switch item.payload {
        case .post(let post):
            PostCard(
                post: post,
                ownership: app.postOwnership(for: post),
                onOpenPost: { openPost(post) },
                onOpenAuthor: { openAuthor(post) },
                onLike: {
                    if !post.liked { app.actingActor.celebrateEngagement(.like) }
                    Task { await app.postActions.toggleLike(post) }
                },
                onComment: { openPost(post) },
                onRepost: {
                    app.actingActor.celebrateEngagement(.repost)
                    Task { await app.postActions.toggleRepost(post) }
                },
                onSave: {
                    if !post.saved { ModulaMascotEvent.post(.save) }
                    Task { await app.postActions.toggleSave(post) }
                },
                onShare: {
                    ModulaMascotEvent.post(.share)
                    PostSharing.send(post, app: app)
                },
                onOpenMedia: { _ in openPost(post) },
                onOpenModule: { module in
                    app.navigation.push(.productHub(.module(module.id, .overview)))
                    HapticEngine.shared.play(.navigation)
                },
                videoCoordinator: videoCoordinator,
                style: .immersive
            )
            .accessibilityIdentifier("feeds.item.\(item.stableID)")
        case .reel(let reel):
            if videoFirst {
                FeedReelVideoCell(reel: reel, coordinator: videoCoordinator)
                    .accessibilityIdentifier("feeds.item.\(item.stableID)")
            } else {
                FeedReelRow(reel: reel)
                    .accessibilityIdentifier("feeds.item.\(item.stableID)")
            }
        case .topic(let topic):
            Button {
                app.navigation.open(.search(.section(.topics, topic.query)))
                HapticEngine.shared.play(.navigation)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "flame.fill")
                        .foregroundStyle(.orange)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Color.orange.opacity(0.12)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(topic.label).font(.body.weight(.semibold)).lineLimit(1)
                        if let count = topic.postCountLabel {
                            Text(count).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
            }
            .buttonStyle(.plain)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
            .accessibilityIdentifier("feeds.item.\(item.stableID)")
        case .featuredModule(let featured):
            Button {
                Task {
                    if let product = await app.feeds.resolveModule(featured) {
                        app.navigation.push(.productHub(.module(product.id, .overview)))
                        HapticEngine.shared.play(.navigation)
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "shippingbox.fill")
                        .foregroundStyle(app.appearance.liveAccent)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(app.appearance.liveAccent.opacity(0.12)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(featured.name).font(.body.weight(.semibold)).lineLimit(1)
                        if let status = featured.status {
                            Text(status).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
            }
            .buttonStyle(.plain)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
            .accessibilityIdentifier("feeds.item.\(item.stableID)")
        case .profile(let person):
            DiscoverPersonRow(
                person: person,
                followBusy: app.discover.followBusyID == person.id,
                onOpen: {
                    app.navigation.push(.profile(person.routeID, .overview))
                    HapticEngine.shared.play(.navigation)
                },
                onFollow: { handleFollow(person) }
            )
            .accessibilityIdentifier("feeds.item.\(item.stableID)")
        case .media(let media):
            DiscoverMediaPreview(media: media)
                .accessibilityIdentifier("feeds.item.\(item.stableID)")
        case .news(let news):
            NewsCard(news: news)
                .accessibilityIdentifier("feeds.item.\(item.stableID)")
        }
    }

    private func openPost(_ post: SocialPost) {
        app.postActions.ingest(post)
        app.navigation.push(.post(post.id, .root))
        HapticEngine.shared.play(.navigation)
    }

    private func openAuthor(_ post: SocialPost) {
        guard let author = post.author else { return }
        let routeID = author.handle.isEmpty ? author.id : author.handle
        app.navigation.push(.profile(routeID, .overview))
        HapticEngine.shared.play(.navigation)
    }

    private func handleFollow(_ person: DiscoverPerson) {
        if !app.auth.isSignedIn {
            app.navigation.requestAuthentication(returningTo: .profile(person.routeID, .overview))
            HapticEngine.shared.play(.navigation)
            return
        }
        Task {
            if person.isFollowing {
                await app.discover.unfollow(person)
            } else {
                _ = await app.discover.follow(person, signedIn: true)
            }
        }
    }
}

struct FeedReelRow: View {
    @Environment(AppEnvironment.self) private var app
    let reel: Reel

    var body: some View {
        Button {
            app.reels.ingest(seed: [reel])
            app.navigation.push(.reels(.reel(reel.id)))
            HapticEngine.shared.play(.navigation)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    if let url = reel.media?.posterURL ?? reel.media?.url {
                        ModulaDownsampledImage(url: url, pointSize: 160)
                            .frame(width: 72, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.secondary.opacity(0.2))
                            .frame(width: 72, height: 96)
                    }
                    Image(systemName: "play.fill")
                        .foregroundStyle(.white)
                        .shadow(radius: 4)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(reel.caption ?? "Reel")
                        .font(.body.weight(.semibold))
                        .lineLimit(2)
                    Text(reel.creator.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let duration = reel.durationLabel {
                        Text(duration)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
    }
}

/// A reel as a full-width video cell — the Video feed's lead row. The
/// surface is the same ModulaVideoSurface the post pipeline uses, fed
/// by the reel's own attachment and gated by the feed's coordinator, so
/// the most visible reel plays and the rest hold their posters. A reel
/// with nothing playable (still processing, or withdrawn) falls back
/// to the thumbnail row rather than faking a player.
struct FeedReelVideoCell: View {
    @Environment(AppEnvironment.self) private var app
    let reel: Reel
    var coordinator: FeedVideoCoordinator?

    private var cellHeight: CGFloat {
        guard let dims = reel.media?.dimensions, dims.width > 0, dims.height > 0 else { return 360 }
        // The feed column is about 360 pt wide; height follows the
        // video's real ratio, clamped to what a feed cell may claim.
        let ratio = CGFloat(dims.height) / CGFloat(dims.width)
        return min(max(360 * ratio, 240), 480)
    }

    var body: some View {
        if let attachment = reel.attachment, reel.availability == .playable {
            VStack(alignment: .leading, spacing: 8) {
                ModulaVideoSurface(
                    attachment: attachment,
                    coordinator: coordinator,
                    onExpand: { openReel() },
                    height: cellHeight,
                    immersive: true,
                    videoGravity: .resizeAspectFill
                )
                // Adaptive tab: the reel cell's own metadata for the mini strip.
                .environment(\.adaptiveVideoPost, AdaptiveVideoPostContext(
                    postID: reel.postID ?? reel.canonicalPost?.id ?? "",
                    body: reel.caption,
                    authorName: reel.creator.displayName, authorHandle: reel.creator.handle))
                Button {
                    openReel()
                } label: {
                    HStack(spacing: 10) {
                        ModulaAvatar(initials: reel.creator.initials, url: reel.creator.avatarURL, size: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(reel.creator.displayName)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            if let caption = reel.caption, !caption.isEmpty {
                                Text(caption)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } else {
            FeedReelRow(reel: reel)
        }
    }

    private func openReel() {
        app.reels.ingest(seed: [reel])
        app.navigation.push(.reels(.reel(reel.id)))
        HapticEngine.shared.play(.navigation)
    }
}

/// One Week Summary story: title, plain-text RSS summary, source name +
/// relative time, thumbnail when the feed sends one. Tap opens the story
/// in Modula's in-app browser via the app-wide openURL action
/// (ModulaLinkRouter) — the same route post links use.
struct NewsCard: View {
    @Environment(\.openURL) private var openURL
    let news: NewsItem

    var body: some View {
        Button {
            openURL(news.url)
            HapticEngine.shared.play(.navigation)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                if let imageURL = news.imageURL {
                    ModulaDownsampledImage(url: imageURL, pointSize: 192)
                        .frame(width: 96, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(news.title)
                        .font(.body.weight(.semibold))
                        .lineLimit(3)
                    if let summary = news.summary, !summary.isEmpty {
                        Text(summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                    HStack(spacing: 4) {
                        if !news.sourceName.isEmpty {
                            Text(news.sourceName)
                        }
                        if let publishedAt = news.publishedAt {
                            if !news.sourceName.isEmpty {
                                Text("·")
                            }
                            Text(publishedAt, style: .relative)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
    }
}
