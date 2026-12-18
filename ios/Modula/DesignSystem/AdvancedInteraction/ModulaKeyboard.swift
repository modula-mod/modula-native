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
//
// Emoji is not a page of this keyboard any more (Andrei, 2026-12-18:
// "we have a button for emojis inside the keyboard, should open the one
// we already have"). The emoji key asks the surface for its real emoji
// panel -- the same Emoji/Faces/Stickers panel, with search, frequently
// used and categories, that the field's own emoji button opens -- and
// the keyboard steps aside while it is up, exactly as it does for the
// "+" tray; tapping the text brings the keyboard back. A surface with
// no panel hands no handler, and then the keyboard has no emoji key at
// all: never a second, lesser grid of the keyboard's own.

enum ModulaKeyboardLanguage: String, CaseIterable, Sendable {
    case english = "en"
    case romanian = "ro"

    var title: String { self == .english ? "English" : "Română" }
    var shortTitle: String { self == .english ? "EN" : "RO" }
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

    /// The visible panel's height: the shared dock panel the emoji
    /// panel and the "+" tray also take (Andrei, 2026-12-17), never a
    /// keyboard-only number again. The view pins all four key rows to
    /// one equal height, so this only chooses how tall that shared row
    /// is: 50pt keys on a phone, more at accessibility sizes, less in
    /// landscape, and switching panels never moves the field.
    static func height(compact: Bool, pad: Bool, accessibilitySize: Bool) -> CGFloat {
        ComposerDockPanelLayout.height(compact: compact, pad: pad, accessibilitySize: accessibilitySize)
    }

    /// The whole input view around that panel: the same air above and
    /// below it the other panels sit in, plus whatever home-indicator
    /// safe area the system really gives this device -- read live, not
    /// assumed at 34pt, so a home-button phone gets no phantom slab.
    static func inputHeight(compact: Bool, pad: Bool, accessibilitySize: Bool,
                            safeAreaBottom: CGFloat) -> CGFloat {
        ComposerDockPanelLayout.gap * 2
            + height(compact: compact, pad: pad, accessibilitySize: accessibilitySize)
            + max(safeAreaBottom, 0)
    }

    /// What the suggestion strip offers when there is no word to
    /// complete: real keys, never invented predictions. Romanian gets
    /// its diacritics without a long press; English gets the punctuation
    /// the letter page has no room for. Case follows shift.
    static func quickKeys(language: ModulaKeyboardLanguage, uppercased: Bool) -> [String] {
        let keys = language == .romanian ? ["ă", "â", "î", "ș", "ț"] : [",", "'", "?", "!", "-"]
        return uppercased ? keys.map { $0.uppercased() } : keys
    }

    /// The caret after moving `characters` composed characters from
    /// `start` (UTF-16), clamped to the text and never landing inside
    /// an emoji or a combined diacritic. This is the space-bar trackpad's
    /// whole maths, so a drag is absolute from where it began and can
    /// never drift.
    static func caretTarget(in text: String, start: Int, characters: Int) -> Int {
        let ns = text as NSString
        var location = min(max(start, 0), ns.length)
        if location > 0, location < ns.length {
            let range = ns.rangeOfComposedCharacterSequence(at: location)
            if range.location < location { location = range.location }
        }
        var remaining = abs(characters)
        while remaining > 0 {
            if characters > 0 {
                guard location < ns.length else { break }
                let range = ns.rangeOfComposedCharacterSequence(at: location)
                location = range.location + range.length
            } else {
                guard location > 0 else { break }
                location = ns.rangeOfComposedCharacterSequence(at: location - 1).location
            }
            remaining -= 1
        }
        return location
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

/// The real formatting a rich surface hands the keyboard (Andrei,
/// 2026-12-17: formatting inside the actual keyboard). The same
/// controller, tool groups, link sheet and translation the field's bar
/// uses -- the keyboard's "Aa" is that bar moved, never a second set of
/// tools that could drift from it. The controller is weak: the editor
/// owns it, and a keyboard outliving its field offers nothing.
struct ModulaKeyboardFormatting {
    weak var controller: ModulaRichEditorController?
    var onLink: () -> Void
    /// Nil while there is nothing to translate, exactly as in the bar.
    var onTranslate: (() -> Void)?
}

/// Who owns the "Aa" right now. Pure, so the Apple-switch rule is
/// testable: the modula keyboard owns formatting only on an eligible
/// surface, with the setting on, while it is really the keyboard
/// showing. `showing` nil is "the host has not reported yet", and the
/// host always starts on the modula keyboard, so nothing flashes.
enum ModulaKeyboardFormattingPolicy {
    static func ownsFormatting(surface: Bool, enabled: Bool, showing: Bool?) -> Bool {
        surface && enabled && (showing ?? true)
    }
}

/// Where the keyboard's emoji key leads. Pure, so the one-picker rule
/// is testable: a surface with the app's emoji panel hands the keyboard
/// a handler and the key opens that panel; a surface without one gets
/// no emoji key at all, rather than a cut-down grid of the keyboard's
/// own (Andrei, 2026-12-18).
enum ModulaKeyboardEmojiPolicy {
    static func showsEmojiKey(hasPanelHandler: Bool) -> Bool { hasPanelHandler }
}

/// What an editor hands the keyboard. `identity` nil means suggestions
/// still work but nothing is learned.
struct ModulaKeyboardConfiguration {
    var identity: String?
    var returnSends = false
    var autoCapitalise = true
    /// The surface's own colour when it has one (a chat theme accent).
    /// It only ever tints the keyboard's material a few percent -- key
    /// faces and ink stay the palette's, so no chat theme can wash out
    /// the letters. Nil means the app accent.
    var tint: Color?
    /// Rich surfaces only; nil is a plain keyboard with no "Aa".
    var formatting: ModulaKeyboardFormatting?
    /// Reports which keyboard is really showing, so the host's field
    /// tools return the moment Apple's keyboard takes over.
    var onKeyboardChange: ((Bool) -> Void)?
    var onReturn: () -> Void = {}
    /// The surface's real emoji panel (Emoji/Faces/Stickers, search,
    /// frequently used, categories) -- the same panel, state and
    /// presentation the field's own emoji button opens. The keyboard's
    /// emoji key calls this and the surface swaps the keyboard for the
    /// panel; nil means the surface has no panel, and the keyboard
    /// shows no emoji key at all.
    var onEmojiPanel: (() -> Void)? = nil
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
    private var reported: Bool?
    private var onKeyboardChange: ((Bool) -> Void)?

    func update(_ textView: UITextView, enabled: Bool, configuration: ModulaKeyboardConfiguration) {
        self.textView = textView
        onKeyboardChange = configuration.onKeyboardChange
        guard enabled, !textView.isSecureTextEntry else {
            if installed {
                textView.inputView = nil
                textView.inputAccessoryView = nil
                installed = false
                if textView.isFirstResponder { textView.reloadInputViews() }
            }
            report(false)
            return
        }
        // .default, not .keyboard: the system keyboard style paints its
        // own full-bleed slab behind the view, and this keyboard is an
        // inset rounded panel floating in a clear input view now.
        let keyboard = keyboard ?? ModulaKeyboardView(frame: CGRect(x: 0, y: 0, width: 390, height: 308), inputViewStyle: .default)
        self.keyboard = keyboard
        keyboard.textView = textView
        keyboard.configuration = configuration
        keyboard.onApple = { [weak self] in self?.show(modula: false) }
        if accessory == nil { accessory = makeAccessory() }
        installed = true
        apply()
        report(showingModula)
        keyboard.refreshSuggestions()
    }

    /// The caret moved without a keystroke (a tap in the text): the
    /// strip follows it, suggestions or lit formatting tools alike.
    func selectionChanged() {
        if showingModula { keyboard?.refreshSuggestions() }
    }

    /// One report per real change, never during the SwiftUI update that
    /// handed us the configuration: the host writes state from this.
    private func report(_ showing: Bool) {
        guard reported != showing else { return }
        reported = showing
        guard let onKeyboardChange else { return }
        DispatchQueue.main.async { onKeyboardChange(showing) }
    }

    private func show(modula: Bool) {
        showingModula = modula
        apply()
        report(modula)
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

/// A key face: resting and pressed colours swapped the instant a finger
/// lands, with no animation to wait for and no layout to move. Reduce
/// Motion needs no special case because nothing here moves at all.
@MainActor
private final class ModulaKeyboardKey: UIButton {
    var resting: UIColor = .clear { didSet { if !isHighlighted { backgroundColor = resting } } }
    var pressed: UIColor = .clear
    override var isHighlighted: Bool {
        didSet { backgroundColor = isHighlighted ? pressed : resting }
    }
}

@MainActor
final class ModulaKeyboardView: UIInputView {
    weak var textView: UITextView?
    var configuration = ModulaKeyboardConfiguration() {
        didSet {
            // The host hands a fresh configuration on every editor update;
            // only a change the person can see earns a rebuild, so typing
            // never recreates the keys under their fingers.
            let formattingChanged = (configuration.formatting == nil) != (oldValue.formatting == nil)
                || (formattingShown
                    && (configuration.formatting?.onTranslate == nil) != (oldValue.formatting?.onTranslate == nil))
            let emojiPanelChanged = (configuration.onEmojiPanel == nil) != (oldValue.onEmojiPanel == nil)
            if configuration.returnSends != oldValue.returnSends || configuration.tint != oldValue.tint
                || formattingChanged || emojiPanelChanged {
                rebuild()
            }
        }
    }
    var onApple: () -> Void = {}

    private enum Page { case letters, numbers, symbols }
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
    private let material = CAGradientLayer()
    /// The keyboard itself: one inset, rounded, opaque panel in a clear
    /// input view, at the shared dock geometry -- never the full-bleed
    /// slab of Andrei's 2026-12-17 screenshot.
    private let panel = UIView()
    /// The "Aa" strip is up in place of suggestions. The keys never
    /// move for it: the strip is the same height either way.
    private var formattingShown = false
    private var formattingButtons: [ModulaFormatTool: ModulaKeyboardKey] = [:]
    private weak var formattingScroll: UIScrollView?
    private var formattingOffset: CGFloat = 0
    private var pendingFormattingOffset: CGFloat?
    /// Space-bar trackpad: where the caret and the finger were when the
    /// hold began, so the drag is absolute rather than accumulated.
    private var trackpadStart: (caret: Int, point: CGPoint)?
    private weak var spaceKey: ModulaKeyboardKey?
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

    /// Keyboard colours derived from the live palette, never a second
    /// hard-coded theme. The old keyboard painted the app canvas flat and
    /// used `elevated` for letters -- in light that is a grey key on a
    /// near-white slab, the exact inversion of a real keyboard. Here the
    /// material sits a step away from the canvas and carries a few
    /// percent of the surface tint (a chat theme, else the app accent),
    /// letters are the lightest thing in light and the most lifted in
    /// dark, function keys recede, and ink is always the palette's own
    /// primary. Everything is opaque, so Reduce Transparency is honoured
    /// by construction and no message can bleed through the keys.
    private struct Colours {
        var materialTop: UIColor; var materialBottom: UIColor
        var key: UIColor; var keyPressed: UIColor
        var function: UIColor; var functionPressed: UIColor
        var active: UIColor; var primaryKey: UIColor; var primaryPressed: UIColor; var primaryInk: UIColor
        var ink: UIColor; var secondaryInk: UIColor; var accent: UIColor
        var edge: UIColor; var hairline: UIColor
    }

    private var cachedColours: Colours?
    private var colours: Colours {
        if let cachedColours { return cachedColours }
        let palette = palette
        let dark = traitCollection.userInterfaceStyle == .dark
        let contrast = traitCollection.accessibilityContrast == .high
        func ui(_ color: Color) -> UIColor { UIColor(color).resolvedColor(with: traitCollection) }
        func blend(_ base: UIColor, _ other: UIColor, _ amount: CGFloat) -> UIColor {
            var br: CGFloat = 0, bg: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
            var or_: CGFloat = 0, og: CGFloat = 0, ob: CGFloat = 0, oa: CGFloat = 0
            guard base.getRed(&br, green: &bg, blue: &bb, alpha: &ba),
                  other.getRed(&or_, green: &og, blue: &ob, alpha: &oa) else { return base }
            return UIColor(red: br + (or_ - br) * amount, green: bg + (og - bg) * amount,
                           blue: bb + (ob - bb) * amount, alpha: 1)
        }
        let canvas = ui(palette.canvas), ink = ui(palette.primary)
        let accent = ui(configuration.tint ?? palette.accent)
        let tint: CGFloat = contrast ? 0.05 : (dark ? 0.15 : 0.12)
        let material = dark
            ? blend(blend(canvas, ink, 0.05), accent, tint)
            : blend(blend(canvas, ink, 0.10), accent, tint)
        let key = dark ? blend(ui(palette.elevated), ink, 0.13) : ui(palette.surface)
        let function = dark ? blend(canvas, ink, 0.10) : blend(material, ink, 0.15)
        let resolved = Colours(
            materialTop: blend(material, dark ? ink : ui(palette.surface), 0.10),
            materialBottom: material,
            key: key,
            keyPressed: blend(key, accent, dark ? 0.38 : 0.24),
            function: function,
            functionPressed: dark ? blend(function, ink, 0.18) : key,
            active: blend(key, accent, dark ? 0.30 : 0.18),
            primaryKey: ink,
            primaryPressed: blend(ink, accent, 0.42),
            primaryInk: canvas,
            ink: ink,
            secondaryInk: ui(palette.secondary),
            accent: accent,
            edge: ui(palette.separator),
            hairline: blend(material, ink, contrast ? 0.35 : 0.16))
        cachedColours = resolved
        return resolved
    }

    override init(frame: CGRect, inputViewStyle: UIInputView.Style) {
        super.init(frame: frame, inputViewStyle: inputViewStyle)
        allowsSelfSizing = true
        // Clear around the panel, so the thread or comments show in the
        // air the other panels float in. The panel itself stays opaque:
        // no message ever bleeds through the keys, and Reduce
        // Transparency is honoured by construction.
        backgroundColor = .clear
        isOpaque = false
        panel.layer.cornerRadius = ComposerDockPanelLayout.cornerRadius
        panel.layer.cornerCurve = .continuous
        panel.layer.borderWidth = 0.5
        panel.clipsToBounds = true
        panel.layer.addSublayer(material)
        addSubview(panel)
        root.axis = .vertical
        root.spacing = 8
        root.distribution = .fill
        root.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(root)
        NSLayoutConstraint.activate([
            // 7pt at the sides: the panel already took the shared inset,
            // so the keys keep every point of width that is left.
            root.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 7),
            root.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -7),
            root.topAnchor.constraint(equalTo: panel.topAnchor, constant: 8),
            root.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -8),
        ])
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// This view's safe area once the system has placed it, the editor's
    /// window before that, so the first presentation is already the
    /// right height instead of growing into place.
    private var safeAreaBottom: CGFloat {
        safeAreaInsets.bottom > 0 ? safeAreaInsets.bottom
            : (textView?.window?.safeAreaInsets.bottom ?? 0)
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric,
               height: ModulaKeyboardLogic.inputHeight(
                   compact: traitCollection.verticalSizeClass == .compact,
                   // Size classes, not the idiom: a split-view iPad gets
                   // the panel its width can hold, exactly as the SwiftUI
                   // panels read the same traits.
                   pad: traitCollection.verticalSizeClass == .regular
                       && traitCollection.horizontalSizeClass == .regular,
                   accessibilitySize: traitCollection.preferredContentSizeCategory.isAccessibilityCategory,
                   safeAreaBottom: safeAreaBottom))
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        // The panel is a fixed shared height; the input view around it
        // is only as tall as this device's real safe area asks.
        invalidateIntrinsicContentSize()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        invalidateIntrinsicContentSize()
        rebuild()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The shared footprint, measured live: the panels' side inset
        // inside the safe area, the same air above and below, capped and
        // centred on a wide iPad so the keys stay keys. A frame, not
        // constraints, because the inset is a preference that can change
        // under a keyboard the host keeps.
        let safe = safeAreaInsets
        let available = bounds.width - safe.left - safe.right
            - ComposerDockPanelLayout.horizontalInset * 2
        let width = min(max(available, 0), 780)
        panel.frame = CGRect(
            x: (bounds.width - width) / 2,
            y: ComposerDockPanelLayout.gap,
            width: width,
            height: max(bounds.height - safeAreaBottom - ComposerDockPanelLayout.gap * 2, 0))
        material.frame = panel.bounds
        if let pending = pendingFormattingOffset, let scroll = formattingScroll {
            scroll.layoutIfNeeded()
            let furthest = max(scroll.contentSize.width - scroll.bounds.width, 0)
            scroll.contentOffset.x = min(max(pending, 0), furthest)
            pendingFormattingOffset = nil
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Opening on an empty field starts capitalised, as Apple's does.
        // Only on arrival: re-deciding on every editor update would fight
        // a person who deliberately turned shift off.
        if window != nil { applyAutoCapitalise() }
    }

    // MARK: Layout

    private func rebuild() {
        cachedColours = nil
        let colours = colours
        backgroundColor = .clear
        panel.backgroundColor = colours.materialBottom
        panel.layer.borderColor = colours.hairline.cgColor
        panel.layer.borderWidth = traitCollection.accessibilityContrast == .high ? 1 : 0.5
        material.colors = [colours.materialTop.cgColor, colours.materialBottom.cgColor]
        root.spacing = traitCollection.verticalSizeClass == .compact ? 6 : 8
        // A rebuild under the formatting strip (shift coming off, a page
        // change) keeps the tools where the person scrolled them.
        if let formattingScroll { formattingOffset = formattingScroll.contentOffset.x }
        formattingButtons = [:]
        if configuration.formatting == nil { formattingShown = false }
        preview?.removeFromSuperview(); preview = nil
        root.arrangedSubviews.forEach { $0.removeFromSuperview() }
        root.addArrangedSubview(toolbar())
        var rows: [UIView] = []
        switch page {
        case .letters:
            let letters = ModulaKeyboardLogic.letterRows
            rows = [keyRow(letters[0].map(displayed)),
                    inset(keyRow(letters[1].map(displayed)), by: 19),
                    thirdRow(letters[2].map(displayed))]
        case .numbers, .symbols:
            let pageRows = page == .numbers ? ModulaKeyboardLogic.numberRows : ModulaKeyboardLogic.symbolRows
            rows = [keyRow(pageRows[0]), keyRow(pageRows[1]),
                    thirdRow(pageRows[2], pageKey: page == .numbers ? "#+=" : "123")]
        }
        rows.append(bottomRow())
        rows.forEach { root.addArrangedSubview($0) }
        // One row height for every page and every row, bottom included.
        // This is the fix for the oversized bottom row and the black send
        // slab, and it is also why switching pages never jumps: the strip
        // is fixed, the spacing is fixed, and the four rows share what is
        // left exactly equally whatever the safe area turns out to be.
        if let first = rows.first {
            for row in rows.dropFirst() {
                row.heightAnchor.constraint(equalTo: first.heightAnchor).isActive = true
            }
        }
        lastSuggestionKey = ""
        refreshSuggestions()
    }

    private func displayed(_ key: String) -> String {
        (shifted || capsLocked) ? key.uppercased() : key
    }

    /// One strip height whatever it holds, so the keys below never move
    /// while a word is being typed or formatting comes and goes.
    private var stripHeight: CGFloat {
        traitCollection.verticalSizeClass == .compact ? 40
            : (traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 54 : 44)
    }

    /// The strip above the keys: Apple and language as quiet pills on the
    /// left, paste on the right, and everything between them belonging to
    /// suggestions -- or, on a rich surface, the keyboard's own "Aa"
    /// swapping that same strip for the real formatting tools.
    private func toolbar() -> UIView {
        if formattingShown, let formatting = configuration.formatting {
            return formattingToolbar(formatting)
        }
        let stack = UIStackView()
        stack.spacing = 6
        stack.alignment = .center
        let apple = stripButton(symbol: "apple.logo", title: nil, label: "Apple keyboard",
                                id: "keyboard.showApple") { [weak self] in self?.onApple() }
        apple.accessibilityHint = "Switches to the system keyboard"
        let lang = stripButton(symbol: "globe", title: language.shortTitle,
                               label: "Keyboard language, \(language.title)",
                               id: "keyboard.language") { [weak self] in
            guard let self else { return }
            language = language == .english ? .romanian : .english
            HapticEngine.shared.play(.selection)
            rebuild()
        }
        lang.accessibilityHint = "Switches between English and Română"
        suggestionStack.spacing = 0
        suggestionStack.distribution = .fillEqually
        suggestionStack.alignment = .fill
        // Clipboard only on this explicit tap; it is never read to decide
        // whether the button shows.
        let paste = stripButton(symbol: "doc.on.clipboard", title: nil, label: "Paste",
                                id: "keyboard.paste") { [weak self] in
            guard let self, let text = UIPasteboard.general.string, !text.isEmpty else { return }
            insert(text)
        }
        var controls = [apple, lang, suggestionStack]
        if configuration.formatting != nil {
            let format = stripButton(symbol: "textformat", title: nil, label: "Show formatting",
                                     id: "keyboard.formatting.toggle") { [weak self] in
                guard let self else { return }
                formattingShown = true
                HapticEngine.shared.play(.selection)
                rebuild()
            }
            format.accessibilityHint = "Shows the formatting tools in the keyboard"
            controls.append(format)
        }
        controls.append(paste)
        controls.forEach { stack.addArrangedSubview($0) }
        suggestionStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        suggestionStack.heightAnchor.constraint(equalTo: stack.heightAnchor).isActive = true
        stack.heightAnchor.constraint(equalToConstant: stripHeight).isActive = true
        return stack
    }

    /// Formatting inside the actual keyboard (Andrei, 2026-12-17): the
    /// lit "Aa" that puts suggestions back, then the field bar's exact
    /// tool groups scrolling in the strip the suggestions just left, and
    /// translation pinned at the end while there is text to translate.
    /// The keys stay up and stay put, so a person can bold a word and
    /// keep typing it; Romanian diacritics are one "Aa" tap away in the
    /// strip and never leave the long press.
    private func formattingToolbar(_ formatting: ModulaKeyboardFormatting) -> UIView {
        let stack = UIStackView()
        stack.spacing = 6
        stack.alignment = .center
        let close = stripButton(symbol: "textformat", title: nil, label: "Hide formatting",
                                id: "keyboard.formatting.toggle", selected: true) { [weak self] in
            guard let self else { return }
            formattingShown = false
            HapticEngine.shared.play(.selection)
            rebuild()
        }
        close.accessibilityHint = "Shows suggestions again"
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.accessibilityIdentifier = "keyboard.formatting"
        let tools = UIStackView()
        tools.spacing = 4
        tools.alignment = .center
        tools.translatesAutoresizingMaskIntoConstraints = false
        for (index, group) in ModulaFormatTool.barGroups.enumerated() {
            if index > 0 {
                let divider = UIView()
                divider.backgroundColor = colours.hairline
                divider.isUserInteractionEnabled = false
                divider.widthAnchor.constraint(equalToConstant: 0.5).isActive = true
                divider.heightAnchor.constraint(equalToConstant: 20).isActive = true
                tools.addArrangedSubview(divider)
            }
            for tool in group.1 { tools.addArrangedSubview(formattingButton(tool, formatting)) }
        }
        scroll.addSubview(tools)
        NSLayoutConstraint.activate([
            tools.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            tools.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            tools.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            tools.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            tools.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
        formattingScroll = scroll
        pendingFormattingOffset = formattingOffset
        stack.addArrangedSubview(close)
        stack.addArrangedSubview(scroll)
        scroll.setContentHuggingPriority(.defaultLow, for: .horizontal)
        scroll.heightAnchor.constraint(equalTo: stack.heightAnchor).isActive = true
        if formatting.onTranslate != nil {
            let translate = stripButton(symbol: "translate", title: nil, label: "Translate",
                                        id: "keyboard.translate") { [weak self] in
                self?.configuration.formatting?.onTranslate?()
            }
            stack.addArrangedSubview(translate)
        }
        stack.heightAnchor.constraint(equalToConstant: stripHeight).isActive = true
        syncFormattingButtons()
        return stack
    }

    /// One real tool as a key in the strip: the bar's own symbol, title
    /// and controller, its colour menu and link sheet included. Nothing
    /// here inserts a marker by hand, so the keyboard cannot format in
    /// a way the editor does not already understand.
    private func formattingButton(_ tool: ModulaFormatTool,
                                  _ formatting: ModulaKeyboardFormatting) -> UIButton {
        let button = ModulaKeyboardKey(frame: .zero)
        button.pressed = colours.active
        button.layer.cornerRadius = 12
        button.layer.cornerCurve = .continuous
        button.setImage(symbol(tool.systemImage, size: 17, weight: .semibold), for: .normal)
        button.accessibilityLabel = tool.title
        button.accessibilityIdentifier = "keyboard.format.\(tool.rawValue)"
        let accessibility = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        button.widthAnchor.constraint(equalToConstant: accessibility ? 50 : 42).isActive = true
        button.heightAnchor.constraint(equalToConstant: accessibility ? 48 : 40).isActive = true
        if tool == .color {
            button.menu = UIMenu(title: tool.title, children: ModulaFormatTool.colourNames.map { name in
                UIAction(title: name.capitalized,
                         image: UIImage(systemName: "circle.fill")?
                             .withTintColor(ModulaMarkup.colorUI[name] ?? .label,
                                            renderingMode: .alwaysOriginal)) { [weak self] _ in
                    formatting.controller?.apply(.color, value: name)
                    self?.syncFormattingButtons()
                }
            })
            button.showsMenuAsPrimaryAction = true
        } else {
            button.addAction(UIAction { [weak self] _ in
                if tool == .link { formatting.onLink() } else { formatting.controller?.apply(tool) }
                self?.syncFormattingButtons()
            }, for: .touchUpInside)
        }
        formattingButtons[tool] = button
        return button
    }

    /// The tools the caret is really inside, lit and said as selected --
    /// never colour alone. Read from the controller on every keystroke,
    /// caret move and tool tap, so the strip cannot go stale.
    private func syncFormattingButtons() {
        let active = configuration.formatting?.controller?.active ?? []
        for (tool, button) in formattingButtons {
            let on = active.contains(tool)
            button.resting = on ? colours.active : .clear
            button.tintColor = on ? colours.accent : colours.ink
            if on { button.accessibilityTraits.insert(.selected) }
            else { button.accessibilityTraits.remove(.selected) }
        }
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

    private func keyRow(_ keys: [String]) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: keys.map { keyButton($0) })
        stack.spacing = 6
        stack.distribution = .fillEqually
        return stack
    }

    private func thirdRow(_ keys: [String], pageKey: String? = nil) -> UIStackView {
        let stack = UIStackView()
        stack.spacing = 6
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
            if shifted || capsLocked, let key = button as? ModulaKeyboardKey {
                // Lit, not just a filled glyph: shift is a state the eye
                // should catch without reading the letters.
                key.resting = colours.active
            }
            button.accessibilityValue = capsLocked ? "Caps lock" : (shifted ? "On" : "Off")
            button.accessibilityHint = "Tap twice for caps lock"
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

    /// 123, the emoji key where the surface has its real panel, a wide
    /// space bar naming the language, a full stop and return -- the
    /// proportions fingers already know. The permanent
    /// cursor arrows are gone: holding the space bar and dragging moves
    /// the caret, and VoiceOver gets the same moves as custom actions.
    private func bottomRow() -> UIStackView {
        let stack = UIStackView()
        stack.spacing = 6
        let showsNumbers = page == .letters
        let pageButton = functionButton(showsNumbers ? "123" : "ABC",
                                        label: showsNumbers ? "Numbers and symbols" : "Letters",
                                        id: "keyboard.page") { [weak self] in
            guard let self else { return }
            page = showsNumbers ? .numbers : .letters
            rebuild()
        }
        // The emoji key is the panel's key now: it asks the surface for
        // the real emoji panel and the keyboard steps aside for it, and
        // tapping the text brings the keyboard back. No handler from
        // the surface, no key -- never the keyboard's own lesser grid.
        let emoji: UIButton? = configuration.onEmojiPanel == nil ? nil : functionButton(
            nil, symbol: "face.smiling", label: "Emoji", id: "keyboard.emoji") { [weak self] in
            self?.configuration.onEmojiPanel?()
        }
        let space = keyButton(language.title, space: true)
        space.accessibilityLabel = "Space"
        space.accessibilityHint = "Touch and hold, then drag to move the cursor"
        space.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "Move cursor left") { [weak self] _ in
                self?.moveCursor(-1); return true
            },
            UIAccessibilityCustomAction(name: "Move cursor right") { [weak self] _ in
                self?.moveCursor(1); return true
            },
        ]
        if let key = space as? ModulaKeyboardKey {
            spaceKey = key
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(trackpad(_:)))
            hold.minimumPressDuration = 0.35
            key.addGestureRecognizer(hold)
        }
        let punctuation = keyButton(".")
        let ret = functionButton(nil, symbol: configuration.returnSends ? "paperplane.fill" : "return.left",
                                 label: configuration.returnSends ? "Send" : "Return", id: "keyboard.return") { [weak self] in
            self?.returnTapped()
        }
        // House rule: primary actions are neutral, never the accent. It is
        // one key among keys now -- same height, same corners, same edge.
        if let key = ret as? ModulaKeyboardKey {
            key.resting = colours.primaryKey
            key.pressed = colours.primaryPressed
        }
        ret.tintColor = colours.primaryInk
        stack.addArrangedSubview(pageButton)
        if let emoji { stack.addArrangedSubview(emoji) }
        [space, punctuation, ret].forEach { stack.addArrangedSubview($0) }
        pageButton.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.13).isActive = true
        if let emoji {
            emoji.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.11).isActive = true
        }
        punctuation.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.09).isActive = true
        ret.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.15).isActive = true
        return stack
    }

    /// Hold the space bar, drag, and the caret follows -- about one
    /// character per 9pt, absolute from where the hold began. Horizontal
    /// only: a composer is a few lines, and pretending at Apple's full
    /// two-dimensional trackpad would move the caret somewhere the finger
    /// did not mean. The long press cancels the button's touch, so lifting
    /// never also types a space.
    @objc private func trackpad(_ gesture: UILongPressGestureRecognizer) {
        guard let textView else { return }
        switch gesture.state {
        case .began:
            preview?.removeFromSuperview(); preview = nil
            trackpadStart = (textView.selectedRange.location, gesture.location(in: self))
            spaceKey?.resting = colours.active
            HapticEngine.shared.play(.selection)
        case .changed:
            guard let start = trackpadStart else { return }
            let characters = Int(((gesture.location(in: self).x - start.point.x) / 9).rounded())
            let target = ModulaKeyboardLogic.caretTarget(in: textView.text, start: start.caret,
                                                         characters: characters)
            if target != textView.selectedRange.location || textView.selectedRange.length > 0 {
                textView.selectedRange = NSRange(location: target, length: 0)
                HapticEngine.shared.play(.selectionChanged)
            }
        case .ended, .cancelled, .failed:
            trackpadStart = nil
            spaceKey?.resting = colours.key
            refreshSuggestions(force: true)
        default:
            break
        }
    }

    // MARK: Buttons

    /// One key treatment everywhere: continuous corners, a hairline edge
    /// and a 1pt shadow under the face -- enough to lift it off the
    /// material, never a card floating over it.
    private func styled(function: Bool = false) -> ModulaKeyboardKey {
        let button = ModulaKeyboardKey(frame: .zero)
        let colours = colours
        button.resting = function ? colours.function : colours.key
        button.pressed = function ? colours.functionPressed : colours.keyPressed
        button.layer.cornerRadius = 10
        button.layer.cornerCurve = .continuous
        button.layer.borderWidth = traitCollection.accessibilityContrast == .high ? 1 : 0.5
        button.layer.borderColor = colours.edge.cgColor
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = traitCollection.userInterfaceStyle == .dark ? 0.35 : 0.16
        button.layer.shadowOffset = CGSize(width: 0, height: 1)
        button.layer.shadowRadius = 0.5
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.72
        button.setContentHuggingPriority(.defaultLow, for: .vertical)
        return button
    }

    /// Keyboard type sizes, scaled by Dynamic Type but capped: a letter
    /// that outgrows its key helps nobody, and the accessibility row
    /// height is where the extra room really comes from.
    private func font(_ size: CGFloat, weight: UIFont.Weight = .regular,
                      style: UIFont.TextStyle = .title3, maximum: CGFloat) -> UIFont {
        UIFontMetrics(forTextStyle: style).scaledFont(
            for: .systemFont(ofSize: size, weight: weight), maximumPointSize: maximum)
    }

    private func symbol(_ name: String, size: CGFloat = 19, weight: UIImage.SymbolWeight = .regular) -> UIImage? {
        UIImage(systemName: name,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: weight))
    }

    private func keyButton(_ key: String, space: Bool = false) -> UIButton {
        let button = styled()
        button.setTitle(key, for: .normal)
        button.setTitleColor(space ? colours.secondaryInk : colours.ink, for: .normal)
        button.titleLabel?.font = space ? font(15, weight: .medium, style: .subheadline, maximum: 19)
            : font(page == .letters ? 24 : 20, maximum: page == .letters ? 30 : 26)
        button.accessibilityLabel = key
        button.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if space { spaceTapped() } else { insert(key); afterCharacter() }
        }, for: .touchUpInside)
        if !space {
            button.addAction(UIAction { [weak self, weak button] _ in
                guard let self, let button else { return }
                showPreview(key, over: button)
            }, for: .touchDown)
            for event: UIControl.Event in [.touchUpInside, .touchUpOutside, .touchCancel] {
                button.addAction(UIAction { [weak self] _ in self?.preview?.removeFromSuperview(); self?.preview = nil }, for: event)
            }
            let options = ModulaKeyboardLogic.alternates(for: key, language: language)
            if !options.isEmpty {
                button.accessibilityHint = "Touch and hold for accented letters"
                button.addGestureRecognizer(ModulaKeyboardLongPress { [weak self] in
                    guard let self else { return }
                    preview?.removeFromSuperview(); preview = nil
                    alternates = options
                    // A long press is asking for these letters now, so
                    // they take the strip back from formatting rather
                    // than arriving underneath it, unseen.
                    if formattingShown {
                        formattingShown = false
                        rebuild()
                    } else {
                        lastSuggestionKey = ""
                        refreshSuggestions()
                    }
                    HapticEngine.shared.play(.selection)
                })
            }
        }
        return button
    }

    private func functionButton(_ title: String?, symbol name: String? = nil, label: String,
                                id: String? = nil, action: @escaping () -> Void) -> UIButton {
        let button = styled(function: true)
        button.setTitle(title, for: .normal)
        button.setTitleColor(colours.ink, for: .normal)
        button.tintColor = colours.ink
        if let name { button.setImage(symbol(name, size: 20), for: .normal) }
        button.titleLabel?.font = font(16, weight: .medium, style: .subheadline, maximum: 20)
        button.accessibilityLabel = label
        button.accessibilityIdentifier = id
        button.addAction(UIAction { _ in HapticEngine.shared.play(.selection); action() }, for: .touchUpInside)
        return button
    }

    /// A strip control: a small opaque pill on the material, at least
    /// 38pt wide and the full strip tall to touch, whatever it draws.
    private func stripButton(symbol name: String, title: String?, label: String,
                             id: String, selected: Bool = false,
                             action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = symbol(name, size: 16, weight: .medium)
        config.title = title
        config.imagePadding = 5
        config.baseForegroundColor = selected ? colours.accent : colours.ink
        config.background.backgroundColor = selected ? colours.active : colours.function
        config.background.cornerRadius = 17
        config.background.strokeColor = colours.edge
        config.background.strokeWidth = 0.5
        config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 11, bottom: 7, trailing: 11)
        let titleFont = font(13, weight: .semibold, style: .footnote, maximum: 17)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = titleFont
            return outgoing
        }
        let button = UIButton(configuration: config)
        button.accessibilityLabel = label
        button.accessibilityIdentifier = id
        if selected { button.accessibilityTraits.insert(.selected) }
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 38).isActive = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 34).isActive = true
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    private func deleteButton() -> UIButton {
        let button = styled(function: true)
        button.setImage(symbol("delete.left", size: 20), for: .normal)
        button.tintColor = colours.ink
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
        label.font = font(34, style: .largeTitle, maximum: 42)
        label.textAlignment = .center
        label.backgroundColor = colours.key
        label.textColor = colours.ink
        label.layer.cornerRadius = 12
        label.layer.cornerCurve = .continuous
        label.layer.borderWidth = 0.5
        label.layer.borderColor = colours.hairline.cgColor
        label.clipsToBounds = true
        label.isAccessibilityElement = false
        let frame = button.convert(button.bounds, to: self)
        // Clamped inside the keyboard, so q and p preview whole.
        let x = min(max(frame.midX - 29, 3), max(bounds.width - 61, 3))
        label.frame = CGRect(x: x, y: max(frame.minY - 62, 2), width: 58, height: 60)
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
        let selection = textView.selectedRange
        let base = delta < 0 ? selection.location : selection.location + selection.length
        let target = ModulaKeyboardLogic.caretTarget(in: textView.text, start: base, characters: delta)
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
        // Formatting owns the strip: a keystroke or caret move only
        // re-lights the tools the caret is really inside.
        if formattingShown { syncFormattingButtons(); return }
        let current = currentWord()
        let key = "\(language.rawValue)|\(page)|\(shifted)|\(capsLocked)|\(alternates.joined(separator: ","))|\(current?.word ?? "")|\(textView?.selectedRange.location ?? 0)"
        guard force || key != lastSuggestionKey else { return }
        lastSuggestionKey = key
        suggestionStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if !alternates.isEmpty {
            showStrip(alternates.prefix(8).map { option in
                suggestionButton(option, large: true) { [weak self] in
                    guard let self else { return }
                    insert(option)
                    afterCharacter()
                }
            })
            return
        }
        guard page == .letters else { return }
        guard let current, let textView else { showQuickKeys(); return }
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
        guard !options.isEmpty else { showQuickKeys(); return }
        showStrip(options.prefix(3).map { option in
            suggestionButton(option) { [weak self] in
                guard let self, let textView = self.textView,
                      let now = self.currentWord() else { return }
                textView.selectedRange = now.range
                self.learned.learn(option, identity: self.configuration.identity)
                self.insert(option + " ")
                self.applyAutoCapitalise()
            }
        })
    }

    /// No word to complete is not an empty strip: Romanian diacritics or
    /// English punctuation, as real keys in the same place suggestions
    /// will take, so nothing below ever moves.
    private func showQuickKeys() {
        showStrip(ModulaKeyboardLogic.quickKeys(language: language,
                                                uppercased: shifted || capsLocked).map { option in
            suggestionButton(option, large: true) { [weak self] in
                guard let self else { return }
                insert(option)
                afterCharacter()
            }
        })
    }

    private func showStrip(_ buttons: [UIButton]) {
        for (index, button) in buttons.enumerated() {
            if index < buttons.count - 1 {
                let divider = UIView()
                divider.backgroundColor = colours.hairline
                divider.isUserInteractionEnabled = false
                divider.translatesAutoresizingMaskIntoConstraints = false
                button.addSubview(divider)
                NSLayoutConstraint.activate([
                    divider.trailingAnchor.constraint(equalTo: button.trailingAnchor),
                    divider.widthAnchor.constraint(equalToConstant: 0.5),
                    divider.topAnchor.constraint(equalTo: button.topAnchor, constant: 9),
                    divider.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -9),
                ])
            }
            suggestionStack.addArrangedSubview(button)
        }
    }

    private func suggestionButton(_ title: String, large: Bool = false,
                                  action: @escaping () -> Void) -> UIButton {
        let button = ModulaKeyboardKey(frame: .zero)
        button.resting = .clear
        button.pressed = colours.active
        button.layer.cornerRadius = 10
        button.layer.cornerCurve = .continuous
        button.setTitle(title, for: .normal)
        button.setTitleColor(colours.ink, for: .normal)
        button.titleLabel?.font = large ? font(21, maximum: 27)
            : font(17, style: .body, maximum: 22)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.lineBreakMode = .byTruncatingTail
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.78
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
