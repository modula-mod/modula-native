import XCTest
@testable import Modula

@MainActor
final class MolibooComposerTests: XCTestCase {
    private func hit(_ id: String, _ type: String, title: String = "Title",
                     excerpt: String? = nil, handle: String? = nil,
                     moduleID: String? = nil) -> SearchHit {
        SearchHit(id: id, entityType: type, title: title, excerpt: excerpt, score: 9.5,
                  handle: handle, person: nil, post: nil, moduleID: moduleID, topic: nil)
    }

    func testOnlyLinkableKindsBecomeCards() {
        let cards = MolibooComposerCards.cards(from: [
            hit("a", "profile", handle: "andrei"), hit("b", "post", handle: "andrei"),
            hit("c", "module", moduleID: "c"), hit("d", "event"), hit("e", "topic"),
            hit("f", "module-record"), hit("g", "something-new"),
        ])
        XCTAssertEqual(cards.map(\.kind), [.identity, .post, .module])
    }

    func testDuplicatesKeepFirstAppearance() {
        let cards = MolibooComposerCards.cards(from: [
            hit("m", "module", title: "First", moduleID: "m"), hit("module-release:m:1.0.0", "module-release", title: "Second", moduleID: "m"),
        ])
        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(cards[0].title, "First")
    }

    func testInsertedTextIsNameAndRealLinkOnly() {
        let cards = MolibooComposerCards.cards(from: [
            hit("a", "profile", title: "Andrei", excerpt: "private bio words", handle: "andrei"),
            hit("p1", "post", title: "Indexed title", excerpt: "followers only words", handle: "andrei"),
            hit("vault", "module", title: "Vault Notes", excerpt: "Notes", moduleID: "vault"),
        ])
        XCTAssertEqual(cards[0].insertedText, "Andrei (@andrei) — https://modula.digital/profile/andrei")
        // The excerpt the searcher may read is never copied to the
        // recipient; the link applies the post's own audience.
        XCTAssertEqual(cards[1].insertedText, "Post by @andrei — https://modula.digital/post/p1")
        XCTAssertFalse(cards[1].insertedText.contains("followers"))
        XCTAssertEqual(cards[2].insertedText, "Vault Notes — https://modula.digital/product-hub/module/vault")
        for card in cards {
            XCTAssertFalse(card.insertedText.contains("9.5"), "search score is not a rating")
        }
    }

    func testProvenanceNamesSourceAndKind() {
        let cards = MolibooComposerCards.cards(from: [hit("a", "profile"), hit("b", "post"), hit("c", "module", moduleID: "c")])
        XCTAssertEqual(cards.map(\.provenance),
                       ["Modula search · Identity", "Modula search · Post", "Modula search · Module"])
    }

    func testMissingHandleInventsNothing() {
        let cards = MolibooComposerCards.cards(from: [
            hit("a", "profile", title: "Someone"), hit("p", "post"),
        ])
        XCTAssertEqual(cards[0].insertedText, "Someone — https://modula.digital/profile/a")
        XCTAssertEqual(cards[1].title, "Modula post")
        XCTAssertEqual(cards[1].insertedText, "Modula post — https://modula.digital/post/p")
    }

    /// The worker's real release document: entityId is the RELEASE id,
    /// the module id lives in metadata. Decoded, never hand-constructed,
    /// because hand-construction is what masked the dead link.
    func testModuleReleaseDecoderUsesMetadataModuleID() throws {
        let release: JSONValue = .object([
            "entityType": .string("module-release"),
            "entityId": .string("module-release:modula.vault-notes:1.2.0"),
            "title": .string("Vault Notes 1.2.0"),
            "excerpt": .string("Release notes"),
            "score": .number(4.2),
            "metadata": .object([
                "moduleId": .string("modula.vault-notes"),
                "version": .string("1.2.0"),
                "channel": .string("stable"),
            ]),
        ])
        let hit = try XCTUnwrap(DiscoverPayloadDecoder.searchHit(release))
        XCTAssertEqual(hit.moduleID, "modula.vault-notes")
        let cards = MolibooComposerCards.cards(from: [hit])
        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(cards[0].link.absoluteString,
                       "https://modula.digital/product-hub/module/modula.vault-notes")
        XCTAssertFalse(cards[0].insertedText.contains("module-release:"))

        // Module and its release now collapse to one card on real payloads.
        let module: JSONValue = .object([
            "entityType": .string("module"),
            "entityId": .string("modula.vault-notes"),
            "title": .string("Vault Notes"),
            "metadata": .object([:]),
        ])
        let both = MolibooComposerCards.cards(
            from: [try XCTUnwrap(DiscoverPayloadDecoder.searchHit(module)), hit])
        XCTAssertEqual(both.map(\.title), ["Vault Notes"])
    }

    func testModuleReleaseWithoutMetadataModuleIDFailsClosed() throws {
        for metadata in [JSONValue.object([:]),
                         .object(["moduleId": .string("  ")]),
                         .object(["version": .string("1.2.0")])] {
            let release: JSONValue = .object([
                "entityType": .string("module-release"),
                "entityId": .string("module-release:modula.vault-notes:1.2.0"),
                "title": .string("Vault Notes 1.2.0"),
                "metadata": metadata,
            ])
            let hit = try XCTUnwrap(DiscoverPayloadDecoder.searchHit(release))
            XCTAssertNil(hit.moduleID)
            XCTAssertNil(hit.destination)
            XCTAssertTrue(MolibooComposerCards.cards(from: [hit]).isEmpty,
                          "no real module id, no guessed link, no card")
        }
    }

    func testEphemeralAcknowledgementDecodesAndAbsenceStaysNil() {
        let acknowledged = DiscoverPayloadDecoder.searchPage(from: .object([
            "results": .array([]), "ephemeral": .bool(true),
        ]))
        XCTAssertEqual(acknowledged.ephemeral, true)
        // A server too old to know the field: nil, which the sheet treats
        // as "may have been saved", never as privacy kept.
        let old = DiscoverPayloadDecoder.searchPage(from: .object(["results": .array([])]))
        XCTAssertNil(old.ephemeral)
    }

    func testSearchAsksOnlyForLinkableKinds() {
        XCTAssertEqual(MolibooComposerCards.linkableEntityTypes,
                       ["profile", "post", "module", "module-release"])
    }

    func testEncryptedSearchNeedsExplicitConsent() {
        XCTAssertFalse(MolibooComposerCards.canSearch(query: "vault", isEncrypted: true, encryptedConsent: false))
        XCTAssertTrue(MolibooComposerCards.canSearch(query: "vault", isEncrypted: true, encryptedConsent: true))
        XCTAssertTrue(MolibooComposerCards.canSearch(query: "vault", isEncrypted: false, encryptedConsent: false))
        XCTAssertFalse(MolibooComposerCards.canSearch(query: "  ", isEncrypted: false, encryptedConsent: true))
        XCTAssertFalse(MolibooComposerCards.canSearch(query: "", isEncrypted: true, encryptedConsent: true))
    }
}
