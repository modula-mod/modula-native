import XCTest
@testable import Modula

@MainActor
final class Round51Tests: XCTestCase {
    func testSavedEmptyCopy() {
        XCTAssertEqual(SavedView.emptyMessage(query: "cats", mediaOnly: true, folder: "Trips"), "No saved posts match “cats”.")
        XCTAssertEqual(SavedView.emptyMessage(query: "", mediaOnly: true, folder: "Trips"), "No photos or videos in “Trips” yet.")
        XCTAssertEqual(SavedView.emptyMessage(query: "", mediaOnly: true, folder: nil), "No saved posts with photos or videos yet.")
        XCTAssertTrue(SavedView.emptyMessage(query: "", mediaOnly: false, folder: "Trips").hasPrefix("Nothing in “Trips”"))
    }

    func testFolderCountsOnePass() {
        let counts = SavedFolderStore.counts(of: ["a", "b", "c"], assignments: ["a": "Trips", "c": "Trips", "z": "Food"])
        XCTAssertEqual(counts, ["Trips": 2])
    }
}

/// Native audit 2026-12-10, items 7 (Connections), 8 (GUBIC lobby) and
/// 16 (Saved footer): no list may claim to be empty or finished when a
/// request failed or a page is still missing.
@MainActor
final class AuditHonestyTests: XCTestCase {
    private func people(
        _ loadState: ProfileLoadState = .loaded,
        hasMore: Bool = false,
        isLoadingMore: Bool = false,
        lastError: String? = nil,
        pageError: String? = nil
    ) -> ProfileCollectionState<ModulaProfile> {
        var collection = ProfileCollectionState<ModulaProfile>()
        collection.loadState = loadState
        collection.hasMore = hasMore
        collection.nextCursor = hasMore ? "cursor" : nil
        collection.isLoadingMore = isLoadingMore
        collection.lastError = lastError
        collection.pageError = pageError
        return collection
    }

    // MARK: Audit 7 — Connections

    func testConnectionsCompleteOnlyWhenBothListsLoadedInFull() {
        XCTAssertEqual(ProfileConnectionsPresentation.resolve([people(), people()]), .complete)
    }

    func testConnectionsMutualOnALaterPageIsPartialNotEmpty() {
        // Followers exhausted, following still has a page: the mutual may be
        // on it, so the intersection must not read as a true empty.
        let sources = [people(), people(hasMore: true)]
        XCTAssertEqual(ProfileConnectionsPresentation.resolve(sources), .partial)
        XCTAssertEqual(ProfilePeopleFooter.resolve(sources), .loadMore)
    }

    func testConnectionsFailedFollowingRequestIsFailed() {
        let sources = [people(), people(.failed("Unable to load people."), lastError: "Unable to load people.")]
        XCTAssertEqual(ProfileConnectionsPresentation.resolve(sources), .failed)
        XCTAssertEqual(ProfilePeopleFooter.resolve(sources), .retryRefresh("Unable to load people."))
    }

    func testConnectionsStillLoadingWinsOverFailureAndPartial() {
        XCTAssertEqual(
            ProfileConnectionsPresentation.resolve([people(.loading), people(.failed("x"), lastError: "x")]),
            .loading
        )
        XCTAssertEqual(ProfileConnectionsPresentation.resolve([people(.idle), people(hasMore: true)]), .loading)
    }

    func testConnectionsFailedPageAndFailedRefreshArePartialWithRetry() {
        let page = [people(hasMore: true, pageError: "Couldn’t load more people."), people()]
        XCTAssertEqual(ProfileConnectionsPresentation.resolve(page), .partial)
        // The failed cursor is retried, not silently offered as a fresh page.
        XCTAssertEqual(ProfilePeopleFooter.resolve(page), .retryPage("Couldn’t load more people."))

        let refresh = [people(lastError: "Unable to refresh people."), people()]
        XCTAssertEqual(ProfileConnectionsPresentation.resolve(refresh), .partial)
        XCTAssertEqual(ProfilePeopleFooter.resolve(refresh), .retryRefresh("Unable to refresh people."))
    }

    func testPeopleFooterSpinsOnlyWhileARequestIsInFlight() {
        XCTAssertEqual(ProfilePeopleFooter.resolve([people(hasMore: true, isLoadingMore: true)]), .loading)
        XCTAssertEqual(ProfilePeopleFooter.resolve([people(.refreshing)]), .loading)
        XCTAssertEqual(ProfilePeopleFooter.resolve([people()]), .none)
    }

    // MARK: Audit 8 — GUBIC lobby

    func testLobbyLeaveSuccessIsTheOnlyDismissal() async {
        let failure = await GubicLobbyHonesty.attemptLeave(isHost: false) {}
        XCTAssertNil(failure)
    }

    func testLobbyFailedLeaveKeepsTheRoomOpenWithAMessage() async {
        struct Offline: LocalizedError { var errorDescription: String? { "You are offline." } }
        let guest = await GubicLobbyHonesty.attemptLeave(isHost: false) { throw Offline() }
        XCTAssertEqual(guest, "You couldn’t leave, so you are still in this lobby. You are offline.")
        let host = await GubicLobbyHonesty.attemptLeave(isHost: true) { throw Offline() }
        XCTAssertEqual(host, "The lobby couldn’t be closed, so it is still open. You are offline.")
    }

    func testLobbyGameplayNoteMakesNoStartPromise() {
        XCTAssertTrue(GubicLobbyHonesty.gameplayNote.contains("can’t start a game"))
        XCTAssertFalse(GubicLobbyHonesty.gameplayNote.contains("Start game"))
    }

    // MARK: Audit 16 — Saved footer

    func testSavedFailedPageIsARetryNeverASpinner() {
        XCTAssertEqual(
            SavedPageFooter.resolve(hasMore: true, pageError: "Couldn’t load more saved posts.", searching: false),
            .retry("Couldn’t load more saved posts.")
        )
        XCTAssertEqual(SavedPageFooter.resolve(hasMore: true, pageError: nil, searching: false), .loading)
        XCTAssertEqual(SavedPageFooter.resolve(hasMore: false, pageError: nil, searching: false), .none)
        XCTAssertEqual(SavedPageFooter.resolve(hasMore: true, pageError: "x", searching: true), .none)
    }
}

/// Review 6286400890: an account reset must not be resurrected when the
/// next account recreates the same session key or list, the Saved footer
/// must ask again after a refresh it waited through, and "hasMore" without
/// a cursor is a malformed page, never a complete list. The races are
/// driven deterministically: the fetch itself performs the reset and
/// recreate while the first request is still out, then returns (or throws)
/// the previous account's result. No sleeps, no gates.
private struct AuditHonestyStubFailure: Error {}

@MainActor
final class AuditHonestyRaceTests: XCTestCase {
    // MARK: Fixtures

    private func person(_ id: String) -> ModulaProfile {
        ModulaProfile(
            id: id, handle: id, displayName: id, kind: "person",
            avatarURL: nil, coverURL: nil, coverColour: nil, bio: "",
            pronouns: nil, location: nil, website: nil,
            followerCount: 0, followingCount: 0, moduleCount: 0, postCount: 0,
            joinedAt: nil, focusStatus: nil, identityClaims: [], links: [],
            featuredModuleIds: [], isFollowing: false, followsViewer: false,
            version: nil, visibility: .public
        )
    }

    private func makeProfileStore() -> ProfileStore {
        ProfileStore(client: GreenfieldClient(
            baseURL: URL(string: "https://stub-audit-honesty.modula.invalid"),
            transport: URLSession(configuration: .ephemeral)
        ))
    }

    private func post(_ id: String) -> SocialPost {
        SocialPost(
            id: id, author: nil, createdAt: Date(), editedAt: nil, feed: nil,
            text: id, kind: .text, visibility: .public, audience: nil,
            media: [], link: nil, module: nil, glowColour: nil,
            engagement: PostEngagement(
                liked: false, saved: true, reposted: false, viewerReaction: nil,
                likeCount: 0, replyCount: 0, repostCount: 0, quoteCount: 0, reactionCount: 0
            )
        )
    }

    /// Scripted saved list: results are popped in request order, and
    /// `duringRequest` runs once, after the result is claimed but before it
    /// is returned — the moment a reset or a footer task lands mid-request.
    @MainActor
    private final class StubSavedRepository: SavedRepository {
        let capabilities = SavedBackendCapabilities.production
        var results: [Result<SavedPage, Error>] = []
        var duringRequest: (() async -> Void)?
        private(set) var cursors: [String?] = []
        var keyDuringRequest: SavedPageFooterTaskKey?

        func savedPosts(cursor: String?) async throws -> SavedPage {
            cursors.append(cursor)
            let result = results.removeFirst()
            let hook = duringRequest
            duringRequest = nil
            await hook?()
            return try result.get()
        }

        func unsave(postID: SocialPostID) async throws {}
    }

    private func makeSavedStore() -> (SavedStore, StubSavedRepository) {
        let repository = StubSavedRepository()
        return (SavedStore(repository: repository, state: PostStateStore()), repository)
    }

    // MARK: Profile — reset and recreate during the request

    func testProfileRefreshFromPreviousAccountNeverWritesIntoRecreatedMe() async {
        let store = makeProfileStore()
        let previous = ProfilePeoplePage(items: [person("old")], nextCursor: "old-cursor", hasMore: true)
        let current = ProfilePeoplePage(items: [person("new")], nextCursor: nil, hasMore: false)
        await store.refreshPeople(\.followers, identity: .me, handle: "first") { _ in
            await MainActor.run { store.resetForAccountChange() }
            // The next account recreates the same "me" key before the
            // previous account's page lands.
            await store.refreshPeople(\.followers, identity: .me, handle: "second") { _ in current }
            return previous
        }
        let followers = store.session(for: .me, handleHint: "second").followers
        XCTAssertEqual(followers.items.map(\.id), ["new"])
        XCTAssertNil(followers.nextCursor)
        XCTAssertFalse(followers.hasMore)
        XCTAssertEqual(followers.loadState, .loaded)
        XCTAssertNil(followers.lastError)
    }

    func testProfileFailureFromPreviousAccountNeverWritesIntoRecreatedMe() async {
        let store = makeProfileStore()
        let current = ProfilePeoplePage(items: [person("new")], nextCursor: nil, hasMore: false)
        await store.refreshPeople(\.followers, identity: .me, handle: "first") { _ in
            await MainActor.run { store.resetForAccountChange() }
            await store.refreshPeople(\.followers, identity: .me, handle: "second") { _ in current }
            throw AuditHonestyStubFailure()
        }
        let followers = store.session(for: .me, handleHint: "second").followers
        XCTAssertEqual(followers.items.map(\.id), ["new"])
        XCTAssertEqual(followers.loadState, .loaded)
        XCTAssertNil(followers.lastError)
    }

    func testProfilePageFromPreviousAccountNeverAppendsToRecreatedMe() async {
        let store = makeProfileStore()
        let first = ProfilePeoplePage(items: [person("old")], nextCursor: "c1", hasMore: true)
        await store.refreshPeople(\.followers, identity: .me, handle: "first") { _ in first }
        let stalePage = ProfilePeoplePage(items: [person("old-2")], nextCursor: "old-cursor", hasMore: true)
        // Same cursor as the previous account's page, on purpose: the epoch,
        // not the cursor, must be what discards it.
        let current = ProfilePeoplePage(items: [person("new")], nextCursor: "c1", hasMore: true)
        await store.loadMorePeople(\.followers, identity: .me, handle: "first") { _ in
            await MainActor.run { store.resetForAccountChange() }
            await store.refreshPeople(\.followers, identity: .me, handle: "second") { _ in current }
            return stalePage
        }
        let followers = store.session(for: .me, handleHint: "second").followers
        XCTAssertEqual(followers.items.map(\.id), ["new"])
        XCTAssertEqual(followers.nextCursor, "c1")
        XCTAssertNil(followers.pageError)
        XCTAssertFalse(followers.isLoadingMore)
    }

    func testProfileRefreshOnTheSameCursorSupersedesThePageInFlight() async {
        let store = makeProfileStore()
        let first = ProfilePeoplePage(items: [person("a")], nextCursor: "c1", hasMore: true)
        await store.refreshPeople(\.followers, identity: .me, handle: "me") { _ in first }
        let stalePage = ProfilePeoplePage(items: [person("stale")], nextCursor: nil, hasMore: false)
        let refreshed = ProfilePeoplePage(items: [person("b")], nextCursor: "c1", hasMore: true)
        await store.loadMorePeople(\.followers, identity: .me, handle: "me") { _ in
            await store.refreshPeople(\.followers, identity: .me, handle: "me") { _ in refreshed }
            return stalePage
        }
        let followers = store.session(for: .me, handleHint: "me").followers
        XCTAssertEqual(followers.items.map(\.id), ["b"])
        XCTAssertEqual(followers.nextCursor, "c1")
        XCTAssertTrue(followers.hasMore)
    }

    // MARK: Profile — malformed hasMore

    func testProfileMalformedFirstPageIsPartialWithARetryNotComplete() async {
        let store = makeProfileStore()
        let malformed = ProfilePeoplePage(items: [person("a")], nextCursor: nil, hasMore: true)
        await store.refreshPeople(\.followers, identity: .me, handle: "me") { _ in malformed }
        let followers = store.session(for: .me, handleHint: "me").followers
        XCTAssertEqual(followers.items.map(\.id), ["a"])
        XCTAssertFalse(followers.hasMore, "no cursor to fetch with")
        XCTAssertEqual(ProfileConnectionsPresentation.resolve([followers, followers]), .partial)
        XCTAssertEqual(
            ProfilePeopleFooter.resolve([followers]),
            .retryRefresh("Some people couldn’t be loaded.")
        )
    }

    func testProfileMalformedEmptyFirstPageFailsInsteadOfReadingEmpty() async {
        let store = makeProfileStore()
        let malformed = ProfilePeoplePage(items: [], nextCursor: nil, hasMore: true)
        await store.refreshPeople(\.followers, identity: .me, handle: "me") { _ in malformed }
        let followers = store.session(for: .me, handleHint: "me").followers
        XCTAssertEqual(followers.loadState, .failed("Unable to load people."))
        XCTAssertEqual(ProfileConnectionsPresentation.resolve([followers]), .failed)
    }

    func testProfileMalformedLaterPageKeepsItsCursorForTheRetry() async {
        let store = makeProfileStore()
        let first = ProfilePeoplePage(items: [person("a")], nextCursor: "c1", hasMore: true)
        await store.refreshPeople(\.followers, identity: .me, handle: "me") { _ in first }
        let malformed = ProfilePeoplePage(items: [person("b")], nextCursor: nil, hasMore: true)
        await store.loadMorePeople(\.followers, identity: .me, handle: "me") { _ in malformed }
        var followers = store.session(for: .me, handleHint: "me").followers
        XCTAssertEqual(followers.items.map(\.id), ["a", "b"], "the rows that arrived stay")
        XCTAssertEqual(followers.nextCursor, "c1", "the retry asks with the same cursor")
        XCTAssertTrue(followers.hasMore)
        XCTAssertEqual(
            ProfilePeopleFooter.resolve([followers]),
            .retryPage("Couldn’t load more people.")
        )

        let recovered = ProfilePeoplePage(items: [person("b"), person("c")], nextCursor: nil, hasMore: false)
        await store.loadMorePeople(\.followers, identity: .me, handle: "me") { cursor in
            XCTAssertEqual(cursor, "c1")
            return recovered
        }
        followers = store.session(for: .me, handleHint: "me").followers
        XCTAssertEqual(followers.items.map(\.id), ["a", "b", "c"], "the re-fetched page dedupes")
        XCTAssertNil(followers.pageError)
        XCTAssertEqual(ProfileConnectionsPresentation.resolve([followers]), .complete)
    }

    // MARK: Saved — reset and recreate during the request

    func testSavedPageFromPreviousAccountNeverAppendsToRecreatedList() async {
        let (store, repository) = makeSavedStore()
        repository.results = [.success(SavedPage(posts: [post("old")], nextCursor: "c1", hasMore: true))]
        await store.load()
        repository.results = [
            .success(SavedPage(posts: [post("old-2")], nextCursor: "old-cursor", hasMore: true)),
            // The next account's first page, on the same cursor on purpose.
            .success(SavedPage(posts: [post("new")], nextCursor: "c1", hasMore: true)),
        ]
        repository.duringRequest = {
            await MainActor.run { store.resetForAccountChange() }
            await store.load()
        }
        await store.loadMore()
        XCTAssertEqual(store.posts.map(\.id), ["new"])
        XCTAssertEqual(store.nextCursor, "c1")
        XCTAssertTrue(store.hasMore)
        XCTAssertNil(store.pageError)
        XCTAssertFalse(store.loading)
    }

    func testSavedFailureFromPreviousAccountNeverWritesIntoRecreatedList() async {
        let (store, repository) = makeSavedStore()
        repository.results = [
            .failure(AuditHonestyStubFailure()),
            .success(SavedPage(posts: [post("new")], nextCursor: nil, hasMore: false)),
        ]
        repository.duringRequest = {
            await MainActor.run { store.resetForAccountChange() }
            await store.load()
        }
        await store.load()
        XCTAssertEqual(store.posts.map(\.id), ["new"])
        XCTAssertNil(store.error)
        XCTAssertTrue(store.loaded)
        XCTAssertFalse(store.loading)
    }

    // MARK: Saved — the footer that waited through a refresh

    func testSavedFooterTaskKeyMovesWhenARefreshLandsOnTheSameCursor() async {
        let (store, repository) = makeSavedStore()
        repository.results = [.success(SavedPage(posts: [post("a")], nextCursor: "c1", hasMore: true))]
        await store.load()
        let keyBeforeRefresh = store.pageFooterTaskKey

        // Pull-to-refresh, page one unchanged. The footer appears while it is
        // in flight, so its task no-ops — no page is requested.
        repository.results = [.success(SavedPage(posts: [post("a")], nextCursor: "c1", hasMore: true))]
        repository.duringRequest = { await store.loadMore() }
        await store.load(force: true)
        XCTAssertEqual(repository.cursors, [nil, nil], "the footer task made no request mid-refresh")
        XCTAssertEqual(store.nextCursor, "c1", "same cursor: a cursor-only key would never rerun")
        XCTAssertNotEqual(store.pageFooterTaskKey, keyBeforeRefresh, "the task id moves, so SwiftUI reruns it")

        // The rerun really fetches the page instead of spinning.
        repository.results = [.success(SavedPage(posts: [post("b")], nextCursor: nil, hasMore: false))]
        await store.loadMore()
        XCTAssertEqual(store.posts.map(\.id), ["a", "b"])
        XCTAssertFalse(store.hasMore)
    }

    func testSavedPageInFlightDoesNotMoveItsOwnFooterTaskKey() async {
        let (store, repository) = makeSavedStore()
        repository.results = [.success(SavedPage(posts: [post("a")], nextCursor: "c1", hasMore: true))]
        await store.load()
        let key = store.pageFooterTaskKey
        // Starting the page sets `loading`; if that moved the task id,
        // SwiftUI would cancel the request the task just started.
        repository.results = [.success(SavedPage(posts: [post("b")], nextCursor: "c2", hasMore: true))]
        repository.duringRequest = {
            await MainActor.run { repository.keyDuringRequest = store.pageFooterTaskKey }
        }
        await store.loadMore()
        XCTAssertEqual(repository.keyDuringRequest, key)
        XCTAssertEqual(store.pageFooterTaskKey.cursor, "c2", "the landed page moves the key")
    }

    // MARK: Saved — malformed hasMore

    func testSavedMalformedFirstPageOffersAWorkingRetry() async {
        let (store, repository) = makeSavedStore()
        repository.results = [.success(SavedPage(posts: [post("a")], nextCursor: nil, hasMore: true))]
        await store.load()
        XCTAssertEqual(store.posts.map(\.id), ["a"])
        XCTAssertFalse(store.hasMore)
        XCTAssertEqual(
            SavedPageFooter.resolve(hasMore: store.hasMore, pageError: store.pageError, searching: false),
            .retry("Some saved posts couldn’t be loaded.")
        )
        // No cursor to page with, so the retry loads the first page again
        // instead of no-opping in loadMore.
        repository.results = [.success(SavedPage(posts: [post("a")], nextCursor: "c1", hasMore: true))]
        await store.retryPage()
        XCTAssertEqual(repository.cursors, [nil, nil])
        XCTAssertEqual(store.nextCursor, "c1")
        XCTAssertNil(store.pageError)
    }

    func testSavedMalformedEmptyFirstPageIsAnErrorNotAnEmptyList() async {
        let (store, repository) = makeSavedStore()
        repository.results = [.success(SavedPage(posts: [], nextCursor: nil, hasMore: true))]
        await store.load()
        XCTAssertTrue(store.posts.isEmpty)
        XCTAssertEqual(store.error, "Saved posts couldn’t be loaded.")
    }

    func testSavedMalformedLaterPageKeepsItsCursorForTheRetry() async {
        let (store, repository) = makeSavedStore()
        repository.results = [.success(SavedPage(posts: [post("a")], nextCursor: "c1", hasMore: true))]
        await store.load()
        repository.results = [.success(SavedPage(posts: [post("b")], nextCursor: nil, hasMore: true))]
        await store.loadMore()
        XCTAssertEqual(store.posts.map(\.id), ["a", "b"])
        XCTAssertEqual(store.nextCursor, "c1")
        XCTAssertTrue(store.hasMore)
        XCTAssertEqual(store.pageError, "Couldn’t load more saved posts.")

        repository.results = [.success(SavedPage(posts: [post("b"), post("c")], nextCursor: nil, hasMore: false))]
        await store.retryPage()
        XCTAssertEqual(repository.cursors, [nil, "c1", "c1"], "the retry asks with the same cursor")
        XCTAssertEqual(store.posts.map(\.id), ["a", "b", "c"], "the re-fetched page dedupes")
        XCTAssertNil(store.pageError)
        XCTAssertFalse(store.hasMore)
    }
}

// MARK: - Integration train 2026-12-15: liquid Saved header, finds 888 and 653

@MainActor
final class IntegrationTrain1215Tests: XCTestCase {
    func testAListThatCannotScrollNeverClaimsToCollapse() {
        XCTAssertNil(LiquidCollapsingHeaderPolicy.collapseDistance(preferred: 120, maxOffset: 0))
        XCTAssertNil(LiquidCollapsingHeaderPolicy.collapseDistance(preferred: 120, maxOffset: 0.5))
        XCTAssertEqual(LiquidCollapsingHeaderPolicy.progress(offset: 40, distance: nil), 0)
        let state = LiquidCollapsingHeaderState()
        state.update(offset: 0, maxOffset: 0, preferredDistance: 120)
        XCTAssertEqual(state.progress, 0)
    }

    func testAShortListCollapsesOverTheDistanceItReallyHas() {
        XCTAssertEqual(LiquidCollapsingHeaderPolicy.collapseDistance(preferred: 120, maxOffset: 40), 40)
        XCTAssertEqual(LiquidCollapsingHeaderPolicy.collapseDistance(preferred: 120, maxOffset: 900), 120)
        XCTAssertEqual(LiquidCollapsingHeaderPolicy.progress(offset: 40, distance: 40), 1,
                       "the compact state is reachable at the bottom of a short list")
        XCTAssertEqual(LiquidCollapsingHeaderPolicy.progress(offset: -30, distance: 120), 0,
                       "overscroll pins expanded")
        XCTAssertEqual(LiquidCollapsingHeaderPolicy.progress(offset: 999, distance: 120), 1)
    }

    func testAPageLandingMidScrollCannotReExpandTheHeader() {
        let state = LiquidCollapsingHeaderState()
        state.update(offset: 0, maxOffset: 40, preferredDistance: 120)
        state.update(offset: 20, maxOffset: 900, preferredDistance: 120)
        XCTAssertEqual(state.progress, 0.5, "the distance measured at the top is kept under the finger")
        state.update(offset: 0, maxOffset: 900, preferredDistance: 120)
        state.update(offset: 60, maxOffset: 900, preferredDistance: 120)
        XCTAssertEqual(state.progress, 0.5, "back at the top, the longer list is measured again")
    }

    func testGeometryEndpointsAndModes() {
        let start = LiquidCollapsingHeaderPolicy.geometry(progress: 0, mode: .liquid, gap: 12, summaryHeight: 64)
        XCTAssertEqual(start.gap, 12); XCTAssertEqual(start.summaryHeight, 64)
        XCTAssertEqual(start.summaryOpacity, 1); XCTAssertEqual(start.bulge, 0); XCTAssertEqual(start.cardFraction, 1)
        let end = LiquidCollapsingHeaderPolicy.geometry(progress: 1, mode: .liquid, gap: 12, summaryHeight: 64)
        XCTAssertEqual(end.gap, 0); XCTAssertEqual(end.summaryHeight, 0)
        XCTAssertEqual(end.summaryOpacity, 0); XCTAssertEqual(end.compactOpacity, 1)
        XCTAssertEqual(end.dividerOpacity, 1); XCTAssertEqual(end.cardFraction, 0)
        XCTAssertGreaterThan(
            LiquidCollapsingHeaderPolicy.geometry(progress: 0.6, mode: .liquid, gap: 12, summaryHeight: 64).bulge, 0)
        for mode in [LiquidCollapsingHeaderMode.reducedMotion, .plain] {
            XCTAssertEqual(
                LiquidCollapsingHeaderPolicy.geometry(progress: 0.6, mode: mode, gap: 12, summaryHeight: 64).bulge, 0)
            XCTAssertEqual(
                LiquidCollapsingHeaderPolicy.geometry(progress: 1, mode: mode, gap: 12, summaryHeight: 64), end,
                "every mode ends in the same compact layout")
        }
        XCTAssertEqual(LiquidCollapsingHeaderMode.resolve(effectsOff: true, lowPower: false, reduceMotion: false), .plain)
        XCTAssertEqual(LiquidCollapsingHeaderMode.resolve(effectsOff: false, lowPower: true, reduceMotion: true), .plain)
        XCTAssertEqual(LiquidCollapsingHeaderMode.resolve(effectsOff: false, lowPower: false, reduceMotion: true), .reducedMotion)
        XCTAssertEqual(LiquidCollapsingHeaderMode.resolve(effectsOff: false, lowPower: false, reduceMotion: false), .liquid)
    }

    func testSavedSummaryNeverPresentsAPageOrAFilterAsTheLibrary() {
        XCTAssertEqual(SavedView.liquidSummary(postCount: 20, hasMore: true, folderCount: 3),
                       "20 saved posts loaded so far, with more available. 3 folders on this iPhone.")
        XCTAssertEqual(SavedView.liquidSummary(postCount: 1, hasMore: false, folderCount: 0),
                       "1 saved post. No folders yet.")
        XCTAssertEqual(SavedView.liquidCompact(postCount: 20, hasMore: true), "20 loaded")
        XCTAssertEqual(SavedView.liquidCompact(postCount: 20, hasMore: false), "20 posts")
    }

    func testFind888ReservedTitleLinesYieldAtAccessibilitySizes() {
        XCTAssertEqual(GubicGameTile.titleLines(isAccessibilitySize: false), 2)
        XCTAssertNil(GubicGameTile.titleLines(isAccessibilitySize: true))
    }

    func testFind653MosaicThresholdPicksOneMostVisibleReel() {
        XCTAssertEqual(FeedVideoHandoff.pick(visibility: ["a": 0.75, "b": 1.0], current: nil, threshold: 0.7), "b")
        XCTAssertNil(FeedVideoHandoff.pick(visibility: ["a": 0.65, "b": 0.5], current: nil, threshold: 0.7),
                     "no tile mostly on screen, no decoder")
    }
}
