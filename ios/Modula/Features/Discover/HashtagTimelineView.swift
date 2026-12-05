import SwiftUI

/// P10 — hashtag timeline: tapping a hashtag anywhere in the app opens its live
/// timeline (X / IG / Threads model). The tag is normalised on entry (no '#',
/// lowercased) so "#Modula", "Modula" and deep links all land on one timeline.
///
/// Data: `GET /v1/hashtags/:tag/posts` (server P10, built in parallel); while that
/// route is not live the repository falls back to post search for `#tag`, so this
/// screen works against production today.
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
        .task(id: normalized) {
            await app.discover.loadHashtagIfNeeded(normalized)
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
        .refreshable {
            await app.discover.refreshHashtag(normalized)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(HashtagTag.display(normalized))
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            if let count = state.postCount {
                Text("\(count) \(count == 1 ? "post" : "posts")")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text("Latest posts with this hashtag.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
    }

    /// "Your Algorithm" for this one tag: tune it without opening the full sheet.
    private var topicMenu: some View {
        let current = app.discover.topicPreference(for: normalized)
        return Menu {
            Button {
                app.discover.setTopicPreference(.more, for: normalized)
            } label: {
                Label("See more of \(HashtagTag.display(normalized))", systemImage: current == .more ? "checkmark" : "arrow.up")
            }
            Button {
                app.discover.setTopicPreference(.less, for: normalized)
            } label: {
                Label("See less of \(HashtagTag.display(normalized))", systemImage: current == .less ? "checkmark" : "arrow.down")
            }
            Button {
                app.discover.setTopicPreference(.hidden, for: normalized)
            } label: {
                Label("Hide \(HashtagTag.display(normalized))", systemImage: current == .hidden ? "checkmark" : "eye.slash")
            }
            if current != nil {
                Button {
                    app.discover.setTopicPreference(nil, for: normalized)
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
