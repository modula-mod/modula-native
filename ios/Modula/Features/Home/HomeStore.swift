import Foundation
import Observation

@MainActor @Observable
final class HomeStore {
    private let repository: any HomeRepository
    private let posts: PostStateStore
    private let postActions: PostActionController
    private(set) var modes: [HomeMode: HomeModeState] = [
        .following: HomeModeState(),
        .forYou: HomeModeState(),
        .modules: HomeModeState()
    ] { didSet { modesRevision &+= 1 } }
    /// Memo for `visiblePosts(for:)`: Home asked for it 3+ times per body pass (and once
    /// per filter chip), each time filtering + resolving the whole feed.
    @ObservationIgnored private var modesRevision: UInt64 = 0
    @ObservationIgnored private var visibleMemo: [HomeMode: VisibleMemo] = [:]
    /// Instruments: `FeedFirstPaint` runs from the first feed request to the first rendered row.
    @ObservationIgnored private var feedPaintSignposted = false
    /// Settings → Safety → Muted → Words (on this device). Observed, so Home re-filters on change.
    private(set) var mutedWords: [String] = ModulaMutedWords.load()

    func setMutedWords(_ words: [String]) {
        let cleaned = ModulaMutedWords.normalise(words)
        ModulaMutedWords.save(cleaned)
        mutedWords = cleaned
    }

    private struct VisibleMemo {
        let modes: UInt64
        let posts: UInt64
        let options: HomeFeedDisplayOptions
        var muted: [String] = []
        let value: [SocialPost]
    }
    private(set) var actionError: String?
    var isOfflineHint = false
    /// Bumped by every refresh. A page that was requested under an older generation is
    /// dropped instead of overwriting the refreshed list (pull-to-refresh while the
    /// next page is still loading used to resurrect the stale feed).
    private var generations: [HomeMode: Int] = [:]
    /// Bumped when a refresh settles -- success, failure, or cached
    /// fallback alike -- never when one starts. The view keys its
    /// starved-paging task on this (review 6342239816): a failed
    /// refresh with content bumps the generation, so the starved
    /// budget key changes and the manual "Load more" disappears, yet
    /// lastRefresh (success only) does not move, so keying on that
    /// left the feed stalled with no automatic paging and no manual
    /// action. The generation alone cannot be the key either: it
    /// changes at refresh start, so the loop would run while
    /// refreshing, fail the loaded guard, and exit before the
    /// failure lands. Observed, so the task identity changes.
    private(set) var refreshCompletionEpochs: [HomeMode: Int] = [:]

    func refreshCompletionEpoch(for mode: HomeMode) -> Int {
        refreshCompletionEpochs[mode, default: 0]
    }
    /// Bumped only when `syncVisibleEngagement` actually drops items
    /// from a mode -- a local Hide, Not interested, report, block or
    /// delete taking rows out of the loaded list. The view keys its
    /// starved-paging task on this too (review 6342323197): locally
    /// hidden posts decide which loaded posts are visible just as
    /// much as the chip, display options and muted words do, but
    /// they are in none of those, so hiding one of exactly three
    /// visible rows left two rows, a cursor, an unspent budget, the
    /// row trigger off below the threshold and no manual action --
    /// the stall this paging exists to remove. A count of removals,
    /// never the items or the cursor: a page landing (including its
    /// retention trim) bumps nothing here, so the starved loop's own
    /// fetch can never cancel itself, and an engagement-only sync
    /// does not rerun it either. Per mode, so a removal in one feed
    /// does not re-evaluate another. Observed, so the task identity
    /// changes; the store ledger, the in-flight waiter and the
    /// cancellation refund keep the rerun bounded and deduped if a
    /// page is already out, and an already-exhausted budget simply
    /// leaves the manual action showing.
    private(set) var localRemovalEpochs: [HomeMode: Int] = [:]

    func localRemovalEpoch(for mode: HomeMode) -> Int {
        localRemovalEpochs[mode, default: 0]
    }
    /// Automatic starved-paging attempts spent, keyed by mode +
    /// generation + the view's filter key. Kept in the store, not the
    /// view, so a view rebuild cannot reset the bound into a retry loop.
    /// Observed: the honest "Load more" appears when a budget ends.
    private(set) var starvedPagingAttempts: [String: Int] = [:]
    /// How a page someone else started ended, for a starved loop that
    /// had to wait for it: only an advanced cursor (or the other task
    /// being cancelled before it really ran) earns a fresh look.
    private enum LoadMoreFinish { case advanced, failed, nonAdvancing, cancelled, stale }
    /// The page currently in flight per mode, and the starved loops
    /// waiting on that exact page. Keyed by a per-page id, not the
    /// mode: a refresh can put the feed back to `.loaded` while a stale
    /// page is still out, so a newer page can start before the stale
    /// one lands -- and the stale finish must not wake the new page's
    /// waiters with the wrong outcome.
    @ObservationIgnored private var nextLoadMoreID = 0
    @ObservationIgnored private var inFlightLoadMoreIDs: [HomeMode: Int] = [:]
    @ObservationIgnored private var loadMoreWaiters: [Int: [CheckedContinuation<LoadMoreFinish, Never>]] = [:]
    private(set) var displayOptions: [String: HomeFeedDisplayOptions] = [:]
    private let displayOptionsKey = "modula.native.home.feed-display.v1"

    convenience init(client: GreenfieldClient, posts: PostStateStore, postActions: PostActionController) {
        self.init(repository: GreenfieldHomeRepository(client: client), posts: posts, postActions: postActions)
    }

    /// The repository seam the paging tests use; production always
    /// passes `GreenfieldHomeRepository` through the client init above.
    init(repository: any HomeRepository, posts: PostStateStore, postActions: PostActionController) {
        self.repository = repository
        self.posts = posts
        self.postActions = postActions
        if let data = UserDefaults.standard.data(forKey: displayOptionsKey),
           let decoded = try? JSONDecoder().decode([String: HomeFeedDisplayOptions].self, from: data) {
            displayOptions = decoded
        }
    }

    func displayOptions(for feedID: String) -> HomeFeedDisplayOptions {
        // Settings → Feed supplies the defaults; a per-feed choice made on Home wins.
        // Keys are feed ids — the three modes' raw values are their feed ids,
        // so choices made before feeds became segments carry over unchanged.
        displayOptions[feedID] ?? HomeFeedDisplayOptions(
            mediaOnly: ModulaPreferences.feedMediaOnlyByDefault,
            hideModules: ModulaPreferences.feedHideModulePostsByDefault
        )
    }

    func displayOptions(for mode: HomeMode) -> HomeFeedDisplayOptions {
        displayOptions(for: mode.rawValue)
    }

    func setDisplayOptions(_ options: HomeFeedDisplayOptions, for feedID: String) {
        displayOptions[feedID] = options
        if let data = try? JSONEncoder().encode(displayOptions) {
            UserDefaults.standard.set(data, forKey: displayOptionsKey)
        }
    }

    func setDisplayOptions(_ options: HomeFeedDisplayOptions, for mode: HomeMode) {
        setDisplayOptions(options, for: mode.rawValue)
    }

    /// Scroll offset per feed id, kept for the session: switching back to a
    /// feed restores where you left it; a feed never visited this session
    /// opens at the top.
    @ObservationIgnored private var scrollOffsets: [String: CGFloat] = [:]

    func scrollOffset(for feedID: String) -> CGFloat? { scrollOffsets[feedID] }

    func saveScrollOffset(_ offset: CGFloat, for feedID: String) {
        scrollOffsets[feedID] = offset
    }

    /// Whether a post passes this feed's display options + the global muted
    /// words — the same filter the social timelines use, applied to post
    /// items of a server feed in Home's slot.
    func showsPost(_ post: SocialPost, for feedID: String) -> Bool {
        postVisibility(for: feedID)(post)
    }

    /// The same check with the feed's options and the folded muted words
    /// resolved once, for filtering a whole server timeline. `showsPost`
    /// per row re-read the per-feed options (and, with no per-feed choice,
    /// two UserDefaults preferences) and re-folded every muted word for
    /// every post, on every Home body pass.
    func postVisibility(for feedID: String) -> (SocialPost) -> Bool {
        let options = displayOptions(for: feedID)
        let muted = ModulaMutedWords.Matcher(words: mutedWords)
        return { Self.shows($0, options: options, muted: muted) }
    }

    @ObservationIgnored private var followingIDsMemo: (revision: UInt64, value: Set<String>)?

    /// Authors in the Following feed — Home's "friends first" ordering used to rebuild this Set on every
    /// body pass (including ones triggered by scrolling). Memoised on the feed revision.
    func followingAuthorIDs() -> Set<String> {
        let items = state(for: .following).items   // keep observation tracking
        if let memo = followingIDsMemo, memo.revision == modesRevision { return memo.value }
        let value = Set(items.compactMap { $0.author?.id })
        followingIDsMemo = (modesRevision, value)
        return value
    }

    func visiblePosts(for mode: HomeMode) -> [SocialPost] {
        // Read the observed inputs every time so SwiftUI keeps tracking them.
        let items = state(for: mode).items
        let postsRevision = posts.revision
        let options = displayOptions(for: mode)
        let muted = mutedWords
        if let memo = visibleMemo[mode], memo.modes == modesRevision,
           memo.posts == postsRevision, memo.options == options, memo.muted == muted {
            return memo.value
        }
        let value = applyDisplay(visibleItems(items), mode: mode)
        visibleMemo[mode] = VisibleMemo(modes: modesRevision, posts: postsRevision, options: options, muted: muted, value: value)
        return value
    }

    func state(for mode: HomeMode) -> HomeModeState {
        modes[mode] ?? HomeModeState()
    }

    func summary(for mode: HomeMode) -> FeedSummary {
        let state = modes[mode] ?? HomeModeState()
        return .aggregate(from: visiblePosts(for: mode), rankingVersion: state.rankingVersion)
    }

    func loadIfNeeded(_ mode: HomeMode, signedIn: Bool) async {
        if mode.requiresAuth && !signedIn {
            modes[mode] = HomeModeState(loadState: .loaded)
            return
        }
        let current = state(for: mode)
        guard current.loadState.needsInitialLoad else { return }
        await refresh(mode, signedIn: signedIn)
    }

    func refresh(_ mode: HomeMode, signedIn: Bool) async {
        if mode.requiresAuth && !signedIn {
            modes[mode] = HomeModeState(loadState: .loaded)
            isOfflineHint = false
            return
        }
        generations[mode, default: 0] += 1
        let generation = generations[mode, default: 0]
        // Every exit settles, with the state already published above
        // the return: a success, a failure that keeps the content, a
        // cached fallback, a failure with nothing. A superseded
        // refresh bumps it too, harmlessly: the refresh that took
        // the list has already published loading or refreshing, so
        // that rerun spends no budget, and the winning refresh bumps
        // the epoch again when it lands -- the last word always gets
        // a re-evaluation.
        defer { refreshCompletionEpochs[mode, default: 0] += 1 }
        var state = self.state(for: mode)
        if !feedPaintSignposted {
            feedPaintSignposted = true
            ModulaSignpost.begin("FeedFirstPaint")
        }
        // Publish the in-flight state before the first await: a second
        // caller used to find the feed still idle while the warm page was
        // being read, and start a duplicate refresh.
        let isInitialLoad = state.loadState.needsInitialLoad
        if state.items.isEmpty { state.loadState = .loading; modes[mode] = state }
        // Stale-while-revalidate: paint last launch's first page now, replace it when
        // the network answers (no "New posts" pill for that swap). Initial
        // load only — pulling to refresh a feed the server has since emptied
        // must not flash last launch's posts back on screen.
        var seededFromWarm = false
        if isInitialLoad, state.items.isEmpty, let warm = await repository.warmPage(mode: mode),
           generation == generations[mode, default: 0], self.state(for: mode).items.isEmpty {
            postActions.ingest(warm.items)
            state.items = warm.items.map(posts.resolved)
            state.nextCursor = nil
            state.hasMore = false
            state.rankingVersion = warm.rankingVersion
            seededFromWarm = true
        }
        let previousFirstID = seededFromWarm ? nil : state.items.first?.id
        let hasContent = !state.items.isEmpty
        state.loadState = hasContent ? .refreshing : .loading
        state.lastError = nil
        state.loadMoreError = nil
        state.newerAvailable = false
        state.newer = nil
        modes[mode] = state
        do {
            let page = try await repository.refresh(mode: mode)
            guard generation == generations[mode, default: 0] else { return }
            postActions.ingest(page.items)
            if hasContent, let previousFirstID, let freshFirst = page.items.first?.id, freshFirst != previousFirstID {
                state.newerAvailable = true
                state.newer = HomeNewerSummary.make(previousFirstID: previousFirstID, fresh: page.items)
            }
            state.items = page.items.map(posts.resolved)
            state.nextCursor = page.nextCursor
            state.hasMore = page.hasMore
            state.rankingVersion = page.rankingVersion
            state.loadState = .loaded
            state.lastRefresh = Date()
            state.lastError = nil
            modes[mode] = state
            actionError = nil
            isOfflineHint = false
        } catch let api as APIError {
            guard generation == generations[mode, default: 0] else { return }
            if hasContent {
                state.loadState = .loaded
                state.lastError = api.userFacingMessage
                modes[mode] = state
                actionError = api.userFacingMessage
                isOfflineHint = api != .unauthenticated
            } else if let cached = await repository.cachedPage(mode: mode), !cached.items.isEmpty {
                postActions.ingest(cached.items)
                state.items = cached.items.map(posts.resolved)
                state.nextCursor = cached.nextCursor
                state.hasMore = cached.hasMore
                state.rankingVersion = cached.rankingVersion
                state.loadState = .loaded
                state.lastError = api.userFacingMessage
                modes[mode] = state
                isOfflineHint = true
            } else {
                state.loadState = .failed(api.userFacingMessage)
                state.lastError = api.userFacingMessage
                modes[mode] = state
                isOfflineHint = false
            }
            if api == .unauthenticated { isOfflineHint = false }
        } catch {
            guard generation == generations[mode, default: 0] else { return }
            let message = "Unable to load home feed."
            if hasContent {
                state.loadState = .loaded
                modes[mode] = state
                actionError = message
                isOfflineHint = true
            } else if let cached = await repository.cachedPage(mode: mode), !cached.items.isEmpty {
                postActions.ingest(cached.items)
                state.items = cached.items.map(posts.resolved)
                state.nextCursor = cached.nextCursor
                state.hasMore = cached.hasMore
                state.rankingVersion = cached.rankingVersion
                state.loadState = .loaded
                state.lastError = message
                modes[mode] = state
                isOfflineHint = true
            } else {
                state.loadState = .failed(message)
                modes[mode] = state
            }
        }
    }

    /// Fetches one next page. Returns true only when a page landed and
    /// the cursor advanced (or ended): a call that could not start
    /// (not `.loaded` -- which is also the in-flight dedupe, since the
    /// first caller publishes `.loadingMore` synchronously on the main
    /// actor), a page dropped by a newer refresh, a failure, and a
    /// non-advancing cursor all return false, so automatic callers stop
    /// instead of looping.
    @discardableResult
    func loadMore(_ mode: HomeMode) async -> Bool {
        var state = self.state(for: mode)
        guard state.hasMore || state.nextCursor != nil else { return false }
        guard let cursor = state.nextCursor, state.loadState == .loaded else { return false }
        state.loadState = .loadingMore
        state.loadMoreError = nil
        modes[mode] = state
        // Registered in the same synchronous step that publishes
        // `.loadingMore`, so a starved loop that sees the state always
        // finds the page to wait for. The defer wakes its waiters on
        // every exit, with the state already published.
        nextLoadMoreID += 1
        let loadMoreID = nextLoadMoreID
        inFlightLoadMoreIDs[mode] = loadMoreID
        var finish = LoadMoreFinish.failed
        defer {
            if inFlightLoadMoreIDs[mode] == loadMoreID { inFlightLoadMoreIDs[mode] = nil }
            for waiter in loadMoreWaiters.removeValue(forKey: loadMoreID) ?? [] {
                waiter.resume(returning: finish)
            }
        }
        let generation = generations[mode, default: 0]
        do {
            let page = try await repository.page(mode: mode, cursor: cursor)
            // A refresh started meanwhile owns the list now; drop this stale page.
            guard generation == generations[mode, default: 0] else {
                finish = .stale
                return false
            }
            state = self.state(for: mode)
            postActions.ingest(page.items)
            let existing = Set(state.items.map(\.id))
            state.items.append(contentsOf: page.items.filter { !existing.contains($0.id) }.map(posts.resolved))
            // Speed: the list used to grow without bound — a long scroll session
            // kept every post in memory and in every derived computation. Keep
            // the most recent window; the cursor is server-side, so paging on
            // from the retained tail still works, and pull-to-refresh restores
            // the head.
            if state.items.count > Self.maxRetainedItemsPerMode {
                state.items.removeFirst(state.items.count - Self.maxRetainedItemsPerMode)
            }
            state.nextCursor = page.nextCursor
            state.hasMore = page.hasMore
            if let ranking = page.rankingVersion { state.rankingVersion = ranking }
            state.loadState = .loaded
            modes[mode] = state
            finish = page.nextCursor != cursor ? .advanced : .nonAdvancing
            return page.nextCursor != cursor
        } catch {
            guard generation == generations[mode, default: 0] else {
                finish = .stale
                return false
            }
            state = self.state(for: mode)
            state.loadState = .loaded
            // A filter change cancels the starved task mid-page: that
            // is the person moving on, not a failure to report.
            if Task.isCancelled {
                finish = .cancelled
                modes[mode] = state
                return false
            }
            state.loadMoreError = (error as? APIError)?.userFacingMessage ?? "Could not load more."
            modes[mode] = state
            return false
        }
    }

    // MARK: Filter-proof paging (council session 2, Home only)

    /// Below this many visible rows the feed is starved: the row
    /// trigger may not exist at all (a filter emptied the loaded
    /// pages), so the store looks further on its own.
    static let starvedVisibleThreshold = 3
    /// Automatic starved pages per mode + generation + filter state.
    /// Three pages is up to ~90 extra posts for a filter that may match
    /// none -- a stated data and server cost, kept small while the
    /// batched feed hydration is undeployed. A failure or a
    /// non-advancing cursor ends the budget at once; after it, only
    /// the person's own "Load more" fetches, one page per tap.
    static let maxAutomaticStarvedPages = 3
    /// Rows from the end where normal paging starts. Pages are 30;
    /// 3-from-end started the request after a fast scroll had already
    /// reached the skeleton. The trade: stopping at row 22 of 30 can
    /// cost one page not read. One constant to tune on phone evidence.
    static let pagingTriggerDistance = 8

    private func starvedKey(_ mode: HomeMode, filterKey: String) -> String {
        "\(mode.rawValue)|\(generations[mode, default: 0])|\(filterKey)"
    }

    /// Whether automatic starved paging has spent its budget for this
    /// filter state, so the view can offer the manual action instead.
    func starvedPagingExhausted(_ mode: HomeMode, filterKey: String) -> Bool {
        (starvedPagingAttempts[starvedKey(mode, filterKey: filterKey)] ?? 0) >= Self.maxAutomaticStarvedPages
    }

    /// Fetches further pages while fewer than `starvedVisibleThreshold`
    /// rows are actually visible. The chip filter lives in the view, so
    /// the view supplies the recount; no filter logic is duplicated
    /// here. The recount runs after each page lands -- including the
    /// retention trim, which can remove the head of a long starved
    /// feed -- so the loop never assumes a page helped. Bounded by
    /// `maxAutomaticStarvedPages` attempts, failed and non-advancing
    /// ones included, and never refetched for an exhausted state.
    ///
    /// A page someone else already started -- the 8-from-end row, a
    /// manual tap -- is waited for, not walked away from (review
    /// 6342148391): returning on `.loadingMore` left the new filter
    /// stalled when that page landed still starved, because nothing
    /// in the view's task id changed on the landing, the row trigger
    /// is off below the threshold, and the unspent budget hid the
    /// manual action. Waiting here, rather than keying the view task
    /// on the raw load state, also means this loop's own fetch can
    /// never cancel itself. The waited-for page spends none of this
    /// filter's budget; its failure or non-advancing cursor ends the
    /// budget without an automatic retry, so the manual action shows.
    func loadMoreIfStarved(_ mode: HomeMode, filterKey: String, visibleCount: @MainActor () -> Int) async {
        let key = starvedKey(mode, filterKey: filterKey)
        while !Task.isCancelled, visibleCount() < Self.starvedVisibleThreshold {
            let state = self.state(for: mode)
            if state.loadState == .loadingMore {
                guard let loadMoreID = inFlightLoadMoreIDs[mode] else { return }
                // The continuation registers synchronously on the main
                // actor, so the page cannot finish in between. A
                // cancelled loop is dropped by the while check as soon
                // as the page it waited for ends.
                switch await withCheckedContinuation({ loadMoreWaiters[loadMoreID, default: []].append($0) }) {
                case .advanced, .cancelled:
                    continue
                case .failed, .nonAdvancing:
                    starvedPagingAttempts[key] = Self.maxAutomaticStarvedPages
                    return
                case .stale:
                    // A refresh took the list. Whether this page lands
                    // before or after that refresh settles, the
                    // refresh-completion epoch gives the view a new
                    // task that owns paging -- a failed refresh too
                    // (review 6342239816).
                    return
                }
            }
            guard state.loadState == .loaded, state.nextCursor != nil else { return }
            let spent = starvedPagingAttempts[key] ?? 0
            guard spent < Self.maxAutomaticStarvedPages else { return }
            starvedPagingAttempts[key] = spent + 1
            guard await loadMore(mode) else {
                if Task.isCancelled {
                    // The page never really ran; give the attempt back.
                    starvedPagingAttempts[key] = spent
                    return
                }
                // Failure, non-advancing cursor, or a refresh took the
                // list: automatic paging for this state is over. A
                // view rebuild must not retry it (a 429 least of all);
                // the manual action stays available.
                starvedPagingAttempts[key] = Self.maxAutomaticStarvedPages
                return
            }
        }
    }

    func ingestPublished(_ post: SocialPost) {
        posts.upsert(post)
        // Only an explicit public from the server. A missing audience
        // used to count as public and insert the post into Following.
        let isPublic = AudienceSelection.known(greenfield: post.audience) == .everyone
        guard isPublic else { return }
        var state = self.state(for: .following)
        if let index = state.items.firstIndex(where: { $0.id == post.id }) {
            state.items[index] = post
        } else {
            state.items.insert(post, at: 0)
        }
        modes[.following] = state
    }

    func acknowledgeNewer(_ mode: HomeMode) {
        // One assignment, so the feed revision (and every memo keyed on
        // it) is invalidated once, not twice.
        guard var state = modes[mode], state.newerAvailable || state.newer != nil else { return }
        state.newerAvailable = false
        state.newer = nil
        modes[mode] = state
    }

    func toggleLike(_ post: SocialPost, mode: HomeMode) async {
        postActions.ingest(post)
        await postActions.toggleLike(post)
        sync(postID: post.id, mode: mode)
        actionError = postActions.lastError
    }

    func toggleSave(_ post: SocialPost, mode: HomeMode) async {
        postActions.ingest(post)
        await postActions.toggleSave(post)
        sync(postID: post.id, mode: mode)
        actionError = postActions.lastError
    }

    func toggleRepost(_ post: SocialPost, mode: HomeMode) async {
        postActions.ingest(post)
        await postActions.toggleRepost(post)
        sync(postID: post.id, mode: mode)
        actionError = postActions.lastError
    }

    /// Sign-out / account switch: drop the previous account's in-memory data so the next
    /// account never sees it while its own first page loads (stores outlive the session).
    func resetForAccountChange() {
        for mode in Array(modes.keys) { generations[mode, default: 0] += 1 }
        modes = modes.mapValues { _ in HomeModeState() }
        // Nothing derived from the previous account survives either: not
        // the memoised timelines, and not where they had scrolled to.
        visibleMemo.removeAll()
        followingIDsMemo = nil
        scrollOffsets.removeAll()
        starvedPagingAttempts.removeAll()
        actionError = nil
        isOfflineHint = false
    }

    func clearActionError() {
        actionError = nil
        postActions.clearError()
    }

    /// Re-resolve feed rows from the shared post store (after engagement elsewhere).
    func syncVisibleEngagement() {
        for mode in HomeMode.allCases {
            guard var state = modes[mode] else { continue }
            let items = visibleItems(state.items.map(posts.resolved))
            // Unchanged modes keep their identity: reassigning all three
            // bumped the shared revision three times and threw away every
            // memoised timeline for one like elsewhere in the app.
            guard items != state.items else { continue }
            // `visibleItems` only filters and re-resolves, so a
            // shorter list is exactly a local removal; the same
            // count is engagement catching up.
            let removed = items.count < state.items.count
            state.items = items
            modes[mode] = state
            // After the state, so the starved-paging rerun this
            // triggers recounts the list the person is now looking
            // at, loaded state and cursor preserved.
            if removed { localRemovalEpochs[mode, default: 0] += 1 }
        }
    }

    /// Retained items per mode (see `loadMore`).
    static let maxRetainedItemsPerMode = 150

    /// Re-resolves one post from the shared post store after a like/save/repost.
    /// Only the modes that actually contain the post are re-mapped — this used
    /// to re-map all three modes' whole lists (and bump `modesRevision` for
    /// each), invalidating every memoised feed list on every single like.
    private func sync(postID: SocialPostID, mode: HomeMode) {
        for other in HomeMode.allCases {
            guard var state = modes[other] else { continue }
            guard let index = state.items.firstIndex(where: { $0.id == postID }) else { continue }
            state.items[index] = posts.resolved(state.items[index])
            modes[other] = state
        }
    }

    private func visibleItems(_ items: [SocialPost]) -> [SocialPost] {
        items.filter { !posts.isHidden($0.id) }.map(posts.resolved)
    }

    private func applyDisplay(_ items: [SocialPost], mode: HomeMode) -> [SocialPost] {
        applyDisplay(items, options: displayOptions(for: mode))
    }

    private func applyDisplay(_ items: [SocialPost], options: HomeFeedDisplayOptions) -> [SocialPost] {
        let muted = ModulaMutedWords.Matcher(words: mutedWords)
        return items.filter { Self.shows($0, options: options, muted: muted) }
    }

    private static func shows(_ post: SocialPost, options: HomeFeedDisplayOptions, muted: ModulaMutedWords.Matcher) -> Bool {
        if muted.matches(post.text) { return false }
        if options.hideModules, post.kind == .module { return false }
        if options.mediaOnly, !post.hasMedia, post.kind != .media, post.kind != .carousel, post.kind != .video {
            return false
        }
        return true
    }
}


/// Muted words: case/diacritic-insensitive whole-word (or #tag) match on post text. Stored on
/// this device only; there is no server muted-words endpoint.
enum ModulaMutedWords {
    static let key = "safety.mutedWords.v1"

    static func load() -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func save(_ words: [String]) { UserDefaults.standard.set(words, forKey: key) }

    static func normalise(_ words: [String]) -> [String] {
        var seen = Set<String>()
        return words.compactMap { raw in
            let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard word.count >= 2, word.count <= 60 else { return nil }
            let fold = word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            return seen.insert(fold).inserted ? word : nil
        }
        .prefix(200).map { $0 }
    }

    static func matches(_ text: String?, words: [String]) -> Bool {
        Matcher(words: words).matches(text)
    }

    /// Muted words folded once. Filtering a timeline used to case- and
    /// diacritic-fold every word again for every post (200 words x 150
    /// retained posts, on the main actor, whenever the memo missed).
    struct Matcher: Sendable {
        private let needles: [String]

        init(words: [String]) {
            needles = words
                .map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
                .filter { !$0.isEmpty }
        }

        func matches(_ text: String?) -> Bool {
            guard !needles.isEmpty, let text, !text.isEmpty else { return false }
            let haystack = " " + text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) + " "
            for needle in needles {
                var searchRange = haystack.startIndex..<haystack.endIndex
                while let range = haystack.range(of: needle, range: searchRange) {
                    let before = haystack[haystack.index(before: range.lowerBound)]
                    let after = range.upperBound < haystack.endIndex ? haystack[range.upperBound] : " "
                    let boundary: (Character) -> Bool = { !($0.isLetter || $0.isNumber) }
                    if (boundary(before) || needle.hasPrefix("#")) && boundary(after) { return true }
                    searchRange = range.upperBound..<haystack.endIndex
                }
            }
            return false
        }
    }
}
