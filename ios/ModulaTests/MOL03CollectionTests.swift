import XCTest
@testable import Modula

@MainActor
final class MOL03CollectionTests: XCTestCase {
    func testCollectionCoversAll25Originals() {
        XCTAssertEqual(MolibooCosmetics.originals.count, 25)
        XCTAssertEqual(Set(MolibooCosmetics.originals).count, 25)
        XCTAssertTrue(MolibooRegistry.available3D.allSatisfy { MolibooCosmetics.originals.contains($0.id) })
    }
}

/// Screen customisation slice 1: Collections sort/search and the Saved
/// folder rename / clear-filters rules. Pure values only — no store, no
/// defaults, no account data.
@MainActor
final class ScreenCollectionsCustomiseTests: XCTestCase {
    private func collection(
        _ id: String,
        name: String,
        updated: TimeInterval,
        posts: Int = 0,
        isDefault: Bool = false
    ) -> ModulaCollection {
        ModulaCollection(
            id: id,
            name: name,
            storage: .local,
            itemIDs: (0..<posts).map { "\(id)-post-\($0)" },
            createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: updated),
            isDefault: isDefault
        )
    }

    private func ids(_ collections: [ModulaCollection], query: String = "", sort: CollectionsSort) -> [String] {
        CollectionsListPresentation.visible(collections, query: query, sort: sort).map(\.id)
    }

    func testRecentlyUpdatedKeepsDefaultFirstAndBreaksTiesByNameThenID() {
        let collections = [
            collection("b", name: "Trips", updated: 100),
            collection("saved", name: "Saved", updated: 1, isDefault: true),
            collection("c", name: "Food", updated: 100),
            collection("a", name: "food", updated: 100),
            collection("new", name: "Zines", updated: 200),
        ]
        XCTAssertEqual(ids(collections, sort: .recentlyUpdated), ["saved", "new", "a", "c", "b"])
    }

    func testNameSortIsCaseInsensitiveWithDefaultFirst() {
        let collections = [
            collection("z", name: "zines", updated: 300),
            collection("saved", name: "Zzz Saved", updated: 1, isDefault: true),
            collection("f2", name: "Food", updated: 100),
            collection("f1", name: "food", updated: 200),
            collection("a", name: "Art", updated: 1),
        ]
        XCTAssertEqual(ids(collections, sort: .name), ["saved", "a", "f1", "f2", "z"])
    }

    func testMostPostsThenRecentlyUpdatedThenName() {
        let collections = [
            collection("saved", name: "Saved", updated: 1, posts: 0, isDefault: true),
            collection("few", name: "Art", updated: 900, posts: 1),
            collection("old", name: "Food", updated: 100, posts: 5),
            collection("trips", name: "Trips", updated: 200, posts: 5),
            collection("books", name: "Books", updated: 200, posts: 5),
        ]
        XCTAssertEqual(ids(collections, sort: .mostPosts), ["saved", "books", "trips", "old", "few"])
    }

    func testSearchTrimsAndIgnoresCaseAndDiacritics() {
        let collections = [
            collection("saved", name: "Saved", updated: 1, isDefault: true),
            collection("cafe", name: "Café stops", updated: 100),
            collection("food", name: "Food", updated: 200),
        ]
        XCTAssertEqual(ids(collections, query: "  CAFE ", sort: .name), ["cafe"])
        XCTAssertEqual(ids(collections, query: "saved", sort: .mostPosts), ["saved"])
        XCTAssertEqual(ids(collections, query: "nothing here", sort: .recentlyUpdated), [])
        XCTAssertEqual(ids(collections, query: "   ", sort: .recentlyUpdated), ["saved", "food", "cafe"])
    }

    func testUnknownStoredSortFallsBackToRecentlyUpdated() {
        XCTAssertEqual(CollectionsSort.resolved("popularity"), .recentlyUpdated)
        XCTAssertEqual(CollectionsSort.resolved(""), .recentlyUpdated)
        XCTAssertEqual(CollectionsSort.resolved(CollectionsSort.name.rawValue), .name)
        XCTAssertEqual(CollectionsSort.resolved(CollectionsSort.mostPosts.rawValue), .mostPosts)
    }

    func testFolderRenameMovesEveryAssignmentAndKeepsOrder() {
        let outcome = SavedFolderStore.renamed(
            folders: ["Trips", "Food", "Books"],
            assignments: ["p1": "Food", "p2": "Trips", "p3": "Food"],
            from: "Food",
            to: "  Recipes  "
        )
        XCTAssertEqual(outcome, .renamed(
            name: "Recipes",
            folders: ["Trips", "Recipes", "Books"],
            assignments: ["p1": "Recipes", "p2": "Trips", "p3": "Recipes"]
        ))
    }

    func testFolderRenameCollisionIsRefusedByName() {
        let folders = ["Trips", "Food"]
        let assignments = ["p1": "Food"]
        // Case-insensitive, like create: the old rename compared exactly,
        // so "trips" beside "Trips" slipped through.
        XCTAssertEqual(
            SavedFolderStore.renamed(folders: folders, assignments: assignments, from: "Food", to: "trips"),
            .collision(existing: "Trips")
        )
        XCTAssertEqual(SavedFolderStore.collidingFolder(folders: folders, renaming: "Food", to: " TRIPS "), "Trips")
        // Its own name in different case is not a collision.
        XCTAssertNil(SavedFolderStore.collidingFolder(folders: folders, renaming: "Food", to: "food"))
        XCTAssertEqual(
            SavedFolderStore.renamed(folders: folders, assignments: assignments, from: "Food", to: "food"),
            .renamed(name: "food", folders: ["Trips", "food"], assignments: ["p1": "food"])
        )
    }

    func testFolderRenameRejectsEmptyAndMissingAndChecksAfterTruncation() {
        XCTAssertEqual(
            SavedFolderStore.renamed(folders: ["Food"], assignments: [:], from: "Food", to: "   "),
            .invalid
        )
        XCTAssertEqual(
            SavedFolderStore.renamed(folders: ["Food"], assignments: [:], from: "Gone", to: "Recipes"),
            .missing
        )
        let long = String(repeating: "a", count: 32)
        XCTAssertEqual(
            SavedFolderStore.renamed(folders: [long, "Food"], assignments: [:], from: "Food", to: long + "extra"),
            .collision(existing: long)
        )
    }

    func testClearFiltersAppearsForAnyActiveFilterOnly() {
        XCTAssertFalse(SavedView.hasActiveFilters(query: "", mediaOnly: false, folder: nil))
        XCTAssertFalse(SavedView.hasActiveFilters(query: "   ", mediaOnly: false, folder: nil))
        XCTAssertTrue(SavedView.hasActiveFilters(query: "cats", mediaOnly: false, folder: nil))
        XCTAssertTrue(SavedView.hasActiveFilters(query: "", mediaOnly: true, folder: nil))
        XCTAssertTrue(SavedView.hasActiveFilters(query: "", mediaOnly: false, folder: "Trips"))
        XCTAssertTrue(SavedView.hasActiveFilters(query: "cats", mediaOnly: true, folder: "Trips"))
    }
}
