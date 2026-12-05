import XCTest
@testable import Modula

final class DiscoverPayloadDecoderTests: XCTestCase {
    func testDecodesDiscoverDashboardWithoutFabricatingVelocity() {
        let payload: JSONValue = .object([
            "suggestedProfiles": .array([
                .object([
                    "id": .string("profile-andrei"),
                    "handle": .string("andrei.modula"),
                    "displayName": .string("Andrei"),
                    "bio": .string("Building Modula"),
                    "postCount": .number(5),
                    "followerCount": .number(5),
                    "isFollowing": .bool(false),
                    "followsViewer": .bool(false),
                    "identityClaims": .array([])
                ]),
                .object([
                    "id": .string("profile-empty"),
                    "handle": .string("p7fixture"),
                    "displayName": .string("Empty"),
                    "bio": .string(""),
                    "postCount": .number(0),
                    "isFollowing": .bool(false)
                ])
            ]),
            "trendingTopics": .array([
                .object(["id": .string("topic-profile-os"), "label": .string("Profile OS"), "postCount": .number(1840)])
            ]),
            "featuredModules": .array([
                .object(["id": .string("module-vault-notes"), "name": .string("Vault Notes"), "status": .string("Preview")])
            ]),
            "media": .array([
                .object(["id": .string("m1"), "kind": .string("image"), "title": .string("Study"), "colour": .string("#369CAA")])
            ])
        ])
        let dash = DiscoverPayloadDecoder.dashboard(from: payload)
        XCTAssertEqual(dash.people.count, 2)
        XCTAssertEqual(dash.people[0].routeID, "andrei.modula")
        XCTAssertFalse(dash.people[0].isVerified)
        XCTAssertGreaterThan(dash.people[0].usefulness, dash.people[1].usefulness)
        XCTAssertEqual(dash.topics[0].label, "Profile OS")
        XCTAssertEqual(dash.topics[0].postCount, 1840)
        XCTAssertEqual(dash.topics[0].postCountLabel, "1.8K posts")
        XCTAssertNil(dash.topics[0].summary)
        XCTAssertEqual(dash.featuredModules[0].id, "module-vault-notes")
        XCTAssertEqual(dash.media.count, 1)
    }

    func testSearchHitsDecodeEntityTypes() {
        let payload: JSONValue = .object([
            "results": .array([
                .object([
                    "entityType": .string("profile"),
                    "entityId": .string("profile-1"),
                    "title": .string("Modula"),
                    "excerpt": .string("modula_org"),
                    "score": .number(18),
                    "metadata": .object(["handle": .string("modula_org"), "kind": .string("person")])
                ]),
                .object([
                    "entityType": .string("post"),
                    "entityId": .string("post-1"),
                    "title": .string("Hello"),
                    "excerpt": .string("Hello world"),
                    "metadata": .object(["kind": .string("text"), "handle": .string("andrei.modula"), "authorDisplayName": .string("Andrei")])
                ]),
                .object([
                    "entityType": .string("module"),
                    "entityId": .string("digital.modula.vault-notes"),
                    "title": .string("Vault Notes"),
                    "excerpt": .string("Notes")
                ])
            ]),
            "nextCursor": .string("cursor-2")
        ])
        let page = DiscoverPayloadDecoder.searchPage(from: payload)
        XCTAssertEqual(page.results.count, 3)
        XCTAssertEqual(page.nextCursor, "cursor-2")
        XCTAssertEqual(page.results[0].destination, .profile("modula_org", .overview))
        XCTAssertEqual(page.results[1].destination, .post("post-1", .root))
        XCTAssertEqual(page.results[2].destination, .productHub(.module("digital.modula.vault-notes", .overview)))
    }

    func testTopicSearchHitsComeFromDiscoverTopicsNotSearchIndex() {
        let topics = [
            DiscoverTopic(id: "topic-profile-os", label: "Profile OS", postCount: 1840, summary: nil),
            DiscoverTopic(id: "topic-module-sdk", label: "Module SDK", postCount: 820, summary: nil)
        ]
        let hits = topics.filter { $0.label.localizedCaseInsensitiveContains("profile") }.map(SearchHit.from(topic:))
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].entityType, "topic")
        XCTAssertEqual(hits[0].excerpt, "1.8K posts")
        XCTAssertNil(hits[0].destination)
    }

    func testFeaturedModulePrefersCanonicalModuleIdWhenPresent() {
        let payload: JSONValue = .object([
            "id": .string("module-vault-notes"),
            "name": .string("Vault Notes"),
            "moduleId": .string("digital.modula.vault-notes"),
            "status": .string("Preview")
        ])
        let featured = DiscoverPayloadDecoder.featuredModule(payload)
        XCTAssertEqual(featured?.id, "module-vault-notes")
        XCTAssertEqual(featured?.catalogueID, "digital.modula.vault-notes")
        let product = CatalogueProduct(
            moduleId: "digital.modula.vault-notes",
            productKind: "module",
            name: "Vault Notes",
            description: "Notes",
            publisherId: "digital.modula",
            publisherName: "Modula",
            latestVersion: "1.7.0",
            status: "published",
            installable: true,
            platforms: ["ios"],
            betaClassification: nil,
            installability: nil
        )
        XCTAssertEqual(GreenfieldDiscoverRepository.resolve(featured!, in: [product])?.moduleId, "digital.modula.vault-notes")
    }

    func testProfilePostsPage() {
        let payload: JSONValue = .object([
            "items": .array([
                .object([
                    "id": .string("post-local-1"),
                    "text": .string("Phase 1 goal"),
                    "kind": .string("text"),
                    "likeCount": .number(0),
                    "replyCount": .number(0),
                    "createdAt": .string("2026-07-16T11:52:00.000Z"),
                    "author": .object([
                        "id": .string("profile-andrei"),
                        "handle": .string("andrei.modula"),
                        "displayName": .string("Andrei")
                    ])
                ])
            ]),
            "nextCursor": .string("2026-07-16T11:52:00.000Z|post-local-1"),
            "hasMore": .bool(true)
        ])
        let page = DiscoverPayloadDecoder.postsPage(from: payload)
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.items[0].kind, .text)
        XCTAssertEqual(page.nextCursor, "2026-07-16T11:52:00.000Z|post-local-1")
    }

    func testFeaturedModuleResolvesAgainstCatalogueName() {
        let featured = DiscoverFeaturedModule(id: "module-vault-notes", name: "Vault Notes", status: "Preview", catalogueID: nil)
        let product = CatalogueProduct(
            moduleId: "digital.modula.vault-notes",
            productKind: "module",
            name: "Vault Notes",
            description: "Notes",
            publisherId: "digital.modula",
            publisherName: "Modula",
            latestVersion: "1.7.0",
            status: "published",
            installable: true,
            platforms: ["ios"],
            betaClassification: nil,
            installability: nil
        )
        XCTAssertEqual(GreenfieldDiscoverRepository.resolve(featured, in: [product])?.moduleId, "digital.modula.vault-notes")
    }

    func testPeopleFiltersDoNotInventVerified() {
        var filters = PeopleFilters()
        XCTAssertFalse(filters.isActive)
        filters.followingOnly = true
        XCTAssertTrue(filters.isActive)
        let following = DiscoverPerson(
            id: "1", handle: "a", displayName: "A", kind: nil, bio: nil, avatarURL: nil,
            followerCount: 0, followingCount: 0, postCount: 0, isFollowing: true, followsViewer: false,
            isVerified: false, joinedAt: nil
        )
        XCTAssertEqual(following.followState, .following)
    }
}

@MainActor
final class DiscoverRoutingAndChromeTests: XCTestCase {
    func testDiscoverDefaultsToTrendingAndRoundTrips() {
        XCTAssertEqual(RouteParser.parse("/discover"), .discover(.trending))
        XCTAssertEqual(RouteSerializer.serialize(.discover(.trending)), "/discover/trending")
        for scope in DiscoverRoute.allCases {
            let route = AppRoute.discover(scope)
            XCTAssertEqual(RouteParser.parse(RouteSerializer.serialize(route)), route)
        }
        XCTAssertEqual(RouteParser.parse("/search/topics?q=ios"), .search(.section(.topics, "ios")))
        XCTAssertNil(RouteParser.parse("/discover/search"))
    }

    func testDiscoverHasScopePickerNotRailAndSearchHidesAccessory() {
        let discover = ShellChromePolicy.policy(for: .discover(.people))
        XCTAssertTrue(discover.bottomBarVisible)
        XCTAssertFalse(discover.contextRailVisible)
        // Discover owns its chip row; the Home feed-mode accessory no longer floats over it.
        XCTAssertFalse(discover.shellAccessoryVisible)
        XCTAssertFalse(discover.showsBack)
        let search = ShellChromePolicy.policy(for: .search(.root(nil)))
        XCTAssertTrue(search.bottomBarVisible)
        XCTAssertFalse(search.shellAccessoryVisible)
        XCTAssertTrue(search.showsBack)
        // A module page is a focused detail page with its own floating action bar: no tab bar.
        let module = ShellChromePolicy.policy(for: .productHub(.module("digital.modula.vault-notes", .overview)))
        XCTAssertFalse(module.bottomBarVisible)
        XCTAssertFalse(module.shellAccessoryVisible)
        XCTAssertTrue(module.showsBack)
    }

    func testDiscoverAccessoryIsToolsNotScopes() {
        let config = ShellAccessoryConfiguration.configuration(for: .discover(.trending), activity: nil, signedIn: false)
        XCTAssertEqual(config.title, "Tools")
        XCTAssertEqual(config.actions.map(\.id), ["customise", "refresh"])
        XCTAssertFalse(config.actions.contains(where: { ["Trending", "People", "Topics", "Posts", "Modules"].contains($0.title) }))
        XCTAssertFalse(config.showsSearch)
        XCTAssertTrue(config.showsMore)
    }

    func testSearchHandoffPreservesDiscoverRoot() {
        let coordinator = NavigationCoordinator()
        coordinator.select(.discover)
        coordinator.replaceContext(with: .discover(.people))
        coordinator.open(.search(.root(nil)))
        XCTAssertEqual(coordinator.root(for: .discover), .discover(.people))
        XCTAssertEqual(coordinator.currentRoute, .search(.root(nil)))
        coordinator.replaceTop(with: .search(.section(.posts, "modula")))
        XCTAssertEqual(coordinator.currentRoute, .search(.section(.posts, "modula")))
        coordinator.close()
        XCTAssertEqual(coordinator.currentRoute, .discover(.people))
    }

    func testDiscoverPushesProfilePostAndModuleWithoutStealingTabs() {
        let coordinator = NavigationCoordinator()
        coordinator.select(.discover)
        coordinator.replaceContext(with: .discover(.modules))
        coordinator.push(.profile("andrei.modula", .overview))
        XCTAssertEqual(coordinator.selectedTab, .discover)
        XCTAssertEqual(coordinator.currentRoute, .profile("andrei.modula", .overview))
        coordinator.close()
        coordinator.push(.post("post-local-1", .root))
        XCTAssertEqual(coordinator.selectedTab, .discover)
        coordinator.close()
        coordinator.push(.productHub(.module("digital.modula.vault-notes", .overview)))
        XCTAssertEqual(coordinator.selectedTab, .discover)
        XCTAssertEqual(coordinator.currentRoute, .productHub(.module("digital.modula.vault-notes", .overview)))
        coordinator.close()
        XCTAssertEqual(coordinator.currentRoute, .discover(.modules))
    }

    func testSignedOutFollowRequestsAuthReturn() {
        let coordinator = NavigationCoordinator()
        coordinator.spatialEnabledOverride = false
        coordinator.select(.discover)
        coordinator.requestAuthentication(returningTo: .profile("andrei.modula", .overview))
        XCTAssertEqual(coordinator.currentRoute, .auth(.login))
        coordinator.completeAuthenticationReturn()
        XCTAssertEqual(coordinator.currentRoute, .profile("andrei.modula", .overview))
    }
}

@MainActor
final class DiscoverGreenfieldContractTests: XCTestCase {
    func testPublicDiscoverReturnsDashboard() async throws {
        let client = GreenfieldClient(baseURL: URL(string: "https://api.modula.digital"))
        let value = try await client.publicJSON("GET", path: "/v1/discover")
        let dash = DiscoverPayloadDecoder.dashboard(from: value)
        XCTAssertFalse(dash.people.isEmpty)
        XCTAssertFalse(dash.topics.isEmpty)
        XCTAssertNotNil(dash.topics.first?.postCount)
    }

    func testSearchRequiresQueryAndFiltersProfiles() async throws {
        let client = GreenfieldClient(baseURL: URL(string: "https://api.modula.digital"))
        do {
            _ = try await client.publicJSON("GET", path: "/v1/search")
            XCTFail("Expected 400")
        } catch let error as APIError {
            if case .rejected(let status, _) = error {
                XCTAssertEqual(status, 400)
            } else {
                XCTFail("Unexpected API error \(error)")
            }
        }
        let page = DiscoverPayloadDecoder.searchPage(
            from: try await client.publicJSON("GET", path: "/v1/search?q=modula&entityType=profile&limit=2")
        )
        XCTAssertTrue(page.results.allSatisfy { $0.entityType == "profile" })
    }

    func testUnauthenticatedFollowIsRejected() async throws {
        let client = GreenfieldClient(baseURL: URL(string: "https://api.modula.digital"))
        do {
            _ = try await client.authenticatedJSON("POST", path: "/v1/profiles/andrei.modula/follow", body: .object([:]))
            XCTFail("Expected unauthenticated")
        } catch let error as APIError {
            XCTAssertEqual(error, .unauthenticated)
        }
    }
}
final class DiscoverHeaderCollapseTests: XCTestCase {
    func testHysteresisBand() {
        XCTAssertFalse(DiscoverHeaderCollapse.isCollapsed(offset: 48, current: false))
        XCTAssertTrue(DiscoverHeaderCollapse.isCollapsed(offset: 61, current: false))
        XCTAssertTrue(DiscoverHeaderCollapse.isCollapsed(offset: 30, current: true), "stays collapsed inside the band")
        XCTAssertFalse(DiscoverHeaderCollapse.isCollapsed(offset: 19, current: true))
    }

    /// Regression for the Discover freeze: a header-height-induced offset shift of up to the
    /// band width must never flip the state back (no collapse/expand loop).
    func testNoOscillationUnderOffsetFeedback() {
        for start in stride(from: CGFloat(0), through: 200, by: 1) {
            var state = false
            var offset = start
            var flips = 0
            for _ in 0..<20 {
                let next = DiscoverHeaderCollapse.isCollapsed(offset: offset, current: state)
                if next != state { flips += 1; offset += next ? -39 : 39 }
                state = next
            }
            XCTAssertLessThanOrEqual(flips, 1, "offset \(start) oscillated")
        }
    }
}

// MARK: - P10 — hashtags, Explore ranking, "Your Algorithm"

final class HashtagTagTests: XCTestCase {
    func testNormalizesAllSpellingsToOneKey() {
        XCTAssertEqual(HashtagTag.normalized("#Modula"), "modula")
        XCTAssertEqual(HashtagTag.normalized("  Modula "), "modula")
        XCTAssertEqual(HashtagTag.normalized("#București"), "bucurești")
        XCTAssertEqual(HashtagTag.display("modula"), "#modula")
        XCTAssertFalse(HashtagTag.isValid(""))
        XCTAssertFalse(HashtagTag.isValid("#"))
        XCTAssertFalse(HashtagTag.isValid("   "))
        XCTAssertTrue(HashtagTag.isValid("modula"))
    }

    func testExtractsHashtagsFromText() {
        XCTAssertEqual(
            HashtagTag.hashtags(in: "Hello #Modula and #modula again #București!"),
            ["modula", "bucurești"]
        )
        XCTAssertEqual(HashtagTag.hashtags(in: "no tags here"), [])
        XCTAssertEqual(HashtagTag.hashtags(in: nil), [])
    }

    func testTopicHashtagTagPrefersIDSlug() {
        let slugged = DiscoverTopic(id: "topic-profile-os", label: "Profile OS", postCount: 1840, summary: nil)
        XCTAssertEqual(slugged.hashtagTag, "profile-os")
        let plain = DiscoverTopic(id: "other", label: "Hello World", postCount: nil, summary: nil)
        XCTAssertEqual(plain.hashtagTag, "helloworld")
    }
}

final class TopicPreferencesTests: XCTestCase {
    func testRoundTripAndTolerantDecode() {
        let prefs: [String: TopicPreference] = ["modula": .more, "spam": .hidden]
        let decoded = TopicPreferences.decode(TopicPreferences.encode(prefs))
        XCTAssertEqual(decoded, prefs)
        XCTAssertEqual(TopicPreferences.decode("not json{"), [:])
        XCTAssertEqual(TopicPreferences.decode(""), [:])
    }

    func testSettingNormalizesKeysAndClears() {
        var prefs: [String: TopicPreference] = [:]
        prefs = TopicPreferences.setting(.less, for: "#Modula", in: prefs)
        XCTAssertEqual(prefs, ["modula": .less])
        XCTAssertEqual(TopicPreferences.preference(for: "MODULA", in: prefs), .less)
        prefs = TopicPreferences.setting(nil, for: "modula", in: prefs)
        XCTAssertEqual(prefs, [:])
        // Empty keys are ignored, never stored.
        prefs = TopicPreferences.setting(.hidden, for: "#", in: prefs)
        XCTAssertEqual(prefs, [:])
    }
}

final class ExploreRankingTests: XCTestCase {
    private func post(_ id: String, text: String? = nil, likes: Int = 0, replies: Int = 0, daysAgo: Double = 0) -> ExploreItem {
        .post(DiscoverPost(
            id: id, author: nil,
            createdAt: Date(timeIntervalSinceNow: -daysAgo * 86_400),
            text: text, kind: .text, media: nil,
            likeCount: likes, replyCount: replies, audience: nil
        ))
    }

    private func reel(_ id: String, caption: String? = nil, likes: Int = 0, replies: Int = 0) -> ExploreItem {
        .reel(Reel(
            id: id, postID: nil,
            creator: SocialAuthor(id: "c", handle: "c", displayName: "Creator", avatarURL: nil),
            media: nil, caption: caption, audio: nil, posterColor: nil,
            engagement: PostEngagement(liked: false, saved: false, reposted: false, viewerReaction: nil,
                                       likeCount: likes, replyCount: replies, repostCount: 0, quoteCount: 0, reactionCount: 0),
            createdAt: Date()
        ))
    }

    func testRanksByEngagementThenRecency() {
        let items = [
            post("old-popular", likes: 10, daysAgo: 5),
            post("new-quiet", likes: 0, daysAgo: 0),
            post("new-popular", likes: 10, daysAgo: 0),
            post("reply-heavy", likes: 0, replies: 6, daysAgo: 1),
        ]
        // Scores: old-popular 10, new-quiet 0, new-popular 10, reply-heavy 12.
        XCTAssertEqual(ExploreRanking.rank(items).map(\.id), ["post.reply-heavy", "post.new-popular", "post.old-popular", "post.new-quiet"])
    }

    func testPreferencesHideBoostAndSink() {
        let items = [
            post("a", text: "About #modula", likes: 1),
            post("b", text: "About #spam", likes: 100),
            post("c", text: "About #quiet", likes: 50),
            post("d", text: "Plain post", likes: 0),
        ]
        let prefs: [String: TopicPreference] = ["spam": .hidden, "modula": .more, "quiet": .less]
        let ranked = ExploreRanking.applyingPreferences(items, preferences: prefs)
        // Hidden #spam is gone; #modula first despite fewer likes; #quiet last.
        XCTAssertEqual(ranked.map(\.id), ["post.a", "post.d", "post.c"])
    }

    func testLocalItemsKeepsOnlyVisualsAndDedupes() {
        let media = DiscoverPostMedia(url: URL(string: "https://example.invalid/a.jpg"), altText: nil, colour: nil, title: nil)
        let withMedia = DiscoverPost(id: "p1", author: nil, createdAt: Date(), text: nil, kind: .image, media: media, likeCount: 0, replyCount: 0, audience: nil)
        let textOnly = DiscoverPost(id: "p2", author: nil, createdAt: Date(), text: "hi", kind: .text, media: nil, likeCount: 0, replyCount: 0, audience: nil)
        let items = ExploreRanking.localItems(reels: [], posts: [withMedia, withMedia, textOnly])
        XCTAssertEqual(items.map(\.id), ["post.p1"])
    }
}

final class HashtagTimelineDecoderTests: XCTestCase {
    func testDecodesTimelinePageWithCount() {
        let payload: JSONValue = .object([
            "items": .array([
                .object(["id": .string("p1"), "text": .string("Hello #modula"), "kind": .string("text"), "likeCount": .number(3)]),
                .object(["id": .string("p2"), "text": .string("Second"), "kind": .string("text")]),
            ]),
            "nextCursor": .string("c2"),
            "postCount": .number(42),
        ])
        let page = DiscoverPayloadDecoder.hashtagTimelinePage(from: payload)
        XCTAssertEqual(page.posts.items.map(\.id), ["p1", "p2"])
        XCTAssertEqual(page.posts.nextCursor, "c2")
        XCTAssertEqual(page.postCount, 42)
    }

    func testDecodesExplorePageWithPostAndReelItems() {
        let payload: JSONValue = .object([
            "items": .array([
                .object(["id": .string("p1"), "text": .string("Photo #modula"), "kind": .string("image"),
                         "media": .object(["url": .string("https://example.invalid/a.jpg")])]),
                .object(["id": .string("r1"), "creator": .object(["id": .string("c1")]), "caption": .string("Reel")]),
                .object(["nonsense": .string("yes")]),
            ]),
            "nextCursor": .string("c9"),
        ])
        let page = DiscoverPayloadDecoder.explorePage(from: payload)
        XCTAssertEqual(page.items.map(\.id), ["post.p1", "reel.r1"])
        XCTAssertEqual(page.nextCursor, "c9")
    }

    func testRouteNotFoundDetection() {
        XCTAssertTrue(APIError.rejected(404, "ROUTE_NOT_FOUND").isRouteNotFound)
        XCTAssertTrue(APIError.rejected(404, "NOT_FOUND").isRouteNotFound)
        XCTAssertFalse(APIError.rejected(401, "UNAUTHENTICATED").isRouteNotFound)
        XCTAssertFalse(APIError.rejected(500, "SERVER_UNAVAILABLE").isRouteNotFound)
        XCTAssertFalse(APIError.unauthenticated.isRouteNotFound)
    }
}
