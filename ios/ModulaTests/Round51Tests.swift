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
