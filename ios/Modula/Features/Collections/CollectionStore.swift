import Foundation
import Observation

actor GreenfieldCollectionRepository {
    private let client: GreenfieldClient

    init(client: GreenfieldClient) { self.client = client }

    func collections(cursor: String? = nil) async throws -> CollectionCursorPage<ModulaCollection> {
        let value = try await client.authenticatedJSON("GET", path: page("/v1/me/collections", cursor: cursor))
        return CollectionCursorPage(
            items: try (value["items"]?.array ?? []).map(Self.collection),
            nextCursor: value["nextCursor"]?.string
        )
    }

    func allCollections() async throws -> [ModulaCollection] {
        var result: [ModulaCollection] = []
        var cursor: String?
        repeat {
            let page = try await collections(cursor: cursor)
            result.append(contentsOf: page.items)
            cursor = page.nextCursor
        } while cursor != nil
        return result
    }

    func create(name: String) async throws -> ModulaCollection {
        let value = try await client.authenticatedJSON("POST", path: "/v1/me/collections", body: .object(["name": .string(name)]))
        return try Self.collection(value["collection"] ?? value)
    }

    func rename(id: String, name: String, expectedVersion: Int) async throws -> ModulaCollection {
        let value = try await client.authenticatedJSON("PATCH", path: Self.collectionPath(id), body: .object([
            "name": .string(name), "expectedVersion": .number(Double(expectedVersion)),
        ]))
        return try Self.collection(value["collection"] ?? value)
    }

    func delete(id: String, expectedVersion: Int) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE", path: "\(Self.collectionPath(id))?expectedVersion=\(expectedVersion)"
        )
    }

    func collection(id: String) async throws -> ModulaCollection {
        let value = try await client.authenticatedJSON("GET", path: Self.collectionPath(id))
        return try Self.collection(value["collection"] ?? value)
    }

    func allItems(collectionID: String) async throws -> [GreenfieldCollectionItem] {
        var result: [GreenfieldCollectionItem] = []
        var cursor: String?
        repeat {
            let path = page("\(Self.collectionPath(collectionID))/items", cursor: cursor)
            let value = try await client.authenticatedJSON("GET", path: path)
            result.append(contentsOf: try (value["items"]?.array ?? []).map(Self.item))
            cursor = value["nextCursor"]?.string
        } while cursor != nil
        return result
    }

    func add(collectionID: String, postID: String) async throws -> GreenfieldCollectionItem {
        let escapedPost = postID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? postID
        let _: JSONValue = try await client.authenticatedJSON(
            "POST", path: "/v1/posts/\(escapedPost)/save", body: .object([:])
        )
        let value = try await client.authenticatedJSON(
            "POST", path: "\(Self.collectionPath(collectionID))/items", body: .object(["postId": .string(postID)])
        )
        return try Self.item(value["item"] ?? value)
    }

    func remove(collectionID: String, itemID: String) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE", path: "\(Self.collectionPath(collectionID))/items/\(Self.escaped(itemID))"
        )
    }

    private func page(_ path: String, cursor: String?) -> String {
        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: "limit", value: "50"), URLQueryItem(name: "cursor", value: cursor)]
            .filter { $0.value != nil }
        guard let query = components.percentEncodedQuery else { return path }
        return "\(path)?\(query)"
    }

    nonisolated private static func collectionPath(_ id: String) -> String { "/v1/me/collections/\(escaped(id))" }
    nonisolated private static func escaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    nonisolated private static func collection(_ value: JSONValue) throws -> ModulaCollection {
        guard let id = value["id"]?.string, let name = value["name"]?.string,
              let version = value["version"]?.int else { throw APIError.invalidResponse }
        return ModulaCollection(
            id: id, name: name, storage: .greenfield, itemIDs: [],
            createdAt: SocialPayloadDecoder.decodeDate(value["createdAt"]?.string) ?? Date(),
            updatedAt: SocialPayloadDecoder.decodeDate(value["updatedAt"]?.string) ?? Date(),
            isDefault: false, version: version, syncState: .synced
        )
    }

    nonisolated private static func item(_ value: JSONValue) throws -> GreenfieldCollectionItem {
        guard let id = value["id"]?.string, let postID = value["postId"]?.string,
              let version = value["version"]?.int else { throw APIError.invalidResponse }
        return GreenfieldCollectionItem(
            id: id, postID: postID, available: value["available"]?.bool ?? false,
            post: value["post"].flatMap(SocialPayloadDecoder.post), version: version
        )
    }
}

/// Account-scoped local cache with an authenticated, replayable GreenField mutation queue.
@MainActor @Observable
final class CollectionStore {
    private struct SyncCache: Codable { var mutations: [CollectionMutation] }

    private let fileStore: PrivateFileStore
    private let legacyFilename = "collections.json"
    private let repository: GreenfieldCollectionRepository?
    private let configuredCapabilities: CollectionBackendCapabilities?
    var capabilities: CollectionBackendCapabilities { configuredCapabilities ?? .production }
    private var syncEnabled: Bool { capabilities.serverCollections }
    private(set) var accountID: String?
    private(set) var collections: [ModulaCollection] = []
    private(set) var pendingMutations: [CollectionMutation] = []
    private(set) var isRefreshing = false
    private(set) var isReplaying = false
    var error: String?

    init(
        client: GreenfieldClient? = nil,
        capabilities: CollectionBackendCapabilities? = nil,
        fileStore: PrivateFileStore = PrivateFileStore(domain: .collections)
    ) {
        repository = client.map { GreenfieldCollectionRepository(client: $0) }
        self.configuredCapabilities = capabilities
        self.fileStore = fileStore
        load()
        ensureDefaultSaved()
    }

    var userCollections: [ModulaCollection] {
        collections.filter { !$0.isDefault }.sorted { $0.updatedAt > $1.updatedAt }
    }

    var defaultSaved: ModulaCollection? { collections.first(where: \.isDefault) }

    func setAccountID(_ id: String?) {
        let normalized = id?.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = normalized?.isEmpty == false ? normalized : nil
        guard next != accountID else { return }
        let legacy = accountID == nil ? collections.filter { !$0.isDefault && $0.storage == .local } : []
        _ = persist()
        accountID = next
        load()
        if next != nil, syncEnabled, repository != nil, userCollections.isEmpty, !legacy.isEmpty {
            collections.append(contentsOf: legacy.map { value in
                var migrated = value
                migrated.syncState = .pending
                return migrated
            })
            pendingMutations.append(contentsOf: legacy.map {
                CollectionMutation(kind: .create, collectionID: $0.id, name: $0.name)
            })
        }
        ensureDefaultSaved()
        _ = persist()
        guard next != nil, syncEnabled else { return }
        Task { [weak self] in await self?.refresh() }
    }

    /// Account change: the shared purge deletes every account's collection
    /// files, so the in-memory copies and the queued mutation replay must
    /// go too — otherwise the next persist would resurrect them, and the
    /// replay queue would push the previous account's mutations under the
    /// new account. Every queued background persist is invalidated at the
    /// gate (cancelling only the latest task in the chain never stopped
    /// the older ones it awaited) and any write already in flight is
    /// waited out. The store's normal empty state (the local "Saved"
    /// default, exactly as at first launch) is restored in memory only:
    /// queueing a write for it here would create a new writer between
    /// the reset and the account-change purge that follows, and a
    /// failing write could put bytes read before the purge back after
    /// it (review B1b). The default reaches disk with the next real
    /// persist, or is recreated on the next launch — it is the same
    /// fixed-id default either way. Server-synced collections
    /// re-download on the next refresh.
    func resetForAccountChange() {
        persistGate.invalidateAll()
        pendingPersistTask?.cancel()
        pendingPersistTask = nil
        collections = []
        pendingMutations = []
        error = nil
        isRefreshing = false
        isReplaying = false
        ensureDefault()
    }

    /// Deletes every collection file inside the persist gate, not
    /// beside it (review B1b). Queued snapshots are invalidated first
    /// and the deletion then takes the same write lock every snapshot
    /// holds for its whole write, so a write already in flight —
    /// including one that fails and restores the previous bytes it
    /// read before the purge — finishes before the files go, and
    /// nothing can land or be restored after them. AppEnvironment's
    /// generic domain purge must not also delete this domain outside
    /// the gate.
    func purgeFilesForAccountChange() {
        persistGate.invalidateAllAndRun {
            try? fileStore.removeAllFiles()
        }
    }

    func refresh() async {
        guard syncEnabled, let repository, accountID != nil, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await replayPending()
        do {
            var server = try await repository.allCollections()
            // Speed audit #12: was 1+N sequential awaits, unbounded — one
            // items fetch per collection, back to back. Fetch them concurrently.
            // (Collection detail already fetches its posts in parallel batches
            // of 4 — CollectionViews.loadPosts — so that is left alone.)
            let fetched: [(Int, [GreenfieldCollectionItem])] = try await withThrowingTaskGroup(
                of: (Int, [GreenfieldCollectionItem]).self
            ) { group in
                for index in server.indices {
                    let collectionID = server[index].id
                    group.addTask { (index, try await repository.allItems(collectionID: collectionID)) }
                }
                var results: [(Int, [GreenfieldCollectionItem])] = []
                results.reserveCapacity(server.count)
                for try await result in group { results.append(result) }
                return results
            }
            for (index, items) in fetched {
                server[index].itemIDs = items.map(\.postID)
                // Duplicate-tolerant (first wins): uniqueKeysWithValues traps
                // if the same post ever appears twice in one collection.
                server[index].serverItemIDsByPostID = Dictionary(items.map { ($0.postID, $0.id) }, uniquingKeysWith: { first, _ in first })
            }
            let pendingIDs = Set(pendingMutations.map(\.collectionID))
            let localPending = collections.filter { !$0.isDefault && pendingIDs.contains($0.id) }
            collections = collections.filter(\.isDefault)
                + server.filter { !pendingIDs.contains($0.id) }
                + localPending
            error = nil
            _ = persist()
        } catch {
            self.error = message(error, fallback: "Couldn’t refresh collections. Showing the saved cache.")
        }
    }

    func create(name: String) -> ModulaCollection? {
        guard capabilities.localCollections else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.count <= 120 else {
            error = "Collection names can contain at most 120 characters."
            return nil
        }
        let now = Date()
        let collection = ModulaCollection(
            id: UUID().uuidString, name: trimmed, storage: .local, itemIDs: [],
            createdAt: now, updatedAt: now, isDefault: false,
            syncState: accountID == nil || !syncEnabled ? .localOnly : .pending
        )
        collections.append(collection)
        if accountID != nil, syncEnabled {
            pendingMutations.append(CollectionMutation(kind: .create, collectionID: collection.id, name: trimmed))
        }
        // Create is an explicit action whose caller reports success, so
        // it writes now. The async persist claimed success before the
        // write was even attempted.
        switch persistNow() {
        case .saved:
            break
        case .failed(restored: true):
            // Disk is back to (or never left) the bytes it held before
            // this write — which is not necessarily the current state
            // minus this collection. Claiming the synchronous generation
            // superseded every queued snapshot for this destination, so
            // earlier mutations that had not landed yet are in memory
            // only and their queued tasks will be refused at the gate.
            // Roll this collection back, then queue the rolled-back
            // current state, or that earlier burst is stranded until
            // some later mutation happens to persist (review B1a).
            collections.removeAll { $0.id == collection.id }
            pendingMutations.removeAll { $0.collectionID == collection.id }
            persist()
            return nil
        case .failed(restored: false):
            // The previous snapshot could not be confirmed back in
            // place, so a file may have landed: disk may already hold
            // this collection. Removing it
            // from memory would only make it resurrect on relaunch, so
            // it stays visible, success is not claimed, and another full
            // snapshot is queued to heal the pair if the failure passes.
            persist()
            return nil
        }
        replaySoon()
        return collection
    }

    func rename(id: String, name: String) {
        guard let index = collections.firstIndex(where: { $0.id == id }), !collections[index].isDefault else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard trimmed.count <= 120 else {
            error = "Collection names can contain at most 120 characters."
            return
        }
        collections[index].name = trimmed
        collections[index].updatedAt = Date()
        if accountID != nil, syncEnabled {
            collections[index].syncState = .pending
            pendingMutations.removeAll { $0.kind == .rename && $0.collectionID == id }
            pendingMutations.append(CollectionMutation(
                kind: .rename, collectionID: id, name: trimmed, expectedVersion: collections[index].version
            ))
        }
        _ = persist()
        replaySoon()
    }

    func delete(id: String) {
        guard let collection = collections.first(where: { $0.id == id }), !collection.isDefault else { return }
        collections.removeAll { $0.id == id }
        if accountID != nil, syncEnabled {
            if collection.storage == .local {
                pendingMutations.removeAll { $0.collectionID == id }
            } else {
                pendingMutations.removeAll { $0.collectionID == id }
                pendingMutations.append(CollectionMutation(
                    kind: .delete, collectionID: id, expectedVersion: collection.version
                ))
            }
        }
        _ = persist()
        replaySoon()
    }

    @discardableResult
    func add(postID: String, to collectionID: String) -> Bool {
        guard let index = collections.firstIndex(where: { $0.id == collectionID }) else { return false }
        guard !collections[index].itemIDs.contains(postID) else { return true }
        collections[index].itemIDs.append(postID)
        collections[index].updatedAt = Date()
        if accountID != nil, syncEnabled {
            collections[index].syncState = .pending
            pendingMutations.append(CollectionMutation(kind: .add, collectionID: collectionID, postID: postID))
        }
        persist()
        replaySoon()
        return true
    }

    func remove(postID: String, from collectionID: String) {
        guard let index = collections.firstIndex(where: { $0.id == collectionID }) else { return }
        collections[index].itemIDs.removeAll { $0 == postID }
        collections[index].updatedAt = Date()
        if accountID != nil, syncEnabled {
            if let queued = pendingMutations.firstIndex(where: {
                $0.kind == .add && $0.collectionID == collectionID && $0.postID == postID
            }) {
                pendingMutations.remove(at: queued)
            } else if let itemID = collections[index].serverItemIDsByPostID.removeValue(forKey: postID) {
                collections[index].syncState = .pending
                pendingMutations.append(CollectionMutation(
                    kind: .remove, collectionID: collectionID, postID: postID, itemID: itemID
                ))
            }
        }
        _ = persist()
        replaySoon()
    }

    func resolveConflictUsingServer(id: String) async {
        guard syncEnabled, let repository else { return }
        do {
            var server = try await repository.collection(id: id)
            let items = try await repository.allItems(collectionID: id)
            server.itemIDs = items.map(\.postID)
            server.serverItemIDsByPostID = Dictionary(items.map { ($0.postID, $0.id) }, uniquingKeysWith: { first, _ in first })
            collections.removeAll { $0.id == id }
            collections.append(server)
            pendingMutations.removeAll { $0.collectionID == id }
            error = nil
            _ = persist()
        } catch { self.error = message(error, fallback: "Couldn’t resolve the collection conflict.") }
    }

    private func replaySoon() {
        guard syncEnabled, accountID != nil, repository != nil else { return }
        Task { [weak self] in await self?.replayPending() }
    }

    private func replayPending() async {
        guard syncEnabled, let repository, accountID != nil, !isReplaying else { return }
        isReplaying = true
        defer { isReplaying = false }
        while let mutation = pendingMutations.first {
            do {
                switch mutation.kind {
                case .create:
                    guard let name = mutation.name else { throw APIError.invalidResponse }
                    let created: ModulaCollection
                    do { created = try await repository.create(name: name) }
                    catch let api as APIError where Self.isConflict(api) {
                        guard let existing = (try await repository.allCollections()).first(where: {
                            $0.name.caseInsensitiveCompare(name) == .orderedSame
                        }) else { throw api }
                        created = existing
                    }
                    if collections.contains(where: { $0.id == mutation.collectionID }) {
                        remap(localID: mutation.collectionID, to: created)
                    } else {
                        // The local collection was deleted while creation was in flight.
                        // Queue an authenticated compensating delete for the server record.
                        pendingMutations.append(CollectionMutation(
                            kind: .delete, collectionID: created.id, expectedVersion: created.version
                        ))
                    }
                case .rename:
                    guard let name = mutation.name, let version = mutation.expectedVersion else { throw APIError.invalidResponse }
                    let updated: ModulaCollection
                    do {
                        updated = try await repository.rename(
                            id: mutation.collectionID, name: name, expectedVersion: version
                        )
                    } catch let api as APIError where Self.isConflict(api) {
                        let current = try await repository.collection(id: mutation.collectionID)
                        guard current.name == name else { throw api }
                        updated = current
                    }
                    replaceMetadata(updated, appliedMutationID: mutation.id)
                case .delete:
                    guard let version = mutation.expectedVersion else { throw APIError.invalidResponse }
                    do {
                        try await repository.delete(id: mutation.collectionID, expectedVersion: version)
                    } catch let api as APIError where Self.isNotFound(api) {
                        // A prior response may have been lost after the delete committed.
                    }
                case .add:
                    guard let postID = mutation.postID else { throw APIError.invalidResponse }
                    let item = try await repository.add(collectionID: mutation.collectionID, postID: postID)
                    if pendingMutations.contains(where: { $0.id == mutation.id }),
                       let index = collections.firstIndex(where: {
                           $0.id == mutation.collectionID && $0.itemIDs.contains(postID)
                       }) {
                        collections[index].serverItemIDsByPostID[postID] = item.id
                        collections[index].storage = .greenfield
                        let metadata = try await repository.collection(id: mutation.collectionID)
                        collections[index].version = metadata.version
                        collections[index].updatedAt = metadata.updatedAt
                        advanceExpectedVersions(collectionID: mutation.collectionID, to: metadata.version, excluding: mutation.id)
                    } else if collections.contains(where: { $0.id == mutation.collectionID }),
                              !pendingMutations.contains(where: {
                                  $0.kind == .delete && $0.collectionID == mutation.collectionID
                              }) {
                        // The user removed the post while this add was in flight.
                        pendingMutations.append(CollectionMutation(
                            kind: .remove, collectionID: mutation.collectionID,
                            postID: postID, itemID: item.id
                        ))
                    }
                case .remove:
                    guard let itemID = mutation.itemID else { throw APIError.invalidResponse }
                    do {
                        try await repository.remove(collectionID: mutation.collectionID, itemID: itemID)
                    } catch let api as APIError where Self.isNotFound(api) {
                        // Item deletion is idempotent from the queue's perspective.
                    }
                    if let index = collections.firstIndex(where: { $0.id == mutation.collectionID }) {
                        let metadata = try await repository.collection(id: mutation.collectionID)
                        collections[index].version = metadata.version
                        collections[index].updatedAt = metadata.updatedAt
                        advanceExpectedVersions(collectionID: mutation.collectionID, to: metadata.version, excluding: mutation.id)
                    }
                }
                pendingMutations.removeAll { $0.id == mutation.id }
                for id in collections.filter({ !$0.isDefault }).map(\.id) { markSyncedIfComplete(id) }
                error = nil
                _ = persist()
            } catch let api as APIError where Self.isConflict(api) {
                if let index = collections.firstIndex(where: { $0.id == mutation.collectionID }) {
                    collections[index].syncState = .conflict
                }
                _ = persist()
                error = "This collection changed on another device. Choose the server copy before editing it again."
                return
            } catch {
                let syncMessage = message(error, fallback: "Collections will sync when the connection recovers.")
                _ = persist()
                self.error = syncMessage
                return
            }
        }
    }

    private func remap(localID: String, to server: ModulaCollection) {
        guard let index = collections.firstIndex(where: { $0.id == localID }) else { return }
        var merged = server
        merged.itemIDs = collections[index].itemIDs
        merged.syncState = .pending
        collections[index] = merged
        for pending in pendingMutations.indices where pendingMutations[pending].collectionID == localID {
            pendingMutations[pending].collectionID = server.id
            if pendingMutations[pending].expectedVersion == nil { pendingMutations[pending].expectedVersion = server.version }
        }
    }

    private func replaceMetadata(_ server: ModulaCollection, appliedMutationID: String) {
        if let index = collections.firstIndex(where: { $0.id == server.id }) {
            let hasNewerRename = pendingMutations.contains {
                $0.kind == .rename && $0.collectionID == server.id && $0.id != appliedMutationID
            }
            if !hasNewerRename { collections[index].name = server.name }
            collections[index].storage = .greenfield
            collections[index].version = server.version
            collections[index].updatedAt = server.updatedAt
        }
        advanceExpectedVersions(collectionID: server.id, to: server.version, excluding: appliedMutationID)
    }

    private func advanceExpectedVersions(collectionID: String, to version: Int?, excluding mutationID: String) {
        guard let version else { return }
        for index in pendingMutations.indices {
            guard pendingMutations[index].collectionID == collectionID,
                  pendingMutations[index].id != mutationID,
                  pendingMutations[index].expectedVersion != nil else { continue }
            pendingMutations[index].expectedVersion = version
        }
    }

    private func markSyncedIfComplete(_ id: String) {
        guard !pendingMutations.contains(where: { $0.collectionID == id }),
              let index = collections.firstIndex(where: { $0.id == id }) else { return }
        collections[index].storage = .greenfield
        collections[index].syncState = .synced
    }

    private func ensureDefaultSaved() {
        if ensureDefault() { persist() }
    }

    /// In-memory half of `ensureDefaultSaved()`, for the account-change
    /// reset, which must not queue a writer ahead of the purge.
    @discardableResult
    private func ensureDefault() -> Bool {
        guard !collections.contains(where: \.isDefault) else { return false }
        let now = Date()
        collections.insert(ModulaCollection(
            id: "saved-default", name: "Saved", storage: .local, itemIDs: [],
            createdAt: now, updatedAt: now, isDefault: true, syncState: .localOnly
        ), at: 0)
        return true
    }

    private var collectionsFilename: String {
        guard let accountID else { return legacyFilename }
        return "accounts/\(sanitize(accountID))/collections.json"
    }

    private var syncFilename: String {
        guard let accountID else { return "collection-sync.json" }
        return "accounts/\(sanitize(accountID))/collection-sync.json"
    }

    private func load() {
        if let data = try? fileStore.loadData(filename: collectionsFilename),
           let decoded = try? JSONDecoder().decode([ModulaCollection].self, from: data) {
            collections = decoded
        } else { collections = [] }
        if let data = try? fileStore.loadData(filename: syncFilename),
           let decoded = try? JSONDecoder().decode(SyncCache.self, from: data) {
            pendingMutations = decoded.mutations
        } else { pendingMutations = [] }
    }

    /// The one serialisation mechanism every collection write honours,
    /// async and synchronous alike (see `CollectionPersistGate`).
    private let persistGate = CollectionPersistGate()

    /// Queued background writes, chained so a burst of edits runs one
    /// detached task at a time and tests can drain the whole queue
    /// through the latest handle. The chain alone never ordered anything
    /// against the synchronous path — a detached task past its
    /// cancellation check kept writing, and cancelling the latest task
    /// did not cancel the older one it awaited. What may land is the
    /// gate's decision, not the chain's.
    private var pendingPersistTask: Task<Void, Never>?

    /// Test seam: run on the background task just before a queued
    /// snapshot reaches the gate, so a test can hold one snapshot
    /// queued while a synchronous write supersedes it. Nil in the app.
    @ObservationIgnored var beforeBackgroundPersistForTesting: (@Sendable () -> Void)?

    private enum PersistOutcome {
        case saved
        /// `restored` is true when disk holds the previous snapshot
        /// again (or was never touched), false when that could not be
        /// confirmed — a file may have landed, or the restore itself
        /// may have failed before writing.
        case failed(restored: Bool)
    }

    /// Synchronous write for explicit actions that report success.
    /// Claiming a generation first supersedes every snapshot queued
    /// for this destination, and the write itself goes through the
    /// same lock as the async path: an older snapshot either finished
    /// before this one starts or is refused at the gate, so it can
    /// never land afterwards and silently drop what was just saved.
    private func persistNow() -> PersistOutcome {
        let collectionsFilename = collectionsFilename
        let syncFilename = syncFilename
        let destination = Self.persistDestination(
            collectionsFilename: collectionsFilename, syncFilename: syncFilename
        )
        let generation = persistGate.claim(destination: destination)
        let collectionsSnapshot = collections
        let mutationsSnapshot = pendingMutations
        let fileStore = fileStore
        let outcome = persistGate.write(generation: generation, destination: destination) {
            Self.writeSnapshot(
                collections: collectionsSnapshot, mutations: mutationsSnapshot,
                collectionsFilename: collectionsFilename, syncFilename: syncFilename,
                fileStore: fileStore
            )
        }
        switch outcome {
        case .saved?:
            return .saved
        case .failed(let restored)?:
            error = restored
                ? "Couldn’t save the collection cache on this iPhone. Free up storage and try again."
                : "Couldn’t confirm the collection cache on this iPhone. Free up storage and try again."
            return .failed(restored: restored)
        case nil:
            // Claims only happen on the main actor and this runs
            // synchronously, so nothing can supersede this generation
            // mid-call. If that ever changes, fail without claiming the
            // disk is clean.
            error = "Couldn’t confirm the collection cache on this iPhone. Free up storage and try again."
            return .failed(restored: false)
        }
    }

    /// Queues the whole-file encode + write on a background task. The write
    /// used to run synchronously on the main actor on every mutation, and the
    /// cost grows with the size of the collections file.
    ///
    /// Semantics: `persist()` does not report success synchronously, so
    /// `add()` does not return false when the disk write fails; the
    /// mutation stays in memory (and in the server replay queue) and a
    /// failed write surfaces via `error`, which the collections UI
    /// already displays. `create()` is the exception — it writes through
    /// `persistNow()` and rolls back when the disk is cleanly restored.
    /// The generation is claimed here, on the main actor, in mutation
    /// order; the detached task only writes if it is still the latest
    /// snapshot for its destination when it reaches the gate.
    private func persist() {
        let collectionsSnapshot = collections
        let mutationsSnapshot = pendingMutations
        let collectionsFilename = collectionsFilename
        let syncFilename = syncFilename
        let destination = Self.persistDestination(
            collectionsFilename: collectionsFilename, syncFilename: syncFilename
        )
        let generation = persistGate.claim(destination: destination)
        let gate = persistGate
        let fileStore = fileStore
        let previous = pendingPersistTask
        let beforeWriteForTesting = beforeBackgroundPersistForTesting
        pendingPersistTask = Task.detached(priority: .utility) { [weak self] in
            _ = await previous?.value
            beforeWriteForTesting?()
            let outcome = gate.write(generation: generation, destination: destination) {
                CollectionStore.writeSnapshot(
                    collections: collectionsSnapshot, mutations: mutationsSnapshot,
                    collectionsFilename: collectionsFilename, syncFilename: syncFilename,
                    fileStore: fileStore
                )
            }
            // nil is a superseded or invalidated snapshot: a newer write
            // owns the destination and reports its own failure.
            if case .failed(_)? = outcome {
                await MainActor.run {
                    self?.error = "Couldn’t save the collection cache on this iPhone. Free up storage and try again."
                }
            }
        }
    }

    /// Test seam: waits until every queued background persist has run
    /// (or been refused at the gate), so a test can assert what is
    /// actually on disk instead of sleeping.
    func drainPendingPersistsForTesting() async {
        await pendingPersistTask?.value
    }

    /// A destination is the file pair, not the store: an account switch
    /// queues the old account's snapshot and then the new account's, and
    /// the new one must not supersede a write to different files.
    nonisolated private static func persistDestination(
        collectionsFilename: String, syncFilename: String
    ) -> String {
        "\(collectionsFilename)\u{1}\(syncFilename)"
    }

    /// Writes both files of one snapshot. They are not one transaction —
    /// `saveData` is atomic per file, and can even throw after its file
    /// landed (the backup-flag verification) — so the previous bytes are
    /// read first, under the gate's lock, and put back on any failure.
    /// The outcome says honestly whether that restore worked.
    nonisolated private static func writeSnapshot(
        collections: [ModulaCollection],
        mutations: [CollectionMutation],
        collectionsFilename: String,
        syncFilename: String,
        fileStore: PrivateFileStore
    ) -> PersistOutcome {
        let collectionsData: Data
        let syncData: Data
        let previousCollections: Data?
        let previousSync: Data?
        do {
            collectionsData = try JSONEncoder().encode(collections)
            syncData = try JSONEncoder().encode(SyncCache(mutations: mutations))
            previousCollections = try fileStore.loadData(filename: collectionsFilename)
            previousSync = try fileStore.loadData(filename: syncFilename)
        } catch {
            // Nothing was written; an unreadable previous file is left
            // exactly as it was rather than overwritten blind.
            return .failed(restored: true)
        }
        do {
            try fileStore.saveData(collectionsData, filename: collectionsFilename)
            try fileStore.saveData(syncData, filename: syncFilename)
            return .saved
        } catch {
            let restoredCollections = restore(previousCollections, filename: collectionsFilename, fileStore: fileStore)
            let restoredSync = restore(previousSync, filename: syncFilename, fileStore: fileStore)
            return .failed(restored: restoredCollections && restoredSync)
        }
    }

    nonisolated private static func restore(_ data: Data?, filename: String, fileStore: PrivateFileStore) -> Bool {
        do {
            if let data {
                try fileStore.saveData(data, filename: filename)
            } else {
                try fileStore.remove(filename: filename)
            }
            return true
        } catch {
            return false
        }
    }

    private func sanitize(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let filtered = value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let result = String(filtered)
        return result.isEmpty ? "_unknown" : result
    }

    private func message(_ error: Error, fallback: String) -> String {
        (error as? APIError)?.userFacingMessage ?? fallback
    }

    private static func isConflict(_ error: APIError) -> Bool {
        if case .rejected(409, _) = error { return true }
        return false
    }

    private static func isNotFound(_ error: APIError) -> Bool {
        if case .rejected(404, _) = error { return true }
        return false
    }
}

/// Serialises every collection snapshot write — the detached async
/// persist and the synchronous `persistNow()` alike.
///
/// Each snapshot claims a generation for its destination when it is
/// queued, in mutation order on the main actor. A write then runs only
/// if its generation is still the latest for that destination, checked
/// under the write lock that is held for the whole write. So a
/// superseded snapshot can never land: it either finished before the
/// newer snapshot took the lock, or it is refused when it gets there.
/// Cancellation is not part of the mechanism — a detached task past its
/// cancellation check keeps writing, which is exactly the race this
/// replaces.
///
/// The generation state has its own short lock so claiming one on the
/// main actor never waits for a file write in flight.
private final class CollectionPersistGate: @unchecked Sendable {
    private let stateLock = NSLock()
    private let writeLock = NSLock()
    private var nextGeneration: UInt64 = 0
    private var latestByDestination: [String: UInt64] = [:]

    func claim(destination: String) -> UInt64 {
        stateLock.lock()
        defer { stateLock.unlock() }
        nextGeneration += 1
        latestByDestination[destination] = nextGeneration
        return nextGeneration
    }

    /// Runs `body` under the write lock if `generation` is still the
    /// latest for `destination`; returns nil without running it when
    /// the snapshot was superseded or invalidated.
    func write<T>(generation: UInt64, destination: String, _ body: () -> T) -> T? {
        writeLock.lock()
        defer { writeLock.unlock() }
        stateLock.lock()
        let isLatest = latestByDestination[destination] == generation
        stateLock.unlock()
        guard isLatest else { return nil }
        return body()
    }

    /// Account change: no queued snapshot may land after this, whatever
    /// destination it was for, and a write already in flight is waited
    /// out before the store moves on.
    func invalidateAll() {
        invalidateAllAndRun {}
    }

    /// `invalidateAll()`, with `body` run under the write lock once any
    /// write in flight has finished. The account-change purge goes
    /// through here so the deletion is ordered against every snapshot
    /// write by the one lock, instead of racing them from outside.
    @discardableResult
    func invalidateAllAndRun<T>(_ body: () -> T) -> T {
        stateLock.lock()
        latestByDestination = [:]
        stateLock.unlock()
        writeLock.lock()
        defer { writeLock.unlock() }
        return body()
    }
}
