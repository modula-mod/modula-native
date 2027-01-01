import SwiftUI

struct RootView: View {
    @State private var visitedTabs: Set<AppTab> = []
    /// Custom navigation › Double-tap "Refresh": bumping a tab's token rebuilds its root screen.
    @State private var tabRefreshTokens: [AppTab: Int] = [:]
    /// The expandable tab bar's one state machine (tab-bar DESIGN §1.4),
    /// owned here so policy, navigation and keyboard changes can drive it.
    @State private var expandableBar = ExpandableTabBarStore()
    /// Drives `ShellChromePolicy.hidesForKeyboard`, which nothing consumed before.
    @State private var keyboardVisible = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var routeTransitions
    // Device preferences that change the shell itself (re-render on change).
    @AppStorage(ModulaPreferences.Key.labsDebugOverlays) private var debugOverlays = false
    @AppStorage(ModulaPreferences.Key.focusFilterActive) private var focusFilterActive = false
    @AppStorage(ModulaPreferences.Key.focusHideBadges) private var focusHideBadges = false
    @AppStorage(ModulaPreferences.Key.focusAllowMentions) private var focusAllowMentions = true
    var body: some View {
        @Bindable var navigation = app.navigation
        @Bindable var appearance = app.appearance
        let palette = ModulaPalette.resolve(appearance, scheme: scheme,
            increasedContrast: systemContrast == .increased || appearance.contrastTransparency == .higherContrast)
        let policy = ShellChromePolicy.policy(for: navigation.currentRoute, isTabRoot: navigation.isAtTabRoot, boardEditing: app.boardEdit.isEditing)
        let edgeSide = appearance.edgePicker.side
        let clearance = EdgeInteractionSafeArea.contentClearance(
            side: edgeSide,
            pickerVisible: false  // Edge picker removed; contexts live in the swipeable tab accessory.
        )
        // One metrics value for the tab reservation and for every surface
        // that has to clear the resting chrome -- see where it is injected
        // below. The acting-as pill is in it, not added on by one caller.
        let accessoryExists = accessoryVisible(policy: policy)
        let chromeMetrics = ShellChromeMetrics.resolve(
            policy: policy, dynamicTypeSize: dynamicTypeSize,
            // Only what stands at rest is reserved: the permanent bar
            // in Always show, the small handle in On demand. The tray
            // is temporary and reserves nothing, so summoning it can
            // never move the scroll or its end.
            accessoryVisible: accessoryExists
                && app.appearance.accessoryBar.presentation == .always,
            accessoryHandleVisible: accessoryExists
                && app.appearance.accessoryBar.presentation == .onDemand,
            actingAsPillVisible: app.actingActor.actingIdentityName != nil)
        shell(navigation: navigation, policy: policy, chromeMetrics: chromeMetrics)
        .engagementPauseAlert()
        .fontDesign(appearance.fontDesign)
        .environment(\.trailingInteractionInset, clearance.trailing)
        .environment(\.leadingInteractionInset, clearance.leading)
        .environment(\.edgePickerSide, edgeSide)
        // ChatGPT-style push sidebar: the shell becomes a rounded card that slides right.
        .modulaSidebarContainer()
        // Gesture Navigation System: Profile slides in from the right over a dimmed Home.
        .modulaSpatialSurfaces()
        // A downloaded panel: full-body, sliding up like the Modules
        // panel it was chosen from — never a sheet or a push.
        .overlay {
            ZStack {
                if let panelID = navigation.downloadedPanelID {
                    DownloadedPanelSurface(panelID: panelID)
                        .id(panelID)
                        .transition(.move(edge: .bottom))
                }
            }
            .animation(.snappy(duration: 0.32), value: navigation.downloadedPanelID)
        }
        // Island host: pull seed + chooser and every toast on one surface in
        // this window — no full-screen frost (2026-12-19), no separate toast window.
        .overlay { ModulaIslandHost() }
        // Liquid Glass post menu: above tabs and chrome so it can blur the whole screen.
        .overlay { PostMenuHost() }
        // P16: in-feed Moliboo assistant host (capability load + Ask sheet).
        .overlay { InFeedAssistantHost() }
        .overlay { CelebrationHost() }
        // Persistent mini player (video dock): above every screen, below sheets.
        .overlay { ModulaVideoDockHost() }
        // Find 382: a voice note the person chose to keep recording while
        // browsing, above every screen with its destination named.
        .overlay(alignment: .bottom) { ModulaRecordingLayerHost() }
        // Find 446: a channel voice note kept playing while browsing,
        // compact above the chrome and expanding in place. In-app only;
        // the system island cannot morph into a player.
        .overlay(alignment: .bottom) { ModulaAudioDockHost() }
        // Chrome metrics go HERE, around the sidebar, the spatial surfaces
        // and every overlay above -- not on the shell alone. On the shell
        // alone (until 2026-12-12) the containers and overlays added around
        // it never inherited them and read the zero environment default:
        // the video tile cleared 0 pt and landed squarely on the tab
        // capsule, and the spatial right-edge strip ran down behind the
        // bar (its geometry change is called out in SpatialSurfaces).
        // Before the sheet on purpose: a presented sheet draws no shell
        // chrome, so it must not inherit a bar to clear. The spatial
        // profile sheet still overrides this with its own route's metrics.
        .environment(\.shellChromeMetrics, chromeMetrics)
        .sheet(item: $navigation.presented, onDismiss: { navigation.presentationDidDismiss() }) { presentation in
            Group {
                ModulaSheet(sizing: presentation.sheetSizing) { PresentationView(presentation: presentation) }
            }
            .modulaSheetStyle()
            // The proof this sheet committed: only a sheet that appeared
            // can be queued against, because only it will call onDismiss.
            .onAppear { navigation.presentationDidAppear() }
        }
        .overlay(alignment: .top) {
            if debugOverlays { ModulaDebugOverlay(route: navigation.currentRoute) }
        }
        // Ideas30 #18: offline banner.
        .overlay(alignment: .top) { Lab30OfflineBanner() }
        #if DEBUG
        .modifier(DebugCommentsSheetPresenter())
        #endif
        // Scheduled messages go out wherever the person is in Modula,
        // not only in Chats (find 57 residual). The dispatcher itself
        // refuses while locked, signed out or inactive; its toast is
        // hosted here so a send elsewhere is still confirmed.
        .messagingScheduleDispatcher()
        // Find 241: opt-in, on-device continuous-use break reminder.
        // The host receives this view's scene phase and suppresses
        // itself while locked, signed out, in a call, or under a sheet.
        .overlay { BreakReminderHost(scenePhase: scenePhase) }
        .modulaConsumesIntentRoutes()
        .background(palette.canvas.ignoresSafeArea())
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            ModulaRuntimePreferences.apply()
        }
        .onChange(of: app.actingActor.actingActorId) { _, id in
            // A notification composed under one identity never survives
            // into another (2026-12-16).
            ModulaToastCenter.shared.setIdentityKey(id)
        }
        .onAppear {
            ModulaToastCenter.shared.setIdentityKey(app.actingActor.actingActorId)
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
            refreshSpotlightModules()
            ModulaSpotlightDestinations.refresh()
        }
        .modulaCommandKeyboard(
            onCommandK: {
                // iPhone hardware-keyboard Cmd-K opens the one Command Center,
                // the same destination as the pull chooser's Command slot.
                PresentationCoordinator.present(.commandCenter, in: app.navigation)
            },
            onCommandN: {
                app.navigation.present(.createPicker)
            },
            onCommandF: {
                app.navigation.open(.search(.root(nil)))
            }
        )
        .onChange(of: policy.bottomBarVisible, initial: true) { _, visible in
            // ShellChromePolicy is the bar's only visibility decider.
            expandableBar.applyPolicy(bottomBarVisible: visible)
        }
        .onChange(of: navigation.currentRoute) { _, _ in
            // Expansion never survives a navigation (DESIGN §1.4).
            expandableBar.collapse()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            // The bar never floats over the keyboard (DESIGN §3): collapse any
            // expansion and, where the policy says so, take the whole chrome
            // (Tools row included) off screen instead of letting the bottom
            // safe-area inset ride up on top of the keyboard.
            keyboardVisible = true
            expandableBar.collapse()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        .onChange(of: scenePhase) { previous, phase in
            if phase == .active {
                if previous == .background { app.runtime.lifecycle("foregrounded") }
                app.runtime.lifecycle("active")
                app.refreshQuickActions()
            } else if phase == .background {
                app.runtime.lifecycle("backgrounded")
                // Appearance writes debounce 200 ms; backgrounding must
                // not lose the last choice inside that window.
                app.appearance.flushPendingSave()
                // Find 455: hidden chats relock when Modula leaves the
                // screen, so an unlocked folder never waits open
                // behind the app switcher.
                app.messaging.lockHiddenFolder()
                ModulaPlayerPool.shared.releasePrepared()
            } else {
                app.runtime.lifecycle("inactive")
            }
        }
        .onChange(of: app.auth.account?.accountId) { _, _ in
            // One identity per device: no panel survives an account change.
            app.navigation.downloadedPanelID = nil
            // Nor the previous account's mini video in the adaptive tab.
            AdaptiveTabVideoStore.shared.reset()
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
        .onChange(of: app.catalogue.installedIDs) { _, _ in
            // Find 229: install/uninstall lands in iOS Search in-session,
            // not at the next launch. The helper refuses while signed out,
            // and the account purge invalidates anything in flight.
            refreshSpotlightModules()
        }
        .onChange(of: app.profile.ownProfile?.avatarURL) { _, _ in
            Task { await refreshTabAvatar() }
        }
        .onChange(of: appearance.contrastTransparency) { _, value in
            if value == .reduceTransparency || systemReduceTransparency { navigation.banner = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in app.runtime.lifecycle("memoryPressure") }
    }

    /// The accessory bar's effective visibility (tab bar v2): policy
    /// first — where `ShellChromePolicy` hides the tab bar, the accessory
    /// bar is gone with it, one `chromeVisible`, no second decider — then
    /// the user's choice inside bar-visible routes. The policy's
    /// `shellAccessoryVisible` is Home, the only route whose tools are
    /// verified live.
    private func accessoryVisible(policy: ShellChromePolicy) -> Bool {
        app.appearance.accessoryBar.showsBar(bottomBarVisible: policy.bottomBarVisible,
                                             isHome: policy.shellAccessoryVisible)
    }

    @ViewBuilder
    private func shell(navigation: NavigationCoordinator, policy: ShellChromePolicy, chromeMetrics: ShellChromeMetrics) -> some View {
        // One bar on every path (tab-bar DESIGN §5.2): the expandable bar is
        // Modula's own floating chrome over the system TabView's navigation
        // semantics, on iOS 26 and below alike. The system bar and the old
        // ModulaBottomChrome are retired as bar renderers, so bar behaviour
        // exists exactly once and cannot drift between paths (the F2 lesson).
        let chromeVisible = policy.bottomBarVisible && !(keyboardVisible && policy.hidesForKeyboard)
        // The resting chrome's height as bottom SCROLL content margin
        // inside each tab stack (see tabs below). Zero while the chrome
        // is hidden, so focused screens and the keyboard get the full
        // height and no empty scroll space.
        let chromeClearance = chromeMetrics.scrollBottomContentMargin(chromeVisible: chromeVisible)
        // Hide-on-scroll, Home feed only (Andrei, 2026-12-15): the tab
        // capsule and the accessory chrome above it melt away together
        // while the feed scrolls down and return on scroll up or at
        // the top (`FeedChromeHidePolicy` holds the hysteresis). It
        // is a visual slide over a full-height scroll view, and the
        // reserved bottom content margin above deliberately does NOT
        // shrink with it: a margin that moved mid-scroll would jump
        // the content and could trap the last post, while the constant
        // reservation keeps every post reachable and resting clear.
        // Never hidden while a panel or accessories are open, and
        // never with the acting-as pill or its fallback notice up --
        // the anti-wrong-identity invariant outranks the melt.
        // VoiceOver and Switch Control never hide it at all.
        // Replaced by X-matched scroll collapse (navigation.isTabBarCollapsed) so the
        // collapsed tab button, detached identity button, and floating + stay visible on scroll.
        let feedChromeHidden = false
        ZStack(alignment: .bottom) {
            // The tabs run FULL HEIGHT under the floating chrome
            // (Andrei, 2026-12-13, UI fix no.1: the tab bar "has a
            // opaque background, which it shouldn't"). Padding the
            // TabView itself (309497e4, 2026-12-12) clipped every
            // screen where the chrome begins, so the root canvas
            // background painted a solid full-width slab behind and
            // around the accessory capsule, tab capsule and identity
            // circle in every theme -- no layer in the bar itself was
            // opaque, there was simply no content behind the glass.
            // The established 2026-12-11 design is restored: no bottom
            // blur, clean floating glass, content scrolling sharp and
            // visible underneath and between the capsules (the system
            // soft bottom edge stays suppressed in tabs below), with
            // the chrome height reserved only as scroll content
            // margins so the last content still rests clear of the bar.
            // A safeAreaInset outside the TabView does not propagate
            // into the tabs' scroll views, so the margin is applied
            // inside each stack. Temporary expansions are not in this
            // number: the chrome below is bottom-anchored in the same
            // stack, so a panel grows UP over the content instead of
            // shrinking it. Reduce Transparency / Lighter effects make
            // the capsules themselves solid through the shared glass
            // kit, at identical geometry -- never a full-width slab.
            tabs(navigation: navigation, hidesSystemTabBar: true, chromeClearance: chromeClearance)
            if expandableBar.state == .panel || expandableBar.state == .menu || expandableBar.state == .spaces {
                // Scrim over the content only — the bar is drawn after it
                // in this stack and stays interactive. An outside tap dismisses one
                // step: menu to panel, panel to resting (DESIGN §2.3).
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { expandableBar.dismiss() }
                    .accessibilityLabel(expandableBar.state == .spaces ? "Hide spaces"
                                        : "Dismiss identity panel")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { expandableBar.dismiss() }
            }
            if chromeVisible {
                // Accessories open: a bottom-anchored blurred region in
                // the sidebar/Search material, not full screen and not a
                // card (Andrei, 2026-12-13). Between the tabs and the
                // chrome, so its frost bleeds behind the capsule and
                // the capsule stays present in front of it; its own
                // clear catcher makes the sharp app above the fade a
                // close tap, which is why the scrim above no longer
                // names .accessories.
                AccessoriesBlurLayer(route: navigation.currentRoute,
                                     showsAccessory: accessoryVisible(policy: policy),
                                     store: expandableBar)
                ExpandableBottomChrome(route: navigation.currentRoute, showsAccessory: accessoryVisible(policy: policy), store: expandableBar)
                    // Adaptive tab: the strip above the bar is the zoom
                    // source for the post it morphs into, so it needs the
                    // stacks' shared transition namespace.
                    .environment(\.routeTransitionNamespace, routeTransitions)
                    // Translation and opacity only (Andrei, 2026-12-16:
                    // "the tab bar keeps shrinking and expanding
                    // slightly, and it's not nice"). This used to scale
                    // the whole stack to 0.96 on top of the bar's own
                    // scroll shrink, so every hide, return and bounce
                    // breathed. The geometry is now fixed whatever the
                    // feed does: the capsule, the accessory chrome and
                    // the identity circle slide away together, at the
                    // size they always are, or they are simply there.
                    // Reduce Motion keeps the fade alone, in place.
                    .offset(y: feedChromeHidden && !reduceMotion ? chromeMetrics.reservedBottomHeight + 48 : 0)
                    .opacity(feedChromeHidden ? 0 : 1)
                    .allowsHitTesting(!feedChromeHidden)
                    .accessibilityHidden(feedChromeHidden)
                    .animation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy(duration: 0.34),
                               value: feedChromeHidden)
            }
            // Adaptive tab: the strip expands from its own frame into the
            // post it came from, above the chrome and the pushed screen.
            AdaptiveTabMorphOverlay()
        }
    }

    /// `.toolbar(.hidden, for: .tabBar)` only hides the system bar when applied inside a
    /// tab's content; on the `TabView` itself iOS 26+ ignores it, which drew the system
    /// bar underneath Modula's own floating chrome (duplicate tab bar).
    private func tabs(navigation: NavigationCoordinator, hidesSystemTabBar: Bool = false, chromeClearance: CGFloat = 0) -> some View {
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
                    navigation.spatial.openProfile(navigation.identityPanelTarget)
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
            // Same Focus rule as Modula's own bar (find 49 residual): the
            // system badge must not keep interrupting through a Focus.
            let chatsCount = ModulaFocusState.chatsBadge(unread: app.messaging.accountUnreadCount ?? 0)
            // Accessories is a pseudo-tab with no root of its own: the
            // expandable bar renders it, the TabView never builds it.
            ForEach(navigation.visibleTabs.filter { $0 != .accessories }) { tab in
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
                .modifier(TabBarScrollCollapseModifier(tab: tab))
                // Empty scroll space, never a visual overlay: the last
                // content rests clear of the floating chrome while the
                // scroll itself runs full-bleed underneath it. A screen
                // that sets its own bottom margin (Profile, Settings,
                // chat docks) still wins; horizontal rails zero their
                // vertical margins in modulaHorizontalRail, and sheets
                // zero this in ModulaSheetChrome.
                .contentMargins(.bottom, chromeClearance, for: .scrollContent)
                .environment(\.routeTransitionNamespace, routeTransitions)
                // Top only in the shell: no system soft bottom under the
                // floating bar, including where a screen re-applies the
                // helper on its own scroll view (see the helper).
                .modulaSoftScrollEdge()
                .environment(\.modulaShellSuppressesBottomScrollEdge, true)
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
        // Identity left the tab bar for the capsule: keep a direct VoiceOver route to it (also: right-edge swipe, sidebar).
        .accessibilityAction(named: Text("Open Identity")) {
            navigation.select(.profile)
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

    /// Badge per Custom navigation, each badged tab's own choice
    /// (find 1000: count / dot / off, tab only — never push).
    /// Counts are computed once per body pass by the caller (speed audit #11),
    /// not re-scanned for every tab.
    private func badgeText(for tab: AppTab, activity: Int, drafts: Int, chats: Int) -> Text? {
        let count = Self.badgeCount(for: tab, activity: activity, drafts: drafts, chats: chats)
        guard count > 0 else { return nil }
        switch TabBarCustomization.shared.badgeStyle(for: tab) {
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

    /// Find 229: the one installed-modules Spotlight refresh, run at
    /// launch and whenever the installed set changes in-session. Signed
    /// in only — module names are the identity's, and after a sign-out or
    /// switch the central purge has already removed them; nothing here
    /// may put a departing (or not-yet-loaded) identity's modules back.
    private func refreshSpotlightModules() {
        guard app.auth.isSignedIn else { return }
        let installed = app.catalogue.installedIDs.map { id -> (id: String, name: String) in
            guard let product = app.catalogue.product(id) else { return (id, id) }
            return (id, product.name)
        }
        SpotlightIndexPreparation.refresh(installedModules: installed)
    }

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
        case .notification(let id): NotificationDetailView(notificationID: id)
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
            CommandCenterView(context: .global, isPushedRoute: true)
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
        // A presentation is not the tab shell: its own bottom bars keep
        // the soft edge the shell suppresses.
        destination.modulaSoftScrollEdge()
            .environment(\.modulaShellSuppressesBottomScrollEdge, false)
    }

    @ViewBuilder
    private var destination: some View {
        switch presentation {
        case .composer(let route): CreationStudioView(route: route)
        case .share(let route):
            // The one sharing sheet, for shell routes too. A conversation
            // or a screen with no address says so there, instead of the
            // system sheet handing out a chat URL or the home page.
            ModulaShareSheet(payload: .route(route, ownIdentity: app.ownIdentitySharePayload))
                .accessibilityIdentifier("share.sheet")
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
        case .postTextSelection(let postID): PostTextSelectionSheet(postID: postID)
        case .postReactions(let postID): ReactionPeopleView(postID: postID, summary: app.postActions.cachedPost(id: postID)?.engagement.reactionSummary, isPanel: true)
        case .draftRestore: DraftRestorePrompt(
            onContinue: {
                // Resume the restorable draft for real: CreationStudioStore.start()
                // picks up pendingResumeID and loads that draft into the composer.
                if let latest = app.drafts.latestPostDraft(), latest.hasContent {
                    app.drafts.pendingResumeID = latest.id
                    app.navigation.present(.composer(.post))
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
                app.navigation.present(.composer(.post))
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
        content.toolbar(hidden ? .hidden : .automatic, for: .tabBar)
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
        // Measured: a short prompt (~180 pt) that hugs its content.
        case .draftRestore: .card
        // The sharing sheet hugs its measured content: one detent, no
        // clipped half and no void to pull up into (2026-12-13).
        case .share, .universalShare: .content()
        // Counts for at most the server's eight kinds: measured, so
        // one reaction is a small finished panel, never a void page.
        case .postReactions: .content()
        // Scrollable lists and option sheets: open at half, pull to full.
        // Named v1 panel exemptions (Andrei, 2026-12-12): Command Centre
        // (.commandCenter) and Feeds (.homeFeeds) stay .form task sheets
        // for v1, by decision — not oversights. Modules, Search and
        // identity are the full-body panels; these two join them only if
        // Andrei names them panels later.
        // (`.installedModules` is the step-2 panel: a greedy ScrollView, so
        // `.content()` would fall back to half with no large option — `.form`
        // is the honest sizing for a launcher whose content runs 200–2000 pt.)
        case .homeSummary, .discoverFilter,
             .activitySummary, .activityFilter,
             .installedModules, .commandCenter, .collectionPicker, .createPicker,
             .communityNoteComposer, .postTextSelection: .form
        // Destinations: full editors, chat, and long settings pages.
        // Exhaustive on purpose (no `default:`): a future case must get an
        // explicit sizing instead of silently falling back to `.full`.
        case .composer, .appearancePicker, .intelligenceChat, .intelligenceMissions: .full
        // Feeds outgrew the half detent: the grid plus display options
        // plus following rows left "Hide module posts" cut in half at
        // the bottom edge on open (2026-12-15 video). Full, still a
        // task sheet, content scrolling inside it.
        case .homeFeeds, .homeFeedTools: .full
        }
    }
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


/// An installed downloaded panel, full-body. Its own surface, not the
/// immersive module host relabelled and not the composer insert feed:
/// the verified declarative frontend renders through the Product UI
/// renderer, and the session carries the same install gate, integrity
/// and capability grant checks a module session does
/// (`ModuleRuntimeController.prepare`). It is only ever opened for a
/// panel that is actually installed, so there is no empty shelf; a
/// release that stops verifying says so instead of rendering.
struct DownloadedPanelSurface: View {
    let panelID: String
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric private var textScale: Double = 1
    @State private var session: ModuleSession?
    @State private var prepared = false

    private var palette: ModulaPalette { ModulaPalette.resolve(app.appearance, scheme: scheme) }
    private var name: String { app.catalogue.product(panelID)?.name ?? session?.manifest.name ?? "Panel" }

    private var environment: ModuleEnvironment {
        ModuleEnvironment(colorScheme: scheme == .dark ? "dark" : "light", theme: app.appearance.theme.rawValue,
                          darkStyle: app.appearance.darkStyle.rawValue, lightStyle: app.appearance.lightStyle.rawValue, oled: app.appearance.darkStyle == .oled && scheme == .dark,
                          accent: app.appearance.liveAccentHex, fontFamily: app.appearance.fontFamily.rawValue,
                          density: app.appearance.density.rawValue, motionPersonality: app.appearance.motion.rawValue,
                          hapticIntensity: app.appearance.haptics.rawValue,
                          contrastPreference: app.appearance.contrastTransparency == .higherContrast ? "higherContrast" : "standard",
                          transparencyPreference: app.appearance.contrastTransparency == .reduceTransparency ? "reduceTransparency" : "standard",
                          iconStyle: app.appearance.iconStyle.rawValue, interfaceShape: app.appearance.interfaceShape.rawValue,
                          moduleBranding: app.appearance.moduleBranding.rawValue, reduceMotion: reduceMotion || ModulaPreferences.extraMotionReduction,
                          textScale: textScale * app.appearance.textSize.scale)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let session, session.isValid,
                   session.runtimeKind == .declarativeProductUI, let document = session.productUI {
                    ProductUIHostView(session: session, document: document, hidesTabBar: false)
                        .id(session.id)
                } else if prepared {
                    ContentUnavailableView {
                        Label("\(name) can’t open", systemImage: "xmark.shield")
                    } description: {
                        Text(session?.error ?? "This panel’s verified release isn’t available on this iPhone. Review it in Product Hub.")
                    } actions: {
                        Button("View in Product Hub") {
                            app.navigation.downloadedPanelID = nil
                            app.navigation.open(.productHub(.module(panelID, .overview)))
                        }
                        Button("Close") { app.navigation.downloadedPanelID = nil }
                    }
                    .accessibilityIdentifier("panel.surface.unavailable")
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.canvas)
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { app.navigation.downloadedPanelID = nil } label: {
                        Image(systemName: "chevron.down")
                    }
                    .accessibilityLabel("Close \(name)")
                    .accessibilityIdentifier("panel.surface.close")
                }
            }
        }
        .background(palette.canvas.ignoresSafeArea())
        .accessibilityIdentifier("panel.surface")
        .onAppear {
            guard !prepared else { return }
            prepared = true
            // Only a verified panel package may render here: a cached
            // module or game release under this id is refused, whatever
            // asked for the surface.
            let account = app.runtime.accountID ?? app.auth.account?.accountId
            guard app.catalogue.product(panelID)?.productKind == "panel",
                  app.moduleActivation.active(accountID: account, moduleId: panelID)?.panelPackageSha256 != nil
            else { return }
            session = app.runtime.prepare(moduleID: panelID, environment: environment)
        }
        .onDisappear {
            if let session { app.runtime.suspend(session) }
        }
    }
}


// MARK: - X-matched scroll-driven tab bar collapse (all scrolling tabs)

private struct TabBarScrollSample: Equatable {
    let bucketY: Int
    let atTop: Bool
    let atBottom: Bool
    let scrollable: Bool
}

private struct TabBarScrollCollapseModifier: ViewModifier {
    let tab: AppTab
    @Environment(AppEnvironment.self) private var app
    @State private var lastY: Int = 0
    @State private var anchorY: Int = 0
    @State private var lastDirection: Int = 0 // 1 = down, -1 = up, 0 = none

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: TabBarScrollSample.self) { geo in
                let scrollable = geo.contentSize.height > geo.containerSize.height + 40
                let offsetY = geo.contentOffset.y + geo.contentInsets.top
                let maxY = max(0, geo.contentSize.height - geo.containerSize.height)
                return TabBarScrollSample(
                    bucketY: Int((offsetY / 4).rounded()) * 4,
                    atTop: offsetY <= 12,
                    atBottom: scrollable && offsetY >= maxY - 12,
                    scrollable: scrollable
                )
            } action: { _, sample in
                guard sample.scrollable, app.navigation.selectedTab == tab else { return }
                guard !UIAccessibility.isVoiceOverRunning else {
                    if app.navigation.isTabBarCollapsed { app.navigation.isTabBarCollapsed = false }
                    return
                }
                if sample.atTop {
                    lastY = 0
                    anchorY = 0
                    lastDirection = 0
                    if app.navigation.isTabBarCollapsed {
                        app.navigation.isTabBarCollapsed = false
                    }
                    return
                }
                if sample.atBottom {
                    lastY = sample.bucketY
                    return
                }
                let dy = sample.bucketY - lastY
                guard abs(dy) >= 4 else { return }
                let dir = dy > 0 ? 1 : -1
                if dir != lastDirection {
                    anchorY = lastY
                    lastDirection = dir
                }
                lastY = sample.bucketY
                if dir > 0 {
                    // Scrolling down: collapse once past threshold (28pt) and clear of top bounce
                    if sample.bucketY > 40, (sample.bucketY - anchorY) >= 28, !app.navigation.isTabBarCollapsed {
                        app.navigation.isTabBarCollapsed = true
                    }
                } else {
                    // Scrolling up anywhere in the feed: expand once past threshold (20pt)
                    if (anchorY - sample.bucketY) >= 20, app.navigation.isTabBarCollapsed {
                        app.navigation.isTabBarCollapsed = false
                    }
                }
            }
    }
}
