import XCTest
@testable import Modula

/// Shared-sheet step 1: `ModulaSheet` v2 sizing rules.
final class SharedSheetTests: XCTestCase {
    // MARK: Sizing -> detents

    func testSizingDetents() {
        XCTAssertEqual(ModulaSheetSizing.content().detents, [.content])
        XCTAssertEqual(ModulaSheetSizing.content(maxHeight: .medium).detents, [.content])
        XCTAssertEqual(ModulaSheetSizing.form.detents, [.medium, .large])
        XCTAssertEqual(ModulaSheetSizing.card.detents, [.content])
        XCTAssertEqual(ModulaSheetSizing.full.detents, [.large])
        XCTAssertEqual(ModulaSheetSizing.custom([.compact, .medium]).detents, [.compact, .medium])
        XCTAssertEqual(ModulaSheetSizing.custom([]).detents, [.large])
    }

    func testSizingContentCaps() {
        XCTAssertEqual(ModulaSheetSizing.content().contentCapFraction, 1.0, accuracy: 0.001)
        XCTAssertEqual(ModulaSheetSizing.content(maxHeight: .medium).contentCapFraction, 0.5, accuracy: 0.001)
        XCTAssertEqual(ModulaSheetSizing.card.contentCapFraction, 0.5, accuracy: 0.001)
        XCTAssertEqual(ModulaSheetSizing.form.contentCapFraction, 1.0, accuracy: 0.001)
        XCTAssertEqual(ModulaSheetSizing.full.contentCapFraction, 1.0, accuracy: 0.001)
        XCTAssertEqual(ModulaSheetSizing.custom([.compact, .medium, .large]).contentCapFraction, 1.0, accuracy: 0.001)
        XCTAssertEqual(ModulaSheetSizing.custom([.compact]).contentCapFraction, 0.3, accuracy: 0.001)
        XCTAssertEqual(ModulaSheetSizing.custom([]).contentCapFraction, 1.0, accuracy: 0.001)
    }

    func testPresetFoldsIntoSizing() {
        XCTAssertEqual(ModulaSheetPreset.form.sizing, .form)
        XCTAssertEqual(ModulaSheetPreset.card.sizing, .card)
        XCTAssertEqual(ModulaSheetPreset.full.sizing, .full)
    }

    // MARK: Measured height

    /// iPhone 18 Pro screen: 956 pt tall; chrome allowance 54 (20 indicator + 34 safe area).
    func testContentHeightMeasuresShortContent() {
        let height = ModulaSheetMetrics.contentDetentHeight(measured: 200, capFraction: 1.0, screenHeight: 956, chromeAllowance: 54)
        XCTAssertEqual(height, 254, accuracy: 0.001)
    }

    func testContentHeightClampsToCap() {
        let height = ModulaSheetMetrics.contentDetentHeight(measured: 800, capFraction: 0.5, screenHeight: 956, chromeAllowance: 54)
        XCTAssertEqual(height, 478, accuracy: 0.001)
    }

    func testContentHeightFloorsEmptyContent() {
        let height = ModulaSheetMetrics.contentDetentHeight(measured: 0, capFraction: 1.0, screenHeight: 956, chromeAllowance: 54)
        XCTAssertEqual(height, ModulaSheetMetrics.minimumSheetHeight, accuracy: 0.001)
    }

    func testContentHeightFallsBackToMediumBeforeMeasurement() {
        let height = ModulaSheetMetrics.contentDetentHeight(measured: nil, capFraction: 1.0, screenHeight: 956, chromeAllowance: 54)
        XCTAssertEqual(height, 532, accuracy: 0.001)
    }

    // MARK: Small-phone / accessibility-size rule

    func testCompactDroppedOnSmallPhones() {
        XCTAssertEqual(
            ModulaSheetMetrics.effectiveDetents([.compact, .medium, .large], screenHeight: 700, dynamicTypeSize: .large),
            [.medium, .large])
    }

    func testCompactDroppedAtAccessibilitySizes() {
        XCTAssertEqual(
            ModulaSheetMetrics.effectiveDetents([.compact, .medium, .large], screenHeight: 956, dynamicTypeSize: .accessibility1),
            [.medium, .large])
        XCTAssertEqual(
            ModulaSheetMetrics.effectiveDetents([.compact, .medium, .large], screenHeight: 956, dynamicTypeSize: .accessibility5),
            [.medium, .large])
    }

    func testCompactKeptAtDefaultSizeOnTallPhones() {
        XCTAssertEqual(
            ModulaSheetMetrics.effectiveDetents([.compact, .medium, .large], screenHeight: 956, dynamicTypeSize: .large),
            [.compact, .medium, .large])
    }

    func testCompactOnlyFallsBackToMedium() {
        XCTAssertEqual(
            ModulaSheetMetrics.effectiveDetents([.compact], screenHeight: 700, dynamicTypeSize: .large),
            [.medium])
    }

    func testNonCompactSetsUnaffectedByTheRule() {
        XCTAssertEqual(
            ModulaSheetMetrics.effectiveDetents([.medium, .large], screenHeight: 700, dynamicTypeSize: .accessibility3),
            [.medium, .large])
    }
}
