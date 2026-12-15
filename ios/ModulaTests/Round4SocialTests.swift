import UIKit
import XCTest
@testable import Modula

/// Round 4: feed / stories / profile / Discover / Community / Search.
final class Round4SocialTests: XCTestCase {
    // MARK: Story viewer prefetch

    private func story(_ id: String, kind: StoryKind = .image, withMedia: Bool = true) -> StoryItem {
        let media = withMedia ? MediaResource(id: "m-\(id)", kind: kind == .video ? .video : .image, url: URL(string: "https://example.invalid/\(id).jpg")) : nil
        return StoryItem(id: id, author: MessagingFixtures.me, createdAt: Date(), expiresAt: nil, kind: kind, media: media,
                         text: nil, background: nil, seen: false, isOwn: false, viewerCount: nil)
    }

    func testStoryPrefetchTakesTheNextTwoPhotosOnly() {
        let items = [story("a"), story("b"), story("t", kind: .text, withMedia: false), story("v", kind: .video), story("c"), story("d")]
        XCTAssertEqual(StoryPrefetchPlan.upcomingImages(in: items, after: 0).map(\.id), ["b", "c"])
        XCTAssertEqual(StoryPrefetchPlan.upcomingImages(in: items, after: 4).map(\.id), ["d"])
        XCTAssertTrue(StoryPrefetchPlan.upcomingImages(in: items, after: 5).isEmpty, "last item: nothing ahead")
        XCTAssertTrue(StoryPrefetchPlan.upcomingImages(in: items, after: 99).isEmpty, "out of range never traps")
    }

    // MARK: Search: recently viewed people

    private func person(_ id: String) -> SearchRecentPerson {
        SearchRecentPerson(id: id, routeID: "h\(id)", displayName: "Person \(id)", handle: "h\(id)", avatarURL: nil)
    }

    func testRecentPeopleAreNewestFirstDedupedAndCapped() {
        var list: [SearchRecentPerson] = []
        for i in 0..<14 { list = SearchRecentPeople.merged(list, adding: person("\(i)")) }
        XCTAssertEqual(list.count, SearchRecentPeople.limit)
        XCTAssertEqual(list.first?.id, "13")
        list = SearchRecentPeople.merged(list, adding: person("10"))
        XCTAssertEqual(list.first?.id, "10", "re-opening someone moves them to the front")
        XCTAssertEqual(list.filter { $0.id == "10" }.count, 1, "never listed twice")
    }

    func testRecentPeoplePersistRemoveAndClear() throws {
        let suite = "round4.recentPeople.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        SearchRecentPeople.record(person("a"), defaults: defaults)
        SearchRecentPeople.record(person("b"), defaults: defaults)
        XCTAssertEqual(SearchRecentPeople.load(defaults: defaults).map(\.id), ["b", "a"])
        XCTAssertEqual(SearchRecentPeople.remove(id: "b", defaults: defaults).map(\.id), ["a"])
        SearchRecentPeople.clear(defaults: defaults)
        XCTAssertTrue(SearchRecentPeople.load(defaults: defaults).isEmpty)
        XCTAssertEqual(person("x").initials, "PX")
        XCTAssertEqual(person("x").firstName, "Person")
    }

    // MARK: Home "New posts" pill

    private func post(_ id: String, author: String) -> SocialPost {
        SocialPost(
            id: id, author: SocialAuthor(id: author, handle: author, displayName: author.uppercased(), avatarURL: nil),
            createdAt: Date(), editedAt: nil, feed: "forYou", text: "Hi", kind: .text,
            visibility: .public, audience: nil, media: [], link: nil, module: nil, glowColour: nil,
            engagement: PostEngagement(
                liked: false, saved: false, reposted: false, viewerReaction: nil,
                likeCount: 0, replyCount: 0, repostCount: 0, quoteCount: 0, reactionCount: 0
            )
        )
    }

    func testNewerSummaryCountsPostsAboveTheOldTopAndDedupesAuthors() {
        let fresh = [post("n1", author: "a"), post("n2", author: "b"), post("n3", author: "a"), post("old", author: "c"), post("o2", author: "d")]
        let summary = HomeNewerSummary.make(previousFirstID: "old", fresh: fresh)
        XCTAssertEqual(summary.count, 3)
        XCTAssertEqual(summary.authors.map(\.id), ["a", "b"], "authors of new posts only, once each")
        XCTAssertEqual(summary.title, "3 new posts")
    }

    func testNewerSummaryWithoutTheOldTopHasNoCount() {
        let fresh = [post("n1", author: "a"), post("n2", author: "b"), post("n3", author: "c"), post("n4", author: "d")]
        let summary = HomeNewerSummary.make(previousFirstID: "gone", fresh: fresh)
        XCTAssertNil(summary.count)
        XCTAssertEqual(summary.authors.count, 3, "capped at three faces")
        XCTAssertEqual(summary.title, "New posts")
        XCTAssertEqual(HomeNewerSummary(count: 1, authors: []).title, "1 new post")
    }

    // MARK: Story editor photo decode

    func testStoryPhotoDecoderDecodesStraightToTheWorkingSize() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let big = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 1500), format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 3000, height: 1500))
        }
        let data = try XCTUnwrap(big.jpegData(compressionQuality: 0.8))
        let decoded = await StoryPhotoDecoder.decode(data, maxPixel: 1440)
        let image = try XCTUnwrap(decoded)
        let longest = max(image.size.width, image.size.height) * image.scale
        XCTAssertEqual(longest, 1440, accuracy: 1)
        let decodedSmall = await StoryPhotoDecoder.decode(data, maxPixel: 4000)
        let small = try XCTUnwrap(decodedSmall)
        XCTAssertEqual(max(small.size.width, small.size.height) * small.scale, 3000, accuracy: 1, "never upscales")
        let junk = await StoryPhotoDecoder.decode(Data([0, 1, 2, 3]), maxPixel: 1440)
        XCTAssertNil(junk)
    }

    // MARK: Discover / Search infinite scroll

    func testAutoPagingFiresOnlyNearTheEndAndWhenMoreExists() {
        let ids = (0..<10).map { "p\($0)" }
        XCTAssertFalse(DiscoverAutoPaging.shouldLoadMore(at: "p0", in: ids, hasMore: true))
        XCTAssertFalse(DiscoverAutoPaging.shouldLoadMore(at: "p6", in: ids, hasMore: true))
        XCTAssertTrue(DiscoverAutoPaging.shouldLoadMore(at: "p7", in: ids, hasMore: true))
        XCTAssertTrue(DiscoverAutoPaging.shouldLoadMore(at: "p9", in: ids, hasMore: true))
        XCTAssertFalse(DiscoverAutoPaging.shouldLoadMore(at: "p9", in: ids, hasMore: false), "no cursor, no request")
        XCTAssertFalse(DiscoverAutoPaging.shouldLoadMore(at: "missing", in: ids, hasMore: true))
        XCTAssertTrue(DiscoverAutoPaging.shouldLoadMore(at: "p0", in: ["p0"], hasMore: true), "a one-row page still pages")
    }

    // MARK: Profile shelves

    func testProfileShelvesHidePlaceholderTabsUntilTheAPISupportsThem() {
        XCTAssertEqual(ProfileShelfTab.visible(isOwnProfile: false), [.posts, .media, .reels, .modules])
        XCTAssertEqual(ProfileShelfTab.visible(isOwnProfile: true), [.posts, .media, .reels, .modules, .saved])
        XCTAssertEqual(
            ProfileShelfTab.visible(isOwnProfile: true, repliesAvailable: true, publicLikesAvailable: true),
            [.posts, .replies, .media, .reels, .modules, .liked, .saved]
        )
    }

    // MARK: Search highlight

    func testSearchHighlightFindsEveryCaseInsensitiveMatch() {
        let text = "Design for designers"
        let ranges = SearchHighlight.ranges(of: "DESIGN", in: text)
        XCTAssertEqual(ranges.map { String(text[$0]) }, ["Design", "design"])
        XCTAssertEqual(SearchHighlight.ranges(of: "cafe", in: "Café club").count, 1, "diacritics ignored")
        XCTAssertTrue(SearchHighlight.ranges(of: "  ", in: text).isEmpty)
        let attributed = SearchHighlight.attributed(text, query: "design")
        let bold = attributed.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.count
        XCTAssertEqual(bold, 2)
        XCTAssertEqual(String(attributed.characters), text, "text is never changed or cut")
    }
}

/// A-D1 (PR #497): Stories root tile modes — the store's take-and-clear
/// semantics and the restored-draft precedence decision the composer launch
/// task is built on.
@MainActor
final class StoryCreateModeRoutingTests: XCTestCase {

    func testTakeCreateModeReturnsThePendingModeOnceAndClearsIt() {
        let store = StoryStore(client: GreenfieldClient(baseURL: nil))
        XCTAssertNil(store.takeCreateMode(), "no entry point asked for a mode")
        store.pendingCreateMode = .text
        XCTAssertEqual(store.takeCreateMode(), .text)
        XCTAssertNil(store.pendingCreateMode, "taking the mode must clear it, so it cannot leak into a later composer launch")
        XCTAssertNil(store.takeCreateMode(), "a taken mode stays taken")
    }

    func testAccountChangeClearsAPendingCreateMode() {
        let store = StoryStore(client: GreenfieldClient(baseURL: nil))
        store.pendingCreateMode = .photo
        store.resetForAccountChange()
        XCTAssertNil(store.pendingCreateMode)
        XCTAssertNil(store.takeCreateMode())
    }

    func testModeAppliesOnlyWhenNoDraftWasRestored() {
        XCTAssertEqual(StoryCreateLaunch.modeToApply(pendingMode: .camera, draftRestored: false), .camera)
        XCTAssertEqual(StoryCreateLaunch.modeToApply(pendingMode: .text, draftRestored: false), .text)
        XCTAssertEqual(StoryCreateLaunch.modeToApply(pendingMode: .photo, draftRestored: false), .photo)
        XCTAssertNil(StoryCreateLaunch.modeToApply(pendingMode: .text, draftRestored: true),
                     "a restored draft's own state wins over the tile's mode")
        XCTAssertNil(StoryCreateLaunch.modeToApply(pendingMode: .photo, draftRestored: true))
        XCTAssertNil(StoryCreateLaunch.modeToApply(pendingMode: nil, draftRestored: false))
        XCTAssertNil(StoryCreateLaunch.modeToApply(pendingMode: nil, draftRestored: true))
    }
}


/// Audit 2/14: a Story audience is never substituted. Close Friends
/// without the capability and an unknown audience both block with no
/// request (the composer and store gate on this decision before any
/// upload), and a synced draft carries its audience top-level.
@MainActor
final class StoryAudienceFailClosedTests: XCTestCase {

    func testDecisionNamespaceCoexistsWithTheDisplayAudience() {
        // The existing display type and its parsing are untouched...
        XCTAssertEqual(StoryAudience(parsing: "close"), .closeFriends)
        XCTAssertEqual(StoryAudience(parsing: "followers"), .followers)
        // ...the publish decision knows exactly its wire values...
        XCTAssertEqual(StoryPublishAudience.known,
                       Set(StoryAudience.allCases.filter { $0 != .unknown }.map(\.rawValue)))
        // ...and never borrows its Everyone default for the unknown.
        XCTAssertEqual(StoryPublishAudience.decision(visibility: "something-new", closeFriendsEnabled: true), .unknownAudience)
    }

    func testCloseFriendsIsBlockedNeverWidenedToFollowers() {
        XCTAssertEqual(StoryPublishAudience.decision(visibility: "close", closeFriendsEnabled: false), .closeFriendsUnavailable)
        XCTAssertEqual(StoryPublishAudience.decision(visibility: "close", closeFriendsEnabled: true), .publish("close"))
        XCTAssertNotNil(StoryPublishAudience.decision(visibility: "close", closeFriendsEnabled: false).blockedMessage)
    }

    func testKnownAudiencesPublishExactlyAsChosen() {
        for audience in ["public", "followers"] {
            XCTAssertEqual(StoryPublishAudience.decision(visibility: audience, closeFriendsEnabled: false), .publish(audience))
            XCTAssertEqual(StoryPublishAudience.decision(visibility: audience, closeFriendsEnabled: true), .publish(audience))
            XCTAssertNil(StoryPublishAudience.decision(visibility: audience, closeFriendsEnabled: false).blockedMessage)
        }
    }

    func testMissingOrUnknownAudienceBlocksAndRestoresAsUnknown() {
        for value in [nil, "", "unknown", "everyone", "onlyMe", "CLOSE"] as [String?] {
            XCTAssertEqual(StoryPublishAudience.decision(visibility: value, closeFriendsEnabled: true), .unknownAudience)
            XCTAssertEqual(StoryPublishAudience.restored(value), StoryPublishAudience.unknown)
        }
        XCTAssertEqual(StoryPublishAudience.restored("close"), "close")
        XCTAssertEqual(StoryPublishAudience.restored("followers"), "followers")
        XCTAssertEqual(StoryPublishAudience.restored("public"), "public")
    }

    func testAccountChangeDropsProbedCapabilities() {
        var caps = StoryBackendCapabilities.production
        caps.closeFriends = true
        caps.privacy = true
        let store = StoryStore(client: GreenfieldClient(baseURL: nil), capabilities: caps)
        XCTAssertTrue(store.capabilities.closeFriends)
        store.resetForAccountChange()
        XCTAssertEqual(store.capabilities, .production,
                       "the next account must not inherit Close Friends from the previous probe")
    }

    private func draft(visibility: String?, caption: String = "kept caption") -> StoryDraft {
        StoryDraft(
            id: "story-1", mediaAssetIDs: ["att-1"], caption: caption, lastEdited: Date(),
            media: CreationMedia(
                id: "att-1", kind: .image, filename: "greenfield-att-1", altText: "",
                pixelWidth: nil, pixelHeight: nil, byteCount: nil, duration: nil,
                sensitive: false, remoteAttachmentID: "att-1", uploadState: .ready
            ),
            visibility: visibility
        )
    }

    func testSyncedDraftCarriesAudienceTopLevelAndCaptionInDocument() throws {
        let body = try XCTUnwrap(GreenfieldFamilyDraftRepository.storyBodyObject(draft(visibility: "close")))
        XCTAssertEqual(body["visibility"]?.string, "close", "authoritative at atomic publish, never a server default")
        XCTAssertEqual(body["overlay"]?["document"]?["visibility"]?.string, "close")
        XCTAssertEqual(body["overlay"]?["document"]?["caption"]?.string, "kept caption")
    }

    func testUnknownAudienceSyncsAsNeitherTopLevelNorDocument() throws {
        for value in [nil, "unknown", "everyone"] as [String?] {
            let body = try XCTUnwrap(GreenfieldFamilyDraftRepository.storyBodyObject(draft(visibility: value)))
            XCTAssertNil(body["visibility"])
            XCTAssertNil(body["overlay"]?["document"]?["visibility"])
            XCTAssertEqual(body["overlay"]?["document"]?["caption"]?.string, "kept caption", "the draft itself still syncs")
        }
    }

    func testDecodePrefersTopLevelVisibilityOverStaleDocument() throws {
        let value: JSONValue = .object([
            "id": .string("srv-1"),
            "media": .object(["attachmentId": .string("att-1"), "mediaKind": .string("image")]),
            "visibility": .string("close"),
            "overlay": .object([
                "schemaVersion": .number(1),
                "document": .object(["caption": .string("hi"), "visibility": .string("followers")]),
            ]),
            "state": .string("editing"),
            "version": .number(2),
            "createdAt": .string("2026-12-10T10:00:00.000Z"),
            "updatedAt": .string("2026-12-10T11:00:00.000Z"),
        ])
        let decoded = try GreenfieldFamilyDraftRepository.decodeStory(value)
        XCTAssertEqual(decoded.overlayVisibility, "close")
        XCTAssertEqual(decoded.overlayCaption, "hi")
    }
}

/// Find 65: new comments and replies wait for the reader.
final class Find65StableThreadTests: XCTestCase {
    private func comment(_ id: String, parent: String? = nil, text: String = "x", at: Double = 0) -> SocialComment {
        SocialComment(id: id, postID: "p", author: nil,
                      createdAt: Date(timeIntervalSince1970: 1_700_000_000 + at), editedAt: nil,
                      text: text, parentID: parent, replyCount: 0, liked: false, likeCount: 0, isPending: false)
    }

    func testShowingNewCommentsKeepsThreadsAndOlderPages() {
        let current = [comment("a", text: "old"), comment("r1", parent: "a"), comment("older", at: -99)]
        let fresh = [comment("new", at: 10), comment("a", text: "edited")]
        let merged = PostCommentsStore.mergingFirstPage(current: current, fresh: fresh)
        XCTAssertEqual(Set(merged.map(\.id)), ["a", "r1", "older", "new"])
        XCTAssertEqual(merged.first { $0.id == "a" }?.text, "edited", "shown root patched in place")
        XCTAssertEqual(merged.filter { $0.id == "a" }.count, 1)
    }

    func testFirstPageRepliesAreNotSmuggledIn() {
        let merged = PostCommentsStore.mergingFirstPage(
            current: [comment("a")], fresh: [comment("a"), comment("sneaky", parent: "a")])
        XCTAssertEqual(merged.map(\.id), ["a"])
    }

    func testThreadRefreshWithholdsArrivalsAppliesEditsAndDeletions() {
        let current = [comment("a"), comment("r1", parent: "a", text: "old"),
                       comment("gone", parent: "a"), comment("other", parent: "b")]
        let fetched = [comment("r1", parent: "a", text: "edited"), comment("r2", parent: "a", at: 5)]
        let result = PostCommentsStore.refreshingThread(current: current, parentID: "a", fetched: fetched)
        XCTAssertEqual(result.items.map(\.id), ["a", "r1", "other"],
                       "deleted reply dropped, other threads untouched, arrival not inserted")
        XCTAssertEqual(result.items.first { $0.id == "r1" }?.text, "edited")
        XCTAssertEqual(result.pending.map(\.id), ["r2"])
    }

    func testThreadRefreshWithNothingNewWaitsForNothing() {
        let current = [comment("a"), comment("r1", parent: "a")]
        let result = PostCommentsStore.refreshingThread(current: current, parentID: "a",
                                                         fetched: [comment("r1", parent: "a")])
        XCTAssertEqual(result.items, current)
        XCTAssertTrue(result.pending.isEmpty)
    }
}

/// Cluster 5: the composer offers only what this client can finish.
final class StoryComposerAvailabilityTests: XCTestCase {
    func testVideoIsLocalWorkNeverAGreyShare() {
        for music in [false, true] {
            for video in [false, true] {
                var caps = StoryBackendCapabilities.production
                caps.music = music
                caps.video = video
                let plan = StoryComposerAvailability.resolve(hasVideo: true, capabilities: caps)
                XCTAssertEqual(plan.primaryAction, .saveVideoToPhotos,
                               "no client video upload path exists, whatever a server flag says")
                XCTAssertFalse(plan.showsCaptionAndAudience, "a caption and audience would go nowhere")
                XCTAssertFalse(plan.showsMusic, "music is not in the exported file")
            }
        }
    }

    func testPhotoSharesAndMusicFollowsTheCapability() {
        var caps = StoryBackendCapabilities.production
        XCTAssertEqual(StoryComposerAvailability.resolve(hasVideo: false, capabilities: caps),
                       StoryComposerAvailability(primaryAction: .share, showsCaptionAndAudience: true, showsMusic: false))
        caps.music = true
        XCTAssertTrue(StoryComposerAvailability.resolve(hasVideo: false, capabilities: caps).showsMusic)
    }

    func testLayerTapRoutesUseTheGestureClamps() {
        var layer = StoryLayer(id: "l", content: .emoji("x"), x: 0.1, y: 0.9, scale: 3.5, rotation: 33)
        layer.centre()
        XCTAssertEqual(layer.x, 0.5); XCTAssertEqual(layer.y, 0.5)
        layer.stepScale(1.25); XCTAssertEqual(layer.scale, 4, "same ceiling as pinch")
        layer.scale = 0.35; layer.stepScale(0.8); XCTAssertEqual(layer.scale, 0.3, "same floor as pinch")
        layer.straighten(); XCTAssertEqual(layer.rotation, 0)
    }
}

final class StoryBakingLoadingTests: XCTestCase {
    func testBakingNeverShowsASpinnerAndLiveCanvasIsUnchanged() {
        XCTAssertTrue(StoryLayerLoadingPolicy.showsSpinner(isBaking: false, hasImage: false),
                      "the live canvas still says a GIF or cutout is loading")
        XCTAssertFalse(StoryLayerLoadingPolicy.showsSpinner(isBaking: false, hasImage: true))
        XCTAssertFalse(StoryLayerLoadingPolicy.showsSpinner(isBaking: true, hasImage: false),
                       "an unloaded layer is omitted from the file, never flattened as a spinner")
        XCTAssertFalse(StoryLayerLoadingPolicy.showsSpinner(isBaking: true, hasImage: true),
                       "a loaded GIF bakes its first frame")
    }
}
