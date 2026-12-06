import SwiftUI

// Feeds home (design section 4): My Feeds, in pin order. Discover New
// Feeds is NOT here yet: it needs server phase 4 (GET /v1/feeds/discover),
// which does not exist in phase 1. Do not fake it with a static list.
struct FeedsScreen: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                header
                switch app.feeds.myFeedsState {
                case .loading where app.feeds.myFeeds.isEmpty:
                    ProgressView()
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 40)
                        .accessibilityIdentifier("feeds.loading")
                case .failed(let message) where app.feeds.myFeeds.isEmpty:
                    ModulaErrorState(message: message) {
                        Task { await app.feeds.refreshMyFeeds() }
                    }
                    .padding(.top, 40)
                    .accessibilityIdentifier("feeds.error")
                case _ where app.feeds.myFeeds.isEmpty:
                    ModulaEmptyState(
                        title: "No feeds yet.",
                        message: "Feeds you pin will live here.",
                        symbol: "rectangle.stack"
                    )
                    .padding(.top, 28)
                    .accessibilityIdentifier("feeds.empty")
                default:
                    myFeedsSection
                }
                starterPacksSection
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 24)
        }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .navigationTitle("Feeds")
        .task { await app.feeds.loadMyFeedsIfNeeded() }
        .refreshable { await app.feeds.refreshMyFeeds() }
        .overlay(alignment: .bottom) {
            if let message = app.feeds.actionError {
                ModulaErrorBanner(message: message, identifier: "feeds.banner") {
                    app.feeds.clearActionError()
                }
            }
        }
        .accessibilityIdentifier("feeds.list")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Feeds")
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Text("All the feeds you have saved, right in one place.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
    }

    private var myFeedsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModulaSectionHeader(title: "My Feeds", style: .compact)
            ForEach(app.feeds.myFeeds) { feed in
                FeedRow(feed: feed)
            }
        }
    }

    // P11 entry point: Starter Packs live next to My Feeds.
    private var starterPacksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModulaSectionHeader(title: "Starter Packs", style: .compact)
            Button {
                app.navigation.push(.starterPack(.list))
                HapticEngine.shared.play(.navigation)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "person.2.badge.plus")
                        .font(.headline)
                        .foregroundStyle(app.appearance.liveAccent)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(app.appearance.liveAccent.opacity(0.12)))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Starter Packs")
                            .font(.body.weight(.semibold))
                            .lineLimit(1)
                        Text("Bundles of accounts and feeds — follow a whole pack with one tap.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(.plain)
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
            .accessibilityIdentifier("feeds.starter-packs")
        }
    }
}

// One My Feeds row: icon, title, description, like count, pin and like
// controls, chevron. The row selects the feed in Home, in place — the
// pushed detail view is only for deep links and shares now. Pin and like
// are their own buttons so they never navigate by accident.
struct FeedRow: View {
    @Environment(AppEnvironment.self) private var app
    let feed: ModulaFeed

    var body: some View {
        HStack(spacing: 12) {
            Button {
                app.navigation.replaceContext(with: .home(feed.id))
                HapticEngine.shared.play(.navigation)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: feed.symbol)
                        .font(.headline)
                        .foregroundStyle(app.appearance.liveAccent)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(app.appearance.liveAccent.opacity(0.12)))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(feed.title)
                            .font(.body.weight(.semibold))
                            .lineLimit(1)
                        Text(feed.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        if let likeLabel = feed.likeCountLabel {
                            Text(likeLabel)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("\(feed.title). \(feed.description)")
            .accessibilityIdentifier("feeds.row.\(feed.id)")
            likeButton
            pinButton
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
    }

    private var likeButton: some View {
        Button {
            guardSignedIn {
                Task { await app.feeds.toggleLike(feed) }
                HapticEngine.shared.play(.selection)
            }
        } label: {
            Image(systemName: feed.liked ? "heart.fill" : "heart")
                .font(.body)
                .foregroundStyle(feed.liked ? .red : .secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(app.feeds.likeBusyID == feed.id)
        .accessibilityLabel(feed.liked ? "Unlike \(feed.title)" : "Like \(feed.title)")
        .accessibilityIdentifier("feeds.row.\(feed.id).like")
    }

    private var pinButton: some View {
        // The pin reflects segment membership, not the server pin: the
        // server seeds no pins, so a launch feed is a segment while
        // unpinned server-side — one tap removes it from the segments.
        let pinned = app.feeds.isSegmentMember(feed)
        return Button {
            guardSignedIn {
                Task { await app.feeds.toggleSegmentMembership(feed) }
                HapticEngine.shared.play(.selection)
            }
        } label: {
            Image(systemName: pinned ? "pin.fill" : "pin")
                .font(.body)
                .foregroundStyle(pinned ? app.appearance.liveAccent : .secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(app.feeds.pinBusyID == feed.id)
        .accessibilityLabel(pinned ? "Unpin \(feed.title)" : "Pin \(feed.title)")
        .accessibilityIdentifier("feeds.row.\(feed.id).pin")
    }

    private func guardSignedIn(_ action: () -> Void) {
        if app.auth.isSignedIn {
            action()
        } else {
            app.navigation.requestAuthentication(returningTo: .feeds(.list))
            HapticEngine.shared.play(.navigation)
        }
    }
}
