import SwiftUI

/// One feed's timeline, shared by the pushed detail view and Home's feed
/// slot (design §6.2: Home IS the selected feed). Items reuse the cards
/// that exist: PostCard for posts, the Discover rows for topics, modules,
/// people and media, the Reels viewer for video. No new card types.
/// The detail header stays on `FeedDetailView` only — on Home the segment
/// (and the pill, when collapsed) already says which feed you are on.
struct FeedTimelineView: View {
    @Environment(AppEnvironment.self) private var app
    let feedID: String

    private var feed: ModulaFeed? { app.feeds.feed(id: feedID) }
    private var state: FeedDetailState { app.feeds.detailState(for: feedID) }

    var body: some View {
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
                ModulaErrorState(message: "This feed does not exist.") {}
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
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(state.items, id: \.stableID) { item in
                    FeedItemRow(item: item, feedID: feedID)
                        .onAppear {
                            if item.stableID == state.items.last?.stableID {
                                Task { await app.feeds.loadMoreFeed(feedID) }
                            }
                        }
                }
                if state.loadState == .loadingMore {
                    ProgressView()
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 12)
                }
            }
        }
    }
}
