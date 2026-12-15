import SwiftUI
import XCTest
@testable import Modula

/// Round 7: even layouts — shared tokens, even grids, readable width.
final class Round7Tests: XCTestCase {
    // MARK: Tokens

    func testRadiusScaleIsOrderedAndConcentric() {
        XCTAssertLessThan(ModulaRadius.control, ModulaRadius.tile)
        XCTAssertLessThan(ModulaRadius.tile, ModulaRadius.card)
        XCTAssertLessThan(ModulaRadius.card, ModulaRadius.panel)
        XCTAssertEqual(ModulaRadius.concentric(outer: ModulaRadius.panel, inset: 8), 14)
        XCTAssertEqual(ModulaRadius.concentric(outer: 10, inset: 12), 4)
    }

    // MARK: Media grid

    func testMediaGridKeepsThreeColumnsOnEveryPhoneAtStandard() {
        // iPhone mini … Pro Max portrait widths.
        for width: CGFloat in [375, 390, 393, 402, 414, 430, 440] {
            XCTAssertEqual(ModulaGrid.mediaColumns(width: width), 3, "width \(width)")
        }
    }

    func testMediaGridAddsColumnsOnWideLayoutsAndHonoursSize() {
        XCTAssertGreaterThanOrEqual(ModulaGrid.mediaColumns(width: 820), 6)      // iPad portrait
        XCTAssertGreaterThan(ModulaGrid.mediaColumns(width: 932), ModulaGrid.mediaColumns(width: 430)) // landscape
        XCTAssertEqual(ModulaGrid.mediaColumns(width: 393, size: .large), 2)
        XCTAssertEqual(ModulaGrid.mediaColumns(width: 393, size: .compact), 4)
        XCTAssertEqual(ModulaGrid.mediaColumns(width: 393, accessibilitySize: true), 2)
        XCTAssertEqual(ModulaGrid.mediaColumns(width: 0), 3)
        XCTAssertLessThanOrEqual(ModulaGrid.mediaColumns(width: 4000, size: .compact), 8)
    }

    func testTilesAreSquareAndGuttersEqual() {
        let width: CGFloat = 393, count = 3, gutter: CGFloat = ModulaSpacing.mediaGutter
        let edge = ModulaGrid.tileEdge(width: width, columns: count, spacing: gutter)
        XCTAssertEqual(edge * CGFloat(count) + gutter * CGFloat(count - 1), width, accuracy: 0.001)
        let items = ModulaGrid.columns(count, spacing: gutter)
        XCTAssertEqual(items.count, count)
    }

    func testCardColumnsFitMinimumWidth() {
        XCTAssertEqual(ModulaGrid.cardColumns(width: 361, minimumCard: 150), 2)
        XCTAssertEqual(ModulaGrid.cardColumns(width: 800, minimumCard: 150), 4)
        XCTAssertEqual(ModulaGrid.cardColumns(width: 361, minimumCard: 150, accessibilitySize: true), 1)
        XCTAssertEqual(ModulaGrid.cardColumns(width: 120, minimumCard: 150), 1)
    }

    // MARK: Rows

    func testIconRowSeparatorStartsUnderTheTitle() {
        XCTAssertEqual(ModulaLayout.iconRowTextInset, ModulaLayout.iconTile + ModulaLayout.iconRowSpacing)
        XCTAssertEqual(ModulaLayout.iconRowTextInset, 42)
        XCTAssertGreaterThanOrEqual(ModulaLayout.iconRowHeight, CGFloat(ModulaLayout.minimumTouch))
    }

    func testLayoutPreferenceKeysAreNamespacedAndDistinct() {
        XCTAssertTrue(ModulaGridSize.storageKey.hasPrefix("layout."))
        XCTAssertTrue(ModulaReadableWidthPreference.storageKey.hasPrefix("layout."))
        XCTAssertNotEqual(ModulaGridSize.storageKey, ModulaReadableWidthPreference.storageKey)
        XCTAssertEqual(ModulaGridSize(rawValue: "standard"), .standard)
        XCTAssertEqual(Set(ModulaGridSize.allCases.map(\.title)).count, ModulaGridSize.allCases.count)
    }

    func testGridSizesAreStrictlyOrdered() {
        XCTAssertGreaterThan(ModulaGridSize.large.targetTile, ModulaGridSize.standard.targetTile)
        XCTAssertGreaterThan(ModulaGridSize.standard.targetTile, ModulaGridSize.compact.targetTile)
        for width: CGFloat in [375, 393, 440, 820, 1024] {
            XCTAssertLessThanOrEqual(ModulaGrid.mediaColumns(width: width, size: .large), ModulaGrid.mediaColumns(width: width))
            XCTAssertLessThanOrEqual(ModulaGrid.mediaColumns(width: width), ModulaGrid.mediaColumns(width: width, size: .compact))
        }
    }

    // MARK: Diagram picker (X find 466)

    func testDiagramCountsAreTheRealGridCounts() {
        let options = MediaGridDiagramOption.options(width: 393)
        XCTAssertEqual(options.map(\.size), ModulaGridSize.allCases)
        XCTAssertEqual(options.map(\.columns), [2, 3, 4])
        for width: CGFloat in [320, 375, 393, 440, 820, 1024] {
            for accessibility in [false, true] {
                for option in MediaGridDiagramOption.options(width: width, accessibilitySize: accessibility) {
                    XCTAssertEqual(option.columns,
                                   ModulaGrid.mediaColumns(width: width, size: option.size,
                                                           accessibilitySize: accessibility),
                                   "diagram must match the applied grid at \(width)")
                }
            }
        }
    }

    func testNoDiagramBeforeARealWidthAndCountsInWords() {
        XCTAssertTrue(MediaGridDiagramOption.options(width: 0).isEmpty,
                      "the width-0 fallback is three for every size; drawing it would lie")
        XCTAssertEqual(MediaGridDiagramOption(size: .large, columns: 2).countText, "2 columns")
        XCTAssertEqual(MediaGridDiagramOption(size: .large, columns: 1).countText, "1 column")
        XCTAssertEqual(MediaGridDiagramOption(size: .standard, columns: 3).accessibilityLabel,
                       "Standard, 3 columns at this width")
    }
}
