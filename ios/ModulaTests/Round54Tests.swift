import XCTest
@testable import Modula

final class Round54Tests: XCTestCase {
    private func draft(name: String = "Andy", bio: String = "Hi", headline: String = "", featured: [String] = []) -> ProfileEditDraft {
        ProfileEditDraft(displayName: name, bio: bio, headline: headline, visibility: .public, expectedVersion: nil,
                         accent: nil, featuredModuleIDs: featured, links: [])
    }

    func testChangedFieldsInScreenOrder() {
        let original = draft()
        let edited = draft(name: "Andy B", bio: "Hello", featured: ["notes"])
        XCTAssertEqual(edited.changedFields(from: original), [.name, .bio, .featured])
        XCTAssertTrue(original.changedFields(from: original).isEmpty)
    }

    func testRevertOneField() {
        let original = draft()
        var edited = draft(name: "Andy B", bio: "Hello")
        edited.revert(.bio, from: original)
        XCTAssertEqual(edited.bio, "Hi")
        XCTAssertEqual(edited.displayName, "Andy B")
        XCTAssertEqual(edited.changedFields(from: original), [.name])
    }

    func testFieldTitlesAreUnique() {
        XCTAssertEqual(Set(ProfileEditField.allCases.map(\.title)).count, ProfileEditField.allCases.count)
    }
}
