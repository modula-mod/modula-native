import SwiftUI

/// P10 — Explore grid: a ranked 3-column grid of the top photos and reels
/// (IG Explore model). Ranked server-side by `GET /v1/discover/explore`
/// (server #364, canonical): each cell is `{ kind, id, media, post }` and the
/// tile lays out from `cell.media` only — the full post is only needed on
/// tap-through. Until that route is live the repository ranks the dashboard
/// payload on device (engagement, then recency) and the store applies
/// "Your Algorithm" preferences on top of the fallback only.
///
/// Tiles are stills: video tiles show their poster with a play badge and open the
/// reel player on tap (muted autoplay in the grid is follow-up work, not v1).
///
/// Tiles are stills: video tiles show their poster with a play badge and open the
/// reel player on tap (muted autoplay in the grid is follow-up work, not v1).
struct ExploreGridView: View {
    let state: ExploreState
    var onPost: (DiscoverPost) -> Void
    var onReel: (Reel) -> Void
    var onRetry: () -> Void
    var onLoadMore: () -> Void
    var onAlgorithm: () -> Void

    private let columns = [
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            switch state.loadState {
            case .loading where state.items.isEmpty, .idle where state.items.isEmpty:
                // Loading-state law (audit B3): bounded skeleton.
                ModulaBoundedLoading(onRetry: onRetry) {
                    LazyVGrid(columns: columns, spacing: 2) {
                        ForEach(0..<9, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.secondary.opacity(0.12))
                                .aspectRatio(1, contentMode: .fit)
                        }
                    }
                    .accessibilityLabel("Loading Explore")
                }
            case .failed(let message) where state.items.isEmpty:
                ModulaErrorState(message: message, retry: onRetry)
                    .padding(.top, 40)
            case _ where state.items.isEmpty:
                ModulaEmptyState(
                    title: "Nothing to explore yet.",
                    message: "Photos and reels will appear here once there is something to rank.",
                    symbol: "square.grid.2x2"
                )
                .padding(.top, 28)
            default:
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(state.items) { item in
                        ExploreGridTile(item: item) {
                            switch item {
                            case .post(let post): onPost(post)
                            case .reel(let reel): onReel(reel)
                            }
                        }
                    }
                }
                if state.loadState == .loadingMore {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityLabel("Loading more")
                } else if state.nextCursor != nil {
                    Button("Load more", action: onLoadMore)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("explore.load-more")
                }
            }
        }
        .accessibilityIdentifier("explore.grid")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Top photos and reels, ranked for you.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button {
                onAlgorithm()
            } label: {
                Label("Your Algorithm", systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("explore.algorithm")
        }
    }
}

private struct ExploreGridTile: View {
    let item: ExploreItem
    var onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            ZStack(alignment: .bottomLeading) {
                ModulaMediaPlaceholder(hex: item.colour, symbol: item.isVideo ? "play.rectangle.fill" : "photo.fill")
                if let url = item.imageURL {
                    ModulaRemoteImage(url: url, cacheKey: "explore:\(item.id)", maximumPixelSize: 600) { phase in
                        if case .success(let image) = phase {
                            Image(uiImage: image).resizable().scaledToFill()
                        }
                    }
                }
                LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .center, endPoint: .bottom)
                HStack(spacing: 4) {
                    if item.isVideo {
                        Image(systemName: "play.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                    }
                    if item.likeCount > 0 {
                        Label("\(item.likeCount)", systemImage: "heart.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    Spacer(minLength: 0)
                }
                .padding(6)
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.accessibilityLabel)
    }
}
