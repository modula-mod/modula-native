import SwiftUI
import XCTest
@testable import Modula

@MainActor
final class ModulaKeyboardTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "modula-keyboard-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testRomanianDiacriticsLeadLongPressAndKeepCase() {
        XCTAssertEqual(Array(ModulaKeyboardLogic.alternates(for: "a", language: .romanian).prefix(2)), ["ă", "â"])
        XCTAssertEqual(ModulaKeyboardLogic.alternates(for: "i", language: .romanian).first, "î")
        XCTAssertEqual(ModulaKeyboardLogic.alternates(for: "s", language: .romanian).first, "ș")
        XCTAssertEqual(ModulaKeyboardLogic.alternates(for: "T", language: .romanian).first, "Ț")
        // Reachable in English too, just not first.
        XCTAssertTrue(ModulaKeyboardLogic.alternates(for: "a", language: .english).contains("ă"))
    }

    func testWordRangeInUTF16Terms() {
        let text = "salut, frate"
        let range = ModulaKeyboardLogic.wordRange(in: text, caret: (text as NSString).length)
        XCTAssertEqual((text as NSString).substring(with: range), "frate")
        // Caret inside a word finds the whole word.
        let inside = ModulaKeyboardLogic.wordRange(in: "modula keyboard", caret: 3)
        XCTAssertEqual(inside, NSRange(location: 0, length: 6))
        // Diacritics and apostrophes stay in the word; punctuation alone is none.
        XCTAssertEqual(ModulaKeyboardLogic.wordRange(in: "școală", caret: 6).length, 6)
        XCTAssertEqual(ModulaKeyboardLogic.wordRange(in: "hi ...", caret: 6).length, 0)
        XCTAssertEqual(ModulaKeyboardLogic.wordRange(in: "", caret: 0).length, 0)
    }

    func testSentenceCapitalisation() {
        XCTAssertTrue(ModulaKeyboardLogic.shouldCapitalise(text: "", caret: 0))
        XCTAssertTrue(ModulaKeyboardLogic.shouldCapitalise(text: "Done. ", caret: 6))
        XCTAssertTrue(ModulaKeyboardLogic.shouldCapitalise(text: "line\n", caret: 5))
        XCTAssertFalse(ModulaKeyboardLogic.shouldCapitalise(text: "mid word", caret: 8))
        XCTAssertFalse(ModulaKeyboardLogic.shouldCapitalise(text: "Done.", caret: 5))
        XCTAssertFalse(ModulaKeyboardLogic.shouldCapitalise(text: "hello ", caret: 6))
    }

    func testOnlyPlainWordsAreLearnable() {
        XCTAssertEqual(ModulaKeyboardLogic.learnableWord("frate"), "frate")
        XCTAssertEqual(ModulaKeyboardLogic.learnableWord("școală"), "școală")
        for rejected in ["@handle", "#tag", "https://x", "a@b.co", "1234", "a", "word1",
                         String(repeating: "x", count: 33), ""] {
            XCTAssertNil(ModulaKeyboardLogic.learnableWord(rejected), rejected)
        }
    }

    func testLearnedWordsArePerIdentityClearableAndCapped() {
        let store = ModulaKeyboardLearnedWords(defaults: defaults())
        store.learn("frate", identity: "identity-a")
        store.learn("frumos", identity: "identity-a")
        store.learn("secretword", identity: "identity-b")
        XCTAssertEqual(store.matches(prefix: "fr", identity: "identity-a"), ["frumos", "frate"])
        XCTAssertTrue(store.matches(prefix: "fr", identity: "identity-b").isEmpty)
        XCTAssertTrue(store.words(for: nil).isEmpty)
        store.learn("nobody", identity: nil)
        XCTAssertTrue(store.words(for: nil).isEmpty)
        // The identity id itself is never the storage slot.
        XCTAssertNotEqual(ModulaKeyboardLearnedWords.slot(for: "identity-a"), "identity-a")
        store.clear(identity: "identity-a")
        XCTAssertTrue(store.words(for: "identity-a").isEmpty)
        XCTAssertEqual(store.words(for: "identity-b"), ["secretword"])
    }

    func testHeightsAdaptToLandscapePadAndAccessibility() {
        XCTAssertLessThan(ModulaKeyboardLogic.height(compact: true, pad: false, accessibilitySize: false),
                          ModulaKeyboardLogic.height(compact: false, pad: false, accessibilitySize: false))
        XCTAssertGreaterThan(ModulaKeyboardLogic.height(compact: false, pad: true, accessibilitySize: false),
                             ModulaKeyboardLogic.height(compact: false, pad: false, accessibilitySize: false))
        XCTAssertGreaterThan(ModulaKeyboardLogic.height(compact: false, pad: false, accessibilitySize: true),
                             ModulaKeyboardLogic.height(compact: false, pad: false, accessibilitySize: false))
    }

    func testQuickKeysAreRealKeysInBothLanguages() {
        XCTAssertEqual(ModulaKeyboardLogic.quickKeys(language: .romanian, uppercased: false),
                       ["ă", "â", "î", "ș", "ț"])
        XCTAssertEqual(ModulaKeyboardLogic.quickKeys(language: .romanian, uppercased: true),
                       ["Ă", "Â", "Î", "Ș", "Ț"])
        XCTAssertEqual(ModulaKeyboardLogic.quickKeys(language: .english, uppercased: false),
                       [",", "'", "?", "!", "-"])
        // Shift never invents a different punctuation set.
        XCTAssertEqual(ModulaKeyboardLogic.quickKeys(language: .english, uppercased: true),
                       [",", "'", "?", "!", "-"])
    }

    func testTrackpadCaretIsAbsoluteClampedAndNeverSplitsACharacter() {
        let text = "a😀șb"
        let length = (text as NSString).length
        XCTAssertEqual(ModulaKeyboardLogic.caretTarget(in: text, start: 0, characters: 0), 0)
        XCTAssertEqual(ModulaKeyboardLogic.caretTarget(in: text, start: 0, characters: 1), 1)
        // The emoji is one step, however many UTF-16 units it holds.
        XCTAssertEqual(ModulaKeyboardLogic.caretTarget(in: text, start: 0, characters: 2),
                       1 + ("😀" as NSString).length)
        XCTAssertEqual(ModulaKeyboardLogic.caretTarget(in: text, start: 0, characters: 99), length)
        XCTAssertEqual(ModulaKeyboardLogic.caretTarget(in: text, start: length, characters: -99), 0)
        XCTAssertEqual(ModulaKeyboardLogic.caretTarget(in: text, start: length, characters: -1), length - 1)
        // A start inside a composed character settles to its beginning.
        XCTAssertEqual(ModulaKeyboardLogic.caretTarget(in: text, start: 2, characters: 0), 1)
        XCTAssertEqual(ModulaKeyboardLogic.caretTarget(in: "", start: 0, characters: 4), 0)
    }

    func testPhonePanelLeavesRealKeys() {
        // The 292pt shared panel, less 16pt of padding, the 44pt strip
        // and four 8pt gaps, shared by four equal rows: 50pt keys, with
        // the safe area outside the panel rather than eating into it.
        let height = ModulaKeyboardLogic.height(compact: false, pad: false, accessibilitySize: false)
        XCTAssertEqual(height, 292)
        XCTAssertEqual((height - 16 - 44 - 32) / 4, 50)
        // Landscape keys stay tappable; accessibility keys really grow.
        let compact = ModulaKeyboardLogic.height(compact: true, pad: false, accessibilitySize: false)
        XCTAssertGreaterThanOrEqual((compact - 16 - 40 - 24) / 4, 42)
        let accessibility = ModulaKeyboardLogic.height(compact: false, pad: false, accessibilitySize: true)
        XCTAssertGreaterThan((accessibility - 16 - 54 - 32) / 4, 50)
    }

    func testKeyboardEmojiAndTrayShareOnePanelInEveryTraits() {
        // Andrei, 2026-12-17: one footprint, so switching panels never
        // moves the field. The keyboard has no height of its own, and
        // the SwiftUI panels read the same traits the same way.
        for compact in [false, true] {
            for pad in [false, true] {
                for accessibility in [false, true] {
                    XCTAssertEqual(
                        ModulaKeyboardLogic.height(compact: compact, pad: pad, accessibilitySize: accessibility),
                        ComposerDockPanelLayout.height(compact: compact, pad: pad, accessibilitySize: accessibility))
                }
            }
        }
        XCTAssertEqual(ComposerDockPanelLayout.height(verticalSizeClass: .regular, horizontalSizeClass: .compact,
                                                      accessibilitySize: false), 292)
        XCTAssertEqual(ComposerDockPanelLayout.height(verticalSizeClass: .compact, horizontalSizeClass: .regular,
                                                      accessibilitySize: false),
                       ComposerDockPanelLayout.height(compact: true, pad: false, accessibilitySize: false))
        XCTAssertEqual(ComposerDockPanelLayout.height(verticalSizeClass: .regular, horizontalSizeClass: .regular,
                                                      accessibilitySize: false),
                       ComposerDockPanelLayout.height(compact: false, pad: true, accessibilitySize: false))
        // A split-view iPad is compact across: the phone panel, everywhere.
        XCTAssertEqual(ComposerDockPanelLayout.height(verticalSizeClass: .regular, horizontalSizeClass: .compact,
                                                      accessibilitySize: true),
                       ComposerDockPanelLayout.height(compact: false, pad: false, accessibilitySize: true))
        XCTAssertEqual(ComposerDockPanelLayout.cornerRadius, 28)
        XCTAssertEqual(ComposerDockPanelLayout.gap, 8)
        XCTAssertEqual(ComposerDockPanelLayout.horizontalInset, CGFloat(ModulaLayout.contentInset))
        // The tray's tallest measured grid fits the panel it now sits in.
        XCTAssertLessThanOrEqual(ComposerTrayLayout.height(optionCount: 8), 292)
        XCTAssertLessThanOrEqual(ComposerTrayLayout.height(optionCount: 8, accessibilitySize: true),
                                 ComposerDockPanelLayout.height(compact: false, pad: false, accessibilitySize: true))
    }

    func testInputViewIsTheKeysAndTheRealSafeArea() {
        // No plate, no air around it (Andrei, 2026-12-18): the input
        // view is the shared height itself plus the real safe area --
        // Face ID, a home button, and a safe area nobody should trust.
        XCTAssertEqual(ModulaKeyboardLogic.inputHeight(compact: false, pad: false, accessibilitySize: false,
                                                       safeAreaBottom: 34), 292 + 34)
        XCTAssertEqual(ModulaKeyboardLogic.inputHeight(compact: false, pad: false, accessibilitySize: false,
                                                       safeAreaBottom: 0), 292)
        XCTAssertEqual(ModulaKeyboardLogic.inputHeight(compact: false, pad: false, accessibilitySize: false,
                                                       safeAreaBottom: -10), 292)
    }

    func testFormattingBelongsToTheKeyboardOnlyWhileItShows() {
        // Up and showing: the keyboard owns the "Aa", the field has none.
        XCTAssertTrue(ModulaKeyboardFormattingPolicy.ownsFormatting(surface: true, enabled: true, showing: true))
        // Not reported yet: the host starts on modula, so nothing flashes.
        XCTAssertTrue(ModulaKeyboardFormattingPolicy.ownsFormatting(surface: true, enabled: true, showing: nil))
        // Switched to Apple, setting off, or a plain surface: the field's
        // tools come straight back, never unreachable.
        XCTAssertFalse(ModulaKeyboardFormattingPolicy.ownsFormatting(surface: true, enabled: true, showing: false))
        XCTAssertFalse(ModulaKeyboardFormattingPolicy.ownsFormatting(surface: true, enabled: false, showing: true))
        XCTAssertFalse(ModulaKeyboardFormattingPolicy.ownsFormatting(surface: false, enabled: true, showing: true))
    }

    func testKeyboardFormattingIsTheBarsExactTools() {
        // The strip reads barGroups itself; this pins what that means, so
        // a tool added to the bar cannot silently miss the keyboard and
        // the HTML group the bar withholds stays withheld.
        let tools = ModulaFormatTool.barGroups.flatMap { $0.1 }
        XCTAssertEqual(tools.count, Set(tools).count, "no tool twice in the strip")
        for tool in [ModulaFormatTool.bold, .italic, .underline, .strike, .highlight,
                     .heading, .quote, .bullet, .numbered, .checklist, .code, .codeBlock,
                     .color, .mention, .hashtag, .divider, .link, .clear] {
            XCTAssertTrue(tools.contains(tool), tool.rawValue)
        }
        for tool in [ModulaFormatTool.kbd, .mark, .sub, .htmlSup, .details, .abbr] {
            XCTAssertFalse(tools.contains(tool), tool.rawValue)
        }
        // Every colour the menu offers is a colour the editor renders.
        for name in ModulaFormatTool.colourNames {
            XCTAssertNotNil(ModulaMarkup.colorUI[name], name)
            XCTAssertNotNil(ModulaMarkup.colors[name], name)
        }
    }

    func testEmojiKeyOnlyEverOpensTheRealPanel() {
        // Andrei, 2026-12-18: one emoji experience. The keyboard's
        // emoji key exists only where the surface hands it the real
        // emoji panel to open; without a handler there is no key, and
        // the keyboard keeps no emoji page of its own to fall back to.
        XCTAssertTrue(ModulaKeyboardEmojiPolicy.showsEmojiKey(hasPanelHandler: true))
        XCTAssertFalse(ModulaKeyboardEmojiPolicy.showsEmojiKey(hasPanelHandler: false))
    }

    func testKeyboardIsOffByDefaultAndPurgedWithAccount() {
        let defaults = defaults()
        XCTAssertNil(defaults.object(forKey: ModulaPreferences.Key.modulaKeyboard))
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeys.contains(ModulaKeyboardLearnedWords.storageKey))
    }
}
