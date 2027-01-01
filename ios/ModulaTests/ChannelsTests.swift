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
            "notificationPreference": .object([
                "channelId": .string("chan-1"),
                "level": .string("highlights"),
                "muted": .bool(true),
            ]),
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
        XCTAssertEqual(
            channel?.notificationPreference,
            ChannelNotificationPreference(channelId: "chan-1", level: .highlights, muted: true)
        )
    }

    func testNotificationPreferenceDecodingPresentNullAndInvalid() {
        // Null on the channel DTO (not following) stays nil — no invented default.
        var object: [String: JSONValue] = [:]
        if case .object(let dict) = channelValue() { object = dict }
        object["notificationPreference"] = .null
        XCTAssertNil(BroadcastChannel(json: .object(object))?.notificationPreference)
        // Absent entirely (older server) also stays nil.
        object.removeValue(forKey: "notificationPreference")
        XCTAssertNil(BroadcastChannel(json: .object(object))?.notificationPreference)
        // An unknown level is not a preference the client may guess at.
        object["notificationPreference"] = .object([
            "channelId": .string("chan-1"), "level": .string("sometimes"), "muted": .bool(false),
        ])
        XCTAssertNil(BroadcastChannel(json: .object(object))?.notificationPreference)
        // The standalone preference (GET answer) decodes, and an embedded
        // one without a channel id falls back to the channel it rode on.
        let standalone = ChannelNotificationPreference(json: .object([
            "channelId": .string("chan-9"), "level": .string("none"), "muted": .bool(false),
        ]))
        XCTAssertEqual(standalone, ChannelNotificationPreference(channelId: "chan-9", level: .none, muted: false))
        let embedded = ChannelNotificationPreference(
            json: .object(["level": .string("all"), "muted": .bool(false)]),
            fallbackChannelID: "chan-1"
        )
        XCTAssertEqual(embedded, ChannelNotificationPreference(channelId: "chan-1", level: .all, muted: false))
        XCTAssertNil(ChannelNotificationPreference(json: .object(["level": .string("all"), "muted": .bool(false)])))
    }

    func testNotificationLevelCopyExplainsHighlightsWithoutPromisingPush() {
        XCTAssertEqual(ChannelNotificationLevel.all.title, "All announcements")
        XCTAssertEqual(ChannelNotificationLevel.highlights.title, "Highlights only")
        XCTAssertEqual(ChannelNotificationLevel.none.title, "None")
        XCTAssertEqual(ChannelNotificationLevel.highlights.detail, "Pinned, polls and media only")
        for level in ChannelNotificationLevel.allCases {
            XCTAssertFalse(level.detail.lowercased().contains("push"), "in-app only at this stage")
        }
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

    func testDecodesPinnedAtAndOwnerViewCount() {
        let post = ChannelPost(json: .object([
            "id": .string("p8"),
            "channelId": .string("chan-1"),
            "kind": .string("text"),
            "text": .string("Pinned news."),
            "pinnedAt": .string("2026-12-25T10:30:00Z"),
            "viewCount": .number(123),
        ]))
        XCTAssertEqual(post?.isPinned, true)
        XCTAssertNotNil(post?.pinnedAt)
        XCTAssertEqual(post?.viewCount, 123)
    }

    func testNullAndAbsentPinAndViewCountStayNil() {
        let explicitNulls = ChannelPost(json: .object([
            "id": .string("p9"),
            "kind": .string("text"),
            "text": .string("Ordinary."),
            "pinnedAt": .null,
            "viewCount": .null,
        ]))
        XCTAssertEqual(explicitNulls?.isPinned, false)
        XCTAssertNil(explicitNulls?.pinnedAt)
        // Null is the follower case: no count exists to show, and nil
        // must never be dressed up as zero.
        XCTAssertNil(explicitNulls?.viewCount)

        let absent = ChannelPost(json: .object([
            "id": .string("p10"),
            "kind": .string("text"),
            "text": .string("Older server, no new fields."),
        ]))
        XCTAssertEqual(absent?.isPinned, false)
        XCTAssertNil(absent?.viewCount)
    }

    func testViewCountLabelWording() {
        XCTAssertEqual(ChannelViewCountPresentation.label(for: 0), "0 views")
        XCTAssertEqual(ChannelViewCountPresentation.label(for: 1), "1 view")
        XCTAssertEqual(ChannelViewCountPresentation.label(for: 42), "42 views")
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

    // MARK: - Media announcements (composer payload, 2026-12-25)

    private func mediaAttachment(
        kind: ChannelMediaKind = .photo,
        url: String = "https://api.example.invalid/v1/attachments/att-1/content",
        mimeType: String? = "image/jpeg",
        duration: Int? = nil
    ) -> ChannelMediaAttachment {
        ChannelMediaAttachment(kind: kind, url: URL(string: url)!, mimeType: mimeType, durationSeconds: duration)
    }

    func testMediaPayloadBuildsTheServerShapePerKind() {
        // Photo: kind matches media.kind, caption is the text, no duration.
        let photo = ChannelMessagePayload.mediaBody(caption: "  Sunset over the harbour  ", media: mediaAttachment())
        XCTAssertEqual(photo?["kind"], .string("photo"))
        XCTAssertEqual(photo?["text"], .string("Sunset over the harbour"))
        XCTAssertEqual(photo?["media"]?["kind"], .string("photo"))
        XCTAssertEqual(photo?["media"]?["url"], .string("https://api.example.invalid/v1/attachments/att-1/content"))
        XCTAssertEqual(photo?["media"]?["mimeType"], .string("image/jpeg"))
        XCTAssertNil(photo?["media"]?["durationSeconds"])
        XCTAssertNil(photo?["poll"])

        // Video: duration rides along in whole seconds.
        let video = ChannelMessagePayload.mediaBody(
            caption: "Clip", media: mediaAttachment(kind: .video, mimeType: "video/mp4", duration: 42)
        )
        XCTAssertEqual(video?["kind"], .string("video"))
        XCTAssertEqual(video?["media"]?["durationSeconds"], .number(42))

        // Voice: duration is required, and an empty caption omits `text`
        // entirely — the server treats a present string as a real caption.
        let voice = ChannelMessagePayload.mediaBody(
            caption: "   ", media: mediaAttachment(kind: .voice, mimeType: "audio/mp4", duration: 7)
        )
        XCTAssertEqual(voice?["kind"], .string("voice"))
        XCTAssertNil(voice?["text"])
        XCTAssertEqual(voice?["media"]?["durationSeconds"], .number(7))

        // Text bodies never carry media; the two shapes stay exclusive.
        let text = ChannelMessagePayload.textBody(text: "Hello")
        XCTAssertEqual(text["kind"], .string("text"))
        XCTAssertNil(text["media"])
    }

    func testMediaPayloadRefusesMediaTheServerWouldRefuse() {
        // Not HTTPS (or carrying credentials): followers must be able to
        // open the link, and the server refuses it outright.
        XCTAssertNil(ChannelMessagePayload.mediaBody(caption: "", media: mediaAttachment(url: "http://example.invalid/p.jpg")))
        XCTAssertNil(ChannelMessagePayload.mediaBody(caption: "", media: mediaAttachment(url: "https://user:pw@example.invalid/p.jpg")))
        // A photo cannot carry a duration; a voice note cannot post without one.
        XCTAssertNil(ChannelMessagePayload.mediaBody(caption: "", media: mediaAttachment(duration: 3)))
        XCTAssertNil(ChannelMessagePayload.mediaBody(caption: "", media: mediaAttachment(kind: .voice, mimeType: "audio/mp4")))
        // The mime type must match the kind's family.
        XCTAssertNil(ChannelMessagePayload.mediaBody(caption: "", media: mediaAttachment(mimeType: "video/mp4")))
        XCTAssertNil(ChannelMessagePayload.mediaBody(
            caption: "", media: mediaAttachment(kind: .video, mimeType: "video/mp4", duration: 3601)
        ))
        XCTAssertNotNil(mediaAttachment(url: "http://example.invalid/p.jpg").validationError)
        XCTAssertTrue(mediaAttachment().isValid)
    }

    func testMediaDurationRoundsToWholeServerSeconds() {
        XCTAssertEqual(ChannelMediaAttachment.durationSeconds(from: 0.4), 1)
        XCTAssertEqual(ChannelMediaAttachment.durationSeconds(from: 12.4), 12)
        XCTAssertEqual(ChannelMediaAttachment.durationSeconds(from: 12.6), 13)
        XCTAssertNil(ChannelMediaAttachment.durationSeconds(from: nil))
        XCTAssertNil(ChannelMediaAttachment.durationSeconds(from: 0))
    }

    func testPostedMediaDecodesBackIntoWhatFollowersRender() {
        // The round trip that matters: what the composer posts is what a
        // follower's timeline decodes — kind, URL, mime and duration all
        // survive, for every media kind.
        for (kind, mime, duration, expectedPostKind, expectedMediaKind) in [
            (ChannelMediaKind.photo, "image/jpeg", nil, ChannelPostKind.photo, "image"),
            (.video, "video/mp4", 42, ChannelPostKind.video, "video"),
            (.voice, "audio/mp4", 7, ChannelPostKind.voiceNote, "audio"),
        ] as [(ChannelMediaKind, String, Int?, ChannelPostKind, String)] {
            let body = ChannelMessagePayload.mediaBody(
                caption: "Caption", media: mediaAttachment(kind: kind, mimeType: mime, duration: duration)
            )
            XCTAssertNotNil(body)
            // The server echoes the stored fields back in the message DTO.
            let post = ChannelPost(json: .object([
                "id": .string("m1"), "channelId": .string("chan-1"),
                "kind": body!["kind"]!, "text": body!["text"]!, "media": body!["media"]!,
            ]))
            XCTAssertEqual(post?.kind, expectedPostKind)
            XCTAssertEqual(post?.text, "Caption")
            XCTAssertEqual(post?.media.count, 1)
            XCTAssertEqual(post?.media.first?.kind, expectedMediaKind)
            XCTAssertEqual(post?.media.first?.mimeType, mime)
            XCTAssertEqual(post?.media.first?.url?.absoluteString,
                           "https://api.example.invalid/v1/attachments/att-1/content")
            XCTAssertEqual(post?.media.first?.duration, duration.map(Double.init))
        }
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


    // MARK: - Generated art, loaded filter, reaction chips (2026-12-15)

    func testGeneratedArtIsDeterministicAndSeededByIdNotTitle() {
        let first = ChannelArtIdentity.make(id: "chan-1", title: "Studio News")
        XCTAssertEqual(first, ChannelArtIdentity.make(id: "chan-1", title: "Studio News"))
        // A rename changes the initials, never the painting.
        let renamed = ChannelArtIdentity.make(id: "chan-1", title: "Completely Different")
        XCTAssertEqual(first.paletteIndex, renamed.paletteIndex)
        XCTAssertEqual(first.patternIndex, renamed.patternIndex)
        XCTAssertEqual(first.phase, renamed.phase)
        XCTAssertEqual(first.initials, "SN")
        XCTAssertEqual(renamed.initials, "CD")
        XCTAssertTrue((0..<ChannelArtIdentity.paletteCount).contains(first.paletteIndex))
        XCTAssertTrue((0..<ChannelArtIdentity.patternCount).contains(first.patternIndex))
        // Different ids really do spread across the palettes and patterns.
        let many = (0..<60).map { ChannelArtIdentity.make(id: "chan-\($0)", title: "News") }
        XCTAssertGreaterThan(Set(many.map(\.paletteIndex)).count, 4)
        XCTAssertGreaterThan(Set(many.map(\.patternIndex)).count, 2)
        // FNV-1a, pinned: a per-launch hasher would repaint every channel.
        XCTAssertEqual(ChannelArtIdentity.fnv1a(""), 0xcbf2_9ce4_8422_2325)
    }

    func testArtInitialsHandlePunctuationAndEmptyTitles() {
        XCTAssertEqual(ChannelArtIdentity.initials(for: "modula Changelog"), "MC")
        XCTAssertEqual(ChannelArtIdentity.initials(for: "  solo  "), "S")
        XCTAssertEqual(ChannelArtIdentity.initials(for: "42 answers"), "4A")
        XCTAssertEqual(ChannelArtIdentity.initials(for: "!!!"), "")
        // The create preview has no id, so the name seeds it.
        XCTAssertEqual(
            ChannelArtIdentity.make(id: "", title: "News"),
            ChannelArtIdentity.make(id: "  ", title: "news")
        )
    }

    func testOpaqueIconIsDecodedButNeverGivenAMeaning() {
        let channel = BroadcastChannel(json: .object([
            "id": .string("c9"), "title": .string("News"),
            "icon": .string("  https://example.invalid/icon.png  "), "version": .number(1),
        ]))
        // Kept raw so the DTO is not lossy; nothing in the client renders
        // or fetches it, and edits omit the field entirely.
        XCTAssertEqual(channel?.icon, "https://example.invalid/icon.png")
        let overlong = BroadcastChannel(json: .object([
            "id": .string("c10"), "title": .string("News"),
            "icon": .string(String(repeating: "x", count: 201)), "version": .number(1),
        ]))
        XCTAssertNil(overlong?.icon)
        XCTAssertNil(BroadcastChannel(json: channelValue())?.icon)
    }

    func testLoadedFilterOnlyFiltersWhatIsLoadedInServerOrder() {
        let channels = [
            BroadcastChannel(id: "a", title: "Café News", description: "Morning notes",
                             ownerHandle: "studio", version: 1),
            BroadcastChannel(id: "b", title: "Games", description: "Patch notes",
                             ownerHandle: "gubic", version: 1),
            BroadcastChannel(id: "c", title: "Newsroom", version: 1),
        ]
        XCTAssertEqual(ChannelLoadedFilter.apply(channels, query: "  ").map(\.id), ["a", "b", "c"])
        XCTAssertFalse(ChannelLoadedFilter.isActive("  "))
        // Case and diacritics fold; server order survives.
        XCTAssertEqual(ChannelLoadedFilter.apply(channels, query: "cafe").map(\.id), ["a"])
        XCTAssertEqual(ChannelLoadedFilter.apply(channels, query: "NEWS").map(\.id), ["a", "c"])
        XCTAssertEqual(ChannelLoadedFilter.apply(channels, query: "@gubic").map(\.id), ["b"])
        XCTAssertEqual(ChannelLoadedFilter.apply(channels, query: "patch notes").map(\.id), ["b"])
        XCTAssertTrue(ChannelLoadedFilter.apply(channels, query: "absent").isEmpty)
    }

    func testReactionChipsShowOnlyWhatExistsPlusYourOwn() {
        let quiet = ChannelPost(id: "p1", channelID: "chan-1", text: "Hello")
        XCTAssertTrue(ChannelReactionPresentation.chips(for: quiet).isEmpty)
        let post = ChannelPost(
            id: "p2", channelID: "chan-1", text: "Hello",
            reactions: [
                ChannelReactionCount(type: "fire", count: 4, viewerReacted: false),
                ChannelReactionCount(type: "love", count: 2, viewerReacted: true),
                ChannelReactionCount(type: "like", count: 0, viewerReacted: false),
            ],
            viewerReaction: "love"
        )
        let chips = ChannelReactionPresentation.chips(for: post)
        // Canonical order, no empty circles.
        XCTAssertEqual(chips.map(\.reaction), [.love, .fire])
        XCTAssertEqual(chips.map(\.count), [2, 4])
        XCTAssertEqual(chips.map(\.selected), [true, false])
        // Your own reaction shows even against a stale zero, so it can go.
        let stale = ChannelPost(id: "p3", channelID: "chan-1", viewerReaction: "curious")
        XCTAssertEqual(ChannelReactionPresentation.chips(for: stale).map(\.reaction), [.curious])
    }

    func testPollMetadataSurvivesDecoding() {
        var value = pollValue()
        guard case .object(var fields) = value else { return XCTFail("poll fixture") }
        fields["status"] = .string("open")
        fields["resultsVisibility"] = .string("afterClose")
        fields["allowVoteChanges"] = .bool(false)
        fields["version"] = .number(7)
        value = .object(fields)
        let post = ChannelPost(json: .object([
            "id": .string("p7"), "text": .string("Which one?"), "poll": value,
        ]))
        XCTAssertEqual(post?.pollVersion, 7)
        XCTAssertEqual(post?.pollStatus, "open")
        XCTAssertEqual(post?.pollResultsVisibility, .afterClose)
        XCTAssertEqual(post?.pollAllowsVoteChanges, false)
        // Draft defaults are the server's, so old callers keep their meaning.
        let draft = ChannelPollDraft(question: "Q?", options: ["A", "B"],
                                     closesAt: Date().addingTimeInterval(3600))
        XCTAssertEqual(draft.resultsVisibility, .afterVote)
        XCTAssertTrue(draft.allowsVoteChanges)
    }

    func testPollFooterNeverPromisesHiddenResultsAfterVotingEnds() {
        func parts(
            visible: Bool = false,
            totalVotes: Int = 0,
            visibility: ChannelPollResultsVisibility? = .afterVote,
            voted: Bool = false,
            closed: Bool = false,
            cancelled: Bool = false,
            closesLabel: String? = nil
        ) -> [String] {
            ChannelPollFooterPresentation.parts(
                resultsVisible: visible,
                totalVotes: totalVotes,
                visibility: visibility,
                viewerHasVoted: voted,
                isClosed: closed,
                isCancelled: cancelled,
                closesLabel: closesLabel
            )
        }

        // Production keeps after-vote tallies null for a non-voter after
        // the poll ends, and the shared decoder reads that null as zero
        // votes locally. The footer states who can see the results
        // instead of promising a vote that can no longer happen, and
        // never renders the hidden tallies as zero. The cancelled case
        // is also the owner who ended the poll without voting: the
        // server sends them the same hidden tallies, with no exception.
        let closedHidden = parts(closed: true)
        XCTAssertEqual(closedHidden, ["Results are shown only to people who voted", "Closed"])
        let cancelledHidden = parts(closed: true, cancelled: true)
        XCTAssertEqual(
            cancelledHidden,
            ["Results are shown only to people who voted", "Ended by the owner"]
        )
        for ended in [closedHidden, cancelledHidden] {
            let footer = ended.joined(separator: " · ")
            XCTAssertFalse(footer.contains("after you vote"), footer)
            XCTAssertFalse(footer.contains("0"), footer)
        }
        // No other hidden ended state promises a route to the results.
        XCTAssertEqual(
            parts(visibility: .afterClose, closed: true),
            ["Results are not available to you", "Closed"]
        )
        XCTAssertEqual(
            parts(visibility: nil, closed: true, cancelled: true),
            ["Results are not available to you", "Ended by the owner"]
        )
        XCTAssertEqual(
            parts(voted: true, closed: true),
            ["Results are not available to you", "Closed"]
        )

        // While voting is still possible the rule itself is the truth.
        XCTAssertEqual(
            parts(closesLabel: "Closes Friday"),
            ["Results after you vote", "Closes Friday"]
        )
        XCTAssertEqual(
            parts(visibility: .afterClose, closesLabel: "Closes Friday"),
            ["Results when it closes", "Closes Friday"]
        )
        XCTAssertEqual(parts(visibility: .always), ["Results are hidden for now"])

        // Visible tallies are the server's count, open or ended — a
        // real zero included, because the server actually showed it.
        XCTAssertEqual(
            parts(visible: true, totalVotes: 4, voted: true, closesLabel: "Closes Friday"),
            ["4 votes", "Closes Friday"]
        )
        XCTAssertEqual(
            parts(visible: true, totalVotes: 1, voted: true, closed: true),
            ["1 vote", "Final results"]
        )
        XCTAssertEqual(
            parts(visible: true, totalVotes: 4, voted: true, closed: true, cancelled: true),
            ["4 votes", "Ended by the owner"]
        )
        XCTAssertEqual(parts(visible: true, totalVotes: 0, visibility: .always), ["0 votes"])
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
    func testPostMediaInsertsTheMediaAnnouncementWithItsCaption() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "Mine", isOwner: true, version: 1)
        let store = await seededStore(fake, channel: channel)
        fake.postsPages["chan-1|"] = ChannelPostsPage(items: [], nextCursor: nil)
        await store.refreshPosts("chan-1")
        let media = mediaAttachment(kind: .video, mimeType: "video/mp4", duration: 42)
        fake.postMediaResult = ChannelPost(
            id: "m1", channelID: "chan-1", text: "Watch this", kind: .video,
            media: [SocialPostMedia(id: "m1-media", url: media.url, altText: nil, kind: "video",
                                    aspectRatio: nil, mimeType: "video/mp4", duration: 42)]
        )
        let posted = await store.postMedia(channelID: "chan-1", caption: "Watch this", media: media)
        XCTAssertTrue(posted)
        XCTAssertEqual(fake.postMediaCalls, 1)
        XCTAssertEqual(fake.lastPostMediaCaption, "Watch this")
        XCTAssertEqual(fake.lastPostMedia, media)
        // A media announcement is not a text post and carries no poll:
        // the two server shapes stay mutually exclusive.
        XCTAssertEqual(fake.postTextCalls, 0)
        let post = store.postsState(for: "chan-1").posts.first
        XCTAssertEqual(post?.kind, .video)
        XCTAssertEqual(post?.media.first?.url, media.url)
        XCTAssertNil(post?.poll)
        XCTAssertEqual(store.channel(id: "chan-1")?.messageCount, 1)
    }

    @MainActor
    func testUploadFailurePostsNothingAndReportsTheError() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "Mine", isOwner: true, version: 1)
        let store = await seededStore(fake, channel: channel)
        fake.postsPages["chan-1|"] = ChannelPostsPage(items: [], nextCursor: nil)
        await store.refreshPosts("chan-1")
        // The upload failing must not lose or post anything: the store
        // surfaces the error and the composer (which holds the caption
        // and the picked item) stays open for a retry.
        fake.uploadError = .rejected(500, "INTERNAL")
        let prepared = PreparedMedia(id: "local-1", kind: .image, data: Data([0xFF, 0xD8]),
                                     mimeType: "image/jpeg", filename: "Photo.jpg", altText: "")
        let uploaded = await store.uploadMedia(prepared, kind: .photo)
        XCTAssertNil(uploaded)
        XCTAssertNotNil(store.actionError)
        XCTAssertEqual(fake.uploadCalls, 1)
        XCTAssertEqual(fake.postMediaCalls, 0)
        XCTAssertTrue(store.postsState(for: "chan-1").posts.isEmpty)

        // And a retry after the failure can still succeed.
        store.clearActionError()
        fake.uploadError = nil
        fake.uploadResult = mediaAttachment()
        let retried = await store.uploadMedia(prepared, kind: .photo)
        XCTAssertEqual(retried, mediaAttachment())
        XCTAssertEqual(fake.uploadCalls, 2)
    }

    @MainActor
    func testPostMediaFailureReportsTheErrorAndInsertsNothing() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "Mine", isOwner: true, version: 1)
        let store = await seededStore(fake, channel: channel)
        fake.postsPages["chan-1|"] = ChannelPostsPage(items: [], nextCursor: nil)
        await store.refreshPosts("chan-1")
        fake.postMediaError = .rejected(500, "INTERNAL")
        let posted = await store.postMedia(channelID: "chan-1", caption: "Caption", media: mediaAttachment())
        XCTAssertFalse(posted)
        XCTAssertNotNil(store.actionError)
        XCTAssertTrue(store.postsState(for: "chan-1").posts.isEmpty)
        XCTAssertEqual(store.channel(id: "chan-1")?.messageCount, 0)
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
    @MainActor
    func testCancelPollSendsTheRealVersionAndKeepsTheAnnouncement() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "Mine", isOwner: true, version: 1)
        let store = await seededStore(fake, channel: channel)
        let poll = SocialPostPoll(
            id: "poll-1", question: "Which one?",
            options: [.init(id: "a", text: "First", votes: 3), .init(id: "b", text: "Second", votes: 1)],
            closesAt: Date().addingTimeInterval(3600)
        )
        let post = ChannelPost(
            id: "p1", channelID: "chan-1", text: "Which one?", kind: .poll, poll: poll,
            pollVersion: 7, pollStatus: "open", pollResultsVisibility: .afterClose
        )
        fake.postsPages["chan-1|"] = ChannelPostsPage(items: [post], nextCursor: nil)
        await store.refreshPosts("chan-1")

        // A conflict leaves the poll exactly as it was.
        fake.cancelError = .rejected(409, "CONFLICT")
        let conflicted = await store.cancelPoll(channelID: "chan-1", postID: "p1")
        XCTAssertFalse(conflicted)
        XCTAssertEqual(fake.lastCancelVersion, 7)
        XCTAssertEqual(store.postsState(for: "chan-1").posts.first?.pollStatus, "open")
        XCTAssertNotNil(store.actionError)

        fake.cancelError = nil
        fake.cancelResult = ChannelPollUpdate(
            poll: poll, resultsVisible: true, version: 8, status: "cancelled",
            resultsVisibility: .afterClose
        )
        let ended = await store.cancelPoll(channelID: "chan-1", postID: "p1")
        XCTAssertTrue(ended)
        let after = store.postsState(for: "chan-1").posts.first
        XCTAssertEqual(after?.pollStatus, "cancelled")
        XCTAssertEqual(after?.pollVersion, 8)
        XCTAssertEqual(after?.text, "Which one?")
        XCTAssertEqual(after?.poll?.totalVotes, 4)
    }

    @MainActor
    func testLockedPollNeverFlashesAVoteTheServerWillRefuse() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "News", isFollowing: true, version: 1)
        let store = await seededStore(fake, channel: channel)
        var poll = SocialPostPoll(
            id: "poll-1", question: "Which one?",
            options: [.init(id: "a", text: "First", votes: 3), .init(id: "b", text: "Second", votes: 1)],
            closesAt: Date().addingTimeInterval(3600)
        )
        poll.viewerVotes = ["a"]
        let post = ChannelPost(
            id: "p1", channelID: "chan-1", text: "Which one?", kind: .poll, poll: poll,
            pollVersion: 2, pollStatus: "open", pollAllowsVoteChanges: false
        )
        fake.postsPages["chan-1|"] = ChannelPostsPage(items: [post], nextCursor: nil)
        await store.refreshPosts("chan-1")
        fake.voteError = .rejected(409, "CONFLICT")
        await store.vote(channelID: "chan-1", postID: "p1", optionID: "b")
        XCTAssertEqual(fake.voteCalls, 0)
        XCTAssertEqual(store.postsState(for: "chan-1").posts.first?.poll?.viewerVotes, ["a"])
        XCTAssertNil(store.actionError)
    }

    @MainActor
    func testPinMovesAnnouncementToTopAndServerMessageWins() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "Mine", isOwner: true, version: 1)
        let store = await seededStore(fake, channel: channel)
        let newer = ChannelPost(id: "p2", channelID: "chan-1", text: "Newer")
        let older = ChannelPost(id: "p1", channelID: "chan-1", text: "Older")
        fake.postsPages["chan-1|"] = ChannelPostsPage(items: [newer, older], nextCursor: nil)
        await store.refreshPosts("chan-1")

        let pinDate = Date(timeIntervalSince1970: 1_767_000_000)
        fake.pinResult = ChannelPost(id: "p1", channelID: "chan-1", text: "Older", pinnedAt: pinDate, viewCount: 9)
        await store.setPinned(channelID: "chan-1", postID: "p1", pinned: true)
        XCTAssertEqual(fake.pinCalls, 1)
        let posts = store.postsState(for: "chan-1").posts
        XCTAssertEqual(posts.map(\.id), ["p1", "p2"], "the pinned announcement surfaces first")
        XCTAssertEqual(posts.first?.pinnedAt, pinDate, "the server's pinnedAt replaces the optimistic guess")
        XCTAssertEqual(posts.first?.viewCount, 9)
        XCTAssertEqual(posts.last?.isPinned, false)
    }

    @MainActor
    func testPinningAnotherAnnouncementReplacesThePin() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "Mine", isOwner: true, version: 1)
        let store = await seededStore(fake, channel: channel)
        let pinDate = Date(timeIntervalSince1970: 1_767_000_000)
        let pinned = ChannelPost(id: "p1", channelID: "chan-1", text: "Pinned", pinnedAt: pinDate)
        let other = ChannelPost(id: "p2", channelID: "chan-1", text: "Other")
        fake.postsPages["chan-1|"] = ChannelPostsPage(items: [pinned, other], nextCursor: nil)
        await store.refreshPosts("chan-1")

        fake.pinResult = ChannelPost(id: "p2", channelID: "chan-1", text: "Other", pinnedAt: pinDate)
        await store.setPinned(channelID: "chan-1", postID: "p2", pinned: true)
        let posts = store.postsState(for: "chan-1").posts
        XCTAssertEqual(posts.map(\.id), ["p2", "p1"])
        XCTAssertEqual(posts.filter { $0.isPinned }.map(\.id), ["p2"], "exactly one pin survives a replacement")
    }

    @MainActor
    func testFailedPinRestoresTheWholeSnapshot() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "Mine", isOwner: true, version: 1)
        let store = await seededStore(fake, channel: channel)
        let pinDate = Date(timeIntervalSince1970: 1_767_000_000)
        let pinned = ChannelPost(id: "p1", channelID: "chan-1", text: "Pinned", pinnedAt: pinDate)
        let other = ChannelPost(id: "p2", channelID: "chan-1", text: "Other")
        fake.postsPages["chan-1|"] = ChannelPostsPage(items: [pinned, other], nextCursor: nil)
        await store.refreshPosts("chan-1")

        fake.pinError = .rejected(403, "FORBIDDEN")
        await store.setPinned(channelID: "chan-1", postID: "p2", pinned: true)
        let posts = store.postsState(for: "chan-1").posts
        XCTAssertEqual(posts.map(\.id), ["p1", "p2"], "order is restored, not just the flags")
        XCTAssertEqual(posts.first?.pinnedAt, pinDate)
        XCTAssertEqual(posts.last?.isPinned, false)
        XCTAssertEqual(store.actionError, "Only the channel owner can pin an announcement.")
    }

    @MainActor
    func testUnpinClearsThePinAndTakesTheRefreshedServerOrder() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "Mine", isOwner: true, version: 1)
        let store = await seededStore(fake, channel: channel)
        let pinDate = Date(timeIntervalSince1970: 1_767_000_000)
        let pinned = ChannelPost(id: "p1", channelID: "chan-1", text: "Was pinned", pinnedAt: pinDate)
        let newer = ChannelPost(id: "p2", channelID: "chan-1", text: "Newer")
        fake.postsPages["chan-1|"] = ChannelPostsPage(items: [pinned, newer], nextCursor: nil)
        await store.refreshPosts("chan-1")

        // After the unpin the server's list is newest-first again.
        let unpinned = ChannelPost(id: "p1", channelID: "chan-1", text: "Was pinned")
        fake.postsPages["chan-1|"] = ChannelPostsPage(items: [newer, unpinned], nextCursor: nil)
        fake.pinResult = unpinned
        await store.setPinned(channelID: "chan-1", postID: "p1", pinned: false)
        XCTAssertEqual(fake.unpinCalls, 1)
        let posts = store.postsState(for: "chan-1").posts
        XCTAssertEqual(posts.map(\.id), ["p2", "p1"])
        XCTAssertTrue(posts.allSatisfy { !$0.isPinned })
    }

    @MainActor
    func testRecordViewCountsOncePerSessionAndAppliesTheOwnerCount() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "Mine", isOwner: true, version: 1)
        let store = await seededStore(fake, channel: channel)
        let post = ChannelPost(id: "p1", channelID: "chan-1", text: "Hello", viewCount: 4)
        fake.postsPages["chan-1|"] = ChannelPostsPage(items: [post], nextCursor: nil)
        await store.refreshPosts("chan-1")

        fake.viewResult = ChannelMessageViewResult(
            channelId: "chan-1", messageId: "p1", viewed: true, counted: true, viewCount: 5
        )
        await store.recordView(channelID: "chan-1", postID: "p1")
        await store.recordView(channelID: "chan-1", postID: "p1")
        XCTAssertEqual(fake.viewCalls, 1, "one view request per announcement per session")
        XCTAssertEqual(store.postsState(for: "chan-1").posts.first?.viewCount, 5)

        // A view the server did not count leaves the displayed count alone.
        let other = ChannelPost(id: "p2", channelID: "chan-1", text: "Second", viewCount: 2)
        fake.postsPages["chan-1|"] = ChannelPostsPage(items: [post, other], nextCursor: nil)
        await store.refreshPosts("chan-1")
        fake.viewResult = ChannelMessageViewResult(
            channelId: "chan-1", messageId: "p2", viewed: true, counted: false, viewCount: 2
        )
        await store.recordView(channelID: "chan-1", postID: "p2")
        XCTAssertEqual(store.postsState(for: "chan-1").posts.first { $0.id == "p2" }?.viewCount, 2)
    }

    @MainActor
    func testRecordViewFailureIsSilent() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "News", isFollowing: true, version: 1)
        let store = await seededStore(fake, channel: channel)
        let post = ChannelPost(id: "p1", channelID: "chan-1", text: "Hello")
        fake.postsPages["chan-1|"] = ChannelPostsPage(items: [post], nextCursor: nil)
        await store.refreshPosts("chan-1")

        fake.viewError = .rejected(500, "INTERNAL")
        await store.recordView(channelID: "chan-1", postID: "p1")
        XCTAssertEqual(fake.viewCalls, 1)
        XCTAssertNil(store.actionError, "a failed view record must never surface an error")
        XCTAssertNil(store.postsState(for: "chan-1").posts.first?.viewCount)
    }

    // MARK: - Notification preference (server PR #669 contract)

    @MainActor
    func testNotificationLevelUpdateSendsOnlyTheLevelAndTakesTheServerAnswer() async {
        let fake = FakeChannelsRepository()
        let preference = ChannelNotificationPreference(channelId: "chan-1", level: .all, muted: false)
        let channel = BroadcastChannel(id: "chan-1", title: "News", isFollowing: true,
                                       notificationPreference: preference, version: 1)
        let store = await seededStore(fake, channel: channel)
        fake.notificationResult = ChannelNotificationPreference(channelId: "chan-1", level: .highlights, muted: false)
        await store.updateNotificationPreference(channelID: "chan-1", level: .highlights)
        XCTAssertEqual(fake.notificationUpdateCalls, 1)
        // Partial update: the level went out, muted was not restated.
        XCTAssertEqual(fake.lastNotificationLevel, .highlights)
        XCTAssertEqual(fake.lastNotificationMuted, nil)
        XCTAssertEqual(store.channel(id: "chan-1")?.notificationPreference, fake.notificationResult)
        XCTAssertNil(store.actionError)
    }

    @MainActor
    func testNotificationMuteSendsOnlyMutedAndKeepsTheLevel() async {
        let fake = FakeChannelsRepository()
        let preference = ChannelNotificationPreference(channelId: "chan-1", level: .highlights, muted: false)
        let channel = BroadcastChannel(id: "chan-1", title: "News", isFollowing: true,
                                       notificationPreference: preference, version: 1)
        let store = await seededStore(fake, channel: channel)
        fake.notificationResult = ChannelNotificationPreference(channelId: "chan-1", level: .highlights, muted: true)
        await store.updateNotificationPreference(channelID: "chan-1", muted: true)
        XCTAssertEqual(fake.lastNotificationLevel, nil)
        XCTAssertEqual(fake.lastNotificationMuted, true)
        // Muting silences; unmuting later restores this same level.
        XCTAssertEqual(store.channel(id: "chan-1")?.notificationPreference?.level, .highlights)
        XCTAssertEqual(store.channel(id: "chan-1")?.notificationPreference?.muted, true)
    }

    @MainActor
    func testNotificationUpdateFailureRollsBackToThePreviousPreference() async {
        let fake = FakeChannelsRepository()
        let preference = ChannelNotificationPreference(channelId: "chan-1", level: .all, muted: false)
        let channel = BroadcastChannel(id: "chan-1", title: "News", isFollowing: true,
                                       notificationPreference: preference, version: 1)
        let store = await seededStore(fake, channel: channel)
        fake.notificationError = .rejected(403, "FORBIDDEN")
        await store.updateNotificationPreference(channelID: "chan-1", level: .none)
        XCTAssertEqual(store.channel(id: "chan-1")?.notificationPreference, preference)
        XCTAssertEqual(store.actionError, "Only followers can set notifications for this channel.")
    }

    @MainActor
    func testNotificationUpdateIsRefusedForOwnerNonFollowerAndMissingPreference() async {
        let fake = FakeChannelsRepository()
        fake.notificationResult = ChannelNotificationPreference(channelId: "chan-1", level: .none, muted: false)
        let preference = ChannelNotificationPreference(channelId: "chan-1", level: .all, muted: false)

        let owner = BroadcastChannel(id: "chan-1", title: "Mine", isOwner: true,
                                     notificationPreference: preference, version: 1)
        let ownerStore = await seededStore(fake, channel: owner)
        await ownerStore.updateNotificationPreference(channelID: "chan-1", level: .none)

        let stranger = BroadcastChannel(id: "chan-1", title: "News", isFollowing: false,
                                        notificationPreference: preference, version: 1)
        let strangerStore = await seededStore(fake, channel: stranger)
        await strangerStore.updateNotificationPreference(channelID: "chan-1", muted: true)

        let noPreference = BroadcastChannel(id: "chan-1", title: "News", isFollowing: true, version: 1)
        let noPrefStore = await seededStore(fake, channel: noPreference)
        await noPrefStore.updateNotificationPreference(channelID: "chan-1", level: .none)

        XCTAssertEqual(fake.notificationUpdateCalls, 0)
    }

    @MainActor
    func testUnfollowClearsThePreferenceAndFailedUnfollowRestoresIt() async {
        let fake = FakeChannelsRepository()
        let preference = ChannelNotificationPreference(channelId: "chan-1", level: .highlights, muted: true)
        let channel = BroadcastChannel(id: "chan-1", title: "News", followerCount: 42, isFollowing: true,
                                       notificationPreference: preference, version: 1)
        let store = await seededStore(fake, channel: channel)

        fake.followError = .rejected(500, "INTERNAL")
        await store.toggleFollow(channel)
        XCTAssertEqual(store.channel(id: "chan-1")?.isFollowing, true)
        XCTAssertEqual(store.channel(id: "chan-1")?.notificationPreference, preference)

        fake.followError = nil
        fake.followResult = ChannelFollowState(channelId: "chan-1", followed: false, followerCount: 41)
        await store.toggleFollow(store.channel(id: "chan-1")!)
        XCTAssertEqual(store.channel(id: "chan-1")?.isFollowing, false)
        XCTAssertNil(store.channel(id: "chan-1")?.notificationPreference)
    }

    @MainActor
    func testFollowAppliesThePreferenceTheServerRestates() async {
        let fake = FakeChannelsRepository()
        let channel = BroadcastChannel(id: "chan-1", title: "News", followerCount: 42, version: 1)
        let store = await seededStore(fake, channel: channel)
        let preference = ChannelNotificationPreference(channelId: "chan-1", level: .all, muted: false)
        fake.followResult = ChannelFollowState(
            channelId: "chan-1", followed: true, followerCount: 43, notificationPreference: preference
        )
        await store.toggleFollow(channel)
        XCTAssertEqual(store.channel(id: "chan-1")?.notificationPreference, preference)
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
    var postMediaResult: ChannelPost?
    var postMediaError: APIError?
    var postMediaCalls = 0
    var lastPostMediaCaption: String?
    var lastPostMedia: ChannelMediaAttachment?
    var uploadResult: ChannelMediaAttachment?
    var uploadError: APIError?
    var uploadCalls = 0
    var attachQueue: [Result<ChannelPollUpdate, APIError>] = []
    var attachCalls = 0
    var reactionResult: ChannelPost?
    var reactionError: APIError?
    var voteResult: ChannelPollUpdate?
    var voteError: APIError?
    var voteCalls = 0
    var cancelResult: ChannelPollUpdate?
    var cancelError: APIError?
    var lastCancelVersion: Int?
    var pinResult: ChannelPost?
    var pinError: APIError?
    var pinCalls = 0
    var unpinCalls = 0
    var viewResult: ChannelMessageViewResult?
    var viewError: APIError?
    var viewCalls = 0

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

    var notificationResult: ChannelNotificationPreference?
    var notificationError: APIError?
    var notificationUpdateCalls = 0
    var lastNotificationLevel: ChannelNotificationLevel?
    var lastNotificationMuted: Bool?

    func notificationPreference(channelID: String) async throws -> ChannelNotificationPreference {
        if let notificationError { throw notificationError }
        guard let notificationResult else { throw APIError.invalidResponse }
        return notificationResult
    }

    func updateNotificationPreference(channelID: String, level: ChannelNotificationLevel?, muted: Bool?) async throws -> ChannelNotificationPreference {
        notificationUpdateCalls += 1
        lastNotificationLevel = level
        lastNotificationMuted = muted
        if let notificationError { throw notificationError }
        guard let notificationResult else { throw APIError.invalidResponse }
        return notificationResult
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

    func postMedia(channelID: String, caption: String, media: ChannelMediaAttachment) async throws -> ChannelPost {
        postMediaCalls += 1
        lastPostMediaCaption = caption
        lastPostMedia = media
        if let postMediaError { throw postMediaError }
        guard let postMediaResult else { throw APIError.invalidResponse }
        return postMediaResult
    }

    func uploadMedia(_ prepared: PreparedMedia, kind: ChannelMediaKind) async throws -> ChannelMediaAttachment {
        uploadCalls += 1
        if let uploadError { throw uploadError }
        guard let uploadResult else { throw APIError.invalidResponse }
        return uploadResult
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
        voteCalls += 1
        if let voteError { throw voteError }
        guard let voteResult else { throw APIError.invalidResponse }
        return voteResult
    }

    func cancelPoll(channelID: String, postID: String, expectedVersion: Int) async throws -> ChannelPollUpdate {
        lastCancelVersion = expectedVersion
        if let cancelError { throw cancelError }
        guard let cancelResult else { throw APIError.invalidResponse }
        return cancelResult
    }

    func pinMessage(channelID: String, postID: String) async throws -> ChannelPost {
        pinCalls += 1
        if let pinError { throw pinError }
        guard let pinResult else { throw APIError.invalidResponse }
        return pinResult
    }

    func unpinMessage(channelID: String, postID: String) async throws -> ChannelPost {
        unpinCalls += 1
        if let pinError { throw pinError }
        guard let pinResult else { throw APIError.invalidResponse }
        return pinResult
    }

    func recordView(channelID: String, postID: String) async throws -> ChannelMessageViewResult {
        viewCalls += 1
        if let viewError { throw viewError }
        guard let viewResult else { throw APIError.invalidResponse }
        return viewResult
    }
}

final class ChannelSheetPolicyTests: XCTestCase {
    func testEditorDirtyOnlyForRealChanges() {
        XCTAssertFalse(ChannelSheetPolicy.editorDirty(title: " News ", description: "", originalTitle: "News", originalDescription: "  "))
        XCTAssertTrue(ChannelSheetPolicy.editorDirty(title: "News!", description: "", originalTitle: "News", originalDescription: ""))
        XCTAssertTrue(ChannelSheetPolicy.editorDirty(title: "", description: "About", originalTitle: "", originalDescription: ""))
        XCTAssertFalse(ChannelSheetPolicy.editorDirty(title: "  ", description: "\n", originalTitle: "", originalDescription: ""))
    }

    func testComposerDirtyOnlyForContent() {
        XCTAssertFalse(ChannelSheetPolicy.composerDirty(text: " ", pollOptions: ["", "  "]))
        XCTAssertTrue(ChannelSheetPolicy.composerDirty(text: "Hello", pollOptions: ["", ""]))
        XCTAssertTrue(ChannelSheetPolicy.composerDirty(text: "", pollOptions: ["", "Yes"]))
        // A picked media item with an empty caption is still a draft
        // worth protecting from a swipe-dismiss.
        XCTAssertTrue(ChannelSheetPolicy.composerDirty(text: "", pollOptions: ["", ""], hasMedia: true))
    }
}

// MARK: - Notification preference repository, over a stub transport

/// Pins the real request shapes for the PR #669 preference endpoints:
/// GET and PUT on /v1/channels/:id/notification-preference, the PUT a
/// partial update that sends only the field being changed. No network
/// leaves the process.
final class ChannelNotificationRepositoryTests: XCTestCase {
    override func tearDown() {
        ChannelNotifyRouterProtocol.handler = nil
        ChannelNotifyRouterProtocol.requests = []
        super.tearDown()
    }

    private func makeSignedInRepository() async throws -> GreenfieldChannelsRepository {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ChannelNotifyRouterProtocol.self]
        let client = GreenfieldClient(
            baseURL: URL(string: "https://chan-notify-\(UUID().uuidString.prefix(8)).modula.test")!,
            transport: URLSession(configuration: configuration)
        )
        _ = try await client.signIn(email: "owner@modula.test", password: "unused-sign-in-password")
        return GreenfieldChannelsRepository(client: client)
    }

    private static var tokens: String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let access = formatter.string(from: Date().addingTimeInterval(900))
        let refresh = formatter.string(from: Date().addingTimeInterval(86_400))
        return #"{"ok":true,"data":{"accessToken":"access-1","refreshToken":"refresh-1","sessionId":"s","accessExpiresAt":"\#(access)","refreshExpiresAt":"\#(refresh)"}}"#
    }

    private static let me = #"{"ok":true,"data":{"accountId":"acct-1","primaryHandle":"me","status":"active","email":"owner@modula.test"}}"#

    func testGetNotificationPreferenceRequestAndDecoding() async throws {
        ChannelNotifyRouterProtocol.handler = { request in
            switch (request.httpMethod ?? "", request.url?.path ?? "") {
            case ("POST", "/v1/sessions"): return (200, Self.tokens)
            case ("GET", "/v1/accounts/me"): return (200, Self.me)
            case ("GET", "/v1/channels/chan-1/notification-preference"):
                return (200, #"{"ok":true,"data":{"channelId":"chan-1","level":"highlights","muted":false}}"#)
            default: return (404, #"{"ok":false,"error":{"code":"NOT_FOUND","message":"no route"}}"#)
            }
        }
        let repository = try await makeSignedInRepository()
        let preference = try await repository.notificationPreference(channelID: "chan-1")
        XCTAssertEqual(preference, ChannelNotificationPreference(channelId: "chan-1", level: .highlights, muted: false))
        let get = ChannelNotifyRouterProtocol.requests.first { $0.method == "GET" && $0.path.hasSuffix("notification-preference") }
        XCTAssertNotNil(get)
        XCTAssertTrue(get?.authorization.hasPrefix("Bearer ") ?? false)
    }

    func testPutNotificationPreferenceIsAPartialUpdate() async throws {
        nonisolated(unsafe) var putBodies: [JSONValue] = []
        ChannelNotifyRouterProtocol.handler = { request in
            switch (request.httpMethod ?? "", request.url?.path ?? "") {
            case ("POST", "/v1/sessions"): return (200, Self.tokens)
            case ("GET", "/v1/accounts/me"): return (200, Self.me)
            case ("PUT", "/v1/channels/chan-1/notification-preference"):
                if let body = channelNotifyBodyJSON(request) { putBodies.append(body) }
                return (200, #"{"ok":true,"data":{"channelId":"chan-1","level":"highlights","muted":true}}"#)
            default: return (404, #"{"ok":false,"error":{"code":"NOT_FOUND","message":"no route"}}"#)
            }
        }
        let repository = try await makeSignedInRepository()

        let byLevel = try await repository.updateNotificationPreference(channelID: "chan-1", level: .highlights, muted: nil)
        XCTAssertEqual(byLevel.level, .highlights)
        XCTAssertEqual(putBodies.count, 1)
        XCTAssertEqual(putBodies.first?["level"]?.string, "highlights")
        XCTAssertNil(putBodies.first?["muted"], "a level change must not restate muted")

        let byMute = try await repository.updateNotificationPreference(channelID: "chan-1", level: nil, muted: true)
        XCTAssertEqual(byMute.muted, true)
        XCTAssertEqual(putBodies.count, 2)
        XCTAssertEqual(putBodies.last?["muted"]?.bool, true)
        XCTAssertNil(putBodies.last?["level"], "a mute toggle must not restate the level")

        // The static body builder the repository sends, pinned directly.
        XCTAssertEqual(
            GreenfieldChannelsRepository.notificationPreferenceUpdateBody(level: .none, muted: nil),
            ["level": .string("none")]
        )
        XCTAssertEqual(
            GreenfieldChannelsRepository.notificationPreferenceUpdateBody(level: nil, muted: false),
            ["muted": .bool(false)]
        )
    }
}

private final class ChannelNotifyRouterProtocol: URLProtocol, @unchecked Sendable {
    struct RecordedRequest {
        let method: String
        let path: String
        let authorization: String
    }

    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, String))?
    nonisolated(unsafe) static var requests: [RecordedRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.append(RecordedRequest(
            method: request.httpMethod ?? "",
            path: request.url?.path ?? "",
            authorization: request.value(forHTTPHeaderField: "Authorization") ?? ""
        ))
        let (status, body) = Self.handler?(request) ?? (500, "{}")
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private func channelNotifyBodyJSON(_ request: URLRequest) -> JSONValue? {
    var data = request.httpBody
    if data == nil, let stream = request.httpBodyStream {
        stream.open(); defer { stream.close() }
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&chunk, maxLength: chunk.count)
            if n <= 0 { break }
            buffer.append(chunk, count: n)
        }
        data = buffer
    }
    return data.flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
}


// MARK: - Pin / view repository requests, against a stub transport

/// Records method + path + body length and answers from a handler, so the
/// pin / unpin / view request shapes are pinned down without a network.
private final class ChannelPinViewRouter: URLProtocol, @unchecked Sendable {
    struct Recorded: Sendable {
        let method: String
        let path: String
        let bodyBytes: Int
    }

    nonisolated(unsafe) static var handler: (@Sendable (String, String) -> (Int, String))?
    nonisolated(unsafe) static var log: [Recorded] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let method = request.httpMethod ?? "GET"
        let path = request.url?.path ?? ""
        Self.log.append(Recorded(method: method, path: path, bodyBytes: Self.bodyData(request).count))
        let (status, json) = Self.handler?(method, path) ?? (404, #"{"ok":false,"error":{"code":"NOT_FOUND"}}"#)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func bodyData(_ request: URLRequest) -> Data {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
        }
        return data
    }
}

final class ChannelsPinViewRepositoryTests: XCTestCase {
    private static func tokens() -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let access = f.string(from: Date().addingTimeInterval(15 * 60))
        let refresh = f.string(from: Date().addingTimeInterval(30 * 86_400))
        return #"{"ok":true,"data":{"accessToken":"access-1","refreshToken":"refresh-1","sessionId":"s","accessExpiresAt":"\#(access)","refreshExpiresAt":"\#(refresh)"}}"#
    }

    private static let me = #"{"ok":true,"data":{"accountId":"acct-1","primaryHandle":"me","status":"active"}}"#
    private static let pinPath = "/v1/channels/chan-1/messages/p1/pin"
    private static let viewPath = "/v1/channels/chan-1/messages/p1/view"

    override func setUp() {
        super.setUp()
        ChannelPinViewRouter.log = []
        ChannelPinViewRouter.handler = { method, path in
            switch (method, path) {
            case ("POST", "/v1/sessions"): return (201, Self.tokens())
            case ("GET", "/v1/accounts/me"): return (200, Self.me)
            case ("POST", Self.pinPath):
                return (200, #"{"ok":true,"data":{"id":"p1","channelId":"chan-1","kind":"text","text":"Hi","pinnedAt":"2026-12-25T10:30:00Z","viewCount":7}}"#)
            case ("DELETE", Self.pinPath):
                return (200, #"{"ok":true,"data":{"id":"p1","channelId":"chan-1","kind":"text","text":"Hi","pinnedAt":null,"viewCount":7}}"#)
            case ("POST", Self.viewPath):
                return (200, #"{"ok":true,"data":{"channelId":"chan-1","messageId":"p1","viewed":true,"counted":true,"viewCount":7}}"#)
            default: return (404, #"{"ok":false,"error":{"code":"NOT_FOUND"}}"#)
            }
        }
    }

    override func tearDown() {
        ChannelPinViewRouter.handler = nil
        ChannelPinViewRouter.log = []
        super.tearDown()
    }

    private func makeRepository() async throws -> GreenfieldChannelsRepository {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ChannelPinViewRouter.self]
        let client = GreenfieldClient(
            baseURL: URL(string: "https://pinview-\(UUID().uuidString.prefix(8)).modula.test")!,
            transport: URLSession(configuration: config)
        )
        _ = try await client.signIn(email: "a@b.c", password: "pw")
        return GreenfieldChannelsRepository(client: client)
    }

    private func recorded(_ method: String, _ path: String) -> ChannelPinViewRouter.Recorded? {
        ChannelPinViewRouter.log.first { $0.method == method && $0.path == path }
    }

    func testPinRequestShapeAndDecoding() async throws {
        let repository = try await makeRepository()
        let post = try await repository.pinMessage(channelID: "chan-1", postID: "p1")
        XCTAssertEqual(post.isPinned, true)
        XCTAssertNotNil(post.pinnedAt)
        XCTAssertEqual(post.viewCount, 7)
        let request = recorded("POST", Self.pinPath)
        XCTAssertNotNil(request)
        XCTAssertEqual(request?.bodyBytes, 0, "pin sends no body")
    }

    func testUnpinRequestShapeAndDecoding() async throws {
        let repository = try await makeRepository()
        let post = try await repository.unpinMessage(channelID: "chan-1", postID: "p1")
        XCTAssertEqual(post.isPinned, false)
        XCTAssertNil(post.pinnedAt)
        let request = recorded("DELETE", Self.pinPath)
        XCTAssertNotNil(request)
        XCTAssertEqual(request?.bodyBytes, 0, "unpin sends no body")
    }

    func testRecordViewRequestShapeAndDecoding() async throws {
        let repository = try await makeRepository()
        let result = try await repository.recordView(channelID: "chan-1", postID: "p1")
        XCTAssertEqual(result.channelId, "chan-1")
        XCTAssertEqual(result.messageId, "p1")
        XCTAssertEqual(result.viewed, true)
        XCTAssertEqual(result.counted, true)
        XCTAssertEqual(result.viewCount, 7)
        let request = recorded("POST", Self.viewPath)
        XCTAssertNotNil(request)
        XCTAssertEqual(request?.bodyBytes, 0, "recording a view sends no body")
    }
}
