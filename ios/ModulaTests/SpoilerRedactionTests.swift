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

    // MARK: - B1: raw-text extraction helpers

    func testHiddenReelHashtagNeverBecomesAChip() {
        XCTAssertEqual(
            ReelCaptionStyle.hashtags("hi #visible ||x #endingTag|| #alsoVisible"),
            ["#visible", "#alsoVisible"])
        XCTAssertEqual(ReelCaptionStyle.hashtags("||#onlyHidden||"), [])
        XCTAssertEqual(
            ReelCaptionStyle.hashtags("<details><summary>Notes</summary>#detailsTag</details> #visible"),
            ["#visible"])
        // Ordinary captions are unchanged.
        XCTAssertEqual(ReelCaptionStyle.hashtags("one #two #three"), ["#two", "#three"])
    }

    func testHiddenMessageLinkNeverBecomesInlineContent() {
        XCTAssertNil(MessageInlineContent.detect(
            in: "look ||https://example.com/hidden.png||", inlineMedia: true, linkPreviews: true))
        XCTAssertNil(MessageInlineContent.firstURL(
            in: "<details><summary>Notes</summary>https://example.com/hidden</details>"))
        // A visible link after a hidden one is the one that is used.
        XCTAssertEqual(
            MessageInlineContent.firstURL(
                in: "||https://example.com/hidden.png|| https://example.com/visible.png")?.absoluteString,
            "https://example.com/visible.png")
        XCTAssertNotNil(MessageInlineContent.detect(
            in: "look https://example.com/visible.png", inlineMedia: true, linkPreviews: true))
    }

    @MainActor
    func testHiddenPostLinkAndTagNeverReachTheContextMenu() {
        XCTAssertNil(PostFirstLink.find(in: "read ||https://example.com/hiddenPath||"))
        XCTAssertNil(PostFirstLink.find(
            in: "<details><summary>Notes</summary>https://example.com/hiddenPath</details>"))
        XCTAssertEqual(
            PostFirstLink.find(
                in: "||https://example.com/hiddenPath|| https://example.com/visible")?.absoluteString,
            "https://example.com/visible")
        XCTAssertEqual(
            PostMuteCandidates.tags(in: "#visibleTag ||#hiddenTag|| #secondTag", muted: []),
            ["#visibleTag", "#secondTag"])
        XCTAssertEqual(PostMuteCandidates.tags(in: "||#hiddenTag||", muted: []), [])
        XCTAssertEqual(PostMuteCandidates.tags(in: "#ordinary #tags", muted: []), ["#ordinary", "#tags"])
    }

    func testNeighbouringDetectorsDoNotExtractHiddenContent() {
        // Smart chips: the hint carries the parcel number.
        XCTAssertTrue(MessageSmartDetail.scan("Parcel ||1Z999AA10123456784||")
            .filter { $0.kind == .parcel }.isEmpty)
        XCTAssertEqual(MessageSmartDetail.scan("Parcel 1Z999AA10123456784 today")
            .first { $0.kind == .parcel }?.value, "1Z999AA10123456784")
        // One-time codes: the chip shows the digits.
        XCTAssertNil(MessageOneTimeCode.scan("Your code is ||482913||"))
        XCTAssertEqual(MessageOneTimeCode.scan("Your code is 482913 ||secret||"), "482913")
        // Hashtag matching for posts and reels.
        XCTAssertEqual(HashtagTag.hashtags(in: "#visible ||#hiddenTag||"), ["visible"])
        XCTAssertEqual(HashtagTag.hashtags(in: "#Modula and #modula"), ["modula"])
        XCTAssertEqual(
            TrendingTagCounter.top(
                from: ["#visible ||#hiddenTag||", "#visible ||#hiddenTag||"]).map(\.label),
            ["visible"])
        // The shared link detector, even when a caller forgets to redact.
        XCTAssertNil(ModulaLinkDetector.firstWebURL(in: "||https://example.com/hidden||"))
        XCTAssertEqual(
            ModulaLinkDetector.webURLs(in: "||https://example.com/hidden|| https://example.com/visible")
                .map(\.absoluteString),
            ["https://example.com/visible"])
        // The author's own draft: no structured link, mention or topic
        // may come out of a spoiler.
        XCTAssertNil(CreationEntityParser.firstURL(in: "||https://example.com/hidden||"))
        XCTAssertNil(ComposerLinkDetector.firstURL(in: "||https://example.com/hidden||"))
        let draft = "Hi @visible #visible || @hiddenPerson #hiddenTopic ||"
        XCTAssertEqual(CreationEntityParser.mentions(in: draft).map(\.handle), ["visible"])
        XCTAssertEqual(CreationEntityParser.topics(in: draft), ["visible"])
        // Pinned-chat bubble: redacted before the first line is taken.
        func preview(_ body: String) -> MessagePreview {
            MessagePreview(id: "m1", body: body, sentAt: Date(), senderID: "u1")
        }
        XCTAssertEqual(
            MessagesPinnedGridPreference.bubbleText(preview("Hi ||bubbleSecret||\nnext")),
            "Hi Spoiler hidden")
        XCTAssertEqual(
            MessagesPinnedGridPreference.bubbleText(preview("Hi ||secret\nstillSecret|| there")),
            "Hi Spoiler hidden there")
        XCTAssertEqual(
            MessagesPinnedGridPreference.bubbleText(preview("See you soon\nbring snacks")),
            "See you soon")
    }

    // MARK: - B2: sticker tokens inside hidden runs

    @MainActor
    func testHiddenCommentStickerIsNotExtractedAndRevealKeepsTheSource() {
        // The review's exact bypass: the emoji value is arbitrary text
        // and the sticker row would have shown it large, pre-reveal.
        let source = "Before ||{{sticker:emoji:ending-secret}}|| after"
        let parsed = ModulaLocalSticker.extract(source)
        XCTAssertTrue(parsed.stickers.isEmpty)
        XCTAssertEqual(parsed.text, source, "the token stays in the source for the renderer")
        XCTAssertEqual(
            String(CommentRichTextCache.attributed(parsed.text, reveal: false).characters),
            "Before Spoiler hidden after")
        // Reveal has the original words, as the literal token.
        XCTAssertEqual(
            String(CommentRichTextCache.attributed(parsed.text, reveal: true).characters),
            "Before {{sticker:emoji:ending-secret}} after")
        // Every kind, not only emoji.
        XCTAssertTrue(ModulaLocalSticker.extract("||{{sticker:anim:party}}||").stickers.isEmpty)
        XCTAssertTrue(ModulaLocalSticker.extract("||{{sticker:sprout:02_21_security_engineer}}||").stickers.isEmpty)
    }

    @MainActor
    func testHiddenMessageStickerReachesNoBubblePreviewOrLabelText() {
        let source = "Look ||{{sticker:emoji:message-secret}}||"
        let parsed = ModulaLocalSticker.extract(source)
        XCTAssertTrue(parsed.stickers.isEmpty)
        XCTAssertEqual(String(MessageLinkText.attributed(parsed.text).characters), "Look Spoiler hidden")
        XCTAssertEqual(MessagePreviewText.plain(source), "Look Spoiler hidden")
        // What the bubble accessibility label now appends.
        XCTAssertEqual(ModulaRichText.plainText(parsed.text), "Look Spoiler hidden")
        XCTAssertEqual(MessagePreviewText.plain("||{{sticker:emoji:message-secret}}||"), "Spoiler hidden")
    }

    func testVisibleStickerAfterAndBeforeAHiddenOneIsPreserved() {
        let after = ModulaLocalSticker.extract(
            "||{{sticker:emoji:hidden-secret}}|| {{sticker:emoji:\u{1F984}}}")
        XCTAssertEqual(after.stickers.map(\.value), ["\u{1F984}"])
        XCTAssertEqual(ModulaRichText.plainText(after.text), "Spoiler hidden")
        let before = ModulaLocalSticker.extract(
            "{{sticker:anim:party}} ||{{sticker:emoji:hidden-secret}}||")
        XCTAssertEqual(before.stickers.map(\.value), ["party"])
        XCTAssertEqual(ModulaRichText.plainText(before.text), "Spoiler hidden")
        // Ordinary stickers are unchanged, text and all.
        let ordinary = ModulaLocalSticker.extract("Hello {{sticker:emoji:\u{1F984}}}")
        XCTAssertEqual(ordinary.stickers.map(\.value), ["\u{1F984}"])
        XCTAssertEqual(ordinary.text, "Hello")
        XCTAssertEqual(ModulaLocalSticker.extract("{{sticker:anim:party}}").text, "")
    }

    func testDetailsBodyStickerAndASummaryOnlySticker() {
        let parsed = ModulaLocalSticker.extract(
            "<details><summary>Notes</summary>{{sticker:emoji:details-secret}}</details> {{sticker:anim:party}}")
        XCTAssertEqual(parsed.stickers.map(\.value), ["party"])
        XCTAssertEqual(ModulaRichText.plainText(parsed.text), "\u{25B8} Notes\nDetails hidden")
        // A visible sticker that is the whole summary: removing it must
        // not empty the summary, or the details run stops being
        // recognised and its body renders as literal text.
        let summary = ModulaLocalSticker.extract(
            "<details><summary>{{sticker:emoji:\u{1F984}}}</summary>bodySecret</details>")
        XCTAssertEqual(summary.stickers.map(\.value), ["\u{1F984}"])
        XCTAssertFalse(ModulaRichText.plainText(summary.text).contains("bodySecret"))
        XCTAssertTrue(ModulaRichText.plainText(summary.text).contains("Details hidden"))
    }

    func testMalformedCrossingAndUnknownTokens() {
        // A token crossing the hidden boundary is not extracted either.
        let crossing = ModulaLocalSticker.extract("||a {{sticker:emoji:sec||ret}}")
        XCTAssertTrue(crossing.stickers.isEmpty)
        XCTAssertFalse(ModulaRichText.plainText(crossing.text).contains("sticker"))
        // A malformed token inside a spoiler hides with its run.
        let malformed = ModulaLocalSticker.extract("||{{sticker:emoji:}} secret||")
        XCTAssertTrue(malformed.stickers.isEmpty)
        XCTAssertEqual(ModulaRichText.plainText(malformed.text), "Spoiler hidden")
        // An unclosed marker is not a recognised spoiler, exactly as the
        // parser has always had it, so its token is an ordinary sticker.
        XCTAssertEqual(
            ModulaLocalSticker.extract("||{{sticker:emoji:\u{1F984}}}").stickers.map(\.value),
            ["\u{1F984}"])
        // Unknown or cut-off visible tokens are still stripped, never
        // shown as raw tokens and never rendered.
        let cutOff = ModulaLocalSticker.extract("{{sticker:sprout:02_18_space_explorer}} hi")
        XCTAssertTrue(cutOff.stickers.isEmpty)
        XCTAssertEqual(cutOff.text, "hi")
        XCTAssertTrue(ModulaLocalSticker.extract("{{sticker:unknown:x}}").stickers.isEmpty)
        // A spoiler inside code stays code; its token was visible text.
        XCTAssertEqual(
            ModulaLocalSticker.extract("`||{{sticker:emoji:\u{1F984}}}||`").stickers.map(\.value),
            ["\u{1F984}"])
    }

    func testNeighbouringTokenExtractorsDoNotActOnHiddenContent() {
        // Mini App cards: prefix-only, and no hidden payload in a card.
        XCTAssertNil(MiniAppDeepLink.parse("||modula://miniapp/secret-app||"))
        XCTAssertNil(MiniAppDeepLink.parse("modula://miniapp/app?payload=||payloadSecret||"))
        XCTAssertEqual(MiniAppDeepLink.parse("modula://miniapp/app?payload=visible")?.payload, "visible")
        // Screen effects must not announce a hidden phrase.
        let key = "chat.screenEffects"
        let previous = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key) }
        UserDefaults.standard.set(true, forKey: key)
        XCTAssertNil(ChatScreenEffect.match("||happy birthday||"))
        XCTAssertEqual(ChatScreenEffect.match("happy birthday ||secret||"), .balloons)
        // Jumbo emoji needs emoji alone, so markers already exclude it.
        XCTAssertNil(MessageJumboEmoji.pointSize(for: "||\u{1F389}||"))
    }
}
