import SwiftUI
import UIKit
import XCTest
@testable import Modula

final class CreationRouteTests: XCTestCase {
    func testComposeRoutesRoundTrip() {
        for route in ComposeRoute.allCases {
            let appRoute = AppRoute.compose(route)
            let path = RouteSerializer.serialize(appRoute)
            XCTAssertEqual(RouteParser.parse(path), appRoute, path)
        }
        XCTAssertEqual(RouteParser.parse("/stories/create"), .stories(.create))
        XCTAssertEqual(RouteParser.parse("/reels"), .reels(.feed))
    }

    func testComposeChromeHidesShell() {
        let policy = ShellChromePolicy.policy(for: .compose(.post), isTabRoot: false)
        XCTAssertFalse(policy.bottomBarVisible)
        XCTAssertFalse(policy.shellAccessoryVisible)
        XCTAssertFalse(policy.contextRailVisible)
        XCTAssertFalse(policy.showsBack)
        XCTAssertEqual(policy.topBarStyle, .hidden)
    }
}

final class CreationCapabilityTests: XCTestCase {
    func testProductionGates() {
        let caps = CreationCapabilities.production
        XCTAssertTrue(caps.textPost)
        XCTAssertTrue(caps.canPublish(.post))
        XCTAssertTrue(caps.canPublish(.photo))
        XCTAssertTrue(caps.canPublish(.carousel))
        XCTAssertTrue(caps.canPublish(.video))
        XCTAssertFalse(caps.canPublish(.link))
        // P6: post polls are live in Greenfield (migration 137), so poll posts publish.
        XCTAssertTrue(caps.canPublish(.poll))
        XCTAssertTrue(caps.canPublish(.audio))
        XCTAssertFalse(caps.canPublish(.movie))
        XCTAssertFalse(caps.canPublish(.story))
        XCTAssertFalse(caps.canPublish(.reel))
        XCTAssertNil(caps.characterLimit)
        XCTAssertTrue(caps.toolVisible(.photo, kind: .post, developerMode: false))
        XCTAssertTrue(caps.toolVisible(.photo, kind: .post, developerMode: true))
    }

    func testCreateActionsHideUnavailableKinds() {
        let caps = CommandCapabilitySnapshot(signedIn: true, photoCompose: false, pollCompose: false, storyCreate: false)
        let actions = CreateActionRegistry.actions(capabilities: caps)
        XCTAssertTrue(actions.contains { $0.id == "post" })
        XCTAssertFalse(actions.contains { $0.id == "photo" && $0.availability == .available })
        XCTAssertFalse(actions.contains { $0.id == "poll" && $0.availability == .available })
    }
}

final class CreationDraftTests: XCTestCase {
    @MainActor
    func testAutosaveRestoreDiscardAndAccountIsolation() async throws {
        let storeA = DraftStore(
            fileStore: PrivateFileStore(domain: .drafts),
            mediaStore: DraftMediaStore(),
            autosaveMilliseconds: 5
        )
        storeA.setAccountID("acct-a")
        storeA.discardPost(id: "n4f-a")
        let draft = CreationDraft.fresh(kind: .post, accountID: "acct-a", audience: .followers)
        var writable = draft
        writable.id = "n4f-a"
        writable.text = "Native creation studio"
        storeA.upsertCreation(writable, debounce: false)
        XCTAssertEqual(storeA.creationDraft(id: "n4f-a")?.text, "Native creation studio")
        XCTAssertEqual(storeA.creationDraft(id: "n4f-a")?.audience, .followers)

        storeA.setAccountID("acct-b")
        XCTAssertNil(storeA.creationDraft(id: "n4f-a"))

        storeA.setAccountID("acct-a")
        XCTAssertEqual(storeA.creationDraft(id: "n4f-a")?.preview.contains("Native"), true)

        storeA.discardPost(id: "n4f-a")
        XCTAssertNil(storeA.creationDraft(id: "n4f-a"))
    }

    @MainActor
    func testMultipleDraftsAndPublishCleanup() {
        let store = DraftStore(autosaveMilliseconds: 1)
        store.setAccountID("acct-multi")
        var one = CreationDraft.fresh(kind: .post, accountID: "acct-multi", audience: .everyone)
        one.id = "draft-one"
        one.text = "First"
        var two = CreationDraft.fresh(kind: .post, accountID: "acct-multi", audience: .everyone)
        two.id = "draft-two"
        two.text = "Second"
        store.upsertCreation(one, debounce: false)
        store.upsertCreation(two, debounce: false)
        XCTAssertEqual(store.countsByKind[.post], 2)
        store.markPublished(id: "draft-one")
        XCTAssertNil(store.creationDraft(id: "draft-one"))
        XCTAssertEqual(store.creationDraft(id: "draft-two")?.text, "Second")
        store.discardPost(id: "draft-two")
    }

    @MainActor
    func testPublishFailureRetainsDraft() async {
        let drafts = DraftStore(autosaveMilliseconds: 1)
        drafts.setAccountID("acct-fail")
        var draft = CreationDraft.fresh(kind: .post, accountID: "acct-fail", audience: .everyone)
        draft.id = "fail-draft"
        draft.text = "Keep me"
        drafts.upsertCreation(draft, debounce: false)
        let store = CreationStudioStore(
            kind: .post,
            accountID: "acct-fail",
            originPath: "/home/following",
            drafts: drafts,
            mediaStore: DraftMediaStore(),
            publisher: MockPublishingRepository(behavior: .failure),
            uploader: DisabledMediaUploader(),
            capabilities: .production
        )
        store.draft = draft
        let published = await store.publish()
        XCTAssertNil(published)
        // Slice C: a 5xx is retryable, so the post queues offline with
        // its exact words instead of only keeping the draft.
        XCTAssertEqual(store.publishError, CreationStudioStore.publishQueuedMessage)
        XCTAssertEqual(drafts.queuedItem(for: "fail-draft")?.snapshot.text, "Keep me")
        XCTAssertEqual(drafts.creationDraft(id: "fail-draft")?.text, "Keep me")
        drafts.discardPost(id: "fail-draft")
    }

    @MainActor
    func testGenericServerPublishFailureUsesDraftSafeCopy() async {
        let result = await publishFailure(status: 500, code: "SERVER_ERROR", draftID: "fail-500")
        XCTAssertNil(result.published)
        XCTAssertEqual(result.message, CreationStudioStore.publishQueuedMessage)
        XCTAssertEqual(result.keptText, "Keep me")
    }

    @MainActor
    func testValidationPublishFailureKeepsSpecificMessage() async {
        let result = await publishFailure(status: 500, code: "VALIDATION_FAILED", draftID: "fail-validation")
        XCTAssertNil(result.published)
        XCTAssertEqual(result.message, "Check the details you entered and try again.")
        XCTAssertEqual(result.keptText, "Keep me")
    }

    @MainActor
    private func publishFailure(status: Int, code: String, draftID: String) async -> (published: SocialPost?, message: String?, keptText: String?) {
        let accountID = "acct-\(draftID)"
        let drafts = DraftStore(autosaveMilliseconds: 1)
        drafts.setAccountID(accountID)
        var draft = CreationDraft.fresh(kind: .post, accountID: accountID, audience: .everyone)
        draft.id = draftID
        draft.text = "Keep me"
        drafts.upsertCreation(draft, debounce: false)
        let store = CreationStudioStore(
            kind: .post,
            accountID: accountID,
            originPath: "/home/following",
            drafts: drafts,
            mediaStore: DraftMediaStore(),
            publisher: MockPublishingRepository(behavior: .rejected(status, code)),
            uploader: DisabledMediaUploader(),
            capabilities: .production
        )
        store.draft = draft
        let published = await store.publish()
        let keptText = drafts.creationDraft(id: draftID)?.text
        drafts.discardPost(id: draftID)
        return (published, store.publishError, keptText)
    }

    func testShareExtensionFactory() {
        let draft = CreationDraft.fromShare(
            text: "Hello",
            url: URL(string: "https://modula.digital"),
            imageIDs: [],
            accountID: "acct"
        )
        XCTAssertEqual(draft.kind, .link)
        XCTAssertEqual(draft.link?.urlString, "https://modula.digital")
        XCTAssertEqual(draft.text, "Hello")
    }
}

final class CreationValidationTests: XCTestCase {
    func testEmptyAndCapabilityOff() {
        let caps = CreationCapabilities.production
        var draft = CreationDraft.fresh(kind: .post, accountID: "acct", audience: .everyone)
        XCTAssertEqual(CreationValidator.problem(for: draft, capabilities: caps), .empty)
        draft.text = "Hello"
        XCTAssertNil(CreationValidator.problem(for: draft, capabilities: caps))
        draft.kind = .video
        XCTAssertNil(CreationValidator.problem(for: draft, capabilities: caps))
        draft.kind = .poll
        draft.poll = PollDraft.blank()
        // P6: poll posts publish now, so a blank poll fails on its missing question;
        // the unavailable case only fires when the capability itself is off.
        XCTAssertEqual(CreationValidator.problem(for: draft, capabilities: caps), .pollMissingQuestion)
        var noPollCaps = caps
        noPollCaps.pollPost = false
        XCTAssertEqual(CreationValidator.problem(for: draft, capabilities: noPollCaps), .kindUnavailable(.poll))
    }

    func testPayloadEncoderKeys() {
        var draft = CreationDraft.fresh(kind: .post, accountID: "acct", audience: .followers)
        draft.text = "  Hello world  "
        draft.idempotencyKey = "idem-1"
        let body = CreationPayloadEncoder.textPostBody(from: draft)
        XCTAssertEqual(CreationPayloadEncoder.keys(in: body), ["audience", "idempotencyKey", "kind", "replyPermission", "text"])
        XCTAssertEqual(body["kind"]?.string, "text")
        XCTAssertEqual(body["audience"]?.string, "followers")
        XCTAssertEqual(body["text"]?.string, "Hello world")
        XCTAssertNil(body["media"])
        XCTAssertNil(body["poll"])
        XCTAssertNil(body["mentions"])
    }

    func testRichPostPayloadPreservesReadyAttachmentOrder() {
        var draft = CreationDraft.fresh(kind: .post, accountID: "acct", audience: .everyone)
        draft.text = "Mixed content"
        draft.media = [
            CreationMedia(
                id: "local-pdf", kind: .pdf, filename: "pdf.bin", altText: "Architecture",
                pixelWidth: nil, pixelHeight: nil, byteCount: 40, duration: nil, sensitive: false,
                mimeType: "application/pdf", originalFilename: "Architecture.pdf",
                remoteAttachmentID: "att-pdf", uploadState: .ready, pageCount: 2
            ),
            CreationMedia(
                id: "local-image", kind: .image, filename: "image.bin", altText: "",
                pixelWidth: 100, pixelHeight: 80, byteCount: 30, duration: nil, sensitive: false,
                mimeType: "image/png", originalFilename: "Photo.png",
                remoteAttachmentID: "att-image", uploadState: .ready
            ),
        ]

        let content = CreationPayloadEncoder.postBody(from: draft)["content"]?.array
        XCTAssertEqual(content?.map { $0["attachmentId"]?.string }, ["att-pdf", "att-image"])
        XCTAssertEqual(content?.map { $0["type"]?.string }, ["pdf", "image"])
        XCTAssertEqual(content?.first?["caption"]?.string, "Architecture")
    }

    /// Prod 09:14: two images uploaded (ready, never attached) then `POST /v1/posts` → 400.
    /// The server's `normalizeContentInput` rejects any non-string `caption`, including null.
    func testPhotoWithoutAltTextOmitsCaptionInsteadOfSendingNull() {
        var draft = CreationDraft.fresh(kind: .photo, accountID: "acct", audience: .everyone)
        draft.media = ["", "   "].enumerated().map { index, alt in
            CreationMedia(
                id: "local-\(index)", kind: .image, filename: "image.bin", altText: alt,
                pixelWidth: 100, pixelHeight: 80, byteCount: 30, duration: nil, sensitive: false,
                mimeType: "image/png", originalFilename: "Photo.png",
                remoteAttachmentID: "51dd3245-6754-4926-ada4-b36a8a39e78\(index)", uploadState: .ready
            )
        }
        let content = CreationPayloadEncoder.postBody(from: draft)["content"]?.array ?? []
        XCTAssertEqual(content.count, 2)
        for item in content {
            guard case .object(let fields) = item else { return XCTFail("content item must be an object") }
            XCTAssertNil(fields["caption"], "caption must be omitted, never null")
            XCTAssertEqual(Set(fields.keys), ["type", "attachmentId"])
        }
    }

    func testMentionsAndTopicsAreExtractedNotInvented() {
        let text = "Hello @sophia and #native from Modula"
        XCTAssertEqual(CreationEntityParser.mentions(in: text).map(\.handle), ["sophia"])
        XCTAssertEqual(CreationEntityParser.topics(in: text), ["native"])
        XCTAssertEqual(CreationEntityParser.firstURL(in: "See https://modula.digital/docs")?.host, "modula.digital")
    }
}

final class CreationMediaTests: XCTestCase {
    func testNativeAttachmentPolicyMirrorsSupportedFamiliesAndLimits() {
        XCTAssertTrue(CreationAttachmentPolicy.accepts(mimeType: "image/jpeg", byteCount: 1_024))
        XCTAssertTrue(CreationAttachmentPolicy.accepts(mimeType: "application/pdf", byteCount: 50 * 1_024 * 1_024))
        XCTAssertFalse(CreationAttachmentPolicy.accepts(mimeType: "application/x-executable", byteCount: 100))
        XCTAssertFalse(CreationAttachmentPolicy.accepts(mimeType: "video/mp4", byteCount: 101 * 1_024 * 1_024))
    }

    func testJPEGPreparationStripsToJPEG() async throws {
        let png = tinyPNG()
        let prepared = try await MediaPreparation.jpegStrippingMetadata(png, maxPixel: 32, quality: 0.8)
        XCTAssertFalse(prepared.data.isEmpty)
        XCTAssertEqual(prepared.mimeType, "image/jpeg")
        XCTAssertGreaterThan(prepared.width, 0)
    }

    func testDraftMediaCleanupAndCacheClearIsolation() throws {
        let mediaStore = DraftMediaStore()
        let jpeg = try MediaPreparation.jpegStrippingMetadataSync(tinyPNG(), maxPixel: 16, quality: 0.7)
        let media = try mediaStore.importJPEG(jpeg.data, accountID: "acct-media", id: "media-1", width: jpeg.width, height: jpeg.height)
        XCTAssertNotNil(try mediaStore.read(media))
        XCTAssertGreaterThan(mediaStore.byteCount(accountID: "acct-media"), 0)
        StorageUsageSnapshot.clearCache()
        XCTAssertNotNil(try mediaStore.read(media), "Clear cache must not delete draft media")
        mediaStore.cleanupOrphans(referenced: [], accountID: "acct-media")
        XCTAssertNil(try mediaStore.read(media))
    }

    func testUploadMockProgressSuccessFailureCancel() async throws {
        let prepared = PreparedMedia(
            id: "m1",
            kind: .image,
            data: Data([0xFF, 0xD8]),
            mimeType: "image/jpeg",
            filename: "m1.jpg",
            altText: "A photo"
        )
        final class ProgressBox: @unchecked Sendable {
            private let lock = NSLock()
            private var values: [Double] = []
            func append(_ value: Double) {
                lock.lock()
                values.append(value)
                lock.unlock()
            }
            var isEmpty: Bool {
                lock.lock()
                defer { lock.unlock() }
                return values.isEmpty
            }
        }
        let fractions = ProgressBox()
        let success = try await MockMediaUploader(behavior: .success).upload(prepared, progress: { fractions.append($0) }, sessionCreated: { _, _ in })
        XCTAssertEqual(success.remoteID, "remote-m1")
        XCTAssertFalse(fractions.isEmpty)
        do {
            _ = try await MockMediaUploader(behavior: .failure).upload(prepared, progress: { _ in }, sessionCreated: { _, _ in })
            XCTFail("expected failure")
        } catch MediaUploadError.failed {}
        do {
            _ = try await MockMediaUploader(behavior: .cancel).upload(prepared, progress: { _ in }, sessionCreated: { _, _ in })
            XCTFail("expected cancel")
        } catch MediaUploadError.cancelled {}
        do {
            _ = try await DisabledMediaUploader().upload(prepared, progress: { _ in }, sessionCreated: { _, _ in })
            XCTFail("disabled uploader must not succeed")
        } catch MediaUploadError.unavailable {}
    }

    private func tinyPNG() -> Data {
        let png: [UInt8] = [
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
            0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE,
            0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54,
            0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00, 0x00,
            0x00, 0x02, 0x00, 0x01, 0xE2, 0x21, 0xBC, 0x33,
            0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44,
            0xAE, 0x42, 0x60, 0x82
        ]
        return Data(png)
    }
}

final class CreationPublishingTests: XCTestCase {
    @MainActor
    func testSuccessfulPublishIngestsCanonicalPost() async throws {
        let post = SocialPost(
            id: "pub-1",
            author: SocialAuthor(id: "acct", handle: "andrei", displayName: "Andrei", avatarURL: nil),
            createdAt: Date(),
            editedAt: nil,
            feed: "following",
            text: "Hello",
            kind: .text,
            visibility: .public,
            audience: "public",
            media: [],
            link: nil,
            module: nil,
            glowColour: nil,
            engagement: PostEngagement(
                liked: false, saved: false, reposted: false, viewerReaction: nil,
                likeCount: 0, replyCount: 0, repostCount: 0, quoteCount: 0, reactionCount: 0
            )
        )
        let drafts = DraftStore(autosaveMilliseconds: 1)
        drafts.setAccountID("acct")
        var draft = CreationDraft.fresh(kind: .post, accountID: "acct", audience: .everyone)
        draft.id = "to-publish"
        draft.text = "Hello"
        drafts.upsertCreation(draft, debounce: false)
        let store = CreationStudioStore(
            kind: .post,
            accountID: "acct",
            originPath: "/home/following",
            drafts: drafts,
            mediaStore: DraftMediaStore(),
            publisher: MockPublishingRepository(behavior: .success(post)),
            uploader: DisabledMediaUploader(),
            capabilities: .production
        )
        store.draft = draft
        let result = await store.publish()
        XCTAssertEqual(result?.id, "pub-1")
        XCTAssertNil(drafts.creationDraft(id: "to-publish"))
    }

    func testAudienceValuesAreGreenfieldOnly() {
        XCTAssertEqual(AudienceSelection.allCases.map(\.greenfieldValue), ["public", "followers", "private"])
        XCTAssertEqual(AudienceSelection(greenfield: "followers"), .followers)
        XCTAssertEqual(AudienceSelection(greenfield: "mystery"), .onlyMe, "unknown fails closed, never Everyone")
    }

    @MainActor
    func testFailedUploadKeepsServerIdentityForReconciledRetry() async throws {
        let mediaStore = DraftMediaStore()
        let media = try mediaStore.importData(
            Data([0x89, 0x50, 0x4E, 0x47]), accountID: "acct-retry", kind: .image,
            mimeType: "image/png", originalFilename: "retry.png", width: 1, height: 1
        )
        var draft = CreationDraft.fresh(kind: .post, accountID: "acct-retry", audience: .everyone)
        draft.media = [media]
        let drafts = DraftStore(autosaveMilliseconds: 1)
        drafts.setAccountID("acct-retry")
        let post = SocialPost(
            id: "retry-post", author: SocialAuthor(id: "acct-retry", handle: "retry", displayName: "Retry", avatarURL: nil),
            createdAt: Date(), editedAt: nil, feed: "following", text: "", kind: .media,
            visibility: .public, audience: "public", media: [], link: nil, module: nil, glowColour: nil,
            engagement: .init(liked: false, saved: false, reposted: false, viewerReaction: nil,
                              likeCount: 0, replyCount: 0, repostCount: 0, quoteCount: 0, reactionCount: 0)
        )
        let failed = CreationStudioStore(
            kind: .post, accountID: "acct-retry", originPath: nil, drafts: drafts, mediaStore: mediaStore,
            publisher: MockPublishingRepository(behavior: .success(post)),
            uploader: MockMediaUploader(behavior: .failure), capabilities: .production
        )
        failed.draft = draft
        let failedResult = await failed.publish()
        XCTAssertNil(failedResult)
        XCTAssertEqual(failed.draft.media[0].uploadState, DraftAttachmentState.failed)
        XCTAssertEqual(failed.draft.media[0].uploadSessionID, "upload-\(media.id)")
        XCTAssertEqual(failed.draft.media[0].pendingAttachmentID, "pending-\(media.id)")

        let retry = CreationStudioStore(
            kind: .post, accountID: "acct-retry", originPath: nil, drafts: drafts, mediaStore: mediaStore,
            publisher: MockPublishingRepository(behavior: .success(post)),
            uploader: MockMediaUploader(behavior: .success), capabilities: .production
        )
        retry.draft = failed.draft
        let retriedResult = await retry.publish()
        XCTAssertEqual(retriedResult?.id, "retry-post")
        XCTAssertEqual(retry.draft.media[0].remoteAttachmentID, "remote-\(media.id)")
    }
}

final class CreationAccessibilityModelTests: XCTestCase {
    func testPublishHintsAndPollMinimum() {
        var draft = CreationDraft.fresh(kind: .post, accountID: "acct", audience: .everyone)
        XCTAssertEqual(CreationValidator.problem(for: draft, capabilities: .production)?.accessibilityHint, "Write something to publish.")
        draft.text = "Hi"
        draft.kind = .link
        XCTAssertTrue(CreationValidator.problem(for: draft, capabilities: .production)?.accessibilityHint.contains("available") == true)
        XCTAssertEqual(PollDraft.minimumOptions, 2)
    }

    func testAppIntentStillOpensComposerOnly() {
        XCTAssertEqual(ModulaAppIntentBridge.route(for: "create.post", parameter: nil), .compose(.post))
    }
}


/// I03: paste can trigger Send. Send must be the Return event, never a
/// text value ending in a newline. The deleted text observer has no unit
/// seam (its absence is the fix, read in ModulaComposer); these cover the
/// policy and the real editor delegate that replaced it.
final class ComposerReturnToSendTests: XCTestCase {
    private func policy(
        _ replacement: String,
        returnSends: Bool = true,
        pasting: Bool = false,
        marked: Bool = false,
        hardwareNewline: Bool = false
    ) -> Bool {
        ModulaComposerReturnPolicy.shouldSend(
            replacement: replacement,
            returnSends: returnSends,
            isPasting: pasting,
            hasMarkedText: marked,
            isHardwareNewline: hardwareNewline
        )
    }

    func testOnlyExplicitReturnSends() {
        XCTAssertTrue(policy("\n"))
        // A multi-line paste ending in a newline, the reported bug.
        XCTAssertFalse(policy("first\nsecond\n", pasting: true))
        // The same text arriving any other way is still not one Return.
        XCTAssertFalse(policy("first\nsecond\n"))
        XCTAssertFalse(policy("restored draft\n"))
        // A pasted single newline is a paste, not a Return press.
        XCTAssertFalse(policy("\n", pasting: true))
        // IME: Return commits the composition, it does not send.
        XCTAssertFalse(policy("\n", marked: true))
        // Hardware Shift/Option-Return means new line.
        XCTAssertFalse(policy("\n", hardwareNewline: true))
        // Opt-in off: Return is a newline, as before.
        XCTAssertFalse(policy("\n", returnSends: false))
        XCTAssertFalse(policy("a"))
        XCTAssertFalse(policy(""))
        XCTAssertFalse(policy("\n\n"))
    }

    @MainActor
    func testEditorDelegateSendsOnReturnAndNeverOnPaste() {
        var sends = 0
        let editor = ModulaRichTextEditor(
            text: .constant("hello"),
            isFocused: .constant(true),
            controller: ModulaRichEditorController(),
            returnSends: true,
            richText: false,
            onReturn: { sends += 1 }
        )
        let coordinator = ModulaRichTextEditor.Coordinator(editor)
        let field = ModulaComposerTextView()
        field.text = "hello"
        let end = NSRange(location: 5, length: 0)

        // Multi-line paste ending in a newline: allowed through untouched.
        field.isPasting = true
        XCTAssertTrue(coordinator.textView(field, shouldChangeTextIn: end, replacementText: " one\ntwo\n"))
        // Even a paste of exactly one newline never sends.
        XCTAssertTrue(coordinator.textView(field, shouldChangeTextIn: end, replacementText: "\n"))
        field.isPasting = false
        XCTAssertEqual(sends, 0)

        // Hardware Shift/Option-Return inserts its newline.
        field.isHardwareNewline = true
        XCTAssertTrue(coordinator.textView(field, shouldChangeTextIn: end, replacementText: "\n"))
        field.isHardwareNewline = false
        XCTAssertEqual(sends, 0)

        // Return itself sends once and inserts nothing.
        XCTAssertFalse(coordinator.textView(field, shouldChangeTextIn: end, replacementText: "\n"))
        XCTAssertEqual(sends, 1)
        // Ordinary typing is untouched.
        XCTAssertTrue(coordinator.textView(field, shouldChangeTextIn: end, replacementText: "!"))
        XCTAssertEqual(sends, 1)
    }

    @MainActor
    func testReturnIsANewlineWhenTheSettingIsOffAndPasteKeepsListsVerbatim() {
        var sends = 0
        let editor = ModulaRichTextEditor(
            text: .constant("- item"),
            isFocused: .constant(true),
            controller: ModulaRichEditorController(),
            returnSends: false,
            onReturn: { sends += 1 }
        )
        let coordinator = ModulaRichTextEditor.Coordinator(editor)
        let field = ModulaComposerTextView()
        field.text = "- item"
        let end = NSRange(location: 6, length: 0)
        // A pasted newline inside a list is not rewritten into a list item.
        field.isPasting = true
        XCTAssertTrue(coordinator.textView(field, shouldChangeTextIn: end, replacementText: "\n"))
        XCTAssertEqual(field.text, "- item")
        field.isPasting = false
        XCTAssertEqual(sends, 0)
    }
}

/// I05: "Start New" deleted the previous draft, media and synced copy
/// included. It now keeps it, and the new draft cannot overwrite it.
final class CreationStartNewTests: XCTestCase {
    @MainActor
    func testStartNewKeepsTheLatestDraftAndWritesBesideIt() {
        let account = "acct-i05-\(UUID().uuidString)"
        let drafts = DraftStore(autosaveMilliseconds: 1)
        drafts.setAccountID(account)
        var kept = CreationDraft.fresh(kind: .post, accountID: account, audience: .everyone)
        kept.text = "Latest work"
        kept.media = [CreationMedia(id: "i05-photo", kind: .image, filename: "i05-photo", altText: "", pixelWidth: nil, pixelHeight: nil, byteCount: nil, duration: nil, sensitive: false)]
        drafts.upsertCreation(kept, debounce: false)

        let store = CreationStudioStore(
            kind: .post,
            accountID: account,
            originPath: nil,
            drafts: drafts,
            mediaStore: DraftMediaStore(),
            publisher: MockPublishingRepository(behavior: .failure),
            uploader: DisabledMediaUploader(),
            capabilities: .production
        )
        store.start()
        XCTAssertTrue(store.showRestorePrompt)
        XCTAssertEqual(store.restoreCandidate?.id, kept.id)

        store.startNew()
        XCTAssertNil(store.restoreCandidate)
        XCTAssertFalse(store.showRestorePrompt)
        XCTAssertNotEqual(store.draft.id, kept.id)
        XCTAssertFalse(store.draft.hasContent)
        // The whole point: text and media are still there.
        XCTAssertEqual(drafts.creationDraft(id: kept.id)?.text, "Latest work")
        XCTAssertEqual(drafts.creationDraft(id: kept.id)?.media.map(\.id), ["i05-photo"])

        // Writing the new draft lands beside it, never over it, and the new
        // one becomes the latest the prompt would offer.
        store.draft.text = "Something else"
        store.persist(debounce: false)
        XCTAssertEqual(drafts.creationDraft(id: kept.id)?.text, "Latest work")
        XCTAssertEqual(drafts.creationDraft(id: store.draft.id)?.text, "Something else")
        XCTAssertEqual(drafts.countsByKind[.post], 2)
        XCTAssertEqual(drafts.latestPostDraft()?.id, store.draft.id)

        drafts.discardPost(id: kept.id)
        drafts.discardPost(id: store.draft.id)
    }
}

/// I12: inserts follow the caret, not the end. These cover the pure caret
/// text and the real editor controller command the panels and suggestion
/// lists go through. IME composition on a real keyboard, panel focus and
/// scroll are device checks, not claimed here.
final class ComposerCaretTests: XCTestCase {
    private func caret(_ location: Int) -> NSRange { NSRange(location: location, length: 0) }

    private func applying(_ edit: (range: NSRange, replacement: String, caret: NSRange), to text: String) -> String {
        (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    func testSuggestionTokenIsAtTheCaretAndWhole() {
        let text = "hi @an there"
        // Caret after the token, and inside it: the same whole token.
        for location in [5, 6] {
            let token = ModulaCaretText.mentionToken(in: text, selection: caret(location))
            XCTAssertEqual(token?.query, "an")
            XCTAssertEqual(token?.range, NSRange(location: 3, length: 3))
            XCTAssertEqual(token?.source, text)
        }
        XCTAssertEqual(ModulaCaretText.hashtagToken(in: "go #mod now", selection: caret(7))?.query, "mod")
        // A bare mention still queries, a bare hashtag still does not.
        XCTAssertEqual(ModulaCaretText.mentionToken(in: "@", selection: caret(1))?.query, "")
        XCTAssertNil(ModulaCaretText.hashtagToken(in: "#", selection: caret(1)))
        // An email address is not a mention, a selection is not a caret,
        // and a caret that has left the token has no token.
        XCTAssertNil(ModulaCaretText.mentionToken(in: "mail a@b.co", selection: caret(11)))
        XCTAssertNil(ModulaCaretText.mentionToken(in: text, selection: NSRange(location: 3, length: 3)))
        XCTAssertNil(ModulaCaretText.mentionToken(in: text, selection: caret(7)))
        XCTAssertNil(ModulaCaretText.mentionToken(in: text, selection: caret(0)))
    }

    func testApplyingASuggestionReplacesOnlyItsToken() throws {
        let text = "hi @an there"
        let token = try XCTUnwrap(ModulaCaretText.mentionToken(in: text, selection: caret(6)))
        let edit = try XCTUnwrap(ModulaCaretText.replacing(token, with: "@andrei", in: text))
        // No second space, and the caret steps over the one already there.
        XCTAssertEqual(applying(edit, to: text), "hi @andrei there")
        XCTAssertEqual(edit.caret, caret(11))

        // At the end the word keeps the space typing continues after.
        let endText = "hi @an"
        let endToken = try XCTUnwrap(ModulaCaretText.mentionToken(in: endText, selection: caret(6)))
        let endEdit = try XCTUnwrap(ModulaCaretText.replacing(endToken, with: "@andrei", in: endText))
        XCTAssertEqual(applying(endEdit, to: endText), "hi @andrei ")
        XCTAssertEqual(endEdit.caret, caret(11))

        // A stale suggestion is dropped, never applied to the new draft.
        XCTAssertNil(ModulaCaretText.replacing(token, with: "@andrei", in: "hi @an there!"))
        XCTAssertNil(ModulaCaretText.replacing(token, with: "@andrei", in: "something else @an"))
    }

    func testInsertionLandsAtTheCaretOrReplacesTheSelection() {
        // Verbatim emoji mid-sentence.
        let emoji = ModulaCaretText.insertion(of: "😀", in: "hi there", selection: caret(3), separated: false)
        XCTAssertEqual(applying(emoji, to: "hi there"), "hi 😀there")
        XCTAssertEqual(emoji.caret, caret(5))

        // A separated URL stays clear of the words on both sides.
        let url = ModulaCaretText.insertion(of: "https://x", in: "hithere", selection: caret(2), separated: true)
        XCTAssertEqual(applying(url, to: "hithere"), "hi https://x there")
        XCTAssertEqual(url.caret, caret(12))

        // No known caret is the end of an untouched draft, as before.
        let end = ModulaCaretText.insertion(of: "😀", in: "hi", selection: nil, separated: true)
        XCTAssertEqual(applying(end, to: "hi"), "hi 😀")

        // A selection is replaced, not inserted beside.
        let replaced = ModulaCaretText.insertion(of: "new", in: "hi old there", selection: NSRange(location: 3, length: 3), separated: false)
        XCTAssertEqual(applying(replaced, to: "hi old there"), "hi new there")
        XCTAssertEqual(replaced.caret, caret(6))

        // A caret inside a grapheme stands before it; nothing splits it.
        let grapheme = ModulaCaretText.insertion(of: "x", in: "a😀b", selection: caret(2), separated: false)
        XCTAssertEqual(applying(grapheme, to: "a😀b"), "ax😀b")
        // Out-of-range selections clamp to the text there is.
        XCTAssertEqual(ModulaCaretText.clamped(NSRange(location: 99, length: 99), in: "hi"), caret(2))
    }

    func testExternalWritesPreserveTheSelection() {
        // Append while editing in the middle: the place is kept.
        XCTAssertEqual(ModulaCaretText.preservedSelection(from: "hello", to: "hello world", selection: caret(2)), caret(2))
        // Append at the caret, and a restored draft: after the new words.
        XCTAssertEqual(ModulaCaretText.preservedSelection(from: "hello", to: "hello world", selection: caret(5)), caret(11))
        XCTAssertEqual(ModulaCaretText.preservedSelection(from: "", to: "draft", selection: caret(0)), caret(5))
        // A deletion before the caret shifts it by the deletion.
        XCTAssertEqual(ModulaCaretText.preservedSelection(from: "one two three", to: "two three", selection: caret(10)), caret(6))
        // A selection before the change survives whole.
        XCTAssertEqual(
            ModulaCaretText.preservedSelection(from: "hello world", to: "hello there", selection: NSRange(location: 0, length: 5)),
            NSRange(location: 0, length: 5))
        // A change through the caret collapses to the end of that change,
        // and clearing the draft is the start, not a stale offset.
        XCTAssertEqual(ModulaCaretText.preservedSelection(from: "hello world", to: "hello there", selection: caret(8)), caret(11))
        XCTAssertEqual(ModulaCaretText.preservedSelection(from: "hello", to: "", selection: caret(3)), caret(0))
        // No change, no move, at the end included.
        XCTAssertEqual(ModulaCaretText.preservedSelection(from: "hello", to: "hello", selection: caret(5)), caret(5))
    }

    func testWordEndingAtTheCaretIsNotTheLastWordOfTheDraft() {
        let text = "i love you"
        // The word just finished mid-draft, and at the end.
        XCTAssertEqual(ModulaCaretText.wordEndingAtCaret(in: text, selection: caret(6)), "love")
        XCTAssertEqual(ModulaCaretText.wordEndingAtCaret(in: text, selection: caret(10)), "you")
        // No known caret is an untouched draft, read at its end as before.
        XCTAssertEqual(ModulaCaretText.wordEndingAtCaret(in: text, selection: nil), "you")
        // Mid-word, after a space, at the start and a selection name no word.
        XCTAssertNil(ModulaCaretText.wordEndingAtCaret(in: text, selection: caret(5)))
        XCTAssertNil(ModulaCaretText.wordEndingAtCaret(in: text, selection: caret(7)))
        XCTAssertNil(ModulaCaretText.wordEndingAtCaret(in: text, selection: caret(0)))
        XCTAssertNil(ModulaCaretText.wordEndingAtCaret(in: text, selection: NSRange(location: 2, length: 4)))
        XCTAssertNil(ModulaCaretText.wordEndingAtCaret(in: "", selection: nil))
        // Punctuation stays on the word for the rail to trim, and a
        // newline ends a word the way a space does.
        XCTAssertEqual(ModulaCaretText.wordEndingAtCaret(in: "love! yes", selection: caret(5)), "love!")
        XCTAssertEqual(ModulaCaretText.wordEndingAtCaret(in: "love\nyes", selection: caret(4)), "love")
        // The pick then lands after that word, not at the end.
        let pick = ModulaCaretText.insertion(of: "❤️", in: text, selection: caret(6), separated: true)
        XCTAssertEqual(applying(pick, to: text), "i love ❤️ you")
    }

    func testBlockInsertionKeepsItsOwnLineAtTheCaret() {
        // Mid-sentence, a quote gets a line of its own on both sides and
        // the caret stays after it, before the newline that follows.
        let mid = ModulaCaretText.blockInsertion(of: "Q", in: "hi there", selection: caret(3))
        XCTAssertEqual(applying(mid, to: "hi there"), "hi \nQ\nthere")
        XCTAssertEqual(mid.caret, caret(5))
        // Newlines already there are not doubled.
        let blank = ModulaCaretText.blockInsertion(of: "Q", in: "hi\n\nthere", selection: caret(3))
        XCTAssertEqual(applying(blank, to: "hi\n\nthere"), "hi\nQ\nthere")
        // The end is what the old append did, empty draft included.
        XCTAssertEqual(applying(ModulaCaretText.blockInsertion(of: "Q", in: "", selection: nil), to: ""), "Q")
        XCTAssertEqual(applying(ModulaCaretText.blockInsertion(of: "Q", in: "hi", selection: nil), to: "hi"), "hi\nQ")
        XCTAssertEqual(applying(ModulaCaretText.blockInsertion(of: "Q", in: "hi\n", selection: nil), to: "hi\n"), "hi\nQ")
        // A selection is replaced by the block, not kept beside it.
        let replaced = ModulaCaretText.blockInsertion(of: "Q", in: "hi old there", selection: NSRange(location: 3, length: 3))
        XCTAssertEqual(applying(replaced, to: "hi old there"), "hi \nQ\n there")
    }

    func testZWJFamilyEmojiNeverSplits() {
        // NSString composed sequences would split the family into its
        // people; Character boundaries keep it one character.
        let text = "a👨‍👩‍👧b"
        XCTAssertEqual(ModulaCaretText.clamped(caret(4), in: text), caret(1))
        XCTAssertEqual(ModulaCaretText.clamped(NSRange(location: 2, length: 2), in: text), NSRange(location: 1, length: 8))
        let edit = ModulaCaretText.insertion(of: "x", in: text, selection: caret(4), separated: false)
        XCTAssertEqual(applying(edit, to: text), "ax👨‍👩‍👧b")
    }

    @MainActor
    func testControllerMentionAndBlockLandAtTheCaret() {
        let controller = ModulaRichEditorController()
        let field = ModulaComposerTextView()
        field.text = "hi there"
        controller.textView = field
        var committed: String?
        controller.commit = { committed = $0 }

        // The studio Mention tool mid-draft: the at-sign at the caret,
        // the caret after it, and the token query sees the mention.
        controller.noteSelection(caret(3))
        XCTAssertTrue(controller.insert("@", separated: true))
        XCTAssertEqual(field.text, "hi @ there")
        XCTAssertEqual(controller.knownSelection, caret(4))
        XCTAssertEqual(ModulaCaretText.mentionToken(in: field.text, selection: caret(4))?.query, "")

        // A comment block at the caret, committed, caret after it.
        field.text = "hi there"
        controller.noteSelection(caret(8))
        XCTAssertTrue(controller.insertBlock("Q"))
        XCTAssertEqual(field.text, "hi there\nQ")
        XCTAssertEqual(committed, "hi there\nQ")
        XCTAssertEqual(controller.knownSelection, caret(10))
    }

    @MainActor
    func testControllerInsertsAtTheRememberedCaretAndCommits() {
        let controller = ModulaRichEditorController()
        let field = ModulaComposerTextView()
        field.text = "hi there"
        controller.textView = field
        var committed: String?
        controller.commit = { committed = $0 }

        // The caret the panel opening resigned the field with.
        controller.noteSelection(caret(3))
        XCTAssertTrue(controller.insert("😀"))
        XCTAssertEqual(field.text, "hi 😀there")
        XCTAssertEqual(committed, "hi 😀there")
        XCTAssertEqual(controller.knownSelection, caret(5))
        // A second pick lands after the first, not back at the old caret.
        XCTAssertTrue(controller.insert("🔥"))
        XCTAssertEqual(field.text, "hi 😀🔥there")
        XCTAssertEqual(controller.knownSelection, caret(7))

        // A remembered selection is replaced.
        controller.noteSelection((field.text as NSString).range(of: "there"))
        XCTAssertTrue(controller.insert("you"))
        XCTAssertEqual(field.text, "hi 😀🔥you")
    }

    @MainActor
    func testControllerDropsAStaleSuggestion() throws {
        let controller = ModulaRichEditorController()
        let field = ModulaComposerTextView()
        field.text = "hi @an there"
        controller.textView = field
        let token = try XCTUnwrap(ModulaCaretText.mentionToken(in: field.text, selection: caret(6)))

        // The draft moved on while the list was showing.
        field.text = "hi @an there, look"
        XCTAssertFalse(controller.apply(token, word: "@andrei"))
        XCTAssertEqual(field.text, "hi @an there, look")

        // The same token against its own draft replaces only the token.
        field.text = "hi @an there"
        XCTAssertTrue(controller.apply(token, word: "@andrei"))
        XCTAssertEqual(field.text, "hi @andrei there")
        XCTAssertEqual(controller.knownSelection, caret(11))
    }

    @MainActor
    func testControllerNeverInsertsOverMarkedText() throws {
        let controller = ModulaRichEditorController()
        let field = ModulaComposerTextView()
        field.text = "hi "
        controller.textView = field
        field.setMarkedText("ka", selectedRange: NSRange(location: 2, length: 0))
        // An offscreen field may refuse a composition; the real keyboard
        // is the device check. When it holds one, the guard must hold.
        try XCTSkipIf(field.markedTextRange == nil, "offscreen field holds no marked text")
        XCTAssertTrue(controller.hasMarkedText)
        XCTAssertFalse(controller.insert("😀"))
        XCTAssertFalse(controller.insertBlock("Q"))
        let token = ModulaComposerToken(query: "an", range: NSRange(location: 0, length: 3), source: field.text)
        XCTAssertFalse(controller.apply(token, word: "@andrei"))
    }

    @MainActor
    func testControllerWithoutAnEditorInsertsNothing() {
        let controller = ModulaRichEditorController()
        XCTAssertFalse(controller.insert("😀"))
        XCTAssertFalse(controller.insertBlock("Q"))
        XCTAssertFalse(controller.hasMarkedText)
        XCTAssertNil(controller.knownSelection)
    }
}
