import XCTest
@testable import Modula

// Canned payloads use the exact shapes the live API returns (verified
// against production GET /v1/feeds and GET /v1/feeds/:feedId/items).
final class FeedsPayloadDecoderTests: XCTestCase {
    private func myFeedsValue() -> JSONValue {
        .object([
            "items": .array([
                .object([
                    "id": .string("discover"), "title": .string("Discover"),
                    "description": .string("Trending topics, featured modules, people and media from across Modula."),
                    "kind": .string("curated"), "author": .string("Modula"),
                    "likeCount": .number(0), "liked": .bool(false),
                    "pinned": .bool(false), "installed": .bool(true)
                ]),
                .object([
                    "id": .string("following"), "title": .string("Following"),
                    "description": .string("Posts from accounts you follow, newest first."),
                    "kind": .string("following"), "author": .string("Modula"),
                    "likeCount": .number(0), "liked": .bool(false),
                    "pinned": .bool(false), "installed": .bool(true)
                ]),
                .object([
                    "id": .string("for-you"), "title": .string("For You"),
                    "description": .string("Public posts ranked by engagement and recency (ranking-v1)."),
                    "kind": .string("algorithmic"), "author": .string("Modula"),
                    "likeCount": .number(3), "liked": .bool(true),
                    "pinned": .bool(true), "installed": .bool(true)
                ]),
                .object([
                    "id": .string("video"), "title": .string("Video"),
                    "description": .string("Latest public Reels, newest first."),
                    "kind": .string("video"), "author": .string("Modula"),
                    "likeCount": .number(0), "liked": .bool(false),
                    "pinned": .bool(false), "installed": .bool(true)
                ]),
                .object([
                    "id": .string("modules"), "title": .string("Modules"),
                    "description": .string("Module updates and announcements, newest first."),
                    "kind": .string("topic"), "author": .string("Modula"),
                    "likeCount": .number(0), "liked": .bool(false),
                    "pinned": .bool(false), "installed": .bool(true)
                ])
            ])
        ])
    }

    func testDecodesMyFeedsListInServerOrder() {
        let feeds = FeedsPayloadDecoder.myFeeds(from: myFeedsValue())
        XCTAssertEqual(feeds.count, 5)
        XCTAssertEqual(feeds.map(\.id), ["discover", "following", "for-you", "video", "modules"])
        XCTAssertEqual(feeds[2].title, "For You")
        XCTAssertEqual(feeds[2].kind, .algorithmic)
        XCTAssertTrue(feeds[2].liked)
        XCTAssertTrue(feeds[2].pinned)
        XCTAssertEqual(feeds[2].likeCount, 3)
        XCTAssertEqual(feeds[2].likeCountLabel, "Liked by 3 users")
        // Built-ins carry no install count and are always installed.
        XCTAssertNil(feeds[0].installCount)
        XCTAssertTrue(feeds.allSatisfy(\.installed))
        XCTAssertEqual(feeds[0].author, "Modula")
    }

    func testFeedSymbolsComeFromIdThenKind() {
        let feeds = FeedsPayloadDecoder.myFeeds(from: myFeedsValue())
        XCTAssertEqual(feeds.first(where: { $0.id == "discover" })?.symbol, "safari")
        XCTAssertEqual(feeds.first(where: { $0.id == "following" })?.symbol, "person.2")
        XCTAssertEqual(feeds.first(where: { $0.id == "for-you" })?.symbol, "sparkles")
        XCTAssertEqual(feeds.first(where: { $0.id == "video" })?.symbol, "play.rectangle")
        XCTAssertEqual(feeds.first(where: { $0.id == "modules" })?.symbol, "shippingbox")
    }

    func testDecodesFeedPageWithPostAndTopicItems() {
        let value: JSONValue = .object([
            "items": .array([
                .object([
                    "kind": .string("post"), "id": .string("post-1"),
                    "rankScore": .number(124),
                    "rankedAt": .string("2026-07-16T11:46:00.000Z"),
                    "payload": .object([
                        "id": .string("post-1"),
                        "author": .object([
                            "id": .string("profile-andrei"), "handle": .string("andrei.modula"),
                            "displayName": .string("Andrei")
                        ]),
                        "createdAt": .string("2026-07-16T11:46:00.000Z"),
                        "text": .string("Hello Modula"),
                        "kind": .string("text"),
                        "likeCount": .number(4), "replyCount": .number(1)
                    ])
                ]),
                .object([
                    "kind": .string("trending-topic"), "id": .string("topic-profile-os"),
                    "rankedAt": .string("2026-12-02T20:50:16.180Z"),
                    "payload": .object([
                        "id": .string("topic-profile-os"), "label": .string("Profile OS"),
                        // Blank beats stale (2026-12-12): only a positive
                        // computed score is evidence anything is trending.
                        "postCount": .number(1840), "score": .number(18)
                    ])
                ])
            ]),
            "nextCursor": .string("cursor-2"),
            "hasMore": .bool(true),
            "feedId": .string("for-you"),
            "ranking": .string("ranking-v1")
        ])
        let page = FeedsPayloadDecoder.feedPage(from: value)
        XCTAssertEqual(page.items.count, 2)
        guard page.items.count == 2 else { return } // a drop must fail, not crash the suite
        XCTAssertEqual(page.nextCursor, "cursor-2")
        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(page.feedId, "for-you")
        XCTAssertEqual(page.ranking, "ranking-v1")
        guard case .post(let post) = page.items[0].payload else {
            return XCTFail("First item should decode as a post")
        }
        XCTAssertEqual(post.id, "post-1")
        XCTAssertEqual(post.text, "Hello Modula")
        XCTAssertEqual(post.author?.handle, "andrei.modula")
        XCTAssertEqual(page.items[0].rankScore, 124)
        guard case .topic(let topic) = page.items[1].payload else {
            return XCTFail("Second item should decode as a topic")
        }
        XCTAssertEqual(topic.label, "Profile OS")
        XCTAssertEqual(topic.postCount, 1840)
        XCTAssertNil(page.items[1].rankScore)
    }

    func testFeedItemDropsUnknownKindAndBadPayload() {
        let value: JSONValue = .object([
            "items": .array([
                .object([
                    "kind": .string("teleport"), "id": .string("x-1"),
                    "payload": .object(["id": .string("x-1")])
                ]),
                .object([
                    "kind": .string("post"), "id": .string("post-bad"),
                    "payload": .object(["text": .string("no id here")])
                ]),
                .object([
                    "kind": .string("post"), "id": .string("post-ok"),
                    "payload": .object(["id": .string("post-ok"), "text": .string("fine")])
                ])
            ]),
            "feedId": .string("following")
        ])
        let page = FeedsPayloadDecoder.feedPage(from: value)
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.items[0].id, "post-ok")
    }

    func testDecodesNewsItem() {
        let value: JSONValue = .object([
            "items": .array([
                .object([
                    "kind": .string("news"), "id": .string("news-bbc-1"),
                    "rankedAt": .string("2026-12-03T10:00:00.000Z"),
                    "payload": .object([
                        "title": .string("Example headline"),
                        "sourceName": .string("BBC News"),
                        "url": .string("https://www.bbc.co.uk/news/example"),
                        "imageUrl": .string("https://ichef.bbci.co.uk/news/example.jpg"),
                        "publishedAt": .string("2026-12-03T09:30:00.000Z"),
                        "summary": .string("One-line RSS description.")
                    ])
                ])
            ]),
            "feedId": .string("week-summary"),
            "ranking": .string("chrono")
        ])
        let page = FeedsPayloadDecoder.feedPage(from: value)
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.items[0].kind, .news)
        XCTAssertEqual(page.feedId, "week-summary")
        XCTAssertEqual(page.ranking, "chrono")
        guard case .news(let news) = page.items[0].payload else {
            return XCTFail("News item should decode as .news")
        }
        XCTAssertEqual(news.title, "Example headline")
        XCTAssertEqual(news.sourceName, "BBC News")
        XCTAssertEqual(news.url.absoluteString, "https://www.bbc.co.uk/news/example")
        XCTAssertEqual(news.imageURL?.absoluteString, "https://ichef.bbci.co.uk/news/example.jpg")
        XCTAssertNotNil(news.publishedAt)
        XCTAssertEqual(news.summary, "One-line RSS description.")
    }

    func testNewsItemWithoutOptionalFieldsStillDecodes() {
        let value: JSONValue = .object([
            "items": .array([
                .object([
                    "kind": .string("news"), "id": .string("news-bbc-2"),
                    "payload": .object([
                        "title": .string("Headline only"),
                        "sourceName": .string("BBC News"),
                        "url": .string("https://www.bbc.co.uk/news/other")
                    ])
                ])
            ]),
            "feedId": .string("week-summary")
        ])
        let page = FeedsPayloadDecoder.feedPage(from: value)
        XCTAssertEqual(page.items.count, 1)
        guard case .news(let news) = page.items[0].payload else {
            return XCTFail("News item should decode as .news")
        }
        XCTAssertNil(news.imageURL)
        XCTAssertNil(news.publishedAt)
        XCTAssertNil(news.summary)
    }

    func testNewsItemMissingTitleOrURLIsDropped() {
        let value: JSONValue = .object([
            "items": .array([
                .object([
                    "kind": .string("news"), "id": .string("news-no-url"),
                    "payload": .object(["title": .string("No URL here")])
                ]),
                .object([
                    "kind": .string("news"), "id": .string("news-no-title"),
                    "payload": .object(["url": .string("https://www.bbc.co.uk/news/x")])
                ]),
                .object([
                    "kind": .string("news"), "id": .string("news-bad-scheme"),
                    "payload": .object([
                        "title": .string("Bad scheme"),
                        "url": .string("ftp://example.com/file")
                    ])
                ]),
                .object([
                    "kind": .string("news"), "id": .string("news-ok"),
                    "payload": .object([
                        "title": .string("Keeps the good one"),
                        "sourceName": .string("BBC News"),
                        "url": .string("https://www.bbc.co.uk/news/ok")
                    ])
                ])
            ]),
            "feedId": .string("week-summary")
        ])
        let page = FeedsPayloadDecoder.feedPage(from: value)
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.items[0].id, "news-ok")
    }

    func testFeedItemKindParsesNewsAndKeepsUnknownFallback() {
        XCTAssertEqual(FeedItemKind(parsing: "news"), .news)
        XCTAssertEqual(FeedItemKind(parsing: "NEWS"), .news)
        XCTAssertEqual(FeedItemKind(parsing: "teleport"), .unknown)
        XCTAssertEqual(FeedItemKind(parsing: nil), .unknown)
    }

    func testLikeStateAndPinDecode() {
        let like: JSONValue = .object([
            "feedId": .string("for-you"), "liked": .bool(true), "likeCount": .number(4)
        ])
        let state = FeedsPayloadDecoder.likeState(from: like)
        XCTAssertEqual(state?.feedId, "for-you")
        XCTAssertEqual(state?.liked, true)
        XCTAssertEqual(state?.likeCount, 4)
        XCTAssertNil(FeedsPayloadDecoder.likeState(from: .object(["liked": .bool(true)])))

        let pin: JSONValue = .object([
            "feedId": .string("video"), "position": .number(0),
            "pinnedAt": .string("2026-12-02T20:00:00.000Z")
        ])
        let decoded = FeedsPayloadDecoder.pin(from: pin)
        XCTAssertEqual(decoded?.feedId, "video")
        XCTAssertEqual(decoded?.position, 0)
        XCTAssertNil(decoded?.moduleId)
        XCTAssertNotNil(decoded?.pinnedAt)
    }
}

@MainActor
final class FeedsStoreTests: XCTestCase {
    struct StubError: Error {}

    actor StubFeedsRepository: FeedsRepository {
        var feeds: [ModulaFeed] = []
        var myFeedsError: (any Error)?
        var firstPages: [String: FeedPage] = [:]
        var morePages: [String: FeedPage] = [:]
        var itemsError: (any Error)?
        var pinError: (any Error)?
        var likeError: (any Error)?
        var likeStates: [String: FeedLikeState] = [:]
        var pinnedIDs: [String] = []
        var unpinnedIDs: [String] = []
        var likedIDs: [String] = []
        var unlikedIDs: [String] = []
        var createdFeeds: [ModulaFeed] = []
        var updatedFeeds: [String: ModulaFeed] = [:]
        var deletedIDs: [String] = []
        var deleteError: (any Error)?
        var followStates: [String: FeedFollowState] = [:]
        var followedIDs: [String] = []
        var unfollowedIDs: [String] = []
        var followError: (any Error)?
        var featured: [ModulaFeed] = []
        var featuredError: (any Error)?
        var discover: [ModulaFeed] = []
        var discoverError: (any Error)?
        var resolvedProfiles: [String: ResolvedFeedProfile] = [:]

        func myFeeds() async throws -> [ModulaFeed] {
            if let error = myFeedsError { throw error }
            return feeds
        }

        func items(feedID: String, cursor: String?) async throws -> FeedPage {
            if let error = itemsError { throw error }
            if let cursor, !cursor.isEmpty {
                return morePages[feedID] ?? FeedPage(items: [], nextCursor: nil, hasMore: false, feedId: feedID, ranking: nil)
            }
            return firstPages[feedID] ?? FeedPage(items: [], nextCursor: nil, hasMore: false, feedId: feedID, ranking: nil)
        }

        func pin(feedID: String) async throws -> FeedPin {
            if let error = pinError { throw error }
            pinnedIDs.append(feedID)
            return FeedPin(feedId: feedID, moduleId: nil, position: 0, pinnedAt: nil)
        }

        func unpin(feedID: String) async throws -> Bool {
            if let error = pinError { throw error }
            unpinnedIDs.append(feedID)
            return true
        }

        func like(feedID: String) async throws -> FeedLikeState {
            if let error = likeError { throw error }
            likedIDs.append(feedID)
            return likeStates[feedID] ?? FeedLikeState(feedId: feedID, liked: true, likeCount: 1)
        }

        func unlike(feedID: String) async throws -> FeedLikeState {
            if let error = likeError { throw error }
            unlikedIDs.append(feedID)
            return likeStates[feedID] ?? FeedLikeState(feedId: feedID, liked: false, likeCount: 0)
        }

        func resolveModule(_ featured: DiscoverFeaturedModule) async throws -> CatalogueProduct? {
            nil
        }

        func createFeed(draft: FeedBuilderDraft) async throws -> ModulaFeed {
            let feed = ModulaFeed(id: "created-\(createdFeeds.count + 1)", title: draft.trimmedTitle, description: draft.trimmedDescription, icon: draft.icon, kind: .topic, author: "me", likeCount: 0, liked: false, installCount: nil, pinned: false, installed: true, followed: false, followerCount: 0, ownerAccountId: "me", ranking: draft.ranking.rawValue, definition: CustomFeedDefinition(rules: draft.rules, ranking: draft.ranking, filters: draft.filters))
            createdFeeds.append(feed)
            return feed
        }

        func updateFeed(feedID: String, draft: FeedBuilderDraft) async throws -> ModulaFeed {
            let feed = updatedFeeds[feedID] ?? ModulaFeed(id: feedID, title: draft.trimmedTitle, description: draft.trimmedDescription, icon: draft.icon, kind: .topic, author: "me", likeCount: 0, liked: false, installCount: nil, pinned: false, installed: true, followed: false, followerCount: 0, ownerAccountId: "me", ranking: draft.ranking.rawValue, definition: CustomFeedDefinition(rules: draft.rules, ranking: draft.ranking, filters: draft.filters))
            updatedFeeds[feedID] = feed
            return feed
        }

        func deleteFeed(feedID: String) async throws -> Bool {
            if let error = deleteError { throw error }
            deletedIDs.append(feedID)
            return true
        }

        func feedDetail(feedID: String) async throws -> ModulaFeed {
            if let feed = feeds.first(where: { $0.id == feedID }) { return feed }
            throw APIError.rejected(404, "NOT_FOUND")
        }

        func follow(feedID: String) async throws -> FeedFollowState {
            if let error = followError { throw error }
            followedIDs.append(feedID)
            return followStates[feedID] ?? FeedFollowState(feedId: feedID, followed: true, followerCount: 1)
        }

        func unfollow(feedID: String) async throws -> FeedFollowState {
            if let error = followError { throw error }
            unfollowedIDs.append(feedID)
            return followStates[feedID] ?? FeedFollowState(feedId: feedID, followed: false, followerCount: 0)
        }

        func featuredFeeds() async throws -> [ModulaFeed] {
            if let error = featuredError { throw error }
            return featured
        }

        func discoverFeeds(query: String?) async throws -> [ModulaFeed] {
            if let error = discoverError { throw error }
            return discover
        }

        func resolveProfile(handle: String) async throws -> ResolvedFeedProfile {
            if let resolved = resolvedProfiles[handle] { return resolved }
            throw APIError.rejected(404, "NOT_FOUND")
        }
    }

    private func sampleFeeds() -> [ModulaFeed] {
        [
            ModulaFeed(id: "discover", title: "Discover", description: "", icon: nil, kind: .curated, author: "Modula", likeCount: 0, liked: false, installCount: nil, pinned: false, installed: true),
            ModulaFeed(id: "for-you", title: "For You", description: "", icon: nil, kind: .algorithmic, author: "Modula", likeCount: 2, liked: false, installCount: nil, pinned: false, installed: true),
            ModulaFeed(id: "video", title: "Video", description: "", icon: nil, kind: .video, author: "Modula", likeCount: 0, liked: false, installCount: nil, pinned: false, installed: true)
        ]
    }

    private func postItem(id: String) -> FeedItem {
        let post = SocialPost(
            id: id, author: nil, createdAt: Date(), editedAt: nil, feed: nil, text: "post " + id,
            kind: .text, visibility: .public, audience: "public", media: [], link: nil, module: nil,
            glowColour: nil, engagement: PostEngagement(liked: false, saved: false, reposted: false, viewerReaction: nil, likeCount: 0, replyCount: 0, repostCount: 0, quoteCount: 0, reactionCount: 0)
        )
        return FeedItem(kind: .post, id: id, rankScore: nil, rankedAt: Date(), payload: .post(post))
    }

    func testLoadMyFeedsSuccess() async {
        let repo = StubFeedsRepository()
        await repo.setFeeds(sampleFeeds())
        let store = FeedsStore(repository: repo)
        await store.refreshMyFeeds()
        XCTAssertEqual(store.myFeedsState, .loaded)
        XCTAssertEqual(store.myFeeds.map(\.id), ["discover", "for-you", "video"])
    }

    func testLoadMyFeedsFailureKeepsErrorState() async {
        let repo = StubFeedsRepository()
        await repo.setMyFeedsError(StubError())
        let store = FeedsStore(repository: repo)
        await store.refreshMyFeeds()
        XCTAssertTrue(store.myFeeds.isEmpty)
        if case .failed = store.myFeedsState { } else {
            XCTFail("Expected failed state, got \(store.myFeedsState)")
        }
        XCTAssertNotNil(store.myFeedsError)
    }

    func testTogglePinMovesFeedIntoPinnedBlock() async {
        let repo = StubFeedsRepository()
        await repo.setFeeds(sampleFeeds())
        let store = FeedsStore(repository: repo)
        await store.refreshMyFeeds()
        let video = store.feed(id: "video")!
        await store.togglePin(video)
        XCTAssertTrue(store.feed(id: "video")!.pinned)
        XCTAssertEqual(store.myFeeds.map(\.id), ["video", "discover", "for-you"])
        let pinned = await repo.pinnedIDs
        XCTAssertEqual(pinned, ["video"])
    }

    func testTogglePinRevertsOnFailure() async {
        let repo = StubFeedsRepository()
        await repo.setFeeds(sampleFeeds())
        await repo.setPinError(StubError())
        let store = FeedsStore(repository: repo)
        await store.refreshMyFeeds()
        let video = store.feed(id: "video")!
        await store.togglePin(video)
        XCTAssertFalse(store.feed(id: "video")!.pinned)
        XCTAssertNotNil(store.actionError)
    }

    /// The user-unpinned set lives in UserDefaults; the store reads it at
    /// init, so each test starts from a known-empty set and restores the
    /// previous value afterwards.
    private func withCleanUnpinnedSet(_ body: () async throws -> Void) async rethrows {
        let key = "modula.native.feeds.userUnpinned.v1"
        let saved = UserDefaults.standard.stringArray(forKey: key)
        UserDefaults.standard.set([], forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        try await body()
    }

    func testToggleSegmentMembershipUnpinsLaunchFeedInOneTap() async {
        // B1: Video is a launch segment while unpinned server-side, so one
        // tap must drop it from the segments — with no server call, because
        // there is nothing to unpin.
        await withCleanUnpinnedSet {
            let repo = StubFeedsRepository()
            await repo.setFeeds(sampleFeeds())
            let store = FeedsStore(repository: repo)
            await store.refreshMyFeeds()
            let video = store.feed(id: "video")!
            XCTAssertTrue(store.isSegmentMember(video))
            await store.toggleSegmentMembership(video)
            XCTAssertFalse(store.isSegmentMember(store.feed(id: "video")!))
            XCTAssertTrue(store.userUnpinnedFeedIDs.contains("video"))
            XCTAssertFalse(store.feed(id: "video")!.pinned)
            let pinnedIDs = await repo.pinnedIDs
            let unpinnedIDs = await repo.unpinnedIDs
            XCTAssertTrue(pinnedIDs.isEmpty)
            XCTAssertTrue(unpinnedIDs.isEmpty)
            XCTAssertNil(store.actionError)
        }
    }

    func testToggleSegmentMembershipPinsUnpinnedFeed() async {
        // Discover is not a segment and not pinned server-side: one tap
        // pins it server-side and makes it a member.
        await withCleanUnpinnedSet {
            let repo = StubFeedsRepository()
            await repo.setFeeds(sampleFeeds())
            let store = FeedsStore(repository: repo)
            await store.refreshMyFeeds()
            let discover = store.feed(id: "discover")!
            XCTAssertFalse(store.isSegmentMember(discover))
            await store.toggleSegmentMembership(discover)
            XCTAssertTrue(store.feed(id: "discover")!.pinned)
            XCTAssertTrue(store.isSegmentMember(store.feed(id: "discover")!))
            let pinnedIDs = await repo.pinnedIDs
            XCTAssertEqual(pinnedIDs, ["discover"])
            XCTAssertNil(store.actionError)
        }
    }

    func testToggleSegmentMembershipUnpinsServerPinnedFeed() async {
        // A server-pinned feed leaves the segments in one tap: the local
        // record flips and the server unpin follows.
        await withCleanUnpinnedSet {
            let repo = StubFeedsRepository()
            var feeds = sampleFeeds()
            feeds[0] = ModulaFeed(id: "discover", title: "Discover", description: "", icon: nil, kind: .curated, author: "Modula", likeCount: 0, liked: false, installCount: nil, pinned: true, installed: true)
            await repo.setFeeds(feeds)
            let store = FeedsStore(repository: repo)
            await store.refreshMyFeeds()
            let discover = store.feed(id: "discover")!
            XCTAssertTrue(store.isSegmentMember(discover))
            await store.toggleSegmentMembership(discover)
            XCTAssertFalse(store.feed(id: "discover")!.pinned)
            XCTAssertFalse(store.isSegmentMember(store.feed(id: "discover")!))
            XCTAssertTrue(store.userUnpinnedFeedIDs.contains("discover"))
            let unpinnedIDs = await repo.unpinnedIDs
            XCTAssertEqual(unpinnedIDs, ["discover"])
            XCTAssertNil(store.actionError)
        }
    }

    func testToggleSegmentMembershipRevertsOnFailure() async {
        await withCleanUnpinnedSet {
            let repo = StubFeedsRepository()
            await repo.setFeeds(sampleFeeds())
            await repo.setPinError(StubError())
            let store = FeedsStore(repository: repo)
            await store.refreshMyFeeds()
            let discover = store.feed(id: "discover")!
            await store.toggleSegmentMembership(discover)
            XCTAssertFalse(store.feed(id: "discover")!.pinned)
            XCTAssertFalse(store.isSegmentMember(store.feed(id: "discover")!))
            XCTAssertFalse(store.userUnpinnedFeedIDs.contains("discover"))
            XCTAssertNotNil(store.actionError)
        }
    }

    func testToggleLikeAppliesServerState() async {
        let repo = StubFeedsRepository()
        await repo.setFeeds(sampleFeeds())
        await repo.setLikeState("for-you", FeedLikeState(feedId: "for-you", liked: true, likeCount: 7))
        let store = FeedsStore(repository: repo)
        await store.refreshMyFeeds()
        let feed = store.feed(id: "for-you")!
        await store.toggleLike(feed)
        XCTAssertTrue(store.feed(id: "for-you")!.liked)
        XCTAssertEqual(store.feed(id: "for-you")!.likeCount, 7)
        let liked = await repo.likedIDs
        XCTAssertEqual(liked, ["for-you"])
    }

    func testToggleLikeRevertsOnFailure() async {
        let repo = StubFeedsRepository()
        await repo.setFeeds(sampleFeeds())
        await repo.setLikeError(StubError())
        let store = FeedsStore(repository: repo)
        await store.refreshMyFeeds()
        let feed = store.feed(id: "for-you")!
        await store.toggleLike(feed)
        XCTAssertFalse(store.feed(id: "for-you")!.liked)
        XCTAssertEqual(store.feed(id: "for-you")!.likeCount, 2)
        XCTAssertNotNil(store.actionError)
    }

    func testLoadMoreAppendsWithoutDuplicates() async {
        let repo = StubFeedsRepository()
        let first = FeedPage(items: [postItem(id: "p1"), postItem(id: "p2")], nextCursor: "c2", hasMore: true, feedId: "following", ranking: "chrono")
        let more = FeedPage(items: [postItem(id: "p2"), postItem(id: "p3")], nextCursor: nil, hasMore: false, feedId: "following", ranking: "chrono")
        await repo.setFirstPage("following", first)
        await repo.setMorePage("following", more)
        let store = FeedsStore(repository: repo)
        await store.refreshFeed("following")
        XCTAssertEqual(store.detailState(for: "following").items.map(\.id), ["p1", "p2"])
        await store.loadMoreFeed("following")
        XCTAssertEqual(store.detailState(for: "following").items.map(\.id), ["p1", "p2", "p3"])
        XCTAssertNil(store.detailState(for: "following").nextCursor)
    }

    func testResetClearsState() async {
        let repo = StubFeedsRepository()
        await repo.setFeeds(sampleFeeds())
        let store = FeedsStore(repository: repo)
        await store.refreshMyFeeds()
        await store.refreshFeed("following")
        store.resetForAccountChange()
        XCTAssertTrue(store.myFeeds.isEmpty)
        XCTAssertEqual(store.myFeedsState, .idle)
        XCTAssertTrue(store.details.isEmpty)
    }

    private func builderDraft() -> FeedBuilderDraft {
        var draft = FeedBuilderDraft()
        draft.title = "Game Dev"
        draft.rules = [.hashtags(["gamedec"])]
        return draft
    }

    func testCreateFeedAppendsAndReturnsCreated() async {
        let repo = StubFeedsRepository()
        await repo.setFeeds(sampleFeeds())
        let store = FeedsStore(repository: repo)
        await store.refreshMyFeeds()
        let created = await store.createFeed(draft: builderDraft())
        XCTAssertNotNil(created)
        XCTAssertEqual(created?.title, "Game Dev")
        XCTAssertTrue(store.myFeeds.contains(where: { $0.id == created?.id }))
        let createdCount = await repo.createdFeeds.count
        XCTAssertEqual(createdCount, 1)
    }

    func testToggleFollowAppliesServerState() async {
        let repo = StubFeedsRepository()
        let custom = ModulaFeed(id: "custom-1", title: "Game Dev", description: "", icon: nil, kind: .topic, author: "andrei", likeCount: 0, liked: false, installCount: nil, pinned: false, installed: true, followed: false, followerCount: 2, ownerAccountId: "other", ranking: "chrono", definition: nil)
        await repo.setFeeds([custom])
        let store = FeedsStore(repository: repo)
        await store.refreshMyFeeds()
        await store.toggleFollow(store.feed(id: "custom-1")!)
        XCTAssertTrue(store.feed(id: "custom-1")!.followed)
        XCTAssertEqual(store.feed(id: "custom-1")!.followerCount, 1)
        let followedIDs = await repo.followedIDs
        XCTAssertEqual(followedIDs, ["custom-1"])
    }

    func testToggleFollowRevertsOnFailure() async {
        let repo = StubFeedsRepository()
        let custom = ModulaFeed(id: "custom-1", title: "Game Dev", description: "", icon: nil, kind: .topic, author: "andrei", likeCount: 0, liked: false, installCount: nil, pinned: false, installed: true, followed: false, followerCount: 2, ownerAccountId: "other", ranking: "chrono", definition: nil)
        await repo.setFeeds([custom])
        await repo.setFollowError(StubError())
        let store = FeedsStore(repository: repo)
        await store.refreshMyFeeds()
        await store.toggleFollow(store.feed(id: "custom-1")!)
        XCTAssertFalse(store.feed(id: "custom-1")!.followed)
        XCTAssertEqual(store.feed(id: "custom-1")!.followerCount, 2)
        XCTAssertNotNil(store.actionError)
    }

    func testDeleteFeedRemovesRowAndTimeline() async {
        let repo = StubFeedsRepository()
        await repo.setFeeds(sampleFeeds())
        let store = FeedsStore(repository: repo)
        await store.refreshMyFeeds()
        await store.refreshFeed("video")
        let deleted = await store.deleteFeed(store.feed(id: "video")!)
        XCTAssertTrue(deleted)
        XCTAssertNil(store.feed(id: "video"))
        XCTAssertNil(store.details["video"])
        let deletedIDs = await repo.deletedIDs
        XCTAssertEqual(deletedIDs, ["video"])
    }

    func testFeatured404MarksSectionUnavailableNotFailed() async {
        let repo = StubFeedsRepository()
        await repo.setFeaturedError(APIError.rejected(404, "NOT_FOUND"))
        let store = FeedsStore(repository: repo)
        await store.loadFeaturedIfNeeded()
        XCTAssertTrue(store.featuredUnavailable)
        XCTAssertTrue(store.featuredFeeds.isEmpty)
        if case .failed = store.featuredState {
            XCTFail("A missing phase-2 endpoint is unavailable, not failed")
        }
        XCTAssertNil(store.actionError)
    }

    func testDiscover404MarksSectionUnavailableNotFailed() async {
        let repo = StubFeedsRepository()
        await repo.setDiscoverError(APIError.rejected(404, "ROUTE_NOT_FOUND"))
        let store = FeedsStore(repository: repo)
        await store.loadDiscoverIfNeeded()
        XCTAssertTrue(store.discoverUnavailable)
        XCTAssertTrue(store.discoverFeeds.isEmpty)
    }
}

final class FeedBuilderDraftTests: XCTestCase {
    func testEmptyDraftNeedsNameAndRule() {
        let draft = FeedBuilderDraft()
        XCTAssertFalse(draft.isValid)
        XCTAssertTrue(draft.validationErrors.contains("Give your feed a name."))
        XCTAssertTrue(draft.validationErrors.contains(where: { $0.contains("at least one rule") }))
    }

    func testValidDraftBuildsExactServerBody() {
        var draft = FeedBuilderDraft()
        draft.title = "  Game Dev  "
        draft.description = "Games, mods and devlogs."
        draft.rules = [.hashtags(["GameDev", "gamedec"]), .following, .keywords(["launch"])]
        draft.ranking = .rankingV1
        draft.filters.mediaOnly = true
        XCTAssertTrue(draft.isValid)
        let body = draft.requestBody
        XCTAssertEqual(body["title"]?.string, "Game Dev")
        XCTAssertEqual(body["description"]?.string, "Games, mods and devlogs.")
        let definition = body["definition"]
        XCTAssertEqual(definition?["ranking"]?.string, "ranking-v1")
        XCTAssertEqual(definition?["rules"]?.array?.count, 3)
        XCTAssertEqual(definition?["filters"]?["mediaOnly"]?.bool, true)
        // Only the four fields the server accepts are ever sent: ranking
        // lives inside the definition, never at the top level.
        XCTAssertNil(body["ranking"])
        XCTAssertNil(body["icon"])
    }

    func testDefinitionRoundTripsThroughDecode() {
        var draft = FeedBuilderDraft()
        draft.title = "Game Dev"
        draft.rules = [.hashtags(["gamedec"]), .keywords(["launch"]), .following]
        draft.ranking = .chrono
        let body = draft.requestBody
        let decoded = CustomFeedDefinition.decode(from: body["definition"])
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.rules.count, 3)
        XCTAssertEqual(decoded?.ranking, .chrono)
        XCTAssertEqual(decoded?.jsonValue, body["definition"])
    }

    func testTagValidationMirrorsServer() {
        XCTAssertTrue(FeedBuilderDraft.isValidTag("gamedec"))
        XCTAssertTrue(FeedBuilderDraft.isValidTag("#GameDev"))
        XCTAssertTrue(FeedBuilderDraft.isValidTag("game-dev_2"))
        XCTAssertFalse(FeedBuilderDraft.isValidTag(""))
        XCTAssertFalse(FeedBuilderDraft.isValidTag("game dev"))
        XCTAssertFalse(FeedBuilderDraft.isValidTag("game.dev"))
        XCTAssertEqual(FeedBuilderDraft.normalizeTag("#GameDev"), "gamedev")
    }

    func testFollowStateDecodes() {
        let value: JSONValue = .object([
            "feedId": .string("custom-1"), "followed": .bool(true), "followerCount": .number(7)
        ])
        let state = FeedsPayloadDecoder.followState(from: value)
        XCTAssertEqual(state?.feedId, "custom-1")
        XCTAssertEqual(state?.followed, true)
        XCTAssertEqual(state?.followerCount, 7)
        XCTAssertNil(FeedsPayloadDecoder.followState(from: .object(["followed": .bool(true)])))
    }

    func testCustomFeedDecodesOwnerAndFollowState() {
        let value: JSONValue = .object([
            "id": .string("custom-1"), "title": .string("Game Dev"), "description": .string(""),
            "kind": .string("topic"), "author": .string("andrei"),
            "likeCount": .number(0), "liked": .bool(false),
            "pinned": .bool(true), "installed": .bool(true),
            "followed": .bool(true), "followerCount": .number(4),
            "ownerAccountId": .string("acct-1"), "ranking": .string("chrono"),
            "definition": .object([
                "rules": .array([.object(["type": .string("hashtags"), "tags": .array([.string("gamedec")])])]),
                "ranking": .string("chrono")
            ])
        ])
        let feed = FeedsPayloadDecoder.feed(value)
        XCTAssertNotNil(feed)
        XCTAssertTrue(feed!.isCustom)
        XCTAssertTrue(feed!.followed)
        XCTAssertEqual(feed!.followerCount, 4)
        XCTAssertEqual(feed!.ownerAccountId, "acct-1")
        XCTAssertEqual(feed!.definition?.rules.count, 1)
        XCTAssertEqual(ModulaShareLink.feed("custom-1").absoluteString, "https://modula.digital/feeds/custom-1")
    }
}

private extension FeedsStoreTests.StubFeedsRepository {
    func setFeeds(_ feeds: [ModulaFeed]) { self.feeds = feeds }
    func setMyFeedsError(_ error: any Error) { self.myFeedsError = error }
    func setPinError(_ error: any Error) { self.pinError = error }
    func setLikeError(_ error: any Error) { self.likeError = error }
    func setLikeState(_ feedID: String, _ state: FeedLikeState) { self.likeStates[feedID] = state }
    func setFirstPage(_ feedID: String, _ page: FeedPage) { self.firstPages[feedID] = page }
    func setMorePage(_ feedID: String, _ page: FeedPage) { self.morePages[feedID] = page }
    func setFollowError(_ error: any Error) { self.followError = error }
    func setFeaturedError(_ error: any Error) { self.featuredError = error }
    func setDiscoverError(_ error: any Error) { self.discoverError = error }
}

final class FeedSymbolValidationTests: XCTestCase {
    private func feed(icon: String?, kind: FeedKind = .topic) -> ModulaFeed {
        ModulaFeed(id: "community-814", title: "Community", description: "", icon: icon,
                   kind: kind, author: "Someone", likeCount: 0, liked: false,
                   installCount: nil, pinned: false, installed: true)
    }

    func testUndrawableServerIconFallsBackToTheKindSymbol() {
        XCTAssertEqual(feed(icon: "photo").symbol, "photo", "a drawable community icon is kept")
        XCTAssertEqual(feed(icon: "modula.no.such.symbol.814").symbol, "tag")
        XCTAssertEqual(feed(icon: "modula.no.such.symbol.814", kind: .unknown).symbol, "rectangle.stack")
        XCTAssertEqual(feed(icon: nil).symbol, "tag")
        XCTAssertEqual(feed(icon: "  ").symbol, "tag")
    }
}

/// X find 756: the shared flow layout's pure packing.
final class ModulaFlowLayoutPackingTests: XCTestCase {
    func testEmptyInputHasNoHeight() {
        let packed = ModulaFlowLayout.packing(sizes: [], width: 200, spacing: 6)
        XCTAssertTrue(packed.origins.isEmpty)
        XCTAssertEqual(packed.height, 0)
    }

    func testShortChipsShareARowAndWrapWithSpacing() {
        let sizes = [CGSize(width: 60, height: 20), CGSize(width: 60, height: 24),
                     CGSize(width: 60, height: 20)]
        let packed = ModulaFlowLayout.packing(sizes: sizes, width: 140, spacing: 6)
        XCTAssertEqual(packed.origins, [CGPoint(x: 0, y: 0), CGPoint(x: 66, y: 0),
                                        CGPoint(x: 0, y: 30)])
        XCTAssertEqual(packed.height, 50)
    }

    func testOverWideChipIsClampedToTheRowInsteadOfOverflowing() {
        let packed = ModulaFlowLayout.packing(
            sizes: [CGSize(width: 900, height: 20), CGSize(width: 40, height: 20)],
            width: 200, spacing: 6)
        XCTAssertEqual(packed.origins, [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 26)])
        XCTAssertEqual(packed.height, 46)
    }

    func testExactFitDoesNotWrapEarly() {
        let packed = ModulaFlowLayout.packing(
            sizes: [CGSize(width: 97, height: 10), CGSize(width: 97, height: 10)],
            width: 200, spacing: 6)
        XCTAssertEqual(packed.origins, [CGPoint(x: 0, y: 0), CGPoint(x: 103, y: 0)])
    }
}
