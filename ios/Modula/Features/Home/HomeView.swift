import SwiftUI
import UIKit

/// Metrics for Home's top progressive blur (restored 2027-01-01):
/// solid behind the status area and the toolbar, fading only below
/// them -- the same measurement SettingsTopBlur makes for Settings'
/// chrome, minus the pinned search capsule Home does not have.
enum HomeTopBlur {
    static let navigationBarHeight: CGFloat = 44
    /// The fade below the chrome, and only below it.
    static let fade: CGFloat = 28

    static func chromeHeight(safeTop: CGFloat) -> CGFloat {
        safeTop + navigationBarHeight
    }

    static func totalHeight(safeTop: CGFloat) -> CGFloat {
        chromeHeight(safeTop: safeTop) + fade
    }

    /// `ModulaEdgeBlur.solid` is a fraction of the blur's whole height:
    /// the ramp starts exactly where the chrome ends.
    static func solidFraction(safeTop: CGFloat) -> CGFloat {
        let total = totalHeight(safeTop: safeTop)
        guard total > 0 else { return 0 }
        return chromeHeight(safeTop: safeTop) / total
    }
}

/// Pure sizing/threshold maths for Home's feed picker and tabs-away
/// pill (2026-12-15 liquid QA), so the panel fits its real rows and
/// the pill never shares a band with visible tabs. Unit-tested.
enum HomeFeedPickerSizing {
    /// Header row inside the panel.
    static let headerHeight: CGFloat = 48
    /// One section heading, padding included.
    static let sectionHeight: CGFloat = 36

    static func panelHeight(feedRows: Int, filterRows: Int, rowHeight: CGFloat,
                            availableHeight: CGFloat, accessibilitySize: Bool) -> CGFloat {
        // The header names Feeds; Home always, the filter section
        // only with its rows. Home carries Customise Home and Add or pin feeds.
        let sections = filterRows > 0 ? 2 : 1
        let rows = feedRows + filterRows + 2
        let estimated = headerHeight + CGFloat(rows) * rowHeight
            + CGFloat(sections) * sectionHeight + 16
        let cap = availableHeight * (accessibilitySize ? 0.82 : 0.66)
        return max(0, min(estimated, cap, 560))
    }

    /// The pill appears only once the tabs row is fully scrolled away
    /// and leaves as soon as any of it returns: a 8 pt hysteresis
    /// below the row, never the old 28 pt band where pill and tabs
    /// were visible together.
    static func tabsAway(offset: CGFloat, tabsHeight: CGFloat, wasAway: Bool) -> Bool {
        wasAway ? offset > tabsHeight : offset > tabsHeight + 8
    }

    /// The current-tab name's widest text in the top bar. Built-in
    /// names fit whole on the narrowest phone beside the wordmark
    /// and the three-action capsule; only a long custom feed
    /// truncates, and its full name stays in the accessibility
    /// label and the picker. A cap on the text alone, never on
    /// the pill: capping the pill is what let the toolbar squeeze
    /// the name to nothing and leave a bare chevron
    /// (2026-12-17 video).
    static let currentTabTextMaximumWidth: CGFloat = 104
}

/// Home layout numbers from the 2026-12-17 video, as pure values so
/// they can be tested without a screen.
enum HomeVideoLayout {
    /// Everything the floating shell draws at rest (tab capsule,
    /// accessory handle or bar, acting-as pill) plus the optical gap.
    /// One scroll margin, never a margin here and a padding there
    /// that could drift apart: the last card can always rest whole
    /// above the chrome.
    static func bottomScrollMargin(_ metrics: ShellChromeMetrics) -> CGFloat {
        metrics.reservedBottomHeight + metrics.opticalClearance
    }

    /// The composer placeholder, longest first. The row carries an
    /// avatar and four 44 pt controls, so on a phone the full line
    /// never fitted and truncated mid-word; a shorter honest line
    /// that fits whole beats an ellipsis.
    static let composerPlaceholders = ["What\u{2019}s on your mind?", "Share a thought\u{2026}", "Post\u{2026}"]

    /// The docked companion strip: the figure and its shadow, in the
    /// page flow, so it can never stand on the composer, the modules
    /// shelf or any other control.
    static let companionDockHeight: CGFloat = 68
}

struct HomeView: View {
    /// The feed Home is showing, by server feed id (`following`,
    /// `for-you`, `modules`, `video`, …). The segments ARE the feeds, so
    /// this is the selection — there is no separate mode state.
    let feedID: String
    @Environment(AppEnvironment.self) private var app
    @Environment(\.trailingInteractionInset) private var trailingInteractionInset
    @Environment(\.leadingInteractionInset) private var leadingInteractionInset
    @Environment(\.shellChromeMetrics) private var shellChromeMetrics
    @State private var videoCoordinator = FeedVideoCoordinator()
    @State private var commentsPost: SocialPost?
    @State private var reportTarget: SocialPost?
    @State private var blockTarget: SocialPost?
    /// True once the feed switcher has scrolled under the navigation bar; the
    /// pinned switcher then compacts into the feed pill in the same bar —
    /// the bar's content swaps, its position never moves.
    /// Same fold point as the story tray (110/170 hysteresis) so the header
    /// compacts as one unit instead of jumping twice.
    @State private var feedSwitcherCollapsed = false
    /// True once the tabs row has scrolled away (Andrei, 2026-12-15
    /// 19:32, final design): no pinned row, no reveal row, no pill --
    /// the current feed name appears in the slim top bar next to the
    /// logo and opens the feed picker.
    @State private var homeTabsAway = false
    @State private var homeTabsHeight: CGFloat = 48
    /// The liquid header expanded into the feed picker, in place.
    @State private var feedPickerOpen = false
    /// Stories as tall cards instead of circles (Andrei,
    /// 2026-12-16 21:03). Circles are the default every launch,
    /// because vertical space matters; the row's own vertical drag
    /// and the small control beside the heading both write this.
    @State private var storiesCardsExpanded = false
    @State private var storiesMorphProgress: CGFloat = 0
    @AccessibilityFocusState private var feedPickerFocused: Bool
    @AccessibilityFocusState private var feedPillFocused: Bool
    @ScaledMetric(relativeTo: .body) private var feedPickerRowHeight: CGFloat = 50
    /// Scroll offset, per feed (iOS 18 `ScrollPosition`): switching
    /// back to a feed restores where you left it; a new feed opens at the top.
    @State private var scrollPosition = ScrollPosition()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.modulaHeroScope) private var heroScope
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ModulaLivePalette private var palette
    /// Round 42: read once per screen life, so the divider doesn't jump while you scroll.
    @State private var lastVisitCutoff: Date? = HomeLastVisit.previous()
    /// Comments pulled down collapse into this floating bubble; tap it to reopen.
    @State private var commentsBubble: SocialPost?
    @State private var lastCommentsPost: SocialPost?
    @State private var bubbleExpiry: Task<Void, Never>?
    /// True while a comments-sheet dismiss is still animating: presenting
    /// again in that window stacks a second sheet, so openComments ignores
    /// calls until the dismiss completes. Covers reopenComments, which calls
    /// openComments.
    @State private var commentsDismissing = false
    @State private var feedFilter: HomeFeedFilter = HomeFeedFilter(rawValue: UserDefaults.standard.string(forKey: "home.feedFilter.default") ?? "") ?? .all
    @AppStorage("home.feedFilter.default") private var defaultFeedFilterRaw = HomeFeedFilter.all.rawValue
    @State private var editingQuickActions = false
    @AppStorage(ModulaEffectsIntensity.storageKey) private var effectsIntensityRaw = ModulaEffectsIntensity.fallback.rawValue
    @AppStorage(HomeQuickAction.storageKey) private var quickActionsRaw = HomeQuickAction.defaultRaw
    @AppStorage(HomeSectionLayout.storageKey) private var homeSectionsRaw = HomeSectionLayout.defaultRaw
    @State private var editingHome = false
    @AppStorage(ModulaMascotSettings.homeCompanionKey) private var homeCompanionEnabled = true
    /// True while Home's Board tab is showing. The Board is a tab,
    /// not a feed and not a sheet (Andrei, 2026-12-18: "board should
    /// be a tab; not a bottom sheet"): the grid icon that leads the
    /// tab row selects it in place, a feed tab selects a feed in
    /// place, and the route underneath still names the feed, so a
    /// deep link or the Feeds sheet lands exactly where it would
    /// have, and the feed keeps its place while the Board is up.
    @State private var showsBoard = false
    /// The Board page last looked at, shared with the Board itself
    /// (its own @AppStorage under the same key): the bar names the
    /// page while the Board tab is showing, the way the Board's
    /// own header did.
    @AppStorage("board.lastPage") private var boardPage = 0
    /// Header bottom edge in global space: the scroll view's top + its top safe-area inset (the
    /// nav bar with search/bell/chat). Passed to post cards so their action rail stays below it.
    @State private var topChromeBottom: CGFloat = 0
    private var residentCenter: MolibooResidentCenter { .shared }

    /// The social timeline behind this feed, if it is one of the three Home
    /// modes. Nil for server feeds (Video, Discover, …), whose items come
    /// from `FeedsStore`. Social-only code paths use this; everything else
    /// reads `feedID`.
    private var mode: HomeMode { HomeMode(rawValue: feedID) ?? .forYou }
    private var isServerFeed: Bool { HomeMode(rawValue: feedID) == nil }

    /// The filter state that decides which loaded posts are visible
    /// on a social feed, as one in-memory key: the chip filter, the
    /// feed's display options and the muted words. Starved paging
    /// budgets per this state, so changing any of them earns a fresh
    /// look and an exhausted state is never refetched automatically.
    /// Locally hidden posts are a further visibility input, but not
    /// a filter state with a budget of their own: a removal re-runs
    /// the task through the store's removal epoch (see
    /// `starvedPagingTaskID`) and spends this state's budget.
    private var starvedFilterKey: String {
        let options = app.home.displayOptions(for: mode)
        return [feedFilter.rawValue, options.mediaOnly ? "media" : "", options.hideModules ? "no-modules" : ""]
            .joined(separator: "|") + "|" + app.home.mutedWords.joined(separator: "\u{1f}")
    }

    /// Identity for the starved-paging task. Deliberately free of the
    /// cursor and the items: an id that changed when a page landed
    /// would cancel the very task fetching the next one. It changes
    /// when the feed, the filter state, or first load changes, when
    /// a refresh settles, and when a local removal drops rows --
    /// each a moment the visible rows may starve. The refresh term
    /// is the store's completion epoch, not
    /// lastRefresh (review 6342239816): a failed refresh with
    /// content moves the starved budget to a new generation, hiding
    /// the manual action, while lastRefresh stays put, so the old id
    /// never reran the loop and the feed stalled. The epoch bumps on
    /// success and failure alike, and only once the settled state is
    /// published, so the rerun sees a loaded feed. It also changes
    /// when a local removal drops rows from this mode (review
    /// 6342323197): hiding one of exactly three visible rows used
    /// to change nothing in this id, so the loop never reran, the
    /// row trigger stayed off below the threshold and the unspent
    /// budget hid the manual action. The removal epoch is bumped
    /// only by an actual drop in `syncVisibleEngagement`, never by
    /// a page landing, so it cannot cancel the loop's own fetch the
    /// way the raw items or cursor would; a removal mid-page cancels
    /// into a rerun that waits for that page (or recounts after its
    /// cancellation refund), still inside the same budget. A row or
    /// manual page already in flight needs no id change of its own:
    /// the store loop waits for that page and recounts when it ends.
    private var starvedPagingTaskID: String {
        let state = app.home.state(for: mode)
        let ready = state.loadState != .idle && state.loadState != .loading
        return "\(feedID)|\(starvedFilterKey)|\(ready)|\(app.home.refreshCompletionEpoch(for: mode))|\(app.home.localRemovalEpoch(for: mode))"
    }

    /// The manual page after automatic starved paging stops: one page
    /// per tap, only while the server says there is one.
    @ViewBuilder
    private func starvedLoadMore(_ state: HomeModeState, errorRetryShown: Bool = false) -> some View {
        if state.loadState == .loaded, state.nextCursor != nil,
           !(errorRetryShown && state.loadMoreError != nil),
           app.home.starvedPagingExhausted(mode, filterKey: starvedFilterKey) {
            Button {
                HapticEngine.shared.play(.selection)
                Task { await app.home.loadMore(mode) }
            } label: {
                Label("Load more", systemImage: "arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, ModulaSpacing.lg).frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .modulaPrimaryCTA()
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .accessibilityLabel("Load more posts")
            .accessibilityIdentifier("home.load-more")
        }
    }

    /// Segments for the switcher: the pinned feeds in pin order, with the
    /// three Home modes + Video first (launch defaults). Before the feed
    /// list loads, the three modes.
    private var segments: [HomeFeedSegment] {
        let feeds = app.feeds.myFeeds
        guard !feeds.isEmpty else { return HomeFeedSegment.launch }
        return HomeFeedSegment.segments(from: feeds, userUnpinned: app.feeds.userUnpinnedFeedIDs)
    }

    /// The segment for the feed Home is showing. A feed opened from a deep
    /// link or a share is not necessarily a segment (it may be unpinned);
    /// it still needs a segment of its own so the switcher and the pill can
    /// name it — so it joins the bar transiently until another feed is
    /// picked.
    private var switcherSegments: [HomeFeedSegment] {
        let list = segments
        if list.contains(where: { $0.id == feedID }) { return list }
        return list + [currentSegment]
    }

    /// The segment for the feed Home is showing. Before the feed list
    /// loads (or while it fails), the segment is built from the feed id
    /// itself (`unloaded(id:)`): it must never fall back to a different
    /// feed's segment, so a deep-linked Video feed is Video, not a
    /// duplicated For You.
    private var currentSegment: HomeFeedSegment {
        if let segment = segments.first(where: { $0.id == feedID }) { return segment }
        if let feed = app.feeds.feed(id: feedID) { return HomeFeedSegment(feed: feed) }
        return HomeFeedSegment.unloaded(id: feedID)
    }

    /// What the text tabs show: the pinned feeds in pin order, as
    /// text. The Board is not among them: it is a tab, but not a
    /// feed -- the grid icon that leads the row selects it (see
    /// boardTabButton), because the Board was never pinned away --
    /// pins are feed state. The collapsed pill keeps swiping
    /// between feeds alone (`switcherSegments`), so a pill swipe
    /// can never select a feed id that does not exist.
    private var tabSegments: [HomeFeedSegment] { switcherSegments }

    /// Title of the feed Home is showing — the segment title. For the three
    /// social modes this is the mode's subtitle ("Following", "For You",
    /// "Modules"); for server feeds it is the feed's title ("Video", …).
    private var feedTitle: String { currentSegment.title }

    /// The Board page's name, for the bar while the Board tab is
    /// showing: the Board names itself by its page, never a fixed
    /// "Board" beside the page's own + and options.
    private var boardTitle: String {
        let pages = BoardStore.shared.layout.pages
        return pages.indices.contains(boardPage) ? pages[boardPage].name : "Board"
    }

    /// The Board's segment, carried only as the switcher's
    /// selection while the Board tab is showing. It is never one
    /// of the options -- the Board is the grid icon, not a text
    /// tab -- so no feed word underlines while the Board is up,
    /// and the picker, the pill and the swipe, which deal in feeds
    /// alone, can never produce a feed id that does not exist.
    private var boardSegment: HomeFeedSegment {
        HomeFeedSegment(id: "board", title: "Board", symbol: "square.grid.2x2")
    }


    /// Crossfade + a small scale for the bar's content swap; no vertical
    /// movement, so the pill can never slide down while shrinking. Opacity
    /// only with Reduce Motion.
    private var barContentTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97))
    }

    /// Board <-> feed is a page change, not a content swap, so it
    /// moves like one: the Board sits before Following in the tab
    /// row, so it slides in from the leading edge while the feed
    /// leaves toward the trailing edge, and the reverse on the way
    /// back -- one continuous horizontal motion, the way paging
    /// between feeds reads. The branch swap this replaces took
    /// whatever animation the tap carried and crossfaded the two
    /// pages (Andrei, 2026-12-18 recording: both pages
    /// semi-visible mid-transition, doubled text and widgets --
    /// the ghosting), or cut outright. A slide cannot ghost: at
    /// every frame each page is whole, one beside the other.
    /// Opacity only with Reduce Motion.
    private var boardBranchTransition: AnyTransition {
        .opacity
    }

    private var feedBranchTransition: AnyTransition {
        .opacity
    }

    /// Pull-to-refresh (and the back-to-top long-press) refresh only the
    /// feed Home is showing: the social store for the three modes, the
    /// feeds store for server feeds.
    private func refreshCurrentFeed() async {
        if isServerFeed {
            await app.feeds.refreshFeed(feedID)
        } else {
            await app.home.refresh(mode, signedIn: app.auth.isSignedIn)
        }
    }

    var body: some View {
        let state = app.home.state(for: mode)
        // Speed: the Edit Home layout string is parsed once per render (it was parsed twice).
        let visibleSections = HomeSectionLayout.visible(homeSectionsRaw)
        ZStack(alignment: .top) {
          if showsBoard {
            // The Board as a tab, in place: the tab row stays on top
            // and the Board fills the content area under the same
            // Home chrome, exactly as a feed does.
            VStack(spacing: 0) {
                homeFeedSwitcher
                BoardView(isEmbedded: true)
            }
            // Same top padding and full-bleed bottom edge as the feed content,
            // so the tab row and content start rest at the identical Y with zero jump.
            .padding(.top, ModulaSpacing.xxs)
            .ignoresSafeArea(.container, edges: .bottom)
            .transition(boardBranchTransition)
          } else {
            ScrollView {
                homeScrollContent(state, visibleSections: visibleSections)
            }
            // Full-bleed to the physical bottom edge: the feed used to stop
            // at the bottom safe area (home indicator), leaving a solid
            // canvas bar that clipped scrolling posts once the tab bar hid.
            // Bottom clearance for the last post stays a scroll content
            // margin (contentMargins below), never a shrunken viewport.
            .ignoresSafeArea(.container, edges: .bottom)
            .transition(feedBranchTransition)
            .scrollPosition($scrollPosition)
            .scrollDisabled(feedPickerOpen)
            .accessibilityHidden(feedPickerOpen)
            // The system soft edge is hidden at the top: Home draws
            // its own progressive blur there (the ModulaEdgeBlur
            // overlay on the page below -- the same component Settings
            // and Profile use), and the two never stack. The shell's
            // stack-level treatment still owns the bottom edge.
            .modulaCustomScrollEdge(.top)
            // Explicit on Home's own scroll view, not only inherited from
            // the tab stack: the accessory strip (Tools / Modules /
            // Quick, one swipeable bar) plus the tab capsule are reserved
            // as empty scroll space, so the last post, Catch up card or
            // PDF footer can always rest clear of both bars.
            .contentMargins(.bottom, HomeVideoLayout.bottomScrollMargin(shellChromeMetrics), for: .scrollContent)
            .modulaFreezesScrollDuringReactions()
            .environment(\.modulaTopChromeBottom, topChromeBottom)
            .onGeometryChange(for: CGFloat.self) { proxy in
                (proxy.frame(in: .global).minY + proxy.safeAreaInsets.top).rounded()
            } action: { topChromeBottom = $0 }
            .onScrollGeometryChange(for: Bool.self) { [feedSwitcherCollapsed] geometry in
                // Same fold point as the story tray (110/170 hysteresis): the
                // switcher collapses away once the feed itself is what fills
                // the screen, and returns when scrolling back near the top.
                let y = geometry.contentOffset.y + geometry.contentInsets.top
                return feedSwitcherCollapsed ? y > 110 : y > 170
            } action: { _, collapsed in
                // Same hold as the feed pill: no switcher fold or
                // unfold while a pull cycle is live (2026-12-19).
                guard !ModulaPullOverlayCenter.shared.engaged else { return }
                withAnimation(ModulaMotion.animation(.reveal, personality: app.appearance.motion, reduceMotion: reduceMotion)) {
                    feedSwitcherCollapsed = collapsed
                }
            }
            .onScrollGeometryChange(for: Bool.self) { [homeTabsAway, homeTabsHeight] geometry in
                // Hysteresis around the row's own height, so the feed
                // name in the top bar cannot flicker at the boundary.
                let y = geometry.contentOffset.y + geometry.contentInsets.top
                return HomeFeedPickerSizing.tabsAway(offset: y, tabsHeight: homeTabsHeight, wasAway: homeTabsAway)
            } action: { _, away in
                // Held while a pull cycle is live: geometry samples
                // storm during the pull and the refresh's content
                // swap, and the bar must not gain or lose the feed
                // pill mid-presentation (2026-12-19). The next
                // sample after the cycle ends applies as usual.
                guard !ModulaPullOverlayCenter.shared.engaged else { return }
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) {
                    homeTabsAway = away
                }
            }
            .onScrollGeometryChange(for: FeedChromeScrollSample.self) { geometry in
                // Offset and its scrollable maximum together, quantised
                // to 4 pt; the store publishes only when the bar actually
                // flips, so this costs the scroll nothing. The maximum
                // is what keeps rubber-band bounce at the feed end from
                // reading as travel (2026-12-16 tab-bar QA).
                func quantised(_ value: CGFloat) -> CGFloat { (value / 4).rounded() * 4 }
                return FeedChromeScrollSample(
                    offset: quantised(geometry.contentOffset.y + geometry.contentInsets.top),
                    maximumOffset: quantised(FeedChromeHidePolicy.maximumOffset(
                        contentHeight: geometry.contentSize.height,
                        containerHeight: geometry.containerSize.height,
                        topInset: geometry.contentInsets.top,
                        bottomInset: geometry.contentInsets.bottom)))
            } action: { _, sample in
                FeedChromeScrollState.shared.update(sample)
            }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { HomeMascotCompanion.noteActivity() }
                ModulaScrollActivity.shared.set(phase.isScrolling)
            }
            .modulaShellPullActions {
                await refreshCurrentFeed()
                await app.stories.refresh()
                HapticEngine.shared.play(.lightImpact)
                ModulaMascotEvent.post(.refresh)
            }
          }
        }
        // The one animation for the Board <-> feed page change,
        // whichever door flipped it (tab row, picker, the showBoard
        // notification): the branches' slide transitions above run
        // on the house navigation timing, so the two pages travel
        // together as one pager. Clipped, so a page mid-slide can
        // never paint past Home's own frame.
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: showsBoard)
        // Home itself runs to the physical bottom edge (behind the home
        // indicator), so the feed below is not clipped at the bottom safe
        // area. Applied before .clipped(), which otherwise cuts at the
        // safe-area boundary.
        .ignoresSafeArea(.container, edges: .bottom)
        // No .clipped(): it cut the feed at the bottom safe-area edge,
        // leaving a solid canvas bar under the home indicator.
        // No floating companion overlay (2026-12-17 video): fixed to
        // the screen it stood on the composer icons and the modules
        // shelf as the page moved under it. It lives in its own
        // in-flow dock strip now (the moliboo section), so no scroll
        // position or Stories state can put a control under it.
        // Home's top progressive blur (restored 2027-01-01 -- Andrei's
        // phone verdict on 5829bc7d: "the top on home is not progressive
        // blur"). The 2026-12-15 liquid QA swapped Home's own progressive
        // edge blur for Apple's system soft edge; the soft edge is not
        // the progressive blur, is not matched to the theme canvas
        // (Apple offers no tint) and renders nothing before iOS 26.
        // The theme-matched ModulaEdgeBlur every other top surface uses
        // is back: solid behind the whole chrome (status area +
        // toolbar), fading only below it. Feed branch only: the Board
        // keeps its own header treatment.
        .overlay(alignment: .top) {
            if !showsBoard {
                let safeTop = ProfileFullBleedMetrics.windowSafeAreaTop
                ModulaEdgeBlur(
                    edge: .top,
                    extendsIntoSafeArea: false,
                    solid: HomeTopBlur.solidFraction(safeTop: safeTop)
                )
                .frame(height: HomeTopBlur.totalHeight(safeTop: safeTop))
                .ignoresSafeArea(edges: .top)
            }
        }
        .overlay { homeFeedPickerHeader }
        .sheet(isPresented: $editingHome) {
            Group {
                // A visual editor with a preview, presets, a gallery
                // and widgets needs the screen, not half of it.
                ModulaSheet(sizing: .full, contentScrolls: true) {
                    HomeSectionEditor(raw: $homeSectionsRaw)
                }
            }
            .modulaSheetStyle()
        }
        .onDisappear {
            feedPickerOpen = false
            FeedChromeScrollState.shared.show()
        }
        .onChange(of: showsBoard) { _, _ in
            feedPickerOpen = false
            FeedChromeScrollState.shared.show()
        }
        .onReceive(NotificationCenter.default.publisher(for: .modulaHomeShowBoard)) { _ in
            showsBoard = true
        }
        // Back online: a feed that failed (or is showing the offline warm page) refreshes itself.
        .onReceive(NotificationCenter.default.publisher(for: .modulaConnectivityRestored)) { _ in
            let failed: Bool = {
                if isServerFeed {
                    if case .failed = app.feeds.detailState(for: feedID).loadState { return true }
                    return false
                }
                if case .failed = app.home.state(for: mode).loadState { return true }
                return false
            }()
            guard failed || app.home.isOfflineHint else { return }
            Task { await refreshCurrentFeed() }
        }
        // Clean canvas (2026-12-14): no ambient colour wash behind the feed.
        .modulaCanvas()
        // No scroll-edge effect on the whole page: the ScrollView above owns the top
        // edge (its progressive-blur overlay), and a second application here would
        // re-anchor the bottom fade away from the scroll view's bottom edge (the blur
        // "jumping up" over content). One anchor only.
        // No system title on a feed: the wordmark in the leading
        // item is the title, and a centred text title beside it
        // would be the double header the video showed ghosting.
        // On the Board tab the bar names the Board's page instead,
        // the way the Board's own header did -- but the wordmark
        // stays (Andrei, 2026-12-18: keep the logo in the Board
        // too): Home contributes its leading wordmark item in
        // both states, the page name keeps the centred title, and
        // the Board's own toolbar brings the trailing actions.
        // Only Home's Search / Activity / Messages capsule stays
        // feed-only -- those act on feeds, and the Board's own
        // group already fills that side of its bar.
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsBoard {
                homeWordmarkToolbar
            } else {
                homeToolbar
            }
        }
        .task(id: feedID) {
            // Independent reads go out together: the feed list, the feed
            // itself and the story tray used to queue behind each other, so
            // first paint paid three round trips in series.
            async let feedList: Void = app.feeds.loadMyFeedsIfNeeded()
            async let storyTray: Void = app.stories.loadIfNeeded()
            if isServerFeed {
                await app.feeds.loadFeedIfNeeded(feedID)
            } else {
                await app.home.loadIfNeeded(mode, signedIn: app.auth.isSignedIn)
            }
            _ = await (feedList, storyTray)
        }
        .task(id: starvedPagingTaskID) {
            // Home only: server feeds keep their own store and get the
            // same treatment as a second, separately reviewed step.
            guard !isServerFeed else { return }
            let filter = feedFilter
            await app.home.loadMoreIfStarved(mode, filterKey: starvedFilterKey) {
                app.home.visiblePosts(for: mode).filter(filter.matches).count
            }
        }
        .onChange(of: feedID) { old, new in
            // Feed switch, from anywhere (segment, pill swipe, sheet card,
            // list row): remember where the old feed was, restore the new
            // feed's offset if it was visited this session, else open at
            // the top. VoiceOver announces the new feed by title.
            showsBoard = false
            feedPickerOpen = false
            FeedChromeScrollState.shared.show()
            app.home.saveScrollOffset(scrollPosition.point?.y ?? 0, for: old)
            scrollPosition.scrollTo(point: CGPoint(x: 0, y: app.home.scrollOffset(for: new) ?? 0))
            if UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .announcement, argument: currentSegment.title)
            }
        }
        .onChange(of: app.auth.account?.accountId) { _, _ in
            Task {
                await refreshCurrentFeed()
                await app.stories.refresh()
            }
        }
        .overlay(alignment: .bottom) {
            if let message = app.home.actionError {
                ModulaErrorBanner(message: message, identifier: "home.banner") {
                    app.home.clearActionError()
                }
            }
        }
        .sheet(item: $commentsPost, onDismiss: collapseCommentsToBubble) { post in
            Group {
                PostCommentsSheet(postID: post.id, commentCount: post.replyCount, postAuthorID: post.author?.id)
            }
            .modulaSheetStyle()
        }
        .overlay(alignment: .bottomTrailing) {
            if let bubble = commentsBubble {
                CommentsFloatingBubble(post: app.posts.resolved(bubble), accent: app.appearance.liveAccent) {
                    reopenComments(bubble)
                } onClose: {
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.3)) { commentsBubble = nil }
                }
                .padding(.trailing, 16 + trailingInteractionInset)
                .padding(.bottom, 70)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.2, anchor: .bottomTrailing).combined(with: .opacity))
            }
        }
        .modifier(HomeReportDialogs(reportTarget: $reportTarget, blockTarget: $blockTarget, onReport: report, onBlock: block))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native.home")
        .accessibilityValue(RouteSerializer.serialize(.home(feedID)))
    }

    /// Pick a tab segment in place: a real feed. The one path the
    /// tabs and the top-bar picker share, so they can never
    /// disagree; feed scroll offsets are saved/restored on feedID
    /// change, so position stays sensible.
    private func selectHomeSegment(_ segment: HomeFeedSegment) {
        showsBoard = false
        guard segment.id != feedID else { return }
        app.navigation.replaceContext(with: .home(segment.id))
        HapticEngine.shared.play(.navigation)
    }

    /// The current feed name in the slim top bar, next to the logo,
    /// once the tabs have scrolled away (Andrei, 2026-12-15 19:32),
    /// Tapping the name opens the real-glass feed panel under the
    /// bar (`homeFeedPickerHeader`, Route B -- a toolbar pill cannot
    /// glass-morph into a body overlay, and this does not claim to).
    /// No native Menu, no sheet, nothing in a shader or filtered layer.
    private var homeFeedPicker: some View {
        Button {
            feedPickerOpen.toggle()
            HapticEngine.shared.play(.selection)
        } label: {
            homeFeedPickerLabel
                .modulaGlass(in: Capsule(), interactive: true, neverClear: true)
                .frame(minHeight: ModulaLayout.minimumTouch)
                // The pill is its name's size, never a proposal the
                // toolbar may compress: compressible, the system
                // capped the leading item and the one flexible
                // thing in it -- the text -- collapsed to zero,
                // leaving a chevron in a circle with empty bar
                // beside it (2026-12-17 video).
                .fixedSize(horizontal: true, vertical: false)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityFocused($feedPillFocused)
        .accessibilityLabel("Feed, \(currentSegment.title)")
        .accessibilityValue(feedPickerOpen ? "Expanded" : "Collapsed")
        .accessibilityHint("Choose a feed")
        .accessibilityIdentifier("home.feed.picker")
    }

    /// The pill's label: the current tab by name, whole for every
    /// built-in, with the chevron that opens the picker.
    private var homeFeedPickerLabel: some View {
        HStack(spacing: 3) {
            Text(currentSegment.title)
                // Footnote, not subheadline: wordmark, pill and the
                // three-action capsule share one bar, and at
                // subheadline Following truncated to Foll... on a
                // phone (2026-12-17 video). The full name stays in
                // the accessibility label for long custom feeds.
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: HomeFeedPickerSizing.currentTabTextMaximumWidth)
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.bold))
                .rotationEffect(.degrees(feedPickerOpen && !reduceMotion ? 180 : 0))
        }
        .foregroundStyle(palette.primary)
        .padding(.horizontal, 10)
        .frame(minHeight: 34)
    }

    private var feedPickerEffectsOff: Bool {
        ModulaEffectsIntensity.stored(effectsIntensityRaw) == .off
    }

    private func closeFeedPicker() {
        feedPickerOpen = false
        feedPillFocused = true
    }

    /// A filter named for what it does to this feed, so it can never
    /// read as the feed beside it (Modules the feed, Module posts the
    /// filter; Video the feed, Video posts the filter).
    private func feedPickerFilterTitle(_ filter: HomeFeedFilter) -> String {
        switch filter {
        case .all: "All posts"
        case .video: "Video posts"
        case .modules: "Module posts"
        case .media, .links, .text: filter.title
        }
    }

    /// Discover and Week Summary arrived with the same compass; the
    /// summary is a week, so it carries a calendar here.
    private func feedPickerSymbol(_ segment: HomeFeedSegment) -> String {
        segment.id == "week-summary" ? "calendar" : segment.symbol
    }

    /// The feed picker, rebuilt after Andrei's 2026-12-15 21:06 video
    /// ("the header liquid expander, not working also / I mean it's
    /// ugly"). Honest structure, Route B: the pill lives in the system
    /// toolbar and this panel in the body, so no glassEffectID morph
    /// between them exists -- this is a real Liquid Glass pill and a
    /// real Liquid Glass panel anchored under the bar, NOT a true
    /// melt. The true one-hierarchy morph (custom top chrome) remains
    /// its own bigger, separately reviewed call.
    ///
    /// What died with the old expander: the always-mounted height-0 /
    /// opacity-0 ScrollView (so it can never reopen where it was left
    /// scrolled, and no rows ghost through a closing fade), the
    /// ModulaEdgeBlur surface that faded to transparent under its own
    /// last row, the drooping Path pretending to be liquid, and the
    /// unclipped rows escaping top and bottom. The panel mounts only
    /// while open, its scroll is clipped to the glass shape at every
    /// frame, it opens at the selected feed, fits its real rows up to
    /// a cap, and the feed behind stays scroll-disabled under the
    /// close catcher. Reduce Motion / Effects Off: opacity only.
    /// Reduce Transparency: the kit's opaque surface, same geometry.
    @ViewBuilder
    private var homeFeedPickerHeader: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                if feedPickerOpen {
                    Color.black.opacity(0.22)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { closeFeedPicker() }
                        .accessibilityHidden(true)
                        .transition(.opacity)
                    feedPickerPanel(available: proxy.size)
                        .padding(.top, 8)
                        .transition(reduceMotion || feedPickerEffectsOff
                            ? .opacity
                            : .opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(reduceMotion || feedPickerEffectsOff ? nil : .spring(duration: 0.38, bounce: 0.08),
                       value: feedPickerOpen)
        }
        .allowsHitTesting(feedPickerOpen)
    }

    private func feedPickerPanel(available: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        let showsFilters = !isServerFeed
        let selectedID = feedID
        let height = HomeFeedPickerSizing.panelHeight(
            feedRows: tabSegments.count,
            filterRows: showsFilters ? HomeFeedFilter.allCases.count : 0,
            rowHeight: feedPickerRowHeight,
            availableHeight: available.height,
            accessibilitySize: dynamicTypeSize.isAccessibilitySize)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Feeds")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button {
                    closeFeedPicker()
                } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityFocused($feedPickerFocused)
                .accessibilityLabel("Close feed picker")
                .accessibilityIdentifier("home.feed.picker.close")
            }
            .foregroundStyle(palette.primary)
            .padding(.leading, 20)
            .padding(.trailing, 6)
            .frame(height: HomeFeedPickerSizing.headerHeight)
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(tabSegments) { segment in
                            feedPickerRow(title: segment.title, symbol: feedPickerSymbol(segment),
                                          selected: segment.id == selectedID) {
                                closeFeedPicker()
                                selectHomeSegment(segment)
                            }
                            .id("home.feed.picker.\(segment.id)")
                        }
                        if showsFilters {
                            feedPickerSection("Show in this feed")
                            ForEach(HomeFeedFilter.allCases) { filter in
                                feedPickerRow(title: feedPickerFilterTitle(filter), symbol: filter.symbol,
                                              selected: feedFilter == filter) {
                                    withAnimation(ModulaMotion.animation(.reveal, personality: app.appearance.motion, reduceMotion: reduceMotion)) { feedFilter = filter }
                                    HapticEngine.shared.play(.selection)
                                    closeFeedPicker()
                                }
                            }
                        }
                        feedPickerSection("Home")
                        feedPickerRow(title: "Customise Home", symbol: "slider.horizontal.3", selected: false) {
                            closeFeedPicker()
                            editingHome = true
                        }
                        feedPickerRow(title: "Add or pin feeds", symbol: "plus", selected: false) {
                            closeFeedPicker()
                            PresentationCoordinator.present(.homeFeeds, in: app.navigation)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 16)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onAppear {
                    // Fresh mount every open, so the scroll starts at
                    // the top; bring the selected feed into view.
                    scroll.scrollTo("home.feed.picker.\(selectedID)", anchor: .center)
                    feedPickerFocused = true
                }
            }
        }
        .frame(width: min(380, max(0, available.width - 24)), height: height)
        .clipShape(shape)
        // The chrome panel, not glass alone: regular Liquid Glass
        // over the greeting hero left its mountains and words
        // fighting every row (2026-12-17 video). This is the kit's
        // one surface for real text over live content -- frosted
        // material and the chosen canvas under the same glass,
        // opaque at identical geometry with Reduce Transparency.
        .modulaChromePanel(in: shape)
        .shadow(color: .black.opacity(0.18), radius: 24, y: 10)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.escape) { closeFeedPicker(); return .handled }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { closeFeedPicker() }
        .accessibilityIdentifier("home.feed.picker.panel")
    }

    private func feedPickerSection(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func feedPickerRow(title: String, symbol: String, selected: Bool,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(selected ? palette.accent : palette.secondary)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.body.weight(selected ? .semibold : .regular))
                    .lineLimit(2)
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.bold))
                        .foregroundStyle(palette.accent)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(palette.primary)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(selected ? palette.accent.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The scrollable page (sections in Edit Home order, Edit Home button,
    /// then the feed slot), extracted from
    /// `body` so the main view expression stays type-checkable.
    private func homeScrollContent(_ state: HomeModeState, visibleSections: [HomeSection]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Vertical rhythm on the spacing scale: sections 12pt apart, a section's own
            // header and content 8pt apart (Gestalt proximity), matching the Home reference.
            LazyVStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                // Tabs + Filters/+ at the top, scrolling away normally with
                // the feed, so they never float over posts. Once they have
                // scrolled away the compact feed pill takes over in the top bar.
                homeFeedSwitcher
                    .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { height in
                        if height > 0, abs(height - homeTabsHeight) > 0.5 { homeTabsHeight = height }
                    }
                if !isServerFeed, state.newerAvailable {
                    newerPill(state.newer)
                        .frame(maxWidth: .infinity)
                }
                // Sections in the order (and visibility) chosen in Edit
                // Home, split around the feed: the header zone leads, the
                // feed follows immediately, and the dashboard sections
                // close the page. Content leads (2026-12-18 audit
                // overhaul): the whole dashboard used to sit between the
                // composer and the first post, so no post ever reached
                // the first screen. Per-feed gating lives in
                // HomeFeedChrome.
                ForEach(visibleSections.filter { HomeFeedChrome.isHeaderSection($0) }) { section in
                    if HomeFeedChrome.showsSection(section, feedID: feedID, isServerFeed: isServerFeed) {
                        homeSection(section, state: state)
                    }
                }

                feedContent(state)

                ForEach(visibleSections.filter { !HomeFeedChrome.isHeaderSection($0) }) { section in
                    if HomeFeedChrome.showsSection(section, feedID: feedID, isServerFeed: isServerFeed) {
                        homeSection(section, state: state)
                    }
                }
            }
            .padding(.top, ModulaSpacing.xxs)
            // No bottom padding of its own: the scroll view's one
            // bottom margin above already reserves the whole chrome
            // plus the optical gap (HomeVideoLayout).
            .modulaScrollsToTopOnReselect(.home)
        }
    }

    /// The wordmark alone, for the Board tab: the logo never
    /// leaves the bar (Andrei, 2026-12-18), in the same leading
    /// item a feed carries it in, so it cannot move between the
    /// two states. The Board's centred page title and its own
    /// trailing toolbar complete the bar there; the feed-name
    /// pill and the Search / Activity / Messages capsule stay
    /// feed-only, in `homeToolbar`.
    @ToolbarContentBuilder
    private var homeWordmarkToolbar: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarLeading) { homePrincipal }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { homePrincipal }
        }
    }

    /// The navigation-bar content (wordmark or folded story tray, plus
    /// the Search / Activity / Messages capsule), extracted from `body`
    /// so the main view expression stays type-checkable.
    @ToolbarContentBuilder
    private var homeToolbar: some ToolbarContent {
        // The wordmark stays: scrolling no longer swaps it for a folded
        // story tray (Andrei, 2026-12-15 -- logo, actions and the
        // tabs slide away and back).
        // No shared system glass behind the wordmark and pill: the
        // pill draws its own real glass, and glass on glass is the
        // double-background look. Gated exactly as Messages gates it.
        // Leading, not principal (2026-12-17 video): a principal
        // item is centred and the system caps its width against the
        // trailing capsule, so the wordmark plus pill were squeezed
        // until the feed name read Foll... .
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarLeading) { homePrincipal }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { homePrincipal }
        }
        // The current tab as its OWN leading item, to the right of
        // the wordmark, once the tabs row has scrolled away. Inside
        // the wordmark's item it shared one capped leading slot:
        // the system kept the fixed wordmark, collapsed the
        // flexible name to nothing and left a bare chevron, with
        // empty bar between it and the actions (Andrei,
        // 2026-12-17: scrolling down he cannot see what tab he is
        // on). Separate items are laid out in order, the pill is
        // fixed at its name's size, and the wordmark -- leading
        // anchored, no longer the centred principal item that
        // glitched on 2026-12-16 -- cannot move when it arrives.
        if homeTabsAway {
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarLeading) { homeFeedPicker }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarLeading) { homeFeedPicker }
            }
        }
        // Search + Activity + Messages share one glass capsule (Create moved to the
        // "What's on your mind?" composer row on the page).
        ToolbarItem(placement: .topBarTrailing) {
            ModulaHeaderActionGroup {
                Button {
                    app.navigation.open(.search(.root(nil)))
                    HapticEngine.shared.play(.navigation)
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .accessibilityLabel("Search")
                .accessibilityIdentifier("home.search")
                Button {
                    app.navigation.select(.activity)
                    HapticEngine.shared.play(.navigation)
                } label: {
                    Image(systemName: "bell")
                        .overlay(alignment: .topTrailing) {
                            if let count = app.activity.state(for: .all).unreadCount, count > 0 {
                                ModulaUnreadIndicator(count: max(count, 1), tone: .accent, maximum: 9).accessibilityHidden(true)
                                    .scaleEffect(0.7)
                                    .offset(x: 6, y: -6)
                            }
                        }
                }
                .accessibilityLabel("Activity")
                .accessibilityIdentifier("home.activity")
                Button {
                    app.navigation.push(.messages(.inbox))
                    HapticEngine.shared.play(.navigation)
                } label: {
                    Image(systemName: "message")
                        .overlay(alignment: .topTrailing) {
                            if let count = app.messaging.accountUnreadCount, count > 0 {
                                ModulaUnreadIndicator(count: max(count, 1), tone: .accent, maximum: 9).accessibilityHidden(true)
                                    .scaleEffect(0.7)
                                    .offset(x: 6, y: -6)
                            }
                        }
                }
                .accessibilityLabel(messagesAccessibilityLabel)
                .accessibilityIdentifier("home.messages")
            }
        }
    }
    private var homePrincipal: some View {
        // The one shell wordmark: Home and the sidebar draw the
        // traced asset at exactly the same size (Andrei,
        // 2026-12-15), Dynamic Type included. Alone in its item:
        // the current-tab pill is the next leading item, so
        // nothing in here can change this item's size mid-scroll
        // and the wordmark cannot glitch (2026-12-16) or squeeze
        // the name out (2026-12-17).
        ModulaShellWordmark(brand: app.appearance.brandWordmark)
            .accessibilityAddTraits(.isHeader)
            // While the launch intro is armed, report this wordmark's
            // own frame: it is the wordmark flight's landing target,
            // measured from the real layout instead of restated as
            // constants in the splash (2026-12-25).
            .background {
                if app.launchWordmark.isArmed {
                    LaunchWordmarkFrameReporter(landing: app.launchWordmark)
                }
            }
    }

    private var messagesAccessibilityLabel: String {
        if let count = app.messaging.accountUnreadCount, count > 0 {
            return String(localized: "Messages, \(count) unread")
        }
        return "Messages"
    }

    // MARK: Customisable sections (Edit Home)

    @ViewBuilder
    private func homeSection(_ section: HomeSection, state: HomeModeState) -> some View {
        let leading = ModulaLayout.contentInset + leadingInteractionInset
        let trailing = ModulaLayout.contentInset + trailingInteractionInset
        switch section {
        case .stories:
                            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                                if showsStoryTray {
                                    let trayGroups = StoryStore.homeTrayGroups(app.stories.trayGroups)
                                    HStack(alignment: .center, spacing: 10) {
                                        // Stories alone: the tabs (or the top-bar pill) already
                                        // name the feed, and a third copy here was duplicate chrome.
                                        Text("Stories")
                                            .font(.headline)
                                        // The morph without the gesture: one
                                        // quiet chevron beside the heading,
                                        // for VoiceOver, Reduce Motion and
                                        // anyone who would rather tap. Reels
                                        // keeps its own place opposite.
                                        Button {
                                            storiesCardsExpanded.toggle()
                                            HapticEngine.shared.play(.selection)
                                        } label: {
                                            Image(systemName: "chevron.down")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.primary)
                                                .rotationEffect(.degrees(Double(storiesMorphProgress) * 180))
                                                .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 1.0),
                                                           value: storiesCardsExpanded)
                                                .frame(width: 28, height: 28)
                                                .modulaGlass(in: Circle(), interactive: true)
                                                .frame(width: 44, height: 44)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .padding(.leading, -6)
                                        .accessibilityLabel(storiesCardsExpanded ? "Collapse stories into circles" : "Expand stories into cards")
                                        .accessibilityValue(storiesCardsExpanded ? "Cards" : "Circles")
                                        .accessibilityIdentifier("home.story.morph.toggle")
                                        Spacer(minLength: 8)
                                        Button {
                                            app.navigation.push(.reels(.feed))
                                            HapticEngine.shared.play(.navigation)
                                        } label: {
                                            Label("Reels", systemImage: "play.rectangle.fill")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(Color.modulaOnPrimary)
                                                .padding(.horizontal, 10)
                                                .frame(height: 26)
                                                .background(Color.modulaPrimaryFill, in: Capsule())
                                                .contentShape(Capsule())
                                        }
                                        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
                                        .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
                                        // 44pt hit area without shifting the pill off the content edge.
                                        .padding(.vertical, 9)
                                        .contentShape(Rectangle())
                                        .accessibilityLabel("Watch Reels")
                                        .accessibilityIdentifier("home.open-reels")
                                    }
                                    StoryTray(
                                        groups: trayGroups,
                                        compact: false,
                                        onSelect: { group in Task { await openStory(group) } },
                                        onCreate: {
                                            app.navigation.push(.stories(.create))
                                            HapticEngine.shared.play(.navigation)
                                        },
                                        cardsExpanded: $storiesCardsExpanded,
                                        morphLiveProgress: $storiesMorphProgress
                                    )
                                    // Edge to edge: bleed past both content insets so rings scroll off-screen
                                    // under the trailing fade instead of being clipped mid-ring.
                                    .padding(.leading, -(ModulaLayout.contentInset + leadingInteractionInset))
                                    .padding(.trailing, -(ModulaLayout.contentInset + trailingInteractionInset))
                                    .contentMargins(.leading, ModulaLayout.contentInset + leadingInteractionInset, for: .scrollContent)
                                    // No opacity transition on the tray: a crossfade
                                    // blends the outgoing and incoming tray -- two
                                    // morph states on screen at once -- whenever the
                                    // tray's presence toggles mid-morph, which is the
                                    // other half of the 2026-12-18 flash. A plain
                                    // swap shows exactly one state at every frame.
                                }
                                if app.home.isOfflineHint && !state.items.isEmpty {
                                    offlineBanner
                                }
                            }
                            .padding(.leading, ModulaLayout.contentInset + leadingInteractionInset)
                            .padding(.trailing, ModulaLayout.contentInset + trailingInteractionInset)
        case .greeting:
            // The compact header zone (2026-12-18 audit overhaul): the
            // greeting is a slim banner on Following and a one-line strip
            // on the ranked feeds, and the briefing is a compact tappable
            // strip of its own under it. Every part of the old scenic
            // hero is still here — it just no longer eats the feed.
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                greetingHeader
                HomeBriefingCard(onScene: false)
            }
            .padding(.leading, leading)
            .padding(.trailing, trailing)
            .padding(.bottom, ModulaSpacing.xxs)
        case .quickActions:
            // Quick actions sit on the page (not on the photo): primary text on glass
            // reads in light mode, where white-on-light-glass tiles were unreadable.
            greetingActions
                .padding(.leading, leading)
                .padding(.trailing, trailing)
        case .composer:
            if app.auth.isSignedIn {
                HomeComposerPrompt()
                    .padding(.leading, leading)
                    .padding(.trailing, trailing)
                    .onScrollVisibilityChange(threshold: 0.1) { visible in
                        app.navigation.isHomeInlineComposerVisible = visible
                    }
                    .onDisappear {
                        app.navigation.isHomeInlineComposerVisible = false
                    }
            }
        case .modules:
            if app.auth.isSignedIn {
                HomeModulesBanner()
                    .padding(.leading, leading)
                    .padding(.trailing, trailing)
            }
        case .today:
            if HomeTodayFlags.isEnabled {
                HomeTodayCard()
                    .padding(.leading, leading)
                    .padding(.trailing, trailing)
            }
        case .moliboo:
            // The companion's dock, in the page flow at its Edit Home
            // place: it strolls this strip and nothing else, so it
            // can never cover the composer or the modules shelf
            // (2026-12-17 video). No resident or companion switched
            // off means no strip at all, never a blank band.
            if homeCompanionEnabled, residentCenter.state.companion?.dna != nil {
                HomeMascotCompanion(docked: true)
                    .frame(height: HomeVideoLayout.companionDockHeight)
                    .padding(.leading, leading)
                    .padding(.trailing, trailing)
                    .accessibilityIdentifier("home.moliboo.dock")
            }
        case .board, .pinnedModules, .connect, .favourites, .recentChats, .reels, .quote:
            HomeExtraSection(section: section)
                .padding(.leading, leading)
                .padding(.trailing, trailing)
                .modulaAppear()
        }
    }

    /// The compact greeting header (2026-12-18 audit overhaul). Following
    /// keeps the scenic card as a slim banner; the ranked feeds (For You,
    /// Modules) get a one-line strip instead — the tabs stop wearing
    /// identical chrome. Name comes from the signed-in profile, the
    /// scene/greeting from the device clock.
    private var greetingHeader: some View {
        // The minute tick is scoped to the header by TimelineView. It used
        // to be @State on HomeView, so once a minute the clock invalidated
        // the whole page body — every section and the feed list with it —
        // even while the header itself was scrolled far off screen.
        TimelineView(.everyMinute) { context in
            greetingHeaderContent(now: context.date)
        }
        .task {
            // Opening Home is the day the streak counts, so the chip
            // can never show a stale run from before a missed day
            // just because the companion host had not run yet.
            MascotProgressStore.shared.touchDay()
            await MolibooResidentCenter.shared.load(client: app.client, accountID: app.auth.account?.accountId)
        }
    }

    @ViewBuilder
    private func greetingHeaderContent(now: Date) -> some View {
        if mode == .following {
            greetingBanner(now: now)
        } else {
            greetingStrip(now: now)
        }
    }

    /// Following's header: the scenic card, slimmed to a banner. Same
    /// scene, name, mood line, streak, glance chips and What's new as
    /// the old hero — in about half its height, so Following's first
    /// post reaches the first screen too. The briefing that used to sit
    /// inside the card is a strip of its own below (see the .greeting
    /// section).
    private func greetingBanner(now: Date) -> some View {
        let name = HomeGreeting.name(
            displayName: app.profile.ownProfile?.displayName,
            handle: app.profile.ownProfile?.handle ?? app.auth.account?.primaryHandle
        )
        let hour = Calendar.current.component(.hour, from: now)
        let scene = (hour >= 20 || hour < 6) ? "SceneMoonLake" : "SceneMountainLake"
        let streak = MascotProgressStore.shared.streak
        let dayMood = MolibooDayMood.resolve(now: now, resident: residentCenter.state.companion, streak: streak)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center) {
                    Label(HomeGreeting.line(for: now), systemImage: HomeGreeting.symbol(for: now))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .symbolRenderingMode(.multicolor)
                    Spacer(minLength: 8)
                    Text(HomeGreeting.dateChip(now))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .modulaGlass(in: Capsule(), interactive: false, tint: .black.opacity(0.30))
                }
                Button {
                    HapticEngine.shared.play(.navigation)
                    app.navigation.open(app.navigation.root(for: .profile))
                } label: {
                    Text(name)
                        .font(.system(size: 27, weight: .heavy, design: .rounded))
                }
                .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: nil))
                .accessibilityHint("Opens your identity")
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                    // Same trailing reserve as the mood line: a long name
                    // scales down beside the figure, never under it.
                    .padding(.trailing, 64)
                // One line in the Moliboo's voice, with room kept for the
                // figure beside it. The composed briefing sentence that
                // used to sit under it repeated the glance chips' counts
                // and the streak chip ("A whole week" beside "16-day
                // streak", 2026-12-11 video) — the chips and the briefing
                // card below carry those facts once, tappably.
                Text(dayMood.line)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                    .padding(.trailing, 64)
                    .accessibilityIdentifier("home.greeting.molibooMood")
                HStack(spacing: 6) {
                    if streak > 1 {
                        Label("\(streak)-day streak", systemImage: "flame.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .symbolRenderingMode(.multicolor)
                            .padding(.horizontal, 10).frame(height: 26)
                            .modulaGlass(in: Capsule(), interactive: false, tint: .black.opacity(0.32))
                            .accessibilityIdentifier("home.greeting.streak")
                    }
                    Spacer(minLength: 0)
                    // A quiet chip, not a permanent billboard button: What's
                    // new is a settings page, and the hero is about today.
                    Button {
                        app.navigation.open(.settings(.whatsNew(.root)))
                        HapticEngine.shared.play(.navigation)
                    } label: {
                        HStack(spacing: 4) {
                            Text("What’s new")
                            Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .modulaGlass(in: Capsule(), interactive: true, tint: .black.opacity(0.30))
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.greeting.whats-new")
                }
                HomeGlanceChips()
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 12)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background {
            ZStack {
                LinearGradient(colors: [app.appearance.liveAccent, Color(hex: "#1B3A4B")], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(scene)
                    .resizable()
                    .scaledToFill()
                    .accessibilityHidden(true)
                // Two scrims, art kept (2026-12-17 video): the old
                // 0.05 middle left small white text and chips washed
                // out over the bright snow and sky. Darker where the
                // words sit, leading and low, lightest at the top
                // trailing scene.
                LinearGradient(colors: [.black.opacity(0.38), .black.opacity(0.16), .black.opacity(0.44)], startPoint: .top, endPoint: .bottom)
                LinearGradient(colors: [.black.opacity(0.34), .black.opacity(0.04)], startPoint: .leading, endPoint: .trailing)
            }
        }
        .overlay(alignment: .topTrailing) {
            // Beside the name and mood line, whose trailing space is kept
            // for it — never over the words.
            Image(HomeMolibooGreeting.sprout(hour: hour))
                .resizable()
                .scaledToFit()
                .frame(width: 56, height: 56) // ends where the streak row begins
                .shadow(color: .black.opacity(0.3), radius: 10, y: 6)
                .padding(.trailing, 10)
                // Below the greeting/date row, beside the reserved name
                // and mood lines; decorative, so it never eats their taps.
                .padding(.top, 42)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.greeting")
    }

    /// The ranked feeds' header (For You, Modules): one quiet strip, no
    /// scenery. For You is "More of what matters" — the feed itself is
    /// the event — so the header is the greeting and the name on one
    /// line, the Moliboo's mood line under it, and the streak and glance
    /// chips when they have something to say. Following carries the
    /// scenic banner instead; the tabs stop wearing identical chrome.
    private func greetingStrip(now: Date) -> some View {
        let name = HomeGreeting.name(
            displayName: app.profile.ownProfile?.displayName,
            handle: app.profile.ownProfile?.handle ?? app.auth.account?.primaryHandle
        )
        let streak = MascotProgressStore.shared.streak
        let dayMood = MolibooDayMood.resolve(now: now, resident: residentCenter.state.companion, streak: streak)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(HomeGreeting.line(for: now)) \(name)")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 8)
                Text(HomeGreeting.dateChip(now))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(dayMood.line)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .accessibilityIdentifier("home.greeting.molibooMood")
            HStack(spacing: 6) {
                if streak > 1 {
                    Label("\(streak)-day streak", systemImage: "flame.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .symbolRenderingMode(.multicolor)
                        .accessibilityIdentifier("home.greeting.streak")
                }
                HomeGlanceChips()
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.greeting")
    }

    private var greetingActions: some View {
        HStack(spacing: 4) {
            ForEach(HomeQuickAction.decode(quickActionsRaw)) { item in
                greetingAction(item.title, item.symbol, "home.greeting.\(item.rawValue)") { run(item) }
                    .contextMenu {
                        Button("Customise quick actions", systemImage: "slider.horizontal.3") { editingQuickActions = true }
                    }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), interactive: false)
        .sheet(isPresented: $editingQuickActions) {
            Group {
                // Shared-sheet step 4c: the quick-actions list is greedy,
                // so .content() could never measure it; .form keeps the
                // same detents, now owned by ModulaSheet.
                ModulaSheet(sizing: .form, contentScrolls: true) {
                    HomeQuickActionEditor(raw: $quickActionsRaw)
                }
            }
            .modulaSheetStyle()
        }
    }

    private func run(_ item: HomeQuickAction) {
        switch item {
        case .write: app.navigation.open(.compose(.post))
        case .create:
            if app.stories.capabilities.create { app.navigation.push(.stories(.create)) } else { app.navigation.open(.compose(.post)) }
        case .vault:
            if let product = app.catalogue.product("digital.modula.vault-notes") {
                app.navigation.open(.productHub(.module(product.id, .overview)))
            } else {
                app.navigation.open(.productHub(.featured))
            }
        case .moliboos: app.navigation.open(.settings(.moliboo))
        case .browse: app.navigation.open(.discover(.trending))
        case .reels: app.navigation.push(.reels(.feed))
        case .messages: app.navigation.push(.messages(.inbox))
        case .modules: app.navigation.open(.productHub(.featured))
        case .saved: app.navigation.open(.saved(.root))
        }
    }

    private func greetingAction(_ title: String, _ symbol: String, _ identifier: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            HapticEngine.shared.play(.navigation)
        } label: {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .background(app.appearance.liveAccent.opacity(colorScheme == .dark ? 0.16 : 0.08), in: Circle())
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.93, haptic: nil))
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }

    /// Which feed, under the Home header: the identity shelf's row,
    /// at its exact measure (Andrei, 2026-12-16 08:56, circling
    /// both rows: "Can you make the home the same like on profile"
    /// -- Home's words stood larger, spread across the width, with a
    /// glass Filters and + capsule beside them, where the identity
    /// row is smaller words and plain View and Edit). The shared
    /// control's quiet presentation carries that treatment:
    /// subheadline titles 18 pt apart in a 48 pt row, the selected
    /// feed bold primary over a static 3.5 pt accent underline, the
    /// rest medium secondary, always scrolling inside its own slot
    /// with the identity edge fade, so no title is ever clipped
    /// mid-word against, or run under, the plain actions beside it
    /// and the selection scrolls itself to the centre. The same
    /// content inset and interaction insets as the identity bar, and
    /// its one hairline under the words, behind the selected
    /// underline so the accent stands whole; the bar itself paints
    /// no capsule, glass or slab, so the page and the top bar's
    /// progressive blur show through in every theme. One line while
    /// the words fit one: at accessibility text sizes the actions
    /// would squeeze the tabs into a slot too narrow to read, so they
    /// take their own line under the full-width row, as View and Edit
    /// do -- the measured height the tabs-away feed name reads is
    /// this bar's real height either way, so the name in the top bar
    /// still appears only once the whole bar has scrolled away.
    ///
    /// The Board icon leads the row, before the first tab
    /// (Andrei, 2026-12-18, on the phone build of #939: the Board
    /// icon should be the first on the left in the menu, as it is
    /// still part of the menu): a peer of the menu, not a trailing
    /// action beside Filters and +. At accessibility sizes it
    /// takes its own line above the full-width tabs, as the other
    /// actions take theirs below.
    ///
    /// Nothing about what the row does changes. The binding reads
    /// the Board tab first and the current feed id second, so the
    /// tabs also follow the edge-loop swipe and the Feeds sheet;
    /// tapping a tab selects that feed in place and leaves the
    /// Board, like the Feeds sheet does. Tabs come from the pinned
    /// feeds, in pin order, never hardcoded here.
    private var homeFeedSwitcher: some View {
      ScrollViewReader { tabProxy in
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: ModulaQuietTextTabMetrics.rowSpacing))
        return layout {
            boardTabButton
            ModulaSegmentedControl(
                "Home tabs",
                selection: Binding(
                    get: { showsBoard ? boardSegment : currentSegment },
                    set: { selectHomeSegment($0) }
                ),
                options: tabSegments,
                identifier: { "home.feed.\($0.id)" }
            ) { $0.title }
            .quietTextTabs()
            .frame(maxWidth: .infinity, alignment: .leading)
            homeFeedControls
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.leading, leadingInteractionInset)
        .padding(.trailing, trailingInteractionInset)
        .frame(maxWidth: .infinity)
        // The identity bar's one hairline, behind the selected
        // underline. No opaque slab with it: the top bar's shared
        // edge treatment stays the background, settling into the
        // active theme canvas (Standard / Dim / OLED alike).
        .background(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(ModulaQuietTextTabMetrics.hairlineOpacity))
                .frame(height: ModulaQuietTextTabMetrics.hairlineHeight)
                .accessibilityHidden(true)
        }
        .accessibilityIdentifier("home.feed.switcher")
        .onChange(of: feedFilter) { _, _ in
            // A filter change brings the selected tab back into view.
            // Selection itself already does (the control's own
            // onChange); a finger scrolling the tabs is never fought.
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
                tabProxy.scrollTo(currentSegment, anchor: .center)
            }
        }
      }
    }

    /// Filters (or Customise, where there is no filter to offer) and
    /// + as plain actions on the page, where the identity row keeps
    /// View and Edit (Andrei, 2026-12-16: Home the same like on
    /// profile -- superseding the shared glass capsule of the same
    /// morning, which still stood as a button beside plain words).
    /// No capsule, card, background, fill, border, divider, rim,
    /// shadow or glass: each action is the shared quiet label at the
    /// tabs' own type size and 48-point height, 4 pt apart in their
    /// own reserved slot, so the tab scroll view can never run under
    /// them and they paint nothing of their own. Still two actions,
    /// not one button: choosing which posts a feed shows and adding
    /// or pinning feeds are different jobs, and folding either into
    /// the other's menu would hide a real function behind a glyph
    /// that does not name it. An active filter still names itself
    /// beside its glyph, at every text size -- at accessibility
    /// sizes the actions have their own line, so the name never has
    /// to shrink to a dot nobody can read. The Board icon is not
    /// here: it leads the row itself, before the first tab, and
    /// its widgets are added from the Board tab it selects.
    private var homeFeedControls: some View {
        HStack(spacing: ModulaQuietTextTabMetrics.actionSpacing) {
            // The filter only filters the social timelines (a server
            // feed's items never passed through it), so Customise
            // takes its place where the filter would do nothing.
            if showsBoard {
                // On the Board tab the filter and + would act on a
                // feed that is not on screen: Customise alone, the
                // Board's widgets coming from its own + in the bar.
                customiseHomeButton
            } else if isServerFeed {
                customiseHomeButton
            } else {
                feedFilterMenu
            }
            if !showsBoard {
                addFeedButton
            }
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.feed.controls")
    }

    /// The Board, as a tab (Andrei, 2026-12-18: "board should be
    /// a tab; not a bottom sheet"): the grid glyph in the tab row,
    /// wearing the same quiet action label as Customise and +, so
    /// it sits as a peer of the text tabs without being a feed.
    /// It stands first in the row, before "Following" (Andrei,
    /// 2026-12-18: still part of the menu, so first on the left in
    /// it). Tapping selects the Board in place, like any tab;
    /// while it is selected it wears the selected tab's own marks
    /// -- primary glyph over the accent underline a selected word
    /// carries. VoiceOver hears "Board", never the glyph.
    private var boardTabButton: some View {
        Button {
            showsBoard = true
            HapticEngine.shared.play(.navigation)
        } label: {
            ModulaQuietTextTabActionLabel {
                Image(systemName: "square.grid.2x2")
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.primary)
            .overlay(alignment: .bottom) {
                Capsule()
                    .fill(palette.accent)
                    .frame(height: ModulaQuietTextTabMetrics.underlineHeight)
                    .opacity(showsBoard ? 1 : 0)
                    .scaleEffect(x: showsBoard ? 1 : 0.4, y: 1, anchor: .center)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: showsBoard)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Board")
        .accessibilityHint("Shows your Board tab: the widgets you arrange on Home")
        .accessibilityIdentifier("home.board.open")
        .accessibilityAddTraits(showsBoard ? [.isSelected, .isButton] : .isButton)
    }

    /// Customise, up top: Home sections here, widgets from the Board's
    /// own add button and options in the navigation bar above.
    private var customiseHomeButton: some View {
        Button {
            editingHome = true
            HapticEngine.shared.play(.selection)
        } label: {
            ModulaQuietTextTabActionLabel {
                Image(systemName: "slider.horizontal.3")
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Customise Home")
        .accessibilityHint("Choose and order your Home sections")
        .accessibilityIdentifier("home.board.customise")
    }

    private var addFeedButton: some View {
        Button {
            PresentationCoordinator.present(.homeFeeds, in: app.navigation)
            HapticEngine.shared.play(.navigation)
        } label: {
            ModulaQuietTextTabActionLabel {
                Image(systemName: "plus")
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add or pin feeds")
        .accessibilityHint("Opens your feeds, where feeds can be pinned to these tabs")
        .accessibilityIdentifier("home.feed.add")
    }

    /// The feed filter, up top beside the tabs (Andrei, 2026-12-15:
    /// the lower filter bar lives up here as one button with a
    /// dropdown), now a plain glyph on the page like the identity
    /// row's View. Every case filters the loaded feed by real post
    /// fields, exactly as the bar did; the state is the same one
    /// feedFilter for Home's social timelines, seeded from the same
    /// saved default, and the bar's long-press actions (the loaded
    /// count, make this the default, reset) live in the menu so
    /// nothing the bar could do is lost. An active filter is never
    /// hidden: it names itself beside the glyph at every text size,
    /// and the collapsed feed pill names it too. No glass anywhere
    /// near it: a Menu under a glass effect is the
    /// yellow-placeholder family, and the system glass button style
    /// inflated this circle past the + (2026-12-16 phone QA).
    private var feedFilterMenu: some View {
        Menu {
            Picker("Feed filter", selection: Binding(get: { feedFilter }, set: { filter in
                withAnimation(ModulaMotion.animation(.reveal, personality: app.appearance.motion, reduceMotion: reduceMotion)) { feedFilter = filter }
                HapticEngine.shared.play(.selection)
            })) {
                ForEach(HomeFeedFilter.allCases) { filter in
                    Label(filter.title, systemImage: filter.symbol).tag(filter)
                }
            }
            .pickerStyle(.inline)
            Section {
                let count = app.home.visiblePosts(for: mode).filter(feedFilter.matches).count
                Text("\(count) loaded \(count == 1 ? "post" : "posts")")
                if feedFilter != .all {
                    Button("Clear filter", systemImage: "xmark.circle") {
                        withAnimation(ModulaMotion.animation(.reveal, personality: app.appearance.motion, reduceMotion: reduceMotion)) { feedFilter = .all }
                    }
                }
                if defaultFeedFilterRaw == feedFilter.rawValue {
                    Button("Default filter", systemImage: "checkmark") {}
                        .disabled(true)
                } else {
                    Button("Open Home with \(feedFilter.title)", systemImage: "pin") {
                        defaultFeedFilterRaw = feedFilter.rawValue
                        app.navigation.flash("Home opens with \(feedFilter.title)", symbol: feedFilter.symbol)
                    }
                }
                if defaultFeedFilterRaw != HomeFeedFilter.all.rawValue {
                    Button("Reset to All", systemImage: "arrow.uturn.backward") {
                        defaultFeedFilterRaw = HomeFeedFilter.all.rawValue
                        feedFilter = .all
                    }
                }
            }
            Section {
                // The Edit Home row that wasted a line under the composer
                // is gone; customising lives here (and as the visible
                // sliders button on the Board and server feeds).
                Button("Customise Home", systemImage: "slider.horizontal.3") {
                    editingHome = true
                }
            }
        } label: {
            ModulaQuietTextTabActionLabel {
                HStack(spacing: ModulaQuietTextTabMetrics.actionContentSpacing) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .accessibilityHidden(true)
                    // The active filter by name, at every text size:
                    // the tabs scroll in the slot that is left, and
                    // at accessibility sizes these actions have
                    // their own line, so the name always has room.
                    // The name itself is the signal, in the accent;
                    // no dot and no capsule say it a second time.
                    if feedFilter != .all {
                        Text(feedFilter.title)
                    }
                }
            }
            .foregroundStyle(feedFilter == .all ? Color.primary : palette.accent)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Filters")
        .accessibilityValue(feedFilter.title)
        .accessibilityHint("Choose which posts this feed shows")
        .accessibilityIdentifier("home.filter.menu")
    }

    private var offlineBanner: some View {
        Label("Showing cached posts", systemImage: "wifi.slash")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("home.offline")
    }

    /// New: the pill says how many posts arrived and shows up to three of their authors.
    /// Tapping now also scrolls to the top (it used to only hide itself). Glass like Back to top,
    /// never the accent fill.
    private func newerPill(_ summary: HomeNewerSummary?) -> some View {
        let summary = summary ?? HomeNewerSummary(count: nil, authors: [])
        return ModulaFloatingPill(title: summary.title, symbol: summary.authors.isEmpty ? "arrow.up" : nil, identifier: "home.newer") {
            app.home.acknowledgeNewer(mode)
            ModulaTabReselect.post(.home)
        } leading: {
            if !summary.authors.isEmpty {
                HStack(spacing: -8) {
                    ForEach(summary.authors) { author in
                        ModulaAvatar(initials: author.initials, url: author.avatarURL, size: 22)
                            .overlay(Circle().strokeBorder(Color(uiColor: .systemBackground), lineWidth: 1.5))
                    }
                }
                .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(summary.authors.isEmpty ? summary.title : "\(summary.title) from \(summary.authors.map(\.displayName).joined(separator: ", "))")
        .accessibilityHint("Scrolls to the top")
    }

    /// A server feed (Video, Discover, Week Summary, …) in Home's feed
    /// slot: the same rows `FeedDetailView` renders, without its header —
    /// the segment (and the pill, when collapsed) already says which feed
    /// this is. The filter chips stay off: the feed is the filter. Post
    /// items still pass this feed's display options + muted words; the
    /// "Since your last visit" divider and friends-first ordering stay
    /// social-only, so a server feed follows the server's ranking as-is.
    private var serverFeedContent: some View {
        let detail = app.feeds.detailState(for: feedID)
        let showsPost = app.home.postVisibility(for: feedID)
        let visibleItems = detail.items.filter { item in
            if case .post(let post) = item.payload { return showsPost(post) }
            return true
        }
        return Group {
            switch detail.loadState {
            case .loading where detail.items.isEmpty:
                skeleton
                    .padding(.horizontal, ModulaLayout.contentInset)
            case .failed(let message) where detail.items.isEmpty:
                ModulaErrorState(message: message) {
                    Task { await app.feeds.refreshFeed(feedID) }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.top, 28)
                .accessibilityIdentifier("home.error")
            case _ where detail.items.isEmpty:
                if feedID == "video" {
                    // Honest and specific: this feed is only videos, so
                    // say what is missing and what will fill it — never a
                    // dressed-up placeholder.
                    ModulaEmptyState(
                        title: "No videos yet",
                        message: "When people you follow post videos, they will play here.",
                        symbol: "play.rectangle"
                    )
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.top, 20)
                    .accessibilityIdentifier("home.empty.video")
                } else if app.feeds.myFeedsState == .loaded, app.feeds.feed(id: feedID) == nil {
                    // No retry: this feed does not exist, so there is
                    // nothing to retry — a Try Again button here would be dead.
                    ModulaErrorState(message: "This feed does not exist.")
                        .padding(.horizontal, ModulaLayout.contentInset)
                        .padding(.top, 28)
                        .accessibilityIdentifier("home.error")
                } else {
                    ModulaEmptyState(
                        title: "Nothing here yet.",
                        message: "New posts will show up here.",
                        symbol: "rectangle.stack"
                    )
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.top, 20)
                    .accessibilityIdentifier("home.empty.\(feedID)")
                }
            case _ where visibleItems.isEmpty:
                ModulaEmptyState(
                    title: "Nothing matches this feed",
                    message: "Turn off a customise option in Feeds.",
                    symbol: "number"
                )
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.top, 20)
            default:
                if feedID == "video" {
                    // The Video feed presents video: posts render through
                    // Home's shared coordinator (the most visible video
                    // plays, the rest hold their posters) and reels
                    // become full-width playing cells.
                    FeedItemsTimeline(feedID: feedID, items: visibleItems, videoCoordinator: videoCoordinator, videoFirst: true)
                        .padding(.horizontal, ModulaLayout.contentInset)
                } else {
                    FeedItemsTimeline(feedID: feedID, items: visibleItems)
                        .padding(.horizontal, ModulaLayout.contentInset)
                }
            }
        }
    }

    @ViewBuilder
    private func feedContent(_ state: HomeModeState) -> some View {
        if isServerFeed {
            serverFeedContent
        } else if mode.requiresAuth && !app.auth.isSignedIn {
            signedOutFollowing
        } else {
            switch state.loadState {
            case .loading where state.items.isEmpty:
                skeleton
                    .padding(.horizontal, ModulaLayout.contentInset)
            case .failed(let message) where state.items.isEmpty:
                ModulaErrorState(message: message) {
                    Task { await app.home.refresh(mode, signedIn: app.auth.isSignedIn) }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.top, 28)
                .accessibilityIdentifier("home.error")
            case _ where app.home.visiblePosts(for: mode).isEmpty:
                Group {
                    if state.items.isEmpty {
                        emptyState
                    } else {
                        ModulaEmptyState(
                            title: "Nothing matches this feed",
                            message: "Turn off a customise option in Feeds.",
                            symbol: "number"
                        )
                        starvedLoadMore(state)
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.top, 20)
            default:
                // Perf: filter + resolve the feed once per body pass instead of three times.
                let visiblePosts = HomeFeedOrdering.friendsFirst(
                    app.home.visiblePosts(for: mode).filter(feedFilter.matches),
                    friendIDs: mode == .following ? [] : app.home.followingAuthorIDs(),
                    ownID: app.auth.account?.accountId
                )
                if visiblePosts.isEmpty {
                    ModulaEmptyState(title: "No \(feedFilter.title.lowercased()) yet", message: "Nothing loaded matches this filter.", symbol: feedFilter.symbol,
                                     primaryTitle: feedFilter == .all ? nil : "Show everything",
                                     primaryAction: feedFilter == .all ? nil : { feedFilter = .all },
                                     primaryIdentifier: "home.filter.clear")
                        .padding(.horizontal, ModulaLayout.contentInset)
                        .padding(.top, 20)
                    starvedLoadMore(state, errorRetryShown: true)
                }
                // Round 12 speed: row positions computed once per pass; each row's onAppear used to
                // scan the whole feed (firstIndex) to find what to prefetch next — O(n²) on long feeds.
                let rowIndex = Dictionary(visiblePosts.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
                // Round 42: one scan per pass for the "Since your last visit" divider (Following only:
                // For You is ranked, not chronological).
                let lastVisitID = mode == .following
                    ? HomeLastVisit.dividerID(in: visiblePosts.map { (id: $0.id, createdAt: $0.createdAt) }, cutoff: lastVisitCutoff)
                    : nil
                ForEach(visiblePosts) { post in
                    if post.id == lastVisitID, let lastVisitCutoff {
                        HomeLastVisitDivider(since: lastVisitCutoff)
                    }
                    let resolved = app.posts.resolved(post)
                    let ownership = app.postOwnership(for: resolved)
                    // Speed: the card's body only re-runs when this row's inputs change (post state,
                    // ownership, mode) — not on every unrelated feed body pass (chips, pills).
                    ModulaEquatableRow(key: HomeFeedRowKey(post: resolved, mode: mode, ownID: app.auth.account?.accountId, ownership: ownership)) {
                        PostCard(
                            post: resolved,
                            showsActionRail: ModulaPostMapper.map(resolved).isMediaFirst,
                            ownership: ownership,
                            onOpenPost: { openPost(resolved) },
                            onOpenAuthor: { openAuthor(resolved) },
                            onLike: {
                                if !resolved.liked { app.actingActor.celebrateEngagement(.like) }
                                Task { await app.home.toggleLike(resolved, mode: mode) }
                            },
                            onComment: {
                                openComments(resolved)
                            },
                            onRepost: {
                                app.actingActor.celebrateEngagement(.repost)
                                Task { await app.home.toggleRepost(resolved, mode: mode) }
                            },
                            onSave: {
                                if !resolved.saved { ModulaMascotEvent.post(.save) }
                                Task { await app.home.toggleSave(resolved, mode: mode) }
                            },
                            onShare: {
                                // Send button: always a sheet (Settings → Sharing picks Modula or iOS).
                                ModulaMascotEvent.post(.share)
                                PostSharing.send(resolved, app: app)
                            },
                            onContextAction: { action in
                                handlePostContext(action, post: resolved)
                            },
                            onOpenMedia: { _ in
                                app.navigation.open(.post(resolved.id, .root))
                            },
                            onOpenModule: { module in
                                app.navigation.push(.productHub(.module(module.id, .overview)))
                                HapticEngine.shared.play(.navigation)
                            },
                            videoCoordinator: videoCoordinator,
                            style: .immersive
                        )
                    }
                    .equatable()
                    // Swipe left = share, right = save. Nested PDF/media carousels keep paging.
                    .modifier(PostSwipeActions(
                        enabled: resolved.media.count <= 1,
                        warpTreatment: PostSwipeWarpPolicy.treatment(for: resolved),
                        saved: resolved.saved,
                        accent: app.appearance.liveAccent,
                        onSave: {
                            if !resolved.saved { ModulaMascotEvent.post(.save) }
                            Task { await app.home.toggleSave(resolved, mode: mode) }
                            app.navigation.flash(resolved.saved ? "Removed from Bookmarks" : "Saved to Bookmarks", symbol: resolved.saved ? "bookmark.slash" : "bookmark.fill")
                        },
                        onShare: {
                            ModulaMascotEvent.post(.share)
                            PostSharing.share(resolved, app: app)
                        }
,
                        onReact: {
                            if !resolved.liked { app.actingActor.celebrateEngagement(.like) }
                            Task { await app.home.toggleLike(resolved, mode: mode) }
                        },
                        onComment: { openComments(resolved) },
                        onRepost: {
                            app.actingActor.celebrateEngagement(.repost)
                            Task { await app.home.toggleRepost(resolved, mode: mode) }
                        },
                        onCopyLink: { PostSharing.copyLink(resolved, app: app) }
                    ))
                    .padding(.horizontal, ModulaLayout.postBleedGutter)
                    // Frameless rows sit still: no scroll-reveal scale or fade
                    // bending the hairlines, and no per-row visibility work.
                    .onAppear {
                        ModulaPerf.mark("firstFeedRow")
                        prefetchAhead(from: rowIndex[post.id], in: visiblePosts)
                        // Compare against the filtered list the user actually sees:
                        // the trigger rows used to come from raw `state.items`, so
                        // with a filter on they could be hidden and `loadMore`
                        // never fired at the end of the feed.
                        // Starved feeds belong to the bounded store
                        // loop, not this row; otherwise start
                        // `pagingTriggerDistance` rows out, so the
                        // request overlaps the scroll.
                        if visiblePosts.count >= HomeStore.starvedVisibleThreshold,
                           post.id == visiblePosts.suffix(HomeStore.pagingTriggerDistance).first?.id || post.id == visiblePosts.last?.id {
                            Task { await app.home.loadMore(mode) }
                        }
                    }
                }
                if mode != .forYou, state.loadState == .loaded, feedFilter == .all, !visiblePosts.isEmpty, visiblePosts.count < 3 {
                    HomeCatchUpSection(
                        excluding: Set(visiblePosts.map(\.id)),
                        onOpen: { openPost($0) }
                    )
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
                if state.loadState == .loaded, !state.hasMore, state.nextCursor == nil,
                   state.loadMoreError == nil, visiblePosts.count >= 3 {
                    HomeCaughtUpMarker(updated: state.lastRefresh) {
                        Task { await ModulaToastCenter.shared.runRefresh { await app.home.refresh(mode, signedIn: app.auth.isSignedIn) } }
                    }
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.top, 20)
                    // RootView reserves the tab bar + Tools row as scroll content
                    // margins, so the end of the feed needs no chrome maths here.
                    .padding(.bottom, 20)
                }
                if !visiblePosts.isEmpty, visiblePosts.count < HomeStore.starvedVisibleThreshold {
                    starvedLoadMore(state, errorRetryShown: true)
                }
                if state.loadState == .loadingMore {
                    // Enhancements-50: a post-shaped skeleton holds the slot the next page fills.
                    ModulaSkeletonRow(showsMedia: false)
                        .padding(.horizontal, ModulaLayout.contentInset)
                        .padding(.vertical, 12)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Loading more posts")
                        .accessibilityIdentifier("home.loading-more")
                }
                if state.loadState == .loaded, let message = state.loadMoreError {
                    VStack(spacing: 8) {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button {
                            HapticEngine.shared.play(.selection)
                            Task { await app.home.loadMore(mode) }
                        } label: {
                            Label("Retry", systemImage: "arrow.clockwise")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, ModulaSpacing.lg).frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .modulaPrimaryCTA()
                        .accessibilityLabel("Retry loading more posts")
                        .accessibilityIdentifier("home.load-more-retry")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                }
            }
        }
    }

    private var signedOutFollowing: some View {
        ContentUnavailableView {
            Label("Sign in to see Following", systemImage: "person.2")
        } description: {
            Text("Posts from people you follow appear here after you sign in.")
        } actions: {
            Button("Sign In") {
                app.navigation.requestAuthentication(returningTo: .home("following"))
                HapticEngine.shared.play(.navigation)
            }
            .buttonStyle(.modulaPrimary)
            .tint(.primary)
            .accessibilityIdentifier("home.sign-in")
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.top, 24)
    }

    private var emptyState: some View {
        Group {
            if mode == .following && app.auth.isSignedIn {
                VStack(spacing: ModulaSpacing.xs) {
                    Image(systemName: "moon.zzz")
                        .font(.title2.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("Your feed is quiet")
                        .font(.headline)
                    Text("Follow people to fill your Following feed.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: ModulaSpacing.sm) {
                        Button("Discover people") {
                            app.navigation.open(.discover(.people))
                            HapticEngine.shared.play(.navigation)
                        }
                        .buttonStyle(.modulaPrimary)
                        .tint(.primary)
                        .accessibilityIdentifier("home.empty.discover")
                        Button("See For You") {
                            app.navigation.replaceContext(with: .home(HomeMode.forYou.rawValue))
                            HapticEngine.shared.play(.navigation)
                        }
                        .buttonStyle(.modulaSecondary)
                        .accessibilityIdentifier("home.empty.for-you")
                    }
                    .padding(.top, ModulaSpacing.xxs)
                }
                .padding(.vertical, ModulaSpacing.sm)
                .padding(.horizontal, ModulaSpacing.md)
                .frame(maxWidth: .infinity)
            } else {
                ModulaEmptyState(
                    title: emptyTitle,
                    message: emptyMessage,
                    symbol: emptySymbol
                )
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, shellChromeMetrics.reservedBottomHeight + ModulaSpacing.xl)
        .accessibilityIdentifier("home.empty.\(mode.rawValue)")
    }

    private var emptyTitle: String {
        switch mode {
        case .following: "Your feed is quiet"
        case .forYou: "Nothing ranked yet"
        case .modules: "No module posts yet"
        }
    }

    private var emptyMessage: String {
        switch mode {
        case .following: "Follow people to fill your Following feed."
        case .forYou: "Public posts will show up here as ranking fills in."
        case .modules: "Module updates and announcements appear in this stream."
        }
    }

    private var emptySymbol: String {
        switch mode {
        case .following: "moon.zzz"
        case .forYou: "safari"
        case .modules: "shippingbox"
        }
    }

    private var skeleton: some View {
        // The shared post-shaped row, not three 220-280 pt grey slabs
        // with a fake action rail: a relaunch reads as posts loading,
        // at the height text posts actually take.
        VStack(alignment: .leading, spacing: 20) {
            ForEach(0..<3, id: \.self) { _ in
                ModulaSkeletonRow(showsMedia: false)
            }
        }
        .padding(.top, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading posts")
    }

    private var showsStoryTray: Bool {
        app.auth.isSignedIn || !app.stories.trayGroups.isEmpty
    }

    /// What the folded tray shows, and how many people it does not.
    struct FoldedStorySelection {
        /// Up to three avatars for the collapsed stack (unseen first).
        let stack: [StoryGroup]
        /// The named pills the expanded toolbar has room for.
        let pills: [StoryGroup]
        /// Everyone else with a story: every real (non-placeholder) tray
        /// group beyond the pills, never just the capped stack. One
        /// unseen person among many seen still leaves the seen people
        /// in this count, so the "+n" into Stories is honest and the
        /// route to the rest always exists.
        let remainder: Int
    }

    static func foldedStorySelection(from tray: [StoryGroup]) -> FoldedStorySelection {
        let real = tray.filter { !$0.isComposerPlaceholder }
        let unseen = real.filter { $0.ring == .unseen }
        let stack = Array((unseen.isEmpty ? real : unseen).prefix(3))
        let pills = Array(stack.prefix(2))
        return FoldedStorySelection(stack: stack, pills: pills, remainder: real.count - pills.count)
    }

    /// First name for a story pill; the whole name when it is one word,
    /// and never an empty pill for a blank display name.
    static func storyFirstName(_ displayName: String) -> String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? "Story"
    }

    private func openStory(_ group: StoryGroup) async {
        if let route = await app.stories.destination(for: group) {
            // Ring → full story zoom (and swipe down shrinks it back into the ring).
            ModulaHeroMorph.arm(ModulaHeroMorph.sourceID(scope: heroScope, kind: "story", key: group.id), for: route)
            app.navigation.push(route)
            HapticEngine.shared.play(.navigation)
        }
    }

    // MARK: Comments bubble

    private func openComments(_ post: SocialPost) {
        guard !commentsDismissing else { return }
        bubbleExpiry?.cancel()
        withAnimation(reduceMotion ? nil : .spring(duration: 0.3)) { commentsBubble = nil }
        lastCommentsPost = post
        commentsPost = post
        HapticEngine.shared.play(.contextOpen)
    }

    private func reopenComments(_ post: SocialPost) {
        HapticEngine.shared.play(.lightImpact)
        openComments(post)
    }

    private func collapseCommentsToBubble() {
        // The sheet dismiss animation (~0.4s) is still in flight when
        // onDismiss fires: ignore re-present attempts until it completes.
        commentsDismissing = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            commentsDismissing = false
        }
        guard let post = lastCommentsPost else { return }
        lastCommentsPost = nil
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.45, dampingFraction: 0.7)) {
            commentsBubble = post
        }
        bubbleExpiry?.cancel()
        bubbleExpiry = Task { @MainActor in
            try? await Task.sleep(for: .seconds(25))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { commentsBubble = nil }
        }
    }


    private func openPost(_ post: SocialPost) {
        app.postActions.ingest(post)
        app.navigation.open(.post(post.id, .root))
        HapticEngine.shared.play(.navigation)
    }

    private func openAuthor(_ post: SocialPost) {
        guard let author = post.author else { return }
        // Push onto the current Home stack — never hijack the Profile tab root.
        app.navigation.push(.profile(author.routeID, .overview))
        HapticEngine.shared.play(.navigation)
    }

    private func report(_ post: SocialPost, reason: ModulaReportCategory) {
        reportTarget = nil
        // Against the post itself, in a category the server accepts.
        // This sent the dialog's display string ("Harassment or
        // bullying") as the category, against the author, so
        // Greenfield refused every Home report.
        PostMenuExecutor.report(post, category: reason, ownership: app.postOwnership(for: post), app: app)
    }

    private func block(_ post: SocialPost) {
        blockTarget = nil
        guard let author = post.author else { return }
        Task {
            if await app.profile.block(profileID: author.id) {
                app.postActions.hideLocally(post)
                app.home.syncVisibleEngagement()
                app.navigation.flash("Blocked @\(author.handle)", symbol: "hand.raised")
            }
        }
    }

    private func handlePostContext(_ action: ModulaContextAction, post: SocialPost) {
        switch action.id {
        case "save":
            Task { await app.home.toggleSave(post, mode: mode) }
        case "save-collection":
            app.navigation.presented = .collectionPicker(postID: post.id)
            HapticEngine.shared.play(.contextOpen)
        case "copy-link":
            PostSharing.copyLink(post, app: app)
        case "share":
            app.navigation.presented = .universalShare(.post(
                id: post.id,
                authorName: post.author?.displayName,
                excerpt: post.text,
                hasMedia: !post.media.isEmpty
            ))
            Task { await app.postActions.recordShare(post) }
            HapticEngine.shared.play(.lightImpact)
        case "hide", "not-interested":
            // Find 164A: in-memory only, nothing learns from it.
            app.postActions.hideLocally(post)
            app.home.syncVisibleEngagement()
            app.navigation.flash(PostFeedbackTruth.postHiddenForNow, symbol: "eye.slash", actionTitle: "Undo") {
                app.postActions.unhideLocally(post)
                app.home.syncVisibleEngagement()
            }
        case "report":
            reportTarget = post
            HapticEngine.shared.play(.warning)
        case "spam":
            PostMenuExecutor.reportAction(action.id, post: post, ownership: app.postOwnership(for: post), app: app)
        case "follow-author":
            if let author = post.author {
                Task {
                    if await app.profile.follow(profileID: author.id, handle: author.handle) {
                        app.navigation.flash("Following @\(author.handle)", symbol: "person.badge.plus")
                    }
                }
            }
        case "mute-author":
            if let author = post.author {
                Task {
                    if await app.profile.mute(profileID: author.id) {
                        app.navigation.flash("Muted @\(author.handle)", symbol: "speaker.slash")
                    }
                }
            }
        case "block-author":
            blockTarget = post
            HapticEngine.shared.play(.warning)
        case "edit-post":
            app.navigation.open(.post(post.id, .edit))
        case "delete":
            Task {
                _ = await app.postActions.deletePost(post)
                app.home.syncVisibleEngagement()
            }
        default:
            break
        }
    }
}


// MARK: - Image prefetch (keeps the next cards' photos decoded before they scroll in)

extension HomeView {
    /// Uses the list the ForEach already built: recomputing `visiblePosts` (filter + resolve
    /// over the whole feed) on every row appearance was O(n²) while scrolling.
    fileprivate func prefetchAhead(from index: Int?, in items: [SocialPost]) {
        guard let index, index < items.count else { return }
        for next in items.dropFirst(index + 1).prefix(4) {
            // Speed: author avatars too (160 px matches ModulaAvatar's minimum decode), so the
            // header of the next card is ready before it scrolls in.
            if let url = next.author?.avatarURL {
                ModulaImagePrefetcher.prefetch(url: url, cacheKey: "avatar:\(url.path)", maximumPixelSize: 160, client: app.client)
            }
            // The card's actual media set and clearance, through the
            // card's own seams (review 6339124461): planning a lone
            // clearance-free item prefetched originals under a key the
            // carousel never asked for. Original-tier cards are not
            // prefetched at all; they load on screen.
            let canonical = ModulaPostMapper.map(next)
            let pages = ImmersivePostCard.mediaPages(canonical)
            guard !pages.isEmpty else { continue }
            // The frameless row overlays no chrome, so its clearance
            // is zero, and its media column is the avatar-offset
            // width -- the exact plan the card will draw.
            let clearance = PostMediaChromeClearance.zero
            for (index, attachment) in pages.prefix(2).enumerated() {
                // Round 12: video posters too, so a video card scrolls in with its
                // frame instead of a grey placeholder, from the 1,280 px
                // preview the post player actually asks for.
                if attachment.kind == .video {
                    ModulaImagePrefetcher.prefetch(url: attachment.previewURL ?? attachment.thumbnailURL, cacheKey: "media:\(attachment.id):poster-v2",
                                                   maximumPixelSize: 1_280, client: app.client)
                    continue
                }
                guard attachment.kind == .image,
                      let request = PostMediaAspectPolicy.prefetchImageRequest(
                        attachments: pages, index: index,
                        containerWidth: FramelessFeedPostPolicy.mediaWidth(rowWidth: UIScreen.main.bounds.width),
                        clearance: clearance, scale: UIScreen.main.scale)
                else { continue }
                ModulaImagePrefetcher.prefetch(
                    url: request.url,
                    cacheKey: request.cacheKey,
                    maximumPixelSize: request.maximumPixelSize,
                    client: app.client
                )
            }
        }
    }
}


// MARK: - Post swipe actions

/// Horizontal swipe on a feed post: left shares, right saves. The pan only begins for
/// clearly horizontal movement away from both screen edges (back-swipe + Edge Picker).
/// Nested horizontal scroll views (PDF pages, galleries) keep priority.
/// Disabled while a reaction/emoji picker is presented (`PostReactionPickerPresentedKey`).
///
/// Swipe-stick fixes (H-S1/H-S2/H-S3):
/// - H-S1: when the pan takes over a touch while the picker is open, the card's
///   scrub gesture may never deliver its onEnded close, which left the picker open
///   and the feed scroll-locked until a tap or the 10s watchdog. The pan now posts
///   `.modulaPostSwipeTookOver` so the card closes the picker deterministically.
/// - H-S2: the pan recognizes simultaneously with the feed ScrollView pan, and only
///   horizontal-dominant movement drives it, so a diagonal scroll cannot commit.
/// - H-S3: `offset` stays @State on purpose — it is a *rendered* value (the card
///   slides with the finger), unlike `heartFrame`, which is only read on tap and
///   could move to a reference box. The state lives in this modifier, not in the
///   card, so per-move writes re-run only the modifier body and `.offset` is
///   layout-neutral; the spring-back is a single state set, interpolated at render
///   time, not per-frame body re-runs.
struct PostSwipeActions: ViewModifier {
    var enabled: Bool
    /// What this card may do while it slides. The default is the safe
    /// one: a caller that has not audited its card never rasterises it.
    var warpTreatment: PostSwipeWarpPolicy.Treatment = .slideOnly
    var saved: Bool
    var accent: Color
    var onSave: () -> Void
    var onShare: () -> Void
    /// The other real post actions a swipe can be set to
    /// (Settings › Appearance › Engagement & Swipes). Nil where a call
    /// site has no such action: that direction then falls back to Off.
    var onReact: (() -> Void)? = nil
    var onComment: (() -> Void)? = nil
    var onRepost: (() -> Void)? = nil
    var onCopyLink: (() -> Void)? = nil
    @AppStorage("gestures.postSwipeActions") private var allowed = true
    private var engagement: EngagementPreferences { .shared }
    private func supported(_ choice: PostSwipeChoice) -> PostSwipeChoice {
        switch choice {
        case .react: onReact == nil ? .off : choice
        case .comment: onComment == nil ? .off : choice
        case .repost: onRepost == nil ? .off : choice
        case .copyLink: onCopyLink == nil ? .off : choice
        case .off, .save, .share: choice
        }
    }
    /// Swiping right (card moves right) reveals the leading cue.
    private var rightChoice: PostSwipeChoice { supported(engagement.swipeRight) }
    /// Swiping left reveals the trailing cue.
    private var leftChoice: PostSwipeChoice { supported(engagement.swipeLeft) }
    private var rightTint: Color { rightChoice.tint(accent: accent) }
    private var leftTint: Color { leftChoice.tint(accent: accent) }
    private func perform(_ choice: PostSwipeChoice) {
        switch choice {
        case .off: break
        case .save: onSave()
        case .share: onShare()
        case .react: onReact?()
        case .comment: onComment?()
        case .repost: onRepost?()
        case .copyLink: onCopyLink?()
        }
    }
    @AppStorage(ModulaEffectsIntensity.storageKey) private var intensityRaw = ModulaEffectsIntensity.fallback.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0
    /// The finger's height relative to the card's centre, so the
    /// liquid metal bends where the finger actually is.
    @State private var touchYFromCenter: CGFloat = 0
    /// The card's real place in the UIKit hierarchy. The swipe
    /// recognizer's own view may not be in it at all, which is
    /// why #805's scroll lock was handed an empty list -- see
    /// `PostSwipeScrollDiscovery`.
    @State private var anchorBox = PostSwipeAnchorBox()
    @State private var armed = false
    @State private var reactionPickerPresented = false
    /// True once this pan has posted the swipe-takeover close signal; reset on
    /// every terminal path so the next pan can post again.
    @State private var takeoverNotified = false
    /// Rest, finger, or spring home. The liquid-metal shader is mounted
    /// only in the last two, and only on a card the policy cleared:
    /// at rest there is no `visualEffect` in the tree at all, so the
    /// native Menu is never asked to draw into a filtered layer.
    @State private var warpPhase: PostSwipeWarpPolicy.Phase = .rest
    /// Which settle is current, so a spring a new finger interrupted
    /// cannot unmount the new finger's warp when its completion lands.
    @State private var settleGeneration = 0
    /// Everything durable the card below can be asked to remember,
    /// owned here because this modifier's identity never flips and
    /// the card's does, twice per swipe (see `PostCardSwipeState`).
    /// One box per row, for the row's whole life: the same lifetime
    /// the card's own `@State` had before the warp existed.
    @State private var cardState = PostCardSwipeState()
    private var threshold: CGFloat { PostGestureThresholds.swipeCommitDistance }
    /// The recognizer stays live while a reaction picker is up: disabling
    /// it then meant the takeover close below could never fire, so a
    /// latched picker also latched the swipe (2026-12-13 P0). The axis
    /// decision is the recognizer's, taken once from translation --
    /// no second dominance test here can dead-end a won swipe.
    private var swipeArmed: Bool { enabled && allowed && (rightChoice != .off || leftChoice != .off) }

    /// Tell the card to close the reaction picker (H-S1). Posted at most once per
    /// pan: the card owns `showsReactions` and this modifier cannot close it
    /// directly. Never commits anything — it only unsticks the feed.
    private func postSwipeTakeover() {
        guard !takeoverNotified else { return }
        takeoverNotified = true
        NotificationCenter.default.post(name: .modulaPostSwipeTookOver, object: nil)
    }

    func body(content: Content) -> some View {
        // One rendered offset for the slide and the warp, so the
        // metal can never bend on a card that is standing still
        // (Reduce Motion, or a reaction picker up).
        let renderedOffset = (reduceMotion || reactionPickerPresented) ? 0 : offset
        // The one effects budget: Settings, Effects, Off removes
        // the warp, Low Power pauses it, Reduce Motion (system or
        // Modula's extra reduction) never starts it.
        let reduced = ModulaEffectGate.reduceMotion(reduceMotion)
        let warpAllowed = ModulaEffectsBudget.resolve(
            intensity: .stored(intensityRaw), reduceMotion: reduced,
            lowPower: ModulaPowerMonitor.shared.lowPower).animated
        let warpMounted = PostSwipeWarpPolicy.isWarpMounted(
            phase: warpPhase, treatment: warpTreatment,
            effectsAllowed: warpAllowed, pickerPresented: reactionPickerPresented)
        let swipeProgress = PostSwipeLiquidMetalMetrics.progress(
            offset: renderedOffset, threshold: threshold)
        Group {
            if enabled && allowed {
                // Structurally absent at rest, on purpose. #805 kept
                // the `visualEffect` mounted with the shader disabled
                // (`isEnabled: abs(progress) > 0.001`) and Andrei's
                // phone still drew Apple's yellow cannot-draw
                // placeholder where the UIKit-backed Menu lives, on
                // every swipe-enabled post (2026-12-15 screenshots:
                // text, audio, document and PDF at rest; the two-media
                // post swipe never touches kept its normal ellipsis).
                // A disabled layer effect is therefore not a resting
                // state this card may use, and SwiftUI offers no
                // identity-preserving alternative: `visualEffect`
                // returns one concrete effect type, so an identity
                // effect at rest and a layer effect under the finger
                // cannot be two answers from one closure, and
                // `isEnabled` is the toggle the phone disproved.
                // The branch is inside this modifier, over its
                // content placeholder, and it flips once when a
                // horizontal finger wins and once when the spring
                // lands -- never per frame. Its two arms are distinct
                // structural identities, so the card is rebuilt on
                // each flip (review 6354604566): that is why nothing
                // durable lives in the card. Expanded text, the
                // translation block and its record, the spoiler, the
                // community-note rating and the photo retry are in
                // `cardState` above the branch and reach both arms
                // through the environment, so an expanded or
                // translated post keeps its height mid-finger; the
                // cards a remount could still hurt (video, PDF,
                // audio, polls, link cards) are the ones the policy
                // keeps out of the warp branch altogether. What a
                // rebuild can still drop is transient by
                // construction, and `PostCardSwipeState` names it.
                Group {
                    if warpMounted {
                        content
                            // Inside the filtered layer the Menu becomes
                            // its own label, drawn by SwiftUI: same
                            // ellipsis, same 44 pt frame, nothing
                            // UIKit-backed left to placeholder.
                            .environment(\.modulaPostSwipeRasterising, true)
                            // The card only, before it slides: the Save /
                            // Share cues live in the background below and
                            // stay crisp while the post bends.
                            .modifier(PostSwipeLiquidMetal(
                                progress: swipeProgress,
                                touchYFromCenter: touchYFromCenter,
                                saveTint: rightTint, shareTint: leftTint))
                    } else {
                        content
                    }
                }
                    .background {
                        PostSwipeAnchor(box: anchorBox)
                            .frame(width: 0, height: 0)
                            .accessibilityHidden(true)
                    }
                    // On the card, before it travels. `offset` is
                    // render-only and moves no layout, so an overlay
                    // applied after it stayed on the resting slot
                    // while the card slid out from under it -- the
                    // colour gathered across the slot and the cue
                    // area, not on the edge of the travelling video,
                    // PDF or audio card (review 6354604566). The
                    // Reduce Motion tint lives in the same overlay
                    // and travels with it, such as it is: that card
                    // is not offset at all. The Save / Share cues
                    // stay in the background after the offset, on
                    // the slot the card is leaving.
                    .overlay {
                        if reduceMotion, !reactionPickerPresented, abs(offset) > 8 {
                            (offset > 0 ? rightTint : leftTint).opacity(0.16 * min(abs(offset) / threshold, 1))
                                .allowsHitTesting(false)
                        } else if !warpMounted, warpPhase != .rest, warpAllowed,
                                  !reactionPickerPresented {
                            // A card that may not be rasterised still
                            // answers the finger: it slides whole, with
                            // the action's colour gathering on its
                            // leading edge. An overlay, never a filter,
                            // so a playing video or a PDF page is drawn
                            // by its own view throughout.
                            PostSwipeEdgeSheen(progress: swipeProgress,
                                               saveTint: rightTint, shareTint: leftTint)
                                .allowsHitTesting(false)
                        }
                    }
                    .offset(x: renderedOffset)
                    .background {
                        // The cue layer is given the card's whole
                        // frame, and the strip the card's whole
                        // height. It used to be a bare HStack whose
                        // height was the cue itself, with the mask's
                        // GeometryReader sized from that same stack:
                        // the strip began at the stack's top edge
                        // and the armed circle -- scaled past its
                        // layout frame, shadow above it -- was
                        // sliced flat where it crossed that edge,
                        // in both directions (Andrei's 2026-12-17
                        // 19:02 screenshots: the Save and Share
                        // circles cut at the top). Centred in the
                        // full card instead, circle, shadow and
                        // label all fit inside this post's own
                        // swipe layer, with nothing above it to
                        // bleed into. `PostSwipeCueMetrics` holds
                        // the numbers and the tests pin them.
                        GeometryReader { geo in
                            HStack {
                                if !reactionPickerPresented, offset > 0, rightChoice != .off {
                                    cue(rightChoice.symbol(saved: saved), rightChoice.cueTitle(saved: saved), rightTint, offset)
                                }
                                Spacer(minLength: 0)
                                if !reactionPickerPresented, offset < 0, leftChoice != .off {
                                    cue(leftChoice.symbol(saved: saved), leftChoice.cueTitle(saved: saved), leftTint, -offset)
                                }
                            }
                            .padding(.horizontal, PostSwipeCueMetrics.horizontalPadding)
                            .frame(width: geo.size.width, height: geo.size.height)
                            // A plain post paints no card, so an unmasked
                            // cue ghosted through the words themselves --
                            // the orange Save circle standing inside the
                            // post at small offsets (2026-12-17 video).
                            // The cue exists only in the strip the card
                            // has actually vacated. Reduce Motion moves
                            // no card, so there the cue stands whole
                            // beside the tint, as before.
                            .mask {
                                let strip = PostSwipeCueMetrics.stripRect(cardSize: geo.size, renderedOffset: renderedOffset)
                                Rectangle()
                                    .frame(width: strip.width, height: strip.height)
                                    .frame(width: geo.size.width, height: geo.size.height,
                                           alignment: renderedOffset > 0 ? .leading : .trailing)
                            }
                            .allowsHitTesting(false)
                        }
                    }
                    // Installed only in this branch, so `isEnabled`
                    // never flips false on a live recognizer: if this
                    // branch or the card goes away mid-swipe, the
                    // anchor's dismantle and the coordinator's deinit
                    // hand the feed back (see `PostSwipePan`).
                    .gesture(PostSwipePan(isEnabled: swipeArmed, anchorBox: anchorBox, onChange: changed, onEnd: ended))
            } else {
                content
            }
        }
        // Outside every conditional in this modifier, so the warp
        // branch, the plain branch and swipe switched off all hand
        // the card the one box.
        .environment(\.modulaPostCardSwipeState, cardState)
        .onPreferenceChange(PostReactionPickerPresentedKey.self) { presented in
            reactionPickerPresented = presented
            if presented {
                armed = false
                offset = 0
                restWarp()
            } else {
                takeoverNotified = false
            }
        }
        .onChange(of: enabled && allowed) { _, armedNow in
            // Swipe switched off, or the card gained a second medium,
            // mid-finger or mid-spring: the plain card is the whole
            // story, with no warp state left to resume later.
            if !armedNow {
                armed = false
                offset = 0
                restWarp()
            }
        }
    }

    /// Back to rest at once, invalidating any settle completion still
    /// on its way.
    private func restWarp() {
        settleGeneration += 1
        warpPhase = .rest
    }

    private func cue(_ symbol: String, _ title: String, _ tint: Color, _ reveal: CGFloat) -> some View {
        let p = min(reveal / threshold, 1)
        return VStack(spacing: PostSwipeCueMetrics.labelSpacing) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: PostSwipeCueMetrics.circleDiameter, height: PostSwipeCueMetrics.circleDiameter)
                .background(Circle().fill(tint).shadow(color: tint.opacity(0.5), radius: armed ? PostSwipeCueMetrics.armedShadowRadius : 3))
                .scaleEffect(reduceMotion ? 1 : (armed ? 1.12 : 0.6 + 0.4 * p))
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(tint)
        }
        .opacity(Double(p))
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.3, dampingFraction: 0.6), value: armed)
        .accessibilityHidden(true)
    }

    private func changed(_ translation: CGPoint, touchYFromCenter touchY: CGFloat) {
        // Picker is up and the finger is moving horizontally: the swipe pan owns
        // the touch now. Close the picker deterministically (H-S1) instead of
        // letting the pan die and the feed stay scroll-locked. Never moves the
        // card or arms a commit while the picker is presented.
        if reactionPickerPresented {
            if abs(translation.x) > PostGestureThresholds.dragActivationDistance {
                postSwipeTakeover()
            }
            return
        }
        // Only a finger the recognizer already decided was horizontal
        // reaches here, so this is the first moment a warp may mount.
        // A finger that catches the card mid-spring takes the phase
        // back and invalidates that spring's completion.
        if warpPhase != .dragging {
            settleGeneration += 1
            warpPhase = .dragging
        }
        if touchY != touchYFromCenter { touchYFromCenter = touchY }
        var dx = translation.x
        // A direction set to Off does not move the card.
        if (dx > 0 && rightChoice == .off) || (dx < 0 && leftChoice == .off) { dx = 0 }
        offset = PostGestureThresholds.swipeRenderedOffset(translationX: dx, threshold: threshold)
        let now = abs(dx) > threshold
        if now != armed {
            armed = now
            HapticEngine.shared.play(now ? .dragThreshold : .selection)
        }
    }

    private func ended(_ translation: CGPoint, _ velocity: CGPoint) {
        // Pan ended or was cancelled while the picker is up: the swipe pan took
        // the touch, so the card's scrub gesture may never deliver its onEnded
        // close. Close the picker deterministically (H-S1) and never commit
        // share/save from a cancelled or leftover pan.
        if reactionPickerPresented {
            postSwipeTakeover()
            armed = false
            offset = 0
            restWarp()
            takeoverNotified = false
            return
        }
        takeoverNotified = false
        let dx = translation.x
        // Only a finger the recognizer already decided was horizontal
        // reaches here; cancelled swipes arrive as zero and never commit.
        let commit = PostGestureArbitration.commits(translationX: dx, velocityX: velocity.x, threshold: threshold)
        if commit {
            perform(dx < 0 ? leftChoice : rightChoice)
        }
        armed = false
        // Find 43: the card leaves at the speed the finger left it. The
        // pan's velocity was already here for the commit decision and was
        // then thrown away, so a flick and a slow release sprang back
        // identically. Same response/damping as before, expressed as an
        // interpolating spring so it can carry that velocity; the units
        // conversion is the panel maths' (whole remaining distances per
        // second, clamped), not a second copy of it.
        // The warp (or the sheen) stays mounted through the settle:
        // `offset` is set to zero in this one animated change, so a
        // phase read from the state would unmount it on the first
        // settle frame and the metal would snap flat while the card
        // was still travelling. The Animatable progress unbends with
        // the card, and the completion -- generation-checked, so a
        // new finger or a picker in between wins -- is what returns
        // the card to rest, live Menu and all, once the spring has
        // logically completed and only its long tail is left. A cancelled pan
        // arrives here as zero translation and settles the same way.
        warpPhase = .settling
        settleGeneration += 1
        let generation = settleGeneration
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : Self.settleSpring(offset: offset, velocity: velocity.x),
                      completionCriteria: .logicallyComplete) {
            offset = 0
        } completion: {
            if settleGeneration == generation, warpPhase == .settling {
                warpPhase = .rest
            }
        }
    }

    /// Response 0.38 / damping 0.72 as stiffness and damping, with the
    /// release velocity in `interpolatingSpring` units.
    static func settleSpring(offset: CGFloat, velocity: CGFloat) -> Animation {
        .interpolatingSpring(stiffness: 273.44, damping: 23.81,
                             initialVelocity: Double(FullBodyPanelMath.relativeSpringVelocity(
                                progressVelocity: velocity, progress: offset, target: 0)))
    }
}

/// A weak handle on the card's anchor view, shared between the
/// anchor and the swipe recognizer. A reference box, not rendered
/// state: nothing draws differently when the view arrives.
@MainActor
final class PostSwipeAnchorBox {
    weak var view: UIView?
    /// The one scroll lock for this card, shared so the anchor
    /// can unlock it on dismantle -- the teardown hook
    /// `UIGestureRecognizerRepresentable` does not offer.
    let scrollLock = PostSwipeScrollLock()

    /// The card's state going away is a teardown too, wherever
    /// the last reference is released: `unlockFromTeardown`
    /// hops to the main actor if it has to, generation-checked.
    deinit { scrollLock.unlockFromTeardown() }
}

/// Zero-size, non-interactive, and really inside the card -- the
/// `ScrollTopHook` pattern. This is the view scroll discovery
/// starts from, because it is a true descendant of the feed that
/// scrolls the card; a `UIGestureRecognizerRepresentable`'s view
/// is promised no such thing.
private struct PostSwipeAnchor: UIViewRepresentable {
    var box: PostSwipeAnchorBox

    func makeCoordinator() -> Coordinator { Coordinator(box: box) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        box.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { box.view = view }

    /// The deterministic teardown for a swipe that never gets a
    /// terminal finger: this anchor lives in the same branch of
    /// the same card as the recognizer, so the card being
    /// removed or swipe being switched off mid-swipe dismantles
    /// it, and the feed is handed back here, on the main actor.
    /// `unlock()` is idempotent, so a cancelled finger or a
    /// deinitializer arriving as well changes nothing.
    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.box.scrollLock.unlock()
        if coordinator.box.view === view { coordinator.box.view = nil }
    }

    @MainActor
    final class Coordinator {
        let box: PostSwipeAnchorBox
        init(box: PostSwipeAnchorBox) { self.box = box }
    }
}

/// Whether a post card may be rasterised by the liquid-metal layer
/// effect, and when that effect may exist at all.
///
/// Apple is explicit that a view backed by UIKit may not render into
/// a filtered layer and shows a placeholder instead, and Andrei's
/// phone proved the resting half of it on 2026-12-15: #805 mounted
/// the `visualEffect` on every swipe-enabled card with the shader
/// disabled at zero progress, and the native Menu still drew as a
/// yellow square with a red prohibition sign at rest, while the
/// two-media post swipe never touches kept its normal ellipsis. So
/// the effect is absent at rest -- not disabled, absent -- and while
/// a finger or its spring is live it covers only a card audited to
/// be SwiftUI all the way down, with the Menu swapped for its own
/// SwiftUI label (see `modulaPostSwipeRasterising`).
///
/// The audit, from the frameless feed card every swipe call site
/// renders (`ImmersivePostCard`):
///
/// - Safe: byline, badges and affiliation, text and its translation
///   control, a ready single photo (`PostMediaAspectImage`, a
///   SwiftUI image or its shimmer), a quote and a shown community
///   note, and the action row. The context menu is an interaction,
///   not a drawn view, and the tap tracker and swipe anchor are
///   recognizers and a zero-size background outside the filter.
///   Safe to draw is not the whole audit, because mounting the
///   effect remounts the card: every durable choice on these cards
///   -- expanded text, the translation block and its finished
///   record, a revealed spoiler, a community-note rating, a photo
///   retry -- is hoisted into `PostCardSwipeState` above the
///   conditional, and what remains inside is transient or re-read
///   from geometry and the image cache on return.
/// - Never rasterised: video (`ModulaPlayerLayerView`, an
///   `AVPlayerLayer` representable, with a Menu and Pickers over
///   it), PDF (a horizontal scroll of rendered pages with a
///   `ProgressView` while the file lands), audio and documents
///   (players and download states, `ProgressView` included),
///   structured links and modules (the canonical renderer, whose
///   metadata chips are a horizontal scroll), a free-text web-link
///   card, articles and polls (live local state a remount could
///   drop), media still processing (a `ProgressView` stage), and
///   any set of more than one medium. Those cards slide whole with
///   an edge sheen instead -- stated plainly, they do not bend.
enum PostSwipeWarpPolicy {
    enum Treatment: Equatable, Sendable {
        /// Text, or one ready photo: the metal may bend it.
        case liquidMetal
        /// Everything else: slide and sheen, no filtered layer.
        case slideOnly
    }

    enum Phase: Equatable, Sendable {
        case rest
        case dragging
        case settling
    }

    /// The card's content, as plain facts so the rule is testable
    /// without a post, a finger or a GPU.
    struct Content: Equatable, Sendable {
        var mediaKinds: [AttachmentKind] = []
        /// The one medium is ready to draw, not still processing.
        var singleMediaReady = true
        var hasStructuredLink = false
        var hasWebLinkCard = false
        var hasModule = false
        var hasArticle = false
        var hasPoll = false
    }

    static func treatment(_ content: Content) -> Treatment {
        guard !content.hasStructuredLink, !content.hasWebLinkCard,
              !content.hasModule, !content.hasArticle, !content.hasPoll
        else { return .slideOnly }
        switch content.mediaKinds {
        case []:
            return .liquidMetal
        case [.image]:
            return content.singleMediaReady ? .liquidMetal : .slideOnly
        default:
            return .slideOnly
        }
    }

    /// The same rule from a real post, through the one attachment
    /// mapping the card itself renders, so a kind can never be read
    /// two ways. A quote or a shown community note changes nothing:
    /// both are SwiftUI text and images.
    static func treatment(for post: SocialPost) -> Treatment {
        let attachments = post.media.map(ModulaPostMapper.attachment)
        return treatment(Content(
            mediaKinds: attachments.map(\.kind),
            singleMediaReady: attachments.first?.resolvedRemoteState == .ready,
            hasStructuredLink: post.link != nil,
            // The rich card PostBody draws for a free-text link, read
            // a little wider than PostBody reads it: this scans the
            // raw text, PostBody redacts hidden content first, so a
            // link that lives only inside a spoiler slides instead
            // of bending. Conservative on purpose -- the policy may
            // refuse a card the card would have drawn plainly, never
            // clear one carrying a link card.
            hasWebLinkCard: post.link == nil && post.media.isEmpty
                && post.text.flatMap { ModulaLinkDetector.firstWebURL(in: $0) } != nil,
            hasModule: post.module != nil,
            hasArticle: post.article != nil,
            hasPoll: post.poll != nil))
    }

    /// The one mount decision. Rest never mounts, whatever the card;
    /// a finger and its spring mount only a cleared card, only while
    /// the effects budget allows animation (Effects Off, Low Power
    /// and Reduce Motion all resolve to not animated), and never
    /// under a reaction picker.
    static func isWarpMounted(phase: Phase, treatment: Treatment,
                              effectsAllowed: Bool, pickerPresented: Bool) -> Bool {
        phase != .rest && treatment == .liquidMetal
            && effectsAllowed && !pickerPresented
    }
}

/// Pure caps for the liquid metal, so the warp's limits are
/// testable without a finger or a GPU.
enum PostSwipeLiquidMetalMetrics {
    /// Past the commit threshold the card rubber-bands; the metal
    /// may bend a little further with it, and no more.
    static let maximumProgress: CGFloat = 1.2
    /// The shader's displacement bound, with headroom: about
    /// 14 pt of lead and wave sideways, 10 pt of pinch.
    static let maxSampleOffset = CGSize(width: 16, height: 12)

    /// Signed progress: right (Save) positive, left (Share)
    /// negative, 1 at the commit threshold.
    static func progress(offset: CGFloat, threshold: CGFloat) -> CGFloat {
        guard threshold > 0, offset.isFinite else { return 0 }
        return min(max(offset / threshold, -maximumProgress), maximumProgress)
    }
}

/// Liquid metal on the one post being swiped (Andrei, 2026-12-15):
/// `modulaPostLiquidMetal`, a single layer pass that bends the
/// card towards the direction of travel, centred on the finger,
/// with the action's colour in the sheen -- orange for Save, the
/// accent for Share.
///
/// Mounted only while a horizontal finger or its spring is live,
/// and only on a card `PostSwipeWarpPolicy` cleared, with the Menu
/// already swapped for its SwiftUI label. There is no `isEnabled`
/// resting state here: a mounted-but-disabled layer effect is what
/// drew Apple's yellow placeholder over the Menu on Andrei's phone,
/// so at rest this modifier is not in the tree at all.
///
/// `Animatable` on purpose, like `LockDissolve`: the spring back
/// sets `offset` to zero in one animated state change, so a shader
/// argument read straight from that state would snap to flat while
/// the card was still travelling. Interpolating the progress here
/// means the metal unbends with the card; the shader itself is
/// identity at zero, and the settle completion unmounts it.
private struct PostSwipeLiquidMetal: ViewModifier, @MainActor Animatable {
    var progress: CGFloat
    var touchYFromCenter: CGFloat
    var saveTint: Color
    var shareTint: Color
    var animatableData: CGFloat { get { progress } set { progress = newValue } }

    func body(content: Content) -> some View {
        let progress = progress
        let touchY = touchYFromCenter
        let saveTint = saveTint
        let shareTint = shareTint
        content.visualEffect { view, proxy in
            view.layerEffect(
                ShaderLibrary.modulaPostLiquidMetal(
                    .float2(proxy.size),
                    .float(Float(progress)),
                    .float(Float(touchY)),
                    .color(saveTint),
                    .color(shareTint)),
                maxSampleOffset: PostSwipeLiquidMetalMetrics.maxSampleOffset)
        }
    }
}

/// The honest fallback for a card that may not be rasterised: no
/// bend, no filter, just the action's colour gathering on the edge
/// the card is being pulled towards, over a card that slides whole
/// and keeps drawing its own video, PDF pages or player. Animatable
/// for the same reason the metal is: the spring sets `offset` to
/// zero at once, and the sheen must fade with the travel, not with
/// the state change.
private struct PostSwipeEdgeSheen: View, @MainActor Animatable {
    var progress: CGFloat
    var saveTint: Color
    var shareTint: Color
    var animatableData: CGFloat { get { progress } set { progress = newValue } }

    var body: some View {
        let amount = min(abs(progress), 1)
        let tint = progress > 0 ? saveTint : shareTint
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0.55),
                .init(color: tint.opacity(0.20 * amount), location: 1)
            ],
            startPoint: progress > 0 ? .leading : .trailing,
            endPoint: progress > 0 ? .trailing : .leading)
        .opacity(progress == 0 ? 0 : 1)
        .accessibilityHidden(true)
    }
}

/// The post swipe, rebuilt on the 2026-12-13 P0 rules (see
/// PostGestureArbitration). Not a UIPanGestureRecognizer: a pan in a
/// scroll view's subtree must either fight the scroll pan or wait for
/// it to fail, and the old failure requirement misclassified the
/// vertical feed as a horizontal gallery, so the swipe never began.
/// This is a zero-duration UIKit long-press that recognizes alongside
/// everything, decides its axis once from translation, and then:
///
/// - vertical or diagonal: it does nothing at all, for the whole
///   finger, so the feed scrolls exactly as if the card were plain;
/// - horizontal, away from both shell edges, not starting inside a
///   real horizontal gallery (PDF pages, media carousels): it drives
///   the card and holds every enclosing scroll view still for the
///   rest of that one finger (`PostSwipeScrollLock`: the scroll
///   pans themselves are cancelled, not just `isScrollEnabled`,
///   which the already-recognised feed pan and SwiftUI's own
///   `.scrollDisabled` between them undid on Andrei's phone),
///   restoring them on every terminal path -- end, cancel and
///   failure, and teardown without any of those. The SDK's
///   `UIGestureRecognizerRepresentable` has no dismantle hook
///   and this recognizer is only installed while armed, so a
///   card removed or a branch flipped mid-swipe never sees
///   `isEnabled` go false and may never be cancelled: the
///   anchor's `dismantleUIView` (same branch, same card)
///   unlocks deterministically, and the coordinator's and the
///   lock's deinitializers unlock again idempotently -- the
///   display link's target is weak, so they can run -- so
///   scrolling can never latch off.
///
/// Which scroll views those are is decided at the touch's start,
/// from the card's UIKit anchor and the window's hit test, never
/// from this recognizer's view (`PostSwipeScrollDiscovery` says
/// why: that walk is what left #805 holding nothing on Andrei's
/// phone). The offsets pinned are still the ones found when
/// horizontal wins, so the few points the feed may have drifted
/// while the axis was undecided are kept, not jumped back.
struct PostSwipePan: UIGestureRecognizerRepresentable {
    var isEnabled: Bool = true
    var anchorBox: PostSwipeAnchorBox
    var onChange: (CGPoint, CGFloat) -> Void
    var onEnd: (CGPoint, CGPoint) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(scrollLock: anchorBox.scrollLock)
    }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0
        recognizer.allowableMovement = .greatestFiniteMagnitude
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = context.coordinator
        recognizer.isEnabled = isEnabled
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        if !isEnabled { context.coordinator.unlockScroll() }
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let coordinator = context.coordinator
        let anchor = anchorBox.view
        let location = recognizer.location(in: anchor?.window ?? recognizer.view?.window)
        switch recognizer.state {
        case .began:
            coordinator.begin(at: location, anchor: anchor, recognizerView: recognizer.view)
        case .changed:
            if let translation = coordinator.track(location, anchor: anchor) {
                onChange(translation, coordinator.touchYFromCenter)
            }
        case .ended:
            let result = coordinator.finish(at: location)
            if let result { onEnd(result.translation, result.velocity) }
        case .cancelled, .failed:
            // A cancelled swipe never commits, and the scroll view it
            // was holding is always handed back.
            if coordinator.finish(at: location) != nil { onEnd(.zero, .zero) }
        default:
            break
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private var start: CGPoint?
        private var axis: PostGestureArbitration.Axis = .undecided
        private var rejected = false
        private var lastLocation: CGPoint?
        private var lastTime: TimeInterval = 0
        private var velocity: CGPoint = .zero
        /// The card's one scroll lock, shared with the anchor so
        /// its dismantle can hand the feed back too: the scroll
        /// views this finger is holding still, from the moment
        /// horizontal won until this finger -- or this card --
        /// ends.
        private let scrollLock: PostSwipeScrollLock
        /// What discovery found at the touch's start, before the
        /// card or the feed had moved: the list to hold if this
        /// finger turns out horizontal.
        private var capturedScrollViews: [UIScrollView] = []
        private var retriedDiscovery = false
        /// The finger's height relative to the card's centre, for
        /// the liquid metal. The anchor sits at that centre, so
        /// this needs no card geometry of its own; no anchor, no
        /// offset, and the metal bends around the middle.
        private(set) var touchYFromCenter: CGFloat = 0

        init(scrollLock: PostSwipeScrollLock) { self.scrollLock = scrollLock }

        /// No dismantle hook exists for a gesture representable,
        /// so release is this coordinator's teardown: if SwiftUI
        /// drops it mid-swipe without a cancelled finger, the
        /// feed is still handed back. Idempotent with the
        /// anchor's dismantle, whichever runs first.
        deinit { scrollLock.unlockFromTeardown() }

        func begin(at location: CGPoint, anchor: UIView?, recognizerView: UIView?) {
            unlockScroll()
            capturedScrollViews = []
            retriedDiscovery = false
            start = location
            axis = .undecided
            velocity = .zero
            lastLocation = location
            lastTime = Date().timeIntervalSinceReferenceDate
            let window = anchor?.window ?? recognizerView?.window
            let hit = window?.hitTest(location, with: nil)
            capturedScrollViews = PostSwipeScrollDiscovery.scrollViews(anchor: anchor, hit: hit)
            touchYFromCenter = anchor.map {
                location.y - $0.convert(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY), to: nil).y
            } ?? 0
            let width = window?.bounds.width ?? 0
            rejected = width <= 0
                || PostGestureArbitration.startIsExcluded(x: location.x, windowWidth: width)
                || PostSwipeScrollDiscovery.startsInHorizontalGallery(
                    location, anchor: anchor, hit: hit, fallbackRoot: recognizerView)
        }

        /// The card's translation while this finger is a horizontal
        /// swipe, nil while undecided, rejected, or scrolling's.
        func track(_ location: CGPoint, anchor: UIView?) -> CGPoint? {
            guard !rejected, let start else { return nil }
            let now = Date().timeIntervalSinceReferenceDate
            if let lastLocation, now - lastTime > 0.001 {
                velocity = CGPoint(x: (location.x - lastLocation.x) / (now - lastTime),
                                   y: (location.y - lastLocation.y) / (now - lastTime))
            }
            lastLocation = location
            lastTime = now
            let translation = CGSize(width: location.x - start.x, height: location.y - start.y)
            axis = PostGestureArbitration.axis(translation: translation, current: axis)
            guard axis == .horizontal else { return nil }
            if !scrollLock.isLocked {
                if capturedScrollViews.isEmpty, !retriedDiscovery {
                    // Nothing at the touch's start -- the anchor
                    // may only have reached the hierarchy since.
                    // One more look, from the same start point,
                    // rather than a swipe that never holds the
                    // feed; never a discovery per frame.
                    retriedDiscovery = true
                    capturedScrollViews = PostSwipeScrollDiscovery.scrollViews(
                        anchor: anchor, hit: anchor?.window?.hitTest(start, with: nil))
                }
                scrollLock.lock(capturedScrollViews)
            } else {
                scrollLock.reassert()
            }
            return CGPoint(x: translation.width, y: translation.height)
        }

        func finish(at location: CGPoint) -> (translation: CGPoint, velocity: CGPoint)? {
            defer {
                unlockScroll()
                capturedScrollViews = []
                retriedDiscovery = false
                start = nil
                axis = .undecided
                rejected = false
                velocity = .zero
            }
            guard !rejected, axis == .horizontal, let start else { return nil }
            return (CGPoint(x: location.x - start.x, y: location.y - start.y), velocity)
        }

        func unlockScroll() { scrollLock.unlock() }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// Collapsed comments: a glass bubble that floats over Home until tapped or dismissed.
struct CommentsFloatingBubble: View {
    let post: SocialPost
    var accent: Color
    var onOpen: () -> Void
    var onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag: CGSize = .zero

    var body: some View {
        Button(action: onOpen) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(Circle().fill(accent.gradient))
                    .modulaGlass(in: Circle(), interactive: true, tint: nil)
                    .shadow(color: accent.opacity(0.45), radius: 14, y: 6)
                if post.replyCount > 0 {
                    Text(post.replyCount > 99 ? "99+" : "\(post.replyCount)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(.red))
                        .offset(x: 6, y: -4)
                }
            }
        }
        .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
        .offset(drag)
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { drag = $0.translation }
                .onEnded { value in
                    // Fling it away to dismiss; otherwise it springs home.
                    if abs(value.translation.width) > 90 || value.translation.height > 90 {
                        onClose()
                    }
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.3)) { drag = .zero }
                }
        )
        .contextMenu {
            Button("Open comments", systemImage: "bubble.left.and.bubble.right", action: onOpen)
            Button("Dismiss", systemImage: "xmark", action: onClose)
        }
        .accessibilityLabel("Comments, \(post.replyCount)")
        .accessibilityHint("Reopens the comments you were reading")
        .accessibilityAction(named: "Dismiss", onClose)
        .accessibilityIdentifier("home.comments.bubble")
    }
}


/// Short feed? Fill the space with suggested posts from For You (already-fetched data, no new endpoint).
private struct HomeCatchUpSection: View {
    let excluding: Set<SocialPostID>
    var onOpen: (SocialPost) -> Void
    @Environment(AppEnvironment.self) private var app

    private var posts: [SocialPost] {
        Array(app.home.visiblePosts(for: .forYou)
            .filter { !excluding.contains($0.id) }
            .filter { post in
                guard let a = post.author else { return false }
                // Never suggest the person to themselves. The one
                // ownership source knows the account id, primary
                // handle, acting identity, owned identities and pages
                // even before the own identity finishes loading --
                // the loaded-handle-only check suggested Andrei to
                // Andrei whenever it had not.
                if app.postOwnership(for: post).isOwn { return false }
                if let own = app.profile.ownProfile,
                   own.actorID == a.id || own.handle.caseInsensitiveCompare(a.handle) == .orderedSame { return false }
                if ModulaFixtureFilter.isFixture(name: a.displayName, handle: a.handle) { return false }
                return !(post.text ?? "").isEmpty || !post.media.isEmpty
            }
            .prefix(5))
    }

    var body: some View {
        // Round 42 speed: `posts` filters the whole For You feed; it used to run twice per pass
        // (isEmpty + ForEach). Evaluated once now.
        let posts = self.posts
        return VStack(alignment: .leading, spacing: 10) {
            // No header over nothing: "Catch up · Suggested for you" sat
            // above an empty section whenever For You had nothing new.
            if !posts.isEmpty {
                ModulaSectionHeader(title: "Catch up", subtitle: "Suggested for you")
            }
            ForEach(posts) { post in
                Button { onOpen(post) } label: {
                    HStack(alignment: .top, spacing: 10) {
                        ModulaAvatar(
                            initials: post.author?.initials ?? "?",
                            url: post.author?.avatarURL,
                            size: 34,
                            name: post.author?.displayName
                        )
                        VStack(alignment: .leading, spacing: 3) {
                            Text(post.author?.displayName ?? "modula")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            if let text = post.text, !text.isEmpty {
                                Text(ModulaRichText.attributed(text, revealSpoilers: false))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        Spacer(minLength: 0)
                        if let thumb = post.media.lazy.compactMap({ $0.thumbnailURL ?? $0.previewURL ?? $0.url }).first {
                            ModulaDownsampledImage(url: thumb, pointSize: 56)
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .accessibilityHidden(true)
                        }
                    }
                    .padding(12)
                    .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
                }
                .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: nil))
            }
        }
        .task { await app.home.loadIfNeeded(.forYou, signedIn: app.auth.isSignedIn) }
        .accessibilityIdentifier("home.catch-up")
    }
}

/// Home feed filter chips. Every case filters on fields the feed API already returns.
enum HomeFeedFilter: String, CaseIterable, Identifiable {
    case all, media, video, links, modules, text
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "All"
        case .media: "Photos"
        case .video: "Videos"
        case .links: "Links"
        case .modules: "Modules"
        case .text: "Thoughts"
        }
    }
    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .media: "photo.on.rectangle"
        case .video: "play.rectangle"
        case .links: "link"
        case .modules: "shippingbox"
        case .text: "text.quote"
        }
    }
    func matches(_ post: SocialPost) -> Bool {
        switch self {
        case .all: true
        case .media: post.hasMedia && !(post.kind == .video || post.kind == .movie)
        case .video: post.kind == .video || post.kind == .movie
        case .links: post.link != nil
        case .modules: post.module != nil
        case .text: !post.hasMedia && post.link == nil && post.module == nil
        }
    }
}


// MARK: - Moliboo greeting (time of day + on-device streak from MascotProgressStore)

enum HomeMolibooGreeting {
    static func mood(hour: Int, streak: Int) -> String {
        if streak >= 7 { return "A whole week together. Your Moliboo is glowing." }
        if streak >= 3 { return "\(streak) days in a row. Keep it going." }
        switch hour {
        case 5..<12: return "Fresh start. What will you build today?"
        case 12..<17: return "Build. Create. Explore."
        case 17..<21: return "Golden hour. Catch up with your people."
        default: return "Winding down. Your Moliboo is getting sleepy."
        }
    }
    /// Bundled sprout art per part of the day.
    static func sprout(hour: Int) -> String {
        switch hour {
        case 5..<12: "SproutSticker01_15_fitness"
        case 12..<17: "SproutBuilder"
        case 17..<21: "SproutSticker01_07_music_producer"
        default: "SproutSticker01_29_meditation"
        }
    }
}

// MARK: - Friends-first ordering
//
// Accounts the viewer follows are taken from the authors in the loaded Following feed (no
// separate follow-graph route is cached on device). Their posts from the last 24 hours move to
// the top, keeping server order within each group.
enum HomeFeedOrdering {
    static func friendsFirst(_ posts: [SocialPost], friendIDs: Set<String>, ownID: String?, now: Date = .now) -> [SocialPost] {
        guard !friendIDs.isEmpty else { return posts }
        let cutoff = now.addingTimeInterval(-86_400)
        var fresh: [SocialPost] = []
        var rest: [SocialPost] = []
        for post in posts {
            if let id = post.author?.id, id != ownID, friendIDs.contains(id), post.createdAt > cutoff { fresh.append(post) } else { rest.append(post) }
        }
        return fresh + rest
    }
}

// MARK: - Customisable quick actions

enum HomeQuickAction: String, CaseIterable, Identifiable {
    case write, create, vault, moliboos, browse, reels, messages, modules, saved
    static let storageKey = "home.quickActions"
    static let defaultRaw = "write,create,vault,moliboos,browse"
    static let maxCount = 5
    var id: String { rawValue }
    var title: String {
        switch self {
        case .write: "Write"
        case .create: "Create"
        case .vault: "Vault"
        case .moliboos: "Moliboos"
        case .browse: "Browse"
        case .reels: "Reels"
        case .messages: "Messages"
        case .modules: "Modules"
        case .saved: "Saved"
        }
    }
    var symbol: String {
        switch self {
        case .write: "square.and.pencil"
        case .create: "sparkles"
        case .vault: "doc.text"
        case .moliboos: "pawprint"
        case .browse: "safari"
        case .reels: "play.rectangle"
        case .messages: "message"
        case .modules: "shippingbox"
        case .saved: "bookmark"
        }
    }
    static func decode(_ raw: String) -> [HomeQuickAction] {
        let items = raw.split(separator: ",").compactMap { HomeQuickAction(rawValue: String($0)) }
        return items.isEmpty ? decode(defaultRaw) : Array(items.prefix(maxCount))
    }
}

struct HomeQuickActionEditor: View {
    @Binding var raw: String
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var app
    private var selected: [HomeQuickAction] { HomeQuickAction.decode(raw) }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(HomeQuickAction.allCases) { item in
                        let on = selected.contains(item)
                        Button {
                            var list = selected
                            if on { if list.count > 1 { list.removeAll { $0 == item } } }
                            else if list.count < HomeQuickAction.maxCount { list.append(item) }
                            raw = list.map(\.rawValue).joined(separator: ",")
                            HapticEngine.shared.play(.selection)
                        } label: {
                            HStack {
                                Label(item.title, systemImage: item.symbol).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(on ? app.appearance.liveAccent : .secondary)
                            }
                            .frame(minHeight: 44)
                        }
                        .disabled(!on && selected.count >= HomeQuickAction.maxCount)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                } footer: {
                    Text("Pick up to \(HomeQuickAction.maxCount). Saved on this iPhone.")
                }
            }
            .navigationTitle("Quick actions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Reset") { raw = HomeQuickAction.defaultRaw } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

// MARK: - Today card (feature-flagged; game-systems routes are not live)

enum HomeTodayFlags {
    static let key = "dev.home.today"
    /// Off by default until the game-systems routes (daily quests, buffs) exist on GreenField.
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: key) }
}

/// Hook for the upcoming game-systems API. Returns nil until a route exists, so the card never
/// invents quests or buffs.
struct HomeTodaySnapshot: Equatable {
    struct Quest: Identifiable, Equatable { let id: String; let title: String; let progress: Int; let goal: Int }
    struct Buff: Identifiable, Equatable { let id: String; let title: String; let endsAt: Date }
    var quests: [Quest]
    var buffs: [Buff]
}

enum HomeTodayProvider {
    static func load(client: GreenfieldClient) async -> HomeTodaySnapshot? { nil }
}

struct HomeTodayCard: View {
    @Environment(AppEnvironment.self) private var app
    @State private var snapshot: HomeTodaySnapshot?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Today", systemImage: "sun.max.fill")
                    .font(.headline)
                    .symbolRenderingMode(.multicolor)
                Spacer()
                Label("\(MascotProgressStore.shared.streak)", systemImage: "flame.fill")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.orange)
                    .accessibilityLabel("\(MascotProgressStore.shared.streak)-day streak")
            }
            if let snapshot, !(snapshot.quests.isEmpty && snapshot.buffs.isEmpty) {
                ForEach(snapshot.quests) { quest in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(quest.title).font(.subheadline.weight(.semibold))
                        ProgressView(value: Double(quest.progress), total: Double(max(quest.goal, 1))).tint(.primary)
                    }
                }
                ForEach(snapshot.buffs) { buff in
                    Label(buff.title, systemImage: "bolt.fill").font(.caption)
                }
            } else {
                Text("Daily quests and active buffs appear here when Moliboo game systems launch.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false, specular: true)
        .task { snapshot = await HomeTodayProvider.load(client: app.client) }
        .accessibilityIdentifier("home.today")
    }
}


/// End of the loaded feed: nothing older to page in.
struct HomeCaughtUpMarker: View {
    var updated: Date? = nil
    var onRefresh: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Capsule().fill(Color.primary.opacity(0.12)).frame(height: 1)
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.primary)
                    .accessibilityHidden(true)
                Capsule().fill(Color.primary.opacity(0.12)).frame(height: 1)
            }
            Text("You’re all caught up")
                .font(.headline)
            Text("You’ve seen everything new in this feed.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let updated {
                Text("Updated \(updated.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityIdentifier("home.caughtup.updated")
            }
            Button {
                HapticEngine.shared.play(.selection)
                onRefresh()
            } label: {
                Label("Check for new posts", systemImage: "arrow.clockwise")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .modulaGlass(in: Capsule(), interactive: true)
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.caughtup.refresh")
        }
        .frame(maxWidth: .infinity)
        // Its own glass card, so it never reads as ghost text drifting under the bottom bars.
        .padding(.vertical, 16)
        .padding(.horizontal, 12)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.caughtup")
    }
}


/// "What's waiting" chips in the Home greeting. Only non-zero counts show; each opens its place.
struct HomeGlanceChips: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let chats = app.messaging.accountUnreadCount ?? 0
        let alerts = app.activity.state(for: .all).unreadCount ?? 0
        let stories = app.stories.trayGroups.reduce(0) { $0 + ((!$1.isOwn && $1.hasStories && $1.ring == .unseen) ? 1 : 0) }
        if chats + alerts + stories > 0 {
            HStack(spacing: 6) {
                if chats > 0 { chip("\(chats) chat\(chats == 1 ? "" : "s")", symbol: "bubble.left.fill", id: "chats") { app.navigation.open(.messages(.inbox)) } }
                if alerts > 0 { chip("\(alerts) alert\(alerts == 1 ? "" : "s")", symbol: "bell.fill", id: "alerts") { app.navigation.open(.activity(.all)) } }
                if stories > 0 { chip("\(stories) stor\(stories == 1 ? "y" : "ies")", symbol: "circle.dashed", id: "stories") { app.navigation.open(.stories(.root)) } }
            }
            .accessibilityIdentifier("home.glance")
        }
    }

    private func chip(_ title: String, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.navigation)
            action()
        } label: {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .modulaGlass(in: Capsule(), interactive: true, tint: .black.opacity(0.30))
                // 44 pt to tap, 26 pt to look at.
                .frame(minHeight: ModulaLayout.minimumTouch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.glance.\(id)")
    }
}


/// "What's on your mind?" entry: one tap to the composer, or straight to photo / video.
private struct HomeComposerPrompt: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.modulaHeroScope) private var heroScope
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.modulaContrastTransparency) private var inAppContrastTransparency
    @Environment(\.accessibilityShowBorders) private var showBorders
    @State private var showsArticleEditor = false

    /// One hero source for the whole row, shared by its text, photo and
    /// video taps. Home mounts this prompt once (the signed-in composer
    /// section of its one LazyVStack), and the scope still comes from the
    /// environment, exactly as every other hero caller does it.
    private static let heroKind = "home-composer"
    private static let heroKey = "pill"

    /// The shared glass kit's accessibility answer, without the glass:
    /// increased contrast from either source, or Show Borders for a row
    /// full of buttons. Normal appearance stays borderless.
    private var needsAccessibilityBorder: Bool {
        ModulaGlassAccessibility.resolve(systemReduceTransparency: systemReduceTransparency,
                                         systemContrast: systemContrast,
                                         inApp: inAppContrastTransparency).increasedContrast
            || showBorders
    }

    var body: some View {
        HStack(spacing: 4) {
            avatar
                .padding(.trailing, 4)
            Button {
                open(.post)
            } label: {
                // The longest placeholder that fits whole beside the
                // avatar and four 44 pt controls, never a mid-word
                // ellipsis (2026-12-17 video).
                ViewThatFits(in: .horizontal) {
                    Text(HomeVideoLayout.composerPlaceholders[0]).fixedSize(horizontal: true, vertical: false)
                    Text(HomeVideoLayout.composerPlaceholders[1]).fixedSize(horizontal: true, vertical: false)
                    Text(HomeVideoLayout.composerPlaceholders[2]).fixedSize(horizontal: true, vertical: false)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("What’s on your mind?")
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.composer.prompt")
            icon("photo.on.rectangle", "Photo", .photo)
            icon("video", "Video", .video)
            Button {
                showsArticleEditor = true
            } label: {
                Image(systemName: "doc.richtext")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .frame(width: 36, height: 36)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
            .accessibilityLabel("Write an article")
            .accessibilityIdentifier("home.composer.article")
            .fullScreenCover(isPresented: $showsArticleEditor) {
                ArticleEditorView(client: app.client, capabilities: app.postActions.capabilities)
            }
            createPickerIcon
        }
        .padding(.vertical, 6)
        // No card (Andrei, 2026-12-16: "The composer there, still has
        // a border, it shouldn't have a card, no background"): no
        // fill, no background, no border, rim or shadow in normal
        // appearance, in any theme -- the avatar, the placeholder and
        // the actions sit directly on the page, aligned with the
        // content around them. The elevated fill this replaces was
        // the card he circled; borderless had only ever removed the
        // stroke. The one exception is accessibility, never
        // decoration: under increased contrast or Show Borders the
        // shared kit's border returns, at the kit's own opacity and
        // width, so the row of buttons stays findable.
        .overlay {
            if needsAccessibilityBorder {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Color.primary.opacity(ModulaGlassAccessibility.increasedContrastBorderOpacity),
                            lineWidth: ModulaGlassAccessibility.increasedContrastBorderWidth)
                    .allowsHitTesting(false)
            }
        }
        // Andrei, 2026-12-16: opening the composer should flow from
        // here, not jump screens. The whole row is the system zoom
        // source, so the pushed composer grows out of the row he
        // tapped and shrinks back into it -- kept exactly as it was,
        // now without a card to grow from, which is a phone check.
        // This is the existing ModulaHeroMorph machinery RouteView
        // already applies to every pushed route -- a whole-screen
        // zoom, not an element-level glass melt, and Reduce Motion
        // keeps the plain push.
        .modulaHeroSource(Self.heroKind, key: Self.heroKey)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.composer")
    }

    @ViewBuilder
    private var avatar: some View {
        if let image = app.profile.tabBarAvatar {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 36, height: 36)
                .clipShape(Circle())
                .accessibilityHidden(true)
        } else {
            // The known own identity's initials (account facts included,
            // so they are right before the identity loads), never a
            // generic person icon that flashes into a photo.
            ModulaAvatar(
                initials: ProfileTabAvatarRenderer.initials(profile: app.profile.ownProfile, account: app.auth.account),
                url: app.profile.ownProfile?.avatarURL,
                size: 36,
                name: app.profile.ownProfile?.displayName
            )
            .accessibilityHidden(true)
        }
    }

    private func icon(_ symbol: String, _ label: String, _ route: ComposeRoute, prominent: Bool = false) -> some View {
        Button {
            open(route)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(prominent ? Color.modulaOnPrimary : Color.primary)
                .frame(width: 36, height: 36)
                .background {
                    if prominent { Circle().fill(Color.modulaPrimaryFill) }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
        .accessibilityLabel(label)
    }

    private func open(_ route: ComposeRoute) {
        // Arm the exact route being pushed (text, photo or video, all
        // from this one pill) before opening it. RouteView consumes the
        // arm once, for that route only; an arm nothing consumes
        // expires with the morph's own 1.5 s window instead of waiting
        // for a later screen. The article cover and the
        // central + picker are not this push and stay as they are.
        ModulaHeroMorph.arm(
            ModulaHeroMorph.sourceID(scope: heroScope, kind: Self.heroKind, key: Self.heroKey),
            for: .compose(route))
        app.navigation.open(.compose(route))
        HapticEngine.shared.play(.navigation)
    }

    /// The + is not a second post button: it opens the full create picker
    /// (post, story, reel and the rest), like the sidebar's long-press menu.
    private var createPickerIcon: some View {
        Button {
            app.navigation.present(.createPicker)
            HapticEngine.shared.play(.navigation)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.modulaOnPrimary)
                .frame(width: 36, height: 36)
                .background { Circle().fill(Color.modulaPrimaryFill) }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
        .accessibilityLabel("More ways to post")
    }
}

/// Your modules, on Home: the installed modules themselves, recent first,
/// one tap to open — not a banner advertising a count while a second section
/// below showed the same modules again (2026-12-11 video: two "Your modules"
/// cards in one screen). This is the one modules section; Pinned modules
/// shows only actual pins. The Dock door stays in the header.
private struct HomeModulesBanner: View {
    @Environment(AppEnvironment.self) private var app

    /// Installed, recent first (the Hub's own recents), the rest by name.
    private var products: [CatalogueProduct] {
        let installed = app.catalogue.products.filter { app.catalogue.installedIDs.contains($0.moduleId) }
        let recent = ProductHubRecents.load()
        // Indexed once: a linear search per recent, then a linear
        // `contains` per installed module, ran on every Home body pass.
        let byID = Dictionary(installed.map { ($0.moduleId, $0) }, uniquingKeysWith: { first, _ in first })
        let recentIDs = Set(recent)
        let head = recent.compactMap { byID[$0] }
        let tail = installed.filter { !recentIDs.contains($0.moduleId) }.sorted { $0.name < $1.name }
        return head + tail
    }

    var body: some View {
        let products = products
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Your modules").font(.headline).accessibilityAddTraits(.isHeader)
                if !products.isEmpty {
                    Text("\(products.count) installed").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button {
                    HapticEngine.shared.play(.contextOpen)
                    app.navigation.openModulesDock()
                } label: {
                    Label("Dock", systemImage: "chevron.up")
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityHint("Opens the Modules Dock")
                .accessibilityIdentifier("home.modules.dock")
            }
            if products.isEmpty {
                Button {
                    app.navigation.open(.productHub(.featured))
                    HapticEngine.shared.play(.navigation)
                } label: {
                    HStack(spacing: 8) {
                        Text(app.catalogue.installedIDs.isEmpty ? "Explore what you can add to modula" : "\(app.catalogue.installedIDs.count) installed")
                            .font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(products) { product in
                            Button {
                                // The guarded choke point: runnable +
                                // cached launches and notes the recent;
                                // anything else lands on the module page.
                                app.openInstalledModule(product.moduleId)
                                HapticEngine.shared.play(.navigation)
                            } label: {
                                VStack(spacing: 6) {
                                    ProductArtwork(product: product, size: 52)
                                    Text(product.name).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                                        .lineLimit(2).multilineTextAlignment(.center)
                                        .frame(width: 72)
                                }
                            }
                            .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
                            .accessibilityIdentifier("home.modules.\(product.moduleId)")
                        }
                        Button {
                            app.navigation.open(.productHub(.featured))
                            HapticEngine.shared.play(.navigation)
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: "plus")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 52, height: 52)
                                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                Text("Add").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            }
                            .frame(width: 72)
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
                        .accessibilityLabel("Add modules")
                        .accessibilityIdentifier("home.modules.add")
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
                .modulaHorizontalRail()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.modules.banner")
    }
}

/// Which Home sections lead a feed, and which feeds wear which
/// sections at all (2026-12-18 audit overhaul: content leads). The
/// header zone — stories, greeting, quick actions, composer — sits
/// above the feed; every other section is dashboard and now closes
/// the page below the feed, in the order chosen in Edit Home.
enum HomeFeedChrome {
    static func isHeaderSection(_ section: HomeSection) -> Bool {
        switch section {
        case .stories, .greeting, .quickActions, .composer:
            return true
        default:
            return false
        }
    }

    /// Social feeds (For You, Following, Modules) keep the full Home
    /// the person arranged. Server feeds are focused surfaces: they
    /// keep the story tray only, and the Video feed is pure video —
    /// no greeting, no dashboard.
    static func showsSection(_ section: HomeSection, feedID: String, isServerFeed: Bool) -> Bool {
        guard isServerFeed else { return true }
        if feedID == "video" { return false }
        return section == .stories
    }
}

// MARK: - Home sections (Edit Home)

enum HomeSection: String, CaseIterable, Identifiable {
    case stories, greeting, quickActions, composer, modules, today, moliboo
    // t240u: richer Home. New sections arrive hidden (except Board) so upgrades don't reshuffle Home.
    case board, pinnedModules, connect, favourites, recentChats, reels, quote
    var id: String { rawValue }

    var isDefaultVisible: Bool {
        switch self {
        case .pinnedModules, .connect, .favourites, .recentChats, .reels, .quote: false
        default: true
        }
    }

    /// Sections with per-section density / style options in Edit Home.
    var hasOptions: Bool {
        switch self {
        case .pinnedModules, .favourites, .recentChats, .reels, .quote: true
        default: false
        }
    }

    var blurb: String {
        switch self {
        case .stories: "Story rings and Reels"
        case .greeting: "Scene, name and streak"
        case .quickActions: "Write, Create, Vault…"
        case .composer: "Start a post"
        case .modules: "Installed modules"
        case .today: "Your day at a glance"
        case .moliboo: "Companion dock"
        case .board: "Widgets from your Board"
        case .pinnedModules: "Modules pinned in the dock"
        case .connect: "modula Connect preview"
        case .favourites: "One-tap calls"
        case .recentChats: "Latest conversations"
        case .reels: "Jump into Reels"
        case .quote: "Quote and the year so far"
        }
    }

    var title: String {
        switch self {
        case .stories: "Stories"
        case .greeting: "Greeting"
        case .quickActions: "Quick actions"
        case .composer: "What’s on your mind?"
        case .modules: "Recently opened modules"
        case .today: "Today"
        case .moliboo: "Moliboo"
        case .board: "Board widgets"
        case .pinnedModules: "Pinned modules"
        case .connect: "modula Connect"
        case .favourites: "Calls favourites"
        case .recentChats: "Recent chats"
        case .reels: "Reels"
        case .quote: "Quote · Year so far"
        }
    }

    var symbol: String {
        switch self {
        case .stories: "circle.dashed"
        case .greeting: "sun.max"
        case .quickActions: "square.grid.2x2"
        case .composer: "square.and.pencil"
        case .modules: "shippingbox"
        case .today: "calendar"
        case .moliboo: "sparkles"
        case .board: "square.grid.2x2.fill"
        case .pinnedModules: "pin"
        case .connect: "antenna.radiowaves.left.and.right"
        case .favourites: "star"
        case .recentChats: "bubble.left.and.bubble.right"
        case .reels: "play.rectangle"
        case .quote: "quote.opening"
        }
    }
}

/// Persisted as one string: section ids in order, hidden ones prefixed with "-".
/// Unknown ids are dropped; sections added in later versions append visible.
enum HomeSectionLayout {
    static let storageKey = "home.sections.v1"
    static let defaultRaw = HomeSection.allCases.map { ($0.isDefaultVisible ? "" : "-") + $0.rawValue }.joined(separator: ",")

    struct Entry: Identifiable, Equatable {
        let section: HomeSection
        var visible: Bool
        var id: String { section.rawValue }
    }

    static func decode(_ raw: String) -> [Entry] {
        var seen = Set<HomeSection>()
        var entries: [Entry] = []
        for token in raw.split(separator: ",") {
            let hidden = token.hasPrefix("-")
            guard let section = HomeSection(rawValue: String(hidden ? token.dropFirst() : token)),
                  seen.insert(section).inserted else { continue }
            entries.append(Entry(section: section, visible: !hidden))
        }
        for section in HomeSection.allCases where !seen.contains(section) {
            entries.append(Entry(section: section, visible: section.isDefaultVisible))
        }
        return entries
    }

    static func encode(_ entries: [Entry]) -> String {
        entries.map { ($0.visible ? "" : "-") + $0.section.rawValue }.joined(separator: ",")
    }

    static func visible(_ raw: String) -> [HomeSection] {
        decode(raw).filter(\.visible).map(\.section)
    }

    static func isVisible(_ section: HomeSection, in raw: String) -> Bool {
        decode(raw).first { $0.section == section }?.visible ?? true
    }
}

/// Per-section display options (Edit Home). Stored as "section=density.style" pairs.
enum HomeSectionOptions {
    static let storageKey = "home.sections.options.v1"

    enum Density: String, CaseIterable, Identifiable { case compact, regular, large; var id: Self { self }
        var title: String { switch self { case .compact: "Compact"; case .regular: "Regular"; case .large: "Large" } }
    }
    enum Style: String, CaseIterable, Identifiable { case card, plain; var id: Self { self }
        var title: String { switch self { case .card: "Glass card"; case .plain: "Plain" } }
    }
    struct Value: Equatable { var density: Density = .regular; var style: Style = .card }

    static func decode(_ raw: String) -> [HomeSection: Value] {
        var out: [HomeSection: Value] = [:]
        for pair in raw.split(separator: ";") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            guard kv.count == 2, let section = HomeSection(rawValue: String(kv[0])) else { continue }
            let parts = kv[1].split(separator: ".")
            var v = Value()
            if let d = parts.first.flatMap({ Density(rawValue: String($0)) }) { v.density = d }
            if parts.count > 1, let st = Style(rawValue: String(parts[1])) { v.style = st }
            out[section] = v
        }
        return out
    }

    static func encode(_ map: [HomeSection: Value]) -> String {
        map.filter { $0.value != Value() }
            .sorted { $0.key.rawValue < $1.key.rawValue }
            .map { "\($0.key.rawValue)=\($0.value.density.rawValue).\($0.value.style.rawValue)" }
            .joined(separator: ";")
    }

    static func value(_ section: HomeSection, in raw: String) -> Value { decode(raw)[section] ?? Value() }
}

/// One-tap Home layouts.
enum HomePreset: String, CaseIterable, Identifiable {
    case classic, minimal, social, console, everything
    var id: Self { self }
    var title: String {
        switch self {
        case .classic: "Classic"
        case .minimal: "Minimal"
        case .social: "Social"
        case .console: "Console"
        case .everything: "Everything"
        }
    }
    var symbol: String {
        switch self {
        case .classic: "house"
        case .minimal: "circle.dotted"
        case .social: "person.2"
        case .console: "square.grid.2x2"
        case .everything: "sparkles"
        }
    }
    var sections: [HomeSection] {
        switch self {
        case .classic: [.greeting, .quickActions, .stories, .composer, .modules, .today, .moliboo, .board]
        case .minimal: [.stories, .composer]
        case .social: [.stories, .recentChats, .favourites, .composer, .reels, .moliboo]
        case .console: [.greeting, .board, .pinnedModules, .connect, .today, .quote]
        case .everything: HomeSection.allCases
        }
    }
    var raw: String {
        let visible = sections
        let rest = HomeSection.allCases.filter { !visible.contains($0) }
        return (visible.map(\.rawValue) + rest.map { "-" + $0.rawValue }).joined(separator: ",")
    }
}

/// Pure maths and rules for the Customise Home editor, kept out of
/// the view so they can be tested without a screen.
enum HomeEditorPolicy {
    /// Scroll distance over which the sticky preview collapses.
    static let collapseDistance: CGFloat = 120
    static let expandedPreviewHeight: CGFloat = 224
    static let collapsedPreviewHeight: CGFloat = 44

    /// 0 expanded, 1 collapsed, quantised to 1/240 so sub-pixel
    /// scroll noise does not re-render the preview. Overscroll
    /// pins at 0: the preview never collapses before the list
    /// has really moved.
    static func collapseProgress(offset: CGFloat) -> Double {
        let raw = min(1, max(0, Double(offset / collapseDistance)))
        return (raw * 240).rounded() / 240
    }

    static func previewHeight(progress: Double) -> CGFloat {
        expandedPreviewHeight - (expandedPreviewHeight - collapsedPreviewHeight) * CGFloat(progress)
    }

    /// The sections the preview shows: the staged preset's while
    /// one is being previewed, otherwise the saved layout's.
    /// Visible and available only, in order.
    static func previewSections(current: [HomeSectionLayout.Entry],
                                stagedPreset: HomePreset?,
                                available: Set<HomeSection>) -> [HomeSection] {
        let source = stagedPreset.map { HomeSectionLayout.decode($0.raw) } ?? current
        return source.filter { $0.visible && available.contains($0.section) }.map(\.section)
    }

    /// Gallery search: title or blurb, case-insensitive, leading
    /// and trailing space ignored. An empty query matches all.
    static func matches(_ section: HomeSection, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return true }
        return section.title.lowercased().contains(needle)
            || section.blurb.lowercased().contains(needle)
    }
}

/// Scroll progress for the sticky preview, owned apart from the
/// editor so a scroll frame never re-renders the list under it.
@MainActor @Observable
final class HomePreviewCollapseState {
    private(set) var progress: Double = 0

    func update(offset: CGFloat) {
        let next = HomeEditorPolicy.collapseProgress(offset: offset)
        if next != progress { progress = next }
    }
}

extension View {
    /// Feed one list's own geometry to the Customise Home preview.
    /// Attach to the list itself; the sample is quantised so the
    /// action runs only when the offset really moves.
    func customiseHomePreviewScroll(state: HomePreviewCollapseState) -> some View {
        onScrollGeometryChange(for: CGFloat.self) { geometry in
            ((geometry.contentOffset.y + geometry.contentInsets.top) * 2).rounded() / 2
        } action: { _, offset in
            state.update(offset: offset)
        }
    }
}

/// A pocket drawing of a Home section: its own shapes and symbols
/// at miniature scale. The section's layout, never invented
/// content — no names, no numbers, nothing the section would not
/// really show.
private struct SectionMiniature: View {
    let section: HomeSection
    @ModulaLivePalette private var palette

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(palette.canvas)
            content
                .padding(6)
        }
        .frame(width: 62, height: 44)
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(palette.separator, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    @ViewBuilder
    private var content: some View {
        switch section {
        case .stories:
            HStack(spacing: 4) {
                ForEach(0..<4, id: \.self) { index in
                    Circle()
                        .strokeBorder(index == 0 ? palette.accent : Color.primary.opacity(0.3), lineWidth: 1.5)
                        .frame(width: 11, height: 11)
                }
            }
        case .greeting:
            HStack(spacing: 5) {
                Image(systemName: "sun.max")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.accent)
                VStack(alignment: .leading, spacing: 3) {
                    line(24)
                    line(16)
                }
            }
        case .quickActions:
            VStack(spacing: 3) {
                HStack(spacing: 3) {
                    block(13, 10, accent: true)
                    block(13, 10)
                }
                HStack(spacing: 3) {
                    block(13, 10)
                    block(13, 10)
                }
            }
        case .composer:
            HStack(spacing: 4) {
                dot(11)
                line(30)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 20)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.surface))
        case .modules:
            HStack(spacing: 3) {
                block(14, 18, accent: true)
                block(14, 18)
                block(14, 18)
            }
        case .today:
            VStack(alignment: .leading, spacing: 3) {
                Capsule().fill(palette.accent).frame(width: 30, height: 4)
                HStack(spacing: 3) {
                    dot(5)
                    dot(5)
                    dot(5)
                    dot(5)
                }
                line(26)
            }
        case .moliboo:
            Image(systemName: "sparkles")
                .font(.system(size: 15))
                .foregroundStyle(palette.accent)
        case .board:
            HStack(spacing: 3) {
                block(22, 26, accent: true)
                VStack(spacing: 3) {
                    block(14, 12)
                    block(14, 12)
                }
            }
        case .pinnedModules:
            HStack(spacing: 3) {
                block(12, 18)
                block(12, 18, accent: true)
                block(12, 18)
            }
        case .connect:
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 14))
                .foregroundStyle(palette.accent)
        case .favourites:
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    star
                    line(22)
                }
                HStack(spacing: 4) {
                    star
                    line(22)
                }
            }
        case .recentChats:
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    dot(9)
                    line(28)
                }
                HStack(spacing: 4) {
                    dot(9)
                    line(28)
                }
            }
        case .reels:
            ZStack {
                block(32, 24)
                Image(systemName: "play.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.white)
            }
        case .quote:
            HStack(alignment: .top, spacing: 4) {
                Image(systemName: "quote.opening")
                    .font(.system(size: 10))
                    .foregroundStyle(palette.accent)
                VStack(alignment: .leading, spacing: 3) {
                    line(26)
                    line(18)
                }
            }
        }
    }

    private var star: some View {
        Image(systemName: "star.fill")
            .font(.system(size: 8))
            .foregroundStyle(palette.accent)
    }

    private func dot(_ size: CGFloat) -> some View {
        Circle()
            .fill(Color.primary.opacity(0.25))
            .frame(width: size, height: size)
    }

    private func line(_ width: CGFloat) -> some View {
        Capsule()
            .fill(Color.primary.opacity(0.22))
            .frame(width: width, height: 3)
    }

    private func block(_ width: CGFloat, _ height: CGFloat, accent: Bool = false) -> some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(accent ? palette.accent.opacity(0.45) : palette.surface)
            .frame(width: width, height: height)
    }
}

/// The sticky preview at the top of Customise Home: the Home being
/// built, named section by section under the same text tabs,
/// melting into a slim strip as the list scrolls. A miniature, and
/// it says so by being one: the sections are the real order and
/// names, never invented content inside them. Its collapse
/// progress lives in its own state object, so a scroll frame
/// re-renders only this card.
private struct HomePreviewCard: View {
    let collapse: HomePreviewCollapseState
    let sections: [HomeSection]
    let totalCount: Int
    let presetTitle: String
    let presetSymbol: String
    let isStaged: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ModulaLivePalette private var palette

    var body: some View {
        let progress = collapse.progress
        ZStack(alignment: .top) {
            expanded
                .opacity(1 - progress)
            collapsed
                .opacity(progress)
        }
        .frame(height: HomeEditorPolicy.previewHeight(progress: progress))
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .strokeBorder(palette.separator, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.8), value: sections)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        let names = sections.map(\.title).joined(separator: ", ")
        let list = names.isEmpty ? "just your feed" : names + ", then your feed"
        return isStaged
            ? "Previewing the \(presetTitle) preset: \(list). Nothing is saved until you apply it."
            : "Preview: \(list)"
    }

    private var expanded: some View {
        HStack(alignment: .top, spacing: 16) {
            miniHome
            VStack(alignment: .leading, spacing: 6) {
                Text("Your Home").font(.headline)
                Text("\(sections.count) of \(totalCount) sections on")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                if isStaged {
                    Label("Previewing \(presetTitle)", systemImage: "eye")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.accent)
                } else {
                    Label(presetTitle, systemImage: presetSymbol)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(presetTitle == "Custom" ? palette.secondary : palette.accent)
                }
                Text(isStaged
                     ? "Not saved yet — apply it below, or tap the preset again to put it away."
                     : "Every change you make below shows up here as you make it.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(height: HomeEditorPolicy.expandedPreviewHeight)
    }

    private var miniHome: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("Board").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                VStack(spacing: 2) {
                    Text("Following").font(.system(size: 9, weight: .bold))
                    Capsule().fill(palette.accent).frame(height: 2)
                }
                Text("For You").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            Rectangle().fill(palette.separator).frame(height: 1)
            ForEach(sections.prefix(7)) { section in
                HStack(spacing: 5) {
                    Image(systemName: section.symbol).font(.system(size: 8, weight: .bold))
                        .foregroundStyle(palette.accent)
                    Text(section.title).font(.system(size: 8, weight: .semibold)).lineLimit(1)
                }
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 17, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.surface))
                .transition(.opacity)
            }
            if sections.count > 7 {
                Text("+\(sections.count - 7) more").font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .frame(height: 24)
                .overlay(Text("Your feed").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary))
        }
        .padding(8)
        .frame(width: 148, height: HomeEditorPolicy.expandedPreviewHeight - 28, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(palette.canvas))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.25), lineWidth: 1.5))
        .clipped()
    }

    private var collapsed: some View {
        HStack(spacing: 8) {
            Text("Your Home").font(.subheadline.weight(.bold))
            HStack(spacing: 5) {
                ForEach(sections.prefix(6)) { section in
                    Image(systemName: section.symbol)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if isStaged {
                Image(systemName: "eye")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.accent)
            }
            Text("\(sections.count) of \(totalCount) · \(presetTitle)")
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .frame(height: HomeEditorPolicy.collapsedPreviewHeight)
    }
}

/// Edit Home as a visual editor. The 2026-12-17 overhaul (Andrei:
/// "fully overhaul. Nice UI, Nicer flow and more") replaced the
/// first visual editor of 2026-12-15: a sticky live preview that
/// renders the real section order and melts into a slim strip as
/// you scroll; one continuous surface under it — presets as
/// compact chips that preview in the card before they apply, the
/// sections on Home as a drag-to-reorder list, then one gallery
/// holding every section with a miniature of itself and its state
/// in place, the person's real Board widgets as a group of their
/// own, and a plain statement of where the layout lives. Undo and
/// redo cover every change in the sheet, Reset included. It
/// persists immediately through the same keys as before, which
/// the account purge already clears on an identity switch, so one
/// identity's Home never reaches the next.
/// A section is only offered while it can actually show something:
/// Today stays out until its game-systems routes exist, instead of
/// a toggle that changes nothing on Home.
struct HomeSectionEditor: View {
    @Binding var raw: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var app
    @ModulaLivePalette private var palette
    @AppStorage(HomeSectionOptions.storageKey) private var optionsRaw = ""
    @State private var entries: [HomeSectionLayout.Entry] = []
    @State private var expanded: HomeSection?
    @State private var showsWidgetGallery = false
    @State private var history: [Snapshot] = []
    @State private var redoStack: [Snapshot] = []
    @State private var stagedPreset: HomePreset?
    @State private var galleryQuery = ""
    @State private var previewCollapse = HomePreviewCollapseState()

    private struct Snapshot {
        var entries: [HomeSectionLayout.Entry]
        var optionsRaw: String
    }

    private func isAvailable(_ section: HomeSection) -> Bool {
        section != .today || HomeTodayFlags.isEnabled
    }
    private var availableEntries: [HomeSectionLayout.Entry] { entries.filter { isAvailable($0.section) } }
    private var onHome: [HomeSectionLayout.Entry] { availableEntries.filter(\.visible) }
    private var activePreset: HomePreset? { HomePreset.allCases.first { HomeSectionLayout.encode(entries) == $0.raw } }
    private var availableSections: Set<HomeSection> { Set(HomeSection.allCases.filter(isAvailable)) }
    private var previewSections: [HomeSection] {
        HomeEditorPolicy.previewSections(current: entries, stagedPreset: stagedPreset, available: availableSections)
    }
    private var galleryEntries: [HomeSectionLayout.Entry] {
        availableEntries.filter { HomeEditorPolicy.matches($0.section, query: galleryQuery) }
    }

    /// Every change remembers the Home before it, so Undo is always
    /// one tap and a preset or Reset is never a trap. A fresh change
    /// clears the redo stack and any staged preset preview: what
    /// you see is what is saved.
    private func recordSnapshot() {
        history.append(Snapshot(entries: entries, optionsRaw: optionsRaw))
        if history.count > 30 { history.removeFirst() }
        redoStack.removeAll()
        stagedPreset = nil
    }

    private func change(_ work: () -> Void) {
        recordSnapshot()
        withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.82)) { work() }
    }

    private func undo() {
        guard let last = history.popLast() else { return }
        redoStack.append(Snapshot(entries: entries, optionsRaw: optionsRaw))
        stagedPreset = nil
        withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.82)) {
            entries = last.entries
            optionsRaw = last.optionsRaw
        }
        HapticEngine.shared.play(.selection)
    }

    private func redo() {
        guard let next = redoStack.popLast() else { return }
        history.append(Snapshot(entries: entries, optionsRaw: optionsRaw))
        stagedPreset = nil
        withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.82)) {
            entries = next.entries
            optionsRaw = next.optionsRaw
        }
        HapticEngine.shared.play(.selection)
    }

    private func announce(_ message: String) {
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    /// Tapping a preset stages it in the preview only — nothing is
    /// saved until Apply. Tapping the staged preset again, or the
    /// one already applied, puts the preview away.
    private func stage(_ preset: HomePreset) {
        if stagedPreset == preset || (stagedPreset == nil && activePreset == preset) {
            stagedPreset = nil
        } else {
            withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85)) {
                stagedPreset = preset
            }
        }
        HapticEngine.shared.play(.selection)
    }

    private func applyStagedPreset() {
        guard let preset = stagedPreset else { return }
        change { entries = HomeSectionLayout.decode(preset.raw) }
        HapticEngine.shared.play(.success)
        announce("\(preset.title) preset applied")
    }

    private func toggle(_ section: HomeSection) {
        guard let entry = entries.first(where: { $0.section == section }) else { return }
        let on = entry.visible
        change {
            guard let index = entries.firstIndex(where: { $0.section == section }) else { return }
            if on {
                entries[index].visible = false
                if expanded == section { expanded = nil }
            } else {
                var moved = entries.remove(at: index)
                moved.visible = true
                entries.append(moved)
            }
        }
        HapticEngine.shared.play(on ? .selection : .success)
        announce(on ? "\(section.title) removed from Home" : "\(section.title) added to Home")
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    Section {
                        previewHeader
                            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    presetsSection
                    onHomeSection(proxy: proxy)
                    gallerySection
                    widgetsSection
                    savedSection
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .background(Color(uiColor: .systemGroupedBackground))
                .environment(\.editMode, .constant(.active))
            }
            .navigationTitle("Customise Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") {
                        change {
                            entries = HomeSectionLayout.decode(HomeSectionLayout.defaultRaw)
                            optionsRaw = ""
                        }
                        HapticEngine.shared.play(.warning)
                    }
                    .accessibilityIdentifier("home.edit.reset")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 4) {
                        Button {
                            undo()
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                        }
                        .disabled(history.isEmpty)
                        .accessibilityLabel("Undo")
                        .accessibilityIdentifier("home.edit.undo")
                        Button {
                            redo()
                        } label: {
                            Image(systemName: "arrow.uturn.forward")
                        }
                        .disabled(redoStack.isEmpty)
                        .accessibilityLabel("Redo")
                        .accessibilityIdentifier("home.edit.redo")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text("Done")
                            .font(.subheadline.weight(.semibold))
                            .fixedSize()
                    }
                    .accessibilityIdentifier("home.edit.done")
                }
            }
            .sheet(isPresented: $showsWidgetGallery) {
                Group {
                    ModulaSheet(sizing: .full, contentScrolls: true) {
                        BoardWidgetGallery(page: 0)
                    }
                }
                .modulaSheetStyle()
            }
            .onAppear { entries = HomeSectionLayout.decode(raw) }
            .onChange(of: entries) { _, value in
                raw = HomeSectionLayout.encode(value)
            }
        }
        .accessibilityIdentifier("home.edit.sheet")
    }

    /// The sticky zone: the preview card, and — while a preset is
    /// staged — the bar that applies or puts it away. It never
    /// scrolls; the card itself melts as the list moves.
    private var previewHeader: some View {
        VStack(spacing: 8) {
            HomePreviewCard(collapse: previewCollapse,
                            sections: previewSections,
                            totalCount: availableEntries.count,
                            presetTitle: stagedPreset?.title ?? activePreset?.title ?? "Custom",
                            presetSymbol: stagedPreset?.symbol ?? activePreset?.symbol ?? "slider.horizontal.3",
                            isStaged: stagedPreset != nil)
            if let stagedPreset {
                stagedBar(stagedPreset)
            }
        }
        .padding(.vertical, 2)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: stagedPreset)
    }

    private func stagedBar(_ preset: HomePreset) -> some View {
        HStack(spacing: 10) {
            Label("Previewing \(preset.title)", systemImage: "eye")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.accent)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("Discard") {
                stagedPreset = nil
                HapticEngine.shared.play(.selection)
            }
            .font(.subheadline.weight(.semibold))
            .accessibilityIdentifier("home.edit.preset.discard")
            Button {
                applyStagedPreset()
            } label: {
                Text("Apply")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .frame(minHeight: ModulaLayout.minimumTouch)
            }
            .buttonStyle(.plain)
            .modulaPrimaryCTA()
            .accessibilityIdentifier("home.edit.preset.apply")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(palette.accent.opacity(0.5), lineWidth: 1))
        .transition(.opacity)
    }

    @ViewBuilder
    private var presetsSection: some View {
        Section("Presets") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(HomePreset.allCases) { preset in
                        presetChip(preset)
                    }
                }
                .scrollTargetLayout()
                .padding(.vertical, 2)
                .padding(.trailing, 28)
            }
            .scrollTargetBehavior(.viewAligned)
            .overlay(alignment: .trailing) {
                LinearGradient(colors: [.clear, palette.canvas],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 28)
                    .allowsHitTesting(false)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        }
    }

    /// One compact chip per preset: symbol, name and section count,
    /// always whole at rest — the row snaps chip to chip and fades
    /// at the edge instead of slicing a word in half. A chip
    /// previews; it never applies on its own.
    private func presetChip(_ preset: HomePreset) -> some View {
        let applied = stagedPreset == nil && activePreset == preset
        let staged = stagedPreset == preset
        let count = preset.sections.filter(isAvailable).count
        return Button {
            stage(preset)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: staged ? "eye" : preset.symbol)
                    .font(.subheadline.weight(.semibold))
                Text(preset.title).font(.subheadline.weight(.bold))
                Text("\(count) sections")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(AnyShapeStyle(applied || staged ? palette.accent : Color.primary))
            .padding(.horizontal, 13)
            .frame(minHeight: 40)
            .background(Capsule(style: .continuous).fill(palette.surface))
            .overlay(Capsule(style: .continuous)
                .strokeBorder(applied || staged ? palette.accent : palette.separator,
                              lineWidth: applied || staged ? 2 : 1))
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
        .accessibilityLabel(applied ? "\(preset.title) preset, applied"
                            : staged ? "\(preset.title) preset, previewing"
                            : "Preview \(preset.title) preset")
        .accessibilityHint(staged ? "Tap again to stop previewing" : "Shows in the preview above; apply to use it")
        .accessibilityAddTraits(applied || staged ? .isSelected : [])
        .accessibilityIdentifier("home.edit.preset.\(preset.rawValue)")
    }

    @ViewBuilder
    private func onHomeSection(proxy: ScrollViewProxy) -> some View {
        Section {
            ForEach(onHome) { entry in
                sectionRow(entry)
            }
            .onMove { from, to in
                change {
                    var visible = onHome
                    visible.move(fromOffsets: from, toOffset: to)
                    let visibleIDs = Set(visible.map(\.id))
                    entries = visible + entries.filter { !visibleIDs.contains($0.id) }
                }
                HapticEngine.shared.play(.success)
                announce("Sections reordered")
            }
            if onHome.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Just your feed for now. Add a section from the gallery and it lands here, ready to drag into place.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("Browse the gallery") {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
                            proxy.scrollTo("home.edit.gallery", anchor: .top)
                        }
                        HapticEngine.shared.play(.selection)
                    }
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("home.edit.browseGallery")
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("On your Home")
        } footer: {
            Text("Drag to reorder. Your feed always stays at the bottom, and Following stays chronological.")
        }
    }

    @ViewBuilder
    private var gallerySection: some View {
        Section {
            searchRow
            if galleryEntries.isEmpty {
                Text("No sections match “\(galleryQuery)”")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(galleryEntries) { entry in
                    galleryRow(entry)
                }
            }
        } header: {
            Text("Gallery")
        } footer: {
            Text("Every section Home can show, each with its state in place. Adding one puts it at the end of your Home; drag to move it.")
        }
    }

    private var searchRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search sections", text: $galleryQuery)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !galleryQuery.isEmpty {
                Button {
                    galleryQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .id("home.edit.gallery")
        .accessibilityIdentifier("home.edit.gallery.search")
    }

    /// One gallery row: a miniature of the section, its name and
    /// blurb, and its state where it stands — Add, or On Home.
    /// Tapping toggles; nothing jumps between lists.
    private func galleryRow(_ entry: HomeSectionLayout.Entry) -> some View {
        let section = entry.section
        let on = entry.visible
        return Button {
            toggle(section)
        } label: {
            HStack(spacing: 12) {
                SectionMiniature(section: section)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(section.title).font(.body.weight(.medium)).foregroundStyle(.primary)
                    Text(section.blurb).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if on {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark").font(.caption2.weight(.bold))
                        Text("On Home").font(.caption.weight(.bold))
                    }
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule(style: .continuous).fill(palette.accent.opacity(0.14)))
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "plus").font(.caption2.weight(.bold))
                        Text("Add").font(.caption.weight(.bold))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule(style: .continuous).fill(palette.surface))
                    .overlay(Capsule(style: .continuous).strokeBorder(palette.separator, lineWidth: 1))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "Remove \(section.title) from Home" : "Add \(section.title) to Home")
        .accessibilityHint(section.blurb)
        .accessibilityIdentifier("home.edit.\(section.rawValue).gallery")
    }

    private func sectionRow(_ entry: HomeSectionLayout.Entry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: entry.section.symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(palette.accent.opacity(0.13)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.section.title).font(.body.weight(.medium))
                    Text(entry.section.blurb).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if entry.section.hasOptions {
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85)) {
                            expanded = expanded == entry.section ? nil : entry.section
                        }
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(entry.section.title) options")
                }
                Button {
                    toggle(entry.section)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(entry.section.title) from Home")
                .accessibilityIdentifier("home.edit.\(entry.section.rawValue).remove")
            }
            if expanded == entry.section {
                options(for: entry.section)
                    .transition(.opacity)
            }
        }
        .accessibilityIdentifier("home.edit.\(entry.section.rawValue)")
    }

    @ViewBuilder
    private var widgetsSection: some View {
        Section {
            widgets
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        } header: {
            Text("Board widgets")
        } footer: {
            Text("Your real widgets, at their real sizes. Placement and size are edited on the Board itself.")
        }
    }

    /// Where the layout lives, said plainly: this iPhone, this
    /// identity, nowhere else.
    @ViewBuilder
    private var savedSection: some View {
        Section {
            Text("Your Home is saved on this iPhone, for the identity you are using. It is not uploaded or synced, and switching identity clears it.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    /// The person's actual Board widgets, rendered by the Board's own
    /// widget view and never interactive here, with the real gallery
    /// one tap away. No sample widgets and no invented data.
    private var widgets: some View {
        let layout = BoardStore.shared.layout
        let shown = BoardRailFacts.widgets(in: layout)
        let total = BoardRailFacts.total(in: layout)
        return VStack(alignment: .leading, spacing: 12) {
            if shown.isEmpty {
                Text("No widgets yet. Your Board is waiting.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(shown) { widget in
                            let fitted = BoardRailFacts.frame(widget.size)
                            BoardWidgetChrome(size: widget.size, tint: widget.setting("tint", "glass")) {
                                BoardWidgetView(widget: widget)
                            }
                            .frame(width: fitted.width, height: fitted.height)
                            .allowsHitTesting(false)
                            .frame(height: BoardRailFacts.height)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(widget.kind.title)
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                Button {
                    showsWidgetGallery = true
                    HapticEngine.shared.play(.selection)
                } label: {
                    Label("Add widget", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(minHeight: ModulaLayout.minimumTouch)
                }
                .buttonStyle(.plain)
                .modulaPrimaryCTA()
                .accessibilityIdentifier("home.edit.widgets.add")
                if total > 0 {
                    Text(total == 1 ? "1 widget on your Board" : "\(total) widgets on your Board")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func options(for section: HomeSection) -> some View {
        let binding = Binding<HomeSectionOptions.Value>(
            get: { HomeSectionOptions.value(section, in: optionsRaw) },
            set: { value in
                recordSnapshot()
                var map = HomeSectionOptions.decode(optionsRaw)
                map[section] = value
                optionsRaw = HomeSectionOptions.encode(map)
                HapticEngine.shared.play(.selection)
            }
        )
        VStack(alignment: .leading, spacing: 8) {
            ModulaSegmentedControl(segments: HomeSectionOptions.Density.allCases.map { .init(id: $0, title: $0.title) },
                                   selection: binding.density, accessibilityLabel: "Density",
                                   identifier: { "home.edit.\(section.rawValue).density.\($0.rawValue)" })
            ModulaSegmentedControl(segments: HomeSectionOptions.Style.allCases.map { .init(id: $0, title: $0.title) },
                                   selection: binding.style, accessibilityLabel: "Style",
                                   identifier: { "home.edit.\(section.rawValue).style.\($0.rawValue)" })
        }
        .padding(.leading, 40)
    }
}

// MARK: - New Home sections (t240u)

struct HomeExtraSection: View {
    let section: HomeSection
    @Environment(AppEnvironment.self) private var app
    @AppStorage(HomeSectionOptions.storageKey) private var optionsRaw = ""
    @AppStorage(ModulesDockPrefs.pinnedKey) private var pinnedRaw = ""

    private var opt: HomeSectionOptions.Value { HomeSectionOptions.value(section, in: optionsRaw) }
    private var scale: CGFloat { opt.density == .compact ? 0.8 : opt.density == .large ? 1.2 : 1 }

    /// Only actual pins. With no pins this section is nothing at all — it
    /// used to fall back to every installed module under a second
    /// "Your modules" header, duplicating the modules shelf above it.
    private var pinnedProducts: [CatalogueProduct] {
        let pinned = ModulesDockPrefs.decode(pinnedRaw)
        guard !pinned.isEmpty else { return [] }
        let byID = Dictionary(app.catalogue.products.map { ($0.moduleId, $0) }, uniquingKeysWith: { first, _ in first })
        return pinned.compactMap { byID[$0] }
    }

    var body: some View {
        if section == .pinnedModules, pinnedProducts.isEmpty {
            EmptyView()
        } else {
            card
        }
    }

    private var card: some View {
        Group {
            switch section {
            case .board: HomeBoardRail()
            case .pinnedModules: pinnedModules
            case .connect: ConnectPromoCard()
            case .favourites: favourites
            case .recentChats: recentChats
            case .reels: reels
            case .quote: HomeQuoteCard(compact: opt.density == .compact)
            default: EmptyView()
            }
        }
        .padding(opt.style == .card && section != .connect && section != .board ? 14 : 0)
        .background {
            if opt.style == .card && section != .connect && section != .board {
                ZStack {
                    BoardTileAmbienceView(theme: BoardStore.shared.tileTheme, seed: "section.\(section)")
                    Color.clear.modulaGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
        }
    }

    private func header(_ title: String, action: String, route: AppRoute) -> some View {
        ModulaSectionHeader(title: title, actionTitle: action, action: { app.navigation.push(route) }, style: .compact)
    }

    private var pinnedModules: some View {
        let products = pinnedProducts
        return VStack(alignment: .leading, spacing: 10) {
            header("Pinned modules", action: "All", route: .productHub(.collection(.installed)))
            Group {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 14) {
                        ForEach(products) { product in
                            Button {
                                app.navigation.open(.module(product.moduleId, localPath: nil))
                                HapticEngine.shared.play(.navigation)
                            } label: {
                                VStack(spacing: 6) {
                                    ProductArtwork(product: product, size: 52 * scale)
                                    Text(product.name).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                                        .lineLimit(2).multilineTextAlignment(.center)
                                        .frame(width: 72 * scale)
                                }
                            }
                            .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
                            .modulaCarouselReveal()
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
                .modulaHorizontalRail()
            }
        }
    }

    private var favourites: some View {
        let favs = app.calls.favourites.compactMap { CallsDirectory.contact(forConversation: $0, app: app) }
        return VStack(alignment: .leading, spacing: 10) {
            header("Favourites", action: "Calls", route: .messages(.calls))
            if favs.isEmpty {
                Text("Star people in Calls to call them from Home.").font(.footnote).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 14) {
                        ForEach(favs) { c in
                            Button {
                                if let id = c.conversationID { CallsActions.call(id, kind: .audio, app: app) }
                            } label: {
                                VStack(spacing: 6) {
                                    ModulaAvatar(initials: c.initials, url: c.avatarURL, size: 52 * scale, name: c.name)
                                        .overlay(alignment: .bottomTrailing) {
                                            Image(systemName: "phone.fill").font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(.white).frame(width: 20, height: 20)
                                                .background(Circle().fill(Color.green))
                                        }
                                    Text(c.name).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                                        .lineLimit(2).multilineTextAlignment(.center).frame(width: 70 * scale)
                                }
                            }
                            .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: .selection))
                            .accessibilityLabel("Call \(c.name)")
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
                .modulaHorizontalRail()
            }
        }
    }

    private var recentChats: some View {
        let count = opt.density == .compact ? 3 : opt.density == .large ? 6 : 4
        let recent = Array(app.messaging.visibleConversations.prefix(count))
        return VStack(alignment: .leading, spacing: 10) {
            header("Recent chats", action: "Messages", route: .messages(.inbox))
            if recent.isEmpty {
                Text("Your latest conversations show up here.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(recent) { c in
                Button {
                    app.navigation.push(.messages(.conversation(c.id)))
                    HapticEngine.shared.play(.navigation)
                } label: {
                    HStack(spacing: 12) {
                        let p = c.participants.first
                        ModulaAvatar(initials: p?.initials ?? "?", url: p?.avatarURL, size: 36 * scale, name: c.title)
                        Text(c.title).font(.subheadline.weight(c.isUnread ? .bold : .regular)).foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if c.isUnread { Circle().fill(Color.primary).frame(width: 8, height: 8).transition(.scale) }
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
                }
                .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: nil))
            }
        }
    }

    private var reels: some View {
        // A door to Reels, honestly drawn as one: three gradient
        // cards used to stand in for videos that were not these
        // videos, which is dummy content however pretty it was.
        Button {
            app.navigation.push(.reels(.feed))
            HapticEngine.shared.play(.navigation)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "play.rectangle.fill")
                    .font(.title2)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Reels").font(.headline).foregroundStyle(.primary)
                    Text("Short videos in modula").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 56 * scale)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: nil))
        .accessibilityLabel("Watch Reels")
        .accessibilityIdentifier("home.section.reels")
    }
}

/// On-device quote of the day plus a date fact; changes at midnight.
struct HomeQuoteCard: View {
    var compact = false
    static let quotes: [(String, String)] = [
        ("Simplicity is the ultimate sophistication.", "Leonardo da Vinci"),
        ("Make it work, make it right, make it fast.", "Kent Beck"),
        ("The best way to predict the future is to invent it.", "Alan Kay"),
        ("Stay hungry, stay foolish.", "Whole Earth Catalog"),
        ("Small steps every day.", "Unknown"),
        ("Done is better than perfect.", "Sheryl Sandberg"),
        ("What we think, we become.", "Buddha"),
        ("Creativity is intelligence having fun.", "Albert Einstein"),
        ("Well begun is half done.", "Aristotle"),
        ("Do one thing every day that scares you.", "Eleanor Roosevelt"),
        ("The details are not the details. They make the design.", "Charles Eames"),
        ("Be so good they can't ignore you.", "Steve Martin")
    ]

    var body: some View {
        let now = Date()
        let cal = Calendar.current
        let day = cal.ordinality(of: .day, in: .year, for: now) ?? 1
        let total = cal.range(of: .day, in: .year, for: now)?.count ?? 365
        let q = Self.quotes[day % Self.quotes.count]
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "quote.opening").font(.title3.weight(.bold)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(q.0).font(compact ? .subheadline.weight(.semibold) : .title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(q.1).font(.caption).foregroundStyle(.secondary)
                }
            }
            if !compact {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        // Year progress is what this bar shows; calling
                        // it On this day promised a memory it does not hold.
                        Label("Year so far", systemImage: "calendar").font(.caption.weight(.bold))
                        Spacer()
                        Text("Day \(day) · \(total - day) to go").font(.caption.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    ProgressView(value: Double(day), total: Double(total)).tint(.primary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.section.quote")
    }
}


/// Report / block confirmation dialogs, extracted from `HomeView.body` so
/// the main view expression stays type-checkable (the compiler times out on
/// the whole chain otherwise). Behaviour is unchanged.
private struct HomeReportDialogs: ViewModifier {
    @Binding var reportTarget: SocialPost?
    @Binding var blockTarget: SocialPost?
    var onReport: (SocialPost, ModulaReportCategory) -> Void
    var onBlock: (SocialPost) -> Void

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                "Report this post?",
                isPresented: Binding(get: { reportTarget != nil }, set: { if !$0 { reportTarget = nil } }),
                titleVisibility: .visible,
                presenting: reportTarget
            ) { post in
                ForEach(ModulaReportCategory.allCases) { reason in
                    Button(reason.title, role: .destructive) { onReport(post, reason) }
                }
                Button("Cancel", role: .cancel) { reportTarget = nil }
            } message: { post in
                Text("Reports about @\(post.author?.handle ?? "this account") are reviewed by modula.")
            }
            .confirmationDialog(
                "Block this account?",
                isPresented: Binding(get: { blockTarget != nil }, set: { if !$0 { blockTarget = nil } }),
                titleVisibility: .visible,
                presenting: blockTarget
            ) { post in
                Button("Block @\(post.author?.handle ?? "author")", role: .destructive) { onBlock(post) }
                Button("Cancel", role: .cancel) { blockTarget = nil }
            } message: { _ in
                Text("They won’t be able to follow you or see your posts, and you won’t see theirs.")
            }
    }
}


/// Identity of one feed row's rendered state.
struct HomeFeedRowKey: Equatable, Sendable {
    let post: SocialPost
    let mode: HomeMode
    let ownID: String?
    /// In the key on purpose: when the owned/pages lists land (or
    /// the acting context moves) a managed row must re-run and lose
    /// the stranger menu it was first drawn with.
    let ownership: PostOwnership
}


// MARK: - Briefing (local data only)

/// "Morning / Afternoon / Evening briefing" in the greeting card: nearest Board countdown, today's habits and
/// water, and whether you've checked in with your Moliboo. Everything is read from this phone; collapsed by
/// default to one summary line, expands in place.
struct HomeBriefingCard: View {
    /// The card was born inside the scenic greeting hero (white on
    /// scene). It now lives on the page as the compact briefing strip,
    /// so the host says which surface it sits on; the words, the items
    /// and the expansion are the same either way.
    var onScene: Bool = true
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("home.briefing.expanded") private var expanded = false
    @AppStorage("board.habit.v1") private var habitRaw = ""
    @AppStorage("board.water.v1") private var waterRaw = ""

    private struct Item: Identifiable { let id: String; let symbol: String; let text: String; var action: (() -> Void)? = nil }

    private static func dayKey(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    private func items(now: Date) -> [Item] {
        let widgets = BoardStore.shared.layout.pages.flatMap(\.widgets)
        let cal = Calendar.current
        let today = Self.dayKey(now)
        var out: [Item] = []
        // Nearest upcoming countdown.
        let countdowns = widgets.filter { $0.kinds.contains(.countdown) }.compactMap { w -> (String, Int)? in
            guard let d = BoardISO.date(w.setting("date", "")) else { return nil }
            let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: d)).day ?? -1
            return days >= 0 ? (w.setting("title", "Countdown"), days) : nil
        }.sorted { $0.1 < $1.1 }
        if let c = countdowns.first {
            out.append(Item(id: "countdown", symbol: "calendar.badge.clock",
                            text: c.1 == 0 ? "\(c.0) is today" : "\(c.1) day\(c.1 == 1 ? "" : "s") until \(c.0)"))
        }
        // Habits ticked today.
        let habits = widgets.filter { $0.kinds.contains(.habit) }
        if !habits.isEmpty {
            let done = habits.filter { h in
                habitRaw.split(separator: ";").contains { $0.hasPrefix("\(h.id)|") && $0.split(separator: "|").last?.split(separator: ",").contains(Substring(today)) == true }
            }.count
            out.append(Item(id: "habits", symbol: "checkmark.seal",
                            text: done == habits.count ? "All \(habits.count) habit\(habits.count == 1 ? "" : "s") done" : "\(done) of \(habits.count) habit\(habits.count == 1 ? "" : "s") done today"))
        }
        // Water.
        if let w = widgets.first(where: { $0.kinds.contains(.water) }) {
            let goal = Int(w.setting("goal", "8")) ?? 8
            let n = waterRaw.split(separator: ";").compactMap { e -> Int? in
                let p = e.split(separator: "|"); return p.count == 3 && p[0] == w.id && p[1] == today ? Int(p[2]) : nil
            }.first ?? 0
            out.append(Item(id: "water", symbol: "drop", text: n >= goal ? "Water goal met (\(n))" : "\(n) of \(goal) glasses of water"))
        }
        // Resident check-in only: unresolved adds no invented row.
        if let resident = MolibooResidentCenter.shared.state.companion {
            let life = MolibooCareStore.shared.life(for: resident.registryID)
            let streak = life.currentStreak(at: now)
            out.append(Item(id: "moliboo", symbol: life.checkedIn(on: now) ? "flame.fill" : "flame",
                            text: life.checkedIn(on: now) ? "Checked in with \(resident.displayName) · \(streak)-day streak" : (streak > 0 ? "Check in with \(resident.displayName) to keep your \(streak)-day streak" : "Say hi to \(resident.displayName) today"),
                            action: { app.navigation.push(.settings(.moliboo)) }))
        }
        return out
    }

    private func title(_ now: Date) -> String { Self.title(for: now) }

    /// Same clock as the greeting above it. The briefing used `hour < 12`
    /// alone, so at 03:11 the hero said "Good night" over a "Morning
    /// briefing" (2026-12-12 video).
    static func title(for date: Date, calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: date) {
        case 5..<12: "Morning briefing"
        case 12..<17: "Afternoon briefing"
        case 17..<22: "Evening briefing"
        default: "Night briefing"
        }
    }

    var body: some View {
        let now = Date()
        let list = items(now: now)
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.82)) { expanded.toggle() }
                HapticEngine.shared.play(.selection)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: HomeGreeting.symbol(for: now)).symbolRenderingMode(.multicolor)
                    Text(title(now)).font(.caption.weight(.bold))
                    if !expanded, let first = list.first {
                        Text("· \(first.text)").font(.caption).lineLimit(1).opacity(0.9)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .foregroundStyle(onScene ? Color.white : Color.primary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title(now))
            .accessibilityValue(expanded ? "Expanded" : (list.first?.text ?? ""))
            if expanded {
                ForEach(Array(list.enumerated()), id: \.element.id) { index, item in
                    // Only the row that goes somewhere is a button; the
                    // rest were disabled buttons, which VoiceOver reads
                    // as dimmed controls instead of plain facts.
                    Group {
                        if let action = item.action {
                            Button(action: action) {
                                Label(item.text, systemImage: item.symbol)
                                    .font(.caption.weight(.semibold)).foregroundStyle(onScene ? Color.white : Color.primary)
                                    .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        } else {
                            Label(item.text, systemImage: item.symbol)
                                .font(.caption.weight(.semibold)).foregroundStyle(onScene ? Color.white : Color.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6)))
                    .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.82).delay(Double(index) * 0.04), value: expanded)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: false, tint: onScene ? .black.opacity(0.30) : nil)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.briefing")
    }
}

// MARK: - Moliboo day mood (feature 4)
//
// The Moliboo reacts to the user's actual day, built only on the persisted
// care state, the streak and the clock — no new state store. Gentle, never
// nagging: a late-night nudge to rest, a celebration on a streak milestone, a
// quiet "I missed you" after a missed day, and a named care request when the
// stats say so. When no Moliboo is equipped it falls back to the legacy
// mood line, so the hero never reads differently for lack of a character.

struct MolibooDayMood {
    enum Tone: Equatable { case celebrate, sleepy, missedYou, needsCare, happy, calm }
    let tone: Tone
    /// One short line in the Moliboo's voice, for the hero.
    let line: String
    /// The care emotion this mood is grounded in (drives the figure's expression).
    let emotion: MolibooEmotion
    /// The 2D figure mood to render alongside the line.
    var mascotMood: MascotMood {
        switch tone {
        case .celebrate: .celebrate
        case .sleepy: .sleepy
        case .missedYou: .pleased
        case .needsCare: emotion == .sad ? .sad : .sleepy
        case .happy: .happy
        case .calm: .idle
        }
    }

    @MainActor
    static func resolve(now: Date, resident: MolibooGenesisCompanion?, streak: Int, calendar: Calendar = .current) -> MolibooDayMood {
        let hour = calendar.component(.hour, from: now)
        guard let resident else {
            // No resident claim at all — a plain day line, no sleepy Moliboo.
            let line = (5..<12).contains(hour) ? "Fresh start. What will you build today?" : (12..<17).contains(hour) ? "Build. Create. Explore." : (17..<21).contains(hour) ? "Golden hour. Catch up with your people." : "Winding down."
            return MolibooDayMood(tone: .calm, line: line, emotion: .calm)
        }
        let name = resident.displayName
        let care = MolibooCareStore.shared.state(for: resident.registryID)
        let life = MolibooCareStore.shared.life(for: resident.registryID)
        if care.asleep {
            return MolibooDayMood(tone: .sleepy, line: "Zzz…", emotion: .sleepy)
        }
        // Late at night and still here: a gentle nudge to rest, not a lecture.
        if hour >= 23 || hour < 5 {
            return MolibooDayMood(tone: .sleepy, line: "\(name) is getting sleepy — it's late. Shall we rest soon?", emotion: .sleepy)
        }
        // The Moliboo needs something: name the need, don't just say "sad".
        if care.emotion == .sad || care.emotion == .tired {
            let line: String
            if care.hunger > 80 { line = "\(name) is a bit peckish…" }
            else if care.energy < 25 { line = "\(name) is running low on energy…" }
            else if care.cleanliness < 25 { line = "\(name) could use a bath…" }
            else { line = "\(name) could use a little company." }
            return MolibooDayMood(tone: .needsCare, line: line, emotion: care.emotion)
        }
        // A missed day: the streak broke. Warm, not guilty.
        if life.lastCheckIn != nil && life.currentStreak(at: now, calendar: calendar) == 0 {
            return MolibooDayMood(tone: .missedYou, line: "\(name) missed you — glad you're back.", emotion: .calm)
        }
        if streak >= 7 {
            return MolibooDayMood(tone: .celebrate, line: "A whole week together. Your Moliboo is glowing.", emotion: .happy)
        }
        if streak >= 3 {
            return MolibooDayMood(tone: .happy, line: "\(streak) days in a row. Keep it going.", emotion: .happy)
        }
        return MolibooDayMood(tone: .calm, line: HomeMolibooGreeting.mood(hour: hour, streak: streak), emotion: care.emotion)
    }
}

// MARK: - Moliboo briefing (feature 1)
//
// A real briefing the Moliboo composes from what's already on the device:
// what you missed (unread chats, alerts, unseen stories) and the one thing
// worth focusing on (the Moliboo's care need, a streak milestone, or the
// unread queue). Deterministic text in the Moliboo's voice — it never invents
// facts. Calendar events are NOT included: the app has no EventKit access
// (see the manifest for the follow-up).

struct MolibooBriefing {
    var unreadChats: Int = 0
    var unreadAlerts: Int = 0
    var unseenStories: Int = 0
    var streak: Int = 0
    var careEmotion: MolibooEmotion = .calm
    var careNeedsAttention: Bool = false
    var timeOfDay: MolibooTimeOfDay = .morning

    var missedCount: Int { unreadChats + unreadAlerts + unseenStories }

    @MainActor
    static func snapshot(app: AppEnvironment, resident: MolibooGenesisCompanion?, now: Date = Date()) -> MolibooBriefing {
        let chats = app.messaging.accountUnreadCount ?? 0
        let alerts = app.activity.state(for: .all).unreadCount ?? 0
        let stories = app.stories.trayGroups.reduce(0) { $0 + ((!$1.isOwn && $1.hasStories && $1.ring == .unseen) ? 1 : 0) }
        var careEmotion: MolibooEmotion = .calm
        var needsCare = false
        if let resident {
            let care = MolibooCareStore.shared.state(for: resident.registryID)
            careEmotion = care.emotion
            needsCare = care.emotion == .sad || care.emotion == .tired
        }
        return MolibooBriefing(
            unreadChats: chats, unreadAlerts: alerts, unseenStories: stories,
            streak: MascotProgressStore.shared.streak,
            careEmotion: careEmotion, careNeedsAttention: needsCare,
            timeOfDay: MolibooTimeOfDay.at(now)
        )
    }

    /// One composed line, or nil when there is nothing real to report (the mood
    /// line already covers the quiet case, so the hero stays uncluttered).
    static func line(for briefing: MolibooBriefing, resident: MolibooGenesisCompanion?) -> String? {
        var missed: [String] = []
        if briefing.unreadChats > 0 { missed.append("\(briefing.unreadChats) chat\(briefing.unreadChats == 1 ? "" : "s")") }
        if briefing.unreadAlerts > 0 { missed.append("\(briefing.unreadAlerts) alert\(briefing.unreadAlerts == 1 ? "" : "s")") }
        if briefing.unseenStories > 0 { missed.append("\(briefing.unseenStories) new stor\(briefing.unseenStories == 1 ? "y" : "ies")") }
        let missedText = missed.isEmpty ? nil : "\(missed.joined(separator: " and ")) waiting."
        let name = resident?.displayName
        let focus: String?
        if briefing.careNeedsAttention, let name {
            focus = "\(name) could use a little care today."
        } else if briefing.streak >= 7 {
            focus = "A whole week — keep the streak going."
        } else if briefing.missedCount > 0 {
            focus = "Catch up when you're ready."
        } else {
            focus = nil
        }
        switch (missedText, focus) {
        case (let m?, let f?): return "\(m) \(f)"
        case (let m?, nil): return m
        case (nil, let f?): return f
        case (nil, nil): return nil
        }
    }
}
