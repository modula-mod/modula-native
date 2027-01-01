import XCTest
@testable import Modula

@MainActor
final class EngagementPreferencesTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suiteName = "engagement.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    func testDefaultsMatchTheOriginalRowAndSwipes() {
        let prefs = EngagementPreferences(defaults: defaults)
        XCTAssertEqual(prefs.order, [.react, .comment, .repost, .save, .share, .copyLink])
        XCTAssertEqual(prefs.visibleActions, [.react, .comment, .repost, .save, .share])
        XCTAssertTrue(prefs.showCounts)
        XCTAssertTrue(prefs.showBar)
        XCTAssertEqual(prefs.layout, .split)
        XCTAssertEqual(prefs.swipeRight, .save)
        XCTAssertEqual(prefs.swipeLeft, .share)
        XCTAssertTrue(prefs.isDefault)
    }

    func testChangesPersistAcrossReload() {
        let prefs = EngagementPreferences(defaults: defaults)
        prefs.setShowCounts(false)
        prefs.setVisible(.copyLink, true)
        prefs.setVisible(.repost, false)
        prefs.move(fromOffsets: IndexSet(integer: 4), toOffset: 0)
        prefs.setLayout(.even)
        prefs.setSwipeRight(.copyLink)
        prefs.setSwipeLeft(.off)

        let reloaded = EngagementPreferences(defaults: defaults)
        XCTAssertFalse(reloaded.showCounts)
        XCTAssertEqual(reloaded.order.first, .share)
        XCTAssertTrue(reloaded.isVisible(.copyLink))
        XCTAssertFalse(reloaded.isVisible(.repost))
        XCTAssertFalse(reloaded.visibleActions.contains(.repost))
        XCTAssertEqual(reloaded.layout, .even)
        XCTAssertEqual(reloaded.swipeRight, .copyLink)
        XCTAssertEqual(reloaded.swipeLeft, .off)
        XCTAssertFalse(reloaded.isDefault)
    }

    func testResetRestoresDefaults() {
        let prefs = EngagementPreferences(defaults: defaults)
        prefs.setShowBar(false)
        prefs.setSwipeLeft(.repost)
        prefs.setVisible(.share, false)
        XCTAssertFalse(prefs.isDefault)
        prefs.reset()
        XCTAssertTrue(prefs.isDefault)
        XCTAssertTrue(EngagementPreferences(defaults: defaults).isDefault)
    }

    func testSanitiseDropsUnknownAndDuplicateActionsAndRestoresMissingOnes() {
        let order = EngagementSnapshot.sanitizedOrder(["share", "bogus", "share", "react"])
        XCTAssertEqual(order, [.share, .react, .comment, .repost, .save, .copyLink])
        XCTAssertEqual(EngagementSnapshot.sanitizedOrder([]), PostMetricAction.defaultOrder)
    }

    func testSanitiseFallsBackForUnknownChoicesAndKeepsOneAction() {
        var snapshot = EngagementSnapshot()
        snapshot.layout = "diagonal"
        snapshot.swipeRight = "delete"
        snapshot.swipeLeft = "react"
        snapshot.hidden = PostMetricAction.allCases.map(\.rawValue) + ["bogus"]
        let clean = snapshot.sanitized
        XCTAssertEqual(clean.layout, PostMetricLayout.split.rawValue)
        XCTAssertEqual(clean.swipeRight, PostSwipeChoice.save.rawValue)
        XCTAssertEqual(clean.swipeLeft, PostSwipeChoice.react.rawValue)
        XCTAssertFalse(clean.hidden.contains(PostMetricAction.react.rawValue))
        XCTAssertEqual(clean.hidden.count, PostMetricAction.allCases.count - 1)
    }

    func testPartialBlobDecodesToDefaults() throws {
        let data = Data(#"{"showCounts":false}"#.utf8)
        defaults.set(data, forKey: EngagementPreferences.storageKey)
        let prefs = EngagementPreferences(defaults: defaults)
        XCTAssertFalse(prefs.showCounts)
        XCTAssertEqual(prefs.visibleActions, [.react, .comment, .repost, .save, .share])
        XCTAssertEqual(prefs.swipeRight, .save)
    }

    func testCorruptBlobFallsBackToDefaults() {
        defaults.set(Data("not json".utf8), forKey: EngagementPreferences.storageKey)
        XCTAssertTrue(EngagementPreferences(defaults: defaults).isDefault)
    }

    func testMoveByStepStopsAtTheEnds() {
        let prefs = EngagementPreferences(defaults: defaults)
        prefs.move(.react, by: -1)
        XCTAssertEqual(prefs.order, PostMetricAction.defaultOrder)
        prefs.move(.react, by: 1)
        XCTAssertEqual(prefs.order.first, .comment)
        XCTAssertEqual(prefs.order[1], .react)
    }

    func testHidingTheLastVisibleActionKeepsReact() {
        let prefs = EngagementPreferences(defaults: defaults)
        for action in PostMetricAction.allCases { prefs.setVisible(action, false) }
        XCTAssertEqual(prefs.visibleActions, [.react])
    }

    func testSplitKeepsTheLastTwoActionsOnTheRight() {
        XCTAssertEqual(EngagementRowSplit.index(count: 5), 3)
        XCTAssertEqual(EngagementRowSplit.index(count: 1), 0)
        XCTAssertEqual(EngagementRowSplit.index(count: 0), 0)
    }
}
