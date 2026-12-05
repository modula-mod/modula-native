import Foundation
import XCTest
@testable import Modula

// P4 — Broadcast channels. Decoding and validation rules only; no network.
// Payload shapes follow the assumed /v1/channels contract in
// ChannelModels.swift (the server routes are built in parallel — these tests
// pin the client's tolerant decoding, not a live endpoint).
final class ChannelsTests: XCTestCase {
    private func suite() -> UserDefaults {
        let name = "channels.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func channelValue() -> JSONValue {
        .object([
            "id": .string("chan-1"),
            "title": .string("Announcements"),
            "description": .string("News from the studio."),
            "owner": .object([
                "id": .string("owner-1"),
                "handle": .string("studio"),
                "displayName": .string("Modula Studio"),
                "avatarUrl": .string("https://example.invalid/avatar.png"),
            ]),
            "followerCount": .number(42),
            "isFollowing": .bool(true),
            "isOwner": .bool(false),
            "canPost": .bool(false),
            "createdAt": .string("2026-12-04T10:00:00Z"),
        ])
    }

    private func pollValue() -> JSONValue {
        .object([
            "id": .string("poll-1"),
            "question": .string("Which one?"),
            "options": .array([
                .object(["id": .string("a"), "text": .string("First"), "votes": .number(3)]),
                .object(["id": .string("b"), "text": .string("Second"), "votes": .number(1)]),
            ]),
            "closesAt": .string("2030-06-01T12:00:00Z"),
        ])
    }

    // MARK: - Flags

    func testShellFlagIsOnByDefaultInDebugAndAlwaysOffInRelease() {
        let defaults = suite()
        XCTAssertTrue(ChannelFeatureFlags.isEnabled(defaults: defaults, release: false))
        defaults.set(false, forKey: ChannelFeatureFlags.storageKey)
        XCTAssertFalse(ChannelFeatureFlags.isEnabled(defaults: defaults, release: false))
        defaults.set(true, forKey: ChannelFeatureFlags.storageKey)
        XCTAssertTrue(ChannelFeatureFlags.isEnabled(defaults: defaults, release: false))
        XCTAssertFalse(ChannelFeatureFlags.isEnabled(defaults: defaults, release: true))
    }

    func testAPIFlagIsOffByDefaultAndAlwaysOffInRelease() {
        let defaults = suite()
        XCTAssertFalse(ChannelAPIFeatureFlags.isEnabled(defaults: defaults, release: false))
        XCTAssertFalse(ChannelAPIFeatureFlags.isEnabled(defaults: defaults, release: true))
        defaults.set(true, forKey: ChannelAPIFeatureFlags.storageKey)
        XCTAssertTrue(ChannelAPIFeatureFlags.isEnabled(defaults: defaults, release: false))
        XCTAssertFalse(ChannelAPIFeatureFlags.isEnabled(defaults: defaults, release: true))
    }

    func testRegistryListsChannelsFlagsOffAndHiddenFromProduction() {
        XCTAssertFalse(FeatureFlagRegistry.isEnabled("channels.api"))
        XCTAssertFalse(FeatureFlagRegistry.isEnabled("channels.shell"))
        let api = FeatureFlagRegistry.all.first { $0.id == "channels.api" }
        let shell = FeatureFlagRegistry.all.first { $0.id == "channels.shell" }
        XCTAssertEqual(api?.enabled, false)
        XCTAssertEqual(api?.exposedToProduction, false)
        XCTAssertEqual(shell?.enabled, false)
        XCTAssertEqual(shell?.exposedToProduction, false)
    }

    // MARK: - Channel decoding

    func testDecodesChannelWithOwnerAndCounts() {
        let channel = BroadcastChannel(json: channelValue())
        XCTAssertNotNil(channel)
        XCTAssertEqual(channel?.id, "chan-1")
        XCTAssertEqual(channel?.title, "Announcements")
        XCTAssertEqual(channel?.description, "News from the studio.")
        XCTAssertEqual(channel?.owner?.handle, "studio")
        XCTAssertEqual(channel?.owner?.displayName, "Modula Studio")
        XCTAssertEqual(channel?.followerCount, 42)
        XCTAssertEqual(channel?.isFollowing, true)
        XCTAssertEqual(channel?.isOwner, false)
        XCTAssertEqual(channel?.canPost, false)
        XCTAssertNotNil(channel?.createdAt)
    }

    func testDecodesMinimalChannelWithDefaults() {
        let channel = BroadcastChannel(json: .object(["id": .string("c2"), "title": .string("  Bare  ")]))
        XCTAssertEqual(channel?.title, "Bare")
        XCTAssertNil(channel?.description)
        XCTAssertNil(channel?.owner)
        XCTAssertEqual(channel?.followerCount, 0)
        XCTAssertFalse(channel?.isFollowing ?? true)
        XCTAssertFalse(channel?.canPost ?? true)
    }

    func testChannelWithoutIdOrTitleIsSkipped() {
        XCTAssertNil(BroadcastChannel(json: .object(["title": .string("No id")])))
        XCTAssertNil(BroadcastChannel(json: .object(["id": .string("c3")])))
        XCTAssertNil(BroadcastChannel(json: .object(["id": .string("c3"), "title": .string("   ")])))
    }

    func testChannelReadsAlternateKeySpellings() {
        let channel = BroadcastChannel(json: .object([
            "channelId": .string("c4"),
            "name": .string("Alt keys"),
            "followers": .number(7),
            "following": .bool(true),
            "is_owner": .bool(true),
        ]))
        XCTAssertEqual(channel?.id, "c4")
        XCTAssertEqual(channel?.title, "Alt keys")
        XCTAssertEqual(channel?.followerCount, 7)
        XCTAssertTrue(channel?.isFollowing ?? false)
        XCTAssertTrue(channel?.isOwner ?? false)
    }

    // MARK: - Post decoding and kinds

    func testDecodesTextPost() {
        let post = ChannelPost(json: .object([
            "id": .string("p1"),
            "channelId": .string("chan-1"),
            "text": .string("Hello channels."),
            "createdAt": .string("2026-12-04T11:00:00Z"),
        ]))
        XCTAssertEqual(post?.kind, .text)
        XCTAssertEqual(post?.text, "Hello channels.")
        XCTAssertTrue(post?.media.isEmpty ?? false)
        XCTAssertNil(post?.poll)
    }

    func testPostKindComesFromMediaWhenKindIsAbsent() {
        let photo = ChannelPost(json: .object([
            "id": .string("p2"),
            "media": .array([.object(["id": .string("m1"), "url": .string("https://example.invalid/p.jpg"), "kind": .string("image")])]),
        ]))
        XCTAssertEqual(photo?.kind, .photo)
        let audio = ChannelPost(json: .object([
            "id": .string("p3"),
            "kind": .string("voice_note"),
            "media": .array([.object(["id": .string("m2"), "url": .string("https://example.invalid/v.m4a"), "kind": .string("audio"), "duration": .number(12.5)])]),
        ]))
        XCTAssertEqual(audio?.kind, .voiceNote)
        XCTAssertEqual(audio?.media.first?.duration, 12.5)
        let video = ChannelPost(json: .object([
            "id": .string("p4"),
            "kind": .string("video"),
            "media": .array([.object(["id": .string("m3"), "url": .string("https://example.invalid/v.mp4"), "kind": .string("video")])]),
        ]))
        XCTAssertEqual(video?.kind, .video)
    }

    func testPostWithPollDecodesAsPollKind() {
        let post = ChannelPost(json: .object([
            "id": .string("p5"),
            "text": .string("Which one?"),
            "poll": pollValue(),
        ]))
        XCTAssertEqual(post?.kind, .poll)
        XCTAssertEqual(post?.poll?.options.count, 2)
        XCTAssertEqual(post?.poll?.totalVotes, 4)
        XCTAssertFalse(post?.poll?.isClosed() ?? true)
    }

    func testPostWithoutIdIsSkipped() {
        XCTAssertNil(ChannelPost(json: .object(["text": .string("No id")])))
    }

    // MARK: - Reactions

    func testReactionCountsFromArrayKeepsUnknownTypes() {
        let counts = ChannelPost.reactionCounts(
            from: .array([
                .object(["type": .string("heart"), "count": .number(5), "viewerReacted": .bool(true)]),
                .object(["type": .string("custom"), "count": .number(2)]),
            ]),
            viewerReaction: "heart"
        )
        XCTAssertEqual(counts.first { $0.type == "heart" }?.count, 5)
        XCTAssertEqual(counts.first { $0.type == "heart" }?.viewerReacted, true)
        XCTAssertEqual(counts.first { $0.type == "custom" }?.count, 2)
    }

    func testReactionCountsFromObjectReadsKnownTypes() {
        let counts = ChannelPost.reactionCounts(
            from: .object(["heart": .number(5), "fire": .number(2)]),
            viewerReaction: nil
        )
        XCTAssertEqual(counts.first { $0.type == "heart" }?.count, 5)
        XCTAssertEqual(counts.first { $0.type == "fire" }?.count, 2)
    }

    func testApplyReactionTogglesOnAndOff() {
        var post = ChannelPost(
            id: "p6", channelID: "chan-1",
            reactions: [ChannelReactionCount(type: "heart", count: 2, viewerReacted: false)]
        )
        post.applyReaction("heart")
        XCTAssertEqual(post.viewerReaction, "heart")
        XCTAssertEqual(post.reactionCount(for: "heart"), 3)
        XCTAssertEqual(post.totalReactions, 3)
        post.applyReaction(nil)
        XCTAssertNil(post.viewerReaction)
        XCTAssertEqual(post.reactionCount(for: "heart"), 2)
    }

    // MARK: - Poll draft validation (P6 rules)

    func testPollDraftValid() {
        let draft = ChannelPollDraft(
            question: "Which one?",
            options: ["First", "Second"],
            closesAt: Date().addingTimeInterval(24 * 60 * 60)
        )
        XCTAssertTrue(draft.isValid)
    }

    func testPollDraftRejectsBadOptionCounts() {
        XCTAssertFalse(ChannelPollDraft(question: "Q?", options: ["Only"], closesAt: Date().addingTimeInterval(3600)).isValid)
        XCTAssertFalse(ChannelPollDraft(question: "Q?", options: ["A", "B", "C", "D", "E"], closesAt: Date().addingTimeInterval(3600)).isValid)
    }

    func testPollDraftRejectsLongOptionsAndDuplicates() {
        let long = String(repeating: "x", count: 26)
        XCTAssertFalse(ChannelPollDraft(question: "Q?", options: ["First", long], closesAt: Date().addingTimeInterval(3600)).isValid)
        XCTAssertFalse(ChannelPollDraft(question: "Q?", options: ["Same", "same"], closesAt: Date().addingTimeInterval(3600)).isValid)
    }

    func testPollDraftRejectsBadQuestionAndWindow() {
        XCTAssertFalse(ChannelPollDraft(question: "", options: ["A", "B"], closesAt: Date().addingTimeInterval(3600)).isValid)
        XCTAssertFalse(ChannelPollDraft(question: String(repeating: "x", count: 201), options: ["A", "B"], closesAt: Date().addingTimeInterval(3600)).isValid)
        XCTAssertFalse(ChannelPollDraft(question: "Q?", options: ["A", "B"], closesAt: Date().addingTimeInterval(60)).isValid)
        XCTAssertFalse(ChannelPollDraft(question: "Q?", options: ["A", "B"], closesAt: Date().addingTimeInterval(8 * 24 * 60 * 60)).isValid)
    }

    // MARK: - Routes

    func testChannelRoutesHaveDistinctIds() {
        XCTAssertNotEqual(ChannelRoute.list.id, ChannelRoute.create.id)
        XCTAssertNotEqual(ChannelRoute.list.id, ChannelRoute.channel("abc").id)
        XCTAssertNotEqual(ChannelRoute.channel("abc").id, ChannelRoute.channel("def").id)
    }
}
