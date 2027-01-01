import CryptoKit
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
    /// Set when a publish finds the account changed under it. The draft
    /// belongs to the previous account, so this editor must never save
    /// or publish it again — Close and Save draft included. Readable so
    /// the view can disable Save draft and Publish and never show a
    /// Saved time for a save that did not happen.
    private(set) var accountChangedDuringPublish = false
    var onPublished: ((SocialPost) -> Void)?

    /// Editing an already-published article (A-N1): when set, the
    /// editor's Publish button becomes Save changes and talks to
    /// PATCH /v1/posts/:postId/article instead of POST /v1/posts.
    struct EditingContext {
        let postID: String
        var version: Int
        /// Blocks the editor cannot represent (lists, code, images and
        /// text carrying links / underline / strikethrough), kept
        /// verbatim and re-anchored to their original neighbours on
        /// save — never silently rewritten, dropped or reordered.
        var preservedBlocks: [ArticleEditDraftBuilder.PreservedBlock]
        let originalHeaderAttachmentID: String?
        let originalHadHeader: Bool
        var onUpdated: ((SocialArticle) -> Void)?
    }

    private(set) var editing: EditingContext?
    var isUpdating = false
    var updateError: String?
    /// True when the server refused a save because the article changed
    /// after this editor loaded it (expectedVersion mismatch, 409).
    var updateConflict = false
    var updatedArticle: SocialArticle?

    var isEditing: Bool { editing != nil }
    var hasPreservedBlocks: Bool { !(editing?.preservedBlocks.isEmpty ?? true) }

    init(
        draft: SocialArticleDraft? = nil,
        client: GreenfieldClient,
        capabilities: PostBackendCapabilities,
        onPublished: ((SocialPost) -> Void)? = nil,
        editing: EditingContext? = nil
    ) {
        self.draft = draft ?? SocialArticleDraft.fresh(mode: .article)
        self.client = client
        self.capabilities = capabilities
        self.onPublished = onPublished
        self.editing = editing
        loadDraftImages()
        // A draft restored with an unconfirmed attempt (the app died, or
        // the response was lost last time) says so before anyone edits
        // it, not only after the next publish.
        if self.draft.hasUnknownPublishAttempt {
            publishError = ArticlePublishIdentity.unconfirmedMessage
        }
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
            + (editing?.preservedBlocks.reduce(0) { $0 + $1.block.plainText.count } ?? 0)
    }

    var articleImageCount: Int {
        let preservedImages = (editing?.preservedBlocks ?? []).filter {
            if case .image = $0.block { return true }
            return false
        }.count
        return draft.blocks.reduce(0) { $0 + ($1.image == nil ? 0 : 1) }
            + (draft.headerImage == nil ? 0 : 1) + preservedImages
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
        let hasPreserved = !(editing?.preservedBlocks.isEmpty ?? true)
        if !hasBody && !hasPreserved { return "Add at least one paragraph to your article." }
        return nil
    }

    var isValid: Bool { validationMessage == nil }

    var publishLabel: String { mode == .longPost ? "Publish long post" : "Publish article" }

    /// Honest gate: publishing shipped in the backend (server PR 363,
    /// migration 156) and Step 0 (2026-12-25) verified it live in
    /// production, so both flags are on and this returns nil in the
    /// shipped configuration. The gate remains the one truthful place a
    /// future capability change would speak from — it must never claim
    /// the server isn't live when it is.
    var publishGateMessage: String? {
        if editing != nil {
            return capabilities.articleEdit ? nil : "Editing a published article isn't available right now. You can still save your changes as a draft on this device."
        }
        if mode == .longPost {
            return capabilities.longPostPublish ? nil : "Long posts can't be published right now. Your draft is saved on this device."
        }
        return capabilities.articlePublish ? nil : "Articles can't be published right now. Your draft is saved on this device."
    }

    // MARK: Preview

    var previewArticle: SocialArticle {
        if mode == .longPost {
            return SocialArticle(longPostText: draft.longPostText)
        }
        let blocks = previewBlocksWithIDs.map { $0.block }
        return SocialArticle(
            title: draft.title,
            subtitle: draft.subtitle.isEmpty ? nil : draft.subtitle,
            headerImage: draft.headerImage.map { previewMedia(for: $0) },
            blocks: blocks.isEmpty ? [.paragraph(spans: [SocialArticleSpan(text: "")])] : blocks
        )
    }

    /// The draft's blocks as article blocks, each paired with the id
    /// of the draft block it came from. previewArticle is this list
    /// without the ids; the edit merge (mergedBodyJSON) needs them to
    /// re-anchor preserved blocks to their original neighbours.
    private var previewBlocksWithIDs: [(id: String, block: SocialArticleBlock)] {
        draft.blocks.compactMap { block in
            let spans = SocialArticleSpan.parse(markup: block.text)
            let converted: SocialArticleBlock?
            switch block.kind {
            case "paragraph": converted = block.text.isEmpty ? nil : .paragraph(spans: spans)
            case "heading1": converted = block.text.isEmpty ? nil : .heading(level: 1, spans: spans)
            case "heading2": converted = block.text.isEmpty ? nil : .heading(level: 2, spans: spans)
            case "heading3": converted = block.text.isEmpty ? nil : .heading(level: 3, spans: spans)
            case "quote": converted = block.text.isEmpty ? nil : .quote(spans: spans)
            case "divider": converted = .divider
            case "image":
                converted = block.image.map { .image(media: previewMedia(for: $0), caption: nil) }
            default: converted = block.text.isEmpty ? nil : .paragraph(spans: spans)
            }
            return converted.map { (id: block.id, block: $0) }
        }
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

    /// Whether the draft was actually handed to the store. False while
    /// locked after an account change (nothing is written) and on an
    /// encoding failure, so the view may only confirm a save on true.
    /// Close ignores the answer on purpose: leaving without saving
    /// must keep working on a locked editor.
    @discardableResult
    func saveDraft() -> Bool {
        ArticlePublishIdentity.saveDraftUnlessLocked(
            draft, lockedAfterAccountChange: accountChangedDuringPublish
        )
    }

    /// The one post-await save a publish may make: only while the
    /// account captured at publish start is still signed in, and never
    /// by evicting an unrelated draft. A detected change also locks
    /// this editor, so a later Close or Save draft cannot resurrect
    /// the previous account's draft either.
    private func saveDraftForPublish(
        capturedAccountID: String?, currentAccountID: String?, error: Error? = nil
    ) -> ArticlePublishIdentity.DraftSaveOutcome {
        let outcome = ArticlePublishIdentity.saveDraftForPublish(
            draft, capturedAccountID: capturedAccountID,
            currentAccountID: currentAccountID, error: error
        )
        if outcome == .accountChanged { accountChangedDuringPublish = true }
        return outcome
    }

    // MARK: Publish

    func publish() async {
        guard !isPublishing, !accountChangedDuringPublish else { return }
        publishError = nil
        if let problem = validationMessage {
            publishError = problem
            return
        }
        if let gate = publishGateMessage {
            publishError = ArticleDraftStore.saveForPublish(draft)
                ? gate : "Couldn't save this draft on this device."
            return
        }
        isPublishing = true
        defer { isPublishing = false }
        // The account this publish belongs to, captured before the
        // first upload and re-checked around every step in this store
        // that could save, delete or send anything. That brackets each
        // uploader call, not the uploader's own internal retry: a
        // transient PUT failure during a switch can re-transmit the
        // previous account's image under the new account, and the
        // server is what saves that — a foreign attachment and a
        // foreign upload session are both FORBIDDEN before any bytes
        // are stored, so nothing is created under the new account,
        // and the catch below then detects the change and saves
        // nothing. An expected-account upload parameter would close
        // it in the client properly. The client only reports
        // accountChanged after a request that itself succeeded: a
        // transport error, 5xx, 409 or undecodable body during a
        // switch propagates as itself, so the error alone can never
        // be the guard. Close is not disabled while publishing, so a
        // switch mid-request is reachable, and the purge has by then
        // removed this account's drafts.
        let capturedAccountID = await client.currentAccountID()
        let actingActorID = await client.currentActingActorId()
        // Uploads first, before any publish attempt exists: a failed
        // upload published nothing, and the attempt fingerprint must
        // cover the remote attachment ids actually sent.
        do {
            try await uploadPendingImages(capturedAccountID: capturedAccountID)
        } catch {
            switch saveDraftForPublish(
                capturedAccountID: capturedAccountID,
                currentAccountID: await client.currentAccountID(), error: error
            ) {
            case .saved:
                publishError = (error as? APIError)?.userFacingMessage
                    ?? "Couldn't publish. Your draft is saved."
            case .accountChanged:
                publishError = ArticlePublishIdentity.accountChangedBeforePublishMessage
            case .failed:
                publishError = "Couldn't publish, and the draft couldn't be saved on this device."
            }
            return
        }
        // A switch between the last upload and here must stop the
        // publish itself, not just the save: the draft is the previous
        // account's, whoever is signed in now.
        let accountAfterUploads = await client.currentAccountID()
        guard ArticlePublishIdentity.accountStillCurrent(
            capturedAccountID: capturedAccountID, currentAccountID: accountAfterUploads
        ) else {
            accountChangedDuringPublish = true
            publishError = ArticlePublishIdentity.accountChangedBeforePublishMessage
            return
        }
        let payload = publishPayload()
        guard let fingerprint = ArticlePublishIdentity.fingerprint(
            body: .object(payload), accountID: capturedAccountID, actingActorID: actingActorID
        ) else {
            switch saveDraftForPublish(
                capturedAccountID: capturedAccountID, currentAccountID: accountAfterUploads
            ) {
            case .saved:
                publishError = "Couldn't prepare this publish. Your draft is saved."
            case .accountChanged:
                publishError = ArticlePublishIdentity.accountChangedBeforePublishMessage
            case .failed:
                publishError = "Couldn't prepare this publish, and the draft couldn't be saved on this device."
            }
            return
        }
        // I06: one persisted key per exact payload and identity, recorded
        // and saved BEFORE the request, so a lost response — or the app
        // dying mid-request — is recognised by the server on retry
        // instead of creating a second post. The save never evicts an
        // unrelated draft, and a publish whose key could not be
        // persisted does not go out at all.
        let attemptKey = draft.publishAttemptKey(fingerprint: fingerprint)
        switch saveDraftForPublish(
            capturedAccountID: capturedAccountID, currentAccountID: accountAfterUploads
        ) {
        case .saved:
            break
        case .accountChanged:
            publishError = ArticlePublishIdentity.accountChangedBeforePublishMessage
            return
        case .failed:
            publishError = "Couldn't save this draft before publishing, so nothing was published."
            return
        }
        var body = payload
        body["idempotencyKey"] = .string(attemptKey)
        do {
            // Company Pages section 3: article/long-post create is a post
            // create — it carries the acting identity captured above, the
            // same one the fingerprint was bound to.
            let value: JSONValue = try await client.authenticatedJSON(
                "POST", path: "/v1/posts", body: .object(body), actingActorId: actingActorID
            )
            guard let post = SocialPayloadDecoder.post(value["post"] ?? value) else {
                throw APIError.invalidResponse
            }
            // Even a confirmed success may only touch local state the
            // captured account still owns: deleting by id or handing
            // the post to the shell after a switch would reach into
            // the new account's session.
            guard ArticlePublishIdentity.accountStillCurrent(
                capturedAccountID: capturedAccountID,
                currentAccountID: await client.currentAccountID()
            ) else {
                accountChangedDuringPublish = true
                publishError = ArticlePublishIdentity.accountChangedAfterPublishMessage
                return
            }
            ArticleDraftStore.delete(id: draft.id)
            publishedPost = post
            onPublished?(post)
        } catch {
            // Re-checked, never inferred from the error: a failing
            // request during a switch throws the transport error, 5xx,
            // 409 or invalidResponse itself, and saving on any of
            // those would write the previous account's article,
            // attempts and attachment ids back after the purge.
            let currentAccountID = await client.currentAccountID()
            guard ArticlePublishIdentity.accountStillCurrent(
                capturedAccountID: capturedAccountID,
                currentAccountID: currentAccountID, error: error
            ) else {
                accountChangedDuringPublish = true
                publishError = ArticlePublishIdentity.accountChangedAfterPublishMessage
                return
            }
            let unknown = ArticlePublishIdentity.outcomeIsUnknown(error)
            draft.settlePublishAttempt(key: attemptKey, outcomeUnknown: unknown)
            switch saveDraftForPublish(
                capturedAccountID: capturedAccountID,
                currentAccountID: currentAccountID, error: error
            ) {
            case .saved:
                publishError = unknown
                    ? ArticlePublishIdentity.unconfirmedMessage
                    : (error as? APIError)?.userFacingMessage
                        ?? "Couldn't publish. Your draft is saved."
            case .accountChanged:
                publishError = ArticlePublishIdentity.accountChangedAfterPublishMessage
            case .failed:
                publishError = unknown
                    ? ArticlePublishIdentity.unconfirmedMessage
                        + " The draft couldn't be saved on this device."
                    : "Couldn't publish, and the draft couldn't be saved on this device."
            }
        }
    }

    // MARK: Edit a published article (A-N1)

    /// Saves changes to a published article via
    /// PATCH /v1/posts/:postId/article with the version this editor
    /// loaded as `expectedVersion`. New images upload first, exactly
    /// like publish. A version conflict is reported as a conflict —
    /// the user's copy is out of date and they are offered a reload —
    /// never overwritten silently and never dressed up as success.
    func updateArticle() async {
        guard var context = editing, !isUpdating, !accountChangedDuringPublish else { return }
        updateError = nil
        updateConflict = false
        if let problem = validationMessage {
            updateError = problem
            return
        }
        guard capabilities.articleEdit else {
            updateError = "Editing a published article isn't available right now."
            return
        }
        isUpdating = true
        defer { isUpdating = false }
        let capturedAccountID = await client.currentAccountID()
        do {
            try await uploadPendingImages(capturedAccountID: capturedAccountID)
        } catch {
            updateError = (error as? APIError)?.userFacingMessage
                ?? "Couldn't upload your images, so nothing was saved."
            return
        }
        guard ArticlePublishIdentity.accountStillCurrent(
            capturedAccountID: capturedAccountID,
            currentAccountID: await client.currentAccountID()
        ) else {
            accountChangedDuringPublish = true
            updateError = "The account changed while saving, so nothing was saved. Close this editor."
            return
        }
        var body: [String: JSONValue] = [
            "expectedVersion": .number(Double(context.version)),
            "title": .string(draft.title),
            "body": .array(mergedBodyJSON())
        ]
        if let header = draft.headerImage {
            // A newly uploaded or derived attachment id is sent. An
            // unchanged header whose id could not be derived is
            // omitted, which the server reads as "keep the header".
            if let remote = header.remoteAttachmentID {
                body["headerImageAttachmentId"] = .string(remote)
            }
        } else if context.originalHadHeader {
            body["headerImageAttachmentId"] = .null
        }
        do {
            let value: JSONValue = try await client.authenticatedJSON(
                "PATCH", path: "/v1/posts/\(context.postID)/article", body: .object(body)
            )
            guard let updated = SocialArticle(json: value["article"] ?? value), !updated.isSummaryOnly else {
                throw APIError.invalidResponse
            }
            context.version = updated.version ?? context.version + 1
            editing = context
            updatedArticle = updated
            context.onUpdated?(updated)
        } catch {
            if ArticlePublishIdentity.isArticleVersionConflict(error) {
                updateConflict = true
                updateError = "This article has changed since you opened it, so your copy is out of date. Reload the latest version to see what's live — nothing you typed has been saved to the server, and reloading will replace what's in this editor."
            } else {
                updateError = (error as? APIError)?.userFacingMessage
                    ?? "Couldn't save your changes. Try again."
            }
        }
    }

    /// Replaces the editor's contents with the server's current
    /// version of the article (the conflict path's reload offer).
    func reloadLatestArticle() async {
        guard let context = editing, !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        do {
            let value: JSONValue = try await client.authenticatedJSON(
                "GET", path: "/v1/posts/\(context.postID)/article"
            )
            guard let full = SocialArticle(json: value["article"] ?? value),
                  !full.isSummaryOnly, let version = full.version else {
                throw APIError.invalidResponse
            }
            let conversion = ArticleEditDraftBuilder.convert(article: full, audience: draft.audience)
            var newDraft = conversion.draft
            newDraft.id = draft.id
            draft = newDraft
            loadDraftImages()
            editing = EditingContext(
                postID: context.postID, version: version,
                preservedBlocks: conversion.preservedBlocks,
                originalHeaderAttachmentID: full.headerImageAttachmentId,
                originalHadHeader: full.headerImage != nil,
                onUpdated: context.onUpdated
            )
            updateConflict = false
            updateError = nil
            updatedArticle = full
        } catch {
            updateError = (error as? APIError)?.userFacingMessage
                ?? "Couldn't reload the latest version. Your edits are still here."
        }
    }

    /// The full body for a PATCH: the editor's blocks in order, with
    /// preserved blocks re-inserted next to the editable neighbours
    /// they originally followed (see ArticleBodyMerger).
    private func mergedBodyJSON() -> [JSONValue] {
        ArticleBodyMerger.mergedBodyJSON(
            edited: previewBlocksWithIDs,
            preserved: editing?.preservedBlocks ?? []
        )
    }

    /// The wire body without the idempotency key: exactly what the
    /// attempt fingerprint is taken over.
    private func publishPayload() -> [String: JSONValue] {
        // Through the picker the person is looking at, never the raw
        // stored string: unknown sends private, not itself and not public.
        // The fingerprint is taken over this same payload, so the persisted
        // publish key is bound to the audience actually sent.
        let audienceValue = audience.greenfieldValue
        if mode == .longPost {
            // The server accepts only kind "long" (10,000-char cap).
            return [
                "text": .string(draft.longPostText),
                "kind": .string("long"),
                "audience": .string(audienceValue)
            ]
        }
        // Article create: NO kind (the server derives "article" from the
        // payload) and the post text must be empty — the article body is
        // the content.
        return [
            "text": .string(""),
            "audience": .string(audienceValue),
            "article": previewArticle.jsonValue()
        ]
    }

    /// Uploads header + inline images that have no remote attachment yet, via
    /// the shared uploader (same session flow as the composer).
    private func uploadPendingImages(capturedAccountID: String?) async throws {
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
            // Before each upload, not just the first: a switch between
            // images would otherwise upload the previous account's
            // image under whoever is signed in now.
            guard ArticlePublishIdentity.accountStillCurrent(
                capturedAccountID: capturedAccountID,
                currentAccountID: await client.currentAccountID()
            ) else { throw APIError.accountChanged }
            let uploaded = try await uploader.upload(prepared, progress: { _ in }, sessionCreated: { _, _ in })
            guard ArticlePublishIdentity.accountStillCurrent(
                capturedAccountID: capturedAccountID,
                currentAccountID: await client.currentAccountID()
            ) else { throw APIError.accountChanged }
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

// MARK: - Publish identity (I06)

/// Fingerprinting and outcome classification for article / long-post
/// publish attempts. Pure functions so the rules are testable without a
/// client; ArticlePublishAttempt in SocialArticle carries the reasoning.
enum ArticlePublishIdentity {
    static let unconfirmedMessage =
        "Couldn't confirm this publish — it may already be live. Publishing the same version again won't duplicate it; publishing a changed version may leave the earlier one live too."

    static let accountChangedBeforePublishMessage =
        "The account changed while publishing, so nothing was published and this draft has not been saved here. Close this editor."
    static let accountChangedAfterPublishMessage =
        "The account changed while publishing, so this may already be live under the previous account. It has not been saved here. Close this editor."

    enum DraftSaveOutcome: Equatable { case saved, accountChanged, failed }

    /// Whether the account a publish was captured for is still the
    /// signed-in one. An accountChanged error always answers no, even
    /// if the same account has signed back in; any other error says
    /// nothing either way, because the client only converts an epoch
    /// change to accountChanged after a request that itself succeeded
    /// — a failing request during a switch throws its own error. The
    /// captured and current ids are therefore the guard, and signing
    /// out (current nil) fails it like any switch. A nil captured id
    /// fails it too: a publish whose capture lands after session
    /// invalidation belongs to no account, so it may save nothing
    /// while signed out rather than matching nil against nil.
    static func accountStillCurrent(
        capturedAccountID: String?, currentAccountID: String?, error: Error? = nil
    ) -> Bool {
        if (error as? APIError) == .accountChanged { return false }
        guard let capturedAccountID else { return false }
        return capturedAccountID == currentAccountID
    }

    /// The editor's ordinary save, as one testable seam: a locked
    /// editor writes nothing and says so, so no caller can confirm a
    /// save that never happened. True is the store's answer — encoded
    /// and handed to UserDefaults, not a read-back or proof on disk.
    static func saveDraftUnlessLocked(
        _ draft: SocialArticleDraft, lockedAfterAccountChange: Bool,
        defaults: UserDefaults = .standard
    ) -> Bool {
        guard !lockedAfterAccountChange else { return false }
        return ArticleDraftStore.save(draft, defaults: defaults)
    }

    /// The publish paths' only draft save, as one testable seam: it
    /// writes nothing at all unless the captured account is still
    /// current, and the store's publish save never evicts an unrelated
    /// draft to make room.
    static func saveDraftForPublish(
        _ draft: SocialArticleDraft,
        capturedAccountID: String?, currentAccountID: String?,
        error: Error? = nil, defaults: UserDefaults = .standard
    ) -> DraftSaveOutcome {
        guard accountStillCurrent(
            capturedAccountID: capturedAccountID,
            currentAccountID: currentAccountID, error: error
        ) else { return .accountChanged }
        return ArticleDraftStore.saveForPublish(draft, defaults: defaults) ? .saved : .failed
    }

    /// SHA-256 of the canonical (sorted-key) wire body plus the identity
    /// scope it is sent from. The server dedupes per author actor, so the
    /// same words from the primary identity and from a page are different
    /// attempts, and a draft that somehow outlives an account switch can
    /// never reuse the previous account's key. Nil only if the body cannot
    /// be serialised, in which case the caller must not publish at all:
    /// sending without a stable identity is the bug this exists to fix.
    static func fingerprint(body: JSONValue, accountID: String?, actingActorID: String?) -> String? {
        let scoped = JSONValue.object([
            "account": accountID.map { JSONValue.string($0) } ?? .null,
            "actingIdentity": actingActorID.map { JSONValue.string($0) } ?? .null,
            "body": body
        ])
        guard JSONSerialization.isValidJSONObject(scoped.foundation),
              let data = try? JSONSerialization.data(
                  withJSONObject: scoped.foundation, options: [.sortedKeys]
              ) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Whether a failed publish may still have created the post.
    ///
    /// Unknown: anything that is not an APIError (a URLError timeout or
    /// lost connection, cancellation), an undecodable or unexpected
    /// response, accountChanged (thrown by the client after the request
    /// itself succeeded), 5xx (a proxy 502 or a 500 after the insert can
    /// mean the row exists), 408, and 409. A 409 is not only the
    /// idempotency key already bound to a post: an article attachment
    /// that is not ready, or already bound to another post, is the same
    /// CONFLICT inside the transaction, and the client receives only
    /// the status and code, so the causes cannot be told apart. Unknown
    /// is the safe classification for all of them — with the honest
    /// consequence that a changed version carrying images, after an
    /// unconfirmed publish that did commit, can 409 on every retry
    /// (its attachments belong to the live post) rather than publish
    /// the change.
    /// Confirmed not published: local pre-flight (unconfigured,
    /// unauthenticated, secure storage, step-up) and the remaining 4xx
    /// refusals, which the server answered without acting.
    /// Whether an error is the article version conflict: the server's
    /// CONFLICT domain error (409) from PATCH /v1/posts/:id/article
    /// when `expectedVersion` no longer matches the article row.
    static func isArticleVersionConflict(_ error: Error) -> Bool {
        guard let api = error as? APIError else { return false }
        switch api {
        case .rejected(let status, let code),
             .dependencyRejected(let status, let code, _),
             .reasonRejected(let status, let code, _):
            return status == 409 || code == "CONFLICT"
        default:
            return false
        }
    }

    static func outcomeIsUnknown(_ error: Error) -> Bool {
        guard let api = error as? APIError else { return true }
        switch api {
        case .invalidResponse, .routeNotFound, .accountChanged:
            return true
        case .rejected(let status, _), .dependencyRejected(let status, _, _),
             .reasonRejected(let status, _, _):
            return status >= 500 || status == 408 || status == 409
        case .unconfigured, .unauthenticated, .secureStorage, .stepUpRequired:
            return false
        }
    }
}

// MARK: - Preserved-block merge (A-N1)

/// Reassembles the full article body for a PATCH: the editor's blocks
/// in their edited order, with each preserved block placed immediately
/// after the nearest editable block that preceded it in the original
/// article and still exists. Pure and static so the rule is testable
/// without a client (the same pattern as ArticlePublishIdentity).
///
/// The old merge re-inserted preserved blocks at their original
/// ABSOLUTE index in the edited list, so deleting or adding a
/// paragraph above a preserved block silently moved it — an untouched
/// list, code or image block could end up after a paragraph it used
/// to precede. Anchoring to neighbours instead: with no edits the
/// merge reproduces the original order exactly, and deleting an
/// anchor block drops the preserved block back to the nearest
/// surviving predecessor (or the head of the article), never past a
/// block it originally followed.
enum ArticleBodyMerger {
    static func mergedBodyJSON(
        edited: [(id: String, block: SocialArticleBlock)],
        preserved: [ArticleEditDraftBuilder.PreservedBlock]
    ) -> [JSONValue] {
        guard !preserved.isEmpty else { return edited.map { $0.block.jsonValue() } }
        var indexByID: [String: Int] = [:]
        for (index, entry) in edited.enumerated() { indexByID[entry.id] = index }
        // Preserved blocks grouped by the edited index they follow
        // (-1 = before the first edited block), original order kept
        // within each group.
        var groups: [Int: [SocialArticleBlock]] = [:]
        for entry in preserved {
            var anchor = -1
            for id in entry.precedingEditableIDs.reversed() {
                if let index = indexByID[id] { anchor = index; break }
            }
            groups[anchor, default: []].append(entry.block)
        }
        var result: [JSONValue] = []
        for block in groups[-1] ?? [] { result.append(block.jsonValue()) }
        for (index, entry) in edited.enumerated() {
            result.append(entry.block.jsonValue())
            for block in groups[index] ?? [] { result.append(block.jsonValue()) }
        }
        return result
    }
}

// MARK: - Published article -> editor draft (A-N1)

/// Converts a published article (from GET /v1/posts/:postId/article)
/// into an editor draft plus the blocks the editor cannot represent.
/// Representable blocks (paragraph / heading / quote whose spans all
/// survive the editor's markup round-trip, dividers) become editable
/// draft blocks. Everything else — lists, code, images, and text the
/// markup would rewrite — is preserved verbatim and re-anchored to
/// its original editable neighbours on save, so opening an article
/// in the editor can never silently rewrite, drop or reorder a part
/// of it. The editor says so when an article has preserved parts.
enum ArticleEditDraftBuilder {
    /// A block the editor cannot represent, kept verbatim. Its place
    /// in the article is recorded as the editable blocks that preceded
    /// it — NOT an absolute index — so an edit that adds or deletes a
    /// paragraph above it cannot move it relative to its neighbours
    /// (see ArticleBodyMerger).
    struct PreservedBlock {
        var block: SocialArticleBlock
        /// Ids of the editable draft blocks that preceded this block
        /// in the original article, in original order (nearest last).
        /// Empty when the block preceded every editable block.
        var precedingEditableIDs: [String]
    }

    struct Conversion {
        var draft: SocialArticleDraft
        var preservedBlocks: [PreservedBlock]
    }

    static func convert(article: SocialArticle, audience: String) -> Conversion {
        var draftBlocks: [SocialArticleDraft.ArticleDraftBlock] = []
        var preserved: [PreservedBlock] = []
        var editableIDs: [String] = []
        func appendEditable(kind: String, text: String) {
            let draftBlock = SocialArticleDraft.ArticleDraftBlock(
                id: UUID().uuidString, kind: kind, text: text, image: nil)
            draftBlocks.append(draftBlock)
            editableIDs.append(draftBlock.id)
        }
        for block in article.blocks {
            switch block {
            case .paragraph(let spans) where spans.isEditorRepresentable:
                appendEditable(kind: "paragraph", text: spans.editorMarkup)
            case .heading(let level, let spans) where spans.isEditorRepresentable:
                appendEditable(kind: "heading\(level)", text: spans.editorMarkup)
            case .quote(let spans) where spans.isEditorRepresentable:
                appendEditable(kind: "quote", text: spans.editorMarkup)
            case .divider:
                appendEditable(kind: "divider", text: "")
            default:
                preserved.append(PreservedBlock(block: block, precedingEditableIDs: editableIDs))
            }
        }
        if draftBlocks.isEmpty && preserved.isEmpty {
            draftBlocks.append(SocialArticleDraft.ArticleDraftBlock(
                id: UUID().uuidString, kind: "paragraph", text: "", image: nil))
        }
        let header: SocialArticleDraft.ArticleDraftImage? = article.headerImage.map { media in
            SocialArticleDraft.ArticleDraftImage(
                id: article.headerImageAttachmentId ?? media.id,
                fileName: nil,
                altText: media.altText ?? "",
                remoteAttachmentID: article.headerImageAttachmentId,
                remoteURLString: media.url?.absoluteString,
                mimeType: nil
            )
        }
        let draft = SocialArticleDraft(
            id: UUID().uuidString, mode: .article, longPostText: "",
            title: article.title, subtitle: "", headerImage: header,
            blocks: draftBlocks, audience: audience, updatedAt: Date()
        )
        return Conversion(draft: draft, preservedBlocks: preserved)
    }
}
