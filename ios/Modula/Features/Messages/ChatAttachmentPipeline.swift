import CryptoKit
import Foundation
import UniformTypeIdentifiers

// MARK: - Chat photo / camera / file pipeline (2026-12-14)
//
// The contracts this file is written against, verified before it was
// written and re-stated here so the gates below can be checked without
// a server checkout:
//
// Production today: POST /v1/attachments/uploads, then a raw PUT of the
// exact bytes (size, sha256 and magic bytes are checked server-side);
// image 20 MiB with no GIF, video 100 MiB, audio/pdf 50 MiB, documents
// 25 MiB, unknown octet-stream 50 MiB. GET /v1/messaging/capabilities
// reports photoVideo with maxAttachmentsPerMessage 4, and
// POST /v1/conversations/:id/messages takes kind "media" with an
// optional caption, clientMessageId, replyToMessageId and up to four
// attachments — image and video only. Content, thumbnail and preview
// are authenticated GETs under /v1/attachments/:id; membership is
// re-checked there, group blocks are filtered, and a pending request
// recipient gets 403 until they accept. There are no byte ranges in
// production yet, so chat video is an authenticated download to a
// file, never an AVPlayer pointed at a protected URL.
//
// Server #489 (open, not deployed when this was written) adds files
// to media messages: capabilities files (boolean), attachmentMimeTypes
// and attachmentMaxBytesByKind, filename / checksum / durationMs /
// durationSeconds / thumbnailUrl / previewUrl on the DTO, durationMs
// only on video and audio (1...900000), waveform on media refused.
// E2EE envelopes carry optional attachmentIds (max four, ordinary
// "message" envelopes only — the content type is database-constrained
// and there is no media type) plus a clientEnvelopeId UUID: the same
// id with the same payload returns the existing envelope, a different
// payload is 409. The envelope response never echoes attachmentIds;
// the ciphertext carries the blob ids, names, types and keys. A
// recipient may download a blob only through a live, unexpired bound
// envelope, active and unblocked, else 403. Nothing here enables files
// or encrypted media against a server that does not advertise them.

/// What the chat media doors may offer for one conversation, resolved
/// from the server capabilities plus the conversation's encryption
/// state. Pure, so the gates are unit-tested rather than trusted.
struct ChatMediaAccess: Equatable, Sendable {
    var photoVideo: Bool
    var files: Bool
    var encrypted: Bool
    var maxAttachments: Int

    var any: Bool { (photoVideo || files) && maxAttachments > 0 }

    /// Encrypted media needs the e2ee media capability outright. A
    /// server that only advertises plain photoVideo never gets an
    /// encrypted chat's photos through the plain pipeline — the doors
    /// stay shut instead of downgrading.
    static func resolve(capabilities: MessagingBackendCapabilities, encrypted: Bool) -> ChatMediaAccess {
        if encrypted {
            let limit = min(
                capabilities.e2eeMaxAttachmentsPerMessage > 0 ? capabilities.e2eeMaxAttachmentsPerMessage : 4,
                4
            )
            return ChatMediaAccess(
                photoVideo: capabilities.e2eeMedia,
                files: capabilities.e2eeMedia,
                encrypted: true,
                maxAttachments: capabilities.e2eeMedia ? limit : 0
            )
        }
        let advertised = capabilities.maxAttachmentsPerMessage
        return ChatMediaAccess(
            photoVideo: capabilities.photoVideo,
            files: capabilities.files,
            encrypted: false,
            maxAttachments: advertised > 0 ? min(advertised, 4) : 0
        )
    }
}

/// Size and type policy for a staged chat attachment. The server is
/// authoritative; this is the honest early mirror so a person is told
/// at pick time, not after a long upload.
enum ChatAttachmentPolicy {
    static let miB = 1_024 * 1_024
    /// AES-256-GCM combined form: 12-byte nonce plus 16-byte tag.
    static let sealedOverheadBytes = 28

    enum Refusal: Equatable, Sendable {
        case unavailable
        case unsupportedType
        case tooLarge(limitBytes: Int)
        case empty

        var message: String {
            switch self {
            case .unavailable: "That can't be sent in this chat yet."
            case .unsupportedType: "That file type isn't supported in chats."
            case .tooLarge(let limit):
                "That is too large for a chat attachment. The limit here is \(ByteCountFormatter.string(fromByteCount: Int64(limit), countStyle: .file))."
            case .empty: "That file is empty."
            }
        }
    }

    /// The kind a mime type stages as, or nil when chat has no door for
    /// it. GIF is deliberately absent: the server's image policy takes
    /// no GIF, and GIFs already have their own tray.
    static func kind(mimeType: String) -> MessageAttachmentKind? {
        let mime = mimeType.lowercased().split(separator: ";", maxSplits: 1).first.map(String.init) ?? ""
        switch mime {
        case "image/jpeg", "image/png", "image/webp", "image/heic": return .image
        case "video/mp4", "video/quicktime": return .video
        case "audio/mpeg", "audio/mp4", "audio/wav": return .audio
        case "application/pdf": return .pdf
        default:
            return CreationAttachmentPolicy.maximumBytes(for: mime) != nil ? .document : nil
        }
    }

    /// Nil when the attachment may stage; otherwise why not, in words
    /// the composer can show as they are.
    static func refusal(
        kind: MessageAttachmentKind,
        mimeType: String,
        byteCount: Int,
        capabilities: MessagingBackendCapabilities,
        encrypted: Bool
    ) -> Refusal? {
        guard byteCount > 0 else { return .empty }
        guard kind != .unknown, CreationAttachmentPolicy.maximumBytes(for: mimeType) != nil else {
            return .unsupportedType
        }
        if encrypted {
            guard capabilities.e2eeMedia else { return .unavailable }
            // Whole-file AES-256-GCM (E2EEFileCrypto): the plaintext and
            // the sealed blob are both in memory at once, so the cap is
            // the server's blob limit minus the seal, stated plainly.
            // No chunked AEAD is invented here, and an oversize file is
            // refused, never sent plain.
            let blobLimit = capabilities.e2eeMaxBlobBytes > 0 ? capabilities.e2eeMaxBlobBytes : 50 * miB
            let limit = max(0, blobLimit - sealedOverheadBytes)
            return byteCount <= limit ? nil : .tooLarge(limitBytes: limit)
        }
        if !capabilities.attachmentMimeTypes.isEmpty,
           !capabilities.attachmentMimeTypes.contains(mimeType.lowercased()) {
            return .unsupportedType
        }
        switch kind {
        case .image, .video:
            guard capabilities.photoVideo else { return .unavailable }
        case .audio, .pdf, .document:
            guard capabilities.files else { return .unavailable }
        case .unknown:
            return .unsupportedType
        }
        var limit = CreationAttachmentPolicy.maximumBytes(for: mimeType) ?? 0
        if let advertised = capabilities.attachmentMaxBytesByKind[kind.rawValue], advertised > 0 {
            limit = min(limit, advertised)
        }
        return byteCount <= limit ? nil : .tooLarge(limitBytes: limit)
    }
}

/// One attachment waiting in a composer, or riding a send attempt.
/// The bytes live in an account-scoped file from the moment they are
/// prepared — never as a large Data in view state — and the row exists
/// from the moment the slot is reserved, so concurrent picks count the
/// same limit and a slow photo is visible while it prepares.
struct ChatStagedAttachment: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case preparing
        case ready
        case failed(String)
    }

    let id: String
    var kind: MessageAttachmentKind
    var state: State = .preparing
    var localURL: URL?
    var mimeType: String = ""
    var filename: String = ""
    var byteSize: Int = 0
    var checksum: String?
    var width: Int?
    var height: Int?
    var durationMs: Int?
    /// Plain-upload session reuse: a retry after a lost response asks
    /// the server about this session instead of uploading twice.
    var uploadSessionID: String?
    var pendingAttachmentID: String?

    var isReady: Bool { state == .ready && localURL != nil }

    var displayName: String {
        if !filename.isEmpty { return filename }
        switch kind {
        case .image: return "Photo"
        case .video: return "Video"
        case .audio: return "Audio"
        case .pdf: return "PDF"
        case .document: return "File"
        case .unknown: return "Attachment"
        }
    }

    var systemImage: String {
        switch kind {
        case .image: "photo"
        case .video: "video"
        case .audio: "waveform"
        case .pdf: "doc.richtext"
        case .document: "doc"
        case .unknown: "questionmark.square.dashed"
        }
    }

    /// The optimistic bubble's copy: the local file, so the photo the
    /// person picked is the photo they see sending.
    var messageAttachment: MessageAttachment {
        MessageAttachment(
            id: id, kind: kind, mimeType: mimeType, byteSize: byteSize,
            durationMs: durationMs, waveform: [], width: width, height: height,
            url: localURL, filename: filename.isEmpty ? nil : filename
        )
    }

    var creationKind: CreationMedia.Kind {
        switch kind {
        case .image: .image
        case .video: .video
        case .audio: .audio
        case .pdf: .pdf
        case .document: .document
        case .unknown: .unknown
        }
    }
}

/// One media send, detached from the composer the moment it is taken —
/// the same discipline as ChatSendAttempt, extended with the files.
/// The attempt owns the caption, the reply, both idempotency keys, the
/// local files and whatever the server has already accepted, so a
/// retry is the same logical send: plain retries reuse the
/// clientMessageId and any finished uploads, encrypted retries reuse
/// the clientEnvelopeId and any sealed blobs already uploaded.
struct ChatMediaAttempt: Sendable {
    var conversationID: ConversationID
    var text: String
    var replyTo: MessageReplyPreview?
    var clientMessageId: String?
    /// Minted once per attempt, UUID as the envelope contract asks.
    var clientEnvelopeId: String
    var items: [ChatStagedAttachment]
    /// Staged id -> server attachment id, for plain uploads that landed.
    var uploaded: [String: String] = [:]
    /// Staged id -> sealed blob reference, for encrypted uploads that landed.
    var sealed: [String: E2EEMediaPayload.Item] = [:]
    /// The exact encrypted envelope body, once prepared. Retries post
    /// it byte-identical under the same clientEnvelopeId.
    var preparedEnvelope: [String: JSONValue]? = nil
    /// Written while the chat was encrypted. A retry after a switch
    /// to standard refuses rather than uploading the files in the
    /// clear under a bare "Retry".
    var wasEncrypted = false

    var totalBytes: Int { max(1, items.reduce(0) { $0 + $1.byteSize }) }
}

/// The payload of an encrypted media message, carried INSIDE a
/// ratchet-encrypted envelope exactly as the voice payload is: each
/// file was sealed under a fresh per-file key (E2EEFileCrypto) and
/// uploaded as an opaque octet-stream blob with a generic name, and
/// this payload carries the blob references, the file keys and the
/// display metadata. The relay sees ciphertext, blob ids and sizes —
/// never a filename, a mime type, a caption or a key. The prefix
/// marker keeps it unambiguous against ordinary user text.
struct E2EEMediaPayload: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Sendable {
        var attachmentID: String
        /// Wire compatibility only, never fetched: a URL inside the
        /// sender ciphertext is sender-chosen, and following it would
        /// hand that host the recipient address and timing in an
        /// encrypted chat (PR 751 review blocker). The blob is fetched
        /// by id from the configured origin, or not at all. This build
        /// sends nil here.
        var url: String?
        var fileKey: String // base64, 32 bytes
        var kind: String
        var mimeType: String
        var filename: String
        var byteSize: Int
        var width: Int?
        var height: Int?
        var durationMs: Int?
    }

    var caption: String
    var items: [Item]
    /// The replied-to envelope's local id, when the sender replied.
    /// Display metadata only, inside the ciphertext like the rest.
    var replyToID: String? = nil
    var replyToName: String? = nil
    var replyToBody: String? = nil

    // Old-client shim, studied against the pre-media merger: there is
    // no media content type, so this rides an ordinary "message"
    // envelope, and a client that has never heard of media would
    // render the decrypted text — file keys and all — in the
    // recipient's own bubble. The one decrypted-text shape old
    // clients already refuse to render is the voice payload: its
    // marker decodes, the blob fetch is attempted, and a payload with
    // no url fails that fetch outright, so the envelope is skipped
    // rather than shown. This payload therefore carries the voice
    // fields with no url and a zero key, and its real contents beside
    // them; this build checks media before voice. Residual risk, stated
    // plainly: a client older than encrypted voice notes, or another
    // platform's client without this shim, may still render the
    // descriptor as text to the recipient themselves. The keys never
    // leave the ciphertext either way.
    var attachmentID = "modula-e2ee-media-v1"
    var url: String? = nil
    var fileKey = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
    var durationMs = 0
    var waveform: [Int] = []

    static let marker = E2EEVoicePayload.marker
    static let maxItems = 4
    /// The largest attachment any chat policy admits. A descriptor
    /// declaring more is not a media message this build sent or can
    /// fetch; the real byte count is cross-checked after decryption.
    static let maxDeclaredBytes = 100 * 1_024 * 1_024

    func encodedText() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self),
              let json = String(data: data, encoding: .utf8) else { return Self.marker }
        return Self.marker + json
    }

    /// Strict: a payload that does not parse, carries no items or too
    /// many, names a blob id that is not a server UUID, a kind chat
    /// does not render or one its mime type does not stage as, an
    /// implausible declared size, or a key that is not 32 bytes is not
    /// a media message at all. Nothing partial is rendered from it,
    /// and the sender-supplied url is never carried into the thread.
    static func decode(from text: String?) -> E2EEMediaPayload? {
        guard let text, text.hasPrefix(marker) else { return nil }
        let json = String(text.dropFirst(marker.count))
        guard let data = json.data(using: .utf8),
              let payload = try? JSONDecoder().decode(E2EEMediaPayload.self, from: data),
              (1...maxItems).contains(payload.items.count),
              payload.items.allSatisfy({ item in
                  UUID(uuidString: item.attachmentID) != nil
                      && MessageAttachmentKind(rawValue: item.kind).map {
                          $0 != .unknown && ChatAttachmentPolicy.kind(mimeType: item.mimeType) == $0
                      } ?? false
                      && Data(base64Encoded: item.fileKey)?.count == 32
                      && (1...maxDeclaredBytes).contains(item.byteSize)
              }) else { return nil }
        return payload
    }

    /// The thread's attachments: no local file and no remote plaintext
    /// URL, only the sealed reference the bubble decrypts lazily when
    /// the person asks to see it.
    func messageAttachments(envelopeID: String) -> [MessageAttachment] {
        items.enumerated().map { index, item in
            MessageAttachment(
                id: "e2ee-media-\(envelopeID)-\(index)",
                kind: MessageAttachmentKind(rawValue: item.kind) ?? .unknown,
                mimeType: item.mimeType, byteSize: item.byteSize,
                durationMs: item.durationMs, waveform: [],
                width: item.width, height: item.height, url: nil,
                filename: item.filename.isEmpty ? nil : item.filename,
                encrypted: MessageAttachment.EncryptedRef(
                    blobID: item.attachmentID, fileKey: item.fileKey
                )
            )
        }
    }
}

/// Honest one-line words for a media message, shared by the inbox, the
/// long-press preview and VoiceOver, so a file never reads as a photo.
enum ChatMediaPreview {
    static func label(kinds: [MessageAttachmentKind], filename: String? = nil) -> String {
        guard let first = kinds.first else { return "Attachment" }
        if kinds.count > 1 {
            if kinds.allSatisfy({ $0 == .image }) { return "\(kinds.count) photos" }
            if kinds.allSatisfy({ $0 == .image || $0 == .video }) { return "\(kinds.count) photos and videos" }
            return "\(kinds.count) attachments"
        }
        switch first {
        case .image: return "Photo"
        case .video: return "Video"
        case .audio: return "Audio"
        case .pdf: return filename.map { "PDF · \($0)" } ?? "PDF"
        case .document: return filename ?? "File"
        case .unknown: return "Attachment"
        }
    }

    static func label(attachments: [MessageAttachment]) -> String {
        label(kinds: attachments.map(\.kind), filename: attachments.first?.filename)
    }
}

/// Account-scoped files for the chat pipeline. Staged plaintext and
/// decrypted plaintext live under Caches (never backed up), in a
/// directory named by a hash of the account id, with file protection,
/// and the whole tree is purged on an account change. Decrypted bytes
/// never enter the general image disk cache: the local image view
/// decodes from these files directly and keeps only pixels in memory.
enum ChatAttachmentFiles {
    nonisolated static var root: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("modula-chat-media", isDirectory: true)
    }

    nonisolated static func accountKey(_ accountID: String?) -> String {
        guard let accountID, !accountID.isEmpty else { return "unbound" }
        let digest = SHA256.hash(data: Data(accountID.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func directory(_ area: String, accountID: String?) -> URL {
        root.appendingPathComponent(accountKey(accountID), isDirectory: true)
            .appendingPathComponent(area, isDirectory: true)
    }

    nonisolated static func stagedURL(id: String, filename: String, accountID: String?) throws -> URL {
        let dir = directory("staged", accountID: accountID)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = URL(fileURLWithPath: filename).pathExtension
        let safeID = id.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        return dir.appendingPathComponent(ext.isEmpty ? safeID : "\(safeID).\(ext)")
    }

    /// Where one decrypted attachment lives. Keyed by the blob id, so
    /// the same envelope re-delivered on every receive pass finds the
    /// file it already decrypted instead of fetching again.
    nonisolated static func decryptedURL(blobID: String, filename: String?, mimeType: String, accountID: String?) -> URL {
        let dir = directory("decrypted", accountID: accountID)
        let safeID = blobID.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        let ext = filename.flatMap { URL(fileURLWithPath: $0).pathExtension.nilIfEmpty }
            ?? UTType(mimeType: mimeType)?.preferredFilenameExtension
            ?? "data"
        return dir.appendingPathComponent("\(safeID).\(ext)")
    }

    /// Plain chat downloads the person asked for (a video, a file).
    /// Account-scoped like the rest; the general Downloads index is
    /// not used, because chat provenance is blocked there by default
    /// and a private chat file must not surface in a shared list.
    nonisolated static func downloadedURL(attachmentID: String, filename: String?, mimeType: String, accountID: String?) -> URL {
        let dir = directory("downloaded", accountID: accountID)
        let safeID = attachmentID.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        let ext = filename.flatMap { URL(fileURLWithPath: $0).pathExtension.nilIfEmpty }
            ?? UTType(mimeType: mimeType)?.preferredFilenameExtension
            ?? "data"
        return dir.appendingPathComponent("\(safeID).\(ext)")
    }

    nonisolated static func writeProtected(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    nonisolated static func moveProtected(from source: URL, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: source, to: url)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }

    /// Streaming sha256, off the main actor: the upload contract checks
    /// it, and a 100 MiB video must not be read whole to prove it.
    nonisolated static func sha256(of url: URL) async -> String? {
        await Task.detached(priority: .userInitiated) {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            var hasher = SHA256()
            while let chunk = try? handle.read(upToCount: 1_024 * 1_024), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }

    /// Sign-out / account switch: staged plaintext, decrypted plaintext
    /// and chat downloads all go, including the pre-2026-12-14 voice
    /// files that sat unscoped in Caches under their envelope ids.
    nonisolated static func purgeAll() {
        try? FileManager.default.removeItem(at: root)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let legacy = (try? FileManager.default.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil)) ?? []
        for url in legacy where url.lastPathComponent.hasPrefix("e2ee-voice-") {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

/// The upload session an uploader created, handed back across its
/// sendable callback without a captured variable.
final class ChatUploadSessionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: (String, String)?
    func record(_ uploadID: String, _ attachmentID: String) {
        lock.lock(); stored = (uploadID, attachmentID); lock.unlock()
    }
    var value: (String, String)? {
        lock.lock(); defer { lock.unlock() }; return stored
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
