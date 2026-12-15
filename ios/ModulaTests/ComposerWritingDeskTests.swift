import XCTest
@testable import Modula

/// Composer Slice B: the desk's pure logic and its refusal to fake an
/// engine. The fake runtime is a test seam only; production uses
/// `LiveAppleFoundationModelRuntime`.
final class ComposerWritingDeskTests: XCTestCase {
    private struct FakeRuntime: AppleFoundationModelRuntime {
        var state: AppleFoundationModelAvailability = .available
        var reply: String = "Corrected text."
        var failure: AppleFoundationModelFailure?

        func availability() async -> AppleFoundationModelAvailability { state }

        func respond(to request: AppleFoundationModelRequest) async throws -> AppleFoundationModelOutput {
            if let failure { throw failure }
            return .text(reply)
        }
    }

    func testDiffMarksRemovedAndAddedWords() {
        let segments = ComposerDeskDiff.segments(
            original: "the quick brown fox",
            proposed: "the quick red fox jumps"
        )
        XCTAssertEqual(segments.first(where: { $0.kind == .removed })?.text, "brown")
        XCTAssertTrue(segments.contains { $0.kind == .added && $0.text.contains("red") })
        XCTAssertTrue(segments.contains { $0.kind == .added && $0.text.contains("jumps") })
        XCTAssertTrue(segments.contains { $0.kind == .unchanged && $0.text.contains("quick") })
    }

    func testDiffOfIdenticalTextIsUnchanged() {
        let segments = ComposerDeskDiff.segments(original: "same words here", proposed: "same words here")
        XCTAssertEqual(segments.count, 1)
        XCTAssertEqual(segments.first?.kind, .unchanged)
    }

    func testLongDiffUsesBoundedPath() {
        let base = Array(repeating: "word", count: 600).joined(separator: " ")
        let segments = ComposerDeskDiff.segments(original: base, proposed: base + " ending")
        XCTAssertEqual(segments.last?.kind, .added)
        XCTAssertEqual(segments.last?.text, "ending")
    }

    func testContentsComeFromRealHeadingsWithChapterWords() {
        let blocks: [SocialArticleDraft.ArticleDraftBlock] = [
            .init(id: "a", kind: "paragraph", text: "before any heading", image: nil),
            .init(id: "b", kind: "heading1", text: "First", image: nil),
            .init(id: "c", kind: "paragraph", text: "one two three", image: nil),
            .init(id: "d", kind: "heading2", text: "  ", image: nil),
            .init(id: "e", kind: "quote", text: "four five", image: nil),
            .init(id: "f", kind: "image", text: "", image: nil),
        ]
        let contents = ComposerLongWriting.contents(blocks: blocks)
        XCTAssertEqual(contents.map(\.id), ["b", "d"])
        XCTAssertEqual(contents[0].title, "First")
        XCTAssertEqual(contents[0].level, 1)
        XCTAssertEqual(contents[0].chapterWords, 3)
        XCTAssertEqual(contents[1].title, "Untitled heading")
        XCTAssertEqual(contents[1].chapterWords, 2)
    }

    func testSearchCountsCaseInsensitiveMatches() {
        XCTAssertEqual(ComposerLongWriting.occurrences(of: "modula", in: "Modula modula MODULA"), 3)
        XCTAssertEqual(ComposerLongWriting.occurrences(of: "  ", in: "anything"), 0)
        XCTAssertEqual(ComposerLongWriting.occurrences(of: "absent", in: "anything"), 0)
        XCTAssertEqual(ComposerLongWriting.readingMinutes(words: 0), 0)
        XCTAssertEqual(ComposerLongWriting.readingMinutes(words: 201), 2)
    }

    func testSpellcheckReplacementRefusesStaleRange() {
        let finding = ComposerSpellFinding(word: "teh", location: 0, length: 3, guesses: ["the"])
        XCTAssertEqual(ComposerSpellcheck.replacing(finding, with: "the", in: "teh fox"), "the fox")
        XCTAssertNil(ComposerSpellcheck.replacing(finding, with: "the", in: "a fox"))
    }

    func testEngineRefusesWhenModelUnavailable() async {
        do {
            _ = try await ComposerDeskEngine.suggestion(
                .proofread, text: "hello",
                runtime: FakeRuntime(state: .appleIntelligenceNotEnabled)
            )
            XCTFail("An unavailable model must never produce a suggestion")
        } catch let error as ComposerDeskError {
            guard case .unavailable = error else { return XCTFail("Wrong error: \(error)") }
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }

    func testEngineRefusesEmptyAndOverlongText() async {
        do {
            _ = try await ComposerDeskEngine.suggestion(.proofread, text: "  ", runtime: FakeRuntime())
            XCTFail("Empty text must be refused")
        } catch let error as ComposerDeskError {
            XCTAssertEqual(error, .emptyText)
        } catch { XCTFail("Wrong error: \(error)") }

        let long = String(repeating: "a", count: ComposerDeskEngine.characterLimit + 1)
        do {
            _ = try await ComposerDeskEngine.suggestion(.shorten, text: long, runtime: FakeRuntime())
            XCTFail("Overlong text must be refused, not truncated")
        } catch let error as ComposerDeskError {
            XCTAssertEqual(error, .tooLong(limit: ComposerDeskEngine.characterLimit))
        } catch { XCTFail("Wrong error: \(error)") }
    }

    func testEngineReturnsModelTextAndNamesUnsupportedLanguage() async throws {
        let suggestion = try await ComposerDeskEngine.suggestion(
            .proofread, text: "helo", runtime: FakeRuntime(reply: "  Hello.  ")
        )
        XCTAssertEqual(suggestion, "Hello.")

        do {
            _ = try await ComposerDeskEngine.suggestion(
                .proofread, text: "salut",
                runtime: FakeRuntime(failure: .unsupportedLanguage)
            )
            XCTFail("Unsupported language must surface")
        } catch let error as ComposerDeskError {
            XCTAssertTrue(error.message.contains("does not support this language"))
        }
    }

    func testStaleNonTitleSuggestionIsRefused() {
        // Proofread snapshot, then dictated words landed in the draft:
        // accepting must never replace them with the old snapshot.
        XCTAssertEqual(
            ComposerDeskSuggestionPolicy.decision(
                isTitle: false, original: "helo world",
                currentText: "helo world and dictated words", currentTitle: ""
            ),
            .stale
        )
        XCTAssertEqual(
            ComposerDeskSuggestionPolicy.decision(
                isTitle: false, original: "helo world",
                currentText: "helo world\n\n", currentTitle: ""
            ),
            .stale
        )
        XCTAssertEqual(
            ComposerDeskSuggestionPolicy.decision(
                isTitle: false, original: "helo world",
                currentText: "helo world", currentTitle: "anything"
            ),
            .apply
        )
    }

    func testTitleSuggestionChecksTitleNotBody() {
        XCTAssertEqual(
            ComposerDeskSuggestionPolicy.decision(
                isTitle: true, original: "Old title",
                currentText: "body moved on", currentTitle: "Old title"
            ),
            .apply
        )
        XCTAssertEqual(
            ComposerDeskSuggestionPolicy.decision(
                isTitle: true, original: "Old title",
                currentText: "body", currentTitle: "Accepted newer title"
            ),
            .stale
        )
    }

    func testDictationAndSuggestionWorkInterlock() {
        XCTAssertTrue(ComposerDeskSuggestionPolicy.suggestionWorkBlocked(
            isBusy: false, isListening: true, isPending: false))
        XCTAssertTrue(ComposerDeskSuggestionPolicy.suggestionWorkBlocked(
            isBusy: false, isListening: false, isPending: true))
        XCTAssertTrue(ComposerDeskSuggestionPolicy.suggestionWorkBlocked(
            isBusy: true, isListening: false, isPending: false))
        XCTAssertFalse(ComposerDeskSuggestionPolicy.suggestionWorkBlocked(
            isBusy: false, isListening: false, isPending: false))
        XCTAssertTrue(ComposerDeskSuggestionPolicy.textMutationBlocked(
            isBusy: true, hasSuggestion: false))
        XCTAssertTrue(ComposerDeskSuggestionPolicy.textMutationBlocked(
            isBusy: false, hasSuggestion: true))
        XCTAssertFalse(ComposerDeskSuggestionPolicy.textMutationBlocked(
            isBusy: false, hasSuggestion: false))
    }

    func testInstructionsKeepAuthorLanguageAndReturnOnlyText() {
        for action in ComposerDeskAction.allCases {
            XCTAssertTrue(action.instructions.contains("Return only"), action.rawValue)
        }
        XCTAssertTrue(ComposerDeskAction.proofread.instructions.contains("language"))
    }
}

/// Find 560: what Writing Tools may never rewrite.
final class WritingToolsPolicyTests: XCTestCase {
    func testProtectedRangesCoverCodeQuotesLinksAndReferences() {
        let text = "Hello `let x = 1` and @andrei see https://modula.digital\n> quoted words\nPlain."
        let ns = text as NSString
        let covered = ModulaWritingToolsPolicy.protectedRanges(in: text).map { ns.substring(with: $0) }
        XCTAssertTrue(covered.contains("`let x = 1`"), "\(covered)")
        XCTAssertTrue(covered.contains("@andrei"), "\(covered)")
        XCTAssertTrue(covered.contains("https://modula.digital"), "\(covered)")
        XCTAssertTrue(covered.contains("> quoted words"), "\(covered)")
        XCTAssertFalse(covered.contains { $0.contains("Plain") })
    }

    func testLongFormFailsClosedAndPlainTextOptsIn() {
        XCTAssertEqual(ModulaWritingToolsPolicy.longForm(text: "Just words."), .complete)
        XCTAssertEqual(ModulaWritingToolsPolicy.longForm(text: "Use `code` here."), .disabled)
        XCTAssertEqual(ModulaWritingToolsPolicy.longForm(text: "> somebody else"), .disabled)
    }

    func testOverlappingRangesMerge() {
        let ranges = ModulaWritingToolsPolicy.protectedRanges(in: "`@andrei`")
        XCTAssertEqual(ranges.count, 1)
    }
}
