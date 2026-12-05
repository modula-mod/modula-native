import XCTest
@testable import Modula

// P11 Starter Packs: decoder, limits, share link/QR, and the
// starter-packs deep-link route. Payloads use the §12 contract shapes
// (see StarterPackModels) in both camelCase and snake_case spellings.
final class StarterPackTests: XCTestCase {
    private func person(id: String = "u1", handle: String = "andrei") -> DiscoverPerson {
        DiscoverPerson(
            id: id, handle: handle, displayName: "Andrei", kind: nil, bio: nil,
            avatarURL: nil, followerCount: 10, followingCount: 5, postCount: 3,
            isFollowing: false, followsViewer: false, isVerified: true, joinedAt: nil
        )
    }

    private func packValue() -> JSONValue {
        .object([
            "id": .string("sp_123"),
            "title": .string("Modula starters"),
            "description": .string("The accounts every new user should follow."),
            "authorHandle": .string("andrei"),
            "authorDisplayName": .string("Andrei"),
            "followCount": .number(42),
            "members": .array([
                .object([
                    "id": .string("u1"), "handle": .string("andrei"),
                    "displayName": .string("Andrei"), "isFollowing": .bool(false),
                    "isVerified": .bool(true), "followerCount": .number(10),
                ]),
                .object([
                    "id": .string("u2"), "handle": .string("moliboo"),
                    "displayName": .string("Moliboo"), "isFollowing": .bool(true),
                ]),
            ]),
            "feeds": .array([
                .object(["id": .string("my-feed"), "title": .string("My Feed"), "description": .string("A custom feed.")]),
            ]),
        ])
    }

    func testDecodesPackWithExpandedMembersAndFeeds() {
        guard let pack = StarterPackPayloadDecoder.pack(from: packValue()) else {
            return XCTFail("pack did not decode")
        }
        XCTAssertEqual(pack.id, "sp_123")
        XCTAssertEqual(pack.title, "Modula starters")
        XCTAssertEqual(pack.authorHandle, "andrei")
        XCTAssertEqual(pack.memberCount, 2)
        XCTAssertEqual(pack.feedCount, 1)
        XCTAssertEqual(pack.members[0].handle, "andrei")
        XCTAssertTrue(pack.members[0].isVerified)
        XCTAssertTrue(pack.members[1].isFollowing)
        XCTAssertEqual(pack.feeds[0].title, "My Feed")
        XCTAssertEqual(pack.followCount, 42)
        XCTAssertEqual(pack.summary, "2 accounts · 1 feed")
    }

    func testDecodesPackFromHandlesAndFeedIDsOnly() {
        let value: JSONValue = .object([
            "id": .string("sp_9"),
            "title": .string("Handles only"),
            "member_handles": .array([.string("andrei"), .string("moliboo")]),
            "feed_ids": .array([.string("feed-a"), .string("feed-b")]),
        ])
        guard let pack = StarterPackPayloadDecoder.pack(from: value) else {
            return XCTFail("pack did not decode")
        }
        XCTAssertEqual(pack.memberCount, 2)
        XCTAssertEqual(pack.members[0].displayName, "andrei")
        XCTAssertEqual(pack.feedCount, 2)
        XCTAssertEqual(pack.feeds[1].title, "feed-b")
        XCTAssertEqual(pack.summary, "2 accounts · 2 feeds")
    }

    func testPackRequiresIDAndTitle() {
        XCTAssertNil(StarterPackPayloadDecoder.pack(from: .object(["title": .string("No id")])))
        XCTAssertNil(StarterPackPayloadDecoder.pack(from: .object(["id": .string("sp_1")])))
        XCTAssertNil(StarterPackPayloadDecoder.pack(from: .object(["id": .string("sp_1"), "title": .string("")])))
    }

    func testDecodesPackList() {
        let value: JSONValue = .object(["items": .array([packValue()])])
        let packs = StarterPackPayloadDecoder.packs(from: value)
        XCTAssertEqual(packs.count, 1)
        XCTAssertEqual(packs[0].id, "sp_123")
    }

    func testFollowResultDefaultsToWholePack() {
        // The server may omit the followed lists; the pack is then assumed
        // followed in full (contract note in StarterPackModels).
        guard let pack = StarterPackPayloadDecoder.pack(from: packValue()) else {
            return XCTFail("pack did not decode")
        }
        let result = StarterPackPayloadDecoder.followResult(from: .object([:]), pack: pack)
        XCTAssertEqual(result.followedHandles, ["andrei", "moliboo"])
        XCTAssertEqual(result.followedFeedIDs, ["my-feed"])
        XCTAssertEqual(result.confirmation, "Following 2 accounts and 1 feed")
    }

    func testFollowResultUsesServerLists() {
        guard let pack = StarterPackPayloadDecoder.pack(from: packValue()) else {
            return XCTFail("pack did not decode")
        }
        let value: JSONValue = .object([
            "followedHandles": .array([.string("andrei")]),
            "alreadyFollowingHandles": .array([.string("moliboo")]),
            "followedFeedIds": .array([.string("my-feed")]),
        ])
        let result = StarterPackPayloadDecoder.followResult(from: value, pack: pack)
        XCTAssertEqual(result.followedHandles, ["andrei"])
        XCTAssertEqual(result.alreadyFollowingHandles, ["moliboo"])
        XCTAssertEqual(result.confirmation, "Following 1 account and 1 feed")
    }

    func testFollowResultConfirmationWhenNothingNew() {
        let result = StarterPackFollowResult(
            followedHandles: [], followedFeedIDs: [],
            alreadyFollowingHandles: ["andrei"], alreadyFollowingFeedIDs: []
        )
        XCTAssertEqual(result.confirmation, "You already follow everything in this pack.")
    }

    func testDraftValidationEnforcesLimits() {
        var draft = StarterPackDraft()
        XCTAssertNotNil(draft.validationError) // no title, no members
        draft.title = "Okay"
        XCTAssertNotNil(draft.validationError) // still no members
        draft.members = [person()]
        XCTAssertNil(draft.validationError)
        draft.title = String(repeating: "x", count: StarterPackLimits.maxTitleLength + 1)
        XCTAssertNotNil(draft.validationError)
        draft.title = "Okay"
        draft.members = (0..<StarterPackLimits.maxMembers + 1).map { person(id: "u\($0)", handle: "h\($0)") }
        XCTAssertNotNil(draft.validationError)
        draft.members = [person()]
        draft.feeds = (0..<StarterPackLimits.maxFeeds + 1).map {
            StarterPackFeed(id: "f\($0)", title: "Feed \($0)")
        }
        XCTAssertNotNil(draft.validationError)
        draft.feeds = [StarterPackFeed(id: "f0", title: "Feed 0")]
        XCTAssertNil(draft.validationError)
        XCTAssertEqual(draft.memberHandles, ["andrei"])
        XCTAssertEqual(draft.feedIDs, ["f0"])
    }

    func testShareURL() {
        guard let pack = StarterPackPayloadDecoder.pack(from: packValue()) else {
            return XCTFail("pack did not decode")
        }
        XCTAssertEqual(pack.shareURL?.absoluteString, "https://modula.digital/starter-packs/sp_123")
    }

    func testQRCodeRendersForShareURL() {
        guard let pack = StarterPackPayloadDecoder.pack(from: packValue()),
              let url = pack.shareURL,
              let image = StarterPackQRCode.image(for: url)
        else {
            return XCTFail("QR code did not render")
        }
        XCTAssertGreaterThan(image.size.width, 0)
        XCTAssertGreaterThan(image.size.height, 0)
    }

    func testPackSummarySingular() {
        let pack = StarterPack(
            id: "sp_1", title: "One", description: "", authorHandle: "andrei",
            authorDisplayName: nil, authorAvatarURL: nil, members: [person()],
            feeds: [StarterPackFeed(id: "f1", title: "Feed")], followCount: 0,
            createdAt: nil, updatedAt: nil
        )
        XCTAssertEqual(pack.summary, "1 account · 1 feed")
    }

    func testDraftMemberHandlesFallBackToID() {
        var draft = StarterPackDraft()
        draft.title = "Pack"
        draft.members = [person(id: "u9", handle: "")]
        XCTAssertEqual(draft.memberHandles, ["u9"])
        XCTAssertNil(draft.validationError)
    }

    func testFeedInitFromModulaFeed() {
        let feed = ModulaFeed(
            id: "custom-1", title: "Custom", description: "Desc", icon: nil,
            kind: .topic, author: "andrei", likeCount: 0, liked: false,
            installCount: nil, pinned: false, installed: true
        )
        let packed = StarterPackFeed(feed: feed)
        XCTAssertEqual(packed.id, "custom-1")
        XCTAssertEqual(packed.title, "Custom")
        XCTAssertEqual(packed.description, "Desc")
    }

    func testDecodesSnakeCasePack() {
        let value: JSONValue = .object([
            "id": .string("sp_snake"),
            "title": .string("Snake"),
            "author_handle": .string("andrei"),
            "author_display_name": .string("Andrei"),
            "follow_count": .number(7),
            "member_handles": .array([.string("andrei")]),
            "feed_ids": .array([.string("feed-a")]),
            "created_at": .string("2026-12-04T10:00:00Z"),
        ])
        guard let pack = StarterPackPayloadDecoder.pack(from: value) else {
            return XCTFail("pack did not decode")
        }
        XCTAssertEqual(pack.authorHandle, "andrei")
        XCTAssertEqual(pack.authorDisplayName, "Andrei")
        XCTAssertEqual(pack.followCount, 7)
        XCTAssertEqual(pack.memberCount, 1)
        XCTAssertEqual(pack.feedCount, 1)
        XCTAssertNotNil(pack.createdAt)
    }

    func testShareURLEscapesPackID() {
        let pack = StarterPack(
            id: "sp with space", title: "T", description: "", authorHandle: "",
            authorDisplayName: nil, authorAvatarURL: nil, members: [],
            feeds: [], followCount: 0, createdAt: nil, updatedAt: nil
        )
        XCTAssertEqual(pack.shareURL?.absoluteString, "https://modula.digital/starter-packs/sp%20with%20space")
    }

    func testStarterPackRouteRoundTrip() {
        let detail = AppRoute.starterPack(.detail("sp_123"))
        XCTAssertEqual(RouteRegistry.canonicalPath(for: detail), "/starter-packs/sp_123")
        XCTAssertEqual(RouteParser.parse("/starter-packs/sp_123"), detail)
        XCTAssertEqual(RouteRegistry.canonicalPath(for: .starterPack(.list)), "/starter-packs")
        XCTAssertEqual(RouteParser.parse("/starter-packs"), AppRoute.starterPack(.list))
        XCTAssertEqual(RouteRegistry.canonicalPath(for: .starterPack(.create)), "/starter-packs/create")
        XCTAssertEqual(RouteParser.parse("/starter-packs/create"), AppRoute.starterPack(.create))
        XCTAssertNil(RouteParser.parse("/starter-packs/sp_123/extra"))
    }
}
