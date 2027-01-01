import Foundation
import SwiftUI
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

    func testAccessoriesPanelAndIdentityPanelExcludeEachOther() {
        let store = ExpandableTabBarStore()
        store.toggleAccessories()
        XCTAssertEqual(store.state, .accessories)
        store.openPanel()
        XCTAssertEqual(store.state, .panel, "Identity circle works under the panel: accessories yields, never both")
        store.dismiss()
        store.toggleAccessories()
        store.dismiss()
        XCTAssertEqual(store.state, .resting, "One outside tap closes the panel")
        store.toggleAccessories()
        store.toggleAccessories()
        XCTAssertEqual(store.state, .resting, "The Home long-press toggles")
        store.toggleAccessories()
        store.collapse()
        XCTAssertEqual(store.state, .resting, "Navigation/keyboard collapse the panel")
        store.applyPolicy(bottomBarVisible: false)
        store.toggleAccessories()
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

    func testDefaultBarIsFourTabsAndCapsuleIdentity() {
        XCTAssertEqual(
            AppTab.defaultBar.map(\.rawValue),
            ["home", "discover", "modules", "activity"],
            "Default set: Home · Discover · Modules · Activity, four tabs (+ identity circle)"
        )
        XCTAssertEqual(AppTab.maxBarCount, 4, "At most four tabs")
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

    func testMolibooTabIsOfferedRightAfterTheDefaultCandidates() {
        XCTAssertEqual(
            Array(AppTab.barCandidates.prefix(6)),
            [.home, .discover, .modules, .accessories, .activity, .moliboo],
            "Custom navigation offers Moliboo first among the optional tabs")
        XCTAssertEqual(AppTab.sanitizedBar([.home, .moliboo]), [.home, .moliboo],
                       "a bar the user customised to include Moliboo keeps it")
    }

    func testSavedBarOverFourDropsAccessoriesFirstThenKeepsTheFirstFour() {
        XCTAssertEqual(AppTab.sanitizedBar([.home, .discover, .modules, .accessories, .activity]),
                       [.home, .discover, .modules, .activity])
        XCTAssertEqual(AppTab.sanitizedBar([.home, .discover, .messages, .reels, .activity]),
                       [.home, .discover, .messages, .reels])
    }

    func testAccessoriesSurvivesSanitising() {
        let bar = AppTab.sanitizedBar([.home, .modules, .accessories, .activity])
        XCTAssertEqual(bar, [.home, .modules, .accessories, .activity])
    }
    // MARK: Tab bar v2 accessory bar

    func testAccessoryExpandYieldsIdentityPanel() {
        let store = ExpandableTabBarStore()
        store.openPanel()
        store.openMenu()
        store.openAccessories()
        XCTAssertEqual(store.state, .accessories,
                       "The bar stays interactive under the identity panel; one state, never both")
        store.applyPolicy(bottomBarVisible: false)
        store.openAccessories()
        XCTAssertEqual(store.state, .suppressed)
    }

    func testAccessoryCustomizationSanitising() {
        XCTAssertEqual(AccessoryBarCustomization.sanitizedContexts(["quick", "nope", "quick", "tools"]),
                       [.quick, .tools], "Unknown ids and duplicates dropped, order kept")
        XCTAssertEqual(AccessoryBarCustomization.sanitizedContexts([]), AccessoryBarContext.allCases,
                       "No contexts falls back to all three, never an empty capsule")
        XCTAssertEqual(AccessoryBarCustomization.sanitizedContexts(["future"]), AccessoryBarContext.allCases)
        XCTAssertEqual(AccessoryBarCustomization.default.visibility, .homeOnly)
        XCTAssertEqual(AccessoryBarCustomization.default.contexts, [.tools, .modules, .quick])
    }

    func testAccessoryCustomizationDecodesUnknownValuesSafely() throws {
        let json = Data(#"{"version":99,"visibility":"everywhere","contexts":["quick","hologram","quick"]}"#.utf8)
        let decoded = try JSONDecoder().decode(AccessoryBarCustomization.self, from: json)
        XCTAssertEqual(decoded.visibility, .homeOnly, "An unknown visibility defaults, never fails the snapshot")
        XCTAssertEqual(decoded.contexts, [.quick])
        XCTAssertEqual(decoded.version, AccessoryBarCustomization.currentVersion)
        let roundTrip = try JSONDecoder().decode(
            AccessoryBarCustomization.self,
            from: JSONEncoder().encode(AccessoryBarCustomization(visibility: .allTabs, contexts: [.modules, .tools])))
        XCTAssertEqual(roundTrip.visibility, .allTabs)
        XCTAssertEqual(roundTrip.contexts, [.modules, .tools], "Order is the default and survives relaunch")
    }

    func testAccessoryVisibilityPolicyFirst() {
        let home = AccessoryBarCustomization.default
        XCTAssertTrue(home.showsBar(bottomBarVisible: true, isHome: true))
        XCTAssertFalse(home.showsBar(bottomBarVisible: true, isHome: false), "Home only is the default")
        XCTAssertFalse(home.showsBar(bottomBarVisible: false, isHome: true),
                       "Policy hides the chrome, the accessory bar goes with it")
        let all = AccessoryBarCustomization(visibility: .allTabs, contexts: [.tools, .modules, .quick])
        XCTAssertTrue(all.showsBar(bottomBarVisible: true, isHome: false))
        XCTAssertEqual(all.availableContexts(isHome: false), [.modules, .quick],
                       "Off Home, Modules and Quick only — no invented route tools")
        XCTAssertEqual(all.availableContexts(isHome: true), [.tools, .modules, .quick])
        let toolsOnly = AccessoryBarCustomization(visibility: .allTabs, contexts: [.tools])
        XCTAssertFalse(toolsOnly.showsBar(bottomBarVisible: true, isHome: false),
                       "Nothing this route can perform means no empty capsule")
        XCTAssertFalse(AccessoryBarCustomization(visibility: .off, contexts: [.tools])
            .showsBar(bottomBarVisible: true, isHome: true))
    }

    func testAccessoryContextCycleAndSwipeSteps() {
        let available: [AccessoryBarContext] = [.tools, .modules, .quick]
        XCTAssertEqual(AccessoryBarCustomization.cycled(after: .quick, in: available), .tools,
                       "The context button wraps")
        XCTAssertNil(AccessoryBarCustomization.cycled(after: .tools, in: [.tools]))
        XCTAssertEqual(AccessoryBarCustomization.neighbour(of: .tools, step: 1, in: available), .modules)
        XCTAssertNil(AccessoryBarCustomization.neighbour(of: .quick, step: 1, in: available),
                     "A swipe past the end does nothing, never teleports")
        XCTAssertNil(AccessoryBarCustomization.neighbour(of: .tools, step: -1, in: available))
    }

    func testAccessoryGestureArbitration() {
        func outcome(_ dx: CGFloat, _ dy: CGFloat, vx: CGFloat = 0, vy: CGFloat = 0)
            -> AccessoryBarGesture.Outcome? {
            AccessoryBarGesture.outcome(translation: CGSize(width: dx, height: dy),
                                        velocity: CGSize(width: vx, height: vy))
        }
        XCTAssertEqual(outcome(0, -60), .expand)
        XCTAssertEqual(outcome(-60, 4), .switchContext(step: 1), "Swipe left, next context")
        XCTAssertEqual(outcome(60, -4), .switchContext(step: -1))
        XCTAssertNil(outcome(0, 60), "Downward at rest is nobody's")
        XCTAssertNil(outcome(-20, 0), "Under commit, no action")
        XCTAssertNil(outcome(0, -20), "A short lift is not an expand")
        XCTAssertEqual(outcome(-18, 0, vx: -800), .switchContext(step: 1), "A clear flick commits")
        XCTAssertNil(outcome(-18, 0, vx: 800), "A flick back across the origin cancels")
        XCTAssertNil(outcome(-50, -50), "A true diagonal has no dominant axis")
        XCTAssertTrue(AccessoryBarGesture.closesPanel(
            translation: CGSize(width: 2, height: 60), velocity: .zero))
        XCTAssertFalse(AccessoryBarGesture.closesPanel(
            translation: CGSize(width: 60, height: 10), velocity: .zero))
    }

    func testAccessoryMetricsAt375AndDynamicType() {
        // 351 pt inside the margins; Quick's four actions are the hardest case.
        XCTAssertEqual(ShellTabBarMetrics.accessoryCellWidth(barWidth: 375 - 24, actionCount: 4),
                       63.75, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(
            ShellTabBarMetrics.accessoryCellWidth(barWidth: 375 - 24, actionCount: 4),
            ModulaLayout.minimumTouch)
        XCTAssertGreaterThanOrEqual(ShellTabBarMetrics.accessoryExpandWidth, ModulaLayout.minimumTouch)
        XCTAssertGreaterThan(ShellTabBarMetrics.accessoryGap, ShellTabBarMetrics.glassFusionSpacing,
                             "The capsules must not fuse into one slab")
        XCTAssertEqual(ShellTabBarMetrics.accessoryBarHeight(for: .large), 48)
        XCTAssertEqual(ShellTabBarMetrics.accessoryBarHeight(for: .xxxLarge), 54)
        XCTAssertEqual(ShellTabBarMetrics.accessoryBarHeight(for: .accessibility1), 58)
    }

    func testPresetsStayWithinFourTabsWithoutThePuzzleTab() {
        for preset in TabBarPreset.allCases {
            XCTAssertFalse(preset.tabs.contains(.accessories),
                           "\(preset.title) leaves the puzzle tab out; the Dock opens by swiping up on the bar")
            XCTAssertLessThanOrEqual(preset.tabs.count, AppTab.maxBarCount)
            XCTAssertEqual(AppTab.sanitizedBar(preset.tabs), preset.tabs)
        }
        XCTAssertTrue(AppTab.barCandidates.contains(.accessories), "The puzzle tab stays available in the editor")
        // Customisation still wins by hand.
        XCTAssertEqual(AppTab.sanitizedBar([.home, .activity]), [.home, .activity])
    }

    func testAccessoryContextsNameOnlyRealActions() {
        XCTAssertEqual(AccessoryBarContext.allCases.map(\.title), ["Tools", "Modules", "Quick"])
        XCTAssertTrue(AccessoryBarContext.tools.blurb.contains("Summary"),
                      "Summary has no other live entry; the bar is its home")
    }

    // MARK: Accessories blurred region (2026-12-13)

    func testAccessoriesRegionIsNeverFullScreen() {
        // Accessibility type scrolls inside the blur instead: the cap
        // leaves the fade and a strip of sharp app above the content.
        let cap = AccessoriesRegionLayout.contentCap(containerHeight: 800, bottomClearance: 74)
        XCTAssertEqual(cap, 800 - 74 - AccessoriesRegionLayout.fadeHeight
                       - AccessoriesRegionLayout.minimumSharpApp)
        XCTAssertEqual(
            AccessoriesRegionLayout.stableContentHeight(
                pages: [.init(itemCount: 40)], contextCount: 3, typeSize: .large,
                compactHeight: false, containerHeight: 800, bottomClearance: 74), cap,
            "A page longer than the region scrolls; the region never grows past the cap")
        XCTAssertLessThan(
            AccessoriesRegionLayout.regionHeight(
                contentHeight: cap, bottomClearance: 74, bottomInset: 34),
            800 + 34, "Even capped, the region is not the whole screen")
        // The frost holds full strength over content and chrome, then
        // the shared ramp fades the rest to nothing -- no hard edge.
        let solid = AccessoriesRegionLayout.solidFraction(
            contentHeight: 300, bottomClearance: 74, bottomInset: 34)
        XCTAssertEqual(solid, 408.0 / 472.0, accuracy: 0.001)
        let stops = ModulaEdgeBlurRamp.held(ModulaEdgeBlurRamp.materialStops(), solid: solid)
        XCTAssertEqual(stops.first?.opacity, 1)
        XCTAssertEqual(stops.last?.opacity, 0)
        XCTAssertEqual(stops.last?.location, 1)
    }

    func testAccessoriesOneStableHeightAcrossTabs() {
        // Andrei's video, as pages: Modules with a known catalogue
        // (Product Hub, the installed count, Up to date -- a detail
        // line in both rows -- and the installed rail), Quick with a
        // draft (two prominent, Saved, Drafts with its count), Tools
        // (three plain tiles). The current tab is not an input, so
        // the order the pages arrive in cannot change the height.
        let modules = AccessoriesRegionLayout.Page(
            itemCount: 3, detailedItemIndices: [1, 2], includesInstalledRail: true)
        let quick = AccessoriesRegionLayout.Page(
            itemCount: 4, leadingProminentCount: 2, detailedItemIndices: [3])
        let tools = AccessoriesRegionLayout.Page(itemCount: 3)
        func height(_ pages: [AccessoriesRegionLayout.Page],
                    typeSize: DynamicTypeSize = .large, compact: Bool = false,
                    container: CGFloat = 800) -> CGFloat {
            AccessoriesRegionLayout.stableContentHeight(
                pages: pages, contextCount: pages.count, typeSize: typeSize,
                compactHeight: compact, containerHeight: container, bottomClearance: 74)
        }
        let stable = height([modules, quick, tools])
        XCTAssertEqual(height([quick, tools, modules]), stable)
        XCTAssertEqual(height([tools, modules, quick]), stable)
        // Literal points, not the code agreeing with itself. A
        // detailed ordinary tile at default type is 12 padding + 38
        // chip + 8 + 21 callout + 1 + 16 caption + 12 = 108, so
        // Modules is 108 + 108 + 87 rail (52 + 5 + 14 name + 16) +
        // 24 spacing = 327, and the region is 8 + 44 header + 12 +
        // 327 + 8 = 399. The estimate that ignored the detail lines
        // said 303 and 375, and the rail's name sat under the bottom
        // fade at rest in uncapped portrait.
        XCTAssertEqual(AccessoriesRegionLayout.pageHeight(modules, typeSize: .large), 327)
        XCTAssertEqual(AccessoriesRegionLayout.pageHeight(quick, typeSize: .large), 228,
                       "108 prominent row + 12 + 108 for the Drafts detail row")
        XCTAssertEqual(AccessoriesRegionLayout.pageHeight(tools, typeSize: .large), 204)
        XCTAssertEqual(stable, 399)
        XCTAssertLessThan(stable, AccessoriesRegionLayout.contentCap(
            containerHeight: 800, bottomClearance: 74),
            "Content that fits under the cap fits at rest, no scroll")
        XCTAssertGreaterThan(AccessoriesRegionLayout.pageHeight(modules, typeSize: .large),
                             AccessoriesRegionLayout.pageHeight(quick, typeSize: .large))
        XCTAssertGreaterThan(AccessoriesRegionLayout.pageHeight(quick, typeSize: .large),
                             AccessoriesRegionLayout.pageHeight(tools, typeSize: .large))
        // Without the rail, Quick is tallest and the region is shorter:
        // the height follows the enabled pages, never a fixed detent.
        let noRail = height([.init(itemCount: 3), quick, tools])
        XCTAssertLessThan(noRail, stable)
        XCTAssertEqual(noRail, 300, "8 + 44 + 12 + 228 Quick + 8")
        // Larger type gets a taller region until the cap, then scrolls.
        XCTAssertGreaterThan(height([modules, quick, tools], typeSize: .xxxLarge), stable)
        XCTAssertEqual(height([modules, quick, tools], typeSize: .accessibility3),
                       AccessoriesRegionLayout.contentCap(containerHeight: 800,
                                                          bottomClearance: 74),
                       "Accessibility sizes cap and scroll inside the one height")
        // Landscape: capped, sharp app kept, and the header stays a row
        // so the capped region still has room to scroll under it.
        let landscape = height([modules, quick, tools], typeSize: .accessibility3,
                               compact: true, container: 380)
        XCTAssertEqual(landscape, AccessoriesRegionLayout.contentCap(
            containerHeight: 380, bottomClearance: 74))
        XCTAssertLessThan(
            AccessoriesRegionLayout.headerHeight(contextCount: 3,
                                                 typeSize: .accessibility3,
                                                 compactHeight: true),
            AccessoriesRegionLayout.headerHeight(contextCount: 3,
                                                 typeSize: .accessibility3,
                                                 compactHeight: false))
        XCTAssertGreaterThan(landscape
                             - AccessoriesRegionLayout.headerHeight(
                                contextCount: 3, typeSize: .accessibility3,
                                compactHeight: true), 80,
                             "A pinned landscape header still leaves a scroll")
        // One enabled context is its own tallest page.
        XCTAssertEqual(height([tools]), 276, "8 + 44 + 12 + 204 Tools + 8")
    }

    func testAccessoriesDetailLinesCountAtEveryTypeSize() {
        // The detailed ordinary tile as drawn at every Dynamic Type
        // size (12 + 38 + 8 + title + 1 + caption + 12; two title
        // lines at accessibility sizes), and the plain tile's 96 pt
        // floor holding until the text itself passes it.
        let detailed: [(DynamicTypeSize, CGFloat)] = [
            (.xSmall, 102), (.small, 103), (.medium, 104), (.large, 108),
            (.xLarge, 113), (.xxLarge, 117), (.xxxLarge, 122),
            (.accessibility1, 163), (.accessibility2, 181),
            (.accessibility3, 202), (.accessibility4, 219), (.accessibility5, 242),
        ]
        for (size, points) in detailed {
            XCTAssertEqual(AccessoriesRegionLayout.tileHeight(
                prominent: false, includesDetail: true, typeSize: size), points,
                "Detailed tile at \(size)")
            XCTAssertGreaterThan(points, AccessoriesRegionLayout.tileHeight(
                prominent: false, typeSize: size),
                "A detail line is never free at \(size)")
        }
        XCTAssertEqual(AccessoriesRegionLayout.tileHeight(
            prominent: false, typeSize: .large), 96, "Plain tile keeps its minimum")
        XCTAssertEqual(AccessoriesRegionLayout.tileHeight(
            prominent: true, typeSize: .large), 108, "Prominent tile keeps its minimum")
        XCTAssertEqual(AccessoriesRegionLayout.tileHeight(
            prominent: false, typeSize: .xxxLarge), 98,
            "70 of chrome + a 28 pt callout line passes the minimum")
        // Andrei's Modules page, rail name included, at the sizes the
        // old estimate was short: every one fits uncapped portrait
        // (cap 590 for an 800 pt container) and must fit at rest.
        let modules = AccessoriesRegionLayout.Page(
            itemCount: 3, detailedItemIndices: [1, 2], includesInstalledRail: true)
        let pages: [(DynamicTypeSize, CGFloat, CGFloat)] = [
            (.large, 327, 399), (.xLarge, 342, 414),
            (.xxLarge, 352, 424), (.xxxLarge, 364, 436),
        ]
        for (size, page, stable) in pages {
            XCTAssertEqual(AccessoriesRegionLayout.pageHeight(modules, typeSize: size), page,
                           "Modules with details at \(size)")
            XCTAssertEqual(AccessoriesRegionLayout.stableContentHeight(
                pages: [modules], contextCount: 3, typeSize: size, compactHeight: false,
                containerHeight: 800, bottomClearance: 74), stable,
                "One stable height at \(size), under the 590 cap")
        }
        // A detail on either tile makes its whole row that tall, and
        // an index past the items changes nothing.
        XCTAssertEqual(AccessoriesRegionLayout.pageHeight(
            .init(itemCount: 2, detailedItemIndices: [0]), typeSize: .large), 108)
        XCTAssertEqual(AccessoriesRegionLayout.pageHeight(
            .init(itemCount: 2, detailedItemIndices: [1]), typeSize: .large), 108)
        XCTAssertEqual(AccessoriesRegionLayout.pageHeight(
            .init(itemCount: 2, detailedItemIndices: [7]), typeSize: .large), 96)
    }

    func testAccessoriesFrozenPagesBelongToOneOpen() {
        // The quick-reopen fault: the panel stays mounted for its
        // 700 ms close, a tile collapses and navigates, and the host
        // replaces the snapshot under the same identity. Pages are
        // tagged with the open's generation, so the previous open
        // can never size the new one.
        let firstOpen = [AccessoriesRegionLayout.Page(itemCount: 3)]
        let frozen = AccessoriesRegionLayout.freeze(generation: 1, live: firstOpen)
        let landedMidOpen = [AccessoriesRegionLayout.Page(
            itemCount: 3, detailedItemIndices: [1, 2], includesInstalledRail: true)]
        XCTAssertEqual(AccessoriesRegionLayout.pages(
            frozen: frozen, generation: 1, live: landedMidOpen), firstOpen,
            "Data landing mid-open scrolls; it never moves the header")
        let reopenedElsewhere = [
            AccessoriesRegionLayout.Page(itemCount: 4, leadingProminentCount: 2,
                                         detailedItemIndices: [3]),
            AccessoriesRegionLayout.Page(itemCount: 3),
        ]
        XCTAssertEqual(AccessoriesRegionLayout.pages(
            frozen: frozen, generation: 2, live: reopenedElsewhere), reopenedElsewhere,
            "A quick reopen is sized by its own route and contexts, "
            + "even before the panel refreezes")
        let refrozen = AccessoriesRegionLayout.freeze(
            generation: 2, live: reopenedElsewhere)
        XCTAssertEqual(AccessoriesRegionLayout.pages(
            frozen: refrozen, generation: 2, live: firstOpen), reopenedElsewhere,
            "The new open is then frozen in its own right")
        XCTAssertEqual(AccessoriesRegionLayout.pages(
            frozen: nil, generation: 1, live: firstOpen), firstOpen,
            "Nothing frozen yet reads the live pages")
    }

    func testPanelEdgeFadesShowOnlyWhereContentIsHidden() {
        // A little blur, and only at an edge that still hides rows: the
        // first and last rows rest fully readable, with no added inset.
        XCTAssertEqual(FullBodyPanelEdgeFadeMetrics.height, 28)
        XCTAssertFalse(FullBodyPanelEdgeFadeMetrics.showsTop(
            contentOffsetY: 0, contentInsetTop: 0))
        XCTAssertFalse(FullBodyPanelEdgeFadeMetrics.showsTop(
            contentOffsetY: -59, contentInsetTop: 59),
            "Resting under a safe-area inset is still the top")
        XCTAssertTrue(FullBodyPanelEdgeFadeMetrics.showsTop(
            contentOffsetY: 40, contentInsetTop: 0))
        // Content longer than the frame: the bottom fade shows at rest
        // (the sidebar's Builder row dissolves instead of clipping)
        // and leaves at the end, bottom inset included.
        XCTAssertTrue(FullBodyPanelEdgeFadeMetrics.showsBottom(
            contentOffsetY: 0, containerHeight: 500,
            contentHeight: 800, contentInsetBottom: 24))
        XCTAssertFalse(FullBodyPanelEdgeFadeMetrics.showsBottom(
            contentOffsetY: 324, containerHeight: 500,
            contentHeight: 800, contentInsetBottom: 24))
        XCTAssertFalse(FullBodyPanelEdgeFadeMetrics.showsBottom(
            contentOffsetY: 0, containerHeight: 500,
            contentHeight: 300, contentInsetBottom: 0),
            "A list that fits is never washed")
        // The shared ramp the fade masks with: full frost at the edge,
        // nothing where it meets the rows, so there is no band or seam.
        let stops = ModulaEdgeBlurRamp.materialStops()
        XCTAssertEqual(stops.first?.opacity, 1)
        XCTAssertEqual(stops.last?.opacity, 0)
        XCTAssertEqual(stops.last?.location, 1)
    }
    func testAccessoriesPagingHonoursEnabledContextsAndOrder() {
        XCTAssertEqual(AccessoriesRegionLayout.selected(.quick, in: [.quick, .modules]), .quick)
        XCTAssertEqual(AccessoriesRegionLayout.selected(nil, in: [.quick, .modules]), .quick,
                       "Order is the default, the user's order")
        XCTAssertEqual(AccessoriesRegionLayout.selected(.tools, in: [.modules, .quick]), .modules,
                       "A context this route cannot perform is never paged to")
        XCTAssertEqual(AccessoriesRegionLayout.selected(.tools, in: [.tools]), .tools,
                       "One enabled context still resolves")
        XCTAssertNil(AccessoriesRegionLayout.selected(.tools, in: []))
    }

    func testAccessoriesTileDetailsAreRealOrAbsent() {
        func detail(_ id: String, loaded: Bool = true, installed: Int = 0,
                    updates: Int = 0, drafts: Int = 0) -> String? {
            AccessoriesRegionLayout.detail(
                actionID: id, catalogueKnown: loaded, installedCount: installed,
                updateCount: updates, draftCount: drafts)
        }
        XCTAssertNil(detail("installed", loaded: false, installed: 3),
                     "An unloaded catalogue claims no count")
        XCTAssertEqual(detail("installed", installed: 3), "3 installed")
        XCTAssertEqual(detail("installed"), "0 installed")
        XCTAssertEqual(detail("updates", installed: 3, updates: 1), "1 available")
        XCTAssertEqual(detail("updates", installed: 3, updates: 2), "2 available")
        XCTAssertEqual(detail("updates", installed: 3), "Up to date")
        XCTAssertNil(detail("updates"), "Nothing installed is not up to date")
        XCTAssertNil(detail("drafts"), "Zero drafts says nothing, not filler")
        XCTAssertEqual(detail("drafts", drafts: 1), "1 draft")
        XCTAssertEqual(detail("drafts", drafts: 4), "4 drafts")
        XCTAssertNil(detail("search", installed: 3, updates: 2, drafts: 4))
        XCTAssertNil(detail("hub", installed: 3))
    }

    func testAccessoriesCatalogueKnownNeedsInstallationsFetch() {
        // The store sets `loaded` when the catalogue lands, before
        // installations are fetched: that window must claim nothing.
        XCTAssertFalse(AccessoriesRegionLayout.catalogueKnown(
            loaded: true, installationsLoaded: false, signedIn: true),
            "Catalogue loaded but installations not yet fetched is not known")
        XCTAssertFalse(AccessoriesRegionLayout.catalogueKnown(
            loaded: false, installationsLoaded: true, signedIn: true))
        XCTAssertFalse(AccessoriesRegionLayout.catalogueKnown(
            loaded: true, installationsLoaded: true, signedIn: false),
            "Signed out claims no installations")
        XCTAssertTrue(AccessoriesRegionLayout.catalogueKnown(
            loaded: true, installationsLoaded: true, signedIn: true))
    }

    func testAccessoriesShortContainerKeepsSharpStrip() {
        // Landscape/split: no 160 pt floor may take the sharp strip.
        let cap = AccessoriesRegionLayout.contentCap(containerHeight: 320, bottomClearance: 74)
        XCTAssertEqual(cap, 320 - 74 - AccessoriesRegionLayout.fadeHeight
                       - AccessoriesRegionLayout.minimumSharpApp)
        XCTAssertLessThan(cap, 160, "The old floor exceeded this container's share")
        XCTAssertEqual(
            AccessoriesRegionLayout.regionHeight(
                contentHeight: cap, bottomClearance: 74, bottomInset: 0),
            320 - AccessoriesRegionLayout.minimumSharpApp,
            "Even capped in a short container, sharp app stays above")
        XCTAssertEqual(AccessoriesRegionLayout.contentCap(
            containerHeight: 120, bottomClearance: 74), 0,
            "A degenerate container scrolls nothing rather than going full screen")
    }

    // MARK: Tab bar v2 PR2 — Spaces panel, Focus direct, gesture choice

    func testFocusOpensDirectlyInMenu() {
        let store = ExpandableTabBarStore()
        store.openFocus()
        XCTAssertEqual(store.state, .menu, "One long-press to the Focus rows, not two gestures")
        store.dismiss()
        XCTAssertEqual(store.state, .panel, "One outside tap still steps menu to panel")
        store.openFocus()
        XCTAssertEqual(store.state, .menu, "The circle works with its own panel standing")
        store.collapse()
        store.openAccessories()
        store.openFocus()
        XCTAssertEqual(store.state, .menu, "Accessories yields; one state, never both")
        store.toggleSpaces()
        store.openFocus()
        XCTAssertEqual(store.state, .menu, "Spaces yields the same way")
        store.applyPolicy(bottomBarVisible: false)
        store.openFocus()
        XCTAssertEqual(store.state, .suppressed, "Nothing expands while suppressed")
    }

    func testSpacesPanelExcludesEveryOtherExpansion() {
        let store = ExpandableTabBarStore()
        store.toggleSpaces()
        XCTAssertEqual(store.state, .spaces)
        store.toggleSpaces()
        XCTAssertEqual(store.state, .resting, "The glyph toggles its panel")
        store.openPanel()
        store.openMenu()
        store.toggleSpaces()
        XCTAssertEqual(store.state, .spaces, "The glyph stays interactive under the identity panel")
        store.openPanel()
        XCTAssertEqual(store.state, .panel, "And the identity circle under Spaces")
        store.openAccessories()
        store.toggleSpaces()
        XCTAssertEqual(store.state, .spaces)
        store.dismiss()
        XCTAssertEqual(store.state, .resting, "One outside tap closes Spaces")
        store.toggleSpaces()
        store.collapse()
        XCTAssertEqual(store.state, .resting, "Navigation/keyboard/spatial collapse Spaces too")
        store.toggleSpaces()
        store.applyPolicy(bottomBarVisible: false)
        XCTAssertEqual(store.state, .suppressed)
        store.toggleSpaces()
        XCTAssertEqual(store.state, .suppressed, "Nothing expands while suppressed")
        store.applyPolicy(bottomBarVisible: true)
        XCTAssertEqual(store.state, .resting, "Policy restore never resurrects the panel")
    }

    func testPanelHeaderSwipeDownRule() {
        // The one pure rule every anchored panel header closes by.
        XCTAssertTrue(AccessoryBarGesture.closesPanel(
            translation: CGSize(width: 0, height: 60), velocity: .zero))
        XCTAssertTrue(AccessoryBarGesture.closesPanel(
            translation: CGSize(width: 2, height: 18), velocity: CGSize(width: 0, height: 800)),
            "A clear flick down commits")
        XCTAssertFalse(AccessoryBarGesture.closesPanel(
            translation: CGSize(width: 0, height: -60), velocity: .zero),
            "Up is never a close")
        XCTAssertFalse(AccessoryBarGesture.closesPanel(
            translation: CGSize(width: 0, height: 20), velocity: .zero),
            "Under commit, the panel stays")
        XCTAssertFalse(AccessoryBarGesture.closesPanel(
            translation: CGSize(width: 60, height: 60), velocity: .zero),
            "A true diagonal has no dominant axis")
    }

    func testIdentityLongPressChoicePersistsAndDefaults() throws {
        XCTAssertEqual(AccessoryBarCustomization.default.identityLongPress, .focus,
                       "Focus direct is the default")
        // A v1 snapshot has no key; a future one may name a gesture this
        // build does not know. Both default, neither fails the snapshot.
        let v1 = try JSONDecoder().decode(
            AccessoryBarCustomization.self,
            from: Data(#"{"version":1,"visibility":"allTabs","contexts":["quick"]}"#.utf8))
        XCTAssertEqual(v1.identityLongPress, .focus)
        XCTAssertEqual(v1.visibility, .allTabs, "The rest of the v1 choice survives")
        let future = try JSONDecoder().decode(
            AccessoryBarCustomization.self,
            from: Data(#"{"version":99,"visibility":"off","contexts":["tools"],"identityLongPress":"teleport"}"#.utf8))
        XCTAssertEqual(future.identityLongPress, .focus)
        for choice in IdentityLongPressAction.allCases {
            let roundTrip = try JSONDecoder().decode(
                AccessoryBarCustomization.self,
                from: JSONEncoder().encode(AccessoryBarCustomization(
                    visibility: .homeOnly, contexts: [.tools], identityLongPress: choice)))
            XCTAssertEqual(roundTrip.identityLongPress, choice, "The choice survives relaunch")
            XCTAssertEqual(roundTrip.sanitized.identityLongPress, choice,
                           "Sanitising contexts never rewrites the gesture")
        }
        XCTAssertEqual(IdentityLongPressAction.allCases.map(\.title),
                       ["Focus", "Identity panel", "Off"])
    }

    func testFocusHideBadgesReachesChats() {
        // Find 49: Hide Badges quietened Activity only; the chats count
        // kept interrupting through the Focus.
        XCTAssertEqual(ModulaFocusState.chatsBadge(unread: 7, hideBadgesNow: true), 0)
        XCTAssertEqual(ModulaFocusState.chatsBadge(unread: 7, hideBadgesNow: false), 7)
        XCTAssertEqual(ModulaFocusState.chatsBadge(unread: 0, hideBadgesNow: false), 0)
    }

    func testSpacesPanelMetric() {
        XCTAssertEqual(ShellTabBarMetrics.spacesPanelMaximumWidth, 320)
        XCTAssertLessThan(ShellTabBarMetrics.spacesPanelMaximumWidth, 375 - 24,
                          "The cap fits the narrowest phone inside the margins")
    }

    /// 2026-12-14 phone QA: two spaces floated in a slab over half the
    /// screen tall, because a flexible scroll view claimed its cap.
    /// The list is its rows, bounded -- never the cap by default.
    func testSpacesListFitsItsRowsAndScrollsPastHalfTheScreen() {
        // Two rows before measurement: the rows' own minimums.
        XCTAssertEqual(SpacesPanelLayout.listHeight(measured: 0, rowCount: 2, screenHeight: 874),
                       2 * SpacesPanelLayout.rowMinimumHeight + SpacesPanelLayout.rowSpacing)
        XCTAssertLessThan(SpacesPanelLayout.listHeight(measured: 0, rowCount: 2, screenHeight: 874),
                          874 * 0.2, "Two spaces are two rows, not a void")
        // Measured content wins over the estimate, up or down.
        XCTAssertEqual(SpacesPanelLayout.listHeight(measured: 180, rowCount: 2, screenHeight: 874), 180)
        XCTAssertEqual(SpacesPanelLayout.listHeight(measured: 90, rowCount: 2, screenHeight: 874), 90)
        // Many spaces, or accessibility text: bounded, and the list scrolls.
        XCTAssertEqual(SpacesPanelLayout.listHeight(measured: 2_000, rowCount: 30, screenHeight: 874),
                       874 * SpacesPanelLayout.listScreenFraction)
        XCTAssertEqual(SpacesPanelLayout.listHeight(measured: 0, rowCount: 30, screenHeight: 874),
                       874 * SpacesPanelLayout.listScreenFraction)
        XCTAssertEqual(SpacesPanelLayout.listHeight(measured: 0, rowCount: 0, screenHeight: 874), 0)
        XCTAssertEqual(SpacesPanelLayout.listHeight(measured: -10, rowCount: 0, screenHeight: 874), 0)
    }

    func testAccessoryCapsuleStandsDownForSpacesOnly() {
        XCTAssertFalse(ExpandableBarState.spaces.showsAccessoryCapsule,
                       "No Modules pill piled under Spaces")
        XCTAssertFalse(ExpandableBarState.accessories.showsAccessoryCapsule,
                       "The blurred region already replaces the capsule")
        XCTAssertFalse(ExpandableBarState.tray.showsAccessoryCapsule,
                       "The tray is the capsule, summoned; the permanent one never joins it")
        for state in [ExpandableBarState.resting, .panel, .menu, .suppressed] {
            XCTAssertTrue(state.showsAccessoryCapsule, "\(state) keeps the capsule")
        }
    }

    // MARK: The on-demand tray (2026-12-16)

    func testTrayOpensOnlyFromRestAndExcludesEveryPanel() {
        let store = ExpandableTabBarStore()
        store.toggleTray()
        XCTAssertEqual(store.state, .tray)
        store.toggleTray()
        XCTAssertEqual(store.state, .resting, "The handle toggles")
        store.openTray()
        store.openPanel()
        XCTAssertEqual(store.state, .panel,
                       "The identity circle stays live; the tray yields, never both")
        store.toggleTray()
        XCTAssertEqual(store.state, .panel, "No tray under a panel")
        store.collapse()
        store.openTray()
        store.toggleSpaces()
        XCTAssertEqual(store.state, .spaces, "The glyph stays live too")
        store.openTray()
        XCTAssertEqual(store.state, .spaces)
        store.collapse()
        store.openTray()
        store.openAccessories()
        XCTAssertEqual(store.state, .accessories, "The chevron still expands the whole region")
        store.openTray()
        XCTAssertEqual(store.state, .accessories)
        store.dismiss()
        store.openTray()
        store.dismiss()
        XCTAssertEqual(store.state, .resting)
        store.openTray()
        store.collapse()
        XCTAssertEqual(store.state, .resting, "Navigation and the keyboard put it away")
        store.applyPolicy(bottomBarVisible: false)
        store.openTray()
        store.toggleTray()
        XCTAssertEqual(store.state, .suppressed, "Nothing expands while suppressed")
        store.applyPolicy(bottomBarVisible: true)
        XCTAssertEqual(store.state, .resting, "Policy restore never resurrects the tray")
    }

    func testTrayPresentationMigratesAndKeepsTheOldBar() throws {
        XCTAssertEqual(AccessoryBarCustomization.default.presentation, .onDemand,
                       "One bar by default")
        // A v2 snapshot: permanent bar, all tabs, the user's order.
        let old = try JSONDecoder().decode(
            AccessoryBarCustomization.self,
            from: Data(#"{"version":2,"visibility":"allTabs","contexts":["quick","tools"],"identityLongPress":"panel"}"#.utf8))
        XCTAssertEqual(old.presentation, .onDemand, "The new default, offered")
        XCTAssertEqual(old.visibility, .allTabs, "Scope untouched")
        XCTAssertEqual(old.contexts, [.quick, .tools], "Order untouched")
        XCTAssertEqual(old.identityLongPress, .panel)
        let wasOff = try JSONDecoder().decode(
            AccessoryBarCustomization.self,
            from: Data(#"{"version":2,"visibility":"off","contexts":["tools"]}"#.utf8))
        XCTAssertEqual(wasOff.presentation, .off, "A stored off stays off")
        XCTAssertFalse(wasOff.showsBar(bottomBarVisible: true, isHome: true))
        // Always show and Off round-trip, and Off keeps its scope for
        // when it comes back.
        for presentation in AccessoryBarPresentation.allCases {
            let roundTrip = try JSONDecoder().decode(
                AccessoryBarCustomization.self,
                from: JSONEncoder().encode(AccessoryBarCustomization(
                    visibility: .allTabs, contexts: [.modules, .quick],
                    presentation: presentation)))
            XCTAssertEqual(roundTrip.presentation, presentation)
            XCTAssertEqual(roundTrip.visibility, .allTabs, "\(presentation) keeps the scope")
            XCTAssertEqual(roundTrip.contexts, [.modules, .quick])
        }
        // A downgrade reading a new Off snapshot still sees plain off.
        let encoded = try JSONEncoder().encode(AccessoryBarCustomization(
            visibility: .allTabs, contexts: [.tools], presentation: .off))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(object["visibility"] as? String, "off")
        XCTAssertTrue(AccessoryBarCustomization(visibility: .homeOnly, contexts: [.tools],
                                                presentation: .always)
            .showsBar(bottomBarVisible: true, isHome: true),
            "Always show is the old bar, kept whole")
    }

    func testTrayHandleAndTrayGestures() {
        func handle(_ dx: CGFloat, _ dy: CGFloat, vx: CGFloat = 0, vy: CGFloat = 0,
                    open: Bool = false) -> AccessoryBarGesture.HandleOutcome? {
            AccessoryBarGesture.handleOutcome(translation: CGSize(width: dx, height: dy),
                                              velocity: CGSize(width: vx, height: vy),
                                              isOpen: open)
        }
        XCTAssertEqual(handle(2, -3), .toggle, "A still touch is the tap")
        XCTAssertEqual(handle(0, -60), .open, "Pull the handle up")
        XCTAssertEqual(handle(0, -18, vy: -800), .open, "A clear flick commits")
        XCTAssertNil(handle(0, -20), "Under commit, no guessing")
        XCTAssertNil(handle(-60, -4), "Sideways on the handle is nobody's")
        XCTAssertNil(handle(0, 60), "Pushing down a closed tray does nothing")
        XCTAssertEqual(handle(0, 60, open: true), .close)
        XCTAssertNil(handle(0, -60, open: true), "Already open; the chevron expands")
        XCTAssertEqual(handle(0, 0, open: true), .toggle)
        // The tray itself: down dismisses only where dismissal exists.
        XCTAssertEqual(AccessoryBarGesture.outcome(translation: CGSize(width: 0, height: 60),
                                                   velocity: .zero, allowsDismiss: true),
                       .dismiss)
        XCTAssertNil(AccessoryBarGesture.outcome(translation: CGSize(width: 0, height: 60),
                                                 velocity: .zero),
                     "The permanent bar keeps downward as nobody's")
        XCTAssertEqual(AccessoryBarGesture.outcome(translation: CGSize(width: -60, height: 4),
                                                   velocity: .zero, allowsDismiss: true),
                       .switchContext(step: 1), "Sideways contexts survive the tray")
    }

    func testTrayIsSmallerAndOnlyTheHandleIsReserved() {
        for size in [DynamicTypeSize.large, .xLarge, .xxLarge, .xxxLarge, .accessibility1] {
            XCTAssertLessThan(ShellTabBarMetrics.accessoryTrayHeight(for: size),
                              ShellTabBarMetrics.accessoryBarHeight(for: size),
                              "Smaller at \(size)")
            XCTAssertGreaterThanOrEqual(ShellTabBarMetrics.accessoryTrayHeight(for: size),
                                        ModulaLayout.minimumTouch,
                                        "Never harder to hit at \(size)")
        }
        XCTAssertLessThan(ShellTabBarMetrics.accessoryTrayMaximumWidth,
                          ShellTabBarMetrics.accessoryMaximumWidth)
        // Hardest real tray, 375 pt phone and Quick's four actions:
        // margins, the tray inset, context and chevron still leave a
        // full target per action.
        let trayWidth = 375 - 24 - ShellTabBarMetrics.accessoryTrayInset * 2
        XCTAssertGreaterThanOrEqual(
            ShellTabBarMetrics.accessoryCellWidth(barWidth: trayWidth, actionCount: 4),
            ModulaLayout.minimumTouch)
        XCTAssertGreaterThanOrEqual(ShellTabBarMetrics.accessoryHandleTouchWidth,
                                    ModulaLayout.minimumTouch)
        let policy = ShellChromePolicy.policy(for: .home("following"), isTabRoot: true)
        let always = ShellChromeMetrics.resolve(policy: policy, accessoryVisible: true)
        let onDemand = ShellChromeMetrics.resolve(policy: policy, accessoryHandleVisible: true)
        XCTAssertEqual(onDemand.accessoryHeight,
                       ModulaLayout.minimumTouch + ShellTabBarMetrics.accessoryGap,
                       "The handle alone; the tray reserves nothing")
        XCTAssertLessThan(onDemand.accessoryHeight, always.accessoryHeight)
        XCTAssertEqual(ShellChromeMetrics.resolve(policy: policy).accessoryHeight, 0)
    }

    // MARK: Find 411 -- the scrub, without the shrink

    func testScrubArbitrationKeepsHomesDoorAndOpenPanels() {
        XCTAssertFalse(TabBarScrub.canBeginScrub(start: .home, showsAccessory: true,
                                                       state: .resting),
                       "Home's long-press is the learned tools door")
        XCTAssertTrue(TabBarScrub.canBeginScrub(start: .home, showsAccessory: false,
                                                      state: .resting),
                      "No door, no reservation")
        XCTAssertTrue(TabBarScrub.canBeginScrub(start: .discover, showsAccessory: true,
                                                      state: .resting))
        for state in [ExpandableBarState.tray, .accessories, .spaces, .panel, .menu, .suppressed] {
            XCTAssertFalse(TabBarScrub.canBeginScrub(start: .discover,
                                                           showsAccessory: true, state: state),
                           "Open panels keep plain taps")
        }
        XCTAssertTrue(TabBarScrub.yieldsToModulesLift(
            translation: CGSize(width: 4, height: -40)), "Up belongs to the Modules lift")
        XCTAssertFalse(TabBarScrub.yieldsToModulesLift(
            translation: CGSize(width: 90, height: -40)), "A sideways scrub stays a scrub")
        XCTAssertTrue(TabBarScrub.yieldsToModulesLift(
            translation: CGSize(width: 0, height: -20)),
            "The 16-to-28 window belongs to the lift, Reduce Motion included")
        XCTAssertTrue(TabBarScrub.yieldsToModulesLift(
            translation: CGSize(width: 4, height: -20)))
        XCTAssertFalse(TabBarScrub.yieldsToModulesLift(
            translation: CGSize(width: 90, height: -20)),
            "A sideways scrub with upward drift stays a scrub")
        XCTAssertFalse(TabBarScrub.yieldsToModulesLift(
            translation: CGSize(width: 0, height: -5)))
    }

    func testScrubMapsTheFingerInBothDirectionsAndClamps() {
        XCTAssertEqual(TabBarScrub.index(atX: 0, cellWidth: 60, count: 5,
                                               rightToLeft: false), 0)
        XCTAssertEqual(TabBarScrub.index(atX: 130, cellWidth: 60, count: 5,
                                               rightToLeft: false), 2)
        XCTAssertEqual(TabBarScrub.index(atX: 9_999, cellWidth: 60, count: 5,
                                               rightToLeft: false), 4,
                       "Past the end keeps the end tab")
        XCTAssertEqual(TabBarScrub.index(atX: -9_999, cellWidth: 60, count: 5,
                                               rightToLeft: false), 0)
        XCTAssertEqual(TabBarScrub.index(atX: 0, cellWidth: 60, count: 5,
                                               rightToLeft: true), 4,
                       "Right-to-left mirrors the drawn order")
        XCTAssertEqual(TabBarScrub.index(atX: 299, cellWidth: 60, count: 5,
                                               rightToLeft: true), 0)
        XCTAssertNil(TabBarScrub.index(atX: 10, cellWidth: 0, count: 5,
                                             rightToLeft: false))
        XCTAssertNil(TabBarScrub.index(atX: 10, cellWidth: 60, count: 0,
                                             rightToLeft: false))
        XCTAssertEqual(TabBarScrub.visualIndex(logical: 0, count: 5, rightToLeft: true), 4)
        XCTAssertEqual(TabBarScrub.visualIndex(logical: 2, count: 5, rightToLeft: false), 2)
    }

    func testScrubMagnifiesTheFingerOnlyAndNeverReselects() {
        XCTAssertEqual(TabBarScrub.magnification(distance: 0, reduceMotion: false), 1.16)
        XCTAssertEqual(TabBarScrub.magnification(distance: -1, reduceMotion: false), 1.06)
        XCTAssertEqual(TabBarScrub.magnification(distance: 3, reduceMotion: false), 1)
        XCTAssertEqual(TabBarScrub.magnification(distance: nil, reduceMotion: false), 1)
        XCTAssertEqual(TabBarScrub.magnification(distance: 0, reduceMotion: true), 1,
                       "Reduce Motion keeps the pill and the name, not the growth")
        XCTAssertFalse(TabBarScrub.activates(scrubbed: .home, selected: .home),
                       "Releasing where you already are pops nothing")
        XCTAssertTrue(TabBarScrub.activates(scrubbed: .home, selected: .discover),
                      "A scrub may land on Home")
        XCTAssertTrue(TabBarScrub.activates(scrubbed: .accessories, selected: .home),
                      "Accessories keeps its tap meaning, the Dock")
        XCTAssertTrue(TabBarScrub.isInScrubBand(y: 30, height: 60))
        XCTAssertFalse(TabBarScrub.isInScrubBand(y: 200, height: 60),
                       "Sliding well off the bar is the escape")
        let end = TabBarScrub.bubbleOffsetX(visualIndex: 4, cellWidth: 60, count: 5)
        XCTAssertLessThanOrEqual(end, 150 - 40, "An end tab's name stays over the capsule")
        XCTAssertEqual(TabBarScrub.bubbleOffsetX(visualIndex: 2, cellWidth: 60, count: 5), 0)
    }
}

/// Hide-on-scroll for the Home feed (Andrei, 2026-12-15): sustained
/// direction only, hysteresis both ways, never stranded.
final class FeedChromeHidePolicyTests: XCTestCase {
    private func run(_ offsets: [CGFloat], keepVisible: Bool = false) -> FeedChromeHidePolicy.State {
        offsets.reduce(FeedChromeHidePolicy.State()) {
            FeedChromeHidePolicy.next($0, offset: $1, keepVisible: keepVisible)
        }
    }

    func testRestoredDeepFeedStartsVisible() {
        XCTAssertFalse(run([1_200]).hidden, "The first sample only seeds")
    }

    func testHidesOnlyAfterSustainedDownwardTravel() {
        XCTAssertFalse(run([0, 60, 120]).hidden, "Not yet past the minimum offset")
        XCTAssertTrue(run([0, 60, 120, 180]).hidden)
        XCTAssertFalse(run([500, 540]).hidden, "40 pt is not 64 pt of travel")
        XCTAssertFalse(run([500, 550, 520, 560]).hidden,
                       "Reversing resets the travel, so jitter never hides the bar")
    }

    func testReturnsOnScrollUpOrAtTheTop() {
        let hidden = run([0, 100, 200])
        XCTAssertTrue(hidden.hidden)
        var state = hidden
        state = FeedChromeHidePolicy.next(state, offset: 180, keepVisible: false)
        XCTAssertTrue(state.hidden, "20 pt back up is inside the hysteresis")
        state = FeedChromeHidePolicy.next(state, offset: 160, keepVisible: false)
        XCTAssertFalse(state.hidden, "36 pt back up returns the bar")
        XCTAssertFalse(FeedChromeHidePolicy.next(hidden, offset: 10, keepVisible: false).hidden,
                       "The top always shows the bar")
    }

    func testVoiceOverKeepsItVisible() {
        XCTAssertFalse(run([0, 200, 600, 1_200], keepVisible: true).hidden)
    }

    // The 2026-12-16 bounce: bounds are part of every sample.

    private func run(_ samples: [(CGFloat, CGFloat)]) -> FeedChromeHidePolicy.State {
        samples.reduce(FeedChromeHidePolicy.State()) {
            FeedChromeHidePolicy.next($0, offset: $1.0, maximumOffset: $1.1,
                                      keepVisible: false)
        }
    }

    func testBounceAtTheFeedEndIsNotTravel() {
        // Visible at the end, then repeated rubber-band overscroll and
        // spring back: the old unbounded policy hid on the overscroll
        // and returned on the spring, once per bounce.
        var state = run([(1_000, 1_000)])
        XCTAssertFalse(state.hidden)
        for _ in 0..<5 {
            state = FeedChromeHidePolicy.next(state, offset: 1_120, maximumOffset: 1_000,
                                              keepVisible: false)
            XCTAssertFalse(state.hidden, "Overscroll clamps to the end")
            state = FeedChromeHidePolicy.next(state, offset: 1_000, maximumOffset: 1_000,
                                              keepVisible: false)
            XCTAssertFalse(state.hidden, "The spring back is not a scroll up either")
        }
        // Hidden at the end stays hidden through the same bounce.
        var hidden = run([(0, 1_000), (200, 1_000), (1_000, 1_000)])
        XCTAssertTrue(hidden.hidden)
        for _ in 0..<5 {
            hidden = FeedChromeHidePolicy.next(hidden, offset: 1_140, maximumOffset: 1_000,
                                               keepVisible: false)
            hidden = FeedChromeHidePolicy.next(hidden, offset: 1_000, maximumOffset: 1_000,
                                               keepVisible: false)
            XCTAssertTrue(hidden.hidden, "No flicker at the end, either way")
        }
        // A real scroll up from the end still returns it.
        XCTAssertFalse(FeedChromeHidePolicy.next(hidden, offset: 950, maximumOffset: 1_000,
                                                 keepVisible: false).hidden)
        // Bounce past the top is the top.
        XCTAssertFalse(run([(0, 1_000), (300, 1_000), (-80, 1_000)]).hidden)
    }

    func testSlowScrollAndDirectionChangesKeepTheirHysteresis() {
        // 4 pt samples, the quantisation Home sends: sustained slow
        // travel hides exactly once, at the same distance as a flick.
        var state = run([(400, 4_000)])
        for offset in stride(from: 404, through: 460, by: 4) {
            state = FeedChromeHidePolicy.next(state, offset: CGFloat(offset),
                                              maximumOffset: 4_000, keepVisible: false)
            XCTAssertFalse(state.hidden, "Under 64 pt at \(offset)")
        }
        state = FeedChromeHidePolicy.next(state, offset: 464, maximumOffset: 4_000,
                                          keepVisible: false)
        XCTAssertTrue(state.hidden, "64 pt of sustained travel, however slow")
        // Small direction changes around a point never accumulate.
        var jitter = run([(500, 4_000)])
        for _ in 0..<20 {
            jitter = FeedChromeHidePolicy.next(jitter, offset: 540, maximumOffset: 4_000,
                                               keepVisible: false)
            jitter = FeedChromeHidePolicy.next(jitter, offset: 500, maximumOffset: 4_000,
                                               keepVisible: false)
            XCTAssertFalse(jitter.hidden)
        }
    }

    func testContentHeightChangesReSeedAndShortFeedsNeverHide() {
        // Growth below a person mid-feed is not their movement, but
        // it is not a reason to forget it either: a lazy feed
        // measures rows as it goes.
        var state = run([(400, 1_000), (450, 1_000)])
        state = FeedChromeHidePolicy.next(state, offset: 470, maximumOffset: 2_000,
                                          keepVisible: false)
        XCTAssertTrue(state.hidden, "70 pt of real travel, page or no page")
        // A page landing at the end the person is standing on only
        // re-seeds: the bounce before it and the new room after it
        // cannot combine into a flip.
        var atEnd = run([(1_000, 1_000)])
        atEnd = FeedChromeHidePolicy.next(atEnd, offset: 1_080, maximumOffset: 2_000,
                                          keepVisible: false)
        XCTAssertFalse(atEnd.hidden)
        XCTAssertEqual(atEnd.travel, 0, "The feed moved, not the person")
        atEnd = FeedChromeHidePolicy.next(atEnd, offset: 1_120, maximumOffset: 2_000,
                                          keepVisible: false)
        XCTAssertFalse(atEnd.hidden, "40 pt since the change is not a hide")
        // Shrinking under a hidden bar keeps the verdict, unless the
        // feed is now short or the person is back at its top.
        let hidden = run([(0, 2_000), (300, 2_000)])
        XCTAssertTrue(FeedChromeHidePolicy.next(hidden, offset: 300, maximumOffset: 1_500,
                                                keepVisible: false).hidden)
        XCTAssertFalse(FeedChromeHidePolicy.next(hidden, offset: 180, maximumOffset: 180,
                                                 keepVisible: false).hidden,
                       "A feed too short to hide over shows the bar")
        XCTAssertFalse(run([(0, 200), (200, 200), (320, 200)]).hidden,
                       "Short content and its bounce never hide anything")
        XCTAssertEqual(FeedChromeHidePolicy.maximumOffset(
            contentHeight: 2_000, containerHeight: 800, topInset: 100, bottomInset: 120),
            1_420)
        XCTAssertEqual(FeedChromeHidePolicy.maximumOffset(
            contentHeight: 300, containerHeight: 800, topInset: 100, bottomInset: 120),
            0, "Content that fits has nowhere to scroll")
    }
}

/// Home feed picker sizing and tabs-away threshold (2026-12-15 liquid
/// QA): the panel fits its real rows, and the pill never shares a band
/// with visible tabs.
final class HomeFeedPickerSizingTests: XCTestCase {
    func testPanelFitsShortListWithoutDeadSpace() {
        // 4 feeds, no filters: header 48 + 6 rows x 50 + 1 section 36 + 16.
        XCTAssertEqual(
            HomeFeedPickerSizing.panelHeight(feedRows: 4, filterRows: 0, rowHeight: 50,
                                             availableHeight: 800, accessibilitySize: false),
            400)
    }

    func testPanelCountsFilterSectionOnlyWithFilters() {
        // Both sides stay under the 560 pt hard cap (300 and 486), so the
        // difference is exactly the filter rows plus their section heading.
        let without = HomeFeedPickerSizing.panelHeight(feedRows: 2, filterRows: 0, rowHeight: 50,
                                                       availableHeight: 2_000, accessibilitySize: false)
        let with = HomeFeedPickerSizing.panelHeight(feedRows: 2, filterRows: 3, rowHeight: 50,
                                                    availableHeight: 2_000, accessibilitySize: false)
        XCTAssertEqual(with - without, 3 * 50 + HomeFeedPickerSizing.sectionHeight)
        // A fuller panel estimates 736 and must stop at the hard cap instead.
        XCTAssertEqual(
            HomeFeedPickerSizing.panelHeight(feedRows: 4, filterRows: 6, rowHeight: 50,
                                             availableHeight: 2_000, accessibilitySize: false),
            560)
    }

    func testPanelCapsAndGrowsAtAccessibilitySizes() {
        XCTAssertEqual(
            HomeFeedPickerSizing.panelHeight(feedRows: 40, filterRows: 6, rowHeight: 50,
                                             availableHeight: 800, accessibilitySize: false),
            528, "66 per cent of the available height")
        XCTAssertEqual(
            HomeFeedPickerSizing.panelHeight(feedRows: 40, filterRows: 6, rowHeight: 50,
                                             availableHeight: 800, accessibilitySize: true),
            560, "Accessibility sizes get more, still under the hard cap")
    }

    func testTabsAwayHasNoDuplicateBand() {
        XCTAssertFalse(HomeFeedPickerSizing.tabsAway(offset: 48, tabsHeight: 48, wasAway: false))
        XCTAssertFalse(HomeFeedPickerSizing.tabsAway(offset: 56, tabsHeight: 48, wasAway: false))
        XCTAssertTrue(HomeFeedPickerSizing.tabsAway(offset: 57, tabsHeight: 48, wasAway: false))
        XCTAssertFalse(HomeFeedPickerSizing.tabsAway(offset: 48, tabsHeight: 48, wasAway: true),
                       "Any of the row returning removes the pill")
        XCTAssertTrue(HomeFeedPickerSizing.tabsAway(offset: 52, tabsHeight: 48, wasAway: true),
                      "Hysteresis stays below the row, so it cannot flicker")
    }
}

/// Guard for the 2026-12-15 Moliboo World candidate fix: on the
/// #822 phone build the World never rendered a frame before the
/// app exited, and no crash log was available, so this does not
/// claim a proven cause. It only keeps the erased boundaries --
/// the same shape that fixed the proven Creation stack overflow
/// that day -- from being tidied away. The real proof is the
/// World opening on a phone.
final class MolibooWorldStackGuardTests: XCTestCase {
    func testWorldPiecesStayTypeErased() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Modula/Features/MolibooWorld/MolibooWorldView.swift"))
        for piece in ["worldBase", "worldPresented", "worldTasks", "header",
                      "stageWindow", "navBar",
                      "heroDashboardCard", "atHomeCard", "composer",
                      "modeEdgeReel", "careSections", "switcher",
                      // The Slice 1 shell pieces (tab shell, one
                      // chrome, in-shell panels) are erased too.
                      "tabStage", "shellChrome", "homeTab", "roomTab",
                      "studioTab", "inventoryTab", "shellPanels"] {
            XCTAssertTrue(source.contains("var \(piece): AnyView"),
                          "\(piece) must stay type-erased")
        }
        XCTAssertTrue(source.contains("func destination(_ r: Route) -> AnyView"))
        // sectionSheet is gone on purpose (Overhaul Slice 1):
        // Stickers is a panel of the shell, not a sheet, so there
        // is no erased sheet piece left to guard.
        // homeSceneBleed is gone on purpose (Home stage rewrite
        // R1, 2026-12-19): the bleed piece was deleted and the
        // stage now renders through stageWindow (guarded above),
        // so there is no erased bleed piece left to guard.
    }
}
