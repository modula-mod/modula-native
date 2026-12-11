import Foundation
import Observation

@MainActor @Observable
final class SavedStore {
    private let repository: SavedRepository
    private let state: PostStateStore
    let capabilities: SavedBackendCapabilities
    private(set) var posts: [SocialPost] = []
    private(set) var nextCursor: String?
    private(set) var hasMore = false
    private(set) var loading = false
    private(set) var loaded = false
    var error: String?
    /// Audit 16: a later page failed. Kept apart from `error` (which the
    /// view only shows for an empty list) so the footer can stop spinning
    /// and offer a retry for the same cursor.
    private(set) var pageError: String?
    /// Bumped on every account reset and captured at request start, so a
    /// request still out for the previous account can never write into the
    /// list the next account recreates. Clearing the rows alone is not
    /// identity.
    private var accountEpoch = 0
    /// Bumped by every list request: only the current request may write, or
    /// clear `loading` — a superseded request finishing late must not
    /// switch off the spinner of the request that replaced it.
    private var requestGeneration = 0
    /// Bumped when a first-page load finishes, however it finishes. The
    /// footer task is keyed on it (see `pageFooterTaskKey`): a footer that
    /// appeared during a pull-to-refresh no-opped because a load was in
    /// flight, and must ask again when that refresh lands — even on the
    /// same cursor, which is the normal unchanged case.
    private(set) var refreshGeneration = 0
    /// Backend list remains OPEN until VPS confirms.
    var backendListOpen: Bool { !capabilities.listSavedPosts }

    init(client: GreenfieldClient, state: PostStateStore, capabilities: SavedBackendCapabilities = .production) {
        self.repository = GreenfieldSavedRepository(client: client, capabilities: capabilities)
        self.state = state
        self.capabilities = capabilities
    }

    init(repository: any SavedRepository, state: PostStateStore, capabilities: SavedBackendCapabilities = .production) {
        self.repository = repository
        self.state = state
        self.capabilities = capabilities
    }

    /// What the footer spinner's task is keyed on. Deliberately not the
    /// `loading` flag: keying on that would change the id the moment
    /// `loadMore` sets it, and SwiftUI would cancel the very request the
    /// task started. The refresh generation only moves when a first-page
    /// load has finished, so it re-asks after a refresh without ever
    /// cancelling a page in flight.
    var pageFooterTaskKey: SavedPageFooterTaskKey {
        SavedPageFooterTaskKey(cursor: nextCursor, refreshGeneration: refreshGeneration)
    }

    /// Sign-out / account switch: drop the previous account's in-memory data so the next
    /// account never sees it while its own first page loads (stores outlive the session).
    func resetForAccountChange() {
        // The epoch invalidates anything still in flight; `loading` is
        // released so the next account's first page is not blocked by a
        // request whose result will be discarded anyway.
        accountEpoch += 1
        posts = []
        nextCursor = nil
        hasMore = false
        loading = false
        loaded = false
        error = nil
        pageError = nil
    }

    func load(force: Bool = false) async {
        guard capabilities.listSavedPosts else {
            loaded = true
            error = nil
            posts = []
            return
        }
        guard !loading else { return }
        requestGeneration += 1
        let generation = requestGeneration
        let epoch = accountEpoch
        loading = true
        defer {
            if generation == requestGeneration {
                loading = false
                // Finished, however it finished: a footer that no-opped
                // while this load was in flight asks again now.
                if epoch == accountEpoch { refreshGeneration += 1 }
            }
        }
        do {
            let page = try await repository.savedPosts(cursor: nil)
            guard epoch == accountEpoch, generation == requestGeneration else { return }
            posts = page.posts
            state.upsert(contentsOf: page.posts)
            nextCursor = page.nextCursor
            // "More" without a cursor is a malformed page, not the end of
            // the list: the rows stay, with a retry in the footer (the
            // empty-list error when nothing arrived).
            let malformed = page.hasMore && page.nextCursor == nil
            hasMore = page.hasMore && page.nextCursor != nil
            loaded = true
            error = malformed && posts.isEmpty ? "Saved posts couldn’t be loaded." : nil
            pageError = malformed && !posts.isEmpty ? "Some saved posts couldn’t be loaded." : nil
        } catch is CancellationError {
            // The view's .task is cancelled during the push transition; not a real failure.
        } catch let url as URLError where url.code == .cancelled {
        } catch {
            guard epoch == accountEpoch, generation == requestGeneration else { return }
            self.error = "Saved posts couldn’t be loaded."
            loaded = true
        }
    }

    func loadMore() async {
        guard capabilities.listSavedPosts, hasMore, let cursor = nextCursor, !loading else { return }
        requestGeneration += 1
        let generation = requestGeneration
        let epoch = accountEpoch
        loading = true
        pageError = nil
        defer { if generation == requestGeneration { loading = false } }
        do {
            let page = try await repository.savedPosts(cursor: cursor)
            guard epoch == accountEpoch, generation == requestGeneration else { return }
            // De-dupe by id like every sibling paginated store: when the
            // saved list shifts between pages, an overlapping cursor page
            // would otherwise render the same post twice.
            let existing = Set(posts.map(\.id))
            posts.append(contentsOf: page.posts.filter { !existing.contains($0.id) })
            state.upsert(contentsOf: page.posts)
            if page.hasMore && page.nextCursor == nil {
                // Malformed: more posts exist but no cursor came with them.
                // Keep the cursor this page was fetched with and read as a
                // failed page, so the retry asks for it again instead of
                // the list calling itself finished.
                pageError = "Couldn’t load more saved posts."
                if posts.isEmpty { error = "Saved posts couldn’t be loaded." }
            } else {
                nextCursor = page.nextCursor
                hasMore = page.hasMore && page.nextCursor != nil
                pageError = nil
            }
        } catch is CancellationError {
            // The footer left the screen; returning to it asks again.
        } catch let url as URLError where url.code == .cancelled {
        } catch {
            guard epoch == accountEpoch, generation == requestGeneration else { return }
            // Cursor and hasMore stay put so the retry asks for this page.
            pageError = "Couldn’t load more saved posts."
        }
    }

    /// The footer retry. A failed later page still holds its cursor and is
    /// asked for again; a malformed first page has no cursor to ask with,
    /// so the first page is loaded again instead of the button no-opping.
    func retryPage() async {
        if nextCursor == nil {
            await load(force: true)
        } else {
            await loadMore()
        }
    }

    /// Undo for an unsave: saves the post again and puts it back where it was. Returns false (and leaves
    /// the list alone) when the server refuses or saving isn't available.
    @discardableResult
    func restore(_ post: SocialPost, at index: Int, postActions: PostActionController) async -> Bool {
        guard postActions.capabilities.save else { return false }
        let epoch = accountEpoch
        postActions.ingest(post)
        if !postActions.resolved(post).saved {
            await postActions.toggleSave(post)
        }
        // The account changed while the save was out: this post belongs to
        // the previous account's list, never the recreated one.
        guard epoch == accountEpoch else { return false }
        guard postActions.lastError == nil, postActions.resolved(post).saved else {
            error = postActions.lastError ?? "Couldn’t save that post again."
            return false
        }
        if !posts.contains(where: { $0.id == post.id }) {
            posts.insert(postActions.resolved(post), at: Self.restoreIndex(index, count: posts.count))
        }
        return true
    }

    nonisolated static func restoreIndex(_ index: Int, count: Int) -> Int { min(max(0, index), count) }

    func unsave(postID: SocialPostID, postActions: PostActionController) async {
        let previous = posts
        let epoch = accountEpoch
        guard let post = posts.first(where: { $0.id == postID }) else { return }
        postActions.ingest(post)
        posts.removeAll { $0.id == postID }
        // Reuse N4B save toggle path so engagement state stays canonical.
        if post.saved {
            await postActions.toggleSave(post)
            guard epoch == accountEpoch else { return }
            if postActions.lastError != nil {
                posts = previous
                self.error = postActions.lastError
            }
            return
        }
        do {
            try await repository.unsave(postID: postID)
        } catch {
            // Never restore the previous account's rows into a reset list.
            guard epoch == accountEpoch else { return }
            posts = previous
            self.error = "Couldn’t unsave that post."
        }
    }
}

/// Identity of the footer spinner's task: the cursor it should fetch, and
/// the first-page load it last waited on (see `SavedStore.refreshGeneration`).
struct SavedPageFooterTaskKey: Equatable {
    let cursor: String?
    let refreshGeneration: Int
}

/// Audit 16: what the Saved list footer may show. A failed page is a retry,
/// never a spinner; the spinner appears only while a page can really load.
enum SavedPageFooter: Equatable {
    case none
    case loading
    case retry(String)

    static func resolve(hasMore: Bool, pageError: String?, searching: Bool) -> Self {
        if searching { return .none }
        if let pageError { return .retry(pageError) }
        return hasMore ? .loading : .none
    }
}
