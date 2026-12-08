import Foundation
import Observation

enum StarterPackLoadState: Equatable {
    case idle
    case loading
    case loaded
    case refreshing
    case failed(String)
}

// My Starter Packs plus one resolved pack per id. Follow-all is optimistic
// per member: the rows flip to "Following" immediately and revert if the
// server call fails, so a slow network never leaves the button looking
// dead. `DiscoverPerson.isFollowing` is immutable, so followed state is
// tracked here (by handle, profile id and actor id — the follow-all
// result reports actor ids and sometimes handles) instead of mutating the
// decoded pack. Pending follow requests are tracked the same way and
// shown as "Requested", never as followed.
@MainActor @Observable
final class StarterPackStore {
    private let repository: any StarterPackRepository
    private(set) var myPacks: [StarterPack] = []
    private(set) var myPacksState: StarterPackLoadState = .idle
    private(set) var myPacksError: String?
    private(set) var packs: [String: StarterPack] = [:]
    private(set) var packStates: [String: StarterPackLoadState] = [:]
    private(set) var actionError: String?
    private(set) var followResult: StarterPackFollowResult?
    /// Which pack the visible follow confirmation belongs to — a
    /// result from pack A must never show on pack B's detail.
    private(set) var followResultPackID: String?
    private(set) var followedHandlesByPack: [String: Set<String>] = [:]
    private(set) var followedFeedIDsByPack: [String: Set<String>] = [:]
    /// Members with a pending follow request (private accounts), keyed by
    /// handle / profile id / actor id — same keying as the followed sets.
    private(set) var pendingMemberKeysByPack: [String: Set<String>] = [:]
    var followBusyID: String?
    var createBusy = false
    var deleteBusyID: String?

    init(repository: any StarterPackRepository) {
        self.repository = repository
    }

    convenience init(client: GreenfieldClient) {
        self.init(repository: GreenfieldStarterPackRepository(client: client))
    }

    func pack(id: String) -> StarterPack? {
        packs[id] ?? myPacks.first { $0.id == id }
    }

    func loadState(for packID: String) -> StarterPackLoadState {
        packStates[packID] ?? .idle
    }

    func isFollowing(member: DiscoverPerson, in pack: StarterPack) -> Bool {
        member.isFollowing
            || followedHandlesByPack[pack.id]?.contains(member.handle) == true
            || followedHandlesByPack[pack.id]?.contains(member.id) == true
            || followedHandlesByPack[pack.id]?.contains(StarterPackActorID.actorID(for: member) ?? "") == true
    }

    /// A follow request is out to this member (private account): not
    /// following, and not to be shown as followed either.
    func isPending(member: DiscoverPerson, in pack: StarterPack) -> Bool {
        let keys = pendingMemberKeysByPack[pack.id] ?? []
        return keys.contains(member.handle)
            || keys.contains(member.id)
            || keys.contains(StarterPackActorID.actorID(for: member) ?? "")
    }

    func isFollowing(feed: StarterPackFeed, in pack: StarterPack) -> Bool {
        followedFeedIDsByPack[pack.id]?.contains(feed.id) == true
    }

    func loadMyPacksIfNeeded() async {
        if !myPacks.isEmpty || myPacksState == .loading { return }
        await refreshMyPacks()
    }

    func refreshMyPacks() async {
        myPacksState = myPacks.isEmpty ? .loading : .refreshing
        myPacksError = nil
        do {
            myPacks = try await repository.myPacks()
            myPacksState = .loaded
        } catch {
            myPacksState = .failed((error as? APIError)?.userFacingMessage ?? "Could not load starter packs.")
            myPacksError = (error as? APIError)?.userFacingMessage ?? "Could not load starter packs."
        }
    }

    func loadPackIfNeeded(_ packID: String) async {
        if packs[packID] != nil || packStates[packID] == .loading { return }
        await refreshPack(packID)
    }

    func refreshPack(_ packID: String) async {
        packStates[packID] = packs[packID] == nil ? .loading : .refreshing
        do {
            let pack = try await repository.pack(id: packID)
            packs[packID] = pack
            packStates[packID] = .loaded
            // Seed pending follow-request state from the detail DTO, so
            // members the viewer already requested show as Requested
            // without a follow-all round-trip.
            if !pack.pendingMemberKeys.isEmpty {
                pendingMemberKeysByPack[packID] = pack.pendingMemberKeys
            }
        } catch {
            packStates[packID] = .failed((error as? APIError)?.userFacingMessage ?? "Could not load this starter pack.")
        }
    }

    /// Creates a pack and adds it to My Packs. Returns the created pack so
    /// the caller can navigate straight to it.
    func createPack(_ draft: StarterPackDraft) async -> StarterPack? {
        guard !createBusy else { return nil }
        if let error = draft.validationError {
            actionError = error
            return nil
        }
        createBusy = true
        defer { createBusy = false }
        do {
            let pack = try await repository.create(draft: draft)
            packs[pack.id] = pack
            packStates[pack.id] = .loaded
            myPacks.insert(pack, at: 0)
            return pack
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not create this starter pack."
            return nil
        }
    }

    /// One-tap follow-all: follows every account and every feed in the pack
    /// in a single server call. Optimistic per member; reverts on failure.
    /// The result's status arrays decide the final state: followed and
    /// already-following members show as Following, pending members as
    /// Requested, skipped members revert to unfollowed — never as followed.
    /// When the server reports nothing at all, the optimistic state is
    /// reverted and the user is told the outcome is unconfirmed.
    func followPack(_ pack: StarterPack) async {
        guard followBusyID == nil else { return }
        followBusyID = pack.id
        followResult = nil
        followResultPackID = nil
        defer { followBusyID = nil }
        let previousHandles = followedHandlesByPack[pack.id] ?? []
        let previousFeeds = followedFeedIDsByPack[pack.id] ?? []
        let previousPending = pendingMemberKeysByPack[pack.id] ?? []
        followedHandlesByPack[pack.id] = Set(pack.members.flatMap { StarterPackActorID.matchKeys(for: $0) })
        followedFeedIDsByPack[pack.id] = Set(pack.feeds.map(\.id))
        pendingMemberKeysByPack[pack.id] = []
        do {
            let result = try await repository.follow(id: pack.id, pack: pack)
            guard result.reported else {
                followedHandlesByPack[pack.id] = previousHandles
                followedFeedIDsByPack[pack.id] = previousFeeds
                pendingMemberKeysByPack[pack.id] = previousPending
                actionError = "Follow-all finished, but the server did not say what changed. Check the pack to see what followed."
                return
            }
            followedHandlesByPack[pack.id] = Set(result.followedHandles).union(result.alreadyFollowingHandles)
            followedFeedIDsByPack[pack.id] = Set(result.followedFeedIDs).union(result.alreadyFollowingFeedIDs)
            pendingMemberKeysByPack[pack.id] = Set(result.pendingHandles)
            followResult = result
            followResultPackID = pack.id
        } catch {
            followedHandlesByPack[pack.id] = previousHandles
            followedFeedIDsByPack[pack.id] = previousFeeds
            pendingMemberKeysByPack[pack.id] = previousPending
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not follow this starter pack."
        }
    }

    func deletePack(_ pack: StarterPack) async -> Bool {
        guard deleteBusyID == nil else { return false }
        deleteBusyID = pack.id
        defer { deleteBusyID = nil }
        do {
            _ = try await repository.delete(id: pack.id)
            myPacks.removeAll { $0.id == pack.id }
            packs.removeValue(forKey: pack.id)
            packStates.removeValue(forKey: pack.id)
            followedHandlesByPack.removeValue(forKey: pack.id)
            followedFeedIDsByPack.removeValue(forKey: pack.id)
            pendingMemberKeysByPack.removeValue(forKey: pack.id)
            return true
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not delete this starter pack."
            return false
        }
    }

    func searchPeople(query: String) async -> [DiscoverPerson] {
        do {
            return try await repository.searchPeople(query: query)
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not search for accounts."
            return []
        }
    }

    func clearActionError() {
        actionError = nil
    }

    func clearFollowResult() {
        followResult = nil
        followResultPackID = nil
    }

    // Sign-out / account switch: drop the list and every resolved pack so
    // the next account is never served the previous account's packs or
    // follow state.
    func resetForAccountChange() {
        myPacks = []
        myPacksState = .idle
        myPacksError = nil
        packs = [:]
        packStates = [:]
        actionError = nil
        followResult = nil
        followResultPackID = nil
        followedHandlesByPack = [:]
        followedFeedIDsByPack = [:]
        pendingMemberKeysByPack = [:]
        followBusyID = nil
        createBusy = false
        deleteBusyID = nil
    }
}
