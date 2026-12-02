import XCTest
@testable import Modula

/// Regression test for the flaky profile-posts fetch (motion-polish step 2):
/// the first posts page used to be fetched inside `refresh()` as a silent
/// `try?` — a throw left `posts` at `.idle` with no items, no error and no
/// retry, so the shelf rendered "No posts yet" under a header count that
/// said 2. The fix logs the outcome (os_log-visible), surfaces `.failed`,
/// and retries via `loadPostsIfNeeded` (which the posts shelves now call).
final class ProfilePostsFetchRetryTests: XCTestCase {
    private final class PostsRouter: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var postsCalls = 0
        nonisolated(unsafe) static var failFirstPostsCall = true

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let url = request.url else { return }
            let (status, body): (Int, Data)
            if url.path.hasSuffix("/posts") {
                Self.postsCalls += 1
                if Self.failFirstPostsCall, Self.postsCalls == 1 {
                    (status, body) = (500, Data(#"{"ok":false,"error":{"code":"SERVER_ERROR"}}"#.utf8))
                } else {
                    (status, body) = (200, Data(#"{"ok":true,"data":{"items":[{"id":"post-1"},{"id":"post-2"}],"nextCursor":null,"hasMore":false}}"#.utf8))
                }
            } else {
                (status, body) = (200, Data(#"{"ok":true,"data":{"id":"person-1","handle":"n1marcus","displayName":"Marcus","postCount":2}}"#.utf8))
            }
            let response = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    @MainActor
    private func makeStore(failFirstPostsCall: Bool = true) async -> ProfileStore {
        PostsRouter.postsCalls = 0
        PostsRouter.failFirstPostsCall = failFirstPostsCall
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PostsRouter.self]
        let client = GreenfieldClient(
            baseURL: URL(string: "https://stub.modula.invalid"),
            transport: URLSession(configuration: configuration)
        )
        return ProfileStore(client: client)
    }

    @MainActor
    func testFailedFirstPostsPageSurfacesFailedThenRetries() async {
        let store = await makeStore()
        await store.loadIfNeeded(.handle("n1marcus"), handleHint: "n1marcus", accountHandle: nil, catalogue: [])
        let afterFirst = await store.session(for: .handle("n1marcus"), handleHint: "n1marcus")
        XCTAssertEqual(afterFirst.profile?.handle, "n1marcus")
        XCTAssertEqual(afterFirst.profile?.postCount, 2)
        XCTAssertTrue(afterFirst.posts.items.isEmpty)
        XCTAssertEqual(afterFirst.posts.loadState, .failed("Unable to load posts."))
        XCTAssertEqual(PostsRouter.postsCalls, 1)

        await store.loadPostsIfNeeded(.handle("n1marcus"), handle: "n1marcus")
        let afterRetry = await store.session(for: .handle("n1marcus"), handleHint: "n1marcus")
        XCTAssertEqual(afterRetry.posts.items.map(\.id), ["post-1", "post-2"])
        XCTAssertEqual(afterRetry.posts.loadState, .loaded)
        XCTAssertEqual(PostsRouter.postsCalls, 2)
    }

    @MainActor
    func testSuccessfulFirstPostsPageLoadsWithoutRetry() async {
        let store = await makeStore(failFirstPostsCall: false)
        await store.loadIfNeeded(.handle("n1marcus"), handleHint: "n1marcus", accountHandle: nil, catalogue: [])
        let afterFirst = await store.session(for: .handle("n1marcus"), handleHint: "n1marcus")
        XCTAssertEqual(afterFirst.posts.items.map(\.id), ["post-1", "post-2"])
        XCTAssertEqual(afterFirst.posts.loadState, .loaded)
        XCTAssertEqual(PostsRouter.postsCalls, 1)

        // The shelf retry is a no-op once the first page has landed.
        await store.loadPostsIfNeeded(.handle("n1marcus"), handle: "n1marcus")
        XCTAssertEqual(PostsRouter.postsCalls, 1)
    }
}
