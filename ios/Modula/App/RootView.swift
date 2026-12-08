import SwiftUI

struct RootView: View {
    @State private var visitedTabs: Set<AppTab> = []
    /// Custom navigation › Double-tap "Refresh": bumping a tab's token rebuilds its root screen.
    @State private var tabRefreshTokens: [AppTab: Int] = [:]
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var routeTransitions
    // Device preferences that change the shell itself (re-render on change).
    @AppStorage(ModulaPreferences.Key.labsDebugOverlays) private var debugOverlays = false
    @AppStorage(ModulaPreferences.Key.labsExperimentalChrome) private var experimentalChrome = false
    @AppStorage(ModulaPreferences.Key.focusFilterActive) private var focusFilterActive = false
    @AppStorage(ModulaPreferences.Key.focusHideBadges) private var focusHideBadges = false
    @AppStorage(ModulaPreferences.Key.focusAllowMentions) private var focusAllowMentions = true
    var body: some View {
        @Bindable var navigation = app.navigation
        @Bindable var appearance = app.appearance
        let palette = ModulaPalette.resolve(appearance, scheme: scheme,
            increasedContrast: systemContrast == .increased || appearance.contrastTransparency == .higherContrast)
        let policy = ShellChromePolicy.policy(for: navigation.currentRoute, isTabRoot: navigation.isAtTabRoot)
        let edgeSide = appearance.edgePicker.side
        let clearance = EdgeInteractionSafeArea.contentClearance(
            side: edgeSide,
            pickerVisible: false  // Edge picker removed; contexts live in the swipeable tab accessory.
        )
        shell(navigation: navigation, policy: policy)
        .fontDesign(appearance.fontDesign)
        .environment(\.trailingInteractionInset, clearance.trailing)
        .environment(\.leadingInteractionInset, clearance.leading)
        .environment(\.edgePickerSide, edgeSide)
        .environment(\.shellChromeMetrics, ShellChromeMetrics.resolve(policy: policy))
        // ChatGPT-style push sidebar: the shell becomes a rounded card that slides right.
        .modulaSidebarContainer()
        // Gesture Navigation System: Profile slides in from the right over a dimmed Home.
        .modulaSpatialSurfaces()
        // Pull menu frost covers the entire screen (header, tab bar, Tools bar, edge rail).
        .overlay { ModulaPullOverlayHost() }
        // Liquid Glass post menu: above tabs and chrome so it can blur the whole screen.
        .overlay { PostMenuHost() }
        .overlay { CelebrationHost() }
        // Persistent mini player (video dock): above every screen, below sheets.
        .overlay { ModulaVideoDockHost() }
        .sheet(item: $navigation.presented) { presentation in
            Group {
                ModulaSheet(sizing: presentation.sheetSizing) { PresentationView(presentation: presentation) }
            }
            .modulaSheetStyle()
        }
        .overlay {
            // Morphs from Dynamic Island (or notch/status fallback). Shared by every `flash`.
            // Toasts render in ModulaToastWindow (above sheets); nothing to host here.
            EmptyView()
        }
        .overlay(alignment: .top) {
            if debugOverlays { ModulaDebugOverlay(route: navigation.currentRoute) }
        }
        // Ideas30 #18: offline banner.
        .overlay(alignment: .top) { Lab30OfflineBanner() }
        #if DEBUG
        .modifier(DebugCommentsSheetPresenter())
        #endif
        .modulaConsumesIntentRoutes()
        .background(palette.canvas.ignoresSafeArea())
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            ModulaRuntimePreferences.apply()
        }
        .onAppear {
            ModulaRuntimePreferences.apply()
            app.runtime.markNativeUsable()
            if let delegate = UIApplication.shared.delegate as? ModulaAppDelegate {
                delegate.environment = app
                delegate.consumePendingShortcutIfNeeded()
            }
            // Round 12 launch: quick actions are refreshed by bootstrapLaunch's deferred utility task
            // (and on every return to the foreground); calling it here too put it on the first-frame path.
            #if DEBUG
            openQALaunchTarget()
            #endif
        }
        .task {
            // After the first frames, so Home's feed request goes out first; and the
            // catalogue the boot gate already loaded isn't fetched a second time.
            try? await Task.sleep(for: .milliseconds(700))
            if app.catalogue.accountID == nil {
                app.catalogue.accountID = app.auth.account?.accountId
            }
            // A load already in flight (started by bootstrap) keeps running in
            // the background; don't stall the profile/avatar/Spotlight work
            // behind it — `load()` now awaits the in-flight load.
            if !app.catalogue.loaded && !app.catalogue.loading { await app.catalogue.load() }
            if app.auth.isSignedIn {
                await app.profile.loadIfNeeded(
                    .me,
                    handleHint: app.auth.account?.primaryHandle,
                    accountHandle: app.auth.account?.primaryHandle,
                    catalogue: app.catalogue.products
                )
            }
            await refreshTabAvatar()
            app.refreshQuickActions()
            let installed = app.catalogue.installedIDs.compactMap { id -> (id: String, name: String)? in
                guard let product = app.catalogue.product(id) else { return (id, id) }
                return (id, product.name)
            }
            SpotlightIndexPreparation.refresh(installedModules: installed)
            ModulaSpotlightDestinations.refresh()
        }
        .modulaCommandKeyboard(
            onCommandK: {
                // iPhone hardware-keyboard Cmd-K opens the one Command Center,
                // the same destination as the pull chooser's Command slot.
                PresentationCoordinator.present(.commandCenter, in: app.navigation)
            },
            onCommandN: {
                app.navigation.presented = .createPicker
            },
            onCommandF: {
                app.navigation.open(.search(.root(nil)))
            }
        )
        .onChange(of: scenePhase) { previous, phase in
            if phase == .active {
                if previous == .background { app.runtime.lifecycle("foregrounded") }
                app.runtime.lifecycle("active")
                app.refreshQuickActions()
            } else if phase == .background {
                app.runtime.lifecycle("backgrounded")
                ModulaPlayerPool.shared.releasePrepared()
            } else {
                app.runtime.lifecycle("inactive")
            }
        }
        .onChange(of: app.auth.account?.accountId) { _, _ in
            Task {
                guard app.auth.isSignedIn else { return }
                await app.profile.loadIfNeeded(
                    .me,
                    handleHint: app.auth.account?.primaryHandle,
                    accountHandle: app.auth.account?.primaryHandle,
                    catalogue: app.catalogue.products
                )
                await refreshTabAvatar()
            }
        }
        .onChange(of: app.profile.ownProfile?.avatarURL) { _, _ in
            Task { await refreshTabAvatar() }
        }
        .onChange(of: appearance.contrastTransparency) { _, value in
            if value == .reduceTransparency || systemReduceTransparency { navigation.banner = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in app.runtime.lifecycle("memoryPressure") }
    }

    @ViewBuilder
    private func shell(navigation: NavigationCoordinator, policy: ShellChromePolicy) -> some View {
        if experimentalChrome {
            // Settings → Labs → "Experimental chrome": Modula's own floating bottom
            // chrome instead of the system tab bar, on every iOS version.
            tabs(navigation: navigation, hidesSystemTabBar: true)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if policy.bottomBarVisible {
                        ModulaBottomChrome(route: navigation.currentRoute, showsAccessory: policy.shellAccessoryVisible)
                    }
                }
        } else if #available(iOS 26.1, *) {
            tabs(navigation: navigation, accessoryClearance: policy.shellAccessoryVisible ? ModulaLayout.accessoryClearance : 0)
                .toolbar(policy.bottomBarVisible ? .visible : .hidden, for: .tabBar)
                .tabViewBottomAccessory(isEnabled: policy.shellAccessoryVisible) {
                    ShellAccessorySystemSlot(route: navigation.currentRoute)
                }
                .tabBarMinimizeBehavior(Self.tabBarMinimizes(on: navigation.selectedTab, size: TabBarCustomization.shared.size) ? .onScrollDown : .never)
        } else if #available(iOS 26.0, *) {
            tabs(navigation: navigation, accessoryClearance: policy.shellAccessoryVisible ? ModulaLayout.accessoryClearance : 0)
                .toolbar(policy.bottomBarVisible ? .visible : .hidden, for: .tabBar)
                .tabViewBottomAccessory {
                    if policy.shellAccessoryVisible {
                        ShellAccessorySystemSlot(route: navigation.currentRoute)
                    }
                }
                .tabBarMinimizeBehavior(Self.tabBarMinimizes(on: navigation.selectedTab, size: TabBarCustomization.shared.size) ? .onScrollDown : .never)
        } else {
            tabs(navigation: navigation, hidesSystemTabBar: true)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if policy.bottomBarVisible {
                        ModulaBottomChrome(route: navigation.currentRoute, showsAccessory: policy.shellAccessoryVisible)
                    }
                }
        }
    }

    /// On Activity the minimised bar collapses to a lone bell + red badge bubble (bottom-left),
    /// which read as a stray notifications button. On Discover it collapses to a lone compass
    /// bubble with the Tools pill squeezed in beside it, both floating over the rails —
    /// keep the bar expanded on those tabs so the bottom chrome has one stable shape.
    /// On Home the collapse also moves the bottom chrome mid-scroll, and the page's bottom
    /// soft-edge fade re-anchors with it — the blur "jumps up" over content that should be
    /// fully visible. Home keeps its bar expanded so the fade stays pinned above the tab bar.
    /// Custom navigation › Size: Compact always shrinks on scroll, Regular never does.
    static func tabBarMinimizes(on tab: AppTab, size: TabBarSize) -> Bool {
        switch size {
        case .compact: true
        case .regular: false
        case .automatic: tabBarMinimizes(on: tab)
        }
    }

    static func tabBarMinimizes(on tab: AppTab) -> Bool {
        switch tab {
        case .activity, .discover, .home: false
        default: true
        }
    }

    /// `.toolbar(.hidden, for: .tabBar)` only hides the system bar when applied inside a
    /// tab's content; on the `TabView` itself iOS 26+ ignores it, which drew the system
    /// bar underneath Modula's own floating chrome (duplicate tab bar).
    private func tabs(navigation: NavigationCoordinator, hidesSystemTabBar: Bool = false, accessoryClearance: CGFloat = 0) -> some View {
        @Bindable var navigation = navigation
        // Enhancements-50: re-tapping the selected tab pops to its root, then scrolls to top.
        let reselectable = Binding<AppTab>(
            get: { navigation.selectedTab },
            set: { tab in
                let custom = TabBarCustomization.shared
                if tab == navigation.selectedTab {
                    if navigation.path(for: tab).isEmpty {
                        switch custom.reselect {
                        case .scrollToTop: ModulaTabReselect.post(tab)
                        case .refresh:
                            tabRefreshTokens[tab, default: 0] += 1
                            if custom.haptics { HapticEngine.shared.play(.selection) }
                        case .backToStart, .nothing: break
                        }
                    } else if custom.reselect != .nothing {
                        navigation.binding(for: tab).wrappedValue = []
                        if custom.haptics { HapticEngine.shared.play(.selection) }
                    }
                } else if tab == .profile, navigation.spatialEnabled {
                    // Profile is a sheet from the right over the current tab, not a tab swap.
                    navigation.spatial.openProfile(.me)
                    HapticEngine.shared.play(.contextOpen)
                } else {
                    navigation.selectedTab = tab
                    navigation.spatial.close()
                    if custom.haptics { HapticEngine.shared.play(.selection) }
                }
            }
        )
        return TabView(selection: reselectable) {
            // Speed audit #11: badge counts scanned the activity list once per
            // tab (× 4–5 per body pass). Compute them once, pass them down.
            let activityCount = activityBadge
            let draftsCount = draftsBadge
            let chatsCount = app.messaging.accountUnreadCount ?? 0
            ForEach(navigation.visibleTabs) { tab in
                NavigationStack(path: navigation.binding(for: tab)) {
                    Group {
                        // Lazy tabs: TabView builds every tab's root at launch; Messages,
                        // Activity, Profile… now build on first visit instead.
                        if tab == navigation.selectedTab || visitedTabs.contains(tab) {
                            RouteView(route: navigation.root(for: tab))
                                .environment(\.modulaTabRoot, true)
                                .id(tabRefreshTokens[tab, default: 0])
                        } else {
                            Color.clear
                        }
                    }
                        .navigationDestination(for: AppRoute.self) {
                            RouteView(route: $0)
                                .environment(\.modulaTabRoot, false)
                                // Pushed Settings / Premium pages: no minimised tab bubble (the profile avatar
                                // floated bottom-left over plan cards). Back is the one way out.
                                .modifier(SystemTabBarHidden(hidden: hidesSystemTabBar || Self.hidesTabBar(on: $0)))
                        }
                        .background(EdgeSwipeBackConfigurator().frame(width: 0, height: 0).accessibilityHidden(true))
                        .modifier(SystemTabBarHidden(hidden: hidesSystemTabBar))
                }
                .contentMargins(.bottom, accessoryClearance, for: .scrollContent)
                .environment(\.routeTransitionNamespace, routeTransitions)
                .modulaSoftScrollEdge()
                .tabItem {
                    if tab == .profile {
                        Image(uiImage: app.profile.tabBarAvatar ?? ProfileTabAvatarRenderer.fallback(
                            profile: app.profile.ownProfile,
                            account: app.auth.account,
                            accent: UIColor(app.appearance.liveAccent)
                        ))
                        .renderingMode(.original)
                        Text(tab.title)
                    } else {
                        // Inline (not a helper view) so the system bar reads the Image + Text pair.
                        let selected = navigation.selectedTab == tab
                        let symbol = TabBarCustomization.shared.symbol(for: tab, selected: selected)
                        if let color = TabBarCustomization.shared.tint(for: tab).uiColor {
                            Image(uiImage: TabIconRenderer.image(symbol, color: color, selected: selected))
                                .renderingMode(.original)
                        } else {
                            Image(systemName: symbol)
                                .symbolEffect(.bounce, value: selected)
                                .contentTransition(.symbolEffect(.replace))
                        }
                        if TabBarCustomization.shared.showLabels {
                            Text(tab.title)
                        }
                    }
                }
                .badge(badgeText(for: tab, activity: activityCount, drafts: draftsCount, chats: chatsCount))
                .tag(tab)
            }
        }
        .onChange(of: navigation.selectedTab, initial: true) { _, selected in
            if !visitedTabs.contains(selected) { visitedTabs.insert(selected) }
        }
        // Custom navigation (Settings › Appearance): the bar follows the saved list live.
        .onChange(of: app.appearance.tabBar, initial: true) { _, bar in
            if navigation.visibleTabs != bar { navigation.visibleTabs = bar }
        }
        // Profile left the tab bar: keep a direct VoiceOver route to it (also: right-edge swipe, sidebar).
        .accessibilityAction(named: Text("Open Profile")) {
            navigation.select(.profile)
        }
        .overlay {
            TabBarIconMotionApplicator(
                selectedTab: navigation.selectedTab,
                reduceMotion: reduceMotion
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Pushed destinations hide the system tab bar exactly when the shell policy says
    /// the route has no bottom bar. The `.toolbar(... for: .tabBar)` in shell() is
    /// ignored on iOS 26+ when applied to the TabView itself, so this is the operative
    /// hiding path for pushed routes — and a hardcoded list here drifts from the
    /// policy (that drift is why a running module still showed the tab bar even
    /// though `.module` declares `bottomBarVisible: false`). Tab roots are untouched
    /// (this modifier only wraps pushed destinations); per-view toolbar modifiers
    /// (Reels, Messages, Post, ...) still apply inside it.
    private static func hidesTabBar(on route: AppRoute) -> Bool {
        // Pushed destinations are never tab roots.
        !ShellChromePolicy.policy(for: route, isTabRoot: false).bottomBarVisible
    }

    /// Badge per Custom navigation › Badges (count / dot / off).
    /// Counts are computed once per body pass by the caller (speed audit #11),
    /// not re-scanned for every tab.
    private func badgeText(for tab: AppTab, activity: Int, drafts: Int, chats: Int) -> Text? {
        let count = Self.badgeCount(for: tab, activity: activity, drafts: drafts, chats: chats)
        guard count > 0 else { return nil }
        switch TabBarCustomization.shared.badgeStyle {
        case .count: return Text(count > 99 ? "99+" : "\(count)")
        case .dot: return Text(" ")
        case .off: return nil
        }
    }

    static func badgeCount(for tab: AppTab, activity: Int, drafts: Int, chats: Int) -> Int {
        switch tab {
        case .activity: activity
        case .drafts: drafts
        case .messages: chats
        default: 0
        }
    }

    /// Unsent drafts (posts + stories), shown on the Drafts tab when it's in the bar.
    private var draftsBadge: Int { app.drafts.posts.count + app.drafts.stories.count }

    /// Unread Activity, quietened by an iOS Focus filter per Settings → Focus.
    /// Speed audit #11: was two full scans of the event list (unread, then
    /// mentions) plus two `state(for:)` lookups per call — now one pass.
    private var activityBadge: Int {
        _ = (focusFilterActive, focusHideBadges, focusAllowMentions)
        let state = app.activity.state(for: .all)
        let events = state.events
        var unread = 0
        var mentions = 0
        for event in events where !event.isRead {
            unread += 1
            if event.kind.isMention { mentions += 1 }
        }
        if let cached = state.unreadCount { unread = cached }
        return ModulaFocusState.activityBadge(unread: unread, unreadMentions: mentions)
    }

    #if DEBUG
    /// QA only (stripped from Release): `--uitest-open settings|sidebar|<route>`
    /// opens a screen after launch so simulator screenshots need no taps.
    private func openQALaunchTarget() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--uitest-open"), arguments.indices.contains(index + 1) else { return }
        let target = arguments[index + 1]
        let navigation = app.navigation
        if MessagingDebugFixture.isEnabled, app.messaging.conversations.isEmpty {
            app.messaging.installDebugInbox(MessagingDebugFixture.inbox())
            for id in ["fx-crew", "fx-sophia"] where !app.messaging.isPinned(id) { app.messaging.togglePin(id) }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            switch target {
            case "sidebar": navigation.presentSidebar()
            case "settings": navigation.open(.settings(.root))
            case "inbox": navigation.open(.messages(.inbox))
            case "activity": navigation.open(.activity(.all))
            case "reels": navigation.open(.reels(.feed))
            case "home": break
            case "comments": navigation.push(.post("fx-post", .comments))
            case "chat": navigation.open(.messages(.inbox)); try? await Task.sleep(for: .milliseconds(500)); navigation.push(.messages(.conversation("fx-sophia")))
            default: if let route = RouteRegistry.parse(target) { navigation.open(route) }
            }
        }
    }
    #endif

    private func refreshTabAvatar() async {
        await app.profile.refreshTabBarAvatar(
            account: app.auth.account,
            accent: UIColor(app.appearance.liveAccent)
        )
    }
}

struct RouteView: View {
    @Environment(AppEnvironment.self) private var app
    let route: AppRoute
    /// Card the user tapped to get here (Activity / Discover / Product Hub), captured once.
    @State private var heroID: String?

    init(route: AppRoute) {
        self.route = route
        _heroID = State(initialValue: ModulaHeroMorph.consume(route))
    }

    var body: some View {
        destination
            .modulaSoftScrollEdge()
            .modifier(ModulaHeroDestinationModifier(heroID: heroID))
    }

    @ViewBuilder
    private var destination: some View {
        switch route {
        case .boot: BootSplashView()
        case .auth(let route): AuthRouteView(route: route)
        case .home(let feedID): HomeView(feedID: feedID)
        case .discover: DiscoverScreen()
        case .search(let route): SearchScreen(route: route)
        case .hashtag(let tag): HashtagTimelineView(tag: tag)
        case .topicFeed(let slug): TopicFeedView(slug: slug)
        case .post(let id, let section): PostDetailView(postID: id, section: section)
        case .compose(let route): CreationStudioView(route: route)
        case .activity(let mode): ActivityScreen(mode: mode)
        case .notification: DevelopmentRouteView(title: "Notification", symbol: "bell")
        case .profile(let id, let section): ProfileView(userID: id, section: section)
        case .me(let section): ProfileView(userID: nil, section: section)
        case .productHub(.module(let id, let section)): ModuleDetailV2View(moduleID: id, section: section)
        case .productHub(.publisher(let id)): PublisherView(publisherID: id)
        case .productHub(.gubic): GubicRouteView()
        case .productHub(.category("games")) where GubicFeature.enabled(): GubicHubView(client: app.client)
        case .productHub(let route): ProductHubView(route: route)
        case .module(let id, let localPath): ModuleHost(moduleID: id, initialLocalPath: localPath)
        case .settings(let route): SettingsDestinationHost(route: route)
        case .messages(let route): MessagesRootView(route: route)
        case .stories(let route): StoriesRouteView(route: route)
        case .reels(let route): ReelsRouteView(route: route)
        case .teams: DevelopmentRouteView(title: "Teams", symbol: "person.3")
        case .developer(.components):
            #if DEBUG
            ComponentCatalogView()
            #else
            DevelopmentRouteView(title: "Components", symbol: "square.grid.3x3")
            #endif
        case .developer(.studio): DeveloperStudioView()
        case .developer(.callScreens): CallScreensGallery()
        case .developer(let route): DevelopmentRouteView(title: route.rawValue.capitalized, symbol: "hammer")
        case .command:
            CommandCenterView(context: .global)
        case .saved(let section):
            SavedView(section: {
                switch section {
                case .root: .root
                case .posts: .posts
                case .modules: .modules
                case .links: .links
                }
            }())
        case .collections(.root):
            CollectionsView()
        case .collections(.collection(let id)):
            CollectionDetailView(collectionID: id)
        case .drafts:
            DraftsView()
        case .board:
            BoardView()
        case .creatorStudio:
            CreatorStudioView()
        case .feeds(.list):
            FeedsScreen()
        case .feeds(.feed(let id)):
            FeedDetailView(feedID: id)
        case .starterPack(.list):
            StarterPacksScreen()
        case .starterPack(.detail(let id)):
            StarterPackDetailView(packID: id)
        case .starterPack(.create):
            StarterPackCreateView { pack in
                app.navigation.push(.starterPack(.detail(pack.id)))
            }
        case .audioRooms(let route):
            AudioRoomsRouteView(route: route)
        case .community(let route):
            CommunityRootView(route: route)
        case .channel(let route):
            ChannelRouteView(route: route)
        }
    }
}

struct PresentationView: View {
    let presentation: AppPresentation
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        destination.modulaSoftScrollEdge()
    }

    @ViewBuilder
    private var destination: some View {
        switch presentation {
        case .composer(let route): CreationStudioView(route: route)
        case .share(let route):
            // Straight to the system share sheet (was a lone "Share" button in an empty sheet).
            // No detents/chrome here: the outer ModulaSheet owns them (shared-sheet step 3).
            ModulaActivityShareView(items: [shareURL(for: route)]) { app.navigation.presented = nil }
                .ignoresSafeArea()
                .accessibilityIdentifier("share.sheet")
        case .filters: DevelopmentRouteView(title: "Filters", symbol: "line.3.horizontal.decrease.circle", fillsHeight: false)
        case .modulePermissions: DevelopmentRouteView(title: "Module Permissions", symbol: "hand.raised", fillsHeight: false)
        case .appearancePicker(let route): AppearanceSettingsView(focus: route)
        case .activitySummary: ActivitySummarySheet()
        case .activityFilter: ActivityFilterSheet()
        case .discoverFilter: DiscoverFilterSheet()
        case .homeSummary: HomeSummarySheet()
        case .homeFeedTools: HomeFeedToolsSheet()
        case .homeFeeds: HomeFeedsSheet()
        case .installedModules: InstalledModulesPanel()
        case .commandCenter: CommandCenterView(context: commandContext)
        case .intelligenceChat: IntelligenceChatView()
        case .intelligenceMissions: IntelligenceMissionsView()
        case .createPicker: CreateActionPicker()
        case .universalShare(let payload): ModulaShareSheet(payload: payload)
        case .collectionPicker(let postID): CollectionPicker(postID: postID)
        case .communityNoteComposer(let postID): CommunityNoteComposerView(postID: postID)
        case .draftRestore: DraftRestorePrompt(
            onContinue: {
                // Resume the restorable draft for real: CreationStudioStore.start()
                // picks up pendingResumeID and loads that draft into the composer.
                if let latest = app.drafts.latestPostDraft(), latest.hasContent {
                    app.drafts.pendingResumeID = latest.id
                    app.navigation.presented = .composer(.post)
                } else {
                    app.navigation.presented = nil
                }
            },
            onStartNew: {
                // Discard the actual restorable draft (not a fixed default id),
                // then open a fresh composer.
                if let latest = app.drafts.latestPostDraft() {
                    app.drafts.discardPost(id: latest.id)
                }
                app.navigation.presented = .composer(.post)
            }
        )
        }
    }

    private var commandContext: CommandContext {
        switch app.navigation.currentRoute {
        case .home: .home
        case .discover, .search, .hashtag, .topicFeed: .discover
        case .productHub, .module: .modules
        case .activity: .activity
        case .profile, .me, .saved, .collections, .drafts: .profile
        case .settings: .settings
        case .messages: .messages
        default: .global
        }
    }

    private func shareURL(for route: AppRoute) -> URL {
        ModulaShareLink.url(for: route)
    }
}

struct DevelopmentRouteView: View {
    var title: String; var symbol: String
    /// False when the view is a sheet: the empty state hugs its content so the
    /// sheet can measure it (true keeps the centred full-height state for pushed pages).
    var fillsHeight = true
    var body: some View {
        ModulaEmptyState(title: title, message: "This destination isn’t part of the current product surface.", symbol: symbol, fillsHeight: fillsHeight)
            .modulaSoftScrollEdge()
            .navigationTitle(title)
    }
}
/// Hides the system tab bar for a tab's content when Modula draws its own bottom chrome.
/// Leaves per-route visibility (`.toolbar(... for: .tabBar)` in Reels, Messages, Post) alone
/// when Modula is using the system bar.
private struct SystemTabBarHidden: ViewModifier {
    let hidden: Bool

    func body(content: Content) -> some View {
        if hidden {
            content.toolbar(.hidden, for: .tabBar)
        } else {
            content
        }
    }
}

extension AppPresentation {
    /// One sizing per central presentation (shared-sheet step 3). The rule:
    /// content that fits is measured (`.content` / `.card`); scrollable lists
    /// open at half and pull up (`.form`); destinations you work in stay full
    /// (`.full`). Greedy content (a `ScrollView` / `List`) cannot be measured —
    /// `ModulaSheet` ignores it and falls back to half — so greedy sheets use
    /// `.form`, never `.content`.
    var sheetSizing: ModulaSheetSizing {
        switch self {
        // Measured: a short prompt (~180 pt) and two empty states that hug
        // their content (fillsHeight: false above).
        case .draftRestore: .card
        case .filters, .modulePermissions: .content()
        // Scrollable lists and option sheets: open at half, pull to full.
        // (`.installedModules` is the step-2 panel: a greedy ScrollView, so
        // `.content()` would fall back to half with no large option — `.form`
        // is the honest sizing for a launcher whose content runs 200–2000 pt.)
        case .share, .universalShare,
             .homeFeeds, .homeFeedTools, .homeSummary, .discoverFilter,
             .activitySummary, .activityFilter,
             .installedModules, .commandCenter, .collectionPicker, .createPicker,
             .communityNoteComposer: .form
        // Destinations: full editors, chat, and long settings pages.
        // Exhaustive on purpose (no `default:`): a future case must get an
        // explicit sizing instead of silently falling back to `.full`.
        case .composer, .appearancePicker, .intelligenceChat, .intelligenceMissions: .full
        }
    }
}

/// UIActivityViewController for SwiftUI presentations.
struct ModulaActivityShareView: UIViewControllerRepresentable {
    let items: [Any]
    var onDismiss: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onDismiss() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}


/// True for a tab's root screen (not a pushed page). Screens that normally hide the tab bar
/// (Messages) keep it when they are a Custom navigation tab root.
private struct ModulaTabRootKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var modulaTabRoot: Bool {
        get { self[ModulaTabRootKey.self] }
        set { self[ModulaTabRootKey.self] = newValue }
    }
}
