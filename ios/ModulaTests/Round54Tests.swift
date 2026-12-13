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

    func testRealDetailFieldsChangeAndRevert() {
        let original = draft()
        var edited = original
        edited.pronouns = "he/him"
        edited.location = "King’s Lynn"
        edited.website = "modula.digital"
        XCTAssertEqual(edited.changedFields(from: original), [.pronouns, .location, .website])
        edited.revert(.location, from: original)
        XCTAssertEqual(edited.changedFields(from: original), [.pronouns, .website])
    }

    func testPayloadSendsOnlyChangedRealFields() {
        var original = draft()
        original.expectedVersion = 7
        var edited = original
        edited.displayName = "Andy B"
        let body = ProfileEditPayload.make(draft: edited, original: original)
        XCTAssertEqual(body, ["displayName": .string("Andy B"), "expectedVersion": .number(7)])
    }

    func testPayloadClearsExplicitlyAndMakesDetailsPublic() {
        var original = draft()
        original.pronouns = "he/him"
        var edited = original
        edited.pronouns = ""
        edited.location = "King’s Lynn"
        edited.website = "modula.digital"
        let body = ProfileEditPayload.make(draft: edited, original: original)
        XCTAssertEqual(body["pronouns"], .null)
        XCTAssertEqual(body["location"], .object(["label": .string("King’s Lynn"), "visibility": .string("public")]))
        XCTAssertEqual(body["website"], .object([
            "url": .string("https://modula.digital"), "label": .string("Website"), "visibility": .string("public")
        ]))
        XCTAssertNil(body["visibility"])
        XCTAssertNil(body["featuredModuleIds"])
    }

    func testWebsiteRule() {
        XCTAssertEqual(ProfileWebsiteRule.normalized(""), "")
        XCTAssertEqual(ProfileWebsiteRule.normalized("modula.digital"), "https://modula.digital")
        XCTAssertEqual(ProfileWebsiteRule.normalized("https://modula.digital/about"), "https://modula.digital/about")
        XCTAssertNil(ProfileWebsiteRule.normalized("not a site"))
        XCTAssertNil(ProfileWebsiteRule.normalized("javascript://modula.digital"))
        XCTAssertNil(ProfileWebsiteRule.normalized("https://localhost"))
    }

    func testUnchangedServerWebsiteNeverBlocksOrRewrites() {
        var original = draft()
        original.website = "http://localhost:3000"
        var edited = original
        edited.displayName = "Andy B"
        let body = ProfileEditPayload.make(draft: edited, original: original)
        XCTAssertEqual(body, ["displayName": .string("Andy B")])
    }
}
