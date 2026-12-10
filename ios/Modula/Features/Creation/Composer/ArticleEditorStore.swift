import Foundation
import UIKit

// MARK: - Article editor store (P12)
//
// Owns the article / long-post draft, its images, local persistence and the
// publish call. Deliberately separate from CreationStudioStore: article
// drafts are block-structured (title + heading/paragraph/image blocks), which
// does not fit CreationDraft's text + media shape, and P13 owns the composer
// itself. Images upload through the shared GreenfieldMediaUploader (same
// /v1/attachments/uploads session flow as the composer).

@MainActor
@Observable
final class ArticleEditorStore {
    var draft: SocialArticleDraft
    /// In-memory images keyed by draft-image id (header + image blocks).
    var images: [String: UIImage] = [:]
    var isPublishing = false
    var publishError: String?
    var publishedPost: SocialPost?

    private let client: GreenfieldClient
    private let capabilities: PostBackendCapabilities
    var onPublished: ((SocialPost) -> Void)?

    init(
        draft: SocialArticleDraft? = nil,
        client: GreenfieldClient,
        capabilities: PostBackendCapabilities,
        onPublished: ((SocialPost) -> Void)? = nil
    ) {
        self.draft = draft ?? SocialArticleDraft.fresh(mode: .article)
        self.client = client
        self.capabilities = capabilities
        self.onPublished = onPublished
        loadDraftImages()
    }

    // MARK: Derived state

    var mode: SocialArticleDraft.Mode {
        get { draft.mode }
        set { draft.mode = newValue }
    }

    var audience: AudienceSelection {
        get { AudienceSelection(greenfield: draft.audience) }
        set { draft.audience = newValue.greenfieldValue }
    }

    var longPostCharCount: Int { draft.longPostText.count }
    var longPostOverLimit: Bool { longPostCharCount > SocialArticleLimits.longPostMaxChars }

    var articleCharCount: Int {
        draft.title.count + draft.subtitle.count
            + draft.blocks.reduce(0) { $0 + $1.text.count }
    }

    var articleImageCount: Int {
        draft.blocks.reduce(0) { $0 + ($1.image == nil ? 0 : 1) } + (draft.headerImage == nil ? 0 : 1)
    }

    var validationMessage: String? {
        if mode == .longPost {
            let text = draft.longPostText.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { return "Write something to publish." }
            if draft.longPostText.count > SocialArticleLimits.longPostMaxChars {
                return "Long posts hold up to 10,000 characters."
            }
            return nil
        }
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { return "Give your article a title." }
        if title.count > SocialArticleLimits.titleMaxChars { return "Titles hold up to 200 characters." }
        if draft.subtitle.count > SocialArticleLimits.subtitleMaxChars { return "Subtitles hold up to 280 characters." }
        if articleCharCount > SocialArticleLimits.articleMaxChars { return "Articles hold up to 100,000 characters." }
        if articleImageCount > SocialArticleLimits.maxImages { return "Articles hold up to 20 images." }
        if draft.blocks.count > SocialArticleLimits.maxBlocks { return "Articles hold up to 500 blocks." }
        let hasBody = draft.blocks.contains { block in
            block.kind != "divider"
                && (!block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || block.image != nil)
        }
        if !hasBody { return "Add at least one paragraph to your article." }
        return nil
    }

    var isValid: Bool { validationMessage == nil }

    var publishLabel: String { mode == .longPost ? "Publish long post" : "Publish article" }

    /// Honest gate: the server type has shipped in the backend (server PR
    /// 363, migration 156) but the capabilities flags stay off until the
    /// production deploy carrying it lands. Same pattern as the poll flag —
    /// the editor stays fully usable (compose, preview, save draft) and says
    /// so instead of failing against a server that does not have the type
    /// yet.
    var publishGateMessage: String? {
        if mode == .longPost {
            return capabilities.longPostPublish ? nil : "Long posts aren’t live on the server yet. Your draft is saved on this device."
        }
        return capabilities.articlePublish ? nil : "Articles aren’t live on the server yet. Your draft is saved on this device."
    }

    // MARK: Preview

    var previewArticle: SocialArticle {
        if mode == .longPost {
            return SocialArticle(longPostText: draft.longPostText)
        }
        let blocks: [SocialArticleBlock] = draft.blocks.compactMap { block in
            let spans = SocialArticleSpan.parse(markup: block.text)
            switch block.kind {
            case "paragraph": return block.text.isEmpty ? nil : .paragraph(spans: spans)
            case "heading1": return block.text.isEmpty ? nil : .heading(level: 1, spans: spans)
            case "heading2": return block.text.isEmpty ? nil : .heading(level: 2, spans: spans)
            case "heading3": return block.text.isEmpty ? nil : .heading(level: 3, spans: spans)
            case "quote": return block.text.isEmpty ? nil : .quote(spans: spans)
            case "divider": return .divider
            case "image":
                guard let image = block.image else { return nil }
                return .image(media: previewMedia(for: image), caption: nil)
            default: return block.text.isEmpty ? nil : .paragraph(spans: spans)
            }
        }
        return SocialArticle(
            title: draft.title,
            subtitle: draft.subtitle.isEmpty ? nil : draft.subtitle,
            headerImage: draft.headerImage.map { previewMedia(for: $0) },
            blocks: blocks.isEmpty ? [.paragraph(spans: [SocialArticleSpan(text: "")])] : blocks
        )
    }

    /// Local images for the reader preview: header under "header", block
    /// images under their draft-image id.
    var previewImages: [String: UIImage] {
        var result: [String: UIImage] = [:]
        if let header = draft.headerImage, let image = images[header.id] {
            result["header"] = image
        }
        for block in draft.blocks {
            if let image = block.image, let uiImage = images[image.id] {
                result[image.id] = uiImage
            }
        }
        return result
    }

    /// A stub post so the reader can render the draft (author/date/counts are
    /// empty — the preview is clearly the author's own draft).
    var previewPost: SocialPost {
        SocialPost(
            id: draft.id,
            author: nil,
            createdAt: Date(),
            editedAt: nil,
            feed: nil,
            text: mode == .longPost ? draft.longPostText : previewArticle.excerpt,
            kind: mode == .longPost ? .longPost : .article,
            // Not hardcoded public: a private draft previewed as public,
            // and an unknown audience previews as unknown.
            visibility: PostVisibility(parsing: AudienceSelection.known(greenfield: draft.audience)?.greenfieldValue),
            audience: draft.audience,
            media: [],
            link: nil,
            module: nil,
            glowColour: nil,
            engagement: PostEngagement(
                liked: false, saved: false, reposted: false, viewerReaction: nil,
                likeCount: 0, replyCount: 0, repostCount: 0, quoteCount: 0, reactionCount: 0
            ),
            article: previewArticle
        )
    }

    private func previewMedia(for image: SocialArticleDraft.ArticleDraftImage) -> SocialPostMedia {
        SocialPostMedia(
            // The uploaded remote attachment id wins: publish encodes this
            // media id as the block/header attachmentId, and the server
            // requires an owned, ready attachment — the local draft id
            // would be rejected.
            id: image.remoteAttachmentID ?? image.id,
            url: image.remoteURLString.flatMap(URL.init(string:)),
            altText: image.altText.isEmpty ? nil : image.altText,
            kind: "image",
            aspectRatio: nil,
            previewURL: nil,
            thumbnailURL: nil,
            mimeType: image.mimeType,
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
    }

    // MARK: Editing

    func setLongPostText(_ value: String) { draft.longPostText = value }

    func addBlock(kind: String, after id: String? = nil) {
        let block = SocialArticleDraft.ArticleDraftBlock(id: UUID().uuidString, kind: kind, text: "", image: nil)
        if let id, let index = draft.blocks.firstIndex(where: { $0.id == id }) {
            draft.blocks.insert(block, at: index + 1)
        } else {
            draft.blocks.append(block)
        }
    }

    func removeBlock(id: String) {
        draft.blocks.removeAll { $0.id == id }
        if draft.blocks.isEmpty {
            draft.blocks.append(SocialArticleDraft.ArticleDraftBlock(id: UUID().uuidString, kind: "paragraph", text: "", image: nil))
        }
    }

    func moveBlock(id: String, earlier: Bool) {
        guard let index = draft.blocks.firstIndex(where: { $0.id == id }) else { return }
        let target = earlier ? index - 1 : index + 1
        guard draft.blocks.indices.contains(target) else { return }
        draft.blocks.swapAt(index, target)
    }

    func updateBlockText(id: String, text: String) {
        guard let index = draft.blocks.firstIndex(where: { $0.id == id }) else { return }
        draft.blocks[index].text = text
    }

    func setBlockKind(id: String, kind: String) {
        guard let index = draft.blocks.firstIndex(where: { $0.id == id }) else { return }
        draft.blocks[index].kind = kind
    }

    // MARK: Images

    func setHeaderImage(data: Data, mimeType: String) {
        let fileName = ArticleDraftImageStore.save(data: data)
        let image = SocialArticleDraft.ArticleDraftImage(
            id: UUID().uuidString, fileName: fileName, altText: "",
            remoteAttachmentID: nil, remoteURLString: nil, mimeType: mimeType
        )
        if let old = draft.headerImage?.fileName { ArticleDraftImageStore.remove(fileName: old) }
        draft.headerImage = image
        images[image.id] = UIImage(data: data)
    }

    func clearHeaderImage() {
        if let fileName = draft.headerImage?.fileName { ArticleDraftImageStore.remove(fileName: fileName) }
        if let id = draft.headerImage?.id { images.removeValue(forKey: id) }
        draft.headerImage = nil
    }

    func setBlockImage(blockID: String, data: Data, mimeType: String) {
        guard let index = draft.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        let fileName = ArticleDraftImageStore.save(data: data)
        if let old = draft.blocks[index].image {
            if let oldFile = old.fileName { ArticleDraftImageStore.remove(fileName: oldFile) }
            images.removeValue(forKey: old.id)
        }
        let image = SocialArticleDraft.ArticleDraftImage(
            id: UUID().uuidString, fileName: fileName, altText: "",
            remoteAttachmentID: nil, remoteURLString: nil, mimeType: mimeType
        )
        draft.blocks[index].image = image
        images[image.id] = UIImage(data: data)
    }

    func clearBlockImage(blockID: String) {
        guard let index = draft.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        if let image = draft.blocks[index].image {
            if let fileName = image.fileName { ArticleDraftImageStore.remove(fileName: fileName) }
            images.removeValue(forKey: image.id)
        }
        draft.blocks[index].image = nil
    }

    func setAltText(imageID: String, text: String) {
        if draft.headerImage?.id == imageID {
            draft.headerImage?.altText = text
            return
        }
        for index in draft.blocks.indices where draft.blocks[index].image?.id == imageID {
            draft.blocks[index].image?.altText = text
        }
    }

    private func loadDraftImages() {
        var loaded: [String: UIImage] = [:]
        if let header = draft.headerImage, let fileName = header.fileName,
           let image = ArticleDraftImageStore.image(for: fileName) {
            loaded[header.id] = image
        }
        for block in draft.blocks {
            if let image = block.image, let fileName = image.fileName,
               let uiImage = ArticleDraftImageStore.image(for: fileName) {
                loaded[image.id] = uiImage
            }
        }
        images = loaded
    }

    // MARK: Drafts

    func saveDraft() {
        ArticleDraftStore.save(draft)
    }

    // MARK: Publish

    func publish() async {
        publishError = nil
        if let problem = validationMessage {
            publishError = problem
            return
        }
        if let gate = publishGateMessage {
            saveDraft()
            publishError = gate
            return
        }
        isPublishing = true
        defer { isPublishing = false }
        do {
            try await uploadPendingImages()
            let body = publishBody()
            // Company Pages §3: article/long-post create is a post
            // create — it carries the current acting actor like one.
            let value: JSONValue = try await client.authenticatedJSON("POST", path: "/v1/posts", body: body, actingActorId: nil)
            guard let post = SocialPayloadDecoder.post(value["post"] ?? value) else {
                throw APIError.invalidResponse
            }
            ArticleDraftStore.delete(id: draft.id)
            publishedPost = post
            onPublished?(post)
        } catch {
            publishError = (error as? APIError)?.userFacingMessage
                ?? "Couldn't publish. Your draft is saved."
            saveDraft()
        }
    }

    private func publishBody() -> JSONValue {
        // Through the picker the person is looking at, never the raw
        // stored string: unknown sends private, not itself and not public.
        let audienceValue = audience.greenfieldValue
        if mode == .longPost {
            // The server accepts only kind "long" (10,000-char cap).
            return .object([
                "text": .string(draft.longPostText),
                "kind": .string("long"),
                "audience": .string(audienceValue),
                "idempotencyKey": .string(UUID().uuidString)
            ])
        }
        // Article create: NO kind (the server derives "article" from the
        // payload) and the post text must be empty — the article body is
        // the content.
        return .object([
            "text": .string(""),
            "audience": .string(audienceValue),
            "idempotencyKey": .string(UUID().uuidString),
            "article": previewArticle.jsonValue()
        ])
    }

    /// Uploads header + inline images that have no remote attachment yet, via
    /// the shared uploader (same session flow as the composer).
    private func uploadPendingImages() async throws {
        let uploader = GreenfieldMediaUploader(client: client)
        var pending: [(SocialArticleDraft.ArticleDraftImage, Data)] = []
        if let header = draft.headerImage, header.remoteAttachmentID == nil,
           let fileName = header.fileName, let data = ArticleDraftImageStore.data(for: fileName) {
            pending.append((header, data))
        }
        for block in draft.blocks {
            if let image = block.image, image.remoteAttachmentID == nil,
               let fileName = image.fileName, let data = ArticleDraftImageStore.data(for: fileName) {
                pending.append((image, data))
            }
        }
        for (image, data) in pending {
            let prepared = PreparedMedia(
                id: image.id,
                kind: .image,
                data: data,
                mimeType: image.mimeType ?? "image/jpeg",
                filename: "Article image.jpg",
                altText: image.altText
            )
            let uploaded = try await uploader.upload(prepared, progress: { _ in }, sessionCreated: { _, _ in })
            applyRemote(id: image.id, attachmentID: uploaded.remoteID, url: uploaded.url)
        }
    }

    private func applyRemote(id: String, attachmentID: String, url: URL?) {
        if draft.headerImage?.id == id {
            draft.headerImage?.remoteAttachmentID = attachmentID
            draft.headerImage?.remoteURLString = url?.absoluteString
            return
        }
        for index in draft.blocks.indices where draft.blocks[index].image?.id == id {
            draft.blocks[index].image?.remoteAttachmentID = attachmentID
            draft.blocks[index].image?.remoteURLString = url?.absoluteString
        }
    }
}
