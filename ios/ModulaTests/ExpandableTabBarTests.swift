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

    func testPresetsNeverStrandTheDock() {
        for preset in TabBarPreset.allCases {
            XCTAssertTrue(preset.tabs.contains(.accessories),
                          "\(preset.title) keeps the Modules Dock's visible door")
            XCTAssertEqual(AppTab.sanitizedBar(preset.tabs), preset.tabs)
        }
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
        for state in [ExpandableBarState.resting, .panel, .menu, .suppressed] {
            XCTAssertTrue(state.showsAccessoryCapsule, "\(state) keeps the capsule")
        }
    }

    // MARK: Find 411 -- shrink on scroll, long-press scrub

    func testBarShrinksOnlyOverTheScrollingHomeFeedAtRest() {
        func shrunk(scrolling: Bool = true, home: Bool = true,
                    state: ExpandableBarState = .resting, reduceMotion: Bool = false,
                    voiceOver: Bool = false, accessibility: Bool = false,
                    scrubbing: Bool = false) -> Bool {
            TabBarShrinkScrub.isShrunk(isScrolling: scrolling, isHome: home, state: state,
                                       reduceMotion: reduceMotion, voiceOver: voiceOver,
                                       accessibilitySize: accessibility, scrubbing: scrubbing)
        }
        XCTAssertTrue(shrunk())
        XCTAssertFalse(shrunk(scrolling: false), "At rest the bar is its full self")
        XCTAssertFalse(shrunk(home: false),
                       "Home's feed is the only scroll signal; no other tab guesses")
        for state in [ExpandableBarState.accessories, .spaces, .panel, .menu, .suppressed] {
            XCTAssertFalse(shrunk(state: state), "An open expansion never shrinks under the hand")
        }
        XCTAssertFalse(shrunk(reduceMotion: true), "Reduce Motion chrome stays put")
        XCTAssertFalse(shrunk(voiceOver: true), "Chrome never moves under VoiceOver")
        XCTAssertFalse(shrunk(accessibility: true), "Text that asked to be large stays large")
        XCTAssertFalse(shrunk(scrubbing: true), "A scrub gets full height back")
    }

    func testShrunkBarNeverHidesAndNeverDropsBelowATarget() {
        for size in [DynamicTypeSize.large, .xLarge, .xxLarge, .xxxLarge] {
            let resting = ShellTabBarMetrics.barHeight(for: size)
            let shrunk = TabBarShrinkScrub.shrunkHeight(resting: resting)
            XCTAssertEqual(shrunk, resting - 8, "Plainly smaller at \(size)")
            XCTAssertGreaterThanOrEqual(shrunk, ModulaLayout.minimumTouch + 8)
        }
        XCTAssertEqual(TabBarShrinkScrub.shrunkHeight(resting: 60), 52)
        XCTAssertGreaterThanOrEqual(TabBarShrinkScrub.shrunkHeight(resting: 30),
                                    ModulaLayout.minimumTouch,
                                    "Even a broken metric cannot hide the chrome")
    }

    func testScrubArbitrationKeepsHomesDoorAndOpenPanels() {
        XCTAssertFalse(TabBarShrinkScrub.canBeginScrub(start: .home, showsAccessory: true,
                                                       state: .resting),
                       "Home's long-press is the learned tools door")
        XCTAssertTrue(TabBarShrinkScrub.canBeginScrub(start: .home, showsAccessory: false,
                                                      state: .resting),
                      "No door, no reservation")
        XCTAssertTrue(TabBarShrinkScrub.canBeginScrub(start: .discover, showsAccessory: true,
                                                      state: .resting))
        for state in [ExpandableBarState.accessories, .spaces, .panel, .menu, .suppressed] {
            XCTAssertFalse(TabBarShrinkScrub.canBeginScrub(start: .discover,
                                                           showsAccessory: true, state: state),
                           "Open panels keep plain taps")
        }
        XCTAssertTrue(TabBarShrinkScrub.yieldsToModulesLift(
            translation: CGSize(width: 4, height: -40)), "Up belongs to the Modules lift")
        XCTAssertFalse(TabBarShrinkScrub.yieldsToModulesLift(
            translation: CGSize(width: 90, height: -40)), "A sideways scrub stays a scrub")
        XCTAssertTrue(TabBarShrinkScrub.yieldsToModulesLift(
            translation: CGSize(width: 0, height: -20)),
            "The 16-to-28 window belongs to the lift, Reduce Motion included")
        XCTAssertTrue(TabBarShrinkScrub.yieldsToModulesLift(
            translation: CGSize(width: 4, height: -20)))
        XCTAssertFalse(TabBarShrinkScrub.yieldsToModulesLift(
            translation: CGSize(width: 90, height: -20)),
            "A sideways scrub with upward drift stays a scrub")
        XCTAssertFalse(TabBarShrinkScrub.yieldsToModulesLift(
            translation: CGSize(width: 0, height: -5)))
    }

    func testScrubMapsTheFingerInBothDirectionsAndClamps() {
        XCTAssertEqual(TabBarShrinkScrub.index(atX: 0, cellWidth: 60, count: 5,
                                               rightToLeft: false), 0)
        XCTAssertEqual(TabBarShrinkScrub.index(atX: 130, cellWidth: 60, count: 5,
                                               rightToLeft: false), 2)
        XCTAssertEqual(TabBarShrinkScrub.index(atX: 9_999, cellWidth: 60, count: 5,
                                               rightToLeft: false), 4,
                       "Past the end keeps the end tab")
        XCTAssertEqual(TabBarShrinkScrub.index(atX: -9_999, cellWidth: 60, count: 5,
                                               rightToLeft: false), 0)
        XCTAssertEqual(TabBarShrinkScrub.index(atX: 0, cellWidth: 60, count: 5,
                                               rightToLeft: true), 4,
                       "Right-to-left mirrors the drawn order")
        XCTAssertEqual(TabBarShrinkScrub.index(atX: 299, cellWidth: 60, count: 5,
                                               rightToLeft: true), 0)
        XCTAssertNil(TabBarShrinkScrub.index(atX: 10, cellWidth: 0, count: 5,
                                             rightToLeft: false))
        XCTAssertNil(TabBarShrinkScrub.index(atX: 10, cellWidth: 60, count: 0,
                                             rightToLeft: false))
        XCTAssertEqual(TabBarShrinkScrub.visualIndex(logical: 0, count: 5, rightToLeft: true), 4)
        XCTAssertEqual(TabBarShrinkScrub.visualIndex(logical: 2, count: 5, rightToLeft: false), 2)
    }

    func testScrubMagnifiesTheFingerOnlyAndNeverReselects() {
        XCTAssertEqual(TabBarShrinkScrub.magnification(distance: 0, reduceMotion: false), 1.16)
        XCTAssertEqual(TabBarShrinkScrub.magnification(distance: -1, reduceMotion: false), 1.06)
        XCTAssertEqual(TabBarShrinkScrub.magnification(distance: 3, reduceMotion: false), 1)
        XCTAssertEqual(TabBarShrinkScrub.magnification(distance: nil, reduceMotion: false), 1)
        XCTAssertEqual(TabBarShrinkScrub.magnification(distance: 0, reduceMotion: true), 1,
                       "Reduce Motion keeps the pill and the name, not the growth")
        XCTAssertFalse(TabBarShrinkScrub.activates(scrubbed: .home, selected: .home),
                       "Releasing where you already are pops nothing")
        XCTAssertTrue(TabBarShrinkScrub.activates(scrubbed: .home, selected: .discover),
                      "A scrub may land on Home")
        XCTAssertTrue(TabBarShrinkScrub.activates(scrubbed: .accessories, selected: .home),
                      "Accessories keeps its tap meaning, the Dock")
        XCTAssertTrue(TabBarShrinkScrub.isInScrubBand(y: 30, height: 60))
        XCTAssertFalse(TabBarShrinkScrub.isInScrubBand(y: 200, height: 60),
                       "Sliding well off the bar is the escape")
        let end = TabBarShrinkScrub.bubbleOffsetX(visualIndex: 4, cellWidth: 60, count: 5)
        XCTAssertLessThanOrEqual(end, 150 - 40, "An end tab's name stays over the capsule")
        XCTAssertEqual(TabBarShrinkScrub.bubbleOffsetX(visualIndex: 2, cellWidth: 60, count: 5), 0)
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
                      "stageArea", "homeSceneBleed", "navBar",
                      "heroDashboardCard", "atHomeCard", "composer",
                      "modeEdgeReel", "careSections", "switcher"] {
            XCTAssertTrue(source.contains("var \(piece): AnyView"),
                          "\(piece) must stay type-erased")
        }
        XCTAssertTrue(source.contains("func destination(_ r: Route) -> AnyView"))
        XCTAssertTrue(source.contains("func sectionSheet(_ s: Section) -> AnyView"))
    }
}
