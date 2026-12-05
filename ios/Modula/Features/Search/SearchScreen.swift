import SwiftUI

/// How the screen is presented. Pushed = the classic screen on the Discover
/// stack (and the custom Search tab's root, unchanged). Overlay = the content
/// inside the top-anchored search panel: no nav-bar chrome (the panel header
/// owns the field), scope chips pinned under the field, result taps close the
/// panel first and then open on the origin stack.
enum SearchPresentation {
    case pushed, overlay
}

struct SearchScreen: View {
    let route: SearchRoute
    var presentation: SearchPresentation = .pushed
    /// Overlay mode only: the panel's close/open-destination context, handed in
    /// by the layer that constructs this screen (nil in the pushed screen).
    var overlay: SearchOverlayContext? = nil
    /// Overlay mode only: the panel reports its peek content height to the layer
    /// (header + chips + scroll content) so the peek detent hugs the idle surface.
    var onPeekContentHeight: ((CGFloat) -> Void)? = nil
    @Environment(AppEnvironment.self) private var app
    @State private var query: String
    @State private var chromeScope: ChromeScope
    @State private var searchTask: Task<Void, Never>?
    @State private var dismissedError: String?
    @State private var allCounts: [ChromeScope: Int] = [:]
    @AppStorage("search.saved.v1") private var savedRaw = ""
    /// People you opened from Search, newest first (on this iPhone only).
    @State private var recentPeople: [SearchRecentPerson] = SearchRecentPeople.load()
    @Namespace private var scopeNS
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Overlay mode: the panel header's field. Focused on open; the layer
    /// settles peek/full from the keyboard, not from focus.
    @FocusState private var fieldFocused: Bool
    /// Overlay mode: measured heights for the peek detent (header + chips, then
    /// scroll content — the dock's measured-half pattern).
    @State private var chromeHeight: CGFloat?
    @State private var scrollContentHeight: CGFloat?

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
         overlay: SearchOverlayContext? = nil,
         onPeekContentHeight: ((CGFloat) -> Void)? = nil) {
        self.route = route
        self.presentation = presentation
        self.overlay = overlay
        self.onPeekContentHeight = onPeekContentHeight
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

    /// Peek content height (overlay only): header + chips + scroll content.
    /// Reported to the layer whenever a measurement lands; the layer caps it
    /// at ~55 % of the container.
    private var peekContentHeight: CGFloat? {
        guard let chromeHeight, let scrollContentHeight else { return nil }
        return chromeHeight + scrollContentHeight
    }

    var body: some View {
        if isOverlay {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    SearchOverlayHeader(
                        query: $query,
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
                    .padding(.top, 4)
                    scopeChips(idPrefix: "spatial.search")
                        .padding(.horizontal, ModulaLayout.contentInset)
                        .padding(.top, 10)
                        .padding(.bottom, 8)
                }
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                    guard height > 0, abs((chromeHeight ?? -1) - height) > 0.5 else { return }
                    chromeHeight = height
                }
                scrollContent(includeScopeChips: false)
            }
            .onAppear { fieldFocused = true }
            .onChange(of: app.navigation.spatial.searchFocusToken) { _, _ in
                // A second entry while open refocuses the field (Search over
                // Search replaces, never stacks).
                fieldFocused = true
            }
            .onChange(of: peekContentHeight) { _, total in
                if let total { onPeekContentHeight?(total) }
            }
        } else {
            scrollContent(includeScopeChips: true)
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
            LazyVStack(alignment: .leading, spacing: 16) {
                if includeScopeChips { scopeChips() }
                if let hint = SearchQuerySyntax.hint(query) {
                    syntaxCaption(hint)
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
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                // Overlay only: the dock's measured-content pattern — a ScrollView's
                // content measures its own height, not the frame the panel gives it.
                guard isOverlay, height > 0, abs((scrollContentHeight ?? -1) - height) > 0.5 else { return }
                scrollContentHeight = height
            }
        }
        // Enhancements-50: dragging results tucks the keyboard away; a tick confirms a submitted search.
        .scrollDismissesKeyboard(.immediately)
        .modulaSoftScrollEdge()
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
            searchTask = Task { await app.discover.performSearch(query: SearchQuerySyntax.term(query), section: chromeScope.section) }
        }
        .onChange(of: app.discover.search.results.map(\.id)) { _, _ in
            if chromeScope == .all { allCounts = Self.counts(app.discover.search.results) }
        }
        .task {
            if !query.isEmpty || chromeScope == .topics {
                await app.discover.performSearch(query: SearchQuerySyntax.term(query), section: chromeScope.section)
            }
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

    @ViewBuilder private var results: some View {
        let state = app.discover.search
        // One filter/order pass per render (it used to run for the empty check and again for the list).
        let visible = visibleResults
        switch state.loadState {
        case .loading where state.results.isEmpty:
            ProgressView("Searching…").frame(maxWidth: .infinity, minHeight: 180)
        case .failed(let message) where state.results.isEmpty:
            ModulaErrorState(message: message) {
                Task { await app.discover.performSearch(query: SearchQuerySyntax.term(query), section: chromeScope.section) }
            }
        case _ where visible.isEmpty:
            VStack(spacing: 14) {
                ModulaEmptyState(title: "No results for “\(query)”", message: "Check the spelling or try a broader search.", symbol: "magnifyingglass")
                    .frame(minHeight: 200)
                if chromeScope != .all {
                    Button("Search everything instead") {
                        withAnimation(reduceMotion ? nil : .snappy) { chromeScope = .all }
                    }
                    .font(.subheadline.weight(.semibold))
                }
                DiscoverSearchIdle(onPickRecent: { query = $0 }, onPickSuggestion: { query = $0 },
                                   identifierPrefix: isOverlay ? "spatial.search" : nil)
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
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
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
                    SearchMolibooRow(kind: kind) {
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
            SharedFeedPostCard(post: post.asSocialPost(), identifierPrefix: "search")
        } else if hit.entityType == "topic", let topic = hit.topic {
            // Full width like the post / module results around it (was a lone 168 pt card).
            DiscoverTopicCard(topic: topic, fillsWidth: true) {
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
            ProductCard(product: product, installed: app.catalogue.installedIDs.contains(id)) { open(hit) }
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
            await app.discover.performSearch(query: SearchQuerySyntax.term(query), section: chromeScope.section)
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

    private var hasQuery: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Scope chips live in the content (not system search scopes), so they never vanish or
    /// jump when the search field gains focus. Counts come from the last All-scope results.
    /// In overlay mode the chips pin under the field (they must stay visible while
    /// results scroll) and carry the spatial identifiers.
    private func scopeChips(idPrefix: String = "search") -> some View {
        ModulaSegmentedControl(
            segments: ChromeScope.allCases.map { scope in
                let n = hasQuery ? (allCounts[scope] ?? 0) : 0
                return .init(id: scope, title: n > 0 ? "\(scope.title) \(n)" : scope.title)
            },
            selection: $chromeScope,
            accessibilityLabel: "Search scope",
            identifier: { "\(idPrefix).scope.\($0.title.lowercased())" }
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
        return savedSearches.contains { $0.caseInsensitiveCompare(t) == .orderedSame }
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
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Saved searches").font(.headline)
                Spacer(minLength: 8)
                Menu {
                    Button("Clear All Saved Searches", systemImage: "trash", role: .destructive) {
                        withAnimation(reduceMotion ? nil : .snappy) { savedRaw = "" }
                        HapticEngine.shared.play(.warning)
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 44, height: 32).contentShape(Rectangle())
                }
                .accessibilityLabel("Saved search options")
                .accessibilityIdentifier("search.saved.menu")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(savedSearches, id: \.self) { term in
                        Button {
                            query = term
                            HapticEngine.shared.play(.selection)
                        } label: {
                            Label(term, systemImage: "bookmark.fill")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12).frame(height: 32)
                                .modulaGlass(in: Capsule(), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .overlayAccessibilityIdentifier(isOverlay ? "spatial.search.saved.\(term)" : nil)
                        .contextMenu {
                            Button("Remove", systemImage: "bookmark.slash", role: .destructive) { toggleSaved(term) }
                        }
                    }
                }
            }
            .modulaHorizontalRail()
            .scrollClipDisabled()
        }
        .modulaAppear()
        .accessibilityIdentifier("search.saved")
    }

    /// New: people you opened from Search, so a profile you just looked up is one tap away.
    private var recentPeopleRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recently viewed").font(.headline)
                Spacer(minLength: 8)
                Button("Clear") {
                    SearchRecentPeople.clear()
                    withAnimation(reduceMotion ? nil : .snappy) { recentPeople = [] }
                    HapticEngine.shared.play(.selection)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("search.recent-people.clear")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(recentPeople) { person in
                        Button {
                            recentPeople = SearchRecentPeople.record(person)
                            pushDestination(.profile(person.routeID, .overview))
                            HapticEngine.shared.play(.navigation)
                        } label: {
                            VStack(spacing: 6) {
                                ModulaAvatar(initials: person.initials, url: person.avatarURL, size: 56, name: person.displayName)
                                Text(person.firstName)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.65)
                                    .frame(width: 64)
                            }
                            .frame(minWidth: 64, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
                        .contextMenu {
                            Button("Remove", systemImage: "xmark.circle", role: .destructive) {
                                withAnimation(reduceMotion ? nil : .snappy) {
                                    recentPeople = SearchRecentPeople.remove(id: person.id)
                                }
                            }
                        }
                        .accessibilityLabel("\(person.displayName), @\(person.handle)")
                        .accessibilityHint("Opens their profile")
                        .accessibilityIdentifier(isOverlay ? "spatial.search.recent.\(person.id)" : "search.recent-person.\(person.id)")
                    }
                }
            }
            .modulaHorizontalRail()
            .scrollClipDisabled()
        }
        .modulaAppear()
        .accessibilityIdentifier("search.recent-people")
    }

    private func typeaheadRow(_ items: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items, id: \.self) { item in
                    Button {
                        query = item
                        DiscoverSearchRecents.record(item)
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Label {
                            Text(SearchHighlight.attributed(item, query: query))
                        } icon: {
                            Image(systemName: "arrow.up.left")
                        }
                            .font(.footnote)
                            .padding(.horizontal, 12).frame(height: 30)
                            .modulaGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .modulaHorizontalRail()
        .scrollClipDisabled()
        .transition(.opacity)
    }
}


/// One Moliboo hit: glossy figure (never clipped), name, personality and a Premium lock when gated.
private struct SearchMolibooRow: View {
    let kind: ModulaMascotKind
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
                    Text(kind.name).font(.body.weight(.semibold))
                    Text(kind.personality).font(.caption).foregroundStyle(.secondary).lineLimit(2)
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
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        var found: [Range<String.Index>] = []
        var start = text.startIndex
        while start < text.endIndex,
              let range = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: start..<text.endIndex) {
            found.append(range)
            start = range.upperBound
        }
        return found
    }
}
