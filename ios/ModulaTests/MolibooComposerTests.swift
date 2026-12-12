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
            hit("c", "module"), hit("d", "event"), hit("e", "topic"),
            hit("f", "module-record"), hit("g", "something-new"),
        ])
        XCTAssertEqual(cards.map(\.kind), [.identity, .post, .module])
    }

    func testDuplicatesKeepFirstAppearance() {
        let cards = MolibooComposerCards.cards(from: [
            hit("m", "module", title: "First"), hit("m", "module-release", title: "Second", moduleID: "m"),
        ])
        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(cards[0].title, "First")
    }

    func testInsertedTextIsNameAndRealLinkOnly() {
        let cards = MolibooComposerCards.cards(from: [
            hit("a", "profile", title: "Andrei", excerpt: "private bio words", handle: "andrei"),
            hit("p1", "post", title: "Indexed title", excerpt: "followers only words", handle: "andrei"),
            hit("vault", "module", title: "Vault Notes", excerpt: "Notes"),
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
        let cards = MolibooComposerCards.cards(from: [hit("a", "profile"), hit("b", "post"), hit("c", "module")])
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

    func testEncryptedSearchNeedsExplicitConsent() {
        XCTAssertFalse(MolibooComposerCards.canSearch(query: "vault", isEncrypted: true, encryptedConsent: false))
        XCTAssertTrue(MolibooComposerCards.canSearch(query: "vault", isEncrypted: true, encryptedConsent: true))
        XCTAssertTrue(MolibooComposerCards.canSearch(query: "vault", isEncrypted: false, encryptedConsent: false))
        XCTAssertFalse(MolibooComposerCards.canSearch(query: "  ", isEncrypted: false, encryptedConsent: true))
        XCTAssertFalse(MolibooComposerCards.canSearch(query: "", isEncrypted: true, encryptedConsent: true))
    }
}
