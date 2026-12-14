import SwiftUI


/// Destinations that live in the global sidebar instead of the five root tabs.
/// Add cases here as new shell surfaces land — do not put Home/Discover/Modules/Activity/Profile in this list.
enum ShellSidebarDestination: String, CaseIterable, Identifiable {
    case saved
    case drafts
    case collections
    case community
    case channels
    case settings
    case appearance
    case developer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .saved: "Saved"
        case .drafts: "Drafts"
        case .collections: "Collections"
        case .community: "Community"
        case .channels: "Channels"
        case .settings: "Settings"
        case .appearance: "Appearance"
        case .developer: "Module Studio"
        }
    }

    var subtitle: String? {
        switch self {
        case .saved: "Bookmarks and later"
        case .drafts: "Unpublished work"
        case .collections: "Private groupings"
        case .community: "Groups, builders and events"
        case .channels: "Announcements from creators you follow"
        case .settings: "Account and device"
        case .appearance: "Theme, type and motion"
        case .developer: "Create and edit modules"
        }
    }

    var symbol: String {
        switch self {
        case .saved: "bookmark"
        case .drafts: "doc.text"
        case .collections: "rectangle.stack"
        case .community: "person.3"
        case .channels: "megaphone"
        case .settings: "gearshape"
        case .appearance: "paintpalette"
        case .developer: "wrench.and.screwdriver"
        }
    }

    var tint: Color {
        switch self {
        case .saved: .orange
        case .drafts: .blue
        case .collections: .purple
        case .community: .accentColor
        case .channels: .red
        case .settings: .gray
        case .appearance: .pink
        case .developer: .indigo
        }
    }

    var route: AppRoute {
        switch self {
        case .saved: .saved(.root)
        case .drafts: .drafts(.root)
        case .collections: .collections(.root)
        case .community: .community(.hub)
        case .channels: .channel(.list)
        case .settings: .settings(.root)
        case .appearance: .settings(.appearance(.root))
        case .developer: .developer(.studio)
        }
    }

    var requiresSignIn: Bool {
        switch self {
        case .saved, .drafts, .collections: true
        case .community, .channels, .settings, .appearance, .developer: false
        }
    }

    var section: Section {
        switch self {
        case .saved, .drafts, .collections, .community, .channels: .library
        case .settings, .appearance: .manage
        case .developer: .developer
        }
    }


    /// Community appears in the library only when the live API flag is on.
    /// Flag-off matches main, which has no Community sidebar item.
    static func libraryDestinations(apiEnabled: Bool = CommunityAPIFeatureFlags.isEnabled) -> [ShellSidebarDestination] {
        allCases.filter { $0.section == .library && ($0 != .community || apiEnabled) }
    }

    enum Section: String, CaseIterable, Identifiable {
        case library
        case manage
        case developer
        var id: String { rawValue }
        var title: String {
            switch self {
            case .library: "Library"
            case .manage: "Manage"
            case .developer: "Developer"
            }
        }
    }
}

/// The whole sidebar, redone the Modules/Search way (Andrei, 2026-12-11):
/// a blurry full-body panel from the left edge, not a sheet. The app frosts
/// in place over the whole screen — no card, no corners, no shadow, no
/// grabber, no dim strip of Home left showing — while the list arrives a
/// little from the left, faded and blurred, then sharpens. It is the same
/// `FullBodyPanel` as Modules and Search with a leading edge, so it inherits
/// their one-progress motion and their deterministic safe area (no state
/// flip in a layout modifier, ever — that was the panels' snap). A left-edge
/// swipe tracks the finger and hands its release velocity to the settle; a
/// leftward drag anywhere on the open panel takes it back out; the close
/// button and Escape do the same by tap and key.
struct ShellSidebarContainer<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    /// The panel's one number: frosting, content offset, fade and de-blur.
    @State private var progress: CGFloat = 0
    /// A summon finger is still down, even at progress 0.
    @State private var summonTracking = false
    /// This finger already failed the summon test: latched until it lifts,
    /// like the dismiss drag's rejected phase, so a mostly vertical edge
    /// drag that later turns right never engages late and pops the panel
    /// in part-frosted in one frame.
    @State private var summonRejected = false
    /// The summon drag's release velocity (pt/s), consumed once by the panel.
    @State private var releaseVelocity: CGFloat = 0

    private var reduceTransparency: Bool {
        systemReduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
    }

    var body: some View {
        let presented = app.navigation.sidebarPresented
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            let fullWidth = geometry.size.width + insets.leading + insets.trailing
            let fullHeight = geometry.size.height + insets.top + insets.bottom

            ZStack(alignment: .topLeading) {
                content
                    .coordinateSpace(.named(ShellChromeFreeze.cardSpace))
                    // Untouched behind the panel, exactly like Modules and
                    // Search: no scale, no shift, no dim of our own. The
                    // panel cross-fades one full-screen frosted material
                    // over it in place.
                    .accessibilityHidden(presented)
                    .onChange(of: app.navigation.selectedStackHasPushedViews) { _, pushed in
                        if pushed, app.navigation.sidebarPresented { close(haptic: false) }
                    }
                    .overlay(alignment: .leading) {
                        // Mutually exclusive with the navigation back swipe: only on a stack root.
                        // No Edge Picker side gate: the rail is removed, so its stale side setting
                        // must not disable the left-edge open (it disabled the Profile swipe on the right).
                        if !presented,
                           !app.navigation.selectedStackHasPushedViews, app.navigation.presented == nil {
                            // Minus any notch window cut into this
                            // edge (a left-handed Product Hub reel):
                            // that one bounded window is the reel's,
                            // the rest of the edge stays the sidebar's.
                            SpatialEdgeActivationStrip(
                                width: 22, side: .left,
                                window: app.navigation.spatial.edgeNotchWindow,
                                gesture: { openDrag(width: fullWidth) })
                                .ignoresSafeArea(edges: .leading)
                        }
                    }

                FullBodyPanel(edge: .leading, isOpen: presented, progress: $progress,
                              containerHeight: fullHeight, containerWidth: fullWidth,
                              topInset: insets.top, bottomInset: insets.bottom,
                              reduceTransparency: reduceTransparency,
                              identifier: "shell.sidebar.panel",
                              close: { close(haptic: true) },
                              consumeReleaseVelocity: {
                                  let velocity = releaseVelocity
                                  releaseVelocity = 0
                                  return velocity
                              },
                              isSummonTracking: summonTracking,
                              onDragEngagedChange: { engaged in
                                  // The chrome freeze the old card drag held:
                                  // feed geometry writers stay frozen for the
                                  // drag and its settle, or they feed back
                                  // into layout (the swipe-freeze regression).
                                  ShellChromeFreeze.isSidebarDragging = engaged
                                  if !engaged { ShellChromeFreeze.holdForSettle() }
                              }) {
                    // Full body, one readable column: the frost is the whole
                    // screen at every size, the list itself stops growing
                    // past a comfortable measure on iPad instead of
                    // stretching rows across it. No card around it either way.
                    ShellSidebarView(width: min(fullWidth, 560), onSelect: open,
                                     onClose: { close(haptic: true) })
                        // No hand-carried notch inset: the panel content
                        // lives in the system safe area (one inset source),
                        // so landscape is already clear of the notch.
                        .frame(maxWidth: 560, maxHeight: .infinity, alignment: .topLeading)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// The left-edge summon: progress tracks the finger continuously over the
    /// panels' interaction distance, and the release settles by the same
    /// flick-or-distance rule as Modules and Search — a short fast swipe
    /// opens it, a long slow one let go gently can still fall back.
    private func openDrag(width: CGFloat) -> some Gesture {
        let distance = FullBodyPanelMath.interactionDistance(container: width)
        return DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { value in
                // Reduce Motion never tracks a partial panel: the swipe
                // opens like a tap on release, below (the Modules rule).
                guard !reduceMotion, !summonRejected, value.startLocation.x < 30,
                      !app.navigation.sidebarPresented else { return }
                if !summonTracking {
                    // One decision per finger, taken once: rightward and
                    // horizontal, or this edge drag is not the sidebar's
                    // at all -- rejected is latched, never re-tested.
                    guard value.translation.width > 0,
                          abs(value.translation.width) > abs(value.translation.height) * 1.2
                    else {
                        summonRejected = true
                        return
                    }
                    summonTracking = true
                    ShellChromeFreeze.isSidebarDragging = true
                }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    // Anchored at the gesture's minimum distance, so the
                    // frosting starts from nothing under the finger.
                    progress = FullBodyPanelMath.clamped((value.translation.width - 8) / distance)
                }
            }
            .onEnded { value in
                ShellChromeFreeze.isSidebarDragging = false
                ShellChromeFreeze.holdForSettle()
                let tracked = summonTracking
                summonTracking = false
                summonRejected = false
                guard !app.navigation.sidebarPresented else { return }
                if reduceMotion {
                    guard value.startLocation.x < 30, value.translation.width > 24,
                          abs(value.translation.width) > abs(value.translation.height) * 1.2,
                          !app.navigation.selectedStackHasPushedViews else { return }
                    app.navigation.presentSidebar()
                    HapticEngine.shared.play(.contextOpen)
                    return
                }
                let velocity = value.velocity.width
                let opens = tracked && !app.navigation.selectedStackHasPushedViews
                    && FullBodyPanelMath.settlesOpen(progress: progress, velocity: velocity,
                                                     edge: .leading, startingOpen: false)
                if opens {
                    // The panel animates the rest at the finger's speed.
                    releaseVelocity = velocity
                    app.navigation.presentSidebar()
                    HapticEngine.shared.play(.contextOpen)
                } else if progress > 0 {
                    // Let go short, or the stack pushed under the finger:
                    // settle closed, never park a half-frosted panel.
                    withAnimation(SpatialSheetMetrics.panelSettle(
                        progressVelocity: FullBodyPanelMath.progressVelocity(
                            velocity: velocity, distance: distance, edge: .leading),
                        progress: progress, target: 0)) {
                        progress = 0
                    }
                }
            }
    }

    /// State only (plus its haptic): the panel owns the animation, so the
    /// close button, Escape, a route change and a drag all move alike.
    private func close(haptic: Bool) {
        ShellChromeFreeze.holdForSettle()
        app.navigation.dismissSidebar()
        if haptic { HapticEngine.shared.play(.navigation) }
    }

    private func open(_ route: AppRoute, requiresSignIn: Bool) {
        close(haptic: false)
        if requiresSignIn, !app.auth.isSignedIn {
            app.navigation.requestAuthentication(returningTo: route)
        } else {
            app.navigation.open(route)
        }
        HapticEngine.shared.play(.navigation)
    }
}

/// One sidebar row: monochrome glyph + title (+ optional badge).
struct ShellSidebarItem: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let route: AppRoute
    let requiresSignIn: Bool
    var badge: Int = 0
    /// Extra words matched by the inline search (never shown).
    var keywords: String = ""
}

/// The sidebar's recent searches: local only, newest first, newline
/// separated, never synced (find 262A). Deliberately no in-memory cache and
/// no AppStorage copy: every read goes to UserDefaults, so once the
/// account-change purge removes the key, a sidebar still mounted for its
/// closing fade -- or reopened inside that window -- can neither show the
/// departing identity's terms nor write them back when the next search is
/// remembered. The view keeps only a version counter to re-render on its
/// own writes, the same shape as the Discover idle list.
enum ShellSidebarRecentSearches {
    static let key = "shell.sidebar.recentSearches"
    static let limit = 6

    static func load(defaults: UserDefaults = .standard) -> [String] {
        (defaults.string(forKey: key) ?? "")
            .split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    /// Remember one search that led somewhere. Under two characters is not
    /// a search worth keeping; an exact repeat in any case moves to the
    /// front instead of duplicating. Returns whether anything was stored.
    @discardableResult
    static func record(_ raw: String, defaults: UserDefaults = .standard) -> Bool {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else { return false }
        var list = load(defaults: defaults)
            .filter { $0.caseInsensitiveCompare(query) != .orderedSame }
        list.insert(query, at: 0)
        store(list, defaults: defaults)
        return true
    }

    static func remove(_ term: String, defaults: UserDefaults = .standard) {
        store(load(defaults: defaults).filter { $0 != term }, defaults: defaults)
    }

    static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }

    private static func store(_ terms: [String], defaults: UserDefaults) {
        let capped = Array(terms.prefix(limit))
        if capped.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(capped.joined(separator: "\n"), forKey: key)
        }
    }
}

/// The sidebar's list, floating on the panel's frosting exactly like
/// Modules and Search (2026-12-11): one plain surface of clean rows — an
/// icon in a fixed column, a name, a real badge when there is one — under
/// quiet section titles. No card, no glass pill on the selected row, no
/// chips, no staggered entrance of its own (the panel's fade and de-blur is
/// the entrance). Contents unchanged: wordmark and search (filters
/// destinations inline), primary rows, Library, Tools, recents, Pinned and
/// Recents chats from data the messaging store already holds (hidden when
/// empty, never invented), a collapsed Developer group in debug builds,
/// then the footer: your identity, settings and New post. Plain fills only
/// (no nested blur), so the edge drag stays at display rate.
struct ShellSidebarView: View {
    var width: CGFloat = 320
    var onSelect: (AppRoute, Bool) -> Void
    var onClose: () -> Void = {}
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("shell.sidebar.developerExpanded") private var developerExpanded = false
    @State private var query = ""
    /// Bumped on this view's own recent-search writes only; the terms
    /// themselves are read from UserDefaults on every render, never cached
    /// here (find 262A, see ShellSidebarRecentSearches).
    @State private var recentSearchesVersion = 0
    @State private var searching = false
    @FocusState private var searchFocused: Bool
    /// Scales with Dynamic Type; 50 pt at the default size, the panels' row
    /// height (PanelNavRow) — the old 40 pt card rows were cramped targets.
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 50
    @ScaledMetric(relativeTo: .title) private var wordmarkScaled: CGFloat = 26
    private var wordmarkHeight: CGFloat { min(wordmarkScaled, 34) }

    private let rowInset = ModulaSpacing.sm
    private static let recentLimit = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.top, ModulaSpacing.sm)
                // Anchored chrome (find 33): one fixed header geometry at
                // every state -- searching or not, greeting or not -- so
                // the wordmark, search and close controls never jump or
                // collide, and only the list below moves.
                .frame(minHeight: 56, alignment: .top)
            if searching {
                searchField
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.top, ModulaSpacing.xs)
                    .transition(.opacity)
            }

            let chats = chatLists
            ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    if isFiltering {
                        searchResults(chats: chats)
                    } else if searching, !recentSearches.isEmpty {
                        recentSearchSection
                        section(nil) { ForEach(primaryItems) { row($0) } }
                    } else {
                        section(nil) { ForEach(primaryItems) { row($0) } }
                        section("Library") { ForEach(libraryItems) { row($0) } }
                        section("Tools") { ForEach(toolItems) { row($0) } }
                        let modules = recentModuleItems
                        if !modules.isEmpty {
                            section("Recent modules") { ForEach(modules) { row($0) } }
                        }
                        let destinations = recentDestinationItems
                        if !destinations.isEmpty {
                            section("Recent") { ForEach(destinations) { row($0) } }
                        }
                        if !chats.pinned.isEmpty {
                            section("Pinned") { ForEach(chats.pinned) { chatRow($0) } }
                        }
                        // "Pinned workspaces" has no screen or backend yet: hidden instead of a dead row.
                        if !chats.recent.isEmpty {
                            section("Recents") { ForEach(chats.recent) { chatRow($0) } }
                        }
                        developerGroup
                    }
                }
                // Rows carry their own inset, so their pressed and selected
                // fills breathe around the icon while the icon column still
                // lines up with the header and footer at the content inset.
                .padding(.horizontal, ModulaLayout.contentInset - rowInset)
                .padding(.top, ModulaSpacing.xs)
                .padding(.bottom, ModulaSpacing.lg)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
            // A little progressive blur top and bottom (Andrei,
            // 2026-12-13): the panel's own exact-theme frost, not the
            // untintable system soft edge, so rows dissolve under the
            // fixed header and footer instead of hard-clipping -- the
            // Builder row was cut in half behind the footer. Each fade
            // shows only while content is hidden beyond its edge, so
            // the first and last rows rest fully readable and nothing
            // about the layout or insets moves.
            .fullBodyPanelEdgeFades()

            footer
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.bottom, ModulaSpacing.sm)
                .padding(.top, ModulaSpacing.xs)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: searching)
        .onChange(of: app.navigation.sidebarPresented) { _, presented in
            if !presented { endSearch() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shell.sidebar")
        .accessibilityLabel("Sidebar")
    }

    // MARK: Header

    private var mascotName: String? { MolibooResidentCenter.shared.state.companion?.personalName }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: ModulaSpacing.xs) {
            VStack(alignment: .leading, spacing: 1) {
                // Same brand wordmark asset as the Home top bar (follows the wordmark setting).
                Group {
                    switch app.appearance.brandWordmark {
                    case .modula: ModulaWordmark(height: wordmarkHeight)
                    case .moliboos: MoliboosWordmark(height: wordmarkHeight)
                    }
                }
                .frame(maxWidth: max(width - 176, 80), alignment: .leading)
                .padding(.vertical, ModulaSpacing.xxs)
                .accessibilityAddTraits(.isHeader)
                if let mascotName, app.auth.isSignedIn {
                    Text("\(greeting) from \(mascotName)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityIdentifier("shell.sidebar.moliboo")
                }
            }
            Spacer(minLength: 0)
            Button {
                if searching { endSearch() } else { searching = true; searchFocused = true }
                HapticEngine.shared.play(.selection)
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 40, height: 40)
                    // Same rule as the close button beside it: interactive
                    // glass balloons on press and can swallow the tap.
                    .modulaGlass(in: Circle(), interactive: false, specular: true)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(searching ? "Close search" : "Search sidebar")
            .accessibilityIdentifier("shell.sidebar.search")
            // Full body means no dim strip to tap: the way out by tap is a
            // real button (a leftward drag and Escape do the same).
            ModulaCloseButton(title: "Close sidebar", identifier: "shell.sidebar.close") { onClose() }
        }
    }

    private var searchField: some View {
        HStack(spacing: ModulaSpacing.xs) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search destinations", text: $query)
                .font(.body)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($searchFocused)
                .onSubmit {
                    rememberQuery()
                    if let first = filteredItems.first { onSelect(first.route, first.requiresSignIn) }
                }
                .accessibilityIdentifier("shell.sidebar.search.field")
            ModulaClearFieldButton(isVisible: !query.isEmpty) { query = "" }
        }
        .padding(.horizontal, ModulaSpacing.sm)
        .frame(minHeight: 40)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: true)
    }

    private func endSearch() {
        query = ""
        searchFocused = false
        searching = false
    }

    // MARK: Destinations

    private var primaryItems: [ShellSidebarItem] {
        var items: [ShellSidebarItem] = [
            .init(id: "home", title: "Home", symbol: "house", route: app.navigation.root(for: .home),
                  requiresSignIn: false,
                  badge: app.stories.trayGroups.reduce(0) { $0 + ((!$1.isOwn && $1.hasStories && $1.ring == .unseen) ? 1 : 0) },
                  keywords: "feed posts timeline stories"),
            .init(id: "messages", title: "Messages", symbol: "bubble.left.and.bubble.right",
                  route: .messages(.inbox), requiresSignIn: true, badge: app.messaging.accountUnreadCount ?? 0,
                  keywords: "chat dm inbox"),
            .init(id: "notifications", title: "Alerts", symbol: "bell",
                  route: .activity(.all), requiresSignIn: true, badge: app.activity.state(for: .all).unreadCount ?? 0,
                  keywords: "notifications alerts activity history"),
            .init(id: "reels", title: "Reels", symbol: "play.rectangle.on.rectangle",
                  route: .reels(.feed), requiresSignIn: false, keywords: "videos clips watch"),
            .init(id: "story", title: "New story", symbol: "circle.dashed.inset.filled",
                  route: .stories(.create), requiresSignIn: true, keywords: "stories camera add"),
        ]
        if GubicFeature.enabled() {
            items.append(.init(id: "games", title: "GUBIC", symbol: "gamecontroller", route: .productHub(.gubic), requiresSignIn: false, keywords: "games"))
        }
        // Always in the primary list, and named for the place it opens:
        // "Moliboos" did not tell anyone this was Moliboo World.
        items.append(.init(id: "moliboos", title: MolibooWorldEntry.title, symbol: "pawprint", route: MolibooWorldEntry.route, requiresSignIn: false, keywords: "moliboo world mascot pet companion care studio stickers home"))
        // Premium is developer-only and off in Release. The upsell row appears
        // only when the surface is enabled and the account is not already paid.
        if PremiumFeatureFlags.premiumEnabled(), !PremiumEntitlementStore.shared.plan.isPaid {
            items.append(.init(id: "premium", title: "Premium", symbol: "sun.horizon", route: .settings(.premium(.root)), requiresSignIn: false))
        }
        return items
    }

    private var libraryItems: [ShellSidebarItem] {
        var items = ShellSidebarDestination.libraryDestinations()
            .map { ShellSidebarItem(id: $0.id, title: $0.title, symbol: $0.symbol, route: $0.route,
                                    requiresSignIn: $0.requiresSignIn,
                                    // Unpublished posts/stories on this device, so drafts aren't forgotten.
                                    badge: $0 == .drafts ? app.drafts.posts.count + app.drafts.stories.count : 0,
                                    keywords: $0.subtitle ?? "") }
        // Synced saved messages (messaging features 4); hidden until the server offers them.
        if app.messaging.capabilities.features4.savedMessages {
            items.append(.init(id: "messages.saved", title: "Saved messages", symbol: "bookmark.square",
                               route: .messages(.saved), requiresSignIn: true, keywords: "saved messages bookmarks chat"))
        }
        #if DEBUG
        items.append(.init(id: "nodus", title: "Nodus", symbol: "brain", route: .settings(.developer(.nodus)),
                           requiresSignIn: false, keywords: "intelligence ai assistant"))
        items.append(.init(id: "developer", title: "Builder", symbol: "hammer", route: .developer(.studio),
                           requiresSignIn: false, keywords: "module studio create build"))
        #endif
        return items
    }

    /// Shortcuts into personal tools. Links only: their interfaces never render in the sidebar.
    private var toolItems: [ShellSidebarItem] {
        var items: [ShellSidebarItem] = [
            .init(id: "vault", title: "Vault Notes", symbol: "lock.doc",
                  route: .module("digital.modula.vault-notes", localPath: nil), requiresSignIn: true, keywords: "vault notes"),
            .init(id: "board", title: "Board", symbol: "square.grid.2x2",
                  route: .board, requiresSignIn: false, keywords: "widgets console clock dashboard"),
            .init(id: "connect", title: "Modula Connect", symbol: "antenna.radiowaves.left.and.right",
                  route: .module(ConnectPreview.moduleID, localPath: nil), requiresSignIn: true, keywords: "connect phone number sim uk"),
        ]
        return items
    }

    /// Modules opened on this iPhone (Product Hub recents), installed ones only.
    private var recentModuleItems: [ShellSidebarItem] {
        guard app.auth.isSignedIn else { return [] }
        let installed = app.catalogue.installedIDs
        return ProductHubRecents.load()
            .filter { installed.contains($0) && $0 != "digital.modula.vault-notes" }
            .compactMap { id in app.catalogue.product(id) }
            .prefix(4)
            .map { product in
                ShellSidebarItem(id: "module.\(product.moduleId)", title: product.name, symbol: "shippingbox",
                                 route: .module(product.moduleId, localPath: nil), requiresSignIn: true,
                                 keywords: product.publisherName)
            }
    }

    /// Destinations visited recently (on-device), excluding what the rows above already show.
    private var recentDestinationItems: [ShellSidebarItem] {
        let shown: Set<String> = ["/saved", "/collections", "/drafts", "/messages/inbox", "/settings"]
        var seen = Set<String>()
        var items: [ShellSidebarItem] = []
        for route in SpatialRecents.load() {
            let path = RouteSerializer.serialize(route)
            guard !shown.contains(path), seen.insert(path).inserted else { continue }
            if case .module = route { continue } // listed under Recent modules
            guard let label = SpatialRecents.label(for: route) else { continue }
            items.append(ShellSidebarItem(id: "recent.\(path)", title: label.title, symbol: label.symbol,
                                          route: route, requiresSignIn: false, keywords: "recent"))
            if items.count == 4 { break }
        }
        return items
    }

    /// Debug-build tools, collapsed by default.
    private var developerItems: [ShellSidebarItem] {
        #if DEBUG
        [
            .init(id: "components", title: "Component Catalog", symbol: "square.grid.3x3", route: .developer(.components), requiresSignIn: false),
            .init(id: "diagnostics", title: "Diagnostics & Labs", symbol: "stethoscope", route: .settings(.developer(.root)), requiresSignIn: false),
        ]
        #else
        []
        #endif
    }

    /// Reachable from the footer gear and the identity menu; listed here so search finds them.
    private var manageItems: [ShellSidebarItem] {
        ShellSidebarDestination.allCases
            .filter { $0.section == .manage }
            .map { ShellSidebarItem(id: $0.id, title: $0.title, symbol: $0.symbol, route: $0.route,
                                    requiresSignIn: $0.requiresSignIn, keywords: $0.subtitle ?? "") }
    }

    // MARK: Chats (real, already-loaded data only)

    /// One pass over the loaded conversations per render (only while the sidebar is on screen).
    private var chatLists: (pinned: [Conversation], recent: [Conversation]) {
        guard app.auth.isSignedIn else { return ([], []) }
        let live = app.messaging.conversations.filter { !$0.isArchived }
        guard !live.isEmpty else { return ([], []) }
        let pinnedIDs = app.messaging.pinnedIDs
        let byID = Dictionary(live.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let pinned = pinnedIDs.compactMap { byID[$0] }
        let pinnedSet = Set(pinnedIDs)
        let recent = MessagingOrdering.conversationsNewestFirst(live.filter { !pinnedSet.contains($0.id) })
        return (pinned, Array(recent.prefix(Self.recentLimit)))
    }

    private func chatTitle(_ chat: Conversation) -> String {
        let nick = app.messaging.nicknames[chat.id] ?? ""
        return nick.isEmpty ? chat.title : nick
    }

    // MARK: Search

    private var recentSearches: [String] {
        _ = recentSearchesVersion
        return ShellSidebarRecentSearches.load()
    }

    private func rememberQuery() {
        if ShellSidebarRecentSearches.record(trimmedQuery) { recentSearchesVersion += 1 }
    }

    private var recentSearchSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: ModulaSpacing.xs) {
                PanelSectionTitle(title: "Recent searches")
                Button("Clear") {
                    ShellSidebarRecentSearches.clear()
                    recentSearchesVersion += 1
                }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("shell.sidebar.recent.clear")
            }
            .padding(.horizontal, rowInset)
            ForEach(recentSearches, id: \.self) { term in
                Button { query = term } label: {
                    rowLabel(symbol: "clock.arrow.circlepath", title: term)
                }
                .buttonStyle(.panelRow)
                .accessibilityLabel("Search \(term)")
                .contextMenu {
                    Button("Remove", systemImage: "xmark", role: .destructive) {
                        ShellSidebarRecentSearches.remove(term)
                        recentSearchesVersion += 1
                    }
                }
            }
        }
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isFiltering: Bool { searching && !trimmedQuery.isEmpty }

    private var filteredItems: [ShellSidebarItem] {
        let q = trimmedQuery
        guard !q.isEmpty else { return [] }
        return (primaryItems + libraryItems + toolItems + recentModuleItems + manageItems + developerItems).filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.keywords.localizedCaseInsensitiveContains(q)
        }
    }

    private func filteredChats(_ chats: (pinned: [Conversation], recent: [Conversation])) -> [Conversation] {
        let q = trimmedQuery
        guard !q.isEmpty else { return [] }
        let shown = chats.pinned + chats.recent
        return shown.filter { chatTitle($0).localizedCaseInsensitiveContains(q) || ($0.handleLabel?.localizedCaseInsensitiveContains(q) ?? false) }
    }

    @ViewBuilder
    private func searchResults(chats lists: (pinned: [Conversation], recent: [Conversation])) -> some View {
        let items = filteredItems
        let chats = filteredChats(lists)
        if !items.isEmpty {
            section("Destinations") { ForEach(items) { row($0).simultaneousGesture(TapGesture().onEnded { rememberQuery() }) } }
        }
        if !chats.isEmpty {
            section("Chats") { ForEach(chats) { chatRow($0).simultaneousGesture(TapGesture().onEnded { rememberQuery() }) } }
        }
        section(items.isEmpty && chats.isEmpty ? "No matches" : nil) {
            Button {
                onClose()
                PresentationCoordinator.present(.commandCenter, in: app.navigation)
                HapticEngine.shared.play(.selection)
            } label: {
                rowLabel(symbol: "magnifyingglass", title: "Search all of Modula")
            }
            .buttonStyle(.panelRow)
            .accessibilityHint("Opens search and commands")
            .accessibilityIdentifier("shell.sidebar.search.all")
        }
    }

    // MARK: Building blocks

    private func section<Rows: View>(_ title: String?, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                PanelSectionTitle(title: title)
                    .padding(.horizontal, rowInset)
            }
            rows()
        }
        // No entrance of its own: the sections used to slide in one by one
        // over the card, and over a panel that is already fading and
        // sharpening as one surface that read as the list reassembling.
    }

    private func rowLabel(symbol: String, title: String, badge: Int = 0, selected: Bool = false) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: selected ? .semibold : .regular))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.primary)
                .frame(width: 28)
                .accessibilityHidden(true)
            Text(title)
                .font(selected ? .body.weight(.semibold) : .body)
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if badge > 0 {
                Text(badge > 99 ? "99+" : "\(badge)")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(app.appearance.liveAccent, in: Capsule())
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, rowInset)
        .frame(minHeight: rowHeight)
        .background {
            if selected {
                // Current destination: the quietest possible mark, a plain
                // fill under a semibold name — not a glass pill floating
                // on the frosting.
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
            }
        }
        .contentShape(Rectangle())
    }

    private func row(_ item: ShellSidebarItem) -> some View {
        let selected = item.route == app.navigation.root(for: app.navigation.selectedTab)
        return Button { onSelect(item.route, item.requiresSignIn) } label: {
            rowLabel(symbol: item.symbol, title: item.title, badge: item.badge, selected: selected)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .buttonStyle(.panelRow)
        .accessibilityLabel(item.badge > 0 ? "\(item.title), \(item.badge) unread" : item.title)
        .accessibilityIdentifier("shell.sidebar.\(item.id)")
    }

    /// Plain text row, like a chat-history list: title, then a small unread dot.
    private func chatRow(_ chat: Conversation) -> some View {
        let title = chatTitle(chat)
        return Button { onSelect(.messages(.conversation(chat.id)), true) } label: {
            HStack(spacing: ModulaSpacing.xs) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(chat.isMuted ? .secondary : .primary)
                    .fontWeight(chat.isUnread ? .semibold : .regular)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if chat.isUnread {
                    Text(chat.unreadCount > 99 ? "99+" : "\(chat.unreadCount)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(chat.isMuted ? Color.secondary : Color.white)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 20, minHeight: 20)
                        .background(chat.isMuted ? Color.primary.opacity(0.12) : app.appearance.liveAccent, in: Capsule())
                        .accessibilityLabel("\(chat.unreadCount) unread")
                }
            }
            .padding(.horizontal, rowInset)
            .frame(minHeight: rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.panelRow)
        .accessibilityLabel(chat.isUnread ? "\(title), unread" : title)
        .accessibilityHint("Opens the chat")
        .accessibilityIdentifier("shell.sidebar.chat.\(chat.id)")
    }

    @ViewBuilder
    private var developerGroup: some View {
        let items = developerItems
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { developerExpanded.toggle() }
                } label: {
                    HStack(spacing: ModulaSpacing.xxs) {
                        Text("Developer")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(developerExpanded ? 90 : 0))
                            .accessibilityHidden(true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, rowInset)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Developer tools")
                .accessibilityValue(developerExpanded ? "Expanded" : "Collapsed")
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("shell.sidebar.developer.toggle")
                if developerExpanded {
                    ForEach(items) { row($0) }
                        .transition(.opacity)
                }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: ModulaSpacing.xs))
                             : AnyLayout(HStackLayout(spacing: ModulaSpacing.xs))
        return layout {
            identityRow
            if !stacked { Spacer(minLength: 0) }
            HStack(spacing: ModulaSpacing.xs) {
                settingsButton
                newPostPill
            }
        }
    }

    @ViewBuilder
    private var identityRow: some View {
        if app.auth.isSignedIn {
            let profile = app.profile.ownProfile
            Button { onSelect(.me(.overview), true) } label: {
                HStack(spacing: ModulaSpacing.xs) {
                    ModulaAvatar(initials: profile?.initials ?? "", url: profile?.avatarURL, size: 36, name: profile?.displayName)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(profile?.displayName ?? "Your identity")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            // One line in the footer; shrink before truncating.
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .truncationMode(.tail)
                        if let handle = profile?.handle, !handle.isEmpty, !typeSize.isAccessibilitySize {
                            Text("@\(handle)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Your identity", systemImage: "person.crop.circle") { onSelect(.me(.overview), true) }
                Button("Settings", systemImage: "gearshape") { onSelect(.settings(.root), false) }
                Button("Appearance", systemImage: "circle.lefthalf.filled") { onSelect(.settings(.appearance(.root)), false) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(profile.map { "\($0.displayName), @\($0.handle)" } ?? "Your identity")
            .accessibilityHint("Opens your identity. Touch and hold for settings.")
            .accessibilityIdentifier("shell.sidebar.profile")
        } else {
            Button { onSelect(.auth(.login), false) } label: {
                Label("Sign in", systemImage: "person.crop.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Sign in to sync your library")
            .accessibilityIdentifier("shell.sidebar.sign-in")
        }
    }

    private var settingsButton: some View {
        Button { onSelect(.settings(.root), false) } label: {
            Image(systemName: "gearshape")
                .font(.body.weight(.medium))
                .foregroundStyle(.primary.opacity(0.8))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Appearance", systemImage: "circle.lefthalf.filled") { onSelect(.settings(.appearance(.root)), false) }
        }
        .accessibilityLabel("Settings")
        .accessibilityIdentifier("shell.sidebar.settings")
    }

    private var newPostPill: some View {
        Button {
            onClose()
            if app.auth.isSignedIn {
                app.presentComposer(.post)
            } else {
                app.navigation.requestAuthentication(returningTo: .compose(.post))
            }
            HapticEngine.shared.play(.contextOpen)
        } label: {
            Label("New post", systemImage: "square.and.pencil")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.modulaOnPrimary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, ModulaSpacing.md)
                .frame(height: 40)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modulaPrimaryCTA()
        // Long-press: quick-create straight into a specific composer.
        .contextMenu {
            Button("Text post", systemImage: "text.alignleft") { quickCreate(.post) }
            Button("Photo", systemImage: "photo") { quickCreate(.photo) }
            Button("Video", systemImage: "video") { quickCreate(.video) }
            Button("Poll", systemImage: "chart.bar.xaxis") { quickCreate(.poll) }
            Button("Link", systemImage: "link") { quickCreate(.link) }
            Divider()
            Button("All create options", systemImage: "plus.square.on.square") {
                onClose()
                app.navigation.presented = .createPicker
            }
        }
        .accessibilityHint("Long-press for photo, video, poll or link")
        .accessibilityIdentifier("shell.sidebar.create")
    }

    private func quickCreate(_ route: ComposeRoute) {
        onClose()
        if app.auth.isSignedIn {
            app.presentComposer(route)
        } else {
            app.navigation.requestAuthentication(returningTo: .compose(route))
        }
        HapticEngine.shared.play(.contextOpen)
    }
}

/// The hamburger lives on ONLY in the Settings component catalog (a showcase of the
/// component itself). No tab root shows it anymore: the left-edge swipe is the way
/// into the sidebar, and the tab accessory keeps a VoiceOver "Open sidebar" action.
struct ShellSidebarTrigger: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button("Sidebar", systemImage: "line.3.horizontal") {
            app.navigation.presentSidebar()
            HapticEngine.shared.play(.contextOpen)
        }
        .accessibilityIdentifier("shell.sidebar.trigger")
    }
}

/// Inside a spatial sheet: Close at its root; pushed screens keep the system Back.
/// (This used to also put the sidebar hamburger on tab roots; that branch is gone —
/// the left-edge swipe opens the sidebar now.)
struct SpatialSheetCloseModifier: ViewModifier {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.spatialSheetContext) private var sheet

    func body(content: Content) -> some View {
        content.toolbar {
            if let sheet, sheet.isRoot {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close", systemImage: "xmark") {
                        app.navigation.spatial.close(.profile)
                        HapticEngine.shared.play(.navigation)
                    }
                        .accessibilityLabel("Close profile")
                        .accessibilityIdentifier("spatial.profile.close")
                }
            }
        }
    }
}

extension View {
    func modulaSpatialSheetClose() -> some View {
        modifier(SpatialSheetCloseModifier())
    }

    /// The sidebar: a blurry full-body panel from the left edge, over the unscaled main screen.
    func modulaSidebarContainer() -> some View {
        ShellSidebarContainer { self }
    }
}
