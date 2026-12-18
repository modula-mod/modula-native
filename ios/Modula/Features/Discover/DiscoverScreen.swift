import SwiftUI

struct DiscoverScreen: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellChromeMetrics) private var shellChromeMetrics
    /// Only flips at the threshold, so scrolling doesn't storm state every frame.
    @State private var collapsed = false
    /// Expanded header height, reserved in both states so collapsing never changes the
    /// scroll view's top inset (which used to shift the offset back across the threshold
    /// and flip collapsed on/off forever, hanging the main thread).
    @State private var expandedHeaderHeight: CGFloat = 0
    /// Round 52: people you marked "Not interested" (on this iPhone).
    @AppStorage(DiscoverHiddenPeople.storageKey) private var hiddenPeopleRaw = ""
    /// P10 — "Your Algorithm" sheet.
    @State private var showingAlgorithm = false
    @Namespace private var glassNS

    private var section: DiscoverRoute {
        if case .discover(let route) = app.navigation.root(for: .discover) {
            return route
        }
        return .trending
    }

    var body: some View {
        Group {
            ZStack {
                ForEach(DiscoverRoute.allCases, id: \.self) { scope in
                    if app.discover.visitedScopes.contains(scope) {
                        scopeScroll(scope)
                            .opacity(scope == section ? 1 : 0)
                            .allowsHitTesting(scope == section)
                            .accessibilityHidden(scope != section)
                    }
                }
            }
        }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .navigationTitle("Discover")
        .navigationBarTitleDisplayMode(.inline)
        // One title: the large "Discover" lives in the page; the small bar title only fades in
        // once the large title has scrolled away (same as Profile).
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Discover")
                    .font(.headline.weight(.semibold))
                    .opacity(collapsed ? 1 : 0)
                    .offset(y: collapsed || reduceMotion ? 0 : 6)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: collapsed)
                    .accessibilityHidden(!collapsed)
            }
        }
        // Overlay (not safeAreaInset): the scroll views reserve the expanded header's height
        // as fixed top padding, so collapsing never changes their insets, and the collapsed
        // bar sits flush on top of the content instead of a tall, see-through inset.
        .overlay(alignment: .top) {
            header
        }
        .overlay(alignment: .bottom) {
            if let message = app.discover.actionError {
                ModulaErrorBanner(message: message, identifier: "discover.banner") {
                    app.discover.clearActionError()
                }
            }
        }
        .task(id: section) {
            app.discover.markVisited(section)
            await app.discover.loadIfNeeded(section)
        }
        .onAppear { app.discover.markVisited(section) }
        .sheet(isPresented: $showingAlgorithm) {
            Group {
                ModulaSheet(sizing: .form) {
                    YourAlgorithmSheet()
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityIdentifier("discover.\(section.rawValue)")
        .accessibilityValue(RouteSerializer.serialize(.discover(section)))
    }

    private var searchEntry: some View {
        DiscoverSearchEntry(
            compact: collapsed,
            action: {
                app.navigation.open(.search(.root(nil)))
                HapticEngine.shared.play(.navigation)
            },
            onCustomise: section.hasFilters ? {
                PresentationCoordinator.present(.discoverFilter, in: app.navigation)
                HapticEngine.shared.play(.contextOpen)
            } : nil,
            onRefresh: {
                Task {
                    await app.discover.refresh(section)
                    HapticEngine.shared.play(.confirmation)
                }
            }
        )
    }

    private var chips: some View {
        DiscoverScopePicker(selection: section, compact: collapsed) { destination in
            app.discover.markVisited(destination)
            app.navigation.replaceContext(with: .discover(destination))
        }
    }

    /// Expanded: search row + chip row. Collapsed: one slim bar (chips + search icon + menu).
    private var header: some View {
        ModulaGlassGroup(spacing: 8) {
            Group {
                if collapsed {
                    // One compact row: chips take the remaining width, search + filter hug the trailing edge.
                    HStack(spacing: 8) {
                        chips
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .layoutPriority(0)
                        searchEntry
                            .modulaGlassID("discover.search", in: glassNS)
                            .fixedSize()
                            .layoutPriority(1)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Discover")
                                .font(.largeTitle.bold())
                                .accessibilityAddTraits(.isHeader)
                            Text("People, posts, modules and topics.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        searchEntry.modulaGlassID("discover.search", in: glassNS)
                        chips
                    }
                }
            }
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .background {
            // Shared progressive blur (as on Profile): content shows through, strongest at the
            // top and fading out below the bar. Only once the title has scrolled away; at rest
            // nothing sits behind the header.
            ModulaEdgeBlur(
                edge: .top,
                extendsIntoSafeArea: false,
                solid: 0.45,
                reduceTransparency: reduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
            )
            .padding(.bottom, -ModulaEdgeBlur.restingFade)
            .ignoresSafeArea(edges: .top)
            .opacity(collapsed ? 1 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: collapsed)
            .allowsHitTesting(false)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { height in
            // Only the expanded layout defines the reserved height; ignore collapsed/animating sizes.
            if !collapsed, height > expandedHeaderHeight { expandedHeaderHeight = height }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.38, dampingFraction: 0.86), value: collapsed)
    }

    @ViewBuilder
    private func scopeScroll(_ scope: DiscoverRoute) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                content(for: scope)
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            // The header is an overlay: reserve its expanded height once (fixed, so the
            // collapse threshold can't feed back into the inset).
            .padding(.top, 8 + expandedHeaderHeight)
            // The shell's own number, not a copy of it: 140 was right for
            // one chrome configuration and wrong whenever the Tools row
            // or tab bar changed height. Floored at the Settings clearance
            // (SettingsInsets.bottom): the audit caught the last module
            // strip half-covered by the floating tab bar when the shell
            // number alone came up short (B11).
            .padding(.bottom, max(shellChromeMetrics.contentBottomInset, SettingsInsets.bottom))
            .modulaPullContentEffects()
            .modulaScrollsToTopOnReselect(.discover)
        }
        .onScrollGeometryChange(for: Bool.self) { [collapsed] geo in
            DiscoverHeaderCollapse.isCollapsed(offset: geo.contentOffset.y + geo.contentInsets.top, current: collapsed)
        } action: { _, isCollapsed in
            guard scope == section, isCollapsed != collapsed else { return }
            collapsed = isCollapsed
        }
        .modulaSoftScrollEdge()
        // Our own progressive blur sits behind the header; the system top edge effect would stack on it.
        .modifier(DiscoverTopEdgeEffectHidden())
        .modulaFreezesScrollDuringReactions()
        .environment(\.modulaHeroScope, "discover.\(scope.rawValue)")
        .modulaShellPullActions(liftsAboveContent: false) {
            await app.discover.refresh(scope)
            HapticEngine.shared.play(.confirmation)
        }
    }

    @ViewBuilder
    private func content(for scope: DiscoverRoute) -> some View {
        switch scope {
        case .trending: trendingContent
        case .explore: exploreContent
        case .people: peopleContent
        case .topics: topicsContent
        case .posts: postsContent
        case .modules: modulesContent
        }
    }

    @ViewBuilder private var trendingContent: some View {
        let state = app.discover.trending
        switch state.loadState {
        case .loading where state.dashboard == nil, .idle where state.dashboard == nil:
            // The loading-state law (audit B3): the skeleton is bounded —
            // past the shared limit it becomes the shared error state, and
            // Try Again re-runs the load. `.idle` waits here too, so a load
            // that never started can never read as an empty section.
            ModulaBoundedLoading(onRetry: { Task { await app.discover.refresh(.trending) } }) {
                trendingSkeleton
            }
        case .failed(let message) where state.dashboard == nil:
            ModulaErrorState(message: message) {
                Task { await app.discover.refresh(.trending) }
            }
            .padding(.top, 40)
            .accessibilityIdentifier("discover.error")
        case _ where state.dashboard == nil:
            ModulaEmptyState(title: "Nothing trending here yet.", message: "Check back soon.", symbol: "safari")
                .padding(.top, 28)
        default:
            if let dashboard = state.dashboard {
                DiscoverDashboardView(
                    dashboard: Self.personalised(dashboard, preferences: app.discover.topicPreferences),
                    previewPosts: state.previewPosts,
                    // Settings → Personalisation → Recommendations → "Suggested modules".
                    featuredProducts: ModulaPreferences.showsModuleSuggestions ? featuredProducts : [],
                    installedIDs: app.catalogue.installedIDs,
                    followBusyID: app.discover.followBusyID,
                    onTopic: openTopic,
                    onPerson: openPerson,
                    onFollow: handleFollow,
                    onSeePeople: { app.navigation.replaceContext(with: .discover(.people)) },
                    onPost: openPost,
                    onModule: openModule,
                    onSeeModules: { app.navigation.replaceContext(with: .discover(.modules)) },
                    onReel: { reel in self.openReel(reel, seed: dashboard.reels) }
                )
            }
        }
    }

    /// P10 — Explore grid tab: ranked photos and reels. Pull-to-refresh and the
    /// header collapse are owned by `scopeScroll`, like every other scope.
    @ViewBuilder private var exploreContent: some View {
        let state = app.discover.explore
        ExploreGridView(
            state: state,
            onPost: openPost,
            onReel: { reel in
                let seed = state.items.compactMap { item -> Reel? in
                    if case .reel(let r) = item { return r }
                    return nil
                }
                openReel(reel, seed: seed)
            },
            onRetry: { Task { await app.discover.refresh(.explore) } },
            onLoadMore: { Task { await app.discover.loadMore(.explore) } },
            onAlgorithm: { showingAlgorithm = true }
        )
    }

    /// Shared reel opener (Trending shelf + Explore grid): module-backed /
    /// non-video items open their post instead of a blank player.
    private func openReel(_ reel: Reel, seed: [Reel]) {
        guard reel.attachment != nil else {
            if let postID = reel.postID {
                app.postActions.ingest(reel.asSocialPost())
                app.navigation.push(.post(postID, .root))
                HapticEngine.shared.play(.navigation)
            }
            return
        }
        app.reels.ingest(seed: seed)
        app.navigation.push(.reels(.reel(reel.id)))
        HapticEngine.shared.play(.navigation)
    }

    @ViewBuilder private var peopleContent: some View {
        let state = app.discover.people
        let hidden = DiscoverHiddenPeople.ids(hiddenPeopleRaw)
        let all = app.discover.visiblePeople()
        let items = hidden.isEmpty ? all : all.filter { !hidden.contains($0.id) }
        let hiddenHere = all.count - items.count
        switch state.loadState {
        case .loading where state.items.isEmpty, .idle where state.items.isEmpty:
            // Loading-state law (audit B3): bounded skeleton.
            ModulaBoundedLoading(onRetry: { Task { await app.discover.refresh(.people) } }) {
                ForEach(0..<6, id: \.self) { _ in DiscoverSkeleton(kind: .person) }
            }
        case .failed(let message) where state.items.isEmpty:
            ModulaErrorState(message: message) { Task { await app.discover.refresh(.people) } }
                .padding(.top, 40)
        case _ where items.isEmpty:
            ModulaEmptyState(title: "No people found.",
                             message: state.filter.isActive ? "Nobody loaded matches these filters." : "People to follow will show up here.",
                             symbol: "person.2",
                             primaryTitle: hiddenHere > 0 ? "Show \(hiddenHere) Hidden" : nil,
                             primaryAction: hiddenHere > 0 ? { showHiddenPeople() } : nil)
                .padding(.top, 28)
        default:
            LazyVStack(spacing: 0) {
                ForEach(items) { person in
                    DiscoverPersonRow(
                        person: person,
                        followBusy: app.discover.followBusyID == person.id,
                        onOpen: { openPerson(person) },
                        onFollow: { handleFollow(person) }
                    )
                    .contextMenu {
                        Button("Not Interested", systemImage: "hand.thumbsdown") { hidePerson(person) }
                    }
                    Divider().padding(.leading, 56)
                }
                if hiddenHere > 0 {
                    ModulaChip(title: "\(hiddenHere) hidden · Show", selected: false, symbol: "eye", size: .small) {
                        showHiddenPeople()
                    }
                    .padding(.top, 14)
                    .accessibilityIdentifier("discover.people.hidden.show")
                }
            }
        }
    }

    /// Two columns normally; one column at accessibility text sizes so
    /// topic titles are not truncated to a couple of letters.
    private var topicColumns: [GridItem] {
        // Equal gutters both ways; 2 columns on phones, more on iPad / landscape (cards ≥ 160 pt).
        dynamicTypeSize.isAccessibilitySize
            ? ModulaGrid.columns(1, spacing: ModulaSpacing.gutter)
            : [GridItem(.adaptive(minimum: 160), spacing: ModulaSpacing.gutter)]
    }

    @ViewBuilder private var topicsContent: some View {
        let state = app.discover.topics
        // P10 — the Topics tab lists the server's curated topic feeds
        // (`GET /v1/topics`). Algorithm controls never hide these feeds — the
        // server applies them to Explore ranking only — so every feed shows.
        let items = state.items
        switch state.loadState {
        case .loading where state.items.isEmpty, .idle where state.items.isEmpty:
            // Loading-state law (audit B3): bounded skeleton.
            ModulaBoundedLoading(onRetry: { Task { await app.discover.refresh(.topics) } }) {
                LazyVGrid(columns: topicColumns, spacing: ModulaSpacing.gutter) {
                    ForEach(0..<4, id: \.self) { _ in DiscoverSkeleton(kind: .topic, fillsWidth: true) }
                }
            }
        case .failed(let message) where state.items.isEmpty:
            ModulaErrorState(message: message) { Task { await app.discover.refresh(.topics) } }
                .padding(.top, 40)
        case _ where items.isEmpty:
            // Curated topic feeds, not a trend: saying "trending" here
            // promised a ranking this tab does not have.
            ModulaEmptyState(
                title: "No topics yet.",
                message: "Topic feeds will show up here as Modula adds them.",
                symbol: "number"
            )
            .padding(.top, 28)
        default:
            VStack(alignment: .leading, spacing: 12) {
                algorithmEntry
                LazyVGrid(columns: topicColumns, spacing: ModulaSpacing.gutter) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { item in
                        DiscoverTopicCard(topic: item.element, rank: item.offset + 1, fillsWidth: true) { openTopicFeed(item.element) }
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    /// P10 — entry to "Your Algorithm" from the Topics tab.
    private var algorithmEntry: some View {
        Button {
            showingAlgorithm = true
            HapticEngine.shared.play(.contextOpen)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold))
                Text("Your Algorithm")
                    .font(.subheadline.weight(.semibold))
                Text("Tune what you see")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
        .accessibilityIdentifier("discover.topics.algorithm")
    }

    @ViewBuilder private var postsContent: some View {
        let state = app.discover.posts
        let items = app.discover.visiblePosts()
        // Round 52 speed: ids mapped once per render (each row's onAppear re-mapped the whole list).
        let ids = items.map(\.id)
        switch state.loadState {
        case .loading where state.items.isEmpty, .idle where state.items.isEmpty:
            // Loading-state law (audit B3): bounded skeleton.
            ModulaBoundedLoading(onRetry: { Task { await app.discover.refresh(.posts) } }) {
                ForEach(0..<3, id: \.self) { _ in DiscoverSkeleton(kind: .post) }
            }
        case .failed(let message) where state.items.isEmpty:
            ModulaErrorState(message: message) { Task { await app.discover.refresh(.posts) } }
                .padding(.top, 40)
        case _ where items.isEmpty:
            ModulaEmptyState(title: state.filter.kind == .all ? "No posts yet." : "No posts match this filter.",
                             message: state.filter.kind == .all ? "Public posts will show up here." : "Nothing loaded is \(state.filter.kind.title.lowercased()).",
                             symbol: "text.bubble",
                             primaryTitle: state.filter.kind == .all ? nil : "Show everything",
                             primaryAction: state.filter.kind == .all ? nil : { app.discover.setPostFilter(PostFilters()) },
                             primaryIdentifier: "discover.posts.filter.clear")
                .padding(.top, 28)
        default:
            LazyVStack(spacing: 14) {
                ForEach(items) { post in
                    // Same shell as Home: reactions, repost, save, share and "…" menu.
                    SharedFeedPostCard(post: post.asSocialPost(), identifierPrefix: "discover")
                        .padding(.horizontal, -ModulaLayout.contentInset)
                        .padding(.horizontal, ModulaLayout.postBleedGutter)
                        .onAppear {
                            // New: keeps paging as you near the end (the store ignores repeats
                            // while a page is in flight). The button stays as a fallback.
                            if DiscoverAutoPaging.shouldLoadMore(at: post.id, in: ids, hasMore: state.nextCursor != nil) {
                                Task { await app.discover.loadMore(.posts) }
                            }
                        }
                }
                if state.loadState == .loadingMore {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityLabel("Loading more posts")
                } else if state.nextCursor != nil {
                    Button("Load more") {
                        Task { await app.discover.loadMore(.posts) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("discover.posts.load-more")
                }
            }
        }
    }

    @ViewBuilder private var modulesContent: some View {
        let state = app.discover.modules
        let items = app.discover.visibleModules(installedIDs: app.catalogue.installedIDs)
        switch state.loadState {
        case .loading where state.items.isEmpty, .idle where state.items.isEmpty:
            // Loading-state law (audit B3): bounded skeleton.
            ModulaBoundedLoading(onRetry: { Task { await app.discover.refresh(.modules) } }) {
                ForEach(0..<3, id: \.self) { _ in DiscoverSkeleton(kind: .module) }
            }
        case .failed(let message) where state.items.isEmpty:
            ModulaErrorState(message: message) { Task { await app.discover.refresh(.modules) } }
                .padding(.top, 40)
        case _ where items.isEmpty:
            ModulaEmptyState(title: "No modules match this selection.", message: "Try another filter.", symbol: "shippingbox", illustration: .modules)
                .padding(.top, 28)
        default:
            // Speed audit #20: "All Modules" rendered eagerly in a VStack and grows
            // unboundedly with loadMore. Lazy so shelves are built as they approach
            // the viewport. Partial fix, stated honestly: ProductShelf itself still
            // builds every ProductCard eagerly in its own VStack
            // (ProductHubView.swift:1635-1650), so making it lazy is follow-up work
            // in that shared component — this change only stops the outer stack
            // from instantiating everything up front.
            LazyVStack(alignment: .leading, spacing: 16) {
                if !state.featured.isEmpty, !app.discover.modules.filter.isActive {
                    ProductShelf(
                        title: "Featured",
                        subtitle: "Picked by the Modula team",
                        products: state.featured,
                        installedIDs: app.catalogue.installedIDs,
                        action: openModule
                    )
                }
                ProductShelf(
                    title: state.featured.isEmpty ? "From Modula" : "All Modules",
                    products: items,
                    installedIDs: app.catalogue.installedIDs,
                    action: openModule
                )
                if state.nextCursor != nil {
                    Button("Load more") {
                        Task { await app.discover.loadMore(.modules) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        }
    }

    private var trendingSkeleton: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack { ForEach(0..<3, id: \.self) { _ in DiscoverSkeleton(kind: .topic) } }
            }
            .modulaHorizontalRail()
            ForEach(0..<3, id: \.self) { _ in DiscoverSkeleton(kind: .person) }
            DiscoverSkeleton(kind: .post)
            DiscoverSkeleton(kind: .module)
        }
    }

    /// Settings → Personalisation → Recommendations: drop suggested people / modules
    /// from Trending when switched off. Search and the People/Modules tabs still work.
    /// P10: "Your Algorithm" hidden topics are dropped from the dashboard too.
    static func personalised(
        _ dashboard: DiscoverDashboard,
        suggestedPeople: Bool = ModulaPreferences.showsSuggestedPeople,
        moduleSuggestions: Bool = ModulaPreferences.showsModuleSuggestions,
        preferences: [String: TopicPreference] = [:]
    ) -> DiscoverDashboard {
        var copy = dashboard
        if !suggestedPeople { copy.people = [] }
        if !moduleSuggestions { copy.featuredModules = [] }
        if !preferences.isEmpty {
            copy.topics = copy.topics.filter {
                TopicPreferences.preference(for: $0.hashtagTag, in: preferences) != .hidden
            }
        }
        return copy
    }

    private var featuredProducts: [CatalogueProduct] {
        let featured = app.discover.trending.dashboard?.featuredModules ?? []
        let resolved = featured.compactMap { GreenfieldDiscoverRepository.resolve($0, in: app.catalogue.products) }
        if !resolved.isEmpty { return resolved }
        if !app.discover.modules.featured.isEmpty { return app.discover.modules.featured }
        return Array(app.catalogue.products.prefix(3))
    }

    private func hidePerson(_ person: DiscoverPerson) {
        withAnimation(reduceMotion ? nil : .snappy) {
            hiddenPeopleRaw = DiscoverHiddenPeople.adding(person.id, to: hiddenPeopleRaw)
        }
        HapticEngine.shared.play(.selection)
        // Find 164A sweep: this one is real and persisted, but only
        // for people suggestions on this iPhone — say exactly that.
        app.navigation.flash("Hidden from people suggestions on this iPhone", symbol: "hand.thumbsdown", actionTitle: "Undo") {
            withAnimation(reduceMotion ? nil : .snappy) {
                hiddenPeopleRaw = DiscoverHiddenPeople.removing(person.id, from: hiddenPeopleRaw)
            }
        }
    }

    private func showHiddenPeople() {
        withAnimation(reduceMotion ? nil : .snappy) { hiddenPeopleRaw = "" }
        HapticEngine.shared.play(.selection)
    }

    private func openTopic(_ topic: DiscoverTopic) {
        // P10 — a dashboard trending topic IS a hashtag in Modula: tapping one
        // opens its timeline.
        app.navigation.open(.hashtag(topic.hashtagTag))
        HapticEngine.shared.play(.navigation)
    }

    private func openTopicFeed(_ topic: DiscoverTopic) {
        // P10 — a curated topic feed (GET /v1/topics) opens its own feed detail
        // (`GET /v1/topics/:slug/items`), not a hashtag timeline.
        app.navigation.open(.topicFeed(topic.id))
        HapticEngine.shared.play(.navigation)
    }

    private func openPerson(_ person: DiscoverPerson) {
        app.navigation.push(.profile(person.routeID, .overview))
        HapticEngine.shared.play(.navigation)
    }

    private func openPost(_ post: DiscoverPost) {
        let social = post.asSocialPost()
        // Discover keeps a compact preview; full interaction lives on canonical Post Detail.
        // Ingesting into PostStateStore keeps engagement consistent when returning.
        app.postActions.ingest(social)
        app.navigation.push(.post(post.id, .root))
        HapticEngine.shared.play(.navigation)
    }

    private func openModule(_ product: CatalogueProduct) {
        app.navigation.push(.productHub(.module(product.id, .overview)))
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

/// Infinite scroll for Discover posts and Search results: load the next page once one of the
/// last `lead` rows appears.
enum DiscoverAutoPaging {
    static func shouldLoadMore(at id: String, in ids: [String], hasMore: Bool, lead: Int = 3) -> Bool {
        guard hasMore, let index = ids.lastIndex(of: id) else { return false }
        return index >= ids.count - lead
    }
}

/// Collapse decision with a hysteresis band, so small offset shifts can't toggle the header.
enum DiscoverHeaderCollapse {
    static let collapseAbove: CGFloat = 60
    static let expandBelow: CGFloat = 20

    static func isCollapsed(offset: CGFloat, current: Bool) -> Bool {
        current ? offset >= expandBelow : offset > collapseAbove
    }
}

private struct DiscoverTopEdgeEffectHidden: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .top)
        } else {
            content
        }
    }
}

