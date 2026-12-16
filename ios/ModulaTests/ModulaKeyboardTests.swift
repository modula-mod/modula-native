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

    func testPhoneHeightLeavesRealKeysAboveTheSafeArea() {
        // 318 total, less a 34pt home-indicator safe area, the 46pt strip,
        // four 9pt gaps and 8pt of padding, shared by four equal rows.
        let height = ModulaKeyboardLogic.height(compact: false, pad: false, accessibilitySize: false)
        XCTAssertEqual(height, 318)
        XCTAssertGreaterThanOrEqual((height - 34 - 46 - 36 - 8) / 4, 48)
    }

    func testKeyboardIsOffByDefaultAndPurgedWithAccount() {
        let defaults = defaults()
        XCTAssertNil(defaults.object(forKey: ModulaPreferences.Key.modulaKeyboard))
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeys.contains(ModulaKeyboardLearnedWords.storageKey))
    }
}
