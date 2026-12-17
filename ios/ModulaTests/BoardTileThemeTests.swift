import XCTest
@testable import Modula

/// Board into Home (2026-12-17): wallpapers deleted, ambience moved
/// into the tiles. These pin the migration from a saved wallpaper name
/// to a tile theme, the per-tile gradient variation, and BoardStore's
/// theme persistence -- a saved Board must survive the change with its
/// widgets exactly as saved.
@MainActor
final class BoardTileThemeTests: XCTestCase {

    // MARK: Migration from wallpaper names

    func testMigrationMapsKnownWallpapers() {
        XCTAssertEqual(BoardTileTheme.migrated(fromWallpaper: "spectral"), .dusk)
        XCTAssertEqual(BoardTileTheme.migrated(fromWallpaper: "none"), .graphite)
        XCTAssertEqual(BoardTileTheme.migrated(fromWallpaper: "mesh.lagoon"), .ocean)
        XCTAssertEqual(BoardTileTheme.migrated(fromWallpaper: "mesh.nebula"), .dusk)
        XCTAssertEqual(BoardTileTheme.migrated(fromWallpaper: "mesh.midnight"), .dusk)
        XCTAssertEqual(BoardTileTheme.migrated(fromWallpaper: "mesh.lava"), .ember)
        XCTAssertEqual(BoardTileTheme.migrated(fromWallpaper: "mesh.sorbet"), .ember)
        XCTAssertEqual(BoardTileTheme.migrated(fromWallpaper: "mesh.citrus"), .forest)
        XCTAssertEqual(BoardTileTheme.migrated(fromWallpaper: "aurora"), .dusk)
        XCTAssertEqual(BoardTileTheme.migrated(fromWallpaper: "waves"), .ocean)
        XCTAssertEqual(BoardTileTheme.migrated(fromWallpaper: "rain"), .ocean)
        XCTAssertEqual(BoardTileTheme.migrated(fromWallpaper: "forest"), .forest)
        XCTAssertEqual(BoardTileTheme.migrated(fromWallpaper: "sunset"), .ember)
        XCTAssertEqual(BoardTileTheme.migrated(fromWallpaper: "snow"), .graphite)
    }

    func testMigrationRefusesNothingAndDefaultsToGraphite() {
        XCTAssertEqual(BoardTileTheme.migrated(fromWallpaper: "wallpaper-from-the-future"), .graphite)
        XCTAssertEqual(BoardTileTheme.migrated(fromWallpaper: "mesh.not-a-palette"), .graphite)
        XCTAssertEqual(BoardTileTheme.migrated(fromWallpaper: ""), .graphite)
    }

    // MARK: Per-tile variation

    func testOrientationIsStableAndInRange() {
        for seed in ["clock", "today", "quickActions", "glass", "section.board", ""] {
            let index = BoardTileAmbienceMath.orientationIndex(seed: seed)
            XCTAssertTrue((0..<BoardTileAmbienceMath.orientationCount).contains(index), seed)
            XCTAssertEqual(BoardTileAmbienceMath.orientationIndex(seed: seed), index, seed)
            let points = BoardTileAmbienceMath.endpoints(orientation: index)
            XCTAssertNotEqual(points.start.x, points.end.x, seed)
        }
    }

    func testThemesAreSubtle() {
        // A whisper, never a wallpaper: no stop may pass 0.25 opacity.
        for dark in [true, false] {
            let opacities = BoardTileTheme.stopOpacities(dark: dark)
            XCTAssertLessThanOrEqual(opacities.first, 0.25)
            XCTAssertLessThanOrEqual(opacities.second, opacities.first)
            XCTAssertGreaterThan(opacities.first, 0)
        }
    }

    // MARK: BoardStore theme

    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "BoardTileThemeTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    func testFreshStoreStartsOnGraphite() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = BoardStore(defaults: defaults, calendar: .current)
        XCTAssertEqual(store.tileTheme, .graphite)
    }

    func testSavedSpectralBoardSeedsDuskAndKeepsItsWidgets() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        var layout = BoardLayout.default
        layout.wallpaper = "spectral"
        let expectedWidgets = layout.pages.map(\.widgets.count)
        defaults.set(try JSONEncoder().encode(layout), forKey: "board.layout.v1")

        let store = BoardStore(defaults: defaults, calendar: .current)
        XCTAssertEqual(store.tileTheme, .dusk)
        // The layout itself is loaded exactly as saved: the migration
        // reads the wallpaper name, it never rewrites the Board.
        XCTAssertEqual(store.layout.wallpaper, "spectral")
        XCTAssertEqual(store.layout.pages.map(\.widgets.count), expectedWidgets)
    }

    func testSetTileThemePersistsAcrossStores() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = BoardStore(defaults: defaults, calendar: .current)
        store.setTileTheme(.ocean)
        XCTAssertEqual(store.tileTheme, .ocean)
        let reloaded = BoardStore(defaults: defaults, calendar: .current)
        XCTAssertEqual(reloaded.tileTheme, .ocean)
    }

    func testStoredThemeWinsOverWallpaperSeed() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        var layout = BoardLayout.default
        layout.wallpaper = "spectral"
        defaults.set(try JSONEncoder().encode(layout), forKey: "board.layout.v1")
        defaults.set(BoardTileTheme.forest.rawValue, forKey: "board.tileTheme.v1")
        let store = BoardStore(defaults: defaults, calendar: .current)
        XCTAssertEqual(store.tileTheme, .forest)
    }
}
