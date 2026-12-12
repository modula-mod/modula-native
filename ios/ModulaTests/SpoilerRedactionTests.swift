import XCTest
@testable import Modula

/// Find 253a: unrevealed spoiler/details content is not in the rendered
/// string at all. Before this, the renderer only made it clear-coloured, so
/// `ModulaRichText.plainText` returned the full spoiler and VoiceOver, share
/// excerpts and captions carried it.
///
/// Presentation only: inline spoiler text still travels from the server, so
/// nothing here is a privacy or progress-lock claim.
final class SpoilerRedactionTests: XCTestCase {

    private func characters(_ text: String, reveal: Bool = false) -> String {
        String(ModulaRichText.attributed(text, revealSpoilers: reveal).characters)
    }

    func testUnrevealedSpoilerIsReplacedInAttributedAndPlainText() {
        let source = "The ending is ||the lighthouse was never lit||, honestly."
        XCTAssertEqual(characters(source), "The ending is Spoiler hidden, honestly.")
        XCTAssertEqual(ModulaRichText.plainText(source), "The ending is Spoiler hidden, honestly.")
        XCTAssertFalse(ModulaRichText.plainText(source).contains("lighthouse"))
    }

    func testPlaceholderDoesNotLeakLengthOrWordCount() {
        let short = ModulaRichText.plainText("A ||x|| B")
        let long = ModulaRichText.plainText("A ||" + String(repeating: "a very long secret ", count: 40) + "|| B")
        XCTAssertEqual(short, long)
        XCTAssertEqual(short, "A Spoiler hidden B")
    }

    func testDetailsSummarySurvivesAndBodyDoesNot() {
        let source = "<details><summary>Chapter nine</summary>she burns the letter</details>"
        XCTAssertEqual(ModulaRichText.plainText(source), "▸ Chapter nine\nDetails hidden")
        XCTAssertFalse(characters(source).contains("letter"))
        // The same placeholder however much is folded away.
        let longer = "<details><summary>Chapter nine</summary>"
            + String(repeating: "she burns the letter. ", count: 30) + "</details>"
        XCTAssertEqual(ModulaRichText.plainText(longer), ModulaRichText.plainText(source))
    }

    func testEmptyDetailsBodyHidesNothingAndInventsNothing() {
        let source = "<details><summary>Nothing here</summary></details>"
        XCTAssertFalse(ModulaRichText.plainText(source).contains("Details hidden"))
        XCTAssertTrue(ModulaRichText.plainText(source).contains("Nothing here"))
    }

    func testNestedFormattingLinkMentionAndCodeLeakNothing() {
        let source = "Wait ||**boldSecret** [labelSecret](https://example.com/pathSecret) "
            + "@handleSecret `codeSecret` #tagSecret|| done"
        let rendered = ModulaRichText.attributed(source, revealSpoilers: false)
        XCTAssertEqual(String(rendered.characters), "Wait Spoiler hidden done")
        for secret in ["boldSecret", "labelSecret", "pathSecret", "handleSecret", "codeSecret", "tagSecret"] {
            XCTAssertFalse(String(rendered.characters).contains(secret), secret)
        }
        XCTAssertFalse(rendered.runs.contains { $0.link != nil }, "no live link may survive a hidden run")
    }

    func testCodeInsideASpoilerNoLongerExposesTheWholeSpoiler() {
        // The parser used to reject a spoiler containing a code span, which
        // left the entire spoiler as literal readable text.
        XCTAssertEqual(ModulaRichText.plainText("||the code is `hunter2`||"), "Spoiler hidden")
        XCTAssertEqual(
            ModulaRichText.plainText("<details><summary>Answer</summary>run `hunter2` first</details>"),
            "▸ Answer\nDetails hidden")
    }

    func testSpoilerInsideCodeStaysCode() {
        XCTAssertEqual(ModulaRichText.plainText("Type `||not hidden||` exactly"),
                       "Type ||not hidden|| exactly")
    }

    func testSpoilerInALinkAddressLeavesNoLiveLink() {
        let rendered = ModulaRichText.attributed(
            "[read this](https://example.com/||addressSecret||)", revealSpoilers: false)
        XCTAssertFalse(String(rendered.characters).contains("addressSecret"))
        XCTAssertFalse(rendered.runs.contains { $0.link?.absoluteString.contains("addressSecret") == true })
    }

    func testMultipleAndAdjacentSpoilers() {
        XCTAssertEqual(ModulaRichText.plainText("||one|| and ||two||"),
                       "Spoiler hidden and Spoiler hidden")
        XCTAssertEqual(ModulaRichText.plainText("||one||||two||"),
                       "Spoiler hiddenSpoiler hidden")
    }

    func testSpoilerInsideDetailsAndDetailsInsideSpoiler() {
        XCTAssertEqual(
            ModulaRichText.plainText("<details><summary>Notes</summary>outer ||innerSecret|| tail</details>"),
            "▸ Notes\nDetails hidden")
        XCTAssertEqual(
            ModulaRichText.plainText("||<details><summary>Notes</summary>bodySecret</details>||"),
            "Spoiler hidden")
    }

    func testSpoilerInASummaryOrHeading() {
        XCTAssertFalse(
            ModulaRichText.plainText("<details><summary>About ||summarySecret||</summary>body</details>")
                .contains("summarySecret"))
        XCTAssertEqual(ModulaRichText.plainText("# Title ||headingSecret||"), "Title Spoiler hidden")
    }

    func testRevealedRenderingIsUnchanged() {
        XCTAssertEqual(characters("The ending is ||quiet||.", reveal: true), "The ending is quiet.")
        XCTAssertEqual(
            characters("<details><summary>Chapter nine</summary>she burns the letter</details>", reveal: true),
            "▸ Chapter nine\nshe burns the letter")
        XCTAssertEqual(characters("||**bold** and `code`||", reveal: true), "bold and code")
    }

    func testOrdinaryMarkupIsUnchanged() {
        XCTAssertEqual(ModulaRichText.plainText("**bold** and [a link](https://example.com)"),
                       "bold and a link")
        XCTAssertEqual(ModulaRichText.plainText("- one\n- two"), "•  one\n•  two")
        let rendered = ModulaRichText.attributed("[a link](https://example.com)", revealSpoilers: false)
        XCTAssertTrue(rendered.runs.contains { $0.link != nil })
    }

    func testUnicodeAndUTF16RangesAroundHiddenRuns() {
        let source = "👩‍👩‍👧‍👦 before ||secret 😀🇬🇧|| after 🇬🇧 café"
        XCTAssertEqual(ModulaRichText.plainText(source), "👩‍👩‍👧‍👦 before Spoiler hidden after 🇬🇧 café")
        XCTAssertEqual(ModulaRichText.plainText("😀||x||😀||y||😀"),
                       "😀Spoiler hidden😀Spoiler hidden😀")
    }

    func testMalformedAndUnclosedMarkersStayLiteral() {
        // Not a recognised spoiler, exactly as the parser has always had it:
        // this slice does not invent a new meaning for a lone pair of bars.
        XCTAssertEqual(ModulaRichText.plainText("Choose a || b"), "Choose a || b")
        XCTAssertFalse(ModulaRichText.hasSpoiler("Choose a || b"))
        XCTAssertEqual(ModulaRichText.plainText("||||"), "||||")
    }

    func testRedactedSourceIsSafeToTruncateAndScanForLinks() {
        let source = String(repeating: "word ", count: 60)
            + "||truncationSecret https://example.com/hiddenPath|| tail https://example.com/visible"
        let safe = ModulaRichText.redactingHiddenContent(in: source)
        XCTAssertFalse(safe.contains("truncationSecret"))
        XCTAssertFalse(safe.contains("hiddenPath"))
        XCTAssertTrue(safe.contains("https://example.com/visible"))
        // Any cut of the redacted source is safe, including one inside the
        // placeholder where the raw cut would have dropped the closing bars.
        for length in stride(from: 0, through: safe.count, by: 7) {
            XCTAssertFalse(String(safe.prefix(length)).contains("truncationSecret"))
        }
        XCTAssertEqual(ModulaRichText.redactingHiddenContent(in: "no markup here"), "no markup here")
    }

    func testPlainTextConsumersCannotReceiveHiddenCharacters() {
        let source = "Look ||consumerSecret||"
        XCTAssertEqual(MessagePreviewText.plain(source), "Look Spoiler hidden")
        let share = SharePayload.post(id: "post_1", authorName: "Someone", excerpt: source, hasMedia: false)
        XCTAssertEqual(share.title, "Look Spoiler hidden")
        XCTAssertFalse(String(ReelCaptionStyle.styled(source).characters).contains("consumerSecret"))
    }

    func testHasSpoilerStillReportsHiddenContent() {
        XCTAssertTrue(ModulaRichText.hasSpoiler("||x||"))
        XCTAssertTrue(ModulaRichText.hasSpoiler("<details><summary>S</summary>body</details>"))
        XCTAssertTrue(ModulaRichText.hasSpoiler("||with `code` inside||"))
        XCTAssertFalse(ModulaRichText.hasSpoiler("ordinary **bold**"))
    }
}
