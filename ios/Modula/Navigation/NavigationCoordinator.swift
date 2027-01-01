import Observation
import SwiftUI

@MainActor @Observable
final class NavigationCoordinator {
    var selectedTab: AppTab = .home
    /// Tabs currently in the bottom bar (Settings › Appearance › Custom navigation), synced by RootView.
    var visibleTabs: [AppTab] = AppTab.defaultBar {
        didSet {
            ShellTabBarLayout.visible = visibleTabs
            if !visibleTabs.contains(selectedTab) { selectedTab = .home }
        }
    }
    private(set) var roots: [AppTab: AppRoute] = Dictionary(uniqueKeysWithValues: AppTab.allCases.map { ($0, $0.defaultRoute) })
    private(set) var paths: [AppTab: [AppRoute]] = Dictionary(uniqueKeysWithValues: AppTab.allCases.map { ($0, []) })
    /// The one central sheet (RootView's `.sheet(item:)`). Never swap it
    /// non-nil to non-nil and never push under it: `present(_:)` and
    /// `openWhenPresentationClears(_:)` queue the destination, clear this,
    /// and RootView's `onDismiss` runs it exactly once, after the old
    /// sheet has actually gone.
    var presented: AppPresentation?
    private enum PendingPresentationTransition {
        case presentation(AppPresentation)
        case route(AppRoute)
    }
    @ObservationIgnored private var pendingPresentationTransition: PendingPresentationTransition?
    /// True from the central sheet content's `onAppear` to its
    /// `onDismiss`: the one proof a sheet actually committed and a
    /// dismissal callback is coming. `presented` alone cannot say that
    /// (set and cleared in one turn, SwiftUI only ever commits nil), and
    /// queueing against the model alone armed a pending transition no
    /// `onDismiss` would ever run, swallowing every later request.
    @ObservationIgnored private var presentationSheetOnScreen = false
    /// The route the spatial Search panel must show. The layer used to be
    /// payload-free, so every query/section hand-off opened blank Search.
    private(set) var spatialSearchRoute: SearchRoute = .root(nil)
    /// Bumped per Search request so the panel rebuilds from the requested
    /// route even when the same query is asked for twice (the screen seeds
    /// its query/scope state in init).
    private(set) var spatialSearchRequest = 0
    /// Where the open composer was launched from. `.reels` = Reels → Create: the composer posts
    /// publicly (GET /v1/reels lists public posts with a ready video) and routes back to Reels.
    var composeOrigin: ComposeOrigin?
    /// The downloaded panel up as a full-body panel, if any. Panels are
    /// never sheets, pushes or the immersive module host (doctrine,
    /// 2026-12-06/13): RootView slides this up over the shell and close
    /// takes it down first.
    var downloadedPanelID: String?
    var banner: ModulaBanner?
    /// Gesture Navigation System: the one owner of Sidebar / Profile sheet / Modules Dock.
    let spatial = SpatialNavigationCoordinator()
    /// Tests pin this; otherwise follows `SpatialNavigationFeature` (on by default; dev toggle turns it off).
    @ObservationIgnored var spatialEnabledOverride: Bool?
    /// Who "my identity" is right now, injected by AppEnvironment from
    /// the acting-as store: the acting identity while acting, the
    /// primary otherwise. Nil only in tests that never inject it.
    @ObservationIgnored var currentIdentityTarget: (@MainActor () -> SpatialProfileTarget)?
    var identityPanelTarget: SpatialProfileTarget { currentIdentityTarget?() ?? .me }
    var spatialEnabled: Bool { spatialEnabledOverride ?? SpatialNavigationFeature.enabled() }
    /// Leading global sidebar. Not a sixth tab and not Edge Picker. Backed by `spatial`, so
    /// opening it closes the profile sheet or dock (one primary sheet at a time).
    var sidebarPresented: Bool {
        get { spatial.isSidebarOpen }
        set {
            if newValue { spatial.openSidebar() } else { spatial.close(.sidebar) }
        }
    }

    init() {
        spatial.onTransition = { old, new in
            let was = old == .sidebar
            let isOpen = new == .sidebar
            guard was != isOpen else { return }
            // Button / programmatic open+close take the same freeze-through-settle path as the swipe,
            // so feed geometry writers never feed back into layout while the card animates.
            ShellChromeFreeze.sidebarPresented = isOpen
            ShellChromeFreeze.holdForSettle()
        }
    }
    /// Route to restore after a successful authentication challenge.
    private(set) var pendingReturnRoute: AppRoute?
    /// Settings control to scroll to and briefly emphasize after search.
    var settingsFocusAnchor: String?
    /// Tracks whether Home's inline composer prompt (with its own + button) is currently
    /// visible on screen so the floating tab-bar + never duplicates it.
    var isHomeInlineComposerVisible = true
    /// Scroll-driven X-style bar collapse: shrinks the tab capsule to a leading
    /// circle with the selected icon while keeping the detached identity button on the right.
    var isTabBarCollapsed = false
    var currentRoute: AppRoute { paths[selectedTab]?.last ?? roots[selectedTab] ?? selectedTab.defaultRoute }
    var currentPath: String { RouteSerializer.serialize(currentRoute) }

    func root(for tab: AppTab) -> AppRoute { roots[tab] ?? tab.defaultRoute }
    func path(for tab: AppTab) -> [AppRoute] { paths[tab] ?? [] }
    func binding(for tab: AppTab) -> Binding<[AppRoute]> {
        Binding(get: { self.paths[tab] ?? [] }, set: { self.paths[tab] = $0 })
    }
    /// Swipe up on the bottom bar / accessory, the Home banner, or the VoiceOver action.
    /// Spatial on: the Modules Dock, full-body (closes any other layer). Off: the classic sheet.
    func openModulesDock() {
        if spatialEnabled {
            spatial.openDock()
        } else {
            PresentationCoordinator.present(.installedModules, in: self)
        }
    }

    /// Which visible tab a route opens in: a custom tab that owns it (Saved, Messages…), else its
    /// classic tab when that tab is in the bar. Nil = push on the current tab (e.g. Profile
    /// routes now that Profile isn't a tab).
    func hostTab(for route: AppRoute) -> AppTab? {
        // Stay put when the current tab is the route's classic home (Discover's inline search
        // must not jump to a custom Search tab mid-query).
        if let tab = route.tab, tab == selectedTab, visibleTabs.contains(tab) { return tab }
        if let owner = visibleTabs.first(where: { $0.hosts(route) }) { return owner }
        if let tab = route.tab, visibleTabs.contains(tab) { return tab }
        return nil
    }

    func select(_ tab: AppTab) {
        // Accessories is a pseudo-tab (tab-bar DESIGN §1.2a): its tap opens
        // the Modules Dock; it never becomes the selected tab.
        if tab == .accessories {
            if spatialEnabled { spatial.openDock() } else { present(.installedModules) }
            return
        }
        // Profile is a sheet from the right, not a tab root swap, when spatial navigation is on.
        if tab == .profile, spatialEnabled {
            spatial.openProfile(identityPanelTarget)
            return
        }
        // Not in the bar (Custom navigation): show its screen on the current tab instead.
        guard visibleTabs.contains(tab) else {
            spatial.close()
            appendDeduplicatingSearch(tab.defaultRoute)
            return
        }
        selectedTab = tab
        // Tapping a bottom tab is direct navigation: whatever layer was up goes away.
        spatial.close()
    }

    /// Short visible + VoiceOver confirmation (e.g. "Link copied").
    /// Uses the shell island-banner slot so features never build ad-hoc toasts.
    func flash(_ message: String, symbol: String = "checkmark.circle") {
        ModulaToastCenter.shared.show(message, symbol: symbol)
    }

    /// Toast with an action button (Undo / View); held longer.
    func flash(_ message: String, symbol: String, tone: ModulaToastTone? = nil, actionTitle: String, action: @escaping @MainActor () -> Void) {
        ModulaToastCenter.shared.show(message, symbol: symbol, tone: tone, actionTitle: actionTitle, action: action)
    }

    func presentSidebar() { sidebarPresented = true }
    /// Present now when no sheet is up; otherwise dismiss the sheet that
    /// is up and present this from its `onDismiss`. Swapping the sheet
    /// item in place (Create picker -> composer) left SwiftUI to guess
    /// whether the old sheet, the new content or the caller's `dismiss()`
    /// won, and the composer flickered or never opened. A request made
    /// while a dismissal is already in flight replaces the queued one,
    /// so a stale destination can never fire. Callers must not also call
    /// `dismiss()`: this transition owns the dismissal.
    func present(_ presentation: AppPresentation) {
        requestPresentationTransition(.presentation(presentation))
    }

    /// Open now when no sheet is up; otherwise dismiss the sheet and open
    /// the route from its `onDismiss`, never underneath a still-presented
    /// or still-dismissing sheet (the doubled In-Mail ghost). Newer
    /// replaces older, exactly as `present(_:)`.
    func openWhenPresentationClears(_ route: AppRoute) {
        requestPresentationTransition(.route(route))
    }

    /// The one state machine behind both requests. A transition queues
    /// only against a sheet that actually appeared, because only that
    /// sheet guarantees an `onDismiss` to run it:
    /// - sheet on screen, item up: queue and clear the item, even when a
    ///   transition was already pending and a newer direct assignment
    ///   put another sheet up over it (the pending-first return never
    ///   dismissed that sheet, so the request fired late by surprise or
    ///   was dropped);
    /// - sheet on screen, item nil: a dismissal is in flight, so queue
    ///   (newer replaces older) and let its `onDismiss` deliver;
    /// - no sheet on screen: nothing is coming to dismiss, whether the
    ///   item is model-only (present then present again in one turn) or
    ///   nil, so any pending value is stranded and the destination is
    ///   delivered in place now instead of being swallowed.
    private func requestPresentationTransition(_ transition: PendingPresentationTransition) {
        guard presentationSheetOnScreen else {
            pendingPresentationTransition = nil
            deliver(transition)
            return
        }
        if case .presentation(let presentation) = transition, presented == presentation {
            // Already up: it wins over anything queued behind it.
            pendingPresentationTransition = nil
            return
        }
        pendingPresentationTransition = transition
        presented = nil
    }

    private func deliver(_ transition: PendingPresentationTransition) {
        switch transition {
        case .presentation(let presentation): presented = presentation
        case .route(let route):
            presented = nil
            open(route)
        }
    }

    /// RootView's central sheet content `onAppear`. Tests call this to
    /// say the sheet committed; without it a sheet is model-only.
    func presentationDidAppear() {
        presentationSheetOnScreen = true
    }

    /// RootView's central sheet `onDismiss`, the one place a queued
    /// transition runs. A manual dismissal queues nothing, so it fires
    /// nothing. Tests call this directly: no sheet exists there.
    func presentationDidDismiss() {
        presentationSheetOnScreen = false
        guard let pending = pendingPresentationTransition else { return }
        pendingPresentationTransition = nil
        // A newer direct assignment already put a sheet up; it wins over
        // the queued destination rather than being swapped out from
        // under the person. Its own onAppear re-arms the sheet state.
        guard presented == nil else { return }
        deliver(pending)
    }

    /// Takes a pushed Command Centre (the `.command` route, not the
    /// sheet) off the selected stack before a route it chose opens, so
    /// the destination replaces it in one deterministic path. Calling
    /// `dismiss()` after opening instead popped the destination just
    /// opened, or desynced from the path binding. A no-op when Command
    /// Centre is not the pushed top, so no other screen can be removed.
    func removePushedCommandRoute() {
        guard paths[selectedTab]?.last == .command else { return }
        paths[selectedTab]?.removeLast()
    }

    /// Drops a queued transition without running it (lock, sign-out, a
    /// full-body panel taking the screen): the dismissal in flight must
    /// not deliver a destination into the state that replaced it.
    func cancelPendingPresentationTransition() {
        pendingPresentationTransition = nil
    }
    func dismissSidebar() { sidebarPresented = false }
    func open(path: String) -> Bool {
        guard let route = RouteParser.parse(path) else { return false }
        open(route); return true
    }
    func open(_ route: AppRoute) {
        SpatialRecents.note(route)
        if routeSpatially(route) { return }
        // Edit Profile is a task on top of wherever you are, never a tab root swap.
        switch route {
        case .me(.edit), .profile(_, .edit):
            push(route)
            return
        default:
            break
        }
        if let tab = hostTab(for: route) {
            // A tab switch lands on another stack; the tapped card isn't there to morph from.
            if tab != selectedTab { ModulaHeroMorph.disarm() }
            selectedTab = tab
            // An explicit root open must arrive: changing the root under a
            // pushed stack left the pushed screen on display, so a feed,
            // Hub collection or Activity mode chosen by tap or deep link
            // was recorded but never shown. Detail routes below keep
            // their exact stack and Back; tab reselect is RootView's,
            // including the person's own reselect setting.
            if isContextRoot(route) { roots[tab] = route; paths[tab] = []; return }
            // Opening a custom tab's own root (e.g. Saved) shows that
            // root, not whatever was pushed over it earlier.
            if route == root(for: tab) { paths[tab] = []; return }
        }
        // A story viewer left on the stack (closed visually but never popped) made the next
        // destination — e.g. Saved from the sidebar — flash the Story Viewer first. Drop
        // stale story routes before pushing anything that isn't itself a story.
        if !Self.isStoryViewer(route), var path = paths[selectedTab] {
            while let last = path.last, Self.isStoryViewer(last) { path.removeLast() }
            paths[selectedTab] = path
        }
        appendDeduplicatingSearch(route)
    }

    private static func isStoryViewer(_ route: AppRoute) -> Bool {
        if case .stories(.story) = route { return true }
        return false
    }
    /// Search over Search replaces the top instead of stacking: two Search screens meant
    /// closing one revealed the other ("search opens again").
    private func appendDeduplicatingSearch(_ route: AppRoute) {
        if case .search = route, var path = paths[selectedTab], case .search? = path.last {
            path[path.count - 1] = route
            paths[selectedTab] = path
            return
        }
        // Never stack the same screen twice in a row (double-tapped rows, a row tapped while its
        // screen is mid-push). Identical adjacent values in a NavigationStack path made Back
        // appear dead: it popped to an identical copy, and SwiftUI could desync the stack.
        if paths[selectedTab]?.last == route { return }
        paths[selectedTab, default: []].append(route)
    }
    /// True while the selected tab has pushed screens; the sidebar edge swipe yields to Back.
    var selectedStackHasPushedViews: Bool { !(paths[selectedTab] ?? []).isEmpty }
    /// Routes requested by a running module. Detail destinations (profile,
    /// post) are pushed on the current stack so Back returns to the module
    /// instead of replacing another tab's root (which also tore the module
    /// down). Top-level destinations keep the regular `open` behaviour.
    func openFromModule(_ route: AppRoute) {
        switch route {
        case .profile, .post: push(route)
        default: open(route)
        }
    }

    func replaceContext(with route: AppRoute) {
        guard let tab = hostTab(for: route) else { return }
        selectedTab = tab
        roots[tab] = route
        // Same arrival rule as `open`: a replaced context is the screen
        // shown, never a new root hidden under the old pushed stack.
        // `replaceContextOrTop` still replaces a same-family pushed top
        // first, so an in-place mode switch does not pop.
        paths[tab] = []
    }
    /// Context-rail selection: swap the tab root when at a context root; otherwise replace the pushed top so Profile/Home mode changes do not hijack another tab.
    func replaceContextOrTop(with route: AppRoute) {
        if var path = paths[selectedTab], !path.isEmpty, let current = path.last, Self.sameContextFamily(current, route) {
            path[path.count - 1] = route
            paths[selectedTab] = path
            return
        }
        if let current = roots[selectedTab], paths[selectedTab]?.isEmpty != false, Self.sameContextFamily(current, route) {
            roots[selectedTab] = route
            return
        }
        replaceContext(with: route)
    }
    private static func sameContextFamily(_ a: AppRoute, _ b: AppRoute) -> Bool {
        switch (a, b) {
        case (.home, .home), (.activity, .activity), (.me, .me): true
        case (.profile(let lhs, _), .profile(let rhs, _)): lhs == rhs
        default: false
        }
    }
    /// True when the selected tab has no pushed destinations (root context only).
    var isAtTabRoot: Bool { paths[selectedTab]?.isEmpty != false }
    /// Replace the top of the current stack (used by Search scope/query updates) without pushing.
    func replaceTop(with route: AppRoute) {
        if let tab = hostTab(for: route) { selectedTab = tab }
        if var path = paths[selectedTab], !path.isEmpty {
            path[path.count - 1] = route
            paths[selectedTab] = path
            return
        }
        open(route)
    }
    /// Push onto the selected tab without stealing another tab’s root. Discover/Search use this for profile, post, and module detail so Back restores the current scope.
    func push(_ route: AppRoute) {
        // Pushes stay pushes (Discover / Search / modules keep their Back); only while the
        // identity sheet is open do they land inside the sheet's own stack.
        if spatialEnabled, spatial.isProfileOpen {
            if Self.staysInProfileSheet(route) {
                spatial.pushInSheet(route)
                return
            }
            spatial.close()
        } else if spatial.isSidebarOpen || spatial.isDockOpen || spatial.isSearchOpen {
            // Nothing pushes underneath a full-body layer. Search had
            // this guard; the sidebar and Modules panel are the same
            // shape, and the sidebar exists with spatial off too. Panel
            // rows close themselves first today -- this is the guard for
            // every other caller (deep links, intents, module routes).
            spatial.close()
        }
        appendDeduplicatingSearch(route)
    }
    /// Opens an installed downloaded panel full-body. Any layer or sheet
    /// that was up (the Modules dock it was chosen from) goes away first,
    /// so nothing stands behind the panel.
    func openDownloadedPanel(_ id: String) {
        spatial.close()
        cancelPendingPresentationTransition()
        presented = nil
        downloadedPanelID = id
    }

    func close() {
        if downloadedPanelID != nil { downloadedPanelID = nil; return }
        // Topmost first, the shape `SpatialNavigationCoordinator.back()`
        // already had: closing while a layer is up closes that layer
        // (or pops inside it), never a screen the person cannot see.
        // A presented system sheet is not this function's to dismiss;
        // callers that own one already clear it.
        if spatial.isSearchOpen { spatial.closeSearch(); return }
        if spatial.isProfileOpen {
            if !spatial.sheetPath.isEmpty { spatial.sheetPath.removeLast() } else { spatial.close() }
            return
        }
        if spatial.isSidebarOpen || spatial.isDockOpen { spatial.close(); return }
        if !paths[selectedTab, default: []].isEmpty { paths[selectedTab]?.removeLast() }
    }

    /// Spatial routing. Returns true when the route was handled by a layer:
    /// - profile routes open the right-hand sheet (nothing else up);
    /// - while the profile sheet is open, detail routes push inside it (own back stack) and
    ///   full-screen / root destinations close it first and continue normally;
    /// - search routes open the top-anchored overlay over the current route (never a
    ///   push, never a tab switch — closing it reveals exactly the screen underneath);
    /// - any other open layer (sidebar, dock, search) closes before navigating.
    private func routeSpatially(_ route: AppRoute) -> Bool {
        guard spatialEnabled else {
            // The sidebar exists either way: classic routing must not
            // change the screen behind its frost and leave it standing.
            spatial.close(.sidebar)
            return false
        }
        if spatial.isProfileOpen {
            if Self.staysInProfileSheet(route) {
                spatial.pushInSheet(route)
                return true
            }
            spatial.close()
            // Fall through: the destination opens after the sheet closes.
        }
        if let target = SpatialProfileTarget.from(route) {
            spatial.openProfile(target)
            return true
        }
        if case .search(let searchRoute) = route {
            // Nothing opens over a system sheet (the search icon is inert while one
            // is up — intended, same as the dock, not a bug).
            guard presented == nil else { return true }
            // The layer is not a pushed RouteView, so a hero morph armed by
            // Discover's field has no destination to morph into — disarm it; the
            // island morph is the entrance now.
            ModulaHeroMorph.disarm()
            spatialSearchRoute = searchRoute
            spatialSearchRequest &+= 1
            spatial.openSearch()
            return true
        }
        // One `activeSheet`, so one close covers whichever of sidebar,
        // Modules or Search remains -- the contract above, which the
        // sidebar used to escape because its own rows closed it first.
        spatial.close()
        return false
    }

    /// Detail screens that make sense inside the profile sheet. Tab roots, modules, composer,
    /// auth, stories and reels are full-screen experiences and close the sheet instead.
    static func staysInProfileSheet(_ route: AppRoute) -> Bool {
        switch route {
        case .profile, .me, .post, .saved, .collections, .drafts, .messages, .settings:
            true
        case .productHub(.module), .productHub(.publisher):
            true
        default:
            false
        }
    }
    func home() { spatial.close(); selectedTab = .home; paths[.home] = []; roots[.home] = .home("following") }

    /// Sign-out / account switch: drop EVERY tab's navigation state, not just Home's.
    /// `home()` only clears the home tab, so a pushed chat (with its live 4 s poll loop)
    /// or profile on another tab stayed mounted under the next account. Also closes
    /// spatial layers (sidebar / profile sheet / dock), any presented sheet, and the
    /// pending auth-return route. Called from the shared `hadAccount` branch of `auth.onAccountChange` in AppEnvironment, so every exit route gets it.
    func resetAllForSignOut() {
        // Before presented clears, or onDismiss would deliver the departing
        // account's queued route for the next one.
        cancelPendingPresentationTransition()
        // Sign-out can replace RootView mid-dismissal, so the sheet
        // onDismiss that normally clears this is not guaranteed to
        // fire. Clear it here, or the next account inherits a sheet
        // supposedly on screen with presented nil and every present
        // queues for a dismissal that is never coming. (Lock and the
        // downloaded panel keep RootView mounted, so
        // cancelPendingPresentationTransition itself must not clear it.)
        presentationSheetOnScreen = false
        spatialSearchRoute = .root(nil)
        spatialSearchRequest &+= 1
        spatial.close()
        sidebarPresented = false
        presented = nil
        pendingReturnRoute = nil
        composeOrigin = nil
        selectedTab = .home
        paths = Dictionary(uniqueKeysWithValues: AppTab.allCases.map { ($0, [AppRoute]()) })
        roots = Dictionary(uniqueKeysWithValues: AppTab.allCases.map { ($0, $0.defaultRoute) })
        roots[.home] = .home("following")
    }

    /// Authenticated destinations call this instead of opening login ad-hoc.
    func requestAuthentication(returningTo route: AppRoute) {
        pendingReturnRoute = route
        // Visible, not pushed under the sheet that asked (a composer or
        // command sheet needing sign-in dismisses first).
        openWhenPresentationClears(.auth(.login))
    }

    func completeAuthenticationReturn() {
        // Pop auth screens from the current stack, then open the intended destination.
        while let last = paths[selectedTab]?.last, case .auth = last {
            paths[selectedTab]?.removeLast()
        }
        if let pending = pendingReturnRoute {
            pendingReturnRoute = nil
            open(pending)
        } else {
            close()
        }
    }

    private func isContextRoot(_ route: AppRoute) -> Bool {
        switch route {
        case .home, .discover, .activity, .profile, .me: true
        case .productHub(.collection), .productHub(.search): true
        default: false
        }
    }
}

enum AppPresentation: Identifiable, Hashable {
    case composer(ComposeRoute), share(AppRoute), appearancePicker(AppearanceSettingsRoute)
    case activitySummary, activityFilter, discoverFilter
    case homeSummary, homeFeedTools, homeFeeds
    case installedModules
    case commandCenter
    case intelligenceChat
    case intelligenceMissions
    case createPicker
    case universalShare(SharePayload)
    case collectionPicker(postID: String)
    case communityNoteComposer(postID: String)
    case postTextSelection(postID: String)
    case postReactions(postID: String)
    case draftRestore
    var id: String { String(describing: self) }
}
struct ModulaBanner: Identifiable, Hashable { let id = UUID(); var message: String; var symbol: String }
@MainActor enum PresentationCoordinator {
    static func present(_ presentation: AppPresentation, in navigation: NavigationCoordinator) { navigation.present(presentation) }
    static func dismiss(in navigation: NavigationCoordinator) {
        navigation.cancelPendingPresentationTransition()
        navigation.presented = nil
    }
}

/// Board edit-mode state, shared between BoardView (which owns the mode)
/// and the shell, which feeds it to `ShellChromePolicy` as an input. The
/// policy remains the single decider of bar visibility (DESIGN §3).
@MainActor @Observable
final class BoardEditState {
    var isEditing = false
}

struct ShellChromePolicy: Equatable {
    enum TopBarStyle: Equatable { case standard, floating, hidden }
    var bottomBarVisible: Bool
    var contextRailVisible: Bool
    var shellAccessoryVisible: Bool
    var topBarStyle: TopBarStyle
    var showsBack: Bool
    var showsClose: Bool
    var immersive: Bool
    var hidesForKeyboard: Bool

    /// Board edit mode (DESIGN §3, Q5 decided): editing the Board
    /// suppresses the bar for the duration. The edit state arrives as an
    /// input — the policy is still the only place that decides.
    static func policy(for route: AppRoute, isTabRoot: Bool = true, boardEditing: Bool) -> Self {
        var result = policy(for: route, isTabRoot: isTabRoot)
        if boardEditing, route == .board { result.bottomBarVisible = false }
        return result
    }

    static func policy(for route: AppRoute, isTabRoot: Bool = true) -> Self {
        switch route {
        case .module:
            Self(
                bottomBarVisible: false,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .standard,
                showsBack: false,
                showsClose: true,
                immersive: true,
                hidesForKeyboard: true
            )
        case .productHub(.module):
            // A module page is a focused detail page, not a tab root: the tab bar and the
            // floating Tools accessory (Following / For You / Discover / Modules) stay off
            // it, or the accessory floats over the bottom of the page content. The page
            // draws its own floating action bar instead (ModuleDetailV2View).
            Self(
                bottomBarVisible: false,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .floating,
                showsBack: true,
                showsClose: false,
                immersive: false,
                hidesForKeyboard: true
            )
        case .productHub:
            // Every other Product Hub route — featured / collection / category /
            // publisher / search, and Gubic (.productHub(.gubic)) — is a Hub
            // surface, not a Home feed: the Home feed-mode pill floats over
            // their content (Gubic Discover / Library / Create) just as it did
            // over the module detail page. The tab bar stays: these are
            // tab-root-like destinations (see isContextRoot).
            Self(
                bottomBarVisible: true,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .standard,
                showsBack: true,
                showsClose: false,
                immersive: false,
                hidesForKeyboard: true
            )
        case .activity:
            // Activity owns its filters (chip row) and Mark all read (nav bar): no rail, no Tools bar.
            Self(
                bottomBarVisible: true,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .standard,
                showsBack: false,
                showsClose: false,
                immersive: false,
                hidesForKeyboard: true
            )
        case .home:
            Self(
                bottomBarVisible: true,
                contextRailVisible: true,
                shellAccessoryVisible: true,
                topBarStyle: .standard,
                showsBack: false,
                showsClose: false,
                immersive: false,
                hidesForKeyboard: true
            )
        case .profile(_, .edit), .me(.edit):
            // Editing is a focused task: no tab bar, no accessory bubble.
            Self(
                bottomBarVisible: false,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .standard,
                showsBack: false,
                showsClose: false,
                immersive: false,
                hidesForKeyboard: true
            )
        case .profile, .me:
            // Pushed profiles keep the originating tab selected in the bottom bar and hide
            // root-only accessories so chrome does not imply a global Profile switch.
            // Profile sections live in its sticky tab bar: no edge rail, no Tools bar.
            Self(
                bottomBarVisible: true,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .standard,
                showsBack: !isTabRoot,
                showsClose: false,
                immersive: false,
                hidesForKeyboard: true
            )
        case .discover:
            // Discover owns its own chip row (Trending / People / Topics / Posts /
            // Modules): the Home feed-mode pill (Following / For You / Discover /
            // Modules) is not its control, and it floats over Discover's content
            // — over the "People to discover" cards and the rails below them.
            Self(
                bottomBarVisible: true,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .standard,
                showsBack: false,
                showsClose: false,
                immersive: false,
                hidesForKeyboard: true
            )
        case .search:
            Self(
                bottomBarVisible: true,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .standard,
                showsBack: true,
                showsClose: false,
                immersive: false,
                hidesForKeyboard: true
            )
        case .auth, .settings(.account):
            Self(
                bottomBarVisible: false,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .standard,
                showsBack: true,
                showsClose: false,
                immersive: false,
                hidesForKeyboard: true
            )
        case .compose:
            Self(
                bottomBarVisible: false,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .hidden,
                showsBack: false,
                showsClose: false,
                immersive: false,
                hidesForKeyboard: false
            )
        case .settings:
            Self(
                bottomBarVisible: false,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .standard,
                showsBack: true,
                showsClose: false,
                immersive: false,
                hidesForKeyboard: true
            )
        case .post:
            // A focused conversation owns the bottom composer, not global shell chrome.
            Self(
                bottomBarVisible: false,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .standard,
                showsBack: true,
                showsClose: false,
                immersive: false,
                hidesForKeyboard: true
            )
        case .developer(.components):
            // Catalog pages remain in the production shell but use a deliberate
            // inspection presentation without a floating accessory over the sample.
            Self(
                bottomBarVisible: true,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .standard,
                showsBack: true,
                showsClose: false,
                immersive: false,
                hidesForKeyboard: true
            )
        case .messages:
            Self(
                bottomBarVisible: false,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .standard,
                showsBack: true,
                showsClose: false,
                immersive: false,
                hidesForKeyboard: true
            )
        case .stories:
            Self(
                bottomBarVisible: false,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .hidden,
                showsBack: false,
                showsClose: true,
                immersive: true,
                hidesForKeyboard: true
            )
        case .reels:
            Self(
                bottomBarVisible: false,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .hidden,
                showsBack: true,
                showsClose: false,
                immersive: true,
                hidesForKeyboard: true
            )
        case .command:
            Self(
                bottomBarVisible: false,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .standard,
                showsBack: false,
                showsClose: true,
                immersive: false,
                hidesForKeyboard: false
            )
        case .saved, .collections, .drafts, .community, .board:
            Self(
                bottomBarVisible: true,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .standard,
                showsBack: true,
                showsClose: false,
                immersive: false,
                hidesForKeyboard: true
            )
        default:
            // Fail-closed: only `.home` shows the Home feed-mode pill
            // (Following / For You / Discover / Modules). Any route not listed
            // above — boot, notification detail, Teams, the remaining developer
            // screens, and any future route — must not inherit the pill; a route
            // that genuinely needs it opts in with its own explicit case.
            Self(
                bottomBarVisible: true,
                contextRailVisible: false,
                shellAccessoryVisible: false,
                topBarStyle: .standard,
                showsBack: true,
                showsClose: false,
                immersive: false,
                hidesForKeyboard: true
            )
        }
    }
}

/// Bar-local geometry for the floating shell chrome (tab-bar redesign,
/// 2026-12-11). One home for the numbers the view draws AND the height
/// `ShellChromeMetrics` reserves, so layout and scroll clearance cannot
/// drift apart again. Spacing/radius/touch values come from the design
/// contract where one exists; what is left is genuinely bar geometry.
enum ShellTabBarMetrics {
    /// Visible air between the glass and each screen edge.
    static let sideMargin: CGFloat = ModulaSpacing.sm
    /// Real gap between the tab capsule and the identity circle. The glass
    /// container's fusion spacing stays below this, or the two objects
    /// would visually merge back into one.
    static let capsuleGap: CGFloat = 10
    static let glassFusionSpacing: CGFloat = ModulaSpacing.xxs
    /// Gap above the bottom safe-area inset (never touching the home indicator).
    static let bottomOffset: CGFloat = ModulaSpacing.xs
    static let capsuleInternalPadding: CGFloat = 6
    /// Fewer tabs shrink the capsule instead of stretching cells cavernous;
    /// this also caps the bar on iPad instead of running it full width.
    static let maximumCellWidth: CGFloat = 76
    /// The spaces glyph, when it can actually switch: glyph-only, one
    /// minimum touch target, never a labelled sixth tab.
    static let spacesWidth: CGFloat = ModulaLayout.minimumTouch
    static let iconBox: CGFloat = 24
    static let identityImage: CGFloat = 40
    /// Between the resting row and a temporary expansion card.
    static let expansionGap: CGFloat = 10
    static let panelMaximumWidth: CGFloat = 340
    /// The Spaces panel (v2): short switch list, narrower than the
    /// identity panel, anchored to the glyph's leading edge.
    static let spacesPanelMaximumWidth: CGFloat = 320
    // Tab bar v2 accessory bar. The 6 pt gap stays above the 4 pt glass
    // fusion spacing, so the slim capsule and the tab capsule read as two
    // objects with air between them, never one fused slab.
    static let accessoryGap: CGFloat = 6
    /// The labelled context button (Tools / Modules / Quick) at the leading edge.
    static let accessoryContextWidth: CGFloat = 52
    /// The expand chevron's hit area: a full touch target inside the
    /// capsule, around a smaller soft circle. The gap below is never bridged.
    static let accessoryExpandWidth: CGFloat = ModulaLayout.minimumTouch
    /// Inside the 12 pt margins the bar spans a phone; on iPad it stops
    /// here and centres, a floating object rather than a full-width shelf.
    /// (It does not copy the tab capsule's width: a two-tab capsule is
    /// 160 pt, and four labelled actions cannot honestly live in that.)
    static let accessoryMaximumWidth: CGFloat = 560
    // The on-demand tray (2026-12-16): the same capsule, smaller in
    // both axes than the permanent bar, and the liquid handle that
    // summons it. The handle's glass is a small pill; its touch area
    // is a full target, bottom-aligned so the pill sits one accessory
    // gap above the tab capsule and the clear air is above it.
    static let accessoryTrayMaximumWidth: CGFloat = 440
    /// Extra inset the tray keeps inside the chrome margins on a
    /// phone, so it reads as something summoned, not a second shelf.
    static let accessoryTrayInset: CGFloat = 14
    static let accessoryHandleWidth: CGFloat = 52
    static let accessoryHandleHeight: CGFloat = 20
    static let accessoryHandleTouchWidth: CGFloat = 76

    /// 48 pt at default text, 54 pt at the largest non-accessibility size,
    /// 58 pt at accessibility sizes (actions go icon-only there; the
    /// context keeps its name). Same enum the view draws with.
    static func accessoryBarHeight(for size: DynamicTypeSize) -> CGFloat {
        if size.isAccessibilitySize { return 58 }
        switch size {
        case .xLarge: return 50
        case .xxLarge: return 52
        case .xxxLarge: return 54
        default: return 48
        }
    }

    /// The tray is four points shorter than the permanent bar at every
    /// size, floored at a full touch target: smaller, never harder to
    /// hit, and fixed while it is open -- nothing about scrolling can
    /// change it.
    static func accessoryTrayHeight(for size: DynamicTypeSize) -> CGFloat {
        max(ModulaLayout.minimumTouch, accessoryBarHeight(for: size) - 4)
    }

    /// One accessory action cell at a given bar width. Hardest real case,
    /// 375 pt phone and Quick's four actions: (351 - 52 - 44) / 4 = 63.75 pt.
    static func accessoryCellWidth(barWidth: CGFloat, actionCount: Int) -> CGFloat {
        (barWidth - accessoryContextWidth - accessoryExpandWidth) / CGFloat(max(actionCount, 1))
    }

    /// 60 pt at default text, growing with the labels to 68 pt at the
    /// largest non-accessibility size and 76 pt at accessibility sizes.
    /// Targets never shrink to make room for type.
    static func barHeight(for size: DynamicTypeSize) -> CGFloat {
        if size.isAccessibilitySize { return 76 }
        switch size {
        case .xLarge: return 62
        case .xxLarge: return 65
        case .xxxLarge: return 68
        default: return 60
        }
    }

    /// Tab labels: 10 pt at default, scaling to a 13 pt ceiling. Larger
    /// would steal the icon's room and truncate every long name.
    static func labelSize(for size: DynamicTypeSize) -> CGFloat {
        if size.isAccessibilitySize { return 13 }
        switch size {
        case .xLarge: return 11
        case .xxLarge: return 12
        case .xxxLarge: return 13
        default: return 10
        }
    }

    /// The identity circle matches the capsule while that stays a button,
    /// not a plate: at accessibility sizes the row grows past it.
    static func identityDiameter(for size: DynamicTypeSize) -> CGFloat {
        min(barHeight(for: size), 68)
    }

    struct Layout: Equatable, Sendable {
        var capsuleWidth: CGFloat
        var cellWidth: CGFloat
        var identityDiameter: CGFloat
    }

    /// Equal tab cells inside one capsule, identity circle beside it.
    /// `availableWidth` is what remains inside the side margins. The
    /// capsule takes only what its cells need (capped per cell), so a
    /// two-tab bar and an iPad bar stay floating objects, centred as a
    /// group with the identity still one gap away.
    /// Tab capsule + detached trailing identity circle with a clear gap.
    /// The capsule narrows to fit the visible tabs alongside the identity circle.
    static func layout(availableWidth: CGFloat, tabCount: Int, showsSpaces: Bool,
                       dynamicTypeSize: DynamicTypeSize = .large) -> Layout {
        let count = max(tabCount, 1)
        let identity = identityDiameter(for: dynamicTypeSize)
        let fixed = capsuleInternalPadding * 2 + (showsSpaces ? spacesWidth : 0)
        // Wider bar (Andrei, 2026-12-22): the capsule takes the available
        // width up to the clear gap before the identity circle, so four
        // tabs sit with wide even gaps like X instead of a short capsule.
        let allowed = max(availableWidth - capsuleGap - identity, fixed)
        let capsule = allowed
        return Layout(capsuleWidth: capsule,
                      cellWidth: (capsule - fixed) / CGFloat(count),
                      identityDiameter: identity)
    }
}

/// One source of truth for content clearance around persistent shell chrome.
/// RootView applies `scrollBottomContentMargin` as bottom scroll content
/// margins inside each tab stack: scroll views run full-bleed underneath
/// the floating capsules (Andrei, 2026-12-13 -- no opaque background
/// behind the tab bar) and only the END of each scroll is padded, so the
/// last content rests clear of the glass. Padding the TabView itself was
/// tried (309497e4) and clipped content where the chrome begins, leaving
/// the root canvas as a solid slab behind the bar; a `safeAreaInset`
/// outside the TabView does not propagate into the tabs' scroll views.
/// Screens add only the optical clearance, never the bar again.
struct ShellChromeMetrics: Equatable, Sendable {
    let bottomBarHeight: CGFloat
    let accessoryHeight: CGFloat
    /// The acting-as pill, only while it is actually shown above the bar.
    var actingAsPillHeight: CGFloat = 0
    let containerReservesOccupiedRegion: Bool
    let opticalClearance: CGFloat

    /// Tab capsule plus accessory bar. Screens inside the tabs keep reading
    /// this one; it does not grow when the pill appears.
    var occupiedBottomHeight: CGFloat { bottomBarHeight + accessoryHeight }
    /// Everything the resting chrome draws, pill included: what RootView
    /// reserves as scroll content margin, and what anything floating
    /// over the shell (the video tile, the right-edge strip) has to clear.
    var reservedBottomHeight: CGFloat { occupiedBottomHeight + actingAsPillHeight }
    /// The bottom scroll content margin RootView applies inside each tab
    /// stack. Visible chrome reserves its full resting height (pill
    /// included) as empty scroll space only -- the scroll viewport is
    /// never shrunk, so no canvas slab can appear behind the glass.
    /// Hidden chrome (focused route, keyboard) reserves nothing.
    func scrollBottomContentMargin(chromeVisible: Bool) -> CGFloat {
        chromeVisible ? reservedBottomHeight : 0
    }
    var contentBottomInset: CGFloat {
        // RootView reserves the whole occupied region as scroll content
        // margin, so a screen adding the accessory height again would
        // double-count it.
        containerReservesOccupiedRegion ? opticalClearance : occupiedBottomHeight + opticalClearance
    }

    /// The "Acting as <identity>" pill above the bar, with its bottom padding.
    /// In the metrics only while it is shown -- see `actingAsPillVisible`.
    static let actingPillHeight: CGFloat = 28

    /// The pill's caption text scales with Dynamic Type, so its
    /// reservation must too: a fixed 28 pt left the pill drawing over
    /// the content RootView thought it had cleared at large sizes.
    /// One truncated line (the full name stays in the accessibility
    /// label), so these are line-plus-padding heights, not guesses
    /// about how a long name wraps.
    static func actingPillHeight(for size: DynamicTypeSize) -> CGFloat {
        switch size {
        case .xLarge: return 30
        case .xxLarge: return 32
        case .xxxLarge: return 34
        case .accessibility1: return 38
        case .accessibility2: return 42
        case .accessibility3: return 46
        case .accessibility4: return 50
        case .accessibility5: return 56
        default: return actingPillHeight
        }
    }

    /// `accessoryVisible` is the permanent bar the shell drew with —
    /// policy first, then the user's accessory choice inside it.
    /// `accessoryHandleVisible` is the on-demand answer instead: only
    /// the handle is reserved, because the tray itself is temporary
    /// and grows up over the content like every other expansion.
    /// Both default to false so a
    /// surface that does not draw the bar (a spatial sheet, a focused
    /// route) never reserves height for one; the shell always passes it.
    /// `actingAsPillVisible` is the same shape: only the shell knows an
    /// identity is being acted as, and a hidden bar draws no pill either.
    static func resolve(policy: ShellChromePolicy, containerReservesOccupiedRegion: Bool = true,
                        dynamicTypeSize: DynamicTypeSize = .large,
                        accessoryVisible: Bool = false,
                        accessoryHandleVisible: Bool = false,
                        actingAsPillVisible: Bool = false) -> Self {
        Self(
            // The floating capsule + identity circle and the offset they
            // float at, from the same metrics the bar draws with. Dynamic
            // Type grows both together or content hides under the glass.
            bottomBarHeight: policy.bottomBarVisible
                ? ShellTabBarMetrics.barHeight(for: dynamicTypeSize) + ShellTabBarMetrics.bottomOffset
                : 0,
            // Tab bar v2: the visible accessory bar is reserved height,
            // not an overlay — its capsule plus the 6 pt gap to the tab
            // capsule, only where it actually shows. Its expanded panel
            // is temporary and reserves nothing beyond this.
            accessoryHeight: policy.bottomBarVisible && accessoryVisible
                ? ShellTabBarMetrics.accessoryBarHeight(for: dynamicTypeSize)
                    + ShellTabBarMetrics.accessoryGap
                : policy.bottomBarVisible && accessoryHandleVisible
                    ? ModulaLayout.minimumTouch + ShellTabBarMetrics.accessoryGap
                    : 0,
            actingAsPillHeight: policy.bottomBarVisible && actingAsPillVisible
                ? Self.actingPillHeight(for: dynamicTypeSize)
                : 0,
            containerReservesOccupiedRegion: containerReservesOccupiedRegion,
            opticalClearance: policy.bottomBarVisible ? 16 : 8
        )
    }
}

/// Launch context for the composer (not part of the route, never serialised).
enum ComposeOrigin: Hashable, Sendable { case reels }


/// Visible bar order for UIKit introspection helpers (tab bar avatar / icon motion), which run
/// outside SwiftUI's environment. Written by `NavigationCoordinator.visibleTabs`.
@MainActor
enum ShellTabBarLayout {
    static var visible: [AppTab] = AppTab.defaultBar
}
