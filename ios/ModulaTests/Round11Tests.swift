import SwiftUI
import XCTest
@testable import Modula

/// Round 11: media viewer, feed polls/quotes, stories, notifications grouping, speed.
final class Round11Tests: XCTestCase {
    // MARK: Polls

    private func pollJSON(votes: [Int], viewer: [String] = [], closed: Bool = false) -> JSONValue {
        .object([
            "id": .string("p1"),
            "question": .string("Best tab?"),
            "options": .array(votes.enumerated().map { i, v in
                .object(["id": .string("o\(i)"), "text": .string("Option \(i)"), "votes": .number(Double(v))])
            }),
            "viewerVotes": .array(viewer.map(JSONValue.string)),
            "closed": .bool(closed)
        ])
    }

    func testPollDecodesAndPercentagesAlwaysSumTo100() throws {
        let poll = try XCTUnwrap(SocialPostPoll(json: pollJSON(votes: [1, 1, 1])))
        XCTAssertEqual(poll.options.count, 3)
        XCTAssertEqual(poll.totalVotes, 3)
        XCTAssertEqual(poll.percentages().values.reduce(0, +), 100)
        let skewed = try XCTUnwrap(SocialPostPoll(json: pollJSON(votes: [2, 5, 0, 13])))
        XCTAssertEqual(skewed.percentages().values.reduce(0, +), 100)
        XCTAssertEqual(skewed.leaders, ["o3"])
    }

    func testPollWithoutVotesShowsZeroAndNoLeader() throws {
        let poll = try XCTUnwrap(SocialPostPoll(json: pollJSON(votes: [0, 0])))
        XCTAssertEqual(poll.percentages()["o0"], 0)
        XCTAssertTrue(poll.leaders.isEmpty)
        XCTAssertFalse(poll.hasVoted)
    }

    func testPollNeedsTwoOptionsAndReadsViewerVoteAndClosed() throws {
        XCTAssertNil(SocialPostPoll(json: pollJSON(votes: [3])))
        let poll = try XCTUnwrap(SocialPostPoll(json: pollJSON(votes: [3, 4], viewer: ["o1"], closed: true)))
        XCTAssertTrue(poll.hasVoted)
        XCTAssertTrue(poll.isClosed())
        let plain = try XCTUnwrap(SocialPostPoll(json: .object(["options": .array([.string("Yes"), .string("No")])])))
        XCTAssertEqual(plain.options.map(\.text), ["Yes", "No"])
    }

    func testSingleChoiceVoteMovesTheVote() throws {
        var poll = try XCTUnwrap(SocialPostPoll(json: pollJSON(votes: [1, 1], viewer: ["o0"])))
        poll.applyVote("o1")
        XCTAssertEqual(poll.viewerVotes, ["o1"])
        XCTAssertEqual(poll.options.map(\.votes), [0, 2])
        XCTAssertEqual(poll.totalVotes, 2)
    }

    func testPollClosesByDate() {
        let poll = SocialPostPoll(id: "p", question: nil, options: [.init(id: "a", text: "A", votes: 0), .init(id: "b", text: "B", votes: 0)], closesAt: Date(timeIntervalSince1970: 100))
        XCTAssertTrue(poll.isClosed(now: Date(timeIntervalSince1970: 200)))
        XCTAssertFalse(poll.isClosed(now: Date(timeIntervalSince1970: 50)))
    }

    func testPollVotingIsOnNowThatTheServerShipsIt() {
        // P6: the server shipped post polls (migration 137, PR #338), so voting is on.
        XCTAssertTrue(PostBackendCapabilities.production.pollVote)
        XCTAssertFalse(PostBackendCapabilities.production.quotePostCreate)
    }

    func testPollDecodesLiveDtoShape() throws {
        // Exact PostPollDto shape the server returns (migration 137): the viewer's
        // choice is a single `viewerOptionId`, and `voteCount` is null while results
        // are hidden from this viewer.
        let value: JSONValue = .object([
            "id": .string("poll-1"),
            "postId": .string("post-1"),
            "question": .string("Best tab?"),
            "options": .array([
                .object(["id": .string("opt-a"), "text": .string("A"), "voteCount": .number(3)]),
                .object(["id": .string("opt-b"), "text": .string("B"), "voteCount": .null])
            ]),
            "closesAt": .string("2030-01-01T00:00:00Z"),
            "allowVoteChanges": .bool(false),
            "resultsVisibility": .string("afterVote"),
            "status": .string("open"),
            "closed": .bool(false),
            "viewerOptionId": .string("opt-a"),
            "totalVotes": .number(3)
        ])
        let poll = try XCTUnwrap(SocialPostPoll(json: value))
        XCTAssertEqual(poll.viewerVotes, ["opt-a"])
        XCTAssertTrue(poll.hasVoted)
        XCTAssertEqual(poll.options.map(\.votes), [3, 0])
        XCTAssertEqual(poll.totalVotes, 3)
        XCTAssertFalse(poll.isClosed())
    }

    // MARK: Quotes

    func testPostDecodesPollAndQuote() throws {
        let value: JSONValue = .object([
            "id": .string("post-1"),
            "text": .string("Look"),
            "poll": pollJSON(votes: [1, 2]),
            "quotedPost": .object([
                "id": .string("post-0"),
                "text": .string("Original"),
                "author": .object(["id": .string("u1"), "handle": .string("ada"), "displayName": .string("Ada")])
            ])
        ])
        let post = try XCTUnwrap(SocialPayloadDecoder.post(value))
        XCTAssertEqual(post.poll?.options.count, 2)
        XCTAssertEqual(post.quoted?.id, "post-0")
        XCTAssertEqual(post.quoted?.author?.displayName, "Ada")
        XCTAssertFalse(post.quoted?.unavailable ?? true)
    }

    func testDeletedQuoteIsATombstone() throws {
        let quote = try XCTUnwrap(SocialQuotedPost(json: .object(["id": .string("x"), "deleted": .bool(true)])))
        XCTAssertTrue(quote.unavailable)
        XCTAssertNil(SocialQuotedPost(json: .object(["text": .string("no id")])))
    }

    @MainActor
    func testReingestKeepsPollQuoteAndPin() throws {
        let store = PostStateStore()
        var first = try XCTUnwrap(SocialPayloadDecoder.post(.object(["id": .string("p"), "text": .string("t"), "poll": pollJSON(votes: [1, 1]), "pinned": .bool(true)])))
        store.upsert(first)
        first = try XCTUnwrap(SocialPayloadDecoder.post(.object(["id": .string("p"), "text": .string("t"), "pinned": .bool(true)])))
        store.upsert(first)
        let merged = try XCTUnwrap(store.post(id: "p"))
        XCTAssertNotNil(merged.poll)
        XCTAssertTrue(merged.isPinned)
    }

    func testPollTimeLeftWording() {
        let now = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(PostPollCard.timeLeft(until: Date(timeIntervalSince1970: 600), now: now), "10 min left")
        XCTAssertEqual(PostPollCard.timeLeft(until: Date(timeIntervalSince1970: 7_200), now: now), "2 h left")
        XCTAssertEqual(PostPollCard.timeLeft(until: Date(timeIntervalSince1970: 86_400 * 3), now: now), "3 days left")
    }

    // MARK: Media viewer

    @MainActor
    func testViewerItemPrefersAltTextThenCaptionAndMapsVideo() {
        let url = URL(string: "https://example.com/a.jpg")!
        let photo = ModulaAttachment(id: "a", kind: .image, remoteURL: url, accessibilityDescription: "A red kite")
        XCTAssertEqual(AttachmentViewerRouter.viewerItem(photo, caption: "Post text").caption, "A red kite")
        let bare = ModulaAttachment(id: "b", kind: .image, remoteURL: url)
        XCTAssertEqual(AttachmentViewerRouter.viewerItem(bare, caption: "  Post text \n").caption, "Post text")
        XCTAssertNil(AttachmentViewerRouter.viewerItem(bare, caption: "   ").caption)
        let video = ModulaAttachment(id: "v", kind: .video, remoteURL: URL(string: "https://example.com/v.mp4")!, thumbnailURL: url)
        let item = AttachmentViewerRouter.viewerItem(video, caption: nil)
        XCTAssertTrue(item.isVideo)
        XCTAssertEqual(item.url?.lastPathComponent, "v.mp4")
    }

    // MARK: Notifications grouping

    private func event(_ id: String, kind: ActivityEventKind, actor: String, post: String = "p1", text: String = "commented: nice") -> ActivityEvent {
        ActivityEvent(
            id: id, kind: kind,
            actor: ActivityActor(id: actor, handle: actor, displayName: actor.capitalized, avatarURL: nil),
            actors: [], createdAt: Date(), isRead: false, subject: nil, preview: nil,
            destination: .post(post), descriptionText: text, groupHint: nil, requestID: nil
        )
    }

    func testCommentsOnOnePostGroupWithNeutralWording() {
        let clusters = ActivityCluster.build([
            event("1", kind: .comment, actor: "alex"),
            event("2", kind: .comment, actor: "sam"),
            event("3", kind: .comment, actor: "kai"),
            event("4", kind: .comment, actor: "ola", post: "p2")
        ])
        XCTAssertEqual(clusters.count, 2)
        XCTAssertEqual(clusters[0].who, "Alex and 2 others")
        XCTAssertEqual(clusters[0].descriptionText, "commented on your post")
        XCTAssertEqual(clusters[1].descriptionText, "commented: nice")
    }

    func testSecondLayerOnlyForRealNonFollowStacks() {
        for kind in [ActivityEventKind.like, .reaction, .repost, .share, .comment] {
            let cluster = ActivityCluster(events: [event("1", kind: kind, actor: "alex"),
                                                   event("2", kind: kind, actor: "sam")])
            XCTAssertTrue(cluster.offersSecondLayer, "\(kind)")
        }
        // Follows keep their own inline list; singles and kinds that never
        // cluster must not promise a layer.
        let follows = ActivityCluster(events: [event("1", kind: .follow, actor: "alex"),
                                               event("2", kind: .follow, actor: "sam")])
        XCTAssertTrue(follows.expandsInline)
        XCTAssertFalse(follows.offersSecondLayer)
        XCTAssertFalse(ActivityCluster(events: [event("1", kind: .like, actor: "alex")]).offersSecondLayer)
        for kind in [ActivityEventKind.mention, .followRequest, .moduleUpdate, .system, .unknown] {
            let cluster = ActivityCluster(events: [event("1", kind: kind, actor: "alex"),
                                                   event("2", kind: kind, actor: "sam")])
            XCTAssertFalse(cluster.offersSecondLayer, "\(kind)")
        }
    }

    func testSecondLayerCapsAtTwentyAndStatesTheRemainder() {
        let many = ActivityCluster(events: (0..<27).map { event("\($0)", kind: .like, actor: "a\($0)") })
        XCTAssertEqual(many.secondLayerEvents.count, 20)
        XCTAssertEqual(many.secondLayerEvents.first?.id, "0")
        XCTAssertEqual(many.secondLayerHiddenCount, 7)
        let few = ActivityCluster(events: (0..<3).map { event("\($0)", kind: .comment, actor: "a\($0)") })
        XCTAssertEqual(few.secondLayerEvents.count, 3)
        XCTAssertEqual(few.secondLayerHiddenCount, 0)
    }

    func testOthersIsSingularForOne() {
        XCTAssertEqual(ActivityCluster.others(1), "1 other")
        XCTAssertEqual(ActivityCluster.others(3), "3 others")
    }

    // MARK: Trending tags

    func testTrendingTagsCountOncePerPostCaseInsensitively() {
        let tags = TrendingTagCounter.top(from: [
            "Loving #SwiftUI and #swiftui today #ios",
            "More #swiftui",
            "#iOS release notes",
            "Issue #42 fixed, see https://x.com/#anchor",
            "#solo"
        ])
        // Equal counts sort alphabetically; the first spelling seen is kept.
        XCTAssertEqual(tags.map(\.id), ["ios", "swiftui"])
        XCTAssertEqual(tags.map(\.count), [2, 2])
        XCTAssertEqual(tags.last?.label, "SwiftUI")
    }

    func testTrendingTagsRespectLimitAndMinimum() {
        let texts = (0..<30).map { "#tag\($0 % 15) post" }
        XCTAssertEqual(TrendingTagCounter.top(from: texts, limit: 5).count, 5)
        XCTAssertTrue(TrendingTagCounter.top(from: ["#one"]).isEmpty)
        XCTAssertEqual(TrendingTagCounter.top(from: ["#one"], minimumPosts: 1).count, 1)
    }

    // MARK: Profile card

    func testProfileCardDetailCutsAtAWordAndFlattensLines() {
        XCTAssertNil(ModulaCodeSubject.cardDetail("   "))
        XCTAssertEqual(ModulaCodeSubject.cardDetail("Builder\nof modules"), "Builder of modules")
        let long = String(repeating: "word ", count: 60)
        let cut = ModulaCodeSubject.cardDetail(long) ?? ""
        XCTAssertTrue(cut.hasSuffix("…"))
        XCTAssertLessThanOrEqual(cut.count, 141)
        XCTAssertFalse(cut.dropLast().hasSuffix(" "))
    }

    func testProfileCardStatsSkipZeroesAndSingularise() {
        XCTAssertNil(ModulaCodeSubject.cardStats(followers: 0, posts: 0))
        XCTAssertEqual(ModulaCodeSubject.cardStats(followers: 1, posts: 0), "1 follower")
        XCTAssertEqual(ModulaCodeSubject.cardStats(followers: 0, posts: 1), "1 post")
    }

    // MARK: Speed

    func testImagePrefetchBudgetBacksOffOnMeteredAndLowPower() {
        XCTAssertEqual(ModulaImagePrefetcher.budget(dataSaver: false, expensive: false, lowPower: false), 6)
        XCTAssertEqual(ModulaImagePrefetcher.budget(dataSaver: false, expensive: true, lowPower: false), 2)
        XCTAssertEqual(ModulaImagePrefetcher.budget(dataSaver: false, expensive: false, lowPower: true), 2)
        XCTAssertEqual(ModulaImagePrefetcher.budget(dataSaver: true, expensive: true, lowPower: false), 0)
        XCTAssertEqual(ModulaImagePrefetcher.budget(dataSaver: true, expensive: false, lowPower: false), 6)
    }

    // MARK: Board

    func testTrendingBoardWidgetIsRegistered() {
        XCTAssertTrue(BoardWidgetKind.allCases.contains(.trending))
        XCTAssertEqual(BoardWidgetKind.trending.title, "Trending")
        XCTAssertEqual(BoardWidgetKind.trending.sizes, [.medium, .large])
        XCTAssertEqual(BoardWidgetKind.trending.category, .modula)
        XCTAssertEqual(BoardWidgetKind(rawValue: "trending"), .trending)
    }

    // MARK: Product Hub search

    func testProductHubSearchMatchesAllWordsInAnyOrder() {
        let score = { (q: String) in
            ProductHubSearch.score(name: "Photo Booth", publisher: "Modula Labs", kind: "mini-app", description: "Snap fun portraits", query: q)
        }
        XCTAssertNotNil(score("booth photo"))
        XCTAssertNotNil(score("labs portraits"))
        XCTAssertNotNil(score("MINI app"))
        XCTAssertNil(score("photo calendar"))
        XCTAssertEqual(score("   "), 0)
    }

    func testProductHubSearchRanksNameMatchesFirst() {
        let nameHit = ProductHubSearch.score(name: "Notes", publisher: "Acme", kind: "app", description: "", query: "notes")!
        let descHit = ProductHubSearch.score(name: "Tasks", publisher: "Acme", kind: "app", description: "Keep notes too", query: "notes")!
        let accentHit = ProductHubSearch.score(name: "Café Finder", publisher: "", kind: "", description: "", query: "cafe")
        XCTAssertGreaterThan(nameHit, descHit)
        XCTAssertNotNil(accentHit)
    }

    // MARK: Find 304A Live Text gate

    func testLiveTextOnlyOnSupportedStills() {
        XCTAssertTrue(ModulaLiveTextGate.isEligible(isSupported: true, isStill: true))
        XCTAssertFalse(ModulaLiveTextGate.isEligible(isSupported: false, isStill: true))
        XCTAssertFalse(ModulaLiveTextGate.isEligible(isSupported: true, isStill: false))
        XCTAssertFalse(ModulaLiveTextGate.isEligible(isSupported: false, isStill: false))
    }

    func testLiveTextOnlyOnTheSelectedUnzoomedPage() {
        XCTAssertTrue(ModulaLiveTextGate.shouldAnalyse(isSelected: true, scale: 1, settledScale: 1))
        XCTAssertTrue(ModulaLiveTextGate.shouldAnalyse(isSelected: true, scale: 1.05, settledScale: 1))
        // A neighbouring page is never analysed.
        XCTAssertFalse(ModulaLiveTextGate.shouldAnalyse(isSelected: false, scale: 1, settledScale: 1))
        // Pinching past the viewer's zoomed threshold clears the analysis,
        // and a settled zoom (double-tap, accessibility zoom) keeps it off
        // until the page is back to unzoomed.
        XCTAssertFalse(ModulaLiveTextGate.shouldAnalyse(isSelected: true, scale: 1.06, settledScale: 1))
        XCTAssertFalse(ModulaLiveTextGate.shouldAnalyse(isSelected: true, scale: 2.2, settledScale: 2.2))
        XCTAssertFalse(ModulaLiveTextGate.shouldAnalyse(isSelected: true, scale: 1, settledScale: 2.2))
    }

    func testLiveTextNoTextAnalysisIsNeverApplied() {
        XCTAssertTrue(ModulaLiveTextGate.shouldApplyAnalysis(hasTextResults: true))
        XCTAssertFalse(ModulaLiveTextGate.shouldApplyAnalysis(hasTextResults: false),
                       "a no-text photo must keep the viewer's own touches")
    }

    func testLiveTextTouchesOnlyInExplicitTextSelectionMode() {
        // The one accepting combination: text found, selected unzoomed
        // page, and the person explicitly entered the mode.
        XCTAssertTrue(ModulaLiveTextGate.shouldAcceptTouches(
            isTextSelectionActive: true, hasTextResults: true, isPageEligible: true))
        // A text photo merely being viewed — letterboxed or full-bleed,
        // controls shown or hidden — accepts nothing, so pinch, paging,
        // tap and pull-to-dismiss are the viewer's exactly as on a
        // no-text photo, and no system subview can be hit either.
        XCTAssertFalse(ModulaLiveTextGate.shouldAcceptTouches(
            isTextSelectionActive: false, hasTextResults: true, isPageEligible: true))
        // No text means no door and no touches, mode or not.
        XCTAssertFalse(ModulaLiveTextGate.shouldAcceptTouches(
            isTextSelectionActive: true, hasTextResults: false, isPageEligible: true))
        // Zoomed or paged away clears eligibility, and with it the touches.
        XCTAssertFalse(ModulaLiveTextGate.shouldAcceptTouches(
            isTextSelectionActive: true, hasTextResults: true, isPageEligible: false))
        XCTAssertFalse(ModulaLiveTextGate.shouldAcceptTouches(
            isTextSelectionActive: false, hasTextResults: false, isPageEligible: false))
    }

    func testLiveTextHitTestingIsThePhotoNeverTheLetterbox() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 800)
        // A landscape photo letterboxed in a portrait page.
        let landscape = CGSize(width: 1600, height: 900)
        let rect = ModulaLiveTextGate.contentsRect(imageSize: landscape, in: bounds)
        XCTAssertEqual(rect?.width ?? 0, 400, accuracy: 0.001)
        XCTAssertEqual(rect?.height ?? 0, 225, accuracy: 0.001)
        XCTAssertEqual(rect?.minY ?? 0, 287.5, accuracy: 0.001)
        XCTAssertTrue(ModulaLiveTextGate.acceptsTouch(
            at: CGPoint(x: 200, y: 400), imageSize: landscape, in: bounds))
        XCTAssertFalse(ModulaLiveTextGate.acceptsTouch(
            at: CGPoint(x: 200, y: 100), imageSize: landscape, in: bounds),
            "the letterbox above the photo is the viewer's")
        XCTAssertFalse(ModulaLiveTextGate.acceptsTouch(
            at: CGPoint(x: 200, y: 700), imageSize: landscape, in: bounds))
        // A portrait photo: side letterbox refused, photo accepted.
        let portrait = CGSize(width: 900, height: 1600)
        XCTAssertTrue(ModulaLiveTextGate.acceptsTouch(
            at: CGPoint(x: 200, y: 400), imageSize: portrait, in: bounds))
        XCTAssertFalse(ModulaLiveTextGate.acceptsTouch(
            at: CGPoint(x: 10, y: 400), imageSize: CGSize(width: 600, height: 1600), in: bounds))
        // Empty sizes accept nothing rather than dividing by zero.
        XCTAssertNil(ModulaLiveTextGate.contentsRect(imageSize: .zero, in: bounds))
        XCTAssertNil(ModulaLiveTextGate.contentsRect(imageSize: landscape, in: .zero))
        XCTAssertFalse(ModulaLiveTextGate.acceptsTouch(at: .zero, imageSize: .zero, in: bounds))
    }
}
