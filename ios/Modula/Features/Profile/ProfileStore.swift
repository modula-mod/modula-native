import Foundation
import Observation
import UIKit

/// When a modules shelf has honestly failed. The repository only
/// resolves featured ids against the catalogue it was handed, so it
/// cannot throw: a catalogue that failed to load resolved to an
/// empty list and rendered the empty state, and the shelf's error
/// and retry were unreachable (independent review of #762). The
/// catalogue's own failure is the real source, threaded in by the
/// caller. No featured ids is a real empty whatever the catalogue
/// did, and ids a loaded catalogue no longer carries (unpublished,
/// removed) are an empty shelf, not a retryable failure. Some ids
/// resolving from an offline catalogue stands as loaded; there is
/// no partial modules surface to name it on.
enum ProfileModulesLoadPolicy {
    static func failure(featuredIDs: [String], resolvedCount: Int,
                        catalogueError: String?) -> String? {
        guard !featuredIDs.isEmpty, resolvedCount == 0,
              let catalogueError, !catalogueError.isEmpty else { return nil }
        return "Unable to load modules."
    }
}

/// When a shelf collection must be (re)loaded. A cancelled load
/// leaves an idle collection behind, and a failed or not-yet-
/// available first page leaves an empty one: existence is not a
/// load, so all of those retry on the next opening instead of
/// rendering an empty shelf that never loaded. A loaded empty is
/// a real empty, and a load already in flight is left alone.
enum ProfileShelfLoadPolicy {
    static func shouldLoad(_ collection: ProfileCollectionState<SocialPost>?) -> Bool {
        guard let collection else { return true }
        switch collection.loadState {
        case .idle, .unavailable: return true
        case .failed: return collection.items.isEmpty
        case .loading, .refreshing, .loaded, .notFound: return false
        }
    }
}

@MainActor @Observable
final class ProfileStore {
    private let repository: GreenfieldProfileRepository
    private let muteService: any IdentityMuteService
    private let client: GreenfieldClient
    private let posts: PostStateStore?
    private(set) var sessions: [String: ProfileSessionState] = [:]
    /// Bumped on every account reset and captured at people-request start.
    /// Clearing `sessions` is not enough: the next account recreates the
    /// same "me" (and handle) keys, so a request still out for the previous
    /// account would find a session waiting and write into it. Existence is
    /// not identity; the epoch is.
    private var accountEpoch = 0
    private(set) var actionError: String?
    /// The server mutes list for this account, read once and kept in
    /// step by every mute this store makes. Nil until a read lands;
    /// a provisional set from a successful write is not a read, so
    /// `muteListLoaded` says which it is.
    private(set) var muteList: IdentityMuteList?
    private(set) var muteListLoaded = false
    private(set) var muteListFailed = false
    private(set) var muteBusyIDs: Set<String> = []
    @ObservationIgnored private var muteLoadTask: Task<Void, Never>?
    private(set) var editing = ProfileEditingState()
    private(set) var visitorPreviewActive = false
    private(set) var mediaBusy = false
    private(set) var tabBarAvatar: UIImage?
    let customization = ProfileCustomizationCapabilities.production

    var ownProfile: ModulaProfile? { sessions["me"]?.profile ?? sessions.first(where: { $0.key.hasPrefix("me") })?.value.profile }

    init(client: GreenfieldClient, posts: PostStateStore? = nil,
         muteService: (any IdentityMuteService)? = nil) {
        self.client = client
        let repository = GreenfieldProfileRepository(client: client)
        self.repository = repository
        self.muteService = muteService ?? repository
        self.posts = posts
    }

    func refreshTabBarAvatar(account: GreenfieldAccount?, accent: UIColor) async {
        let profile = ownProfile ?? session(for: .me, handleHint: account?.primaryHandle).profile
        var photo: UIImage?
        if let url = profile?.avatarURL {
            tabBarAvatar = ProfileTabAvatarRenderer.status(symbol: "person.crop.circle", accent: accent)
            if let cached = ProfileTabAvatarRenderer.cachedPhoto(for: url) {
                photo = cached
            } else if let data = try? await client.mediaData(from: url),
                      let image = await Task.detached(priority: .utility, operation: {
                          ModulaRemoteImageDecoder.downsample(data: data, maximumPixelSize: 192)
                      }).value {
                ProfileTabAvatarRenderer.storePhoto(image, for: url)
                photo = image
            } else {
                tabBarAvatar = ProfileTabAvatarRenderer.status(symbol: "exclamationmark", accent: accent)
                return
            }
        }
        tabBarAvatar = ProfileTabAvatarRenderer.image(
            photo: photo,
            initials: ProfileTabAvatarRenderer.initials(profile: profile, account: account),
            accent: accent
        )
    }

    func session(for identity: ProfileIdentity, handleHint: String? = nil) -> ProfileSessionState {
        sessions[sessionKey(identity, handleHint: handleHint)] ?? ProfileSessionState()
    }

    func loadIfNeeded(
        _ identity: ProfileIdentity,
        handleHint: String?,
        accountHandle: String?,
        catalogue: [CatalogueProduct],
        catalogueError: String? = nil
    ) async {
        let key = sessionKey(identity, handleHint: handleHint ?? accountHandle)
        let epoch = accountEpoch
        var state = sessions[key] ?? ProfileSessionState()
        if let cached = await repository.cachedProfile(key: cacheLookupKey(identity, handleHint: handleHint ?? accountHandle)) {
            guard epoch == accountEpoch else { return }
            state.profile = cached
            state.loadState = .loaded
            sessions[key] = state
            await refresh(identity, handleHint: handleHint, accountHandle: accountHandle, catalogue: catalogue, catalogueError: catalogueError, background: true)
            return
        }
        guard state.loadState == .idle || state.profile == nil else { return }
        await refresh(identity, handleHint: handleHint, accountHandle: accountHandle, catalogue: catalogue, catalogueError: catalogueError, background: false)
    }

    /// Refreshes the profile. Returns true when the first posts page was fetched
    /// and applied to `state.posts` in this call, so pull-to-refresh on the Posts
    /// tab can skip fetching the same page a second time (`refreshPosts()`).
    @discardableResult
    func refresh(
        _ identity: ProfileIdentity,
        handleHint: String?,
        accountHandle: String?,
        catalogue: [CatalogueProduct],
        catalogueError: String? = nil,
        background: Bool = false
    ) async -> Bool {
        let key = sessionKey(identity, handleHint: handleHint ?? accountHandle)
        // Sessions are keyed by identity, so an acting switch can never
        // land one identity's load in another's session; the epoch is
        // the account fence on top of it (the next account recreates
        // the same keys, so a load still out must not write into them).
        let epoch = accountEpoch
        var state = sessions[key] ?? ProfileSessionState()
        let hasContent = state.profile != nil
        if !background {
            state.loadState = hasContent ? .refreshing : .loading
            state.lastError = nil
            sessions[key] = state
        }
        do {
            let resolvedHint = handleHint ?? accountHandle
            let profile = try await repository.profile(identity, handleHint: identity == .me ? accountHandle : resolvedHint)
            guard epoch == accountEpoch else { return false }
            state.profile = profile
            state.loadState = .loaded
            state.lastError = nil
            state.lastRefresh = Date()
            sessions[key] = state
            actionError = nil

            // Speed: the first posts page and the featured modules only need the profile, so both
            // requests go out together instead of back to back.
            let repository = self.repository
            let featuredIDs = profile.featuredModuleIds
            async let modulesFetch = repository.modules(featuredIDs: featuredIDs, catalogue: catalogue)
            // Overview preview only — not full posts pagination.
            var postsPageApplied = false
            if state.overviewPreviewPosts.isEmpty || !background {
                let postsStarted = Date()
                do {
                    let page = try await repository.posts(identity, handle: profile.handle, cursor: nil)
                    guard epoch == accountEpoch else { return false }
                    let postsElapsedMs = Int(Date().timeIntervalSince(postsStarted) * 1_000)
                    ModulaLog.network.notice(
                        "profile posts \(profile.handle, privacy: .public) → \(page.items.count, privacy: .public) items \(postsElapsedMs, privacy: .public)ms"
                    )
                    state.overviewPreviewPosts = Array(page.items.prefix(3))
                    // Apply the fetched first page to the posts list instead of
                    // discarding it when the list is non-empty: the Posts tab
                    // used to fetch this exact page again right after.
                    self.posts?.upsert(contentsOf: page.items)
                    var posts = state.posts
                    posts.items = page.items.map { self.posts?.resolved($0) ?? $0 }
                    posts.nextCursor = page.nextCursor
                    posts.hasMore = page.hasMore
                    posts.loadState = .loaded
                    posts.lastError = nil
                    state.posts = posts
                    postsPageApplied = true
                    sessions[key] = state
                } catch {
                    // This was a silent `try?`: a throw left `posts` at `.idle`
                    // with no items, no error and no retry, so the shelf rendered
                    // "No posts yet" under a header count that said otherwise.
                    // Log the outcome (os_log-visible) and surface `.failed` so
                    // the shelf shows retry; a cancelled fetch stays `.idle`
                    // (the task owner re-runs it).
                    let postsElapsedMs = Int(Date().timeIntervalSince(postsStarted) * 1_000)
                    let cancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
                    let detail = postsFetchErrorDetail(error)
                    ModulaLog.network.error(
                        "profile posts \(profile.handle, privacy: .public) failed \(cancelled ? "cancelled" : "error", privacy: .public) \(postsElapsedMs, privacy: .public)ms \(detail, privacy: .public)"
                    )
                    if epoch == accountEpoch, !cancelled, state.posts.items.isEmpty {
                        var posts = state.posts
                        posts.loadState = .failed("Unable to load posts.")
                        posts.lastError = "Unable to load posts."
                        state.posts = posts
                        sessions[key] = state
                    }
                }
            }
            let modules = await modulesFetch
            guard epoch == accountEpoch else { return false }
            applyModules(modules.items, featuredIDs: featuredIDs,
                         catalogueError: catalogueError, to: &state)
            sessions[key] = state
            return postsPageApplied
        } catch ProfileRepositoryError.notFound {
            guard epoch == accountEpoch else { return false }
            if hasContent {
                state.loadState = .loaded
                sessions[key] = state
                actionError = "Identity could not be refreshed."
            } else {
                state.loadState = .notFound
                state.profile = nil
                sessions[key] = state
            }
        } catch let api as APIError {
            guard epoch == accountEpoch else { return false }
            if case .rejected(_, let code) = api, code == "NOT_FOUND" || code == "FORBIDDEN" {
                state.loadState = hasContent ? .loaded : .unavailable
                if !hasContent { state.profile = nil }
                sessions[key] = state
                if hasContent { actionError = api.userFacingMessage }
                return false
            }
            if hasContent {
                // Cached profile stays on screen; a transient refresh failure isn't worth a toast.
                state.loadState = .loaded
                state.lastError = api.userFacingMessage
                sessions[key] = state
            } else {
                state.loadState = .failed(api.userFacingMessage)
                state.lastError = api.userFacingMessage
                sessions[key] = state
            }
        } catch {
            // Pull-to-refresh used to cancel its own request (the refresh task is torn down
            // when the view re-renders), which surfaced as a bogus "Unable to load identity."
            // Cancellation and transient failures over cached content are silent.
            guard epoch == accountEpoch else { return false }
            let cancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
            #if DEBUG
            print("[Profile] refresh failed (\(cancelled ? "cancelled" : "error")): \(error)")
            #endif
            let message = "Unable to load identity."
            if hasContent || cancelled {
                state.loadState = hasContent ? .loaded : .idle
                sessions[key] = state
            } else {
                state.loadState = .failed(message)
                sessions[key] = state
            }
        }
        return false
    }

    /// Short, safe detail for the posts-fetch os_log lines: the URLError code
    /// for transport failures, the API status/code for rejections, the error
    /// type otherwise. Never the raw error description (it can echo the URL).
    private func postsFetchErrorDetail(_ error: Error) -> String {
        if let urlError = error as? URLError { return "URLError \(urlError.code.rawValue)" }
        if let apiError = error as? APIError { return apiError.diagnosticDescription }
        return String(describing: type(of: error))
    }

    func loadPostsIfNeeded(_ identity: ProfileIdentity, handle: String) async {
        let key = sessionKey(identity, handleHint: handle)
        var state = sessions[key] ?? ProfileSessionState()
        guard state.posts.loadState == .idle || state.posts.items.isEmpty else { return }
        await refreshPosts(identity, handle: handle)
    }

    func refreshPosts(_ identity: ProfileIdentity, handle: String) async {
        let key = sessionKey(identity, handleHint: handle)
        var state = sessions[key] ?? ProfileSessionState()
        let hasContent = !state.posts.items.isEmpty
        state.posts.loadState = hasContent ? .refreshing : .loading
        sessions[key] = state
        let started = Date()
        do {
            let page = try await repository.posts(identity, handle: handle, cursor: nil)
            let elapsedMs = Int(Date().timeIntervalSince(started) * 1_000)
            ModulaLog.network.notice(
                "profile posts retry \(handle, privacy: .public) → \(page.items.count, privacy: .public) items \(elapsedMs, privacy: .public)ms"
            )
            posts?.upsert(contentsOf: page.items)
            state.posts.items = page.items.map { posts?.resolved($0) ?? $0 }
            state.posts.nextCursor = page.nextCursor
            state.posts.hasMore = page.hasMore
            state.posts.loadState = .loaded
            state.posts.lastError = nil
            state.overviewPreviewPosts = Array(page.items.prefix(3))
            sessions[key] = state
        } catch {
            let elapsedMs = Int(Date().timeIntervalSince(started) * 1_000)
            let cancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
            let detail = postsFetchErrorDetail(error)
            ModulaLog.network.error(
                "profile posts retry \(handle, privacy: .public) failed \(cancelled ? "cancelled" : "error", privacy: .public) \(elapsedMs, privacy: .public)ms \(detail, privacy: .public)"
            )
            state.posts.loadState = hasContent ? .loaded : .failed("Unable to load posts.")
            if !hasContent { state.posts.lastError = "Unable to load posts." }
            sessions[key] = state
            if hasContent { actionError = "Unable to refresh posts." }
        }
    }

    /// Sessions with a `loadMorePosts` page in flight. The Posts tab has five
    /// trigger sites (grid/list end + last-row appearances); without this, two
    /// firing together fetched the same cursor twice.
    private var loadingMorePostsKeys: Set<String> = []

    func loadMorePosts(_ identity: ProfileIdentity, handle: String) async {
        let key = sessionKey(identity, handleHint: handle)
        guard !loadingMorePostsKeys.contains(key) else { return }
        var state = sessions[key] ?? ProfileSessionState()
        guard state.posts.hasMore, let cursor = state.posts.nextCursor else { return }
        loadingMorePostsKeys.insert(key)
        defer { loadingMorePostsKeys.remove(key) }
        do {
            let page = try await repository.posts(identity, handle: handle, cursor: cursor)
            posts?.upsert(contentsOf: page.items)
            let seen = Set(state.posts.items.map(\.id))
            state.posts.items.append(contentsOf: page.items.filter { !seen.contains($0.id) }.map { posts?.resolved($0) ?? $0 })
            state.posts.nextCursor = page.nextCursor
            state.posts.hasMore = page.hasMore
            sessions[key] = state
        } catch {
            actionError = "Unable to load more posts."
        }
    }

    // MARK: - Identity shelf views (find 399)

    func loadShelfPostsIfNeeded(_ identity: ProfileIdentity, handle: String,
                                query: IdentityPostQuery) async {
        guard !query.isStanding else {
            await loadPostsIfNeeded(identity, handle: handle)
            return
        }
        let state = sessions[sessionKey(identity, handleHint: handle)] ?? ProfileSessionState()
        guard ProfileShelfLoadPolicy.shouldLoad(state.shelfPosts[query.key]) else { return }
        await refreshShelfPosts(identity, handle: handle, query: query)
    }

    func refreshShelfPosts(_ identity: ProfileIdentity, handle: String,
                           query: IdentityPostQuery) async {
        let key = sessionKey(identity, handleHint: handle)
        let epoch = accountEpoch
        var state = sessions[key] ?? ProfileSessionState()
        var collection = state.shelfPosts[query.key] ?? ProfileCollectionState()
        let hasContent = !collection.items.isEmpty
        collection.loadState = hasContent ? .refreshing : .loading
        state.shelfPosts[query.key] = collection
        sessions[key] = state
        do {
            let page = try await repository.posts(identity, handle: handle, cursor: nil, query: query)
            guard epoch == accountEpoch else { return }
            posts?.upsert(contentsOf: page.items)
            collection.items = page.items.map { posts?.resolved($0) ?? $0 }
            collection.nextCursor = page.nextCursor
            collection.hasMore = page.hasMore
            collection.loadState = .loaded
            collection.lastError = nil
        } catch {
            guard epoch == accountEpoch else { return }
            let cancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
            if (error as? ProfileRepositoryError) == .unavailable {
                // The server did not confirm this order (most-liked
                // before server #503 is deployed). Nothing it sent
                // may stand under the label, earlier pages included.
                collection.items = []
                collection.nextCursor = nil
                collection.hasMore = false
                collection.loadState = .unavailable
                collection.lastError = nil
            } else if cancelled, !hasContent {
                // Idle, and the load policy retries idle: a shelf
                // that never loaded is never an empty claim.
                collection.loadState = .idle
            } else {
                collection.loadState = hasContent ? .loaded : .failed("Unable to load posts.")
                if !hasContent { collection.lastError = "Unable to load posts." }
            }
        }
        state = sessions[key] ?? state
        state.shelfPosts[query.key] = collection
        sessions[key] = state
    }

    func loadMoreShelfPosts(_ identity: ProfileIdentity, handle: String,
                            query: IdentityPostQuery) async {
        guard !query.isStanding else {
            await loadMorePosts(identity, handle: handle)
            return
        }
        let key = sessionKey(identity, handleHint: handle)
        let flight = "\(key)|\(query.key)"
        guard !loadingMorePostsKeys.contains(flight) else { return }
        let epoch = accountEpoch
        var state = sessions[key] ?? ProfileSessionState()
        guard var collection = state.shelfPosts[query.key],
              collection.hasMore, let cursor = collection.nextCursor else { return }
        loadingMorePostsKeys.insert(flight)
        defer { loadingMorePostsKeys.remove(flight) }
        do {
            let page = try await repository.posts(identity, handle: handle, cursor: cursor, query: query)
            guard epoch == accountEpoch else { return }
            posts?.upsert(contentsOf: page.items)
            let seen = Set(collection.items.map(\.id))
            collection.items.append(contentsOf: page.items.filter { !seen.contains($0.id) }.map { posts?.resolved($0) ?? $0 })
            collection.nextCursor = page.nextCursor
            collection.hasMore = page.hasMore
            state = sessions[key] ?? state
            state.shelfPosts[query.key] = collection
            sessions[key] = state
        } catch {
            if epoch == accountEpoch, (error as? ProfileRepositoryError) == .unavailable {
                // The pages already here were confirmed when they
                // landed; an unconfirmed next page is refused and
                // paging stops rather than continuing by recency.
                collection.nextCursor = nil
                collection.hasMore = false
                state = sessions[key] ?? state
                state.shelfPosts[query.key] = collection
                sessions[key] = state
                actionError = "Most liked is not available on this server yet."
            } else {
                actionError = "Unable to load more posts."
            }
        }
    }

    func loadModulesIfNeeded(
        _ identity: ProfileIdentity,
        handle: String,
        featuredIDs: [String],
        catalogue: [CatalogueProduct],
        catalogueError: String? = nil
    ) async {
        let key = sessionKey(identity, handleHint: handle)
        let epoch = accountEpoch
        var state = sessions[key] ?? ProfileSessionState()
        // A failed shelf has no items, so the retry re-runs here
        // after the caller has reloaded the catalogue itself.
        guard state.modules.loadState == .idle || state.modules.items.isEmpty else { return }
        state.modules.loadState = .loading
        sessions[key] = state
        let page = await repository.modules(featuredIDs: featuredIDs, catalogue: catalogue)
        guard epoch == accountEpoch else { return }
        state = sessions[key] ?? state
        applyModules(page.items, featuredIDs: featuredIDs,
                     catalogueError: catalogueError, to: &state)
        sessions[key] = state
    }

    private func applyModules(_ items: [CatalogueProduct], featuredIDs: [String],
                              catalogueError: String?,
                              to state: inout ProfileSessionState) {
        state.modules.items = items
        if let failure = ProfileModulesLoadPolicy.failure(
            featuredIDs: featuredIDs, resolvedCount: items.count,
            catalogueError: catalogueError) {
            state.modules.loadState = .failed(failure)
            state.modules.lastError = failure
        } else {
            state.modules.loadState = .loaded
            state.modules.lastError = nil
        }
    }

    func loadFollowersIfNeeded(_ identity: ProfileIdentity, handle: String) async {
        let key = sessionKey(identity, handleHint: handle)
        var state = sessions[key] ?? ProfileSessionState()
        guard state.followers.loadState == .idle || state.followers.items.isEmpty else { return }
        await refreshPeople(\.followers, identity: identity, handle: handle) { try await repository.followers(handle: handle, cursor: $0) }
    }

    func loadFollowingIfNeeded(_ identity: ProfileIdentity, handle: String) async {
        let key = sessionKey(identity, handleHint: handle)
        var state = sessions[key] ?? ProfileSessionState()
        guard state.following.loadState == .idle || state.following.items.isEmpty else { return }
        await refreshPeople(\.following, identity: identity, handle: handle) { try await repository.following(handle: handle, cursor: $0) }
    }

    func follow(identity: ProfileIdentity, handleHint: String?, signedIn: Bool) async {
        guard signedIn else {
            actionError = "Sign in to follow."
            return
        }
        guard !(await client.primaryOnlyEngagementIsPaused(.follow)) else { return }
        let key = sessionKey(identity, handleHint: handleHint)
        guard var state = sessions[key], var profile = state.profile, !profile.isFollowing else { return }
        let previous = profile
        profile.isFollowing = true
        profile = profile.withFollowerCount(profile.followerCount + 1)
        state.profile = profile
        sessions[key] = state
        patchPeople(matching: previous.id, handle: previous.handle) { $0.isFollowing = true }
        HapticEngine.shared.play(.lightImpact)
        do {
            let updated = try await repository.follow(profileID: previous.id, handle: previous.handle)
            state.profile = updated
            sessions[key] = state
            patchPeople(matching: updated.id, handle: updated.handle) {
                $0.isFollowing = updated.isFollowing
                $0 = updated
            }
            HapticEngine.shared.play(.followComplete)
        } catch {
            state.profile = previous
            sessions[key] = state
            patchPeople(matching: previous.id, handle: previous.handle) { $0.isFollowing = previous.isFollowing }
            actionError = "Could not follow."
            HapticEngine.shared.play(.failure)
        }
    }

    func unfollow(identity: ProfileIdentity, handleHint: String?) async {
        guard !(await client.primaryOnlyEngagementIsPaused(.follow)) else { return }
        let key = sessionKey(identity, handleHint: handleHint)
        guard var state = sessions[key], var profile = state.profile, profile.isFollowing else { return }
        let previous = profile
        profile.isFollowing = false
        profile = profile.withFollowerCount(max(0, profile.followerCount - 1))
        state.profile = profile
        sessions[key] = state
        patchPeople(matching: previous.id, handle: previous.handle) { $0.isFollowing = false }
        HapticEngine.shared.play(.lightImpact)
        do {
            let updated = try await repository.unfollow(profileID: previous.id, handle: previous.handle)
            state.profile = updated
            sessions[key] = state
            patchPeople(matching: updated.id, handle: updated.handle) {
                $0.isFollowing = updated.isFollowing
                $0 = updated
            }
            HapticEngine.shared.play(.selection)
        } catch {
            state.profile = previous
            sessions[key] = state
            patchPeople(matching: previous.id, handle: previous.handle) { $0.isFollowing = previous.isFollowing }
            actionError = "Could not unfollow."
            HapticEngine.shared.play(.failure)
        }
    }

    /// Ensures a lightweight session exists so follow/unfollow can run from people lists.
    func seed(_ profile: ModulaProfile) {
        let key = sessionKey(.handle(profile.handle), handleHint: profile.handle)
        if sessions[key]?.profile != nil { return }
        var state = sessions[key] ?? ProfileSessionState()
        state.profile = profile
        if state.loadState == .idle { state.loadState = .loaded }
        sessions[key] = state
    }

    func refreshFollowers(_ identity: ProfileIdentity, handle: String) async {
        await refreshPeople(\.followers, identity: identity, handle: handle) {
            try await repository.followers(handle: handle, cursor: $0)
        }
    }

    func refreshFollowing(_ identity: ProfileIdentity, handle: String) async {
        await refreshPeople(\.following, identity: identity, handle: handle) {
            try await repository.following(handle: handle, cursor: $0)
        }
    }

    /// Audit 7: the follow endpoints are cursor-paged (30 a page), so the
    /// people lists — and the Connections intersection built from them —
    /// must be able to consume later pages instead of stopping at page one.
    func loadMoreFollowers(_ identity: ProfileIdentity, handle: String) async {
        await loadMorePeople(\.followers, identity: identity, handle: handle) {
            try await repository.followers(handle: handle, cursor: $0)
        }
    }

    func loadMoreFollowing(_ identity: ProfileIdentity, handle: String) async {
        await loadMorePeople(\.following, identity: identity, handle: handle) {
            try await repository.following(handle: handle, cursor: $0)
        }
    }

    /// The loaded session for an action, even when the route that
    /// opened it and the handle the DTO carries spell the key
    /// differently. An exact key alone made an action return in
    /// silence on such a route.
    private func loadedSession(identity: ProfileIdentity,
                               handleHint: String?) -> (String, ModulaProfile)? {
        let key = sessionKey(identity, handleHint: handleHint)
        if let profile = sessions[key]?.profile { return (key, profile) }
        guard let handleHint, !handleHint.isEmpty else { return nil }
        for (candidate, state) in sessions {
            if let profile = state.profile,
               profile.handle.caseInsensitiveCompare(handleHint) == .orderedSame {
                return (candidate, profile)
            }
        }
        return nil
    }

    @discardableResult
    func block(identity: ProfileIdentity, handleHint: String?) async -> Bool {
        guard let (key, profile) = loadedSession(identity: identity, handleHint: handleHint) else { return false }
        do {
            try await repository.block(profileID: profile.id)
            var state = sessions[key] ?? ProfileSessionState()
            state.loadState = .unavailable
            state.profile = nil
            sessions[key] = state
            HapticEngine.shared.play(.mediumImpact)
            return true
        } catch {
            actionError = "Could not block this identity."
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    // MARK: - Mute, with a state (Andrei, 2026-12-16: "when I press
    // on mute, nothing happens")
    //
    // On the ordinary handle route the request did fire, and the
    // production route is idempotent: a mute row, excluded from
    // feeds on their next read. What never existed was any client fact
    // about it -- no flag on the profile DTO, no state in this store,
    // a menu row built as the literal word Mute, an unmute repository
    // call nothing ever made, and success answered with a haptic
    // alone. So a muted identity looked exactly like an unmuted one,
    // forever, and there was no way back from its own screen.

    func muteState(profileID: ProfileID) -> IdentityMuteState {
        if let muteList, muteList.profileIDs.contains(profileID) { return .muted }
        if muteListLoaded, let muteList { return muteList.state(profileID: profileID) }
        return muteListFailed ? .failed : .loading
    }

    func isMuteBusy(profileID: ProfileID) -> Bool { muteBusyIDs.contains(profileID) }

    /// One read per account, shared by every identity screen that
    /// asks while it is out. A failure is a state the menu can retry,
    /// never a silent unmuted.
    func loadMuteStateIfNeeded(force: Bool = false) async {
        if muteListLoaded, !force { return }
        if let muteLoadTask {
            await muteLoadTask.value
            if muteListLoaded || !force { return }
        }
        let epoch = accountEpoch
        let muteService = self.muteService
        let task = Task { @MainActor in
            do {
                let loaded = try await muteService.mutedIdentities()
                guard epoch == self.accountEpoch else { return }
                // A write that landed while the read was out is newer
                // than the read for its own identity.
                var merged = loaded
                for id in self.muteBusyIDs {
                    if self.muteList?.profileIDs.contains(id) == true {
                        merged.profileIDs.insert(id)
                    } else {
                        merged.profileIDs.remove(id)
                    }
                }
                self.muteList = merged
                self.muteListLoaded = true
                self.muteListFailed = false
            } catch {
                guard epoch == self.accountEpoch else { return }
                self.muteListFailed = true
            }
            self.muteLoadTask = nil
        }
        muteLoadTask = task
        await task.value
    }

    /// Optimistic, with the rollback in the same breath: the row and
    /// the identity change at the tap, and a refused request puts
    /// exactly the previous fact back and says so.
    @discardableResult
    func setMuted(_ muted: Bool, profileID: ProfileID) async -> Bool {
        guard !muteBusyIDs.contains(profileID) else { return false }
        let epoch = accountEpoch
        let wasMuted = muteList?.profileIDs.contains(profileID) == true
        muteBusyIDs.insert(profileID)
        var list = muteList ?? IdentityMuteList(profileIDs: [], truncated: true)
        if muted { list.profileIDs.insert(profileID) } else { list.profileIDs.remove(profileID) }
        muteList = list
        defer { muteBusyIDs.remove(profileID) }
        do {
            if muted {
                try await muteService.mute(profileID: profileID)
            } else {
                try await muteService.unmute(profileID: profileID)
            }
            guard epoch == accountEpoch else { return false }
            actionError = nil
            HapticEngine.shared.play(.mediumImpact)
            return true
        } catch {
            guard epoch == accountEpoch else { return false }
            var restored = muteList ?? IdentityMuteList(profileIDs: [], truncated: true)
            if wasMuted { restored.profileIDs.insert(profileID) }
            else { restored.profileIDs.remove(profileID) }
            muteList = restored
            actionError = muted
                ? "Could not mute this identity. Nothing was changed."
                : "Could not unmute this identity. Nothing was changed."
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    @discardableResult
    func mute(identity: ProfileIdentity, handleHint: String?) async -> Bool {
        guard let (_, profile) = loadedSession(identity: identity, handleHint: handleHint) else {
            actionError = "This identity is not loaded, so it could not be muted."
            return false
        }
        return await setMuted(true, profileID: profile.id)
    }

    /// Mute by profile id without requiring a loaded profile session
    /// (e.g. "Mute Author" from a post).
    @discardableResult
    func mute(profileID: ProfileID) async -> Bool {
        await setMuted(true, profileID: profileID)
    }

    /// Follow by id + handle without a loaded profile session (e.g. from a post's author menu).
    @discardableResult
    func follow(profileID: ProfileID, handle: String) async -> Bool {
        guard !(await client.primaryOnlyEngagementIsPaused(.follow)) else { return false }
        do {
            _ = try await repository.follow(profileID: profileID, handle: handle)
            HapticEngine.shared.play(.followComplete)
            return true
        } catch {
            actionError = "Could not follow."
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    @discardableResult
    func block(profileID: ProfileID) async -> Bool {
        do {
            try await repository.block(profileID: profileID)
            HapticEngine.shared.play(.mediumImpact)
            return true
        } catch {
            actionError = "Could not block this identity."
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    /// Profile report endpoint, used for "Report" on a post (no post-level report endpoint yet).
    @discardableResult
    func report(profileID: ProfileID, category: String, details: String?) async -> Bool {
        do {
            try await repository.report(profileID: profileID, category: category, details: details)
            HapticEngine.shared.play(.confirmation)
            return true
        } catch {
            actionError = "Could not submit report."
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    @discardableResult
    func report(identity: ProfileIdentity, handleHint: String?, category: String, details: String? = nil) async -> Bool {
        guard let (_, profile) = loadedSession(identity: identity, handleHint: handleHint) else { return false }
        do {
            try await repository.report(profileID: profile.id, category: category, details: details)
            HapticEngine.shared.play(.confirmation)
            actionError = nil
            return true
        } catch {
            actionError = "Could not submit report."
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    func beginEditing(from profile: ModulaProfile) {
        // Keep an in-progress edit of the SAME identity (e.g. returning
        // from the frames sheet). Version alone was never identity: two
        // accounts can share a version, and a draft must never cross.
        if editing.profileID == profile.id, editing.draft != nil,
           editing.status == .dirty || editing.status == .failed {
            return
        }
        var draft = ProfileEditDraft.from(profile)
        var status: ProfileEditingState.Status = .idle
        var recoveryNotice: String?
        // Restore an autosaved draft for this identity (survives relaunch),
        // whatever version it was written against. Gating on an exact
        // version match silently dropped it whenever the identity had
        // moved since -- or the first profile this task saw carried a
        // different version -- and the clean editor that replaced it
        // cleared the autosave for good on Cancel. The draft started from
        // the current profile, so expectedVersion is already the current
        // one; the saved version must never overwrite it. A mismatched
        // restore can differ from current in fields changed elsewhere,
        // which is exactly why it comes back dirty, with a notice and the
        // changed-field chips, and is never saved without an explicit Save.
        if let data = UserDefaults.standard.data(forKey: Self.draftKey(profile)),
           let saved = try? JSONDecoder().decode(AutosavedDraft.self, from: data) {
            draft.displayName = saved.displayName
            draft.bio = saved.bio
            draft.pronouns = saved.pronouns ?? draft.pronouns
            draft.location = saved.location ?? draft.location
            draft.website = saved.website ?? draft.website
            if let visibility = saved.visibility {
                draft.visibility = ProfileVisibility(parsing: visibility)
            }
            if let look = saved.lookColour {
                draft.coverColour = look.isEmpty ? nil : look
            }
            if draft != .from(profile) {
                status = .dirty
                if saved.version != profile.version {
                    recoveryNotice = "Recovered unsaved changes. Your identity changed since you wrote them, so check them before saving."
                }
            }
        }
        editingKey = Self.draftKey(profile)
        editing = ProfileEditingState(
            draft: draft, original: .from(profile), profileID: profile.id,
            status: status, recoveryNotice: recoveryNotice
        )
    }

    private struct AutosavedDraft: Codable {
        var version: Int?
        var displayName: String
        var bio: String
        // Optional so a draft autosaved by an older build still decodes.
        var headline: String?
        var pronouns: String?
        var location: String?
        var website: String?
        var visibility: String?
        /// Empty means the colour was cleared; nil is an older draft.
        var lookColour: String?
    }

    private var editingKey: String?

    private static func draftKey(_ profile: ModulaProfile) -> String {
        "profile.edit.draft.\(profile.id)"
    }

    private func autosaveDraft() {
        guard let key = editingKey, let draft = editing.draft else { return }
        // A clean draft is not an autosave. Keeping one -- after a
        // successful save rebased through applyOwn, or after putting
        // every field back -- would let a later change made elsewhere
        // resurrect it as recovered unsaved work that never existed.
        if draft == editing.original {
            UserDefaults.standard.removeObject(forKey: key)
            return
        }
        let saved = AutosavedDraft(
            version: draft.expectedVersion, displayName: draft.displayName, bio: draft.bio,
            headline: nil, pronouns: draft.pronouns, location: draft.location,
            website: draft.website, visibility: draft.visibility.rawValue,
            lookColour: draft.coverColour ?? ""
        )
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private func clearAutosavedDraft() {
        if let key = editingKey { UserDefaults.standard.removeObject(forKey: key) }
    }

    func updateEditingDraft(_ transform: (inout ProfileEditDraft) -> Void) {
        guard var draft = editing.draft else { return }
        let previous = draft
        transform(&draft)
        editing.draft = draft
        if draft != previous, editing.status != .saving {
            editing.status = .dirty
            editing.error = nil
            // recoveryNotice deliberately stays: editing one recovered
            // field does not mean the rest have been checked.
            autosaveDraft()
        }
    }

    func discardEditing() {
        clearAutosavedDraft()
        editingKey = nil
        editing = ProfileEditingState()
    }

    func saveEdits() async -> Bool {
        guard editing.status != .saving, var draft = editing.draft else { return false }
        editing.status = .saving
        editing.error = nil
        draft.displayName = draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.displayName.isEmpty else {
            editing.status = .failed
            editing.error = "Your name is required."
            return false
        }
        guard draft.website == editing.original?.website || ProfileWebsiteRule.isValid(draft.website) else {
            editing.status = .failed
            editing.error = "That website doesn’t look like a web address."
            return false
        }
        do {
            let profile = try await repository.updateMe(draft, original: editing.original)
            editing.status = .saved
            editing.recoveryNotice = nil
            clearAutosavedDraft()
            editing.draft = .from(profile)
            editing.original = .from(profile)
            editing.profileID = profile.id
            applyOwn(profile)
            HapticEngine.shared.play(.saveComplete)
            return true
        } catch let api as APIError {
            editing.status = .failed
            editing.error = api.userFacingMessage
            HapticEngine.shared.play(.failure)
            return false
        } catch {
            editing.status = .failed
            editing.error = "Could not save identity."
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    /// First-run display-name persistence. Uses the same `updateMe` contract as
    /// the profile editor so version tokens and caches stay consistent.
    /// Returns a user-facing error message, or `nil` on success.
    func saveDisplayName(_ name: String, accountHandle: String?) async -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Display name is required." }
        do {
            let base: ModulaProfile
            if let own = ownProfile {
                base = own
            } else {
                base = try await repository.profile(.me, handleHint: accountHandle)
            }
            guard base.displayName != trimmed else {
                applyOwn(base)
                return nil
            }
            var draft = ProfileEditDraft.from(base)
            draft.displayName = trimmed
            let profile = try await repository.updateMe(draft, original: .from(base))
            applyOwn(profile)
            return nil
        } catch let api as APIError {
            return api.userFacingMessage
        } catch {
            return "Could not save your display name."
        }
    }

    /// The display name this account already has, resolved from its
    /// profile. `GET /v1/accounts/me` carries no display name -- the name
    /// lives on the profile -- so first run cannot pre-fill from the
    /// account record alone, and an existing account was met with an
    /// empty field and a dead-end "Display name is required." error (B4).
    /// Resolution order: this store's cached own profile, the
    /// repository's profile cache, then a fetch on demand (which also
    /// populates the own-profile session). Nil when the account
    /// genuinely has no name yet or the profile cannot be read, so the
    /// caller falls back to asking.
    func existingDisplayName(accountHandle: String?) async -> String? {
        func usableName(of profile: ModulaProfile?) -> String? {
            guard let raw = profile?.displayName else { return nil }
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? nil : name
        }
        if let name = usableName(of: ownProfile) { return name }
        if let name = usableName(of: await repository.cachedProfile(key: cacheLookupKey(.me, handleHint: accountHandle))) {
            return name
        }
        let epoch = accountEpoch
        do {
            let profile = try await repository.profile(.me, handleHint: accountHandle)
            guard epoch == accountEpoch else { return nil }
            applyOwn(profile)
            return usableName(of: profile)
        } catch {
            return nil
        }
    }

    func rememberScroll(identity: ProfileIdentity, handleHint: String?, section: ProfileSection, offset: CGFloat) {
        let key = sessionKey(identity, handleHint: handleHint)
        var state = sessions[key] ?? ProfileSessionState()
        if let previous = state.scrollOffsets[section], abs(previous - offset) < 1 { return }
        state.scrollOffsets[section] = offset
        sessions[key] = state
    }

    /// Sign-out / account switch: drop the previous account's in-memory data so the next
    /// account never sees it while its own first page loads (stores outlive the session).
    func resetForAccountChange() {
        accountEpoch += 1
        sessions = [:]
        actionError = nil
        muteList = nil
        muteListLoaded = false
        muteListFailed = false
        muteBusyIDs = []
        muteLoadTask?.cancel()
        muteLoadTask = nil
        visitorPreviewActive = false
        // An unsaved identity draft belongs to the account that wrote it.
        editing = ProfileEditingState()
        editingKey = nil
        let repository = self.repository
        Task { await repository.clearCaches() }
    }

    func clearActionError() { actionError = nil }

    func setVisitorPreview(_ active: Bool) {
        visitorPreviewActive = active
    }

    func setMediaError(_ message: String?) {
        actionError = message
        if message != nil {
            HapticEngine.shared.play(.failure)
        }
    }

    func uploadMedia(_ kind: ProfileMediaKind, image: PreparedImage, altText: String? = nil) async -> Bool {
        mediaBusy = true
        defer { mediaBusy = false }
        do {
            let profile = try await repository.uploadOwnMedia(kind: kind, image: image, altText: altText)
            applyOwn(profile)
            actionError = nil
            HapticEngine.shared.play(.saveComplete)
            return true
        } catch let api as APIError {
            actionError = api.userFacingMessage
            HapticEngine.shared.play(.failure)
            return false
        } catch {
            actionError = "Could not update \(kind.title.lowercased())."
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    func removeMedia(_ kind: ProfileMediaKind) async -> Bool {
        mediaBusy = true
        defer { mediaBusy = false }
        do {
            let profile = try await repository.removeOwnMedia(kind: kind)
            applyOwn(profile)
            actionError = nil
            HapticEngine.shared.play(.saveComplete)
            return true
        } catch let api as APIError {
            actionError = api.userFacingMessage
            HapticEngine.shared.play(.failure)
            return false
        } catch {
            actionError = "Could not remove \(kind.title.lowercased())."
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    /// Re-read the primary identity after a server write that answers
    /// with something else -- making a history picture current, or
    /// deleting the current one (server #558). The identity on
    /// screen is the server's answer, never a locally patched URL.
    /// False when the re-read failed, so the caller can say so
    /// instead of claiming the new picture is showing.
    @discardableResult
    func reloadOwnIdentity(handleHint: String?) async -> Bool {
        let epoch = accountEpoch
        do {
            let profile = try await repository.profile(.me, handleHint: handleHint)
            guard epoch == accountEpoch else { return false }
            applyOwn(profile)
            return true
        } catch {
            return false
        }
    }

    private func applyOwn(_ profile: ModulaProfile) {
        // Media mutations increment the same profile version as text edits.
        // Keep unsaved fields, but rebase their optimistic concurrency token.
        if editing.profileID == profile.id {
            editing.draft?.expectedVersion = profile.version
            editing.original?.expectedVersion = profile.version
            // The stored autosave must carry the rebased version too, or
            // genuine unsaved text comes back after a relaunch with a
            // recovery warning it never earned.
            if editing.draft != nil { autosaveDraft() }
        }
        let key = sessionKey(.me, handleHint: profile.handle)
        var state = sessions[key] ?? ProfileSessionState()
        state.profile = profile
        state.loadState = .loaded
        sessions[key] = state
        sessions["me"] = state
    }

    // MARK: - Private

    /// Internal, not private, so the race tests can drive the fetch closure
    /// deterministically; production callers use the followers/following
    /// entry points above.
    func refreshPeople(
        _ keyPath: WritableKeyPath<ProfileSessionState, ProfileCollectionState<ModulaProfile>>,
        identity: ProfileIdentity,
        handle: String,
        fetch: (String?) async throws -> ProfilePeoplePage
    ) async {
        let key = sessionKey(identity, handleHint: handle)
        var state = sessions[key] ?? ProfileSessionState()
        var collection = state[keyPath: keyPath]
        let hasContent = !collection.items.isEmpty
        collection.loadState = hasContent ? .refreshing : .loading
        collection.lastError = nil
        // A refresh supersedes any page in flight: the new generation makes
        // that page discard itself on completion, even if this refresh
        // lands on the same cursor (see loadMorePeople).
        collection.isLoadingMore = false
        collection.requestGeneration += 1
        let generation = collection.requestGeneration
        let epoch = accountEpoch
        state[keyPath: keyPath] = collection
        sessions[key] = state
        do {
            let page = try await fetch(nil)
            // Re-read the session: the sibling list may have landed while this
            // request was out. The epoch and generation must still be the
            // ones this request started with — an account reset recreates
            // the same key for the next account, and a newer request for
            // this list supersedes this one.
            guard epoch == accountEpoch, var current = sessions[key],
                  current[keyPath: keyPath].requestGeneration == generation
            else { return }
            var updated = current[keyPath: keyPath]
            updated.items = page.items
            updated.appliedOrder = page.appliedOrder
            updated.nextCursor = page.nextCursor
            // "More" without a cursor is a malformed page, not a complete
            // list: the rows that arrived stay, but the list reads partial
            // with a retry (failed outright when nothing arrived).
            let malformed = page.hasMore && page.nextCursor == nil
            updated.hasMore = page.hasMore && page.nextCursor != nil
            updated.loadState = malformed && page.items.isEmpty
                ? .failed("Unable to load people.") : .loaded
            updated.lastError = malformed
                ? (page.items.isEmpty ? "Unable to load people." : "Some people couldn’t be loaded.")
                : nil
            updated.pageError = nil
            updated.isLoadingMore = false
            current[keyPath: keyPath] = updated
            sessions[key] = current
        } catch {
            guard epoch == accountEpoch, var current = sessions[key],
                  current[keyPath: keyPath].requestGeneration == generation
            else { return }
            var updated = current[keyPath: keyPath]
            // Rows already on screen stay, but the failure is recorded so the
            // list reads as partial with a retry, not as freshly loaded.
            updated.loadState = hasContent ? .loaded : .failed("Unable to load people.")
            updated.lastError = hasContent ? "Unable to refresh people." : "Unable to load people."
            updated.isLoadingMore = false
            current[keyPath: keyPath] = updated
            sessions[key] = current
        }
    }

    func loadMorePeople(
        _ keyPath: WritableKeyPath<ProfileSessionState, ProfileCollectionState<ModulaProfile>>,
        identity: ProfileIdentity,
        handle: String,
        fetch: (String?) async throws -> ProfilePeoplePage
    ) async {
        let key = sessionKey(identity, handleHint: handle)
        guard var state = sessions[key] else { return }
        var collection = state[keyPath: keyPath]
        guard collection.hasMore, let cursor = collection.nextCursor,
              !collection.isLoadingMore,
              collection.loadState != .loading, collection.loadState != .refreshing
        else { return }
        collection.isLoadingMore = true
        collection.pageError = nil
        collection.requestGeneration += 1
        let generation = collection.requestGeneration
        let epoch = accountEpoch
        state[keyPath: keyPath] = collection
        sessions[key] = state
        do {
            let page = try await fetch(cursor)
            guard epoch == accountEpoch, var current = sessions[key] else { return }
            var updated = current[keyPath: keyPath]
            // A refresh or reset while the page was out changed the list this
            // cursor belonged to; appending it would mix two snapshots. The
            // generation decides, not the cursor: a refresh can land on the
            // same cursor with a new page already in flight.
            guard updated.requestGeneration == generation,
                  updated.isLoadingMore, updated.nextCursor == cursor else { return }
            guard page.appliedOrder == updated.appliedOrder else {
                // The order changed under the cursor (a deploy, or a
                // rollback): this page belongs to a different list,
                // so it is refused rather than appended under
                // headings it was never ordered by.
                updated.isLoadingMore = false
                updated.pageError = "Couldn’t load more people."
                current[keyPath: keyPath] = updated
                sessions[key] = current
                return
            }
            let seen = Set(updated.items.map(\.id))
            updated.items.append(contentsOf: page.items.filter { !seen.contains($0.id) })
            updated.isLoadingMore = false
            if page.hasMore && page.nextCursor == nil {
                // Malformed: more people exist but no cursor came with them.
                // Keep the cursor this page was fetched with and read as a
                // failed page, so the retry asks for it again instead of
                // the list calling itself complete.
                updated.pageError = "Couldn’t load more people."
                if updated.items.isEmpty {
                    updated.loadState = .failed("Unable to load people.")
                    updated.lastError = "Unable to load people."
                }
            } else {
                updated.nextCursor = page.nextCursor
                updated.hasMore = page.hasMore && page.nextCursor != nil
                updated.pageError = nil
            }
            current[keyPath: keyPath] = updated
            sessions[key] = current
        } catch {
            guard epoch == accountEpoch, var current = sessions[key] else { return }
            var updated = current[keyPath: keyPath]
            guard updated.requestGeneration == generation,
                  updated.isLoadingMore, updated.nextCursor == cursor else { return }
            // Cursor and hasMore stay put so the footer's retry asks for the
            // same page again.
            updated.isLoadingMore = false
            updated.pageError = "Couldn’t load more people."
            current[keyPath: keyPath] = updated
            sessions[key] = current
        }
    }

    /// Internal so tests can pin the identity fence: the primary and
    /// every other identity are different sessions, always.
    func sessionKey(_ identity: ProfileIdentity, handleHint: String?) -> String {
        switch identity {
        case .me: "me"
        case .handle(let handle): handle.lowercased()
        case .id(let id): (handleHint ?? id).lowercased()
        }
    }

    private func cacheLookupKey(_ identity: ProfileIdentity, handleHint: String?) -> String {
        switch identity {
        case .me: handleHint.map { "me:\($0)" } ?? "me"
        case .handle(let handle): handle
        case .id(let id): handleHint ?? id
        }
    }

    private func patchPeople(matching id: ProfileID, handle: String, mutate: (inout ModulaProfile) -> Void) {
        for key in sessions.keys {
            var state = sessions[key]!
            var changed = false
            func patch(_ collection: inout ProfileCollectionState<ModulaProfile>) {
                guard let index = collection.items.firstIndex(where: { $0.id == id || $0.handle.caseInsensitiveCompare(handle) == .orderedSame }) else { return }
                mutate(&collection.items[index])
                changed = true
            }
            patch(&state.followers)
            patch(&state.following)
            if changed { sessions[key] = state }
        }
    }

    func ingestPublished(_ post: SocialPost) {
        posts?.upsert(post)
        for (key, var state) in sessions {
            // The author's own session only: this used to insert every
            // published post into "me" as well, so a post made while
            // acting as a company identity appeared on the main
            // account's identity too.
            guard let profile = state.profile, let author = post.author else { continue }
            let matchesAuthor = profile.id == author.id
                || (!profile.handle.isEmpty
                    && profile.handle.caseInsensitiveCompare(author.handle) == .orderedSame)
            guard matchesAuthor else { continue }
            if !state.posts.items.contains(where: { $0.id == post.id }) {
                state.posts.items.insert(post, at: 0)
            }
            if !state.overviewPreviewPosts.contains(where: { $0.id == post.id }) {
                state.overviewPreviewPosts.insert(post, at: 0)
                if state.overviewPreviewPosts.count > 3 {
                    state.overviewPreviewPosts = Array(state.overviewPreviewPosts.prefix(3))
                }
            }
            sessions[key] = state
        }
    }
}

struct ProfileEditingState: Equatable {
    var draft: ProfileEditDraft?
    /// The identity as the server last gave it: dirty, revert and the
    /// save payload all compare against this, never a sticky status.
    var original: ProfileEditDraft?
    var profileID: String?
    var status: Status = .idle
    var error: String?
    /// Set when an autosave written against an older identity version is
    /// recovered with real differences. Survives edits; cleared by a
    /// successful save or by discarding the whole editing state.
    var recoveryNotice: String?

    enum Status: Equatable {
        case idle, dirty, saving, saved, failed
    }

    var isDirty: Bool {
        status == .dirty || status == .failed
    }
}

private extension ModulaProfile {
    func withFollowerCount(_ count: Int) -> ModulaProfile {
        ModulaProfile(
            id: id,
            handle: handle,
            displayName: displayName,
            kind: kind,
            avatarURL: avatarURL,
            coverURL: coverURL,
            coverColour: coverColour,
            bio: bio,
            headline: headline,
            pronouns: pronouns,
            location: location,
            website: website,
            languages: languages,
            presentation: presentation,
            coverFocalPoint: coverFocalPoint,
            followerCount: count,
            followingCount: followingCount,
            moduleCount: moduleCount,
            postCount: postCount,
            joinedAt: joinedAt,
            focusStatus: focusStatus,
            identityClaims: identityClaims,
            links: links,
            featuredModuleIds: featuredModuleIds,
            isFollowing: isFollowing,
            followsViewer: followsViewer,
            version: version,
            visibility: visibility,
            verification: verification
        )
    }
}
