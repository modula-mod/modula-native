import SwiftUI

// Community home redesign — mockups 1 (Community home) and 2 (Community home, variant 2).
//
// One view for the For You home, usable in place of CommunityHubView /
// CommunityLocalHubView in CommunityRootView (same `route` shape, same scope
// coming from `route.hubScope`). It does not replace the detail, settings,
// poll or event screens, and it draws no tab bar of its own — the app's
// global tab bar stays the owner of Home / Discover / Modules / Community /
// Activity / Profile.
//
// Mockup element -> implementation (all real data, nothing invented):
//  - Header "Community" + subtitle -> CommunityCopy (same strings as today).
//  - Search -> the live directory search when the community API flag is on
//    (CommunityHubView behaviour); the global search route when it is off
//    (CommunityLocalHubView behaviour, with its footnote).
//  - Scope chips For You / Following / Communities / Topics / Creators /
//    Builders / Events -> ModulaSegmentedControl over CommunityHubScope,
//    navigating with replaceTop exactly like CommunityHubView.
//  - Stories row (variant 2) -> StoryTray over StoryStore.trayGroups; tap
//    resolves with StoryStore.destination(for:), Create follows the Home
//    rule (story composer when the capability exists, otherwise the post
//    composer). Shown only when signed in or when there are stories to show.
//  - Featured hero "Share your space." (mockup 1) -> the existing
//    CommunityScenicCard on the SceneMeadow artwork; its action opens
//    Discover people, as the local shell's scenic card already does.
//  - Event hero "Modula Builders Week" (variant 2) -> shown only when the
//    selected community actually has a scheduled future event loaded in
//    CommunityStore.events. Its action is the real RSVP
//    (CommunityStore.respond), and it opens the full event screen.
//  - Trending hashtags (mockup 1) -> DiscoverTopicRail over the loaded
//    Discover dashboard topics; counts come from DiscoverTopic.postCountLabel.
//  - Communities row (mockup 1) -> a horizontal rail over the loaded
//    CommunityStore directory, ordered by member count, counts formatted
//    from the real memberCount. Tapping a card opens that community's
//    detail, where the real Join / Leave button lives.
//  - Popular posts (both mockups) -> SharedFeedPostCard over the loaded
//    Discover posts, with a Top / Latest / Following order control. Top
//    sorts the loaded page by likes + replies, Latest by creation date,
//    Following keeps only posts whose author isFollowed. Pagination uses
//    DiscoverStore.loadMore(.posts).
//
// Deliberately NOT in this file:
//  - No mockup numbers. Member counts, hashtag post counts, like / reply /
//    repost counts and event attendance all come from the loaded models.
//    When a list is empty the section is omitted (or shows the honest empty
//    state), never a made-up community, hashtag, post or event.
//  - No hard-coded red. The selected state comes from the shared segmented
//    control and the only accent in this file is app.appearance.liveAccent.
//  - No button without a destination. Joining happens on the community
//    detail screen (CommunityBuildersView membership button); the rail and
//    directory rows navigate there instead of pretending to join.
//  - No new networking, flags or persistence. Loading goes through the
//    existing CommunityStore, DiscoverStore and StoryStore.

struct CommunityHomeRedesignView: View {
    let route: CommunityRoute

    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    /// A `refreshAll` pull-to-refresh in flight. Without this, a double pull
    /// doubled the whole four-way fan-out below.
    @State private var isRefreshingHome = false
    @State private var topic: String?
    /// Round 14: the post order you picked sticks between visits (was reset to Top every time).
    @AppStorage("community.home.feedSort") private var feedSortRaw = CommunityHomeRedesignFeedSort.top.rawValue
    private var feedSort: CommunityHomeRedesignFeedSort { CommunityHomeRedesignFeedSort(rawValue: feedSortRaw) ?? .top }
    private var feedSortBinding: Binding<CommunityHomeRedesignFeedSort> {
        Binding(get: { CommunityHomeRedesignFeedSort(rawValue: feedSortRaw) ?? .top }, set: { feedSortRaw = $0.rawValue })
    }
    @AppStorage("community.directory.sort") private var sortRaw = CommunityDirectorySort.relevant.rawValue

    private var scope: CommunityHubScope { route.hubScope ?? .forYou }
    private var sort: CommunityDirectorySort { CommunityDirectorySort(rawValue: sortRaw) ?? .relevant }
    private var accent: Color { app.appearance.liveAccent }
    private var apiLive: Bool { CommunityAPIFeatureFlags.isEnabled }

    var body: some View {
        ScrollView {
            // Lazy: the post, event and directory lists below are lazy
            // stacks, and an eager outer VStack made the scroll view
            // measure all of them up front.
            LazyVStack(alignment: .leading, spacing: 18) {
                header.modulaAppear()
                search.modulaAppear(delay: 0.05)
                scopes.modulaAppear(delay: 0.1)
                if scope == .forYou {
                    // Round 11: who to follow + what people are tagging.
                    ModulaFollowSuggestionsRail()
                    ModulaTrendingTagsRow()
                }
                scopeBody.modulaAppear(delay: 0.15)
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 28)
        }
        .modulaSoftScrollEdge()
        .modulaRefreshable { await refreshAll() }
        .task { await loadHome() }
        .task(id: scope) { await load(reset: true) }
        .toolbar { composeToolbar }
    }

    // MARK: - Header and search

    private var header: some View {
        ModulaPageTitle(title: CommunityCopy.title, subtitle: CommunityCopy.subtitle,
                        note: apiLive ? nil : CommunityLocalCopy.preview, showsWordmark: true, spacing: 8)
            .padding(.top, 4)
    }

    @ViewBuilder
    private var search: some View {
        if apiLive {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(CommunityCopy.searchPrompt, text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { Task { await load(reset: true) } }
                if !query.isEmpty {
                    Button {
                        query = ""
                        Task { await load(reset: true) }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear community search")
                }
            }
            .padding(.leading, 14)
            .modulaGlass(in: Capsule(), interactive: true, specular: true)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField(CommunityLocalCopy.searchPrompt, text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { openSearch() }
                    Button(action: openSearch) {
                        Image(systemName: "arrow.right")
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Search")
                }
                .padding(.leading, 14)
                .modulaGlass(in: Capsule(), interactive: true, specular: true)
                Text(CommunityLocalCopy.searchFootnote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var scopes: some View {
        ModulaSegmentedControl("Community", selection: Binding(get: { scope }, set: { app.navigation.replaceTop(with: .community($0.route)) }),
                               options: CommunityHubScope.allCases, symbol: { $0.symbol },
                               identifier: { "community.home.scope.\($0.rawValue)" }) { $0.title }
    }

    @ToolbarContentBuilder
    private var composeToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                app.navigation.open(.compose(.post))
                HapticEngine.shared.play(.navigation)
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("Create post")
            .accessibilityIdentifier("community.home.compose")
        }
    }

    // MARK: - Scope body

    @ViewBuilder
    private var scopeBody: some View {
        switch scope {
        case .forYou:
            forYouBody
        case .events:
            eventsBody
        default:
            directoryBody
        }
    }

    @ViewBuilder
    private var forYouBody: some View {
        storiesRail
        if let message = app.communities.actionError {
            CommunityStateBanner(message: message, symbol: "exclamationmark.triangle")
        }
        featuredHero
        eventHero
        trendingRail
        communitiesRail
        popularPosts
    }

    // MARK: - Stories (variant 2)

    @ViewBuilder
    private var storiesRail: some View {
        let groups = StoryStore.homeTrayGroups(app.stories.trayGroups)
        if app.auth.isSignedIn || !groups.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Stories")
                        .font(.headline)
                    Spacer(minLength: 8)
                    Button {
                        app.navigation.open(.community(.stories))
                        HapticEngine.shared.play(.navigation)
                    } label: {
                        Label("See all", systemImage: "chevron.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accent)
                            .frame(minHeight: ModulaLayout.minimumTouch)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("community.home.stories.see-all")
                }
                StoryTray(
                    groups: groups,
                    onSelect: { group in Task { await openStory(group) } },
                    onCreate: { createStory() }
                )
            }
        }
    }

    // MARK: - Featured hero (mockup 1)

    private var featuredHero: some View {
        CommunityScenicCard(
            scene: "SceneMeadow",
            // Not "FEATURED": nothing featured this card, it is an
            // invitation — and joining the conversation now opens the
            // composer it always described, not a people list.
            eyebrow: "COMMUNITY",
            title: "Share your space.",
            message: "Show your setup, your Moliboos, your modules and what you're working on.",
            accent: accent,
            cta: "Write a post"
        ) {
            app.navigation.open(.compose(.post))
            HapticEngine.shared.play(.navigation)
        }
    }

    // MARK: - Event hero (variant 2)

    /// The next scheduled event from the selected community, if one is loaded.
    /// Home never selects a community itself, so this is empty until the user
    /// has opened a community detail — and the hero simply stays hidden.
    private var nextUpcomingEvent: CommunityEvent? {
        app.communities.events
            .filter { $0.status == "scheduled" && $0.startsAt >= Date() }
            .sorted { $0.startsAt < $1.startsAt }
            .first
    }

    @ViewBuilder
    private var eventHero: some View {
        if let event = nextUpcomingEvent {
            ZStack(alignment: .bottomLeading) {
                Image("SceneMoonLake")
                    .resizable().scaledToFill()
                    .frame(height: 220).frame(maxWidth: .infinity).clipped()
                    .accessibilityHidden(true)
                LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 8) {
                    Text("COMMUNITY EVENT")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 10).frame(height: 24)
                        .modulaGlass(in: Capsule(), interactive: false)
                    Text(event.title)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                    Text(event.startsAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.subheadline)
                        .foregroundStyle(Color.white.opacity(0.88))
                    if !event.description.isEmpty {
                        Text(event.description)
                            .font(.subheadline)
                            .foregroundStyle(Color.white.opacity(0.88))
                            .lineLimit(2)
                    }
                    HStack(spacing: 10) {
                        Button {
                            Task { await toggleGoing(event) }
                        } label: {
                            Group {
                                if event.viewerResponse == .going {
                                    Label("Going", systemImage: "checkmark")
                                } else {
                                    Text("Join the event")
                                }
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16).frame(height: 44)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.modulaOnPrimary)
                        .modulaPrimaryCTA()
                        .disabled(app.communities.actionInProgress || event.status != "scheduled"
                            || event.goingBlockedByCapacity)
                        .accessibilityHint(event.goingBlockedByCapacity ? "This event is full." : "")
                        .accessibilityIdentifier("community.home.event.going.\(event.id)")
                        Button {
                            app.navigation.push(.community(.event))
                            HapticEngine.shared.play(.navigation)
                        } label: {
                            HStack(spacing: 6) {
                                Text(event.capacitySummary ?? "\(event.goingCount) going")
                                Image(systemName: "chevron.right")
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).frame(height: 44)
                            .modulaGlass(in: Capsule(), interactive: true, specular: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("community.home.event.open.\(event.id)")
                    }
                    .padding(.top, 4)
                }
                .foregroundStyle(.white)
                .padding(18)
            }
            .frame(height: 220)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
        }
    }

    // MARK: - Trending (mockup 1)

    @ViewBuilder
    private var trendingRail: some View {
        if let topics = app.discover.trending.dashboard?.topics, !topics.isEmpty {
            DiscoverTopicRail(topics: Array(topics.prefix(8))) { topic in
                app.navigation.open(.search(.root(topic.query)))
                HapticEngine.shared.play(.navigation)
            }
        } else if let error = app.discover.trending.lastError {
            CommunityStateBanner(message: error, symbol: "flame")
        }
    }

    // MARK: - Communities rail (mockup 1)

    private var communitiesRail: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Communities")
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button {
                    app.navigation.replaceTop(with: .community(.communities))
                    HapticEngine.shared.play(.navigation)
                } label: {
                    Label("See all", systemImage: "chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("community.home.communities.see-all")
            }
            if app.communities.communities.isEmpty {
                if !apiLive {
                    buildersLink
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(communitiesByMembers) { community in
                            CommunityHomeRedesignCommunityCard(community: community) { open(community) }
                        }
                    }
                }
                .modulaHorizontalRail()
            }
        }
    }

    /// Directory order for the rail: largest first, from the real member count.
    private var communitiesByMembers: [CommunitySummary] {
        app.communities.communities.sorted { $0.memberCount > $1.memberCount }
    }

    private var buildersLink: some View {
        Button {
            app.navigation.push(.community(.modulaBuilders))
            HapticEngine.shared.play(.navigation)
        } label: {
            CommunityPanel {
                HStack(spacing: 12) {
                    CommunityMark()
                    VStack(alignment: .leading, spacing: 4) {
                        Text(CommunityLocalCopy.buildersTitle)
                            .font(.headline)
                        Text(CommunityLocalCopy.buildersStatus)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(CommunityLocalCopy.buildersTitle)
        .accessibilityIdentifier("community.home.open.builders")
    }

    // MARK: - Popular posts (both mockups)

    private var popularPosts: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Popular posts")
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button {
                    app.navigation.open(.discover(.posts))
                    HapticEngine.shared.play(.navigation)
                } label: {
                    Label("See all", systemImage: "chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("community.home.posts.see-all")
            }
            ModulaSegmentedControl("Post order", selection: feedSortBinding,
                                   options: CommunityHomeRedesignFeedSort.allCases, symbol: { $0.symbol },
                                   identifier: { "community.home.feed.\($0.rawValue)" }) { $0.title }
            postsList
        }
    }

    /// Client-side order over the loaded Discover page (the posts endpoint
    /// has no Top / Following sort parameter), mirroring how the directory
    /// sorts its loaded page in CommunityHubView.
    private var feedPosts: [DiscoverPost] {
        let items = app.discover.posts.items
        switch feedSort {
        case .top:
            return items.sorted { engagement($0) > engagement($1) }
        case .latest:
            return items.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        case .following:
            return items.filter { $0.author?.isFollowing == true }
                .sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        }
    }

    private func engagement(_ post: DiscoverPost) -> Int {
        (post.likeCount ?? 0) + (post.replyCount ?? 0)
    }

    private var feedEmptyMessage: String {
        switch feedSort {
        case .following: "Posts from people you follow will show up here."
        default: "Posts from Discover will show up here."
        }
    }

    @ViewBuilder
    private var postsList: some View {
        // Speed (round 14): sort/filter once per pass (the empty check and the list each re-sorted).
        let feedPosts = self.feedPosts
        if app.discover.posts.loadState == .loading && app.discover.posts.items.isEmpty {
            ProgressView("Loading posts…")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
        } else if feedPosts.isEmpty {
            ModulaEmptyState(
                title: CommunityLocalCopy.postsEmpty,
                message: feedEmptyMessage,
                symbol: "text.bubble"
            )
        } else {
            LazyVStack(spacing: 12) {
                ForEach(feedPosts) { post in
                    SharedFeedPostCard(post: post.asSocialPost(), identifierPrefix: "community.home")
                    Divider()
                    if post.id == feedPosts.last?.id, app.discover.posts.nextCursor != nil {
                        ProgressView().task { await app.discover.loadMore(.posts) }
                    }
                }
            }
        }
    }

    // MARK: - Events scope

    @ViewBuilder
    private var eventsBody: some View {
        if app.communities.contentState.isLoading && app.communities.events.isEmpty {
            ProgressView("Loading events…")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
        } else if app.communities.events.isEmpty {
            ModulaEmptyState(title: "No events", message: CommunityCopy.eventsEmpty, symbol: "calendar")
        } else {
            LazyVStack(spacing: 12) {
                ForEach(app.communities.events) { event in
                    CommunityEventCard(event: event) {
                        app.navigation.push(.community(.event))
                        HapticEngine.shared.play(.navigation)
                    }
                    if event.id == app.communities.events.last?.id, app.communities.eventsNextCursor != nil {
                        ProgressView().task { await app.communities.loadMoreEvents() }
                    }
                }
            }
        }
    }

    // MARK: - Directory (all other scopes)

    @ViewBuilder
    private var directoryBody: some View {
        if app.communities.directoryState.isLoading && app.communities.communities.isEmpty {
            ProgressView("Loading communities…")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
        } else if app.communities.directoryState == .empty {
            ModulaEmptyState(
                title: "No communities found",
                message: query.isEmpty ? "There aren't any communities in this view yet." : "Try another community name.",
                symbol: "person.3"
            )
        } else {
            if let message = app.communities.directoryState.message {
                CommunityStateBanner(message: message, symbol: stateSymbol(app.communities.directoryState))
            }
            if scope == .topics {
                categoryRail
            }
            // Sorted once per pass. The header, the list and — worst —
            // every row's own task used to re-filter and re-sort the whole
            // directory to ask whether that row was last.
            let communities = visibleCommunities
            directoryHeader(count: communities.count)
            LazyVStack(spacing: 12) {
                ForEach(communities) { community in
                    CommunityHomeRedesignDirectoryRow(community: community) { open(community) }
                        .task {
                            if community.id == communities.last?.id, app.communities.directoryNextCursor != nil {
                                await load(reset: false)
                            }
                        }
                }
                if app.communities.directoryState.isLoading && !app.communities.communities.isEmpty {
                    ProgressView().padding()
                }
            }
        }
    }

    private var visibleCommunities: [CommunitySummary] {
        var list: [CommunitySummary]
        switch scope {
        case .forYou:
            let featured = app.communities.communities.filter(\.featured)
            list = featured.isEmpty ? app.communities.communities : featured
        default:
            list = app.communities.communities
        }
        if scope == .topics, let topic { list = list.filter { $0.category == topic } }
        switch sort {
        case .relevant: break
        case .members: list.sort { $0.memberCount > $1.memberCount }
        case .active: list.sort { ($0.recentActivityAt ?? .distantPast) > ($1.recentActivityAt ?? .distantPast) }
        case .name: list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        return list
    }

    private func directoryHeader(count: Int) -> some View {
        HStack(spacing: 8) {
            Text("\(count) \(count == 1 ? "community" : "communities")")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
            Spacer(minLength: 8)
            Menu {
                Picker("Sort", selection: Binding(get: { sort }, set: { v in withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85)) { sortRaw = v.rawValue } })) {
                    ForEach(CommunityDirectorySort.allCases) { option in
                        Label(option.title, systemImage: option.symbol).tag(option)
                    }
                }
            } label: {
                Label(sort.title, systemImage: "arrow.up.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .modulaGlass(in: Capsule(), interactive: true)
            }
            .accessibilityLabel("Sort communities, \(sort.title)")
            .accessibilityIdentifier("community.home.sort")
        }
        .animation(reduceMotion ? nil : .snappy, value: count)
    }

    private var categoryRail: some View {
        let categories = Array(Set(app.communities.communities.map(\.category))).sorted()
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(categories, id: \.self) { category in
                    let on = topic == category
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.82)) { topic = on ? nil : category }
                        HapticEngine.shared.play(.selection)
                    } label: {
                        HStack(spacing: 5) {
                            if on { Image(systemName: "checkmark").font(.caption.weight(.bold)).transition(reduceMotion ? .opacity : .scale.combined(with: .opacity)) }
                            Text(category).font(.subheadline.weight(.semibold)).fixedSize()
                        }
                        .foregroundStyle(on ? Color.modulaOnPrimary : .primary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .background { if on { Capsule().fill(Color.modulaPrimaryFill) } }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
                    .modulaGlass(in: Capsule(), interactive: true, specular: true)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .modulaHorizontalRail()
    }

    // MARK: - Loading and navigation

    private func loadHome() async {
        // Speed: these three loads are independent — they used to run one after
        // another on every Community home open.
        async let trending: Void = app.discover.loadIfNeeded(.trending)
        async let posts: Void = app.discover.loadIfNeeded(.posts)
        async let stories: Void = app.stories.loadIfNeeded()
        _ = await (trending, posts, stories)
    }

    private func refreshAll() async {
        guard !isRefreshingHome else { return }
        isRefreshingHome = true
        defer { isRefreshingHome = false }
        // Speed: four sequential refreshes became one parallel fan-out.
        async let directory: Void = load(reset: true)
        async let trending: Void = app.discover.refresh(.trending)
        async let posts: Void = app.discover.refresh(.posts)
        async let stories: Void = app.stories.refresh()
        _ = await (directory, trending, posts, stories)
    }

    private func load(reset: Bool) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let scopeQuery: String? = {
            if !trimmed.isEmpty { return trimmed }
            if scope == .builders { return "builders" }
            return nil
        }()
        await app.communities.loadDirectory(
            query: scopeQuery,
            membership: scope == .following ? "joined" : nil,
            reset: reset
        )
    }

    private func openSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        app.navigation.open(.search(.root(trimmed.isEmpty ? nil : trimmed)))
    }

    private func open(_ community: CommunitySummary) {
        app.communities.select(community)
        app.navigation.push(.community(.modulaBuilders))
        HapticEngine.shared.play(.navigation)
    }

    private func openStory(_ group: StoryGroup) async {
        guard let route = await app.stories.destination(for: group) else { return }
        app.navigation.push(route)
        HapticEngine.shared.play(.navigation)
    }

    private func createStory() {
        if app.stories.capabilities.create {
            app.navigation.push(.stories(.create))
        } else {
            app.navigation.open(.compose(.post))
        }
        HapticEngine.shared.play(.navigation)
    }

    private func toggleGoing(_ event: CommunityEvent) async {
        let going = event.viewerResponse == .going
        await app.communities.respond(eventID: event.id, response: going ? nil : .going)
        HapticEngine.shared.play(app.communities.actionError == nil ? .success : .failure)
    }

    private func stateSymbol(_ state: CommunityLoadState) -> String {
        switch state {
        case .offline: "wifi.slash"
        case .unauthorized: "person.crop.circle.badge.exclamationmark"
        default: "exclamationmark.triangle"
        }
    }
}

// MARK: - Feed order

private enum CommunityHomeRedesignFeedSort: String, CaseIterable, Hashable, Identifiable {
    case top, latest, following

    var id: String { rawValue }

    var title: String {
        switch self {
        case .top: "Top"
        case .latest: "Latest"
        case .following: "Following"
        }
    }

    var symbol: String {
        switch self {
        case .top: "flame"
        case .latest: "clock"
        case .following: "person.2"
        }
    }
}

// MARK: - Communities rail card

private struct CommunityHomeRedesignCommunityCard: View {
    let community: CommunitySummary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .center, spacing: 8) {
                CommunityMark()
                Text(community.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text("\(DiscoverTopic.formatCount(community.memberCount)) members")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(community.membership == .active ? "Joined" : community.visibility.rawValue.capitalized)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 118)
            .padding(.vertical, 14)
            .padding(.horizontal, 8)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false, specular: true)
        }
        .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: nil))
        .accessibilityIdentifier("community.home.open.\(community.id)")
    }
}

// MARK: - Directory row

private struct CommunityHomeRedesignDirectoryRow: View {
    let community: CommunitySummary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            CommunityPanel {
                HStack(spacing: 12) {
                    CommunityMark()
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(community.name).font(.headline)
                            if community.featured { Image(systemName: "star.fill").font(.caption) }
                        }
                        Text(community.description.isEmpty ? community.category : community.description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        HStack(spacing: 8) {
                            Label("\(community.memberCount)", systemImage: "person.2")
                            Text(community.membership == .active ? "Joined" : community.visibility.rawValue.capitalized)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("community.home.open.\(community.id)")
    }
}
