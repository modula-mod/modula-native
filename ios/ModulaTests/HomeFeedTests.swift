import UIKit
import XCTest
@testable import Modula

final class HomeFeedTests: XCTestCase {
    func testHomeRoutesRoundTrip() {
        // The route carries a feed id, not a mode: any feed id round-trips,
        // and the three Home modes keep their old deep links.
        XCTAssertEqual(RouteParser.parse("/home"), .home("following"))
        XCTAssertEqual(RouteSerializer.serialize(.home("following")), "/home/following")
        XCTAssertEqual(RouteParser.parse("/home/for-you"), .home("for-you"))
        XCTAssertEqual(RouteSerializer.serialize(.home("for-you")), "/home/for-you")
        XCTAssertEqual(RouteParser.parse("/home/modules"), .home("modules"))
        XCTAssertEqual(RouteParser.parse("/home/video"), .home("video"))
        XCTAssertEqual(RouteSerializer.serialize(.home("video")), "/home/video")
        XCTAssertEqual(RouteParser.parse("/home/week-summary"), .home("week-summary"))
        for feedID in ["following", "for-you", "modules", "video", "discover", "week-summary"] {
            let route = AppRoute.home(feedID)
            XCTAssertEqual(RouteParser.parse(RouteSerializer.serialize(route)), route)
        }
        // A custom feed id round-trips as a Home route: Home IS the feed.
        let customID = "550e8400-e29b-41d4-a716-446655440000"
        XCTAssertEqual(RouteParser.parse("/home/" + customID), .home(customID))
        XCTAssertEqual(RouteSerializer.serialize(.home(customID)), "/home/" + customID)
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

    func testHomeFeedSegmentUnloadedTitles() {
        // Before the feed list loads, the segment is built from the feed id
        // itself: the six built-ins carry their static titles/symbols, so a
        // deep-linked Video feed is Video — never a duplicated For You.
        XCTAssertEqual(HomeFeedSegment.unloaded(id: "video").title, "Video")
        XCTAssertEqual(HomeFeedSegment.unloaded(id: "video").symbol, "play.rectangle")
        XCTAssertEqual(HomeFeedSegment.unloaded(id: "discover").title, "Discover")
        XCTAssertEqual(HomeFeedSegment.unloaded(id: "discover").symbol, "safari")
        XCTAssertEqual(HomeFeedSegment.unloaded(id: "week-summary").title, "Week Summary")
        XCTAssertEqual(HomeFeedSegment.unloaded(id: "week-summary").symbol, "safari")
        XCTAssertEqual(HomeFeedSegment.unloaded(id: "following").title, "Following")
        XCTAssertEqual(HomeFeedSegment.unloaded(id: "for-you").title, "For You")
        XCTAssertEqual(HomeFeedSegment.unloaded(id: "modules").title, "Modules")
        // An id that is not a built-in keeps its id as the title with the
        // generic symbol — still never another feed's segment.
        let unknown = HomeFeedSegment.unloaded(id: "some-feed")
        XCTAssertEqual(unknown.id, "some-feed")
        XCTAssertEqual(unknown.title, "some-feed")
        XCTAssertEqual(unknown.symbol, "rectangle.stack")
        XCTAssertNotEqual(unknown.title, "For You")
        // The unloaded Video segment is the Video segment, so the pill
        // swipe over the transient bar (launch + Video) steps to it.
        let switcherSegments = HomeFeedSegment.launch + [HomeFeedSegment.unloaded(id: "video")]
        XCTAssertEqual(Set(switcherSegments.map(\.id)).count, switcherSegments.count)
        XCTAssertEqual(HomeFeedSegment(mode: .modules).neighbour(1, in: switcherSegments)?.id, "video")
        XCTAssertEqual(HomeFeedSegment.unloaded(id: "video").neighbour(-1, in: switcherSegments)?.mode, .modules)
        XCTAssertNil(HomeFeedSegment.unloaded(id: "video").neighbour(1, in: switcherSegments))
    }

    func testHomeFeedSegmentMembership() {
        // The pin controls reflect segment membership, not the server pin:
        // a launch feed is a member while unpinned server-side, and a feed
        // the user unpinned is never a member — even when the server still
        // has it pinned.
        func feed(_ id: String, pinned: Bool) -> ModulaFeed {
            ModulaFeed(id: id, title: id, description: "", icon: nil, kind: .algorithmic,
                       author: "Modula", likeCount: 0, liked: false, installCount: nil,
                       pinned: pinned, installed: true)
        }
        let builtIns = ["following", "for-you", "modules", "video", "discover", "week-summary"]
            .map { feed($0, pinned: false) }
        XCTAssertTrue(HomeFeedSegment.isMember(feed("video", pinned: false), in: builtIns, userUnpinned: []))
        XCTAssertTrue(HomeFeedSegment.isMember(feed("following", pinned: false), in: builtIns, userUnpinned: []))
        XCTAssertFalse(HomeFeedSegment.isMember(feed("video", pinned: false), in: builtIns, userUnpinned: ["video"]))
        XCTAssertFalse(HomeFeedSegment.isMember(feed("discover", pinned: false), in: builtIns, userUnpinned: []))
        XCTAssertTrue(HomeFeedSegment.isMember(feed("discover", pinned: true), in: builtIns, userUnpinned: []))
        XCTAssertFalse(HomeFeedSegment.isMember(feed("discover", pinned: true), in: builtIns, userUnpinned: ["discover"]))
        // Video joins only once the feed list confirms it exists.
        XCTAssertFalse(HomeFeedSegment.isMember(feed("video", pinned: false), in: [], userUnpinned: []))
    }

    func testHomeFeedSwitcherSegments() {
        // Before the feed list loads, the three Home modes, in Home order,
        // keyed by feed id — the switcher renders this list, it never
        // hardcodes the three modes.
        XCTAssertEqual(HomeFeedSegment.launch.map(\.id), ["following", "for-you", "modules"])
        XCTAssertEqual(HomeFeedSegment.launch.map(\.mode), HomeMode.allCases)
        XCTAssertEqual(HomeFeedSegment.launch.map(\.title), ["Following", "For You", "Modules"])
        XCTAssertEqual(HomeFeedSegment(mode: .forYou).id, "for-you")
        XCTAssertEqual(HomeFeedSegment(mode: .modules).symbol, "shippingbox.fill")
        XCTAssertEqual(Set(HomeFeedSegment.launch.map(\.id)).count, 3)
    }

    /// The server seeds no pins, so the launch segments are a client
    /// default: the three modes + Video once the feed list confirms Video
    /// exists. A pinned feed joins after them, in pin order; unpinning a
    /// launch feed drops it; unpinning everything falls back to For You.
    func testHomeFeedSegmentsFromPinnedFeeds() {
        func feed(_ id: String, title: String, pinned: Bool) -> ModulaFeed {
            ModulaFeed(id: id, title: title, description: "", icon: nil, kind: .algorithmic,
                       author: "Modula", likeCount: 0, liked: false, installCount: nil,
                       pinned: pinned, installed: true)
        }
        let builtIns = ["following", "for-you", "modules", "video", "discover", "week-summary"]
            .map { feed($0, title: $0, pinned: false) }
        XCTAssertEqual(
            HomeFeedSegment.segments(from: builtIns, userUnpinned: []).map(\.id),
            ["following", "for-you", "modules", "video"]
        )
        // Pinning Discover joins it after the launch set, in pin order.
        var withDiscover = builtIns
        withDiscover[4] = feed("discover", title: "discover", pinned: true)
        XCTAssertEqual(
            HomeFeedSegment.segments(from: withDiscover, userUnpinned: []).map(\.id),
            ["following", "for-you", "modules", "video", "discover"]
        )
        // Unpinning Video drops it; the modes stay.
        XCTAssertEqual(
            HomeFeedSegment.segments(from: builtIns, userUnpinned: ["video"]).map(\.id),
            ["following", "for-you", "modules"]
        )
        // Unpinning a mode drops that mode; the rest stay.
        XCTAssertEqual(
            HomeFeedSegment.segments(from: builtIns, userUnpinned: ["following"]).map(\.id),
            ["for-you", "modules", "video"]
        )
        // Unpinning everything falls back to For You alone.
        XCTAssertEqual(
            HomeFeedSegment.segments(from: builtIns, userUnpinned: ["following", "for-you", "modules", "video"]).map(\.id),
            ["for-you"]
        )
        // A pinned feed is never duplicated when it is also a launch feed.
        var pinnedVideo = builtIns
        pinnedVideo[3] = feed("video", title: "video", pinned: true)
        XCTAssertEqual(
            HomeFeedSegment.segments(from: pinnedVideo, userUnpinned: []).map(\.id),
            ["following", "for-you", "modules", "video"]
        )
        // A pinned feed the user unpinned stays out of the segments even
        // when the server still reports it pinned (e.g. pinned from
        // another device after the local unpin).
        var pinnedUnpinnedDiscover = builtIns
        pinnedUnpinnedDiscover[4] = feed("discover", title: "discover", pinned: true)
        XCTAssertEqual(
            HomeFeedSegment.segments(from: pinnedUnpinnedDiscover, userUnpinned: ["discover"]).map(\.id),
            ["following", "for-you", "modules", "video"]
        )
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
        XCTAssertEqual(ShellQuickTab.current(.home("following")), .following)
        XCTAssertEqual(ShellQuickTab.current(.home("for-you")), .forYou)
        XCTAssertEqual(ShellQuickTab.current(.discover(.trending)), .discover)
        // The strip's Modules is the Product Hub, not the Home Modules
        // feed: on .home("modules") the strip shows no selected thumb.
        XCTAssertEqual(ShellQuickTab.current(.productHub(.featured)), .modules)
        XCTAssertNil(ShellQuickTab.current(.home("modules")))
    }

    func testHomeFeedSegmentNeighbourSteps() {
        // The collapsed feed pill's swipe: Following -> For You -> Modules
        // -> Video, no wrap-around. The list is the launch segments plus
        // Video, as Home shows them.
        let segments = HomeFeedSegment.launch + [HomeFeedSegment.video]
        XCTAssertEqual(HomeFeedSegment(mode: .following).neighbour(1, in: segments)?.mode, .forYou)
        XCTAssertEqual(HomeFeedSegment(mode: .forYou).neighbour(1, in: segments)?.mode, .modules)
        XCTAssertEqual(HomeFeedSegment(mode: .modules).neighbour(1, in: segments)?.id, "video")
        XCTAssertNil(HomeFeedSegment.video.neighbour(1, in: segments))
        XCTAssertNil(HomeFeedSegment(mode: .following).neighbour(-1, in: segments))
        XCTAssertEqual(HomeFeedSegment(mode: .modules).neighbour(-1, in: segments)?.mode, .forYou)
        XCTAssertEqual(HomeFeedSegment(mode: .forYou).neighbour(-1, in: segments)?.mode, .following)
        XCTAssertEqual(HomeFeedSegment.video.neighbour(-1, in: segments)?.mode, .modules)
    }

    func testAccessoryHasNoQuickTabsPage() {
        // The tab-bar accessory no longer duplicates the feed switch: three
        // pages (Tools / Modules / Quick), and every route opens on Tools.
        XCTAssertEqual(ShellAccessoryHost.pageTitles, ["Tools", "Modules", "Quick"])
        XCTAssertEqual(ShellAccessoryHost.defaultPage(for: .home("following")), 0)
        XCTAssertEqual(ShellAccessoryHost.defaultPage(for: .home("for-you")), 0)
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
        let policy = ShellChromePolicy.policy(for: .home("for-you"))
        XCTAssertTrue(policy.bottomBarVisible)
        XCTAssertTrue(policy.contextRailVisible)
        XCTAssertTrue(policy.shellAccessoryVisible)
        XCTAssertFalse(policy.showsBack)
        let config = ShellAccessoryConfiguration.configuration(for: .home("following"), activity: nil, signedIn: true)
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

    func testQuantisedScrollOffsetStepsAndSaturates() {
        // Settings band: 4 pt steps inside, exact ends, nothing past them,
        // so root @State writes once per step and never while deep-scrolled.
        func q(_ y: CGFloat) -> CGFloat {
            ModulaScrollProgress.quantised(offsetY: y, step: 4, lower: -281, upper: 151)
        }
        XCTAssertEqual(q(0), 0)
        XCTAssertEqual(q(1.9), 0)
        XCTAssertEqual(q(2.1), 4)
        XCTAssertEqual(q(149), 148)
        XCTAssertEqual(q(151), 151)
        XCTAssertEqual(q(4_000), 151)
        XCTAssertEqual(q(-281), -281)
        XCTAssertEqual(q(-900), -281)
        // A whole deep scroll produces one value, not a write per frame.
        XCTAssertEqual(Set(stride(from: CGFloat(151), through: 3_000, by: 7).map(q)).count, 1)
        // Non-positive step degrades to a plain clamp.
        XCTAssertEqual(ModulaScrollProgress.quantised(offsetY: 33, step: 0, lower: 0, upper: 100), 33)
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

    /// A loaded feed may honestly be empty. Entry must not refetch it —
    /// or flash a skeleton over the empty state — and a failed feed keeps
    /// its Try Again instead of retrying itself on every switch back.
    func testOnlyAnIdleFeedLoadsItselfOnEntry() {
        XCTAssertTrue(HomeLoadState.idle.needsInitialLoad)
        for state in [HomeLoadState.loading, .loaded, .refreshing, .loadingMore, .failed("offline")] {
            XCTAssertFalse(state.needsInitialLoad, "\(state)")
        }
        XCTAssertTrue(FeedsLoadState.idle.needsInitialLoad)
        for state in [FeedsLoadState.loading, .loaded, .refreshing, .loadingMore, .failed("offline")] {
            XCTAssertFalse(state.needsInitialLoad, "\(state)")
        }
    }

    /// The briefing keeps the greeting's clock: at 03:11 the hero said
    /// "Good night" over a "Morning briefing".
    func testBriefingTitleFollowsTheGreetingClock() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func title(_ hour: Int) -> String {
            HomeBriefingCard.title(for: calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: hour))!,
                                   calendar: calendar)
        }
        XCTAssertEqual(title(3), "Night briefing")
        XCTAssertEqual(title(4), "Night briefing")
        XCTAssertEqual(title(5), "Morning briefing")
        XCTAssertEqual(title(11), "Morning briefing")
        XCTAssertEqual(title(12), "Afternoon briefing")
        XCTAssertEqual(title(16), "Afternoon briefing")
        XCTAssertEqual(title(17), "Evening briefing")
        XCTAssertEqual(title(21), "Evening briefing")
        XCTAssertEqual(title(22), "Night briefing")
    }

    /// The pre-folded matcher is the same match the per-post folding was:
    /// whole words and tags, case- and diacritic-insensitive, never a
    /// substring of a longer word.
    func testMutedWordMatcherKeepsWholeWordSemantics() {
        let matcher = ModulaMutedWords.Matcher(words: ["Café", "#Modula"])
        XCTAssertTrue(matcher.matches("a cafe, please"))
        XCTAssertTrue(matcher.matches("CAFÉ"))
        XCTAssertTrue(matcher.matches("shipping #modula today"))
        XCTAssertFalse(matcher.matches("cafeteria"))
        XCTAssertFalse(matcher.matches("modular"))
        XCTAssertFalse(matcher.matches(nil))
        XCTAssertFalse(matcher.matches(""))
        XCTAssertFalse(ModulaMutedWords.Matcher(words: []).matches("cafe"))
        XCTAssertEqual(ModulaMutedWords.matches("a cafe", words: ["Café"]), matcher.matches("a cafe"))
    }

    /// Find 32 pills: a real first name, never an empty pill.
    func testStoryPillNameIsTheFirstName() {
        XCTAssertEqual(HomeView.storyFirstName("Nicola Milea"), "Nicola")
        XCTAssertEqual(HomeView.storyFirstName("  Pip  "), "Pip")
        XCTAssertEqual(HomeView.storyFirstName(""), "Story")
        XCTAssertEqual(HomeView.storyFirstName("   "), "Story")
    }

    /// The folded tray's "+n" counts the real tray, not the three-avatar
    /// stack: many unseen people are not "+1", and one unseen person
    /// among many seen still leaves a route to the rest.
    func testFoldedStoryRemainderCountsTheWholeTray() {
        func group(_ id: String, _ ring: StoryRingState) -> StoryGroup {
            StoryGroup(id: id,
                       author: ConversationParticipant(id: id, handle: id, displayName: id, avatarURL: nil),
                       items: [], isOwn: false, reportedRing: ring, itemCount: 1)
        }
        let placeholder = group("add:me", .own)

        let many = HomeView.foldedStorySelection(
            from: [placeholder] + (1...10).map { group("u\($0)", .unseen) })
        XCTAssertEqual(many.stack.count, 3)
        XCTAssertEqual(many.pills.map(\.id), ["u1", "u2"])
        XCTAssertEqual(many.remainder, 8)

        let oneUnseen = HomeView.foldedStorySelection(
            from: [placeholder, group("u1", .unseen)] + (1...5).map { group("s\($0)", .seen) })
        XCTAssertEqual(oneUnseen.pills.map(\.id), ["u1"])
        XCTAssertEqual(oneUnseen.remainder, 5)

        let allSeen = HomeView.foldedStorySelection(from: (1...4).map { group("s\($0)", .seen) })
        XCTAssertEqual(allSeen.pills.count, 2)
        XCTAssertEqual(allSeen.remainder, 2)

        let everyoneFits = HomeView.foldedStorySelection(
            from: [placeholder, group("u1", .unseen), group("u2", .unseen)])
        XCTAssertEqual(everyoneFits.remainder, 0)
        XCTAssertEqual(HomeView.foldedStorySelection(from: [placeholder]).remainder, 0)
    }
}

// MARK: - Frameless feed post (2026-12-14)

/// The feed row's pure decisions: byline, reaction deduplication, content
/// completeness and audience naming. The visual shell itself is phone QA.
final class FramelessFeedPostPolicyTests: XCTestCase {
    private func attachment(_ id: String, _ kind: AttachmentKind) -> ModulaAttachment {
        ModulaAttachment(id: id, kind: kind, remoteURL: URL(string: "https://api.example.test/\(id)"))
    }

    func testBylineStacksOnlyAtAccessibilitySizes() {
        XCTAssertEqual(FramelessFeedPostPolicy.byline(isAccessibilitySize: false), .singleLine)
        XCTAssertEqual(FramelessFeedPostPolicy.byline(isAccessibilitySize: true), .stacked)
    }

    func testLoneHeartReactionNeedsNoSecondPill() {
        // The heart already carries the total; repeating it was the clutter
        // in Andrei's screenshot (heart, then a heart pill with the count).
        XCTAssertEqual(FramelessFeedPostPolicy.reactionCluster(count: 1, topEmojis: ["❤️"]), [])
        XCTAssertEqual(FramelessFeedPostPolicy.reactionCluster(count: 0, topEmojis: ["🔥"]), [])
        XCTAssertEqual(FramelessFeedPostPolicy.reactionCluster(count: 0, topEmojis: []), [])
    }

    func testMixedReactionsKeepTheirTopEmoji() {
        XCTAssertEqual(
            FramelessFeedPostPolicy.reactionCluster(count: 9, topEmojis: ["🔥", "❤️", "😂", "😮"]),
            ["🔥", "❤️", "😂"]
        )
        // A single non-heart reaction is still real information.
        XCTAssertEqual(FramelessFeedPostPolicy.reactionCluster(count: 2, topEmojis: ["🔥"]), ["🔥"])
    }

    func testAttachmentsMixedAfterPhotosAreNotDropped() {
        let content: [PostContentBlock] = [
            .image(.init(attachment: attachment("i1", .image))),
            .pdf(.init(attachment: attachment("p1", .pdf))),
            .audio(.init(attachment: attachment("a1", .audio))),
            .document(.init(attachment: attachment("d1", .document))),
            .link(.init(destination: URL(string: "https://example.test"), title: "T", description: nil, domain: "example.test", imageURL: nil, faviconURL: nil)),
        ]
        let remaining = FramelessFeedPostPolicy.remainingBlocks(content, hasMediaStage: true)
        XCTAssertEqual(remaining.map(\.id), Array(content.dropFirst()).map(\.id))
        // No media stage: everything renders through the remaining path.
        XCTAssertEqual(
            FramelessFeedPostPolicy.remainingBlocks(content, hasMediaStage: false).map(\.id),
            content.map(\.id)
        )
        XCTAssertTrue(FramelessFeedPostPolicy.remainingBlocks([], hasMediaStage: true).isEmpty)
    }

    func testEveryBlockKindSurvivesOnePathOrTheOther() {
        let kinds: [PostContentBlock] = [
            .image(.init(attachment: attachment("i", .image))),
            .imageGallery(.init(attachments: [attachment("g1", .image), attachment("g2", .image)])),
            .video(.init(attachment: attachment("v", .video))),
            .pdf(.init(attachment: attachment("p", .pdf))),
            .document(.init(attachment: attachment("d", .document))),
            .audio(.init(attachment: attachment("a", .audio))),
            .link(.init(destination: nil, title: "T", description: nil, domain: nil, imageURL: nil, faviconURL: nil)),
        ]
        for block in kinds {
            let inStage = block.isMediaFirst
            let remaining = FramelessFeedPostPolicy.remainingBlocks([block], hasMediaStage: inStage)
            XCTAssertTrue(inStage || remaining.map(\.id) == [block.id], "\(block.id) vanished")
        }
    }

    func testExtrasRenderOnceAndNeverVanish() {
        // PostBody carries poll/quote/note with text and any of the three.
        XCTAssertFalse(FramelessFeedPostPolicy.showsExtrasSeparately(hasText: true, hasPoll: true, hasQuote: false))
        XCTAssertFalse(FramelessFeedPostPolicy.showsExtrasSeparately(hasText: true, hasPoll: false, hasQuote: true))
        // Text plus only a shown community note (#758 x #760): PostBody
        // already carries the note, so extras must NOT print it again.
        XCTAssertFalse(FramelessFeedPostPolicy.showsExtrasSeparately(
            hasText: true, hasPoll: false, hasQuote: false, hasCommunityNote: true))
        // A note without text still renders, exactly once.
        XCTAssertTrue(FramelessFeedPostPolicy.showsExtrasSeparately(
            hasText: false, hasPoll: false, hasQuote: false, hasCommunityNote: true))
        XCTAssertTrue(FramelessFeedPostPolicy.showsExtrasSeparately(hasText: true, hasPoll: false, hasQuote: false))
        // Prefetch width is the avatar-offset media column.
        XCTAssertEqual(FramelessFeedPostPolicy.mediaWidth(rowWidth: 402),
                       402 - 2 * ModulaLayout.postBleedGutter - 16 - 44 - 10)
        XCTAssertTrue(FramelessFeedPostPolicy.showsExtrasSeparately(hasText: false, hasPoll: true, hasQuote: true))
    }

    func testMusicPlayerOnlyForLoneAudio() {
        let audio = PostContentBlock.audio(.init(attachment: attachment("a", .audio)))
        let pdf = PostContentBlock.pdf(.init(attachment: attachment("p", .pdf)))
        XCTAssertTrue(FramelessFeedPostPolicy.usesMusicPlayer([audio], hasMediaStage: false))
        XCTAssertFalse(FramelessFeedPostPolicy.usesMusicPlayer([audio, pdf], hasMediaStage: false))
        XCTAssertFalse(FramelessFeedPostPolicy.usesMusicPlayer([audio], hasMediaStage: true))
        XCTAssertFalse(FramelessFeedPostPolicy.usesMusicPlayer([pdf], hasMediaStage: false))
        XCTAssertFalse(FramelessFeedPostPolicy.usesMusicPlayer([], hasMediaStage: false))
    }

    func testAudienceNamedOnlyWhenRestricted() {
        XCTAssertEqual(FramelessFeedPostPolicy.audienceLabel(.followers), "Followers")
        XCTAssertEqual(FramelessFeedPostPolicy.audienceLabel(.private), "Private")
        XCTAssertNil(FramelessFeedPostPolicy.audienceLabel(.public))
        XCTAssertNil(FramelessFeedPostPolicy.audienceLabel(.unknown))
    }

    func testVideoProgressHasBackingAndNoRailClearance() {
        // No bottom fade in the feed, so the white time, track and mute need
        // a backing dark enough to read on bright video; and no action rail,
        // so the scrubber keeps only the small media inset, never the 66 pt
        // the detail rail still reserves.
        XCTAssertGreaterThanOrEqual(FramelessFeedPostPolicy.mediaControlBackingOpacity, 0.5)
        XCTAssertEqual(FramelessFeedPostPolicy.videoProgressInset, 8)
        XCTAssertLessThan(FramelessFeedPostPolicy.videoProgressInset, 66)
    }
}

// MARK: - Filter-proof starved paging (council session 2, Home only)

private actor FakeHomeRepository: HomeRepository {
    enum Outcome { case page(HomePage), failure }
    private var first: HomePage
    private var outcomes: [Outcome]
    private(set) var pageCalls = 0
    private var blocked = false
    private var refreshFails = false
    private var gate: CheckedContinuation<Void, Never>?

    init(first: HomePage, outcomes: [Outcome]) {
        self.first = first
        self.outcomes = outcomes
    }

    func setFirst(_ page: HomePage) { first = page }
    func failRefreshes() { refreshFails = true }
    func blockPages() { blocked = true }
    func releasePages() {
        blocked = false
        gate?.resume()
        gate = nil
    }

    func refresh(mode: HomeMode) async throws -> HomePage {
        if refreshFails { throw APIError.invalidResponse }
        return first
    }

    func page(mode: HomeMode, cursor: String?) async throws -> HomePage {
        pageCalls += 1
        if blocked {
            await withCheckedContinuation { gate = $0 }
        }
        guard !outcomes.isEmpty else {
            return HomePage(items: [], nextCursor: nil, hasMore: false, rankingVersion: nil)
        }
        switch outcomes.removeFirst() {
        case .page(let page): return page
        case .failure: throw APIError.invalidResponse
        }
    }

    func like(postID: SocialPostID) async throws {}
    func unlike(postID: SocialPostID) async throws {}
    func save(postID: SocialPostID) async throws {}
    func unsave(postID: SocialPostID) async throws {}
    func repost(postID: SocialPostID) async throws {}
    func unrepost(postID: SocialPostID) async throws {}
    func post(id: SocialPostID) async throws -> SocialPost { throw APIError.invalidResponse }
}

/// Set by a starved loop's first recount. The loop then runs
/// synchronously on the main actor until it suspends, so a test that
/// sees this set knows the loop has evaluated -- and, behind an
/// in-flight page, registered its wait -- before releasing the page.
@MainActor
private final class StarvedEvaluation { var ran = false }

@MainActor
final class HomeStarvedPagingTests: XCTestCase {
    private func post(_ id: String) -> SocialPost {
        SocialPost(
            id: id, author: SocialAuthor(id: "a", handle: "a", displayName: "Ada", avatarURL: nil),
            createdAt: Date(), editedAt: nil, feed: "forYou", text: id, kind: .text,
            visibility: .public, audience: nil, media: [], link: nil, module: nil, glowColour: nil,
            engagement: PostEngagement(
                liked: false, saved: false, reposted: false, viewerReaction: nil,
                likeCount: 0, replyCount: 0, repostCount: 0, quoteCount: 0, reactionCount: 0
            )
        )
    }

    private func page(_ ids: [String], cursor: String?) -> HomePage {
        HomePage(items: ids.map(post), nextCursor: cursor, hasMore: cursor != nil, rankingVersion: nil)
    }

    private func ids(_ prefix: String, _ range: Range<Int>) -> [String] { range.map { "\(prefix)\($0)" } }

    private func store(_ repository: FakeHomeRepository) async -> HomeStore {
        await storeWithPosts(repository).store
    }

    /// The same store with its shared post store, so a test can hide
    /// a row the way Hide / Not interested does.
    private func storeWithPosts(_ repository: FakeHomeRepository) async -> (store: HomeStore, posts: PostStateStore) {
        let posts = PostStateStore()
        let actions = PostActionController(
            client: GreenfieldClient(baseURL: URL(string: "https://example.invalid")),
            state: posts
        )
        let store = HomeStore(repository: repository, posts: posts, postActions: actions)
        await store.refresh(.forYou, signedIn: true)
        return (store, posts)
    }

    /// The view's recount in miniature: only "match" rows are visible.
    private func visible(_ store: HomeStore) -> @MainActor () -> Int {
        { store.state(for: .forYou).items.filter { $0.id.hasPrefix("match") }.count }
    }

    private func starvedTask(_ store: HomeStore, _ evaluation: StarvedEvaluation) -> Task<Void, Never> {
        Task {
            await store.loadMoreIfStarved(.forYou, filterKey: "f") {
                evaluation.ran = true
                return store.state(for: .forYou).items.filter { $0.id.hasPrefix("match") }.count
            }
        }
    }

    func testStarvedFeedLooksFurtherUntilRowsAreVisible() async {
        let repository = FakeHomeRepository(
            first: page(ids("p", 0..<30), cursor: "c1"),
            outcomes: [
                .page(page(ids("p", 30..<60), cursor: "c2")),
                .page(page(ids("match", 0..<3), cursor: "c3")),
                .page(page(ids("p", 60..<90), cursor: "c4"))
            ]
        )
        let store = await store(repository)
        await store.loadMoreIfStarved(.forYou, filterKey: "f", visibleCount: visible(store))
        let calls = await repository.pageCalls
        XCTAssertEqual(calls, 2, "stops as soon as the threshold is visible")
        XCTAssertFalse(store.starvedPagingExhausted(.forYou, filterKey: "f"))
    }

    func testBoundStopsAutomaticPagingAndManualStillFetchesOne() async {
        let repository = FakeHomeRepository(
            first: page(ids("p", 0..<30), cursor: "c1"),
            outcomes: (1...6).map { .page(page(ids("p", $0 * 30..<($0 + 1) * 30), cursor: "c\($0 + 1)")) }
        )
        let store = await store(repository)
        await store.loadMoreIfStarved(.forYou, filterKey: "f", visibleCount: visible(store))
        var calls = await repository.pageCalls
        XCTAssertEqual(calls, HomeStore.maxAutomaticStarvedPages)
        XCTAssertTrue(store.starvedPagingExhausted(.forYou, filterKey: "f"))
        // An exhausted filter state is never refetched automatically,
        // however often the view rebuilds.
        await store.loadMoreIfStarved(.forYou, filterKey: "f", visibleCount: visible(store))
        calls = await repository.pageCalls
        XCTAssertEqual(calls, HomeStore.maxAutomaticStarvedPages)
        // The person's own Load more is one page per tap.
        await store.loadMore(.forYou)
        calls = await repository.pageCalls
        XCTAssertEqual(calls, HomeStore.maxAutomaticStarvedPages + 1)
        // A different filter state earns its own budget.
        XCTAssertFalse(store.starvedPagingExhausted(.forYou, filterKey: "other"))
    }

    func testFullPageNeverFetches() async {
        let repository = FakeHomeRepository(
            first: page(ids("match", 0..<30), cursor: "c1"),
            outcomes: [.page(page(ids("p", 0..<30), cursor: "c2"))]
        )
        let store = await store(repository)
        await store.loadMoreIfStarved(.forYou, filterKey: "f", visibleCount: visible(store))
        let calls = await repository.pageCalls
        XCTAssertEqual(calls, 0)
    }

    func testFailureEndsTheAutomaticBudgetAtOnce() async {
        let repository = FakeHomeRepository(
            first: page(ids("p", 0..<30), cursor: "c1"),
            outcomes: [.failure, .page(page(ids("p", 30..<60), cursor: "c2"))]
        )
        let store = await store(repository)
        await store.loadMoreIfStarved(.forYou, filterKey: "f", visibleCount: visible(store))
        await store.loadMoreIfStarved(.forYou, filterKey: "f", visibleCount: visible(store))
        let calls = await repository.pageCalls
        XCTAssertEqual(calls, 1, "a failed attempt is not retried by a rebuild")
        XCTAssertTrue(store.starvedPagingExhausted(.forYou, filterKey: "f"))
        XCTAssertNotNil(store.state(for: .forYou).loadMoreError)
    }

    func testNonAdvancingCursorStops() async {
        let repository = FakeHomeRepository(
            first: page(ids("p", 0..<30), cursor: "c1"),
            outcomes: [.page(page(ids("p", 30..<60), cursor: "c1")),
                       .page(page(ids("p", 60..<90), cursor: "c1"))]
        )
        let store = await store(repository)
        await store.loadMoreIfStarved(.forYou, filterKey: "f", visibleCount: visible(store))
        let calls = await repository.pageCalls
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(store.starvedPagingExhausted(.forYou, filterKey: "f"))
    }

    func testRetentionCapHoldsUnderAStarvedFilter() async {
        // 140 retained + a starved page of 30: the cap trims the head,
        // the tail (and its server cursor) stays, and the recount that
        // decides whether to continue runs after the trim.
        let repository = FakeHomeRepository(
            first: page(ids("p", 0..<140), cursor: "c1"),
            outcomes: [.page(page(ids("p", 140..<170), cursor: nil))]
        )
        let store = await store(repository)
        await store.loadMoreIfStarved(.forYou, filterKey: "f", visibleCount: visible(store))
        let items = store.state(for: .forYou).items
        XCTAssertEqual(items.count, HomeStore.maxRetainedItemsPerMode)
        XCTAssertEqual(items.first?.id, "p20")
        XCTAssertEqual(items.last?.id, "p169")
    }

    func testInFlightPageDedupesRowAndStarvedTriggers() async {
        let repository = FakeHomeRepository(
            first: page(ids("p", 0..<30), cursor: "c1"),
            outcomes: [.page(page(ids("match", 0..<3), cursor: "c2"))]
        )
        let store = await store(repository)
        await repository.blockPages()
        let task = Task { await store.loadMoreIfStarved(.forYou, filterKey: "f", visibleCount: visible(store)) }
        while await repository.pageCalls == 0 { await Task.yield() }
        // The 8-from-end row finds `.loadingMore` already published
        // and starts nothing; a second starved call waits for the
        // same page instead of starting one of its own.
        let started = await store.loadMore(.forYou)
        XCTAssertFalse(started)
        let evaluation = StarvedEvaluation()
        let second = starvedTask(store, evaluation)
        while !evaluation.ran { await Task.yield() }
        var calls = await repository.pageCalls
        XCTAssertEqual(calls, 1)
        await repository.releasePages()
        await task.value
        await second.value
        calls = await repository.pageCalls
        XCTAssertEqual(calls, 1)
    }

    /// Review 6342148391, the reverse owner: the row's page is in
    /// flight first, the filter then starves the feed, and the page
    /// lands still starved. The starved loop must recount on that
    /// landing and fetch within its own 3-page budget, not leave the
    /// feed stalled with the row trigger off and no manual action.
    func testRowOwnedInFlightPageStillStarvedThenFetchesWithinBudget() async {
        let repository = FakeHomeRepository(
            first: page(ids("p", 0..<30), cursor: "c1"),
            outcomes: [
                // The row-owned page: advances, still no visible rows.
                .page(page(ids("p", 30..<60), cursor: "c2")),
                // The starved budget's three pages, none matching.
                .page(page(ids("p", 60..<90), cursor: "c3")),
                .page(page(ids("p", 90..<120), cursor: "c4")),
                .page(page(ids("p", 120..<150), cursor: "c5")),
                .page(page(ids("match", 0..<3), cursor: "c6"))
            ]
        )
        let store = await store(repository)
        await repository.blockPages()
        let row = Task { await store.loadMore(.forYou) }
        while await repository.pageCalls == 0 { await Task.yield() }
        // The filter changes mid-flight: the starved loop evaluates
        // behind the row's page and spends nothing yet.
        let evaluation = StarvedEvaluation()
        let starved = starvedTask(store, evaluation)
        while !evaluation.ran { await Task.yield() }
        var calls = await repository.pageCalls
        XCTAssertEqual(calls, 1)
        await repository.releasePages()
        _ = await row.value
        await starved.value
        calls = await repository.pageCalls
        XCTAssertEqual(calls, 1 + HomeStore.maxAutomaticStarvedPages,
                       "the row page plus exactly the starved budget, no more")
        XCTAssertTrue(store.starvedPagingExhausted(.forYou, filterKey: "f"))
        XCTAssertEqual(store.state(for: .forYou).nextCursor, "c5")
        // The manual action the exhausted budget reveals still works.
        await store.loadMore(.forYou)
        calls = await repository.pageCalls
        XCTAssertEqual(calls, 2 + HomeStore.maxAutomaticStarvedPages)
    }

    /// The same ordering when the row-owned page fails and display
    /// filtering leaves nothing visible: no automatic retry of the
    /// failed page, the budget ends so the empty branch's manual
    /// "Load more" shows, and that tap fetches one page.
    func testRowOwnedInFlightFailureKeepsManualAction() async {
        let repository = FakeHomeRepository(
            first: page(ids("p", 0..<30), cursor: "c1"),
            outcomes: [.failure, .page(page(ids("match", 0..<3), cursor: "c2"))]
        )
        let store = await store(repository)
        await repository.blockPages()
        let row = Task { await store.loadMore(.forYou) }
        while await repository.pageCalls == 0 { await Task.yield() }
        let evaluation = StarvedEvaluation()
        let starved = starvedTask(store, evaluation)
        while !evaluation.ran { await Task.yield() }
        await repository.releasePages()
        _ = await row.value
        await starved.value
        var calls = await repository.pageCalls
        XCTAssertEqual(calls, 1, "a failed in-flight page is not retried automatically")
        // Exactly the view's starvedLoadMore conditions for the empty
        // display branch: loaded, a cursor, and an ended budget.
        let state = store.state(for: .forYou)
        XCTAssertEqual(state.loadState, .loaded)
        XCTAssertEqual(state.nextCursor, "c1")
        XCTAssertNotNil(state.loadMoreError)
        XCTAssertTrue(store.starvedPagingExhausted(.forYou, filterKey: "f"))
        await store.loadMore(.forYou)
        calls = await repository.pageCalls
        XCTAssertEqual(calls, 2, "the person's own Load more fetches one page")
    }

    func testRefreshMidFetchDropsTheStaleStarvedPage() async {
        let repository = FakeHomeRepository(
            first: page(ids("p", 0..<30), cursor: "c1"),
            outcomes: [.page(page(ids("stale", 0..<30), cursor: "c2"))]
        )
        let store = await store(repository)
        await repository.blockPages()
        let task = Task { await store.loadMoreIfStarved(.forYou, filterKey: "f", visibleCount: visible(store)) }
        while await repository.pageCalls == 0 { await Task.yield() }
        await repository.setFirst(page(ids("fresh", 0..<5), cursor: "n1"))
        await store.refresh(.forYou, signedIn: true)
        await repository.releasePages()
        await task.value
        XCTAssertEqual(store.state(for: .forYou).items.map(\.id), ids("fresh", 0..<5))
        // The new generation has its own budget.
        XCTAssertFalse(store.starvedPagingExhausted(.forYou, filterKey: "f"))
    }

    /// Review 6342239816: a failed pull-to-refresh of a starved feed
    /// with content. The refresh bumps the generation before the
    /// request, so the exhausted budget's key changes and the manual
    /// "Load more" disappears, while lastRefresh (success only) does
    /// not move -- the old task id never reran the loop, the row
    /// trigger is off below the threshold, and the feed stalled with
    /// no escape. The refresh-completion epoch must move on the
    /// failure, which is what reruns the view's task, and that
    /// re-evaluation must page within the new generation's bound and
    /// then hand the manual action back.
    func testFailedRefreshOfExhaustedStarvedFeedReEvaluatesWithinBound() async {
        let repository = FakeHomeRepository(
            first: page(ids("p", 0..<30), cursor: "c1"),
            outcomes: (1...7).map { .page(page(ids("p", $0 * 30..<($0 + 1) * 30), cursor: "c\($0 + 1)")) }
        )
        let store = await store(repository)
        await store.loadMoreIfStarved(.forYou, filterKey: "f", visibleCount: visible(store))
        var calls = await repository.pageCalls
        XCTAssertEqual(calls, HomeStore.maxAutomaticStarvedPages)
        XCTAssertTrue(store.starvedPagingExhausted(.forYou, filterKey: "f"),
                      "the manual Load more is showing")
        let epochBefore = store.refreshCompletionEpoch(for: .forYou)
        let lastRefreshBefore = store.state(for: .forYou).lastRefresh
        XCTAssertNotNil(lastRefreshBefore)

        await repository.failRefreshes()
        await store.refresh(.forYou, signedIn: true)

        // The failure kept the content and cursor, cleared the page
        // error the Retry needs, and moved the budget to a new
        // generation, so the manual action is gone -- and lastRefresh
        // never moved, which is why it could not be the task key.
        let state = store.state(for: .forYou)
        XCTAssertEqual(state.loadState, .loaded)
        XCTAssertEqual(state.items.count, 120)
        XCTAssertEqual(state.nextCursor, "c4")
        XCTAssertNil(state.loadMoreError)
        XCTAssertEqual(state.lastRefresh, lastRefreshBefore)
        XCTAssertFalse(store.starvedPagingExhausted(.forYou, filterKey: "f"))
        XCTAssertEqual(store.refreshCompletionEpoch(for: .forYou), epochBefore + 1,
                       "a settled refresh bumps the epoch whether it succeeded or failed")

        // The rerun that epoch change triggers in the view: exactly
        // the new generation's bound, no more, then exhausted again
        // so the manual action returns -- and that tap still fetches.
        await store.loadMoreIfStarved(.forYou, filterKey: "f", visibleCount: visible(store))
        calls = await repository.pageCalls
        XCTAssertEqual(calls, 2 * HomeStore.maxAutomaticStarvedPages)
        XCTAssertTrue(store.starvedPagingExhausted(.forYou, filterKey: "f"))
        XCTAssertEqual(store.state(for: .forYou).nextCursor, "c7")
        await store.loadMore(.forYou)
        calls = await repository.pageCalls
        XCTAssertEqual(calls, 2 * HomeStore.maxAutomaticStarvedPages + 1,
                       "the person's own Load more fetches one page")
    }

    /// Review 6342323197: hiding a post starves the feed. Exactly
    /// three rows are visible, so the starved loop evaluates, sees
    /// the threshold met and exits with the budget unspent; Hide on
    /// one visible row then drops it from the mode state, loaded
    /// state and cursor preserved. Nothing in the old task id (feed,
    /// filter key, ready, refresh-completion epoch) moved, the row
    /// trigger is off below the threshold and the unspent budget hid
    /// the manual action, so the feed sat at two rows with a cursor
    /// until a filter change or a refresh. The per-mode removal
    /// epoch must move on that drop -- which is what reruns the
    /// view's task -- and the re-evaluation must page within the
    /// bound and then hand the manual action back.
    func testHidingARowBelowTheThresholdReEvaluatesWithinBound() async {
        let repository = FakeHomeRepository(
            first: page(ids("match", 0..<3) + ids("p", 0..<27), cursor: "c1"),
            outcomes: [
                .page(page(ids("p", 30..<60), cursor: "c2")),
                .page(page(ids("p", 60..<90), cursor: "c3")),
                .page(page(ids("p", 90..<120), cursor: "c4")),
                .page(page(ids("match", 3..<4), cursor: "c5"))
            ]
        )
        let (store, posts) = await storeWithPosts(repository)
        // At the threshold: the loop evaluates and spends nothing.
        await store.loadMoreIfStarved(.forYou, filterKey: "f", visibleCount: visible(store))
        var calls = await repository.pageCalls
        XCTAssertEqual(calls, 0)
        XCTAssertFalse(store.starvedPagingExhausted(.forYou, filterKey: "f"),
                       "an unspent budget, so no manual Load more is showing")

        // An engagement-only sync is not a removal and must not
        // rerun paging.
        let epochBefore = store.localRemovalEpoch(for: .forYou)
        posts.applyEngagement(postID: "match0") { $0.likeCount = 1 }
        store.syncVisibleEngagement()
        XCTAssertEqual(store.localRemovalEpoch(for: .forYou), epochBefore,
                       "a like catching up is not a local removal")

        // Hide, exactly as the view does it: hide locally, then sync.
        posts.hideLocally("match0")
        store.syncVisibleEngagement()

        let state = store.state(for: .forYou)
        XCTAssertEqual(state.loadState, .loaded)
        XCTAssertEqual(state.nextCursor, "c1")
        XCTAssertNil(state.loadMoreError)
        XCTAssertEqual(visible(store)(), 2, "below the threshold, with a cursor")
        XCTAssertFalse(store.starvedPagingExhausted(.forYou, filterKey: "f"))
        XCTAssertEqual(store.localRemovalEpoch(for: .forYou), epochBefore + 1,
                       "an actual drop bumps the epoch the task id carries")
        XCTAssertEqual(store.localRemovalEpoch(for: .following), 0,
                       "per mode: a removal here does not re-evaluate another feed")

        // The rerun that epoch change triggers in the view: exactly
        // the bound, no more, then exhausted so the manual action
        // shows -- and that tap still fetches. The pages themselves
        // bump no epoch, so a landing can never cancel the loop.
        await store.loadMoreIfStarved(.forYou, filterKey: "f", visibleCount: visible(store))
        calls = await repository.pageCalls
        XCTAssertEqual(calls, HomeStore.maxAutomaticStarvedPages)
        XCTAssertTrue(store.starvedPagingExhausted(.forYou, filterKey: "f"))
        XCTAssertEqual(store.state(for: .forYou).nextCursor, "c4")
        XCTAssertEqual(store.localRemovalEpoch(for: .forYou), epochBefore + 1,
                       "a page landing is not a local removal")
        await store.loadMore(.forYou)
        calls = await repository.pageCalls
        XCTAssertEqual(calls, HomeStore.maxAutomaticStarvedPages + 1,
                       "the person's own Load more fetches one page")
        XCTAssertEqual(visible(store)(), 3)
    }

    func testTriggerDistanceIsEarlierThanTheOldThree() {
        XCTAssertEqual(HomeStore.pagingTriggerDistance, 8)
        XCTAssertGreaterThan(HomeStore.pagingTriggerDistance, HomeStore.starvedVisibleThreshold)
    }
}

/// Andrei, 2026-12-16: Home's tabs the same like on profile. The
/// quiet presentation's measures are the identity shelf's, pinned
/// here so Home cannot drift back to the larger spread-out row or
/// shrink a target under the minimum touch size. Type, colour and
/// the plain trailing actions are view code the phone judges; these
/// are the numbers that code reads.
final class HomeQuietTextTabMetricsTests: XCTestCase {
    func testQuietTabsKeepTheIdentityMeasure() {
        XCTAssertEqual(ModulaQuietTextTabMetrics.tabSpacing, 18)
        XCTAssertEqual(ModulaQuietTextTabMetrics.minimumHeight, 48)
        XCTAssertEqual(ModulaQuietTextTabMetrics.underlineHeight, 3.5)
        XCTAssertEqual(ModulaQuietTextTabMetrics.rowSpacing, 12)
        XCTAssertEqual(ModulaQuietTextTabMetrics.actionSpacing, 4)
        XCTAssertEqual(ModulaQuietTextTabMetrics.actionContentSpacing, 3)
        XCTAssertEqual(ModulaQuietTextTabMetrics.actionHorizontalPadding, 6)
        XCTAssertEqual(ModulaQuietTextTabMetrics.hairlineHeight, 0.5)
        XCTAssertEqual(ModulaQuietTextTabMetrics.hairlineOpacity, 0.12)
    }

    func testQuietTabsAndActionsKeepAFullTouchTarget() {
        XCTAssertGreaterThanOrEqual(ModulaQuietTextTabMetrics.minimumHeight,
                                    ModulaLayout.minimumTouch)
        XCTAssertGreaterThanOrEqual(ModulaLayout.minimumTouch, 44)
    }

    /// The X-style underline slides between words on one shared
    /// spring, and lands at once under Reduce Motion. The spring
    /// stays critically-ish damped so the capsule never wobbles
    /// past the word, and the press dip stays subtle.
    func testQuietUnderlineTravelsUnlessMotionIsReduced() {
        XCTAssertTrue(ModulaQuietTextTabMetrics.indicatorTravels(reduceMotion: false))
        XCTAssertFalse(ModulaQuietTextTabMetrics.indicatorTravels(reduceMotion: true))
        XCTAssertGreaterThan(ModulaQuietTextTabMetrics.indicatorSpringResponse, 0)
        XCTAssertGreaterThanOrEqual(ModulaQuietTextTabMetrics.indicatorSpringDamping, 0.75)
        XCTAssertLessThanOrEqual(ModulaQuietTextTabMetrics.indicatorSpringDamping, 1)
        XCTAssertGreaterThan(ModulaQuietTextTabMetrics.pressedScale, 0.9)
        XCTAssertLessThan(ModulaQuietTextTabMetrics.pressedScale, 1)
    }

    /// Home's quiet feeds and the identity shelf draw the same
    /// underline and the same spacing, from the shared metrics.
    func testIdentityShelfSharesTheQuietUnderline() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let identity = try String(
            contentsOf: root.appendingPathComponent("Modula/Features/Profile/ProfileContentTabs.swift"),
            encoding: .utf8)
        let shared = try String(
            contentsOf: root.appendingPathComponent("Modula/DesignSystem/AdvancedInteraction/ModulaTabsAndSpaces.swift"),
            encoding: .utf8)
        XCTAssertTrue(identity.contains("ModulaQuietTextTabIndicator(color: accent)"))
        XCTAssertTrue(shared.contains("ModulaQuietTextTabIndicator(color: palette.accent)"))
        XCTAssertTrue(identity.contains("HStack(spacing: ModulaQuietTextTabMetrics.tabSpacing)"))
        XCTAssertFalse(identity.contains(".frame(height: 3.5)"))
    }
}

/// Andrei, 2026-12-16 21:03: swipe down from the stories and they
/// open like cards, morphing like liquid. These pin the pure
/// decisions -- which finger the morph may ever claim, where a
/// released drag settles, the one geometry between circle and
/// card, and what media a card may call a preview. Whether the
/// finger feels right is his phone's verdict, not a test's.
final class StoriesLiquidMorphTests: XCTestCase {
    private func decision(_ x: CGFloat, _ y: CGFloat, expanded: Bool = false,
                          current: StoriesLiquidMorph.Decision = .undecided) -> StoriesLiquidMorph.Decision {
        StoriesLiquidMorph.decision(translation: CGSize(width: x, height: y),
                                    wasExpanded: expanded, current: current)
    }

    func testOnlyAClearlyVerticalDragInTheMorphDirectionIsClaimed() {
        // Still deciding while the finger has barely moved.
        XCTAssertEqual(decision(0, 10), .undecided)
        XCTAssertEqual(decision(6, 17), .undecided)
        // Deliberate and vertical, in the one direction that can
        // mean the morph from each settled state.
        XCTAssertEqual(decision(0, 18), .claimed)
        XCTAssertEqual(decision(9, 30), .claimed)
        XCTAssertEqual(decision(-9, -30, expanded: true), .claimed)
        // Sideways is the rail's, at once and for the whole finger.
        XCTAssertEqual(decision(12, 4), .rejected)
        XCTAssertEqual(decision(-40, 20), .rejected)
        // Every diagonal is scrolling's.
        XCTAssertEqual(decision(16, 24), .rejected)
        XCTAssertEqual(decision(20, 20), .rejected)
        // Wrong direction: up from the circles scrolls the feed,
        // down from the cards is the feed's and refresh's again.
        XCTAssertEqual(decision(0, -40), .rejected)
        XCTAssertEqual(decision(0, 40, expanded: true), .rejected)
        // One decision per finger, never revisited.
        XCTAssertEqual(decision(60, 60, current: .claimed), .claimed)
        XCTAssertEqual(decision(0, 90, current: .rejected), .rejected)
    }

    func testProgressFollowsTheFingerAndRestsAtBothEnds() {
        XCTAssertEqual(StoriesLiquidMorph.progress(translationY: 18, wasExpanded: false), 0)
        XCTAssertEqual(StoriesLiquidMorph.progress(translationY: 18 + 66, wasExpanded: false), 0.5)
        XCTAssertEqual(StoriesLiquidMorph.progress(translationY: 400, wasExpanded: false), 1)
        // Reversing past the start rests at the circles, never below.
        XCTAssertEqual(StoriesLiquidMorph.progress(translationY: -80, wasExpanded: false), 0)
        XCTAssertEqual(StoriesLiquidMorph.progress(translationY: -18 - 66, wasExpanded: true), 0.5)
        XCTAssertEqual(StoriesLiquidMorph.progress(translationY: -400, wasExpanded: true), 0)
        XCTAssertEqual(StoriesLiquidMorph.progress(translationY: 80, wasExpanded: true), 1)
    }

    func testSettleNeedsCommitOrAFlickAndCancellationChangesNothing() {
        // A drag left in the middle returns to where it started.
        XCTAssertFalse(StoriesLiquidMorph.settlesExpanded(progress: 0.3, velocityY: 0, wasExpanded: false))
        XCTAssertTrue(StoriesLiquidMorph.settlesExpanded(progress: 0.7, velocityY: 0, wasExpanded: true))
        XCTAssertTrue(StoriesLiquidMorph.settlesExpanded(progress: 0.42, velocityY: 0, wasExpanded: false))
        XCTAssertFalse(StoriesLiquidMorph.settlesExpanded(progress: 0.57, velocityY: 0, wasExpanded: true))
        // A clear flick wins in its own direction, even short.
        XCTAssertTrue(StoriesLiquidMorph.settlesExpanded(progress: 0.1, velocityY: 900, wasExpanded: false))
        XCTAssertFalse(StoriesLiquidMorph.settlesExpanded(progress: 0.9, velocityY: -900, wasExpanded: true))
        // A slow release is not a flick.
        XCTAssertFalse(StoriesLiquidMorph.settlesExpanded(progress: 0.1, velocityY: 300, wasExpanded: false))
        // Cancelled never commits, however far or fast.
        XCTAssertFalse(StoriesLiquidMorph.settlesExpanded(progress: 1, velocityY: 2000,
                                                           wasExpanded: false, cancelled: true))
        XCTAssertTrue(StoriesLiquidMorph.settlesExpanded(progress: 0, velocityY: -2000,
                                                          wasExpanded: true, cancelled: true))
    }

    func testOneGeometryBetweenCircleAndCard() {
        let circle = StoriesLiquidMorph.geometry(progress: 0, labelHeight: 16)
        XCTAssertEqual(circle.bodyWidth, 66)
        XCTAssertEqual(circle.bodyHeight, 66)
        XCTAssertEqual(circle.cornerRadius, 33)
        XCTAssertEqual(circle.avatarSize, 56)
        XCTAssertEqual(circle.cellHeight, 66 + 5 + 16)

        let card = StoriesLiquidMorph.geometry(progress: 1, labelHeight: 16)
        XCTAssertEqual(card.cellWidth, 120)
        XCTAssertEqual(card.cellHeight, 176)
        XCTAssertEqual(card.bodyWidth, 120)
        XCTAssertEqual(card.bodyHeight, 176)
        XCTAssertEqual(card.cornerRadius, 20)
        XCTAssertEqual(card.avatarSize, 38)
        // The avatar ends in the top leading corner, the name
        // inside the card above its subtitle.
        XCTAssertLessThan(card.avatarCenter.x, card.cellWidth / 2)
        XCTAssertLessThan(card.avatarCenter.y, 40)
        XCTAssertLessThan(card.nameCenterY, card.subtitleCenterY)
        XCTAssertLessThan(card.subtitleCenterY, card.cellHeight)

        // Continuous, never a swap: every measure is between its
        // ends halfway, and the row only ever grows on the way out.
        var previous: CGFloat = 0
        for step in 0...10 {
            let g = StoriesLiquidMorph.geometry(progress: CGFloat(step) / 10, labelHeight: 16)
            XCTAssertGreaterThanOrEqual(g.cellHeight, previous)
            XCTAssertLessThanOrEqual(g.cornerRadius, g.bodyWidth / 2)
            previous = g.cellHeight
        }
        let half = StoriesLiquidMorph.geometry(progress: 0.5, labelHeight: 16)
        XCTAssertGreaterThan(half.bodyHeight, circle.bodyHeight)
        XCTAssertLessThan(half.bodyHeight, card.bodyHeight)
        XCTAssertGreaterThan(half.avatarSize, card.avatarSize)
        XCTAssertLessThan(half.avatarSize, circle.avatarSize)

        // Accessibility text gets a taller row at both ends.
        XCTAssertGreaterThan(StoriesLiquidMorph.geometry(progress: 0, labelHeight: 30).cellHeight,
                             circle.cellHeight)
        XCTAssertGreaterThan(StoriesLiquidMorph.geometry(progress: 1, labelHeight: 30).cellHeight,
                             card.cellHeight)
        // Out-of-range progress rests at the nearest end.
        XCTAssertEqual(StoriesLiquidMorph.geometry(progress: 2, labelHeight: 16), card)
        XCTAssertEqual(StoriesLiquidMorph.geometry(progress: -1, labelHeight: 16), circle)
    }

    /// Andrei, 2026-12-17: "The plus must go in the middle when
    /// expanding." Exact centre of the expanded card body at
    /// progress 1, the circle's corner badge at 0, and a
    /// continuous path between -- at accessibility label heights
    /// too, because the card is taller there.
    func testPlusTravelsFromCornerToExactCardCentre() {
        for label: CGFloat in [16, 30] {
            let circle = StoriesLiquidMorph.geometry(progress: 0, labelHeight: label)
            XCTAssertEqual(circle.plusCenter, CGPoint(x: 57, y: 57))
            let card = StoriesLiquidMorph.geometry(progress: 1, labelHeight: label)
            XCTAssertEqual(card.plusCenter, card.bodyCenter)
            XCTAssertEqual(card.plusCenter.x, card.cellWidth / 2)
            XCTAssertEqual(card.plusCenter.y, card.cellHeight / 2)
            // The badge clears the name at the foot.
            XCTAssertLessThan(card.plusCenter.y + card.plusSize / 2, card.nameCenterY - label / 2)
            var previous = circle.plusCenter
            for step in 1...20 {
                let g = StoriesLiquidMorph.geometry(progress: CGFloat(step) / 20, labelHeight: label)
                // Never a jump: each twentieth moves a few points.
                XCTAssertLessThan(abs(g.plusCenter.x - previous.x), 4)
                XCTAssertLessThan(abs(g.plusCenter.y - previous.y), 6)
                // The body never outgrows the row that reserves it.
                XCTAssertLessThanOrEqual(g.bodyHeight, g.cellHeight)
                previous = g.plusCenter
            }
            XCTAssertEqual(previous, card.plusCenter)
        }
    }

    /// A previewless card makes the avatar the subject instead of
    /// drawing it twice; your own card keeps the centre for the
    /// plus. Both placements share the resting circle exactly.
    func testHeroAvatarIsTheOneCentredMark() {
        let heroCircle = StoriesLiquidMorph.geometry(progress: 0, labelHeight: 16, avatar: .hero)
        let cornerCircle = StoriesLiquidMorph.geometry(progress: 0, labelHeight: 16)
        XCTAssertEqual(heroCircle.avatarCenter, cornerCircle.avatarCenter)
        XCTAssertEqual(heroCircle.avatarSize, cornerCircle.avatarSize)
        let hero = StoriesLiquidMorph.geometry(progress: 1, labelHeight: 16, avatar: .hero)
        XCTAssertEqual(hero.avatarCenter.x, hero.cellWidth / 2)
        XCTAssertGreaterThan(hero.avatarSize, cornerCircle.avatarSize)
        XCTAssertLessThan(hero.avatarCenter.y + hero.avatarSize / 2, hero.nameCenterY - 8)
        // Placement never changes the row's height or the plus.
        let corner = StoriesLiquidMorph.geometry(progress: 1, labelHeight: 16)
        XCTAssertEqual(hero.cellHeight, corner.cellHeight)
        XCTAssertEqual(hero.plusCenter, corner.plusCenter)
    }

    /// The card ground is opaque from the first movement, so
    /// no frame of the morph can composite the resting state
    /// through a translucent card (the dark-mode flash Andrei
    /// filmed on 2026-12-18). The window is the one `cardBody`
    /// uses: full by 5% of the travel, in both directions --
    /// the same fade read backwards is the minimise.
    func testCardGroundIsOpaqueFromTheFirstMovement() {
        XCTAssertEqual(StoriesLiquidMorph.fade(0, from: 0, to: 0.05), 0)
        XCTAssertEqual(StoriesLiquidMorph.fade(0.05, from: 0, to: 0.05), 1)
        XCTAssertEqual(StoriesLiquidMorph.fade(0.5, from: 0, to: 0.05), 1)
        XCTAssertEqual(StoriesLiquidMorph.fade(1, from: 0, to: 0.05), 1)
        // The decoration may still take its time; it fades over
        // the solid ground, never instead of it.
        XCTAssertLessThan(StoriesLiquidMorph.fade(0.05, from: 0.02, to: 0.22), 1)
    }

    /// Every subtitle the morph can produce fits its pill whole
    /// at the standard text size -- measured, not eyeballed:
    /// "Add to your story" truncated to "Add to your st\u{2026}" in
    /// Andrei's 2026-12-18 video because the 108-wide card left
    /// the pill 80 pt of text room for 94.5 pt of words. 11 pt
    /// is caption2 at the default Dynamic Type size, which is
    /// what the pill is set in; past that, the pill's scale
    /// factor is the degradation path, as with the name.
    func testSubtitlePillHoldsEveryRealSubtitle() {
        let font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        let subtitles = ["Add to your story", "Create story", "No story yet",
                         "Unseen", "Seen", "3 stories", "999 stories",
                         "5h left", "20m left", "59m left"]
        for subtitle in subtitles {
            let width = (subtitle as NSString).size(withAttributes: [.font: font]).width
            XCTAssertLessThanOrEqual(width, StoriesLiquidMorph.subtitleTextRoom,
                                     "\u{201C}\(subtitle)\u{201D} needs \(width) pt, the pill gives \(StoriesLiquidMorph.subtitleTextRoom)")
        }
        // The contract the numbers hang from.
        XCTAssertEqual(StoriesLiquidMorph.cardWidth, 120)
        XCTAssertEqual(StoriesLiquidMorph.subtitlePillMaxWidth, 110)
        XCTAssertEqual(StoriesLiquidMorph.subtitleTextRoom, 96)
    }

    /// The words are anchored to the body's bottom edge and
    /// cross it only inside the name's short tuck window: at
    /// every other progress the name is wholly below the body
    /// or wholly inside it. On the old independent lerp tracks
    /// the name straddled the growing edge for the first third
    /// of the travel -- half the glyphs on the card, half on
    /// the canvas -- the flash in Andrei's 2026-12-18 second
    /// video, dark mode. The label line is the geometry's own
    /// half-height convention: the resting name centre is
    /// defined as the circle plus 5 plus label / 2.
    func testNameCrossesTheCardEdgeOnlyInsideTheTuckWindow() {
        let label: CGFloat = 16
        var straddle: [CGFloat] = []
        for step in 0...200 {
            let p = CGFloat(step) / 200
            let g = StoriesLiquidMorph.geometry(progress: p, labelHeight: label)
            let nameTop = g.nameCenterY - label / 2
            let nameBottom = g.nameCenterY + label / 2
            if nameTop < g.bodyHeight, nameBottom > g.bodyHeight {
                straddle.append(p)
            }
        }
        XCTAssertFalse(straddle.isEmpty)
        XCTAssertLessThanOrEqual((straddle.last ?? 0) - (straddle.first ?? 0), 0.08,
                                 "the name straddles the edge from \(straddle.first ?? -1) to \(straddle.last ?? -1)")
        // Settled states untouched: wholly below the circle at
        // rest, wholly inside the foot on the card.
        let rest = StoriesLiquidMorph.geometry(progress: 0, labelHeight: label)
        XCTAssertEqual(rest.nameCenterY, 66 + 5 + label / 2)
        XCTAssertGreaterThanOrEqual(rest.nameCenterY - label / 2, rest.bodyHeight)
        let card = StoriesLiquidMorph.geometry(progress: 1, labelHeight: label)
        XCTAssertEqual(card.nameCenterY, card.bodyHeight - 44)
        XCTAssertLessThanOrEqual(card.nameCenterY + label / 2, card.bodyHeight)
    }

    /// The subtitle pill is only ever visible once its tuck
    /// has carried it wholly inside the body. A pill at any
    /// opacity straddling the card's bottom edge was the
    /// ghost line under the name in the same video. The pill
    /// is 20 tall (its minHeight), so 10 is its half.
    func testSubtitleIsNeverVisibleOutsideTheCard() {
        let label: CGFloat = 16
        for step in 0...200 {
            let p = CGFloat(step) / 200
            guard StoriesLiquidMorph.subtitleOpacity(p) > 0 else { continue }
            let g = StoriesLiquidMorph.geometry(progress: p, labelHeight: label)
            XCTAssertLessThanOrEqual(g.subtitleCenterY + 10, g.bodyHeight + 0.5,
                                     "pill visible but straddling at progress \(p)")
        }
        XCTAssertEqual(StoriesLiquidMorph.subtitleOpacity(0), 0)
        XCTAssertEqual(StoriesLiquidMorph.subtitleOpacity(1), 1)
        // Settled measures unchanged.
        let rest = StoriesLiquidMorph.geometry(progress: 0, labelHeight: label)
        XCTAssertEqual(rest.subtitleCenterY, 66 + 5 + label)
        let card = StoriesLiquidMorph.geometry(progress: 1, labelHeight: label)
        XCTAssertEqual(card.subtitleCenterY, card.bodyHeight - 19)
    }

    /// The avatar's card ring arrives with the foot, inside
    /// one short window -- not faded over half the travel,
    /// where it hung at half strength inside the body's own
    /// edge: two rings around one face.
    func testAvatarRingArrivesWithTheFoot() {
        XCTAssertEqual(StoriesLiquidMorph.avatarRingOpacity(0), 0)
        XCTAssertEqual(StoriesLiquidMorph.avatarRingOpacity(0.45), 0)
        XCTAssertEqual(StoriesLiquidMorph.avatarRingOpacity(0.62), 1)
        XCTAssertEqual(StoriesLiquidMorph.avatarRingOpacity(1), 1)
    }

    /// The resting dashed outline hands over to the card's
    /// hairline in sequence: at no progress are both drawn.
    func testEdgeHandoverNeverShowsBothOutlines() {
        for step in 0...200 {
            let p = CGFloat(step) / 200
            XCTAssertTrue(StoriesLiquidMorph.edgeDashOpacity(p) == 0
                          || StoriesLiquidMorph.edgeHairlineOpacity(p) == 0,
                          "both outlines visible at progress \(p)")
        }
        XCTAssertEqual(StoriesLiquidMorph.edgeDashOpacity(0), 1)
        XCTAssertEqual(StoriesLiquidMorph.edgeHairlineOpacity(1), 1)
    }

    /// "Your story" over "Your story" is gone: the second line is
    /// a real state, and a rail summary claims no time it was
    /// never told.
    func testSubtitleNeverRepeatsTheTitleOrInventsTime() {
        let author = ConversationParticipant(id: "me", handle: "ada", displayName: "Ada", avatarURL: nil)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func item(expires: Date?) -> StoryItem {
            StoryItem(id: "i", author: author, createdAt: now, expiresAt: expires,
                      kind: .image, media: nil, text: nil, background: nil,
                      seen: false, isOwn: true, viewerCount: nil)
        }
        let summary = StoryGroup(id: "g", author: author, items: [], isOwn: true,
                                 reportedRing: .own, itemCount: 1)
        XCTAssertEqual(StoriesLiquidMorph.subtitle(for: summary, now: now), "Add to your story")
        let many = StoryGroup(id: "g", author: author, items: [], isOwn: true,
                              reportedRing: .own, itemCount: 3)
        XCTAssertEqual(StoriesLiquidMorph.subtitle(for: many, now: now), "3 stories")
        let hydrated = StoryGroup(id: "g", author: author,
                                  items: [item(expires: now.addingTimeInterval(5 * 3600 + 60))],
                                  isOwn: true, reportedRing: .own, itemCount: 1)
        XCTAssertEqual(StoriesLiquidMorph.subtitle(for: hydrated, now: now), "5h left")
        let soon = StoryGroup(id: "g", author: author,
                              items: [item(expires: now.addingTimeInterval(20 * 60))],
                              isOwn: true, reportedRing: .own, itemCount: 1)
        XCTAssertEqual(StoriesLiquidMorph.subtitle(for: soon, now: now), "20m left")
        // No expiry told, or only part of the group loaded: no time.
        let untold = StoryGroup(id: "g", author: author, items: [item(expires: nil)],
                                isOwn: true, reportedRing: .own, itemCount: 1)
        XCTAssertEqual(StoriesLiquidMorph.subtitle(for: untold, now: now), "Add to your story")
        let partial = StoryGroup(id: "g", author: author,
                                 items: [item(expires: now.addingTimeInterval(5 * 3600))],
                                 isOwn: true, reportedRing: .own, itemCount: 3)
        XCTAssertEqual(StoriesLiquidMorph.subtitle(for: partial, now: now), "3 stories")
        let empty = StoryGroup(id: "add:me", author: author, items: [], isOwn: true, reportedRing: .own)
        XCTAssertEqual(StoriesLiquidMorph.subtitle(for: empty, now: now), "Create story")
        let unseen = StoryGroup(id: "o", author: author, items: [], isOwn: false,
                                reportedRing: .unseen, itemCount: 1)
        XCTAssertEqual(StoriesLiquidMorph.subtitle(for: unseen, now: now), "Unseen")
    }

    func testFadesLiveInsideTheMorph() {
        XCTAssertEqual(StoriesLiquidMorph.fade(0, from: 0.3, to: 0.75), 0)
        XCTAssertEqual(StoriesLiquidMorph.fade(0.3, from: 0.3, to: 0.75), 0)
        XCTAssertEqual(StoriesLiquidMorph.fade(0.75, from: 0.3, to: 0.75), 1)
        XCTAssertEqual(StoriesLiquidMorph.fade(1, from: 0.3, to: 0.75), 1)
        let middle = StoriesLiquidMorph.fade(0.525, from: 0.3, to: 0.75)
        XCTAssertGreaterThan(middle, 0.4)
        XCTAssertLessThan(middle, 0.6)
    }

    /// The rail carries summaries only, so the ordinary card has no
    /// preview and must not invent one; only hydrated media counts,
    /// and a video file is never an image.
    func testPreviewIsOnlyEverRealHydratedMedia() throws {
        let author = ConversationParticipant(id: "a", handle: "ada", displayName: "Ada",
                                             avatarURL: URL(string: "https://example.com/avatar.jpg"))
        let summary = StoryGroup(id: "g", author: author, items: [], isOwn: false,
                                 reportedRing: .unseen, itemCount: 3)
        XCTAssertTrue(summary.hasStories)
        XCTAssertNil(StoriesLiquidMorph.previewURL(for: summary))
        XCTAssertNil(StoriesLiquidMorph.previewText(for: summary))

        func group(kind: StoryKind, media: MediaResource?, text: String? = nil) -> StoryGroup {
            StoryGroup(id: "g", author: author, items: [
                StoryItem(id: "i", author: author, createdAt: Date(), expiresAt: nil,
                          kind: kind, media: media, text: text, background: nil,
                          seen: false, isOwn: false, viewerCount: nil)
            ], isOwn: false, reportedRing: .unseen, itemCount: 1)
        }
        let photo = try XCTUnwrap(URL(string: "https://example.com/story.jpg"))
        let poster = try XCTUnwrap(URL(string: "https://example.com/poster.jpg"))
        let film = try XCTUnwrap(URL(string: "https://example.com/story.mp4"))
        XCTAssertEqual(StoriesLiquidMorph.previewURL(for: group(
            kind: .image, media: MediaResource(id: "m", kind: .image, url: photo))), photo)
        XCTAssertEqual(StoriesLiquidMorph.previewURL(for: group(
            kind: .video, media: MediaResource(id: "m", kind: .video, url: film, posterURL: poster))), poster)
        XCTAssertNil(StoriesLiquidMorph.previewURL(for: group(
            kind: .video, media: MediaResource(id: "m", kind: .video, url: film))))
        let words = group(kind: .text, media: nil, text: "  Morning  ")
        XCTAssertNil(StoriesLiquidMorph.previewURL(for: words))
        XCTAssertEqual(StoriesLiquidMorph.previewText(for: words), "Morning")
        XCTAssertNil(StoriesLiquidMorph.previewText(for: group(kind: .text, media: nil, text: "   ")))
    }

    /// Server #624's additive rail preview: decoded when present,
    /// invisible on older payloads, and a video without a poster
    /// never becomes an image.
    func testRailPreviewDecodingIsOptionalAndHonest() {
        func entry(_ preview: JSONValue?) -> StoryGroup? {
            var object: [String: JSONValue] = [
                "groupId": .string("g"), "ownerActorId": .string("a"),
                "displayName": .string("Ada"), "handle": .string("ada"),
                "ringState": .string("unviewed"), "itemCount": .number(2),
                "isOwner": .bool(false),
            ]
            if let preview { object["preview"] = preview }
            return StoryPayloadDecoder.rail(from: .object(["items": .array([.object(object)])])).first
        }
        func preview(kind: String, media: String?, thumb: String? = nil,
                     still: String? = nil) -> JSONValue {
            var object: [String: JSONValue] = [
                "itemId": .string("i1"), "mediaKind": .string(kind),
                "mediaUrl": media.map(JSONValue.string) ?? .null,
                "viewed": .bool(false),
                "createdAt": .string("2026-12-17T10:00:00.000Z"),
                "expiresAt": .string("2026-12-18T10:00:00.000Z"),
            ]
            if let thumb { object["thumbnailUrl"] = .string(thumb) }
            if let still { object["previewUrl"] = .string(still) }
            return .object(object)
        }
        // Older server (no key) and explicit null: entry intact, no preview.
        XCTAssertEqual(entry(nil)?.id, "g")
        XCTAssertNil(entry(nil)?.railPreview)
        XCTAssertNil(entry(.null)?.railPreview)
        // Image: preview, then thumbnail, then the original.
        let full = entry(preview(kind: "image", media: "https://example.com/o.jpg",
                                 thumb: "https://example.com/t.jpg",
                                 still: "https://example.com/p.jpg"))
        XCTAssertEqual(full?.railPreview?.itemID, "i1")
        XCTAssertNotNil(full?.railPreview?.expiresAt)
        XCTAssertEqual(full.flatMap(StoriesLiquidMorph.previewURL)?.absoluteString,
                       "https://example.com/p.jpg")
        XCTAssertEqual(entry(preview(kind: "image", media: "https://example.com/o.jpg",
                                     thumb: "https://example.com/t.jpg"))
                        .flatMap(StoriesLiquidMorph.previewURL)?.absoluteString,
                       "https://example.com/t.jpg")
        XCTAssertEqual(entry(preview(kind: "image", media: "https://example.com/o.jpg"))
                        .flatMap(StoriesLiquidMorph.previewURL)?.absoluteString,
                       "https://example.com/o.jpg")
        // Video: poster only; an inline film keeps the neutral card.
        XCTAssertEqual(entry(preview(kind: "video", media: "https://example.com/v.mp4",
                                     thumb: "https://example.com/poster.jpg"))
                        .flatMap(StoriesLiquidMorph.previewURL)?.absoluteString,
                       "https://example.com/poster.jpg")
        let posterless = entry(preview(kind: "video", media: "https://example.com/v.mp4"))
        XCTAssertNotNil(posterless?.railPreview)
        XCTAssertNil(posterless.flatMap(StoriesLiquidMorph.previewURL))
        // Malformed or unknown previews drop the preview, never the entry.
        XCTAssertEqual(entry(preview(kind: "text", media: nil))?.id, "g")
        XCTAssertNil(entry(preview(kind: "text", media: nil))?.railPreview)
        XCTAssertNil(entry(.object(["mediaKind": .string("image")]))?.railPreview)
    }

    /// Deleting the item the rail preview points at clears the
    /// preview and the count with the item, so the card can never
    /// keep drawing the deleted still from cache.
    func testDeletingThePreviewedItemClearsPreviewAndCount() throws {
        let author = ConversationParticipant(id: "me", handle: "ada", displayName: "Ada", avatarURL: nil)
        func item(_ id: String, _ url: String) -> StoryItem {
            StoryItem(id: id, author: author, createdAt: Date(), expiresAt: nil,
                      kind: .image,
                      media: MediaResource(id: id, kind: .image, url: URL(string: url)!),
                      text: nil, background: nil, seen: false, isOwn: true, viewerCount: nil)
        }
        let preview = StoryRailPreview(
            itemID: "i1", mediaKind: .image, mediaURL: nil, thumbnailURL: nil,
            previewURL: try XCTUnwrap(URL(string: "https://example.com/deleted.jpg")),
            viewed: false, createdAt: nil, expiresAt: nil)
        let own = StoryGroup(id: "g", author: author,
                             items: [item("i1", "https://example.com/one.jpg"),
                                     item("i2", "https://example.com/two.jpg")],
                             isOwn: true, reportedRing: .own, itemCount: 2,
                             railPreview: preview)
        let friend = StoryGroup(id: "f", author: author, items: [], isOwn: false,
                                reportedRing: .unseen, itemCount: 3)

        let after = StoryStore.removing(itemIDs: ["i1"], from: [own, friend])
        XCTAssertEqual(after[0].items.map(\.id), ["i2"])
        XCTAssertNil(after[0].railPreview)
        XCTAssertEqual(after[0].itemCount, 1)
        // What the card may draw now is the surviving item, never
        // the deleted still.
        XCTAssertEqual(StoriesLiquidMorph.previewURL(for: after[0])?.absoluteString,
                       "https://example.com/two.jpg")
        XCTAssertEqual(after[1], friend, "an untouched group is untouched")

        // The last item: nothing live remains, no summary either.
        let emptied = StoryStore.removing(itemIDs: ["i1", "i2"], from: [own])[0]
        XCTAssertTrue(emptied.items.isEmpty)
        XCTAssertNil(emptied.railPreview)
        XCTAssertEqual(emptied.itemCount, 0)
        XCTAssertFalse(emptied.hasStories)
        XCTAssertNil(StoriesLiquidMorph.previewURL(for: emptied))

        // A summary whose only trace of the item is the preview,
        // and a preview of a surviving item left alone.
        var summary = own
        summary.items = []
        let summaryAfter = StoryStore.removing(itemIDs: ["i1"], from: [summary])[0]
        XCTAssertNil(summaryAfter.railPreview)
        XCTAssertEqual(summaryAfter.itemCount, 1)
        let other = StoryStore.removing(itemIDs: ["i2"], from: [own])[0]
        XCTAssertEqual(other.railPreview?.itemID, "i1")
        XCTAssertEqual(other.itemCount, 1)
        XCTAssertEqual(StoryStore.removing(itemIDs: [], from: [own]), [own])
    }
}

/// 2026-12-17 Home video: bottom clearance, composer placeholder,
/// companion dock and the Board rail peek.
final class HomeVideoLayoutTests: XCTestCase {
    func testBottomMarginClearsWholeChromePlusGap() {
        let policy = ShellChromePolicy.policy(for: .home("following"))
        let acting = ShellChromeMetrics.resolve(policy: policy, accessoryVisible: true,
                                                actingAsPillVisible: true)
        XCTAssertEqual(HomeVideoLayout.bottomScrollMargin(acting),
                       acting.reservedBottomHeight + acting.opticalClearance)
        XCTAssertGreaterThan(HomeVideoLayout.bottomScrollMargin(acting), acting.reservedBottomHeight)
        let handle = ShellChromeMetrics.resolve(policy: policy, accessoryHandleVisible: true)
        XCTAssertEqual(HomeVideoLayout.bottomScrollMargin(handle),
                       handle.bottomBarHeight + handle.accessoryHeight + handle.opticalClearance)
    }

    func testComposerPlaceholdersShrinkHonestly() {
        let lines = HomeVideoLayout.composerPlaceholders
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(zip(lines, lines.dropFirst()).allSatisfy { $0.count > $1.count })
        XCTAssertFalse(lines.contains { $0.contains("min\u{2026}") })
    }

    /// A park left over from the floating companion must not
    /// freeze the docked one: the dock ignores it for placement
    /// and behaviour alike, and a docked drag clears it.
    func testPreviouslyParkedCompanionLivesInTheDock() {
        XCTAssertTrue(HomeMascotCompanion.isParked(docked: false, parkX: 0.4, parkY: 0.3))
        XCTAssertFalse(HomeMascotCompanion.ambientAllowed(docked: false, parkX: 0.4, parkY: 0.3))
        XCTAssertFalse(HomeMascotCompanion.isParked(docked: true, parkX: 0.4, parkY: 0.3))
        XCTAssertTrue(HomeMascotCompanion.ambientAllowed(docked: true, parkX: 0.4, parkY: 0.3))
        XCTAssertTrue(HomeMascotCompanion.ambientAllowed(docked: true, parkX: -1, parkY: -1))
        XCTAssertTrue(HomeMascotCompanion.ambientAllowed(docked: false, parkX: -1, parkY: -1))
        // Half a park is no park, in either home.
        XCTAssertTrue(HomeMascotCompanion.ambientAllowed(docked: false, parkX: 0.4, parkY: -1))
        // Docked, the whole box rests inside the strip, never 6 pt
        // over the next section; floating keeps its peek and lift.
        let box: CGFloat = 67.2
        let dockedY = HomeMascotCompanion.restingY(
            height: HomeVideoLayout.companionDockHeight, boxHeight: box, docked: true, lift: 44)
        XCTAssertEqual(dockedY + box / 2, HomeVideoLayout.companionDockHeight, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(dockedY - box / 2, 0)
        XCTAssertEqual(HomeMascotCompanion.restingY(height: 600, boxHeight: box, docked: false, lift: 0),
                       600 - box / 2 + 6)
        XCTAssertEqual(HomeMascotCompanion.restingY(height: 600, boxHeight: box, docked: false, lift: 44),
                       600 - box / 2 + 6 - 44)
    }

    func testCompanionDockAndBoardPeek() {
        XCTAssertGreaterThanOrEqual(HomeVideoLayout.companionDockHeight, 60)
        // On a phone content width the widest rail widget still leaves
        // a real peek of the next inside the margins, never a card
        // cut by the screen edge.
        let content: CGFloat = 361
        XCTAssertGreaterThan(content - BoardRailFacts.frame(.medium).width - 12, 40)
        XCTAssertLessThanOrEqual(BoardRailFacts.frame(.medium).width, BoardRailFacts.maximumWidth)
    }
}

// MARK: - "At a glance" sheet stats (2026-12-17)

final class HomeGlanceStatsTests: XCTestCase {
    private func glancePost(id: String, author: SocialAuthor?, likes: Int, media: [SocialPostMedia] = []) -> SocialPost {
        SocialPost(
            id: id, author: author, createdAt: Date(), editedAt: nil, feed: "following",
            text: "Post \(id)", kind: media.isEmpty ? .text : .media,
            visibility: .public, audience: nil, media: media, link: nil, module: nil, glowColour: nil,
            engagement: PostEngagement(
                liked: false, saved: false, reposted: false, viewerReaction: nil,
                likeCount: likes, replyCount: 0, repostCount: 0, quoteCount: 0, reactionCount: 0
            )
        )
    }

    func testGlanceStatsCountsAuthorsMediaAndMostLiked() {
        let ada = SocialAuthor(id: "a", handle: "ada", displayName: "Ada", avatarURL: nil)
        let ben = SocialAuthor(id: "b", handle: "ben", displayName: "Ben", avatarURL: nil)
        let photo = SocialPostMedia(id: "p", url: nil, altText: nil, kind: "image", aspectRatio: nil)
        let video = SocialPostMedia(id: "v", url: nil, altText: nil, kind: "video", aspectRatio: nil)
        let posts = [
            glancePost(id: "1", author: ada, likes: 2),
            glancePost(id: "2", author: ada, likes: 9, media: [photo]),
            glancePost(id: "3", author: ben, likes: 9, media: [video]),
            glancePost(id: "4", author: ben, likes: 0, media: [photo, video]),
        ]
        let stats = HomeGlanceStats.compute(from: posts)
        XCTAssertEqual(stats.authors.map(\.author.id), ["a", "b"], "A tie on posts breaks by display name")
        XCTAssertEqual(stats.authors.map(\.postCount), [2, 2])
        XCTAssertEqual(stats.mostLiked?.id, "2", "The first post to reach the top like count wins")
        XCTAssertEqual(stats.photoPosts, 1)
        XCTAssertEqual(stats.videoPosts, 2, "A post carrying any video counts once, as a video post")
        XCTAssertEqual(stats.textOnlyPosts, 1)
        XCTAssertEqual(stats.photoPosts + stats.videoPosts + stats.textOnlyPosts, posts.count,
                       "The media mix always sums to the loaded post count")
        XCTAssertEqual(stats.mediaShare, 0.75, accuracy: 0.001)
        XCTAssertEqual(stats.likesPerPost, 5.0, accuracy: 0.001)
        XCTAssertEqual(stats.likesPerPostFraction, 5.0 / 9.0, accuracy: 0.001)
    }

    func testGlanceStatsEmptyAndUnliked() {
        let empty = HomeGlanceStats.compute(from: [])
        XCTAssertTrue(empty.authors.isEmpty)
        XCTAssertNil(empty.mostLiked)
        XCTAssertEqual(empty.mediaShare, 0)
        XCTAssertEqual(empty.likesPerPost, 0)

        let unrated = HomeGlanceStats.compute(from: [glancePost(id: "1", author: nil, likes: 0)])
        XCTAssertNil(unrated.mostLiked, "No most-liked section when no loaded post has a like")
        XCTAssertEqual(unrated.likesPerPostFraction, 0)
        XCTAssertEqual(unrated.textOnlyPosts, 1)
        XCTAssertTrue(unrated.authors.isEmpty, "Authorless posts never appear in Most active")
    }
}

/// 2026-12-17 16:48, slice A: refresh from the Dynamic Island,
/// Stories cards, and the current tab's name while scrolled.
final class HomeStoriesIslandTests: XCTestCase {
    private var island: IslandBannerMetrics {
        IslandBannerMetrics.resolve(safeAreaTop: 62, containerWidth: 440)
    }

    /// The pill is the island grown: one capsule that starts on
    /// the seed's top line and travels DOWN to the researched
    /// settle anchor (metrics.settledBodyTop = safe-area top
    /// + 8; RESEARCH-POSITION.md, 2026-12-19) as the morph
    /// completes, staying on the cutout's centre axis the whole
    /// way. Draft 6/7 pinned the settled top to the seed line
    /// (11 pt) -- the system island's anchor -- and on Andrei's
    /// phone the capsule sat in the status/cutout band ("sits
    /// way to high"). The pre-Draft-6 settle (safe-area + 52 on
    /// a neck strand) hung over the feed tab row. The researched
    /// anchor is between them because the platform rule puts it
    /// there: app content clears the safe area, plus 8 pt.
    func testIslandBodyTravelsToTheResearchedSettleAnchor() {
        XCTAssertEqual(island.style, .island)
        // 62 pt safe area -> settled top 70.
        XCTAssertEqual(island.settledBodyTop, 70)
        var previousTop = island.topPadding
        for step in 0...20 {
            let layout = IslandToastGeometry.resolve(
                metrics: island, containerWidth: 440,
                bodySize: CGSize(width: 190, height: 44),
                morph: CGFloat(step) / 20)
            XCTAssertEqual(layout.island.minY, island.topPadding)
            XCTAssertEqual(layout.island.width, island.seedWidth)
            XCTAssertEqual(layout.island.midX, 220, accuracy: 0.001)
            // One capsule on the axis, never smaller than the
            // seed, its top travelling monotonically from the
            // seed line to the settle anchor and no further.
            XCTAssertEqual(layout.body.midX, 220, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(layout.body.width, layout.island.width - 0.001)
            XCTAssertGreaterThanOrEqual(layout.body.height, layout.island.height - 0.001)
            XCTAssertGreaterThanOrEqual(layout.body.minY, previousTop - 0.001,
                                        "top travelled back up at step \(step)")
            XCTAssertLessThanOrEqual(layout.body.minY, island.settledBodyTop + 0.001,
                                     "top passed the settle anchor at step \(step)")
            previousTop = layout.body.minY
        }
        let settled = IslandToastGeometry.resolve(
            metrics: island, containerWidth: 440,
            bodySize: CGSize(width: 190, height: 44), morph: 1)
        // Settled exactly on the anchor, at the exact size the
        // content measured -- one capsule.
        XCTAssertEqual(settled.body.minY, island.settledBodyTop)
        XCTAssertEqual(settled.body.width, 190, accuracy: 0.001)
        XCTAssertEqual(settled.body.height, 44, accuracy: 0.001)
        // The words and the silhouette read one body top.
        XCTAssertEqual(IslandToastGeometry.bodyTop(metrics: island, morph: 1),
                       settled.body.minY)
        XCTAssertEqual(IslandToastGeometry.bodyTop(metrics: island, morph: 0),
                       island.topPadding)
    }

    /// One capsule at every morph value (2026-12-19, Draft 6):
    /// at rest the body IS the seed rect exactly -- the rendered
    /// 125 x 37 cutout, no fusion fattening -- and settled it is
    /// the measured body size exactly. In between it only ever
    /// interpolates between the two (plus the small flow swell),
    /// so no waist, bead or second shape can appear: the old
    /// bead-and-strand flow (2026-12-18) is what pinched into
    /// the dumbbell Andrei rejected.
    func testIslandMorphIsOneCapsuleAtEveryValue() {
        let size = CGSize(width: 190, height: 44)
        let rest = IslandToastGeometry.resolve(
            metrics: island, containerWidth: 440, bodySize: size, morph: 0)
        XCTAssertEqual(rest.body, rest.island)
        XCTAssertEqual(rest.body.width, 125, accuracy: 0.001)
        XCTAssertEqual(rest.body.height, 37, accuracy: 0.001)
        XCTAssertEqual(rest.flow, 0, accuracy: 0.001)
        let settled = IslandToastGeometry.resolve(
            metrics: island, containerWidth: 440, bodySize: size, morph: 1)
        XCTAssertEqual(settled.body.minY, island.settledBodyTop)
        XCTAssertEqual(settled.body.width, size.width, accuracy: 0.001)
        XCTAssertEqual(settled.body.height, size.height, accuracy: 0.001)
        XCTAssertEqual(settled.flow, 0, accuracy: 0.001)
        XCTAssertEqual(settled.overshoot, 0, accuracy: 0.001)

        for step in 1..<20 {
            let layout = IslandToastGeometry.resolve(
                metrics: island, containerWidth: 440,
                bodySize: size, morph: CGFloat(step) / 20)
            XCTAssertGreaterThanOrEqual(layout.body.minY, island.topPadding,
                                        "top left the seed line upward at step \(step)")
            XCTAssertLessThanOrEqual(layout.body.minY, island.settledBodyTop,
                                     "top passed the settle anchor at step \(step)")
            XCTAssertEqual(layout.body.midX, 220, accuracy: 0.001,
                           "capsule left the axis at step \(step)")
            // Never wider than the settled pill plus the flow
            // swell (3%), never taller than settled plus the
            // flow's 5 pt lengthening.
            XCTAssertLessThanOrEqual(layout.body.width, size.width * 1.04)
            XCTAssertLessThanOrEqual(layout.body.height, size.height + 5.5)
            XCTAssertGreaterThan(layout.flow, 0)
        }
    }

    /// The expansion spring overshoots past settled; the geometry
    /// follows it -- the capsule swells -- without its top line
    /// ever dipping past the settle anchor, and the overshoot is
    /// capped so a wild spring value cannot blow the shape up.
    func testIslandOvershootSwellsButNeverDipsPastTheAnchor() {
        let size = CGSize(width: 190, height: 44)
        let settled = IslandToastGeometry.resolve(
            metrics: island, containerWidth: 440, bodySize: size, morph: 1)
        let over = IslandToastGeometry.resolve(
            metrics: island, containerWidth: 440, bodySize: size, morph: 1.08)
        XCTAssertGreaterThan(over.overshoot, 0)
        XCTAssertGreaterThan(over.body.width, settled.body.width)
        XCTAssertEqual(over.body.minY, settled.body.minY)
        XCTAssertEqual(over.body.minY, island.settledBodyTop)

        let wild = IslandToastGeometry.resolve(
            metrics: island, containerWidth: 440, bodySize: size, morph: 1.6)
        XCTAssertEqual(wild.overshoot, IslandToastGeometry.maxOvershoot, accuracy: 0.001)
        XCTAssertLessThan(wild.body.width, settled.body.width * 1.12)
    }

    /// The finger grows the cutout itself: exact seed at rest,
    /// top edge and centre pinned while it grows, visually whole
    /// before the long directional arm, mark below the hardware.
    func testPullSeedGrowsFromTheCutout() {
        let rest = ModulaPullIslandGeometry.resolve(
            metrics: island, containerWidth: 440, progress: 0)
        XCTAssertEqual(rest.frame.width, island.seedWidth)
        XCTAssertEqual(rest.frame.height, island.seedHeight)
        XCTAssertEqual(rest.frame.minY, island.topPadding)
        XCTAssertEqual(rest.markOpacity, 0)

        var previous = rest.frame
        for step in 1...20 {
            let seed = ModulaPullIslandGeometry.resolve(
                metrics: island, containerWidth: 440,
                progress: CGFloat(step) / 20)
            XCTAssertEqual(seed.frame.minY, island.topPadding,
                           "top edge left the cutout at step \(step)")
            XCTAssertEqual(seed.frame.midX, 220, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(seed.frame.width, previous.width)
            XCTAssertGreaterThanOrEqual(seed.frame.height, previous.height)
            previous = seed.frame
        }
        let saturated = ModulaPullIslandGeometry.resolve(
            metrics: island, containerWidth: 440,
            progress: ModulaPullIslandGeometry.visualSaturation)
        let armed = ModulaPullIslandGeometry.resolve(
            metrics: island, containerWidth: 440, progress: 1)
        XCTAssertEqual(saturated, armed)
        XCTAssertLessThan(ModulaPullIslandGeometry.visualSaturation, 1)
        XCTAssertEqual(armed.markOpacity, 1)
        XCTAssertGreaterThan(armed.markCenter.y,
                             island.topPadding + island.seedHeight)
        XCTAssertLessThan(armed.markCenter.y, armed.frame.maxY)
        // Out-of-range progress rests at the nearest end.
        XCTAssertEqual(ModulaPullIslandGeometry.resolve(
            metrics: island, containerWidth: 440, progress: -1), rest)
        XCTAssertEqual(ModulaPullIslandGeometry.resolve(
            metrics: island, containerWidth: 440, progress: 2), armed)
    }

    /// The grown seed stays an extension of the cutout, never a
    /// second, larger pill around it (Andrei, 2026-12-18): at full
    /// pull it is at most a quarter wider than the cutout and at
    /// most twice its height, and the grown band below the
    /// hardware still leaves room for the destination mark.
    func testPullSeedGrowthStaysAnExtensionOfTheCutout() {
        let armed = ModulaPullIslandGeometry.resolve(
            metrics: island, containerWidth: 440, progress: 1)
        XCTAssertLessThanOrEqual(armed.frame.width, island.seedWidth * 1.25)
        XCTAssertLessThanOrEqual(armed.frame.height, island.seedHeight * 2)
        XCTAssertGreaterThan(armed.frame.height - island.seedHeight, 20)
    }

    /// Every confirmation on an island phone presents from the
    /// island: the morph when motion is allowed, the settled
    /// island body when it is reduced. The detached glass pill is
    /// only for notch/bar devices and for landscape.
    func testToastPresenterChoiceKeepsIslandPhonesOnTheIsland() {
        XCTAssertEqual(ModulaToastPresenterChoice.resolve(style: .island, calm: false, portrait: true), .islandMorph)
        XCTAssertEqual(ModulaToastPresenterChoice.resolve(style: .island, calm: true, portrait: true), .islandSettled)
        XCTAssertEqual(ModulaToastPresenterChoice.resolve(style: .island, calm: false, portrait: false), .glass)
        XCTAssertEqual(ModulaToastPresenterChoice.resolve(style: .island, calm: true, portrait: false), .glass)
        XCTAssertEqual(ModulaToastPresenterChoice.resolve(style: .notch, calm: false, portrait: true), .glass)
        XCTAssertEqual(ModulaToastPresenterChoice.resolve(style: .bar, calm: false, portrait: true), .glass)
    }

    /// A photo only when one is real, teal for a live or own
    /// story without an authorised still, quiet surface when
    /// there is no story -- and words that read on each.
    func testStoryCardTreatmentFollowsWhatIsReal() {
        XCTAssertEqual(StoriesLiquidMorph.treatment(kind: .story, hasPreview: true), .photo)
        XCTAssertEqual(StoriesLiquidMorph.treatment(kind: .story, hasPreview: false), .identity)
        XCTAssertEqual(StoriesLiquidMorph.treatment(kind: .create, hasPreview: false), .identity)
        XCTAssertEqual(StoriesLiquidMorph.treatment(kind: .noStory, hasPreview: false), .quiet)
        // A person with no story has no preview to borrow, ever.
        XCTAssertEqual(StoriesLiquidMorph.treatment(kind: .noStory, hasPreview: true), .quiet)
        XCTAssertTrue(StoriesLiquidMorph.CardTreatment.photo.wordsOnDark)
        XCTAssertTrue(StoriesLiquidMorph.CardTreatment.identity.wordsOnDark)
        XCTAssertFalse(StoriesLiquidMorph.CardTreatment.quiet.wordsOnDark)

        // The foot has air under it and the hero avatar clears it.
        let hero = StoriesLiquidMorph.geometry(progress: 1, labelHeight: 16, avatar: .hero)
        XCTAssertEqual(hero.avatarSize, 74)
        XCTAssertGreaterThanOrEqual(hero.cellHeight - hero.subtitleCenterY, 18)
        XCTAssertLessThan(hero.avatarCenter.y + hero.avatarSize / 2,
                          hero.nameCenterY - 8)
        XCTAssertLessThan(hero.nameCenterY, hero.subtitleCenterY)
    }

    /// Scrolled, the current tab is named; at the top the row
    /// itself names it. The text cap leaves every built-in whole
    /// and only a long custom name truncates.
    func testCurrentTabNameWhileScrolled() {
        XCTAssertFalse(HomeFeedPickerSizing.tabsAway(offset: 0, tabsHeight: 48, wasAway: false))
        XCTAssertFalse(HomeFeedPickerSizing.tabsAway(offset: 55, tabsHeight: 48, wasAway: false))
        XCTAssertTrue(HomeFeedPickerSizing.tabsAway(offset: 57, tabsHeight: 48, wasAway: false))
        XCTAssertTrue(HomeFeedPickerSizing.tabsAway(offset: 400, tabsHeight: 48, wasAway: true))
        XCTAssertFalse(HomeFeedPickerSizing.tabsAway(offset: 48, tabsHeight: 48, wasAway: true))
        // Wider than "Week Summary" at footnote semibold, narrower
        // than a name that could push the actions off a phone.
        XCTAssertGreaterThanOrEqual(HomeFeedPickerSizing.currentTabTextMaximumWidth, 96)
        XCTAssertLessThanOrEqual(HomeFeedPickerSizing.currentTabTextMaximumWidth, 120)
    }
}
