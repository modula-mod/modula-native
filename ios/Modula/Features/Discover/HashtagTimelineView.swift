import SwiftUI

/// P10 — hashtag timeline: tapping a hashtag anywhere in the app opens its live
/// timeline (X / IG / Threads model). The tag is normalised on entry (no '#',
/// lowercased) so "#Modula", "Modula" and deep links all land on one timeline.
///
/// Data: `GET /v1/hashtags/:tag` (server #364, canonical) — a `FeedPage` of
/// `FeedItem`s (post inside `payload`) plus `hashtag` metadata, with the count
/// nested under `hashtag.postCount`. While that route is not live the repository
/// falls back to post search for `#tag`, so this screen works against an older
/// server build. Follow state comes from the server timeline, never inferred
/// locally; the follow button only appears once the server has answered.
struct HashtagTimelineView: View {
    let tag: String
    @Environment(AppEnvironment.self) private var app

    private var normalized: String { HashtagTag.normalized(tag) }
    private var state: HashtagTimelineState { app.discover.hashtagTimeline(for: normalized) }

    var body: some View {
        Group {
            if !HashtagTag.isValid(tag) {
                ModulaEmptyState(title: "That hashtag doesn't look right.", message: "Try another hashtag.", symbol: "number")
                    .padding(.top, 40)
            } else {
                timeline
            }
        }
        .modulaCanvas()
        .navigationTitle(HashtagTag.display(normalized))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if HashtagTag.isValid(tag) { topicMenu }
            }
        }
        // Find 891: keyed to the acting identity as well as the tag,
        // so switching identity cancels this load and starts the new
        // identity's own; the store's per-tag generation drops any
        // reply that ignores cancellation and finishes anyway.
        .task(id: "\(app.auth.account?.accountId ?? "signed-out")|\(normalized)") {
            await app.discover.loadHashtagIfNeeded(normalized)
            // The search fallback carries no follow state — the followed list is
            // the second source for it (server, never inferred locally).
            if app.discover.hashtagTimeline(for: normalized).followed == nil {
                await app.discover.loadFollowedHashtagsIfNeeded()
            }
        }
        .accessibilityIdentifier("hashtag.timeline")
    }

    @ViewBuilder
    private var timeline: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                header
                switch state.loadState {
                case .loading where state.items.isEmpty:
                    ForEach(0..<3, id: \.self) { _ in DiscoverSkeleton(kind: .post) }
                case .failed(let message) where state.items.isEmpty:
                    ModulaErrorState(message: message) {
                        Task { await app.discover.refreshHashtag(normalized) }
                    }
                    .padding(.top, 40)
                case _ where state.items.isEmpty:
                    ModulaEmptyState(
                        title: "No posts with \(HashtagTag.display(normalized)) yet.",
                        message: "Check back soon — or be the first to post about it.",
                        symbol: "number"
                    )
                    .padding(.top, 28)
                default:
                    let ids = state.items.map(\.id)
                    ForEach(state.items) { post in
                        SharedFeedPostCard(post: post.asSocialPost(), identifierPrefix: "hashtag")
                            .padding(.horizontal, -ModulaLayout.contentInset)
                            .padding(.horizontal, ModulaLayout.postBleedGutter)
                            .onAppear {
                                if DiscoverAutoPaging.shouldLoadMore(at: post.id, in: ids, hasMore: state.nextCursor != nil) {
                                    Task { await app.discover.loadMoreHashtag(normalized) }
                                }
                            }
                    }
                    if state.loadState == .loadingMore {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .accessibilityLabel("Loading more posts")
                    } else if state.nextCursor != nil {
                        Button("Load more") {
                            Task { await app.discover.loadMoreHashtag(normalized) }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("hashtag.load-more")
                    }
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        .modulaRefreshable {
            await app.discover.refreshHashtag(normalized)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(HashtagTag.display(normalized))
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            if let count = state.postCount {
                Text("\(count) \(count == 1 ? "post" : "posts")\(followerSuffix)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text("Latest posts with this hashtag.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let followed = followed {
                Button {
                    Task { await app.discover.setHashtagFollow(!followed, for: normalized) }
                } label: {
                    Label(followed ? "Following" : "Follow", systemImage: followed ? "checkmark" : "plus")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .modulaGlass(in: Capsule(), interactive: true, tint: nil)
                .accessibilityIdentifier("hashtag.follow")
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
    }

    private var followerSuffix: String {
        guard let count = state.followerCount, count > 0 else { return "" }
        return " · \(count) \(count == 1 ? "follower" : "followers")"
    }

    /// Follow state for this tag: the server timeline first; the followed list
    /// when the timeline came from the search fallback (which carries none).
    /// Nil until a server source has answered — never inferred locally.
    private var followed: Bool? {
        if let followed = state.followed { return followed }
        guard app.discover.followedHashtagsLoaded else { return nil }
        return app.discover.isFollowingHashtag(normalized)
    }

    /// "Your Algorithm" for this one tag: tune it without opening the full sheet.
    private var topicMenu: some View {
        let current = app.discover.topicPreference(for: normalized)
        return Menu {
            Button {
                Task { await app.discover.setTopicPreference(.more, for: normalized) }
            } label: {
                Label("See more of \(HashtagTag.display(normalized)) in Explore", systemImage: current == .more ? "checkmark" : "arrow.up")
            }
            Button {
                Task { await app.discover.setTopicPreference(.less, for: normalized) }
            } label: {
                Label("See less of \(HashtagTag.display(normalized)) in Explore", systemImage: current == .less ? "checkmark" : "arrow.down")
            }
            Button {
                Task { await app.discover.setTopicPreference(.hidden, for: normalized) }
            } label: {
                Label("Hide \(HashtagTag.display(normalized)) in Explore", systemImage: current == .hidden ? "checkmark" : "eye.slash")
            }
            if current != nil {
                Button {
                    Task { await app.discover.setTopicPreference(nil, for: normalized) }
                } label: {
                    Label("Show normally", systemImage: "arrow.counterclockwise")
                }
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .accessibilityLabel("Tune \(HashtagTag.display(normalized))")
        }
        .accessibilityIdentifier("hashtag.topic-menu")
    }
}

/// P10 — curated topic-feed detail: tapping a topic in the Topics tab opens its
/// live items (`GET /v1/topics/:slug/items`, a `FeedPage` — same shape as the
/// hashtag timeline, post inside `FeedItem.payload`). The header comes from
/// `GET /v1/topics/:slug`. Algorithm controls never filter this feed — the
/// server applies them to Explore ranking only — so every item shows.
struct TopicFeedView: View {
    let slug: String
    @Environment(AppEnvironment.self) private var app

    private var state: TopicFeedState { app.discover.topicFeed(for: slug) }

    var body: some View {
        Group {
            timeline
        }
        .modulaCanvas()
        .navigationTitle(state.topic?.label ?? slug)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: slug) {
            await app.discover.loadTopicFeedIfNeeded(slug)
        }
        .accessibilityIdentifier("topic.feed")
    }

    @ViewBuilder
    private var timeline: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                header
                switch state.loadState {
                case .loading where state.items.isEmpty:
                    ForEach(0..<3, id: \.self) { _ in DiscoverSkeleton(kind: .post) }
                case .failed(let message) where state.items.isEmpty:
                    ModulaErrorState(message: message) {
                        Task { await app.discover.refreshTopicFeed(slug) }
                    }
                    .padding(.top, 40)
                case _ where state.items.isEmpty:
                    ModulaEmptyState(
                        title: "No posts in this topic yet.",
                        message: "Check back soon — or be the first to post about it.",
                        symbol: "number"
                    )
                    .padding(.top, 28)
                default:
                    let ids = state.items.map(\.id)
                    ForEach(state.items) { post in
                        SharedFeedPostCard(post: post.asSocialPost(), identifierPrefix: "topic")
                            .padding(.horizontal, -ModulaLayout.contentInset)
                            .padding(.horizontal, ModulaLayout.postBleedGutter)
                            .onAppear {
                                if DiscoverAutoPaging.shouldLoadMore(at: post.id, in: ids, hasMore: state.nextCursor != nil) {
                                    Task { await app.discover.loadMoreTopicFeed(slug) }
                                }
                            }
                    }
                    if state.loadState == .loadingMore {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .accessibilityLabel("Loading more posts")
                    } else if state.nextCursor != nil {
                        Button("Load more") {
                            Task { await app.discover.loadMoreTopicFeed(slug) }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("topic.load-more")
                    }
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        .modulaRefreshable {
            await app.discover.refreshTopicFeed(slug)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(state.topic?.label ?? slug)
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            if let summary = state.topic?.summary, !summary.isEmpty {
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
    }
}
