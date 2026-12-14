import XCTest
@testable import Modula

/// Chat photo / camera / file pipeline (2026-12-14): the capability
/// gates, the wire shape, the decoder's honesty about files and unknown
/// types, staging policy, the fail-closed encrypted routes, and the
/// sealed-media payload. Pure tests; no server, no simulator run is
/// claimed from them.
@MainActor
final class ChatMediaPipelineTests: XCTestCase {

    /// A server-shaped blob id: descriptors are held to UUIDs.
    private let blobID = "123E4567-E89B-12D3-A456-426614174000"

    private func decode(_ raw: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
    }

    private func caps(_ extra: String = "") throws -> MessagingBackendCapabilities {
        let json = """
        {"version":3,"groups":true,"voiceNotes":true,"photoVideo":true,
         "maxAttachmentsPerMessage":4,"idempotentSend":true\(extra)}
        """
        return try XCTUnwrap(MessagingPayloadDecoder.capabilitiesV3(from: try decode(json)))
    }

    // MARK: Capabilities

    func testProductionShapeOffersPhotoVideoOnly() throws {
        let caps = try caps()
        XCTAssertTrue(caps.photoVideo)
        XCTAssertEqual(caps.maxAttachmentsPerMessage, 4)
        XCTAssertFalse(caps.files)
        XCTAssertFalse(caps.e2eeMedia)

        let plain = ChatMediaAccess.resolve(capabilities: caps, encrypted: false)
        XCTAssertTrue(plain.photoVideo)
        XCTAssertFalse(plain.files)
        XCTAssertEqual(plain.maxAttachments, 4)

        // The whole point: plain photoVideo never opens an encrypted chat.
        let encrypted = ChatMediaAccess.resolve(capabilities: caps, encrypted: true)
        XCTAssertFalse(encrypted.any)
        XCTAssertEqual(encrypted.maxAttachments, 0)
    }

    func testServer489CapabilitiesParseExactly() throws {
        let caps = try caps("""
        ,"files":true,
         "attachmentMimeTypes":["image/jpeg","image/png","image/webp","image/heic","video/mp4","video/quicktime","audio/mpeg","audio/mp4","audio/wav","application/pdf","text/plain","application/zip"],
         "attachmentMaxBytesByKind":{"image":20971520,"video":104857600,"audio":52428800,"pdf":52428800,"document":26214400},
         "e2ee":{"enabled":true,"media":true,"maxBlobBytes":52428800,"maxAttachmentsPerMessage":4}
        """)
        XCTAssertTrue(caps.files)
        XCTAssertTrue(caps.attachmentMimeTypes.contains("application/pdf"))
        XCTAssertFalse(caps.attachmentMimeTypes.contains("image/gif"))
        XCTAssertEqual(caps.attachmentMaxBytesByKind["document"], 26_214_400)
        XCTAssertEqual(caps.attachmentMaxBytesByKind["video"], 104_857_600)
        XCTAssertTrue(caps.e2eeMedia)
        XCTAssertEqual(caps.e2eeMaxBlobBytes, 52_428_800)
        XCTAssertEqual(caps.e2eeMaxAttachmentsPerMessage, 4)

        let disabled = try self.caps("""
        ,"e2ee":{"enabled":false,"media":true,"maxBlobBytes":52428800}
        """)
        XCTAssertFalse(disabled.e2eeMedia)
    }

    func testAttachmentLimitNeverExceedsFour() throws {
        var caps = try caps()
        caps.maxAttachmentsPerMessage = 10
        XCTAssertEqual(ChatMediaAccess.resolve(capabilities: caps, encrypted: false).maxAttachments, 4)
        caps.maxAttachmentsPerMessage = 0
        XCTAssertFalse(ChatMediaAccess.resolve(capabilities: caps, encrypted: false).any)
    }

    // MARK: Policy

    func testPlainPolicyRefusesFilesUntilAdvertisedAndGIFAlways() throws {
        let prod = try caps()
        XCTAssertNil(ChatAttachmentPolicy.refusal(
            kind: .image, mimeType: "image/jpeg", byteCount: 1_000, capabilities: prod, encrypted: false))
        XCTAssertNil(ChatAttachmentPolicy.refusal(
            kind: .video, mimeType: "video/quicktime", byteCount: 100 * 1_024 * 1_024,
            capabilities: prod, encrypted: false))
        XCTAssertEqual(ChatAttachmentPolicy.refusal(
            kind: .pdf, mimeType: "application/pdf", byteCount: 1_000, capabilities: prod, encrypted: false),
            .unavailable)
        XCTAssertNil(ChatAttachmentPolicy.kind(mimeType: "image/gif"))
        XCTAssertEqual(ChatAttachmentPolicy.refusal(
            kind: .image, mimeType: "image/jpeg", byteCount: 21 * 1_024 * 1_024,
            capabilities: prod, encrypted: false),
            .tooLarge(limitBytes: 20 * 1_024 * 1_024))
        XCTAssertEqual(ChatAttachmentPolicy.refusal(
            kind: .image, mimeType: "image/jpeg", byteCount: 0, capabilities: prod, encrypted: false),
            .empty)
    }

    func testFilePolicyHonoursServerMimeListAndCap() throws {
        let caps = try caps("""
        ,"files":true,"attachmentMimeTypes":["image/jpeg","application/pdf"],
         "attachmentMaxBytesByKind":{"image":20971520,"pdf":2048}
        """)
        XCTAssertNil(ChatAttachmentPolicy.refusal(
            kind: .pdf, mimeType: "application/pdf", byteCount: 2_048, capabilities: caps, encrypted: false))
        XCTAssertEqual(ChatAttachmentPolicy.refusal(
            kind: .pdf, mimeType: "application/pdf", byteCount: 2_049, capabilities: caps, encrypted: false),
            .tooLarge(limitBytes: 2_048))
        XCTAssertEqual(ChatAttachmentPolicy.refusal(
            kind: .document, mimeType: "text/plain", byteCount: 10, capabilities: caps, encrypted: false),
            .unsupportedType)
        // The pdf cap never shrinks a photo the image policy allows.
        XCTAssertNil(ChatAttachmentPolicy.refusal(
            kind: .image, mimeType: "image/jpeg", byteCount: 1_000_000, capabilities: caps, encrypted: false))
    }

    func testEncryptedPolicyIsTheBlobCapMinusTheSeal() throws {
        let caps = try caps("""
        ,"e2ee":{"enabled":true,"media":true,"maxBlobBytes":52428800,"maxAttachmentsPerMessage":4}
        """)
        let limit = 52_428_800 - ChatAttachmentPolicy.sealedOverheadBytes
        XCTAssertNil(ChatAttachmentPolicy.refusal(
            kind: .video, mimeType: "video/mp4", byteCount: limit, capabilities: caps, encrypted: true))
        XCTAssertEqual(ChatAttachmentPolicy.refusal(
            kind: .video, mimeType: "video/mp4", byteCount: limit + 1, capabilities: caps, encrypted: true),
            .tooLarge(limitBytes: limit))
        // No encrypted media capability: refused, never downgraded.
        XCTAssertEqual(ChatAttachmentPolicy.refusal(
            kind: .image, mimeType: "image/jpeg", byteCount: 10, capabilities: try self.caps(), encrypted: true),
            .unavailable)
    }

    // MARK: Wire shape

    func testMediaSendBody() {
        let mediaOnly = MessageDraft(
            conversationID: "c1", text: "", replyToID: "m1", kind: .media,
            clientMessageId: "12345678-1234-1234-1234-1234567890ab",
            attachments: [
                MessageDraftAttachment(attachmentId: "a1", durationMs: nil),
                MessageDraftAttachment(attachmentId: "a2", durationMs: 4_200),
            ]
        )
        let body = GreenfieldMessagingRepository.sendBody(mediaOnly)
        XCTAssertNil(body["text"], "media-only sends no empty caption")
        XCTAssertEqual(body["kind"], .string("media"))
        XCTAssertEqual(body["replyToMessageId"], .string("m1"))
        XCTAssertEqual(body["clientMessageId"]?.string?.count, 36)
        let attachments = body["attachments"]?.array ?? []
        XCTAssertEqual(attachments.count, 2)
        XCTAssertNil(attachments[0]["durationMs"], "a photo sends no made-up duration")
        XCTAssertEqual(attachments[1]["durationMs"], .number(4_200))
        XCTAssertNil(attachments[0]["waveform"], "a waveform on media is a server 400")

        var overlong = mediaOnly
        overlong.attachments = [MessageDraftAttachment(attachmentId: "a3", durationMs: 900_001, waveform: [0.5])]
        let overlongBody = GreenfieldMessagingRepository.sendBody(overlong)
        XCTAssertNil(overlongBody["attachments"]?.array?.first?["durationMs"],
                     "outside 1...900000 the duration is omitted, not clamped into a lie")
        XCTAssertNil(overlongBody["attachments"]?.array?.first?["waveform"])

        var captioned = mediaOnly
        captioned.text = "the lake"
        XCTAssertEqual(GreenfieldMessagingRepository.sendBody(captioned)["text"], .string("the lake"))

        // Text and voice keep their exact existing shape.
        XCTAssertEqual(
            GreenfieldMessagingRepository.sendBody(MessageDraft(conversationID: "c1", text: "hi")),
            ["text": .string("hi")]
        )
    }

    func testRetryKeepsBothIdempotencyKeysAndFinishedUploads() {
        var attempt = ChatMediaAttempt(
            conversationID: "c1", text: "cap", replyTo: nil,
            clientMessageId: "12345678-1234-1234-1234-1234567890ab",
            clientEnvelopeId: "87654321-1234-1234-1234-1234567890ab",
            items: [ChatStagedAttachment(id: "s1", kind: .image, state: .ready)]
        )
        attempt.uploaded["s1"] = "server-1"
        // The attempt is the retry: same keys, same finished upload, so
        // the server recognises the same logical send on both routes.
        XCTAssertEqual(attempt.clientMessageId, "12345678-1234-1234-1234-1234567890ab")
        XCTAssertEqual(attempt.clientEnvelopeId, "87654321-1234-1234-1234-1234567890ab")
        XCTAssertEqual(attempt.uploaded["s1"], "server-1")
    }

    // MARK: Decoder

    func testAttachmentDecoderKeepsFilesAndUnknownTypes() throws {
        let pdf = try XCTUnwrap(MessagingPayloadDecoder.attachment(try decode("""
        {"id":"a1","kind":"pdf","mimeType":"application/pdf","byteSize":1234,
         "filename":"report.pdf","checksum":"abc","durationSeconds":2.5,
         "url":"https://api.example/v1/attachments/a1/content",
         "thumbnailUrl":"https://api.example/v1/attachments/a1/thumbnail"}
        """)))
        XCTAssertEqual(pdf.kind, .pdf)
        XCTAssertEqual(pdf.filename, "report.pdf")
        XCTAssertEqual(pdf.checksum, "abc")
        XCTAssertEqual(pdf.durationMs, 2_500)
        XCTAssertNotNil(pdf.thumbnailURL)

        let document = try XCTUnwrap(MessagingPayloadDecoder.attachment(try decode(
            #"{"id":"a2","kind":"document","mimeType":"text/plain","byteSize":10,"filename":"notes.txt"}"#)))
        XCTAssertEqual(document.kind, .document)

        // Dropped before 2026-12-14, which made the bubble look empty.
        let unknown = try XCTUnwrap(MessagingPayloadDecoder.attachment(try decode(
            #"{"id":"a3","kind":"hologram","mimeType":"model/x","byteSize":10}"#)))
        XCTAssertEqual(unknown.kind, .unknown)

        let byMime = try XCTUnwrap(MessagingPayloadDecoder.attachment(try decode(
            #"{"id":"a4","mimeType":"audio/mpeg","byteSize":10}"#)))
        XCTAssertEqual(byMime.kind, .audio)
    }

    func testPreviewWordsAreHonest() {
        XCTAssertEqual(ChatMediaPreview.label(kinds: [.image]), "Photo")
        XCTAssertEqual(ChatMediaPreview.label(kinds: [.image, .image, .image]), "3 photos")
        XCTAssertEqual(ChatMediaPreview.label(kinds: [.video]), "Video")
        XCTAssertEqual(ChatMediaPreview.label(kinds: [.pdf], filename: "report.pdf"), "PDF · report.pdf")
        XCTAssertEqual(ChatMediaPreview.label(kinds: [.document], filename: "notes.txt"), "notes.txt")
        XCTAssertEqual(ChatMediaPreview.label(kinds: [.unknown]), "Attachment")
    }

    // MARK: Fail closed

    func testEncryptedChatWithoutARemoteIsBlockedNeverPlaintext() async {
        var plaintextCalls = 0
        var encryptedCalls = 0
        let router = E2EEComposerRouter(
            isEnabled: { _ in true },
            sendEncrypted: { _, _, _, _ in encryptedCalls += 1; return nil }
        )
        XCTAssertEqual(router.route(conversationID: "c1", remoteActorID: nil), .blocked)
        XCTAssertEqual(router.route(conversationID: "c1", remoteActorID: ""), .blocked)
        do {
            _ = try await router.perform(
                text: "Hello", conversationID: "c1", remoteActorID: nil, disappearingSeconds: nil
            ) { plaintextCalls += 1 }
            XCTFail("An encrypted chat with no remote must not send")
        } catch {
            XCTAssertEqual(error as? E2EECryptoError, .encryptedRouteUnavailable)
        }
        XCTAssertEqual(plaintextCalls, 0)
        XCTAssertEqual(encryptedCalls, 0)
    }

    func testServerEncryptedChatWithoutARemoteIsBlockedToo() {
        let router = E2EEComposerRouter(
            isEnabled: { _ in false },
            serverEncryption: { _ in "e2ee" },
            sendEncrypted: { _, _, _, _ in nil }
        )
        XCTAssertEqual(router.route(conversationID: "c1", remoteActorID: nil), .blocked)
        XCTAssertEqual(router.route(conversationID: "c1", remoteActorID: "bob"), .encrypted)
    }

    func testPlainChatWithoutARemoteStillSendsPlain() {
        let router = E2EEComposerRouter(
            isEnabled: { _ in false },
            sendEncrypted: { _, _, _, _ in nil }
        )
        XCTAssertEqual(router.route(conversationID: "c1", remoteActorID: nil), .plaintext)
    }

    // MARK: Sealed media payload

    func testE2EEMediaPayloadRoundTripAndLazyAttachments() throws {
        let (key, sealed) = try E2EEFileCrypto.encrypt(Data("photo-bytes".utf8))
        let payload = E2EEMediaPayload(
            caption: "the lake",
            items: [.init(
                attachmentID: blobID, url: nil, fileKey: key.base64EncodedString(),
                kind: "image", mimeType: "image/jpeg", filename: "Photo.jpg",
                byteSize: 11, width: 100, height: 80, durationMs: nil
            )],
            replyToID: "e2ee-m1", replyToName: "Ada", replyToBody: "look"
        )
        let decoded = try XCTUnwrap(E2EEMediaPayload.decode(from: payload.encodedText()))
        XCTAssertEqual(decoded, payload)
        XCTAssertEqual(try E2EEFileCrypto.decrypt(sealed, fileKey: key), Data("photo-bytes".utf8))

        let attachments = decoded.messageAttachments(envelopeID: "env-1")
        XCTAssertEqual(attachments.count, 1)
        XCTAssertNil(attachments[0].url, "nothing is fetched by the merge")
        XCTAssertEqual(attachments[0].encrypted?.blobID, blobID)
        XCTAssertEqual(attachments[0].filename, "Photo.jpg")
    }

    func testE2EEMediaPayloadRefusesMalformedAndTamperFailsClosed() throws {
        XCTAssertNil(E2EEMediaPayload.decode(from: "ordinary words"))
        XCTAssertNil(E2EEMediaPayload.decode(from: E2EEMediaPayload.marker + "{}"))
        XCTAssertNil(E2EEMediaPayload.decode(from: E2EEMediaPayload(
            caption: "", items: [.init(
                attachmentID: "b", url: nil, fileKey: Data([1, 2, 3]).base64EncodedString(),
                kind: "image", mimeType: "image/jpeg", filename: "P.jpg", byteSize: 1,
                width: nil, height: nil, durationMs: nil
            )]
        ).encodedText()), "a key that is not 32 bytes is not a media message")

        let (key, sealed) = try E2EEFileCrypto.encrypt(Data(repeating: 7, count: 256))
        var tampered = sealed
        tampered[tampered.count - 1] ^= 0xFF
        XCTAssertThrowsError(try E2EEFileCrypto.decrypt(tampered, fileKey: key))
        let (otherKey, _) = try E2EEFileCrypto.encrypt(Data("x".utf8))
        XCTAssertThrowsError(try E2EEFileCrypto.decrypt(sealed, fileKey: otherKey))
    }

    func testMergerRendersSealedMediaWithoutFetchingAndHidesTheMarker() throws {
        let (key, _) = try E2EEFileCrypto.encrypt(Data("x".utf8))
        let payload = E2EEMediaPayload(
            caption: "cap",
            items: [.init(
                attachmentID: blobID, url: nil, fileKey: key.base64EncodedString(),
                kind: "pdf", mimeType: "application/pdf", filename: "report.pdf",
                byteSize: 99, width: nil, height: nil, durationMs: nil
            )]
        )
        let remote = ConversationParticipant(id: "bob", handle: "bob", displayName: "Bob", avatarURL: nil)
        var input = E2EEEnvelopeMerger.Input(
            envelopeID: "env-1", contentType: "message", text: payload.encodedText(),
            targetEnvelopeID: nil, identityKeyChanged: false, createdAt: Date()
        )
        input.mediaPayload = E2EEMediaPayload.decode(from: payload.encodedText())
        let result = E2EEEnvelopeMerger.apply(
            envelopes: [input], tombstonedEnvelopeIDs: [], to: [],
            conversationID: "c1", remote: remote
        )
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.items.first?.kind, .media)
        XCTAssertEqual(result.items.first?.body.text, "cap")
        XCTAssertEqual(result.items.first?.attachments.first?.kind, .pdf)
        XCTAssertNil(result.items.first?.attachments.first?.url)

        // A malformed marker never renders as raw text in the bubble.
        let broken = E2EEEnvelopeMerger.Input(
            envelopeID: "env-2", contentType: "message",
            text: E2EEMediaPayload.marker + "{broken",
            targetEnvelopeID: nil, identityKeyChanged: false, createdAt: Date()
        )
        let skipped = E2EEEnvelopeMerger.apply(
            envelopes: [broken], tombstonedEnvelopeIDs: [], to: [],
            conversationID: "c1", remote: remote
        )
        XCTAssertTrue(skipped.items.isEmpty)
    }

    func testAccountScopedPathsDifferAndNameNoAccount() {
        let a = ChatAttachmentFiles.decryptedURL(
            blobID: "blob-1", filename: "report.pdf", mimeType: "application/pdf", accountID: "account-a")
        let b = ChatAttachmentFiles.decryptedURL(
            blobID: "blob-1", filename: "report.pdf", mimeType: "application/pdf", accountID: "account-b")
        XCTAssertNotEqual(a, b)
        XCTAssertFalse(a.path.contains("account-a"))
        XCTAssertEqual(a.pathExtension, "pdf")
    }

    func testMediaDescriptorIsUnrenderableToOldClients() throws {
        let (key, _) = try E2EEFileCrypto.encrypt(Data("x".utf8))
        let payload = E2EEMediaPayload(
            caption: "cap",
            items: [.init(
                attachmentID: blobID, url: nil, fileKey: key.base64EncodedString(),
                kind: "image", mimeType: "image/jpeg", filename: "Photo.jpg",
                byteSize: 99, width: nil, height: nil, durationMs: nil
            )]
        )
        // A client from before media decodes this as a voice payload,
        // finds no url to fetch, and skips the envelope — the file key
        // is never rendered as bubble text.
        let oldView = try XCTUnwrap(E2EEVoicePayload.decode(from: payload.encodedText()))
        XCTAssertNil(oldView.url)
        XCTAssertNotEqual(oldView.fileKey, key.base64EncodedString())
        // And this build still reads the real contents.
        XCTAssertEqual(E2EEMediaPayload.decode(from: payload.encodedText())?.items.first?.attachmentID, blobID)
    }

    func testSealedDescriptorRefusesSenderChosenURLAndBadShapes() throws {
        let (key, _) = try E2EEFileCrypto.encrypt(Data("x".utf8))
        func payload(id: String, url: String? = nil, kind: String = "image",
                     mime: String = "image/jpeg", size: Int = 99) -> E2EEMediaPayload {
            E2EEMediaPayload(caption: "", items: [.init(
                attachmentID: id, url: url, fileKey: key.base64EncodedString(),
                kind: kind, mimeType: mime, filename: "Photo.jpg",
                byteSize: size, width: nil, height: nil, durationMs: nil
            )])
        }
        // The crafted descriptor from the review: an id outside the
        // server shape plus an external url is not a media message.
        XCTAssertNil(E2EEMediaPayload.decode(from: payload(
            id: "not/a/uuid", url: "https://tracker.example/blob").encodedText()))
        XCTAssertNil(E2EEMediaPayload.decode(from: payload(id: "blob-1").encodedText()),
                     "server blob ids are UUIDs")
        XCTAssertNil(E2EEMediaPayload.decode(from: payload(
            id: blobID, kind: "image", mime: "application/pdf").encodedText()),
            "mime and kind must agree")
        XCTAssertNil(E2EEMediaPayload.decode(from: payload(
            id: blobID, kind: "document", mime: "application/x-msdownload").encodedText()))
        XCTAssertNil(E2EEMediaPayload.decode(from: payload(
            id: blobID, size: E2EEMediaPayload.maxDeclaredBytes + 1).encodedText()))
        // A valid id with an external url decodes, but the url goes
        // nowhere: the thread attachment carries no remote URL at all,
        // only the blob id the configured origin is asked for.
        let decoded = try XCTUnwrap(E2EEMediaPayload.decode(from: payload(
            id: blobID, url: "https://tracker.example/blob").encodedText()))
        let attachment = try XCTUnwrap(decoded.messageAttachments(envelopeID: "env-1").first)
        XCTAssertNil(attachment.url)
        XCTAssertEqual(attachment.encrypted?.blobID, blobID)
    }

    func testAccountSwitchRefusesChatMediaLandings() throws {
        let store = MessagingStore(client: GreenfieldClient(baseURL: nil))
        let previous = store.accountGeneration
        store.resetForAccountChange()

        // A download or decrypt that finishes after the purge writes
        // nothing back, and its temporary is deleted, not moved.
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("chat-media-751-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let decrypted = dir.appendingPathComponent("photo.jpg")
        XCTAssertFalse(try store.landChatAttachmentData(Data("plain".utf8), to: decrypted, generation: previous))
        XCTAssertFalse(FileManager.default.fileExists(atPath: decrypted.path))

        let temporary = dir.appendingPathComponent("download.tmp")
        try Data("plain".utf8).write(to: temporary)
        let downloaded = dir.appendingPathComponent("file.pdf")
        XCTAssertFalse(try store.landDownloadedChatAttachment(from: temporary, to: downloaded, generation: previous))
        XCTAssertFalse(FileManager.default.fileExists(atPath: downloaded.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporary.path),
                       "the previous account temporary is deleted, not left behind")

        // Nor is a cancelled attempt, sealed keys included, restored.
        let attempt = ChatMediaAttempt(
            conversationID: "c1", text: "", replyTo: nil, clientMessageId: nil,
            clientEnvelopeId: UUID().uuidString, items: []
        )
        XCTAssertFalse(store.landChatMediaAttempt(attempt, localID: "local-1", generation: previous))

        // The current account landings still work.
        let current = store.accountGeneration
        XCTAssertTrue(try store.landChatAttachmentData(Data("plain".utf8), to: decrypted, generation: current))
        XCTAssertTrue(FileManager.default.fileExists(atPath: decrypted.path))
        XCTAssertTrue(store.landChatMediaAttempt(attempt, localID: "local-1", generation: current))
    }

    func testTrayGates() throws {
        let prod = try caps()
        let plain = ChatAttachmentTray.mediaOptions(
            access: ChatMediaAccess.resolve(capabilities: prod, encrypted: false), full: false)
        XCTAssertEqual(plain.map(\.id), ["chat-photo", "chat-camera"])

        let sealed = ChatAttachmentTray.mediaOptions(
            access: ChatMediaAccess.resolve(capabilities: prod, encrypted: true), full: false)
        XCTAssertEqual(sealed.count, 1)
        XCTAssertNotNil(sealed[0].unavailableReason)
    }
}
