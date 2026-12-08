import XCTest
@testable import Modula

// P11 Starter Packs: decoder, limits, share link/QR, and the
// starter-packs deep-link route. Payloads use the server #361 shapes
// (see StarterPackModels) in both camelCase and snake_case spellings.
final class StarterPackTests: XCTestCase {
    private func person(id: String = "profile-u1", handle: String = "andrei") -> DiscoverPerson {
        DiscoverPerson(
            id: id, handle: handle, displayName: "Andrei", kind: nil, bio: nil,
            avatarURL: nil, followerCount: 10, followingCount: 5, postCount: 3,
            isFollowing: false, followsViewer: false, isVerified: true, joinedAt: nil
        )
    }

    private func profileValue(id: String, handle: String, displayName: String, isFollowing: Bool = false) -> JSONValue {
        .object([
            "id": .string(id), "handle": .string(handle),
            "displayName": .string(displayName), "isFollowing": .bool(isFollowing),
            "isVerified": .bool(true), "followerCount": .number(10),
        ])
    }

    /// The server #361 detail shape: member wrappers with a nested
    /// profile, ownerHandle, and followerCount.
    private func packValue() -> JSONValue {
        .object([
            "id": .string("sp_123"),
            "title": .string("Modula starters"),
            "description": .string("The accounts every new user should follow."),
            "ownerHandle": .string("andrei"),
            "ownerDisplayName": .string("Andrei"),
            "followerCount": .number(42),
            "members": .array([
                .object([
                    "actorId": .string("actor-u1"),
                    "profile": profileValue(id: "profile-u1", handle: "andrei", displayName: "Andrei"),
                    "available": .bool(true), "followed": .bool(false), "pending": .bool(false),
                ]),
                .object([
                    "actorId": .string("actor-u2"),
                    "profile": profileValue(id: "profile-u2", handle: "moliboo", displayName: "Moliboo", isFollowing: true),
                    "available": .bool(true), "followed": .bool(true), "pending": .bool(false),
                ]),
                .object([
                    "actorId": .string("actor-u3"),
                    "profile": profileValue(id: "profile-u3", handle: "pendingpal", displayName: "Pending Pal"),
                    "available": .bool(true), "followed": .bool(false), "pending": .bool(true),
                ]),
                .object([
                    "actorId": .string("actor-gone"),
                    "profile": .null,
                    "available": .bool(false), "followed": .bool(false), "pending": .bool(false),
                ]),
            ]),
            "feeds": .array([
                .object(["id": .string("my-feed"), "title": .string("My Feed"), "description": .string("A custom feed.")]),
            ]),
        ])
    }

    func testDecodesPackWithMemberWrappers() {
        guard let pack = StarterPackPayloadDecoder.pack(from: packValue()) else {
            return XCTFail("pack did not decode")
        }
        XCTAssertEqual(pack.id, "sp_123")
        XCTAssertEqual(pack.title, "Modula starters")
        XCTAssertEqual(pack.authorHandle, "andrei")
        // All four wrappers render: three profiles plus one unavailable row.
        XCTAssertEqual(pack.memberCount, 4)
        XCTAssertEqual(pack.feedCount, 1)
        XCTAssertEqual(pack.members[0].handle, "andrei")
        XCTAssertTrue(pack.members[0].isVerified)
        XCTAssertFalse(pack.members[0].isFollowing)
        XCTAssertTrue(pack.members[1].isFollowing)
        XCTAssertEqual(pack.members[2].handle, "pendingpal")
        XCTAssertEqual(pack.members[3].displayName, "Unavailable account")
        XCTAssertTrue(pack.members[3].handle.isEmpty)
        XCTAssertEqual(pack.feeds[0].title, "My Feed")
        XCTAssertEqual(pack.followCount, 42)
        XCTAssertEqual(pack.summary, "4 accounts · 1 feed")
        // The pending member's keys are recorded for the store.
        XCTAssertTrue(pack.pendingMemberKeys.contains("actor-u3"))
        XCTAssertTrue(pack.pendingMemberKeys.contains("pendingpal"))
    }

    func testDecodesPackWithBareProfileMembers() {
        // Pre-wrapper payloads (bare profile objects) still decode.
        let value: JSONValue = .object([
            "id": .string("sp_bare"),
            "title": .string("Bare"),
            "authorHandle": .string("andrei"),
            "members": .array([
                profileValue(id: "profile-u1", handle: "andrei", displayName: "Andrei"),
            ]),
            "feeds": .array([]),
        ])
        guard let pack = StarterPackPayloadDecoder.pack(from: value) else {
            return XCTFail("pack did not decode")
        }
        XCTAssertEqual(pack.memberCount, 1)
        XCTAssertEqual(pack.members[0].handle, "andrei")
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

    func testFollowResultParsesServerStatusArrays() {
        guard let pack = StarterPackPayloadDecoder.pack(from: packValue()) else {
            return XCTFail("pack did not decode")
        }
        // The server #361 follow shape: per-member/per-feed status arrays.
        let value: JSONValue = .object([
            "packId": .string("sp_123"),
            "followed": .bool(true),
            "followerCount": .number(43),
            "members": .array([
                .object(["actorId": .string("actor-u1"), "handle": .string("andrei"), "status": .string("followed")]),
                .object(["actorId": .string("actor-u2"), "handle": .string("moliboo"), "status": .string("already-following")]),
                .object(["actorId": .string("actor-u3"), "handle": .string("pendingpal"), "status": .string("pending")]),
                .object(["actorId": .string("actor-gone"), "handle": .null, "status": .string("skipped-not-found")]),
            ]),
            "feeds": .array([
                .object(["feedId": .string("my-feed"), "title": .string("My Feed"), "status": .string("followed")]),
            ]),
            "summary": .object([
                "followed": .number(1), "pending": .number(1), "alreadyFollowing": .number(1),
                "skipped": .number(1), "feedsFollowed": .number(1), "feedsAlreadyFollowing": .number(0),
            ]),
        ])
        let result = StarterPackPayloadDecoder.followResult(from: value, pack: pack)
        XCTAssertTrue(result.reported)
        XCTAssertEqual(result.followedHandles, ["andrei"])
        XCTAssertEqual(result.alreadyFollowingHandles, ["moliboo"])
        XCTAssertEqual(result.pendingHandles, ["pendingpal"])
        XCTAssertEqual(result.skippedHandles, ["actor-gone"])
        XCTAssertEqual(result.followedFeedIDs, ["my-feed"])
        XCTAssertEqual(result.confirmation, "Following 1 account and 1 feed · 1 follow request sent · 1 skipped")
    }

    func testFollowResultUnreportedWhenServerSendsNoArrays() {
        // No status arrays at all: nothing is claimed followed — the old
        // "assume the whole pack followed" fallback is gone.
        guard let pack = StarterPackPayloadDecoder.pack(from: packValue()) else {
            return XCTFail("pack did not decode")
        }
        let result = StarterPackPayloadDecoder.followResult(from: .object([:]), pack: pack)
        XCTAssertFalse(result.reported)
        XCTAssertTrue(result.followedHandles.isEmpty)
        XCTAssertTrue(result.followedFeedIDs.isEmpty)
        XCTAssertEqual(result.confirmation, "Follow-all finished, but the server did not say what changed. Check the pack to see what followed.")
    }

    func testFollowResultConfirmationWhenNothingNew() {
        let result = StarterPackFollowResult(
            followedHandles: [], followedFeedIDs: [],
            alreadyFollowingHandles: ["andrei"], alreadyFollowingFeedIDs: [],
            pendingHandles: [], skippedHandles: [], reported: true
        )
        XCTAssertEqual(result.confirmation, "You already follow everything in this pack.")
    }

    func testFollowResultConfirmationPendingAndSkippedOnly() {
        let result = StarterPackFollowResult(
            followedHandles: [], followedFeedIDs: [],
            alreadyFollowingHandles: [], alreadyFollowingFeedIDs: [],
            pendingHandles: ["pendingpal"], skippedHandles: ["actor-gone"], reported: true
        )
        XCTAssertEqual(result.confirmation, "1 follow request sent · 1 skipped")
    }

    func testActorIDDerivation() {
        XCTAssertEqual(StarterPackActorID.actorID(forProfileID: "profile-01a21f4a"), "actor-01a21f4a")
        XCTAssertEqual(StarterPackActorID.actorID(forProfileID: "actor-01a21f4a"), "actor-01a21f4a")
        XCTAssertNil(StarterPackActorID.actorID(forProfileID: "u1"))
        XCTAssertNil(StarterPackActorID.actorID(forProfileID: "profile-"))
        XCTAssertNil(StarterPackActorID.actorID(forProfileID: ""))
        XCTAssertEqual(StarterPackActorID.actorID(for: person()), "actor-u1")
        XCTAssertEqual(StarterPackActorID.matchKeys(for: person()), ["profile-u1", "andrei", "actor-u1"])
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
        draft.members = (0..<StarterPackLimits.maxMembers + 1).map { person(id: "profile-u\($0)", handle: "h\($0)") }
        XCTAssertNotNil(draft.validationError)
        draft.members = [person()]
        draft.feeds = (0..<StarterPackLimits.maxFeeds + 1).map {
            StarterPackFeed(id: "f\($0)", title: "Feed \($0)")
        }
        XCTAssertNotNil(draft.validationError)
        draft.feeds = [StarterPackFeed(id: "f0", title: "Feed 0")]
        XCTAssertNil(draft.validationError)
        XCTAssertEqual(draft.memberActorIDs, ["actor-u1"])
        XCTAssertEqual(draft.feedIDs, ["f0"])
    }

    func testDraftRejectsUnresolvableMembers() {
        var draft = StarterPackDraft()
        draft.title = "Pack"
        draft.members = [person(id: "u9", handle: "bareid")]
        XCTAssertEqual(draft.unresolvableMembers.count, 1)
        XCTAssertNotNil(draft.validationError)
        XCTAssertTrue(draft.memberActorIDs.isEmpty)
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
            "owner_handle": .string("andrei"),
            "author_display_name": .string("Andrei"),
            "follower_count": .number(7),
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
