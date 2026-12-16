import Foundation
import Observation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import CryptoKit
import AVFoundation
import CoreTransferable
import ImageIO
import PDFKit

@MainActor @Observable
final class CreationStudioStore {
    var draft: CreationDraft
    var capabilities: CreationCapabilities
    var restoreCandidate: CreationDraft?
    var showRestorePrompt = false
    var showExitPrompt = false
    var publishError: String?
    var preparingMedia = false
    var uploadFraction: Double? {
        didSet {
            guard oldValue != uploadFraction else { return }
            // The real aggregate, in the island (2026-12-16); a no-op
            // when no publish session is up.
            ModulaToastCenter.shared.updateSession(id: "composer.publish", fraction: .some(uploadFraction))
        }
    }
    var altTextMediaID: String?
    var pasteLinkSuggestion: URL?
    var mentionSuggestions: [ModulaComposerMention] = []
    var hashtagSuggestions: [String] = []
    /// The studio editor, owned by the view: suggestions are read at its
    /// caret and applied to their token (I12). Weak and optional, so a
    /// store without a field on screen reads at the end as before.
    @ObservationIgnored weak var editorController: ModulaRichEditorController?
    /// The caret as of the last suggestion refresh, observed so the
    /// word-emoji rail follows a caret move and not only a text change.
    /// Nil is an untouched field, which reads as the end.
    private(set) var editorSelection: NSRange?
    private(set) var editorComposing = false
    @ObservationIgnored private var mentionToken: ModulaComposerToken?
    @ObservationIgnored private var hashtagToken: ModulaComposerToken?
    /// Local link/poll staging UI (text paths when structured kinds are off).
    var showsLocalLinkEditor = false
    var showsLocalPollEditor = false
    var composerTip: String?
    /// Set when the person changes the audience in this composer, so
    /// an otherwise empty draft still asks before changing identity.
    private(set) var audienceChangedByUser = false
    /// Live account/identity, supplied by the view from the app
    /// environment. The init default is the static context the store
    /// was opened with (unit tests); production always replaces it.
    @ObservationIgnored var identityContextProvider: @MainActor () -> ComposerIdentityContext

    private let drafts: DraftStore
    private let mediaStore: DraftMediaStore
    private let publisher: PublishingRepository
    private let uploader: MediaUploading
    private let client: GreenfieldClient?
    private var started = false
    private var mentionTask: Task<Void, Never>?
    private var hashtagTask: Task<Void, Never>?

    init(
        kind: CreationKind,
        accountID: String,
        originPath: String?,
        drafts: DraftStore,
        mediaStore: DraftMediaStore,
        publisher: PublishingRepository,
        uploader: MediaUploading,
        capabilities: CreationCapabilities,
        client: GreenfieldClient? = nil,
        actingActorId: String? = nil
    ) {
        self.drafts = drafts
        self.mediaStore = mediaStore
        self.publisher = publisher
        self.uploader = uploader
        self.capabilities = capabilities
        self.client = client
        let audience = drafts.lastAudience()
        var fresh = CreationDraft.fresh(kind: kind, accountID: accountID, audience: audience, originPath: originPath)
        // Company Pages §3.3: a fresh draft is composed under the
        // acting actor in force when the composer opens, and stays
        // keyed to it.
        fresh.actingActorId = actingActorId
        self.draft = fresh
        self.identityContextProvider = { ComposerIdentityContext(accountID: accountID, actorID: actingActorId) }
    }

    var validation: CreationValidation? {
        CreationValidator.problem(for: draft, capabilities: capabilities)
    }

    var canPublish: Bool { validation == nil && !draft.isPublishing && !preparingMedia }

    var publishHint: String? { validation?.accessibilityHint }

    var kindUnavailable: Bool {
        !capabilities.canPublish(draft.kind) && draft.kind != .post
    }

    var unavailableCopy: String {
        capabilities.unavailableReason[draft.kind] ?? "This creation type isn’t available yet."
    }

    func start() {
        guard !started else { return }
        started = true
        if let resume = drafts.pendingResumeID, let existing = drafts.creationDraft(id: resume), existing.hasContent {
            drafts.pendingResumeID = nil
            draft = existing
            draft.state = .editing
            return
        }
        drafts.pendingResumeID = nil
        if let latest = drafts.latestPostDraft(), latest.hasContent {
            let candidate = latest.asCreationDraft(fallbackAccount: draft.accountID)
            if candidate.kind == draft.kind || draft.kind == .post {
                restoreCandidate = candidate
                showRestorePrompt = true
            }
        }
    }

    func continueDraft() {
        if let restoreCandidate {
            draft = restoreCandidate
            draft.state = .editing
        }
        restoreCandidate = nil
        showRestorePrompt = false
    }

    func startNew() {
        // I05: starting new is not deleting. This used to discard the
        // restore candidate — by definition the person's latest draft,
        // local media and synced server copy included, with no undo and no
        // wording that said so. The draft stays in Drafts, where Discard is
        // separately named and confirmed; the fresh draft below has its own
        // id, so typing in it can never overwrite the kept one. Leaving the
        // new composer empty means the kept draft is offered again next
        // time, which is true: it is still unfinished.
        restoreCandidate = nil
        showRestorePrompt = false
        var fresh = CreationDraft.fresh(
            kind: draft.kind,
            accountID: draft.accountID,
            audience: drafts.lastAudience(),
            originPath: draft.originPath
        )
        fresh.actingActorId = draft.actingActorId
        draft = fresh
    }

    func textChanged(_ value: String) {
        draft.text = value
        draft.mentions = CreationEntityParser.mentions(in: value)
        draft.topics = CreationEntityParser.topics(in: value)
        draft.state = .editing
        persist()
        refreshSuggestions(for: value)
    }

    func handlePaste(_ value: String) {
        textChanged(value)
        if capabilities.linkPreview || capabilities.linkPost,
           let url = CreationEntityParser.firstURL(in: value) {
            pasteLinkSuggestion = url
        }
    }

    func refreshSuggestions(for text: String) {
        // I12: the token at the caret, kept with its range and draft. No
        // query while an IME composition is active.
        let selection = editorController?.knownSelection
            ?? NSRange(location: (text as NSString).length, length: 0)
        let composing = editorController?.hasMarkedText == true
        editorSelection = editorController?.knownSelection
        editorComposing = composing
        mentionToken = composing ? nil : ModulaCaretText.mentionToken(in: text, selection: selection)
        hashtagToken = composing ? nil : ModulaCaretText.hashtagToken(in: text, selection: selection)
        if capabilities.mentionsLookup {
            updateMentionQuery(mentionToken?.query)
        } else {
            mentionSuggestions = []
        }
        if capabilities.topicsLookup {
            updateHashtagQuery(hashtagToken?.query)
        } else {
            hashtagSuggestions = []
        }
    }

    /// The word the caret has just finished, for the word-emoji rail:
    /// never the last word of the whole draft while the person is
    /// editing in the middle of it, and nothing while an IME
    /// composition owns the field.
    var emojiSuggestionWord: String? {
        editorComposing ? nil : ModulaCaretText.wordEndingAtCaret(in: draft.text, selection: editorSelection)
    }

    /// Replace a suggestion's token, or drop the suggestion: a draft that
    /// moved on while the rail was showing is never rewritten at the end.
    /// The editor commit runs textChanged through the binding, so only the
    /// no-editor path reports the change itself.
    private func applySuggestion(_ token: ModulaComposerToken?, word: String) -> Bool {
        guard let token, editorController?.hasMarkedText != true else { return false }
        if let editorController, editorController.apply(token, word: word) { return true }
        guard let edit = ModulaCaretText.replacing(token, with: word, in: draft.text),
              let range = Range(edit.range, in: draft.text) else { return false }
        draft.text.replaceSubrange(range, with: edit.replacement)
        textChanged(draft.text)
        return true
    }

    func updateMentionQuery(_ query: String?) {
        mentionTask?.cancel()
        guard let client, let query, !query.isEmpty else {
            mentionSuggestions = []
            return
        }
        mentionTask = Task { [client] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let escaped = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
            guard let value = try? await client.json("GET", path: "/v1/search?q=\(escaped)&entityType=profile&limit=6") else { return }
            let people = DiscoverPayloadDecoder.searchPage(from: value).results.compactMap(\.person)
            guard !Task.isCancelled else { return }
            mentionSuggestions = people.map {
                ModulaComposerMention(id: $0.id, handle: $0.handle, displayName: $0.displayName, avatarURL: $0.avatarURL)
            }
        }
    }

    func updateHashtagQuery(_ query: String?) {
        hashtagTask?.cancel()
        guard let client, let query, !query.isEmpty else {
            hashtagSuggestions = []
            return
        }
        hashtagTask = Task { [client] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let escaped = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
            guard let value = try? await client.authenticatedJSON("GET", path: "/v1/hashtags/suggest?q=\(escaped)") else { return }
            guard !Task.isCancelled else { return }
            hashtagSuggestions = (value["items"]?.array ?? []).compactMap { $0["tag"]?.string }.filter { $0 != query.lowercased() }
        }
    }

    func applyMention(_ mention: ModulaComposerMention) {
        if applySuggestion(mentionToken, word: "@\(mention.handle)") {
            HapticEngine.shared.play(.selection)
        }
        mentionToken = nil
        mentionSuggestions = []
    }

    func applyHashtag(_ tag: String) {
        if applySuggestion(hashtagToken, word: "#\(tag)") {
            HapticEngine.shared.play(.selection)
        }
        hashtagToken = nil
        hashtagSuggestions = []
    }

    /// Inserts a URL into post text without switching to the unavailable `.link` kind.
    func insertLinkAsText(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let prefix = draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "\n"
        draft.text += "\(prefix)\(trimmed)"
        showsLocalLinkEditor = false
        textChanged(draft.text)
        composerTip = "Link added."
        HapticEngine.shared.play(.lightImpact)
    }

    func insertPollAsText(_ body: String) {
        let prefix = draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "\n\n"
        draft.text += "\(prefix)\(body)"
        showsLocalPollEditor = false
        draft.poll = nil
        if draft.kind == .poll { draft.kind = .post }
        textChanged(draft.text)
        composerTip = "Poll inserted as text. Native polls aren’t on SocialPost yet."
        HapticEngine.shared.play(.lightImpact)
    }

    // MARK: - Attachment capacity (one policy, every path)

    /// Slots left in this draft, or `nil` when it is uncapped. The
    /// picker is handed this number, but the store is the authority:
    /// camera, files, voice notes and panel picks never pass through
    /// a picker count, so every attach path below checks here first.
    var remainingMediaSlots: Int? {
        capabilities.remainingMediaSlots(existingCount: draft.media.count)
    }

    private var hasMediaCapacity: Bool { remainingMediaSlots != 0 }

    /// Why this draft can take nothing more, or `nil` while it can.
    /// The media stage, the dock and the refusal below all read it.
    var mediaCapacityNotice: CreationMediaCapacityNotice? {
        capabilities.mediaCapacityNotice(existingCount: draft.media.count)
    }

    private func newAttachOutcome() -> CreationAttachOutcome {
        CreationAttachOutcome(limit: capabilities.mediaLimit)
    }

    /// One message for the whole action, or none when everything was
    /// added. An unrelated earlier error is never cleared by success.
    /// `reporting: false` is for a per-item call inside a larger pick
    /// that reports its own aggregate: no intermediate per-item
    /// message is published for the aggregate to replace.
    func reportAttachOutcome(_ outcome: CreationAttachOutcome, reporting: Bool = true) {
        guard reporting else { return }
        if let message = outcome.message { publishError = message }
    }

    /// Preflight for one picked item whose bytes are not on the phone
    /// yet -- a GIF, a panel pick. A full or zero-limit draft gets
    /// the same outcome the store would have reported after the
    /// download, before any network work is paid for; the attach
    /// itself still rechecks, because another attach can take the
    /// slot while the download waits. True means refused, do not load.
    func refuseSingleAttachIfFull() -> Bool {
        guard !hasMediaCapacity else { return false }
        var outcome = newAttachOutcome()
        outcome.skippedForCapacity = 1
        reportAttachOutcome(outcome)
        return true
    }

    /// Preflight before capture, picking or recording starts, when no
    /// item exists yet to count in an outcome: the refusal is the
    /// shared capacity notice, true at the limit and over it, instead
    /// of a doomed camera, picker or voice note. True means refused.
    func refuseAttachStartIfFull() -> Bool {
        guard let notice = mediaCapacityNotice else { return false }
        publishError = notice.message + " Your draft is safe."
        return true
    }

    /// The last gate, with no suspension between the check and the
    /// append: two attach actions can interleave at their awaits, so
    /// room seen before preparing an item is not room guaranteed at
    /// append time. A refused import is deleted again, never left as
    /// an orphan file no draft references.
    private func appendIfCapacity(_ media: CreationMedia, outcome: inout CreationAttachOutcome) -> Bool {
        guard hasMediaCapacity else {
            mediaStore.remove(media)
            outcome.skippedForCapacity += 1
            return false
        }
        draft.media.append(media)
        outcome.added += 1
        return true
    }

    @discardableResult
    func attachCameraImage(_ image: UIImage, reportsOutcome: Bool = true) async -> CreationAttachOutcome {
        var outcome = newAttachOutcome()
        guard capabilities.photoPost || capabilities.carouselPost else { return outcome }
        // Capacity before the JPEG encode: a full draft costs no work.
        guard hasMediaCapacity else {
            outcome.skippedForCapacity = 1
            reportAttachOutcome(outcome, reporting: reportsOutcome)
            return outcome
        }
        let quality = ModulaPreferences.highResolutionUploads ? 0.92 : 0.86
        guard let data = image.jpegData(compressionQuality: quality) else {
            outcome.failed = 1
            reportAttachOutcome(outcome, reporting: reportsOutcome)
            return outcome
        }
        return await attachCapturedPhoto(data, mimeType: "image/jpeg", reportsOutcome: reportsOutcome)
    }

    @discardableResult
    func attachCameraVideo(_ url: URL, reportsOutcome: Bool = true) async -> CreationAttachOutcome {
        var outcome = newAttachOutcome()
        guard hasMediaCapacity else {
            outcome.skippedForCapacity = 1
            reportAttachOutcome(outcome, reporting: reportsOutcome)
            return outcome
        }
        preparingMedia = true
        defer { preparingMedia = false }
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            let mimeType = "video/quicktime"
            guard CreationAttachmentPolicy.accepts(mimeType: mimeType, byteCount: values.fileSize ?? 0) else {
                outcome.unsupported = 1
                reportAttachOutcome(outcome, reporting: reportsOutcome)
                return outcome
            }
            let asset = AVURLAsset(url: url)
            let duration = try? await asset.load(.duration).seconds
            let naturalSize = try? await asset.loadTracks(withMediaType: .video).first?.load(.naturalSize)
            let media = try mediaStore.importFile(
                at: url,
                accountID: draft.accountID,
                kind: .video,
                mimeType: mimeType,
                originalFilename: "Camera.mov",
                width: naturalSize.map { Int(abs($0.width)) },
                height: naturalSize.map { Int(abs($0.height)) },
                duration: duration
            )
            if appendIfCapacity(media, outcome: &outcome) {
                if draft.kind == .post { draft.kind = .video }
                HapticEngine.shared.play(.lightImpact)
                persist()
            }
        } catch {
            outcome.failed = 1
        }
        reportAttachOutcome(outcome, reporting: reportsOutcome)
        return outcome
    }

    func acceptPastedLink() {
        guard let url = pasteLinkSuggestion else { return }
        draft.link = LinkDraft(
            urlString: url.absoluteString,
            title: nil,
            description: nil,
            domain: url.host,
            imageURLString: nil,
            previewFromServer: false
        )
        if draft.kind == .post { draft.kind = .link }
        pasteLinkSuggestion = nil
        persist()
        HapticEngine.shared.play(.lightImpact)
    }

    func dismissPastedLink() {
        pasteLinkSuggestion = nil
    }

    func setAudience(_ audience: AudienceSelection) {
        if audience != draft.audience { audienceChangedByUser = true }
        draft.audience = audience
        drafts.rememberAudience(audience)
        persist()
        HapticEngine.shared.play(.selection)
    }

    /// Find 402: deliberately not remembered as a default. A reply
    /// limit is a per-post choice; silently carrying "No one" into the
    /// next post would close replies the person never closed. The
    /// draft itself persists it, so reopening this draft keeps it.
    func setReplyPermission(_ permission: ReplyPermissionSelection) {
        draft.replyPermission = permission
        persist()
        HapticEngine.shared.play(.selection)
    }

    /// Uploads above this size wait for Wi‑Fi when the user prefers it.
    nonisolated static let largeUploadThreshold: Int64 = 25 * 1_024 * 1_024

    nonisolated static func shouldWaitForWiFi(
        pendingBytes: Int64,
        prefersWiFi: Bool = ModulaPreferences.preferWiFiForUploads,
        expensiveNetwork: Bool = NetworkConditions.shared.isExpensive
    ) -> Bool {
        prefersWiFi && expensiveNetwork && pendingBytes > largeUploadThreshold
    }

    /// Settings → Media → Images. Photos are re-encoded (EXIF orientation applied)
    /// so location and camera metadata stay on the device, with two named
    /// exceptions that return nil (the caller keeps the file as it is): GIFs,
    /// and kept originals while high-resolution uploads are on. Videos never
    /// come through here and are copied as they are. A re-encode failure
    /// THROWS and every caller must fail closed — the photo is not added —
    /// never fall back to the original data. "Prefer high-resolution
    /// uploads" (off, or Data saver on) caps size.
    nonisolated static func preparePhotoForUpload(
        _ data: Data, type: UTType,
        keepOriginal: Bool = ModulaPreferences.keepOriginalPhotoData,
        highResolution: Bool = ModulaPreferences.highResolutionUploads
    ) async throws -> (data: Data, mimeType: String, fileExtension: String)? {
        if type.conforms(to: .gif) { return nil }
        if keepOriginal && highResolution { return nil }
        let prepared = try await MediaPreparation.jpegFitting(
            data,
            maxBytes: highResolution ? 14_000_000 : 1_800_000,
            maxPixel: highResolution ? 4_096 : 2_048,
            minPixel: highResolution ? 2_048 : 1_440
        )
        return (prepared.data, prepared.mimeType, "jpg")
    }

    @discardableResult
    func attachImages(_ items: [PhotosPickerItem]) async -> CreationAttachOutcome {
        var outcome = newAttachOutcome()
        guard capabilities.photoPost || capabilities.storyPhoto || capabilities.carouselPost else { return outcome }
        preparingMedia = true
        defer { preparingMedia = false }
        for (index, item) in items.enumerated() {
            // Capacity before loading or re-encoding: media that can
            // never publish costs no work, and the rest of the pick
            // is counted, not silently dropped. A failure below does
            // not end the pick -- later items can still fill the slot.
            guard hasMediaCapacity else {
                outcome.skippedForCapacity += items.count - index
                break
            }
            guard var data = try? await item.loadTransferable(type: Data.self) else {
                outcome.failed += 1
                continue
            }
            do {
                let type = item.supportedContentTypes.first(where: { $0.conforms(to: .image) }) ?? .jpeg
                var mimeType = type.preferredMIMEType ?? "image/jpeg"
                var fileExtension = type.preferredFilenameExtension ?? "jpg"
                // Fail closed (#677): a re-encode failure throws into
                // the catch below and the photo is not added, rather
                // than uploading the original with its metadata.
                if let prepared = try await Self.preparePhotoForUpload(data, type: type) {
                    data = prepared.data
                    mimeType = prepared.mimeType
                    fileExtension = prepared.fileExtension
                }
                guard CreationAttachmentPolicy.accepts(mimeType: mimeType, byteCount: data.count) else {
                    outcome.unsupported += 1
                    continue
                }
                let dimensions = Self.imageDimensions(data)
                let payload = data
                let payloadMimeType = mimeType
                let payloadFilename = "Photo.\(fileExtension)"
                let media = try await Task.detached(priority: .userInitiated) { [mediaStore, accountID = draft.accountID] in
                    try mediaStore.importData(
                        payload, accountID: accountID, kind: .image,
                        mimeType: payloadMimeType,
                        originalFilename: payloadFilename,
                        width: dimensions?.0, height: dimensions?.1
                    )
                }.value
                if appendIfCapacity(media, outcome: &outcome) {
                    if draft.kind == .post { draft.kind = draft.media.count > 1 ? .carousel : .photo }
                    HapticEngine.shared.play(.lightImpact)
                }
            } catch {
                outcome.failed += 1
            }
        }
        reportAttachOutcome(outcome)
        persist()
        return outcome
    }

    /// A photo taken with the composer camera (Settings → Camera decides format/save).
    @discardableResult
    func attachCapturedPhoto(_ captured: Data, mimeType capturedMimeType: String, reportsOutcome: Bool = true) async -> CreationAttachOutcome {
        var outcome = newAttachOutcome()
        guard capabilities.photoPost || capabilities.carouselPost else { return outcome }
        guard hasMediaCapacity else {
            outcome.skippedForCapacity = 1
            reportAttachOutcome(outcome, reporting: reportsOutcome)
            return outcome
        }
        preparingMedia = true
        defer { preparingMedia = false }
        let type: UTType = capturedMimeType == "image/heic" ? .heic : .jpeg
        var data = captured
        var mimeType = capturedMimeType
        var fileExtension = type.preferredFilenameExtension ?? "jpg"
        do {
            // Fail closed (#677), as in attachImages.
            if let prepared = try await Self.preparePhotoForUpload(data, type: type) {
                data = prepared.data
                mimeType = prepared.mimeType
                fileExtension = prepared.fileExtension
            }
        } catch {
            outcome.failed = 1
            reportAttachOutcome(outcome, reporting: reportsOutcome)
            return outcome
        }
        guard CreationAttachmentPolicy.accepts(mimeType: mimeType, byteCount: data.count) else {
            outcome.unsupported = 1
            reportAttachOutcome(outcome, reporting: reportsOutcome)
            return outcome
        }
        let dimensions = Self.imageDimensions(data)
        let payload = data
        let payloadMimeType = mimeType
        let payloadFilename = "Camera.\(fileExtension)"
        do {
            let media = try await Task.detached(priority: .userInitiated) { [mediaStore, accountID = draft.accountID] in
                try mediaStore.importData(
                    payload, accountID: accountID, kind: .image,
                    mimeType: payloadMimeType,
                    originalFilename: payloadFilename,
                    width: dimensions?.0, height: dimensions?.1
                )
            }.value
            if appendIfCapacity(media, outcome: &outcome) {
                if draft.kind == .post { draft.kind = draft.media.count > 1 ? .carousel : .photo }
                HapticEngine.shared.play(.lightImpact)
            }
        } catch {
            outcome.failed = 1
        }
        reportAttachOutcome(outcome, reporting: reportsOutcome)
        persist()
        return outcome
    }

    @discardableResult
    func attachVideos(_ items: [PhotosPickerItem]) async -> CreationAttachOutcome {
        var outcome = newAttachOutcome()
        guard capabilities.videoPost else { return outcome }
        preparingMedia = true
        defer { preparingMedia = false }
        for (index, item) in items.enumerated() {
            guard hasMediaCapacity else {
                outcome.skippedForCapacity += items.count - index
                break
            }
            guard let picked = try? await item.loadTransferable(type: CreationPickedVideo.self) else {
                outcome.failed += 1
                continue
            }
            defer { try? FileManager.default.removeItem(at: picked.url) }
            do {
                let type = item.supportedContentTypes.first(where: { $0.conforms(to: .movie) }) ?? .mpeg4Movie
                let mimeType = type.preferredMIMEType ?? "video/mp4"
                let values = try picked.url.resourceValues(forKeys: [.fileSizeKey])
                let byteCount = values.fileSize ?? 0
                guard CreationAttachmentPolicy.accepts(mimeType: mimeType, byteCount: byteCount) else {
                    outcome.unsupported += 1
                    continue
                }
                let asset = AVURLAsset(url: picked.url)
                let duration = try? await asset.load(.duration).seconds
                let naturalSize = try? await asset.loadTracks(withMediaType: .video).first?.load(.naturalSize)
                let media = try mediaStore.importFile(
                        at: picked.url, accountID: draft.accountID, kind: .video,
                        mimeType: mimeType,
                        originalFilename: "Video.\(type.preferredFilenameExtension ?? "mp4")",
                        width: naturalSize.map { Int(abs($0.width)) },
                        height: naturalSize.map { Int(abs($0.height)) },
                        duration: duration
                )
                if appendIfCapacity(media, outcome: &outcome), draft.kind == .post {
                    draft.kind = .video
                }
            } catch {
                outcome.failed += 1
            }
        }
        reportAttachOutcome(outcome)
        persist()
        return outcome
    }

    @discardableResult
    func attachFiles(_ urls: [URL]) async -> CreationAttachOutcome {
        var outcome = newAttachOutcome()
        preparingMedia = true
        defer { preparingMedia = false }
        for (index, source) in urls.enumerated() {
            // No silent prefix truncation: files past the limit are
            // counted and named in the one outcome message, and a
            // bad file earlier in the pick never blocks a good one
            // later from taking the slot.
            guard hasMediaCapacity else {
                outcome.skippedForCapacity += urls.count - index
                break
            }
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            do {
                let values = try source.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey, .nameKey])
                let type = values.contentType ?? UTType(filenameExtension: source.pathExtension) ?? .data
                let mimeType = type.preferredMIMEType ?? "application/octet-stream"
                guard CreationAttachmentPolicy.accepts(mimeType: mimeType, byteCount: values.fileSize ?? 0) else {
                    outcome.unsupported += 1
                    continue
                }
                let kind: CreationMedia.Kind
                if type.conforms(to: .pdf) { kind = .pdf }
                else if type.conforms(to: .audio) { kind = .audio }
                else if type.conforms(to: .movie) { kind = .video }
                else if type.conforms(to: .image) { kind = .image }
                else { kind = .document }
                let pageCount = kind == .pdf ? PDFDocument(url: source)?.pageCount : nil
                let duration: TimeInterval?
                if kind == .audio || kind == .video {
                    duration = try? await AVURLAsset(url: source).load(.duration).seconds
                } else { duration = nil }
                let media = try mediaStore.importFile(
                    at: source, accountID: draft.accountID, kind: kind,
                    mimeType: mimeType,
                    originalFilename: values.name ?? source.lastPathComponent,
                    duration: duration, pageCount: pageCount
                )
                _ = appendIfCapacity(media, outcome: &outcome)
            } catch {
                outcome.failed += 1
            }
        }
        reportAttachOutcome(outcome)
        persist()
        return outcome
    }

    func rotateMedia(_ id: String) async {
        guard let index = draft.media.firstIndex(where: { $0.id == id }) else { return }
        let item = draft.media[index]
        guard let data = try? mediaStore.read(item) else { return }
        preparingMedia = true
        defer { preparingMedia = false }
        do {
            let prepared = try await MediaPreparation.rotatedJPEG(data, quarterTurns: 1)
            var rotated = try mediaStore.importJPEG(
                prepared.data,
                accountID: draft.accountID,
                id: item.id,
                width: prepared.width,
                height: prepared.height
            )
            rotated.altText = item.altText
            rotated.sensitive = item.sensitive
            if item.filename != rotated.filename { mediaStore.remove(item) }
            draft.media[index] = rotated
            persist()
        } catch {
            publishError = "Couldn't rotate that photo."
        }
    }

    /// Find 167: apply on-device redaction to one local still. Nil on
    /// success, otherwise what to tell the user with the editor still open
    /// and the draft untouched. Fail-closed throughout: no fallback to
    /// the original bytes, eligibility re-checked after the flatten (an
    /// upload may have started meanwhile), the account re-checked too,
    /// and no suspension between that re-validation and the swap.
    func redactMedia(
        _ id: String,
        boxes: [RedactionBox],
        currentAccountID: @MainActor () -> String?
    ) async -> String? {
        guard let item = draft.media.first(where: { $0.id == id }) else {
            return "That photo is no longer in this draft."
        }
        let kind = draft.kind
        let accountID = draft.accountID
        let maxPixel: CGFloat = ModulaPreferences.highResolutionUploads ? 4096 : 2048
        preparingMedia = true
        defer { preparingMedia = false }
        do {
            try ImageRedaction.ensureCurrent(expected: accountID, current: currentAccountID())
            let prepared = try await Task.detached(priority: .userInitiated) { [mediaStore] in
                try ImageRedaction.prepare(
                    media: item, draftKind: kind, boxes: boxes,
                    mediaStore: mediaStore, maxPixel: maxPixel
                )
            }.value
            try ImageRedaction.ensureCurrent(expected: accountID, current: currentAccountID())
            guard draft.accountID == accountID,
                  let index = draft.media.firstIndex(where: { $0.id == id }) else {
                return "That photo is no longer in this draft."
            }
            let live = draft.media[index]
            if let refusal = ImageRedaction.refusal(media: live, draftKind: draft.kind) {
                throw ImageRedactionError.refused(refusal)
            }
            let redacted = try ImageRedaction.commit(
                replacing: live, prepared: prepared, accountID: accountID, mediaStore: mediaStore
            )
            draft.media[index] = redacted
            draft.accessibility.altTextByMediaID[live.id] = nil
            if !redacted.altText.isEmpty {
                draft.accessibility.altTextByMediaID[redacted.id] = redacted.altText
            }
            persist(debounce: false)
            return nil
        } catch ImageRedactionError.refused(.alreadyUploaded) {
            return "This photo has already started uploading, so the original may have reached the server. Remove it and add it again to redact it first."
        } catch ImageRedactionError.accountChanged {
            return "The account changed while you were editing, so nothing was applied."
        } catch ImageRedactionError.noBoxes {
            return "Add at least one cover first."
        } catch {
            return "The redacted photo could not be made, so your draft is unchanged and nothing was uploaded."
        }
    }

    func setAltText(_ id: String, text: String) {
        guard let index = draft.media.firstIndex(where: { $0.id == id }) else { return }
        draft.media[index].altText = text
        draft.accessibility.altTextByMediaID[id] = text
        persist()
    }

    func moveMedia(id: String, earlier: Bool) {
        guard let index = draft.media.firstIndex(where: { $0.id == id }) else { return }
        let target = earlier ? index - 1 : index + 1
        guard draft.media.indices.contains(target) else { return }
        draft.media.swapAt(index, target)
        persist()
        HapticEngine.shared.play(.drop)
    }

    func removeMedia(_ id: String) {
        let removed = draft.media.filter { $0.id == id }
        draft.media.removeAll { $0.id == id }
        mediaStore.remove(ids: [id], from: removed)
        if draft.media.isEmpty, draft.kind == .photo || draft.kind == .carousel {
            draft.kind = .post
        }
        persist()
        HapticEngine.shared.play(.warning)
    }

    func reorderMedia(from source: IndexSet, to destination: Int) {
        draft.media.move(fromOffsets: source, toOffset: destination)
        persist()
        HapticEngine.shared.play(.drop)
    }

    func setLinkURL(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            draft.link = nil
            if draft.kind == .link { draft.kind = .post }
        } else {
            draft.link = LinkDraft(
                urlString: trimmed,
                title: draft.link?.title,
                description: draft.link?.description,
                domain: URL(string: trimmed)?.host,
                imageURLString: nil,
                previewFromServer: false
            )
            // Only switch kind when structured link posts are publishable.
            if capabilities.linkPost, draft.kind == .post { draft.kind = .link }
        }
        persist()
    }

    func setPoll(_ poll: PollDraft) {
        draft.poll = poll
        if capabilities.pollPost, draft.media.isEmpty {
            draft.kind = .poll
        }
        persist()
    }

    func clearPoll() {
        draft.poll = nil
        if draft.kind == .poll { draft.kind = .post }
        persist()
    }

    func persist(debounce: Bool = true) {
        guard !draft.accountID.isEmpty, draft.state != .published, draft.state != .discarded else { return }
        drafts.upsertCreation(draft, debounce: debounce)
    }

    /// P13: schedule this draft for `date`, or clear the schedule to post now.
    /// The date is persisted with the draft, so a scheduled draft survives the
    /// app closing before it is scheduled.
    func setScheduledDate(_ date: Date) {
        draft.scheduledAt = date
        draft.lastEdited = Date()
        persist()
        HapticEngine.shared.play(.selection)
    }

    func clearScheduledDate() {
        draft.scheduledAt = nil
        draft.lastEdited = Date()
        persist()
        HapticEngine.shared.play(.selection)
    }

    func flush() {
        persist(debounce: false)
        drafts.flush()
    }

    func discard() {
        drafts.discardPost(id: draft.id)
        draft.state = .discarded
        HapticEngine.shared.play(.warning)
    }

    func requestExit() -> CreationExitDecision {
        if draft.hasContent {
            showExitPrompt = true
            return .prompt
        }
        return .dismiss
    }

    @discardableResult
    func saveAndExit() -> Bool {
        persist(debounce: false)
        showExitPrompt = false
        guard drafts.flush() else {
            publishError = drafts.saveError
            return false
        }
        return true
    }

    /// Identity snapshot taken at the publish tap and revalidated
    /// after every await, so a switch, account change or draft swap
    /// during upload can never send this draft under another name.
    private struct BoundIdentity {
        var draftID: String
        var accountID: String
        var actorID: String?
    }

    private func boundIdentity(scheduled: Bool) -> BoundIdentity? {
        if let problem = ComposerIdentityGuard.problem(for: draft, context: identityContextProvider(), scheduled: scheduled) {
            publishError = problem.message
            return nil
        }
        return BoundIdentity(draftID: draft.id, accountID: draft.accountID, actorID: draft.actingActorId)
    }

    private func stillBound(_ bound: BoundIdentity, scheduled: Bool) -> Bool {
        guard draft.id == bound.draftID, draft.accountID == bound.accountID,
              ComposerIdentitySwitchRules.normalised(draft.actingActorId) == ComposerIdentitySwitchRules.normalised(bound.actorID),
              ComposerIdentityGuard.problem(for: draft, context: identityContextProvider(), scheduled: scheduled) == nil
        else {
            publishError = ComposerIdentityGuard.Problem.identityChanged.message
            draft.state = .editing
            uploadFraction = nil
            persist(debounce: false)
            return false
        }
        return true
    }

    func publish() async -> SocialPost? {
        if let problem = validation {
            publishError = problem.accessibilityHint
            return nil
        }
        guard let bound = boundIdentity(scheduled: false) else { return nil }
        // Settings → Network → "Prefer Wi‑Fi for large uploads".
        let pendingBytes = draft.media.filter { $0.remoteAttachmentID == nil }.reduce(Int64(0)) { $0 + Int64($1.byteCount ?? 0) }
        if Self.shouldWaitForWiFi(pendingBytes: pendingBytes) {
            publishError = "Waiting for Wi‑Fi. This upload is large and “Prefer Wi‑Fi for large uploads” is on (Settings → Network). Your draft is saved."
            HapticEngine.shared.play(.warning)
            persist(debounce: false)
            return nil
        }
        // Publishing in the island: the real aggregate upload fraction
        // while media uploads, indeterminate for the publish itself.
        let islandToken = ModulaToastCenter.shared.beginSession(
            id: "composer.publish",
            title: draft.media.isEmpty ? "Publishing" : "Uploading",
            symbol: "paperplane")
        defer { ModulaToastCenter.shared.endSession(id: "composer.publish", token: islandToken) }
        do {
            HapticEngine.shared.play(.confirmation)
            // P6: the server requires post text unless media is attached, and the poll
            // question is the post text in Greenfield's model — use it when the body
            // is empty, so a bare poll still publishes on both publish paths.
            if draft.trimmedText.isEmpty, let question = draft.poll?.question.trimmingCharacters(in: .whitespacesAndNewlines), !question.isEmpty {
                draft.text = question
            }
            if !draft.media.isEmpty {
                draft.state = .uploading
                persist(debounce: false)
                try await uploadPendingMedia()
            }
            guard stillBound(bound, scheduled: false) else { return nil }
            draft.state = .publishing
            ModulaToastCenter.shared.updateSession(id: "composer.publish", title: "Publishing")
            uploadFraction = nil
            persist(debounce: false)
            var toPublish = draft
            toPublish.id = bound.draftID
            toPublish.accountID = bound.accountID
            toPublish.actingActorId = bound.actorID
            var post = try await drafts.publish(toPublish, fallback: publisher)
            do {
                post = try await attachPollIfNeeded(to: post)
            } catch {
                // The post is already live; only the poll failed. Fail the publish so
                // Retry re-runs it — the post re-POST dedupes on its idempotency key and
                // the poll create tolerates the 409 of a poll that landed after a lost response.
                draft.state = .failed
                persist(debounce: false)
                publishError = "Your post is live, but the poll didn't attach. Retry to add it."
                HapticEngine.shared.play(.failure)
                return nil
            }
            draft.state = .published
            publishError = nil
            HapticEngine.shared.play(.success)
            // Only fires if the account had no posts when first seen (see CelebrationCenter).
            CelebrationCenter.shared.reach(.firstPost)
            return post
        } catch is CancellationError {
            uploadFraction = nil
            resetActiveUploads(to: .cancelled, message: nil)
            draft.state = .cancelled
            persist(debounce: false)
            return nil
        } catch MediaUploadError.cancelled {
            uploadFraction = nil
            resetActiveUploads(to: .cancelled, message: nil)
            draft.state = .cancelled
            persist(debounce: false)
            return nil
        } catch where Task.isCancelled {
            uploadFraction = nil
            resetActiveUploads(to: .cancelled, message: nil)
            draft.state = .cancelled
            persist(debounce: false)
            return nil
        } catch let api as APIError where api == .unauthenticated {
            resetActiveUploads(to: .failed, message: "Sign in required")
            draft.state = .failed
            persist(debounce: false)
            publishError = "Sign in to publish. Your draft is safe."
            HapticEngine.shared.play(.failure)
            return nil
        } catch let sync as DraftSyncError {
            resetActiveUploads(to: .failed, message: "Sync required")
            draft.state = .failed
            persist(debounce: false)
            publishError = queuedMessage(for: sync) ?? sync.localizedDescription
            HapticEngine.shared.play(.failure)
            return nil
        } catch let api as APIError {
            resetActiveUploads(to: .failed, message: "Sync required")
            draft.state = .failed
            persist(debounce: false)
            publishError = queuedMessage(for: api) ?? Self.publishFailureMessage(api)
            HapticEngine.shared.play(.failure)
            return nil
        } catch {
            resetActiveUploads(to: .failed, message: "Upload failed")
            draft.state = .failed
            persist(debounce: false)
            publishError = queuedMessage(for: error) ?? Self.publishKeptDraftMessage
            ModulaLog.app.error("create.publish.failed diagnostic=\(String(describing: error), privacy: .private)")
            HapticEngine.shared.play(.failure)
            return nil
        }
    }

    /// P13: creates a scheduled post from this draft. Mirrors `publish()` (Wi-Fi
    /// guard, media upload, failure handling) but goes straight through the
    /// publisher instead of the draft-sync publish path: the scheduled post is a
    /// server object of its own, and the local draft is discarded once it exists.
    /// The returned post is pending — it must NOT be ingested into Home/Profile
    /// feeds like a published post.
    func schedulePost() async -> ScheduledPost? {
        if let problem = validation {
            publishError = problem.accessibilityHint
            return nil
        }
        guard draft.scheduledAt != nil else {
            publishError = "Choose a date and time to schedule this post."
            return nil
        }
        guard let bound = boundIdentity(scheduled: true) else { return nil }
        let pendingBytes = draft.media.filter { $0.remoteAttachmentID == nil }.reduce(Int64(0)) { $0 + Int64($1.byteCount ?? 0) }
        if Self.shouldWaitForWiFi(pendingBytes: pendingBytes) {
            publishError = "Waiting for Wi‑Fi. This upload is large and “Prefer Wi‑Fi for large uploads” is on (Settings → Network). Your draft is saved."
            HapticEngine.shared.play(.warning)
            persist(debounce: false)
            return nil
        }
        // Whether the schedule request itself was reached decides what a
        // failure may claim: an upload failure is a known not-scheduled, a
        // 5xx after this point is not.
        var scheduleRequestReached = false
        do {
            HapticEngine.shared.play(.confirmation)
            if !draft.media.isEmpty {
                draft.state = .uploading
                persist(debounce: false)
                try await uploadPendingMedia()
            }
            guard stillBound(bound, scheduled: true) else { return nil }
            draft.state = .publishing
            uploadFraction = nil
            persist(debounce: false)
            scheduleRequestReached = true
            var toSchedule = draft
            toSchedule.id = bound.draftID
            toSchedule.accountID = bound.accountID
            toSchedule.actingActorId = bound.actorID
            let scheduled = try await publisher.schedule(toSchedule)
            drafts.markPublished(id: draft.id)
            draft.state = .published
            publishError = nil
            HapticEngine.shared.play(.success)
            return scheduled
        } catch is CancellationError {
            uploadFraction = nil
            resetActiveUploads(to: .cancelled, message: nil)
            draft.state = .cancelled
            persist(debounce: false)
            return nil
        } catch MediaUploadError.cancelled {
            uploadFraction = nil
            resetActiveUploads(to: .cancelled, message: nil)
            draft.state = .cancelled
            persist(debounce: false)
            return nil
        } catch where Task.isCancelled {
            uploadFraction = nil
            resetActiveUploads(to: .cancelled, message: nil)
            draft.state = .cancelled
            persist(debounce: false)
            return nil
        } catch let api as APIError where api == .unauthenticated {
            resetActiveUploads(to: .failed, message: "Sign in required")
            draft.state = .failed
            persist(debounce: false)
            publishError = "Sign in to schedule. Your draft is safe."
            HapticEngine.shared.play(.failure)
            return nil
        } catch let api as APIError {
            resetActiveUploads(to: .failed, message: "Sync required")
            draft.state = .failed
            persist(debounce: false)
            publishError = Self.scheduleFailureMessage(api, requestReached: scheduleRequestReached)
            HapticEngine.shared.play(.failure)
            return nil
        } catch {
            resetActiveUploads(to: .failed, message: "Upload failed")
            draft.state = .failed
            persist(debounce: false)
            // GreenfieldClient does not wrap URLSession failures in
            // APIError, so a transport error (timeout, connection lost)
            // lands here. After the schedule request was reached the
            // server may still have committed, so it gets the same
            // unknown-outcome sentence as a 5xx. Before it, an
            // upload-stage error such as MediaUploadError is a known
            // not-scheduled and keeps the plain sentence. Cancellation
            // is caught above and never reaches this catch.
            publishError = scheduleRequestReached
                ? Self.scheduleUnknownOutcomeMessage
                : Self.scheduleKeptDraftMessage
            ModulaLog.app.error("create.schedule.failed diagnostic=\(String(describing: error), privacy: .private)")
            HapticEngine.shared.play(.failure)
            return nil
        }
    }

    /// P6: the poll is a second call — posts carry no poll in their create body. Runs
    /// after the post exists on both publish paths (direct + server drafts), so the
    /// composer round-trips: create post, attach poll, return the post with its poll.
    private func attachPollIfNeeded(to post: SocialPost) async throws -> SocialPost {
        guard capabilities.pollPost, let poll = draft.poll, let client else { return post }
        let options = poll.options.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !poll.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, options.count >= PollDraft.minimumOptions else { return post }
        var published = post
        published.poll = try await GreenfieldPostRepository(client: client).createPostPoll(postID: post.id, poll: poll)
        return published
    }

    /// Uploads pending attachments up to `maxConcurrentUploads` at a time.
    /// A failure in one item doesn't cancel the others in its batch: every
    /// outcome is applied (successes stay ready) and only the first error is
    /// thrown, so the existing publish error handling runs with the draft
    /// intact. Each item keeps its own stored session, so a later retry
    /// resumes it instead of re-sending bytes.
    private func uploadPendingMedia() async throws {
        let pending = draft.media.filter { $0.remoteAttachmentID == nil }
        guard !pending.isEmpty else { return }
        let uploader = uploader
        var firstError: UploadErrorBox?
        for start in stride(from: 0, to: pending.count, by: Self.maxConcurrentUploads) {
            try Task.checkCancellation()
            let chunk = Array(pending[start..<min(start + Self.maxConcurrentUploads, pending.count)])
            for media in chunk {
                guard let live = draft.media.firstIndex(where: { $0.id == media.id }) else { continue }
                draft.media[live].uploadState = .uploading
                draft.media[live].uploadError = nil
            }
            let outcomes = await withTaskGroup(of: MediaUploadOutcome.self) { group in
                for media in chunk {
                    let fileURL = mediaStore.fileURL(media)
                    let progress: @Sendable (Double) -> Void = { [weak self] fraction in
                        Task { @MainActor in
                            guard let self, let live = self.draft.media.firstIndex(where: { $0.id == media.id }) else { return }
                            self.draft.media[live].uploadProgress = fraction
                            let done = self.draft.media.reduce(0.0) {
                                $0 + ($1.uploadProgress ?? ($1.remoteAttachmentID != nil ? 1 : 0))
                            }
                            self.uploadFraction = done / Double(max(self.draft.media.count, 1))
                        }
                    }
                    let sessionCreated: @Sendable (String, String) -> Void = { [weak self] uploadID, attachmentID in
                        Task { @MainActor in
                            guard let self, let live = self.draft.media.firstIndex(where: { $0.id == media.id }) else { return }
                            self.draft.media[live].uploadSessionID = uploadID
                            self.draft.media[live].pendingAttachmentID = attachmentID
                            self.persist(debounce: false)
                        }
                    }
                    group.addTask {
                        await Self.uploadOne(
                            media: media, fileURL: fileURL, uploader: uploader,
                            progress: progress, sessionCreated: sessionCreated
                        )
                    }
                }
                var results: [MediaUploadOutcome] = []
                for await outcome in group { results.append(outcome) }
                return results
            }
            for outcome in outcomes {
                guard let live = draft.media.firstIndex(where: { $0.id == outcome.id }) else { continue }
                if let uploaded = outcome.uploaded {
                    draft.media[live].remoteAttachmentID = uploaded.remoteID
                    draft.media[live].uploadSessionID = nil
                    draft.media[live].pendingAttachmentID = nil
                    draft.media[live].uploadState = .ready
                    draft.media[live].uploadProgress = 1
                    if let checksum = outcome.checksum { draft.media[live].checksum = checksum }
                    persist(debounce: false)
                } else if let error = outcome.error, firstError == nil {
                    firstError = error
                }
            }
            if let error = firstError { throw error.error }
        }
    }

    /// One item's hash + upload, run off the main actor inside the task group.
    /// Returns the error instead of throwing so a sibling can still finish.
    private nonisolated static func uploadOne(
        media: CreationMedia,
        fileURL: URL,
        uploader: any MediaUploading,
        progress: @escaping @Sendable (Double) -> Void,
        sessionCreated: @escaping @Sendable (String, String) -> Void
    ) async -> MediaUploadOutcome {
        do {
            let checksum = try await sha256(fileURL)
            let prepared = PreparedMedia(
                id: media.id, kind: media.kind, fileURL: fileURL,
                mimeType: media.mimeType ?? "application/octet-stream",
                filename: media.originalFilename ?? URL(fileURLWithPath: media.filename).lastPathComponent,
                altText: media.altText, byteCount: media.byteCount ?? 0, checksum: checksum,
                width: media.pixelWidth, height: media.pixelHeight, duration: media.duration, pageCount: media.pageCount,
                uploadSessionID: media.uploadSessionID, pendingAttachmentID: media.pendingAttachmentID
            )
            let uploaded = try await uploader.upload(prepared, progress: progress, sessionCreated: sessionCreated)
            return MediaUploadOutcome(id: media.id, uploaded: uploaded, checksum: checksum, error: nil)
        } catch {
            return MediaUploadOutcome(id: media.id, uploaded: nil, checksum: nil, error: UploadErrorBox(error))
        }
    }

    /// Uploads in flight per batch. Kept at 3: enough to cut a 4-photo publish
    /// to ~2 sequential rounds, small enough to stay polite on cellular.
    private static let maxConcurrentUploads = 3

    /// Slice C: a publish that failed for a reason a later attempt can
    /// fix (no connection, the server unavailable, draft sync waiting)
    /// goes into the offline queue with its exact words, identity and
    /// idempotency key, and the copy says so. Anything else — a
    /// validation refusal, a conflict, a poll, whose second endpoint
    /// this queue does not own — is not queued and keeps its own copy.
    private func queuedMessage(for error: any Error) -> String? {
        guard DraftTimeMachineLogic.isRetryable(error) else { return nil }
        guard drafts.enqueueOfflinePublish(draft, error: error) == nil else { return nil }
        return Self.publishQueuedMessage
    }

    nonisolated static let publishQueuedMessage =
        "Couldn't publish your post. It's queued on this iPhone and will post on its own when the connection is back — see Drafts."

    /// Creation-studio failure copy. The draft stays on disk either way.
    private nonisolated static let publishKeptDraftMessage = "Couldn't publish your post. Your draft is safe."

    /// Generic server failures use the studio sentence. Specific safe API copy stays specific.
    private nonisolated static func publishFailureMessage(_ error: APIError) -> String {
        error.isGenericServerFailure ? publishKeptDraftMessage : error.userFacingMessage
    }

    /// Schedule-failure copy. A 409 CONFLICT means the schedule changed on the
    /// server, or the 50-pending cap was hit: the draft stays, nothing posts.
    private nonisolated static let scheduleKeptDraftMessage = "Couldn't schedule your post. Your draft is safe."

    /// The one unknown-outcome sentence, shared by the APIError mapping
    /// below and the generic catch in schedulePost, so a 5xx and a
    /// transport timeout after the request can never drift apart.
    private nonisolated static let scheduleUnknownOutcomeMessage = "We don’t know whether this was scheduled. Your draft is safe, and trying again with the same post won’t schedule it twice."

    nonisolated static func scheduleFailureMessage(_ error: APIError, requestReached: Bool) -> String {
        guard requestReached else {
            // Media upload, or anything before it: nothing was scheduled,
            // and the copy may say so plainly.
            if error == .accountChanged {
                return "The account changed before this was scheduled. Your draft is safe."
            }
            return error.isGenericServerFailure || error == .invalidResponse
                ? scheduleKeptDraftMessage : error.userFacingMessage
        }
        if case .rejected(409, _) = error {
            return "This schedule changed, or you already have 50 posts scheduled. Your draft is safe."
        }
        // The one generic failure whose outcome is known: the client's own
        // unavailable refusal, raised before any request is sent.
        if error == .rejected(501, "UNAVAILABLE") { return scheduleKeptDraftMessage }
        // A 5xx or an account change mid-request may still have committed
        // on the server, so neither may be reported as a plain failure.
        // The draft keeps its stable idempotency key and the server dedupes
        // on it, so retrying the same post cannot schedule it twice.
        if error == .accountChanged {
            return "The account changed, so we don’t know whether this was scheduled. Your draft is safe."
        }
        if error.isGenericServerFailure || error == .invalidResponse {
            return scheduleUnknownOutcomeMessage
        }
        return error.userFacingMessage
    }

    /// P13: fetch GET /v1/composer/capabilities at composer launch and drive the
    /// schedule policy from the server's numbers (1-minute lead when available).
    /// On failure the hardcoded fallback policy stands and the composer stays
    /// marked as using it (`schedulePolicyIsServerProvided` stays false).
    func refreshComposerCapabilities() async {
        guard let client else { return }
        do {
            let value = try await client.authenticatedJSON("GET", path: "/v1/composer/capabilities")
            guard let composer = ComposerCapabilities.decode(value) else { return }
            capabilities.schedulePolicy = composer.schedulePolicy
            capabilities.schedulePolicyIsServerProvided = true
            capabilities.scheduledPublish = composer.scheduledPostsEnabled
        } catch {
            // Fallback policy stands; scheduling still works within its window.
        }
    }

    /// Preserve the server IDs for reconciliation on Retry. The uploader reuses a failed
    /// session, recovers a ready attachment after a lost response, and creates a fresh session
    /// only when the prior server state is no longer usable.
    private func resetActiveUploads(to state: DraftAttachmentState, message: String?) {
        for index in draft.media.indices where draft.media[index].uploadState == .uploading {
            draft.media[index].uploadState = state
            draft.media[index].uploadError = message
            draft.media[index].uploadProgress = 0
        }
    }

    private nonisolated static func sha256(_ fileURL: URL) async throws -> String {
        try await Task.detached(priority: .utility) {
            let handle = try FileHandle(forReadingFrom: fileURL)
            defer { try? handle.close() }
            var digest = SHA256()
            while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty {
                digest.update(data: data)
            }
            return digest.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }

    private nonisolated static func imageDimensions(_ data: Data) -> (Int, Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let values = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = values[kCGImagePropertyPixelWidth] as? Int,
              let height = values[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }
}

/// One attachment's upload result. `any Error` isn't Sendable, so the error
/// travels boxed; the box is only ever read on the main actor.
private struct MediaUploadOutcome: Sendable {
    var id: String
    var uploaded: UploadedMedia?
    var checksum: String?
    var error: UploadErrorBox?
}

private final class UploadErrorBox: @unchecked Sendable {
    let error: any Error
    init(_ error: any Error) { self.error = error }
}

enum CreationExitDecision {
    case dismiss
    case prompt
}

private struct CreationPickedVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("creation-video-\(UUID().uuidString)")
                .appendingPathExtension(received.file.pathExtension.isEmpty ? "mp4" : received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return CreationPickedVideo(url: copy)
        }
    }
}
