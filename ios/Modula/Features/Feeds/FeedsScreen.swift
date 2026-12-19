import SwiftUI

// Feeds home (design section 4): My Feeds, in pin order, plus the Feed
// Builder entry. Featured (server phase 2, `GET /v1/feeds/featured`) and
// Discover New Feeds (server phase 4, `GET /v1/feeds/discover`) do not
// exist on the server yet — their sections hide themselves until the
// endpoints answer, instead of faking a static list.
// Tapping a row selects the feed in Home (SPEC §7: Home IS the feed); the
// info button opens the feed detail (share / follow / edit).
struct FeedsScreen: View {
    @Environment(AppEnvironment.self) private var app
    @State private var showingBuilder = false
    @State private var showingPins = false
    @State private var showingQuiet = false
    @State private var discoverQuery = ""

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
                pinsAndQuietSection
                starterPacksSection
                featuredSection
                discoverSection
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 24)
        }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .navigationTitle("Feeds")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    guardSignedIn {
                        showingBuilder = true
                        HapticEngine.shared.play(.navigation)
                    }
                } label: {
                    Label("New feed", systemImage: "plus")
                }
                .accessibilityIdentifier("feeds.new")
            }
        }
        .task {
            await app.feeds.loadMyFeedsIfNeeded()
            await app.feeds.loadFeaturedIfNeeded()
            await app.feeds.loadDiscoverIfNeeded()
        }
        .modulaRefreshable {
            await app.feeds.refreshMyFeeds()
            await app.feeds.refreshDiscover()
        }
        .sheet(isPresented: $showingPins) {
            Group {
                ModulaSheet(sizing: .form) {
                    PinRegistrySheet()
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showingQuiet) {
            Group {
                ModulaSheet(sizing: .form) {
                    QuietListSheet()
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showingBuilder) {
            Group {
                ModulaSheet(sizing: .form) {
                    FeedBuilderView { created in
                        app.navigation.push(.feeds(.feed(created.id)))
                    }
                }
            }
            .modulaSheetStyle()
        }
        .overlay(alignment: .bottom) {
            if let message = app.feeds.actionError {
                ModulaErrorBanner(message: message, identifier: "feeds.banner") {
                    app.feeds.clearActionError()
                }
            }
        }
        .accessibilityIdentifier("feeds.list")
    }

    private func guardSignedIn(_ action: () -> Void) {
        if app.auth.isSignedIn {
            action()
        } else {
            app.navigation.requestAuthentication(returningTo: .feeds(.list))
            HapticEngine.shared.play(.navigation)
        }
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

    // Finds 401/404/407: one registry for everything pinnable, and the
    // one reviewable Quiet list, beside the feeds they govern.
    private var pinsAndQuietSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModulaSectionHeader(title: "Yours", style: .compact)
            entryRow(
                symbol: "pin.fill", title: "Everything pinnable",
                detail: "Feeds and lists, topics, communities and channels in one pin order.",
                identifier: "feeds.pins") { showingPins = true }
            entryRow(
                symbol: "moon.zzz.fill", title: "Quiet list",
                detail: "Topics resting for 24 hours, and identities whose reposts are quiet.",
                identifier: "feeds.quiet") { showingQuiet = true }
        }
    }

    private func entryRow(symbol: String, title: String, detail: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button {
            guardSignedIn { action(); HapticEngine.shared.play(.navigation) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.headline)
                    .foregroundStyle(app.appearance.liveAccent)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(app.appearance.liveAccent.opacity(0.12)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
        .accessibilityIdentifier(identifier)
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

    /// Popular With Friends (server phase 2). Hidden until the endpoint
    /// exists — a 404 marks the section unavailable, never an error.
    @ViewBuilder
    private var featuredSection: some View {
        if !app.feeds.featuredUnavailable, !app.feeds.featuredFeeds.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ModulaSectionHeader(title: "Featured feeds", style: .compact)
                Text("Popular with friends and the community.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                ForEach(app.feeds.featuredFeeds) { feed in
                    FeedRow(feed: feed)
                }
            }
        }
    }

    /// Discover New Feeds (server phase 4): community-built feeds, search
    /// and pin any feed. Hidden until the endpoint exists — a 404 marks
    /// the section unavailable, never an error, and never a static list.
    @ViewBuilder
    private var discoverSection: some View {
        if !app.feeds.discoverUnavailable {
            VStack(alignment: .leading, spacing: 10) {
                ModulaSectionHeader(title: "Discover New Feeds", style: .compact)
                Text("Choose your own timeline! Feeds built by the community help you find content you love.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                TextField("Search feeds", text: $discoverQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit {
                        Task { await app.feeds.refreshDiscover(query: discoverQuery) }
                    }
                    .padding(12)
                    .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
                    .accessibilityIdentifier("feeds.discover.search")
                switch app.feeds.discoverState {
                case .loading where app.feeds.discoverFeeds.isEmpty:
                    ProgressView()
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 12)
                case .failed(let message) where app.feeds.discoverFeeds.isEmpty:
                    ModulaErrorState(message: message) {
                        Task { await app.feeds.refreshDiscover(query: discoverQuery) }
                    }
                case _ where app.feeds.discoverFeeds.isEmpty:
                    Text("No community feeds to discover yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                default:
                    ForEach(app.feeds.discoverFeeds) { feed in
                        FeedRow(feed: feed)
                    }
                }
            }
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
            detailButton
            likeButton
            pinButton
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
    }

    /// Feed detail (share / follow / edit) — the row itself selects the
    /// feed in Home, so detail is a separate, explicit target.
    private var detailButton: some View {
        Button {
            app.navigation.push(.feeds(.feed(feed.id)))
            HapticEngine.shared.play(.navigation)
        } label: {
            Image(systemName: "info.circle")
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About \(feed.title)")
        .accessibilityIdentifier("feeds.row.\(feed.id).detail")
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
