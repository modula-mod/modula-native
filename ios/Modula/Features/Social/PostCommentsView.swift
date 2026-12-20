import Photos
import PhotosUI
import SwiftUI
import UIKit
import Translation
import UniformTypeIdentifiers

/// I04: what one comment send submitted, so its completion can only touch
/// composer state it still owns. Text and reply/quote context are identified
/// by revision (not by value: typing B and deleting back to A is still a new
/// edit the send never saw), media by the exact staging ids in the request.
struct CommentSendOwnership: Equatable {
    struct SuccessPlan: Equatable {
        var clearsDraft: Bool
        var clearsContext: Bool
        var mediaIDsToRemove: Set<String>
    }

    var draftRevision: Int
    var contextRevision: Int
    var mediaIDs: Set<String>

    /// Success removes exactly the submitted media, clears the text only if
    /// it was not edited in flight, and clears reply/quote context only if
    /// nothing newer (edited text, a different target, or media added in
    /// flight) still needs that context. Anything newer is left entirely
    /// alone rather than partially merged: keeping a line the user can edit
    /// beats guessing which part of it was already sent.
    func successPlan(draftRevision currentDraft: Int, contextRevision currentContext: Int, mediaIDs currentMedia: Set<String>) -> SuccessPlan {
        let draftUnchanged = currentDraft == draftRevision
        let contextUnchanged = currentContext == contextRevision
        let noNewMedia = currentMedia.subtracting(mediaIDs).isEmpty
        return SuccessPlan(
            clearsDraft: draftUnchanged,
            clearsContext: draftUnchanged && contextUnchanged && noNewMedia,
            mediaIDsToRemove: mediaIDs
        )
    }
}


/// Find 42 (comments): which tray actions can really run right now.
/// Media-consuming actions stop being offered as live taps once the
/// four-attachment limit is reached — previously only Photos/Camera
/// checked up front, so a person could fill in a poll, sketch, scan or
/// pick a file and be refused only at the end. Text actions (link, code,
/// quote, contact, event) never consume a slot and stay live. Location
/// replaces an existing location, so it stays live at the limit when one
/// is already staged. Pure, so the matrix is unit-tested.
enum CommentAttachmentAvailability {
    static let mediaConsuming: Set<String> = [
        "photos", "camera", "gif", "sticker", "mascot", "poll", "file",
        "voice", "scan", "sketch", "audio", "paste",
    ]

    static func unavailableReason(id: String, remainingCapacity: Int, hasPoll: Bool, hasLocation: Bool, locating: Bool) -> String? {
        if id == "location" {
            if locating { return "Still finding your location." }
            if remainingCapacity <= 0 && !hasLocation { return full }
            return nil
        }
        if id == "poll" && hasPoll { return "One poll per comment." }
        if mediaConsuming.contains(id) && remainingCapacity <= 0 { return full }
        return nil
    }

    static var full: String { "A comment can have up to \(PostCommentsStore.mediaLimit) attachments." }
}

/// I04: the reply/quote half of a comment draft, persisted next to the text
/// so a restored draft never silently reads as a new top-level comment.
/// Only what the composer shows and the send needs (target id, its parent,
/// author label, excerpt) is kept; the server re-validates the target on
/// send, so a comment deleted meanwhile fails honestly with the draft kept.
/// Keyed outside the "comments.draft." text family (see draftContextKey) so
/// draft-text export allowlists never pick another person's excerpt up;
/// account purge covers the context family explicitly.
struct CommentDraftContext: Codable, Equatable {
    enum Kind: String, Codable { case reply, quote }
    var kind: Kind
    var commentID: SocialCommentID
    var parentID: SocialCommentID?
    var authorID: String?
    var authorHandle: String?
    var authorName: String?
    var text: String

    init(kind: Kind, comment: SocialComment) {
        self.kind = kind
        commentID = comment.id
        parentID = comment.parentID
        authorID = comment.author?.id
        authorHandle = comment.author?.handle
        authorName = comment.author?.displayName
        text = comment.text
    }

    /// Composer-only stand-in for the target. Counts, reactions and media
    /// are deliberately absent: this never renders as a comment row, only
    /// as the "Replying to / Quoting" strip and the send's target ids.
    func comment(postID: SocialPostID) -> SocialComment {
        SocialComment(
            id: commentID,
            postID: postID,
            author: authorID.map { SocialAuthor(id: $0, handle: authorHandle ?? "", displayName: authorName ?? "", avatarURL: nil) },
            createdAt: Date(timeIntervalSince1970: 0),
            editedAt: nil,
            text: text,
            parentID: parentID,
            replyCount: 0,
            liked: false,
            likeCount: 0,
            isPending: false
        )
    }
}

@MainActor @Observable
final class PostCommentsStore {
    private let repository: GreenfieldPostRepository
    private let postState: PostStateStore
    let postID: SocialPostID

    private(set) var items: [SocialComment] = []
    private(set) var nextCursor: String?
    private(set) var hasMore = false
    private(set) var loadError: String?
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var isSending = false
    /// Autosaved per post so an unsent comment survives closing the sheet or the app.
    /// Round 50 speed: saved ~0.4 s after the last keystroke (it wrote UserDefaults on every
    /// character, on the main thread). Clearing saves at once; closing the sheet flushes.
    var draft = "" {
        didSet {
            if draft != oldValue { draftRevision += 1 }
            scheduleDraftSave()
        }
    }
    /// I04: bumped on every real text / context change so a send completion
    /// can tell "still what I submitted" from "edited while I was away".
    @ObservationIgnored private(set) var draftRevision = 0
    @ObservationIgnored private(set) var contextRevision = 0
    @ObservationIgnored private var draftSaveTask: Task<Void, Never>?

    private func scheduleDraftSave() {
        draftSaveTask?.cancel()
        let value = draft
        let key = draftKey
        guard !value.isEmpty else {
            UserDefaults.standard.removeObject(forKey: key)
            return
        }
        draftSaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            UserDefaults.standard.set(value, forKey: key)
        }
    }

    /// Writes any pending draft now (sheet closing, app leaving the foreground).
    func flushDraft() {
        draftSaveTask?.cancel()
        draftSaveTask = nil
        UserDefaults.standard.set(draft.isEmpty ? nil : draft, forKey: draftKey)
    }
    var composerError: String?
    var replyingTo: SocialComment? {
        didSet { if replyingTo?.id != oldValue?.id { contextDidChange() } }
    }
    var quoting: SocialComment? {
        didSet { if quoting?.id != oldValue?.id { contextDidChange() } }
    }

    private func contextDidChange() {
        contextRevision += 1
        // Reply wins over quote, matching the composer strip and the send
        // (the repository drops a quote id when a parent is present).
        let context = replyingTo.map { CommentDraftContext(kind: .reply, comment: $0) }
            ?? quoting.map { CommentDraftContext(kind: .quote, comment: $0) }
        if let context, let data = try? JSONEncoder().encode(context) {
            UserDefaults.standard.set(data, forKey: draftContextKey)
        } else {
            UserDefaults.standard.removeObject(forKey: draftContextKey)
        }
    }
    private(set) var hashtagSuggestions: [String] = []
    private var hashtagTask: Task<Void, Never>?
    /// Handle of the post's author (pinning is theirs).
    private(set) var postAuthorHandle: String?
    /// The acting actor this sheet was opened under (company-pages
    /// §3.3): comment drafts are per-actor client state, keyed by actor
    /// id — a draft composed as a page never surfaces in the personal
    /// composer, or vice versa.
    private let actingActorId: String?
    private var draftKey: String { Self.draftKey(actingActorId: actingActorId, postID: postID) }
    /// Same account (via purge) + acting-actor + post scope as the text, but
    /// NOT under "comments.draft.": the excerpt is someone else's words and
    /// must stay out of any draft-text export allowlist.
    private var draftContextKey: String { Self.draftContextKey(actingActorId: actingActorId, postID: postID) }
    static func draftKey(actingActorId: String?, postID: SocialPostID) -> String {
        "comments.draft.\(actingActorId ?? "primary").\(postID)"
    }
    static func draftContextKey(actingActorId: String?, postID: SocialPostID) -> String {
        "comments.draft-context.v1.\(actingActorId ?? "primary").\(postID)"
    }
    /// Photos/videos (uploading or uploaded) and GIFs queued for the next comment.
    private(set) var pendingMedia: [PendingCommentMedia] = []
    private(set) var mentionSuggestions: [ModulaComposerMention] = []
    private let client: GreenfieldClient
    private var mentionTask: Task<Void, Never>?
    static let characterLimit = 5000
    private(set) var loadingReplies: Set<SocialCommentID> = []
    private(set) var expandedReplies: Set<SocialCommentID> = []
    /// Top-level comments on the server's first page that this sheet hasn't shown yet.
    private(set) var newCommentCount = 0
    /// Find 65: new replies to threads being read, fetched but withheld
    /// per parent until the reader asks. A live update used to reload an
    /// expanded thread in place, so the words under the reader moved;
    /// edits and deletions of replies already shown still apply at once
    /// (a deleted reply must not linger), arrivals wait behind a pill.
    private(set) var pendingNewReplies: [SocialCommentID: [SocialComment]] = [:]

    /// Pure merge for "N new comments": patch roots already shown, add
    /// the new ones, keep every loaded reply and older page. The old
    /// path reloaded page one whole, dropping expanded threads and
    /// everything paged in. Display order is the view's sort, so no
    /// position is invented here; the old cursor stays valid and
    /// loadMore dedupes by id.
    nonisolated static func mergingFirstPage(current: [SocialComment], fresh: [SocialComment]) -> [SocialComment] {
        let roots = fresh.filter { $0.parentID == nil }
        let byID = Dictionary(roots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let known = Set(current.map(\.id))
        return current.map { $0.parentID == nil ? (byID[$0.id] ?? $0) : $0 }
            + roots.filter { !known.contains($0.id) }
    }

    /// Pure thread refresh: shown replies patched, deleted ones dropped,
    /// arrivals returned withheld instead of inserted.
    nonisolated static func refreshingThread(
        current: [SocialComment], parentID: SocialCommentID, fetched: [SocialComment]
    ) -> (items: [SocialComment], pending: [SocialComment]) {
        let byID = Dictionary(fetched.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let known = Set(current.map(\.id))
        let items = current.compactMap { item in
            item.parentID == parentID ? byID[item.id] : item
        }
        return (items, fetched.filter { !known.contains($0.id) })
    }

    /// Test seam for the one network call send() makes, so delayed success
    /// and failure can be exercised against the real store. Nil in the app:
    /// the repository call below is the production path, unchanged.
    @ObservationIgnored private let createCommentOverride: (@MainActor (SocialPostID, String, SocialCommentID?, [JSONValue], SocialCommentID?) async throws -> SocialComment)?
    /// I10 test seam for the attachment upload, same pattern as above.
    @ObservationIgnored private let uploadOverride: (@MainActor (PreparedMedia) async throws -> String)?
    /// I10 test seams for the retry read and the temp write, so a slow
    /// read and a failed write can be exercised deterministically.
    /// Nil in the app: the off-main file calls below are production.
    @ObservationIgnored private let retryReadOverride: (@MainActor (URL) async -> Data?)?
    @ObservationIgnored private let tempWriteOverride: (@MainActor (Data, URL) async -> Bool)?
    /// Test seam for the signed-in account binding, so a change
    /// during a panel download can be exercised without a session.
    /// Nil in the app: the client's own binding below is production.
    @ObservationIgnored private let accountBindingOverride: (@MainActor () async -> GreenfieldClient.AccountBinding?)?

    private func currentAccountBinding() async -> GreenfieldClient.AccountBinding? {
        if let accountBindingOverride { return await accountBindingOverride() }
        return await client.currentAccountBinding()
    }

    private func isCurrentAccount(_ binding: GreenfieldClient.AccountBinding) async -> Bool {
        if let accountBindingOverride { return await accountBindingOverride() == binding }
        return await client.isCurrent(binding)
    }

    nonisolated static let mediaLimit = 4
    var remainingMediaCapacity: Int { max(0, Self.mediaLimit - pendingMedia.count) }
    /// What a picker may offer: nil at zero capacity, so no picker is
    /// presented offering one item that reservation would only refuse.
    var mediaPickerMaxSelectionCount: Int? {
        remainingMediaCapacity > 0 ? remainingMediaCapacity : nil
    }
    func noteMediaFull() {
        composerError = "A comment can have up to \(Self.mediaLimit) attachments."
    }

    /// What a failed upload needs to run again without re-picking:
    /// the bytes are already in the temp file the first attempt wrote,
    /// so nothing large is held in memory.
    private struct UploadRetry {
        var localURL: URL
        var kind: CreationMedia.Kind
        var mimeType: String
        var filename: String
        /// A panel pick's picking account, kept so Retry is bound
        /// exactly as the first attempt was.
        var expectedAccount: GreenfieldClient.AccountBinding?
    }
    @ObservationIgnored private var uploadRetries: [String: UploadRetry] = [:]
    /// One claim per attachment id, taken synchronously before the
    /// first await of an upload or a retry. The UUID is the identity
    /// of that attempt: task registration, progress, completion and
    /// cleanup all check it, so an older attempt can never clear,
    /// overwrite or write state for a newer one, and a second Retry
    /// tap during a slow temp-file read finds the id already claimed.
    @ObservationIgnored private var uploadClaims: [String: UUID] = [:]
    private struct UploadHandle {
        var claim: UUID
        var task: Task<Void, Never>
    }
    @ObservationIgnored private var uploadTasks: [String: UploadHandle] = [:]

    private func claimUpload(id: String) -> UUID? {
        guard uploadClaims[id] == nil else { return nil }
        let claim = UUID()
        uploadClaims[id] = claim
        return claim
    }

    private func ownsUpload(id: String, claim: UUID) -> Bool {
        uploadClaims[id] == claim
    }

    /// Identity-safe cleanup: only the attempt that still owns the id
    /// removes its handle and claim.
    private func releaseUploadClaim(id: String, claim: UUID) {
        if uploadTasks[id]?.claim == claim { uploadTasks[id] = nil }
        if ownsUpload(id: id, claim: claim) { uploadClaims[id] = nil }
    }

    init(client: GreenfieldClient, postState: PostStateStore, postID: SocialPostID, capabilities: PostBackendCapabilities = .production, actingActorId: String? = nil, createCommentOverride: (@MainActor (SocialPostID, String, SocialCommentID?, [JSONValue], SocialCommentID?) async throws -> SocialComment)? = nil, uploadOverride: (@MainActor (PreparedMedia) async throws -> String)? = nil, retryReadOverride: (@MainActor (URL) async -> Data?)? = nil, tempWriteOverride: (@MainActor (Data, URL) async -> Bool)? = nil, accountBindingOverride: (@MainActor () async -> GreenfieldClient.AccountBinding?)? = nil) {
        self.repository = GreenfieldPostRepository(client: client, capabilities: capabilities)
        self.client = client
        self.postState = postState
        self.postID = postID
        self.actingActorId = actingActorId
        self.createCommentOverride = createCommentOverride
        self.uploadOverride = uploadOverride
        self.retryReadOverride = retryReadOverride
        self.tempWriteOverride = tempWriteOverride
        self.accountBindingOverride = accountBindingOverride
        self.draft = UserDefaults.standard.string(forKey: Self.draftKey(actingActorId: actingActorId, postID: postID)) ?? ""
        // I04: reply/quote context returns with the text (didSet does not
        // run in init, so restoring neither bumps the revision nor rewrites
        // the stored context). Unreadable data restores as no context
        // rather than blocking the sheet.
        if let data = UserDefaults.standard.data(forKey: Self.draftContextKey(actingActorId: actingActorId, postID: postID)),
           let context = try? JSONDecoder().decode(CommentDraftContext.self, from: data) {
            switch context.kind {
            case .reply: self.replyingTo = context.comment(postID: postID)
            case .quote: self.quoting = context.comment(postID: postID)
            }
        }
    }

    /// I04: an assistant suggestion may only take over an idle composer.
    /// Staging it over live text, media or a reply/quote target would
    /// discard the user's work (and send their attachments with the
    /// suggestion), so that case refuses and says why instead.
    func stageAssistantReply(text: String, comment: SocialComment?, quietly: Bool = false) -> Bool {
        guard !isSending,
              draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              pendingMedia.isEmpty, replyingTo == nil, quoting == nil else {
            // Auto-send skips silently; a tapped suggestion says why.
            if !quietly { composerError = "Finish or clear your comment first — the suggested reply wasn't added." }
            return false
        }
        draft = text
        replyingTo = comment
        return true
    }

    /// Last first page per post (memory only) so reopening a sheet paints instantly,
    /// then refreshes in place.
    private static var firstPageCache: [SocialPostID: (items: [SocialComment], author: String?)] = [:]

    func load() async {
        #if DEBUG
        if CommentsDebugFixture.isEnabled {
            items = CommentsDebugFixture.items(postID: postID)
            postAuthorHandle = "modules"
            isLoading = false
            return
        }
        #endif
        if items.isEmpty, let cached = Self.firstPageCache[postID] {
            items = cached.items
            if postAuthorHandle == nil { postAuthorHandle = cached.author }
            isLoading = false
        } else {
            isLoading = items.isEmpty
        }
        loadError = nil
        do {
            // Comments and the post (for the author/pin rule) in parallel, not one after the other.
            let repository = self.repository
            let postID = self.postID
            let needsAuthor = postAuthorHandle == nil
            async let authorHandle: String? = needsAuthor ? (try? await repository.post(id: postID))?.author?.handle : nil
            let page = try await repository.comments(postID: postID, cursor: nil)
            items = page.items
            pendingNewReplies = [:]
            newCommentCount = 0
            nextCursor = page.nextCursor
            hasMore = page.hasMore
            isLoading = false
            if needsAuthor, let handle = await authorHandle { postAuthorHandle = handle }
            Self.firstPageCache[postID] = (page.items, postAuthorHandle)
            if Self.firstPageCache.count > 24, let drop = Self.firstPageCache.keys.first(where: { $0 != postID }) {
                Self.firstPageCache[drop] = nil
            }
            // Settings → Feed → "Expand reply threads": open the first few
            // threads together. Find 65: an explicit refresh also reopens
            // the threads the reader already had open, instead of leaving
            // them expanded and empty.
            var threads = page.items.filter { expandedReplies.contains($0.id) }
            if ModulaPreferences.feedShowReplyThreads {
                let open = Set(threads.map(\.id))
                threads += Self.threadsToExpand(page.items).filter { !open.contains($0.id) }
            }
            if !threads.isEmpty {
                await withTaskGroup(of: Void.self) { group in
                    for comment in threads {
                        group.addTask { await self.loadReplies(for: comment) }
                    }
                }
            }
        } catch let api as APIError {
            loadError = api.userFacingMessage
            isLoading = false
        } catch {
            loadError = "Couldn't load comments."
            isLoading = false
        }
    }

    func loadMore() async {
        guard hasMore || nextCursor != nil, let cursor = nextCursor, !isLoadingMore else { return }
        isLoadingMore = true
        do {
            let page = try await repository.comments(postID: postID, cursor: cursor)
            let existing = Set(items.map(\.id))
            items.append(contentsOf: page.items.filter { !existing.contains($0.id) })
            nextCursor = page.nextCursor
            hasMore = page.hasMore
            isLoadingMore = false
        } catch {
            isLoadingMore = false
            loadError = (error as? APIError)?.userFacingMessage ?? "Couldn't load more comments."
        }
    }

    func send(parentID: SocialCommentID? = nil) async -> Bool {
        // Client-rendered stickers (animated/mascot/custom) travel as text tokens.
        let localTokens = pendingMedia.compactMap { $0.sticker.flatMap(ModulaLocalSticker.from)?.token }
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (localTokens.joined(separator: " ") + (localTokens.isEmpty || typed.isEmpty ? "" : "\n") + typed)
        let media = pendingMedia.compactMap(\.payload)
        guard !text.isEmpty || !media.isEmpty, !isSending, pendingMedia.allSatisfy(\.isReady) else { return false }
        // I04: the editor and attachments stay live while this runs, so the
        // request owns only this snapshot. Its completion must not discard
        // text, context or media that arrived after the snapshot.
        // No retry identity is minted here: the server comment route has no
        // dedupe today (the contract type names an idempotencyKey, but the
        // route and service ignore it and always insert a fresh row), so a
        // client retry after a lost response would duplicate the comment.
        let submitted = CommentSendOwnership(
            draftRevision: draftRevision,
            contextRevision: contextRevision,
            mediaIDs: Set(pendingMedia.map(\.id))
        )
        let parent = parentID ?? replyingTo.map { $0.parentID ?? $0.id }
        let quotedID = quoting?.id
        isSending = true
        composerError = nil
        do {
            let comment: SocialComment
            if let createCommentOverride {
                comment = try await createCommentOverride(postID, text, parent, media, quotedID)
            } else {
                comment = try await repository.createComment(postID: postID, text: text, parentID: parent, media: media, quotedCommentID: quotedID)
            }
            // Acknowledged. Only now may anything be cleared, and only what
            // this send still owns.
            let plan = submitted.successPlan(
                draftRevision: draftRevision,
                contextRevision: contextRevision,
                mediaIDs: Set(pendingMedia.map(\.id))
            )
            pendingMedia.removeAll { plan.mediaIDsToRemove.contains($0.id) }
            for id in plan.mediaIDsToRemove { discardUpload(id: id) }
            items.insert(comment, at: 0)
            if let parent { expandedReplies.insert(parent) }
            if plan.clearsDraft { draft = "" }
            if plan.clearsContext {
                replyingTo = nil
                quoting = nil
            }
            postState.adjustReplyCount(postID: postID, delta: 1)
            isSending = false
            HapticEngine.shared.play(.success)
            MascotProgressStore.shared.record(.comment)
            ModulaMascotEvent.post(.comment)
            return true
        } catch {
            // Preserve everything on failure, including edits made in flight:
            // the completion writes no draft, context or media state at all.
            composerError = (error as? APIError)?.userFacingMessage ?? "Couldn't send comment."
            isSending = false
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    // MARK: Comment media (real uploads through /v1/attachments)

    /// Videos and files can be tens of MB: never read or write them on the main actor (it froze the sheet).
    nonisolated static func readOffMain(_ url: URL) async -> Data? {
        await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
    }

    @discardableResult
    nonisolated static func writeOffMain(_ data: Data, to url: URL) async -> Bool {
        await Task.detached(priority: .utility) {
            do {
                try data.write(to: url, options: .atomic)
                return true
            } catch {
                return false
            }
        }.value
    }

    /// I10: capacity is reserved synchronously, before any reading,
    /// preparing or uploading. Every source (picker, camera, file,
    /// voice, paste, and the synchronous sticker/poll/location/GIF
    /// paths) counts the same rows, so concurrent adds can no longer
    /// check a stale count and exceed the limit, and a slow item is
    /// visible in the strip from the moment it was chosen.
    @discardableResult
    func reserveMediaSlot(kind: PendingCommentMedia.Kind) -> String? {
        guard remainingMediaCapacity > 0 else {
            noteMediaFull()
            return nil
        }
        let id = UUID().uuidString
        pendingMedia.append(PendingCommentMedia(id: id, kind: kind, progress: 0))
        return id
    }

    private func releaseSlot(id: String) {
        pendingMedia.removeAll { $0.id == id }
        discardUpload(id: id)
    }

    func addPhotos(_ items: [PhotosPickerItem]) async {
        // Reserve every slot this pick gets, up front, in pick order.
        var reserved: [(PhotosPickerItem, String, Bool)] = []
        for item in items {
            let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
            guard let id = reserveMediaSlot(kind: isVideo ? .video : .image) else { break }
            reserved.append((item, id, isVideo))
        }
        for (item, id, isVideo) in reserved {
            guard pendingMedia.contains(where: { $0.id == id }) else { continue }
            guard var data = try? await item.loadTransferable(type: Data.self) else {
                releaseSlot(id: id)
                composerError = "That photo couldn’t be read."
                continue
            }
            var type = item.supportedContentTypes.first(where: { $0.conforms(to: isVideo ? .movie : .image) }) ?? (isVideo ? .mpeg4Movie : .jpeg)
            if !isVideo {
                do {
                    // Fail closed (#677): a re-encode failure drops
                    // this photo instead of uploading the original
                    // with its location and camera metadata.
                    if let prepared = try await CreationStudioStore.preparePhotoForUpload(data, type: type) {
                        data = prepared.data
                        type = .jpeg
                    }
                } catch {
                    releaseSlot(id: id)
                    composerError = "That photo couldn’t be prepared, so it wasn’t added."
                    continue
                }
            }
            await upload(data: data, type: type, kind: isVideo ? .video : .image, reservedID: id)
        }
    }

    func addVideoFile(_ url: URL) async {
        guard let id = reserveMediaSlot(kind: .video) else { return }
        guard let data = await Self.readOffMain(url) else { releaseSlot(id: id); return }
        await upload(data: data, type: .quickTimeMovie, kind: .video, fileName: "Video.mov", reservedID: id)
    }

    func addCameraImage(_ image: UIImage) async {
        guard let id = reserveMediaSlot(kind: .image) else { return }
        guard let data = image.jpegData(compressionQuality: 0.86) else { releaseSlot(id: id); return }
        await upload(data: data, type: .jpeg, kind: .image, reservedID: id)
    }

    /// Pasted or dropped image data.
    func addImageData(_ data: Data) async {
        guard let id = reserveMediaSlot(kind: .image) else { return }
        // Speed: decode + re-encode off the main actor (and strip EXIF/GPS) instead of a full UIImage round-trip on main.
        guard let prepared = try? await MediaPreparation.jpegStrippingMetadata(data, maxPixel: 2048, quality: 0.86) else {
            releaseSlot(id: id)
            composerError = "Only images can be added here."
            return
        }
        await upload(data: prepared.data, type: .jpeg, kind: .image, reservedID: id)
    }

    func addSticker(_ sticker: ModulaSticker) {
        guard remainingMediaCapacity > 0 else {
            noteMediaFull()
            return
        }
        pendingMedia.append(PendingCommentMedia(id: "sticker:\(sticker.id):\(UUID().uuidString)", kind: .sticker, sticker: sticker))
    }

    func addPoll(question: String, options: [String], hours: Int?) {
        guard !pendingMedia.contains(where: { $0.kind == .poll }) else {
            composerError = "One poll per comment."
            return
        }
        guard remainingMediaCapacity > 0 else {
            noteMediaFull()
            return
        }
        pendingMedia.append(PendingCommentMedia(id: "poll:\(UUID().uuidString)", kind: .poll, poll: .init(question: question, options: options, hours: hours)))
    }

    func addLocation(latitude: Double, longitude: Double, name: String?) {
        pendingMedia.removeAll { $0.kind == .location }
        guard remainingMediaCapacity > 0 else {
            noteMediaFull()
            return
        }
        pendingMedia.append(PendingCommentMedia(id: "location:\(UUID().uuidString)", kind: .location, location: .init(latitude: latitude, longitude: longitude, name: name)))
        HapticEngine.shared.play(.success)
    }

    func addVoiceNote(_ note: ModulaVoiceNote) async {
        guard let id = reserveMediaSlot(kind: .voice) else { return }
        guard let data = await Self.readOffMain(note.fileURL) else { releaseSlot(id: id); return }
        await upload(data: data, type: .mpeg4Audio, kind: .voice, fileName: "Voice note.m4a", voice: note, reservedID: id)
    }

    func addFile(_ url: URL) async {
        guard let id = reserveMediaSlot(kind: .file) else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = await Self.readOffMain(url) else {
            releaseSlot(id: id)
            composerError = "That file couldn’t be read."
            return
        }
        let type = UTType(filenameExtension: url.pathExtension) ?? .data
        await upload(data: data, type: type, kind: .file, fileName: url.lastPathComponent, reservedID: id)
    }

    func addGif(_ gif: ModulaGif) {
        guard remainingMediaCapacity > 0 else {
            noteMediaFull()
            return
        }
        // Unique per staging, not per GIF: the same GIF removed and re-added
        // while a send is in flight is new work, not the submitted item.
        pendingMedia.append(PendingCommentMedia(id: "gif:\(gif.id):\(UUID().uuidString)", kind: .gif, previewURL: gif.previewURL, gif: gif))
        HapticEngine.shared.play(.selection)
    }

    /// A media pick from a module's panel tab. The URL is module-declared,
    /// so it is never staged as a GIF: the server only accepts real Giphy
    /// items there (a Giphy host and a short id), which a module URL can
    /// never be. Instead the image comes through the same bounded,
    /// validated download creation uses and then the normal comment
    /// attachment upload, so the staged payload is a real attachment id.
    /// The slot is reserved before the download, failures release it and
    /// are said plainly, and a row removed mid-download is never
    /// resurrected or uploaded for. `downloadOverride` is a test seam.
    /// The picking account (id and session epoch) is captured before
    /// the download and threaded through the temp-file write to the
    /// upload-session creation: the download is a long unauthenticated
    /// wait in front of an authenticated write, this store is not in
    /// the account-change reset list, and closing the sheet does not
    /// cancel the pick, so without the binding a sign-out and sign-in
    /// during it would upload the previous account's pick under the
    /// new one. A change releases the slot silently — the sheet it
    /// belonged to is gone — and the downloaded file goes with it.
    func addPanelMedia(_ url: URL, downloadOverride: (@MainActor (URL) async throws -> URL)? = nil) async {
        guard let id = reserveMediaSlot(kind: .image) else { return }
        guard let pickingAccount = await currentAccountBinding() else {
            releaseSlot(id: id)
            return
        }
        let file: URL
        do {
            if let downloadOverride {
                file = try await downloadOverride(url)
            } else {
                file = try await PanelExtensionMediaDownload.download(url)
            }
        } catch let failure as PanelExtensionMediaDownload.Failure {
            guard pendingMedia.contains(where: { $0.id == id }) else { return }
            releaseSlot(id: id)
            composerError = switch failure {
            case .tooLarge: "That extension image is too large to add."
            case .unsupportedType, .notAnImage: "That extension image isn’t a supported image."
            case .insecureURL, .badResponse: "Couldn’t download that extension image."
            }
            return
        } catch {
            guard pendingMedia.contains(where: { $0.id == id }) else { return }
            releaseSlot(id: id)
            composerError = "Couldn’t download that extension image."
            return
        }
        defer { try? FileManager.default.removeItem(at: file) }
        guard pendingMedia.contains(where: { $0.id == id }) else { return }
        guard let data = await Self.readOffMain(file) else {
            guard pendingMedia.contains(where: { $0.id == id }) else { return }
            releaseSlot(id: id)
            composerError = "Couldn’t add that extension image. Try again."
            return
        }
        guard pendingMedia.contains(where: { $0.id == id }) else { return }
        // The generated filename's extension is the validated type; the
        // declared URL contributes no name, type or path component.
        let type = UTType(filenameExtension: file.pathExtension) ?? .jpeg
        await upload(data: data, type: type, kind: .image, fileName: file.lastPathComponent, reservedID: id, expectedAccount: pickingAccount)
    }

    func removeMedia(id: String) {
        // Removing a row cancels its registered upload and invalidates
        // its claim, so an attempt still reading or writing can never
        // start (or land) an upload for a discarded row. Cancellation
        // is client-side only: if it lands after the server committed,
        // it cannot guarantee the server created nothing.
        uploadTasks[id]?.task.cancel()
        releaseSlot(id: id)
    }

    /// I10: a failed attachment retries in place from the temp file
    /// its first attempt wrote — same row, same slot, no re-picking.
    func retryMedia(id: String) async {
        guard let index = pendingMedia.firstIndex(where: { $0.id == id }),
              pendingMedia[index].failed, let retry = uploadRetries[id],
              let claim = claimUpload(id: id) else { return }
        // Claimed synchronously, before any await, and the row stops
        // offering Retry in the same turn: a second tap during a slow
        // temp-file read can neither pass the failed check nor the claim.
        pendingMedia[index].failed = false
        pendingMedia[index].progress = 0
        composerError = nil
        let data: Data?
        if let retryReadOverride {
            data = await retryReadOverride(retry.localURL)
        } else {
            data = await Self.readOffMain(retry.localURL)
        }
        // Removed during the read: removal invalidated the claim (and
        // deleted the temp file), so nothing uploads for a gone row.
        guard ownsUpload(id: id, claim: claim) else { return }
        guard let index = pendingMedia.firstIndex(where: { $0.id == id }) else {
            releaseUploadClaim(id: id, claim: claim)
            return
        }
        guard let data else {
            // The bytes are gone: the row is failed again, honestly,
            // and the claim is released rather than latched.
            pendingMedia[index].failed = true
            pendingMedia[index].progress = nil
            composerError = "That attachment is no longer on this iPhone. Remove it and add it again."
            releaseUploadClaim(id: id, claim: claim)
            return
        }
        await performUpload(id: id, media: PreparedMedia(id: id, kind: retry.kind, data: data, mimeType: retry.mimeType, filename: retry.filename, altText: ""), claim: claim, expectedAccount: retry.expectedAccount)
    }

    private func discardUpload(id: String) {
        uploadTasks[id] = nil
        uploadClaims[id] = nil
        if let retry = uploadRetries.removeValue(forKey: id) {
            try? FileManager.default.removeItem(at: retry.localURL)
        }
    }

    private func upload(data: Data, type: UTType, kind: PendingCommentMedia.Kind, fileName: String? = nil, voice: ModulaVoiceNote? = nil, reservedID: String, expectedAccount: GreenfieldClient.AccountBinding? = nil) async {
        let id = reservedID
        guard pendingMedia.contains(where: { $0.id == id }),
              let claim = claimUpload(id: id) else { return }
        let isVideo = kind == .video
        var mimeType = type.preferredMIMEType ?? (isVideo ? "video/mp4" : "image/jpeg")
        if kind == .voice { mimeType = "audio/mp4" }
        let filename = fileName ?? "\(id).\(type.preferredFilenameExtension ?? (isVideo ? "mp4" : "jpg"))"
        let localURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(id)-\(filename)")
        let wrote: Bool
        if let tempWriteOverride {
            wrote = await tempWriteOverride(data, localURL)
        } else {
            wrote = await Self.writeOffMain(data, to: localURL)
        }
        guard ownsUpload(id: id, claim: claim),
              let index = pendingMedia.firstIndex(where: { $0.id == id }) else {
            // Removed during the write; the claim is already invalidated.
            try? FileManager.default.removeItem(at: localURL)
            releaseUploadClaim(id: id, claim: claim)
            return
        }
        guard wrote else {
            // No temp copy means no retry-in-place, so do not start an
            // upload whose failure could only offer a dead Retry.
            releaseSlot(id: id)
            composerError = "That attachment couldn’t be kept on this iPhone. Try adding it again."
            return
        }
        pendingMedia[index].previewURL = kind == .image ? localURL : nil
        pendingMedia[index].fileName = fileName
        pendingMedia[index].voice = voice
        let creationKind: CreationMedia.Kind = switch kind {
        case .video: .video
        case .voice: .audio
        case .file: mimeType == "application/pdf" ? .pdf : (mimeType.hasPrefix("audio/") ? .audio : .document)
        default: .image
        }
        uploadRetries[id] = UploadRetry(localURL: localURL, kind: creationKind, mimeType: mimeType, filename: filename, expectedAccount: expectedAccount)
        await performUpload(id: id, media: PreparedMedia(id: id, kind: creationKind, data: data, mimeType: mimeType, filename: filename, altText: ""), claim: claim, expectedAccount: expectedAccount)
    }

    private func performUpload(id: String, media: PreparedMedia, claim: UUID, expectedAccount: GreenfieldClient.AccountBinding? = nil) async {
        guard ownsUpload(id: id, claim: claim),
              pendingMedia.contains(where: { $0.id == id }) else {
            releaseUploadClaim(id: id, claim: claim)
            return
        }
        if let expectedAccount {
            // After every wait this store controls — the download,
            // the file read, the temp-file write, a retry's read —
            // and before any upload starts. The client checks the
            // same binding again on its actor at upload-session
            // creation, so a change between here and there is
            // refused there instead; either way the slot is released
            // silently and its temp file removed.
            guard await isCurrentAccount(expectedAccount) else {
                releaseSlot(id: id)
                return
            }
            guard ownsUpload(id: id, claim: claim),
                  pendingMedia.contains(where: { $0.id == id }) else {
                releaseUploadClaim(id: id, claim: claim)
                return
            }
        }
        // Registered under this claim before the upload itself can
        // suspend (a removal during the account check above clears
        // the claim, so nothing starts), so removal always cancels
        // the one attempt that can be running.
        let task = Task { await self.runUpload(id: id, media: media, claim: claim, expectedAccount: expectedAccount) }
        uploadTasks[id] = UploadHandle(claim: claim, task: task)
        await task.value
        releaseUploadClaim(id: id, claim: claim)
    }

    private func runUpload(id: String, media: PreparedMedia, claim: UUID, expectedAccount: GreenfieldClient.AccountBinding? = nil) async {
        do {
            let remoteID: String
            if let uploadOverride {
                remoteID = try await uploadOverride(media)
            } else {
                remoteID = try await GreenfieldMediaUploader(client: client, expectedAccount: expectedAccount).upload(media, progress: { value in
                    Task { @MainActor [weak self] in self?.setProgress(id: id, claim: claim, value) }
                }, sessionCreated: { _, _ in }).remoteID
            }
            // A superseded or removed attempt writes no row state.
            guard ownsUpload(id: id, claim: claim) else { return }
            if let index = pendingMedia.firstIndex(where: { $0.id == id }) {
                pendingMedia[index].attachmentID = remoteID
                pendingMedia[index].progress = nil
                pendingMedia[index].failed = false
            }
        } catch {
            // Removed while uploading (CancellationError, or the
            // transport's own cancelled error); the row is gone.
            if Task.isCancelled || error is CancellationError { return }
            if expectedAccount != nil, (error as? APIError) == .accountChanged {
                // The picking account changed at or after session
                // creation: no failed row, no error, no retry under
                // whoever is signed in now.
                if ownsUpload(id: id, claim: claim) { releaseSlot(id: id) }
                return
            }
            guard ownsUpload(id: id, claim: claim),
                  let index = pendingMedia.firstIndex(where: { $0.id == id }) else { return }
            pendingMedia[index].failed = true
            pendingMedia[index].progress = nil
            composerError = (error as? APIError)?.userFacingMessage ?? "Upload failed. Tap Retry to send it again."
            HapticEngine.shared.play(.failure)
        }
    }

    private func setProgress(id: String, claim: UUID, _ value: Double) {
        guard ownsUpload(id: id, claim: claim),
              let index = pendingMedia.firstIndex(where: { $0.id == id }), pendingMedia[index].attachmentID == nil else { return }
        pendingMedia[index].progress = min(max(value, 0), 0.99)
    }

    // MARK: Mentions (Greenfield profile search)

    func updateMentionQuery(_ query: String?) {
        mentionTask?.cancel()
        guard let query, !query.isEmpty else { mentionSuggestions = []; return }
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

    // MARK: Hashtags (Greenfield suggest)

    func updateHashtagQuery(_ query: String?) {
        hashtagTask?.cancel()
        // Only write when it changes: every @Observable write re-renders the whole comments sheet.
        guard let query, !query.isEmpty else { if !hashtagSuggestions.isEmpty { hashtagSuggestions = [] }; return }
        hashtagTask = Task { [client] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let escaped = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
            guard let value = try? await client.authenticatedJSON("GET", path: "/v1/hashtags/suggest?q=\(escaped)") else { return }
            guard !Task.isCancelled else { return }
            hashtagSuggestions = (value["items"]?.array ?? []).compactMap { $0["tag"]?.string }.filter { $0 != query.lowercased() }
        }
    }

    // MARK: Reactions, polls, pins, reports

    func react(_ comment: SocialComment, type: String) async {
        guard !(await client.primaryOnlyEngagementIsPaused(.commentReaction)) else { return }
        guard let index = items.firstIndex(where: { $0.id == comment.id }) else { return }
        let previous = items[index]
        let removing = previous.viewerReaction == type
        var updated = previous
        var counts = Dictionary(uniqueKeysWithValues: previous.reactions.map { ($0.type, $0.count) })
        if let old = previous.viewerReaction { counts[old] = max(0, (counts[old] ?? 1) - 1) }
        if !removing { counts[type, default: 0] += 1 }
        updated.reactions = counts.filter { $0.value > 0 }.map { CommentReactionCount(type: $0.key, count: $0.value) }.sorted { $0.count > $1.count }
        updated.viewerReaction = removing ? nil : type
        updated.liked = updated.viewerReaction == "like"
        updated.likeCount = counts["like"] ?? 0
        items[index] = updated
        do {
            try await repository.setCommentReaction(commentID: comment.id, type: removing ? nil : type)
            if !removing { MascotProgressStore.shared.record(.reaction) }
        } catch {
            if let index = items.firstIndex(where: { $0.id == comment.id }) { items[index] = previous }
            composerError = (error as? APIError)?.userFacingMessage ?? "Couldn’t react. Sign in and try again."
            HapticEngine.shared.play(.failure)
        }
    }

    func vote(_ comment: SocialComment, option: Int?) async {
        guard !(await client.primaryOnlyEngagementIsPaused(.commentPollVote)) else { return }
        do {
            if let fresh = try await repository.voteCommentPoll(commentID: comment.id, postID: postID, option: option),
               let index = items.firstIndex(where: { $0.id == comment.id }) {
                items[index].media = fresh.media
            }
            HapticEngine.shared.play(.success)
        } catch {
            composerError = (error as? APIError)?.userFacingMessage ?? "Couldn’t vote."
            HapticEngine.shared.play(.failure)
        }
    }

    func setPinned(_ comment: SocialComment, pinned: Bool) async {
        do {
            _ = try await repository.setCommentPinned(commentID: comment.id, postID: postID, pinned: pinned)
            for index in items.indices { items[index].pinned = pinned && items[index].id == comment.id }
            items.sort { lhs, rhs in lhs.pinned && !rhs.pinned }
            HapticEngine.shared.play(.confirmation)
        } catch {
            composerError = (error as? APIError)?.userFacingMessage ?? "Couldn’t pin this comment."
            HapticEngine.shared.play(.failure)
        }
    }

    func report(_ comment: SocialComment, category: ModulaReportCategory) async {
        do {
            try await repository.reportComment(commentID: comment.id, category: category)
            HapticEngine.shared.play(.success)
            composerError = nil
        } catch {
            composerError = (error as? APIError)?.userFacingMessage ?? "Couldn’t send report."
        }
    }

    nonisolated static func threadsToExpand(_ comments: [SocialComment], limit: Int = 3) -> [SocialComment] {
        Array(comments.filter { $0.parentID == nil && $0.replyCount > 0 }.prefix(limit))
    }

    func loadReplies(for comment: SocialComment) async {
        guard loadingReplies.insert(comment.id).inserted else { return }
        defer { loadingReplies.remove(comment.id) }
        do {
            let replies = try await repository.replies(commentID: comment.id, postID: postID)
            items.removeAll { $0.parentID == comment.id }
            items.append(contentsOf: replies)
            pendingNewReplies[comment.id] = nil
            expandedReplies.insert(comment.id)
            composerError = nil
        } catch {
            composerError = (error as? APIError)?.userFacingMessage ?? "Couldn’t load replies. Try again."
        }
    }

    func collapseReplies(for comment: SocialComment) {
        expandedReplies.remove(comment.id)
    }

    func checkForNewComments() async {
        guard !isLoading, !isSending,
              let page = try? await repository.comments(postID: postID, cursor: nil) else { return }
        let known = Set(items.map(\.id))
        let fresh = page.items.filter { $0.parentID == nil && !known.contains($0.id) }.count
        if fresh != newCommentCount { newCommentCount = fresh }
        // The poll is the no-socket path; expanded threads get the same
        // withheld-arrivals treatment as a live update, not silence.
        await refreshExpandedThreads()
    }

    /// The reader asked: merge page one in, keeping threads and pages.
    /// A failed fetch keeps the pill, so the count is never lost silently.
    func showNewComments() async {
        guard let page = try? await repository.comments(postID: postID, cursor: nil) else { return }
        items = Self.mergingFirstPage(current: items, fresh: page.items)
        newCommentCount = 0
    }

    /// Refetch each expanded thread, withholding arrivals (find 65).
    /// A thread whose fetch fails keeps what is shown and what waits.
    private func refreshExpandedThreads() async {
        for parent in items where expandedReplies.contains(parent.id) && !loadingReplies.contains(parent.id) {
            guard let replies = try? await repository.replies(commentID: parent.id, postID: postID) else { continue }
            let result = Self.refreshingThread(current: items, parentID: parent.id, fetched: replies)
            if result.items != items { items = result.items }
            pendingNewReplies[parent.id] = result.pending.isEmpty ? nil : result.pending
        }
    }

    /// The reader asked for one thread's new replies. Only that thread
    /// changes; replies read chronologically, so they land at its end.
    func showPendingReplies(for parentID: SocialCommentID) {
        guard let pending = pendingNewReplies.removeValue(forKey: parentID) else { return }
        let known = Set(items.map(\.id))
        items.append(contentsOf: pending.filter { !known.contains($0.id) })
    }

    /// `post.engagement` (counts only): refetch the post so every surface showing it agrees.
    func refreshPost() async {
        guard let post = try? await repository.post(id: postID) else { return }
        postState.upsert(post)
    }

    /// Live comments event (ids only): refetch the first page, patch edited / re-reacted
    /// comments in place, drop deleted ones when the whole thread is loaded, and surface new
    /// top-level comments through the same "N new comments" pill as the poll (no scroll jump).
    func applyLiveUpdate() async {
        guard !isLoading, !isSending,
              let page = try? await repository.comments(postID: postID, cursor: nil) else { return }
        let fresh = Dictionary(page.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var next = items.map { fresh[$0.id] ?? $0 }
        if !hasMore, !page.hasMore {
            next.removeAll { $0.parentID == nil && fresh[$0.id] == nil }
        }
        if next != items { items = next }
        let known = Set(items.map(\.id))
        let count = page.items.filter { $0.parentID == nil && !known.contains($0.id) }.count
        if count != newCommentCount { newCommentCount = count }
        // Expanded threads may have a new / edited reply: edits and
        // deletions apply, arrivals wait behind the thread's pill.
        await refreshExpandedThreads()
    }

    func collapseAllReplies() {
        if !expandedReplies.isEmpty { expandedReplies.removeAll() }
    }

    func delete(_ comment: SocialComment) async {
        do {
            try await repository.deleteComment(commentID: comment.id)
            items.removeAll { $0.id == comment.id }
            postState.adjustReplyCount(postID: postID, delta: -1)
            HapticEngine.shared.play(.success)
        } catch {
            composerError = (error as? APIError)?.userFacingMessage ?? "Couldn't delete comment."
            HapticEngine.shared.play(.failure)
        }
    }
}

/// Round 50: whose comments to show. Threads stay whole: a thread is kept when its root or any
/// reply matches, so you see the context around the post author's or your replies.
enum CommentFilter: String, CaseIterable, Identifiable, Sendable {
    case everyone, author, mine
    var id: String { rawValue }
    var title: String {
        switch self {
        case .everyone: "Everyone"
        case .author: "Post Author"
        case .mine: "Yours"
        }
    }
    var symbol: String {
        switch self {
        case .everyone: "person.3"
        case .author: "person.crop.circle.badge.checkmark"
        case .mine: "person.crop.circle"
        }
    }
}

/// Find 403: explicit reply order, named for what it really does.
/// There is deliberately no "Relevant": Modula has no viewer-relevance
/// signals for comments (no follow-graph weighting, topic match or
/// quality score), and relabelling a reaction count as relevance
/// would be a fake. Relevant stays gated until such signals exist
/// with reasons a person can read. The old "Top" is gone too: it added
/// likeCount to every reaction, so a like counted twice and nobody
/// could say what Top meant. Liked counts likes only, once. No ads
/// are inserted in any order, and threads keep chronological replies.
enum CommentSort: String, CaseIterable, Identifiable, Sendable {
    case recent, liked, oldest
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recent: "Recent"
        case .liked: "Liked"
        case .oldest: "Oldest"
        }
    }
    var explanation: String {
        switch self {
        case .recent: "Newest comments first. A pinned comment stays first."
        case .liked: "Most likes first, newest breaking a tie. A pinned comment stays first."
        case .oldest: "Oldest comments first. A pinned comment stays first."
        }
    }

    /// Stored choices from before find 403 keep their meaning as
    /// closely as honesty allows: Top was a reaction order, so it
    /// becomes Liked; Newest is Recent.
    static func stored(_ raw: String?) -> CommentSort? {
        switch raw {
        case "best": .liked
        case "newest": .recent
        default: raw.flatMap { CommentSort(rawValue: $0) }
        }
    }

    /// Pure, stable order for top-level comments. Pinned first in
    /// every sort (the author's pin is explicit, not ranking), then
    /// the chosen key, then time, then id, so equal comments never
    /// swap places between renders.
    func ordered(_ items: [SocialComment]) -> [SocialComment] {
        items.sorted { lhs, rhs in
            if lhs.pinned != rhs.pinned { return lhs.pinned }
            switch self {
            case .liked:
                if lhs.likeCount != rhs.likeCount { return lhs.likeCount > rhs.likeCount }
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            case .recent:
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            case .oldest:
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            }
            return lhs.id < rhs.id
        }
    }
}

/// Find 403: the order is remembered per identity, like comment
/// drafts. A page you moderate by Recent does not reorder your own
/// reading. Keys carry the acting actor id, so the whole family is in
/// the central account purge.
enum CommentSortPreference {
    static let prefix = "comments.sort.v1."
    static func key(actingActorId: String?) -> String {
        prefix + (actingActorId ?? "primary")
    }
    static func load(actingActorId: String?, defaults: UserDefaults = .standard) -> CommentSort {
        if let saved = CommentSort.stored(defaults.string(forKey: key(actingActorId: actingActorId))) {
            return saved
        }
        // The pre-403 global choice was the primary identity's in
        // practice; only the primary inherits it.
        if actingActorId == nil, let legacy = CommentSort.stored(defaults.string(forKey: "comments.sort")) {
            return legacy
        }
        return .recent
    }
    static func save(_ sort: CommentSort, actingActorId: String?, defaults: UserDefaults = .standard) {
        defaults.set(sort.rawValue, forKey: key(actingActorId: actingActorId))
    }
}

private struct CommentPollKey: Hashable {
    let postID: SocialPostID
    let active: Bool
    /// Socket confirmed live comments for this post: the REST poll stands down.
    var live = false
}

/// What is behind the comments. Pushed (post detail, the comments
/// destination) it is the chosen app canvas, like every other page -- a
/// black screen there is the dark canvas someone picked, never a hardcoded
/// slab. In the sheet there is no canvas of our own at all: the sheet's
/// glass presentation is the background (Andrei, 2026-12-14: the comments
/// were having an opaque background, which we shouldn't). Painting the
/// canvas inside the sheet defeated that glass twice over, because the
/// sheet also defaulted to an opaque canvas presentation.
private struct CommentsSurfaceBackground: ViewModifier {
    let isSheet: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isSheet {
            content
                .scrollContentBackground(.hidden)
                .modulaSoftScrollEdge()
        } else {
            content.modulaCanvas()
        }
    }
}

extension View {
    /// A notice above the comment composer (an error, a failed attachment,
    /// the restored-draft chip). The composer zone has no backing of its own
    /// any more, so the words that have to stay readable carry a small
    /// frosted panel each -- the shared chrome panel, opaque under Reduce
    /// Transparency -- instead of a full-width canvas slab behind everything.
    func modulaCommentComposerNotice() -> some View {
        self
            .padding(.horizontal, ModulaSpacing.sm)
            .padding(.vertical, ModulaSpacing.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modulaChromePanel(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
            .padding(.horizontal, ModulaSpacing.sm)
    }
}

/// Where the word "Comments" is said. Standalone, the navigation bar
/// already says it, so the conversation header keeps only the count
/// and its controls (filmed 2026-12-14: "Comments" in the bar and
/// "Comments 1" directly underneath). In a sheet there is no bar,
/// and under a post the header is the section title, so both keep it.
enum PostCommentsTitlePolicy {
    static func showsInlineTitle(isSheet: Bool, hasHostHeader: Bool) -> Bool {
        isSheet || hasHostHeader
    }
}

struct PostCommentsView: View {
    @Environment(\.scenePhase) private var scenePhase
    let postID: SocialPostID
    var isSheet: Bool = false
    var onClose: (() -> Void)? = nil
    /// Asks the hosting sheet for more room (panel / camera opened).
    var onExpand: (() -> Void)? = nil
    // Detail supplies its identity/content here so conversation shares one scroll surface.
    var header: AnyView? = nil
    /// Known reply count from the post (shown in the header while comments load).
    var commentCount: Int? = nil
    /// Post author id — used to badge OP comments when present.
    var postAuthorID: String? = nil
    /// Bumped by the host (post detail) to scroll to the conversation and focus the composer.
    var focusComposerRequest: Int = 0
    /// Round 62: tells the hosting sheet the keyboard/composer is active, so it can hold the
    /// large detent (a medium sheet lifted by the keyboard pushed the header off-screen).
    var onComposingChange: ((Bool) -> Void)? = nil

    @Environment(AppEnvironment.self) private var app
    @State private var store: PostCommentsStore?
    @FocusState private var composerFocused: Bool
    @State private var mediaPanelActive = false
    /// Owned here so panel emoji insert at the caret, not the end (I12).
    @State private var editor = ModulaRichEditorController()
    @State private var attachTrayOpen = false
    /// Keyboard, tray or emoji/GIF panel: opening the tray turns the
    /// keyboard off, so focus alone no longer says the composer is in
    /// use — without the tray here the sheet would unlock its compact
    /// detent under a 214 pt tray.
    private var composerActive: Bool {
        ComposerDockState(focused: composerFocused,
                          attachTrayOpen: attachTrayOpen,
                          mediaPanelOpen: mediaPanelActive).isComposing
    }
    @State private var mediaPanelTab: ModulaComposerMediaPanel.Tab = .emoji
    @State private var showsPhotoPicker = false
    @State private var showsCamera = false
    @State private var mediaStage: ComposeMediaStage = .collapsed
    @StateObject private var photoLibrary = ModulaPhotoLibraryModel(includeVideos: true)
    @State private var showsScanner = false
    @State private var showsSketch = false
    @State private var showsContactPicker = false
    @State private var showsEventSheet = false
    @State private var showsAudioImporter = false
    @State private var stickerSection: String?
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var showsPollCreator = false
    @State private var showsFileImporter = false
    @State private var locating = false
    @State private var revealedSpoilers: Set<SocialCommentID> = []
    @State private var translating: String?
    @State private var dropTargeted = false
    @State private var menuComment: SocialComment?
    /// Comment author whose Money tip sheet is open. Owned here, not by
    /// the menu, so dismissing the menu cannot take the sheet with it.
    @State private var moneyTipRecipient: MoneyTipRecipient?
    @State private var shareItem: ShareSheetItem?
    @State private var assistantDraft: MascotAssistantDraft?
    @State private var assistantHandled: Set<String> = []
    @State private var assistantBrain = MascotBrain()
    @AppStorage(ModulaMascotSettings.key(for: .comments)) private var commentsMascotShown = ModulaMascotSettings.defaultShown(.comments)
    /// Find 403: remembered per identity, loaded with the store under
    /// the identity this sheet opened as. Recent until then, never an
    /// unexplained order.
    @State private var sort: CommentSort = .recent
    @State private var sortActingActorId: String?
    @State private var searchText = ""
    @State private var showsSearch = false
    @State private var commentFilter: CommentFilter = .everyone
    /// Round 50: the unsent draft this sheet opened with (nil once edited, sent or cleared).
    @State private var restoredDraft: String?
    @State private var scrollTarget: SocialCommentID?
    /// Round 38: the comment that flashes after a jump, and long comments you unfolded.
    @State private var flashID: SocialCommentID?
    @State private var unfolded: Set<SocialCommentID> = []
    @State private var listMemo = CommentListMemo()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if isSheet {
                conversationHeader
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        if let header { header }
                        if !isSheet { conversationHeader.id("post.comments.anchor") }
                        content
                    }
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.top, isSheet ? 12 : 16)
                    .padding(.bottom, ModulaSpacing.lg)
                    // iPad / landscape: keep threads at a readable line length, centred.
                    .modulaReadableWidth()
                }
                .scrollDismissesKeyboard(.interactively)
                .modulaFreezesScrollDuringReactions()
                .scrollBounceBehavior(.always)
                .modulaSoftScrollEdge()
                .modulaRefreshable {
                    await store?.load()
                    HapticEngine.shared.play(.selection)
                }
                .onChange(of: scrollTarget) { _, id in
                    guard let id else { return }
                    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .easeOut(duration: 0.22)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                    scrollTarget = nil
                }
                .onChange(of: focusComposerRequest) { _, _ in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                        proxy.scrollTo("post.comments.anchor", anchor: .top)
                    }
                    // Motion step 6: focus AFTER the scroll settles. Focusing in the
                    // same runloop raises the keyboard while the scroll is still
                    // animating, and the moving inset fights the scroll — the jump
                    // in the video. 300 ms covers the 0.22 s scroll; instant under
                    // Reduce Motion (no animation to wait out). The quick-emoji
                    // gate appears with composerFocused, so it rides in with the
                    // keyboard instead of popping mid-scroll.
                    Task { @MainActor in
                        if !reduceMotion {
                            try? await Task.sleep(for: .milliseconds(300))
                        }
                        composerFocused = true
                    }
                }
            }
            // Drag images in from other apps (iPad split view / iPhone drag between apps).
            .dropDestination(for: Data.self) { items, _ in
                guard let store, !items.isEmpty else { return false }
                Task { for data in items.prefix(4) { await store.addImageData(data) } }
                HapticEngine.shared.play(.success)
                return true
            } isTargeted: { dropTargeted = $0 }
            .overlay {
                if dropTargeted {
                    RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                        .strokeBorder(app.appearance.liveAccent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                        .padding(ModulaSpacing.xs)
                        .allowsHitTesting(false)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .overlay {
            if let comment = menuComment, let store {
                CommentActionOverlay(
                    comment: comment,
                    viewerReaction: comment.viewerReaction,
                    onReact: { type in Task { await store.react(comment, type: type) } },
                    onDismiss: { withAnimation(.easeOut(duration: 0.18)) { menuComment = nil } },
                    reactionPaused: app.actingActor.isActingAsNonPrimary
                ) {
                    commentMenu(comment, store: store)
                }
                .transition(.opacity)
            }
        }
        .modifier(CommentsSurfaceBackground(isSheet: isSheet))
        .modulaShareSheet(item: $shareItem)
        // Never presented at zero capacity; the 1 is only the dismissed
        // modifier's placeholder count, not an item anyone can pick.
        .photosPicker(isPresented: Binding(get: { showsPhotoPicker && store?.mediaPickerMaxSelectionCount != nil }, set: { showsPhotoPicker = $0 }), selection: $photoSelection, maxSelectionCount: store?.mediaPickerMaxSelectionCount ?? 1, matching: .any(of: [.images, .videos]))
        .onChange(of: photoSelection) { _, items in
            guard !items.isEmpty else { return }
            photoSelection = []
            Task { await store?.addPhotos(items) }
        }
        .sheet(isPresented: $showsPollCreator) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    CommentPollCreator { question, options, hours in store?.addPoll(question: question, options: options, hours: hours) }
                }
            }
            .modulaSheetStyle()
        }
        .fileImporter(isPresented: $showsFileImporter, allowedContentTypes: [.pdf, .plainText, .rtf, .zip, .audio, .data], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            Task { await store?.addFile(url) }
        }
        .translationPresentation(isPresented: Binding(get: { translating != nil }, set: { if !$0 { translating = nil } }), text: translating ?? "")
        .fullScreenCover(isPresented: $showsScanner) {
            CommentDocumentScanner { pages in Task { for page in pages { await store?.addCameraImage(page) } } }
                .ignoresSafeArea()
        }
        .sheet(item: $moneyTipRecipient) { recipient in
            ModulaSheet(sizing: .form) {
                MoneyTipSheetHost(recipient: recipient)
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsSketch) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .full) {
                    CommentSketchSheet { image in Task { await store?.addCameraImage(image) } }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsContactPicker) {
            Group {
                CommentContactPicker { text in insertIntoDraft(text) }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsEventSheet) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    CommentEventSheet { text in insertIntoDraft(text) }
                }
                }
            .modulaSheetStyle()
        }
        .fileImporter(isPresented: $showsAudioImporter, allowedContentTypes: [.audio, .mp3, .mpeg4Audio, .wav], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            Task { await store?.addFile(url) }
        }
        .onChange(of: mediaPanelActive) { _, open in
            if open { onExpand?() }
            onComposingChange?(composerActive)
        }
        // Writing a comment gets the full sheet, so the feed never shows behind the composer.
        // The tray report below is the last word when "+" turns the
        // keyboard off: the sheet stays large-only while the tray is up.
        .onChange(of: composerFocused) { _, focused in
            if focused { onExpand?() }
            onComposingChange?(composerActive)
        }
        .onChange(of: mediaStage) { _, stage in if stage.isExpanded { onExpand?() } }
        .fullScreenCover(isPresented: $showsCamera) {
            CommentCameraPicker { image in Task { await store?.addCameraImage(image) } }
                .ignoresSafeArea()
        }
        // Live comments over the messaging socket while this sheet is open (capability
        // `liveComments`); without it the paused-in-background poll above stays the source.
        .task(id: postID) {
            await app.messaging.followPostComments(postID)
        }
        .onDisappear {
            app.messaging.unfollowPostComments(postID)
            store?.flushDraft()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { store?.flushDraft() }
        }
        .task(id: app.messaging.postCommentPulse[postID] ?? 0) {
            guard (app.messaging.postCommentPulse[postID] ?? 0) > 0 else { return }
            // Coalesce bursts (several replies / reactions in a row) into one refetch.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await store?.applyLiveUpdate()
        }
        .task(id: app.messaging.postEngagement[postID]) {
            guard app.messaging.postEngagement[postID] != nil else { return }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await store?.refreshPost()
        }
        .task(id: postID) {
            let created = PostCommentsStore(
                client: app.client,
                postState: app.posts,
                postID: postID,
                capabilities: app.postActions.capabilities,
                actingActorId: app.actingActor.actingActorId
            )
            store = created
            sortActingActorId = app.actingActor.actingActorId
            sort = CommentSortPreference.load(actingActorId: sortActingActorId)
            restoredDraft = created.draft.isEmpty ? nil : created.draft
            await created.load()
            await scanAssistantDrafts(in: created)
            #if DEBUG
            switch DebugSettingsHarness.composerState {
            case "stickers": mediaPanelTab = .stickers; mediaPanelActive = true
            case "poll": showsPollCreator = true
            case "menu":
                try? await Task.sleep(for: .milliseconds(600))
                menuComment = created.items.first
            case "format":
                created.draft = "Shipping **rich comments** with ||spoilers|| and `code` #modula"
                composerFocused = true
            default: break
            }
            #endif
        }
        .accessibilityIdentifier(isSheet ? "post.comments.sheet" : "post.comments")
        .sheet(item: $assistantDraft) { draft in
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    MascotAssistantDraftSheet(
                        draft: draft,
                        onSend: { text in
                            guard let store,
                                  store.stageAssistantReply(text: text, comment: store.items.first { $0.id == draft.commentID })
                            else { return }
                            Task {
                                // I01: celebrate only once the server acknowledged.
                                if await store.send() { assistantBrain.react(.celebrate) }
                            }
                        },
                        onDiscard: {
                            assistantBrain.react(.shy)
                        }
                    )
                }
            }
            .modulaSheetStyle()
        }
        .onChange(of: store?.items.map(\.id) ?? []) { _, _ in
            guard let store else { return }
            Task { await scanAssistantDrafts(in: store) }
        }
        #if DEBUG
        .onAppear {
            if DebugSettingsHarness.composerState == "gifs" {
                mediaPanelTab = .gifs
                mediaPanelActive = true
            }
        }
        #endif
    }

    /// Keyword assistant: only on posts the viewer authored; drafts a reply and never auto-posts unless enabled.
    @MainActor
    private func scanAssistantDrafts(in store: PostCommentsStore) async {
        let assistant = MascotAssistantStore.shared
        guard assistant.enabled, let resident = assistant.resident else { return } // A0: no resident, no draft
        let me = app.auth.account?.primaryHandle ?? ""
        guard !me.isEmpty,
              let author = store.postAuthorHandle,
              author.caseInsensitiveCompare(me) == .orderedSame else { return }

        for comment in store.items {
            // Don't reply to ourselves.
            if comment.author?.handle.caseInsensitiveCompare(me) == .orderedSame { continue }
            let cid = comment.id
            if assistantHandled.contains(cid) { continue }
            guard let match = assistant.match(in: comment.text) else { continue }
            assistantHandled.insert(cid)
            assistantBrain.react(.curious)
            assistantBrain.burst(.sparkle)
            MascotSound.shared.play(.pop, origin: .ambient)
            HapticEngine.shared.play(.selection)

            let draftText = await MascotAssistantVoice.draftReply(
                resident: resident,
                keyword: match.keyword,
                commentText: comment.text,
                context: assistant.context
            )
            let draft = MascotAssistantDraft(
                commentID: cid,
                keyword: match.keyword,
                originalText: comment.text,
                draftText: draftText,
                residentName: resident.displayName
            )
            if assistant.autoSend {
                // Explicit opt-in path — still surfaces briefly then sends,
                // but never over a comment the user is writing (I04), and
                // never celebrates a send that failed (I01).
                if store.stageAssistantReply(text: draftText, comment: comment, quietly: true), await store.send() {
                    assistantBrain.react(.celebrate)
                }
            } else {
                assistantDraft = draft
            }
            break // one draft at a time
        }
    }

    private var displayedCount: Int {
        // One definition everywhere: total comments *including replies* — the same number the
        // server's replyCount reports (the old root-only count read 25 vs 30).
        let live = store?.items.count ?? 0
        return max(commentCount ?? 0, live)
    }

    private var conversationHeader: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
        HStack(spacing: ModulaSpacing.xs) {
            // One horizontal title: "Comments" + a quiet glass count badge. Fixed size so it can
            // never be squeezed into a vertical column by the buttons beside it.
            HStack(spacing: 6) {
                if PostCommentsTitlePolicy.showsInlineTitle(isSheet: isSheet, hasHostHeader: header != nil) {
                    Text("Comments")
                        .font(.headline)
                        .lineLimit(1)
                }
                if displayedCount > 0 {
                    Text("\(displayedCount)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .frame(minHeight: 20)
                        .background(Capsule().fill(Color.primary.opacity(0.1)))
                        .contentTransition(.numericText(value: Double(displayedCount)))
                        .accessibilityLabel("\(displayedCount) comments")
                }
            }
            .fixedSize()
            .layoutPriority(2)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            // Sort and search share one glass control (Andrei,
            // 2026-12-16: "can you make them an shared control") --
            // the same ModulaHeaderActionGroup capsule, divider and
            // glass as the top-right search, bell and chat pill,
            // standalone here because no toolbar draws it. One
            // height for both halves, each a full 44-point target;
            // the close X stays its own separate circle beside it.
            // "Collapse all replies" still lives in the sort menu
            // (no stray floating button in the header), and search
            // still opens the same field under the header.
            ModulaHeaderActionGroup(standalone: true) {
                Menu {
                    Picker("Sort comments", selection: Binding(get: { sort }, set: {
                        sort = $0
                        CommentSortPreference.save($0, actingActorId: sortActingActorId)
                        HapticEngine.shared.play(.selection)
                    })) {
                        ForEach(CommentSort.allCases) { option in
                            VStack(alignment: .leading) {
                                Text(option.title)
                                Text(option.explanation)
                            }
                            .tag(option)
                        }
                    }
                    Picker("Show comments from", selection: Binding(get: { commentFilter }, set: { value in
                        withAnimation(reduceMotion ? nil : .snappy) { commentFilter = value }
                        HapticEngine.shared.play(.selection)
                    })) {
                        ForEach(CommentFilter.allCases) { option in
                            Label(option.title, systemImage: option.symbol).tag(option)
                        }
                    }
                    if let store, store.expandedReplies.count > 1 {
                        Divider()
                        Button("Collapse all replies", systemImage: "arrow.up.and.line.horizontal.and.arrow.down") {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { store.collapseAllReplies() }
                            HapticEngine.shared.play(.selection)
                        }
                    }
                } label: {
                    HStack(spacing: ModulaSpacing.xxs) {
                        Text(sort.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, ModulaSpacing.sm)
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Sort comments")
                .accessibilityValue(sort.title)
                .accessibilityHint(sort.explanation)
                .accessibilityIdentifier("comments.sort.menu")
                Button {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .easeOut(duration: 0.22)) {
                        showsSearch.toggle()
                        if !showsSearch { searchText = "" }
                    }
                    HapticEngine.shared.play(.selection)
                } label: {
                    Image(systemName: showsSearch ? "xmark.circle.fill" : "magnifyingglass")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.primary.opacity(0.75))
                        .frame(width: ModulaLayout.minimumTouch,
                               height: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showsSearch ? "Close search" : "Search comments")
            }
            .fixedSize()
            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.primary.opacity(0.75))
                        .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .modulaGlass(in: Circle(), interactive: true, specular: true)
                .frame(width: 44, height: 44)
                .accessibilityLabel("Close comments")
            }
        }
        .padding(.horizontal, isSheet ? ModulaLayout.contentInset : 0)
        .padding(.top, isSheet ? 16 : 8)
        .padding(.bottom, isSheet ? 6 : 0)
        // Swipe down on the header to dismiss the sheet (close X still works).
        .gesture(
            DragGesture(minimumDistance: 20)
                .onEnded { value in
                    guard isSheet, let onClose else { return }
                    let down = value.translation.height
                    guard down > 56, down > abs(value.translation.width) * 1.2 else { return }
                    HapticEngine.shared.play(.selection)
                    onClose()
                }
        )
        .accessibilityHint(isSheet ? "Swipe down to close" : "")
        if commentFilter != .everyone {
            // Round 50: the active "show from" filter, one tap to clear (shared ModulaChip).
            HStack {
                ModulaChip(title: "Showing: \(commentFilter.title)", selected: true, symbol: "xmark", size: .small) {
                    withAnimation(reduceMotion ? nil : .snappy) { commentFilter = .everyone }
                    HapticEngine.shared.play(.selection)
                }
                .accessibilityLabel("Showing comments from \(commentFilter.title). Clear filter")
                .accessibilityIdentifier("comments.filter.clear")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, isSheet ? ModulaLayout.contentInset : 0)
            .transition(.opacity)
        }
        if showsSearch {
            ModulaGlassSearchField(prompt: "Search comments", text: $searchText)
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityIdentifier("post.comments.search")
        }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let store {
            if store.isLoading && store.items.isEmpty {
                VStack(spacing: 14) {
                    ProgressView()
                    Text("Loading comments…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
                .padding(.horizontal, ModulaSpacing.md)
                .padding(.top, ModulaSpacing.xs)
                .accessibilityLabel("Loading comments")
            } else if let loadError = store.loadError, store.items.isEmpty {
                ContentUnavailableView {
                    Label("Couldn't load comments.", systemImage: "bubble.left.and.exclamationmark.bubble.right")
                } description: {
                    Text(loadError)
                } actions: {
                    Button("Retry") {
                        Task { await store.load() }
                    }
                    .modulaGlass(in: Capsule(), interactive: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, ModulaSpacing.sm)
                .accessibilityIdentifier("post.comments.error")
            } else if store.items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.title2)
                        .foregroundStyle(.primary)
                    Text("Start the conversation")
                        .font(.subheadline.weight(.semibold))
                    Text("Be the first to leave a comment.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .padding(.horizontal, ModulaSpacing.md)
                .padding(.top, ModulaSpacing.xs)
            } else if (!searchText.isEmpty || commentFilter != .everyone) && filteredRoots(store).isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: searchText.isEmpty ? commentFilter.symbol : "magnifyingglass")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text(searchText.isEmpty ? (commentFilter == .mine ? "You haven't commented yet" : "No comments from the post author") : "No matching comments")
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                    Text(searchText.isEmpty ? "Switch the filter back to Everyone to see all comments." : "Try a different name or phrase.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                LazyVStack(alignment: .leading, spacing: 10) {
                    // Keyed on scene activity too: polling stops in the background / app switcher
                    // (it kept firing every 25 s there) and resumes on return.
                    Color.clear.frame(height: 0)
                        .task(id: CommentPollKey(postID: store.postID, active: scenePhase == .active,
                                                 live: app.messaging.livePostIDs.contains(store.postID))) {
                            guard scenePhase == .active,
                                  !app.messaging.livePostIDs.contains(store.postID) else { return }
                            while !Task.isCancelled {
                                try? await Task.sleep(for: .seconds(25))
                                guard !Task.isCancelled else { return }
                                await store.checkForNewComments()
                            }
                        }
                    if store.newCommentCount > 0, searchText.isEmpty {
                        ModulaFloatingPill(title: store.newCommentCount == 1 ? "1 new comment" : "\(store.newCommentCount) new comments",
                                           symbol: "arrow.up", identifier: "comments.newPill") {
                            Task { await store.showNewComments() }
                        }
                        .frame(maxWidth: .infinity)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    let rootList = filteredRoots(store)
                    ForEach(rootList) { comment in
                        commentRow(comment, store: store)
                            .onAppear { prefetchMoreIfNeeded(comment, in: rootList, store: store) }
                        let replies = filteredReplies(store, parent: comment)
                        if store.expandedReplies.contains(comment.id) || (!searchText.isEmpty && !replies.isEmpty) {
                            ForEach(replies) { reply in
                                commentRow(reply, store: store, indented: true)
                                    // Replies unfold from their parent instead of popping in.
                                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8)))
                            }
                            if searchText.isEmpty, let waiting = store.pendingNewReplies[comment.id], !waiting.isEmpty {
                                Button {
                                    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .easeOut(duration: 0.2)) {
                                        store.showPendingReplies(for: comment.id)
                                    }
                                    HapticEngine.shared.play(.selection)
                                } label: {
                                    HStack(spacing: ModulaSpacing.xs) {
                                        Image(systemName: "arrow.down").font(.caption2.weight(.bold))
                                        Text(waiting.count == 1 ? "1 new reply" : "\(waiting.count) new replies")
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 36)
                                    .modulaGlass(in: Capsule(), interactive: true)
                                    .padding(.leading, 42)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("comments.newRepliesPill")
                            }
                            if !replies.isEmpty || comment.replyCount > 0 {
                                Button {
                                    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .easeOut(duration: 0.2)) {
                                        store.collapseReplies(for: comment)
                                    }
                                    HapticEngine.shared.play(.selection)
                                } label: {
                                    HStack(spacing: ModulaSpacing.xs) {
                                        Rectangle().frame(width: 20, height: 1)
                                        Text("Hide replies")
                                        Image(systemName: "chevron.up")
                                            .font(.caption2.weight(.bold))
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 42)
                                    .frame(minHeight: 40)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Hide replies")
                            }
                        } else if comment.replyCount > 0 {
                            Button {
                                Task { await store.loadReplies(for: comment) }
                            } label: {
                                HStack(spacing: ModulaSpacing.xs) {
                                    Rectangle().frame(width: 20, height: 1)
                                    Text("View \(comment.replyCount) \(comment.replyCount == 1 ? "reply" : "replies")")
                                    if store.loadingReplies.contains(comment.id) { ProgressView().controlSize(.mini) }
                                    else { Image(systemName: "chevron.down").font(.caption2.weight(.bold)) }
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.leading, 42)
                                .frame(minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .disabled(store.loadingReplies.contains(comment.id))
                        }
                    }
                    if store.hasMore {
                        Button {
                            Task { await store.loadMore() }
                        } label: {
                            Text(store.isLoadingMore ? "Loading…" : "Load more")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .modulaGlass(in: Capsule(), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .disabled(store.isLoadingMore)
                    }
                }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 36)
        }
    }

    private func roots(_ items: [SocialComment]) -> [SocialComment] {
        items.filter { $0.parentID == nil }
    }

    private func sortedItems(_ items: [SocialComment]) -> [SocialComment] {
        sort.ordered(items)
    }

    private func sortedReplies(_ items: [SocialComment]) -> [SocialComment] {
        // Replies always read chronologically so threads stay coherent.
        items.sorted { $0.createdAt < $1.createdAt }
    }

    /// Starts the next page while ~6 comments are still below, so scrolling doesn't
    /// stop at a "Load more" button.
    private func prefetchMoreIfNeeded(_ comment: SocialComment, in list: [SocialComment], store: PostCommentsStore) {
        guard searchText.isEmpty, store.hasMore, !store.isLoadingMore,
              let index = list.lastIndex(where: { $0.id == comment.id }),
              index >= list.count - 6 else { return }
        Task { await store.loadMore() }
    }

    /// Sorted/filtered roots and replies, recomputed only when the comments, sort or search
    /// change — not on every body pass (typing, focus, panels used to re-sort the whole list and
    /// re-filter every reply thread per keystroke).
    private func filteredRoots(_ store: PostCommentsStore) -> [SocialComment] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let memo = listMemo
        if memo.valid, memo.sort == sort, memo.query == q, memo.filter == commentFilter, memo.items == store.items { return memo.roots }
        let base = roots(sortedItems(store.items))
        var grouped: [SocialCommentID: [SocialComment]] = [:]
        for item in store.items { if let parent = item.parentID { grouped[parent, default: []].append(item) } }
        memo.repliesByParent = grouped.mapValues { sortedReplies($0) }
        let searched = q.isEmpty ? base : base.filter { comment in
            matchesSearch(comment, query: q)
                || (memo.repliesByParent[comment.id] ?? []).contains { matchesSearch($0, query: q) }
        }
        if commentFilter == .everyone {
            memo.roots = searched
        } else {
            let wantsAuthor = commentFilter == .author
            var kept: [SocialComment] = []
            for comment in searched {
                let replies = memo.repliesByParent[comment.id] ?? []
                let matches = wantsAuthor
                    ? (isOP(comment) || replies.contains { isOP($0) })
                    : (isOwn(comment) || replies.contains { isOwn($0) })
                if matches { kept.append(comment) }
            }
            memo.roots = kept
        }
        memo.items = store.items
        memo.filter = commentFilter
        memo.sort = sort
        memo.query = q
        memo.valid = true
        return memo.roots
    }

    private func filteredReplies(_ store: PostCommentsStore, parent: SocialComment) -> [SocialComment] {
        _ = filteredRoots(store)
        let base = listMemo.repliesByParent[parent.id] ?? []
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        // When searching, show matching replies even if parent thread wasn't expanded visually.
        return base.filter { matchesSearch($0, query: q) }
    }

    private func matchesSearch(_ comment: SocialComment, query: String) -> Bool {
        if comment.text.lowercased().contains(query) { return true }
        if comment.author?.displayName.lowercased().contains(query) == true { return true }
        if comment.author?.handle.lowercased().contains(query) == true { return true }
        return false
    }

    /// A comment that is only a link (optionally behind a repost glyph) renders as just the link card.
    static func isBareLink(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "🔁↻⟳"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(" "), let url = URL(string: trimmed), let scheme = url.scheme else { return false }
        return scheme == "http" || scheme == "https"
    }

    /// Round 62: heart over its count in a fixed trailing column, level with the byline.
    private func commentLikeButton(_ comment: SocialComment, store: PostCommentsStore) -> some View {
        let liked = comment.viewerReaction == "like"
        return Button {
            Task { await store.react(comment, type: "like") }
            if !app.actingActor.isActingAsNonPrimary { HapticEngine.shared.play(.confirmation) }
        } label: {
            VStack(spacing: 1) {
                Image(systemName: liked ? "heart.fill" : "heart")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(liked ? Color.red : Color.secondary)
                    .symbolEffect(.bounce, value: ModulaEffectGate.reduceMotion(reduceMotion) ? false : liked)
                Text(comment.likeCount > 0 ? "\(comment.likeCount)" : " ")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            .frame(width: 36, height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(liked ? "Unlike" : "Like")
        .accessibilityValue(comment.likeCount > 0 ? "\(comment.likeCount)" : "")
    }

    private func toggleSpoiler(_ id: SocialCommentID) {
        withAnimation(.easeInOut(duration: 0.2)) {
            if revealedSpoilers.contains(id) { revealedSpoilers.remove(id) } else { revealedSpoilers.insert(id) }
        }
        HapticEngine.shared.play(.selection)
    }

    private func commentRow(_ comment: SocialComment, store: PostCommentsStore, indented: Bool = false) -> some View {
        // Round 38 speed: per-row values computed once (ViewThatFits builds both layouts).
        let stamp = ActivityRelativeTime.string(from: comment.createdAt)
        let hasSpoiler = ModulaRichText.hasSpoiler(comment.text)
        // Round 62: replies indent so their avatar lines up under the parent's text (no accent
        // bar); the like button sits in a fixed trailing column level with the name.
        let avatarSize: CGFloat = indented ? 26 : 34
        return HStack(alignment: .top, spacing: 10) {
            if indented {
                Color.clear.frame(width: 34)
            }
            if let author = comment.author {
                Button { openProfile(author.routeID) } label: {
                    ModulaAvatar(initials: author.initials, url: author.avatarURL, size: avatarSize)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open \(author.displayName)’s identity")
            } else {
                Circle().fill(Color.primary.opacity(0.08)).frame(width: avatarSize, height: avatarSize)
            }
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                HStack(alignment: .top, spacing: ModulaSpacing.xs) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            CommentRowByline(
                                name: comment.author?.displayName ?? "Someone",
                                handle: comment.author?.handle,
                                stamp: stamp,
                                edited: comment.isEdited
                            )
                            if let author = comment.author {
                                ProfileBadgeBylineIcon(badges: author.badges, size: 11)
                                // Company Pages §2.4: the affiliation
                                // badge in the comment byline, only from
                                // the comment DTO's author affiliations.
                                AffiliationBylineBadge(affiliations: author.affiliations, size: 14)
                            }
                        }
                        if isOP(comment) || comment.pinned {
                            HStack(spacing: ModulaSpacing.xxs) {
                                if isOP(comment) {
                                    Text("Author")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.primary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color.primary.opacity(0.08), in: Capsule())
                                        .accessibilityLabel("Original poster")
                                }
                                if comment.pinned {
                                    Label("Pinned", systemImage: "pin.fill")
                                        .font(.caption2.weight(.bold))
                                        .labelStyle(.titleAndIcon)
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color.primary.opacity(0.06), in: Capsule())
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    commentLikeButton(comment, store: store)
                }
                if let quoted = comment.quoted {
                    // Find 253a: the quoted words go through the same visible
                    // text as everywhere else, in the label as well as on
                    // screen; a deleted quote contributes nothing at all.
                    let quotedText = quoted.deleted ? "Comment deleted" : ModulaRichText.plainText(quoted.text)
                    VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                        Text(quoted.authorName ?? "Comment").font(.caption.weight(.semibold))
                        Text(quotedText).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .leading) { Capsule().fill(app.appearance.liveAccent).frame(width: 3) }
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityLabel("Quoting \(quoted.authorName ?? "a comment"): \(quotedText)")
                }
                let local = ModulaLocalSticker.parse(comment.text)
                if !local.stickers.isEmpty {
                    ModulaLocalStickerRow(stickers: local.stickers)
                }
                // A sticker this build has no artwork for is said
                // plainly, as in chat -- extract() used to strip the
                // token and leave nothing in its place.
                if !local.unavailableTokens.isEmpty {
                    ModulaUnavailableStickerRow(count: local.unavailableTokens.count)
                }
                if !local.text.isEmpty, !Self.isBareLink(local.text) {
                    // Round 38: very long comments fold to eight lines until "Read more".
                    let foldable = CommentFold.isLong(local.text)
                    let folded = foldable && !unfolded.contains(comment.id)
                    Text(CommentRichTextCache.attributed(local.text, reveal: revealedSpoilers.contains(comment.id)))
                        .font(.body)
                        .lineSpacing(3)
                        .lineLimit(folded ? CommentFold.collapsedLines : nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onTapGesture {
                            guard hasSpoiler else { return }
                            toggleSpoiler(comment.id)
                        }
                        .accessibilityHint(hasSpoiler ? "Contains a spoiler." : "")
                        // Find 253a: a tap gesture on text is not a reliable
                        // VoiceOver control, so reveal and hide are named
                        // actions on the comment itself.
                        .accessibilityActions {
                            if hasSpoiler {
                                Button(revealedSpoilers.contains(comment.id) ? "Hide spoiler" : "Reveal spoiler") {
                                    toggleSpoiler(comment.id)
                                }
                            }
                        }
                    if foldable {
                        Button(folded ? "Read more" : "Show less") {
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                                if folded { unfolded.insert(comment.id) } else { unfolded.remove(comment.id) }
                            }
                            HapticEngine.shared.play(.selection)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("comment.fold")
                    }
                }
                if !comment.media.isEmpty {
                    CommentMediaContent(media: comment.media, postID: postID,
                                        votePaused: app.actingActor.isActingAsNonPrimary) { option in
                        Task { await store.vote(comment, option: option) }
                    }
                }
                if let url = ModulaLinkDetector.firstWebURL(in: ModulaRichText.redactingHiddenContent(in: comment.text)), comment.media.isEmpty {
                    ModulaRichLinkCard(url: url, compact: true, shareGate: .post(postID))
                }
                if !comment.reactions.isEmpty {
                    CommentReactionChips(reactions: comment.reactions, viewerReaction: comment.viewerReaction,
                                         reactionPaused: app.actingActor.isActingAsNonPrimary) { type in
                        Task { await store.react(comment, type: type) }
                    }
                }
                HStack(spacing: ModulaSpacing.md) {
                    Button {
                        store.quoting = nil
                        store.replyingTo = comment
                        composerFocused = true
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Text("Reply")
                            .frame(minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("comment.reply")
                    if indented, let parentID = comment.parentID {
                        Button {
                            scrollTarget = parentID
                            HapticEngine.shared.play(.selection)
                            flash(parentID)
                        } label: {
                            Label("Parent", systemImage: "arrow.up.to.line")
                        }
                        .accessibilityLabel("Jump to parent comment")
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .frame(minHeight: 32, alignment: .leading)
            }
        }
        .padding(.vertical, ModulaSpacing.hairline)
        // The whole row (including blank space beside short comments) takes the swipe.
        .frame(maxWidth: .infinity, alignment: .leading)
        // Round 38: soft flash after "Parent" jumps here.
        .background { CommentFlashHighlight(active: flashID == comment.id, tint: app.appearance.liveAccent) }
        .contentShape(Rectangle())
        .id(comment.id)
        // Swipe left to reply (Telegram-style) + double-tap like. Drag/burst state lives in the
        // row modifier so a swipe re-renders one row, not the whole comments sheet.
        .modifier(CommentRowSwipeModifier(
            accent: app.appearance.liveAccent,
            reduceMotion: reduceMotion,
            reactionPaused: app.actingActor.isActingAsNonPrimary,
            onReply: {
                store.quoting = nil
                store.replyingTo = comment
                composerFocused = true
            },
            onDoubleTap: {
                Task { await store.react(comment, type: "like") }
            }
        ))
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Reply") { store.replyingTo = comment; composerFocused = true }
        .accessibilityAction(named: "Like") {
            Task { await store.react(comment, type: "like") }
        }
        .onLongPressGesture(minimumDuration: 0.35) {
            HapticEngine.shared.play(.actionConfirmed)
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .easeOut(duration: 0.22)) { menuComment = comment }
        }
        .accessibilityAction(named: "More actions") { menuComment = comment }
    }

    /// Round 38: flash `id` for a moment after a jump.
    private func flash(_ id: SocialCommentID) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(320))
            flashID = id
            try? await Task.sleep(for: .seconds(CommentFlashTiming.holdSeconds))
            if flashID == id { flashID = nil }
        }
    }

    private func isOwn(_ comment: SocialComment) -> Bool {
        // Empty handles (deleted authors, signed out) must never read as "mine".
        guard let handle = comment.author?.handle, !handle.isEmpty,
              let own = app.auth.account?.primaryHandle, !own.isEmpty else { return false }
        return handle.caseInsensitiveCompare(own) == .orderedSame
    }

    private func isOP(_ comment: SocialComment) -> Bool {
        guard let postAuthorID, let authorID = comment.author?.id else { return false }
        return authorID == postAuthorID
    }

    @ViewBuilder
    private func commentMenu(_ comment: SocialComment, store: PostCommentsStore) -> some View {
        Section {
            Button { menuComment = nil; store.quoting = nil; store.replyingTo = comment; composerFocused = true } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
            if comment.parentID == nil {
                Button { menuComment = nil; store.replyingTo = nil; store.quoting = comment; composerFocused = true } label: { Label("Quote", systemImage: "quote.opening") }
            }
            Button {
                menuComment = nil
                Task { await store.react(comment, type: "like") }
                if !app.actingActor.isActingAsNonPrimary { HapticEngine.shared.play(.confirmation) }
            } label: { Label(comment.viewerReaction == "like" ? "Unlike" : "Like", systemImage: comment.viewerReaction == "like" ? "heart.slash" : "heart") }
            Button {
                menuComment = nil
                // A comment inherits its post's audience: no copy out of
                // a followers-only or private thread.
                PostSharing.ifPublic(postID: postID, app: app, otherwise: { _ in explainShare() }) { _ in
                    UIPasteboard.general.string = ModulaLocalSticker.replacingVisibleTokens(in: comment.text)
                    HapticEngine.shared.play(.lightImpact)
                }
            } label: { Label("Copy", systemImage: "doc.on.doc") }
            Button {
                menuComment = nil
                // Comments have no stable public address, so the post is
                // the shareable thing — through the one checked sheet.
                explainShare()
            } label: { Label("Share post", systemImage: "square.and.arrow.up") }
            if !comment.text.isEmpty {
                Button { menuComment = nil; translating = comment.text } label: { Label("Translate", systemImage: "translate") }
            }
            // modula Money: gates itself, absent for a normal user until
            // payments are real and this author is positively eligible.
            if !isOwn(comment), app.auth.isSignedIn, let author = comment.author {
                MoneyTipMenuButton(recipient: MoneyTipRecipient(
                    handle: author.handle, displayName: author.displayName,
                    avatarURL: author.avatarURL, identityKind: nil, context: .comment)) {
                    menuComment = nil
                    moneyTipRecipient = MoneyTipRecipient(
                        handle: author.handle, displayName: author.displayName,
                        avatarURL: author.avatarURL, identityKind: nil, context: .comment)
                }
            }
        }
        Section {
            if comment.parentID == nil, let author = store.postAuthorHandle,
               author.caseInsensitiveCompare(app.auth.account?.primaryHandle ?? "") == .orderedSame {
                Button { menuComment = nil; Task { await store.setPinned(comment, pinned: !comment.pinned) } } label: {
                    Label(comment.pinned ? "Unpin" : "Pin", systemImage: comment.pinned ? "pin.slash" : "pin")
                }
            }
        }
        Section {
            if isOwn(comment) {
                Button(role: .destructive) { menuComment = nil; Task { await store.delete(comment) } } label: { Label("Delete", systemImage: "trash") }
                    .foregroundStyle(.red)
            } else {
                if app.postActions.capabilities.reportComment {
                    Menu {
                        ForEach(ModulaReportCategory.allCases) { category in
                            Button(category.title) { menuComment = nil; Task { await store.report(comment, category: category) } }
                        }
                    } label: { Label("Report", systemImage: "exclamationmark.bubble") }
                }
                Button { menuComment = nil; muteAuthor(comment, store: store) } label: {
                    Label("Mute author", systemImage: "speaker.slash")
                }
            }
        }
    }

    /// Everything Greenfield comments accept: photos/videos and files (attachment pipeline),
    /// camera, GIFs (GIF proxy), first-party stickers, polls and a shared location.
    private var attachmentOptions: [ModulaComposerAttachmentOption] {
        typealias O = ModulaComposerAttachmentOption
        var options = [O(id: "photos", title: "Photos", systemImage: "photo.on.rectangle", tint: .blue)]
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            options.append(O(id: "camera", title: "Camera", systemImage: "camera.fill", tint: .gray))
        }
        options += [
            O(id: "gif", title: "GIF", systemImage: "play.square.stack.fill", tint: .purple),
            O(id: "sticker", title: "Sticker", systemImage: "seal.fill", tint: .orange),
            O(id: "poll", title: "Poll", systemImage: "chart.bar.fill", tint: .green),
            O(id: "location", title: locating ? "Locating…" : "Location", systemImage: "location.fill", tint: .teal),
            O(id: "file", title: "File", systemImage: "doc.fill", tint: .indigo),
            O(id: "voice", title: "Voice note", systemImage: "waveform", tint: .red),
        ]
        if CommentDocumentScanner.isSupported {
            options.append(O(id: "scan", title: "Scan", systemImage: "doc.viewfinder.fill", tint: .cyan))
        }
        options += [
            O(id: "sketch", title: "Sketch", systemImage: "scribble.variable", tint: .pink),
            O(id: "link", title: "Link", systemImage: "link", tint: .blue),
            O(id: "event", title: "Event", systemImage: "calendar", tint: .red),
            O(id: "quote", title: "Quote post", systemImage: "quote.bubble.fill", tint: .mint),
            O(id: "code", title: "Code", systemImage: "chevron.left.forwardslash.chevron.right", tint: .gray),
            O(id: "contact", title: "Contact", systemImage: "person.crop.circle.fill", tint: .brown),
            O(id: "audio", title: "Audio", systemImage: "music.note", tint: .orange),
            O(id: "mascot", title: "Moliboo", systemImage: "pawprint.fill", tint: .purple),
        ]
        if UIPasteboard.general.hasImages {
            options.append(O(id: "paste", title: "Paste", systemImage: "doc.on.clipboard.fill", tint: .pink))
        }
        // Find 42: mark what cannot run now, with the reason, before any tap.
        let remaining = store?.remainingMediaCapacity ?? 0
        let kinds = store?.pendingMedia.map(\.kind) ?? []
        return options.map { option in
            var option = option
            option.unavailableReason = CommentAttachmentAvailability.unavailableReason(
                id: option.id, remainingCapacity: remaining,
                hasPoll: kinds.contains(.poll), hasLocation: kinds.contains(.location),
                locating: locating)
            return option
        }
    }

    /// Quote post, Contact, Event and the link and code snippets, at
    /// the caret as a block on its own line (I12), replacing a
    /// selection. The editor commit writes the draft through the
    /// binding; the no-editor fallback is the same pure block insertion
    /// at the end, which is what this used to append by hand, and
    /// nothing inserts over an IME composition.
    private func insertIntoDraft(_ snippet: String) {
        guard let store, !snippet.isEmpty else { return }
        if !editor.insertBlock(snippet) {
            guard !editor.hasMarkedText else { return }
            let edit = ModulaCaretText.blockInsertion(of: snippet, in: store.draft, selection: nil)
            store.draft = (store.draft as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        }
        composerFocused = true
        HapticEngine.shared.play(.selection)
    }

    @ViewBuilder
    /// "Replying to @handle" when the author has a handle; the display name only when they don't.
    private static func composerContext(_ verb: String, author: SocialAuthor?) -> String {
        if let handle = author?.handle, !handle.isEmpty { return "\(verb) @\(handle)" }
        return "\(verb) \(author?.displayName ?? "comment")"
    }

    /// Room above the composer for Moliboo's perch, only while he is
    /// actually perched. He hides while composing (keyboard, tray, panel)
    /// and while the media stage is up, so reserving his 48 pt then was
    /// empty space -- with the old canvas backing, the black band above
    /// the comment field in Andrei's 2026-12-14 screenshot. Pure, so the
    /// tests pin it; the draft is deliberately not read here, because
    /// reading it in this body would re-evaluate the whole comments
    /// surface on every keystroke.
    static func composerHeadroom(mascotShown: Bool, composing: Bool, mediaStageExpanded: Bool) -> CGFloat {
        mascotShown && !composing && !mediaStageExpanded ? 48 : 6
    }

    @ViewBuilder private var composer: some View {
        VStack(spacing: 0) {
            VStack(spacing: ModulaSpacing.xs) {
                if let store, let restoredDraft {
                    CommentRestoredDraftChip(store: store, restored: restoredDraft) { self.restoredDraft = nil }
                }
                // I04: text and reply/quote context are saved per actor +
                // post; staged media is not (uploads, polls, stickers and
                // locations live only in this sheet). Say so while it is
                // staged, not after it has been lost.
                if store?.pendingMedia.isEmpty == false {
                    Text("Attachments aren't saved in the draft — send them before closing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .modulaCommentComposerNotice()
                        .accessibilityIdentifier("post.comment.attachments-not-saved")
                }
                if let error = store?.composerError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .modulaCommentComposerNotice()
                }
                // I10: a failed attachment retries in place; the member
                // never has to find and pick it again.
                if let store {
                    ForEach(store.pendingMedia.filter(\.failed)) { item in
                        HStack(spacing: ModulaSpacing.xs) {
                            Image(systemName: "exclamationmark.triangle").foregroundStyle(.red)
                            Text("\(item.composerAttachment.title) didn’t upload.")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 0)
                            Button("Retry") { Task { await store.retryMedia(id: item.id) } }
                                .font(.caption.weight(.semibold))
                                .accessibilityIdentifier("post.comment.attachment.retry.\(item.id)")
                            Button("Remove") { store.removeMedia(id: item.id) }
                                .font(.caption)
                        }
                        .modulaCommentComposerNotice()
                    }
                }
                if mediaStage.isExpanded, let store, let pickerCapacity = store.mediaPickerMaxSelectionCount {
                    ComposeMediaAttachStage(
                        stage: $mediaStage,
                        accent: app.appearance.liveAccent,
                        idPrefix: "comment.media",
                        height: 340,
                        maxSelectionCount: pickerCapacity,
                        matching: .any(of: [.images, .videos]),
                        cameraModes: [.photo, .video],
                        onPhotosPicked: { items in
                            Task { await store.addPhotos(items) }
                        },
                        onCameraPhoto: { image in
                            Task { await store.addCameraImage(image) }
                        },
                        onCameraVideo: { url in
                            Task { await store.addVideoFile(url) }
                        },
                        // The same real library as the post composer
                        // (2026-12-14): albums, All/Photos/Videos,
                        // numbered multi-select and preview, instead of
                        // a lone system-picker label. Picked assets go
                        // through the comment store's own doors, in
                        // pick order, and the permission-free system
                        // picker stays beside the grid.
                        photoLibrary: photoLibrary,
                        onAssetsPicked: { assets in
                            Task {
                                for asset in assets {
                                    if asset.mediaType == .video {
                                        if let url = await photoLibrary.videoFile(asset) {
                                            await store.addVideoFile(url)
                                        }
                                    } else if let image = await photoLibrary.fullImage(asset) {
                                        await store.addCameraImage(image)
                                    }
                                }
                            }
                        },
                        allowsVideo: true
                    )
                    .padding(.horizontal, ModulaSpacing.sm)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.92, anchor: .bottom).combined(with: .opacity))
                    // No container drag here: the grid scrolls, and the
                    // stage's own header drag is the way down.
                }
                // Instagram-style quick reactions: one tap drops an emoji into an empty comment.
                // Leaf view reads the draft, so typing never re-evaluates this whole sheet
                // (comments list, post header) just to know whether the draft is empty.
                if composerFocused, !mediaStage.isExpanded, let store {
                    CommentQuickEmojiGate(store: store, trailing: commentsMascotShown ? 70 : 12)
                }
                // Composer + perched mascot always sit fully above the emoji/GIF panel
                // (keyboard-replacement), floating on glass over the list like chat.
                ModulaComposer(
                    text: Binding(
                        get: { store?.draft ?? "" },
                        set: { store?.draft = $0 }
                    ),
                    prompt: store?.replyingTo == nil ? "Add a comment…" : "Reply…",
                    enabled: store != nil,
                    sending: store?.isSending == true,
                    attachments: store?.pendingMedia.map(\.composerAttachment) ?? [],
                    showsAttachmentButton: true,
                    externalFocus: Binding(
                        get: { composerFocused },
                        set: { composerFocused = $0 }
                    ),
                    avatar: app.auth.account.map { account in
                        // Company Pages §3.2: while acting as a page the
                        // comment composer carries that identity's image
                        // and initials, not the person's.
                        ModulaComposerAvatar(
                            initials: app.actingActor.actingProfile.map { String($0.displayName.prefix(2)).uppercased() }
                                ?? String(account.displayName?.prefix(2) ?? account.primaryHandle.prefix(2)).uppercased(),
                            url: app.actingActor.actingProfile?.avatarURL ?? app.profile.ownProfile?.avatarURL
                        )
                    },
                    reply: store?.replyingTo.map { ModulaComposerReply(title: Self.composerContext("Replying to", author: $0.author), excerpt: ModulaRichText.plainText($0.text)) }
                        ?? store?.quoting.map { ModulaComposerReply(title: Self.composerContext("Quoting", author: $0.author), excerpt: ModulaRichText.plainText($0.text)) },
                    onCancelReply: { store?.replyingTo = nil; store?.quoting = nil },
                    attachmentOptions: attachmentOptions,
                    onAttachmentOption: handleAttachmentOption,
                    onRemoveAttachment: { store?.removeMedia(id: $0.id) },
                    characterLimit: PostCommentsStore.characterLimit,
                    mentionSuggestions: store?.mentionSuggestions ?? [],
                    onMentionQuery: { store?.updateMentionQuery($0) },
                    mediaPanelActive: Binding(
                        get: { mediaPanelActive },
                        set: { value in
                            if value {
                                mediaPanelTab = .emoji
                                stickerSection = nil
                                withAnimation(.easeOut(duration: 0.22)) {
                                    mediaStage = .collapsed
                                }
                            }
                            mediaPanelActive = value
                        }
                    ),
                    hashtagSuggestions: store?.hashtagSuggestions ?? [],
                    onHashtagQuery: { store?.updateHashtagQuery($0) },
                    showsFormatting: true,
                    // Public comments opt in (find 560); the rich editor
                    // protects code, quotes, links and typed references.
                    writingTools: .complete,
                    onVoiceNote: { note in Task { await store?.addVoiceNote(note) } },
                    mascot: .comments,
                    // One stable bar docked to the keyboard (the collapsed pill + docked bar read as two inputs).
                    collapsesWhenUnfocused: false,
                    // Moliboo steps aside while typing / the tray is open so he never sits on the
                    // composer or the tray; he's back on the perch at rest.
                    hidesMascotWhileComposing: true,
                    // Never over the composer / formatting bar while the keyboard or a panel is up.
                    hidesMascot: composerFocused || mediaPanelActive,
                    onTrayChange: { open in
                        attachTrayOpen = open
                        if open {
                            // One panel at a time, as with the emoji panel:
                            // the photo/camera stage above the field steps
                            // away instead of stacking over the tray.
                            withAnimation(.easeOut(duration: 0.22)) { mediaStage = .collapsed }
                            onExpand?()
                        }
                        onComposingChange?(composerActive)
                    },
                    editorController: editor,
                    modulaKeyboardSurface: true,
                    onSend: {
                        // I01: no success island, haptic or wording until the
                        // server acknowledged this exact send. The composer
                        // sending state is the in-flight feedback; a failure
                        // surfaces through the composer error alone. The
                        // reply/comment wording is captured at submit, so
                        // retargeting the composer in flight cannot relabel it.
                        guard let store else { return }
                        let wasReply = store.replyingTo != nil
                        let accent = app.appearance.liveAccent
                        Task {
                            if await store.send() {
                                IslandSendEffect.shared.fire(wasReply ? "Reply sent" : "Comment sent", accent: accent)
                            }
                        }
                    }
                )
                // The shared dock inset, so the field, its tray, the
                // emoji panel and the modula keyboard are one footprint
                // (Andrei, 2026-12-17) -- comments alone sat 6pt wider.
                .padding(.horizontal, ComposerDockPanelLayout.horizontalInset)
                .accessibilityIdentifier("post.comment.composer")
            }
            // Reserve headroom for Moliboo only while he perches on the bar
            // (see composerHeadroom); no backing behind the zone in any state.
            .padding(.top, Self.composerHeadroom(mascotShown: commentsMascotShown,
                                                 composing: composerActive,
                                                 mediaStageExpanded: mediaStage.isExpanded))
            .padding(.bottom, mediaPanelActive ? 10 : 8)
            .frame(maxWidth: .infinity)
            // No background here, in any state (Andrei, 2026-12-14: the
            // comments were having an opaque background, which we
            // shouldn't). This zone used to paint the canvas over the list:
            // fully opaque while the media panel was up, a 0.92-0.96 canvas
            // gradient at rest and docked to the keyboard. Over a dark
            // canvas that read as a black slab around the field, it hid the
            // post and comments the glass panel below is meant to float
            // over, and it was the one composer in the app that had one --
            // chat's bar and panel float with nothing behind them. Readability
            // never needed it: the field, the tray, the attach stage and the
            // panel each carry their own glass, and the notices above the
            // field carry a small frosted panel each
            // (modulaCommentComposerNotice). Deleting it also deletes a
            // full-width gradient pass from every keyboard and scroll frame.
            // Keep the composer + mascot above the panel even if a glass layer tries to float.
            .zIndex(2)

            if mediaPanelActive {
                ModulaComposerMediaPanel(
                    client: app.client,
                    initialTab: mediaPanelTab,
                    initialStickerSection: stickerSection,
                    onEmoji: { emoji in
                        // At the caret, verbatim (I12); appending only when
                        // there is no editor, never over an IME composition.
                        if !editor.insert(emoji), !editor.hasMarkedText { store?.draft.append(emoji) }
                    },
                    onGif: { gif in
                        store?.addGif(gif)
                        mediaPanelActive = false
                    },
                    onSticker: { sticker in
                        store?.addSticker(sticker)
                        mediaPanelActive = false
                    },
                    surface: .comments,
                    onPanelPick: { pick in
                        switch pick {
                        case .text(let piece):
                            if !editor.insert(piece), !editor.hasMarkedText { store?.draft.append(piece) }
                        case .media(let url):
                            // Bounded download + the normal attachment
                            // upload, never a staged GIF (see addPanelMedia).
                            mediaPanelActive = false
                            Task { await store?.addPanelMedia(url) }
                        }
                    }
                )
                .id("\(mediaPanelTab.rawValue)-\(stickerSection ?? "")")
                .modulaFloatingMediaPanel()
                .zIndex(1)
            }
        }
        // No solid fill anywhere in the dock: composer and panel float over the
        // list like chat's, each on its own glass.
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .easeOut(duration: 0.22), value: mediaPanelActive)
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .easeOut(duration: 0.22), value: mediaStage)
        .gesture(
            DragGesture(minimumDistance: PostGestureThresholds.dragActivationDistance)
                .onEnded { value in
                    // Swipe up from comment bar expands sheet — sheet detents handle presentation.
                    guard value.translation.height < -PostGestureThresholds.commentSheetThreshold else { return }
                    let vertical = abs(value.translation.height)
                    let horizontal = abs(value.translation.width)
                    guard vertical > horizontal * PostGestureThresholds.verticalDominanceRatio else { return }
                    composerFocused = true
                    HapticEngine.shared.play(.dragThreshold)
                }
        )
        .accessibilityIdentifier("post.comment.bar")
    }

    private func handleAttachmentOption(_ option: ModulaComposerAttachmentOption) {
        switch option.id {
        case "photos":
            guard store?.mediaPickerMaxSelectionCount != nil else { store?.noteMediaFull(); return }
            composerFocused = false
            mediaPanelActive = false
            withAnimation(.easeOut(duration: 0.22)) { mediaStage = .library }
        case "camera":
            guard store?.mediaPickerMaxSelectionCount != nil else { store?.noteMediaFull(); return }
            composerFocused = false
            mediaPanelActive = false
            withAnimation(.easeOut(duration: 0.22)) { mediaStage = .camera }
        case "gif", "sticker", "mascot":
            composerFocused = false
            withAnimation(.easeOut(duration: 0.22)) { mediaStage = .collapsed }
            mediaPanelTab = option.id == "gif" ? .gifs : .stickers
            stickerSection = option.id == "mascot" ? "mascots" : nil
            mediaPanelActive = true
        case "scan": showsScanner = true
        case "sketch": showsSketch = true
        case "contact": showsContactPicker = true
        case "event": showsEventSheet = true
        case "audio": showsAudioImporter = true
        case "quote":
            PostSharing.ifPublic(postID: postID, app: app, otherwise: { _ in explainShare() }) { server in
                insertIntoDraft("🔁 " + server.shareURL.absoluteString)
            }
        case "link": insertIntoDraft("[link](https://)")
        case "code": insertIntoDraft("```\n\n```")
        case "poll": showsPollCreator = true
        case "file": showsFileImporter = true
        case "paste":
            if let image = UIPasteboard.general.image, let data = image.pngData() {
                Task { await store?.addImageData(data) }
            }
        case "location":
            guard !locating else { return }
            locating = true
            Task {
                if let (coordinate, name) = await CommentLocation.current() {
                    store?.addLocation(latitude: coordinate.latitude, longitude: coordinate.longitude, name: name)
                } else {
                    store?.composerError = "Location isn’t available. Check Settings → Privacy → Location."
                }
                locating = false
            }
        default: break
        }
    }

    /// The sheet sits above the presenting stack, so pushing alone would land
    /// the profile *behind* the comments. Push on the underlying stack and
    /// dismiss the sheet in the same transaction so the profile is revealed.
    private func openProfile(_ id: String) {
        app.navigation.push(.profile(id, .overview))
        HapticEngine.shared.play(.navigation)
        if isSheet { onClose?() }
    }

    private func explainShare() {
        shareItem = ShareSheetItem(.post(id: postID, authorName: nil, excerpt: nil, hasMedia: false))
    }

    private func handleCommentAction(_ action: ModulaContextAction, comment: SocialComment, store: PostCommentsStore) {
        switch action.id {
        case "copy":
            PostSharing.ifPublic(postID: postID, app: app, otherwise: { _ in explainShare() }) { _ in
                UIPasteboard.general.string = ModulaLocalSticker.replacingVisibleTokens(in: comment.text)
                HapticEngine.shared.play(.lightImpact)
            }
        case "delete":
            Task { await store.delete(comment) }
        case "mute-author":
            muteAuthor(comment, store: store)
        default:
            break
        }
    }

    private func muteAuthor(_ comment: SocialComment, store: PostCommentsStore) {
        guard let author = comment.author else { return }
        Task {
            // Through ProfileStore, never the repository directly: the
            // store owns the shared mute cache, and a write around it
            // left the identity screen saying Mute after a comment
            // mute had landed (review 6382779046). The store plays
            // the haptic and rolls its cache back on refusal.
            if !(await app.profile.setMuted(true, profileID: author.id)) {
                store.composerError = app.profile.actionError ?? "Couldn’t mute this author."
            }
        }
    }
}

struct PostCommentsSheet: View {
    let postID: SocialPostID
    var commentCount: Int? = nil
    var postAuthorID: String? = nil
    /// Presented over Reels, which is dark-only. The sheet used to come
    /// up in the app's light scheme anyway: pale glass over a bright
    /// video, washed-out secondary text and a translucent sort menu
    /// (Andrei's 2026-12-17 video). Dark glass keeps Andrei's
    /// 2026-12-14 no-opaque-background rule and stays readable; the
    /// shared sort/search control (#894) is untouched.
    var overVideo = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedDetent: ModulaSheetDetent = .medium
    /// Round 62: while writing, the sheet is large-only, so the keyboard never lifts a medium
    /// sheet (which pushed the header behind the Dynamic Island and hid the composer).
    @State private var composing = false

    /// The 30% compact detent leaves no room for header + composer on small
    /// phones (iPhone SE/mini) or at accessibility text sizes; drop it there.
    private var detents: [ModulaSheetDetent] {
        if composing { return [.large] }
        let screenHeight = UIScreen.main.bounds.height
        if screenHeight < 750 || dynamicTypeSize.isAccessibilitySize {
            return [.medium, .large]
        }
        return [.compact, .medium, .large]
    }

    var body: some View {
        // Content scrolls instead of resizing the sheet: dragging the list no longer snaps
        // the sheet between detents mid-scroll (the handle/header still resize it).
        // Glass, not the opaque canvas the sheet defaults to: the system
        // Liquid Glass sheet on iOS 26 (partial detents float, the large
        // detent goes opaque on its own), regular material before it, and a
        // solid canvas under Reduce Transparency -- all through the shared
        // presentation, so Modula's own Appearance choice reaches it too.
        ModulaSheet(detents: detents, selectedDetent: $selectedDetent, background: .material, contentScrolls: true) {
            PostCommentsView(
                postID: postID,
                isSheet: true,
                onClose: {
                    HapticEngine.shared.play(.selection)
                    dismiss()
                },
                onExpand: { expand() },
                commentCount: commentCount,
                postAuthorID: postAuthorID,
                onComposingChange: { active in
                    if active { expand(instant: true) }
                    composing = active
                }
            )
        }
        .engagementPauseAlert()
        .preferredColorScheme(overVideo ? .dark : nil)
    }
}


extension PostCommentsSheet {
    /// Grow to the large detent. With the keyboard coming up it snaps (no second animation
    /// fighting the keyboard's), otherwise a plain ease.
    fileprivate func expand(instant: Bool = false) {
        guard selectedDetent != .large else { return }
        if instant {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { selectedDetent = .large }
        } else {
            withAnimation(.easeOut(duration: 0.25)) { selectedDetent = .large }
        }
    }
}

struct PendingCommentMedia: Identifiable, Equatable {
    enum Kind: Equatable { case image, video, gif, sticker, poll, location, voice, file }
    struct PollDraft: Equatable { var question: String; var options: [String]; var hours: Int? }
    struct LocationDraft: Equatable { var latitude: Double; var longitude: Double; var name: String? }
    let id: String
    let kind: Kind
    var previewURL: URL?
    var gif: ModulaGif? = nil
    var sticker: ModulaSticker? = nil
    var poll: PollDraft? = nil
    var location: LocationDraft? = nil
    var attachmentID: String? = nil
    var progress: Double? = nil
    var failed = false
    var fileName: String? = nil
    var voice: ModulaVoiceNote? = nil

    var isReady: Bool {
        if failed { return false }
        switch kind {
        case .gif: return gif != nil
        case .sticker, .poll, .location: return true
        default: return progress == nil && attachmentID != nil
        }
    }

    var payload: JSONValue? {
        switch kind {
        case .gif:
            guard let gif else { return nil }
            var item: [String: JSONValue] = [
                "type": .string("gif"), "provider": .string("giphy"), "id": .string(gif.id),
                "url": .string(gif.url.absoluteString), "previewUrl": .string(gif.previewURL.absoluteString)
            ]
            if let width = gif.width { item["width"] = .number(Double(width)) }
            if let height = gif.height { item["height"] = .number(Double(height)) }
            if let title = gif.title { item["title"] = .string(title) }
            return .object(item)
        case .sticker:
            guard let sticker, !sticker.packID.hasPrefix("local.") else { return nil }
            return .object(["type": .string("sticker"), "stickerId": .string(sticker.id)])
        case .poll:
            guard let poll else { return nil }
            var item: [String: JSONValue] = ["type": .string("poll"), "question": .string(poll.question), "options": .array(poll.options.map { .string($0) })]
            if let hours = poll.hours { item["durationHours"] = .number(Double(hours)) }
            return .object(item)
        case .location:
            guard let location else { return nil }
            var item: [String: JSONValue] = ["type": .string("location"), "latitude": .number(location.latitude), "longitude": .number(location.longitude)]
            if let name = location.name { item["name"] = .string(name) }
            return .object(item)
        default:
            guard let attachmentID, !failed else { return nil }
            var item: [String: JSONValue] = ["type": .string("attachment"), "attachmentId": .string(attachmentID)]
            if let voice {
                item["voice"] = .object(["durationMs": .number(Double(voice.durationMs)), "waveform": .array(voice.waveform.map { .number(Double($0)) })])
            }
            return .object(item)
        }
    }

    var composerAttachment: ModulaComposerAttachment {
        let (title, symbol): (String, String) = switch kind {
        case .gif: ("GIF", "play.square.stack")
        case .video: ("Video", "video")
        case .image: ("Photo", "photo")
        case .sticker: (sticker?.emoji ?? "Sticker", "seal")
        case .poll: (poll?.question ?? "Poll", "chart.bar")
        case .location: (location?.name ?? "Location", "mappin.and.ellipse")
        case .voice: (voice.map { Duration.milliseconds($0.durationMs).formatted(.time(pattern: .minuteSecond)) } ?? "Voice", "waveform")
        case .file: (fileName ?? "File", "doc")
        }
        return ModulaComposerAttachment(id: id, title: title, systemImage: symbol, thumbnailURL: previewURL, progress: progress, failed: failed)
    }
}

/// Media on a posted comment: photos/GIFs inline, videos as a tappable still.
struct CommentMediaGrid: View {
    let media: [SocialCommentMedia]

    var body: some View {
        let columns = media.count == 1 ? 1 : 2
        LazyVGrid(columns: ModulaGrid.columns(columns, spacing: ModulaSpacing.xxs), spacing: ModulaSpacing.xxs) {
            ForEach(media) { item in
                ZStack {
                    ModulaAnimatedRemoteImage(url: item.kind == .gif ? (item.previewURL ?? item.url) : item.url)
                    if item.kind == .video {
                        Image(systemName: "play.fill").font(.title2).foregroundStyle(.white).shadow(radius: 4)
                    }
                    if item.kind == .gif {
                        Text("GIF").font(.caption2.weight(.heavy)).padding(.horizontal, 5).padding(.vertical, ModulaSpacing.hairline)
                            .background(.black.opacity(0.55), in: Capsule()).foregroundStyle(.white)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(6)
                    }
                }
                // Several items: square tiles (was a fixed 120 pt height, so tiles stretched to
                // wide strips on big phones and iPad). One item keeps its capped preview size.
                .modifier(CommentMediaTileFrame(square: columns > 1, singleHeight: min(220, 220 / max(item.aspectRatio ?? 1, 0.6) * (item.aspectRatio ?? 1))))
                .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
                .accessibilityLabel(item.kind == .gif ? "GIF" : (item.kind == .video ? "Video" : "Photo"))
            }
        }
        .frame(maxWidth: columns == 1 ? 260 : .infinity, alignment: .leading)
    }
}

private struct CommentMediaTileFrame: ViewModifier {
    let square: Bool
    let singleHeight: CGFloat
    func body(content: Content) -> some View {
        if square {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { content }
                .clipped()
        } else {
            content
                .frame(height: singleHeight)
                .frame(maxWidth: 260, alignment: .leading)
        }
    }
}

/// Minimal system camera capture for comments.
struct CommentCameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CommentCameraPicker
        init(_ parent: CommentCameraPicker) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onImage(image) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}


/// Shows the quick-emoji row only while the draft is empty. Owns the draft read so the parent sheet
/// is not invalidated on every keystroke.
private struct CommentQuickEmojiGate: View {
    let store: PostCommentsStore
    var trailing: CGFloat

    var body: some View {
        let empty = store.draft.isEmpty
        Group {
            if empty {
                CommentQuickEmojiRow { emoji in
                    store.draft = emoji
                    HapticEngine.shared.play(.selection)
                }
                .padding(.leading, ModulaSpacing.sm)
                // Leave the trailing corner for Moliboo, who perches on the composer just below.
                .padding(.trailing, trailing)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: empty)
    }
}

/// Quick emoji above the comment composer (shown while focused with an empty draft).
struct CommentQuickEmojiRow: View {
    static let emoji = ["❤️", "🙌", "🔥", "👏", "😢", "😍", "😮", "😂"]
    var onPick: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.emoji, id: \.self) { e in
                Button { onPick(e) } label: {
                    Text(e).font(.title2)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Comment \(e)")
                .accessibilityIdentifier("post.comment.quick.\(e)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("post.comment.quick")
    }
}


/// Per-row swipe-to-reply and double-tap heart. Kept out of `PostCommentsView` state so
/// a drag only invalidates this row.
private struct CommentRowSwipeModifier: ViewModifier {
    let accent: Color
    let reduceMotion: Bool
    /// The double-tap reaction will pause while acting: it is still
    /// delivered so the store can explain it, with no burst or haptic.
    let reactionPaused: Bool
    let onReply: () -> Void
    let onDoubleTap: () -> Void
    /// Resets automatically when the drag ends *or is cancelled* (e.g. the scroll view takes
    /// over), so a row can't be left shifted with the reply arrow showing.
    @GestureState private var drag: CGFloat = 0
    @State private var crossed = false
    @State private var burst = 0
    private static let trigger: CGFloat = 56

    func body(content: Content) -> some View {
        let t = min(abs(drag) / Self.trigger, 1)
        content
            // iMessage-style: only the row content slides; the neutral reply glyph is revealed in
            // the space it leaves (the glyph itself stays put at the trailing edge).
            .offset(x: drag)
            .background(alignment: .trailing) {
                Image(systemName: "arrowshape.turn.up.left.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
                    .opacity(Double(t))
                    .scaleEffect(0.6 + 0.4 * t)
                    .padding(.trailing, 6)
                    .accessibilityHidden(true)
            }
            .animation(reduceMotion ? nil : .interactiveSpring(response: 0.28, dampingFraction: 0.82), value: drag == 0)
            .simultaneousGesture(
                DragGesture(minimumDistance: 14)
                    .updating($drag) { value, state, _ in
                        guard abs(value.translation.width) > abs(value.translation.height) * 1.2, value.translation.width < 0 else { return }
                        state = max(value.translation.width * 0.6, -80)
                    }
                    .onChanged { value in
                        let next = value.translation.width * 0.6
                        let over = next <= -Self.trigger && abs(value.translation.width) > abs(value.translation.height) * 1.2
                        if over != crossed {
                            crossed = over
                            if over { HapticEngine.shared.play(.dragThreshold) }
                        }
                    }
                    .onEnded { _ in
                        if crossed { onReply() }
                        crossed = false
                    }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                onDoubleTap()
                guard !reactionPaused else { return }
                burst += 1
                HapticEngine.shared.play(.lightImpact)
            })
            .overlay {
                DoubleTapHeartBurst(trigger: burst)
                    .frame(width: 72, height: 72)
                    .allowsHitTesting(false)
            }
    }
}


/// Rich-text formatting is parsed once per (text, spoiler state) and reused, instead of on
/// every body pass (typing in the composer, reactions, polling all re-render the sheet).
@MainActor
enum CommentRichTextCache {
    private static var storage: [String: AttributedString] = [:]

    static func attributed(_ text: String, reveal: Bool) -> AttributedString {
        let key = (reveal ? "1|" : "0|") + text
        if let hit = storage[key] { return hit }
        let value = ModulaRichText.attributed(text, revealSpoilers: reveal)
        if storage.count > 600 { storage.removeAll(keepingCapacity: true) }
        storage[key] = value
        return value
    }
}

#if DEBUG
/// DEBUG-only screenshot seed (`--debug-comments-fixture`). Never compiled into Release, never sent.
enum CommentsDebugFixture {
    static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("--debug-comments-fixture") }

    static func items(postID: SocialPostID, now: Date = Date()) -> [SocialComment] {
        func a(_ id: String, _ name: String) -> SocialAuthor { SocialAuthor(id: "fx-\(id)", handle: id, displayName: name, avatarURL: nil) }
        func c(_ id: String, _ who: SocialAuthor, _ text: String, minutes: Double, replies: Int = 0, likes: Int = 0, liked: Bool = false, pinned: Bool = false) -> SocialComment {
            var comment = SocialComment(id: id, postID: postID, author: who, createdAt: now.addingTimeInterval(-minutes * 60), editedAt: nil,
                                        text: text, parentID: nil, replyCount: replies, liked: liked, likeCount: likes, isPending: false)
            comment.pinned = pinned
            return comment
        }
        return [
            c("fx-c1", a("modules", "Modula"), "Thanks for all the feedback on the glass sidebar — more coming tonight ✨", minutes: 50, replies: 3, likes: 42, pinned: true),
            c("fx-c2", a("sophia.chen", "Sophia Chen"), "The new reels scrubber is so smooth. Love the buffered bar.", minutes: 12, replies: 1, likes: 18, liked: true),
            c("fx-c3", a("marcus", "Marcus Lee"), "Can we get the day chip in group chats too?", minutes: 9, likes: 5),
            c("fx-c4", a("noor", "Noor Haddad"), "Settings looks like a real iOS 26 app now 🙌", minutes: 6, likes: 11),
            c("fx-c5", a("kaij", "Kai Jensen"), "Half-height comments while the reel keeps playing = perfect.", minutes: 2, likes: 3),
        ]
    }
}

/// `--debug-comments-sheet`: presents the comments sheet over the app for screenshots.
struct DebugCommentsSheetPresenter: ViewModifier {
    @State private var shows = false
    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $shows) { PostCommentsSheet(postID: "fx-post", commentCount: 5) }
            .task {
                guard ProcessInfo.processInfo.arguments.contains("--debug-comments-sheet") else { return }
                try? await Task.sleep(for: .milliseconds(1400))
                shows = true
            }
    }
}
#endif


/// Non-observable memo for the comments list (see `filteredRoots`).
@MainActor
final class CommentListMemo {
    var valid = false
    var items: [SocialComment] = []
    var sort: CommentSort?
    var query = ""
    var filter: CommentFilter = .everyone
    var roots: [SocialComment] = []
    var repliesByParent: [SocialCommentID: [SocialComment]] = [:]
}


/// Round 62: one wrapping byline for a comment: name, @handle, time and "Edited" flow as a
/// single Text, so a long name wraps instead of pushing the time off or truncating.
struct CommentRowByline: View {
    let name: String
    var handle: String?
    let stamp: String
    var edited = false

    var body: some View {
        let handleText = (handle?.isEmpty == false) ? "  @\(handle!.hasPrefix("@") ? String(handle!.dropFirst()) : handle!)" : ""
        (Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
         + Text(handleText).font(.caption).foregroundStyle(.secondary)
         + Text("  ·  \(stamp)").font(.caption).foregroundStyle(.secondary)
         + Text(edited ? "  ·  Edited" : "").font(.caption).foregroundStyle(.secondary))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel([name, handle.map { "@\($0)" }, stamp, edited ? "Edited" : nil].compactMap { $0 }.joined(separator: ", "))
    }
}
