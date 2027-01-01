import Foundation
import UIKit

// MARK: - P12 Long-form posts / Articles ("Articles" module)
//
// FEATURES.md §12 P12: X Articles model — blog-style long-form (title, header
// image, headings, formatting, inline media); Threads Snippets (10,000 chars)
// as the lighter variant. Server contract: server PR 363 (merged, migration
// 156) — `packages/api-contracts/src/posts.ts` (CreatePostInput,
// CreateArticleInput, ArticleBlock, PostArticleSummaryDto, PostArticleDto)
// and `services/greenfield-api/src/domains/posts/article-content.ts`.
//
// ── Wire contract (server, verified against merged main) ─────────────────
// POST /v1/posts — long post:
//   { "text": "<up to 10,000 chars>", "kind": "long",
//     "audience": "public|followers|private", "idempotencyKey": "<uuid>" }
//   Only "long" is client-selectable; any other requested kind is rejected.
// POST /v1/posts — article (kind is DERIVED from the article payload; the
//   post text must be empty — the article body is the content):
//   { "text": "", "audience": "...", "idempotencyKey": "<uuid>",
//     "article": {
//       "title": "<=200 chars>",
//       "headerImageAttachmentId": "<owned ready attachment uuid, optional>",
//       "body": [
//         { "type": "heading", "level": 1|2|3, "spans": [span, ...] },
//         { "type": "paragraph", "spans": [span, ...] },
//         { "type": "quote", "spans": [span, ...] },
//         { "type": "divider" },
//         { "type": "list", "ordered": false, "items": [[span, ...], ...] },
//         { "type": "image", "attachmentId": "<uuid>", "altText": "...",
//           "caption": "..." },
//         { "type": "code", "language": "swift", "text": "..." }
//       ] } }
//   span = { "text": "...", "bold"?, "italic"?, "underline"?,
//            "strikethrough"?, "link"? } — plain strings are NOT accepted
//   for text blocks; every text block carries spans.
// Feed/profile items carry only the article SUMMARY on the post:
//   article = { title, headerImageUrl?, excerpt, readingTimeMinutes,
//               wordCount } and the post text is the same excerpt.
// The full body lives behind GET /v1/posts/:postId/article (PostArticleDto:
//   the summary fields + postId, body, renderedHtml, version, dates).
// Server limits: 500 blocks, 20 image blocks, 100,000 body chars, reading
//   time at 200 words per minute.
// ── Notes ────────────────────────────────────────────────────────────────
// N1. Article images are Greenfield attachments (POST /v1/attachments/uploads,
//     same session flow as the composer) referenced by attachmentId. Blocks
//     stay raw on the wire (attachmentId XOR url, so a patch round-trips);
//     find 226 adds a side map on the full-article DTO, `imageUrls`
//     (attachmentId -> resolved URL, the same URLs renderedHtml and headerImageUrl carry),
//     which the decoder applies to image blocks. An older server without
//     the map keeps the reader's honest placeholder; the header image
//     resolves via headerImageUrl on both DTOs.
// N2. The editor's subtitle is a local draft field only — the server
//     contract has no subtitle, so it is never sent on publish.
// N3. No Premium gate: FEATURES.md notes X gates Articles behind Premium /
//     Premium+; Modula ships long-form free (P2 monetisation is a separate
//     decision — a gate can be added later without changing this model).

// MARK: - Limits

enum SocialArticleLimits {
    /// Threads Snippets parity: the lighter long-form variant.
    static let longPostMaxChars = 10_000
    /// Server ARTICLE_BODY_TEXT_MAX.
    static let articleMaxChars = 100_000
    static let titleMaxChars = 200
    static let subtitleMaxChars = 280
    /// Server ARTICLE_BLOCK_MAX.
    static let maxBlocks = 500
    /// Server ARTICLE_IMAGE_BLOCK_MAX.
    static let maxImages = 20
    /// Server ARTICLE_READING_WORDS_PER_MINUTE — article reading labels use
    /// the server speed so the card, the reader and the server agree. (Plain
    /// long text posts keep PostReadingTime's 230 wpm label.)
    static let wordsPerMinute = 200
}

// MARK: - Spans

/// One run of text with inline formatting — the server's ArticleSpan.
/// The editor composes plain text with light markup (**bold**, _italic_);
/// `parse(markup:)` turns that into spans for the wire, and spans render
/// natively in the reader via `attributedString`.
struct SocialArticleSpan: Hashable, Sendable {
    var text: String
    var bold = false
    var italic = false
    var underline = false
    var strikethrough = false
    var link: String?

    init(text: String, bold: Bool = false, italic: Bool = false, underline: Bool = false, strikethrough: Bool = false, link: String? = nil) {
        self.text = text
        self.bold = bold
        self.italic = italic
        self.underline = underline
        self.strikethrough = strikethrough
        self.link = link
    }

    init?(json value: JSONValue) {
        guard let text = value["text"]?.string, !text.isEmpty else { return nil }
        self.init(
            text: text,
            bold: value["bold"]?.bool ?? false,
            italic: value["italic"]?.bool ?? false,
            underline: value["underline"]?.bool ?? false,
            strikethrough: value["strikethrough"]?.bool ?? false,
            link: value["link"]?.string
        )
    }

    func jsonValue() -> JSONValue {
        var object: [String: JSONValue] = ["text": .string(text)]
        if bold { object["bold"] = .bool(true) }
        if italic { object["italic"] = .bool(true) }
        if underline { object["underline"] = .bool(true) }
        if strikethrough { object["strikethrough"] = .bool(true) }
        if let link { object["link"] = .string(link) }
        return .object(object)
    }

    /// Parses the editor's light markup into spans: **bold**, ***bold
    /// italic*** and _italic_ (or *italic*). Unmatched markers stay
    /// literal text. No nesting beyond the combined *** form.
    static func parse(markup: String) -> [SocialArticleSpan] {
        var spans: [SocialArticleSpan] = []
        var rest = Substring(markup)
        func appendPlain(_ text: Substring) {
            guard !text.isEmpty else { return }
            if var last = spans.last, !last.bold, !last.italic, !last.underline, !last.strikethrough, last.link == nil {
                last.text += text
                spans[spans.count - 1] = last
            } else {
                spans.append(SocialArticleSpan(text: String(text)))
            }
        }
        while !rest.isEmpty {
            if rest.hasPrefix("***"), let close = rest.dropFirst(3).range(of: "***") {
                let inner = rest.dropFirst(3)[..<close.lowerBound]
                if !inner.isEmpty {
                    spans.append(SocialArticleSpan(text: String(inner), bold: true, italic: true))
                    rest = rest[close.upperBound...]
                    continue
                }
            }
            if rest.hasPrefix("**"), let close = rest.dropFirst(2).range(of: "**") {
                let inner = rest.dropFirst(2)[..<close.lowerBound]
                if !inner.isEmpty {
                    spans.append(SocialArticleSpan(text: String(inner), bold: true))
                    rest = rest[close.upperBound...]
                    continue
                }
            }
            let marker: Character? = rest.first == "_" || rest.first == "*" ? rest.first : nil
            if let marker, !rest.hasPrefix("**") {
                let after = rest.dropFirst()
                if let close = after.firstIndex(of: marker) {
                    let inner = after[..<close]
                    if !inner.isEmpty, !inner.contains("\n") {
                        spans.append(SocialArticleSpan(text: String(inner), italic: true))
                        rest = after[after.index(after: close)...]
                        continue
                    }
                }
            }
            let first = rest.removeFirst()
            appendPlain(Substring(String(first)))
        }
        return spans.isEmpty ? [SocialArticleSpan(text: markup)] : spans
    }
}

extension [SocialArticleSpan] {
    var plainText: String { map(\.text).joined() }

    /// SwiftUI-ready attributed string carrying the span formatting.
    var attributedString: AttributedString {
        var result = AttributedString()
        for span in self {
            var part = AttributedString(span.text)
            var intent: InlinePresentationIntent = []
            if span.bold { intent.insert(.stronglyEmphasized) }
            if span.italic { intent.insert(.emphasized) }
            if !intent.isEmpty { part.inlinePresentationIntent = intent }
            if span.underline { part.underlineStyle = .single }
            if span.strikethrough { part.strikethroughStyle = .single }
            if let link = span.link, let url = URL(string: link) { part.link = url }
            result += part
        }
        return result
    }
}

extension [SocialArticleSpan] {
    /// The editor's light markup for these spans (**bold**, _italic_,
    /// ***bold italic***), so a published article opened in the editor
    /// keeps the formatting the editor can represent. Spans carrying a
    /// link, underline or strikethrough are NOT representable — callers
    /// must preserve those blocks verbatim rather than round-trip them
    /// through the editor (see ArticleEditDraftBuilder).
    var editorMarkup: String {
        map { span in
            switch (span.bold, span.italic) {
            case (true, true): return "***\(span.text)***"
            case (true, false): return "**\(span.text)**"
            case (false, true): return "_\(span.text)_"
            case (false, false): return span.text
            }
        }.joined()
    }

    /// Whether every span survives the editor's markup round-trip
    /// unchanged. Formatting the markup cannot express (a link,
    /// underline or strikethrough) is out — and so is any text the
    /// markup parser would reinterpret on the way back: literal marker
    /// characters that pair up (snake_case would come back italic),
    /// or adjacent runs the parser would merge into one. The check IS
    /// the round-trip, so it cannot drift from the parser: when parsing
    /// the emitted markup does not reproduce these spans exactly, the
    /// block is preserved verbatim instead of silently rewritten.
    var isEditorRepresentable: Bool {
        guard allSatisfy({ $0.link == nil && !$0.underline && !$0.strikethrough }) else { return false }
        return SocialArticleSpan.parse(markup: editorMarkup) == self
    }
}

// MARK: - Blocks

enum SocialArticleBlock: Hashable, Sendable {
    case paragraph(spans: [SocialArticleSpan])
    case heading(level: Int, spans: [SocialArticleSpan])
    case quote(spans: [SocialArticleSpan])
    case divider
    case list(ordered: Bool, items: [[SocialArticleSpan]])
    case image(media: SocialPostMedia, caption: String?)
    case code(text: String, language: String?)

    var plainText: String {
        switch self {
        case .paragraph(let spans), .heading(_, let spans), .quote(let spans): return spans.plainText
        case .divider: return ""
        case .list(_, let items): return items.map(\.plainText).joined(separator: "\n")
        case .image(let media, let caption): return caption ?? media.altText ?? ""
        case .code(let text, _): return text
        }
    }

    var isEmpty: Bool {
        switch self {
        case .paragraph(let spans), .heading(_, let spans), .quote(let spans):
            return spans.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .divider: return false
        case .list(_, let items): return items.allSatisfy { $0.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        case .image: return false
        case .code(let text, _): return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var isHeading: Bool {
        if case .heading = self { return true }
        return false
    }

    /// Decodes one block in the server shape (spans-based). A legacy plain
    /// "text" string is still accepted and run through the markup parser,
    /// so older local previews keep rendering.
    init?(json value: JSONValue, imageUrls: [String: String] = [:]) {
        let rawType = (value["type"]?.string ?? value["kind"]?.string ?? "").lowercased()
        func spans() -> [SocialArticleSpan]? {
            if let array = value["spans"]?.array {
                let decoded = array.compactMap(SocialArticleSpan.init(json:))
                return decoded.isEmpty ? nil : decoded
            }
            if let text = value["text"]?.string, !text.isEmpty {
                return SocialArticleSpan.parse(markup: text)
            }
            return nil
        }
        switch rawType {
        case "paragraph", "text", "body":
            guard let spans = spans() else { return nil }
            self = .paragraph(spans: spans)
        case "heading", "h1", "h2", "h3":
            let level: Int
            if let explicit = value["level"]?.int { level = min(max(explicit, 1), 3) }
            else if rawType == "h1" { level = 1 }
            else if rawType == "h2" { level = 2 }
            else if rawType == "h3" { level = 3 }
            else { level = 2 }
            guard let spans = spans() else { return nil }
            self = .heading(level: level, spans: spans)
        case "quote", "blockquote":
            guard let spans = spans() else { return nil }
            self = .quote(spans: spans)
        case "divider", "hr", "separator":
            self = .divider
        case "list", "bullets", "bullet-list", "unordered-list", "ordered-list":
            let rawItems = value["items"]?.array ?? []
            let items: [[SocialArticleSpan]] = rawItems.compactMap { item in
                if let array = item.array {
                    let decoded = array.compactMap(SocialArticleSpan.init(json:))
                    return decoded.isEmpty ? nil : decoded
                }
                if let text = item.string, !text.isEmpty {
                    return SocialArticleSpan.parse(markup: text)
                }
                return nil
            }
            guard !items.isEmpty else { return nil }
            self = .list(ordered: value["ordered"]?.bool ?? (rawType == "ordered-list"), items: items)
        case "image", "photo":
            let mediaValue = value["media"] ?? value["attachment"] ?? value
            let explicitID = value["attachmentId"]?.string ?? value["attachment_id"]?.string
                ?? mediaValue["id"]?.string
            // An explicit block URL (external image) always wins and is
            // never replaced from the map; only attachment blocks, which
            // carry no URL of their own, resolve through find 226's map.
            let directURL = value["url"]?.string ?? mediaValue["url"]?.string
                ?? mediaValue["originalURL"]?.string ?? mediaValue["originalUrl"]?.string
            // A URL-only block has no attachment identity: its media id
            // stays empty, which is exactly what makes jsonValue send
            // the URL back out. The old fallback invented a random UUID
            // here, and the encoder then sent that UUID as the block's
            // attachmentId — a bogus reference the server would reject
            // or mis-file. The UUID placeholder remains only for a
            // block carrying neither an id nor a URL, which has no wire
            // identity to preserve.
            let attachmentID = explicitID ?? (directURL == nil ? UUID().uuidString : "")
            let urlString = directURL ?? explicitID.flatMap { imageUrls[$0] }
            let media = SocialPostMedia(
                id: attachmentID,
                url: urlString.flatMap(URL.init(string:)),
                altText: value["altText"]?.string ?? value["alt_text"]?.string
                    ?? mediaValue["altText"]?.string ?? mediaValue["alt_text"]?.string,
                kind: "image",
                aspectRatio: nil,
                previewURL: (value["previewUrl"]?.string ?? value["previewURL"]?.string
                    ?? mediaValue["previewUrl"]?.string).flatMap(URL.init(string:)),
                thumbnailURL: nil,
                mimeType: nil,
                filename: nil,
                byteSize: nil,
                width: value["width"]?.int ?? mediaValue["width"]?.int,
                height: value["height"]?.int ?? mediaValue["height"]?.int,
                duration: nil,
                pageCount: nil,
                title: nil,
                creator: nil,
                status: nil
            )
            self = .image(
                media: media,
                caption: value["caption"]?.string ?? mediaValue["caption"]?.string
            )
        case "code":
            guard let text = value["text"]?.string, !text.isEmpty else { return nil }
            self = .code(text: text, language: value["language"]?.string)
        default:
            // Unknown block with text still renders as a paragraph rather
            // than dropping the author's words.
            if let spans = spans() {
                self = .paragraph(spans: spans)
            } else {
                return nil
            }
        }
    }

    /// Encodes one block per the server contract (article-content.ts):
    /// text blocks carry spans, lists carry span-array items + ordered,
    /// images carry attachmentId OR url, never both.
    func jsonValue() -> JSONValue {
        switch self {
        case .paragraph(let spans):
            return .object(["type": .string("paragraph"), "spans": .array(spans.map { $0.jsonValue() })])
        case .heading(let level, let spans):
            return .object(["type": .string("heading"), "level": .number(Double(level)), "spans": .array(spans.map { $0.jsonValue() })])
        case .quote(let spans):
            return .object(["type": .string("quote"), "spans": .array(spans.map { $0.jsonValue() })])
        case .divider:
            return .object(["type": .string("divider")])
        case .list(let ordered, let items):
            return .object([
                "type": .string("list"),
                "ordered": .bool(ordered),
                "items": .array(items.map { .array($0.map { $0.jsonValue() }) })
            ])
        case .image(let media, let caption):
            var object: [String: JSONValue] = ["type": .string("image")]
            if media.id.isEmpty {
                // URL-only image: the URL is the identity. An empty id
                // must never be sent as an attachmentId.
                if let url = media.url { object["url"] = .string(url.absoluteString) }
            } else {
                object["attachmentId"] = .string(media.id)
            }
            if let alt = media.altText, !alt.isEmpty { object["altText"] = .string(alt) }
            if let caption, !caption.isEmpty { object["caption"] = .string(caption) }
            return .object(object)
        case .code(let text, let language):
            var object: [String: JSONValue] = ["type": .string("code"), "text": .string(text)]
            if let language, !language.isEmpty { object["language"] = .string(language) }
            return .object(object)
        }
    }
}

// MARK: - Article

struct SocialArticle: Hashable, Sendable {
    let title: String
    /// Local editor field only — the server contract has no subtitle, so it
    /// is never sent on publish and never decoded from the wire.
    let subtitle: String?
    let headerImage: SocialPostMedia?
    let blocks: [SocialArticleBlock]
    /// Summary fields carried on feed/profile post payloads
    /// (PostArticleSummaryDto). When present they win over locally computed
    /// values, so card labels match the server exactly.
    let summaryExcerpt: String?
    let summaryReadingMinutes: Int?
    let summaryWordCount: Int?
    /// A-N6: accepted co-authors carried on the article DTO and the
    /// summary DTO (`coAuthors`), for the byline. Empty on older
    /// payloads and on single-author articles.
    let coAuthors: [ArticleCoAuthor]
    /// Full-article DTO only (GET /v1/posts/:postId/article): the article
    /// row's optimistic-locking version, sent back as `expectedVersion`
    /// on PATCH /v1/posts/:postId/article. Nil on feed summaries, which
    /// carry no version.
    let version: Int?
    /// The header image's attachment id, when the DTO lets us derive it
    /// (find 226's imageUrls map, matched against headerImageUrl). The
    /// DTO carries only the resolved URL, so this stays nil when it
    /// cannot be derived — an edit then omits the header field and the
    /// server keeps the existing header image.
    let headerImageAttachmentId: String?

    var plainText: String {
        blocks.map(\.plainText).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// The server excerpt when this article came from a feed summary;
    /// otherwise the first ~240 chars of body text, for the feed card.
    var excerpt: String {
        if let summaryExcerpt, !summaryExcerpt.isEmpty { return summaryExcerpt }
        let text = plainText.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 240 else { return text }
        let index = text.index(text.startIndex, offsetBy: 240)
        return String(text[..<index]).trimmingCharacters(in: .whitespaces) + "…"
    }

    var charCount: Int { title.count + blocks.reduce(0) { $0 + $1.plainText.count } }

    var wordCount: Int { summaryWordCount ?? PostReadingTime.wordCount(plainText) }

    /// Whole minutes, rounded up, at the server's 200 wpm — or the server's
    /// own figure when this article is a feed summary.
    var readingMinutes: Int {
        if let summaryReadingMinutes { return max(1, summaryReadingMinutes) }
        return max(1, Int((Double(wordCount) / Double(SocialArticleLimits.wordsPerMinute)).rounded(.up)))
    }

    var readingLabel: String {
        readingMinutes < 60
            ? "\(readingMinutes) min read"
            : "\(readingMinutes / 60) h \(readingMinutes % 60) min read"
    }

    /// Headings in reading order, for the reader's contents sheet.
    var headings: [(blockIndex: Int, level: Int, text: String)] {
        blocks.enumerated().compactMap { index, block in
            guard case .heading(let level, let spans) = block else { return nil }
            return (index, level, spans.plainText)
        }
    }

    var imageCount: Int {
        blocks.reduce(0) { count, block in
            if case .image = block { return count + 1 }
            return count
        } + (headerImage == nil ? 0 : 1)
    }

    /// True when this article carries only the feed summary (no body) and
    /// the full body must be fetched from GET /v1/posts/:postId/article.
    var isSummaryOnly: Bool { blocks.isEmpty }

    init(title: String, subtitle: String?, headerImage: SocialPostMedia?, blocks: [SocialArticleBlock]) {
        self.init(title: title, subtitle: subtitle, headerImage: headerImage, blocks: blocks, summaryExcerpt: nil, summaryReadingMinutes: nil, summaryWordCount: nil)
    }

    init(title: String, subtitle: String?, headerImage: SocialPostMedia?, blocks: [SocialArticleBlock], summaryExcerpt: String?, summaryReadingMinutes: Int?, summaryWordCount: Int?, coAuthors: [ArticleCoAuthor] = [], version: Int? = nil, headerImageAttachmentId: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.headerImage = headerImage
        self.blocks = blocks
        self.summaryExcerpt = summaryExcerpt
        self.summaryReadingMinutes = summaryReadingMinutes
        self.summaryWordCount = summaryWordCount
        self.coAuthors = coAuthors
        self.version = version
        self.headerImageAttachmentId = headerImageAttachmentId
    }

    /// Single-paragraph article built from long-post text (no article object
    /// on the wire — the reader still works).
    init(longPostText text: String) {
        self.init(title: "", subtitle: nil, headerImage: nil, blocks: [.paragraph(spans: SocialArticleSpan.parse(markup: text))])
    }

    /// Decodes the article object in BOTH server shapes:
    /// - the feed/profile summary (title, headerImageUrl, excerpt,
    ///   readingTimeMinutes, wordCount — no body), and
    /// - the full article from GET /v1/posts/:postId/article (same fields
    ///   plus body).
    init?(json value: JSONValue) {
        guard case .object = value else { return nil }
        let title = (value["title"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawBlocks = value["body"]?.array ?? value["blocks"]?.array ?? value["content"]?.array ?? []
        // Find 226 side map; absent (older server, feed summary, or no
        // attachment images) decodes exactly as before.
        var imageUrls: [String: String] = [:]
        if case .object(let map)? = value["imageUrls"] {
            for (id, url) in map {
                if let url = url.string, !url.isEmpty { imageUrls[id] = url }
            }
        }
        let blocks = rawBlocks.compactMap { SocialArticleBlock(json: $0, imageUrls: imageUrls) }
        // The header's attachment id: explicit on a nested header object,
        // otherwise derived from find 226's map by matching the resolved
        // header URL. Nil when neither works — never guessed.
        var headerAttachmentID: String? = nil
        if let headerObject = value["headerImage"] ?? value["header_image"] ?? value["coverImage"] {
            headerAttachmentID = headerObject["attachmentId"]?.string ?? headerObject["attachment_id"]?.string
                ?? headerObject["id"]?.string
        }
        if headerAttachmentID == nil, let headerURLString = value["headerImageUrl"]?.string {
            headerAttachmentID = imageUrls.first(where: { $0.value == headerURLString })?.key
        }
        let summaryExcerpt = value["excerpt"]?.string
        guard !title.isEmpty || !blocks.isEmpty || summaryExcerpt != nil else { return nil }
        var headerImage: SocialPostMedia? = nil
        if let headerURL = value["headerImageUrl"]?.string.flatMap(URL.init(string:)) {
            headerImage = SocialPostMedia(
                id: "header",
                url: headerURL,
                altText: nil,
                kind: "image",
                aspectRatio: nil,
                previewURL: nil,
                thumbnailURL: nil,
                mimeType: nil,
                filename: nil,
                byteSize: nil,
                width: nil,
                height: nil,
                duration: nil,
                pageCount: nil,
                title: nil,
                creator: nil,
                status: nil
            )
        } else if let headerValue = value["headerImage"] ?? value["header_image"] ?? value["coverImage"] {
            let id = headerValue["attachmentId"]?.string ?? headerValue["attachment_id"]?.string
                ?? headerValue["id"]?.string ?? UUID().uuidString
            let url = (headerValue["url"]?.string ?? headerValue["originalURL"]?.string
                ?? headerValue["originalUrl"]?.string).flatMap(URL.init(string:))
            headerImage = SocialPostMedia(
                id: id,
                url: url,
                altText: headerValue["altText"]?.string ?? headerValue["alt_text"]?.string,
                kind: "image",
                aspectRatio: nil,
                previewURL: (headerValue["previewUrl"]?.string ?? headerValue["previewURL"]?.string)
                    .flatMap(URL.init(string:)),
                thumbnailURL: nil,
                mimeType: nil,
                filename: nil,
                byteSize: nil,
                width: headerValue["width"]?.int,
                height: headerValue["height"]?.int,
                duration: nil,
                pageCount: nil,
                title: nil,
                creator: nil,
                status: nil
            )
        }
        self.init(
            title: title,
            subtitle: nil,
            headerImage: headerImage,
            blocks: blocks,
            summaryExcerpt: summaryExcerpt,
            summaryReadingMinutes: value["readingTimeMinutes"]?.int,
            summaryWordCount: value["wordCount"]?.int,
            coAuthors: ArticleCoAuthoring.coAuthors(value["coAuthors"], fallbackStatus: .accepted),
            version: value["version"]?.int,
            headerImageAttachmentId: headerAttachmentID
        )
    }

    /// Encodes the CreateArticleInput object for POST /v1/posts:
    /// {title, headerImageAttachmentId?, body}. No subtitle, no nested
    /// headerImage object — the server rejects both shapes.
    func jsonValue() -> JSONValue {
        var object: [String: JSONValue] = [
            "title": .string(title),
            "body": .array(blocks.map { $0.jsonValue() })
        ]
        if let headerImage {
            // The real attachment id, never the reader's "header"
            // placeholder id: an article decoded from headerImageUrl
            // alone has no known attachment id, and sending the
            // placeholder would be refused — omit the field instead.
            let attachmentID = headerImageAttachmentId ?? headerImage.id
            if attachmentID != "header" {
                object["headerImageAttachmentId"] = .string(attachmentID)
            }
        }
        return .object(object)
    }
}

// MARK: - Local drafts (saved on device until the server ships the type)

/// Codable draft for the article editor. Images are stored as files under the
/// caches directory (see ArticleDraftImageStore) and referenced by filename;
/// the JSON only carries the filename + remote ids.
struct SocialArticleDraft: Codable, Hashable, Sendable, Identifiable {
    enum Mode: String, Codable, Sendable { case longPost, article }

    var id: String
    var mode: Mode
    var longPostText: String
    var title: String
    var subtitle: String
    var headerImage: ArticleDraftImage?
    var blocks: [ArticleDraftBlock]
    var audience: String
    var updatedAt: Date
    /// Publish attempts already made (or possibly made) for this draft,
    /// I06. Optional so drafts saved before this field existed still
    /// decode. See ArticlePublishAttempt for the rules; the attempts live
    /// in the draft itself so they survive the app dying, and they go
    /// wherever the draft goes — including the account purge, which
    /// already removes the whole article-drafts key.
    var publishAttempts: [ArticlePublishAttempt]? = nil

    struct ArticleDraftImage: Codable, Hashable, Sendable {
        var id: String
        /// File in the article-draft image directory (never a full path).
        var fileName: String?
        var altText: String
        var remoteAttachmentID: String?
        var remoteURLString: String?
        var mimeType: String? = nil
    }

    struct ArticleDraftBlock: Codable, Hashable, Sendable, Identifiable {
        var id: String
        /// paragraph | heading1 | heading2 | heading3 | quote | divider | image
        var kind: String
        var text: String
        var image: ArticleDraftImage?
    }

    // A new article starts at the creator default audience, not
    // Everyone: a private default was silently ignored here.
    static func fresh(mode: Mode, audience: String = ModulaPreferences.creatorDefaultAudience.greenfieldValue) -> SocialArticleDraft {
        SocialArticleDraft(
            id: UUID().uuidString,
            mode: mode,
            longPostText: "",
            title: "",
            subtitle: "",
            headerImage: nil,
            blocks: [ArticleDraftBlock(id: UUID().uuidString, kind: "paragraph", text: "", image: nil)],
            audience: audience,
            updatedAt: Date()
        )
    }

    var hasContent: Bool {
        if mode == .longPost { return !longPostText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || blocks.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0.image != nil }
    }

    var previewTitle: String {
        if mode == .longPost {
            let trimmed = longPostText.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Long post draft" : String(trimmed.prefix(60))
        }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled article" : trimmed
    }
}

/// One publish attempt for an article or long-post draft: the
/// idempotency key sent to POST /v1/posts, bound to a fingerprint of
/// exactly what was sent (I06).
///
/// The server dedupes a post create on (author actor, idempotencyKey)
/// and, on a replay, compares only the derived body text: a different
/// text is a CONFLICT, but the same text under a changed title, audience,
/// formatting or header image silently returns the original post. That
/// contract decides every rule here, following the share-attempt
/// ledger from the same audit:
///
/// - The key is recorded in the draft and saved BEFORE the request, so a
///   response lost to a timeout, a 5xx, an undecodable body or the app
///   dying mid-request is still recognised on retry, across restarts.
/// - A key is only ever reused for the identical wire payload from the
///   identical identity scope (the fingerprint covers the whole body
///   without the key, plus the account and the acting identity). Reusing
///   it for anything else could be answered with the earlier post and
///   silently drop the edit — or keep an audience the person has since
///   narrowed.
/// - Changed content is a different attempt with a fresh key, and editing
///   back to an earlier version reuses that version's key, because that
///   earlier publish may still have committed unseen.
/// - An attempt starts outcome-unknown: it is written before the request
///   leaves, so until a confirmed refusal says otherwise it may have
///   landed. Only a refusal the server definitely did not act on clears
///   the flag. The flag is what lets the editor say plainly that a
///   changed version may leave an earlier one live too, instead of
///   pretending the first publish simply failed.
///
/// A confirmed success deletes the draft, attempts and all, so nothing
/// here can swallow a later deliberate post: a new draft mints new keys.
struct ArticlePublishAttempt: Codable, Hashable, Sendable {
    var key: String
    /// SHA-256 of the canonical wire body and identity scope. A hash, not
    /// the body: the draft already holds the words, and no second copy of
    /// an unpublished article (or the account id) needs to exist.
    var fingerprint: String
    var outcomeUnknown: Bool
}

extension SocialArticleDraft {
    var hasUnknownPublishAttempt: Bool {
        (publishAttempts ?? []).contains { $0.outcomeUnknown }
    }

    /// The idempotency key for this exact payload, minted and recorded on
    /// first use. The caller must save the draft before sending: a key
    /// that exists only in memory cannot dedupe a retry after a crash.
    /// Mint is a test seam; production keys are UUIDs. (This route
    /// sets no length limit on the key; a UUID needs none.)
    mutating func publishAttemptKey(
        fingerprint: String,
        mint: () -> String = { UUID().uuidString }
    ) -> String {
        if let existing = (publishAttempts ?? []).first(where: { $0.fingerprint == fingerprint }) {
            // Sending it again: until this request is answered, its
            // outcome is unknown again, even if an earlier try was a
            // confirmed refusal.
            settlePublishAttempt(key: existing.key, outcomeUnknown: true)
            return existing.key
        }
        let minted = mint()
        publishAttempts = (publishAttempts ?? []) + [
            ArticlePublishAttempt(key: minted, fingerprint: fingerprint, outcomeUnknown: true)
        ]
        return minted
    }

    mutating func settlePublishAttempt(key: String, outcomeUnknown: Bool) {
        guard var attempts = publishAttempts,
              let index = attempts.firstIndex(where: { $0.key == key }) else { return }
        attempts[index].outcomeUnknown = outcomeUnknown
        publishAttempts = attempts
    }
}

/// Last-read block index per article, saved locally (same pattern as
/// PDFReadingStore — device-local, never synced).
final class ArticleReadingStore: @unchecked Sendable {
    static let shared = ArticleReadingStore()
    private let defaults: UserDefaults
    private let prefix = "modula.article.reading."
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func lastBlock(for key: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return defaults.integer(forKey: prefix + key)
    }

    func setLastBlock(_ block: Int, for key: String) {
        lock.lock(); defer { lock.unlock() }
        defaults.set(max(0, block), forKey: prefix + key)
    }

    func reset(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        defaults.removeObject(forKey: prefix + key)
    }
}

/// Local article drafts (UserDefaults JSON, newest first). An
/// ordinary save caps at the newest 10, or at the count already
/// stored when a publish has left the store over the cap; a publish
/// save never evicts anything (see saveForPublish), so the store can
/// hold more than 10 while a publish is unconfirmed or has failed.
enum ArticleDraftStore {
    private static let key = "modula.article.drafts"
    private static let maxDrafts = 10

    static func loadAll(defaults: UserDefaults = .standard) -> [SocialArticleDraft] {
        guard let data = defaults.data(forKey: key),
              let drafts = try? JSONDecoder().decode([SocialArticleDraft].self, from: data) else { return [] }
        return drafts
    }

    /// True means encoded and handed to UserDefaults — there is no
    /// read-back, so it is not proof on disk beyond the platform's
    /// own flushing. False means encoding failed and nothing was
    /// handed over; for this strings-and-dates draft that is
    /// practically unreachable, but no caller may confirm a save
    /// without the true.
    @discardableResult
    static func save(_ draft: SocialArticleDraft, defaults: UserDefaults = .standard) -> Bool {
        store(draft, defaults: defaults, evictingOldestBeyondCap: true)
    }

    /// Persisting a draft so its publish attempt survives must never
    /// cost an unrelated draft: the person pressed Publish, not Save,
    /// and a brand-new draft published cleanly while 10 exist would
    /// otherwise evict the oldest and then delete itself. So this
    /// save truncates nothing — that publish holds 11, and repeated
    /// gated or failed publishes of new drafts can take it further,
    /// bounded by drafts someone actually tried to publish. A
    /// brand-new ordinary save while over the cap still evicts the
    /// oldest (keeping the over-cap count, where the old code cut
    /// back to 10); that eviction is pre-existing, only less lossy.
    /// False means encoding failed and nothing was handed to
    /// UserDefaults, and the caller must not publish on a key it
    /// could not hand over; true is not a read-back (see save).
    @discardableResult
    static func saveForPublish(_ draft: SocialArticleDraft, defaults: UserDefaults = .standard) -> Bool {
        store(draft, defaults: defaults, evictingOldestBeyondCap: false)
    }

    private static func store(
        _ draft: SocialArticleDraft, defaults: UserDefaults, evictingOldestBeyondCap: Bool
    ) -> Bool {
        let existing = loadAll(defaults: defaults)
        var drafts = existing.filter { $0.id != draft.id }
        var copy = draft
        copy.updatedAt = Date()
        drafts.insert(copy, at: 0)
        if evictingOldestBeyondCap {
            // The ordinary cap — except that it never shrinks a store
            // a publish left over the cap, which would lose the
            // oldest draft one save later instead of at the publish.
            // A brand-new draft saved while over the cap therefore
            // still evicts the oldest one, keeping the over-cap
            // count rather than cutting back to 10.
            drafts = Array(drafts.prefix(max(maxDrafts, existing.count)))
        }
        guard let data = try? JSONEncoder().encode(drafts) else { return false }
        defaults.set(data, forKey: key)
        return true
    }

    static func delete(id: String, defaults: UserDefaults = .standard) {
        let drafts = loadAll(defaults: defaults).filter { $0.id != id }
        if let data = try? JSONEncoder().encode(drafts) { defaults.set(data, forKey: key) }
    }
}

/// Draft image files live in Caches (regenerable — the draft JSON is the
/// record; a missing file just renders as an empty image slot).
enum ArticleDraftImageStore {
    static var directory: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("article-drafts", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func save(data: Data) -> String? {
        let fileName = UUID().uuidString + ".jpg"
        let url = directory.appendingPathComponent(fileName)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return fileName
        } catch {
            return nil
        }
    }

    static func url(for fileName: String) -> URL {
        directory.appendingPathComponent(fileName)
    }

    static func data(for fileName: String) -> Data? {
        try? Data(contentsOf: url(for: fileName))
    }

    static func image(for fileName: String) -> UIImage? {
        guard let data = data(for: fileName) else { return nil }
        return UIImage(data: data)
    }

    static func remove(fileName: String) {
        try? FileManager.default.removeItem(at: url(for: fileName))
    }
}
