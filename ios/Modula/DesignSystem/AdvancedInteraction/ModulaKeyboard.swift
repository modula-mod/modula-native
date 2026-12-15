import CryptoKit
import SwiftUI
import UIKit

// MARK: - modula keyboard (in-app, optional)
//
// Andrei, 2026-12-15: our own keyboard inside the app first, optional,
// with the Apple keyboard always one tap away. Apple does not let an app
// restyle the system keyboard, so this is a real `UIInputView` attached
// only to eligible editors (the shared composer and the post editor).
//
// Honest limits, stated in Settings too: suggestions come from
// `UITextChecker` completions/guesses plus words learned on this device;
// that is not Apple's autocorrect, there is no swipe typing and no
// dictation in this keyboard (the composer's own mic still dictates).
// Nothing typed is logged or sent anywhere: learned words are a local
// per-identity list, clearable in Settings and purged with the account.
// Secure, password, payment, email and handle fields never get it --
// eligibility is opt-in at the editor, and those fields are not editors.

enum ModulaKeyboardLanguage: String, CaseIterable, Sendable {
    case english = "en"
    case romanian = "ro"

    var title: String { self == .english ? "English" : "Română" }
    var shortTitle: String { self == .english ? "EN" : "RO" }
    var spaceTitle: String { self == .english ? "space" : "spațiu" }
}

/// Pure keyboard maths/text rules, kept out of the view so they are testable
/// without a window.
enum ModulaKeyboardLogic {
    static let letterRows = [
        ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
        ["a", "s", "d", "f", "g", "h", "j", "k", "l"],
        ["z", "x", "c", "v", "b", "n", "m"],
    ]
    static let numberRows = [
        ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"],
        ["-", "/", ":", ";", "(", ")", "£", "&", "@", "\""],
        [".", ",", "?", "!", "'", "#", "%"],
    ]
    static let symbolRows = [
        ["[", "]", "{", "}", "#", "%", "^", "*", "+", "="],
        ["_", "\\", "|", "~", "<", ">", "€", "$", "•", "·"],
        [".", ",", "?", "!", "'", "…", "—"],
    ]
    static let emojiRows = [
        ["😀", "😂", "🥰", "😍", "😎", "🤔", "😮", "😢", "🙏", "👀"],
        ["❤️", "🔥", "👍", "👏", "🎉", "✨", "💡", "🤞", "🫶", "💪"],
        ["🌸", "⭐️", "🌙", "☀️", "🍀", "🎮", "📸", "🎵"],
    ]

    /// Long-press alternates. Romanian diacritics are first in Romanian;
    /// they stay reachable in English too, because people mix languages.
    static func alternates(for key: String, language: ModulaKeyboardLanguage) -> [String] {
        let base = key.lowercased()
        let romanian: [String: [String]] = [
            "a": ["ă", "â"], "i": ["î"], "s": ["ș"], "t": ["ț"],
        ]
        let general: [String: [String]] = [
            "a": ["à", "á", "ä", "æ"], "e": ["è", "é", "ê", "ë"],
            "i": ["ì", "í", "ï"], "o": ["ò", "ó", "ô", "ö", "ø"],
            "u": ["ù", "ú", "û", "ü"], "c": ["ç"], "n": ["ñ"],
            "s": ["ß"], "y": ["ÿ"], "l": ["ł"], "z": ["ż", "ź"],
            ".": ["…"], "?": ["¿"], "!": ["¡"], "£": ["€", "$", "¥", "lei"],
            "-": ["—", "–", "•"], "'": ["’", "‘", "`"], "\"": ["“", "”", "«", "»"],
        ]
        var result = language == .romanian
            ? (romanian[base] ?? []) + (general[base] ?? [])
            : (general[base] ?? []) + (romanian[base] ?? [])
        var seen = Set<String>()
        result = result.filter { seen.insert($0).inserted }
        return key == base ? result : result.map { $0.uppercased() }
    }

    /// The word the caret is in or just after, in UTF-16 terms (the terms
    /// `UITextView.selectedRange` and `UITextChecker` both speak).
    static func wordRange(in text: String, caret: Int) -> NSRange {
        let ns = text as NSString
        let location = min(max(caret, 0), ns.length)
        let letters = CharacterSet.letters.union(CharacterSet(charactersIn: "'’-"))
        var start = location
        while start > 0 {
            let range = ns.rangeOfComposedCharacterSequence(at: start - 1)
            let piece = ns.substring(with: range)
            guard piece.unicodeScalars.allSatisfy({ letters.contains($0) }) else { break }
            start = range.location
        }
        var end = location
        while end < ns.length {
            let range = ns.rangeOfComposedCharacterSequence(at: end)
            let piece = ns.substring(with: range)
            guard piece.unicodeScalars.allSatisfy({ letters.contains($0) }) else { break }
            end = range.location + range.length
        }
        // A lone apostrophe or hyphen is punctuation, not a word.
        let word = ns.substring(with: NSRange(location: start, length: end - start))
        guard word.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) else {
            return NSRange(location: location, length: 0)
        }
        return NSRange(location: start, length: end - start)
    }

    /// Sentence case: start of the text, after a line break, or after
    /// sentence punctuation and a space. Never mid-word, never after an
    /// abbreviation-like single letter is claimed -- this stays simple and
    /// predictable rather than clever and surprising.
    static func shouldCapitalise(text: String, caret: Int) -> Bool {
        let ns = text as NSString
        let location = min(max(caret, 0), ns.length)
        guard location > 0 else { return true }
        let before = ns.substring(to: location)
        if before.hasSuffix("\n") { return true }
        let trimmed = before.reversed().drop(while: { $0 == " " })
        guard let last = trimmed.first else { return true }
        // Only when a space really separates the sentences.
        return before.hasSuffix(" ") && ".!?…".contains(last)
    }

    /// A word worth remembering: letters only, no handles, tags, links,
    /// addresses or numbers, and never anything long enough to be a secret.
    static func learnableWord(_ raw: String) -> String? {
        let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...32).contains(word.count),
              !word.contains("@"), !word.contains("#"), !word.contains("/"),
              !word.contains("."), !word.contains(":"),
              word.unicodeScalars.allSatisfy({
                  CharacterSet.letters.contains($0) || "'’-".unicodeScalars.contains($0)
              }),
              word.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) })
        else { return nil }
        return word
    }

    static func height(compact: Bool, pad: Bool, accessibilitySize: Bool) -> CGFloat {
        if pad { return accessibilitySize ? 360 : 324 }
        if compact { return accessibilitySize ? 252 : 224 }
        return accessibilitySize ? 336 : 296
    }
}

/// Learned words: one local blob, keyed by a hash of the identity (the id
/// itself is never written), capped, clearable, and listed in the central
/// account purge so a switch takes it with the departing account.
@MainActor
final class ModulaKeyboardLearnedWords {
    static let storageKey = "keyboard.learnedWords.v1"
    static let cap = 400
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    static func slot(for identity: String) -> String {
        SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private var blob: [String: [String]] {
        get {
            guard let data = defaults.data(forKey: Self.storageKey),
                  let value = try? JSONDecoder().decode([String: [String]].self, from: data)
            else { return [:] }
            return value
        }
        set {
            if newValue.isEmpty {
                defaults.removeObject(forKey: Self.storageKey)
            } else if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Self.storageKey)
            }
        }
    }

    func words(for identity: String?) -> [String] {
        guard let identity, !identity.isEmpty else { return [] }
        return blob[Self.slot(for: identity)] ?? []
    }

    func learn(_ raw: String, identity: String?) {
        guard let identity, !identity.isEmpty,
              let word = ModulaKeyboardLogic.learnableWord(raw) else { return }
        var all = blob
        let slot = Self.slot(for: identity)
        var words = all[slot] ?? []
        words.removeAll { $0.lowercased() == word.lowercased() }
        words.insert(word, at: 0)
        all[slot] = Array(words.prefix(Self.cap))
        blob = all
    }

    func clear(identity: String?) {
        guard let identity, !identity.isEmpty else { return }
        var all = blob
        all.removeValue(forKey: Self.slot(for: identity))
        blob = all
    }

    func matches(prefix: String, identity: String?) -> [String] {
        guard !prefix.isEmpty else { return [] }
        let needle = prefix.lowercased()
        return words(for: identity).filter {
            $0.lowercased().hasPrefix(needle) && $0.lowercased() != needle
        }
    }
}

/// What an editor hands the keyboard. `identity` nil means suggestions
/// still work but nothing is learned.
struct ModulaKeyboardConfiguration {
    var identity: String?
    var returnSends = false
    var autoCapitalise = true
    var onReturn: () -> Void = {}
}

/// Owns the input view and the Apple-side accessory for one editor, and
/// the one-tap switch between them. The editor's coordinator keeps it.
@MainActor
final class ModulaKeyboardHost {
    private weak var textView: UITextView?
    private var keyboard: ModulaKeyboardView?
    private var accessory: UIView?
    private var showingModula = true
    private var installed = false

    func update(_ textView: UITextView, enabled: Bool, configuration: ModulaKeyboardConfiguration) {
        self.textView = textView
        guard enabled, !textView.isSecureTextEntry else {
            if installed {
                textView.inputView = nil
                textView.inputAccessoryView = nil
                installed = false
                if textView.isFirstResponder { textView.reloadInputViews() }
            }
            return
        }
        let keyboard = keyboard ?? ModulaKeyboardView(frame: CGRect(x: 0, y: 0, width: 390, height: 296), inputViewStyle: .keyboard)
        self.keyboard = keyboard
        keyboard.textView = textView
        keyboard.configuration = configuration
        keyboard.onApple = { [weak self] in self?.show(modula: false) }
        if accessory == nil { accessory = makeAccessory() }
        installed = true
        apply()
        keyboard.refreshSuggestions()
    }

    private func show(modula: Bool) {
        showingModula = modula
        apply()
        if textView?.isFirstResponder == true { textView?.reloadInputViews() }
        HapticEngine.shared.play(.selection)
    }

    private func apply() {
        guard let textView, installed else { return }
        let input: UIView? = showingModula ? keyboard : nil
        let bar: UIView? = showingModula ? nil : accessory
        if textView.inputView !== input { textView.inputView = input }
        if textView.inputAccessoryView !== bar { textView.inputAccessoryView = bar }
    }

    /// The bar over Apple's keyboard: one tap back, nothing else taken.
    private func makeAccessory() -> UIView {
        let bar = UIInputView(frame: CGRect(x: 0, y: 0, width: 320, height: 46), inputViewStyle: .keyboard)
        var config = UIButton.Configuration.plain()
        config.title = "modula keyboard"
        config.image = UIImage(systemName: "keyboard")
        config.imagePadding = 7
        config.baseForegroundColor = .label
        let button = UIButton(configuration: config)
        button.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.accessibilityIdentifier = "keyboard.showModula"
        button.addAction(UIAction { [weak self] _ in self?.show(modula: true) }, for: .touchUpInside)
        button.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(button)
        NSLayoutConstraint.activate([
            button.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -10),
            button.topAnchor.constraint(equalTo: bar.topAnchor),
            button.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
        ])
        return bar
    }
}

@MainActor
final class ModulaKeyboardView: UIInputView {
    weak var textView: UITextView?
    var configuration = ModulaKeyboardConfiguration()
    var onApple: () -> Void = {}

    private enum Page { case letters, numbers, symbols, emoji }
    private var page: Page = .letters
    private var shifted = false
    private var capsLocked = false
    private var lastShiftTap: Date?
    private var language: ModulaKeyboardLanguage {
        get { ModulaKeyboardLanguage(rawValue: UserDefaults.standard.string(forKey: ModulaPreferences.Key.keyboardLanguage) ?? "") ?? .english }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: ModulaPreferences.Key.keyboardLanguage) }
    }
    private let learned = ModulaKeyboardLearnedWords()
    private let checker = UITextChecker()
    private let root = UIStackView()
    private let suggestionStack = UIStackView()
    private var alternates: [String] = []
    private var deleteTimer: Timer?
    private var deleteTouched = false
    private var preview: UILabel?
    private var lastSuggestionKey = ""
    /// The app's own live palette (themes, accent, downloaded theme),
    /// resolved against this view's traits on every rebuild. UIKit does
    /// not observe the store, so trait changes and host updates rebuild.
    private var palette: ModulaPalette {
        let scheme: ColorScheme = traitCollection.userInterfaceStyle == .dark ? .dark : .light
        let contrast = traitCollection.accessibilityContrast == .high
        if let store = ModulaLiveAppearance.shared.store {
            return ModulaPalette.resolve(store, scheme: scheme, increasedContrast: contrast)
        }
        return ModulaPalette.resolve(scheme: scheme, light: .standard, dark: .standard,
                                     accent: .accentColor, increasedContrast: contrast)
    }

    override init(frame: CGRect, inputViewStyle: UIInputView.Style) {
        super.init(frame: frame, inputViewStyle: inputViewStyle)
        allowsSelfSizing = true
        root.axis = .vertical
        root.spacing = 7
        root.distribution = .fill
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(greaterThanOrEqualTo: safeAreaLayoutGuide.leadingAnchor, constant: 5),
            root.trailingAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.trailingAnchor, constant: -5),
            root.centerXAnchor.constraint(equalTo: centerXAnchor),
            root.widthAnchor.constraint(lessThanOrEqualToConstant: 780),
            root.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            root.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -5),
        ])
        let fill = root.widthAnchor.constraint(equalTo: safeAreaLayoutGuide.widthAnchor, constant: -10)
        fill.priority = .defaultHigh
        fill.isActive = true
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric,
               height: ModulaKeyboardLogic.height(
                   compact: traitCollection.verticalSizeClass == .compact,
                   pad: traitCollection.userInterfaceIdiom == .pad,
                   accessibilitySize: traitCollection.preferredContentSizeCategory.isAccessibilityCategory))
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        invalidateIntrinsicContentSize()
        rebuild()
    }

    // MARK: Layout

    private func rebuild() {
        backgroundColor = UIColor(palette.canvas)
        root.arrangedSubviews.forEach { $0.removeFromSuperview() }
        root.addArrangedSubview(toolbar())
        switch page {
        case .letters:
            let rows = ModulaKeyboardLogic.letterRows
            root.addArrangedSubview(keyRow(rows[0].map(displayed)))
            root.addArrangedSubview(inset(keyRow(rows[1].map(displayed)), by: 18))
            root.addArrangedSubview(thirdRow(rows[2].map(displayed)))
        case .numbers, .symbols:
            let rows = page == .numbers ? ModulaKeyboardLogic.numberRows : ModulaKeyboardLogic.symbolRows
            root.addArrangedSubview(keyRow(rows[0]))
            root.addArrangedSubview(keyRow(rows[1]))
            root.addArrangedSubview(thirdRow(rows[2], pageKey: page == .numbers ? "#+=" : "123"))
        case .emoji:
            for row in ModulaKeyboardLogic.emojiRows { root.addArrangedSubview(keyRow(row, emoji: true)) }
        }
        root.addArrangedSubview(bottomRow())
        lastSuggestionKey = ""
        refreshSuggestions()
    }

    private func displayed(_ key: String) -> String {
        (shifted || capsLocked) ? key.uppercased() : key
    }

    private func toolbar() -> UIView {
        let stack = UIStackView()
        stack.spacing = 4
        stack.alignment = .fill
        let apple = smallButton("Apple", label: "Apple keyboard", id: "keyboard.showApple") { [weak self] in self?.onApple() }
        let lang = smallButton(language.shortTitle, label: "Keyboard language, \(language.title)", id: "keyboard.language") { [weak self] in
            guard let self else { return }
            language = language == .english ? .romanian : .english
            rebuild()
        }
        suggestionStack.spacing = 4
        suggestionStack.distribution = .fillEqually
        let emoji = iconButton(page == .emoji ? "keyboard" : "face.smiling",
                               label: page == .emoji ? "Letters" : "Emoji", id: "keyboard.emoji") { [weak self] in
            guard let self else { return }
            page = page == .emoji ? .letters : .emoji
            rebuild()
        }
        // Clipboard only on this explicit tap; it is never read to decide
        // whether the button shows.
        let paste = iconButton("doc.on.clipboard", label: "Paste", id: "keyboard.paste") { [weak self] in
            guard let self, let text = UIPasteboard.general.string, !text.isEmpty else { return }
            insert(text)
        }
        [apple, lang, suggestionStack, emoji, paste].forEach { stack.addArrangedSubview($0) }
        suggestionStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        stack.heightAnchor.constraint(equalToConstant: 42).isActive = true
        return stack
    }

    private func inset(_ view: UIView, by amount: CGFloat) -> UIView {
        let wrapper = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: amount),
            view.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -amount),
            view.topAnchor.constraint(equalTo: wrapper.topAnchor),
            view.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
        ])
        return wrapper
    }

    private func keyRow(_ keys: [String], emoji: Bool = false) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: keys.map { keyButton($0, emoji: emoji) })
        stack.spacing = 5
        stack.distribution = .fillEqually
        return stack
    }

    private func thirdRow(_ keys: [String], pageKey: String? = nil) -> UIStackView {
        let stack = UIStackView()
        stack.spacing = 5
        if let pageKey {
            let button = functionButton(pageKey, label: pageKey == "123" ? "Numbers" : "Symbols") { [weak self] in
                guard let self else { return }
                page = page == .numbers ? .symbols : .numbers
                rebuild()
            }
            stack.addArrangedSubview(button)
            button.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.13).isActive = true
        } else {
            let symbol = capsLocked ? "capslock.fill" : (shifted ? "shift.fill" : "shift")
            let button = functionButton(nil, symbol: symbol, label: capsLocked ? "Caps lock on" : "Shift", id: "keyboard.shift") { [weak self] in
                guard let self else { return }
                let now = Date()
                if let last = lastShiftTap, now.timeIntervalSince(last) < 0.35, !capsLocked {
                    capsLocked = true; shifted = false
                } else if capsLocked {
                    capsLocked = false; shifted = false
                } else {
                    shifted.toggle()
                }
                lastShiftTap = now
                rebuild()
            }
            stack.addArrangedSubview(button)
            button.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.13).isActive = true
        }
        let letters = keyRow(keys)
        stack.addArrangedSubview(letters)
        let delete = deleteButton()
        stack.addArrangedSubview(delete)
        delete.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.13).isActive = true
        return stack
    }

    private func bottomRow() -> UIStackView {
        let stack = UIStackView()
        stack.spacing = 5
        let pageButton = functionButton(page == .letters || page == .emoji ? "123" : "ABC",
                                        label: page == .letters || page == .emoji ? "Numbers and symbols" : "Letters",
                                        id: "keyboard.page") { [weak self] in
            guard let self else { return }
            page = (page == .letters || page == .emoji) ? .numbers : .letters
            rebuild()
        }
        let left = functionButton(nil, symbol: "chevron.left", label: "Move cursor left") { [weak self] in self?.moveCursor(-1) }
        let right = functionButton(nil, symbol: "chevron.right", label: "Move cursor right") { [weak self] in self?.moveCursor(1) }
        let space = keyButton(language.spaceTitle, space: true)
        space.accessibilityLabel = "Space"
        let punctuation = keyButton(".")
        let ret = functionButton(nil, symbol: configuration.returnSends ? "paperplane.fill" : "return.left",
                                 label: configuration.returnSends ? "Send" : "Return", id: "keyboard.return") { [weak self] in
            self?.returnTapped()
        }
        // House rule: primary actions are neutral, never the accent.
        ret.backgroundColor = UIColor(palette.primary)
        ret.tintColor = UIColor(palette.canvas)
        [pageButton, left, right, space, punctuation, ret].forEach { stack.addArrangedSubview($0) }
        pageButton.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.14).isActive = true
        left.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.08).isActive = true
        right.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.08).isActive = true
        punctuation.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.09).isActive = true
        ret.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.15).isActive = true
        return stack
    }

    // MARK: Buttons

    private func styled(_ button: UIButton, function: Bool = false) -> UIButton {
        button.backgroundColor = function ? UIColor(palette.surface) : UIColor(palette.elevated)
        button.layer.cornerRadius = 8
        button.layer.cornerCurve = .continuous
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = 0.18
        button.layer.shadowOffset = CGSize(width: 0, height: 1)
        button.layer.shadowRadius = 0
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.7
        button.setContentHuggingPriority(.defaultLow, for: .vertical)
        return button
    }

    private func keyButton(_ key: String, emoji: Bool = false, space: Bool = false) -> UIButton {
        let button = styled(UIButton(type: .system))
        button.setTitle(key, for: .normal)
        button.setTitleColor(UIColor(palette.primary), for: .normal)
        button.titleLabel?.font = emoji ? .preferredFont(forTextStyle: .title2)
            : .preferredFont(forTextStyle: space ? .subheadline : .title3)
        button.accessibilityLabel = key
        button.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if space { spaceTapped() } else { insert(key); afterCharacter() }
        }, for: .touchUpInside)
        if !emoji && !space {
            button.addAction(UIAction { [weak self, weak button] _ in
                guard let self, let button else { return }
                showPreview(key, over: button)
            }, for: .touchDown)
            for event: UIControl.Event in [.touchUpInside, .touchUpOutside, .touchCancel] {
                button.addAction(UIAction { [weak self] _ in self?.preview?.removeFromSuperview(); self?.preview = nil }, for: event)
            }
            let options = ModulaKeyboardLogic.alternates(for: key, language: language)
            if !options.isEmpty {
                button.addGestureRecognizer(ModulaKeyboardLongPress { [weak self] in
                    guard let self else { return }
                    alternates = options
                    lastSuggestionKey = ""
                    refreshSuggestions()
                    HapticEngine.shared.play(.selection)
                })
            }
        }
        return button
    }

    private func functionButton(_ title: String?, symbol: String? = nil, label: String,
                                id: String? = nil, action: @escaping () -> Void) -> UIButton {
        let button = styled(UIButton(type: .system), function: true)
        button.setTitle(title, for: .normal)
        button.setTitleColor(UIColor(palette.primary), for: .normal)
        button.tintColor = UIColor(palette.primary)
        if let symbol { button.setImage(UIImage(systemName: symbol), for: .normal) }
        button.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
        button.accessibilityLabel = label
        button.accessibilityIdentifier = id
        button.addAction(UIAction { _ in HapticEngine.shared.play(.selection); action() }, for: .touchUpInside)
        return button
    }

    private func smallButton(_ title: String, label: String, id: String, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.setTitleColor(UIColor(palette.primary), for: .normal)
        button.titleLabel?.font = .preferredFont(forTextStyle: .footnote)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.accessibilityLabel = label
        button.accessibilityIdentifier = id
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    private func iconButton(_ symbol: String, label: String, id: String, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.tintColor = UIColor(palette.primary)
        button.accessibilityLabel = label
        button.accessibilityIdentifier = id
        button.widthAnchor.constraint(equalToConstant: 38).isActive = true
        button.addAction(UIAction { _ in HapticEngine.shared.play(.selection); action() }, for: .touchUpInside)
        return button
    }

    private func deleteButton() -> UIButton {
        let button = styled(UIButton(type: .system), function: true)
        button.setImage(UIImage(systemName: "delete.left"), for: .normal)
        button.tintColor = UIColor(palette.primary)
        button.accessibilityLabel = "Delete"
        button.accessibilityIdentifier = "keyboard.delete"
        button.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            deleteTouched = true
            deleteBackward()
            deleteTimer?.invalidate()
            // Hold to keep deleting, faster after the first pause.
            deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.deleteTouched else { return }
                    self.deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.07, repeats: true) { [weak self] _ in
                        Task { @MainActor in self?.deleteBackward() }
                    }
                }
            }
        }, for: .touchDown)
        for event: UIControl.Event in [.touchUpInside, .touchUpOutside, .touchCancel] {
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                // VoiceOver activation arrives as touch-up with no touch-down.
                if event == .touchUpInside && !deleteTouched { deleteBackward() }
                deleteTouched = false
                deleteTimer?.invalidate()
                deleteTimer = nil
            }, for: event)
        }
        return button
    }

    private func showPreview(_ key: String, over button: UIButton) {
        guard !UIAccessibility.isReduceMotionEnabled, !UIAccessibility.isVoiceOverRunning else { return }
        preview?.removeFromSuperview()
        let label = UILabel()
        label.text = key
        label.font = .preferredFont(forTextStyle: .largeTitle)
        label.textAlignment = .center
        label.backgroundColor = UIColor(palette.elevated)
        label.textColor = UIColor(palette.primary)
        label.layer.cornerRadius = 10
        label.layer.cornerCurve = .continuous
        label.clipsToBounds = true
        label.isAccessibilityElement = false
        let frame = button.convert(button.bounds, to: self)
        label.frame = CGRect(x: frame.midX - 28, y: frame.minY - 58, width: 56, height: 58)
        addSubview(label)
        preview = label
    }

    // MARK: Editing

    private func insert(_ text: String) {
        textView?.insertText(text)
        alternates = []
        refreshSuggestions(force: true)
    }

    private func afterCharacter() {
        HapticEngine.shared.play(.selectionChanged)
        if shifted && !capsLocked { shifted = false; rebuild() }
    }

    private func deleteBackward() {
        textView?.deleteBackward()
        alternates = []
        refreshSuggestions(force: true)
    }

    private func spaceTapped() {
        learnCurrentWord()
        insert(" ")
        HapticEngine.shared.play(.selectionChanged)
        applyAutoCapitalise()
    }

    private func returnTapped() {
        learnCurrentWord()
        // Always through the text view: the editor delegate decides
        // Return-to-send, list continuation and IME refusal, exactly as
        // it does for the system keyboard. No second send path here.
        insert("\n")
        applyAutoCapitalise()
    }

    private func moveCursor(_ delta: Int) {
        guard let textView else { return }
        let length = (textView.text as NSString).length
        let selection = textView.selectedRange
        let base = delta < 0 ? selection.location : selection.location + selection.length
        var target = min(max(base + delta, 0), length)
        // Never land inside a composed character.
        if target > 0 && target < length {
            let range = (textView.text as NSString).rangeOfComposedCharacterSequence(at: target)
            if range.location < target { target = delta < 0 ? range.location : range.location + range.length }
        }
        textView.selectedRange = NSRange(location: target, length: 0)
        refreshSuggestions(force: true)
    }

    private func applyAutoCapitalise() {
        guard configuration.autoCapitalise, page == .letters, !capsLocked, let textView else { return }
        let wanted = ModulaKeyboardLogic.shouldCapitalise(text: textView.text, caret: textView.selectedRange.location)
        if wanted != shifted { shifted = wanted; rebuild() }
    }

    private func currentWord() -> (range: NSRange, word: String)? {
        guard let textView else { return nil }
        let range = ModulaKeyboardLogic.wordRange(in: textView.text, caret: textView.selectedRange.location)
        guard range.length > 0 else { return nil }
        return (range, (textView.text as NSString).substring(with: range))
    }

    private func learnCurrentWord() {
        guard let current = currentWord() else { return }
        learned.learn(current.word, identity: configuration.identity)
    }

    // MARK: Suggestions

    func refreshSuggestions(force: Bool = false) {
        let current = currentWord()
        let key = "\(language.rawValue)|\(alternates.joined(separator: ","))|\(current?.word ?? "")|\(textView?.selectedRange.location ?? 0)"
        guard force || key != lastSuggestionKey else { return }
        lastSuggestionKey = key
        suggestionStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if !alternates.isEmpty {
            for option in alternates.prefix(6) {
                suggestionStack.addArrangedSubview(suggestionButton(option) { [weak self] in
                    guard let self else { return }
                    insert(option)
                    afterCharacter()
                })
            }
            return
        }
        guard let current, let textView, page == .letters else { return }
        var seen = Set<String>()
        var options: [String] = []
        func add(_ values: [String]?) {
            for value in values ?? [] where seen.insert(value.lowercased()).inserted {
                if value.lowercased() != current.word.lowercased() { options.append(value) }
            }
        }
        add(learned.matches(prefix: current.word, identity: configuration.identity))
        let code = UITextChecker.availableLanguages.contains(language.rawValue) ? language.rawValue : "en"
        add(checker.completions(forPartialWordRange: current.range, in: textView.text, language: code))
        if options.count < 3 {
            add(checker.guesses(forWordRange: current.range, in: textView.text, language: code))
        }
        for option in options.prefix(3) {
            suggestionStack.addArrangedSubview(suggestionButton(option) { [weak self] in
                guard let self, let textView = self.textView,
                      let now = self.currentWord() else { return }
                textView.selectedRange = now.range
                self.learned.learn(option, identity: self.configuration.identity)
                self.insert(option + " ")
                self.applyAutoCapitalise()
            })
        }
    }

    private func suggestionButton(_ title: String, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.setTitleColor(UIColor(palette.primary), for: .normal)
        button.titleLabel?.font = .preferredFont(forTextStyle: .body)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.lineBreakMode = .byTruncatingTail
        button.accessibilityLabel = title
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }
}

/// Long-press with a closure, fired once when the press is recognised.
@MainActor
private final class ModulaKeyboardLongPress: UILongPressGestureRecognizer {
    private let handler: () -> Void
    init(_ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(fired))
        minimumPressDuration = 0.35
    }
    @objc private func fired() { if state == .began { handler() } }
}

/// Multiline editor for surfaces that normally use a SwiftUI `TextField`
/// (In-Mail body). Hosts show it only while the modula keyboard is on, so
/// the off path keeps the exact field it always had.
struct ModulaKeyboardEditor: View {
    let prompt: String
    @Binding var text: String
    var identity: String?
    var maxLines: CGFloat = 16
    @State private var focused = false
    @State private var controller = ModulaRichEditorController()

    var body: some View {
        ModulaRichTextEditor(
            text: $text,
            isFocused: $focused,
            controller: controller,
            spellCheck: ModulaPreferences.composerAutocorrect,
            autocapitalize: ModulaPreferences.composerAutoCapitalise,
            richText: false,
            maxLines: maxLines,
            keyboardIdentity: identity,
            keyboardEligible: true
        )
        .overlay(alignment: .topLeading) {
            if text.isEmpty {
                Text(prompt).foregroundStyle(.tertiary).padding(.top, 11).allowsHitTesting(false)
            }
        }
        .accessibilityLabel(prompt)
    }
}
