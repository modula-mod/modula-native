import XCTest
@testable import Modula

final class Round10Tests: XCTestCase {
    // MARK: Type scale

    func testTypeScaleMatchesTheDesignContract() {
        XCTAssertEqual(ModulaTypeScale.baseSize, 17)
        XCTAssertEqual(ModulaTypeScale.size(for: .hero), 34)
        XCTAssertEqual(ModulaTypeScale.size(for: .title), 17 * 1.35, accuracy: 0.001)
        XCTAssertEqual(ModulaTypeScale.size(for: .headline), 17)
        XCTAssertEqual(ModulaTypeScale.size(for: .body), 17)
        XCTAssertEqual(ModulaTypeScale.size(for: .callout), 17 * 0.94, accuracy: 0.001)
        XCTAssertEqual(ModulaTypeScale.size(for: .caption), 17 * 0.76, accuracy: 0.001)
        XCTAssertEqual(ModulaTypeScale.size(for: .footnote), ModulaTypeScale.size(for: .caption))
        XCTAssertEqual(ModulaTypeScale.size(for: .metric), 17 * 1.18, accuracy: 0.001)
        XCTAssertEqual(ModulaTypeScale.size(for: .title, textSize: 1.12), 17 * 1.35 * 1.12, accuracy: 0.001)
        XCTAssertEqual(ModulaTypeScale.weight(for: .hero), .bold)
        XCTAssertEqual(ModulaTypeScale.weight(for: .headline), .semibold)
        XCTAssertEqual(ModulaTypeScale.weight(for: .body), .regular)
        XCTAssertEqual(ModulaTypeScale.shrinkFloor, 0.7, accuracy: 0.001)
    }

    // MARK: Notices / toasts

    func testNoticeToneInferenceAndToastMapping() {
        XCTAssertEqual(ModulaNoticeTone.infer(symbol: "checkmark.circle.fill"), .success)
        XCTAssertEqual(ModulaNoticeTone.infer(message: "Profile saved"), .success)
        XCTAssertEqual(ModulaNoticeTone.infer(symbol: "exclamationmark.triangle"), .warning)
        XCTAssertEqual(ModulaNoticeTone.infer(message: "You're offline"), .warning)
        XCTAssertEqual(ModulaNoticeTone.infer(symbol: "exclamationmark.circle.fill"), .error)
        XCTAssertEqual(ModulaNoticeTone.infer(message: "Couldn’t save your profile"), .error)
        XCTAssertEqual(ModulaNoticeTone.infer(message: "Finishing sign-up"), .info)
        XCTAssertEqual(ModulaNoticeTone.success.toastTone, ModulaToastTone.success)
        XCTAssertEqual(ModulaNoticeTone.error.toastTone, ModulaToastTone.error)
        XCTAssertEqual(ModulaNoticeTone.warning.symbol, "exclamationmark.triangle.fill")
    }

    // MARK: Skeletons

    func testSkeletonGridCellCountAndClamps() {
        XCTAssertEqual(ModulaSkeletonKit.gridCellCount(columns: 3, rows: 2), 6)
        XCTAssertEqual(ModulaSkeletonKit.gridCellCount(columns: 0, rows: 4), 0)
        XCTAssertEqual(ModulaSkeletonKit.gridCellCount(columns: -1, rows: 2), 0)
    }

    // Find 202: the shared skeleton only appears once a load has run past the
    // threshold, so a fast or cached load never flashes placeholder rows.
    func testSkeletonDelayThresholdBoundary() {
        XCTAssertEqual(ModulaSkeletonDelay.threshold, .milliseconds(300))
        XCTAssertFalse(ModulaSkeletonDelay.isVisible(after: .zero))
        XCTAssertFalse(ModulaSkeletonDelay.isVisible(after: .milliseconds(299)))
        XCTAssertTrue(ModulaSkeletonDelay.isVisible(after: .milliseconds(300)))
        XCTAssertTrue(ModulaSkeletonDelay.isVisible(after: .milliseconds(301)))
        XCTAssertTrue(ModulaSkeletonDelay.isVisible(after: .seconds(5)))
    }

    func testSkeletonDelayRemainingClamps() {
        XCTAssertEqual(ModulaSkeletonDelay.remaining(after: .zero), .milliseconds(300))
        XCTAssertEqual(ModulaSkeletonDelay.remaining(after: .milliseconds(299)), .milliseconds(1))
        XCTAssertEqual(ModulaSkeletonDelay.remaining(after: .milliseconds(300)), .zero)
        XCTAssertEqual(ModulaSkeletonDelay.remaining(after: .seconds(5)), .zero)
        // A clock read before the start mark is no time passed, not extra delay.
        XCTAssertEqual(ModulaSkeletonDelay.remaining(after: .milliseconds(-50)), .milliseconds(300))
        XCTAssertFalse(ModulaSkeletonDelay.isVisible(after: .milliseconds(-50)))
    }

    // MARK: Context menus

    func testContextMenuDedupesAndOrdersDestructivesLast() {
        let actions: [ModulaContextAction] = [
            .init(id: "share", title: "Share", systemImage: "square.and.arrow.up"),
            .init(id: "edit", title: "Edit Profile", systemImage: "pencil"),
            .init(id: "share", title: "Share again", systemImage: "square.and.arrow.up"),
            .init(id: "copy-link", title: "Share", systemImage: "link"), // same title as Share — dropped
            .init(id: "block", title: "Block", systemImage: "hand.raised", role: .destructive),
            .init(id: "mute", title: "Mute", systemImage: "speaker.slash"),
            .init(id: "report", title: "Report", systemImage: "exclamationmark.bubble", role: .destructive),
        ]
        let ordered = ModulaContextMenuOrder.normalized(actions)
        XCTAssertEqual(ordered.map(\.id), ["edit", "share", "mute", "block", "report"])
        XCTAssertEqual(ModulaContextMenuOrder.rank(for: actions[1]), .primary)
        XCTAssertEqual(ModulaContextMenuOrder.rank(for: actions[4]), .destructive)
    }

    func testOwnProfileMenuIsTheSlimmedSet() {
        // 2026-12-18: Edit, Share, the modula Code and the Creator
        // dashboard left the dropdown -- each already stands on the
        // identity page itself (toolbar pencil, hero pill, toolbar
        // QR, dashboard row). Copy link now leads; Settings ends.
        let items = ProfileContextActions.moreMenu(isOwn: true)
        XCTAssertEqual(items.first?.id, "copy-link")
        XCTAssertEqual(items.last?.id, "settings")
        XCTAssertEqual(Set(items.map(\.id)).count, items.count)
    }

    func testVisitorProfileMenuKeepsDestructivesLast() {
        let items = ProfileContextActions.moreMenu(isOwn: false)
        XCTAssertEqual(items.first?.id, "share")
        XCTAssertEqual(items.suffix(2).map(\.id), ["block", "report"])
        XCTAssertEqual(items.map { ModulaContextMenuOrder.rank(for: $0) }.max(), .destructive)
    }

    // MARK: Tab bar badges

    func testTabBarCountsAndBadgeKinds() {
        XCTAssertEqual(ModulaTabBarCounts.count(for: .activity, activity: 4, drafts: 2, chats: 9), 4)
        XCTAssertEqual(ModulaTabBarCounts.count(for: .drafts, activity: 4, drafts: 2, chats: 9), 2)
        XCTAssertEqual(ModulaTabBarCounts.count(for: .messages, activity: 4, drafts: 2, chats: 9), 9)
        XCTAssertEqual(ModulaTabBarCounts.count(for: .home, activity: 4, drafts: 2, chats: 9), 0)
        XCTAssertEqual(ModulaTabBarBadgeKind.kind(count: 0, style: .count), .none)
        XCTAssertEqual(ModulaTabBarBadgeKind.kind(count: 12, style: .count), .count(12))
        XCTAssertEqual(ModulaTabBarBadgeKind.kind(count: 12, style: .dot), .dot)
        XCTAssertEqual(ModulaTabBarBadgeKind.kind(count: 12, style: .off), .none)
        XCTAssertEqual(ModulaCountBadge.label(for: 12), "12")
        XCTAssertEqual(ModulaCountBadge.label(for: 100), "99+")
        XCTAssertNil(ModulaCountBadge.label(for: 0))
    }

    func testFind1000BadgeStyleIsChosenPerTabFromRealCountsOnly() {
        // Only the three snapshot surfaces can be badged.
        XCTAssertEqual(AppTab.badgedTabs, [.activity, .messages, .drafts])
        for tab in AppTab.allCases where !AppTab.badgedTabs.contains(tab) {
            XCTAssertFalse(tab.hasTabBadge, "\(tab) is outside the tab-bar count snapshot")
            XCTAssertEqual(
                TabBarCustomization.effectiveBadgeStyle(
                    tab: tab, overrides: [tab.rawValue: "count"], fallback: .count),
                .off, "a stale snapshot must not invent a badge for \(tab)")
        }
        // One tab's choice never moves another's.
        let overrides = [AppTab.messages.rawValue: "off", AppTab.drafts.rawValue: "dot"]
        XCTAssertEqual(TabBarCustomization.effectiveBadgeStyle(tab: .messages, overrides: overrides, fallback: .count), .off)
        XCTAssertEqual(TabBarCustomization.effectiveBadgeStyle(tab: .drafts, overrides: overrides, fallback: .count), .dot)
        XCTAssertEqual(TabBarCustomization.effectiveBadgeStyle(tab: .activity, overrides: overrides, fallback: .count), .count)
        // The old whole-bar choice is the starting point, not discarded.
        XCTAssertEqual(TabBarCustomization.effectiveBadgeStyle(tab: .activity, overrides: [:], fallback: .dot), .dot)
        // An unrecognised stored style falls back instead of guessing,
        // and a stale tab id beside a real one changes nothing.
        XCTAssertEqual(
            TabBarCustomization.effectiveBadgeStyle(
                tab: .activity,
                overrides: [AppTab.activity.rawValue: "sparkle", "gone-tab": "count"],
                fallback: .off),
            .off)
    }

    func testTabBarBadgePulsesOnlyWhenTheCountGoesUp() {
        XCTAssertTrue(ModulaTabBarBadgeKind.shouldPulse(from: .none, to: .count(1)))
        XCTAssertTrue(ModulaTabBarBadgeKind.shouldPulse(from: .count(1), to: .count(2)))
        XCTAssertTrue(ModulaTabBarBadgeKind.shouldPulse(from: .dot, to: .count(1)))
        XCTAssertFalse(ModulaTabBarBadgeKind.shouldPulse(from: .count(3), to: .count(2)))
        XCTAssertFalse(ModulaTabBarBadgeKind.shouldPulse(from: .count(1), to: .none))
        XCTAssertFalse(ModulaTabBarBadgeKind.shouldPulse(from: .count(4), to: .count(4)))
    }
}


// MARK: - Loading-state law (audit B3)

final class ModulaLoadLawTests: XCTestCase {

    func testLoadTimeoutBoundary() {
        XCTAssertFalse(ModulaLoadTimeout.hasTimedOut(after: .zero))
        XCTAssertFalse(ModulaLoadTimeout.hasTimedOut(after: ModulaLoadTimeout.limit - .milliseconds(1)))
        XCTAssertTrue(ModulaLoadTimeout.hasTimedOut(after: ModulaLoadTimeout.limit))
        XCTAssertTrue(ModulaLoadTimeout.hasTimedOut(after: ModulaLoadTimeout.limit + .seconds(30)))
    }

    func testLoadTimeoutRemainingClamps() {
        XCTAssertEqual(ModulaLoadTimeout.remaining(after: .zero), ModulaLoadTimeout.limit)
        XCTAssertEqual(ModulaLoadTimeout.remaining(after: ModulaLoadTimeout.limit), .zero)
        XCTAssertEqual(ModulaLoadTimeout.remaining(after: .seconds(60)), .zero)
        // A clock read before the start mark counts as no time passed.
        XCTAssertEqual(ModulaLoadTimeout.remaining(after: .seconds(-5)), ModulaLoadTimeout.limit)
        XCTAssertFalse(ModulaLoadTimeout.hasTimedOut(after: .seconds(-5)))
    }

    /// The timeout transition: under the limit the surface keeps loading;
    /// at it, the error shows — and a stale small tick never un-shows it.
    func testWatchTimesOutAndStaysTimedOut() {
        var watch = ModulaLoadWatch()
        XCTAssertFalse(watch.showsError)
        watch.elapse(ModulaLoadTimeout.limit - .seconds(1))
        XCTAssertFalse(watch.showsError)
        watch.elapse(ModulaLoadTimeout.limit)
        XCTAssertTrue(watch.showsError)
        watch.elapse(.zero)
        XCTAssertTrue(watch.showsError)
    }

    /// Retry re-invokes the load exactly once and restarts the clock, so
    /// the retried load gets the full limit again before it can time out.
    func testWatchRetryReinvokesTheLoadAndResetsTheClock() {
        var watch = ModulaLoadWatch()
        watch.elapse(.seconds(120))
        XCTAssertTrue(watch.showsError)
        var invocations = 0
        watch.retry { invocations += 1 }
        XCTAssertEqual(invocations, 1)
        XCTAssertFalse(watch.showsError)
        watch.elapse(ModulaLoadTimeout.limit - .seconds(1))
        XCTAssertFalse(watch.showsError)
    }

    /// A load that lands (or a fresh visit) starts from a clean watch:
    /// success never leaves the surface stuck on the timeout error.
    func testWatchFreshLoadAfterSuccessIsNotStuckOnTheError() {
        var watch = ModulaLoadWatch()
        watch.elapse(.seconds(120))
        XCTAssertTrue(watch.showsError)
        watch.start()
        XCTAssertFalse(watch.showsError)
        watch.elapse(.seconds(1))
        XCTAssertFalse(watch.showsError)
    }
}
