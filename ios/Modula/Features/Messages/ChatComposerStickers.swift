import SwiftUI

/// One picked local sticker waiting in the chat composer. Identity is a fresh
/// UUID per pick: two picks of the same sticker are two strip items, not one.
struct PendingChatSticker: Identifiable, Hashable {
    let id = UUID()
    let sticker: ModulaSticker
    /// The exact token of a sticker this build cannot draw, restored
    /// from a draft or an edit. It rides the strip as "Sticker
    /// unavailable" and goes back out unchanged, never as raw text in
    /// the field and never silently dropped.
    var unavailableToken: String? = nil

    static func unavailable(token: String) -> PendingChatSticker {
        PendingChatSticker(
            sticker: ModulaSticker(id: token, packID: "local.unavailable", emoji: "", label: "Sticker unavailable"),
            unavailableToken: token)
    }
}

/// One picked GIF waiting in the chat composer. One per message: the
/// bubble renders one inline item, so a second pick replaces this one
/// in the strip instead of landing as a raw address in the field.
struct PendingChatGif: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let previewURL: URL
    init(url: URL, previewURL: URL? = nil) {
        self.url = url
        self.previewURL = previewURL ?? url
    }
}

/// A stored chat draft taken apart again: strip items plus typed words.
struct ChatDraftContent {
    let stickers: [PendingChatSticker]
    let gif: PendingChatGif?
    let text: String
}

/// Pending-sticker strip for chat (rich-content Phase 0, comments model):
/// picked stickers stay out of the draft text and their tokens are assembled
/// only at send time, so the composer never shows raw sticker tokens.
enum ChatPendingStickers {
    static let maxStickers = 4

    /// Tokens first, then the GIF address, then the typed text. This is
    /// both the stored draft and the wire text (plain and encrypted
    /// sends carry the same string), so a recipient on this build
    /// recognises the GIF again and an older client at least gets a
    /// working address. Leading quote lines stay in front of the strip
    /// items: a quote is only a quote while it leads, and an edit that
    /// stages the sender's own sticker must not demote it to body text.
    static func combinedText(typed: String, stickers: [PendingChatSticker], gif: PendingChatGif? = nil) -> String {
        let tokens = stickers.compactMap { $0.unavailableToken ?? ModulaLocalSticker.from($0.sticker)?.token }
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let split = MessageQuoteText.leadingQuote(in: typed)
        var parts: [String] = []
        if let split { parts.append(split.quote) }
        if !tokens.isEmpty { parts.append(tokens.joined(separator: " ")) }
        if let gif { parts.append(gif.url.absoluteString) }
        let body = (split?.body ?? typed).trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty { parts.append(body) }
        return parts.joined(separator: "\n")
    }

    /// Whether the strip holds anything the send payload would carry
    /// (audit I13). Derived from combinedText itself, not the strip
    /// count, so the Send gate and the payload can never disagree: a
    /// pending item with no local token contributes nothing to either.
    static func hasSendableStickers(_ stickers: [PendingChatSticker]) -> Bool {
        hasSendableContent(stickers: stickers, gif: nil)
    }

    static func hasSendableContent(stickers: [PendingChatSticker], gif: PendingChatGif?) -> Bool {
        !combinedText(typed: "", stickers: stickers, gif: gif).isEmpty
    }

    /// Pulls tokens and the GIF address back out of a stored draft: the
    /// strip owns them again and the field shows only the typed text.
    /// Runs on a draft load, never on a keystroke, so a failed send, an
    /// edit, or a conversation switch never surfaces raw tokens or
    /// addresses, while text still being typed is never rewritten
    /// under the caret. Only the body is parsed, as in the bubble:
    /// leading quote lines come back exactly as written, and a GIF or
    /// token inside them stays quoted. A spoiler or details run the
    /// sender has not closed yet protects everything from its opener
    /// on, so reloading a half-written spoiler cannot pull its GIF
    /// out into the strip. Nothing is capped here: more tokens than a
    /// pick would allow all come back, never silently dropped.
    static func extractContent(_ stored: String) -> ChatDraftContent {
        guard let split = MessageQuoteText.leadingQuote(in: stored) else {
            return extractBody(stored)
        }
        let content = extractBody(split.body)
        return ChatDraftContent(
            stickers: content.stickers, gif: content.gif,
            text: content.text.isEmpty ? split.quote : split.quote + "\n" + content.text)
    }

    private static func extractBody(_ body: String) -> ChatDraftContent {
        let (prefix, unclosed) = splittingUnclosedHidden(body)
        let parsed = ModulaLocalSticker.parse(prefix)
        let stickers = parsed.items.map { item -> PendingChatSticker in
            switch item {
            case .sticker(let sticker): PendingChatSticker(sticker: sticker.asSticker)
            case .unavailable(let token): PendingChatSticker.unavailable(token: token)
            }
        }
        let gif = ChatGifLink.extractingFirst(from: parsed.text)
        var text = gif?.text ?? parsed.text
        if !unclosed.isEmpty {
            let separator = prefix.hasSuffix("\n") ? "\n"
                : (prefix.last?.isWhitespace == true ? " " : "")
            // Parsed text may already carry the prefix's trailing
            // whitespace (a staged sticker before "wait || ..."):
            // adding the separator again rewrote typed words with a
            // double space.
            text = text.isEmpty ? unclosed
                : text + (text.last?.isWhitespace == true ? "" : separator) + unclosed
        }
        return ChatDraftContent(stickers: stickers,
                                gif: gif.map { PendingChatGif(url: $0.url) },
                                text: text)
    }

    private static let spoilerMarkerRegex = try! NSRegularExpression(pattern: #"\|\|"#)
    private static let detailsOpenRegex = try! NSRegularExpression(
        pattern: #"<details(?:\s+open)?\s*>"#, options: [.caseInsensitive])
    private static let detailsCloseRegex = try! NSRegularExpression(
        pattern: #"</details\s*>"#, options: [.caseInsensitive])

    /// The body split at the first hidden run that is still open: an
    /// odd spoiler marker, or a details opener with no close after it.
    /// The tail is half-written markup, so draft extraction leaves it
    /// byte for byte; the bubble's own parser still treats an unclosed
    /// marker in a sent message as literal text, as it always has.
    private static func splittingUnclosedHidden(_ text: String) -> (prefix: String, unclosed: String) {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var starts: [Int] = []
        let markers = spoilerMarkerRegex.matches(in: text, range: full)
        if markers.count % 2 == 1, let last = markers.last { starts.append(last.range.location) }
        let events = detailsOpenRegex.matches(in: text, range: full).map { (location: $0.range.location, open: true) }
            + detailsCloseRegex.matches(in: text, range: full).map { (location: $0.range.location, open: false) }
        var openers: [Int] = []
        for event in events.sorted(by: { $0.location < $1.location }) {
            if event.open { openers.append(event.location) } else if !openers.isEmpty { openers.removeLast() }
        }
        if let first = openers.first { starts.append(first) }
        guard let start = starts.min() else { return (text, "") }
        return (ns.substring(to: start), ns.substring(from: start))
    }

    /// The stored draft for text the field owns right now. The typed
    /// text is stored as typed, never extracted: a GIF address still
    /// gaining its query, an unclosed spoiler, or more pasted sticker
    /// tokens than the strip holds as picks all survive every
    /// keystroke and the send, and only a later draft load stages
    /// what it safely can.
    static func storedDraft(typed: String, stickers: [PendingChatSticker],
                            gif: PendingChatGif? = nil) -> String {
        combinedText(typed: typed, stickers: stickers, gif: gif)
    }

    static func extractDraft(_ stored: String) -> (stickers: [PendingChatSticker], text: String) {
        let content = extractContent(stored)
        return (content.stickers, content.text)
    }

    /// The stored draft after the strip changed: the typed words already
    /// in the store are kept, and only the strip items are
    /// replaced. This is what lets a host flush a pick or a removal the
    /// moment it happens, including a sticker with no words beside it,
    /// without owning a copy of the field.
    static func storedDraft(keepingTextFrom stored: String, stickers: [PendingChatSticker],
                            gif: PendingChatGif? = nil) -> String {
        combinedText(typed: extractContent(stored).text, stickers: stickers, gif: gif)
    }

    /// A recent-token chip (or any plain string) that is exactly one sticker
    /// token becomes a strip item; anything else stays draft text.
    static func stickerToken(_ piece: String) -> ModulaLocalSticker? {
        let (stickers, rest) = ModulaLocalSticker.extract(piece)
        guard stickers.count == 1, rest.isEmpty else { return nil }
        return stickers[0]
    }

    /// Exactly one unavailable sticker token, for the same recent row.
    static func unavailableToken(_ piece: String) -> String? {
        let parsed = ModulaLocalSticker.parse(piece)
        guard parsed.unavailableTokens.count == 1, parsed.stickers.isEmpty, parsed.text.isEmpty else { return nil }
        return parsed.unavailableTokens[0]
    }

    /// What a recent-token chip is called out loud: artwork by name,
    /// never its internal token or address.
    static func recentTokenLabel(_ token: String) -> String {
        if let sticker = stickerToken(token) { return "\(sticker.label) sticker" }
        if unavailableToken(token) != nil { return "Sticker unavailable" }
        if ChatGifLink.url(fromToken: token) != nil { return "GIF" }
        return token
    }
}

/// Editing the words of a message whose stored text also carries
/// sticker tokens and a GIF address (a scheduled message, say). The
/// field is handed the words alone -- never a raw {{sticker:...}}
/// token or provider address -- and the staged items ride back out
/// unchanged on save, unavailable tokens included, so hiding them
/// can never silently delete them.
struct ChatStagedTextEdit {
    let stickers: [PendingChatSticker]
    let gif: PendingChatGif?
    let words: String

    init(stored: String) {
        let content = ChatPendingStickers.extractContent(stored)
        stickers = content.stickers
        gif = content.gif
        words = content.text
    }

    var hasStagedItems: Bool { !stickers.isEmpty || gif != nil }

    /// Said plainly beside the field, so preserved items are known,
    /// not invisible.
    var stagedSummary: String? {
        var parts: [String] = []
        if !stickers.isEmpty {
            parts.append(stickers.count == 1 ? "1 sticker" : "\(stickers.count) stickers")
        }
        if gif != nil { parts.append("1 GIF") }
        guard !parts.isEmpty else { return nil }
        let one = stickers.count + (gif == nil ? 0 : 1) == 1
        return parts.joined(separator: " and ") + (one ? " stays attached." : " stay attached.")
    }

    func recombined(words edited: String) -> String {
        ChatPendingStickers.combinedText(typed: edited, stickers: stickers, gif: gif)
    }
}

/// Horizontal strip of pending sticker artwork above the chat field.
/// Tap a sticker to remove it before sending.
struct MessagePendingStickersStrip: View {
    let stickers: [PendingChatSticker]
    var gif: PendingChatGif? = nil
    var onRemove: (PendingChatSticker) -> Void
    var onRemoveGif: () -> Void = {}

    var body: some View {
        if !stickers.isEmpty || gif != nil {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let gif {
                        ZStack(alignment: .topTrailing) {
                            ModulaAnimatedRemoteImage(url: gif.previewURL)
                                .frame(width: 72, height: 54)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .accessibilityLabel("GIF")
                            Button {
                                onRemoveGif()
                                HapticEngine.shared.play(.selection)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .background(Circle().fill(Color(uiColor: .systemBackground)))
                            }
                            .buttonStyle(.plain)
                            .offset(x: 6, y: -6)
                            .accessibilityLabel("Remove GIF")
                        }
                        .padding(6)
                        .modulaGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: false)
                        .accessibilityIdentifier("messages.composer.pendingGif")
                    }
                    ForEach(stickers) { pending in
                        ZStack(alignment: .topTrailing) {
                            Group {
                                if pending.unavailableToken != nil {
                                    ModulaUnavailableStickerView(size: 44)
                                } else if let local = ModulaLocalSticker.from(pending.sticker) {
                                    ModulaLocalStickerView(sticker: local, size: 44)
                                } else {
                                    Text(pending.sticker.emoji)
                                        .font(.system(size: 32))
                                }
                            }
                            .accessibilityLabel("\(pending.sticker.label) sticker")
                            Button {
                                onRemove(pending)
                                HapticEngine.shared.play(.selection)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .background(Circle().fill(Color(uiColor: .systemBackground)))
                            }
                            .buttonStyle(.plain)
                            .offset(x: 6, y: -6)
                            .accessibilityLabel("Remove \(pending.sticker.label) sticker")
                        }
                        .padding(6)
                        .modulaGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: false)
                        .accessibilityIdentifier("messages.composer.pendingSticker.\(pending.id.uuidString)")
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
            }
            .padding(.top, 6)
            .accessibilityIdentifier("messages.composer.pendingStickers")
        }
    }
}
