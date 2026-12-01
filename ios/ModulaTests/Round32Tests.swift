import XCTest
@testable import Modula

@MainActor
final class Round32Tests: XCTestCase {
    func testWallpaperOptionsCoverEveryStyle() {
        let ids = BoardWallpaperOption.all.map(\.id)
        XCTAssertEqual(ids.first, "spectral")
        XCTAssertEqual(ids.last, "none")
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(ids.count, 2 + ModulaMeshPalette.allCases.count + NatureWallpaperView.Kind.allCases.count)
        for id in ids { XCTAssertFalse(BoardWallpaperSwatch.colors(id).isEmpty, id) }
    }

    func testCategoryCountsMatchFilter() {
        for c in BoardWidgetCategory.allCases {
            let expected = c == .all ? BoardWidgetKind.allCases.count : BoardWidgetKind.allCases.filter { $0.category == c }.count
            XCTAssertEqual(BoardGalleryFacts.categoryCounts[c] ?? 0, expected, c.rawValue)
        }
    }

    func testOnBoardCount() {
        let layout = BoardLayout(pages: [
            BoardPage(name: "One", widgets: [BoardWidget(kind: .clock, size: .small), BoardWidget(kind: .notes, size: .small)]),
            BoardPage(name: "Two", widgets: [BoardWidget(kind: .clock, size: .medium)]),
        ])
        XCTAssertEqual(BoardGalleryFacts.onBoardCount(.clock, in: layout), 2)
        XCTAssertEqual(BoardGalleryFacts.onBoardCount(.notes, in: layout), 1)
        XCTAssertEqual(BoardGalleryFacts.onBoardCount(.water, in: layout), 0)
    }
}
