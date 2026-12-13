import Foundation
import XCTest
@testable import Modula

final class CollectionDraftSyncTests: XCTestCase {
    func testSyncFlagIsOffByDefaultInDebugAndAlwaysOnInRelease() {
        let defaults = suite()
        XCTAssertFalse(CollectionDraftSyncFeatureFlags.isEnabled(defaults: defaults, release: false))
        XCTAssertTrue(CollectionDraftSyncFeatureFlags.isEnabled(defaults: defaults, release: true))
        defaults.set(true, forKey: CollectionDraftSyncFeatureFlags.storageKey)
        XCTAssertTrue(CollectionDraftSyncFeatureFlags.isEnabled(defaults: defaults, release: false))
        XCTAssertTrue(CollectionDraftSyncFeatureFlags.isEnabled(defaults: defaults, release: true))
        defaults.set(false, forKey: CollectionDraftSyncFeatureFlags.storageKey)
        XCTAssertFalse(CollectionDraftSyncFeatureFlags.isEnabled(defaults: defaults, release: false))
        // Release ignores the dev key entirely: sync stays on.
        XCTAssertTrue(CollectionDraftSyncFeatureFlags.isEnabled(defaults: defaults, release: true))
    }

    func testRegistryEntryIsOnAndExposedToProduction() {
        XCTAssertTrue(FeatureFlagRegistry.isEnabled("collections.drafts.sync"))
        let flag = FeatureFlagRegistry.all.first { $0.id == "collections.drafts.sync" }
        XCTAssertEqual(flag?.enabled, true)
        XCTAssertEqual(flag?.exposedToProduction, true)
    }

    func testProductionCapabilitiesStayLocalFirstWhenFlagIsOff() {
        let defaults = suite()
        XCTAssertFalse(CollectionDraftSyncFeatureFlags.isEnabled(defaults: defaults, release: false))
        var collections = CollectionBackendCapabilities()
        collections.serverCollections = CollectionDraftSyncFeatureFlags.isEnabled(defaults: defaults, release: false)
        XCTAssertFalse(collections.serverCollections)
        XCTAssertTrue(collections.localCollections)

        var drafts = DraftBackendCapabilities()
        drafts.serverPostDrafts = CollectionDraftSyncFeatureFlags.isEnabled(defaults: defaults, release: false)
        XCTAssertFalse(drafts.serverPostDrafts)
        XCTAssertTrue(drafts.localCache)
    }

    @MainActor
    func testCollectionStoreDoesNotEnqueueSyncWhenFlagOff() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // The struct now defaults serverCollections to true (production gates it on the dev flag),
        // so "flag off" has to be spelled out.
        var flagOff = CollectionBackendCapabilities()
        flagOff.serverCollections = false
        let store = CollectionStore(
            capabilities: flagOff,
            fileStore: PrivateFileStore(domain: .collections, rootURL: root)
        )
        store.setAccountID("account-1")
        let created = store.create(name: "Local notes")
        XCTAssertEqual(created?.syncState, .localOnly)
        XCTAssertTrue(store.pendingMutations.isEmpty)
        XCTAssertFalse(store.capabilities.serverCollections)
    }

    /// PR #727 review B1: a queued async snapshot must never land after
    /// the synchronous create that superseded it. The old persistNow
    /// only cancelled the latest detached task — one already past its
    /// cancellation check, or the older task it awaited, could still
    /// write last and drop the just-created collection from disk.
    @MainActor
    func testQueuedAsyncPersistCannotOverwriteSynchronousCreate() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = PrivateFileStore(domain: .collections, rootURL: root)
        let store = CollectionStore(capabilities: CollectionBackendCapabilities(), fileStore: files)
        store.setAccountID("account-1")
        let first = try XCTUnwrap(store.create(name: "First"))
        // An edit burst queued on the utility-priority async path,
        // immediately followed by an explicit create.
        for index in 0..<40 {
            store.rename(id: first.id, name: "First \(index)")
        }
        let created = try XCTUnwrap(store.create(name: "Created after the burst"))
        await store.drainPendingPersistsForTesting()

        // What a relaunch would read: the created collection, its
        // pending mutation, and the burst's last rename — the newest
        // snapshot, whole, in both files.
        let relaunched = CollectionStore(capabilities: CollectionBackendCapabilities(), fileStore: files)
        relaunched.setAccountID("account-1")
        XCTAssertEqual(
            relaunched.collections.first { $0.id == created.id }?.name,
            "Created after the burst"
        )
        XCTAssertTrue(relaunched.pendingMutations.contains {
            $0.kind == .create && $0.collectionID == created.id
        })
        XCTAssertEqual(relaunched.collections.first { $0.id == first.id }?.name, "First 39")
    }

    /// PR #727 re-review B1a: the synchronous create claims a
    /// generation, so an earlier queued snapshot is refused at the
    /// gate. If the create then fails with the previous bytes cleanly
    /// restored, rolling the collection back is not enough — the
    /// earlier mutations are in memory only, and nothing else is
    /// queued to write them. The rename below is held queued, before
    /// the gate, while the create supersedes it and fails, so it can
    /// only reach disk through the persist the rollback queues.
    @MainActor
    func testRestoredCreateFailureStillPersistsSupersededEarlierMutations() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let control = CollectionPersistControl()
        let files = control.fileStore(root: root)
        let store = CollectionStore(capabilities: CollectionBackendCapabilities(), fileStore: files)
        store.setAccountID("account-1")
        let first = try XCTUnwrap(store.create(name: "First"))
        await store.drainPendingPersistsForTesting()

        store.beforeBackgroundPersistForTesting = { control.beforeBackgroundPersist() }
        control.blockNextBackgroundPersist()
        store.rename(id: first.id, name: "Earlier rename")
        try await waitUntil("the rename snapshot is queued before the gate") {
            control.isBackgroundPersistBlocked
        }
        // One failed backup-flag write: the create's first save throws
        // before any file lands and both previous files are put back,
        // so this is the cleanly-restored failure, not the unconfirmed
        // one. Later writes succeed.
        control.failNextBackupFlagWrite()
        XCTAssertNil(store.create(name: "Create that fails"))
        XCTAssertEqual(store.collections.first { $0.id == first.id }?.name, "Earlier rename")

        control.releaseBackgroundPersist()
        await store.drainPendingPersistsForTesting()

        let relaunched = CollectionStore(capabilities: CollectionBackendCapabilities(), fileStore: files)
        relaunched.setAccountID("account-1")
        XCTAssertEqual(
            relaunched.collections.first { $0.id == first.id }?.name,
            "Earlier rename",
            "the superseded rename must not be stranded in memory by a failed create"
        )
        XCTAssertTrue(relaunched.pendingMutations.contains {
            $0.kind == .rename && $0.collectionID == first.id && $0.name == "Earlier rename"
        })
        XCTAssertFalse(relaunched.collections.contains { $0.name == "Create that fails" })
        XCTAssertFalse(relaunched.pendingMutations.contains { $0.name == "Create that fails" })
    }

    /// PR #727 re-review B1b, reset half: resetting for an account
    /// change restores the "Saved" default in memory only. A queued
    /// default write would be a new writer between the reset and the
    /// purge that follows it.
    @MainActor
    func testAccountResetQueuesNoWriterAndPurgeLeavesNoCollectionFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let control = CollectionPersistControl()
        let files = control.fileStore(root: root)
        let store = CollectionStore(capabilities: CollectionBackendCapabilities(), fileStore: files)
        store.setAccountID("account-1")
        XCTAssertNotNil(store.create(name: "Departing account"))
        await store.drainPendingPersistsForTesting()
        XCTAssertTrue(files.fileExists(filename: "accounts/account-1/collections.json"))

        store.beforeBackgroundPersistForTesting = { control.beforeBackgroundPersist() }
        store.resetForAccountChange()
        await store.drainPendingPersistsForTesting()
        XCTAssertEqual(control.backgroundPersistCount, 0, "the reset must not queue a persist")
        XCTAssertEqual(store.collections.map(\.id), ["saved-default"])
        XCTAssertTrue(store.pendingMutations.isEmpty)

        store.purgeFilesForAccountChange()
        XCTAssertFalse(files.fileExists(filename: "accounts/account-1/collections.json"))
        XCTAssertFalse(files.fileExists(filename: "accounts/account-1/collection-sync.json"))
    }

    /// PR #727 re-review B1b, purge half: a snapshot write already in
    /// flight has read the previous bytes under the gate's lock. The
    /// purge must wait for that lock, so when the write fails and puts
    /// the old bytes back, the deletion still comes after them —
    /// deleting the domain from outside the gate would let the restore
    /// resurrect the departing account's collections.
    @MainActor
    func testPurgeCannotBeUndoneByInFlightWriteRestoringPreviousBytes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let control = CollectionPersistControl()
        let files = control.fileStore(root: root)
        let store = CollectionStore(capabilities: CollectionBackendCapabilities(), fileStore: files)
        store.setAccountID("account-1")
        let departing = try XCTUnwrap(store.create(name: "Departing account"))
        await store.drainPendingPersistsForTesting()

        // The rename's write reads the previous bytes, then blocks in
        // its first save; on release that save throws and the previous
        // bytes are restored.
        control.blockAndFailNextBackupFlagWrite()
        store.rename(id: departing.id, name: "In flight")
        try await waitUntil("the rename write is in flight under the gate") {
            control.isBackupFlagWriteBlocked
        }
        // Release the write only once the purge below has had time to
        // reach the gate and wait on its lock. If the purge did not
        // wait, it would return first and the restore would land after
        // it, which the assertions below catch.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
            control.releaseBackupFlagWrite()
        }
        store.purgeFilesForAccountChange()
        await store.drainPendingPersistsForTesting()

        XCTAssertFalse(files.fileExists(filename: "accounts/account-1/collections.json"))
        XCTAssertFalse(files.fileExists(filename: "accounts/account-1/collection-sync.json"))
    }

    @MainActor
    private func waitUntil(_ description: String, _ condition: () -> Bool) async throws {
        for _ in 0..<5_000 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        XCTFail("timed out waiting until \(description)")
    }

    @MainActor
    func testDraftStoreStaysLocalOnlyWhenFlagOff() {
        let store = DraftStore(
            capabilities: DraftBackendCapabilities(),
            fileStore: PrivateFileStore(
                domain: .drafts,
                rootURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            ),
            autosaveMilliseconds: 1
        )
        store.setAccountID("account-1")
        store.upsertPost(PostDraft(
            id: "post-1", accountID: "account-1", text: "Local only",
            mediaReferences: [], lastEdited: Date()
        ), debounce: false)
        _ = store.flush()
        XCTAssertEqual(store.postDraft(id: "post-1")?.syncState, .localOnly)
        XCTAssertFalse(store.capabilities.serverPostDrafts)
        XCTAssertFalse(CreationCapabilities.production.serverDrafts)
    }

    private func suite() -> UserDefaults {
        let name = "collections.drafts.sync.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}


/// Find 92: only a server 404 for the post earns the unavailable tombstone.
final class SavedPostLoadFailureTests: XCTestCase {
    func testOnlyResourceNotFoundIsUnavailable() {
        XCTAssertTrue(SavedPostLoadFailure.isUnavailable(APIError.rejected(404, "NOT_FOUND")))
        XCTAssertFalse(SavedPostLoadFailure.isUnavailable(APIError.rejected(500, "INTERNAL")))
        XCTAssertFalse(SavedPostLoadFailure.isUnavailable(APIError.rejected(401, "UNAUTHENTICATED")))
        XCTAssertFalse(SavedPostLoadFailure.isUnavailable(APIError.routeNotFound),
                       "A missing route is not a deleted post")
        XCTAssertFalse(SavedPostLoadFailure.isUnavailable(APIError.invalidResponse))
        XCTAssertFalse(SavedPostLoadFailure.isUnavailable(URLError(.notConnectedToInternet)))
    }
}


/// Holds collection persists at chosen points and fails chosen writes,
/// through the two seams the production code already exposes: the
/// store's before-background-persist hook (a snapshot queued, not yet
/// at the gate) and `PrivateFileStore.BackupFlagAccess` (a write in
/// flight, and one-shot save failures — the flag write is the first
/// thing `saveData` does that can throw, before any bytes land).
private final class CollectionPersistControl: @unchecked Sendable {
    private struct FlagWriteFailed: Error {}

    private let lock = NSLock()
    private var backgroundCount = 0
    private var shouldBlockNextBackgroundPersist = false
    private var backgroundPersistBlocked = false
    private var shouldFailNextFlagWrite = false
    private var shouldBlockAndFailNextFlagWrite = false
    private var flagWriteBlocked = false
    private let backgroundPersistRelease = DispatchSemaphore(value: 0)
    private let flagWriteRelease = DispatchSemaphore(value: 0)

    func fileStore(root: URL) -> PrivateFileStore {
        PrivateFileStore(
            domain: .collections,
            rootURL: root,
            backupFlagAccess: .init(
                write: { _, _ in try self.writeBackupFlag() },
                // Collections are excluded from backup, so the flag
                // always reads back as written.
                read: { _ in true }
            )
        )
    }

    var backgroundPersistCount: Int { locked { backgroundCount } }
    var isBackgroundPersistBlocked: Bool { locked { backgroundPersistBlocked } }
    var isBackupFlagWriteBlocked: Bool { locked { flagWriteBlocked } }

    func blockNextBackgroundPersist() { locked { shouldBlockNextBackgroundPersist = true } }
    func failNextBackupFlagWrite() { locked { shouldFailNextFlagWrite = true } }
    func blockAndFailNextBackupFlagWrite() { locked { shouldBlockAndFailNextFlagWrite = true } }
    func releaseBackgroundPersist() { backgroundPersistRelease.signal() }
    func releaseBackupFlagWrite() { flagWriteRelease.signal() }

    func beforeBackgroundPersist() {
        let shouldBlock = locked { () -> Bool in
            backgroundCount += 1
            guard shouldBlockNextBackgroundPersist else { return false }
            shouldBlockNextBackgroundPersist = false
            backgroundPersistBlocked = true
            return true
        }
        if shouldBlock { backgroundPersistRelease.wait() }
    }

    private func writeBackupFlag() throws {
        enum Action { case proceed, fail, blockThenFail }
        let action = locked { () -> Action in
            if shouldBlockAndFailNextFlagWrite {
                shouldBlockAndFailNextFlagWrite = false
                flagWriteBlocked = true
                return .blockThenFail
            }
            if shouldFailNextFlagWrite {
                shouldFailNextFlagWrite = false
                return .fail
            }
            return .proceed
        }
        switch action {
        case .proceed:
            return
        case .fail:
            throw FlagWriteFailed()
        case .blockThenFail:
            flagWriteRelease.wait()
            throw FlagWriteFailed()
        }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
