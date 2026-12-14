import XCTest
@testable import Modula

/// Modules Dock icon launcher (2026-12-11): the pure sectioning, the one
/// update definition, honest search, the account-switch purge gap and the
/// launch guard. No Recommended anything exists to test.
final class ModulesDockTests: XCTestCase {

    private func product(_ id: String, kind: String = "module", name: String? = nil,
                         latest: String? = "1.0.0", installable: Bool = true) -> CatalogueProduct {
        CatalogueProduct(moduleId: id, productKind: kind, name: name ?? id,
                         description: "", publisherId: "modula", publisherName: "Modula",
                         latestVersion: latest, status: "published", installable: installable,
                         platforms: ["ios"], betaClassification: nil, installability: nil)
    }

    private func library(_ count: Int) -> [CatalogueProduct] {
        (0..<count).map { product("m\($0)") }
    }

    // MARK: Section sets by size

    func testEmptyLibraryHasNoSections() {
        let data = ModulesDockSections.make(installed: [], pins: ["m0"], recents: ["m0"])
        XCTAssertFalse(data.showsPinned)
        XCTAssertFalse(data.showsRecentBand)
        XCTAssertFalse(data.showsAll)
    }

    func testSmallLibraryIsOneGridNoAllNoRecentBand() {
        for count in [2, 8] {
            let data = ModulesDockSections.make(installed: library(count), pins: [],
                                                recents: ["m0", "m1"])
            XCTAssertFalse(data.showsPinned, "\(count): unpinned labelled Pinned")
            XCTAssertFalse(data.showsRecentBand, "\(count): recent band repeats the grid")
            XCTAssertFalse(data.showsAll, "\(count): All under the threshold")
        }
    }

    func testSmallLibraryWithPinsShowsPinnedButNoAll() {
        let data = ModulesDockSections.make(installed: library(3), pins: ["m1"], recents: ["m0"])
        XCTAssertTrue(data.showsPinned)
        XCTAssertEqual(data.pinned.map(\.moduleId), ["m1"])
        XCTAssertFalse(data.showsAll)
        XCTAssertFalse(data.showsRecentBand)
    }

    func testLargeLibraryEarnsEverySection() {
        for count in [9, 30] {
            let data = ModulesDockSections.make(installed: library(count), pins: ["m2"],
                                                recents: ["m0"])
            XCTAssertTrue(data.showsPinned)
            XCTAssertTrue(data.showsRecentBand)
            XCTAssertTrue(data.showsAll)
        }
    }

    func testLargeLibraryWithoutPinsInventsNoPinned() {
        let data = ModulesDockSections.make(installed: library(12), pins: [], recents: [])
        XCTAssertFalse(data.showsPinned)
        XCTAssertFalse(data.showsRecentBand)
        XCTAssertTrue(data.showsAll)
    }

    // MARK: Pins and recents

    func testPinOrderKeptDeadAndDuplicatePinsDropped() {
        let data = ModulesDockSections.make(installed: library(10),
                                            pins: ["m5", "gone", "m2", "m5"], recents: [])
        XCTAssertEqual(data.pinned.map(\.moduleId), ["m5", "m2"])
    }

    func testPinnedPreviewCapIsEight() {
        XCTAssertEqual(ModulesDockSectionData.pinnedPreviewCount, 8)
        let data = ModulesDockSections.make(installed: library(12),
                                            pins: (0..<10).map { "m\($0)" }, recents: [])
        XCTAssertEqual(data.pinned.count, 10)
        XCTAssertEqual(Array(data.pinned.prefix(ModulesDockSectionData.pinnedPreviewCount)).count, 8)
    }

    func testRecentsTimeOrderMaxFourInstalledOnlyPinnedIncluded() {
        let data = ModulesDockSections.make(
            installed: library(10), pins: ["m1"],
            recents: ["m1", "not-installed", "m3", "m2", "m4", "m5"])
        XCTAssertEqual(data.recents.map(\.moduleId), ["m1", "m3", "m2", "m4"])
    }

    // MARK: Categories

    func testOneKindNoFoldersMeansNoCategoryTiles() {
        XCTAssertTrue(ModulesDockSections.categoryGroups(installed: library(10),
                                                          folders: []).isEmpty)
    }

    func testCategoryTilesOnlyForPresentKindsAndFoldersWithRealCounts() {
        let installed = [product("a"), product("b"), product("g1", kind: "game")]
        let folders = [ModulesDockFolder(id: "f1", name: "Work", moduleIDs: ["a", "gone"]),
                       ModulesDockFolder(id: "f2", name: "Empty", moduleIDs: ["gone"])]
        let groups = ModulesDockSections.categoryGroups(installed: installed, folders: folders)
        XCTAssertEqual(groups.map(\.title), ["Games", "Modules", "Work"])
        XCTAssertEqual(groups.map { $0.members.count }, [1, 2, 1])
        XCTAssertEqual(groups.last?.filter, .folder(id: "f1", name: "Work"))
    }

    func testFolderTileExistsEvenWithOneKind() {
        let groups = ModulesDockSections.categoryGroups(
            installed: library(10),
            folders: [ModulesDockFolder(id: "f1", name: "Work", moduleIDs: ["m0", "m1"])])
        XCTAssertEqual(groups.map(\.title), ["Work"])
    }

    // MARK: One update definition

    func testHasUpdateMatchesHubUpdates() {
        let older = product("older", latest: "2.0.0")
        let equal = product("equal", latest: "1.0.0")
        let noLatest = product("noLatest", latest: nil)
        let noVersion = product("noVersion", latest: "2.0.0")
        let statusOnly = product("statusOnly", latest: "1.0.0")
        let installations: [String: ModuleInstallation] = [
            "older": .init(moduleId: "older", status: "enabled", version: "1.0.0"),
            "equal": .init(moduleId: "equal", status: "enabled", version: "1.0.0"),
            "noLatest": .init(moduleId: "noLatest", status: "enabled", version: "1.0.0"),
            "noVersion": .init(moduleId: "noVersion", status: "enabled", version: nil),
            // The old panel definition: server status alone, versions equal.
            "statusOnly": .init(moduleId: "statusOnly", status: "updateAvailable", version: "1.0.0"),
        ]
        let all = [older, equal, noLatest, noVersion, statusOnly]
        XCTAssertEqual(all.filter { ProductHubCatalogue.hasUpdate($0, installations: installations) }
                           .map(\.moduleId), ["older"])
        XCTAssertEqual(ProductHubCatalogue.updates(products: all, installations: installations)
                           .map(\.moduleId), ["older"])
        XCTAssertFalse(ProductHubCatalogue.hasUpdate(older, installations: [:]))
    }

    // MARK: Search

    func testSearchInstalledBeforeAvailablePlaceholdersExcludedDiacritics() {
        let mine = product("cafe", name: "Café Notes")
        let available = product("cafe2", name: "Cafe Timer")
        let placeholder = product("cafe3", name: "Cafe Soon", installable: false)
        let results = ModulesDockSections.search(
            installed: [mine], products: [mine, available, placeholder],
            installedIDs: ["cafe"], query: "cafe")
        XCTAssertEqual(results.yours.map(\.moduleId), ["cafe"])
        XCTAssertEqual(results.available.map(\.moduleId), ["cafe2"])
    }

    // MARK: Purge and launch guard

    func testDockLayoutKeysArePurgedOnAccountSwitch() {
        for key in ["modules.dock.pinned.v1", "modules.dock.order.v1", "modules.dock.folders.v1"] {
            XCTAssertTrue(AccountScopedDefaultsPurge.accountKeys.contains(key), key)
        }
        XCTAssertFalse(AccountScopedDefaultsPurge.accountKeys.contains("modules.dock.sort.v1"))
    }

    func testOnlyRunnableInstallationsLaunch() {
        func decision(_ status: String?) -> ModulesDockLaunch {
            ModulesDockLaunch.decision(
                installation: status.map { ModuleInstallation(moduleId: "m", status: $0, version: "1.0.0") })
        }
        XCTAssertEqual(decision("enabled"), .launch)
        XCTAssertEqual(decision("updateAvailable"), .launch)
        for status in ["installedDisabled", "disabled", "installing", "updating",
                       "permissionReview", "somethingNew"] {
            XCTAssertEqual(decision(status), .detail, status)
        }
        XCTAssertEqual(decision(nil), .detail)
    }

    func testStatusCaptions() {
        func caption(_ status: String) -> String? {
            ModulesDockLaunch.statusCaption(
                installation: ModuleInstallation(moduleId: "m", status: status, version: nil))
        }
        XCTAssertNil(caption("enabled"))
        XCTAssertEqual(caption("installedDisabled"), "Disabled")
        XCTAssertEqual(caption("installing"), "Installing…")
        XCTAssertNil(caption("somethingNew"))
        XCTAssertNil(ModulesDockLaunch.statusCaption(installation: nil))
    }

    // MARK: Section-aware drag-to-arrange (review B1)

    /// The B1 regression: pin order and the All custom order disagree, and
    /// one drag in the Pinned grid used to reset the whole pin order to
    /// the All order. A pinned drag reorders pins from the pin order on
    /// screen, and leaves the custom order exactly as it was.
    func testPinnedDragReordersPinsOnlyNeverResetsToAllOrder() {
        let pins = ["m3", "m0", "m2"]
        let order = ["m0", "m1", "m2", "m3", "m4"]
        let result = ModulesDockPrefs.arrange(section: .pinned, dragged: "m3", onto: "m0",
                                              pins: pins, order: order, installed: order)
        XCTAssertEqual(result?.pins, ["m0", "m3", "m2"])
        XCTAssertNotEqual(result?.pins, order.filter(pins.contains),
                          "pin order reset to the All custom order")
        XCTAssertEqual(result?.order, order, "a Pinned drag touched the custom order")
    }

    /// The mirror: dragging between two pinned modules in All is a custom-order
    /// drag. The pin order the user made stays theirs.
    func testCustomDragBetweenPinnedModulesLeavesPinOrderUntouched() {
        let pins = ["m3", "m0", "m2"]
        let order = ["m0", "m1", "m2", "m3", "m4"]
        let result = ModulesDockPrefs.arrange(section: .custom(visible: order),
                                              dragged: "m3", onto: "m0",
                                              pins: pins, order: order, installed: order)
        XCTAssertEqual(result?.order, ["m3", "m0", "m1", "m2", "m4"])
        XCTAssertEqual(result?.pins, pins, "an All drag rewrote the pin order")
    }

    /// A folder, or a small library's unpinned rest: only the ids on
    /// screen move, into the slots they already held. Modules nobody saw
    /// — pins included — keep their places in the full custom order.
    func testPartialGridDragArrangesOnlyWhatIsShown() {
        let result = ModulesDockPrefs.arrange(
            section: .custom(visible: ["b", "d"]), dragged: "d", onto: "b",
            pins: ["a", "c"], order: ["a", "b", "c", "d", "e", "gone"],
            installed: ["a", "b", "c", "d", "e"])
        XCTAssertEqual(result?.order, ["a", "d", "c", "b", "e", "gone"])
        XCTAssertEqual(result?.pins, ["a", "c"])
    }

    /// A drop the section cannot honour is refused, not accepted and
    /// ignored: an unpinned tile on Pinned, a pinned tile outside the
    /// folder on screen, a tile on itself.
    func testDropOutsideItsSectionIsRefused() {
        let pins = ["a", "c"]
        let order = ["a", "b", "c", "d"]
        XCTAssertNil(ModulesDockPrefs.arrange(section: .pinned, dragged: "b", onto: "a",
                                              pins: pins, order: order, installed: order))
        XCTAssertNil(ModulesDockPrefs.arrange(section: .custom(visible: ["b", "d"]),
                                              dragged: "a", onto: "b",
                                              pins: pins, order: order, installed: order))
        XCTAssertNil(ModulesDockPrefs.arrange(section: .pinned, dragged: "a", onto: "a",
                                              pins: pins, order: order, installed: order))
    }

    /// 2026-12-14: a downloadable module without registry art was hidden
    /// outright, so Discover could look empty while something real was
    /// there. Art first, then the rest, three at most, nothing invented.
    func testExplorePutsArtFirstAndHidesNoDownloadableModule() {
        let products = library(5)
        let art: Set<String> = ["m2", "m4"]
        XCTAssertEqual(ModulesDockSections.explore(products) { art.contains($0.moduleId) }
                        .map(\.moduleId),
                       ["m2", "m4", "m0"])
        XCTAssertEqual(ModulesDockSections.explore(products) { _ in false }.map(\.moduleId),
                       ["m0", "m1", "m2"], "No art anywhere still shows what is downloadable")
        XCTAssertTrue(ModulesDockSections.explore([]) { _ in true }.isEmpty,
                      "Nothing downloadable, nothing shown")
        XCTAssertEqual(ModulesDockSections.explore(library(1)) { _ in false }.count, 1)
    }
}
