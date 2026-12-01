import XCTest
@testable import Modula

@MainActor
final class Round51Tests: XCTestCase {
    func testSavedEmptyCopy() {
        XCTAssertEqual(SavedView.emptyMessage(query: "cats", mediaOnly: true, folder: "Trips"), "No saved posts match “cats”.")
        XCTAssertEqual(SavedView.emptyMessage(query: "", mediaOnly: true, folder: "Trips"), "No photos or videos in “Trips” yet.")
        XCTAssertEqual(SavedView.emptyMessage(query: "", mediaOnly: true, folder: nil), "No saved posts with photos or videos yet.")
        XCTAssertTrue(SavedView.emptyMessage(query: "", mediaOnly: false, folder: "Trips").hasPrefix("Nothing in “Trips”"))
    }

    func testFolderCountsOnePass() {
        let counts = SavedFolderStore.counts(of: ["a", "b", "c"], assignments: ["a": "Trips", "c": "Trips", "z": "Food"])
        XCTAssertEqual(counts, ["Trips": 2])
    }
}
