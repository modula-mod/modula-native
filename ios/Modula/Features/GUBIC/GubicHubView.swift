import SwiftUI

// MARK: Shared pieces

/// GUBIC mark from the provided app icon. Never the Modula M ribbon.
struct GubicMark: View {
    var size: CGFloat = 56
    var body: some View {
        Image("GubicAppIcon")
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .accessibilityLabel("GUBIC")
    }
}

/// Secondary action: glass capsule tinted with the user's live accent.
struct GubicAccentButton: View {
    let title: String
    var symbol: String?
    var compact = false
    let action: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            Group {
                if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
            }
            .font(compact ? .subheadline.weight(.semibold) : .headline)
            .foregroundStyle(.primary)
            .padding(.horizontal, compact ? ModulaSpacing.md : ModulaSpacing.lg)
            .frame(minHeight: ModulaLayout.minimumTouch)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modulaGlass(in: Capsule(), interactive: true, tint: app.appearance.liveAccent.opacity(0.18))
    }
}

struct GubicStateView: View {
    let state: GubicLoadState
    let emptyTitle: String
    let emptyMessage: String
    var symbol = "gamecontroller"
    var retry: (() -> Void)?
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        VStack(spacing: ModulaSpacing.md) {
            switch state {
            case .notDeployed:
                ModulaEmptyState(title: "GUBIC isn't live on this server yet",
                                 message: "This Modula server doesn't have the GUBIC routes yet. Nothing is shown until they're deployed.",
                                 symbol: "server.rack")
            case .signedOut:
                ModulaEmptyState(title: "Sign in to use GUBIC", message: "Your library, lobbies and achievements belong to your Modula identity.", symbol: "person.crop.circle")
                ModulaButton(title: "Sign in to Modula", symbol: "person.crop.circle") { app.navigation.open(.auth(.login)) }
            case .failed(let message):
                ModulaEmptyState(title: "Couldn't load GUBIC", message: message, symbol: "exclamationmark.triangle")
            default:
                ModulaEmptyState(title: emptyTitle, message: emptyMessage, symbol: symbol)
            }
            if let retry, state != .signedOut {
                GubicAccentButton(title: "Try again", symbol: "arrow.clockwise", compact: true, action: retry)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, ModulaSpacing.lg)
    }
}

/// Routed entry (`/product-hub/gubic`) used by the sidebar.
struct GubicRouteView: View {
    @Environment(AppEnvironment.self) private var app
    var body: some View { GubicHubView(client: app.client) }
}

// MARK: Product Hub entry

/// One GUBIC card at the top of Product Hub, shown only when the feature flag is on.
struct GubicProductHubEntry: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        if GubicFeature.enabled() {
            NavigationLink {
                GubicHubView(client: app.client)
            } label: {
                HStack(spacing: ModulaSpacing.md) {
                    GubicMark(size: 60)
                    VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                        Text("GUBIC").font(.headline)
                        Text("Discover, play and create games without leaving Modula.")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                .padding(ModulaSpacing.md)
                .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
            }
            .buttonStyle(.plain)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: true)
            .accessibilityIdentifier("product-hub.gubic")
        }
    }
}

// MARK: Hub

enum GubicTab: String, CaseIterable, Identifiable {
    case discover, library, create
    var id: String { rawValue }
    var title: String {
        switch self {
        case .discover: "Discover"
        case .library: "Library"
        case .create: "Create"
        }
    }
}

struct GubicHubView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var store: GubicStore
    @State private var tab = GubicTab.discover
    @State private var query = ""
    @State private var category: String?
    @State private var playing: GubicGameSource?
    /// Device view preference for filtered results only; the query and
    /// category themselves stay in memory.
    @AppStorage(GubicResultsSort.storageKey) private var resultsSortRaw = GubicResultsSort.catalogue.rawValue

    private var resultsSort: GubicResultsSort { GubicResultsSort.stored(resultsSortRaw) }

    /// The Picker is driven by the resolved sort, not the raw stored
    /// string, so an unknown stored value visibly selects Catalogue
    /// order instead of matching no tag. Picking an order stores only
    /// that known raw value.
    private var resultsSortSelection: Binding<String> {
        Binding(get: { resultsSort.rawValue },
                set: { resultsSortRaw = GubicResultsSort.stored($0).rawValue })
    }

    init(client: GreenfieldClient) { _store = State(initialValue: GubicStore(client: client)) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: ModulaSpacing.lg) {
                header
                ModulaSegmentedControl("Section", selection: $tab, options: GubicTab.allCases) { $0.title }
                .accessibilityIdentifier("gubic.tabs")
                switch tab {
                case .discover: discover
                case .library: GubicLibrarySection(store: store)
                case .create: GubicCreatorView(store: store)
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, ModulaSpacing.sm)
            .padding(.bottom, 140)
        }
        .navigationTitle("GUBIC")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search games")
        .modulaRefreshable { await reload() }
        .modulaCanvas()
        .tint(.primary)
        .animation(reduceMotion ? nil : .snappy, value: tab)
        .task { await reload() }
        .onChange(of: app.auth.account?.accountId) { _, _ in
            store.resetForIdentityChange()
            Task { await reload() }
        }
        .onChange(of: app.actingActor.actingActorId) { _, _ in
            store.resetForIdentityChange()
            Task { await reload() }
        }
        .fullScreenCover(item: $playing) { source in
            GubicPlayerView(source: source, store: store) { playing = nil }
        }
        .accessibilityIdentifier("gubic.hub")
    }

    private func reload() async {
        async let discover: Void = store.loadDiscover()
        async let capabilities: Void = store.loadCapabilities()
        async let library: Void = store.loadLibrary()
        async let home: Void = store.loadHome()
        _ = await (discover, capabilities, library, home)
    }

    private var header: some View {
        HStack(spacing: ModulaSpacing.md) {
            GubicMark(size: 64)
            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                Text("GUBIC").font(.title2.bold())
                Text("Play, create and share games. Your games and achievements become part of your Modula identity.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.top, ModulaSpacing.xs)
    }

    /// Indexed once per render rather than searched per shelf row
    /// (X item 22: no avoidable main-thread work; artwork already goes
    /// through the shared downsampling pipeline, and no gain is claimed
    /// here because none was measured on a device).
    private var gamesByID: [String: GubicGame] {
        Dictionary(store.allGames.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var filtered: [GubicGame] {
        store.allGames.filter { game in
            (category == nil || game.categories.contains(category!))
                && (query.isEmpty || game.title.localizedCaseInsensitiveContains(query) || game.genre.localizedCaseInsensitiveContains(query))
        }
    }

    @ViewBuilder private var discover: some View {
        // Home leads with resuming and friends, but only rows the
        // server backed with real, opted-in data (find 29).
        if query.isEmpty && category == nil {
            GubicHomeSections(store: store)
        }
        if store.discoverState == .loading && store.allGames.isEmpty {
            ModulaLoadingState(title: "Loading games…")
        } else if store.discoverState != .loaded {
            GubicStateView(state: store.discoverState, emptyTitle: "No games yet", emptyMessage: "", retry: { Task { await store.loadDiscover() } })
            // The bundled sample is the honest door in an empty place,
            // never permanent top billing above a real catalogue.
            sampleCard
        } else if store.allGames.isEmpty {
            GubicStateView(state: .loaded, emptyTitle: "No games are published yet",
                           emptyMessage: "The first ones will live here, inside the Hub.",
                           retry: { Task { await store.loadDiscover() } })
            sampleCard
            GubicAccentButton(title: "Making a game?", symbol: "hammer", compact: true) { tab = .create }
        } else {
            // Batch I: filtered is a computed filter over all games; the
            // empty check and the results shelf each ran it again.
            let filtered = (query.isEmpty && category == nil) ? [] : self.filtered
            if !store.categories.isEmpty { categoryChips }
            if query.isEmpty && category == nil {
                // Batch I: gamesByID is computed, so the compactMap below
                // rebuilt the whole dictionary once per shelf game id,
                // despite its once-per-render comment. Bind it once here.
                let gamesByID = self.gamesByID
                // Each game exactly once: server-named shelves, then the rest.
                ForEach(GubicPresentation.shelves(featured: store.featured.map(\.id),
                                                  newReleases: store.newReleases.map(\.id),
                                                  all: store.allGames.map(\.id)), id: \.title) { shelf in
                    GubicShelf(title: shelf.title,
                               games: shelf.ids.compactMap { gamesByID[$0] },
                               store: store, vertical: true)
                }
            } else if filtered.isEmpty {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    Text("Nothing matches this search or filter.").foregroundStyle(.secondary)
                    Button("Clear search and filter") { query = ""; category = nil }
                }
            } else {
                // Sort lives only here, with the filtered results it
                // reorders. The unfiltered shelves keep the server order.
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    resultsSortRow
                    GubicShelf(title: category.map { $0.capitalized } ?? "Results",
                               games: resultsSort.apply(filtered), store: store, vertical: true)
                }
                .animation(reduceMotion ? nil : .snappy, value: resultsSort.rawValue)
            }
        }
    }

    private var resultsSortRow: some View {
        HStack(spacing: ModulaSpacing.sm) {
            Menu {
                Picker("Sort results", selection: resultsSortSelection) {
                    ForEach(GubicResultsSort.allCases) { sort in
                        Text(sort.label).tag(sort.rawValue)
                    }
                }
            } label: {
                Label("Sort: \(resultsSort.label)", systemImage: "arrow.up.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, ModulaSpacing.md)
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .contentShape(Capsule())
            }
            .modulaGlass(in: Capsule(), interactive: true)
            .accessibilityLabel("Sort results, \(resultsSort.label)")
            .accessibilityIdentifier("gubic.results.sort")
            if resultsSort != .catalogue {
                Button {
                    HapticEngine.shared.play(.selection)
                    resultsSortRaw = GubicResultsSort.catalogue.rawValue
                } label: {
                    // Minimums, not fixed sizes: the target is at
                    // least minimumTouch in both dimensions and the
                    // text still grows with Dynamic Type.
                    Text("Reset")
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: ModulaLayout.minimumTouch,
                               minHeight: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Reset sort to catalogue order")
                .accessibilityIdentifier("gubic.results.sort.reset")
            }
            Spacer(minLength: 0)
        }
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: ModulaSpacing.xs) {
                ForEach(store.categories, id: \.name) { item in
                    let selected = category == item.name
                    Button {
                        HapticEngine.shared.play(.selection)
                        category = selected ? nil : item.name
                    } label: {
                        Text("\(item.name.capitalized) · \(item.count)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(selected ? Color.white : app.appearance.liveAccent)
                            .padding(.horizontal, ModulaSpacing.md).frame(minHeight: ModulaLayout.minimumTouch)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .modulaGlass(in: Capsule(), interactive: true, tint: app.appearance.liveAccent.opacity(selected ? 0.9 : 0.15))
                }
            }
        }
        .modulaHorizontalRail()
    }

    private var sampleCard: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack {
                Label("Bundled sample", systemImage: "shippingbox").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text("Not in the catalogue").font(.caption).foregroundStyle(.secondary)
            }
            Text(GubicSampleGame.title).font(.title3.bold())
            Text(GubicSampleGame.summary).font(.subheadline).foregroundStyle(.secondary)
            ModulaButton(title: "Play sample", symbol: "play.fill") { playing = .sample }
                .accessibilityIdentifier("gubic.sample.play")
        }
        .padding(ModulaSpacing.md)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: false)
    }
}

struct GubicShelf: View {
    let title: String
    let games: [GubicGame]
    let store: GubicStore
    var vertical = false

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text(title).font(.title3.bold())
            if vertical {
                if games.isEmpty {
                    Text("No games match.").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(games) { game in
                    NavigationLink { GubicGameDetailView(gameId: game.id, initial: game, store: store) } label: { GubicGameRow(game: game) }
                        .buttonStyle(.plain)
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: ModulaSpacing.md) {
                        ForEach(games) { game in
                            NavigationLink { GubicGameDetailView(gameId: game.id, initial: game, store: store) } label: { GubicGameTile(game: game) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .modulaHorizontalRail()
            }
        }
    }
}

struct GubicGameArt: View {
    let url: URL?
    var size: CGFloat = 64
    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase { image.resizable().aspectRatio(contentMode: .fill) } else { placeholder }
                }
            } else { placeholder }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
    }
    private var placeholder: some View {
        ZStack { Color.secondary.opacity(0.15); Image(systemName: "gamecontroller.fill").foregroundStyle(.secondary) }
    }
}

struct GubicGameTile: View {
    let game: GubicGame
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Find 888: a rail reserves the same two title lines for every tile,
    /// so a long real title wraps instead of truncating and the genres
    /// stay on one line across the rail. Accessibility sizes reserve
    /// nothing and truncate nothing.
    static func titleLines(isAccessibilitySize: Bool) -> Int? { isAccessibilitySize ? nil : 2 }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            GubicGameArt(url: game.coverURL ?? game.iconURL, size: 140)
            if let titleLines = Self.titleLines(isAccessibilitySize: dynamicTypeSize.isAccessibilitySize) {
                Text(game.title).font(.subheadline.weight(.semibold))
                    .lineLimit(titleLines, reservesSpace: true)
            } else {
                Text(game.title).font(.subheadline.weight(.semibold))
            }
            Text(game.genre).font(.caption).foregroundStyle(.secondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        }
        .frame(width: 140, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct GubicGameRow: View {
    let game: GubicGame
    @Environment(AppEnvironment.self) private var app
    var body: some View {
        HStack(spacing: ModulaSpacing.md) {
            GubicGameArt(url: game.iconURL, size: 56)
            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                Text(game.title).font(.headline).lineLimit(1)
                Text([game.genre, game.publisher].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.primary)
        }
        .padding(.vertical, ModulaSpacing.xs)
        .contentShape(Rectangle())
    }
}

// MARK: Library

struct GubicLibrarySection: View {
    let store: GubicStore

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.lg) {
            library
            GubicActivitySharingSection(store: store)
        }
    }

    @ViewBuilder private var library: some View {
        if store.libraryState == .loading && store.library.isEmpty {
            ModulaLoadingState(title: "Loading your library…")
        } else if store.libraryState != .loaded {
            GubicStateView(state: store.libraryState, emptyTitle: "", emptyMessage: "", retry: { Task { await store.loadLibrary() } })
        } else if store.library.isEmpty {
            GubicStateView(state: .loaded, emptyTitle: "Your library is empty",
                           emptyMessage: "Games you add or play from Discover show up here with your play time and achievements.",
                           symbol: "square.stack", retry: { Task { await store.loadLibrary() } })
        } else {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                ForEach(store.library) { item in
                    NavigationLink {
                        GubicGameDetailView(gameId: item.gameId, initial: item.game, store: store)
                    } label: {
                        HStack(spacing: ModulaSpacing.md) {
                            GubicGameArt(url: item.game?.iconURL, size: 56)
                            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                Text(item.game?.title ?? "A game no longer listed").font(.headline).lineLimit(1)
                                Text(stats(item)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if item.favourite { Image(systemName: "heart.fill").foregroundStyle(.secondary).accessibilityLabel("Favourite") }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func stats(_ item: GubicLibraryItem) -> String {
        GubicPresentation.libraryLine(playCount: item.playCount, totalPlaySeconds: item.totalPlaySeconds,
                                      achievements: item.achievementsUnlocked, listed: item.game != nil)
    }
}

// MARK: Home (find 29)

/// Continue Playing, then Friends — each present only when the server
/// returned real rows. No events, challenges, leaderboards or rewards:
/// no contract backs them yet, so no shelf pretends otherwise.
struct GubicHomeSections: View {
    let store: GubicStore

    var body: some View {
        ForEach(GubicPresentation.homeSections(continueCount: store.continuePlaying.count,
                                               activityCount: store.friendActivity.count), id: \.self) { title in
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                Text(title).font(.title3.bold())
                if title == "Continue playing" {
                    ForEach(store.continuePlaying) { item in
                        NavigationLink {
                            GubicGameDetailView(gameId: item.gameId, initial: item.game, store: store)
                        } label: {
                            HStack(spacing: ModulaSpacing.md) {
                                GubicGameArt(url: item.game.iconURL, size: 56)
                                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                    Text(item.game.title).font(.headline).lineLimit(1)
                                    Text(GubicPresentation.continueLine(
                                        sessionActive: item.sessionActive,
                                        lastPlayed: GubicPresentation.relative(item.lastPlayedAt),
                                        playCount: item.playCount))
                                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "play.circle").foregroundStyle(.primary)
                            }
                            .padding(.vertical, ModulaSpacing.xs)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("gubic.home.continue.\(item.gameId)")
                    }
                } else {
                    ForEach(store.friendActivity) { item in
                        NavigationLink {
                            GubicGameDetailView(gameId: item.game.id, initial: item.game, store: store)
                        } label: {
                            HStack(spacing: ModulaSpacing.md) {
                                GubicGameArt(url: item.game.iconURL, size: 44)
                                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                    Text(item.line).font(.subheadline).multilineTextAlignment(.leading)
                                    if let when = GubicPresentation.relative(item.at) {
                                        Text(when).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                            }
                            .padding(.vertical, ModulaSpacing.xs)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .accessibilityIdentifier(title == "Continue playing" ? "gubic.home.continue" : "gubic.home.friends")
        }
    }
}

/// Opt-in activity sharing, shown only once the server answered.
/// Off by default; friends are mutual follows, and an Invisible Focus
/// suppresses activity on the server whatever these say.
struct GubicActivitySharingSection: View {
    let store: GubicStore
    @State private var message: String?

    var body: some View {
        // The message lives outside the if-let: a failed PUT whose
        // reload also fails clears activitySharing, and the person
        // still gets told why the toggles went away.
        if let message, store.activitySharing == nil {
            Text(message).font(.footnote).foregroundStyle(.secondary)
                .accessibilityIdentifier("gubic.sharing.error")
        }
        if let sharing = store.activitySharing {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                Text("Activity sharing").font(.title3.bold())
                Text("Friends are people you follow who follow you back. Nothing is shared unless you turn it on, and an Invisible Focus hides your activity either way.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Toggle("Share recently played", isOn: binding(sharing, \.shareRecentlyPlayed))
                    .accessibilityIdentifier("gubic.sharing.recentlyPlayed")
                Toggle("Share achievements", isOn: binding(sharing, \.shareAchievements))
                    .accessibilityIdentifier("gubic.sharing.achievements")
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
            .padding(ModulaSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: false)
        }
    }

    private func binding(_ sharing: GubicActivitySharing,
                         _ key: WritableKeyPath<GubicActivitySharing, Bool>) -> Binding<Bool> {
        Binding(get: { store.activitySharing?[keyPath: key] ?? sharing[keyPath: key] },
                set: { value in
                    var next = store.activitySharing ?? sharing
                    next[keyPath: key] = value
                    Task {
                        do {
                            try await store.updateActivitySharing(next)
                            message = nil
                        } catch {
                            message = (error as? APIError)?.userFacingMessage ?? error.localizedDescription
                            await store.loadHome()
                        }
                    }
                })
    }
}
