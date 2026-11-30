import XCTest
@testable import Modula

@MainActor
final class Round25Tests: XCTestCase {
    func testLevenshtein() {
        XCTAssertEqual(SettingsSearchSuggest.distance("privcy", "privacy"), 1)
        XCTAssertEqual(SettingsSearchSuggest.distance("theme", "theme"), 0)
        XCTAssertEqual(SettingsSearchSuggest.distance("", "abc"), 3)
    }

    func testSuggestionPicksClosestWord() {
        let words = ["privacy", "theme", "notifications", "storage"]
        XCTAssertEqual(SettingsSearchSuggest.suggestion(for: "privcy", in: words), "privacy")
        XCTAssertEqual(SettingsSearchSuggest.suggestion(for: "notifcations", in: words), "notifications")
        XCTAssertNil(SettingsSearchSuggest.suggestion(for: "theme", in: words), "exact words need no suggestion")
        XCTAssertNil(SettingsSearchSuggest.suggestion(for: "zz", in: words), "too short")
        XCTAssertNil(SettingsSearchSuggest.suggestion(for: "banana", in: words))
    }

    func testHighlightMarksEveryMatch() {
        let text = ModulaSearchHighlight.attributed("Dark mode and dark icons", query: "dark")
        let bold = text.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.count
        XCTAssertEqual(bold, 2)
        XCTAssertEqual(String(text.characters), "Dark mode and dark icons")
    }

    func testRegistrySearchUsesPrebuiltHaystacks() {
        XCTAssertEqual(SettingsRegistry.haystacks.count, SettingsRegistry.destinations.count)
        let all = SettingsRegistry.search(query: "a", includeDeveloper: true)
        XCTAssertFalse(all.isEmpty)
    }

    func testMolibooQuipsStartAfterThreePokes() {
        XCTAssertNil(MolibooQuips.line(forPoke: 2))
        XCTAssertEqual(MolibooQuips.line(forPoke: 3), MolibooQuips.lines[0])
        XCTAssertEqual(MolibooQuips.line(forPoke: 3 + MolibooQuips.lines.count), MolibooQuips.lines[0])
    }
}
