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
        spatial.openDock(.half)
        XCTAssertTrue(spatial.isDockOpen)
        spatial.openProfile(.me)
        XCTAssertTrue(spatial.isProfileOpen)
        XCTAssertFalse(spatial.isDockOpen)
        XCTAssertEqual(spatial.dockState, .collapsed)
        XCTAssertTrue(spatial.lastTransition.replaced)
        XCTAssertEqual(spatial.lastTransition.from, .dock(.half))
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

    // MARK: Dock states

    func testDockRaisesAndLowersThroughThreeStates() {
        let spatial = SpatialNavigationCoordinator()
        spatial.raiseDock()
        XCTAssertEqual(spatial.dockState, .half)
        spatial.raiseDock()
        XCTAssertEqual(spatial.dockState, .expanded)
        spatial.raiseDock()
        XCTAssertEqual(spatial.dockState, .expanded)
        spatial.lowerDock()
        XCTAssertEqual(spatial.dockState, .half)
        spatial.lowerDock()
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

    func testDockSettleFollowsVelocityAndDistance() {
        let container: CGFloat = 800
        // Slow short drag up from collapsed stays collapsed.
        XCTAssertEqual(SpatialNavigationCoordinator.settledDock(from: .collapsed, translation: -40, predicted: -60, container: container), .collapsed)
        // Drag up past half lands on half.
        XCTAssertEqual(SpatialNavigationCoordinator.settledDock(from: .collapsed, translation: -330, predicted: -360, container: container), .half)
        // Strong flick up from half expands.
        XCTAssertEqual(SpatialNavigationCoordinator.settledDock(from: .half, translation: -60, predicted: -420, container: container), .expanded)
        // Flick down from expanded collapses past half.
        XCTAssertEqual(SpatialNavigationCoordinator.settledDock(from: .expanded, translation: 120, predicted: 900, container: container), .collapsed)
        // Small drag down from expanded stays expanded.
        XCTAssertEqual(SpatialNavigationCoordinator.settledDock(from: .expanded, translation: 30, predicted: 50, container: container), .expanded)
    }

    func testDockHeightsAreOrdered() {
        let c: CGFloat = 900
        XCTAssertEqual(SpatialNavigationCoordinator.dockHeight(for: .collapsed, container: c), 0)
        XCTAssertLessThan(SpatialNavigationCoordinator.dockHeight(for: .half, container: c),
                          SpatialNavigationCoordinator.dockHeight(for: .expanded, container: c))
        XCTAssertLessThan(SpatialNavigationCoordinator.dockHeight(for: .expanded, container: c), c)
    }

    func testDockHalfHeightFollowsMeasuredContent() {
        let c: CGFloat = 900
        // Few modules: half is the measured content height, not 46 % of the screen.
        XCTAssertEqual(SpatialNavigationCoordinator.dockHeight(for: .half, container: c, contentHeight: 280), 280)
        // Many modules: half caps at 46 %.
        XCTAssertEqual(SpatialNavigationCoordinator.dockHeight(for: .half, container: c, contentHeight: 900), 414)
        // Unknown content: the old 46 % fallback.
        XCTAssertEqual(SpatialNavigationCoordinator.dockHeight(for: .half, container: c), 414)
        // Expanded ignores the measured half height.
        XCTAssertEqual(SpatialNavigationCoordinator.dockHeight(for: .expanded, container: c, contentHeight: 280), 792)
    }

    func testDockSettleUsesMeasuredHalfHeight() {
        let c: CGFloat = 900
        // Drag to 300 with a 280 pt half settles on half, not collapsed.
        XCTAssertEqual(
            SpatialNavigationCoordinator.settledDock(from: .collapsed, translation: -300, predicted: -300,
                                                     container: c, contentHeight: 280),
            .half)
    }

    // MARK: Horizontal settle

    func testHorizontalSettleUsesProjectedEndForFlicks() {
        XCTAssertTrue(SpatialNavigationCoordinator.settlesOpen(progress: 0.2, predicted: 0.9))
        XCTAssertFalse(SpatialNavigationCoordinator.settlesOpen(progress: 0.8, predicted: 0.1))
        XCTAssertTrue(SpatialNavigationCoordinator.settlesOpen(progress: 0.6, predicted: 0.65))
        XCTAssertFalse(SpatialNavigationCoordinator.settlesOpen(progress: 0.4, predicted: 0.45))
    }

    func testProgressFromTrailingAndLeadingEdges() {
        // Profile: finger moves left from the right edge.
        XCTAssertEqual(SpatialNavigationCoordinator.progress(translation: -200, width: 400, startOpen: false, fromTrailing: true), 0.5, accuracy: 0.001)
        // Dismissing: finger moves right.
        XCTAssertEqual(SpatialNavigationCoordinator.progress(translation: 100, width: 400, startOpen: true, fromTrailing: true), 0.75, accuracy: 0.001)
        // Sidebar: finger moves right from the left edge. Clamped.
        XCTAssertEqual(SpatialNavigationCoordinator.progress(translation: 900, width: 400, startOpen: false, fromTrailing: false), 1)
        XCTAssertEqual(SpatialNavigationCoordinator.progress(translation: 50, width: 0, startOpen: false, fromTrailing: false), 0)
    }

    func testSheetGeometryLeavesANarrowHomeStrip() {
        // Profile sheet and sidebar deliberately cover 95% of the width (Andy, Nov 2026),
        // leaving a ~20 pt strip of Home visible on a 402 pt iPhone.
        let width = SpatialSheetMetrics.sheetWidth(for: 402)
        let gutter = 402 - width
        XCTAssertEqual(width / 402, 0.95, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(gutter, 16)
        XCTAssertLessThanOrEqual(gutter, 24)
        XCTAssertGreaterThanOrEqual(SpatialSheetMetrics.cornerRadius, 28)
        XCTAssertLessThanOrEqual(SpatialSheetMetrics.cornerRadius, 36)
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
        spatial.openDock(.half)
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
        SpatialRecents.note(.home(.following), defaults: defaults)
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
    func testDefaultsOnInDebugAndFollowsTheLabsSwitch() {
        let defaults = UserDefaults(suiteName: "SpatialFeatureFlagTests")!
        defaults.removePersistentDomain(forName: "SpatialFeatureFlagTests")
        #if DEBUG
        XCTAssertTrue(SpatialNavigationFeature.defaultValue)
        XCTAssertTrue(SpatialNavigationFeature.enabled(defaults: defaults))
        #else
        XCTAssertFalse(SpatialNavigationFeature.defaultValue)
        #endif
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
        XCTAssertEqual(spatial.searchState, .full, "Opening lands on full + focused")
        XCTAssertFalse(spatial.isHome)
    }

    func testOpeningSearchClosesDockSidebarAndProfile() {
        let spatial = SpatialNavigationCoordinator()
        spatial.openDock(.half)
        spatial.openSearch()
        XCTAssertTrue(spatial.isSearchOpen)
        XCTAssertFalse(spatial.isDockOpen)
        spatial.openProfile(.me)
        XCTAssertTrue(spatial.isProfileOpen)
        XCTAssertFalse(spatial.isSearchOpen)
        spatial.openSearch(.peek)
        XCTAssertTrue(spatial.isSearchOpen)
        XCTAssertFalse(spatial.isProfileOpen)
        XCTAssertEqual(spatial.searchState, .peek)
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

    func testSetSearchDoesNotRefocus() {
        let spatial = SpatialNavigationCoordinator()
        spatial.openSearch()
        let token = spatial.searchFocusToken
        spatial.setSearch(.peek)
        XCTAssertEqual(spatial.searchFocusToken, token, "Detent changes must not steal focus back")
        XCTAssertEqual(spatial.searchState, .peek)
    }

    // MARK: Detent math

    func testSearchHeights() {
        let c: CGFloat = 852
        // Peek caps at 55 %.
        XCTAssertEqual(SpatialNavigationCoordinator.searchHeight(for: .peek, container: c), 469)
        XCTAssertEqual(SpatialNavigationCoordinator.searchHeight(for: .peek, container: c, contentHeight: 300), 300)
        XCTAssertEqual(SpatialNavigationCoordinator.searchHeight(for: .peek, container: c, contentHeight: 900), 469)
        // Full is 92 % or the space above the keyboard, whichever is smaller.
        XCTAssertEqual(SpatialNavigationCoordinator.searchHeight(for: .full, container: c), 784)
        XCTAssertEqual(SpatialNavigationCoordinator.searchHeight(for: .full, container: c, keyboardHeight: 350), 502)
    }

    func testSearchSettle() {
        let c: CGFloat = 852
        // Drag down from peek expands to full.
        XCTAssertEqual(SpatialNavigationCoordinator.settledSearch(from: .peek, translation: 200, predicted: 220, container: c), .full)
        // Small drag down from peek stays peek.
        XCTAssertEqual(SpatialNavigationCoordinator.settledSearch(from: .peek, translation: 40, predicted: 50, container: c), .peek)
        // Drag up from full shrinks to peek.
        XCTAssertEqual(SpatialNavigationCoordinator.settledSearch(from: .full, translation: -200, predicted: -220, container: c), .peek)
        // Strong flick up from peek dismisses (nil = melts back into the island).
        XCTAssertNil(SpatialNavigationCoordinator.settledSearch(from: .peek, translation: -120, predicted: -400, container: c))
        // Small drag up from peek stays peek.
        XCTAssertEqual(SpatialNavigationCoordinator.settledSearch(from: .peek, translation: -30, predicted: -40, container: c), .peek)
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
}
