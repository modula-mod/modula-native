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
                // Hand-written preview seed: invented count, migration-default score.
                .object(["id": .string("topic-profile-os"), "label": .string("Profile OS"), "postCount": .number(1840), "score": .number(0)]),
                // No score at all (older payload): also not computed evidence.
                .object(["id": .string("topic-module-sdk"), "label": .string("Module SDK"), "postCount": .number(820)]),
                // Worker-computed: positive decayed score, honest count.
                .object(["id": .string("topic-tag-modula"), "label": .string("#modula"), "postCount": .number(3), "score": .number(2.5)])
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
        XCTAssertEqual(dash.topics.map(\.id), ["topic-tag-modula"], "seeded topics with invented counts are never trending")
        XCTAssertEqual(dash.topics[0].postCount, 3)
        XCTAssertEqual(dash.topics[0].postCountLabel, "3 posts")
        XCTAssertEqual(DiscoverTopic.formatCount(1840), "1.8K")
        XCTAssertEqual(DiscoverTopic(id: "t", label: "#one", postCount: 1, summary: nil).postCountLabel, "1 post")
        XCTAssertNil(dash.topics[0].summary)
        XCTAssertEqual(dash.topics[0].hashtagTag, "modula")
        XCTAssertEqual(dash.featuredModules[0].id, "module-vault-notes")
        XCTAssertEqual(dash.media.count, 1)
    }

    func testFeedTrendingTopicRequiresComputedScore() {
        func item(score: Double?) -> JSONValue {
            var payload: [String: JSONValue] = ["id": .string("t1"), "label": .string("#modula"), "postCount": .number(3)]
            if let score { payload["score"] = .number(score) }
            return .object(["id": .string("i1"), "kind": .string("trending-topic"), "payload": .object(payload)])
        }
        XCTAssertNil(FeedsPayloadDecoder.feedItem(from: item(score: 0)), "seed")
        XCTAssertNil(FeedsPayloadDecoder.feedItem(from: item(score: nil)))
        XCTAssertNotNil(FeedsPayloadDecoder.feedItem(from: item(score: 2.5)))
    }

    /// The "Test" post is the only "With media" match for "modula". Its search
    /// hit (production shape, 2026-12-22) says kind media / mediaCount 1 but
    /// carries no media URL, so the hit alone cannot draw the photo and the
    /// row must load the full post.
    func testSearchPostHitWithoutMediaURLNeedsFullPost() throws {
        let hit: JSONValue = .object([
            "entityType": .string("post"),
            "entityId": .string("1b21d7ad-1a11-49a7-9070-32c955ee3d5e"),
            "title": .string("Test"),
            "excerpt": .string("Test"),
            "ownerId": .string("actor-019feda2-9968-700b-a23d-e4981023eda0"),
            "createdAt": .string("2026-08-11T21:14:51.171Z"),
            "metadata": .object([
                "kind": .string("media"),
                "handle": .string("modula.digital"),
                "audience": .string("public"),
                "mediaCount": .number(1),
                "authorDisplayName": .string("Andrei Milea")
            ])
        ])
        let decoded = try XCTUnwrap(DiscoverPayloadDecoder.searchHit(hit))
        XCTAssertNil(decoded.post?.media)
        XCTAssertTrue(decoded.post?.asSocialPost().media.isEmpty ?? false)
        XCTAssertTrue(SearchPostHydration.shouldLoadFullPost(hit: decoded, cached: nil))
        // Once shared state holds the canonical post, the card uses that copy.
        let full = try XCTUnwrap(decoded.post?.asSocialPost())
        XCTAssertFalse(SearchPostHydration.shouldLoadFullPost(hit: decoded, cached: full))
    }

    func testSearchPostHitKeepsMediaWhenTheIndexSendsIt() throws {
        let withMedia: JSONValue = .object([
            "entityType": .string("post"),
            "entityId": .string("post-media"),
            "title": .string("Test"),
            "media": .array([.object(["url": .string("https://api.modula.digital/v1/media/a.jpg")])]),
            "metadata": .object(["kind": .string("media"), "mediaCount": .number(1)])
        ])
        let a = try XCTUnwrap(DiscoverPayloadDecoder.searchHit(withMedia))
        XCTAssertEqual(a.post?.media?.url?.absoluteString, "https://api.modula.digital/v1/media/a.jpg")
        XCTAssertEqual(a.post?.asSocialPost().media.first?.url?.absoluteString, "https://api.modula.digital/v1/media/a.jpg")

        let withAttachment: JSONValue = .object([
            "entityType": .string("post"),
            "entityId": .string("post-attachment"),
            "title": .string("Andrei Milea"),
            "metadata": .object([
                "kind": .string("media"),
                "content": .array([.object([
                    "type": .string("image"),
                    "attachment": .object(["originalURL": .string("https://api.modula.digital/v1/attachments/b/content")])
                ])])
            ])
        ])
        let b = try XCTUnwrap(DiscoverPayloadDecoder.searchHit(withAttachment))
        XCTAssertEqual(b.post?.media?.url?.absoluteString, "https://api.modula.digital/v1/attachments/b/content")
    }

    func testSearchNonPostHitsNeverLoadAFullPost() throws {
        let profile: JSONValue = .object([
            "entityType": .string("profile"),
            "entityId": .string("profile-1"),
            "title": .string("Andrei Milea"),
            "metadata": .object(["handle": .string("modula.digital")])
        ])
        let hit = try XCTUnwrap(DiscoverPayloadDecoder.searchHit(profile))
        XCTAssertFalse(SearchPostHydration.shouldLoadFullPost(hit: hit, cached: nil))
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
        // Search is the top-anchored full-body panel, never a push or a
        // tab switch (doctrine): the hand-off rides spatialSearchRoute
        // and the Discover screen underneath never moves.
        let coordinator = NavigationCoordinator()
        coordinator.spatialEnabledOverride = true
        coordinator.select(.discover)
        coordinator.replaceContext(with: .discover(.people))
        coordinator.open(.search(.root(nil)))
        XCTAssertEqual(coordinator.root(for: .discover), .discover(.people))
        XCTAssertTrue(coordinator.spatial.isSearchOpen)
        XCTAssertEqual(coordinator.spatialSearchRoute, .root(nil))
        XCTAssertEqual(coordinator.currentRoute, .discover(.people), "nothing pushes underneath the panel")
        coordinator.open(.search(.section(.posts, "modula")))
        XCTAssertEqual(coordinator.spatialSearchRoute, .section(.posts, "modula"))
        coordinator.close()
        XCTAssertFalse(coordinator.spatial.isSearchOpen)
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

    func testDecodesServerMutedAsHiddenAndDropsUnknownValues() {
        // The server calls `.hidden` "muted"; the cache accepts both spellings,
        // and one unknown value never drops the rest.
        let decoded = TopicPreferences.decode(#"{"science": "muted", "cooking": "more", "weird": "all"}"#)
        XCTAssertEqual(decoded, ["science": .hidden, "cooking": .more])
        XCTAssertEqual(TopicPreference.fromServerValue("muted"), .hidden)
        XCTAssertEqual(TopicPreference.fromServerValue("hidden"), .hidden)
        XCTAssertEqual(TopicPreference.hidden.serverValue, "muted")
        XCTAssertNil(TopicPreference.fromServerValue("all"))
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
    func testDecodesTimelinePageWithNestedCount() {
        // Server #364 shape: `HashtagTimelinePage` = `FeedPage` + `hashtag`.
        // Items are `FeedItem`s (post inside `payload`); the count lives under
        // `hashtag.postCount`, never top-level.
        let payload: JSONValue = .object([
            "items": .array([
                .object([
                    "kind": .string("post"), "id": .string("p1"),
                    "rankScore": .number(1.5), "rankedAt": .string("2026-12-05T10:00:00.000Z"),
                    "payload": .object(["id": .string("p1"), "text": .string("Hello #modula"), "kind": .string("text"), "likeCount": .number(3)]),
                ]),
                .object([
                    "kind": .string("post"), "id": .string("p2"),
                    "rankScore": .number(1.0), "rankedAt": .string("2026-12-05T09:00:00.000Z"),
                    "payload": .object(["id": .string("p2"), "text": .string("Second"), "kind": .string("text")]),
                ]),
            ]),
            "nextCursor": .string("c2"),
            "hasMore": .bool(true),
            "hashtag": .object([
                "tag": .string("modula"), "postCount": .number(42),
                "followerCount": .number(7), "followed": .bool(true),
                "relatedTags": .array([.object(["tag": .string("swift"), "uses": .number(3)])]),
            ]),
        ])
        let page = DiscoverPayloadDecoder.hashtagTimelinePage(from: payload)
        XCTAssertEqual(page.posts.items.map(\.id), ["p1", "p2"])
        XCTAssertEqual(page.posts.items[0].text, "Hello #modula")
        XCTAssertEqual(page.posts.items[0].likeCount, 3)
        XCTAssertEqual(page.posts.nextCursor, "c2")
        XCTAssertEqual(page.postCount, 42)
        XCTAssertEqual(page.hashtag?.tag, "modula")
        XCTAssertEqual(page.hashtag?.followerCount, 7)
        XCTAssertEqual(page.hashtag?.followed, true)
        XCTAssertEqual(page.hashtag?.relatedTags, [RelatedTag(tag: "swift", uses: 3)])
    }

    func testDecodesExploreCellsFromServerShape() {
        // Server #364 shape: `ExploreGridPage` cells under `items`
        // (`{ kind, id, media, post }`). An image post unwraps `cell.post` and
        // lays out from `cell.media` — it must NOT become a reel.
        let payload: JSONValue = .object([
            "items": .array([
                .object([
                    "kind": .string("post"), "id": .string("p1"),
                    "media": .object([
                        "id": .string("m1"), "kind": .string("image"),
                        "url": .string("https://example.invalid/a.jpg"), "colour": .string("#369CAA"),
                    ]),
                    "post": .object([
                        "id": .string("p1"), "text": .string("Photo #modula"), "kind": .string("media"),
                        "likeCount": .number(5), "replyCount": .number(1),
                    ]),
                ]),
                .object([
                    "kind": .string("post"), "id": .string("p2"),
                    "media": .object([
                        "id": .string("m2"), "kind": .string("video"),
                        "url": .string("https://example.invalid/b.jpg"),
                    ]),
                    "post": .object([
                        "id": .string("p2"), "text": .string("Clip #modula"), "kind": .string("media"),
                        "likeCount": .number(2),
                    ]),
                ]),
                .object(["nonsense": .string("yes")]),
            ]),
            "nextCursor": .string("c9"),
        ])
        let page = DiscoverPayloadDecoder.explorePage(from: payload)
        XCTAssertEqual(page.items.map(\.id), ["post.p1", "post.p2"])
        XCTAssertEqual(page.nextCursor, "c9")
        // Image cell: media summary drives the tile, post counts survive.
        XCTAssertEqual(page.items[0].imageURL?.absoluteString, "https://example.invalid/a.jpg")
        XCTAssertEqual(page.items[0].colour, "#369CAA")
        XCTAssertFalse(page.items[0].isVideo)
        XCTAssertEqual(page.items[0].likeCount, 5)
        // Video cell: still a post, never a reel — with the play badge.
        XCTAssertTrue(page.items[1].isVideo)
        if case .post = page.items[1] { } else { XCTFail("Video cell must decode as a post, not a reel") }
    }

    func testExploreCellMediaDrivesTileWithoutPostMedia() {
        // The grid lays out from `cell.media` only: even when the embedded post
        // carries no media of its own, the tile still has its image.
        let cell: JSONValue = .object([
            "kind": .string("post"), "id": .string("p1"),
            "media": .object([
                "id": .string("m1"), "kind": .string("image"),
                "url": .string("https://example.invalid/a.jpg"),
            ]),
            "post": .object(["id": .string("p1"), "text": .string("Photo"), "kind": .string("media")]),
        ])
        let item = DiscoverPayloadDecoder.exploreCell(cell)
        XCTAssertEqual(item?.imageURL?.absoluteString, "https://example.invalid/a.jpg")
    }

    func testExploreReelCellsStillDecodeAsReels() {
        // Only `kind == 'reel'` routes into the reel decoder — and only with a
        // real video post inside, so the player has something to play.
        let cell: JSONValue = .object([
            "kind": .string("reel"), "id": .string("r1"),
            "post": .object([
                "id": .string("r1"), "text": .string("Reel"), "kind": .string("media"),
                "author": .object(["id": .string("c1"), "handle": .string("creator"), "displayName": .string("Creator")]),
                "content": .array([.object([
                    "type": .string("video"), "order": .number(0),
                    "attachment": .object([
                        "id": .string("a1"), "kind": .string("video"),
                        "originalURL": .string("https://example.invalid/r.mp4"),
                        "previewURL": .string("https://example.invalid/r.mp4"), "status": .string("ready"),
                    ]),
                ])]),
            ]),
        ])
        let item = DiscoverPayloadDecoder.exploreCell(cell)
        if case .reel(let reel) = item {
            XCTAssertEqual(reel.id, "r1")
            // Real video-post path, not the unknown-creator fallback: the reel
            // carries the video and its canonical post.
            XCTAssertEqual(reel.media?.url?.absoluteString, "https://example.invalid/r.mp4")
            XCTAssertNotNil(reel.canonicalPost)
        } else {
            XCTFail("Reel cell must decode as a reel")
        }
    }

    func testDecodesTopicFeedsAndItems() {
        // Server #364: `GET /v1/topics` → `{ items: [TopicFeedDto] }`;
        // `GET /v1/topics/:slug/items` → a `FeedPage` (payload unwrap, as in (1)).
        let list: JSONValue = .object([
            "items": .array([
                .object([
                    "slug": .string("stem"), "title": .string("STEM"),
                    "description": .string("Science and tech"), "icon": .string("atom"),
                    "kind": .string("hashtag"), "tags": .array([.string("science")]),
                    "requiresLocation": .bool(false), "sortOrder": .number(1),
                ]),
                .object([
                    "slug": .string("local"), "title": .string("Local"),
                    "description": .string("Near you"), "icon": .null,
                    "kind": .string("local"), "tags": .array([]),
                    "requiresLocation": .bool(true), "sortOrder": .number(2),
                ]),
            ]),
        ])
        let topics = DiscoverPayloadDecoder.topicFeeds(from: list)
        XCTAssertEqual(topics.map(\.id), ["stem", "local"])
        XCTAssertEqual(topics[0].label, "STEM")
        XCTAssertEqual(topics[0].summary, "Science and tech")
        XCTAssertNil(topics[0].postCount)

        let items: JSONValue = .object([
            "items": .array([
                .object([
                    "kind": .string("post"), "id": .string("p1"),
                    "payload": .object(["id": .string("p1"), "text": .string("Science!"), "kind": .string("text")]),
                ]),
            ]),
            "nextCursor": .null,
            "hasMore": .bool(false),
        ])
        let page = DiscoverPayloadDecoder.feedPostsPage(from: items)
        XCTAssertEqual(page.items.map(\.id), ["p1"])
        XCTAssertEqual(page.items[0].text, "Science!")
        XCTAssertNil(page.nextCursor)
    }

    func testDecodesHashtagFollowState() {
        let followed: JSONValue = .object([
            "tag": .string("modula"), "followed": .bool(true), "followerCount": .number(4),
        ])
        XCTAssertEqual(
            DiscoverPayloadDecoder.hashtagFollowState(from: followed),
            HashtagFollowState(tag: "modula", followed: true, followerCount: 4)
        )
        let list: JSONValue = .object([
            "items": .array([
                .object(["tag": .string("modula"), "followerCount": .number(4), "followedAt": .string("2026-12-05T10:00:00.000Z")]),
            ]),
        ])
        XCTAssertEqual(
            DiscoverPayloadDecoder.followedHashtags(from: list),
            [FollowedHashtag(tag: "modula", followerCount: 4, followedAt: "2026-12-05T10:00:00.000Z")]
        )
    }

    func testRouteNotFoundDetection() {
        XCTAssertTrue(APIError.rejected(404, "ROUTE_NOT_FOUND").isRouteNotFound)
        XCTAssertTrue(APIError.rejected(404, "NOT_FOUND").isRouteNotFound)
        XCTAssertFalse(APIError.rejected(401, "UNAUTHENTICATED").isRouteNotFound)
        XCTAssertFalse(APIError.rejected(500, "SERVER_UNAVAILABLE").isRouteNotFound)
        XCTAssertFalse(APIError.unauthenticated.isRouteNotFound)
    }
}

// MARK: - Audit 4: search request ownership

/// Deterministic rendezvous for request-race tests: a scripted response
/// holds at a named gate until the test releases it, so "slow" and "fresh"
/// are an order the test chooses, never a sleep it hopes about. Shared with
/// the In-Mail ownership tests in N4CTests.
actor AuditRequestGate {
    private var arrived: Set<String> = []
    private var released: Set<String> = []
    private var holdWaiters: [String: CheckedContinuation<Void, Never>] = [:]
    private var arrivalWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]

    func hold(_ key: String) async {
        arrived.insert(key)
        arrivalWaiters.removeValue(forKey: key)?.forEach { $0.resume() }
        guard !released.contains(key) else { return }
        await withCheckedContinuation { holdWaiters[key] = $0 }
    }

    func waitForArrival(_ key: String) async {
        guard !arrived.contains(key) else { return }
        await withCheckedContinuation { arrivalWaiters[key, default: []].append($0) }
    }

    func release(_ key: String) {
        released.insert(key)
        holdWaiters.removeValue(forKey: key)?.resume()
    }
}

/// Search answers in call order, each optionally held at a gate or failing.
/// Everything else is outside these tests and throws.
actor ScriptedDiscoverRepository: DiscoverRepository {
    struct Response: Sendable {
        var hold: String?
        var page: SearchPage?
        var fails = false
    }

    struct PostsResponse: Sendable {
        var hold: String?
        var page: PostsPage?
    }

    struct HashtagResponse: Sendable {
        var hold: String?
        var page: HashtagTimelinePage?
        var fails = false
    }

    private let gate: AuditRequestGate
    private var responses: [Response]
    private var postsResponses: [PostsResponse]
    private var hashtagResponses: [HashtagResponse]
    private var calls: [String] = []

    init(gate: AuditRequestGate, responses: [Response], postsResponses: [PostsResponse] = [],
         hashtagResponses: [HashtagResponse] = []) {
        self.gate = gate
        self.responses = responses
        self.postsResponses = postsResponses
        self.hashtagResponses = hashtagResponses
    }

    func recordedCalls() -> [String] { calls }

    func search(query: String, entityType: String?, cursor: String?) async throws -> SearchPage {
        calls.append("\(query)|\(entityType ?? "all")|\(cursor ?? "first")")
        guard !responses.isEmpty else { throw APIError.invalidResponse }
        let response = responses.removeFirst()
        if let hold = response.hold { await gate.hold(hold) }
        if response.fails { throw APIError.rejected(400, "VALIDATION_FAILED") }
        return response.page ?? SearchPage(results: [], nextCursor: nil)
    }

    func clearCaches() {}
    func dashboard() async throws -> DiscoverDashboard { throw APIError.invalidResponse }
    func people(cursor: String?) async throws -> PeoplePage { throw APIError.invalidResponse }
    func topics(cursor: String?) async throws -> TopicsPage { throw APIError.invalidResponse }
    func posts(cursor: String?) async throws -> PostsPage {
        guard !postsResponses.isEmpty else { throw APIError.invalidResponse }
        let response = postsResponses.removeFirst()
        if let hold = response.hold { await gate.hold(hold) }
        return response.page ?? PostsPage(items: [], nextCursor: nil)
    }
    func modules(cursor: String?) async throws -> ModulesPage { throw APIError.invalidResponse }
    func follow(person: DiscoverPerson) async throws { throw APIError.invalidResponse }
    func unfollow(person: DiscoverPerson) async throws { throw APIError.invalidResponse }
    func hashtagPosts(tag: String, cursor: String?) async throws -> HashtagTimelinePage {
        guard !hashtagResponses.isEmpty else { throw APIError.invalidResponse }
        let response = hashtagResponses.removeFirst()
        if let hold = response.hold { await gate.hold(hold) }
        if response.fails { throw APIError.rejected(400, "VALIDATION_FAILED") }
        return response.page ?? HashtagTimelinePage(posts: PostsPage(items: [], nextCursor: nil), hashtag: nil)
    }
    func explore(cursor: String?) async throws -> ExplorePage { throw APIError.invalidResponse }
    func topicFeeds() async throws -> [DiscoverTopic] { throw APIError.invalidResponse }
    func topicFeed(slug: String) async throws -> DiscoverTopic { throw APIError.invalidResponse }
    func topicFeedItems(slug: String, cursor: String?) async throws -> PostsPage { throw APIError.invalidResponse }
    func followHashtag(tag: String) async throws -> HashtagFollowState { throw APIError.invalidResponse }
    func unfollowHashtag(tag: String) async throws -> HashtagFollowState { throw APIError.invalidResponse }
    func followedHashtags() async throws -> [FollowedHashtag] { throw APIError.invalidResponse }
    func algorithmPreferences() async throws -> [String: TopicPreference] { throw APIError.invalidResponse }
    func setAlgorithmPreference(_ preference: TopicPreference, for tag: String) async throws { throw APIError.invalidResponse }
    func clearAlgorithmPreference(for tag: String) async throws { throw APIError.invalidResponse }
}

/// WRITTEN, NOT EXECUTED on the VPS (no Xcode toolchain); the Mac session
/// owns the first run.
@MainActor
final class SearchRequestOwnershipTests: XCTestCase {
    private func hit(_ id: String) -> SearchHit {
        SearchHit(id: id, entityType: "profile", title: id, excerpt: nil, score: nil,
                  handle: nil, person: nil, post: nil, moduleID: nil, topic: nil)
    }

    private func page(_ ids: [String], cursor: String? = nil) -> SearchPage {
        SearchPage(results: ids.map(hit), nextCursor: cursor)
    }

    /// A slow second page for the old query appends nothing, moves no
    /// cursor and settles no state once a newer search owns the screen.
    func testStaleLoadMoreSuccessIsDroppedWhole() async {
        let gate = AuditRequestGate()
        let fake = ScriptedDiscoverRepository(gate: gate, responses: [
            .init(page: page(["a"], cursor: "c1")),
            .init(hold: "more", page: page(["b"], cursor: "c2")),
            .init(page: page(["x"])),
        ])
        let store = DiscoverStore(repository: fake)
        await store.performSearch(query: "mod", section: nil)
        let paging = Task { await store.loadMoreSearch(section: nil) }
        await gate.waitForArrival("more")
        await store.performSearch(query: "other", section: nil)
        await gate.release("more")
        await paging.value
        XCTAssertEqual(store.search.results.map(\.id), ["x"])
        XCTAssertNil(store.search.nextCursor)
        XCTAssertEqual(store.search.loadState, .loaded)
        XCTAssertEqual(store.search.query, "other")
    }

    /// The same page failing late must not fail or banner the fresh search.
    func testStaleLoadMoreFailureIsDropped() async {
        let gate = AuditRequestGate()
        let fake = ScriptedDiscoverRepository(gate: gate, responses: [
            .init(page: page(["a"], cursor: "c1")),
            .init(hold: "more", fails: true),
            .init(page: page(["x"])),
        ])
        let store = DiscoverStore(repository: fake)
        await store.performSearch(query: "mod", section: nil)
        let paging = Task { await store.loadMoreSearch(section: nil) }
        await gate.waitForArrival("more")
        await store.performSearch(query: "other", section: nil)
        await gate.release("more")
        await paging.value
        XCTAssertEqual(store.search.results.map(\.id), ["x"])
        XCTAssertEqual(store.search.loadState, .loaded)
        XCTAssertNil(store.actionError)
    }

    /// A different request starts empty: no stale rows while it loads, and
    /// its failure is a failure, not "loaded" over the old rows.
    func testDifferentRequestClearsRowsAndFailsHonestly() async {
        let gate = AuditRequestGate()
        let fake = ScriptedDiscoverRepository(gate: gate, responses: [
            .init(page: page(["a"], cursor: "c1")),
            .init(hold: "next", fails: true),
        ])
        let store = DiscoverStore(repository: fake)
        await store.performSearch(query: "mod", section: nil)
        let searching = Task { await store.performSearch(query: "mod", section: .people) }
        await gate.waitForArrival("next")
        XCTAssertTrue(store.search.results.isEmpty)
        XCTAssertNil(store.search.nextCursor)
        XCTAssertEqual(store.search.loadState, .loading)
        await gate.release("next")
        await searching.value
        guard case .failed = store.search.loadState else {
            return XCTFail("expected failed, got \(store.search.loadState)")
        }
        XCTAssertTrue(store.search.results.isEmpty)
    }

    /// Account change increments the generation: the next account's first
    /// search can never reuse the one an in-flight request still holds.
    func testAccountChangeCannotReuseAnInFlightGeneration() async {
        let gate = AuditRequestGate()
        let fake = ScriptedDiscoverRepository(gate: gate, responses: [
            .init(hold: "old", page: page(["old-account"])),
            .init(page: page(["new-account"])),
        ])
        let store = DiscoverStore(repository: fake)
        let stale = Task { await store.performSearch(query: "mod", section: nil) }
        await gate.waitForArrival("old")
        store.resetForAccountChange()
        await store.performSearch(query: "mod", section: nil)
        await gate.release("old")
        await stale.value
        XCTAssertEqual(store.search.results.map(\.id), ["new-account"])
        XCTAssertEqual(store.search.loadState, .loaded)
    }

    /// A cursor pages only its own scope, and ownership is query + scope.
    func testLoadMoreRefusesAnotherScope() async {
        let gate = AuditRequestGate()
        let fake = ScriptedDiscoverRepository(gate: gate, responses: [
            .init(page: page(["a"], cursor: "c1")),
        ])
        let store = DiscoverStore(repository: fake)
        await store.performSearch(query: "mod", section: .people)
        await store.loadMoreSearch(section: .posts)
        let calls = await fake.recordedCalls()
        XCTAssertEqual(calls, ["mod|profile|first"])
        XCTAssertEqual(store.search.loadState, .loaded)
        XCTAssertTrue(store.search.matches(query: " mod ", section: .people))
        XCTAssertFalse(store.search.matches(query: "mod", section: nil))
        XCTAssertFalse(store.search.matches(query: "modu", section: .people))
    }

    /// A loaded scope may honestly be empty; entry must not refetch it or
    /// flash its skeleton, and a failed scope keeps its Try Again.
    func testOnlyAnIdleScopeLoadsItselfOnEntry() {
        XCTAssertTrue(DiscoverLoadState.idle.needsInitialLoad)
        for state in [DiscoverLoadState.loading, .loaded, .refreshing, .loadingMore, .failed("offline")] {
            XCTAssertFalse(state.needsInitialLoad, "\(state)")
        }
    }

    /// Account change bumps the scope generations too: a loadMore page
    /// in flight for the previous account appends nothing, restores no
    /// cursor and settles no state in the next account's empty store.
    func testAccountChangeDropsAnInFlightScopePage() async {
        func post(_ id: String) -> DiscoverPost {
            DiscoverPost(id: id, author: nil, createdAt: Date(), text: nil, kind: .text,
                         media: nil, likeCount: 0, replyCount: 0, audience: nil)
        }
        let gate = AuditRequestGate()
        let fake = ScriptedDiscoverRepository(gate: gate, responses: [], postsResponses: [
            .init(page: PostsPage(items: [post("old-1")], nextCursor: "c1")),
            .init(hold: "posts-more", page: PostsPage(items: [post("old-2")], nextCursor: "c2")),
        ])
        let store = DiscoverStore(repository: fake)
        await store.refresh(.posts)
        XCTAssertEqual(store.posts.items.map(\.id), ["old-1"])
        let paging = Task { await store.loadMore(.posts) }
        await gate.waitForArrival("posts-more")
        store.resetForAccountChange()
        await gate.release("posts-more")
        await paging.value
        XCTAssertTrue(store.posts.items.isEmpty)
        XCTAssertNil(store.posts.nextCursor)
        XCTAssertEqual(store.posts.loadState, .idle)
        XCTAssertNil(store.actionError)
    }
}

// MARK: - Find 891 / 842: hashtag ownership and home scroll steps

/// WRITTEN, NOT EXECUTED on the VPS (no Xcode toolchain); the Mac session
/// owns the first run.
@MainActor
final class HashtagRequestOwnershipTests: XCTestCase {
    private func post(_ id: String) -> DiscoverPost {
        DiscoverPost(id: id, author: nil, createdAt: Date(), text: nil, kind: .text,
                     media: nil, likeCount: 0, replyCount: 0, audience: nil)
    }

    private func page(_ ids: [String], cursor: String? = nil) -> HashtagTimelinePage {
        HashtagTimelinePage(posts: PostsPage(items: ids.map(post), nextCursor: cursor), hashtag: nil)
    }

    /// An identity change while a hashtag refresh is in flight: the
    /// previous identity's posts, cursor and loaded state never write
    /// themselves back into the emptied store.
    func testIdentityChangeDropsAnInFlightHashtagRefresh() async {
        let gate = AuditRequestGate()
        let fake = ScriptedDiscoverRepository(gate: gate, responses: [], hashtagResponses: [
            .init(hold: "tag", page: page(["old-1"], cursor: "c1")),
        ])
        let store = DiscoverStore(repository: fake)
        let loading = Task { await store.refreshHashtag("#modula") }
        await gate.waitForArrival("tag")
        store.resetForAccountChange()
        await gate.release("tag")
        await loading.value
        XCTAssertTrue(store.hashtagTimeline(for: "modula").items.isEmpty)
        XCTAssertNil(store.hashtagTimeline(for: "modula").nextCursor)
        XCTAssertEqual(store.hashtagTimeline(for: "modula").loadState, .idle)
        XCTAssertNil(store.actionError)
    }

    /// A stale failure is dropped the same way: no error state and no
    /// action error land on the next identity.
    func testIdentityChangeDropsAnInFlightHashtagFailure() async {
        let gate = AuditRequestGate()
        let fake = ScriptedDiscoverRepository(gate: gate, responses: [], hashtagResponses: [
            .init(hold: "tag-fail", fails: true),
        ])
        let store = DiscoverStore(repository: fake)
        let loading = Task { await store.refreshHashtag("modula") }
        await gate.waitForArrival("tag-fail")
        store.resetForAccountChange()
        await gate.release("tag-fail")
        await loading.value
        XCTAssertEqual(store.hashtagTimeline(for: "modula").loadState, .idle)
        XCTAssertNil(store.actionError)
    }

    /// A page requested before a fresher refresh appends nothing and
    /// moves no cursor once that refresh owns the timeline.
    func testStaleHashtagPageIsDroppedWhole() async {
        let gate = AuditRequestGate()
        let fake = ScriptedDiscoverRepository(gate: gate, responses: [], hashtagResponses: [
            .init(page: page(["a"], cursor: "c1")),
            .init(hold: "tag-more", page: page(["b"], cursor: "c2")),
            .init(page: page(["x"])),
        ])
        let store = DiscoverStore(repository: fake)
        await store.refreshHashtag("modula")
        let paging = Task { await store.loadMoreHashtag("modula") }
        await gate.waitForArrival("tag-more")
        await store.refreshHashtag("modula")
        await gate.release("tag-more")
        await paging.value
        XCTAssertEqual(store.hashtagTimeline(for: "modula").items.map(\.id), ["x"])
        XCTAssertNil(store.hashtagTimeline(for: "modula").nextCursor)
        XCTAssertEqual(store.hashtagTimeline(for: "modula").loadState, .loaded)
    }

    /// The ordinary path still loads, pages and settles.
    func testHashtagLoadAndPageStillWork() async {
        let gate = AuditRequestGate()
        let fake = ScriptedDiscoverRepository(gate: gate, responses: [], hashtagResponses: [
            .init(page: page(["a"], cursor: "c1")),
            .init(page: page(["a", "b"])),
        ])
        let store = DiscoverStore(repository: fake)
        await store.refreshHashtag("#Modula")
        await store.loadMoreHashtag("modula")
        XCTAssertEqual(store.hashtagTimeline(for: "modula").items.map(\.id), ["a", "b"])
        XCTAssertEqual(store.hashtagTimeline(for: "modula").loadState, .loaded)
    }
}

final class MolibooHomeScrollStepsTests: XCTestCase {
    func testOrdinaryTravelChangesNothing() {
        let start = MolibooHomeScrollSteps()
        XCTAssertEqual(MolibooHomeScrollSteps.next(previous: start, offset: 0), start)
        XCTAssertEqual(MolibooHomeScrollSteps.next(previous: start, offset: 60), start)
        XCTAssertEqual(MolibooHomeScrollSteps.next(previous: start, offset: -40), start)
    }

    func testLinesKeepTheirDeadBands() {
        let start = MolibooHomeScrollSteps()
        // Inside the band the previous answer stands, both ways.
        XCTAssertTrue(MolibooHomeScrollSteps.next(previous: start, offset: 100).needBubbleNear)
        let away = MolibooHomeScrollSteps.next(previous: start, offset: 200)
        XCTAssertFalse(away.needBubbleNear)
        XCTAssertTrue(away.ambienceNear)
        XCTAssertFalse(MolibooHomeScrollSteps.next(previous: away, offset: 100).needBubbleNear)
        XCTAssertTrue(MolibooHomeScrollSteps.next(previous: away, offset: 80).needBubbleNear)
        XCTAssertTrue(MolibooHomeScrollSteps.next(previous: start, offset: 540).ambienceNear)
        let deep = MolibooHomeScrollSteps.next(previous: start, offset: 900)
        XCTAssertEqual(deep, MolibooHomeScrollSteps(needBubbleNear: false, ambienceNear: false))
        XCTAssertFalse(MolibooHomeScrollSteps.next(previous: deep, offset: 540).ambienceNear)
        XCTAssertTrue(MolibooHomeScrollSteps.next(previous: deep, offset: 500).ambienceNear)
    }

    func testNonFiniteOffsetKeepsThePreviousAnswer() {
        let deep = MolibooHomeScrollSteps(needBubbleNear: false, ambienceNear: false)
        XCTAssertEqual(MolibooHomeScrollSteps.next(previous: deep, offset: .nan), deep)
        XCTAssertEqual(MolibooHomeScrollSteps.next(previous: deep, offset: .infinity), deep)
    }
}

/// X finds A (2026-12-16): 519, 546, 577/623 pure rules.
final class XFindsANativeTests: XCTestCase {
    func testHighlightMarksEachTermNotOnlyThePhrase() {
        let text = "Design notes about café design"
        // Whole phrase never occurs; both terms still mark, every time.
        XCTAssertEqual(SearchHighlight.ranges(of: "design cafe", in: text).count, 3)
        XCTAssertEqual(SearchHighlight.ranges(of: "design design", in: text).count, 2, "a repeated term marks once")
        XCTAssertTrue(SearchHighlight.ranges(of: "  ", in: text).isEmpty)
        XCTAssertEqual(String(SearchHighlight.attributed(text, query: "design cafe").characters), text, "still the real text")
    }

    func testThermalLadderShedsPrefetchOnly() {
        XCTAssertEqual(ModulaImagePrefetcher.budget(dataSaver: false, expensive: false, lowPower: false, thermal: .nominal), 6)
        XCTAssertEqual(ModulaImagePrefetcher.budget(dataSaver: false, expensive: false, lowPower: false, thermal: .fair), 2)
        XCTAssertEqual(ModulaImagePrefetcher.budget(dataSaver: false, expensive: false, lowPower: false, thermal: .serious), 0)
        XCTAssertEqual(ModulaImagePrefetcher.budget(dataSaver: false, expensive: false, lowPower: false, thermal: .critical), 0)
        XCTAssertEqual(ModulaImagePrefetcher.budget(dataSaver: false, expensive: false, lowPower: false, preload: false, thermal: .nominal), 0)
    }

    func testRailCardsAreContainerFractionsWithBounds() {
        XCTAssertEqual(DiscoverRailSizing.featuredWidth(container: 390, accessibility: false), 304.2, accuracy: 0.01)
        XCTAssertGreaterThan(DiscoverRailSizing.featuredWidth(container: 390, accessibility: true),
                             DiscoverRailSizing.featuredWidth(container: 390, accessibility: false))
        XCTAssertEqual(DiscoverRailSizing.featuredWidth(container: 2_000, accessibility: false), 360)
        XCTAssertEqual(DiscoverRailSizing.featuredWidth(container: 200, accessibility: false), 240)
        XCTAssertEqual(DiscoverRailSizing.topicWidth(container: 390, accessibility: false), 163.8, accuracy: 0.01)
        XCTAssertEqual(DiscoverRailSizing.topicWidth(container: 2_000, accessibility: true), 220)
        XCTAssertEqual(DiscoverRailSizing.topicWidth(container: 200, accessibility: false), 140)
    }
}

/// Batch G (2026-12-16): cached regexes and formatters must answer
/// exactly what the per-call allocations answered. These pin the
/// equivalence, not any speed: nothing here measures time.
final class BatchGCachedFormatterTests: XCTestCase {
    private let fractional = "2026-12-09T23:28:45.188Z"
    private let plain = "2026-12-09T23:28:45Z"

    func testSharedISOHelpersAgreeOnBothShapesAndRejectTheRest() {
        for raw in [fractional, plain] {
            let expected = ModulaISODate.parse(raw)
            XCTAssertNotNil(expected, raw)
            XCTAssertEqual(QuietRegistryDecoder.date(raw), expected, raw)
            XCTAssertEqual(FamilyCentreFormatting.date(from: raw), expected, raw)
            XCTAssertEqual(AccountExportModel.parseServerDate(raw), expected, raw)
            XCTAssertEqual(QuietHoursWindow.isoDate(raw), expected, raw)
            XCTAssertEqual(MolibooGenesisDate.parse(raw), expected, raw)
        }
        for raw in ["", "not a date", "2026-12-09"] {
            XCTAssertNil(QuietRegistryDecoder.date(raw), raw)
            XCTAssertNil(FamilyCentreFormatting.date(from: raw), raw)
            XCTAssertNil(AccountExportModel.parseServerDate(raw), raw)
            XCTAssertNil(QuietHoursWindow.isoDate(raw), raw)
            XCTAssertNil(MolibooGenesisDate.parse(raw), raw)
        }
        XCTAssertNil(QuietHoursWindow.isoDate(nil))
        XCTAssertNil(MolibooGenesisDate.parse(nil))
        // Fractional seconds are really kept, not truncated to the plain form.
        XCTAssertNotEqual(ModulaISODate.parse(fractional), ModulaISODate.parse(plain))
    }

    func testFractionalOutputRoundTrips() throws {
        let date = try XCTUnwrap(ModulaISODate.parse(fractional))
        for text in [QuietHoursWindow.isoString(date),
                     AdvancedSearchFilters.iso.string(from: date)] {
            let back = try XCTUnwrap(ModulaISODate.parse(text), text)
            XCTAssertEqual(back.timeIntervalSince1970, date.timeIntervalSince1970, accuracy: 0.001, text)
        }
        XCTAssertNotNil(AdvancedSearchFilters.iso.date(from: fractional))
    }

    func testCachedExpressionsAreStableAcrossCalls() {
        let text = "Words `code` and @andrei and https://example.com\n> quoted"
        let first = ModulaWritingToolsPolicy.protectedRanges(in: text)
        XCTAssertFalse(first.isEmpty)
        XCTAssertEqual(ModulaWritingToolsPolicy.protectedRanges(in: text), first)
        XCTAssertEqual(ModulaWritingToolsPolicy.longForm(text: text), .disabled)
        XCTAssertEqual(ModulaWritingToolsPolicy.longForm(text: "Just words."), .complete)

        XCTAssertEqual(HashtagTag.hashtags(in: "#Modula and #modula #București"),
                       HashtagTag.hashtags(in: "#Modula and #modula #București"))
        XCTAssertEqual(HashtagTag.hashtags(in: "#Modula and #modula"), ["modula"])

        XCTAssertEqual(NodusPromptContract.normalize("<THINK>trace</THINK>\nanswer<|im_end|>"), "answer")
        XCTAssertEqual(NodusPromptContract.normalize("<think>a\nb</think>answer"), "answer")
        XCTAssertEqual(NodusPromptContract.normalize("plain answer"), "plain answer")
    }

    func testCachedDisplayFormattersStillAnswer() throws {
        let now = try XCTUnwrap(ModulaISODate.parse(plain))
        let relative = try XCTUnwrap(GubicPresentation.relative("2026-12-09T21:28:45Z", now: now))
        XCTAssertFalse(relative.isEmpty)
        XCTAssertEqual(GubicPresentation.relative("2026-12-09T21:28:45Z", now: now), relative)
        XCTAssertNil(GubicPresentation.relative(nil, now: now))
        XCTAssertNil(GubicPresentation.relative("not a date", now: now))

        XCTAssertEqual(FamilyCentreFormatting.day(nil), "—")
        XCTAssertNotEqual(FamilyCentreFormatting.day(now), "—")
    }
}
