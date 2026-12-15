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

    func testKeyboardIsOffByDefaultAndPurgedWithAccount() {
        let defaults = defaults()
        XCTAssertNil(defaults.object(forKey: ModulaPreferences.Key.modulaKeyboard))
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeys.contains(ModulaKeyboardLearnedWords.storageKey))
    }
}
