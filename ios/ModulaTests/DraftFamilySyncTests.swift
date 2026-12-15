import Foundation
import XCTest
@testable import Modula

/// Drafts Sync isolation regressions (DESIGN.md §7, tests a/b/c) plus the
/// media upload-then-bind rule (§4.2). The server is an in-memory fake
/// implementing the §1 contract faithfully — per-account scoping,
/// `expectedVersion` optimistic concurrency with 409 CONFLICT,
/// idempotency-key create, terminal send/publish states — so the real
/// `DraftStore` sync engine runs against real contract behaviour.
///
/// WRITTEN, NOT EXECUTED: there is no Xcode/Swift toolchain on the VPS
/// where this was authored. Mac compile-check + test run are owed in the
/// Thu/Fri 2026-12-10/11 session, per the programme's standing rule.
final class DraftFamilySyncTests: XCTestCase {

    // MARK: - (a) Sign-out cross-account invisibility + owner restore

    @MainActor
    func testSignOutHidesDraftsFromNextAccountAndRestoresForOwner() async throws {
        let root = temporaryRoot()
        let server = FakeDraftServerState()
        let remoteA = FakeDraftFamilyRemote(accountID: "account-a", server: server)
        let mediaStore = DraftMediaStore(fileStore: PrivateFileStore(domain: .draftMedia, rootURL: root))
        let store = makeStore(account: "account-a", remote: remoteA, root: root, mediaStore: mediaStore)

        let media = try mediaStore.importJPEG(Data([0xFF, 0xD8, 0xFF]), accountID: "account-a", id: "media-1", width: nil, height: nil)
        store.upsertInMail(InMailDraft(toHandle: "sophia.chen", subject: "Hello", body: "Draft body"), debounce: false)
        store.upsertStory(StoryDraft(id: "story-1", mediaAssetIDs: [media.id], caption: "Launch day", lastEdited: Date(), media: media), debounce: false)
        _ = store.flush()
        await settle(store)

        XCTAssertEqual(store.inMailDraft()?.syncState, .synced)
        XCTAssertEqual(store.stories.first?.syncState, .synced)
        // Capture the bound id instead of assuming it (audit 18): the fake
        // mints every server id from one shared counter, so whichever draft
        // syncs first takes -1 and the attachment is normally attachment-2,
        // not attachment-1. The contract under test is that an attachment
        // was bound and that the same binding comes back after sign-out,
        // not the order two concurrent syncs happened to run in.
        let boundAttachmentID = try XCTUnwrap(store.stories.first?.media?.remoteAttachmentID)
        XCTAssertTrue(boundAttachmentID.hasPrefix("attachment-"), boundAttachmentID)
        let serverStories = try await remoteA.allStoryDrafts()
        XCTAssertEqual(serverStories.first?.mediaAttachmentID, boundAttachmentID)
        let serverInMails = try await remoteA.allInMailDrafts()
        XCTAssertEqual(serverInMails.count, 1)
        XCTAssertEqual(serverInMails.first?.body, "Draft body")

        // Sign out: in-memory reset + the funnel's file purge (all
        // accounts' draft files go; the funnel itself is unchanged).
        store.resetForAccountChange()
        try PrivateFileStore(domain: .drafts, rootURL: root).removeAllFiles()
        try PrivateFileStore(domain: .draftMedia, rootURL: root).removeAllFiles()

        // Account B on the same device sees none of A's drafts anywhere.
        let remoteB = FakeDraftFamilyRemote(accountID: "account-b", server: server)
        let storeB = makeStore(account: "account-b", remote: remoteB, root: root)
        await settle(storeB)
        XCTAssertTrue(storeB.inMails.isEmpty)
        XCTAssertTrue(storeB.stories.isEmpty)
        XCTAssertTrue(storeB.libraryItems.isEmpty)

        // A signs back in: drafts restore complete, including the story's
        // server media binding.
        let storeA2 = makeStore(account: "account-a", remote: remoteA, root: root)
        await settle(storeA2)
        XCTAssertEqual(storeA2.inMailDraft()?.subject, "Hello")
        XCTAssertEqual(storeA2.inMailDraft()?.body, "Draft body")
        XCTAssertEqual(storeA2.inMailDraft()?.syncState, .synced)
        XCTAssertEqual(storeA2.stories.first?.caption, "Launch day")
        XCTAssertEqual(storeA2.stories.first?.media?.remoteAttachmentID, boundAttachmentID)
        XCTAssertEqual(storeA2.stories.first?.syncState, .synced)
    }

    // MARK: - (b) Offline edit + failed sign-out push: loss stays confined

    @MainActor
    func testFailedSignOutPushLosesOnlyTheUnpushedEdit() async throws {
        let root = temporaryRoot()
        let server = FakeDraftServerState()
        let remote = FakeDraftFamilyRemote(accountID: "account-a", server: server)
        let store = makeStore(account: "account-a", remote: remote, root: root)

        store.upsertInMail(InMailDraft(toHandle: "sophia.chen", subject: "Hello", body: "Synced body"), debounce: false)
        _ = store.flush()
        await settle(store)
        XCTAssertEqual(store.inMailDraft()?.syncState, .synced)
        let serverID = try XCTUnwrap(store.inMailDraft()?.serverID)

        // Go offline and edit. The push fails; the sign-out flush is
        // best-effort and silent, so the edit never reaches the server.
        await remote.setFailPushes(true)
        store.upsertInMail(InMailDraft(toHandle: "sophia.chen", subject: "Hello", body: "Offline edit"), debounce: false)
        _ = store.flush()
        await store.pushDirtyDraftsBeforeSignOut(timeoutSeconds: 2)
        let serverCopy = await remote.storedInMail(id: serverID)
        XCTAssertEqual(serverCopy?.body, "Synced body")

        // Purge, then the owner returns: the synced copy restores whole;
        // the loss is confined to the unpushed edit (DESIGN.md §5).
        store.resetForAccountChange()
        try PrivateFileStore(domain: .drafts, rootURL: root).removeAllFiles()
        await remote.setFailPushes(false)
        let restored = makeStore(account: "account-a", remote: remote, root: root)
        await settle(restored)
        XCTAssertEqual(restored.inMailDraft()?.body, "Synced body")
        XCTAssertEqual(restored.inMailDraft()?.syncState, .synced)
    }

    // MARK: - (c) Two-session conflict: CONFLICT surfaces, resolutions work

    @MainActor
    func testTwoSessionConflictSurfacesAndResolves() async throws {
        let server = FakeDraftServerState()
        let remote = FakeDraftFamilyRemote(accountID: "account-a", server: server)
        let deviceOne = makeStore(account: "account-a", remote: remote, root: temporaryRoot())
        let deviceTwo = makeStore(account: "account-a", remote: remote, root: temporaryRoot())

        deviceOne.upsertInMail(InMailDraft(toHandle: "sophia.chen", subject: "Hello", body: "Original"), debounce: false)
        _ = deviceOne.flush()
        await settle(deviceOne)
        XCTAssertEqual(deviceOne.inMailDraft()?.serverVersion, 1)

        await settle(deviceTwo)
        XCTAssertEqual(deviceTwo.inMailDraft()?.body, "Original")
        XCTAssertEqual(deviceTwo.inMailDraft()?.serverVersion, 1)

        // Device one edits and syncs first: server moves to version 2.
        deviceOne.upsertInMail(InMailDraft(toHandle: "sophia.chen", subject: "Hello", body: "Device one edit"), debounce: false)
        _ = deviceOne.flush()
        await settle(deviceOne)
        XCTAssertEqual(deviceOne.inMailDraft()?.serverVersion, 2)

        // Device two edits against version 1: the push gets CONFLICT and
        // the local copy is preserved, marked conflicted with the server
        // DTO attached for the DraftsView resolution UI.
        deviceTwo.upsertInMail(InMailDraft(toHandle: "sophia.chen", subject: "Hello", body: "Device two edit"), debounce: false)
        _ = deviceTwo.flush()
        await settle(deviceTwo)
        XCTAssertEqual(deviceTwo.inMailDraft()?.syncState, .conflict)
        XCTAssertEqual(deviceTwo.inMailDraft()?.body, "Device two edit")
        XCTAssertEqual(deviceTwo.inMailDraft()?.syncConflict?.server.version, 2)
        XCTAssertEqual(deviceTwo.inMailDraft()?.syncConflict?.server.body, "Device one edit")

        // Resolution path 1: take the server version.
        deviceTwo.resolveInMailConflictUsingServer(id: "inmail-primary")
        XCTAssertEqual(deviceTwo.inMailDraft()?.body, "Device one edit")
        XCTAssertEqual(deviceTwo.inMailDraft()?.syncState, .synced)

        // Diverge again, then resolution path 2: keep both — the local
        // copy becomes a new draft and the server copy is preserved
        // alongside it.
        deviceOne.upsertInMail(InMailDraft(toHandle: "sophia.chen", subject: "Hello", body: "Device one second"), debounce: false)
        _ = deviceOne.flush()
        await settle(deviceOne)
        deviceTwo.upsertInMail(InMailDraft(toHandle: "sophia.chen", subject: "Hello", body: "Device two second"), debounce: false)
        _ = deviceTwo.flush()
        await settle(deviceTwo)
        XCTAssertEqual(deviceTwo.inMailDraft()?.syncState, .conflict)

        deviceTwo.resolveInMailConflictKeepingLocal(id: "inmail-primary")
        await settle(deviceTwo)
        XCTAssertEqual(deviceTwo.inMails.count, 2)
        XCTAssertEqual(Set(deviceTwo.inMails.map(\.body)), Set(["Device one second", "Device two second"]))
        XCTAssertTrue(deviceTwo.inMails.allSatisfy { $0.syncState == .synced })
    }

    // MARK: - §4.2 Media upload-then-bind

    @MainActor
    func testStoryStaysDirtyWhenMediaUploadFailsThenBindsOnRetry() async throws {
        let root = temporaryRoot()
        let server = FakeDraftServerState()
        let remote = FakeDraftFamilyRemote(accountID: "account-a", server: server)
        let mediaStore = DraftMediaStore(fileStore: PrivateFileStore(domain: .draftMedia, rootURL: root))
        let store = makeStore(account: "account-a", remote: remote, root: root, mediaStore: mediaStore)
        let media = try mediaStore.importJPEG(Data([0xFF, 0xD8, 0xFF]), accountID: "account-a", id: "media-1", width: nil, height: nil)

        await remote.setFailUploads(true)
        store.upsertStory(StoryDraft(id: "story-1", mediaAssetIDs: [media.id], caption: "Launch day", lastEdited: Date(), media: media), debounce: false)
        _ = store.flush()
        await settle(store, attempts: 10)
        // Never a half-synced draft: no server story exists, the local
        // draft is marked failed with its media still unbound.
        XCTAssertEqual(store.stories.first?.syncState, .failed)
        XCTAssertNil(store.stories.first?.media?.remoteAttachmentID)
        let serverStories = try await remote.allStoryDrafts()
        XCTAssertTrue(serverStories.isEmpty)

        await remote.setFailUploads(false)
        await settle(store)
        XCTAssertEqual(store.stories.first?.syncState, .synced)
        let boundAttachmentID = try XCTUnwrap(store.stories.first?.media?.remoteAttachmentID)
        XCTAssertTrue(boundAttachmentID.hasPrefix("attachment-"), boundAttachmentID)
        let syncedStories = try await remote.allStoryDrafts()
        XCTAssertEqual(syncedStories.first?.mediaAttachmentID, boundAttachmentID)
    }

    // MARK: - Helpers

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    @MainActor
    private func makeStore(
        account: String,
        remote: FakeDraftFamilyRemote,
        root: URL,
        mediaStore: DraftMediaStore = DraftMediaStore()
    ) -> DraftStore {
        var capabilities = DraftBackendCapabilities()
        capabilities.serverInMailDrafts = true
        capabilities.serverStoryDrafts = true
        let store = DraftStore(
            capabilities: capabilities,
            fileStore: PrivateFileStore(domain: .drafts, rootURL: root),
            mediaStore: mediaStore,
            autosaveMilliseconds: 1,
            familyRemote: remote
        )
        store.setAccountID(account)
        return store
    }

    /// `setAccountID` fires its own refresh task and writes fire their own
    /// sync tasks; wait for the store to quiesce, running full reconciles
    /// of our own, before assertions read state.
    @MainActor
    private func settle(_ store: DraftStore, attempts: Int = 100) async {
        for _ in 0..<attempts {
            if !store.isRefreshing {
                await store.refresh()
                let busy = store.inMails.contains { $0.syncState == .pending }
                    || store.stories.contains { $0.syncState == .pending }
                if !busy { return }
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}

/// Shared in-memory "server" for the fake remote: draft tables keyed by
/// owning account, exactly the scoping the real service enforces via
/// `owner_actor_id` (DESIGN.md §3).
final class FakeDraftServerState: @unchecked Sendable {
    var inMails: [String: [String: GreenfieldInMailDraft]] = [:]
    var stories: [String: [String: GreenfieldStoryDraft]] = [:]
}

/// In-memory implementation of the DESIGN.md §1 contract: list returns
/// the caller's `editing` drafts only, create is idempotent on the
/// idempotency key, PATCH/DELETE/send/publish require `expectedVersion`
/// and answer 409 CONFLICT on mismatch.
actor FakeDraftFamilyRemote: DraftFamilyRemote {
    private let accountID: String
    private let server: FakeDraftServerState
    private var failPushes = false
    private var failUploads = false
    private var counter = 0

    init(accountID: String, server: FakeDraftServerState) {
        self.accountID = accountID
        self.server = server
    }

    func setFailPushes(_ value: Bool) { failPushes = value }
    func setFailUploads(_ value: Bool) { failUploads = value }

    /// Direct table read for assertions; bypasses the failure toggles
    /// that gate the contract methods.
    func storedInMail(id: String) -> GreenfieldInMailDraft? { server.inMails[accountID]?[id] }

    private func nextID(_ prefix: String) -> String {
        counter += 1
        return "\(prefix)-\(counter)"
    }

    private func guardPush() throws {
        if failPushes { throw APIError.rejected(503, "UNAVAILABLE") }
    }

    // MARK: In-Mail

    func allInMailDrafts() async throws -> [GreenfieldInMailDraft] {
        try guardPush()
        return (server.inMails[accountID] ?? [:]).values
            .filter { $0.state == "editing" }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func inMailDraft(id: String) async throws -> GreenfieldInMailDraft {
        try guardPush()
        guard let draft = server.inMails[accountID]?[id] else { throw APIError.rejected(404, "NOT_FOUND") }
        return draft
    }

    func createInMail(_ draft: PersistedInMailDraft) async throws -> GreenfieldInMailDraft {
        try guardPush()
        if let existing = (server.inMails[accountID] ?? [:]).values.first(where: { $0.idempotencyKey == draft.idempotencyKey }) {
            return existing
        }
        let dto = GreenfieldInMailDraft(
            id: nextID("inmail-server"), idempotencyKey: draft.idempotencyKey,
            recipients: GreenfieldFamilyDraftRepository.recipients(of: draft),
            subject: draft.subject.isEmpty ? nil : draft.subject, body: draft.body,
            attachments: draft.attachmentIDs.enumerated().map { GreenfieldInMailDraftAttachment(attachmentID: $0.element, position: $0.offset) },
            state: "editing", sentMessageID: nil, version: 1, createdAt: Date(), updatedAt: Date()
        )
        server.inMails[accountID, default: [:]][dto.id] = dto
        return dto
    }

    func updateInMail(_ draft: PersistedInMailDraft) async throws -> GreenfieldInMailDraft {
        try guardPush()
        guard let id = draft.serverID, var existing = server.inMails[accountID]?[id] else {
            throw APIError.rejected(404, "NOT_FOUND")
        }
        guard existing.version == draft.serverVersion else { throw APIError.rejected(409, "CONFLICT") }
        existing.recipients = GreenfieldFamilyDraftRepository.recipients(of: draft)
        existing.subject = draft.subject.isEmpty ? nil : draft.subject
        existing.body = draft.body
        existing.attachments = draft.attachmentIDs.enumerated().map { GreenfieldInMailDraftAttachment(attachmentID: $0.element, position: $0.offset) }
        existing.version += 1
        existing.updatedAt = Date()
        server.inMails[accountID]?[id] = existing
        return existing
    }

    func deleteInMail(id: String, expectedVersion: Int) async throws {
        try guardPush()
        guard let existing = server.inMails[accountID]?[id] else { throw APIError.rejected(404, "NOT_FOUND") }
        guard existing.version == expectedVersion else { throw APIError.rejected(409, "CONFLICT") }
        server.inMails[accountID]?[id] = nil
    }

    func sendInMail(id: String, expectedVersion: Int) async throws -> GreenfieldInMailDraft {
        try guardPush()
        guard var existing = server.inMails[accountID]?[id] else { throw APIError.rejected(404, "NOT_FOUND") }
        guard existing.version == expectedVersion else { throw APIError.rejected(409, "CONFLICT") }
        existing.state = "sent"
        existing.sentMessageID = "message-\(id)"
        existing.version += 1
        existing.updatedAt = Date()
        server.inMails[accountID]?[id] = existing
        return existing
    }

    // MARK: Story

    func allStoryDrafts() async throws -> [GreenfieldStoryDraft] {
        try guardPush()
        return (server.stories[accountID] ?? [:]).values
            .filter { $0.state == "editing" }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func storyDraft(id: String) async throws -> GreenfieldStoryDraft {
        try guardPush()
        guard let draft = server.stories[accountID]?[id] else { throw APIError.rejected(404, "NOT_FOUND") }
        return draft
    }

    func createStory(_ draft: StoryDraft) async throws -> GreenfieldStoryDraft {
        try guardPush()
        guard let attachmentID = draft.media?.remoteAttachmentID else { throw APIError.invalidResponse }
        if let existing = (server.stories[accountID] ?? [:]).values.first(where: { $0.idempotencyKey == draft.idempotencyKey }) {
            return existing
        }
        let dto = GreenfieldStoryDraft(
            id: nextID("story-server"), idempotencyKey: draft.idempotencyKey,
            mediaAttachmentID: attachmentID, mediaKind: draft.media?.kind == .video ? "video" : "image",
            overlaySchemaVersion: 1, overlayCaption: draft.caption, overlayVisibility: draft.visibility,
            state: "editing", publishedStoryID: nil, version: 1, createdAt: Date(), updatedAt: Date()
        )
        server.stories[accountID, default: [:]][dto.id] = dto
        return dto
    }

    func updateStory(_ draft: StoryDraft) async throws -> GreenfieldStoryDraft {
        try guardPush()
        guard let id = draft.serverID, var existing = server.stories[accountID]?[id] else {
            throw APIError.rejected(404, "NOT_FOUND")
        }
        guard existing.version == draft.serverVersion else { throw APIError.rejected(409, "CONFLICT") }
        guard let attachmentID = draft.media?.remoteAttachmentID else { throw APIError.invalidResponse }
        existing.mediaAttachmentID = attachmentID
        existing.overlayCaption = draft.caption
        existing.overlayVisibility = draft.visibility
        existing.version += 1
        existing.updatedAt = Date()
        server.stories[accountID]?[id] = existing
        return existing
    }

    func deleteStory(id: String, expectedVersion: Int) async throws {
        try guardPush()
        guard let existing = server.stories[accountID]?[id] else { throw APIError.rejected(404, "NOT_FOUND") }
        guard existing.version == expectedVersion else { throw APIError.rejected(409, "CONFLICT") }
        server.stories[accountID]?[id] = nil
    }

    func publishStory(id: String, expectedVersion: Int) async throws -> GreenfieldStoryDraft {
        try guardPush()
        guard var existing = server.stories[accountID]?[id] else { throw APIError.rejected(404, "NOT_FOUND") }
        guard existing.version == expectedVersion else { throw APIError.rejected(409, "CONFLICT") }
        existing.state = "published"
        existing.publishedStoryID = "story-\(id)"
        existing.version += 1
        existing.updatedAt = Date()
        server.stories[accountID]?[id] = existing
        return existing
    }

    func uploadAttachment(media: CreationMedia, fileURL: URL, expectedAccountID: String) async throws -> String {
        if failUploads { throw APIError.rejected(503, "UNAVAILABLE") }
        return nextID("attachment")
    }
}

/// Find 61: field-level conflict detail over the captured server copy.
/// Display only -- no merge, no discarded text.
final class DraftConflictSummaryTests: XCTestCase {
    private func serverPost(text: String, audience: String = "public") -> GreenfieldPostDraft {
        GreenfieldPostDraft(
            id: "s1", idempotencyKey: nil, text: text, feed: "following",
            audience: audience, replyPermission: "everyone", content: [],
            publishToATProto: false, state: "draft", publishedPostID: nil,
            version: 3, createdAt: Date(), updatedAt: Date())
    }

    func testOnlyDifferingPostFieldsAreShown() {
        let local = PostDraft(id: "d1", text: "Mine", mediaReferences: [],
                              audience: "private", lastEdited: Date())
        let fields = DraftConflictSummary.fields(local: local, server: serverPost(text: "Theirs"))
        XCTAssertEqual(fields.map(\.name), ["Text", "Audience"])
        XCTAssertEqual(fields.first?.onThisPhone, "Mine")
        XCTAssertEqual(fields.first?.onServer, "Theirs")
        XCTAssertEqual(fields.last?.onThisPhone, "Only Me")
        XCTAssertEqual(fields.last?.onServer, "Everyone")
    }

    func testIdenticalPayloadShowsNoFields() {
        let local = PostDraft(id: "d1", text: "Same", mediaReferences: [],
                              audience: "public", lastEdited: Date())
        XCTAssertTrue(DraftConflictSummary.fields(local: local, server: serverPost(text: "Same")).isEmpty)
    }

    func testInMailAndStoryFields() {
        let mail = PersistedInMailDraft(id: "m1", toHandle: "a", subject: "Hi",
                                        body: "Mine", lastEdited: Date())
        let serverMail = GreenfieldInMailDraft(
            id: "s", idempotencyKey: nil, recipients: ["a"], subject: "Hi",
            body: "Theirs", attachments: [], state: "draft", sentMessageID: nil,
            version: 2, createdAt: Date(), updatedAt: Date())
        XCTAssertEqual(DraftConflictSummary.fields(local: mail, server: serverMail).map(\.name), ["Letter"])

        let story = StoryDraft(id: "st1", mediaAssetIDs: [], caption: "Mine", lastEdited: Date())
        let serverStory = GreenfieldStoryDraft(
            id: "s", idempotencyKey: nil, mediaAttachmentID: "att-1", mediaKind: "image",
            overlaySchemaVersion: 1, overlayCaption: "Mine", overlayVisibility: nil,
            state: "draft", publishedStoryID: nil, version: 2,
            createdAt: Date(), updatedAt: Date())
        // Caption matches; the local media was never uploaded, and the
        // screen must say that rather than claim the items are the same.
        let fields = DraftConflictSummary.fields(local: story, server: serverStory)
        XCTAssertEqual(fields.map(\.name), ["Photo or video"])
        XCTAssertEqual(fields.first?.onThisPhone, "Not uploaded yet")
    }

    func testPendingIsNotSyncingByDefault() {
        let item = DraftLibraryItem(id: "d", kind: .post, preview: "", lastEdited: Date(),
                                    mediaCount: 0, audienceTitle: nil, syncState: .pending)
        XCTAssertFalse(item.isSyncing)
    }
}
