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
