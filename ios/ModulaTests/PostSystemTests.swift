import SwiftUI
import XCTest
import UIKit
@testable import Modula

final class PostSystemTests: XCTestCase {
    func testMediaRailRequiresEnoughVerticalSpace() {
        XCTAssertTrue(ModulaPostLayoutPolicy.canOverlayActionRail(aspectRatio: 0.75))
        XCTAssertTrue(ModulaPostLayoutPolicy.canOverlayActionRail(aspectRatio: 1))
        XCTAssertFalse(ModulaPostLayoutPolicy.canOverlayActionRail(aspectRatio: 16.0 / 9))
        XCTAssertFalse(ModulaPostLayoutPolicy.canOverlayActionRail(aspectRatio: nil))
        XCTAssertFalse(ModulaPostLayoutPolicy.canOverlayActionRail(aspectRatio: .nan))
        XCTAssertFalse(ModulaPostLayoutPolicy.canOverlayActionRail(aspectRatio: 0))
    }

    func testPostSectionRoutesRoundTrip() {
        let id = "post-abc"
        for section in PostSection.allCases {
            let route = AppRoute.post(id, section)
            XCTAssertEqual(RouteParser.parse(RouteSerializer.serialize(route)), route)
        }
        XCTAssertEqual(RouteParser.parse("/post/post-abc"), .post("post-abc", .root))
        XCTAssertEqual(RouteParser.parse("/post/post-abc/comments"), .post("post-abc", .comments))
        XCTAssertNil(RouteParser.parse("/post/post-abc/likes"))
        XCTAssertEqual(RouteParser.parse("/post/post-abc/reactions"), .post("post-abc", .reactions))
        XCTAssertNil(RouteParser.parse("/post/post-abc/shares"))
        XCTAssertEqual(RouteParser.parse("/post/post-abc/edit"), .post("post-abc", .edit))
    }

    @MainActor
    func testPostChromeHidesRailAndAccessory() {
        let policy = ShellChromePolicy.policy(for: .post("x", .root), isTabRoot: false)
        XCTAssertTrue(policy.showsBack)
        XCTAssertFalse(policy.contextRailVisible)
        XCTAssertFalse(policy.shellAccessoryVisible)
        XCTAssertFalse(policy.bottomBarVisible)
        let metrics = ShellChromeMetrics.resolve(policy: policy)
        XCTAssertEqual(metrics.occupiedBottomHeight, 0)
        XCTAssertEqual(metrics.contentBottomInset, 8)
    }

    @MainActor
    func testCatalogInspectionChromeDoesNotObscureSamples() {
        let policy = ShellChromePolicy.policy(for: .developer(.components), isTabRoot: false)
        XCTAssertTrue(policy.bottomBarVisible)
        XCTAssertFalse(policy.shellAccessoryVisible)
        XCTAssertFalse(policy.contextRailVisible)
        // The floating capsule (60 pt) at its 8 pt bottom offset, not the
        // retired system bar.
        XCTAssertEqual(ShellChromeMetrics.resolve(policy: policy).occupiedBottomHeight, 68)
    }

    @MainActor
    func testHomeChromeReservesTheAccessoryBarOnce() {
        let policy = ShellChromePolicy.policy(for: .home("following"))
        let metrics = ShellChromeMetrics.resolve(policy: policy, accessoryVisible: true)
        // 60 pt capsule + 8 pt offset + 48 pt accessory capsule + 6 pt
        // gap: what RootView reserves inside each tab's stack, because
        // the TabView ignores the outer safe-area inset. The accessory
        // bar is reserved height, not an overlay, and no blur band is
        // reserved or drawn anywhere below the content.
        XCTAssertEqual(metrics.occupiedBottomHeight, 122)
        XCTAssertEqual(metrics.accessoryHeight, 54)
        // Screens add optical clearance only; nothing is counted twice.
        XCTAssertEqual(metrics.contentBottomInset, 16)
        // Off, or on a route that does not draw it, it reserves nothing.
        XCTAssertEqual(ShellChromeMetrics.resolve(policy: policy).occupiedBottomHeight, 68)
        XCTAssertEqual(ShellChromeMetrics.resolve(policy: policy, accessoryVisible: false).accessoryHeight, 0)
        // Policy first: a hidden bar reserves no accessory either.
        let hidden = ShellChromePolicy.policy(for: .post("x", .root), isTabRoot: false)
        XCTAssertEqual(ShellChromeMetrics.resolve(policy: hidden, accessoryVisible: true).occupiedBottomHeight, 0)
    }

    @MainActor
    func testActingAsPillIsReservedWithoutGrowingTheOccupiedHeight() {
        // The pill is part of what the resting chrome draws, so the tab
        // reservation, the video tile and the edge strip all clear it --
        // but screens inside the tabs keep the bar-plus-accessory height
        // they always read, pill or no pill.
        let policy = ShellChromePolicy.policy(for: .home("following"))
        let acting = ShellChromeMetrics.resolve(policy: policy, accessoryVisible: true,
                                                actingAsPillVisible: true)
        XCTAssertEqual(acting.occupiedBottomHeight, 122)
        XCTAssertEqual(acting.actingAsPillHeight, 28)
        XCTAssertEqual(acting.reservedBottomHeight, 150)
        let plain = ShellChromeMetrics.resolve(policy: policy, accessoryVisible: true)
        XCTAssertEqual(plain.reservedBottomHeight, plain.occupiedBottomHeight)
        // Policy first: a hidden bar draws no pill, so it reserves none.
        let hidden = ShellChromePolicy.policy(for: .post("x", .root), isTabRoot: false)
        XCTAssertEqual(ShellChromeMetrics.resolve(policy: hidden, accessoryVisible: true,
                                                  actingAsPillVisible: true).reservedBottomHeight, 0)
    }

    @MainActor
    func testScrollBottomMarginReservesChromeWithoutShrinkingContent() {
        // UI fix no.1 (2026-12-13): the chrome height is scroll content
        // margin, never TabView padding, so content runs under the
        // floating glass and no canvas slab can paint behind it. The
        // view structure itself is a phone check; what is honestly
        // testable here is the number RootView applies: the full
        // resting chrome (accessory bar and acting-as pill included)
        // while visible, exactly zero while hidden, at every text size.
        let policy = ShellChromePolicy.policy(for: .home("following"))
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility1, .accessibility5] {
            let metrics = ShellChromeMetrics.resolve(policy: policy, dynamicTypeSize: size,
                                                     accessoryVisible: true, actingAsPillVisible: true)
            XCTAssertEqual(metrics.scrollBottomContentMargin(chromeVisible: true),
                           metrics.reservedBottomHeight, "visible margin at \(size)")
            XCTAssertGreaterThan(metrics.scrollBottomContentMargin(chromeVisible: true), 0)
            XCTAssertEqual(metrics.scrollBottomContentMargin(chromeVisible: false), 0,
                           "hidden chrome reserves nothing at \(size)")
            // Screens keep adding optical clearance only.
            XCTAssertEqual(metrics.contentBottomInset, metrics.opticalClearance)
        }
        // No accessory bar and no pill: just the capsule and its offset.
        let plain = ShellChromeMetrics.resolve(policy: policy)
        XCTAssertEqual(plain.scrollBottomContentMargin(chromeVisible: true), 68)
    }

    @MainActor
    func testChromeReservationGrowsWithDynamicType() {
        // The bar the metrics reserve is the bar the view draws, at every
        // text size — otherwise large type hides content under the glass.
        let policy = ShellChromePolicy.policy(for: .home("following"))
        for (size, height) in [(DynamicTypeSize.large, 68.0), (.xxxLarge, 76.0), (.accessibility1, 84.0)] {
            XCTAssertEqual(ShellChromeMetrics.resolve(policy: policy, dynamicTypeSize: size).occupiedBottomHeight,
                           height, "occupied height at \(size)")
            XCTAssertEqual(ShellTabBarMetrics.barHeight(for: size) + ShellTabBarMetrics.bottomOffset, height)
            XCTAssertEqual(
                ShellChromeMetrics.resolve(policy: policy, dynamicTypeSize: size, accessoryVisible: true).occupiedBottomHeight,
                height + ShellTabBarMetrics.accessoryBarHeight(for: size) + ShellTabBarMetrics.accessoryGap,
                "accessory reservation at \(size)")
        }
    }

    @MainActor
    func testActingAsPillReservationGrowsWithDynamicType() {
        let policy = ShellChromePolicy.policy(for: .home("following"))
        for (size, pill) in [(DynamicTypeSize.large, 28.0), (.xxxLarge, 34.0),
                             (.accessibility1, 38.0), (.accessibility5, 56.0)] {
            let metrics = ShellChromeMetrics.resolve(policy: policy, dynamicTypeSize: size,
                                                     accessoryVisible: true, actingAsPillVisible: true)
            XCTAssertEqual(metrics.actingAsPillHeight, pill, "pill at \(size)")
            XCTAssertEqual(metrics.reservedBottomHeight, metrics.occupiedBottomHeight + pill)
        }
    }

    func testTabBarLayoutEqualCellsAtRealWidths() {
        // Available width is inside the 12 pt side margins. Five labelled
        // cells plus the identity circle, measured, not waved at.
        for (screen, capsule, cell) in [(440.0, 348.0, 68.0), (402.0, 310.0, 60.4),
                                        (393.0, 301.0, 58.6), (375.0, 283.0, 55.0)] {
            let layout = ShellTabBarMetrics.layout(availableWidth: screen - 24, tabCount: 5, showsSpaces: false)
            XCTAssertEqual(layout.capsuleWidth, capsule, accuracy: 0.01, "capsule at \(screen)")
            XCTAssertEqual(layout.cellWidth, cell, accuracy: 0.01, "cell at \(screen)")
            XCTAssertEqual(layout.identityDiameter, 60)
            XCTAssertGreaterThanOrEqual(layout.cellWidth, ModulaLayout.minimumTouch)
        }
        // The hardest resting row there is: five tabs and a spaces glyph
        // that can switch, on the narrowest phone. Still real targets.
        let hardest = ShellTabBarMetrics.layout(availableWidth: 375 - 24, tabCount: 5, showsSpaces: true)
        XCTAssertEqual(hardest.cellWidth, 46.2, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(hardest.cellWidth, ModulaLayout.minimumTouch)
        // Fewer tabs shrink the capsule; iPad does not stretch it.
        let two = ShellTabBarMetrics.layout(availableWidth: 440 - 24, tabCount: 2, showsSpaces: false)
        XCTAssertEqual(two.cellWidth, ShellTabBarMetrics.maximumCellWidth)
        XCTAssertEqual(two.capsuleWidth, 160)
        let pad = ShellTabBarMetrics.layout(availableWidth: 1024 - 24, tabCount: 5, showsSpaces: false)
        XCTAssertEqual(pad.cellWidth, ShellTabBarMetrics.maximumCellWidth)
        XCTAssertEqual(pad.capsuleWidth, 388)
    }

    func testDecodeUnknownKindDoesNotCrash() {
        let post = SocialPayloadDecoder.post(.object([
            "id": .string("p1"),
            "createdAt": .string("2026-09-16T12:00:00.000Z"),
            "kind": .string("music"),
            "text": .string("reserved"),
            "liked": .bool(false),
            "saved": .bool(false),
            "reposted": .bool(false),
            "likeCount": .number(0),
            "replyCount": .number(0),
            "repostCount": .number(0),
            "quoteCount": .number(0)
        ]))
        XCTAssertEqual(post?.kind, .audio)
        XCTAssertFalse(post?.kind.isFullyRenderable ?? true)
    }

    func testDecodeCarouselFromMultipleMedia() {
        let post = SocialPayloadDecoder.post(.object([
            "id": .string("p2"),
            "createdAt": .string("2026-09-16T12:00:00.000Z"),
            "kind": .string("media"),
            "liked": .bool(false),
            "saved": .bool(false),
            "reposted": .bool(false),
            "likeCount": .number(0),
            "replyCount": .number(0),
            "repostCount": .number(0),
            "quoteCount": .number(0),
            "media": .array([
                .object(["id": .string("m1"), "kind": .string("image"), "url": .string("https://cdn.example/1.jpg")]),
                .object(["id": .string("m2"), "kind": .string("image"), "url": .string("https://cdn.example/2.jpg")])
            ])
        ]))
        XCTAssertEqual(post?.kind, .carousel)
        XCTAssertEqual(post?.media.count, 2)
    }

    func testDecodeOrderedGreenfieldAttachments() throws {
        let post = SocialPayloadDecoder.post(.object([
            "id": .string("post-rich"),
            "createdAt": .string("2026-09-27T12:00:00.000Z"),
            "kind": .string("media"),
            "content": .array([
                .object([
                    "id": .string("content-image"), "type": .string("image"), "order": .number(1),
                    "attachment": .object([
                        "id": .string("att-image"), "kind": .string("image"), "mimeType": .string("image/png"),
                        "filename": .string("Photo.png"), "byteSize": .number(100), "status": .string("ready"),
                        "originalURL": .string("https://api.example.test/v1/attachments/att-image/content"),
                        "thumbnailURL": .string("https://api.example.test/v1/attachments/att-image/thumbnail")
                    ])
                ]),
                .object([
                    "id": .string("content-pdf"), "type": .string("pdf"), "order": .number(0),
                    "caption": .string("Architecture"),
                    "attachment": .object([
                        "id": .string("att-pdf"), "kind": .string("pdf"), "mimeType": .string("application/pdf"),
                        "filename": .string("Architecture.pdf"), "byteSize": .number(200), "status": .string("ready"),
                        "originalURL": .string("https://api.example.test/v1/attachments/att-pdf/content")
                    ])
                ])
            ])
        ]))

        XCTAssertEqual(post?.media.map(\.id), ["att-pdf", "att-image"])
        XCTAssertEqual(post?.media.map(\.kind), ["pdf", "image"])
        XCTAssertEqual(post?.media.first?.altText, "Architecture")
        XCTAssertEqual(post?.media.map(\.status), ["ready", "ready"])
        XCTAssertEqual(post?.media.last?.thumbnailURL?.lastPathComponent, "thumbnail")
        let canonical = try XCTUnwrap(post.map { ModulaPostMapper.map($0) })
        XCTAssertEqual(canonical.content.map(PostRendererKind.resolve), [.pdf, .image])
    }

    func testProcessingAttachmentWithoutURLRemainsVisible() throws {
        let post = SocialPayloadDecoder.post(.object([
            "id": .string("post-processing"),
            "createdAt": .string("2026-09-27T12:00:00.000Z"),
            "kind": .string("media"),
            "content": .array([
                .object([
                    "id": .string("content-video"), "type": .string("video"), "order": .number(0),
                    "attachment": .object([
                        "id": .string("att-video"), "kind": .string("video"),
                        "mimeType": .string("video/mp4"), "filename": .string("Clip.mp4"),
                        "status": .string("processing")
                    ])
                ])
            ])
        ]))

        XCTAssertEqual(post?.media.count, 1)
        XCTAssertNil(post?.media.first?.url)
        let attachment = try XCTUnwrap(post?.media.first.map(ModulaPostMapper.attachment))
        XCTAssertEqual(attachment.resolvedRemoteState, .processing)
    }

    func testPresentationPolicyUsesOneCanonicalPostModel() {
        let attachment = ModulaAttachment(
            id: "image-1",
            kind: .image,
            remoteURL: URL(string: "https://api.example.test/v1/attachments/image-1/content"),
            mimeType: "image/jpeg"
        )
        let post = ModulaPost(
            id: "post-1",
            author: nil,
            createdAt: Date(),
            editedAt: nil,
            body: "Caption",
            content: [.image(.init(attachment: attachment))],
            context: PostContext(feed: nil, location: nil, audience: nil, visibility: .public, audioTitle: nil, collection: nil, topic: nil, module: nil),
            engagement: PostEngagement(liked: false, saved: false, reposted: false, viewerReaction: nil, likeCount: 0, replyCount: 0, repostCount: 0, quoteCount: 0, reactionCount: 0)
        )

        XCTAssertEqual(post.presentationStyle, .immersiveImage)
        XCTAssertTrue(ModulaPostLayoutPolicy.resolve(post).prefersActionRail)
        let mixed = ModulaPost(
            id: post.id,
            author: post.author,
            createdAt: post.createdAt,
            editedAt: post.editedAt,
            body: post.body,
            content: post.content + [.pdf(.init(attachment: attachment))],
            context: post.context,
            engagement: post.engagement
        )
        XCTAssertEqual(mixed.presentationStyle, .mixed)
        XCTAssertFalse(ModulaPostLayoutPolicy.resolve(mixed).prefersActionRail)
    }

    func testCommentPageDecode() {
        let page = SocialPayloadDecoder.commentPage(from: .object([
            "items": .array([
                .object([
                    "id": .string("c1"),
                    "text": .string("Hello"),
                    "createdAt": .string("2026-09-16T12:00:00.000Z"),
                    "author": .object([
                        "id": .string("a1"),
                        "handle": .string("ada"),
                        "displayName": .string("Ada")
                    ]),
                    "replyCount": .number(2),
                    "likeCount": .number(1)
                ]),
                .object([
                    "id": .string("c2"),
                    "text": .string("Reply"),
                    "parentId": .string("c1"),
                    "createdAt": .string("2026-09-16T12:01:00.000Z")
                ])
            ]),
            "nextCursor": .string("n1"),
            "hasMore": .bool(true)
        ]), postID: "p1")
        XCTAssertEqual(page.items.count, 2)
        XCTAssertEqual(page.items[0].text, "Hello")
        XCTAssertEqual(page.items[1].parentID, "c1")
        XCTAssertTrue(page.hasMore)
    }

    func testLiveGreenfieldCommentSnakeCaseDecode() {
        let page = SocialPayloadDecoder.commentPage(from: .object([
            "items": .array([
                .object([
                    "comment_id": .string("comment-phase6s-top-1"),
                    "post_id": .string("post-local-owner-media"),
                    "author_actor_id": .string("actor-gaia"),
                    "parent_comment_id": .null,
                    "text": .string("Top-level Phase 6S comment fixture."),
                    "depth": .number(0),
                    "reply_count": .number(1),
                    "created_at": .string("2026-07-18T10:11:55.194Z"),
                    "updated_at": .string("2026-07-26T21:38:51.715Z"),
                    "deleted_at": .null
                ])
            ])
        ]), postID: "post-local-owner-media")
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.items[0].id, "comment-phase6s-top-1")
        XCTAssertEqual(page.items[0].text, "Top-level Phase 6S comment fixture.")
        XCTAssertEqual(page.items[0].author?.id, "actor-gaia")
        XCTAssertNil(page.items[0].parentID)
        XCTAssertEqual(page.items[0].replyCount, 1)
        XCTAssertTrue(PostBackendCapabilities.production.commentReplies)
        XCTAssertTrue(PostBackendCapabilities.production.commentsDelete)
        XCTAssertTrue(PostBackendCapabilities.production.commentsList)
    }

    @MainActor
    func testPostStateStoreSyncsEngagement() {
        let store = PostStateStore()
        var post = fixturePost(id: "sync-1", liked: false, likeCount: 1)
        store.upsert(post)
        store.applyEngagement(postID: "sync-1") { engagement in
            engagement.liked = true
            engagement.likeCount = 2
            engagement.viewerReaction = .like
        }
        let resolved = store.resolved(post)
        XCTAssertTrue(resolved.liked)
        XCTAssertEqual(resolved.likeCount, 2)
        XCTAssertEqual(resolved.viewerReaction, .like)

        post.liked = false
        post.likeCount = 1
        let again = store.resolved(post)
        XCTAssertTrue(again.liked)
        XCTAssertEqual(again.likeCount, 2)
    }

    @MainActor
    func testPostStateStoreDeleteAndHide() {
        let store = PostStateStore()
        store.upsert(fixturePost(id: "del-1", liked: false, likeCount: 0))
        store.markDeleted("del-1")
        XCTAssertNil(store.post(id: "del-1"))
        store.hideLocally("hide-1")
        XCTAssertTrue(store.isHidden("hide-1"))
    }

    func testOwnVersusOtherContextMenus() {
        let own = PostContextActions.menu(isOwn: true, saved: false, capabilities: .production)
        XCTAssertFalse(own.contains { $0.id == "mute-author" })
        XCTAssertTrue(own.contains { $0.id == "copy-link" })
        // P13: editOwnPost is true in production caps (PATCH /v1/posts/:id, server
        // migration 151); the edit entry is in the own-post menu.
        XCTAssertTrue(own.contains { $0.id == "edit-post" })

        var caps = PostBackendCapabilities.production
        caps.deleteOwnPost = true
        let ownEnabled = PostContextActions.menu(isOwn: true, saved: true, capabilities: caps)
        XCTAssertTrue(ownEnabled.contains { $0.id == "edit-post" })
        XCTAssertTrue(ownEnabled.contains { $0.id == "delete" })

        let other = PostContextActions.menu(isOwn: false, saved: false, capabilities: .production)
        XCTAssertTrue(other.contains { $0.id == "mute-author" })
        XCTAssertTrue(other.contains { $0.id == "hide" })
        // Reporting is real (POST /v1/reports) and the live menu shows
        // it; the data menu must not disagree.
        XCTAssertTrue(other.contains { $0.id == "report" })
        XCTAssertTrue(other.contains { $0.id == "spam" })
        XCTAssertFalse(other.contains { $0.id == "notify" })
        XCTAssertFalse(other.contains { $0.id == "community-note" })
    }

    func testGestureThresholdsCentralized() {
        XCTAssertGreaterThan(PostGestureThresholds.longPressDuration, 0.2)
        XCTAssertLessThan(PostGestureThresholds.reactionLongPressDuration, PostGestureThresholds.longPressDuration)
        XCTAssertGreaterThanOrEqual(PostGestureThresholds.minimumHitTarget, 44)
        XCTAssertGreaterThan(PostGestureThresholds.horizontalDominanceRatio, 1)
        XCTAssertGreaterThan(PostGestureThresholds.railMorphThreshold, PostGestureThresholds.dragActivationDistance)
    }

    func testReactionLongPressWinsOverPostPreview() {
        // Like-control hold is shorter than the card chrome preview delay.
        XCTAssertLessThan(PostGestureThresholds.reactionLongPressDuration, 0.4)
        XCTAssertLessThan(PostGestureThresholds.reactionLongPressDuration, PostGestureThresholds.longPressDuration)
        let preview = UILongPressGestureRecognizer()
        let name = String(describing: type(of: preview))
        XCTAssertFalse(ExclusiveReactionRecognizer.isPostPreviewGesture(preview), "Bare UILongPress is not the post preview")
        XCTAssertFalse(name.contains("ContextMenu"))
        XCTAssertEqual(AppPresentation.installedModules.id, String(describing: AppPresentation.installedModules))
    }

    func testReactionNetworkSupportMatchesGreenfieldVocabulary() {
        XCTAssertEqual(Set(SocialReaction.networkSupported.map(\.rawValue)), ["like", "love", "laugh", "fire", "celebrate", "insightful", "support", "curious"])
        XCTAssertTrue(PostBackendCapabilities.production.multiReactions)
    }

    func testSocialTextLinksUseCanonicalRoutesWithoutLinkingEmailAddresses() throws {
        let attributed = PostTextLinks.attributed("Hello @andrei.modula, #travel. someone@example.com")
        let urls = attributed.runs.compactMap(\.link)
        XCTAssertEqual(urls.count, 2)
        XCTAssertEqual(PostTextLinks.route(for: urls[0]), .profile("andrei.modula", .overview))
        // P10: a hashtag has its own canonical timeline, not a search.
        XCTAssertEqual(PostTextLinks.route(for: urls[1]), .hashtag("travel"))
        XCTAssertNil(PostTextLinks.route(for: URL(string: "https://example.com")!))
    }

    func testVoiceOverSummaryIncludesEngagement() {
        var post = fixturePost(id: "vo-1", liked: true, likeCount: 12)
        post.replyCount = 3
        post.repostCount = 1
        let summary = post.voiceOverSummary
        XCTAssertTrue(summary.contains("Ada"))
        XCTAssertTrue(summary.contains("Hello"))
        XCTAssertTrue(summary.contains("reactions") || summary.contains("12"))
        XCTAssertTrue(summary.contains("comments") || summary.contains("3"))
    }

    func testDiscoverBridgePreservesIdentity() {
        let discover = DiscoverPost(
            id: "d1",
            author: DiscoverPerson(
                id: "a", handle: "ada", displayName: "Ada", kind: nil, bio: nil,
                avatarURL: nil, followerCount: nil, followingCount: nil, postCount: nil,
                isFollowing: false, followsViewer: false, isVerified: false, joinedAt: nil
            ),
            createdAt: Date(),
            text: "Hi",
            kind: .text,
            media: nil,
            likeCount: 4,
            replyCount: 1,
            audience: "public"
        )
        let social = discover.asSocialPost()
        XCTAssertEqual(social.id, "d1")
        XCTAssertEqual(social.likeCount, 4)
        XCTAssertEqual(social.author?.handle, "ada")
    }

    private func fixturePost(id: String, liked: Bool, likeCount: Int) -> SocialPost {
        SocialPost(
            id: id,
            author: SocialAuthor(id: "a", handle: "ada", displayName: "Ada", avatarURL: nil),
            createdAt: Date(),
            editedAt: nil,
            feed: "forYou",
            text: "Hello",
            kind: .text,
            visibility: .public,
            audience: "public",
            media: [],
            link: nil,
            module: nil,
            glowColour: nil,
            engagement: PostEngagement(
                liked: liked,
                saved: false,
                reposted: false,
                viewerReaction: liked ? .like : nil,
                likeCount: likeCount,
                replyCount: 0,
                repostCount: 0,
                quoteCount: 0,
                reactionCount: likeCount
            )
        )
    }
}

// MARK: - I06 article / long-post publish identity

final class ArticlePublishIdentityTests: XCTestCase {
    private func body(title: String = "Once", audience: String = "public") -> JSONValue {
        .object([
            "text": .string(""),
            "audience": .string(audience),
            "article": .object([
                "title": .string(title),
                "body": .array([
                    .object([
                        "type": .string("paragraph"),
                        "spans": .array([.object(["text": .string("Hello")])])
                    ])
                ])
            ])
        ])
    }

    private func fingerprint(
        _ value: JSONValue, account: String? = "account-1", acting: String? = nil
    ) -> String {
        let result = ArticlePublishIdentity.fingerprint(
            body: value, accountID: account, actingActorID: acting
        )
        XCTAssertNotNil(result)
        return result ?? ""
    }

    func testSamePayloadReusesKeyAndChangedPayloadMintsFresh() {
        var draft = SocialArticleDraft.fresh(mode: .article)
        var minted = 0
        func mint() -> String { minted += 1; return "key-\(minted)" }
        let first = draft.publishAttemptKey(fingerprint: fingerprint(body()), mint: mint)
        XCTAssertEqual(draft.publishAttemptKey(fingerprint: fingerprint(body()), mint: mint), first)
        // A title-only change must not reuse the key: the server compares
        // only body text on a replay and would silently return the
        // original post, dropping the new title.
        let changed = draft.publishAttemptKey(
            fingerprint: fingerprint(body(title: "Twice")), mint: mint
        )
        XCTAssertNotEqual(changed, first)
        // Editing back reuses the earlier key, because that publish may
        // still have committed unseen.
        XCTAssertEqual(draft.publishAttemptKey(fingerprint: fingerprint(body()), mint: mint), first)
        XCTAssertEqual(draft.publishAttempts?.count, 2)
    }

    func testFingerprintCoversAudienceAccountAndActingIdentity() {
        let base = fingerprint(body())
        XCTAssertNotEqual(fingerprint(body(audience: "private")), base)
        XCTAssertNotEqual(fingerprint(body(), account: "account-2"), base)
        XCTAssertNotEqual(fingerprint(body(), account: nil), base)
        XCTAssertNotEqual(fingerprint(body(), acting: "page-1"), base)
        XCTAssertNotEqual(
            fingerprint(body(), acting: "page-1"), fingerprint(body(), acting: "page-2")
        )
    }

    func testAttemptStartsUnknownAndResendingARefusedAttemptIsUnknownAgain() {
        var draft = SocialArticleDraft.fresh(mode: .longPost)
        let payloadPrint = fingerprint(body())
        let key = draft.publishAttemptKey(fingerprint: payloadPrint, mint: { "key-1" })
        XCTAssertTrue(draft.hasUnknownPublishAttempt)
        draft.settlePublishAttempt(key: key, outcomeUnknown: false)
        XCTAssertFalse(draft.hasUnknownPublishAttempt)
        XCTAssertEqual(draft.publishAttemptKey(fingerprint: payloadPrint, mint: { "key-2" }), key)
        XCTAssertTrue(draft.hasUnknownPublishAttempt)
    }

    /// The lost-response case end to end on the client: the attempt is
    /// saved before the request, the outcome stays unknown, and a draft
    /// restored after a restart retries with the identical key — the one
    /// the server dedupes on, so one post exists.
    func testLostResponseRetryAfterRestartReusesPersistedKey() throws {
        let suite = "article-publish-identity-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var draft = SocialArticleDraft.fresh(mode: .article)
        draft.title = "Once"
        let payloadPrint = fingerprint(body())
        let key = draft.publishAttemptKey(fingerprint: payloadPrint, mint: { "persisted-key" })
        ArticleDraftStore.save(draft, defaults: defaults)
        draft.settlePublishAttempt(
            key: key,
            outcomeUnknown: ArticlePublishIdentity.outcomeIsUnknown(APIError.invalidResponse)
        )
        ArticleDraftStore.save(draft, defaults: defaults)

        var restored = try XCTUnwrap(ArticleDraftStore.loadAll(defaults: defaults).first)
        XCTAssertTrue(restored.hasUnknownPublishAttempt)
        XCTAssertEqual(
            restored.publishAttemptKey(fingerprint: payloadPrint, mint: { "a-new-key" }), "persisted-key"
        )
    }

    func testDraftSavedBeforeAttemptsExistedStillDecodes() throws {
        let json = """
        {"id":"d1","mode":"article","longPostText":"","title":"Old","subtitle":"",
         "blocks":[{"id":"b1","kind":"paragraph","text":"Hello"}],
         "audience":"public","updatedAt":0}
        """
        let draft = try JSONDecoder().decode(SocialArticleDraft.self, from: Data(json.utf8))
        XCTAssertEqual(draft.title, "Old")
        XCTAssertNil(draft.publishAttempts)
        XCTAssertFalse(draft.hasUnknownPublishAttempt)
    }

    func testOutcomeUnknownCoversTransportAccountChangedAndServerFailures() {
        XCTAssertTrue(ArticlePublishIdentity.outcomeIsUnknown(URLError(.timedOut)))
        XCTAssertTrue(ArticlePublishIdentity.outcomeIsUnknown(URLError(.networkConnectionLost)))
        XCTAssertTrue(ArticlePublishIdentity.outcomeIsUnknown(CancellationError()))
        XCTAssertTrue(ArticlePublishIdentity.outcomeIsUnknown(APIError.invalidResponse))
        // Thrown after the request itself succeeded: the post may be live.
        XCTAssertTrue(ArticlePublishIdentity.outcomeIsUnknown(APIError.accountChanged))
        for status in [500, 502, 503, 599, 408, 409] {
            XCTAssertTrue(
                ArticlePublishIdentity.outcomeIsUnknown(APIError.rejected(status, "X")),
                "status \(status)"
            )
        }
    }

    func testConfirmedRefusalsAreNotUnknown() {
        for status in [400, 401, 403, 404, 413, 422, 429] {
            XCTAssertFalse(
                ArticlePublishIdentity.outcomeIsUnknown(APIError.rejected(status, "X")),
                "status \(status)"
            )
        }
        XCTAssertFalse(ArticlePublishIdentity.outcomeIsUnknown(APIError.unauthenticated))
        XCTAssertFalse(ArticlePublishIdentity.outcomeIsUnknown(APIError.unconfigured))
        XCTAssertFalse(ArticlePublishIdentity.outcomeIsUnknown(APIError.secureStorage))
        XCTAssertFalse(ArticlePublishIdentity.outcomeIsUnknown(
            APIError.stepUpRequired(StepUpRequirement(action: nil, maxAgeSeconds: nil))
        ))
    }

    private func makeDefaults() throws -> (defaults: UserDefaults, suite: String) {
        let suite = "article-publish-identity-\(UUID().uuidString)"
        return (try XCTUnwrap(UserDefaults(suiteName: suite)), suite)
    }

    /// The review's first blocker, on the seam every publish save goes
    /// through: the client only reports accountChanged after a request
    /// that itself succeeded, so a request that FAILS during a switch
    /// throws the transport error, 5xx, 409 or invalidResponse itself.
    /// None of those may write the purged draft — article, attempts or
    /// attachment ids — back under the new account, and neither may
    /// signing out, or an accountChanged whose account signed back in.
    func testFailingPublishDuringAccountChangeSavesNothing() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        var draft = SocialArticleDraft.fresh(mode: .article)
        draft.title = "Previous account"
        _ = draft.publishAttemptKey(fingerprint: fingerprint(body()), mint: { "key-1" })
        // The purge has already run: the store the save would reach is
        // the new account's, and it is empty.
        XCTAssertTrue(ArticleDraftStore.loadAll(defaults: defaults).isEmpty)
        let failures: [Error] = [
            URLError(.timedOut), URLError(.networkConnectionLost),
            APIError.rejected(500, "X"), APIError.rejected(409, "CONFLICT"),
            APIError.invalidResponse, CancellationError()
        ]
        for failure in failures {
            XCTAssertEqual(
                ArticlePublishIdentity.saveDraftForPublish(
                    draft, capturedAccountID: "account-1",
                    currentAccountID: "account-2", error: failure, defaults: defaults
                ),
                .accountChanged, "\(failure)"
            )
            XCTAssertTrue(ArticleDraftStore.loadAll(defaults: defaults).isEmpty, "\(failure)")
        }
        // Signed out mid-request is a change too.
        XCTAssertEqual(
            ArticlePublishIdentity.saveDraftForPublish(
                draft, capturedAccountID: "account-1", currentAccountID: nil,
                error: URLError(.timedOut), defaults: defaults
            ),
            .accountChanged
        )
        // And accountChanged itself is never overruled by the same
        // account having signed back in before the save.
        XCTAssertEqual(
            ArticlePublishIdentity.saveDraftForPublish(
                draft, capturedAccountID: "account-1", currentAccountID: "account-1",
                error: APIError.accountChanged, defaults: defaults
            ),
            .accountChanged
        )
        XCTAssertTrue(ArticleDraftStore.loadAll(defaults: defaults).isEmpty)
        // The guard the success path deletes behind answers the same way.
        XCTAssertFalse(ArticlePublishIdentity.accountStillCurrent(
            capturedAccountID: "account-1", currentAccountID: "account-2"
        ))
        XCTAssertTrue(ArticlePublishIdentity.accountStillCurrent(
            capturedAccountID: "account-1", currentAccountID: "account-1"
        ))
        // Fail-closed at capture too: no captured account is never
        // current, not even against a signed-out nil.
        XCTAssertFalse(ArticlePublishIdentity.accountStillCurrent(
            capturedAccountID: nil, currentAccountID: nil
        ))
        XCTAssertFalse(ArticlePublishIdentity.accountStillCurrent(
            capturedAccountID: nil, currentAccountID: "account-1"
        ))
        XCTAssertEqual(
            ArticlePublishIdentity.saveDraftForPublish(
                draft, capturedAccountID: nil, currentAccountID: nil,
                defaults: defaults
            ),
            .accountChanged
        )
        XCTAssertTrue(ArticleDraftStore.loadAll(defaults: defaults).isEmpty)
    }

    /// The delta re-review's blocker, on the seam the editor's Save
    /// draft goes through: a locked editor's save writes nothing AND
    /// reports false, so the view cannot set a Saved time beside the
    /// copy saying the draft has not been saved here. The view itself
    /// (disabled buttons, hidden stale time, Close still leaving)
    /// stays a Friday device check; no seam test can see it.
    func testLockedEditorSaveReportsNoWrite() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        var draft = SocialArticleDraft.fresh(mode: .article)
        draft.title = "Previous account"
        XCTAssertFalse(ArticlePublishIdentity.saveDraftUnlessLocked(
            draft, lockedAfterAccountChange: true, defaults: defaults
        ))
        XCTAssertTrue(ArticleDraftStore.loadAll(defaults: defaults).isEmpty)
        // Fail-closed is not fail-always: unlocked, the same save
        // writes and earns its confirmation.
        XCTAssertTrue(ArticlePublishIdentity.saveDraftUnlessLocked(
            draft, lockedAfterAccountChange: false, defaults: defaults
        ))
        XCTAssertEqual(ArticleDraftStore.loadAll(defaults: defaults).first?.id, draft.id)
        // Locking after a real save writes nothing further either: an
        // edit made on the locked editor never reaches the store.
        draft.title = "Edited while locked"
        XCTAssertFalse(ArticlePublishIdentity.saveDraftUnlessLocked(
            draft, lockedAfterAccountChange: true, defaults: defaults
        ))
        XCTAssertEqual(
            ArticleDraftStore.loadAll(defaults: defaults).first?.title, "Previous account"
        )
    }

    /// The same hole in the upload catch: a throwing transfer during a
    /// switch propagates its own error, and the draft it would save
    /// carries the previous account's remote attachment ids. The
    /// upload path saves through the same seam, so it writes nothing.
    func testFailingUploadDuringAccountChangeSavesNothing() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        var draft = SocialArticleDraft.fresh(mode: .article)
        draft.title = "Previous account"
        draft.headerImage = SocialArticleDraft.ArticleDraftImage(
            id: "image-1", fileName: nil, altText: "",
            remoteAttachmentID: "attachment-1", remoteURLString: nil, mimeType: "image/jpeg"
        )
        let failures: [Error] = [URLError(.networkConnectionLost), APIError.rejected(502, "X")]
        for failure in failures {
            XCTAssertEqual(
                ArticlePublishIdentity.saveDraftForPublish(
                    draft, capturedAccountID: "account-1",
                    currentAccountID: "account-2", error: failure, defaults: defaults
                ),
                .accountChanged, "\(failure)"
            )
        }
        XCTAssertTrue(ArticleDraftStore.loadAll(defaults: defaults).isEmpty)
        // Fail-closed is not fail-always: the same failing upload with
        // no switch keeps the draft, attachment id and all.
        XCTAssertEqual(
            ArticlePublishIdentity.saveDraftForPublish(
                draft, capturedAccountID: "account-1", currentAccountID: "account-1",
                error: URLError(.networkConnectionLost), defaults: defaults
            ),
            .saved
        )
        XCTAssertEqual(
            ArticleDraftStore.loadAll(defaults: defaults).first?.headerImage?.remoteAttachmentID,
            "attachment-1"
        )
    }

    /// The review's second blocker: a brand-new draft published while
    /// 10 exist. The pre-request save must hold 11 rather than evict
    /// the oldest — on a clean success the original 10 are exactly
    /// what remains, on a failure all 11 stay, and an ordinary update
    /// afterwards does not shrink the store back under the oldest.
    func testPublishSaveWithTenDraftsEvictsNothing() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        var stored: [SocialArticleDraft] = []
        for number in 1...10 {
            var draft = SocialArticleDraft.fresh(mode: .article)
            draft.id = "draft-\(number)"
            draft.title = "Draft \(number)"
            stored.append(draft)
            ArticleDraftStore.save(draft, defaults: defaults)
        }
        XCTAssertEqual(ArticleDraftStore.loadAll(defaults: defaults).count, 10)

        var fresh = SocialArticleDraft.fresh(mode: .article)
        fresh.id = "draft-new"
        fresh.title = "Brand new"
        _ = fresh.publishAttemptKey(fingerprint: fingerprint(body()), mint: { "key-new" })
        XCTAssertEqual(
            ArticlePublishIdentity.saveDraftForPublish(
                fresh, capturedAccountID: "account-1", currentAccountID: "account-1",
                defaults: defaults
            ),
            .saved
        )
        var all = ArticleDraftStore.loadAll(defaults: defaults)
        XCTAssertEqual(all.count, 11)
        XCTAssertEqual(Set(all.map(\.id)), Set(stored.map(\.id) + ["draft-new"]))
        // The attempt really is persisted, not merely the draft.
        XCTAssertEqual(all.first { $0.id == "draft-new" }?.publishAttempts?.first?.key, "key-new")

        // A failed publish keeps all 11, and saving an already-stored
        // draft the ordinary way does not lose the oldest one save later.
        var oldest = try XCTUnwrap(stored.first)
        oldest.title = "Draft 1, edited"
        ArticleDraftStore.save(oldest, defaults: defaults)
        all = ArticleDraftStore.loadAll(defaults: defaults)
        XCTAssertEqual(all.count, 11)
        XCTAssertEqual(Set(all.map(\.id)), Set(stored.map(\.id) + ["draft-new"]))

        // A clean success deletes only its own draft: the original 10,
        // oldest included, are what remains.
        ArticleDraftStore.delete(id: "draft-new", defaults: defaults)
        all = ArticleDraftStore.loadAll(defaults: defaults)
        XCTAssertEqual(all.count, 10)
        XCTAssertEqual(Set(all.map(\.id)), Set(stored.map(\.id)))
    }
    // MARK: - Find 210a Quotes list (written, not run)

    func testQuotesPageDecodesCountAboveVisibleItems() {
        let page = PostQuotePage.decode(from: .object([
            "items": .array([.object([
                "id": .string("q1"), "createdAt": .string("2026-12-12T09:00:00.000Z"),
                "kind": .string("text"), "text": .string("Quoting this"), "quoteCount": .number(0)
            ])]),
            "hasMore": .bool(true), "nextCursor": .string("2026-12-12T09:00:00.000Z|q1"),
            "quoteCount": .number(6)
        ]))
        XCTAssertEqual(page.items.map(\.id), ["q1"])
        XCTAssertEqual(page.quoteCount, 6)
        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(page.nextCursor, "2026-12-12T09:00:00.000Z|q1")
        // Missing fields never invent a count or another page.
        let bare = PostQuotePage.decode(from: .object([:]))
        XCTAssertTrue(bare.items.isEmpty)
        XCTAssertEqual(bare.quoteCount, 0)
        XCTAssertFalse(bare.hasMore)
    }

    func testQuotesFailureKeepsOldServerApartFromUnavailablePost() {
        XCTAssertEqual(PostQuotesLogic.failure(for: .routeNotFound), .notOnThisServer)
        XCTAssertEqual(PostQuotesLogic.failure(for: .rejected(404, "NOT_FOUND")), .postUnavailable)
        if case .failed = PostQuotesLogic.failure(for: .rejected(500, "SERVER_ERROR")) {} else {
            XCTFail("a server error is a retryable failure, not an empty list")
        }
    }

    func testQuotesHiddenNoteAndMerging() {
        XCTAssertTrue(PostQuotesLogic.showsHiddenQuotesNote(loaded: 2, quoteCount: 6, hasMore: false))
        XCTAssertFalse(PostQuotesLogic.showsHiddenQuotesNote(loaded: 2, quoteCount: 6, hasMore: true))
        XCTAssertFalse(PostQuotesLogic.showsHiddenQuotesNote(loaded: 6, quoteCount: 6, hasMore: false))
        XCTAssertFalse(PostQuotesLogic.showsHiddenQuotesNote(loaded: 0, quoteCount: 0, hasMore: false))
        XCTAssertEqual(PostQuotesLogic.countLabel(1), "1 quote")
        XCTAssertEqual(PostQuotesLogic.countLabel(6), "6 quotes")
        func post(_ id: String) -> SocialPost {
            SocialPayloadDecoder.post(.object([
                "id": .string(id), "createdAt": .string("2026-12-12T09:00:00.000Z"),
                "kind": .string("text"), "text": .string(id)
            ]))!
        }
        let merged = PostQuotesLogic.merging([post("a"), post("b")], page: [post("b"), post("c")])
        XCTAssertEqual(merged.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(RouteParser.parse("/post/post-abc/quotes"), .post("post-abc", .quotes))
    }

    func testQuotesEmptyPageWithMoreIsNeverNoneVisible() {
        // The server's bounded scan can return empty + hasMore + frontier
        // cursor: older quotes are unchecked, so "no quotes you can see"
        // would be false, whatever the stored count says.
        XCTAssertEqual(
            PostQuotesLogic.emptyPresentation(quoteCount: 323, hasMore: true, nextCursor: "c1"),
            .moreToCheck
        )
        XCTAssertEqual(
            PostQuotesLogic.emptyPresentation(quoteCount: 0, hasMore: true, nextCursor: "c1"),
            .moreToCheck
        )
        // More remain but no usable way onward is incomplete, not empty.
        XCTAssertEqual(
            PostQuotesLogic.emptyPresentation(quoteCount: 323, hasMore: true, nextCursor: nil),
            .couldNotContinue
        )
        XCTAssertEqual(
            PostQuotesLogic.emptyPresentation(quoteCount: 323, hasMore: true, nextCursor: ""),
            .couldNotContinue
        )
        // None-visible and no-quotes only once nothing remains unchecked.
        XCTAssertEqual(
            PostQuotesLogic.emptyPresentation(quoteCount: 3, hasMore: false, nextCursor: nil),
            .noneVisible
        )
        XCTAssertEqual(
            PostQuotesLogic.emptyPresentation(quoteCount: 0, hasMore: false, nextCursor: nil),
            .noQuotes
        )
        XCTAssertTrue(PostQuotesLogic.canContinue(hasMore: true, nextCursor: "c1"))
        XCTAssertFalse(PostQuotesLogic.canContinue(hasMore: true, nextCursor: nil))
        XCTAssertFalse(PostQuotesLogic.canContinue(hasMore: true, nextCursor: ""))
        XCTAssertFalse(PostQuotesLogic.canContinue(hasMore: false, nextCursor: "c1"))
    }

    @MainActor
    func testQuotesContinuationFollowsEmptyPagesToVisibleQuotes() async throws {
        func post(_ id: String) -> SocialPost {
            SocialPayloadDecoder.post(.object([
                "id": .string(id), "createdAt": .string("2026-12-12T09:00:00.000Z"),
                "kind": .string("text"), "text": .string(id)
            ]))!
        }
        var requested: [String?] = []
        let page = try await PostQuotesLogic.followingEmptyPages(startingAt: nil) { cursor in
            requested.append(cursor)
            switch cursor {
            case nil:
                return PostQuotePage(items: [], nextCursor: "c1", hasMore: true, quoteCount: 323)
            case "c1":
                return PostQuotePage(items: [], nextCursor: "c2", hasMore: true, quoteCount: 323)
            default:
                return PostQuotePage(items: [post("q1")], nextCursor: nil, hasMore: false, quoteCount: 323)
            }
        }
        XCTAssertEqual(requested, [nil, "c1", "c2"])
        XCTAssertEqual(page.items.map(\.id), ["q1"])
        XCTAssertFalse(page.hasMore)

        // A short visible page is a real page: never prefetched past.
        var shortRequests = 0
        let short = try await PostQuotesLogic.followingEmptyPages(startingAt: nil) { _ in
            shortRequests += 1
            return PostQuotePage(items: [post("q2")], nextCursor: "c9", hasMore: true, quoteCount: 9)
        }
        XCTAssertEqual(shortRequests, 1)
        XCTAssertEqual(short.nextCursor, "c9")
        XCTAssertTrue(short.hasMore)
    }

    @MainActor
    func testQuotesContinuationIsBoundedAndKeepsTheCursor() async throws {
        var requested: [String?] = []
        let page = try await PostQuotesLogic.followingEmptyPages(startingAt: nil) { cursor in
            requested.append(cursor)
            return PostQuotePage(
                items: [], nextCursor: "c\(requested.count)", hasMore: true, quoteCount: 5000
            )
        }
        XCTAssertEqual(requested.count, PostQuotesLogic.maxPagesPerSearch)
        XCTAssertTrue(page.items.isEmpty)
        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(page.nextCursor, "c\(PostQuotesLogic.maxPagesPerSearch)")
        // The bound leaves an honest, continuable state for the person.
        XCTAssertEqual(
            PostQuotesLogic.emptyPresentation(
                quoteCount: page.quoteCount, hasMore: page.hasMore, nextCursor: page.nextCursor
            ),
            .moreToCheck
        )
    }

    @MainActor
    func testQuotesContinuationDropsStalledCursorAndPropagatesErrors() async throws {
        // A repeated cursor makes no progress: stop, keep hasMore true,
        // drop the cursor so the list reads incomplete, not finished.
        var requests = 0
        let stalled = try await PostQuotesLogic.followingEmptyPages(startingAt: "c1") { _ in
            requests += 1
            return PostQuotePage(items: [], nextCursor: "c1", hasMore: true, quoteCount: 40)
        }
        XCTAssertEqual(requests, 1)
        XCTAssertTrue(stalled.hasMore)
        XCTAssertNil(stalled.nextCursor)
        XCTAssertEqual(
            PostQuotesLogic.emptyPresentation(
                quoteCount: stalled.quoteCount, hasMore: stalled.hasMore, nextCursor: stalled.nextCursor
            ),
            .couldNotContinue
        )

        // A continuation failure, account change included, is never
        // swallowed into an empty list.
        do {
            _ = try await PostQuotesLogic.followingEmptyPages(startingAt: nil) { cursor in
                if cursor == nil {
                    return PostQuotePage(items: [], nextCursor: "c1", hasMore: true, quoteCount: 40)
                }
                throw APIError.accountChanged
            }
            XCTFail("a continuation error must propagate")
        } catch let error as APIError {
            XCTAssertEqual(error, .accountChanged)
        }
    }
}

/// Find 164A: no menu may offer feed feedback the server cannot
/// honour, and a local hide may not claim the feed learned anything.
/// The SwiftUI menus themselves are not introspectable here, so they
/// all read `PostFeedbackTruth.actionIDs` and this pins that source
/// plus every data-menu builder; the string sweep over the sources is
/// recorded in the PR.
final class Find164FeedTruthTests: XCTestCase {
    func testProductionCapabilityIsOffAndNoMenuOffersNotInterested() {
        let caps = PostBackendCapabilities.production
        XCTAssertFalse(caps.notInterested)
        XCTAssertEqual(PostFeedbackTruth.actionIDs(isOwn: false, capabilities: caps), ["hide"])
        for items in [
            PostContextActions.menu(isOwn: false, saved: false, capabilities: caps),
            PostContextActions.immersivePanel(isOwn: false, saved: false, capabilities: caps),
            PostContextActions.railContextActions(saved: false, capabilities: caps),
        ] {
            XCTAssertFalse(items.contains { $0.id == "not-interested" })
            XCTAssertFalse(items.contains { $0.title.localizedCaseInsensitiveContains("not interested") })
            XCTAssertTrue(items.contains { $0.id == "hide" })
        }
    }

    func testCapabilityOnRestoresRowInOrderAndHideOffRemovesHide() {
        var caps = PostBackendCapabilities.production
        caps.notInterested = true
        XCTAssertEqual(PostFeedbackTruth.actionIDs(isOwn: false, capabilities: caps), ["not-interested", "hide"])
        XCTAssertTrue(PostContextActions.menu(isOwn: false, saved: false, capabilities: caps)
            .contains { $0.id == "not-interested" })
        caps.hideLocally = false
        XCTAssertEqual(PostFeedbackTruth.actionIDs(isOwn: false, capabilities: caps), ["not-interested"])
        caps.notInterested = false
        XCTAssertEqual(PostFeedbackTruth.actionIDs(isOwn: false, capabilities: caps), [])
    }

    func testOwnPostsGetNoFeedbackRowsWhateverTheCapabilities() {
        var caps = PostBackendCapabilities.production
        caps.notInterested = true
        XCTAssertEqual(PostFeedbackTruth.actionIDs(isOwn: true, capabilities: caps), [])
        let own = PostContextActions.menu(isOwn: true, saved: false, capabilities: caps)
        XCTAssertFalse(own.contains { $0.id == "not-interested" || $0.id == "hide" })
    }

    func testHideCopySaysForNowAndClaimsNoLearning() {
        for copy in [PostFeedbackTruth.postHiddenForNow, PostFeedbackTruth.reelHiddenForNow] {
            XCTAssertTrue(copy.hasSuffix("hidden for now"), copy)
            for lie in ["fewer", "less", "like this", "learn"] {
                XCTAssertFalse(copy.localizedCaseInsensitiveContains(lie), copy)
            }
        }
    }
}

/// #826: the report rows must be able to work on every surface that
/// draws them. Greenfield (deployed fd79f336, moderation repository)
/// accepts exactly six categories and a post or comment target that
/// exists; Home used to send display strings against the author, and
/// several hosts dropped "spam" into `default`. The handlers
/// themselves are SwiftUI, so this pins the vocabulary, the body and
/// every data-menu builder they read; the host sweep is in the PR.
final class PostReportRoutingTests: XCTestCase {
    func testCategoriesAreExactlyTheServerAllowlist() {
        XCTAssertEqual(Set(ModulaReportCategory.allCases.map(\.rawValue)),
                       ["spam", "harassment", "impersonation", "illegal-content", "privacy", "other"])
    }

    func testActionIDsResolveOnlyToAcceptedCategories() {
        XCTAssertEqual(ModulaReportCategory.postAction("report"), .other)
        XCTAssertEqual(ModulaReportCategory.postAction("spam"), .spam)
        XCTAssertEqual(ModulaReportCategory.postAction("report:illegal-content"), .illegalContent)
        XCTAssertEqual(ModulaReportCategory.postAction("report:privacy"), .privacy)
        // The rows and strings the server used to refuse.
        for refused in ["report:hate", "report:misinformation", "report:violence",
                        "Harassment or bullying", "Inappropriate content", "hide", "save"] {
            XCTAssertNil(ModulaReportCategory.postAction(refused), refused)
        }
    }

    func testBodyTargetsTheContentItself() {
        let post = ModulaReportCategory.body(targetType: "post", targetID: "post-1", category: .spam)
        XCTAssertEqual(post["targetType"]?.string, "post")
        XCTAssertEqual(post["targetId"]?.string, "post-1")
        XCTAssertEqual(post["category"]?.string, "spam")
        XCTAssertNil(post["details"], "No author target, no id buried in details")
        let comment = ModulaReportCategory.body(targetType: "comment", targetID: "c-1", category: .illegalContent)
        XCTAssertEqual(comment["targetType"]?.string, "comment")
        XCTAssertEqual(comment["category"]?.string, "illegal-content")
    }

    func testEveryDrawnReportRowResolvesAndTheFlagRemovesThemAll() {
        let caps = PostBackendCapabilities.production
        XCTAssertTrue(caps.reportPost)
        XCTAssertTrue(caps.reportComment)
        for items in [
            PostContextActions.menu(isOwn: false, saved: false, capabilities: caps),
            PostContextActions.immersivePanel(isOwn: false, saved: false, capabilities: caps),
            PostContextActions.railContextActions(saved: false, capabilities: caps),
        ] {
            let ids = items.map(\.id)
            XCTAssertTrue(ids.contains("report"))
            XCTAssertTrue(ids.contains("spam"))
            for id in ids where id == "report" || id == "spam" {
                XCTAssertNotNil(ModulaReportCategory.postAction(id), id)
            }
        }
        XCTAssertTrue(PostContextActions.commentMenu(isOwn: false, capabilities: caps)
            .contains { $0.id == "report" })

        var off = caps
        off.reportPost = false
        off.reportComment = false
        XCTAssertFalse(PostOwnership.other.menuRows(capabilities: off).report,
                       "The live menu reads the same row, so off means off everywhere")
        XCTAssertFalse(PostContextActions.menu(isOwn: false, saved: false, capabilities: off)
            .contains { $0.id == "report" || $0.id == "spam" })
        XCTAssertFalse(PostContextActions.commentMenu(isOwn: false, capabilities: off)
            .contains { $0.id == "report" })
    }

    func testManagedAndOwnPostsGetNoReportRow() {
        for standing in [PostOwnership.primary, .acting, .owned, .pageRole] {
            XCTAssertFalse(standing.menuRows(capabilities: .production).report, "\(standing)")
            XCTAssertFalse(PostContextActions.menu(ownership: standing, saved: false)
                .contains { $0.id == "report" || $0.id == "spam" }, "\(standing)")
        }
        XCTAssertFalse(PostContextActions.commentMenu(isOwn: true).contains { $0.id == "report" })
    }
}

/// 2026-12-13 P0: posts would neither scroll nor swipe on Andrei's
/// phone. These pin the arbitration that replaced the SwiftUI drags
/// on every card and the swipe pan's failure requirement.
final class PostGestureArbitrationTests: XCTestCase {
    func testVerticalAndDiagonalFingersAreScrollings() {
        XCTAssertEqual(PostGestureArbitration.axis(translation: CGSize(width: 0, height: -40), current: .undecided), .vertical)
        XCTAssertEqual(PostGestureArbitration.axis(translation: CGSize(width: 30, height: 30), current: .undecided), .vertical)
        XCTAssertEqual(PostGestureArbitration.axis(translation: CGSize(width: -44, height: 30), current: .undecided), .vertical)
    }

    func testClearHorizontalFingersSwipeBothWays() {
        XCTAssertEqual(PostGestureArbitration.axis(translation: CGSize(width: 40, height: 6), current: .undecided), .horizontal)
        XCTAssertEqual(PostGestureArbitration.axis(translation: CGSize(width: -40, height: -6), current: .undecided), .horizontal)
    }

    // MARK: Swipe cue layout (2026-12-17: Save / Share circles cut at the top)

    func testSwipeCueStripAlwaysSpansTheFullCardHeight() {
        // The regression: the mask strip took its height from the
        // cue stack itself (~66 pt), so the armed circle was
        // sliced where it crossed the strip's top edge. The strip
        // must span the card's full height at every offset, both
        // directions, short cards and tall ones alike.
        for cardHeight in [110.0, 148.0, 220.0, 420.0] {
            for offset in [-160.0, -92.0, -30.0, 30.0, 92.0, 160.0] {
                let strip = PostSwipeCueMetrics.stripRect(
                    cardSize: CGSize(width: 390, height: cardHeight), renderedOffset: offset)
                XCTAssertEqual(strip.minY, 0, accuracy: 0.001)
                XCTAssertEqual(strip.height, cardHeight, accuracy: 0.001)
            }
        }
    }

    func testSwipeCueStripHugsTheVacatedEdgeAndClamps() {
        let size = CGSize(width: 390, height: 148)
        XCTAssertEqual(PostSwipeCueMetrics.stripRect(cardSize: size, renderedOffset: 120),
                       CGRect(x: 0, y: 0, width: 120, height: 148))
        XCTAssertEqual(PostSwipeCueMetrics.stripRect(cardSize: size, renderedOffset: -120),
                       CGRect(x: 270, y: 0, width: 120, height: 148))
        // At rest the strip is the whole card: the cue is
        // transparent there (reveal 0), as before the fix.
        XCTAssertEqual(PostSwipeCueMetrics.stripRect(cardSize: size, renderedOffset: 0),
                       CGRect(x: 0, y: 0, width: 390, height: 148))
        // An offset past the card's own width can never widen
        // the strip past the card.
        XCTAssertEqual(PostSwipeCueMetrics.stripRect(cardSize: size, renderedOffset: 900).width, 390)
        XCTAssertEqual(PostSwipeCueMetrics.stripRect(cardSize: size, renderedOffset: -900).minX, 0)
    }

    func testSwipeCueFitsInsideTheShortestSwipeableCards() {
        // Circle + spacing + label, plus the armed shadow's reach
        // above and below: every real post card clears it.
        XCTAssertEqual(PostSwipeCueMetrics.contentHeight, 66, accuracy: 0.001)
        XCTAssertEqual(PostSwipeCueMetrics.requiredCardHeight, 86, accuracy: 0.001)
        for cardHeight in [110.0, 120.0, 148.0, 200.0] {
            XCTAssertTrue(PostSwipeCueMetrics.fits(cardHeight: cardHeight),
                          "the whole cue, shadow included, must fit a \(cardHeight) pt card")
        }
        XCTAssertFalse(PostSwipeCueMetrics.fits(cardHeight: 80))
    }

    func testNoDecisionBeforeTheFingerClearlyMoves() {
        XCTAssertEqual(PostGestureArbitration.axis(translation: CGSize(width: 8, height: 0), current: .undecided), .undecided)
        XCTAssertEqual(PostGestureArbitration.axis(translation: .zero, current: .undecided), .undecided)
    }

    func testOneDecisionPerFingerNeverFlips() {
        XCTAssertEqual(PostGestureArbitration.axis(translation: CGSize(width: 200, height: 0), current: .vertical), .vertical)
        XCTAssertEqual(PostGestureArbitration.axis(translation: CGSize(width: 0, height: 200), current: .horizontal), .horizontal)
    }

    func testShellEdgesAreNeverThePosts() {
        XCTAssertTrue(PostGestureArbitration.startIsExcluded(x: 10, windowWidth: 393))
        XCTAssertTrue(PostGestureArbitration.startIsExcluded(x: 385, windowWidth: 393))
        XCTAssertFalse(PostGestureArbitration.startIsExcluded(x: 196, windowWidth: 393))
        XCTAssertFalse(PostGestureArbitration.startIsExcluded(x: 32, windowWidth: 393))
        XCTAssertFalse(PostGestureArbitration.startIsExcluded(x: 345, windowWidth: 393))
    }

    func testVerticalFeedWithWideRailsIsNotAHorizontalGallery() {
        // The old failure requirement used width alone, so this feed
        // blocked every swipe. A gallery scrolls sideways only.
        XCTAssertFalse(PostGestureArbitration.isHorizontalScroll(
            contentSize: CGSize(width: 430, height: 6000), boundsSize: CGSize(width: 393, height: 800)))
        XCTAssertTrue(PostGestureArbitration.isHorizontalScroll(
            contentSize: CGSize(width: 1600, height: 400), boundsSize: CGSize(width: 393, height: 400)))
        XCTAssertFalse(PostGestureArbitration.isHorizontalScroll(
            contentSize: CGSize(width: 393, height: 400), boundsSize: CGSize(width: 393, height: 400)))
    }

    func testCommitNeedsDistanceOrSameDirectionFlick() {
        XCTAssertTrue(PostGestureArbitration.commits(translationX: 120, velocityX: 0, threshold: 92))
        XCTAssertTrue(PostGestureArbitration.commits(translationX: -60, velocityX: -1400, threshold: 92))
        XCTAssertFalse(PostGestureArbitration.commits(translationX: -60, velocityX: 1400, threshold: 92))
        XCTAssertFalse(PostGestureArbitration.commits(translationX: 40, velocityX: 2000, threshold: 92))
        XCTAssertFalse(PostGestureArbitration.commits(translationX: 0, velocityX: 0, threshold: 92))
    }

    /// Andrei, 2026-12-15 (cc4e9219): Save/Share revealed and
    /// the feed still scrolled under the same finger. The old
    /// hold only flipped `isScrollEnabled`, which neither
    /// cancels a pan that already recognised nor survives
    /// SwiftUI rewriting `.scrollDisabled(false)` mid-swipe.
    @MainActor
    func testSwipeLockCancelsScrollPansAndSurvivesSwiftUIReenabling() {
        let feed = UIScrollView(frame: CGRect(x: 0, y: 0, width: 393, height: 800))
        feed.contentSize = CGSize(width: 393, height: 6000)
        feed.contentOffset = CGPoint(x: 0, y: 900)
        let pager = UIScrollView(frame: feed.frame)
        pager.contentSize = CGSize(width: 1179, height: 800)
        pager.contentOffset = CGPoint(x: 393, y: 0)
        let lock = PostSwipeScrollLock()
        lock.lock([feed, pager])
        XCTAssertTrue(lock.isLocked)
        XCTAssertFalse(feed.panGestureRecognizer.isEnabled)
        XCTAssertFalse(pager.panGestureRecognizer.isEnabled)
        XCTAssertFalse(feed.isScrollEnabled)

        // SwiftUI re-renders the sliding card and writes its own
        // scroll state back; a cancelled scroll tries to drift.
        feed.isScrollEnabled = true
        feed.panGestureRecognizer.isEnabled = true
        feed.contentOffset = CGPoint(x: 0, y: 1250)
        pager.contentOffset = CGPoint(x: 500, y: 0)
        lock.reassert()
        XCTAssertFalse(feed.isScrollEnabled)
        XCTAssertFalse(feed.panGestureRecognizer.isEnabled)
        XCTAssertEqual(feed.contentOffset, CGPoint(x: 0, y: 900))
        XCTAssertEqual(pager.contentOffset, CGPoint(x: 393, y: 0))

        lock.unlock()
        XCTAssertFalse(lock.isLocked)
        XCTAssertTrue(feed.isScrollEnabled)
        XCTAssertTrue(feed.panGestureRecognizer.isEnabled)
        XCTAssertTrue(pager.panGestureRecognizer.isEnabled)
    }

    @MainActor
    func testSwipeLockNeverWritesAListSomebodyElseDisabled() {
        // Picker up: the feed is scroll-disabled when the swipe
        // wins, then the takeover closes the picker and SwiftUI
        // re-enables it mid-finger. Unlock must not write the
        // stale false back -- that latched the feed in review.
        let feed = UIScrollView(frame: CGRect(x: 0, y: 0, width: 393, height: 800))
        feed.contentSize = CGSize(width: 393, height: 6000)
        feed.contentOffset = CGPoint(x: 0, y: 900)
        feed.isScrollEnabled = false
        let lock = PostSwipeScrollLock()
        lock.lock([feed])
        lock.lock([feed]) // repeated track calls change nothing
        feed.isScrollEnabled = true // picker closed under the finger
        feed.contentOffset = CGPoint(x: 0, y: 1250)
        lock.reassert()
        XCTAssertFalse(feed.panGestureRecognizer.isEnabled)
        XCTAssertEqual(feed.contentOffset, CGPoint(x: 0, y: 900))
        lock.unlock()
        XCTAssertTrue(feed.isScrollEnabled)
        XCTAssertTrue(feed.panGestureRecognizer.isEnabled)
        lock.unlock() // terminal paths can overlap; never a trap

        // And a list whose owner never re-enabled it stays theirs.
        feed.isScrollEnabled = false
        lock.lock([feed])
        lock.unlock()
        XCTAssertFalse(feed.isScrollEnabled)
        XCTAssertTrue(feed.panGestureRecognizer.isEnabled)
    }

    @MainActor
    func testSwipeLockIsRestoredOnTeardownWithoutACancelledFinger() {
        // Review of #805: the recognizer is only installed while
        // armed and its representable has no dismantle hook, so a
        // card removed or a branch flipped mid-swipe may get no
        // cancelled finger and no `isEnabled` flip -- and the
        // display link retained the lock, which retained the
        // link, pinning the feed forever. Teardown must unlock:
        // the anchor's dismantle in the UI, and these two
        // deinitializers behind it.
        let feed = UIScrollView(frame: CGRect(x: 0, y: 0, width: 393, height: 800))
        feed.contentSize = CGSize(width: 393, height: 6000)
        feed.contentOffset = CGPoint(x: 0, y: 900)

        // The gesture coordinator goes away while the card's lock
        // is still alive and holding the feed.
        let lock = PostSwipeScrollLock()
        lock.lock([feed])
        do {
            let coordinator = PostSwipePan.Coordinator(scrollLock: lock)
            XCTAssertFalse(feed.isScrollEnabled)
            XCTAssertFalse(feed.panGestureRecognizer.isEnabled)
            withExtendedLifetime(coordinator) {}
        }
        XCTAssertFalse(lock.isLocked)
        XCTAssertTrue(feed.isScrollEnabled)
        XCTAssertTrue(feed.panGestureRecognizer.isEnabled)

        // And the lock itself can die while locked: the display
        // link's target is weak, so there is no cycle to keep it
        // pinning the feed, and its deinitializer unlocks.
        weak var weakLock: PostSwipeScrollLock?
        do {
            let dying = PostSwipeScrollLock()
            weakLock = dying
            dying.lock([feed])
            XCTAssertFalse(feed.isScrollEnabled)
            XCTAssertFalse(feed.panGestureRecognizer.isEnabled)
            withExtendedLifetime(dying) {}
        }
        XCTAssertNil(weakLock)
        XCTAssertTrue(feed.isScrollEnabled)
        XCTAssertTrue(feed.panGestureRecognizer.isEnabled)
    }

    @MainActor
    func testOffMainTeardownUnlocksButNeverALaterSwipe() async {
        // A deinitializer can run wherever the last reference was
        // released. Off the main thread the teardown must hop to
        // the main actor, not give up -- and the hop must name
        // the engagement it was asked to end, or it would unlock
        // whatever swipe took the lock while it was on its way.
        let feed = UIScrollView(frame: CGRect(x: 0, y: 0, width: 393, height: 800))
        feed.contentSize = CGSize(width: 393, height: 6000)
        feed.contentOffset = CGPoint(x: 0, y: 900)
        let lock = PostSwipeScrollLock()
        lock.lock([feed])
        DispatchQueue.global().sync { lock.unlockFromTeardown() }
        for _ in 0..<100 where lock.isLocked {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(lock.isLocked)
        XCTAssertTrue(feed.isScrollEnabled)
        XCTAssertTrue(feed.panGestureRecognizer.isEnabled)

        // Stale teardown: scheduled for one engagement, then that
        // engagement ends and a later swipe locks again before
        // the main actor can run it. The later swipe keeps the feed.
        lock.lock([feed])
        DispatchQueue.global().sync { lock.unlockFromTeardown() }
        lock.unlock()
        lock.lock([feed])
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(lock.isLocked)
        XCTAssertFalse(feed.isScrollEnabled)
        XCTAssertFalse(feed.panGestureRecognizer.isEnabled)
        lock.unlock()
    }

    /// A window, a horizontal pager around a vertical feed, a
    /// card in the feed with its anchor, a gallery inside the
    /// card and plain card content beside it. Modula's shell has
    /// no pager today; one is built here anyway, because the
    /// gallery rule has to tell the two apart if it ever gets one.
    @MainActor
    private func swipeHierarchy() -> (window: UIWindow, pager: UIScrollView, feed: UIScrollView,
                                      anchor: UIView, gallery: UIScrollView,
                                      inGallery: UIView, inCard: UIView) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 800))
        let pager = UIScrollView(frame: window.bounds)
        pager.contentSize = CGSize(width: 1179, height: 800)
        let feed = UIScrollView(frame: window.bounds)
        feed.contentSize = CGSize(width: 393, height: 6000)
        let card = UIView(frame: CGRect(x: 0, y: 100, width: 393, height: 400))
        let anchor = UIView(frame: CGRect(x: 196.5, y: 200, width: 0, height: 0))
        let gallery = UIScrollView(frame: CGRect(x: 0, y: 50, width: 393, height: 200))
        gallery.contentSize = CGSize(width: 1200, height: 200)
        let inGallery = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 200))
        let inCard = UIView(frame: CGRect(x: 0, y: 300, width: 393, height: 60))
        window.addSubview(pager)
        pager.addSubview(feed)
        feed.addSubview(card)
        card.addSubview(anchor)
        card.addSubview(gallery)
        gallery.addSubview(inGallery)
        card.addSubview(inCard)
        return (window, pager, feed, anchor, gallery, inGallery, inCard)
    }

    /// Andrei, 2026-12-15 (b2f86f37): swiping a post left or
    /// right still moved the feed up and down. #805's lock was
    /// sound and was handed nothing, because discovery walked up
    /// from a `UIGestureRecognizerRepresentable`'s view, which
    /// Apple does not promise is in the hierarchy at all. These
    /// pin the routes that replace it.
    @MainActor
    func testSwipeDiscoveryFindsFeedAndPagerFromTheCardAnchor() {
        let h = swipeHierarchy()
        XCTAssertEqual(PostSwipeScrollDiscovery.scrollViews(anchor: h.anchor, hit: h.inCard),
                       [h.feed, h.pager])
        // Either route alone: no hit view, and no anchor.
        XCTAssertEqual(PostSwipeScrollDiscovery.scrollViews(anchor: h.anchor, hit: nil),
                       [h.feed, h.pager])
        XCTAssertEqual(PostSwipeScrollDiscovery.scrollViews(anchor: nil, hit: h.inCard),
                       [h.feed, h.pager])
        // A detached view -- the recognizer's, in the build that
        // failed -- finds nothing, which is why it is not asked.
        XCTAssertTrue(PostSwipeScrollDiscovery.scrollViews(anchor: UIView(), hit: nil).isEmpty)
        XCTAssertTrue(PostSwipeScrollDiscovery.scrollViews(anchor: nil, hit: nil).isEmpty)
    }

    @MainActor
    func testSwipeDiscoveryDeduplicatesAndCountsAScrollViewItself() {
        let h = swipeHierarchy()
        // Anchor and hit share both scroll views; each is held once.
        XCTAssertEqual(PostSwipeScrollDiscovery.scrollViews(anchor: h.anchor, hit: h.inCard).count, 2)
        // A hit test can land on the scroll view rather than in it.
        XCTAssertEqual(PostSwipeScrollDiscovery.scrollAncestors(of: h.feed), [h.feed, h.pager])
    }

    @MainActor
    func testGalleryInsideTheCardIsNotThePagerAroundIt() {
        let h = swipeHierarchy()
        let inGallery = CGPoint(x: 196, y: 250) // gallery spans 150...350 in the window
        let inCard = CGPoint(x: 196, y: 430)
        // The finger is in the gallery, hit test and all.
        XCTAssertTrue(PostSwipeScrollDiscovery.startsInHorizontalGallery(
            inGallery, anchor: h.anchor, hit: h.inGallery, fallbackRoot: nil))
        // Page dots over the carousel are what the window
        // hit-tests, so the gallery is no ancestor of the hit
        // view; the geometric scan of the list still finds it.
        XCTAssertTrue(PostSwipeScrollDiscovery.startsInHorizontalGallery(
            inGallery, anchor: h.anchor, hit: h.inCard, fallbackRoot: nil))
        // Plain card: the horizontal pager around the feed is an
        // ancestor of the anchor, so it is held, never deferred to.
        XCTAssertFalse(PostSwipeScrollDiscovery.startsInHorizontalGallery(
            inCard, anchor: h.anchor, hit: h.inCard, fallbackRoot: nil))
    }

    @MainActor
    func testGalleryRuleWithoutAnAnchorFallsBackToSize() {
        let h = swipeHierarchy()
        XCTAssertTrue(PostSwipeScrollDiscovery.startsInHorizontalGallery(
            CGPoint(x: 196, y: 250), anchor: nil, hit: h.inGallery, fallbackRoot: nil))
        // The full-window pager is not a gallery, so a plain card
        // still swipes with no anchor to ask.
        XCTAssertFalse(PostSwipeScrollDiscovery.startsInHorizontalGallery(
            CGPoint(x: 196, y: 430), anchor: nil, hit: h.inCard, fallbackRoot: nil))
    }

    func testLiquidMetalProgressIsSignedAndCapped() {
        XCTAssertEqual(PostSwipeLiquidMetalMetrics.progress(offset: 0, threshold: 92), 0)
        XCTAssertEqual(PostSwipeLiquidMetalMetrics.progress(offset: 92, threshold: 92), 1)
        XCTAssertEqual(PostSwipeLiquidMetalMetrics.progress(offset: -46, threshold: 92), -0.5)
        XCTAssertEqual(PostSwipeLiquidMetalMetrics.progress(offset: 400, threshold: 92),
                       PostSwipeLiquidMetalMetrics.maximumProgress)
        XCTAssertEqual(PostSwipeLiquidMetalMetrics.progress(offset: -400, threshold: 92),
                       -PostSwipeLiquidMetalMetrics.maximumProgress)
        XCTAssertEqual(PostSwipeLiquidMetalMetrics.progress(offset: 50, threshold: 0), 0)
        XCTAssertEqual(PostSwipeLiquidMetalMetrics.progress(offset: .nan, threshold: 92), 0)
    }

    /// The yellow placeholder on Andrei's phone (2026-12-15): a
    /// mounted-but-disabled layer effect still asked the native
    /// Menu to draw into a filtered layer at rest. Rest therefore
    /// mounts nothing, whatever the card and whatever the budget.
    func testLiquidMetalIsAbsentAtRestForEveryCard() {
        for treatment in [PostSwipeWarpPolicy.Treatment.liquidMetal, .slideOnly] {
            for effects in [true, false] {
                XCTAssertFalse(PostSwipeWarpPolicy.isWarpMounted(
                    phase: .rest, treatment: treatment,
                    effectsAllowed: effects, pickerPresented: false))
            }
        }
    }

    func testLiquidMetalCoversTheFingerAndTheWholeSpring() {
        // Dragging and settling both mount, so the metal cannot snap
        // flat on the first settle frame when the offset state is
        // already zero; the settle completion is what rests it.
        for phase in [PostSwipeWarpPolicy.Phase.dragging, .settling] {
            XCTAssertTrue(PostSwipeWarpPolicy.isWarpMounted(
                phase: phase, treatment: .liquidMetal,
                effectsAllowed: true, pickerPresented: false), "\(phase)")
            // Effects Off, Low Power and Reduce Motion all arrive
            // here as a budget that does not animate.
            XCTAssertFalse(PostSwipeWarpPolicy.isWarpMounted(
                phase: phase, treatment: .liquidMetal,
                effectsAllowed: false, pickerPresented: false), "\(phase)")
            XCTAssertFalse(PostSwipeWarpPolicy.isWarpMounted(
                phase: phase, treatment: .liquidMetal,
                effectsAllowed: true, pickerPresented: true), "\(phase)")
            XCTAssertFalse(PostSwipeWarpPolicy.isWarpMounted(
                phase: phase, treatment: .slideOnly,
                effectsAllowed: true, pickerPresented: false), "\(phase)")
        }
    }

    func testOnlyTextAndOneReadyPhotoMayBend() {
        typealias Content = PostSwipeWarpPolicy.Content
        XCTAssertEqual(PostSwipeWarpPolicy.treatment(Content()), .liquidMetal)
        XCTAssertEqual(PostSwipeWarpPolicy.treatment(Content(mediaKinds: [.image])),
                       .liquidMetal)
        // A processing photo is a ProgressView stage.
        XCTAssertEqual(PostSwipeWarpPolicy.treatment(
            Content(mediaKinds: [.image], singleMediaReady: false)), .slideOnly)
        // UIKit-backed or scroll/player surfaces, one by one: the
        // AVPlayerLayer video, the PDF page scroll, audio, documents
        // and anything unclassified.
        for kind in [AttachmentKind.video, .pdf, .audio, .document, .unknown] {
            XCTAssertEqual(PostSwipeWarpPolicy.treatment(Content(mediaKinds: [kind])),
                           .slideOnly, "\(kind)")
        }
        XCTAssertEqual(PostSwipeWarpPolicy.treatment(Content(mediaKinds: [.image, .image])),
                       .slideOnly)
        XCTAssertEqual(PostSwipeWarpPolicy.treatment(Content(mediaKinds: [.image, .video])),
                       .slideOnly)
        // The canonical renderer and live local state stay out too,
        // even on an otherwise plain text or photo card.
        XCTAssertEqual(PostSwipeWarpPolicy.treatment(Content(hasStructuredLink: true)), .slideOnly)
        XCTAssertEqual(PostSwipeWarpPolicy.treatment(Content(hasWebLinkCard: true)), .slideOnly)
        XCTAssertEqual(PostSwipeWarpPolicy.treatment(Content(mediaKinds: [.image], hasModule: true)),
                       .slideOnly)
        XCTAssertEqual(PostSwipeWarpPolicy.treatment(Content(hasArticle: true)), .slideOnly)
        XCTAssertEqual(PostSwipeWarpPolicy.treatment(Content(hasPoll: true)), .slideOnly)
    }

    /// The policy read from a real post, through the card's own
    /// attachment mapping: MIME decides the kind, a processing
    /// status is not ready, and a free-text link is the rich card
    /// PostBody would draw.
    func testWarpTreatmentFromARealPost() {
        func post(text: String? = "Hello", media: [SocialPostMedia] = []) -> SocialPost {
            SocialPost(id: "p", author: nil, createdAt: Date(), editedAt: nil, feed: nil,
                       text: text, kind: .text, visibility: .public, audience: nil,
                       media: media, link: nil, module: nil, glowColour: nil,
                       engagement: PostEngagement(liked: false, saved: false, reposted: false,
                                                  viewerReaction: nil, likeCount: 0, replyCount: 0,
                                                  repostCount: 0, quoteCount: 0, reactionCount: 0))
        }
        func medium(_ mime: String, status: String? = nil) -> SocialPostMedia {
            SocialPostMedia(id: mime, url: URL(string: "https://example.invalid/file"),
                            altText: nil, kind: "", aspectRatio: nil,
                            mimeType: mime, status: status)
        }
        XCTAssertEqual(PostSwipeWarpPolicy.treatment(for: post()), .liquidMetal)
        XCTAssertEqual(PostSwipeWarpPolicy.treatment(for: post(media: [medium("image/jpeg")])),
                       .liquidMetal)
        XCTAssertEqual(PostSwipeWarpPolicy.treatment(
            for: post(media: [medium("image/jpeg", status: "processing")])), .slideOnly)
        for mime in ["video/mp4", "application/pdf", "audio/wav", "text/plain"] {
            XCTAssertEqual(PostSwipeWarpPolicy.treatment(for: post(media: [medium(mime)])),
                           .slideOnly, mime)
        }
        XCTAssertEqual(PostSwipeWarpPolicy.treatment(
            for: post(text: "Read https://example.com/story")), .slideOnly)
        // Wider than PostBody on purpose, and only in the safe
        // direction: the policy scans the raw text, PostBody redacts
        // hidden content first, so a link inside a spoiler -- which
        // draws no link card -- still slides rather than bends.
        XCTAssertEqual(PostSwipeWarpPolicy.treatment(
            for: post(text: "The ending is ||https://example.com/ending|| honestly")), .slideOnly)
    }

    /// Review 6354604566: mounting the liquid metal is a
    /// conditional around the card, so the card is rebuilt twice per
    /// swipe and anything durable inside it would collapse under
    /// the finger. The durable choices therefore live in the one
    /// box the modifier owns above the branch. A unit test cannot
    /// mount the branch -- identity is a view-tree fact, and the
    /// phone check is still owed -- but it can hold the box to what
    /// the card reads back from it: every choice kept, a translation
    /// never read back for different words, and one photo's retry
    /// never another's.
    @MainActor
    func testHoistedCardStateKeepsEveryDurableChoice() {
        let state = PostCardSwipeState()
        XCTAssertFalse(state.bodyExpanded(for: "post-1"))
        XCTAssertFalse(state.showsTranslation(for: "post-1"))
        XCTAssertFalse(state.spoilerRevealed(for: "post-1"))
        XCTAssertNil(state.communityNotesByID["note-1"])
        XCTAssertTrue(state.communityNoteRatingsInFlight.isEmpty)
        XCTAssertEqual(state.photoRetryID(for: "photo-1"), 0)

        state.bodyExpandedByPost["post-1"] = true
        state.showsTranslationByPost["post-1"] = true
        state.spoilerRevealedByPost["post-1"] = true
        let bonjourKey = PostTranslationPolicy.stateKey(text: "Bonjour le monde", target: "system")
        state.translationsByKey[bonjourKey] = PostCardSwipeState.Translation(
            key: bonjourKey, translated: "Hello world", sourceName: "French")
        state.communityNotesByID["note-1"] = CommunityNote(
            id: "note-1", text: "Context", status: .helpful,
            helpfulCount: 3, viewerRating: .helpful)
        state.communityNoteRatingsInFlight.insert("note-1")
        state.photoRetryIDs["photo-1"] = 2

        // The same box both arms of the conditional are handed.
        XCTAssertTrue(state.bodyExpanded(for: "post-1"), "an expanded post keeps its height")
        XCTAssertTrue(state.showsTranslation(for: "post-1"))
        XCTAssertTrue(state.spoilerRevealed(for: "post-1"))
        // A different post handed the same row -- a pinned or
        // searched card can be -- inherits none of it.
        XCTAssertFalse(state.bodyExpanded(for: "post-2"))
        XCTAssertFalse(state.showsTranslation(for: "post-2"))
        XCTAssertFalse(state.spoilerRevealed(for: "post-2"))
        XCTAssertEqual(state.communityNotesByID["note-1"]?.viewerRating, .helpful)
        XCTAssertNil(state.communityNotesByID["note-2"], "a reused row inherits no other note")
        XCTAssertTrue(state.communityNoteRatingsInFlight.contains("note-1"),
                      "a rating still out is not tappable again after a remount")
        XCTAssertFalse(state.communityNoteRatingsInFlight.contains("note-2"),
                       "one note in flight never disables another on a reused row")
        XCTAssertEqual(state.photoRetryID(for: "photo-1"), 2)
        XCTAssertEqual(state.photoRetryID(for: "photo-2"), 0,
                       "retrying one picture never reloads another")

        let key = PostTranslationPolicy.stateKey(text: "Bonjour le monde", target: "system")
        XCTAssertEqual(state.translation(for: key).translated, "Hello world")
        XCTAssertEqual(state.translation(for: key).sourceName, "French")
        XCTAssertFalse(state.translation(for: key).showsOriginal)
        // Edited in place, or a new target language: no translation,
        // never the old words under the new text.
        for other in [PostTranslationPolicy.stateKey(text: "Bonsoir le monde", target: "system"),
                      PostTranslationPolicy.stateKey(text: "Bonjour le monde", target: "ro")] {
            XCTAssertNil(state.translation(for: other).translated)
            XCTAssertNil(state.translation(for: other).failure)
            XCTAssertEqual(state.translation(for: other).key, other)
        }
        // A failure is durable too, so a remount cannot quietly ask
        // Apple for the declined download again.
        state.translationsByKey[key] = PostCardSwipeState.Translation(
            key: key, failure: .downloadDidNotFinish, requested: true)
        XCTAssertEqual(state.translation(for: key).failure, .downloadDidNotFinish)
        XCTAssertTrue(state.translation(for: key).requested,
                      "auto-start is spent: a remount never asks Apple again")
        XCTAssertFalse(state.translation(
            for: PostTranslationPolicy.stateKey(text: "Bonsoir le monde", target: "system")).requested,
            "different words have made no request")
    }

    func testClosedPanelShieldNeverOutlivesThePanel() {
        XCTAssertTrue(PostGestureArbitration.panelShouldHide(isOpen: false, isSummonTracking: false))
        XCTAssertFalse(PostGestureArbitration.panelShouldHide(isOpen: true, isSummonTracking: false))
        XCTAssertFalse(PostGestureArbitration.panelShouldHide(isOpen: false, isSummonTracking: true))
    }
}

// MARK: - Post screen overhaul

final class PostDetailLayoutPolicyTests: XCTestCase {
    private func variant(
        hero: [AttachmentKind] = [],
        attachments: [AttachmentKind] = [],
        article: Bool = false,
        poll: Bool = false,
        quote: Bool = false,
        link: Bool = false,
        module: Bool = false
    ) -> PostDetailVariant {
        PostDetailLayoutPolicy.variant(
            heroKinds: hero, attachmentKinds: attachments,
            hasArticle: article, hasPoll: poll, hasQuote: quote,
            hasLink: link, hasModule: module)
    }

    func testVariantComesFromThePayloadThatIsPresent() {
        XCTAssertEqual(variant(hero: [.image]), .photo)
        XCTAssertEqual(variant(hero: [.image, .image]), .gallery)
        XCTAssertEqual(variant(hero: [.image, .video]), .gallery)
        XCTAssertEqual(variant(hero: [.video]), .video)
        XCTAssertEqual(variant(article: true), .article)
        XCTAssertEqual(variant(attachments: [.audio]), .audio)
        XCTAssertEqual(variant(attachments: [.pdf]), .document)
        XCTAssertEqual(variant(attachments: [.document]), .document)
        XCTAssertEqual(variant(attachments: [.unknown]), .document)
        XCTAssertEqual(variant(poll: true), .poll)
        XCTAssertEqual(variant(quote: true), .quote)
        XCTAssertEqual(variant(link: true), .link)
        XCTAssertEqual(variant(module: true), .module)
        XCTAssertEqual(variant(), .text)
    }

    func testPictureKeepsItsScreenAndCarriesTheRestInTheSheet() {
        // A photo post with a poll, a quote and a link is still a photo
        // post; the extras render under the caption instead of
        // replacing the picture with a card.
        XCTAssertEqual(variant(hero: [.image], poll: true, quote: true, link: true), .photo)
        XCTAssertEqual(variant(hero: [.video], article: true), .video)
        // Without a hero, an article outranks the attachments it carries.
        XCTAssertEqual(variant(attachments: [.pdf], article: true), .article)
    }

    func testOpenedMediaIsSizedByTheSharedPlanWithNoDetailClamp() {
        // #759 x #758: no mediaAspectRatio clamp re-crops opened media.
        // Tall, wide and banner keep their real aspect; unknown gets
        // the honest fit box, never an invented crop.
        func plan(_ dimensions: CGSize?) -> PostMediaAspectPlan {
            PostMediaAspectPolicy.plan(
                items: [PostMediaAspectItem(dimensions: dimensions)],
                containerWidth: 390, context: .detail,
                clearance: PostMediaAspectPolicy.detailClearance(
                    topClearance: 110, isCarousel: false, sheetOverlap: 28, typeSize: .large))
        }
        let tall = plan(CGSize(width: 900, height: 1_600))
        XCTAssertEqual(tall.itemSizes[0].width / tall.itemSizes[0].height, 900.0 / 1_600, accuracy: 0.001)
        XCTAssertGreaterThan(tall.topClearance, 110)
        XCTAssertGreaterThanOrEqual(tall.bottomClearance, 28)
        let wide = plan(CGSize(width: 2_560, height: 1_080))
        XCTAssertEqual(wide.itemSizes[0].width / wide.itemSizes[0].height, 2_560.0 / 1_080, accuracy: 0.001)
        XCTAssertEqual(plan(nil).mode, .singlePreserved)
        XCTAssertNil(PostMediaAspectItem(dimensions: CGSize(width: CGFloat.nan, height: 100)).ratio)
        // A conventional fill keeps the full-bleed hero.
        let fill = plan(CGSize(width: 1_000, height: 1_000))
        XCTAssertEqual(fill.mode, .singleFill)
        XCTAssertEqual(fill.stageHeight, fill.mediaHeight)
    }

    func testSheetLapsAStillPictureNeverAPlayer() {
        XCTAssertEqual(PostDetailLayoutPolicy.sheetOverlap(variant: .photo, isMissingMedia: false), 28)
        XCTAssertEqual(PostDetailLayoutPolicy.sheetOverlap(variant: .gallery, isMissingMedia: false), 28)
        XCTAssertEqual(PostDetailLayoutPolicy.sheetOverlap(variant: .video, isMissingMedia: false), 0)
        XCTAssertEqual(PostDetailLayoutPolicy.sheetOverlap(variant: .gallery, isMissingMedia: false, containsVideo: true), 0)
        XCTAssertEqual(PostDetailLayoutPolicy.sheetOverlap(variant: .photo, isMissingMedia: true), 0)
        XCTAssertEqual(PostDetailLayoutPolicy.sheetOverlap(variant: .text, isMissingMedia: false), 0)
    }

    func testOnlyAnEstablishedAudienceIsNamed() {
        XCTAssertEqual(PostDetailLayoutPolicy.visibilityLabel(.public)?.title, "Public")
        XCTAssertEqual(PostDetailLayoutPolicy.visibilityLabel(.followers)?.title, "Followers")
        XCTAssertEqual(PostDetailLayoutPolicy.visibilityLabel(.private)?.title, "Private")
        XCTAssertNil(PostDetailLayoutPolicy.visibilityLabel(.unknown))
    }

    func testShortWritingIsDisplayLongWritingIsReading() {
        XCTAssertFalse(PostDetailLayoutPolicy.usesDisplayText(characterCount: 0))
        XCTAssertTrue(PostDetailLayoutPolicy.usesDisplayText(characterCount: 42))
        XCTAssertTrue(PostDetailLayoutPolicy.usesDisplayText(characterCount: 180))
        XCTAssertFalse(PostDetailLayoutPolicy.usesDisplayText(characterCount: 181))
    }

    func testCompactIdentityOnlyOnceThePostHasLeft() {
        XCTAssertFalse(PostDetailLayoutPolicy.compactTitleVisible(headerMaxY: 640, topClearance: 111))
        XCTAssertFalse(PostDetailLayoutPolicy.compactTitleVisible(headerMaxY: 120, topClearance: 111))
        XCTAssertTrue(PostDetailLayoutPolicy.compactTitleVisible(headerMaxY: 111, topClearance: 111))
        XCTAssertTrue(PostDetailLayoutPolicy.compactTitleVisible(headerMaxY: -80, topClearance: 111))
        XCTAssertFalse(PostDetailLayoutPolicy.compactTitleVisible(headerMaxY: 0, topClearance: 0))
    }

    func testBarTakesTheHeroSchemeOnlyWhileOverTheHero() {
        let clearance: CGFloat = 111
        XCTAssertTrue(PostDetailLayoutPolicy.heroUnderChrome(
            frame: CGRect(x: 0, y: 0, width: 440, height: 520), topClearance: clearance))
        XCTAssertTrue(PostDetailLayoutPolicy.heroUnderChrome(
            frame: CGRect(x: 0, y: -400, width: 440, height: 520), topClearance: clearance))
        XCTAssertFalse(PostDetailLayoutPolicy.heroUnderChrome(
            frame: CGRect(x: 0, y: -500, width: 440, height: 520), topClearance: clearance))
        // Pulled down: the hero's own top is past the bar, but its
        // stretched black backing still covers it, so the bar keeps
        // the dark scheme instead of flipping light mid-pull.
        XCTAssertTrue(PostDetailLayoutPolicy.heroUnderChrome(
            frame: CGRect(x: 0, y: 140, width: 440, height: 520), topClearance: clearance))
    }

    func testContextRowOnlyForEditedOrPlace() {
        XCTAssertFalse(PostDetailLayoutPolicy.showsContextRow(isEdited: false, location: nil))
        XCTAssertTrue(PostDetailLayoutPolicy.showsContextRow(isEdited: true, location: nil))
        XCTAssertTrue(PostDetailLayoutPolicy.showsContextRow(isEdited: false, location: "Norwich"))
    }

    func testEyebrowsNameOnlyWhatNeedsNaming() {
        XCTAssertNil(PostDetailVariant.photo.eyebrow)
        XCTAssertNil(PostDetailVariant.text.eyebrow)
        XCTAssertNil(PostDetailVariant.article.eyebrow)
        XCTAssertEqual(PostDetailVariant.poll.eyebrow?.title, "Poll")
        XCTAssertEqual(PostDetailVariant.document.eyebrow?.title, "File")
    }
}

/// PR 758 review: the variant was right and the content was not. A
/// shown community note vanished from a captioned photo with no poll
/// or quote, an article dropped its PDF, a picture dropped its audio
/// and files, a lone audio post lost its place and module, and a
/// video inside a gallery lost full screen. These pin the plan the
/// sheet actually draws, not just the variant it chooses.
final class PostDetailContentPlanTests: XCTestCase {
    private func attachment(
        _ id: String,
        _ kind: AttachmentKind,
        state: AttachmentRemoteState? = .ready,
        title: String? = nil,
        hasURL: Bool = true
    ) -> ModulaAttachment {
        ModulaAttachment(
            id: id,
            kind: kind,
            remoteURL: hasURL ? URL(string: "https://example.com/\(id)") : nil,
            metadata: AttachmentMetadata(title: title),
            remoteState: state)
    }

    private var module: SocialPostModule {
        SocialPostModule(id: "notes", name: "Vault Notes", status: nil, publisher: nil)
    }

    private var link: PostContentBlock {
        .link(.init(
            destination: URL(string: "https://example.com/story"),
            title: "Story", description: nil, domain: "example.com",
            imageURL: nil, faviconURL: nil))
    }

    private func post(
        _ blocks: [PostContentBlock],
        location: String? = nil,
        audioTitle: String? = nil,
        module: SocialPostModule? = nil
    ) -> ModulaPost {
        ModulaPost(
            id: "post",
            author: nil,
            createdAt: Date(timeIntervalSince1970: 0),
            editedAt: nil,
            body: nil,
            content: blocks,
            context: PostContext(
                feed: nil, location: location, audience: nil, visibility: .public,
                audioTitle: audioTitle, collection: nil, topic: nil, module: module),
            engagement: PostEngagement(
                liked: false, saved: false, reposted: false, viewerReaction: nil,
                likeCount: 0, replyCount: 0, repostCount: 0, quoteCount: 0, reactionCount: 0))
    }

    private func resolve(
        _ post: ModulaPost,
        hero: [ModulaAttachment] = [],
        variant: PostDetailVariant,
        article: Bool = false,
        text: Bool = false
    ) -> PostDetailContentPlan {
        PostDetailContentPlan.resolve(
            post: post, heroPages: hero, variant: variant, hasArticle: article, hasText: text)
    }

    private func attachmentIDs(_ blocks: [PostContentBlock]) -> [String] {
        blocks.flatMap { block -> [String] in
            switch block {
            case .imageGallery(let value): value.attachments.map(\.id)
            case .link: []
            default: block.attachment.map { [$0.id] } ?? []
            }
        }
    }

    private func hasLink(_ plan: PostDetailContentPlan) -> Bool {
        plan.sheetBlocks.contains { if case .link = $0 { true } else { false } }
    }

    func testExtrasAreOneSlotInEveryVariantWithOrWithoutText() {
        // The extras slot is PostExtras, the one renderer of the shown
        // community note, the poll and the quote, and the text slot
        // renders without its own copy. Text plus a note and no poll
        // or quote was the shape that lost the note.
        let photo = attachment("photo", .image)
        let video = attachment("video", .video)
        let plans = [
            resolve(post([.image(.init(attachment: photo))]), hero: [photo], variant: .photo, text: true),
            resolve(post([.image(.init(attachment: photo))]), hero: [photo], variant: .photo),
            resolve(post([.video(.init(attachment: video))]), hero: [video], variant: .video, text: true),
            resolve(post([]), variant: .text, text: true),
            resolve(post([]), variant: .poll, text: true),
            resolve(post([]), variant: .quote),
            resolve(post([]), variant: .article, article: true, text: true),
            resolve(post([.audio(.init(attachment: attachment("song", .audio)))]), variant: .audio, text: true),
            resolve(post([.pdf(.init(attachment: attachment("file", .pdf)))]), variant: .document, text: true),
            resolve(post([link]), variant: .link, text: true),
            resolve(post([], module: module), variant: .module, text: true),
        ]
        for plan in plans {
            XCTAssertEqual(plan.slots.filter { $0 == .extras }.count, 1)
            XCTAssertEqual(Set(plan.slots.map(\.id)).count, plan.slots.count)
        }
    }

    func testArticleKeepsEveryAttachmentLinkModuleAndPlace() {
        let plan = resolve(
            post([
                .pdf(.init(attachment: attachment("pdf", .pdf))),
                .audio(.init(attachment: attachment("song", .audio, title: "Song"))),
                .document(.init(attachment: attachment("doc", .document))),
                link,
            ], location: "King's Lynn", audioTitle: "Song", module: module),
            variant: .article, article: true, text: true)
        XCTAssertEqual(plan.slots.first, .article)
        XCTAssertFalse(plan.slots.contains(.text))
        XCTAssertEqual(attachmentIDs(plan.sheetBlocks), ["pdf", "song", "doc"])
        XCTAssertTrue(hasLink(plan))
        XCTAssertTrue(plan.slots.contains(.sheetBlocks))
        XCTAssertTrue(plan.slots.contains(.module(module)))
        XCTAssertEqual(plan.location, "King's Lynn")
        // One owner each: the canonical renderer cannot chip them again.
        XCTAssertNil(plan.sheetPost.context.module)
        XCTAssertNil(plan.sheetPost.context.location)
        XCTAssertNil(plan.sheetPost.context.audioTitle)
    }

    func testPictureClaimsOnlyItselfAndCarriesTheRestOnce() {
        let photo = attachment("photo", .image)
        let plan = resolve(
            post([
                .image(.init(attachment: photo)),
                .audio(.init(attachment: attachment("song", .audio, title: "Song"))),
                .pdf(.init(attachment: attachment("pdf", .pdf))),
                .document(.init(attachment: attachment("doc", .unknown))),
                link,
            ], location: "King's Lynn", audioTitle: "Song", module: module),
            hero: [photo], variant: .photo, text: true)
        XCTAssertEqual(plan.heroAttachmentIDs, ["photo"])
        XCTAssertEqual(attachmentIDs(plan.sheetBlocks), ["song", "pdf", "doc"])
        XCTAssertTrue(hasLink(plan))
        XCTAssertTrue(plan.slots.contains(.module(module)))
        XCTAssertEqual(plan.location, "King's Lynn")
        // The audio title is named by its player, not chipped twice.
        XCTAssertEqual(plan.sheetBlocks.first?.attachment?.metadata.title, "Song")
        XCTAssertNil(plan.sheetPost.context.audioTitle)
    }

    func testHeroOverflowAndGalleryRemainderStayInTheSheet() {
        let photos = (1...10).map { attachment("photo-\($0)", .image) }
        let video = attachment("video", .video)
        let overflow = resolve(
            post(photos.map { .image(.init(attachment: $0)) }
                + [.video(.init(attachment: video)), .pdf(.init(attachment: attachment("pdf", .pdf)))]),
            hero: photos, variant: .gallery, text: true)
        XCTAssertEqual(overflow.heroAttachmentIDs, photos.map(\.id))
        XCTAssertEqual(attachmentIDs(overflow.sheetBlocks), ["video", "pdf"])

        let gallery = (1...3).map { attachment("still-\($0)", .image) }
        let remainder = resolve(
            post([.imageGallery(.init(attachments: gallery))]),
            hero: Array(gallery.prefix(2)), variant: .gallery)
        XCTAssertEqual(remainder.sheetBlocks, [.image(.init(attachment: gallery[2]))])

        // Detail maps an all-image post without the feed's ten-page
        // limit, and the sheet remainder is chunked to the ten the
        // canonical gallery really draws.
        let many = (1...25).map { attachment("many-\($0)", .image) }
        let long = resolve(
            post([.imageGallery(.init(attachments: many))]),
            hero: Array(many.prefix(10)), variant: .gallery)
        XCTAssertEqual(long.heroAttachmentIDs, many.prefix(10).map(\.id))
        XCTAssertEqual(attachmentIDs(long.sheetBlocks), many.dropFirst(10).map(\.id))
        XCTAssertEqual(long.sheetBlocks.count, 2)

        // Claiming is by occurrence: a repeated id keeps its copy.
        let repeated = attachment("same", .image)
        let copy = resolve(
            post([.image(.init(attachment: repeated)), .image(.init(attachment: repeated))]),
            hero: [repeated], variant: .photo)
        XCTAssertEqual(attachmentIDs(copy.sheetBlocks), ["same"])
    }

    func testMediaBehindAFileIsNotLostWithoutAHero() {
        let plan = resolve(
            post([
                .pdf(.init(attachment: attachment("pdf", .pdf))),
                .image(.init(attachment: attachment("photo", .image))),
                .video(.init(attachment: attachment("video", .video))),
            ]),
            variant: .document, text: true)
        XCTAssertTrue(plan.heroAttachmentIDs.isEmpty)
        XCTAssertEqual(attachmentIDs(plan.sheetBlocks), ["pdf", "photo", "video"])
    }

    func testLoneAudioKeepsItsPlayerPlaceAndModule() {
        let song = attachment("song", .audio, title: "Song")
        let plan = resolve(
            post([.audio(.init(attachment: song))],
                 location: "King's Lynn", audioTitle: "Song", module: module),
            variant: .audio, text: true)
        XCTAssertTrue(plan.slots.contains(.featuredAudio(song)))
        XCTAssertTrue(plan.sheetBlocks.isEmpty)
        XCTAssertTrue(plan.slots.contains(.module(module)))
        XCTAssertEqual(plan.location, "King's Lynn")

        // Still processing, or carrying a link, it is a canonical
        // block instead: that renderer says what is happening and
        // keeps the destination beside it.
        let processing = attachment("song", .audio, state: .processing)
        let waiting = resolve(post([.audio(.init(attachment: processing))]), variant: .audio)
        XCTAssertFalse(waiting.slots.contains(.featuredAudio(processing)))
        XCTAssertEqual(attachmentIDs(waiting.sheetBlocks), ["song"])

        let withLink = resolve(post([.audio(.init(attachment: song)), link]), variant: .audio)
        XCTAssertEqual(attachmentIDs(withLink.sheetBlocks), ["song"])
        XCTAssertTrue(hasLink(withLink))
    }

    func testPictureWithAnArticleKeepsCaptionArticleAndFiles() {
        let photo = attachment("photo", .image)
        let plan = resolve(
            post([.image(.init(attachment: photo)), .pdf(.init(attachment: attachment("pdf", .pdf)))]),
            hero: [photo], variant: .photo, article: true, text: true)
        XCTAssertEqual(plan.slots.map(\.id), ["text", "extras", "translation", "article", "blocks"])
        XCTAssertEqual(attachmentIDs(plan.sheetBlocks), ["pdf"])
    }

    func testExpandBelongsToTheReadyVideoPageOnShow() {
        // A gallery containing a video is still a gallery; the door
        // follows the current page, and never opens an empty player.
        XCTAssertTrue(PostDetailLayoutPolicy.showsVideoExpand(current: attachment("video", .video)))
        XCTAssertFalse(PostDetailLayoutPolicy.showsVideoExpand(current: attachment("photo", .image)))
        XCTAssertFalse(PostDetailLayoutPolicy.showsVideoExpand(
            current: attachment("video", .video, state: .processing)))
        XCTAssertFalse(PostDetailLayoutPolicy.showsVideoExpand(
            current: attachment("video", .video, hasURL: false)))
        XCTAssertFalse(PostDetailLayoutPolicy.showsVideoExpand(current: nil))
    }

    func testShortLandscapeIsNotLappedAndDotsKeepRealTargets() {
        XCTAssertEqual(PostDetailLayoutPolicy.sheetOverlap(
            variant: .photo, isMissingMedia: false, aspectRatio: 16.0 / 9), 0)
        XCTAssertEqual(PostDetailLayoutPolicy.sheetOverlap(
            variant: .photo, isMissingMedia: false, aspectRatio: 0.75), 28)
        XCTAssertEqual(PostDetailLayoutPolicy.sheetOverlap(
            variant: .gallery, isMissingMedia: false, aspectRatio: 1), 28)
        XCTAssertEqual(PostDetailLayoutPolicy.pageDotTargetWidth(count: 2), 44)
        XCTAssertEqual(PostDetailLayoutPolicy.pageDotTargetWidth(count: 8), 44)
        XCTAssertEqual(PostDetailLayoutPolicy.pageDotTargetWidth(count: 10), 36)
    }

    func testArticleTranslationSlotSurvivesTheArticleOwningTheWriting() {
        // PR 758 re-review: showsText is false for an article, and
        // the translation slot used to follow it, so Translate
        // flipped state no view rendered. The card still owns the
        // visible writing; the post text beside it keeps its slot.
        let article = resolve(post([]), variant: .article, article: true, text: true)
        XCTAssertEqual(article.slots.map(\.id), ["article", "extras", "translation"])
        XCTAssertFalse(article.slots.contains(.text))

        // With everything an article can carry, translation is
        // still exactly one slot and nothing else moved.
        let loaded = resolve(
            post([.pdf(.init(attachment: attachment("pdf", .pdf))), link],
                 location: "King's Lynn", module: module),
            variant: .article, article: true, text: true)
        XCTAssertEqual(loaded.slots.filter { $0 == .translation }.count, 1)
        XCTAssertEqual(attachmentIDs(loaded.sheetBlocks), ["pdf"])
        XCTAssertTrue(hasLink(loaded))
        XCTAssertTrue(loaded.slots.contains(.module(module)))

        // An article published the normal way carries no post text:
        // no slot, and the menu policy below offers no row either.
        let bare = resolve(post([]), variant: .article, article: true)
        XCTAssertEqual(bare.slots.map(\.id), ["article", "extras"])
    }

    func testEveryVariantWithWritingHasOneTranslationSlotAndNoneWithout() {
        // The menu hook exists whenever the post text is
        // translatable, in every variant, so every variant with
        // writing must have the block that hook reveals, and a
        // text-less post must have neither.
        let photo = attachment("photo", .image)
        let other = attachment("other", .image)
        let video = attachment("video", .video)
        let song = attachment("song", .audio)
        let file = attachment("file", .pdf)
        let shapes: [(ModulaPost, [ModulaAttachment], PostDetailVariant, Bool)] = [
            (post([.image(.init(attachment: photo))]), [photo], .photo, false),
            (post([.imageGallery(.init(attachments: [photo, other]))]), [photo, other], .gallery, false),
            (post([.video(.init(attachment: video))]), [video], .video, false),
            (post([]), [], .article, true),
            (post([]), [], .poll, false),
            (post([]), [], .quote, false),
            (post([.audio(.init(attachment: song))]), [], .audio, false),
            (post([.pdf(.init(attachment: file))]), [], .document, false),
            (post([link]), [], .link, false),
            (post([], module: module), [], .module, false),
            (post([]), [], .text, false),
        ]
        XCTAssertEqual(shapes.count, 11)
        for (shape, hero, variant, article) in shapes {
            let written = resolve(shape, hero: hero, variant: variant, article: article, text: true)
            XCTAssertEqual(written.slots.filter { $0 == .translation }.count, 1, "\(variant) with writing")
            XCTAssertEqual(Set(written.slots.map(\.id)).count, written.slots.count, "\(variant) slot identity")
            let bare = resolve(shape, hero: hero, variant: variant, article: article)
            XCTAssertFalse(bare.slots.contains(.translation), "\(variant) without writing")
        }
    }

    func testTranslateDoorIsJudgedOnTheStringTheBlockRenders() {
        // No writing, no door, whatever the settings or locale.
        XCTAssertNil(PostMenuTranslationPolicy.plainText(nil))
        XCTAssertNil(PostMenuTranslationPolicy.plainText(""))
        XCTAssertFalse(PostMenuTranslationPolicy.isOffered(text: nil, alreadyShowing: false))
        XCTAssertFalse(PostMenuTranslationPolicy.isOffered(text: "", alreadyShowing: false))

        // Length that is all markup is not writing: the raw string
        // clears the translation floor, the rendered one does not,
        // and judging the raw string was a second dead row.
        let markup = "[x](https://example.com/a/very/long/path/that/is/not/writing)"
        XCTAssertEqual(PostMenuTranslationPolicy.plainText(markup), "x")
        XCTAssertFalse(PostMenuTranslationPolicy.isOffered(text: markup, alreadyShowing: false))

        // Hidden content is redacted before either judging or
        // rendering, so translation can never carry a spoiler.
        let spoiler = PostMenuTranslationPolicy.plainText("The ending is ||the lighthouse keeper did it|| honestly")
        XCTAssertEqual(spoiler, "The ending is Spoiler hidden honestly")

        // Already on screen: the row goes away instead of stacking
        // a second control. A positive offer is not pinned here,
        // because it honestly depends on the device locale and the
        // Translate setting; PostTranslationPolicy's own tests pin
        // that decision with both injected.
        XCTAssertFalse(PostMenuTranslationPolicy.isOffered(
            text: "Bonjour tout le monde, ceci est un long message en francais",
            alreadyShowing: true))
    }
}

// MARK: - Find 607: select one word, copy the whole body

final class Find607608SelectableBodyTests: XCTestCase {
    /// The gesture conflict, in code: a card and a bubble each keep
    /// the long press they already had, and selection owns a long
    /// press only inside the explicit mode. No surface has two.
    func testOneLongPressOwnerPerSurface() {
        XCTAssertEqual(ModulaSelectableBody.longPressOwner(for: .postCard), .postContextMenu)
        XCTAssertEqual(ModulaSelectableBody.longPressOwner(for: .messageBubble), .messageMenu)
        XCTAssertEqual(ModulaSelectableBody.longPressOwner(for: .explicitSelection), .textSelection)
        XCTAssertFalse(ModulaSelectableBody.allowsInlineSelection(.postCard))
        XCTAssertFalse(ModulaSelectableBody.allowsInlineSelection(.messageBubble))
        XCTAssertTrue(ModulaSelectableBody.allowsInlineSelection(.explicitSelection))
    }

    func testPostBodyIsTheWordsAlone() {
        XCTAssertEqual(
            ModulaSelectableBody.post("  **Harbour** lights, ||the keeper did it|| honestly  "),
            "Harbour lights, Spoiler hidden honestly")
        // A markdown link contributes its visible words; its address
        // has its own doors and is not smuggled into the body.
        XCTAssertEqual(
            ModulaSelectableBody.post("Read [the timetable](https://example.com/t) first"),
            "Read the timetable first")
        XCTAssertNil(ModulaSelectableBody.post(nil))
        XCTAssertNil(ModulaSelectableBody.post("   \n  "))
        // One region, internal shape kept: paragraphs are not flattened.
        XCTAssertEqual(ModulaSelectableBody.post("one\n\ntwo"), "one\n\ntwo")
    }

    func testMessageBodyLeavesTheQuoteBehind() {
        XCTAssertEqual(
            ModulaSelectableBody.message("> your old words\n> and more of them\nmy answer"),
            "my answer")
        XCTAssertEqual(ModulaSelectableBody.message("just this"), "just this")
        XCTAssertEqual(ModulaSelectableBody.message("> only a quote"), "")
    }

    /// The sheet's refusals name the audience, never a link or a QR
    /// code, and an unchecked post is never treated as public.
    func testSelectionRefusals() {
        XCTAssertTrue(PostTextSelectionSheet.refusal(
            access: .restricted("x"), visibility: .followers).contains("followers only"))
        XCTAssertTrue(PostTextSelectionSheet.refusal(
            access: .restricted("x"), visibility: .private).contains("private"))
        XCTAssertTrue(PostTextSelectionSheet.refusal(
            access: .unavailable("x"), visibility: nil).contains("could not check"))
        XCTAssertTrue(PostTextSelectionSheet.refusal(
            access: .unavailable("x"), visibility: .unknown).contains("could not check"))
        XCTAssertEqual(PostTextSelectionSheet.refusal(access: .link, visibility: .public),
                       "This post has no text to select.")
    }
}
