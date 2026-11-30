import XCTest
@testable import Modula

@MainActor
final class Round45Tests: XCTestCase {
    func testSortsBundledDrafts() throws {
        let registry = try XCTUnwrap(MolibooRegistryStore.bundled)
        let drafts = MolibooMarketplaceFacts.drafts(in: registry)
        try XCTSkipIf(drafts.count < 2, "Needs at least two draft Moliboos in the bundled registry")
        let byNumber = MolibooMarketSort.number.apply(drafts.shuffled())
        XCTAssertEqual(byNumber.map(\.number), byNumber.map(\.number).sorted())
        let byName = MolibooMarketSort.name.apply(drafts)
        for (a, b) in zip(byName, byName.dropFirst()) {
            XCTAssertNotEqual(a.name.localizedStandardCompare(b.name), .orderedDescending)
        }
        let byFamily = MolibooMarketSort.family.apply(drafts)
        XCTAssertEqual(byFamily.map(\.familyId), byFamily.map(\.familyId).sorted())
        XCTAssertEqual(Set(byFamily.map(\.id)), Set(drafts.map(\.id)))
    }

    func testSortMetadata() {
        XCTAssertEqual(MolibooMarketSort.allCases.count, 3)
        XCTAssertEqual(MolibooMarketSort(rawValue: "name"), .name)
        XCTAssertFalse(MolibooMarketSort.family.title.isEmpty)
    }

    func testChipAcceptsDot() {
        _ = ModulaChip(title: "Sprouts", selected: false, dot: .green) {}
        _ = ModulaChip(title: "All", selected: true, size: .small)
    }
}
