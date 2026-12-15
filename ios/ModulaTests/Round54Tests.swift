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

/// Relaunch restoration: an autosave must never be silently dropped just
/// because the identity version moved since it was written.
@MainActor
final class ProfileEditRecoveryTests: XCTestCase {
    private func makeProfileStore() -> ProfileStore {
        ProfileStore(client: GreenfieldClient(
            baseURL: URL(string: "https://stub-profile-recovery.modula.invalid"),
            transport: URLSession(configuration: .ephemeral)
        ))
    }

    private func profile(id: String, version: Int) -> ModulaProfile {
        ModulaProfile(
            id: id, handle: id, displayName: "Current Name", kind: "person",
            avatarURL: nil, coverURL: nil, coverColour: nil, bio: "Current bio",
            pronouns: nil, location: nil, website: nil,
            followerCount: 0, followingCount: 0, moduleCount: 0, postCount: 0,
            joinedAt: nil, focusStatus: nil, identityClaims: [], links: [],
            featuredModuleIds: [], isFollowing: false, followsViewer: false,
            version: version, visibility: .public
        )
    }

    private func writeAutosave(
        profileID: String, version: Int,
        displayName: String = "Recovered Name", bio: String = "Recovered bio",
        pronouns: String = "he/him", location: String = "Norfolk",
        website: String = "https://modula.digital", visibility: String = "followers"
    ) throws {
        let object: [String: Any] = [
            "version": version, "displayName": displayName, "bio": bio,
            "pronouns": pronouns, "location": location,
            "website": website, "visibility": visibility
        ]
        UserDefaults.standard.set(
            try JSONSerialization.data(withJSONObject: object),
            forKey: "profile.edit.draft.\(profileID)"
        )
    }

    func testMismatchedVersionAutosaveRecoversDirtyWithNoticeAndCurrentVersion() throws {
        let id = "profile-recovery-mismatched-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "profile.edit.draft.\(id)") }
        try writeAutosave(profileID: id, version: 3)
        let store = makeProfileStore()
        store.beginEditing(from: profile(id: id, version: 5))

        let draft = try XCTUnwrap(store.editing.draft)
        let original = try XCTUnwrap(store.editing.original)
        XCTAssertEqual(draft.displayName, "Recovered Name")
        XCTAssertEqual(draft.bio, "Recovered bio")
        XCTAssertEqual(draft.pronouns, "he/him")
        XCTAssertEqual(draft.location, "Norfolk")
        XCTAssertEqual(draft.website, "https://modula.digital")
        XCTAssertEqual(draft.visibility, .followers)
        // Rebased on the current identity, never the saved version.
        XCTAssertEqual(draft.expectedVersion, 5)
        XCTAssertEqual(original.expectedVersion, 5)
        XCTAssertEqual(original.displayName, "Current Name")
        XCTAssertEqual(store.editing.status, .dirty)
        XCTAssertNotNil(store.editing.recoveryNotice)
        // The editor derives unsaved changes from these fields, so Cancel
        // must ask before discarding instead of clearing the autosave.
        XCTAssertFalse(draft.changedFields(from: original).isEmpty)

        // Editing one recovered field does not clear the warning.
        store.updateEditingDraft { $0.bio = "Edited again" }
        XCTAssertNotNil(store.editing.recoveryNotice)
        XCTAssertEqual(store.editing.status, .dirty)
    }

    func testExactVersionAutosaveRecoversDirtyWithoutNotice() throws {
        let id = "profile-recovery-exact-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "profile.edit.draft.\(id)") }
        try writeAutosave(profileID: id, version: 5)
        let store = makeProfileStore()
        store.beginEditing(from: profile(id: id, version: 5))

        XCTAssertEqual(store.editing.draft?.displayName, "Recovered Name")
        XCTAssertEqual(store.editing.draft?.expectedVersion, 5)
        XCTAssertEqual(store.editing.status, .dirty)
        XCTAssertNil(store.editing.recoveryNotice)
    }

    func testAutosaveIdenticalToCurrentStaysIdleWithoutNotice() throws {
        let id = "profile-recovery-identical-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "profile.edit.draft.\(id)") }
        try writeAutosave(
            profileID: id, version: 3,
            displayName: "Current Name", bio: "Current bio",
            pronouns: "", location: "", website: "", visibility: "public"
        )
        let store = makeProfileStore()
        store.beginEditing(from: profile(id: id, version: 5))

        XCTAssertEqual(store.editing.draft, store.editing.original)
        XCTAssertEqual(store.editing.status, .idle)
        XCTAssertNil(store.editing.recoveryNotice)
    }

    func testCleanDraftLeavesNoAutosaveToRecoverLater() {
        let id = "profile-recovery-clean-\(UUID().uuidString)"
        let key = "profile.edit.draft.\(id)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let store = makeProfileStore()
        store.beginEditing(from: profile(id: id, version: 5))
        store.updateEditingDraft { $0.bio = "Unsaved bio" }
        XCTAssertNotNil(UserDefaults.standard.data(forKey: key))
        store.updateEditingDraft { $0.bio = "Current bio" }
        XCTAssertNil(UserDefaults.standard.data(forKey: key))
    }
}
