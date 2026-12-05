import XCTest
@testable import Modula

final class HomeFeedTests: XCTestCase {
    func testHomeRoutesRoundTrip() {
        XCTAssertEqual(RouteParser.parse("/home"), .home(feedID: "following"))
        XCTAssertEqual(RouteSerializer.serialize(.home(feedID: "following")), "/home/following")
        XCTAssertEqual(RouteParser.parse("/home/for-you"), .home(feedID: "for-you"))
        XCTAssertEqual(RouteSerializer.serialize(.home(feedID: "for-you")), "/home/for-you")
        XCTAssertEqual(RouteParser.parse("/home/modules"), .home(feedID: "modules"))
        for mode in HomeMode.allCases {
            let route = AppRoute.home(feedID: mode.rawValue)
            XCTAssertEqual(RouteParser.parse(RouteSerializer.serialize(route)), route)
        }
        // A custom feed id round-trips as a Home route: Home IS the feed.
        let customID = "550e8400-e29b-41d4-a716-446655440000"
        XCTAssertEqual(RouteParser.parse("/home/" + customID), .home(feedID: customID))
        XCTAssertEqual(RouteSerializer.serialize(.home(feedID: customID)), "/home/" + customID)
    }

    func testHomeGreetingUsesClockAndProfileName() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let afternoon = calendar.date(from: DateComponents(year: 2026, month: 10, day: 27, hour: 15))!
        XCTAssertEqual(HomeGreeting.line(for: afternoon, calendar: calendar), "Good afternoon,")
        XCTAssertEqual(HomeGreeting.symbol(for: afternoon, calendar: calendar), "sun.max.fill")
        let morning = calendar.date(from: DateComponents(year: 2026, month: 10, day: 27, hour: 8))!
        XCTAssertEqual(HomeGreeting.line(for: morning, calendar: calendar), "Good morning,")
        XCTAssertEqual(HomeGreeting.name(displayName: "Andrei Milea", handle: "andrei"), "Andrei")
        XCTAssertEqual(HomeGreeting.name(displayName: "  ", handle: "@modula"), "modula")
        XCTAssertEqual(HomeGreeting.name(displayName: nil, handle: nil), "there")
        XCTAssertFalse(HomeGreeting.dateChip(afternoon, locale: Locale(identifier: "en_GB")).isEmpty)
    }

    func testHomeFeedSwitcherSegments() {
        // Derived from HomeMode, in Home order, keyed by feed id — the
        // switcher renders this list, it never hardcodes the three modes.
        XCTAssertEqual(HomeFeedSegment.all.map(\.id), ["following", "for-you", "modules"])
        XCTAssertEqual(HomeFeedSegment.all.compactMap(\.mode), HomeMode.allCases)
        XCTAssertEqual(HomeFeedSegment.all.map(\.title), ["Following", "For You", "Modules"])
        XCTAssertEqual(HomeFeedSegment(mode: .forYou).id, "for-you")
        XCTAssertEqual(HomeFeedSegment(mode: .modules).symbol, "shippingbox.fill")
        XCTAssertEqual(Set(HomeFeedSegment.all.map(\.id)).count, 3)
    }

    func testShellQuickTabSwipeSteps() {
        // The edge-loop swipe's step function (the minimised pill calls
        // `neighbour`, then `open`): Following -> For You -> Discover ->
        // Modules, no wrap-around at either end.
        XCTAssertEqual(ShellQuickTab.following.neighbour(1), .forYou)
        XCTAssertEqual(ShellQuickTab.forYou.neighbour(1), .discover)
        XCTAssertEqual(ShellQuickTab.discover.neighbour(1), .modules)
        XCTAssertNil(ShellQuickTab.modules.neighbour(1))
        XCTAssertNil(ShellQuickTab.following.neighbour(-1))
        XCTAssertEqual(ShellQuickTab.modules.neighbour(-1), .discover)
        XCTAssertEqual(ShellQuickTab.current(.home(feedID: "following")), .following)
        XCTAssertEqual(ShellQuickTab.current(.home(feedID: "for-you")), .forYou)
        XCTAssertEqual(ShellQuickTab.current(.discover(.trending)), .discover)
        // The strip's Modules is the Product Hub, not the Home Modules
        // feed: on .home("modules") the strip shows no selected thumb.
        XCTAssertEqual(ShellQuickTab.current(.productHub(.featured)), .modules)
        XCTAssertNil(ShellQuickTab.current(.home(feedID: "modules")))
    }

    func testHomeFeedSegmentNeighbourSteps() {
        // The collapsed feed pill's swipe: Following -> For You -> Modules, no wrap-around.
        XCTAssertEqual(HomeFeedSegment(mode: .following).neighbour(1)?.feedID, "for-you")
        XCTAssertEqual(HomeFeedSegment(mode: .forYou).neighbour(1)?.feedID, "modules")
        XCTAssertNil(HomeFeedSegment(mode: .modules).neighbour(1))
        XCTAssertNil(HomeFeedSegment(mode: .following).neighbour(-1))
        XCTAssertEqual(HomeFeedSegment(mode: .modules).neighbour(-1)?.feedID, "for-you")
        XCTAssertEqual(HomeFeedSegment(mode: .forYou).neighbour(-1)?.feedID, "following")
    }

    func testHomeFeedSegmentsIncludePinnedFeeds() {
        // The switcher list: the three Home modes first, then pinned feeds
        // in pin order, then Video when it is in My Feeds but unpinned.
        let custom = ModulaFeed(id: "550e8400-e29b-41d4-a716-446655440000", title: "Game Dev", description: "", icon: nil, kind: .topic, author: "andrei", likeCount: 0, liked: false, installCount: nil, pinned: true, installed: true)
        let video = ModulaFeed(id: "video", title: "Video", description: "", icon: nil, kind: .video, author: "Modula", likeCount: 0, liked: false, installCount: nil, pinned: false, installed: true)
        let segments = HomeFeedSegment.allSegments(feeds: [video, custom])
        XCTAssertEqual(segments.map(\.id), ["following", "for-you", "modules", "550e8400-e29b-41d4-a716-446655440000", "video"])
        XCTAssertEqual(segments[3].title, "Game Dev")
        // Pinned Video stays in pin order, not appended twice.
        let pinnedVideo = ModulaFeed(id: "video", title: "Video", description: "", icon: nil, kind: .video, author: "Modula", likeCount: 0, liked: false, installCount: nil, pinned: true, installed: true)
        XCTAssertEqual(HomeFeedSegment.allSegments(feeds: [pinnedVideo]).map(\.id), ["following", "for-you", "modules", "video"])
        // No feeds loaded: the three modes, so the bar is never empty.
        XCTAssertEqual(HomeFeedSegment.allSegments(feeds: []).map(\.id), ["following", "for-you", "modules"])
    }

    func testAccessoryHasNoQuickTabsPage() {
        // The tab-bar accessory no longer duplicates the feed switch: three
        // pages (Tools / Modules / Quick), and every route opens on Tools.
        XCTAssertEqual(ShellAccessoryHost.pageTitles, ["Tools", "Modules", "Quick"])
        XCTAssertEqual(ShellAccessoryHost.defaultPage(for: .home(feedID: "following")), 0)
        XCTAssertEqual(ShellAccessoryHost.defaultPage(for: .home(feedID: "for-you")), 0)
        XCTAssertEqual(ShellAccessoryHost.defaultPage(for: .discover(.trending)), 0)
        XCTAssertEqual(ShellAccessoryHost.defaultPage(for: .productHub(.featured)), 0)
        XCTAssertEqual(ShellAccessoryHost.defaultPage(for: .search(.root(nil))), 0)
    }

    func testHomeModeApiQueryValues() {
        XCTAssertEqual(HomeMode.following.apiQueryValue, "following")
        XCTAssertEqual(HomeMode.forYou.apiQueryValue, "forYou")
        XCTAssertEqual(HomeMode.modules.apiQueryValue, "modules")
        XCTAssertTrue(HomeMode.following.requiresAuth)
        XCTAssertFalse(HomeMode.forYou.requiresAuth)
    }

    func testDecodeSocialPostDto() throws {
        let json: JSONValue = .object([
            "items": .array([
                .object([
                    "id": .string("post-1"),
                    "createdAt": .string("2026-09-16T12:00:00.000Z"),
                    "feed": .string("forYou"),
                    "text": .string("Hello from Modula"),
                    "kind": .string("text"),
                    "liked": .bool(true),
                    "saved": .bool(false),
                    "reposted": .bool(false),
                    "viewerReaction": .string("like"),
                    "likeCount": .number(12),
                    "replyCount": .number(3),
                    "repostCount": .number(1),
                    "quoteCount": .number(0),
                    "reactionCount": .number(12),
                    "author": .object([
                        "id": .string("acct-1"),
                        "handle": .string("ada"),
                        "displayName": .string("Ada Lovelace"),
                        "avatarUrl": .string("https://cdn.example/ada.png")
                    ]),
                    "media": .array([
                        .object([
                            "id": .string("m1"),
                            "kind": .string("image"),
                            "url": .string("https://cdn.example/photo.jpg"),
                            "altText": .string("Circuit board")
                        ])
                    ]),
                    "link": .object([
                        "url": .string("https://modula.digital"),
                        "title": .string("Modula"),
                        "domain": .string("modula.digital")
                    ]),
                    "module": .object([
                        "id": .string("digital.modula.vault-notes"),
                        "name": .string("Vault Notes"),
                        "status": .string("available")
                    ])
                ])
            ]),
            "nextCursor": .string("cursor-abc"),
            "hasMore": .bool(true),
            "rankingVersion": .string("ranking-v1")
        ])
        let page = SocialPayloadDecoder.homePage(from: json)
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.nextCursor, "cursor-abc")
        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(page.rankingVersion, "ranking-v1")
        let post = try XCTUnwrap(page.items.first)
        XCTAssertEqual(post.id, "post-1")
        XCTAssertEqual(post.text, "Hello from Modula")
        XCTAssertEqual(post.kind, .text)
        XCTAssertTrue(post.liked)
        XCTAssertEqual(post.viewerReaction, .like)
        XCTAssertEqual(post.likeCount, 12)
        XCTAssertEqual(post.author?.handle, "ada")
        XCTAssertEqual(post.media.count, 1)
        XCTAssertEqual(post.link?.domain, "modula.digital")
        XCTAssertEqual(post.module?.id, "digital.modula.vault-notes")
    }

    func testRankingVersionParse() {
        let page = SocialPayloadDecoder.homePage(from: .object([
            "items": .array([]),
            "ranking_version": .string("following-graph-v1"),
            "has_more": .bool(false)
        ]))
        XCTAssertEqual(page.rankingVersion, "following-graph-v1")
        XCTAssertFalse(page.hasMore)
    }

    @MainActor
    func testChromePolicyHome() {
        let policy = ShellChromePolicy.policy(for: .home(feedID: "for-you"))
        XCTAssertTrue(policy.bottomBarVisible)
        XCTAssertTrue(policy.contextRailVisible)
        XCTAssertTrue(policy.shellAccessoryVisible)
        XCTAssertFalse(policy.showsBack)
        let config = ShellAccessoryConfiguration.configuration(for: .home(feedID: "following"), activity: nil, signedIn: true)
        XCTAssertEqual(config.title, "Tools")
        XCTAssertEqual(config.actions.map(\.id), ["feeds", "summary", "refresh"])
        XCTAssertFalse(config.showsSearch)
        XCTAssertFalse(config.showsMore)
    }

    func testProgressiveHeaderProgressClamp() {
        XCTAssertEqual(ModulaScrollProgress.clamp(-1), 0)
        XCTAssertEqual(ModulaScrollProgress.clamp(0), 0)
        XCTAssertEqual(ModulaScrollProgress.clamp(0.5), 0.5)
        XCTAssertEqual(ModulaScrollProgress.clamp(2), 1)
        XCTAssertEqual(ModulaScrollProgress.progress(offsetY: 0), 0)
        XCTAssertEqual(ModulaScrollProgress.progress(offsetY: 28, collapseDistance: 56), 0.5)
        XCTAssertEqual(ModulaScrollProgress.progress(offsetY: 120, collapseDistance: 56), 1)
        let path = ModulaScrollProgress.softEdgePathLabel
        XCTAssertTrue(path == "native-soft-edge" || path == "fallback-masked-material")
    }

    func testFeedSummaryAggregate() {
        let posts = [
            SocialPost(
                id: "1", author: SocialAuthor(id: "a", handle: "a", displayName: "Ada", avatarURL: nil),
                createdAt: Date(), editedAt: nil, feed: "forYou", text: "Hi", kind: .text,
                visibility: .public, audience: nil, media: [], link: nil, module: nil, glowColour: nil,
                engagement: PostEngagement(
                    liked: false, saved: false, reposted: false, viewerReaction: nil,
                    likeCount: 2, replyCount: 1, repostCount: 0, quoteCount: 0, reactionCount: 0
                )
            ),
            SocialPost(
                id: "2", author: SocialAuthor(id: "b", handle: "b", displayName: "Ben", avatarURL: nil),
                createdAt: Date(), editedAt: nil, feed: "forYou", text: "Yo", kind: .media,
                visibility: .public, audience: nil,
                media: [SocialPostMedia(id: "m", url: nil, altText: "x", kind: "image", aspectRatio: nil)],
                link: nil, module: nil, glowColour: nil,
                engagement: PostEngagement(
                    liked: false, saved: false, reposted: false, viewerReaction: nil,
                    likeCount: 3, replyCount: 0, repostCount: 0, quoteCount: 0, reactionCount: 0
                )
            )
        ]
        let summary = FeedSummary.aggregate(from: posts, rankingVersion: "ranking-v1")
        XCTAssertEqual(summary.source, .aggregate)
        XCTAssertEqual(summary.postCount, 2)
        XCTAssertEqual(summary.likeCount, 5)
        XCTAssertEqual(summary.mediaCount, 1)
        XCTAssertEqual(summary.rankingVersion, "ranking-v1")
        XCTAssertFalse(summary.highlights.isEmpty)
    }
}
