import XCTest
@testable import Modula

@MainActor
final class SpatialNavigationTests: XCTestCase {
    // MARK: One primary sheet

    func testStartsAtHomeWithNothingOpen() {
        let spatial = SpatialNavigationCoordinator()
        XCTAssertTrue(spatial.isHome)
        XCTAssertNil(spatial.activeSheet)
        XCTAssertEqual(spatial.dockState, .collapsed)
    }

    func testOpeningProfileWhileDockIsOpenClosesTheDock() {
        let spatial = SpatialNavigationCoordinator()
        spatial.openDock()
        XCTAssertTrue(spatial.isDockOpen)
        spatial.openProfile(.me)
        XCTAssertTrue(spatial.isProfileOpen)
        XCTAssertFalse(spatial.isDockOpen)
        XCTAssertEqual(spatial.dockState, .collapsed)
        XCTAssertTrue(spatial.lastTransition.replaced)
        XCTAssertEqual(spatial.lastTransition.from, .dock(.open))
    }

    func testSidebarAndProfileNeverCoexist() {
        let spatial = SpatialNavigationCoordinator()
        spatial.openSidebar()
        spatial.openProfile(SpatialProfileTarget(userID: "sophia"))
        XCTAssertFalse(spatial.isSidebarOpen)
        XCTAssertEqual(spatial.profileTarget?.userID, "sophia")
        spatial.openSidebar()
        XCTAssertTrue(spatial.isSidebarOpen)
        XCTAssertFalse(spatial.isProfileOpen)
    }

    func testCloseKindOnlyClosesThatLayer() {
        let spatial = SpatialNavigationCoordinator()
        spatial.openProfile(.me)
        spatial.close(.sidebar)
        XCTAssertTrue(spatial.isProfileOpen, "A stale sidebar close must not close the profile")
        spatial.close(.profile)
        XCTAssertTrue(spatial.isHome)
    }

    func testToggleSidebar() {
        let spatial = SpatialNavigationCoordinator()
        spatial.toggleSidebar()
        XCTAssertTrue(spatial.isSidebarOpen)
        spatial.toggleSidebar()
        XCTAssertTrue(spatial.isHome)
    }

    // MARK: Dock

    func testDockOpensFullBodyAndCollapses() {
        let spatial = SpatialNavigationCoordinator()
        spatial.openDock()
        XCTAssertEqual(spatial.dockState, .open)
        XCTAssertTrue(spatial.isDockOpen)
        spatial.openDock()
        XCTAssertEqual(spatial.dockState, .open, "Opening an open dock is a no-op — there is no higher state")
        spatial.setDock(.collapsed)
        XCTAssertEqual(spatial.dockState, .collapsed)
        XCTAssertTrue(spatial.isHome, "Collapsing the dock dismisses it")
    }

    func testSettingDockCollapsedDoesNotCloseOtherSheets() {
        let spatial = SpatialNavigationCoordinator()
        spatial.openSidebar()
        spatial.setDock(.collapsed)
        XCTAssertTrue(spatial.isSidebarOpen)
        spatial.open(.dock(.collapsed))
        XCTAssertTrue(spatial.isHome, "Opening a collapsed dock is a close")
    }

    func testDockDragProgressClampsToTheContainer() {
        let c: CGFloat = 800
        XCTAssertEqual(SpatialNavigationCoordinator.dockDragProgress(translation: 0, container: c), 0)
        XCTAssertEqual(SpatialNavigationCoordinator.dockDragProgress(translation: -400, container: c), 0.5)
        XCTAssertEqual(SpatialNavigationCoordinator.dockDragProgress(translation: -1200, container: c), 1)
        XCTAssertEqual(SpatialNavigationCoordinator.dockDragProgress(translation: 50, container: c), 0)
        XCTAssertEqual(SpatialNavigationCoordinator.dockDragProgress(translation: -400, container: 0), 0)
    }

    // MARK: Full-body geometry

    func testDockPanelGeometryIsFullBody() {
        // The frosted backdrop is the whole screen at EVERY progress:
        // nothing arrives, so there is no leading edge, inset, corner or
        // detent to read as a sheet (Andrei, 2026-12-11).
        for progress in [CGFloat(0), 0.25, 0.5, 1] {
            XCTAssertEqual(SpatialDockGeometry.panelRect(containerWidth: 402, containerHeight: 852,
                                                         progress: progress),
                           CGRect(x: 0, y: 0, width: 402, height: 852))
        }
    }

    // MARK: Identity, the same panel from the right

    func testIdentityIsTheSharedPanelFromTheTrailingEdge() {
        // Andrei, 2026-12-13: identity slid in opaque over a sharp Home
        // while the sidebar, Modules and Search frosted the app in place.
        // Trailing is the sidebar's exact mirror in the one shared math,
        // never a second motion and never the sidebar's direction.
        XCTAssertTrue(FullBodyPanelEdge.trailing.isHorizontal)
        XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: 1, edge: .trailing), 0)
        XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: 0, edge: .trailing), 64)
        XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: 0.5, edge: .trailing), 32)
        for progress in [CGFloat(0), 0.25, 0.5, 0.8, 1, 1.03] {
            XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: progress, edge: .trailing),
                           -FullBodyPanelMath.contentOffset(progress: progress, edge: .leading),
                           accuracy: 0.001, "Trailing mirrors leading at \(progress)")
        }
        // Dragged right 200 of 800 is a quarter out; dragged left past
        // settled only rubber-bands.
        XCTAssertEqual(FullBodyPanelMath.dismissProgress(translation: 200, distance: 800, edge: .trailing), 0.75)
        XCTAssertGreaterThan(FullBodyPanelMath.dismissProgress(translation: -120, distance: 800, edge: .trailing), 1)
        for translation in [CGFloat(-120), 0, 80, 200, 800, 1200] {
            XCTAssertEqual(FullBodyPanelMath.dismissProgress(translation: translation, distance: 800, edge: .trailing),
                           FullBodyPanelMath.dismissProgress(translation: -translation, distance: 800, edge: .leading),
                           accuracy: 0.001, "Dismiss mirrors at \(translation)")
        }
        // A rightward flick closes from almost settled, a leftward summon
        // flick opens from almost nothing.
        XCTAssertFalse(FullBodyPanelMath.settlesOpen(progress: 0.95, velocity: 900, edge: .trailing, startingOpen: true))
        XCTAssertTrue(FullBodyPanelMath.settlesOpen(progress: 0.05, velocity: -900, edge: .trailing, startingOpen: false))
        XCTAssertEqual(FullBodyPanelMath.progressVelocity(velocity: 800, distance: 800, edge: .trailing), -1)
        XCTAssertEqual(FullBodyPanelMath.progressVelocity(velocity: -800, distance: 800, edge: .trailing), 1)
        // The frost is the shared progress itself, in both directions:
        // half-dragged in and half-dragged back out are the same half.
        XCTAssertEqual(FullBodyPanelMath.backdropOpacity(progress: 0.5), 0.5)
        XCTAssertEqual(FullBodyPanelMath.backdropOpacity(
            progress: FullBodyPanelMath.dismissProgress(translation: 400, distance: 800, edge: .trailing)), 0.5)
    }

    func testIdentitySummonTracksAndCancelsUnderTheFinger() {
        // Anchored at the gesture's 8 pt minimum, leftward for identity
        // and rightward for the sidebar, the same progress either way.
        XCTAssertEqual(FullBodyPanelMath.summonProgress(translation: -108, distance: 200, edge: .trailing), 0.5)
        XCTAssertEqual(FullBodyPanelMath.summonProgress(translation: 108, distance: 200, edge: .leading), 0.5)
        XCTAssertEqual(FullBodyPanelMath.summonProgress(translation: -8, distance: 200, edge: .trailing), 0)
        XCTAssertEqual(FullBodyPanelMath.summonProgress(translation: -900, distance: 200, edge: .trailing), 1)
        // Dragged back to the edge, or the wrong way entirely, is
        // honestly closed -- the summon cancels instead of parking.
        XCTAssertEqual(FullBodyPanelMath.summonProgress(translation: 0, distance: 200, edge: .trailing), 0)
        XCTAssertEqual(FullBodyPanelMath.summonProgress(translation: 120, distance: 200, edge: .trailing), 0)
        XCTAssertEqual(FullBodyPanelMath.summonProgress(translation: -120, distance: 0, edge: .trailing), 0)
        // Let go gently short of the rule falls closed; a settled panel
        // dragged a little out and let go gently comes back open.
        XCTAssertFalse(FullBodyPanelMath.settlesOpen(progress: 0.15, velocity: 0, edge: .trailing, startingOpen: false))
        XCTAssertTrue(FullBodyPanelMath.settlesOpen(progress: 0.3, velocity: 0, edge: .trailing, startingOpen: false))
        XCTAssertTrue(FullBodyPanelMath.settlesOpen(progress: 0.8, velocity: 0, edge: .trailing, startingOpen: true))
        XCTAssertFalse(FullBodyPanelMath.settlesOpen(progress: 0.7, velocity: 0, edge: .trailing, startingOpen: true))
    }

    // MARK: Gesture arbitration

    func testInnerGalleriesWinOverSheetGestures() {
        let spatial = SpatialNavigationCoordinator()
        spatial.setExclusion("gallery", frame: CGRect(x: 0, y: 300, width: 400, height: 120))
        XCTAssertTrue(spatial.isExcluded(CGPoint(x: 390, y: 350)))
        XCTAssertFalse(spatial.canBegin(from: .trailingEdge, at: CGPoint(x: 390, y: 350), isAtStackRoot: true, systemSheetPresented: false, enabled: true))
        XCTAssertTrue(spatial.canBegin(from: .trailingEdge, at: CGPoint(x: 390, y: 600), isAtStackRoot: true, systemSheetPresented: false, enabled: true))
        spatial.setExclusion("gallery", frame: nil)
        XCTAssertFalse(spatial.isExcluded(CGPoint(x: 390, y: 350)))
    }

    func testEdgeGesturesYieldToBackSystemSheetsAndOpenLayers() {
        let spatial = SpatialNavigationCoordinator()
        let point = CGPoint(x: 5, y: 400)
        XCTAssertFalse(spatial.canBegin(from: .leadingEdge, at: point, isAtStackRoot: false, systemSheetPresented: false, enabled: true),
                       "On a pushed screen the leading edge is the system Back gesture")
        XCTAssertFalse(spatial.canBegin(from: .trailingEdge, at: point, isAtStackRoot: true, systemSheetPresented: true, enabled: true))
        XCTAssertFalse(spatial.canBegin(from: .trailingEdge, at: point, isAtStackRoot: true, systemSheetPresented: false, enabled: false))
        spatial.openSidebar()
        XCTAssertFalse(spatial.canBegin(from: .trailingEdge, at: point, isAtStackRoot: true, systemSheetPresented: false, enabled: true))
        spatial.close()
        spatial.openDock()
        XCTAssertTrue(spatial.canBegin(from: .bottomBar, at: point, isAtStackRoot: true, systemSheetPresented: false, enabled: true))
    }

    // MARK: Profile sheet stack

    func testProfileSheetHasItsOwnBackStack() {
        let spatial = SpatialNavigationCoordinator()
        spatial.openProfile(.me)
        spatial.pushInSheet(.me(.overview)) // same as the root: ignored
        XCTAssertTrue(spatial.sheetPath.isEmpty)
        spatial.pushInSheet(.post("p1", .root))
        spatial.pushInSheet(.post("p1", .root)) // deduped
        XCTAssertEqual(spatial.sheetPath, [.post("p1", .root)])
        spatial.back()
        XCTAssertTrue(spatial.sheetPath.isEmpty)
        XCTAssertTrue(spatial.isProfileOpen)
        spatial.back()
        XCTAssertTrue(spatial.isHome)
    }

    func testClosingTheSheetClearsItsStack() {
        let spatial = SpatialNavigationCoordinator()
        spatial.openProfile(.me)
        spatial.pushInSheet(.saved(.root))
        spatial.close()
        XCTAssertTrue(spatial.sheetPath.isEmpty)
        spatial.pushInSheet(.saved(.root))
        XCTAssertTrue(spatial.sheetPath.isEmpty, "No pushes into a closed sheet")
    }

    // MARK: NavigationCoordinator integration

    func testProfileRoutesOpenTheSheetInsteadOfSwappingTabs() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = true
        navigation.select(.discover)
        navigation.open(.me(.overview))
        XCTAssertEqual(navigation.selectedTab, .discover)
        XCTAssertEqual(navigation.spatial.profileTarget, .me)
        XCTAssertTrue(navigation.isAtTabRoot)
    }

    func testProfileTabOpensSheet() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = true
        navigation.select(.home)
        navigation.select(.profile)
        XCTAssertEqual(navigation.selectedTab, .home)
        XCTAssertTrue(navigation.spatial.isProfileOpen)
        navigation.select(.activity)
        XCTAssertEqual(navigation.selectedTab, .activity)
        XCTAssertTrue(navigation.spatial.isHome, "Tapping a tab closes the open layer")
    }

    func testRoutesFromInsideTheSheetStayInsideIt() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = true
        navigation.open(.profile("sophia", .overview))
        navigation.push(.post("p1", .root))
        navigation.open(.profile("andrei.modula", .overview))
        XCTAssertEqual(navigation.spatial.sheetPath, [.post("p1", .root), .profile("andrei.modula", .overview)])
        XCTAssertTrue(navigation.path(for: navigation.selectedTab).isEmpty, "The tab stack underneath is untouched")
        navigation.close()
        XCTAssertEqual(navigation.spatial.sheetPath, [.post("p1", .root)])
    }

    func testFullScreenDestinationsCloseTheSheetFirst() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = true
        navigation.select(.home)
        navigation.open(.me(.overview))
        navigation.open(.module("digital.modula.vault-notes", localPath: nil))
        XCTAssertTrue(navigation.spatial.isHome)
        XCTAssertFalse(navigation.path(for: navigation.selectedTab).isEmpty)
    }

    func testEditProfileStaysAPushedTask() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = true
        navigation.select(.home)
        navigation.open(.me(.edit))
        XCTAssertFalse(navigation.spatial.isProfileOpen)
        XCTAssertEqual(navigation.currentRoute, .me(.edit))
    }

    func testSidebarFlagIsBackedBySpatialCoordinator() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = true
        navigation.presentSidebar()
        XCTAssertTrue(navigation.sidebarPresented)
        navigation.open(.me(.overview))
        XCTAssertFalse(navigation.sidebarPresented, "Opening the profile closes the sidebar")
        XCTAssertTrue(navigation.spatial.isProfileOpen)
        navigation.sidebarPresented = true
        XCTAssertFalse(navigation.spatial.isProfileOpen)
        navigation.dismissSidebar()
        XCTAssertTrue(navigation.spatial.isHome)
    }

    func testDisabledKeepsClassicRouting() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = false
        navigation.open(.me(.overview))
        // Profile is no longer a bottom-bar tab: classic routing pushes it on the current tab.
        XCTAssertEqual(navigation.selectedTab, .home)
        XCTAssertEqual(navigation.path(for: .home).last, .me(.overview))
        XCTAssertFalse(navigation.spatial.isProfileOpen)
    }

    func testDeepLinkToProfileOpensSheet() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = true
        navigation.select(.home)
        if let route = RouteParser.parse("/me") {
            navigation.open(route)
            XCTAssertTrue(navigation.spatial.isProfileOpen)
            XCTAssertEqual(navigation.selectedTab, .home)
        }
    }
}

@MainActor
final class SpatialRecentsTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "SpatialRecentsTests")
        defaults.removePersistentDomain(forName: "SpatialRecentsTests")
    }

    func testRecordsNamedDestinationsNewestFirstWithoutDuplicates() {
        SpatialRecents.note(.saved(.root), defaults: defaults)
        SpatialRecents.note(.settings(.appearance(.root)), defaults: defaults)
        SpatialRecents.note(.saved(.root), defaults: defaults)
        XCTAssertEqual(SpatialRecents.load(defaults: defaults).first, .saved(.root))
        XCTAssertEqual(SpatialRecents.load(defaults: defaults).count, 2)
    }

    func testIgnoresUnnamedOrTransientRoutes() {
        SpatialRecents.note(.post("p1", .root), defaults: defaults)
        SpatialRecents.note(.auth(.login), defaults: defaults)
        SpatialRecents.note(.home("following"), defaults: defaults)
        XCTAssertTrue(SpatialRecents.load(defaults: defaults).isEmpty)
    }

    func testKeepsModulesForTheRecentModulesSection() {
        SpatialRecents.note(.module("digital.modula.vault-notes", localPath: nil), defaults: defaults)
        XCTAssertEqual(SpatialRecents.load(defaults: defaults), [.module("digital.modula.vault-notes", localPath: nil)])
    }

    func testIsCapped() {
        let routes: [AppRoute] = [.saved(.root), .drafts(.root), .collections(.root), .messages(.inbox), .settings(.root),
                                  .settings(.moliboo), .settings(.privacy(.root)), .developer(.studio), .productHub(.featured),
                                  .settings(.notifications(.root))]
        routes.forEach { SpatialRecents.note($0, defaults: defaults) }
        XCTAssertEqual(defaults.stringArray(forKey: SpatialRecents.key)?.count, SpatialRecents.limit)
        XCTAssertLessThanOrEqual(SpatialRecents.load(defaults: defaults).count, SpatialRecents.limit)
    }
}

@MainActor
final class SpatialDockTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "SpatialDockTests")
        defaults.removePersistentDomain(forName: "SpatialDockTests")
    }

    func testPinsToggleAndKeepOrder() {
        SpatialDockPins.toggle("a", defaults: defaults)
        SpatialDockPins.toggle("b", defaults: defaults)
        SpatialDockPins.toggle("c", defaults: defaults)
        XCTAssertEqual(SpatialDockPins.load(defaults: defaults), ["a", "b", "c"])
        SpatialDockPins.toggle("b", defaults: defaults)
        XCTAssertEqual(SpatialDockPins.load(defaults: defaults), ["a", "c"])
        XCTAssertFalse(SpatialDockPins.isPinned("b", defaults: defaults))
    }

    func testArrangeMovesWithinBounds() {
        ["a", "b", "c"].forEach { SpatialDockPins.toggle($0, defaults: defaults) }
        SpatialDockPins.move("c", by: -1, defaults: defaults)
        XCTAssertEqual(SpatialDockPins.load(defaults: defaults), ["a", "c", "b"])
        SpatialDockPins.move("a", by: -1, defaults: defaults)
        XCTAssertEqual(SpatialDockPins.load(defaults: defaults), ["a", "c", "b"])
        SpatialDockPins.move("b", by: 5, defaults: defaults)
        XCTAssertEqual(SpatialDockPins.load(defaults: defaults), ["a", "c", "b"])
        SpatialDockPins.move("missing", by: 1, defaults: defaults)
        XCTAssertEqual(SpatialDockPins.load(defaults: defaults), ["a", "c", "b"])
    }

    func testSortOrders() {
        let modules = [
            module("m.zeta", name: "Zeta", publisher: "Acme"),
            module("m.alpha", name: "alpha", publisher: "Zed"),
            module("m.beta", name: "Beta", publisher: "Acme"),
        ]
        XCTAssertEqual(SpatialDockSort.name.sorted(modules, recents: []).map(\.id), ["m.alpha", "m.beta", "m.zeta"])
        XCTAssertEqual(SpatialDockSort.publisher.sorted(modules, recents: []).map(\.id), ["m.beta", "m.zeta", "m.alpha"])
        XCTAssertEqual(SpatialDockSort.recent.sorted(modules, recents: ["m.zeta", "m.beta"]).map(\.id), ["m.zeta", "m.beta", "m.alpha"])
    }

    func testEntryPointIsTheRegisteredModuleRoute() {
        let tile = module("digital.modula.vault-notes", name: "Vault Notes", publisher: "Modula")
        XCTAssertEqual(tile.entryPoint, .module("digital.modula.vault-notes", localPath: nil))
    }

    private func module(_ id: String, name: String, publisher: String) -> SpatialDockModule {
        SpatialDockModule(product: CatalogueProduct(
            moduleId: id, productKind: "module", name: name, description: "", publisherId: publisher.lowercased(),
            publisherName: publisher, latestVersion: "1.0.0", status: "published", installable: true,
            platforms: ["ios"], betaClassification: nil, installability: nil
        ), runnable: true)
    }
}

@MainActor
final class SpatialFeatureFlagTests: XCTestCase {
    func testDefaultsOnInEveryBuildAndFollowsTheSwitch() {
        // Andrei, 2026-12-12: the panel doctrine ships in Release too.
        // No DEBUG split here on purpose — this test must hold in both.
        let defaults = UserDefaults(suiteName: "SpatialFeatureFlagTests")!
        defaults.removePersistentDomain(forName: "SpatialFeatureFlagTests")
        XCTAssertTrue(SpatialNavigationFeature.defaultValue)
        XCTAssertTrue(SpatialNavigationFeature.enabled(defaults: defaults))
        defaults.set(false, forKey: SpatialNavigationFeature.enabledKey)
        XCTAssertFalse(SpatialNavigationFeature.enabled(defaults: defaults))
        defaults.set(true, forKey: SpatialNavigationFeature.enabledKey)
        XCTAssertTrue(SpatialNavigationFeature.enabled(defaults: defaults))
    }

    func testRoutingFollowsTheFlagAtCallTime() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = false
        navigation.select(.profile)
        // Profile isn't in the bar any more: with the flag off its screen opens on the current tab.
        XCTAssertEqual(navigation.selectedTab, .home)
        XCTAssertEqual(navigation.path(for: .home).last, AppTab.profile.defaultRoute)
        XCTAssertFalse(navigation.spatial.isProfileOpen)
        navigation.spatialEnabledOverride = true
        navigation.select(.home)
        navigation.select(.profile)
        XCTAssertEqual(navigation.selectedTab, .home)
        XCTAssertTrue(navigation.spatial.isProfileOpen)
    }
}

final class QuickTabNeighbourTests: XCTestCase {
    func testNeighboursFollowBarOrderWithoutWrapping() {
        XCTAssertEqual(ShellQuickTab.following.neighbour(1), .forYou)
        XCTAssertEqual(ShellQuickTab.discover.neighbour(-1), .forYou)
        XCTAssertNil(ShellQuickTab.following.neighbour(-1))
        XCTAssertNil(ShellQuickTab.modules.neighbour(1))
    }
}

final class HomeSectionLayoutTests: XCTestCase {
    func testDefaultShowsEverySectionInOrder() {
        // Every section is listed in order; the richer t240u sections ship hidden by default
        // (Board excepted) so upgrades don't reshuffle Home.
        XCTAssertEqual(HomeSectionLayout.decode(HomeSectionLayout.defaultRaw).map(\.section), HomeSection.allCases)
        XCTAssertEqual(
            HomeSectionLayout.visible(HomeSectionLayout.defaultRaw),
            HomeSection.allCases.filter(\.isDefaultVisible)
        )
        XCTAssertEqual(
            HomeSectionLayout.visible(HomeSectionLayout.defaultRaw),
            [.stories, .greeting, .quickActions, .composer, .modules, .today, .moliboo, .board]
        )
    }

    func testHiddenAndReorderedRoundTrip() {
        var entries = HomeSectionLayout.decode(HomeSectionLayout.defaultRaw)
        entries.move(fromOffsets: IndexSet(integer: 0), toOffset: entries.count)
        entries[0].visible = false
        let raw = HomeSectionLayout.encode(entries)
        XCTAssertEqual(HomeSectionLayout.decode(raw), entries)
        XCTAssertFalse(HomeSectionLayout.visible(raw).contains(entries[0].section))
        XCTAssertEqual(HomeSectionLayout.visible(raw).last, .stories)
    }

    func testUnknownAndDuplicateIdsAreDroppedAndNewSectionsAppended() {
        let entries = HomeSectionLayout.decode("modules,bogus,modules,-stories")
        XCTAssertEqual(entries.first?.section, .modules)
        XCTAssertEqual(entries.count, HomeSection.allCases.count)
        XCTAssertFalse(HomeSectionLayout.isVisible(.stories, in: "modules,bogus,modules,-stories"))
    }
}

final class HomeEditorPolicyTests: XCTestCase {
    func testCollapseProgressPinsOverscrollAndCapsAtFull() {
        XCTAssertEqual(HomeEditorPolicy.collapseProgress(offset: -40), 0)
        XCTAssertEqual(HomeEditorPolicy.collapseProgress(offset: 0), 0)
        XCTAssertEqual(HomeEditorPolicy.collapseProgress(offset: HomeEditorPolicy.collapseDistance / 2), 0.5, accuracy: 0.005)
        XCTAssertEqual(HomeEditorPolicy.collapseProgress(offset: HomeEditorPolicy.collapseDistance), 1)
        XCTAssertEqual(HomeEditorPolicy.collapseProgress(offset: 10_000), 1)
    }

    func testPreviewHeightShrinksFromCardToStrip() {
        XCTAssertEqual(HomeEditorPolicy.previewHeight(progress: 0), HomeEditorPolicy.expandedPreviewHeight)
        XCTAssertEqual(HomeEditorPolicy.previewHeight(progress: 1), HomeEditorPolicy.collapsedPreviewHeight)
        XCTAssertEqual(HomeEditorPolicy.previewHeight(progress: 0.5), 134, accuracy: 0.001)
        XCTAssertLessThan(HomeEditorPolicy.collapsedPreviewHeight, HomeEditorPolicy.expandedPreviewHeight)
    }

    func testPreviewSectionsFollowTheSavedLayout() {
        let entries = HomeSectionLayout.decode(HomeSectionLayout.defaultRaw)
        XCTAssertEqual(
            HomeEditorPolicy.previewSections(current: entries, stagedPreset: nil, available: Set(HomeSection.allCases)),
            HomeSectionLayout.visible(HomeSectionLayout.defaultRaw)
        )
    }

    func testPreviewSectionsFollowAStagedPresetInstead() {
        let entries = HomeSectionLayout.decode(HomePreset.minimal.raw)
        XCTAssertEqual(
            HomeEditorPolicy.previewSections(current: entries, stagedPreset: .social, available: Set(HomeSection.allCases)),
            [.stories, .recentChats, .favourites, .composer, .reels, .moliboo]
        )
        XCTAssertEqual(
            HomeEditorPolicy.previewSections(current: entries, stagedPreset: .minimal, available: Set(HomeSection.allCases)),
            [.stories, .composer]
        )
    }

    func testPreviewSectionsNeverShowUnavailableSections() {
        let entries = HomeSectionLayout.decode(HomeSectionLayout.defaultRaw)
        let available = Set(HomeSection.allCases).subtracting([.today])
        XCTAssertEqual(
            HomeEditorPolicy.previewSections(current: entries, stagedPreset: nil, available: available),
            [.stories, .greeting, .quickActions, .composer, .modules, .moliboo, .board]
        )
    }

    func testGallerySearchMatchesTitleAndBlurbCaseInsensitively() {
        XCTAssertTrue(HomeEditorPolicy.matches(.stories, query: ""))
        XCTAssertTrue(HomeEditorPolicy.matches(.stories, query: "  Stor "))
        XCTAssertTrue(HomeEditorPolicy.matches(.stories, query: "REELS"))
        XCTAssertTrue(HomeEditorPolicy.matches(.composer, query: "start a post"))
        XCTAssertTrue(HomeEditorPolicy.matches(.today, query: "glance"))
        XCTAssertFalse(HomeEditorPolicy.matches(.stories, query: "calendar"))
        XCTAssertFalse(HomeEditorPolicy.matches(.reels, query: "widgets"))
    }
}

final class ModulesDockFolderTests: XCTestCase {
    func testFoldersRoundTripAndBadInputIsEmpty() {
        let folders = [ModulesDockFolder(id: "f1", name: "Work", moduleIDs: ["a", "b"])]
        XCTAssertEqual(ModulesDockPrefs.decodeFolders(ModulesDockPrefs.encodeFolders(folders)), folders)
        XCTAssertEqual(ModulesDockPrefs.decodeFolders(""), [])
        XCTAssertEqual(ModulesDockPrefs.decodeFolders("not json"), [])
    }

    func testFolderFilterTitleIsTheFolderName() {
        XCTAssertEqual(InstalledModulesFilter.folder(id: "f1", name: "Work").title, "Work")
    }
}

@MainActor
final class SpatialSearchTests: XCTestCase {
    // MARK: One primary layer

    func testSearchIsAFourthLayer() {
        let spatial = SpatialNavigationCoordinator()
        spatial.openSearch()
        XCTAssertTrue(spatial.isSearchOpen)
        XCTAssertEqual(spatial.activeSheet, .search, "Search is a single full-body layer, not a detent")
        XCTAssertFalse(spatial.isHome)
    }

    func testOpeningSearchClosesDockSidebarAndProfile() {
        let spatial = SpatialNavigationCoordinator()
        spatial.openDock()
        spatial.openSearch()
        XCTAssertTrue(spatial.isSearchOpen)
        XCTAssertFalse(spatial.isDockOpen)
        spatial.openProfile(.me)
        XCTAssertTrue(spatial.isProfileOpen)
        XCTAssertFalse(spatial.isSearchOpen)
        spatial.openSearch()
        XCTAssertTrue(spatial.isSearchOpen)
        XCTAssertFalse(spatial.isProfileOpen)
    }

    func testCloseSearchOnlyClosesSearch() {
        let spatial = SpatialNavigationCoordinator()
        spatial.openProfile(.me)
        spatial.closeSearch()
        XCTAssertTrue(spatial.isProfileOpen)
        spatial.openSearch()
        spatial.close(.profile)
        XCTAssertTrue(spatial.isSearchOpen, "Closing the profile must not close Search")
        spatial.closeSearch()
        XCTAssertTrue(spatial.isHome)
    }

    func testReopeningSearchBumpsTheFocusToken() {
        let spatial = SpatialNavigationCoordinator()
        spatial.openSearch()
        let first = spatial.searchFocusToken
        spatial.openSearch()
        XCTAssertGreaterThan(spatial.searchFocusToken, first, "Opening while open refocuses the field")
        XCTAssertTrue(spatial.isSearchOpen)
    }

    // MARK: Full-body geometry

    func testFullBodyContentArrivesModestlyAndMirrors() {
        // Settled: no offset either way.
        XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: 1, edge: .bottom), 0)
        XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: 1, edge: .top), 0)
        // Closed: Modules content a little below, Search a little above —
        // 64 pt of direction, never a screen-height slab.
        XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: 0, edge: .bottom), 64)
        XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: 0, edge: .top), -64)
        XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: 0.5, edge: .bottom), 32)
        XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: 0.5, edge: .top), -32)
        XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: -0.3, edge: .bottom), 64)
    }

    func testSidebarIsTheSamePanelFromTheLeft() {
        // The whole sidebar redone full-body (2026-12-11): the leading edge
        // is the same math along x, never a second motion. Closed, its
        // content is a little to the left; settled, exactly in place.
        XCTAssertTrue(FullBodyPanelEdge.leading.isHorizontal)
        XCTAssertFalse(FullBodyPanelEdge.bottom.isHorizontal)
        XCTAssertFalse(FullBodyPanelEdge.top.isHorizontal)
        XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: 1, edge: .leading), 0)
        XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: 0, edge: .leading), -64)
        XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: 0.5, edge: .leading), -32)
        // Dragged left 200 of 800 is a quarter out, like Search pushed up;
        // dragged right past settled only rubber-bands.
        XCTAssertEqual(FullBodyPanelMath.dismissProgress(translation: -200, distance: 800, edge: .leading), 0.75)
        XCTAssertGreaterThan(FullBodyPanelMath.dismissProgress(translation: 120, distance: 800, edge: .leading), 1)
        // A leftward flick closes from almost settled, a rightward summon
        // flick opens from almost nothing, slow drags keep the hysteresis.
        XCTAssertFalse(FullBodyPanelMath.settlesOpen(progress: 0.95, velocity: -900, edge: .leading, startingOpen: true))
        XCTAssertTrue(FullBodyPanelMath.settlesOpen(progress: 0.05, velocity: 900, edge: .leading, startingOpen: false))
        XCTAssertFalse(FullBodyPanelMath.settlesOpen(progress: 0.15, velocity: 0, edge: .leading, startingOpen: false))
        XCTAssertTrue(FullBodyPanelMath.settlesOpen(progress: 0.3, velocity: 0, edge: .leading, startingOpen: false))
        XCTAssertEqual(FullBodyPanelMath.progressVelocity(velocity: -800, distance: 800, edge: .leading), -1)
        // Its interaction distance reads the width, bounded like the rest.
        XCTAssertEqual(FullBodyPanelMath.interactionDistance(container: 402), 220)
        XCTAssertEqual(FullBodyPanelMath.interactionDistance(container: 1366), 360)
    }

    func testFocusTracksOneProgress() {
        // Backdrop frost and content fade ramp together; content sharpens
        // as it arrives and is exactly sharp at rest.
        XCTAssertEqual(FullBodyPanelMath.backdropOpacity(progress: 0), 0)
        XCTAssertEqual(FullBodyPanelMath.backdropOpacity(progress: 0.5), 0.5)
        XCTAssertEqual(FullBodyPanelMath.backdropOpacity(progress: 1), 1)
        XCTAssertEqual(FullBodyPanelMath.contentOpacity(progress: 0.5), 0.5)
        XCTAssertEqual(FullBodyPanelMath.contentBlurRadius(progress: 0), 8)
        XCTAssertEqual(FullBodyPanelMath.contentBlurRadius(progress: 0.5), 4)
        XCTAssertEqual(FullBodyPanelMath.contentBlurRadius(progress: 1), 0)
        // Rubber band never over-frosts or re-blurs.
        XCTAssertEqual(FullBodyPanelMath.backdropOpacity(progress: 1.07), 1)
        XCTAssertEqual(FullBodyPanelMath.contentBlurRadius(progress: 1.07), 0)
        // The finger maps the whole focus change over a bounded distance,
        // not the screen height: iPhone, landscape and iPad alike.
        XCTAssertEqual(FullBodyPanelMath.interactionDistance(containerHeight: 852), 357.84, accuracy: 0.001)
        XCTAssertEqual(FullBodyPanelMath.interactionDistance(containerHeight: 402), 220)
        XCTAssertEqual(FullBodyPanelMath.interactionDistance(containerHeight: 1366), 360)
        XCTAssertEqual(FullBodyPanelMath.interactionDistance(containerHeight: 0), 220)
    }

    func testDismissDragTracksTheFingerOverTheInteractionDistance() {
        let height: CGFloat = 800
        // Modules pulled down 200 pt is a quarter out; Search pushed up the
        // same 200 pt is the same quarter.
        XCTAssertEqual(FullBodyPanelMath.dismissProgress(translation: 200, distance: height, edge: .bottom), 0.75)
        XCTAssertEqual(FullBodyPanelMath.dismissProgress(translation: -200, distance: height, edge: .top), 0.75)
        XCTAssertEqual(FullBodyPanelMath.dismissProgress(translation: 0, distance: height, edge: .bottom), 1)
        // Past the whole screen it is closed, never negative.
        XCTAssertEqual(FullBodyPanelMath.dismissProgress(translation: 1200, distance: height, edge: .bottom), 0)
        XCTAssertEqual(FullBodyPanelMath.dismissProgress(translation: 100, distance: 0, edge: .bottom), 1)
    }

    func testRubberBandGivesLessThanTheFingerAndIsBounded() {
        XCTAssertEqual(FullBodyPanelMath.rubberBandedOvershoot(0), 0)
        XCTAssertEqual(FullBodyPanelMath.rubberBandedOvershoot(-40), 0)
        // 120 pt of finger past the edge gives 24 pt of panel.
        XCTAssertEqual(FullBodyPanelMath.rubberBandedOvershoot(120), 24, accuracy: 0.001)
        var previous: CGFloat = 0
        for overshoot in [CGFloat(10), 30, 60, 120, 300, 1000, 10000] {
            let given = FullBodyPanelMath.rubberBandedOvershoot(overshoot)
            XCTAssertGreaterThan(given, previous, "Monotonic: more finger, a little more panel")
            XCTAssertLessThan(given, overshoot, "Always resistance, never 1:1 past the edge")
            XCTAssertLessThan(given, FullBodyPanelMath.rubberBandLimit)
            previous = given
        }
        // Dragging a settled panel the wrong way only just passes settled.
        let height: CGFloat = 852
        let progress = FullBodyPanelMath.dismissProgress(translation: -120, distance: height, edge: .bottom)
        XCTAssertGreaterThan(progress, 1)
        // Content only just passes settled: 24 pt of progress overshoot
        // over an 852 pt distance is under 2 pt of content travel.
        XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: progress, edge: .bottom),
                       -64 * 24 / 852, accuracy: 0.001)
        let search = FullBodyPanelMath.dismissProgress(translation: 120, distance: height, edge: .top)
        XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: search, edge: .top),
                       64 * 24 / 852, accuracy: 0.001)
    }

    func testTravellingSurfaceCrossesTheScreenOpaqueAndRounded() {
        // Identity, 2026-12-13 22:24. A whole width out closed, exactly
        // settled open, half way at half -- the surface itself travels,
        // where the crossfade moved a half-transparent page 32 pt.
        let width: CGFloat = 440
        XCTAssertEqual(FullBodyPanelMath.surfaceOffset(progress: 0, edge: .trailing, container: width), width)
        XCTAssertEqual(FullBodyPanelMath.surfaceOffset(progress: 1, edge: .trailing, container: width), 0)
        XCTAssertEqual(FullBodyPanelMath.surfaceOffset(progress: 0.5, edge: .trailing, container: width), 220)
        // Mirrored for the leading edge, the day the sidebar takes it.
        XCTAssertEqual(FullBodyPanelMath.surfaceOffset(progress: 0, edge: .leading, container: width), -width)
        XCTAssertEqual(FullBodyPanelMath.surfaceOffset(progress: 0.5, edge: .leading, container: width), -220)
        // Overshoot never opens a gap at the surface's own edge, and a
        // closing spring never throws it past a whole width.
        XCTAssertEqual(FullBodyPanelMath.surfaceOffset(progress: 1.07, edge: .trailing, container: width), 0)
        XCTAssertEqual(FullBodyPanelMath.surfaceOffset(progress: -0.2, edge: .trailing, container: width), width)
        // No ghost text, by construction: opaque at every progress,
        // where the filmed build ramped content and backdrop together.
        for progress in [CGFloat(0), 0.25, 0.5, 0.75, 1, 1.07] {
            XCTAssertEqual(FullBodyPanelMath.surfaceOpacity(progress: progress), 1)
        }
        // The finger hauls the surface its own width, one for one.
        XCTAssertEqual(FullBodyPanelMath.surfaceInteractionDistance(container: width), width)
        XCTAssertEqual(FullBodyPanelMath.surfaceInteractionDistance(container: 0), 1)
    }

    func testSurfaceCornersMeltToFullBleedOnlyAsItLands() {
        // Full morph for almost the whole journey -- the corners Andrei
        // asked for are plainly there mid-swipe, not a hint at the start.
        XCTAssertEqual(FullBodyPanelMath.surfaceCornerRadius(progress: 0), 38)
        XCTAssertEqual(FullBodyPanelMath.surfaceCornerRadius(progress: 0.5), 38)
        XCTAssertEqual(FullBodyPanelMath.surfaceCornerRadius(progress: 0.78), 38)
        XCTAssertEqual(FullBodyPanelMath.surfaceVerticalInset(progress: 0.5), 10)
        // Settled is full bleed: no corner, no inset, no shadow.
        XCTAssertEqual(FullBodyPanelMath.surfaceCornerRadius(progress: 1), 0)
        XCTAssertEqual(FullBodyPanelMath.surfaceVerticalInset(progress: 1), 0)
        XCTAssertEqual(FullBodyPanelMath.surfaceShadowOpacity(progress: 1), 0)
        XCTAssertEqual(FullBodyPanelMath.surfaceCornerRadius(progress: 1.07), 0)
        // The melt is continuous and monotonic, and already well under
        // way a little before landing -- no pop at rest.
        var previous = FullBodyPanelMath.surfaceCornerRadius(progress: 0.78)
        for step in 79...100 {
            let radius = FullBodyPanelMath.surfaceCornerRadius(progress: CGFloat(step) / 100)
            XCTAssertLessThanOrEqual(radius, previous, "Corners only melt at \(step)")
            XCTAssertLessThan(previous - radius, 4, "No kink at \(step)")
            previous = radius
        }
        XCTAssertLessThan(FullBodyPanelMath.surfaceCornerRadius(progress: 0.92), 20)
        // Dragged a little out of settled, the corners are already back.
        XCTAssertGreaterThan(FullBodyPanelMath.surfaceCornerRadius(progress: 0.92), 8)
        // Home frosts ahead of the surface and dims under its shadow.
        XCTAssertEqual(FullBodyPanelMath.surfaceBackdropOpacity(progress: 0), 0)
        XCTAssertEqual(FullBodyPanelMath.surfaceBackdropOpacity(progress: 0.5), 0.8, accuracy: 0.001)
        XCTAssertEqual(FullBodyPanelMath.surfaceBackdropOpacity(progress: 1), 1)
        XCTAssertEqual(FullBodyPanelMath.surfaceDimOpacity(progress: 0), 0)
        XCTAssertEqual(FullBodyPanelMath.surfaceDimOpacity(progress: 1), 0.22, accuracy: 0.001)
        XCTAssertGreaterThan(FullBodyPanelMath.surfaceShadowOpacity(progress: 0.5), 0)
    }

    func testTravellingDragCancelsAndReversesUnderTheFinger() {
        // The same one progress, over the surface's width: summoned
        // 228 pt left of 440 is half in, dragged back to the edge is
        // honestly closed, and a settled page dragged 110 pt right is
        // a quarter out with its edge exactly under the finger.
        let width: CGFloat = 440
        let distance = FullBodyPanelMath.surfaceInteractionDistance(container: width)
        XCTAssertEqual(FullBodyPanelMath.summonProgress(translation: -228, distance: distance, edge: .trailing),
                       0.5, accuracy: 0.001)
        XCTAssertEqual(FullBodyPanelMath.summonProgress(translation: 0, distance: distance, edge: .trailing), 0)
        let quarter = FullBodyPanelMath.dismissProgress(translation: 110, distance: distance, edge: .trailing)
        XCTAssertEqual(quarter, 0.75)
        XCTAssertEqual(FullBodyPanelMath.surfaceOffset(progress: quarter, edge: .trailing, container: width), 110)
        // Let go gently a quarter out it comes back; past the shared
        // distance rule, or flicked, it leaves. A short slow summon
        // falls closed, a flicked one opens.
        XCTAssertTrue(FullBodyPanelMath.settlesOpen(progress: quarter, velocity: 0, edge: .trailing, startingOpen: true))
        XCTAssertFalse(FullBodyPanelMath.settlesOpen(progress: 0.7, velocity: 0, edge: .trailing, startingOpen: true))
        XCTAssertFalse(FullBodyPanelMath.settlesOpen(progress: 0.95, velocity: 900, edge: .trailing, startingOpen: true))
        XCTAssertFalse(FullBodyPanelMath.settlesOpen(progress: 0.15, velocity: 0, edge: .trailing, startingOpen: false))
        XCTAssertTrue(FullBodyPanelMath.settlesOpen(progress: 0.05, velocity: -900, edge: .trailing, startingOpen: false))
        // Menus are untouched: 64 pt of direction and a shared fade.
        XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: 0, edge: .leading), -64)
        XCTAssertEqual(FullBodyPanelMath.contentOffset(progress: 0, edge: .bottom), 64)
        XCTAssertEqual(FullBodyPanelMath.contentOpacity(progress: 0.5), 0.5)
    }

    func testAFlickBeatsDistanceInBothDirections() {
        // Barely moved, flicked out: closed. Nearly out, flicked back: open.
        XCTAssertFalse(FullBodyPanelMath.settlesOpen(progress: 0.95, velocity: 900, edge: .bottom, startingOpen: true))
        XCTAssertTrue(FullBodyPanelMath.settlesOpen(progress: 0.3, velocity: -900, edge: .bottom, startingOpen: true))
        // Search mirrors: up is out.
        XCTAssertFalse(FullBodyPanelMath.settlesOpen(progress: 0.95, velocity: -900, edge: .top, startingOpen: true))
        XCTAssertTrue(FullBodyPanelMath.settlesOpen(progress: 0.3, velocity: 900, edge: .top, startingOpen: true))
        // A summon flick opens from almost nothing.
        XCTAssertTrue(FullBodyPanelMath.settlesOpen(progress: 0.05, velocity: -900, edge: .bottom, startingOpen: false))
    }

    func testSlowDragsSettleByDistanceWithHysteresis() {
        // Let go gently: more than 28 % out dismisses a settled panel —
        // never half the screen.
        XCTAssertTrue(FullBodyPanelMath.settlesOpen(progress: 0.8, velocity: 0, edge: .bottom, startingOpen: true))
        XCTAssertFalse(FullBodyPanelMath.settlesOpen(progress: 0.7, velocity: 0, edge: .bottom, startingOpen: true))
        XCTAssertFalse(FullBodyPanelMath.settlesOpen(progress: 0.7, velocity: 0, edge: .top, startingOpen: true))
        // A summon drag needs a fifth of the screen, so a panel let go in
        // the middle stays where it came from either way.
        XCTAssertFalse(FullBodyPanelMath.settlesOpen(progress: 0.15, velocity: 0, edge: .bottom, startingOpen: false))
        XCTAssertTrue(FullBodyPanelMath.settlesOpen(progress: 0.3, velocity: 0, edge: .bottom, startingOpen: false))
        // Rubber-banded past settled always comes back.
        XCTAssertTrue(FullBodyPanelMath.settlesOpen(progress: 1.03, velocity: 0, edge: .bottom, startingOpen: true))
    }

    func testReleaseVelocityBecomesProgressVelocity() {
        let height: CGFloat = 800
        // Flicking Modules down at 800 pt/s leaves at -1 progress/s.
        XCTAssertEqual(FullBodyPanelMath.progressVelocity(velocity: 800, distance: height, edge: .bottom), -1)
        XCTAssertEqual(FullBodyPanelMath.progressVelocity(velocity: -800, distance: height, edge: .top), -1)
        XCTAssertEqual(FullBodyPanelMath.progressVelocity(velocity: -400, distance: height, edge: .bottom), 0.5)
        // Clamped, so a wild flick cannot throw the spring.
        XCTAssertEqual(FullBodyPanelMath.progressVelocity(velocity: 20000, distance: height, edge: .bottom), -4)
        XCTAssertEqual(FullBodyPanelMath.progressVelocity(velocity: 800, distance: 0, edge: .bottom), 0)
    }

    func testSpringVelocityIsRelativeToTheRemainingDistanceAndSignedTowardsTheTarget() {
        // The review's case: Modules flicked down at 800 pt/s from 0.95.
        // Absolute progress velocity is -1, but the spring takes whole
        // remaining distances per second towards the target — positive,
        // and a little over 1. The old code passed -1 and the spring
        // started by moving back open.
        let dismiss = FullBodyPanelMath.progressVelocity(velocity: 800, distance: 800, edge: .bottom)
        XCTAssertEqual(dismiss, -1)
        let relative = FullBodyPanelMath.relativeSpringVelocity(progressVelocity: dismiss,
                                                                 progress: 0.95, target: 0)
        XCTAssertGreaterThan(relative, 0, "Towards closed is positive for the spring")
        XCTAssertEqual(relative, 1 / 0.95, accuracy: 0.001)
        // Search mirrors: flicked up, same positive relative velocity.
        let search = FullBodyPanelMath.progressVelocity(velocity: -800, distance: 800, edge: .top)
        XCTAssertEqual(FullBodyPanelMath.relativeSpringVelocity(progressVelocity: search,
                                                                 progress: 0.95, target: 0),
                       relative, accuracy: 0.001)
        // Settle-open divides by what is left: +0.5 progress/s from 0.85
        // is 0.5 / 0.15 remaining distances per second, not 0.5.
        XCTAssertEqual(FullBodyPanelMath.relativeSpringVelocity(progressVelocity: 0.5,
                                                                 progress: 0.85, target: 1),
                       0.5 / 0.15, accuracy: 0.001)
        // A summon fallback (moving closed, target 0) is positive too, and
        // a finger moving against the settle stays honestly negative.
        XCTAssertGreaterThan(FullBodyPanelMath.relativeSpringVelocity(progressVelocity: -0.4,
                                                                       progress: 0.2, target: 0), 0)
        XCTAssertLessThan(FullBodyPanelMath.relativeSpringVelocity(progressVelocity: -0.4,
                                                                    progress: 0.2, target: 1), 0)
        // No distance left, no velocity; wild values clamp.
        XCTAssertEqual(FullBodyPanelMath.relativeSpringVelocity(progressVelocity: -1,
                                                                 progress: 0, target: 0), 0)
        XCTAssertEqual(FullBodyPanelMath.relativeSpringVelocity(progressVelocity: 4,
                                                                 progress: 0.99, target: 1), 8)
        XCTAssertEqual(FullBodyPanelMath.relativeSpringVelocity(progressVelocity: -4,
                                                                 progress: 0.99, target: 1), -8)
        // At rest is at rest either way: the tap spring.
        XCTAssertEqual(FullBodyPanelMath.relativeSpringVelocity(progressVelocity: 0,
                                                                 progress: 0.5, target: 1), 0)
    }

    // MARK: NavigationCoordinator integration

    func testSearchRoutesOpenTheOverlayInsteadOfSwitchingTabs() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = true
        navigation.select(.home)
        navigation.open(.search(.root(nil)))
        XCTAssertEqual(navigation.selectedTab, .home, "Search never switches tabs")
        XCTAssertTrue(navigation.spatial.isSearchOpen)
        XCTAssertTrue(navigation.path(for: .home).isEmpty, "Search never pushes on the origin stack")
        XCTAssertTrue(navigation.isAtTabRoot)
    }

    func testSearchFromDiscoverReturnsToDiscover() {
        // The overlay never leaves the route: opening from Discover keeps
        // Discover selected and the stack empty; closing reveals it again.
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = true
        navigation.select(.discover)
        navigation.open(.search(.root(nil)))
        XCTAssertEqual(navigation.selectedTab, .discover)
        XCTAssertTrue(navigation.spatial.isSearchOpen)
        navigation.spatial.closeSearch()
        XCTAssertEqual(navigation.selectedTab, .discover)
        XCTAssertTrue(navigation.path(for: .discover).isEmpty)
    }

    func testSearchDoesNothingOverASystemSheet() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = true
        navigation.select(.home)
        navigation.presented = .commandCenter
        navigation.open(.search(.root(nil)))
        XCTAssertFalse(navigation.spatial.isSearchOpen, "Nothing opens over a system sheet")
        XCTAssertTrue(navigation.path(for: .home).isEmpty, "And nothing pushes either")
        navigation.presented = nil
    }

    func testSearchClosesTheDockAndTheDockClosesSearch() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = true
        navigation.openModulesDock()
        XCTAssertTrue(navigation.spatial.isDockOpen)
        navigation.open(.search(.root(nil)))
        XCTAssertTrue(navigation.spatial.isSearchOpen)
        XCTAssertFalse(navigation.spatial.isDockOpen)
        navigation.openModulesDock()
        XCTAssertTrue(navigation.spatial.isDockOpen)
        XCTAssertFalse(navigation.spatial.isSearchOpen)
    }

    func testSearchDeepLinkOpensTheOverlayOverTheCurrentRoot() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = true
        navigation.select(.home)
        guard let route = RouteParser.parse("/search") else {
            XCTFail("RouteParser did not parse /search")
            return
        }
        navigation.open(route)
        XCTAssertTrue(navigation.spatial.isSearchOpen)
        XCTAssertEqual(navigation.selectedTab, .home)
    }

    func testPushWhileSearchIsOpenClosesItFirst() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = true
        navigation.select(.home)
        navigation.open(.search(.root(nil)))
        XCTAssertTrue(navigation.spatial.isSearchOpen)
        navigation.push(.post("p1", .root))
        XCTAssertFalse(navigation.spatial.isSearchOpen, "Nothing pushes underneath the layer")
        XCTAssertEqual(navigation.path(for: .home).last, .post("p1", .root))
    }

    func testDisabledKeepsClassicSearchPush() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = false
        navigation.select(.home)
        navigation.open(.search(.root(nil)))
        XCTAssertFalse(navigation.spatial.isSearchOpen)
        XCTAssertEqual(navigation.selectedTab, .discover, "Classic routing still lands Search on Discover")
        XCTAssertEqual(navigation.path(for: .discover).last, .search(.root(nil)))
    }

    // MARK: Cluster 3 — Search arrives with its route

    func testSpatialSearchKeepsQueryAndSection() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = true
        navigation.open(.search(.section(.topics, "design")))
        XCTAssertTrue(navigation.spatial.isSearchOpen)
        XCTAssertEqual(navigation.spatialSearchRoute, .section(.topics, "design"))
        let first = navigation.spatialSearchRequest
        navigation.open(.search(.section(.topics, "design")))
        XCTAssertGreaterThan(navigation.spatialSearchRequest, first, "Same request again still reseeds the screen")
    }

    func testSearchQueuedFromSheetOpensWhenSheetClears() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = true
        navigation.presented = .commandCenter
        navigation.presentationDidAppear()
        navigation.openWhenPresentationClears(.search(.root("vault")))
        XCTAssertFalse(navigation.spatial.isSearchOpen)
        XCTAssertNil(navigation.presented, "The transition owns the dismissal")
        navigation.presentationDidDismiss()
        XCTAssertTrue(navigation.spatial.isSearchOpen)
        XCTAssertEqual(navigation.spatialSearchRoute, .root("vault"))
    }

    func testNewerQueuedRouteReplacesOlderAndSignOutDropsIt() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = true
        navigation.presented = .commandCenter
        navigation.presentationDidAppear()
        navigation.openWhenPresentationClears(.search(.root("old")))
        navigation.openWhenPresentationClears(.search(.root("new")))
        navigation.presentationDidDismiss()
        XCTAssertEqual(navigation.spatialSearchRoute, .root("new"))
        navigation.presented = .commandCenter
        navigation.presentationDidAppear()
        navigation.openWhenPresentationClears(.search(.root("departing")))
        navigation.resetAllForSignOut()
        XCTAssertFalse(navigation.spatial.isSearchOpen)
        XCTAssertEqual(navigation.spatialSearchRoute, .root(nil))
        // No presentationDidDismiss: sign-out can replace RootView
        // mid-dismissal, so that callback may never fire. The reset
        // itself must clear the sheet-on-screen flag, or the next
        // account queues every present for a dismissal never coming.
        navigation.present(.createPicker)
        XCTAssertEqual(navigation.presented, .createPicker, "Fresh present after sign-out reset is delivered in place, not queued")
    }

    func testPresentationTransitionWaitsForSheetDismissalAndRunsOnce() {
        let navigation = NavigationCoordinator()
        navigation.presented = .createPicker
        navigation.presentationDidAppear()
        navigation.present(.composer(.post))
        XCTAssertNil(navigation.presented, "Never a non-nil to non-nil sheet swap")
        navigation.presentationDidDismiss()
        XCTAssertEqual(navigation.presented, .composer(.post))
        navigation.presentationDidDismiss()
        XCTAssertEqual(navigation.presented, .composer(.post), "Exactly once")
    }

    func testManualDismissalFiresNothingAndCancelDropsTheQueue() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = false
        navigation.presented = .createPicker
        navigation.presentationDidAppear()
        navigation.presented = nil
        navigation.presentationDidDismiss()
        XCTAssertNil(navigation.presented)
        XCTAssertTrue(navigation.path(for: .home).isEmpty)

        navigation.presented = .createPicker
        navigation.presentationDidAppear()
        navigation.present(.composer(.post))
        navigation.cancelPendingPresentationTransition()
        navigation.presentationDidDismiss()
        XCTAssertNil(navigation.presented, "Lock/sign-out drops the queued destination")
    }

    func testNewerTransitionReplacesOlderAcrossKinds() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = false
        navigation.presented = .createPicker
        navigation.presentationDidAppear()
        navigation.present(.composer(.post))
        navigation.openWhenPresentationClears(.post("p1", .root))
        navigation.presentationDidDismiss()
        XCTAssertNil(navigation.presented)
        XCTAssertEqual(navigation.path(for: .home).last, .post("p1", .root))
    }

    func testPendingPlusNewerDirectAssignmentStillDismissesThatSheet() {
        // Review 6353715559: the pending-first return replaced the queue
        // without clearing a sheet a direct assignment had put up, so
        // the request fired late on a manual dismissal or was dropped.
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = false
        navigation.presented = .createPicker
        navigation.presentationDidAppear()
        navigation.present(.composer(.post))
        XCTAssertNil(navigation.presented, "Composer queued, picker dismissing")
        navigation.presented = .installedModules
        navigation.openWhenPresentationClears(.post("p1", .root))
        XCTAssertNil(navigation.presented, "The direct sheet is actually dismissed")
        XCTAssertTrue(navigation.path(for: .home).isEmpty, "Nothing opens under it")
        navigation.presentationDidDismiss()
        XCTAssertNil(navigation.presented)
        XCTAssertEqual(navigation.path(for: .home).last, .post("p1", .root))
    }

    func testNoSheetCommittedDeliversInPlaceInsteadOfQueueing() {
        // present(A) then present(B) in one turn: A never appeared, so
        // no onDismiss is coming and B must not sit pending swallowing
        // every later request.
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = false
        navigation.present(.createPicker)
        navigation.present(.composer(.post))
        XCTAssertEqual(navigation.presented, .composer(.post), "Delivered in place, not queued")
        navigation.openWhenPresentationClears(.post("p1", .root))
        XCTAssertNil(navigation.presented)
        XCTAssertEqual(navigation.path(for: .home).last, .post("p1", .root),
                       "A model-only sheet never blocks a route either")
        navigation.present(.createPicker)
        XCTAssertEqual(navigation.presented, .createPicker, "Later requests are not swallowed")
    }

    func testRequestDuringAManualDismissalQueuesForItsOnDismiss() {
        // SwiftUI clears the item when a manual dismissal starts; the
        // sheet is still on screen until onDismiss, so a request in
        // between queues against that dismissal, never presents into it.
        let navigation = NavigationCoordinator()
        navigation.presented = .createPicker
        navigation.presentationDidAppear()
        navigation.presented = nil
        navigation.present(.composer(.post))
        XCTAssertNil(navigation.presented, "Queued for the dismissal in flight")
        navigation.presentationDidDismiss()
        XCTAssertEqual(navigation.presented, .composer(.post))
    }

    func testRecentCommandDoesNotMatchUnrelatedQuery() {
        let recent = ModulaCommand(id: "open.saved", title: "Saved", icon: .init("bookmark"),
                                   category: .open, action: .routeOpen(.saved(.root)))
        let match = ModulaCommand(id: "search.modula", title: "Search Modula", icon: .init("magnifyingglass"),
                                  category: .search, action: .searchStart(query: nil))
        let results = CommandMatcher.match(query: "search", in: [recent, match], recentIDs: [recent.id])
        XCTAssertEqual(results.map(\.command.id), [match.id])
    }
}

@MainActor
final class NavigationArrivalTests: XCTestCase {
    // Cluster 1 Slice 1: navigation arrives, close closes the top thing.
    // Written on top of #665 (Search payload and the sheet queue above
    // stay exactly as that PR left them).

    private func makeNavigation(spatial: Bool = true) -> NavigationCoordinator {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = spatial
        return navigation
    }

    func testContextRootOpenClearsThePushedStackAboveIt() {
        let navigation = makeNavigation()
        navigation.select(.discover)
        navigation.push(.post("discover-post", .root))
        navigation.select(.home)
        navigation.push(.post("p1", .root))
        navigation.open(.home("for-you"))
        XCTAssertEqual(navigation.root(for: .home), .home("for-you"))
        XCTAssertTrue(navigation.path(for: .home).isEmpty, "The chosen feed is shown, not the post over it")
        XCTAssertEqual(navigation.path(for: .discover), [.post("discover-post", .root)],
                       "Another tab's stack is not collateral")
    }

    func testHubCollectionAndFeaturedArriveOverAModulePage() {
        let navigation = makeNavigation()
        navigation.select(.modules)
        navigation.push(.productHub(.module("digital.modula.vault-notes", .overview)))
        navigation.open(.productHub(.collection(.installed)))
        XCTAssertEqual(navigation.root(for: .modules), .productHub(.collection(.installed)))
        XCTAssertTrue(navigation.path(for: .modules).isEmpty)
        // `.featured` is `.collection(.featured)`, so it was already a
        // context root; it only lacked arrival.
        navigation.push(.productHub(.module("digital.modula.vault-notes", .overview)))
        navigation.open(.productHub(.featured))
        XCTAssertEqual(navigation.root(for: .modules), .productHub(.collection(.featured)))
        XCTAssertTrue(navigation.path(for: .modules).isEmpty, "No second Hub pushed over the module page")
    }

    func testActivityModeArrivesOverANotificationDetail() {
        let navigation = makeNavigation()
        navigation.select(.activity)
        navigation.push(.notification("n1"))
        navigation.open(.activity(.requests))
        XCTAssertEqual(navigation.currentRoute, .activity(.requests))
        XCTAssertTrue(navigation.path(for: .activity).isEmpty)
    }

    func testExactCustomTabRootPopsToThatRoot() {
        let navigation = makeNavigation()
        navigation.visibleTabs = [.home, .saved, .activity]
        navigation.select(.saved)
        navigation.push(.post("p1", .root))
        navigation.select(.home)
        navigation.open(.saved(.root))
        XCTAssertEqual(navigation.selectedTab, .saved)
        XCTAssertTrue(navigation.path(for: .saved).isEmpty, "Saved shows Saved, not the pushed post")
    }

    func testReplaceContextFromAnotherTabClearsTheTargetStack() {
        let navigation = makeNavigation()
        navigation.select(.home)
        navigation.push(.post("p1", .root))
        navigation.select(.discover)
        navigation.replaceContext(with: .home("for-you"))
        XCTAssertEqual(navigation.selectedTab, .home)
        XCTAssertEqual(navigation.currentRoute, .home("for-you"))
        XCTAssertTrue(navigation.path(for: .home).isEmpty)
    }

    func testReplaceContextOrTopSameFamilyStillReplacesOnlyTheTop() {
        let navigation = makeNavigation()
        navigation.select(.home)
        navigation.push(.post("p1", .root))
        navigation.push(.profile("sophia", .overview))
        navigation.replaceContextOrTop(with: .profile("sophia", .posts))
        XCTAssertEqual(navigation.path(for: .home), [.post("p1", .root), .profile("sophia", .posts)],
                       "An in-place identity mode switch does not pop")
    }

    func testSidebarClosesBeforeAContextRootOpenSpatialOnAndOff() {
        for spatial in [true, false] {
            let navigation = makeNavigation(spatial: spatial)
            navigation.select(.home)
            navigation.presentSidebar()
            XCTAssertTrue(navigation.spatial.isSidebarOpen)
            navigation.open(.activity(.requests))
            XCTAssertFalse(navigation.spatial.isSidebarOpen, "spatial: \(spatial)")
            XCTAssertEqual(navigation.currentRoute, .activity(.requests), "spatial: \(spatial)")
        }
    }

    func testPushUnderSidebarOrModulesClosesTheLayerAndLands() {
        let navigation = makeNavigation()
        navigation.select(.home)
        navigation.presentSidebar()
        navigation.push(.post("p1", .root))
        XCTAssertTrue(navigation.spatial.isHome)
        XCTAssertEqual(navigation.path(for: .home), [.post("p1", .root)])
        navigation.openModulesDock()
        XCTAssertTrue(navigation.spatial.isDockOpen)
        navigation.push(.post("p2", .root))
        XCTAssertTrue(navigation.spatial.isHome)
        XCTAssertEqual(navigation.path(for: .home), [.post("p1", .root), .post("p2", .root)])
    }

    func testCloseClosesTheTopLayerAndLeavesTheTabStackAlone() {
        let navigation = makeNavigation()
        navigation.select(.home)
        navigation.push(.post("p1", .root))

        navigation.open(.me(.overview))
        XCTAssertTrue(navigation.spatial.isProfileOpen)
        navigation.close()
        XCTAssertTrue(navigation.spatial.isHome, "Identity at its root closes itself")
        XCTAssertEqual(navigation.path(for: .home), [.post("p1", .root)])

        navigation.presentSidebar()
        navigation.close()
        XCTAssertTrue(navigation.spatial.isHome)
        XCTAssertEqual(navigation.path(for: .home), [.post("p1", .root)])

        navigation.openModulesDock()
        navigation.close()
        XCTAssertTrue(navigation.spatial.isHome)
        XCTAssertEqual(navigation.path(for: .home), [.post("p1", .root)],
                       "No layer close may pop the screen underneath it")
    }

    func testCloseInsideIdentitySheetPopsOnlyTheSheet() {
        let navigation = makeNavigation()
        navigation.select(.home)
        navigation.push(.post("underneath", .root))
        navigation.open(.me(.overview))
        navigation.push(.post("inside", .root))
        XCTAssertEqual(navigation.spatial.sheetPath, [.post("inside", .root)])
        navigation.close()
        XCTAssertTrue(navigation.spatial.isProfileOpen)
        XCTAssertTrue(navigation.spatial.sheetPath.isEmpty)
        XCTAssertEqual(navigation.path(for: .home), [.post("underneath", .root)])
    }

    func testDetailPushAndCloseKeepExactBack() {
        let navigation = makeNavigation()
        navigation.select(.home)
        navigation.open(.post("p1", .root))
        navigation.open(.post("p2", .root))
        XCTAssertEqual(navigation.path(for: .home), [.post("p1", .root), .post("p2", .root)])
        navigation.close()
        XCTAssertEqual(navigation.path(for: .home), [.post("p1", .root)],
                       "With nothing open, close still pops one screen")
    }
}

/// Identity pull-to-refresh and sticky-header maths (Andrei's
/// 2026-12-13 22:24 video and words: the cover stretches up and morphs;
/// the morning's bounded stretch left a dark band over a cover sliding
/// down, and the build before that painted over the system spinner).
final class ProfileScrollMathTests: XCTestCase {
    func testCoverStretchesTheWholePullSoNoBandCanOpen() {
        XCTAssertEqual(ProfileScrollMath.coverScale(pull: 0, coverHeight: 315, reduceMotion: false), 1)
        XCTAssertEqual(ProfileScrollMath.coverStretch(pull: 0, reduceMotion: false), 0)
        // Every point of pull is a point of stretch: the cover's top
        // stays on the top edge at the threshold and past it, so there
        // is no band to flash grey and nothing re-anchors on release.
        for pull in [CGFloat(1), 42, 84, 120, 200] {
            XCTAssertEqual(ProfileScrollMath.coverStretch(pull: pull, reduceMotion: false), pull)
            XCTAssertEqual(ProfileScrollMath.coverScale(pull: pull, coverHeight: 315, reduceMotion: false),
                           (315 + pull) / 315, accuracy: 0.001)
        }
        XCTAssertEqual(ProfileScrollMath.coverScale(pull: 120, coverHeight: 0, reduceMotion: false), 1)
        // Scrolled up is not a pull.
        XCTAssertEqual(ProfileScrollMath.coverScale(pull: -200, coverHeight: 315, reduceMotion: false), 1)
        XCTAssertEqual(ProfileScrollMath.coverStretch(pull: -200, reduceMotion: false), 0)
    }

    func testMorphAnswersThePullAndStaysPhotographic() {
        // Nothing at rest, the ring full at the threshold, the morph
        // still answering a little past it and then done.
        XCTAssertEqual(ProfileScrollMath.pullProgress(pull: 0), 0)
        XCTAssertEqual(ProfileScrollMath.pullProgress(pull: 42), 0.5)
        XCTAssertEqual(ProfileScrollMath.pullProgress(pull: 84), 1)
        XCTAssertEqual(ProfileScrollMath.pullProgress(pull: 300), 1)
        XCTAssertEqual(ProfileScrollMath.morphProgress(pull: 0, reduceMotion: false), 0)
        XCTAssertLessThan(ProfileScrollMath.morphProgress(pull: 84, reduceMotion: false), 1)
        XCTAssertEqual(ProfileScrollMath.morphProgress(pull: 140, reduceMotion: false), 1)
        XCTAssertEqual(ProfileScrollMath.morphProgress(pull: 300, reduceMotion: false), 1)
        // Bounded however hard the pull: a breath of colour, avatar and
        // name up two and a half percent, never a filter or a balloon.
        XCTAssertEqual(ProfileScrollMath.coverSaturation(pull: 0, reduceMotion: false), 1)
        XCTAssertEqual(ProfileScrollMath.coverSaturation(pull: 10_000, reduceMotion: false), 1.14, accuracy: 0.001)
        XCTAssertEqual(ProfileScrollMath.coverBrightness(pull: 10_000, reduceMotion: false), 0.04, accuracy: 0.001)
        XCTAssertEqual(ProfileScrollMath.heroScale(pull: 0, reduceMotion: false), 1)
        XCTAssertEqual(ProfileScrollMath.heroScale(pull: 10_000, reduceMotion: false), 1.025, accuracy: 0.001)
        // Continuous: no frame of finger jumps the morph.
        var previous = ProfileScrollMath.morphProgress(pull: 0, reduceMotion: false)
        for pull in stride(from: CGFloat(1), through: 200, by: 1) {
            let morph = ProfileScrollMath.morphProgress(pull: pull, reduceMotion: false)
            XCTAssertGreaterThanOrEqual(morph, previous, "Morph grows at \(pull)")
            XCTAssertLessThan(morph - previous, 0.02, "No jump at \(pull)")
            previous = morph
        }
    }

    func testArmedPullRefreshesAndACancelledOneDoesNot() {
        XCTAssertTrue(ProfileScrollMath.shouldRefresh(armed: true, pull: 84))
        // A little retreat after arming still refreshes.
        XCTAssertTrue(ProfileScrollMath.shouldRefresh(armed: true, pull: 50))
        // Most of the way back, or never armed: nothing happens.
        XCTAssertFalse(ProfileScrollMath.shouldRefresh(armed: true, pull: 20))
        XCTAssertFalse(ProfileScrollMath.shouldRefresh(armed: false, pull: 80))
        XCTAssertFalse(ProfileScrollMath.shouldRefresh(armed: false, pull: 0))
    }

    func testReduceMotionNeverStretchesOrMorphsTheCover() {
        XCTAssertEqual(ProfileScrollMath.coverScale(pull: 200, coverHeight: 315, reduceMotion: true), 1)
        XCTAssertEqual(ProfileScrollMath.coverStretch(pull: 200, reduceMotion: true), 0)
        XCTAssertEqual(ProfileScrollMath.morphProgress(pull: 200, reduceMotion: true), 0)
        XCTAssertEqual(ProfileScrollMath.coverSaturation(pull: 200, reduceMotion: true), 1)
        XCTAssertEqual(ProfileScrollMath.heroScale(pull: 200, reduceMotion: true), 1)
        // Refresh itself is not motion: the pull still arms and runs.
        XCTAssertEqual(ProfileScrollMath.pullProgress(pull: 84), 1)
        XCTAssertTrue(ProfileScrollMath.shouldRefresh(armed: true, pull: 84))
    }

    func testStickyHeaderBlurHoldsThroughTheWholeHeader() {
        // Safe area 59 + bar 44, fade 34 below: the hold is the header
        // itself, not the old fixed 0.45 that was already decaying
        // through the title band.
        let resting = ProfileScrollMath.headerSolidFraction(protectedHeight: 103, totalHeight: 137)
        XCTAssertEqual(resting, 103 / 137, accuracy: 0.001)
        XCTAssertGreaterThan(resting, 0.45)
        // Shelf pinned: safe area + bar + shelf held, only the strip
        // below the shelf fades.
        XCTAssertEqual(ProfileScrollMath.headerSolidFraction(protectedHeight: 157, totalHeight: 187),
                       157 / 187, accuracy: 0.001)
        // A fade always remains, and nonsense heights hold nothing.
        XCTAssertEqual(ProfileScrollMath.headerSolidFraction(protectedHeight: 200, totalHeight: 200), 0.95)
        XCTAssertEqual(ProfileScrollMath.headerSolidFraction(protectedHeight: 103, totalHeight: 0), 0)
        XCTAssertEqual(ProfileScrollMath.headerSolidFraction(protectedHeight: -10, totalHeight: 137), 0)
    }

    func testIdentityBottomInsetIsCountedOnce() {
        // In a tab RootView reserves the chrome, so the page adds only
        // optical clearance; where no container reserves it, the metrics
        // hand over the chrome plus that clearance. Either way the page
        // adds this one number -- no +64, no 96 pt margin of its own.
        let reserved = ShellChromeMetrics(bottomBarHeight: 70, accessoryHeight: 50,
                                          containerReservesOccupiedRegion: true, opticalClearance: 16)
        XCTAssertEqual(reserved.contentBottomInset, 16)
        let unreserved = ShellChromeMetrics(bottomBarHeight: 70, accessoryHeight: 50,
                                            containerReservesOccupiedRegion: false, opticalClearance: 16)
        XCTAssertEqual(unreserved.contentBottomInset, 136)
    }
}
