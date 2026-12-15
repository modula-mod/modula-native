import Foundation
import XCTest
@testable import Modula

// Broadcast channels, real v1. Decoding pins the server DTOs verified
// 2026-12-14 (migration 143 / PR #360, live in production); store tests run
// against a fake repository — no network, no placeholder data in the app.
final class ChannelsTests: XCTestCase {
    private func suite() -> UserDefaults {
        let name = "channels.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func channelValue() -> JSONValue {
        // Server BroadcastChannelDto: followed/owned, ownerActorId +
        // ownerHandle, messageCount, version — no nested owner, no name,
        // no avatar.
        .object([
            "id": .string("chan-1"),
            "title": .string("Announcements"),
            "description": .string("News from the studio."),
            "icon": .null,
            "ownerActorId": .string("owner-1"),
            "ownerHandle": .string("studio"),
            "followerCount": .number(42),
            "messageCount": .number(3),
            "followed": .bool(true),
            "owned": .bool(false),
            "version": .number(2),
            "createdAt": .string("2026-12-04T10:00:00Z"),
            "updatedAt": .string("2026-12-05T10:00:00Z"),
        ])
    }

    private func pollValue(visible: Bool = true) -> JSONValue {
        // Server BroadcastChannelPollDto: viewerOptionId, voteCount per
        // option and totalVotes — both null while results are hidden.
        .object([
            "id": .string("poll-1"),
            "question": .string("Which one?"),
            "options": .array([
                .object(["id": .string("a"), "position": .number(0), "text": .string("First"),
                         "voteCount": visible ? .number(3) : .null]),
                .object(["id": .string("b"), "position": .number(1), "text": .string("Second"),
                         "voteCount": visible ? .number(1) : .null]),
            ]),
            "closesAt": .string("2030-06-01T12:00:00Z"),
            "closed": .bool(false),
            "viewerOptionId": visible ? .string("a") : .null,
            "totalVotes": visible ? .number(4) : .null,
            "version": .number(1),
        ])
    }

    // MARK: - Flags

    func testChannelsAreOnByDefaultWithAnExplicitKillSwitch() {
        let defaults = suite()
        XCTAssertTrue(ChannelFeatureFlags.isEnabled(defaults: defaults))
        XCTAssertTrue(ChannelAPIFeatureFlags.isEnabled(defaults: defaults))
        // The dark-era opt-in key must not keep the real feature off: a
        // Debug phone build showing "not available yet" while production
        // served the routes is exactly the bug this replaces.
        defaults.set(false, forKey: "dev.channels.api")
        XCTAssertTrue(ChannelAPIFeatureFlags.isEnabled(defaults: defaults))
        ChannelAPIFeatureFlags.setEnabled(false, defaults: defaults)
        XCTAssertFalse(ChannelAPIFeatureFlags.isEnabled(defaults: defaults))
        ChannelAPIFeatureFlags.setEnabled(true, defaults: defaults)
        XCTAssertTrue(ChannelAPIFeatureFlags.isEnabled(defaults: defaults))
        ChannelFeatureFlags.setEnabled(false, defaults: defaults)
        XCTAssertFalse(ChannelFeatureFlags.isEnabled(defaults: defaults))
    }

    func testRegistryListsChannelsFlagsOnAndVisibleInProduction() {
        XCTAssertTrue(FeatureFlagRegistry.isEnabled("channels.api"))
        XCTAssertTrue(FeatureFlagRegistry.isEnabled("channels.shell"))
        let api = FeatureFlagRegistry.all.first { $0.id == "channels.api" }
        let shell = FeatureFlagRegistry.all.first { $0.id == "channels.shell" }
        XCTAssertEqual(api?.enabled, true)
        XCTAssertEqual(api?.exposedToProduction, true)
        XCTAssertEqual(shell?.enabled, true)
        XCTAssertEqual(shell?.exposedToProduction, true)
        XCTAssertFalse(api?.detail.contains("Off by default") ?? true)
    }

    // MARK: - Channel decoding

    func testDecodesChannelWithHandleCountsAndVersion() {
        let channel = BroadcastChannel(json: channelValue())
        XCTAssertEqual(channel?.id, "chan-1")
        XCTAssertEqual(channel?.title, "Announcements")
        XCTAssertEqual(channel?.description, "News from the studio.")
        XCTAssertEqual(channel?.ownerActorId, "owner-1")
        XCTAssertEqual(channel?.ownerHandle, "studio")
        XCTAssertEqual(channel?.followerCount, 42)
        XCTAssertEqual(channel?.messageCount, 3)
        XCTAssertEqual(channel?.isFollowing, true)
        XCTAssertEqual(channel?.isOwner, false)
        XCTAssertEqual(channel?.version, 2)
        XCTAssertNotNil(channel?.createdAt)
    }

    func testNullOwnerHandleAndEmptyDescriptionStayNil() {
        let channel = BroadcastChannel(json: .object([
            "id": .string("c2"), "title": .string("  Bare  "),
            "description": .string(""), "ownerActorId": .string("owner-2"),
            "ownerHandle": .null, "version": .number(1),
        ]))
        XCTAssertEqual(channel?.title, "Bare")
        XCTAssertNil(channel?.description)
        // No actor id dressed up as a handle, no invented name.
        XCTAssertNil(channel?.ownerHandle)
        XCTAssertEqual(channel?.followerCount, 0)
        XCTAssertEqual(channel?.messageCount, 0)
        XCTAssertFalse(channel?.isFollowing ?? true)
        XCTAssertFalse(channel?.isOwner ?? true)
    }

    func testChannelWithoutIdOrTitleIsSkipped() {
        XCTAssertNil(BroadcastChannel(json: .object(["title": .string("No id")])))
        XCTAssertNil(BroadcastChannel(json: .object(["id": .string("c3")])))
        XCTAssertNil(BroadcastChannel(json: .object(["id": .string("c3"), "title": .string("   ")])))
    }

    func testListFiltersMapToServerValues() {
        XCTAssertEqual(ChannelListFilter.discover.serverValue, "all")
        XCTAssertEqual(ChannelListFilter.owned.serverValue, "owned")
        XCTAssertEqual(ChannelListFilter.followed.serverValue, "followed")
        XCTAssertFalse(ChannelListFilter.discover.needsSession)
        XCTAssertTrue(ChannelListFilter.owned.needsSession)
        XCTAssertTrue(ChannelListFilter.followed.needsSession)
    }

    // MARK: - Message decoding

    func testDecodesServerMessageWithReactionsSummary() {
        let post = ChannelPost(json: .object([
            "id": .string("p7"),
            "channelId": .string("chan-1"),
            "authorActorId": .string("owner-1"),
            "kind": .string("text"),
            "text": .string("Hello channels."),
            "media": .null,
            "poll": .null,
            "reactions": .object([
                "total": .number(7),
                "viewerReaction": .string("love"),
                "byType": .object(["love": .number(5), "fire": .number(2)]),
            ]),
            "version": .number(1),
            "createdAt": .string("2026-12-04T11:00:00Z"),
        ]))
        XCTAssertEqual(post?.kind, .text)
        XCTAssertEqual(post?.authorActorId, "owner-1")
        XCTAssertEqual(post?.viewerReaction, "love")
        XCTAssertEqual(post?.reactionCount(for: "love"), 5)
        XCTAssertEqual(post?.reactionCount(for: "fire"), 2)
        XCTAssertEqual(post?.totalReactions, 7)
        XCTAssertTrue(post?.media.isEmpty ?? false)
        XCTAssertNil(post?.poll)
    }

    func testExistingMediaStillDecodesForRendering() {
        let audio = ChannelPost(json: .object([
            "id": .string("p3"),
            "kind": .string("voice"),
            "media": .object(["kind": .string("voice"), "url": .string("https://example.invalid/v.m4a"),
                              "mimeType": .string("audio/mp4"), "durationSeconds": .number(12)]),
        ]))
        XCTAssertEqual(audio?.kind, .voiceNote)
        XCTAssertEqual(audio?.media.first?.duration, 12)
        XCTAssertEqual(audio?.media.first?.kind, "audio")
        let photo = ChannelPost(json: .object([
            "id": .string("p2"), "kind": .string("photo"),
            "media": .object(["kind": .string("photo"), "url": .string("https://example.invalid/p.jpg")]),
        ]))
        XCTAssertEqual(photo?.kind, .photo)
    }

    func testVisibleAndHiddenPollResultsAreToldApart() {
        let visible = ChannelPost(json: .object([
            "id": .string("p5"), "text": .string("Which one?"), "poll": pollValue(),
        ]))
        XCTAssertEqual(visible?.kind, .poll)
        XCTAssertEqual(visible?.poll?.totalVotes, 4)
        XCTAssertEqual(visible?.poll?.viewerVotes, ["a"])
        XCTAssertEqual(visible?.pollResultsVisible, true)

        let hidden = ChannelPost(json: .object([
            "id": .string("p6"), "text": .string("Which one?"), "poll": pollValue(visible: false),
        ]))
        XCTAssertEqual(hidden?.kind, .poll)
        XCTAssertEqual(hidden?.poll?.options.count, 2)
        // Null tallies must never be presented as 0%.
        XCTAssertEqual(hidden?.pollResultsVisible, false)
    }

    func testPostWithoutIdIsSkipped() {
        XCTAssertNil(ChannelPost(json: .object(["text": .string("No id")])))
    }

    // MARK: - Reactions and poll drafts

    func testReactionTypesMatchSharedServerSet() {
        XCTAssertEqual(
            Set(ChannelReaction.allCases.map(\.rawValue)),
            ["like", "love", "laugh", "fire", "celebrate", "insightful", "support", "curious"]
        )
    }

    func testApplyReactionTogglesOnAndOff() {
        var post = ChannelPost(
            id: "p6", channelID: "chan-1",
            reactions: [ChannelReactionCount(type: "love", count: 2, viewerReacted: false)]
        )
        post.applyReaction("love")
        XCTAssertEqual(post.viewerReaction, "love")
        XCTAssertEqual(post.reactionCount(for: "love"), 3)
        post.applyReaction(nil)
        XCTAssertNil(post.viewerReaction)
        XCTAssertEqual(post.reactionCount(for: "love"), 2)
    }

    func testPollDraftRules() {
        XCTAssertTrue(ChannelPollDraft(question: "Which one?", options: ["First", "Second"],
                                       closesAt: Date().addingTimeInterval(24 * 60 * 60)).isValid)
        XCTAssertFalse(ChannelPollDraft(question: "Q?", options: ["Only"], closesAt: Date().addingTimeInterval(3600)).isValid)
        XCTAssertFalse(ChannelPollDraft(question: "Q?", options: ["A", "B", "C", "D", "E"], closesAt: Date().addingTimeInterval(3600)).isValid)
        XCTAssertFalse(ChannelPollDraft(question: "Q?", options: ["First", String(repeating: "x", count: 26)],
                                        closesAt: Date().addingTimeInterval(3600)).isValid)
        XCTAssertFalse(ChannelPollDraft(question: "Q?", options: ["Same", "same"], closesAt: Date().addingTimeInterval(3600)).isValid)
        XCTAssertFalse(ChannelPollDraft(question: "", options: ["A", "B"], closesAt: Date().addingTimeInterval(3600)).isValid)
        XCTAssertFalse(ChannelPollDraft(question: String(repeating: "x", count: 201), options: ["A", "B"],
                                        closesAt: Date().addingTimeInterval(3600)).isValid)
        XCTAssertFalse(ChannelPollDraft(question: "Q?", options: ["A", "B"], closesAt: Date().addingTimeInterval(60)).isValid)
        XCTAssertFalse(ChannelPollDraft(question: "Q?", options: ["A", "B"], closesAt: Date().addingTimeInterval(8 * 24 * 60 * 60)).isValid)
    }

    func testChannelRoutesHaveDistinctIds() {
        XCTAssertNotEqual(ChannelRoute.list.id, ChannelRoute.create.id)
        XCTAssertNotEqual(ChannelRoute.list.id, ChannelRoute.channel("abc").id)
        XCTAssertNotEqual(ChannelRoute.channel("abc").id, ChannelRoute.channel("def").id)
    }

    @MainActor
    func testNotFoundCopyIsHonestAboutDeletionBlocksAndMutes() {
        let message = ChannelsStore.friendlyMessage(
            for: APIError.rejected(404, "NOT_FOUND"), notFound: ChannelsStore.channelUnavailable
        )
        XCTAssertTrue(message.contains("deleted"))
        XCTAssertTrue(message.contains("block"))
        XCTAssertFalse(message.contains("not on the server yet"))
        XCTAssertEqual(
            ChannelsStore.friendlyMessage(for: ChannelsClientError.actingAsNonPrimary),
            ChannelsClientError.actingAsNonPrimary.message
        )
        XCTAssertTrue(ChannelsClientError.actingAsNonPrimary.message.contains("primary identity"))
    }

    // MARK: - Store, against a fake repository

    @MainActor
    private func seededStore(_ fake: FakeChannelsRepository, channel: BroadcastChannel) async -> ChannelsStore {
        fake.listPages["discover|"] = ChannelPage(items: [channel], nextCursor: nil)
        let store = ChannelsStore(repository: fake)
        await store.refreshList(.discover)
        return store
    }

    @MainActor
    func testFollowAppliesTheServerCountExactlyOnce() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "News", followerCount: 42, version: 1)
        let store = await seededStore(fake, channel: channel)
        // Optimistic would say 43; the server says 50 (seven other people
        // followed meanwhile). 50 wins — never 43, never 44, never 51.
        fake.followResult = ChannelFollowState(channelId: "chan-1", followed: true, followerCount: 50)
        await store.toggleFollow(channel)
        XCTAssertEqual(store.channel(id: "chan-1")?.followerCount, 50)
        XCTAssertEqual(store.channel(id: "chan-1")?.isFollowing, true)
        // Following membership is the server's to restate.
        XCTAssertFalse(store.listState(for: .followed).hasLoaded)

        fake.followResult = ChannelFollowState(channelId: "chan-1", followed: false, followerCount: 49)
        await store.toggleFollow(store.channel(id: "chan-1")!)
        XCTAssertEqual(store.channel(id: "chan-1")?.followerCount, 49)
        XCTAssertEqual(store.channel(id: "chan-1")?.isFollowing, false)
    }

    @MainActor
    func testFailedFollowRevertsToTheSnapshot() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "News", followerCount: 42, version: 1)
        let store = await seededStore(fake, channel: channel)
        fake.followError = .rejected(500, "INTERNAL")
        await store.toggleFollow(channel)
        XCTAssertEqual(store.channel(id: "chan-1")?.followerCount, 42)
        XCTAssertEqual(store.channel(id: "chan-1")?.isFollowing, false)
        XCTAssertNotNil(store.actionError)
    }

    @MainActor
    func testListPaginationDedupesAndEnds() async {
        let fake = FakeChannelsRepository()
        let first = BroadcastChannel(id: "a", title: "A", version: 1)
        let second = BroadcastChannel(id: "b", title: "B", version: 1)
        let third = BroadcastChannel(id: "c", title: "C", version: 1)
        fake.listPages["discover|"] = ChannelPage(items: [first, second], nextCursor: "cursor-1")
        // A channel that moved between pages arrives again; it shows once.
        fake.listPages["discover|cursor-1"] = ChannelPage(items: [second, third], nextCursor: nil)
        let store = ChannelsStore(repository: fake)
        await store.refreshList(.discover)
        XCTAssertEqual(store.listState(for: .discover).channels.map(\.id), ["a", "b"])
        await store.loadMoreList(.discover)
        XCTAssertEqual(store.listState(for: .discover).channels.map(\.id), ["a", "b", "c"])
        XCTAssertNil(store.listState(for: .discover).nextCursor)
        await store.loadMoreList(.discover)
        XCTAssertEqual(fake.listCalls, 2)
    }

    @MainActor
    func testRefreshRefetchesTheChannelInsteadOfTrustingTheCache() async {
        let fake = FakeChannelsRepository()
        let stale = BroadcastChannel(id: "chan-1", title: "Old name", followerCount: 1, version: 1)
        let store = await seededStore(fake, channel: stale)
        fake.channelResult = BroadcastChannel(id: "chan-1", title: "New name", followerCount: 9,
                                              messageCount: 4, isFollowing: true, version: 2)
        await store.refreshChannel("chan-1")
        XCTAssertEqual(store.channel(id: "chan-1")?.title, "New name")
        XCTAssertEqual(store.channel(id: "chan-1")?.followerCount, 9)
        XCTAssertEqual(store.listState(for: .discover).channels.first?.title, "New name")

        // Gone or hidden: evicted everywhere, with the honest reason kept.
        fake.channelError = .rejected(404, "NOT_FOUND")
        await store.refreshChannel("chan-1")
        XCTAssertNil(store.channel(id: "chan-1"))
        XCTAssertEqual(store.detailErrors["chan-1"], ChannelsStore.channelUnavailable)
    }

    @MainActor
    func testReactionFailureRevertsAndSuccessTakesServerCounts() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "News", isFollowing: true, version: 1)
        let store = await seededStore(fake, channel: channel)
        let post = ChannelPost(id: "p1", channelID: "chan-1", text: "Hello",
                               reactions: [ChannelReactionCount(type: "love", count: 2, viewerReacted: false)])
        fake.postsPages["chan-1|"] = ChannelPostsPage(items: [post], nextCursor: nil)
        await store.refreshPosts("chan-1")

        fake.reactionError = .rejected(403, "FORBIDDEN")
        await store.toggleReaction(channelID: "chan-1", postID: "p1", type: "love")
        XCTAssertEqual(store.postsState(for: "chan-1").posts.first?.reactionCount(for: "love"), 2)
        XCTAssertNil(store.postsState(for: "chan-1").posts.first?.viewerReaction)
        XCTAssertEqual(store.actionError, "Follow this channel to react to its announcements.")

        fake.reactionError = nil
        var updated = post
        updated.reactions = [ChannelReactionCount(type: "love", count: 8, viewerReacted: true)]
        updated.viewerReaction = "love"
        fake.reactionResult = updated
        await store.toggleReaction(channelID: "chan-1", postID: "p1", type: "love")
        XCTAssertEqual(store.postsState(for: "chan-1").posts.first?.reactionCount(for: "love"), 8)
        XCTAssertEqual(store.postsState(for: "chan-1").posts.first?.viewerReaction, "love")
    }

    @MainActor
    func testVoteFailureRevertsTheWholePoll() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "News", isFollowing: true, version: 1)
        let store = await seededStore(fake, channel: channel)
        let poll = SocialPostPoll(
            id: "poll-1", question: "Which one?",
            options: [.init(id: "a", text: "First", votes: 3), .init(id: "b", text: "Second", votes: 1)],
            closesAt: Date().addingTimeInterval(3600)
        )
        let post = ChannelPost(id: "p1", channelID: "chan-1", text: "Which one?", kind: .poll, poll: poll)
        fake.postsPages["chan-1|"] = ChannelPostsPage(items: [post], nextCursor: nil)
        await store.refreshPosts("chan-1")

        fake.voteError = .rejected(500, "INTERNAL")
        await store.vote(channelID: "chan-1", postID: "p1", optionID: "b")
        XCTAssertEqual(store.postsState(for: "chan-1").posts.first?.poll, poll)

        fake.voteError = nil
        var voted = poll
        voted.viewerVotes = ["b"]
        voted.options[1].votes = 2
        fake.voteResult = ChannelPollUpdate(poll: voted, resultsVisible: true)
        await store.vote(channelID: "chan-1", postID: "p1", optionID: "b")
        XCTAssertEqual(store.postsState(for: "chan-1").posts.first?.poll?.viewerVotes, ["b"])
        XCTAssertEqual(store.postsState(for: "chan-1").posts.first?.poll?.totalVotes, 5)
    }

    @MainActor
    func testPollAttachFailureRetriesTheAttachNeverTheMessage() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "Mine", isOwner: true, version: 1)
        let store = await seededStore(fake, channel: channel)
        fake.postsPages["chan-1|"] = ChannelPostsPage(items: [], nextCursor: nil)
        await store.refreshPosts("chan-1")
        fake.postTextResult = ChannelPost(id: "p9", channelID: "chan-1", text: "Which one?")
        let poll = SocialPostPoll(
            id: "poll-9", question: "Which one?",
            options: [.init(id: "a", text: "First", votes: 0), .init(id: "b", text: "Second", votes: 0)],
            closesAt: Date().addingTimeInterval(3600)
        )
        fake.attachQueue = [.failure(.rejected(500, "INTERNAL")),
                            .success(ChannelPollUpdate(poll: poll, resultsVisible: false))]

        let draft = ChannelPollDraft(question: "Which one?", options: ["First", "Second"],
                                     closesAt: Date().addingTimeInterval(3600))
        let result = await store.postPoll(channelID: "chan-1", draft: draft, duration: 3600)
        XCTAssertEqual(result, .attachFailed)
        XCTAssertEqual(store.pendingPolls["chan-1"]?.postID, "p9")
        XCTAssertEqual(store.postsState(for: "chan-1").posts.count, 1)
        XCTAssertEqual(store.channel(id: "chan-1")?.messageCount, 1)

        let retried = await store.retryPendingPoll(channelID: "chan-1")
        XCTAssertTrue(retried)
        XCTAssertEqual(fake.postTextCalls, 1, "the question must be posted exactly once")
        XCTAssertEqual(fake.attachCalls, 2)
        XCTAssertNil(store.pendingPolls["chan-1"])
        XCTAssertEqual(store.postsState(for: "chan-1").posts.count, 1)
        XCTAssertEqual(store.postsState(for: "chan-1").posts.first?.kind, .poll)
        XCTAssertEqual(store.postsState(for: "chan-1").posts.first?.pollResultsVisible, false)
    }

    @MainActor
    func testEditConflictLoadsTheVersionThatWon() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "Mine", isOwner: true, version: 1)
        let store = await seededStore(fake, channel: channel)
        fake.updateError = .rejected(409, "CONFLICT")
        fake.channelResult = BroadcastChannel(id: "chan-1", title: "Saved elsewhere", isOwner: true, version: 3)
        let result = await store.updateChannel(id: "chan-1", title: "My edit", description: "", expectedVersion: 1)
        XCTAssertEqual(result, .conflict)
        XCTAssertEqual(store.channel(id: "chan-1")?.version, 3)
        XCTAssertEqual(store.channel(id: "chan-1")?.title, "Saved elsewhere")

        fake.updateError = nil
        fake.updateResult = BroadcastChannel(id: "chan-1", title: "My edit", isOwner: true, version: 4)
        let saved = await store.updateChannel(id: "chan-1", title: "My edit", description: "", expectedVersion: 3)
        XCTAssertEqual(saved, .saved)
        XCTAssertEqual(fake.lastExpectedVersion, 3)
        XCTAssertEqual(store.channel(id: "chan-1")?.version, 4)
    }

    @MainActor
    func testDeleteMessageAndChannelLeaveNothingBehind() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "Mine", messageCount: 1, isOwner: true, version: 1)
        let store = await seededStore(fake, channel: channel)
        fake.postsPages["chan-1|"] = ChannelPostsPage(
            items: [ChannelPost(id: "p1", channelID: "chan-1", text: "Hello")], nextCursor: nil
        )
        await store.refreshPosts("chan-1")
        let deletedMessage = await store.deleteMessage(channelID: "chan-1", postID: "p1")
        XCTAssertTrue(deletedMessage)
        XCTAssertTrue(store.postsState(for: "chan-1").posts.isEmpty)
        XCTAssertEqual(store.channel(id: "chan-1")?.messageCount, 0)

        let deletedChannel = await store.deleteChannel(id: "chan-1")
        XCTAssertTrue(deletedChannel)
        XCTAssertNil(store.channel(id: "chan-1"))
        XCTAssertTrue(store.listState(for: .discover).channels.isEmpty)
    }

    @MainActor
    func testResetForAccountChangeClearsEverything() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "Mine", isOwner: true, version: 1)
        let store = await seededStore(fake, channel: channel)
        fake.postsPages["chan-1|"] = ChannelPostsPage(
            items: [ChannelPost(id: "p1", channelID: "chan-1", text: "Hello")], nextCursor: nil
        )
        await store.refreshPosts("chan-1")
        fake.postTextResult = ChannelPost(id: "p2", channelID: "chan-1", text: "Q?")
        fake.attachQueue = [.failure(.rejected(500, "INTERNAL"))]
        _ = await store.postPoll(
            channelID: "chan-1",
            draft: ChannelPollDraft(question: "Q?", options: ["A", "B"], closesAt: Date().addingTimeInterval(3600)),
            duration: 3600
        )
        XCTAssertNotNil(store.pendingPolls["chan-1"])

        store.resetForAccountChange()
        XCTAssertTrue(store.lists.isEmpty)
        XCTAssertTrue(store.detailChannels.isEmpty)
        XCTAssertTrue(store.detailErrors.isEmpty)
        XCTAssertTrue(store.postsByChannel.isEmpty)
        XCTAssertTrue(store.pendingPolls.isEmpty)
        XCTAssertNil(store.actionError)
        XCTAssertNil(store.channel(id: "chan-1"))
    }
}

/// Scripted repository: pages by `filter|cursor`, one result or error per
/// write, and a queue for poll attach so a failure can be followed by the
/// retry that succeeds. Calls are sequential in every test.
final class FakeChannelsRepository: ChannelsRepository, @unchecked Sendable {
    var listPages: [String: ChannelPage] = [:]
    var postsPages: [String: ChannelPostsPage] = [:]
    var listCalls = 0
    var channelResult: BroadcastChannel?
    var channelError: APIError?
    var followResult: ChannelFollowState?
    var followError: APIError?
    var updateResult: BroadcastChannel?
    var updateError: APIError?
    var lastExpectedVersion: Int?
    var postTextResult: ChannelPost?
    var postTextCalls = 0
    var attachQueue: [Result<ChannelPollUpdate, APIError>] = []
    var attachCalls = 0
    var reactionResult: ChannelPost?
    var reactionError: APIError?
    var voteResult: ChannelPollUpdate?
    var voteError: APIError?

    func listChannels(filter: ChannelListFilter, cursor: String?) async throws -> ChannelPage {
        listCalls += 1
        guard let page = listPages["\(filter.rawValue)|\(cursor ?? "")"] else { throw APIError.invalidResponse }
        return page
    }

    func channel(id: String) async throws -> BroadcastChannel {
        if let channelError { throw channelError }
        guard let channelResult else { throw APIError.invalidResponse }
        return channelResult
    }

    func createChannel(title: String, description: String) async throws -> BroadcastChannel {
        guard let channelResult else { throw APIError.invalidResponse }
        return channelResult
    }

    func updateChannel(id: String, title: String, description: String, expectedVersion: Int) async throws -> BroadcastChannel {
        lastExpectedVersion = expectedVersion
        if let updateError { throw updateError }
        guard let updateResult else { throw APIError.invalidResponse }
        return updateResult
    }

    func deleteChannel(id: String) async throws {}

    func follow(channelID: String) async throws -> ChannelFollowState {
        if let followError { throw followError }
        guard let followResult else { throw APIError.invalidResponse }
        return followResult
    }

    func unfollow(channelID: String) async throws -> ChannelFollowState {
        try await follow(channelID: channelID)
    }

    func posts(channelID: String, cursor: String?) async throws -> ChannelPostsPage {
        guard let page = postsPages["\(channelID)|\(cursor ?? "")"] else { throw APIError.invalidResponse }
        return page
    }

    func postText(channelID: String, text: String) async throws -> ChannelPost {
        postTextCalls += 1
        guard let postTextResult else { throw APIError.invalidResponse }
        return postTextResult
    }

    func attachPoll(channelID: String, postID: String, draft: ChannelPollDraft) async throws -> ChannelPollUpdate {
        attachCalls += 1
        guard !attachQueue.isEmpty else { throw APIError.invalidResponse }
        return try attachQueue.removeFirst().get()
    }

    func deleteMessage(channelID: String, postID: String) async throws {}

    func setReaction(channelID: String, postID: String, type: String?) async throws -> ChannelPost {
        if let reactionError { throw reactionError }
        guard let reactionResult else { throw APIError.invalidResponse }
        return reactionResult
    }

    func vote(channelID: String, postID: String, optionID: String) async throws -> ChannelPollUpdate {
        if let voteError { throw voteError }
        guard let voteResult else { throw APIError.invalidResponse }
        return voteResult
    }
}
