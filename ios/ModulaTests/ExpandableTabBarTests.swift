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

    func testToolsTrayAndPanelExcludeEachOther() {
        let store = ExpandableTabBarStore()
        store.toggleTools()
        XCTAssertEqual(store.state, .tools)
        store.openPanel()
        XCTAssertEqual(store.state, .panel, "Identity circle works under the tray: tools yields, never both")
        store.dismiss()
        store.toggleTools()
        store.dismiss()
        XCTAssertEqual(store.state, .resting, "One outside tap closes the tray")
        store.toggleTools()
        store.toggleTools()
        XCTAssertEqual(store.state, .resting, "The Home long-press toggles")
        store.toggleTools()
        store.collapse()
        XCTAssertEqual(store.state, .resting, "Navigation/keyboard collapse the tray")
        store.applyPolicy(bottomBarVisible: false)
        store.toggleTools()
        XCTAssertEqual(store.state, .suppressed, "Nothing expands while suppressed")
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
        XCTAssertEqual(ModulaFocus.availableRows.map(\.kind), [.online, .idle, .doNotDisturb, .invisible],
                       "Every row's wiring is live (server PR #408): the Focus endpoint for Idle/Invisible, manual Quiet Hours activation for Do Not Disturb")
        for row in rows where !row.isAvailable {
            XCTAssertNotNil(row.unavailableReason, "Every deferred row records precisely what is missing")
        }
    }

    // MARK: Dual-check unification (DESIGN SS2.4)

    func testDualCheckOnlinePlusDoNotDisturb() {
        // Reachability and quiet are independent checks: Online Focus and
        // Do Not Disturb carry the check at the same time.
        XCTAssertTrue(ModulaFocus.rowIsChecked(.online, reachability: .online, quietActive: true))
        XCTAssertTrue(ModulaFocus.rowIsChecked(.doNotDisturb, reachability: .online, quietActive: true))
        XCTAssertFalse(ModulaFocus.rowIsChecked(.idle, reachability: .online, quietActive: true))
        XCTAssertFalse(ModulaFocus.rowIsChecked(.invisible, reachability: .online, quietActive: true))
        // And each reachability checks alone when it is the confirmed one.
        XCTAssertTrue(ModulaFocus.rowIsChecked(.idle, reachability: .idle, quietActive: false))
        XCTAssertTrue(ModulaFocus.rowIsChecked(.invisible, reachability: .invisible, quietActive: false))
        XCTAssertFalse(ModulaFocus.rowIsChecked(.doNotDisturb, reachability: .idle, quietActive: false))
    }

    func testReachabilityMappingAndDotPriority() {
        XCTAssertEqual(ModulaFocus.reachabilityKind(for: .online), .online)
        XCTAssertEqual(ModulaFocus.reachabilityKind(for: .idle), .idle)
        XCTAssertEqual(ModulaFocus.reachabilityKind(for: .invisible), .invisible)
        XCTAssertNil(ModulaFocus.reachabilityKind(for: .offline), "Offline has no row; nothing unconfirmed is rendered for it")
        XCTAssertNil(ModulaFocus.reachabilityKind(for: nil))
        // The dot: Invisible's hollow glyph wins (owner-only, from their
        // own read-back), then Do Not Disturb, then reachability.
        XCTAssertEqual(ModulaFocus.dotKind(reachability: .invisible, quietActive: true), .invisible)
        XCTAssertEqual(ModulaFocus.dotKind(reachability: .online, quietActive: true), .doNotDisturb)
        XCTAssertEqual(ModulaFocus.dotKind(reachability: .idle, quietActive: false), .idle)
        XCTAssertEqual(ModulaFocus.dotKind(reachability: .online, quietActive: false), .online)
    }

    func testDoNotDisturbDurationsWriteRealEndTimes() {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 15, minute: 30))!
        XCTAssertEqual(ModulaFocus.manualUntil(for: .oneHour, now: now, calendar: calendar), now.addingTimeInterval(3600))
        let morning = ModulaFocus.manualUntil(for: .tomorrowMorning, now: now, calendar: calendar)
        XCTAssertEqual(morning, calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 7, minute: 0)))
        XCTAssertNil(ModulaFocus.manualUntil(for: .untilTurnedOff, now: now, calendar: calendar), "Indefinite writes a null manualUntil")
    }

    func testManualQuietHoursMirrorDrivesBadgeTruth() {
        let suite = "focus-manual-mirror-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        QuietHoursWindow.mirror(
            PushPreferences.QuietHours(enabled: false, start: "22:00", end: "07:00", timezone: "UTC", manualActive: true, manualUntil: nil, activeNow: true, effectiveEndsAt: nil),
            defaults: defaults
        )
        let stored = QuietHoursWindow.stored(defaults)
        XCTAssertTrue(stored.manualActiveNow(Date()), "Indefinite manual activation is live")
        XCTAssertTrue(stored.isQuiet(at: Date()), "Manual DND suppresses the badge exactly like a window")
        QuietHoursWindow.mirror(
            PushPreferences.QuietHours(enabled: false, start: "22:00", end: "07:00", timezone: "UTC", manualActive: true, manualUntil: "2000-01-01T00:00:00.000Z", activeNow: false, effectiveEndsAt: nil),
            defaults: defaults
        )
        XCTAssertFalse(QuietHoursWindow.stored(defaults).manualActiveNow(Date()), "An expired manual activation is not active")
    }

    func testLoadedPreferencesWithExpiredManualUntilReadQuietInactive() async {
        // Review blocker (PR #527): the session's quiet check must be
        // the mirrored window's time-evaluated `isQuiet`, not the
        // server-composed `activeNow` snapshot taken at load time. A
        // timed DND whose `manualUntil` has passed reads quiet-inactive
        // — row unchecked, no DND dot — with no reload, even
        // though the loaded snapshot still says `activeNow: true`.
        let defaults = UserDefaults.standard
        let keys = [QuietHoursWindow.enabledKey, QuietHoursWindow.startKey, QuietHoursWindow.endKey,
                    QuietHoursWindow.manualActiveKey, QuietHoursWindow.manualUntilKey,
                    ModulaPreferences.Key.focusFilterActive]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        defaults.set(false, forKey: ModulaPreferences.Key.focusFilterActive)

        let session = FocusSession()
        session.transport = { _, path, _ in
            if path == FocusSession.focusPath {
                return .object(["invisible": .bool(false), "idlePinned": .bool(false), "effectiveStatus": .string("online")])
            }
            return .object([
                "enabled": .bool(true),
                "categories": .object([:]),
                "quietHours": .object([
                    "enabled": .bool(false),
                    "start": .string("22:00"),
                    "end": .string("07:00"),
                    "timezone": .string("UTC"),
                    "manualActive": .bool(true),
                    // The timed activation ("For 1 hour") already ended.
                    "manualUntil": .string("2000-01-01T00:00:00.000Z"),
                    // The stale load-time snapshot still claims active.
                    "activeNow": .bool(true),
                    "effectiveEndsAt": .null,
                ]),
                "version": .number(1),
                "updatedAt": .string("2000-01-01T00:00:00.000Z"),
            ])
        }
        await session.load()
        XCTAssertNotNil(session.preferences, "Preferences were loaded and confirmed")
        XCTAssertTrue(session.preferences?.quietHours.activeNow ?? false,
                      "The load-time snapshot says active — the stale value the old check trusted")
        XCTAssertFalse(session.quietActive, "An expired manual activation is quiet-inactive without any reload")
        XCTAssertFalse(
            ModulaFocus.rowIsChecked(.doNotDisturb, reachability: session.reachability, quietActive: session.quietActive),
            "The Do Not Disturb row is unchecked after expiry"
        )
        XCTAssertEqual(
            ModulaFocus.dotKind(reachability: session.reachability, quietActive: session.quietActive),
            .online,
            "No Do Not Disturb dot after expiry — the dot never lies"
        )
        // And the mirror the badge reads agrees: one shared truth.
        XCTAssertFalse(QuietHoursWindow.stored().isQuiet(at: Date()))
    }

    // MARK: Apply failure (DESIGN SS2.3)

    func testApplyFailureKeepsUnconfirmedState() async {
        let session = FocusSession()
        session.transport = { _, _, _ in
            .object(["invisible": .bool(true), "idlePinned": .bool(false), "effectiveStatus": .string("invisible")])
        }
        let appliedInvisible = await session.applyReachability(.invisible)
        XCTAssertTrue(appliedInvisible)
        XCTAssertEqual(session.focus?.effectiveStatus, .invisible)
        XCTAssertEqual(session.reachability, .invisible)
        struct Offline: Error {}
        session.transport = { _, _, _ in throw Offline() }
        let appliedOnline = await session.applyReachability(.online)
        XCTAssertFalse(appliedOnline, "A failed apply does not report success")
        XCTAssertEqual(session.focus?.effectiveStatus, .invisible, "The confirmed state is untouched by the failure")
        XCTAssertNotNil(session.applyError, "The failure is surfaced for the menu to show")
    }

    func testDoNotDisturbFailureKeepsUnconfirmedState() async {
        let session = FocusSession()
        struct Offline: Error {}
        session.transport = { _, _, _ in throw Offline() }
        let appliedDoNotDisturb = await session.applyDoNotDisturb(until: nil)
        XCTAssertFalse(appliedDoNotDisturb)
        XCTAssertNil(session.preferences, "No preferences were confirmed")
        XCTAssertNotNil(session.applyError)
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

    // MARK: Accessories non-selection semantics (DESIGN §1.2a)

    func testAccessoriesDoesNotSelectAndRequestsDockOpening() {
        // The coordinator-level contract the Accessories tab's tap
        // relies on: selecting Accessories never changes the selected
        // tab and requests the Modules Dock opening instead.
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = true
        navigation.select(.discover)
        XCTAssertEqual(navigation.selectedTab, .discover)
        navigation.select(.accessories)
        XCTAssertEqual(navigation.selectedTab, .discover, "Accessories never becomes the selected tab")
        XCTAssertTrue(navigation.spatial.isDockOpen, "Accessories requests the Modules Dock opening")
    }

    func testAccessoriesWithoutSpatialRequestsInstalledModulesSheet() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = false
        navigation.select(.activity)
        XCTAssertEqual(navigation.selectedTab, .activity)
        navigation.select(.accessories)
        XCTAssertEqual(navigation.selectedTab, .activity, "Accessories never becomes the selected tab")
        XCTAssertEqual(navigation.presented, .installedModules,
                       "Without spatial navigation the Dock request is the installed-modules sheet")
    }

    // MARK: Moliboo World entry (2026-12-11 phone check)

    func testMolibooWorldEntryNamesTheWorldAndOpensItsRoute() {
        XCTAssertEqual(MolibooWorldEntry.title, "Moliboo World")
        XCTAssertEqual(MolibooWorldEntry.route, .settings(.moliboo),
                       "the Settings Moliboo route is the one that renders MolibooWorldView")
        XCTAssertEqual(AppTab.moliboo.defaultRoute, MolibooWorldEntry.route,
                       "the optional tab and the always-present entries open the same World")
    }

    func testMolibooWorldIsOfferedAndFindableInSettings() {
        let destination = SettingsRegistry.destination(for: .moliboo)
        XCTAssertEqual(destination?.title, "Moliboo World",
                       "Settings search must name the World, not a 2D companion")
        XCTAssertTrue(destination?.searchTerms.contains("world") ?? false)
        XCTAssertEqual(
            SettingsEligibility.decision(forRoute: .moliboo, developerMode: false),
            .available,
            "Moliboo World stays available in Release, never developer-only or in-flow")
    }

    func testMolibooTabIsOfferedRightAfterTheDefaultFive() {
        XCTAssertEqual(
            Array(AppTab.barCandidates.prefix(6)),
            AppTab.defaultBar + [.moliboo],
            "Custom navigation offers Moliboo first among the optional tabs")
        XCTAssertEqual(AppTab.sanitizedBar([.home, .moliboo]), [.home, .moliboo],
                       "a bar the user customised to include Moliboo keeps it")
    }

    func testAccessoriesSurvivesSanitising() {
        let bar = AppTab.sanitizedBar([.home, .modules, .accessories, .activity])
        XCTAssertEqual(bar, [.home, .modules, .accessories, .activity])
    }
}
