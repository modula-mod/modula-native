import Foundation
import XCTest
@testable import Modula

/// Expandable tab bar (tab-bar DESIGN.md): the §1.4 state machine, the
/// data-driven Focus rows (§2.4) and the decided default strip (§7 Q1).
@MainActor
final class ExpandableTabBarTests: XCTestCase {

    // MARK: State machine

    func testPanelOpensOnlyFromResting() {
        let store = ExpandableTabBarStore()
        XCTAssertEqual(store.state, .resting)
        store.openMenu()
        XCTAssertEqual(store.state, .resting, "Menu cannot open without the panel")
        store.openPanel()
        XCTAssertEqual(store.state, .panel)
        store.openPanel()
        XCTAssertEqual(store.state, .panel)
    }

    func testDismissIsTwoStep() {
        let store = ExpandableTabBarStore()
        store.openPanel()
        store.openMenu()
        XCTAssertEqual(store.state, .menu)
        store.dismiss()
        XCTAssertEqual(store.state, .panel, "First outside tap closes only the menu")
        store.dismiss()
        XCTAssertEqual(store.state, .resting, "Second outside tap collapses the panel")
        store.dismiss()
        XCTAssertEqual(store.state, .resting)
    }

    func testCollapseGoesStraightToResting() {
        let store = ExpandableTabBarStore()
        store.openPanel()
        store.openMenu()
        store.collapse()
        XCTAssertEqual(store.state, .resting)
    }

    func testSuppressionRestoresRestingOnly() {
        let store = ExpandableTabBarStore()
        store.openPanel()
        store.openMenu()
        store.applyPolicy(bottomBarVisible: false)
        XCTAssertEqual(store.state, .suppressed)
        store.openPanel()
        XCTAssertEqual(store.state, .suppressed, "Nothing expands while suppressed")
        store.applyPolicy(bottomBarVisible: true)
        XCTAssertEqual(store.state, .resting, "Policy restore never resurrects an expansion")
    }

    // MARK: Focus rows (data-driven, DESIGN §2.4)

    func testFocusRowsShipOnlyWhatIsReal() {
        let rows = ModulaFocus.rows()
        XCTAssertEqual(rows.map(\.kind), [.online, .idle, .doNotDisturb, .invisible], "Menu order is fixed")
        XCTAssertEqual(ModulaFocus.availableRows.map(\.kind), [.online],
                       "Only Online Focus is real at build time: presence is binary, Quiet Hours has no manual activation, masking has not landed")
        for row in rows where !row.isAvailable {
            XCTAssertNotNil(row.unavailableReason, "Every deferred row records precisely what is missing")
        }
    }

    func testEffectiveFocusReflectsQuietHoursWindow() {
        let defaults = UserDefaults.standard
        let keys = [QuietHoursWindow.enabledKey, QuietHoursWindow.startKey, QuietHoursWindow.endKey]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        // A window covering the whole day is active at any time.
        defaults.set(true, forKey: QuietHoursWindow.enabledKey)
        defaults.set(0, forKey: QuietHoursWindow.startKey)
        defaults.set(23 * 60 + 59, forKey: QuietHoursWindow.endKey)
        XCTAssertEqual(ModulaFocus.effective(), .doNotDisturb)
        XCTAssertNotNil(ModulaFocus.quietHoursEndLabel())
        defaults.set(false, forKey: QuietHoursWindow.enabledKey)
        XCTAssertEqual(ModulaFocus.effective(), .online)
        XCTAssertNil(ModulaFocus.quietHoursEndLabel())
    }

    // MARK: Default strip (DESIGN §7 Q1)

    func testDefaultBarIncludesAccessoriesAndCapsuleIdentity() {
        XCTAssertEqual(
            AppTab.defaultBar.map(\.rawValue),
            ["home", "discover", "modules", "accessories", "activity"],
            "Default set: Home · Discover · Modules · Accessories · Activity (+ identity capsule)"
        )
        XCTAssertTrue(AppTab.barCandidates.contains(.accessories), "Accessories is customisable like every tab")
        XCTAssertFalse(AppTab.barCandidates.contains(.profile), "Identity lives in the capsule, not the strip")
    }

    func testAccessoriesSurvivesSanitising() {
        let bar = AppTab.sanitizedBar([.home, .modules, .accessories, .activity])
        XCTAssertEqual(bar, [.home, .modules, .accessories, .activity])
    }
}
