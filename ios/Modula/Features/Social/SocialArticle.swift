import Foundation
import UIKit

// MARK: - P12 Long-form posts / Articles ("Articles" module)
//
// FEATURES.md §12 P12: X Articles model — blog-style long-form (title, header
// image, headings, formatting, inline media); Threads Snippets (10,000 chars)
// as the lighter variant. Build order: 10,000-char "long post" first, then
// full Articles. Server side (migration 150, branch server/p12-long-form) is
// being built in parallel by a sibling agent; this file codes against the
// contract below and notes every assumption, so the two sides can reconcile
// at review time.
//
// ── Wire contract (assumed; sibling server agent to confirm) ──────────────
// POST /v1/posts — long post:
//   { "text": "<up to 10,000 chars>", "kind": "long-post",
//     "audience": "public|followers|private", "idempotencyKey": "<uuid>" }
// POST /v1/posts — article:
//   { "kind": "article", "audience": "...", "idempotencyKey": "<uuid>",
//     "text": "<plain-text excerpt, first ~500 chars, for clients without
//              article support>",
//     "article": {
//       "title": "<=200 chars>", "subtitle": "<=280 chars, optional>",
//       "headerImage": { "attachmentId": "<id>", "altText": "..." },
//       "blocks": [
//         { "type": "heading", "level": 1|2|3, "text": "..." },
//         { "type": "paragraph", "text": "..." },   // **bold** _italic_ `code`
//         { "type": "quote", "text": "..." },
//         { "type": "divider" },
//         { "type": "list", "items": ["...", "..."] },
//         { "type": "image", "attachmentId": "<id>", "altText": "...",
//           "caption": "..." }
//       ] } }
// GET /v1/posts/:id and feed items echo the same shape: kind "article" or
// "long-post" with the "article" object attached. Decoding below is tolerant:
// kind strings "article", "long-post", "long_post", "longform", "snippet"
// all parse; the article object is read from "article" (or
// "articleContent"); blocks from "blocks" (or "content"); the header image
// from "headerImage" / "header_image" / "coverImage". If the server sends a
// long-post/article kind with text but no article object, the text becomes a
// single-paragraph article so the reader still works.
// ── Assumptions ───────────────────────────────────────────────────────────
// A1. 10,000 chars is the long-post cap (Threads Snippets); 100,000 chars
//     is the article cap (X Articles, ~100k reported). Title <= 200 chars.
// A2. Article images are Greenfield attachments (POST /v1/attachments/uploads,
//     same session flow as the composer) referenced by attachmentId.
// A3. Reading speed is 230 wpm (PostReadingTime.wordsPerMinute), shared with
//     long text posts so "X min read" agrees across surfaces.
// A4. No Premium gate: FEATURES.md notes X gates Articles behind Premium /
//     Premium+; Modula ships long-form free (P2 monetisation is a separate
//     decision — a gate can be added later without changing this model).

// MARK: - Limits

enum SocialArticleLimits {
    /// Threads Snippets parity: the lighter long-form variant.
    static let longPostMaxChars = 10_000
    /// X Articles parity (~100k reported).
    static let articleMaxChars = 100_000
    static let titleMaxChars = 200
    static let subtitleMaxChars = 280
    static let maxBlocks = 200
    static let maxImages = 20
    /// Excerpt put in the plain "text" field for clients without article support.
    static let excerptMaxChars = 500
}

// MARK: - Blocks

enum SocialArticleBlock: Hashable, Sendable {
    case paragraph(text: String)
    case heading(level: Int, text: String)
    case quote(text: String)
    case divider
    case list(items: [String])
    case image(media: SocialPostMedia, caption: String?)

    var plainText: String {
        switch self {
        case .paragraph(let text), .heading(_, let text), .quote(let text): return text
        case .divider: return ""
        case .list(let items): return items.joined(separator: "\n")
        case .image(let media, let caption): return caption ?? media.altText ?? ""
        }
    }

    var isEmpty: Bool {
        switch self {
        case .paragraph(let text), .heading(_, let text), .quote(let text):
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .divider: return false
        case .list(let items): return items.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        case .image: return false
        }
    }

    var isHeading: Bool {
        if case .heading = self { return true }
        return false
    }

    /// Decodes one block. Accepts the contract shapes above plus the server's
    /// existing content-attachment shape ({type, attachment{...}, caption}).
    init?(json value: JSONValue) {
        let rawType = (value["type"]?.string ?? value["kind"]?.string ?? "").lowercased()
        switch rawType {
        case "paragraph", "text", "body":
            guard let text = value["text"]?.string, !text.isEmpty else { return nil }
            self = .paragraph(text: text)
        case "heading", "h1", "h2", "h3":
            let level: Int
            if let explicit = value["level"]?.int { level = min(max(explicit, 1), 3) }
            else if rawType == "h1" { level = 1 }
            else if rawType == "h2" { level = 2 }
            else if rawType == "h3" { level = 3 }
            else { level = 2 }
            guard let text = value["text"]?.string, !text.isEmpty else { return nil }
            self = .heading(level: level, text: text)
        case "quote", "blockquote":
            guard let text = value["text"]?.string, !text.isEmpty else { return nil }
            self = .quote(text: text)
        case "divider", "hr", "separator":
            self = .divider
        case "list", "bullets", "bullet-list", "unordered-list":
            let items = (value["items"]?.array ?? []).compactMap(\.string).filter { !$0.isEmpty }
            guard !items.isEmpty else { return nil }
            self = .list(items: items)
        case "image", "photo":
            let mediaValue = value["media"] ?? value["attachment"] ?? value
            let attachmentID = value["attachmentId"]?.string ?? value["attachment_id"]?.string
                ?? mediaValue["id"]?.string ?? UUID().uuidString
            let urlString = value["url"]?.string ?? mediaValue["url"]?.string
                ?? mediaValue["originalURL"]?.string ?? mediaValue["originalUrl"]?.string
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
        default:
            // Unknown block with text still renders as a paragraph rather
            // than dropping the author's words.
            if let text = value["text"]?.string, !text.isEmpty {
                self = .paragraph(text: text)
            } else {
                return nil
            }
        }
    }

    /// Encodes one block per the publish contract.
    func jsonValue() -> JSONValue {
        switch self {
        case .paragraph(let text):
            return .object(["type": .string("paragraph"), "text": .string(text)])
        case .heading(let level, let text):
            return .object(["type": .string("heading"), "level": .number(Double(level)), "text": .string(text)])
        case .quote(let text):
            return .object(["type": .string("quote"), "text": .string(text)])
        case .divider:
            return .object(["type": .string("divider")])
        case .list(let items):
            return .object(["type": .string("list"), "items": .array(items.map(JSONValue.string))])
        case .image(let media, let caption):
            var object: [String: JSONValue] = [
                "type": .string("image"),
                "attachmentId": .string(media.id)
            ]
            if let alt = media.altText, !alt.isEmpty { object["altText"] = .string(alt) }
            if let caption, !caption.isEmpty { object["caption"] = .string(caption) }
            if let url = media.url { object["url"] = .string(url.absoluteString) }
            return .object(object)
        }
    }
}

// MARK: - Article

struct SocialArticle: Hashable, Sendable {
    let title: String
    let subtitle: String?
    let headerImage: SocialPostMedia?
    let blocks: [SocialArticleBlock]

    var plainText: String {
        blocks.map(\.plainText).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// First ~240 chars of body text, for the feed card.
    var excerpt: String {
        let text = plainText.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 240 else { return text }
        let index = text.index(text.startIndex, offsetBy: 240)
        return String(text[..<index]).trimmingCharacters(in: .whitespaces) + "…"
    }

    var charCount: Int { title.count + blocks.reduce(0) { $0 + $1.plainText.count } }

    var wordCount: Int { PostReadingTime.wordCount(plainText) }

    /// Whole minutes, rounded up (230 wpm, shared with PostReadingTime).
    var readingMinutes: Int {
        max(1, Int((Double(wordCount) / Double(PostReadingTime.wordsPerMinute)).rounded(.up)))
    }

    var readingLabel: String {
        readingMinutes < 60
            ? "\(readingMinutes) min read"
            : "\(readingMinutes / 60) h \(readingMinutes % 60) min read"
    }

    /// Headings in reading order, for the reader's contents sheet.
    var headings: [(blockIndex: Int, level: Int, text: String)] {
        blocks.enumerated().compactMap { index, block in
            guard case .heading(let level, let text) = block else { return nil }
            return (index, level, text)
        }
    }

    var imageCount: Int {
        blocks.reduce(0) { count, block in
            if case .image = block { return count + 1 }
            return count
        } + (headerImage == nil ? 0 : 1)
    }

    init(title: String, subtitle: String?, headerImage: SocialPostMedia?, blocks: [SocialArticleBlock]) {
        self.title = title
        self.subtitle = subtitle
        self.headerImage = headerImage
        self.blocks = blocks
    }

    /// Single-paragraph article built from long-post text (no article object
    /// on the wire — the reader still works).
    init(longPostText text: String) {
        self.init(title: "", subtitle: nil, headerImage: nil, blocks: [.paragraph(text: text)])
    }

    init?(json value: JSONValue) {
        guard case .object = value else { return nil }
        let title = (value["title"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawBlocks = value["blocks"]?.array ?? value["content"]?.array ?? []
        let blocks = rawBlocks.compactMap(SocialArticleBlock.init(json:))
        guard !title.isEmpty || !blocks.isEmpty else { return nil }
        let headerValue = value["headerImage"] ?? value["header_image"] ?? value["coverImage"]
        var headerImage: SocialPostMedia? = nil
        if let headerValue {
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
            subtitle: (value["subtitle"]?.string ?? value["description"]?.string)
                .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 },
            headerImage: headerImage,
            blocks: blocks
        )
    }

    /// Encodes the article object for POST /v1/posts.
    func jsonValue() -> JSONValue {
        var object: [String: JSONValue] = [
            "title": .string(title),
            "blocks": .array(blocks.map { $0.jsonValue() })
        ]
        if let subtitle, !subtitle.isEmpty { object["subtitle"] = .string(subtitle) }
        if let headerImage {
            var image: [String: JSONValue] = ["attachmentId": .string(headerImage.id)]
            if let alt = headerImage.altText, !alt.isEmpty { image["altText"] = .string(alt) }
            if let url = headerImage.url { image["url"] = .string(url.absoluteString) }
            object["headerImage"] = .object(image)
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

    static func fresh(mode: Mode, audience: String = AudienceSelection.everyone.rawValue) -> SocialArticleDraft {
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

/// Local article drafts (UserDefaults JSON, newest first, max 10).
enum ArticleDraftStore {
    private static let key = "modula.article.drafts"
    private static let maxDrafts = 10

    static func loadAll(defaults: UserDefaults = .standard) -> [SocialArticleDraft] {
        guard let data = defaults.data(forKey: key),
              let drafts = try? JSONDecoder().decode([SocialArticleDraft].self, from: data) else { return [] }
        return drafts
    }

    static func save(_ draft: SocialArticleDraft, defaults: UserDefaults = .standard) {
        var drafts = loadAll(defaults: defaults).filter { $0.id != draft.id }
        var copy = draft
        copy.updatedAt = Date()
        drafts.insert(copy, at: 0)
        drafts = Array(drafts.prefix(maxDrafts))
        if let data = try? JSONEncoder().encode(drafts) { defaults.set(data, forKey: key) }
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
