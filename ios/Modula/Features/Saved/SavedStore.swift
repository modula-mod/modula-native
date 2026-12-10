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
    /// Backend list remains OPEN until VPS confirms.
    var backendListOpen: Bool { !capabilities.listSavedPosts }

    init(client: GreenfieldClient, state: PostStateStore, capabilities: SavedBackendCapabilities = .production) {
        self.repository = GreenfieldSavedRepository(client: client, capabilities: capabilities)
        self.state = state
        self.capabilities = capabilities
    }

    /// Sign-out / account switch: drop the previous account's in-memory data so the next
    /// account never sees it while its own first page loads (stores outlive the session).
    func resetForAccountChange() {
        posts = []
        nextCursor = nil
        hasMore = false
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
        loading = true
        defer { loading = false }
        do {
            let page = try await repository.savedPosts(cursor: nil)
            posts = page.posts
            state.upsert(contentsOf: page.posts)
            nextCursor = page.nextCursor
            hasMore = page.hasMore && page.nextCursor != nil
            loaded = true
            error = nil
            pageError = nil
        } catch is CancellationError {
            // The view's .task is cancelled during the push transition; not a real failure.
        } catch let url as URLError where url.code == .cancelled {
        } catch {
            self.error = "Saved posts couldn’t be loaded."
            loaded = true
        }
    }

    func loadMore() async {
        guard capabilities.listSavedPosts, hasMore, let cursor = nextCursor, !loading else { return }
        loading = true
        pageError = nil
        defer { loading = false }
        do {
            let page = try await repository.savedPosts(cursor: cursor)
            // De-dupe by id like every sibling paginated store: when the
            // saved list shifts between pages, an overlapping cursor page
            // would otherwise render the same post twice.
            let existing = Set(posts.map(\.id))
            posts.append(contentsOf: page.posts.filter { !existing.contains($0.id) })
            state.upsert(contentsOf: page.posts)
            nextCursor = page.nextCursor
            // "More" without a cursor cannot be fetched; do not spin for it.
            hasMore = page.hasMore && page.nextCursor != nil
            pageError = nil
        } catch is CancellationError {
            // The footer left the screen; returning to it asks again.
        } catch let url as URLError where url.code == .cancelled {
        } catch {
            // Cursor and hasMore stay put so the retry asks for this page.
            pageError = "Couldn’t load more saved posts."
        }
    }

    /// Undo for an unsave: saves the post again and puts it back where it was. Returns false (and leaves
    /// the list alone) when the server refuses or saving isn't available.
    @discardableResult
    func restore(_ post: SocialPost, at index: Int, postActions: PostActionController) async -> Bool {
        guard postActions.capabilities.save else { return false }
        postActions.ingest(post)
        if !postActions.resolved(post).saved {
            await postActions.toggleSave(post)
        }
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
        guard let post = posts.first(where: { $0.id == postID }) else { return }
        postActions.ingest(post)
        posts.removeAll { $0.id == postID }
        // Reuse N4B save toggle path so engagement state stays canonical.
        if post.saved {
            await postActions.toggleSave(post)
            if postActions.lastError != nil {
                posts = previous
                self.error = postActions.lastError
            }
            return
        }
        do {
            try await repository.unsave(postID: postID)
        } catch {
            posts = previous
            self.error = "Couldn’t unsave that post."
        }
    }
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
