import SwiftUI

/// How the screen is presented. Pushed = the classic screen on the Discover
/// stack (and the custom Search tab's root, unchanged). Overlay = the content
/// inside the top-anchored search panel: no nav-bar chrome (the panel header
/// owns the field), scope chips pinned under the field, result taps close the
/// panel first and then open on the origin stack.
enum SearchPresentation {
    case pushed, overlay
}

/// The account scope Search state belongs to: the signed-in account id,
/// or nil while signed out. This is the same scope the central
/// account-change funnel in AppEnvironment purges on, so a same-account
/// revalidation (same id) keeps Search exactly as it was, while a
/// sign-out, a direct switch, or signing in afterwards is a different
/// scope.
struct SearchScreenAccountScope: Hashable {
    let accountID: String?
}

/// Search, keyed to the account scope (find 262B review B1).
///
/// The custom Search tab stays mounted once visited, its root is
/// re-assigned the same empty route on sign-out, and the tab bar itself
/// is a device preference, so the content's @State used to survive a
/// sign-out or switch in the same launch: the next identity saw the
/// departing identity's typed query in the field (and submitting or
/// opening a result recorded it straight back into the purged recents),
/// plus the recent people loaded once at first appearance. Keying the
/// content to the account scope gives every scope a fresh screen: query,
/// scope chips, in-flight search, dismissed error, chip counts, recent
/// people and field focus all start again, and recent people are
/// re-read from defaults the funnel has already purged synchronously
/// (the purge runs in the account write, before SwiftUI re-renders).
/// Within one scope nothing changes: the tab keeps its query and
/// navigation as before, and the pushed and overlay presentations get
/// the same guarantee without RootView knowing about Search.
struct SearchScreen: View {
    let route: SearchRoute
    var presentation: SearchPresentation = .pushed
    var overlay: SearchOverlayContext? = nil
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        SearchScreenContent(route: route, presentation: presentation, overlay: overlay)
            .id(SearchScreenAccountScope(accountID: app.auth.account?.accountId))
    }
}

private struct SearchScreenContent: View {
    let route: SearchRoute
    var presentation: SearchPresentation = .pushed
    /// Overlay mode only: the panel's close/open-destination context, handed in
    /// by the layer that constructs this screen (nil in the pushed screen).
    var overlay: SearchOverlayContext? = nil
    @Environment(AppEnvironment.self) private var app
    @State private var query: String
    @State private var chromeScope: ChromeScope
    @State private var searchTask: Task<Void, Never>?
    @State private var dismissedError: String?
    @State private var allCounts: [ChromeScope: Int] = [:]
    @AppStorage("search.saved.v1") private var savedRaw = ""
    /// People you opened from Search, newest first (on this iPhone only).
    @State private var recentPeople: [SearchRecentPerson] = SearchRecentPeople.load()
    /// Find 406: advanced filters for this search, and the editor over it.
    /// Account-scoped with the rest of the screen, so a switch starts clean.
    @State private var advanced = AdvancedSearchFilters()
    @State private var showsAdvanced = false
    @State private var savedReload = 0
    /// Queries of the account's saved searches, so the bookmark also fills
    /// for a search kept on the account (not only the on-device bookmark).
    @State private var accountSavedQueries: [String] = []
    @Namespace private var scopeNS
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Overlay mode: the panel header's field. Focused on open.
    @FocusState private var fieldFocused: Bool
    /// Find 440: the sentence bar's state, and the two All-scope
    /// preferences its pills edit — the same Settings keys `orderAll`
    /// reads through `ModulaPreferences`, bound here so a pill tap
    /// re-renders the results it just changed.
    @State private var sentenceCollapsed = false
    @State private var showsFilterPills = false
    @AppStorage(ModulaPreferences.Key.finderIncludeModules) private var includesModules = true
    @AppStorage(ModulaPreferences.Key.finderPeopleFirst) private var peopleFirst = false

    private enum ChromeScope: Hashable, CaseIterable {
        case all, people, posts, modules, moliboos, topics
        var title: String {
            switch self {
            case .all: "All"
            case .people: "People"
            case .posts: "Posts"
            case .modules: "Modules"
            case .moliboos: "Moliboos"
            case .topics: "Topics"
            }
        }
        var section: SearchSection? {
            switch self {
            case .all, .moliboos: nil
            case .people: .people
            case .posts: .posts
            case .modules: .modules
            case .topics: .topics
            }
        }
        init(section: SearchSection?) {
            switch section {
            case .people: self = .people
            case .posts: self = .posts
            case .modules: self = .modules
            case .topics: self = .topics
            case nil: self = .all
            }
        }
    }

    init(route: SearchRoute, presentation: SearchPresentation = .pushed,
         overlay: SearchOverlayContext? = nil) {
        self.route = route
        self.presentation = presentation
        self.overlay = overlay
        switch route {
        case .root(let query):
            _query = State(initialValue: query ?? "")
            _chromeScope = State(initialValue: .all)
        case .section(let section, let query):
            _query = State(initialValue: query ?? "")
            _chromeScope = State(initialValue: ChromeScope(section: section))
        }
    }

    private var isOverlay: Bool { presentation == .overlay }

    var body: some View {
        if isOverlay {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    SearchOverlayHeader(
                        query: $query,
                        isPanelOpen: app.navigation.spatial.isSearchOpen,
                        focused: $fieldFocused,
                        isSaved: hasQuery ? isSaved(query) : false,
                        onBack: { overlay?.close() },
                        onToggleSave: { toggleSaved(query) },
                        onSubmit: {
                            DiscoverSearchRecents.record(query)
                            HapticEngine.shared.play(.selection)
                        }
                    )
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.top, ModulaSpacing.sm)
                    scopeChips(idPrefix: "spatial.search")
                        .padding(.horizontal, ModulaLayout.contentInset)
                    sentenceBar
                        .padding(.horizontal, ModulaLayout.contentInset)
                }
                // Measured: the dismiss drag's header zone is this field
                // and these tabs, exactly, not a hardcoded height.
                .fullBodyPanelHeader()
                scrollContent(includeScopeChips: false)
            }
            .onAppear {
                // Focus as the panel lands: the field is on screen from the
                // first frame, and the keyboard rises into a settled panel
                // instead of chasing one still travelling. The panel spring
                // is 0.38 s; the bottom inset carries the keyboard, so the
                // list shortens and the header never moves.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(reduceMotion ? 220 : 380))
                    if app.navigation.spatial.isSearchOpen { fieldFocused = true }
                }
            }
            .onChange(of: app.navigation.spatial.searchFocusToken) { _, _ in
                // A second entry while open refocuses the field (Search over
                // Search replaces, never stacks).
                fieldFocused = true
            }
        } else {
            VStack(spacing: 0) {
                sentenceBar
                    .padding(.horizontal, ModulaLayout.contentInset)
                scrollContent(includeScopeChips: true)
            }
                .navigationTitle("Search")
                .navigationBarTitleDisplayMode(.inline)
                .searchable(text: $query, prompt: "Search people, posts, modules, Moliboos")
                .onSubmit(of: .search) {
                    DiscoverSearchRecents.record(query)
                    HapticEngine.shared.play(.selection)
                }
                .modulaMinimizedSearchToolbar()
                .toolbar {
                    if hasQuery {
                        ToolbarItem(placement: .topBarTrailing) {
                            let saved = isSaved(query)
                            Button {
                                toggleSaved(query)
                            } label: {
                                Image(systemName: saved ? "bookmark.fill" : "bookmark")
                                    // Round 13: no bounce / symbol morph with Reduce Motion.
                                    .contentTransition(ModulaEffectGate.reduceMotion(reduceMotion) ? ContentTransition.identity : ContentTransition.symbolEffect(.replace))
                                    .symbolEffect(.bounce, value: ModulaEffectGate.reduceMotion(reduceMotion) ? false : saved)
                            }
                            .tint(.primary)
                            .accessibilityLabel(saved ? "Remove saved search" : "Save search")
                            .accessibilityIdentifier("search.save")
                        }
                    }
                }
        }
    }

    /// The scrollable content, shared by both presentations. In overlay mode the
    /// scope chips live pinned above it (not scrolling away); the panel layer
    /// owns the background, so no canvas is painted here.
    @ViewBuilder
    private func scrollContent(includeScopeChips: Bool) -> some View {
        let content = ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if includeScopeChips { scopeChips() }
                if let hint = SearchQuerySyntax.hint(query) {
                    syntaxCaption(hint)
                }
                if chromeScope != .moliboos && chromeScope != .topics {
                    advancedBar
                }
                // Computed once per pass (it reads recents from disk); was evaluated twice.
                let suggestions = typeahead
                if !suggestions.isEmpty {
                    typeaheadRow(suggestions)
                }
                if chromeScope == .moliboos {
                    molibooResults(limit: nil)
                } else if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && chromeScope != .topics {
                    if !savedSearches.isEmpty { savedRow }
                    SavedSocialSearchesRow(reloadToken: savedReload, onLoaded: { accountSavedQueries = $0 }) { item in
                        advanced = item.filters
                        if item.entityTypes == ["post"] { chromeScope = .posts }
                        else if item.entityTypes == ["profile"] { chromeScope = .people }
                        query = item.query
                        HapticEngine.shared.play(.selection)
                    }
                    if !recentPeople.isEmpty { recentPeopleRow }
                    DiscoverSearchIdle(onPickRecent: { query = $0 }, onPickSuggestion: { query = $0 },
                                       identifierPrefix: isOverlay ? "spatial.search" : nil)
                } else {
                    // One local Moliboo match pass per render (was two: the check, then the list).
                    if chromeScope == .all {
                        let matches = molibooMatches
                        if !matches.isEmpty { molibooResults(limit: 3, matches: matches) }
                    }
                    results
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, minHeight: 600, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture { SearchSwipeCoordinator.shared.dismissAll() }
        }
        // Enhancements-50: dragging results tucks the keyboard away; a tick confirms a submitted search.
        .fullBodyPanelScroll()
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            // Find 440, bucketed: only crossing a threshold is news, so
            // an ordinary scroll writes no state at all.
            let offset = geometry.contentOffset.y + geometry.contentInsets.top
            if offset > SearchFilterSentence.collapseOffset { return SearchFilterSentence.collapseOffset + 1 }
            if offset < SearchFilterSentence.expandOffset { return 0 }
            return SearchFilterSentence.expandOffset
        } action: { _, offset in
            let next = SearchFilterSentence.collapsed(current: sentenceCollapsed, offset: offset)
            if next != sentenceCollapsed { sentenceCollapsed = next }
        }
        .scrollDismissesKeyboard(.immediately)
        .onScrollPhaseChange { _, phase in
            if phase == .interacting || phase == .tracking { SearchSwipeCoordinator.shared.dismissAll() }
        }
        // A short list does not scroll, so its phase may never turn interacting;
        // a vertical drag over the list closes any open row as well.
        .simultaneousGesture(
            DragGesture(minimumDistance: 10).onChanged { value in
                if abs(value.translation.height) > abs(value.translation.width) {
                    SearchSwipeCoordinator.shared.dismissAll()
                }
            }
        )
        .modulaSoftScrollEdge()
        // One blur language for the panel family: in the frosted overlay
        // the shared exact-theme edge fades replace the system soft
        // edge (hidden on those edges by the modifier, never stacked),
        // so results dissolve under the pinned field and chips. The
        // bottom fade rides the scroll frame, so the keyboard inset
        // shortens the list without the fade fighting it, and the
        // error banner below is drawn after it. Pushed Search is
        // unchanged.
        .fullBodyPanelEdgeFades(enabled: isOverlay)
        .onChange(of: query) { _, _ in
            // Bug fix: per-scope chip counts belonged to the previous query until an All search
            // happened to return a different number of hits.
            if chromeScope != .all { allCounts = [:] }
            // Round 49: "@name" jumps to People and "#tag" to Topics (from All only, so a scope you
            // picked yourself is never overridden).
            if chromeScope == .all, let hint = SearchQuerySyntax.hint(query) {
                withAnimation(reduceMotion ? nil : .snappy) { chromeScope = hint == .people ? .people : .topics }
            }
            scheduleSearch()
        }
        .onChange(of: chromeScope) { _, _ in
            // Scope is local state: replacing the route here re-created (popped + pushed) the
            // whole screen, which flashed the bar, dropped the tabs and looked like Search reopening.
            guard chromeScope != .moliboos else { return }
            // Speed audit #6: a scope tap used to fire performSearch immediately without
            // cancelling the pending debounced task, so a scope tap and a keystroke could
            // race and whichever request finished last won. Cancel whatever is in flight
            // and route the new search through the same handle; the store's generation
            // guard drops any reply that still lands late.
            searchTask?.cancel()
            searchTask = Task { await app.discover.performSearch(query: SearchQuerySyntax.term(query), section: chromeScope.section, filters: advanced) }
        }
        .onChange(of: app.discover.search.results.map(\.id)) { _, _ in
            if chromeScope == .all { allCounts = Self.counts(app.discover.search.results) }
        }
        .task(id: "\(savedReload)-\(app.auth.account?.accountId ?? "")") {
            guard app.auth.account != nil else { accountSavedQueries = []; return }
            if let items = try? await SavedSearchService(client: app.client).list() {
                accountSavedQueries = items.map(\.query)
            }
        }
        .task {
            if !query.isEmpty || chromeScope == .topics {
                await app.discover.performSearch(query: SearchQuerySyntax.term(query), section: chromeScope.section, filters: advanced)
            }
        }
        .onChange(of: advanced) { _, _ in
            guard chromeScope != .moliboos else { return }
            allCounts = [:]
            scheduleSearch()
        }
        .sheet(isPresented: $showsAdvanced) {
            Group {
                ModulaSheet(sizing: .full, contentScrolls: true) {
                    AdvancedSearchEditor(
                        query: SearchQuerySyntax.term(query),
                        entityTypes: chromeScope == .posts ? ["post"] : chromeScope == .people ? ["profile"] : [],
                        filters: advanced,
                        onApply: { advanced = $0 },
                        onSaved: { savedReload += 1 }
                    )
                }
            }
            .modulaSheetStyle()
        }
        .onDisappear { searchTask?.cancel() }
        .accessibilityIdentifier("search.root")
        .overlay(alignment: .bottom) {
            if let message = app.discover.search.lastError ?? app.discover.actionError, message != dismissedError {
                ModulaErrorBanner(message: message, identifier: "search.banner") {
                    dismissedError = message
                    app.discover.clearActionError()
                }
            }
        }
        // The panel layer owns the background in overlay mode (the morph
        // silhouette + panel glass); the pushed screen paints its own canvas.
        if isOverlay {
            content.scrollContentBackground(.hidden)
        } else {
            content.modulaCanvas()
        }
    }

    /// "Search everything instead" as a real Liquid Glass button inside the
    /// empty state, not loose text under the mascot.
    private func searchEverythingLabel(_ title: String) -> some View {
        Label(title, systemImage: "magnifyingglass")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .modulaGlass(in: Capsule(), interactive: true)
            .contentShape(Capsule())
    }

    @ViewBuilder private var results: some View {
        let state = app.discover.search
        // One filter/order pass per render (it used to run for the empty check and again for the list).
        let visible = visibleResults
        let isSearching = state.loadState == .loading || state.loadState == .refreshing
        switch state.loadState {
        case _ where !state.matches(query: SearchQuerySyntax.term(query), section: chromeScope.section, filters: advanced):
            // Audit 4: during the debounce, and in the moment between a
            // scope tap and the store taking the new request, the state is
            // still the previous request's. Its rows are not this search's
            // rows and its emptiness is not "No results".
            ProgressView("Searching…").frame(maxWidth: .infinity, minHeight: 180)
        case _ where isSearching && visible.isEmpty:
            ProgressView("Searching…").frame(maxWidth: .infinity, minHeight: 180)
        case .failed(let message) where state.results.isEmpty:
            ModulaErrorState(message: message) {
                Task { await app.discover.performSearch(query: SearchQuerySyntax.term(query), section: chromeScope.section, filters: advanced) }
            }
        case _ where visible.isEmpty && !(chromeScope == .all && !molibooMatches.isEmpty):
            // "No results" only when nothing at all is on screen for this
            // tab. In All, Moliboos are matched on this iPhone and listed
            // above the server results, so a Moliboo hit (Fable for
            // "Stories") means the search did find something.
            VStack(spacing: 14) {
                ModulaEmptyState(title: "No results for “\(query)”", message: "Check the spelling or try a broader search.", symbol: "magnifyingglass")
                    .frame(minHeight: 200)
                // Find 489: the way back, with the server's
                // post-authorisation count. The only filter this
                // screen can remove today is its scope, so that is
                // the only option shown; when the server checked and
                // found nothing wider, no wider search is promised.
                // A server too old to answer keeps the plain button.
                // The query stays in the field, editable, either way.
                if chromeScope != .all {
                    if let option = state.recovery?.first(where: { $0.remove == "entityTypes" }) {
                        Button {
                            withAnimation(reduceMotion ? nil : .snappy) { chromeScope = .all }
                        } label: {
                            searchEverythingLabel("Search everything — \(option.countLabel)")
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("search.recovery.everything")
                    } else if state.recovery == nil {
                        Button {
                            withAnimation(reduceMotion ? nil : .snappy) { chromeScope = .all }
                        } label: {
                            searchEverythingLabel("Search everything instead")
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text("Nothing in \(chromeScope.title), and nothing wider that you can see either.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
            }
        default:
            // Round 35 speed: result IDs are mapped once per render (every row's onAppear re-mapped the list).
            let ids = visible.map(\.id)
            let groups = chromeScope == .all ? SearchResultGrouping.groups(visible) : []
            LazyVStack(alignment: .leading, spacing: 12) {
                resultCount(visible.count, more: state.nextCursor != nil)
                if groups.count >= 2 {
                    // Round 35: grouped sections in All.
                    ForEach(groups) { group in
                        ModulaSectionHeader(
                            title: group.title,
                            symbol: group.symbol,
                            count: group.hits.count,
                            actionTitle: SearchResultGrouping.showsSeeAll(group) ? "See all" : nil,
                            action: { seeAll(group.key) },
                            style: .compact,
                            actionIdentifier: "search.group.\(group.key).all"
                        )
                        .padding(.top, group.id == groups.first?.id ? 0 : 10)
                        .accessibilityIdentifier("search.group.\(group.key)")
                        ForEach(Array(group.hits.prefix(SearchResultGrouping.previewCount).enumerated()), id: \.element.id) { index, hit in
                            searchRow(hit)
                                .modulaAppear(delay: Double(min(index, 8)) * 0.035)
                        }
                    }
                } else {
                ForEach(Array(visible.enumerated()), id: \.element.id) { index, hit in
                    searchRow(hit)
                        // Light stagger for the first screenful; Reduce Motion shows them at once.
                        .modulaAppear(delay: Double(min(index, 8)) * 0.035)
                        .onAppear {
                            if DiscoverAutoPaging.shouldLoadMore(at: hit.id, in: ids, hasMore: state.nextCursor != nil) {
                                Task { await app.discover.loadMoreSearch(section: chromeScope.section) }
                            }
                        }
                }
                }
                if state.loadState == .loadingMore {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityLabel("Loading more results")
                } else if state.nextCursor != nil {
                    Button("Load more") {
                        Task { await app.discover.loadMoreSearch(section: chromeScope.section) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("search.load-more")
                }
            }
        }
    }

    /// Round 35: "See all" on a result group switches to its scope.
    private func seeAll(_ key: String) {
        let scope: ChromeScope? = switch key {
        case "people": .people
        case "topics": .topics
        case "posts": .posts
        case "modules": .modules
        default: nil
        }
        guard let scope else { return }
        HapticEngine.shared.play(.selection)
        withAnimation(reduceMotion ? nil : .snappy) { chromeScope = scope }
    }

    private func resultCount(_ count: Int, more: Bool) -> some View {
        HStack(spacing: 6) {
            Text("\(count)\(more ? "+" : "")")
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(count)))
            Text(count == 1 && !more ? "result" : "results")
            if chromeScope != .all { Text("in \(chromeScope.title)").foregroundStyle(.tertiary) }
            Spacer(minLength: 0)
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.secondary)
        .animation(reduceMotion ? nil : .snappy, value: count)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("search.count")
    }

    private var visibleResults: [SearchHit] {
        let results = app.discover.search.results
        switch chromeScope {
        case .all: return Self.orderAll(results)
        case .people: return results.filter { $0.entityType == "profile" }
        case .posts: return results.filter { $0.entityType == "post" }
        case .modules: return results.filter { $0.entityType == "module" || $0.entityType == "module-release" }
        case .topics: return results.filter { $0.entityType == "topic" }
        case .moliboos: return []
        }
    }

    /// Moliboos are an on-device catalogue (no search endpoint), so they are matched locally by
    /// name and personality. Premium kinds are listed but stay locked behind Premium.
    private var molibooMatches: [ModulaMascotKind] {
        // The same term the sentence names and the server is asked for:
        // a leading "@" / "#" is syntax, not part of a Moliboo's name.
        let q = SearchQuerySyntax.term(query)
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = ModulaMascotKind.allCases
        guard !q.isEmpty else { return chromeScope == .moliboos ? all.filter { !$0.isPremium } : [] }
        return all.filter { $0.name.lowercased().contains(q) || $0.personality.lowercased().contains(q) }
            .sorted { a, b in
                let ap = a.name.lowercased().hasPrefix(q), bp = b.name.lowercased().hasPrefix(q)
                if ap != bp { return ap }
                return MascotEntitlements.canUse(a) && !MascotEntitlements.canUse(b)
            }
    }

    @ViewBuilder private func molibooResults(limit: Int?, matches all: [ModulaMascotKind]? = nil) -> some View {
        let source = all ?? molibooMatches
        let matches = limit.map { Array(source.prefix($0)) } ?? source
        if matches.isEmpty {
            ModulaEmptyState(title: "No Moliboos match “\(query)”", message: "Try a name like Pip or a trait like sleepy.", symbol: "pawprint")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if limit != nil {
                    HStack {
                        ModulaSectionHeader(title: "Moliboos")
                        Button("See all") {
                            withAnimation(ModulaSurfaceMotion.animation(reduce: reduceMotion)) { chromeScope = .moliboos }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    }
                }
                ForEach(matches) { kind in
                    SearchMolibooRow(kind: kind, highlightQuery: SearchQuerySyntax.term(query)) {
                        HapticEngine.shared.play(.navigation)
                        openDestination(.settings(.moliboo))
                    }
                }
            }
            .modulaSurfaceTransition()
        }
    }

    /// Settings → Search: "Include modules in results" (All scope only — the Modules
    /// scope always shows modules) and "Prefer people first" (stable re-order).
    static func orderAll(
        _ results: [SearchHit],
        includeModules: Bool = ModulaPreferences.searchIncludesModules,
        peopleFirst: Bool = ModulaPreferences.searchPeopleFirst
    ) -> [SearchHit] {
        var visible = results
        if !includeModules {
            visible.removeAll { $0.entityType == "module" || $0.entityType == "module-release" }
        }
        if peopleFirst {
            let people = visible.filter { $0.entityType == "profile" }
            let others = visible.filter { $0.entityType != "profile" }
            visible = people + others
        }
        return visible
    }

    @ViewBuilder private func searchRow(_ hit: SearchHit) -> some View {
        if hit.entityType == "profile", let person = hit.person {
            DiscoverPersonRow(
                person: person,
                followBusy: app.discover.followBusyID == person.id,
                highlightQuery: SearchQuerySyntax.term(query),
                onOpen: { open(hit) },
                onFollow: {
                    if !app.auth.isSignedIn {
                        app.navigation.requestAuthentication(returningTo: .profile(person.routeID, .overview))
                    } else if person.isFollowing {
                        Task { await app.discover.unfollow(person) }
                    } else {
                        Task { _ = await app.discover.follow(person, signedIn: true) }
                    }
                }
            )
        } else if hit.entityType == "post", let post = hit.post {
            SearchPostResultRow(post: post.asSocialPost(), hit: hit)
        } else if hit.entityType == "topic", let topic = hit.topic {
            // Full width like the post / module results around it (was a lone 168 pt card).
            DiscoverTopicCard(topic: topic, fillsWidth: true, highlightQuery: SearchQuerySyntax.term(query)) {
                // Open a search for the topic instead of a haptic-only tap.
                // In the overlay the panel IS Search, so the topic just becomes
                // the query; the pushed screen opens a new Search screen.
                if isOverlay {
                    query = topic.query
                } else {
                    app.navigation.push(.search(.root(topic.query)))
                }
                HapticEngine.shared.play(.navigation)
            }
        } else if (hit.entityType == "module" || hit.entityType == "module-release"),
                  let id = hit.moduleID,
                  let product = app.catalogue.product(id) {
            // Find 519 coverage: module results mark the match the same
            // way people and topics already do, on the same syntax-free term.
            ProductCard(product: product, installed: app.catalogue.installedIDs.contains(id),
                        highlightQuery: SearchQuerySyntax.term(query)) { open(hit) }
        } else {
            Button { open(hit) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(SearchHighlight.attributed(hit.title, query: query)).font(.body)
                    if let excerpt = hit.excerpt {
                        Text(SearchHighlight.attributed(excerpt, query: query)).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(hit.entityType.capitalized).font(.caption2).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("search.hit.\(hit.id)")
        }
    }

    /// Overlay mode: a destination closes the panel first, then opens on the
    /// origin stack — the dock's close-then-open pattern. Back from the
    /// destination returns to the origin, never to Search. Pushed mode
    /// navigates directly. (Direct `push` calls from shared cards are covered
    /// by the same guard in `NavigationCoordinator.push`.)
    private func openDestination(_ route: AppRoute) {
        if let overlay { overlay.openDestination(route) } else { app.navigation.open(route) }
    }

    private func pushDestination(_ route: AppRoute) {
        if let overlay { overlay.openDestination(route) } else { app.navigation.push(route) }
    }

    private func open(_ hit: SearchHit) {
        DiscoverSearchRecents.record(query)
        if hit.entityType == "profile", let person = hit.person {
            recentPeople = SearchRecentPeople.record(SearchRecentPerson(person))
        }
        if let destination = hit.destination {
            pushDestination(destination)
            HapticEngine.shared.play(.navigation)
        }
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        searchTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled, chromeScope != .moliboos else { return }
            await app.discover.performSearch(query: SearchQuerySyntax.term(query), section: chromeScope.section, filters: advanced)
        }
    }

    private static func counts(_ results: [SearchHit]) -> [ChromeScope: Int] {
        var c: [ChromeScope: Int] = [:]
        for hit in results {
            switch hit.entityType {
            case "profile": c[.people, default: 0] += 1
            case "post": c[.posts, default: 0] += 1
            case "module", "module-release": c[.modules, default: 0] += 1
            case "topic": c[.topics, default: 0] += 1
            default: break
            }
        }
        c[.all] = results.count
        return c
    }

    /// Find 440: the active filters as a sentence, pinned under the
    /// field so scrolling can collapse it to the pills it describes.
    /// Absent until there is a query; the sentence is rendered from the
    /// state below and never parsed back into it.
    @ViewBuilder private var sentenceBar: some View {
        if let sentence = SearchFilterSentence.sentence(
            query: query, scopeID: chromeScope.title.lowercased(), scopeTitle: chromeScope.title,
            includesModules: includesModules, peopleFirst: peopleFirst) {
            SearchSentenceHeader(sentence: sentence, collapsed: sentenceCollapsed,
                                 showsPills: $showsFilterPills) { filterPills }
                .padding(.vertical, ModulaSpacing.xs)
        }
    }

    /// Find 406: filters, said plainly. The count is what is really set;
    /// clearing is one tap and never hidden in the editor.
    private var advancedBar: some View {
        HStack(spacing: ModulaSpacing.sm) {
            Button {
                fieldFocused = false
                showsAdvanced = true
            } label: {
                Label(advanced.isEmpty ? "Filters" : "Filters · \(advanced.activeCount)",
                      systemImage: "slider.horizontal.3")
                    .font(.footnote.weight(.semibold))
            }
            .accessibilityIdentifier("search.advanced.open")
            if !advanced.isEmpty {
                Button("Clear") { advanced = AdvancedSearchFilters() }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("search.advanced.clear")
            }
            Spacer()
            if hasQuery {
                ShareLink(item: SearchShare.url(for: query),
                          subject: Text("Search modula"),
                          message: Text(SearchShare.summary(for: query))) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
                .accessibilityLabel("Share search")
                .accessibilityIdentifier("search.share")
            }
        }
        .frame(minHeight: 44)
    }

    private func syntaxCaption(_ hint: SearchQuerySyntax.Hint) -> some View {
        let term = SearchQuerySyntax.term(query)
        return Label {
            Text(hint == .people ? "Searching people for “\(term)”" : "Searching topics for “\(term)”")
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: hint == .people ? "at" : "number")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("search.syntax")
    }

    /// The editable source of truth: scope, the query itself, and — in
    /// All, the only scope they affect — the two result preferences.
    private var filterPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: ModulaSpacing.xs) {
                Menu {
                    ForEach(ChromeScope.allCases, id: \.self) { scope in
                        Button(scope.title) {
                            withAnimation(reduceMotion ? nil : .snappy) { chromeScope = scope }
                        }
                    }
                } label: {
                    filterPill(chromeScope.title, symbol: "chevron.up.chevron.down")
                }
                .accessibilityLabel("Search scope, \(chromeScope.title)")
                .accessibilityIdentifier("search.pill.scope")
                if chromeScope == .all {
                    Button {
                        includesModules.toggle()
                        HapticEngine.shared.play(.selection)
                    } label: {
                        filterPill(includesModules ? "Modules included" : "Without modules",
                                   symbol: includesModules ? "shippingbox.fill" : "shippingbox",
                                   isOn: !includesModules)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("search.pill.modules")
                    Button {
                        peopleFirst.toggle()
                        HapticEngine.shared.play(.selection)
                    } label: {
                        filterPill("People first", symbol: peopleFirst ? "person.2.fill" : "person.2",
                                   isOn: peopleFirst)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(peopleFirst ? .isSelected : [])
                    .accessibilityIdentifier("search.pill.people-first")
                }
                if showsFilterPills {
                    Button("Done") { showsFilterPills = false }
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .accessibilityIdentifier("search.pill.done")
                }
            }
        }
        .accessibilityIdentifier("search.pills")
    }

    private func filterPill(_ title: String, symbol: String, isOn: Bool = false) -> some View {
        Label(title, systemImage: symbol)
            .font(.footnote.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minHeight: SearchFilterSentence.pillMinHeight)
            .background(Color.primary.opacity(isOn ? 0.16 : 0.07), in: Capsule())
            .foregroundStyle(.primary)
            .contentShape(Capsule())
    }

    private var hasQuery: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Scopes as text under the field, not a segmented bar: the selected
    /// word underlined, the rest secondary. They live in the content (not
    /// system search scopes), so they never vanish or jump when the field
    /// gains focus. Counts come from the last All-scope results. In overlay
    /// mode they pin under the field and carry the spatial identifiers.
    private func scopeChips(idPrefix: String = "search") -> some View {
        PanelTextTabs(
            items: ChromeScope.allCases.map { scope in
                let n = hasQuery ? (allCounts[scope] ?? 0) : 0
                return .init(id: scope, title: n > 0 ? "\(scope.title) \(n)" : scope.title,
                             identifier: "\(idPrefix).scope.\(scope.title.lowercased())")
            },
            selection: $chromeScope,
            label: "Search scope"
        )
    }

    /// Typeahead: recent searches and trending topics that start with what you've typed.
    private var typeahead: [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.count >= 1 else { return [] }
        let topics = app.discover.trending.dashboard?.topics.map(\.label) ?? []
        var seen = Set<String>()
        // Round 13: your saved searches come first, then recents, then trending topics.
        return (savedSearches + DiscoverSearchRecents.load() + topics)
            .filter { $0.lowercased().hasPrefix(q) && $0.lowercased() != q }
            .filter { seen.insert($0.lowercased()).inserted }
            .prefix(5)
            .map { $0 }
    }

    // MARK: Saved searches (on this iPhone, t235u)

    private var savedSearches: [String] {
        savedRaw.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    private func isSaved(_ term: String) -> Bool {
        let t = term.trimmingCharacters(in: .whitespacesAndNewlines)
        return (savedSearches + accountSavedQueries).contains { $0.caseInsensitiveCompare(t) == .orderedSame }
    }

    private func toggleSaved(_ term: String) {
        let t = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var list = savedSearches.filter { $0.caseInsensitiveCompare(t) != .orderedSame }
        let adding = list.count == savedSearches.count
        if adding { list.insert(t, at: 0) }
        withAnimation(reduceMotion ? nil : .snappy) { savedRaw = list.prefix(20).joined(separator: "\n") }
        HapticEngine.shared.play(adding ? .success : .selection)
        app.navigation.flash(adding ? "Search saved" : "Removed from saved", symbol: adding ? "bookmark.fill" : "bookmark.slash")
    }

    private var savedRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                PanelSectionTitle(title: "Saved searches")
                Menu {
                    Button("Clear All Saved Searches", systemImage: "trash", role: .destructive) {
                        withAnimation(reduceMotion ? nil : .snappy) { savedRaw = "" }
                        HapticEngine.shared.play(.warning)
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Saved search options")
                .accessibilityIdentifier("search.saved.menu")
            }
            ForEach(savedSearches, id: \.self) { term in
                SearchSwipeActionsRow(
                    shareURL: SearchShare.url(for: term),
                    shareSummary: SearchShare.summary(for: term),
                    onSelect: {
                        query = term
                        HapticEngine.shared.play(.selection)
                    },
                    onDelete: { toggleSaved(term) }
                ) {
                    HStack(spacing: ModulaSpacing.sm) {
                        Image(systemName: "bookmark")
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(.primary)
                            .frame(width: 28)
                            .accessibilityHidden(true)
                        Text(term)
                            .font(.body)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                    .accessibilityLabel(term)
                    .overlayAccessibilityIdentifier(isOverlay ? "spatial.search.saved.\(term)" : nil)
                }
                .contextMenu {
                    ShareLink(item: SearchShare.url(for: term),
                              subject: Text("Search modula"),
                              message: Text(SearchShare.summary(for: term))) {
                        Label("Share search", systemImage: "square.and.arrow.up")
                    }
                    Button("Remove", systemImage: "bookmark.slash", role: .destructive) { toggleSaved(term) }
                }
            }
        }
        .accessibilityIdentifier("search.saved")
    }

    /// People you opened from Search, so a profile you just looked up is one
    /// tap away — rows, like everything else in the panel, not an avatar rail.
    private var recentPeopleRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                PanelSectionTitle(title: "Recently viewed")
                Button("Clear") {
                    SearchRecentPeople.clear()
                    withAnimation(reduceMotion ? nil : .snappy) { recentPeople = [] }
                    HapticEngine.shared.play(.selection)
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(minHeight: 44)
                .accessibilityIdentifier("search.recent-people.clear")
            }
            ForEach(recentPeople) { person in
                Button {
                    recentPeople = SearchRecentPeople.record(person)
                    pushDestination(.profile(person.routeID, .overview))
                    HapticEngine.shared.play(.navigation)
                } label: {
                    HStack(spacing: ModulaSpacing.sm) {
                        ModulaAvatar(initials: person.initials, url: person.avatarURL,
                                     size: 32, name: person.displayName)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(person.displayName)
                                .font(.body)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("@\(person.handle)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Remove", systemImage: "xmark.circle", role: .destructive) {
                        withAnimation(reduceMotion ? nil : .snappy) {
                            recentPeople = SearchRecentPeople.remove(id: person.id)
                        }
                    }
                }
                .accessibilityLabel("\(person.displayName), @\(person.handle)")
                .accessibilityHint("Opens their identity")
                .accessibilityIdentifier(isOverlay ? "spatial.search.recent.\(person.id)"
                                                   : "search.recent-person.\(person.id)")
            }
        }
        .accessibilityIdentifier("search.recent-people")
    }

    private func typeaheadRow(_ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items, id: \.self) { item in
                Button {
                    query = item
                    DiscoverSearchRecents.record(item)
                    HapticEngine.shared.play(.selection)
                } label: {
                    HStack(spacing: ModulaSpacing.sm) {
                        Image(systemName: "arrow.up.left")
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                            .frame(width: 28)
                            .accessibilityHidden(true)
                        Text(SearchHighlight.attributed(item, query: query))
                            .font(.body)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .transition(.opacity)
    }
}


/// A post result. The search hit has no media URL, so the row loads the
/// full post once into shared post state; `SharedFeedPostCard` then shows
/// the cached copy with its media, avatar and engagement.
private struct SearchPostResultRow: View {
    let post: SocialPost
    let hit: SearchHit
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        SharedFeedPostCard(post: post, identifierPrefix: "search")
            .task(id: post.id) {
                guard SearchPostHydration.shouldLoadFullPost(hit: hit, cached: app.posts.post(id: post.id)) else { return }
                _ = try? await app.postActions.loadServerPost(id: post.id)
            }
    }
}

/// One Moliboo hit: glossy figure (never clipped), name, personality and a Premium lock when gated.
private struct SearchMolibooRow: View {
    let kind: ModulaMascotKind
    /// Find 519 coverage: the fields the local match actually searches
    /// (name, personality) mark the term where it really occurs.
    var highlightQuery: String? = nil
    let action: () -> Void
    @Environment(AppEnvironment.self) private var app
    var body: some View {
        let usable = MascotEntitlements.canUse(kind)
        Button(action: action) {
            HStack(spacing: 12) {
                MolibooEmptyArt(kind: kind, mood: .happy, size: 26, animated: false)
                    .frame(width: 64, height: 56)
                    .opacity(usable ? 1 : 0.55)
                VStack(alignment: .leading, spacing: 2) {
                    Text(SearchHighlight.attributed(kind.name, query: highlightQuery ?? ""))
                        .font(.body.weight(.semibold))
                    Text(SearchHighlight.attributed(kind.personality, query: highlightQuery ?? ""))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 8)
                if !usable {
                    Label("Premium", systemImage: "lock.fill")
                        .labelStyle(.iconOnly)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .accessibilityLabel("Premium Moliboo")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: true)
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: nil))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("search.moliboo.\(kind.rawValue)")
    }
}


/// A person opened from Search, kept on this iPhone for the "Recently viewed" row.
struct SearchRecentPerson: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let routeID: String
    let displayName: String
    let handle: String
    let avatarURL: URL?

    init(id: String, routeID: String, displayName: String, handle: String, avatarURL: URL?) {
        self.id = id
        self.routeID = routeID
        self.displayName = displayName
        self.handle = handle
        self.avatarURL = avatarURL
    }

    init(_ person: DiscoverPerson) {
        self.init(id: person.id, routeID: person.routeID, displayName: person.displayName, handle: person.handle, avatarURL: person.avatarURL)
    }

    var initials: String {
        let parts = displayName.split(separator: " ")
        if parts.count >= 2 { return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased() }
        return String(displayName.prefix(2)).uppercased()
    }

    var firstName: String {
        displayName.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? displayName
    }
}

enum SearchRecentPeople {
    static let key = "search.recentPeople.v1"
    static let limit = 10

    static func load(defaults: UserDefaults = .standard) -> [SearchRecentPerson] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([SearchRecentPerson].self, from: data)) ?? []
    }

    /// Newest first, one entry per person, capped at `limit`.
    static func merged(_ list: [SearchRecentPerson], adding person: SearchRecentPerson) -> [SearchRecentPerson] {
        Array(([person] + list.filter { $0.id != person.id }).prefix(limit))
    }

    @discardableResult
    static func record(_ person: SearchRecentPerson, defaults: UserDefaults = .standard) -> [SearchRecentPerson] {
        let list = merged(load(defaults: defaults), adding: person)
        save(list, defaults: defaults)
        return list
    }

    @discardableResult
    static func remove(id: String, defaults: UserDefaults = .standard) -> [SearchRecentPerson] {
        let list = load(defaults: defaults).filter { $0.id != id }
        save(list, defaults: defaults)
        return list
    }

    static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }

    private static func save(_ list: [SearchRecentPerson], defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: key) }
    }
}

/// New: the part of a suggestion or result that matches what you typed is shown in bold
/// (case- and diacritic-insensitive, every occurrence).
enum SearchHighlight {
    static func attributed(_ text: String, query: String) -> AttributedString {
        var result = AttributedString(text)
        for range in ranges(of: query, in: text) {
            guard let lower = AttributedString.Index(range.lowerBound, within: result),
                  let upper = AttributedString.Index(range.upperBound, within: result) else { continue }
            result[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
        }
        return result
    }

    static func ranges(of query: String, in text: String) -> [Range<String.Index>] {
        // Find 519: emphasis stays real, selectable text. A multi-word
        // query marks each distinct term where it really occurs, not
        // only the whole phrase (server results rarely contain the
        // phrase verbatim), and weight — never colour alone — carries
        // the mark, so it survives Increase Contrast and Smart Invert.
        var seen = Set<String>()
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
            .filter { seen.insert($0.lowercased()).inserted }
        var found: [Range<String.Index>] = []
        for needle in terms {
            var start = text.startIndex
            while start < text.endIndex,
                  let range = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: start..<text.endIndex) {
                found.append(range)
                start = range.upperBound
            }
        }
        return found
    }
}


/// Shareable address and summary for a search: the canonical
/// https://modula.digital/search?q=… link the app already opens.
enum SearchShare {
    static func url(for query: String) -> URL {
        ModulaShareLink.route(.search(.root(query.trimmingCharacters(in: .whitespacesAndNewlines))))
    }

    static func summary(for query: String) -> String {
        "Search modula for “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”"
    }
}

/// Keeps at most one swipe-actions row open across Search (saved searches,
/// account saved searches and Discover recents share it). Opening a row
/// claims it, which closes whichever row was open; scrolling the list or
/// tapping elsewhere bumps dismissTick, which every row observes.
@MainActor
@Observable
final class SearchSwipeCoordinator {
    static let shared = SearchSwipeCoordinator()
    private(set) var openRow: UUID?
    private(set) var dismissTick = 0

    func claim(_ id: UUID) {
        if openRow != id { openRow = id }
    }

    func release(_ id: UUID) {
        if openRow == id { openRow = nil }
    }

    func dismissAll() {
        openRow = nil
        dismissTick &+= 1
    }
}

/// Native-feeling swipe actions for rows that live in Search's plain
/// ScrollView, where List's swipeActions is unavailable: swipe left to
/// reveal rounded Share and Delete pills, swipe right to reveal Share,
/// full swipe left deletes. Each action tray is clipped strictly to the
/// vacated horizontal space beside the sliding row so nothing ever bleeds
/// through translucent glass or collides with row text.
struct SearchSwipeActionsRow<Content: View>: View {
    var shareURL: URL
    var shareSummary: String
    var onSelect: (() -> Void)? = nil
    var onDelete: () -> Void
    @ViewBuilder var content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0
    @State private var resting: CGFloat = 0
    @State private var horizontal: Bool?
    @State private var crossedDeleteThreshold = false
    /// Whether the current drag began with the row closed. Full-swipe delete
    /// only commits from a closed row: on an open row the threshold sits just
    /// 44 pt past the resting position, so a short extra swipe deleted.
    @State private var dragBeganClosed = true
    @State private var dragTracking = false
    @State private var rowID = UUID()
    private var swipeCoordinator: SearchSwipeCoordinator { .shared }

    private let pillWidth: CGFloat = 68
    private let pillGap: CGFloat = 6
    private let edgeInset: CGFloat = 6
    private var leadingWidth: CGFloat { pillWidth + edgeInset * 2 }
    private var trailingWidth: CGFloat { pillWidth * 2 + pillGap + edgeInset * 2 }
    private var fullDeleteThreshold: CGFloat { -(trailingWidth + 44) }

    private var isDraggingHorizontally: Bool { horizontal == true }
    private var isOpen: Bool { resting != 0 }

    var body: some View {
        ZStack {
            content()
                .allowsHitTesting(onSelect == nil && !isDraggingHorizontally && !isOpen)
                .contentShape(Rectangle())
                .onTapGesture {
                    if isOpen {
                        close()
                        swipeCoordinator.release(rowID)
                    } else if !isDraggingHorizontally {
                        onSelect?()
                    }
                }
                // Swipe left: the row content stays put and the trailing strip
                // the Share and Delete pills take over is masked away, so the
                // pills appear to push in from the edge while the name stays
                // readable. Sliding the content left by the revealed width
                // (about 150 pt) carried short names such as "AI" off screen.
                // Swipe right: the content slides right with the leading Share
                // pill, by at most that pill's width, so the name moves aside
                // instead of being covered by it.
                .offset(x: max(0, min(offset, leadingWidth)))
                .mask(alignment: .leading) {
                    HStack(spacing: 0) {
                        Rectangle()
                        if offset < 0 {
                            Color.clear.frame(width: min(-offset, trailingWidth))
                        }
                    }
                }

            if offset < 0 {
                let reveal = min(-offset, trailingWidth + 68)
                let progress = min(1, reveal / trailingWidth)
                let committingDelete = dragBeganClosed && offset < fullDeleteThreshold
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(spacing: pillGap) {
                        if !committingDelete {
                            ShareLink(item: shareURL,
                                      subject: Text("Search modula"),
                                      message: Text(shareSummary)) {
                                actionPill("Share", symbol: "square.and.arrow.up",
                                           tint: .accentColor, progress: progress)
                            }
                            .buttonStyle(.plain)
                            .simultaneousGesture(TapGesture().onEnded { closeAfterAction() })
                            .transition(.opacity.combined(with: .scale(scale: 0.85)))
                        }
                        Button {
                            closeAfterAction()
                            onDelete()
                        } label: {
                            actionPill("Delete", symbol: "trash",
                                       tint: .red,
                                       progress: progress,
                                       expanded: committingDelete)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, edgeInset)
                    .padding(.vertical, 4)
                    .frame(width: reveal, alignment: .trailing)
                    .clipped()
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: committingDelete)
            }

            if offset > 0 {
                let reveal = min(offset, leadingWidth + 24)
                let progress = min(1, reveal / leadingWidth)
                HStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ShareLink(item: shareURL,
                                  subject: Text("Search modula"),
                                  message: Text(shareSummary)) {
                            actionPill("Share", symbol: "square.and.arrow.up",
                                       tint: .accentColor, progress: progress)
                        }
                        .buttonStyle(.plain)
                        .simultaneousGesture(TapGesture().onEnded { closeAfterAction() })
                    }
                    .padding(.horizontal, edgeInset)
                    .padding(.vertical, 4)
                    .frame(width: reveal, alignment: .leading)
                    .clipped()
                    Spacer(minLength: 0)
                }
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .simultaneousGesture(drag)
        .simultaneousGesture(TapGesture().onEnded {
            if swipeCoordinator.openRow != nil, swipeCoordinator.openRow != rowID {
                swipeCoordinator.dismissAll()
            }
        })
        .onChange(of: swipeCoordinator.openRow) { _, open in
            if open != rowID, isOpen || offset != 0 { close() }
        }
        .onChange(of: swipeCoordinator.dismissTick) { _, _ in
            if isOpen || offset != 0 { close() }
        }
        .onDisappear { swipeCoordinator.release(rowID) }
        .accessibilityAction(named: "Delete") { onDelete() }
    }

    private func closeAfterAction() {
        swipeCoordinator.release(rowID)
        close()
    }

    private func actionPill(_ title: String, symbol: String, tint: Color,
                            progress: CGFloat, expanded: Bool = false) -> some View {
        let clamped = max(0, min(1, progress))
        return VStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
            Text(title)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .scaleEffect(0.84 + 0.16 * clamped)
        .opacity(Double(min(1, clamped * 1.4)))
        .frame(width: expanded ? nil : pillWidth)
        .frame(maxWidth: expanded ? .infinity : pillWidth, maxHeight: .infinity)
        .background(tint, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .accessibilityLabel(title)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onChanged { value in
                if horizontal == nil, dragTracking == false {
                    dragTracking = true
                    dragBeganClosed = resting == 0
                }
                if horizontal == nil {
                    let dx = abs(value.translation.width)
                    let dy = abs(value.translation.height)
                    if dx > 8 || dy > 8 {
                        horizontal = dx > dy * 1.25
                    }
                }
                guard horizontal == true else { return }
                if swipeCoordinator.openRow != rowID { swipeCoordinator.claim(rowID) }
                let raw = resting + value.translation.width
                if raw > leadingWidth {
                    offset = leadingWidth + (raw - leadingWidth) * 0.28
                } else if raw < -trailingWidth {
                    offset = -trailingWidth + (raw + trailingWidth) * 0.55
                } else {
                    offset = raw
                }
                let nowPast = dragBeganClosed && offset < fullDeleteThreshold
                if nowPast != crossedDeleteThreshold {
                    crossedDeleteThreshold = nowPast
                    HapticEngine.shared.play(nowPast ? .warning : .selection)
                }
            }
            .onEnded { value in
                defer {
                    horizontal = nil
                    crossedDeleteThreshold = false
                    dragTracking = false
                }
                guard horizontal == true else { return }
                let projected = offset + value.predictedEndTranslation.width * 0.2
                let animation: Animation? = reduceMotion ? nil : .snappy(duration: 0.28, extraBounce: 0.04)
                if dragBeganClosed, offset < fullDeleteThreshold {
                    swipeCoordinator.release(rowID)
                    withAnimation(animation) { offset = 0; resting = 0 }
                    onDelete()
                } else if !dragBeganClosed, offset < -trailingWidth * 0.45 {
                    // A further left swipe on an open row keeps it open.
                    swipeCoordinator.claim(rowID)
                    withAnimation(animation) { offset = -trailingWidth; resting = -trailingWidth }
                } else if projected < -trailingWidth * 0.45 {
                    swipeCoordinator.claim(rowID)
                    withAnimation(animation) { offset = -trailingWidth; resting = -trailingWidth }
                } else if projected > leadingWidth * 0.45 {
                    swipeCoordinator.claim(rowID)
                    withAnimation(animation) { offset = leadingWidth; resting = leadingWidth }
                } else {
                    swipeCoordinator.release(rowID)
                    withAnimation(animation) { offset = 0; resting = 0 }
                }
            }
    }

    private func close() {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
            offset = 0
            resting = 0
        }
    }
}
