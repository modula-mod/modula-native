import XCTest
@testable import Modula

// P7 Reels completion — pure-logic tests for the new models.
final class ReelRemixModelsTests: XCTestCase {
    private func sampleReel() -> Reel {
        Reel(
            id: "reel-1",
            postID: "post-1",
            creator: SocialAuthor(id: "creator-1", handle: "sophia.chen", displayName: "Sophia Chen", avatarURL: nil),
            media: nil,
            caption: "Original caption",
            audio: nil,
            posterColor: "#369CAA",
            engagement: PostEngagement(
                liked: false, saved: false, reposted: false, viewerReaction: nil,
                likeCount: 12, replyCount: 3, repostCount: 0, quoteCount: 0, reactionCount: 12
            ),
            createdAt: Date(timeIntervalSince1970: 1_784_000_000)
        )
    }

    func testAttributionLinesCreditTheCreator() {
        XCTAssertEqual(ReelRemixKind.duet.attributionLine(creatorHandle: "sophia.chen"), "Duet with @sophia.chen")
        XCTAssertEqual(ReelRemixKind.stitch.attributionLine(creatorHandle: "sophia.chen"), "Stitch with @sophia.chen")
        XCTAssertEqual(ReelRemixKind.remix.attributionLine(creatorHandle: "sophia.chen"), "Remix of @sophia.chen’s reel")
        XCTAssertEqual(ReelRemixKind.duet.attributionLine(creatorHandle: ""), "Duet with the creator")
    }

    func testBuiltInTemplatesCoverAllThreeKinds() {
        let kinds = Set(ReelTemplate.builtIn.map { $0.kind })
        XCTAssertEqual(kinds, Set(ReelRemixKind.allCases))
        XCTAssertTrue(ReelTemplate.builtIn.allSatisfy { $0.slotCount >= 1 && $0.suggestedDurationSeconds > 0 })
        XCTAssertEqual(ReelTemplate.builtIn.map { $0.id }.count, Set(ReelTemplate.builtIn.map { $0.id }).count)
    }

    func testDraftCaptionStartsWithAttribution() {
        var draft = ReelRemixDraft.fresh(source: sampleReel(), kind: .duet, template: nil)
        draft.caption = "My take"
        XCTAssertTrue(draft.attributionCaption.hasPrefix("Duet with @sophia.chen"))
        XCTAssertTrue(draft.attributionCaption.contains("My take"))
        XCTAssertEqual(draft.status, .draft)
        XCTAssertFalse(draft.serverLinked)
    }

    func testSeriesEpisodeNumbersAreOneBasedAndOrdered() {
        var series = ReelSeries(
            id: "series-1", title: "My series", detail: "", creatorID: "creator-1",
            reelIDs: ["reel-1", "reel-2", "reel-3"],
            createdAt: Date(), updatedAt: Date()
        )
        XCTAssertEqual(series.episodeNumber(of: "reel-1"), 1)
        XCTAssertEqual(series.episodeNumber(of: "reel-3"), 3)
        XCTAssertNil(series.episodeNumber(of: "reel-9"))
        XCTAssertEqual(series.label, "Series · 3 episodes")
        series.reelIDs = ["reel-1"]
        XCTAssertEqual(series.label, "Series · 1 episode")
    }

    func testRetentionCompletionRateAndQuartiles() {
        var snapshot = ReelRetentionSnapshot(
            reelID: "reel-1", views: 0, starts: 0, completions: 0,
            totalWatchSeconds: 0, dropOffQuarters: [0, 0, 0, 0]
        )
        XCTAssertEqual(snapshot.completionRate, 0)
        XCTAssertEqual(snapshot.averageWatchSeconds, 0)
        snapshot.starts = 10
        snapshot.completions = 4
        snapshot.views = 10
        snapshot.totalWatchSeconds = 150
        XCTAssertEqual(snapshot.completionRate, 0.4, accuracy: 0.001)
        XCTAssertEqual(snapshot.averageWatchSeconds, 15, accuracy: 0.001)
        XCTAssertEqual(snapshot.completionPercentLabel, "40%")
    }

    func testTemplateDecodesFromServerShape() {
        // Real sibling DTO shape (PR 366, migration 141): description,
        // clipCount / clipDurationsMs plus the native slotCount and
        // suggestedDurationSeconds aliases; no kind, caption prompt or music hint.
        let value: JSONValue = .object([
            "id": .string("side-by-side"),
            "title": .string("Side by side"),
            "description": .string("You and the original, on screen together."),
            "clipCount": .number(2),
            "clipDurationsMs": .array([.number(15000), .number(15000)]),
            "slotCount": .number(2),
            "suggestedDurationSeconds": .number(30),
        ])
        let template = ReelTemplate.decode(from: value)
        XCTAssertEqual(template?.id, "side-by-side")
        XCTAssertEqual(template?.detail, "You and the original, on screen together.")
        XCTAssertEqual(template?.kind, .remix)
        XCTAssertEqual(template?.slotCount, 2)
        XCTAssertEqual(template?.suggestedDurationSeconds, 30)
        XCTAssertNil(ReelTemplate.decode(from: .object(["title": .string("No id")])))
    }

    func testTemplateDerivesSlotsAndDurationFromClips() {
        // Without the native aliases, slots come from clipCount and the
        // duration from the clip durations (was: hardcoded 2 clips / 30s).
        let value: JSONValue = .object([
            "id": .string("countdown"),
            "title": .string("Countdown"),
            "clipCount": .number(3),
            "clipDurationsMs": .array([.number(5000), .number(5000), .number(5000)]),
        ])
        let template = ReelTemplate.decode(from: value)
        XCTAssertEqual(template?.slotCount, 3)
        XCTAssertEqual(template?.suggestedDurationSeconds, 15)
    }

    func testSeriesDecodesOwnerActorIdAndItems() {
        let value: JSONValue = .object([
            "id": .string("series-1"),
            "title": .string("My series"),
            "ownerActorId": .string("actor-1"),
            "items": .array([
                .object(["id": .string("reel-1")]),
                .object(["id": .string("reel-2")]),
            ]),
        ])
        let series = ReelSeries.decode(from: value)
        XCTAssertEqual(series?.creatorID, "actor-1")
        XCTAssertEqual(series?.reelIDs, ["reel-1", "reel-2"])
    }

    func testDraftTemplateResolvesServerSnapshot() {
        var draft = ReelRemixDraft.fresh(source: sampleReel(), kind: .remix, template: nil)
        let serverTemplate = ReelTemplate(
            id: "server-countdown", title: "Countdown", detail: "Server template",
            kind: .remix, slotCount: 3, suggestedDurationSeconds: 15,
            captionPrompt: "Wait for it", musicHint: ""
        )
        draft.templateSnapshot = serverTemplate
        XCTAssertEqual(draft.template?.id, "server-countdown")
        XCTAssertEqual(draft.template?.slotCount, 3)
    }

    @MainActor
    func testRecordWatchBucketsQuartilesAndCompletions() {
        let store = ReelRetentionStore()
        let reelID = "retention-test-\(UUID().uuidString)"
        store.recordStart(reelID: reelID)
        store.recordWatch(reelID: reelID, watchedSeconds: 3, fractionWatched: 0.1)
        store.recordWatch(reelID: reelID, watchedSeconds: 27, fractionWatched: 0.95)
        let snapshot = store.snapshot(for: reelID)
        XCTAssertEqual(snapshot.views, 1)
        XCTAssertEqual(snapshot.starts, 1)
        XCTAssertEqual(snapshot.dropOffQuarters, [1, 0, 0, 1])
        XCTAssertEqual(snapshot.completions, 1)
        XCTAssertEqual(snapshot.totalWatchSeconds, 30, accuracy: 0.001)
    }

    // MARK: - CM2 truth slice

    func testServerFailureMappingKeepsOutcomesDistinct() {
        XCTAssertEqual(ReelServerFailure.from(APIError.rejected(403, "FORBIDDEN")), .forbidden)
        XCTAssertEqual(ReelServerFailure.from(APIError.rejected(409, "CONFLICT")), .conflict)
        XCTAssertEqual(ReelServerFailure.from(APIError.rejected(400, "VALIDATION_FAILED")), .validation)
        XCTAssertEqual(ReelServerFailure.from(APIError.rejected(404, "NOT_FOUND")), .notFound)
        XCTAssertEqual(ReelServerFailure.from(APIError.routeNotFound), .unavailable)
        XCTAssertEqual(ReelServerFailure.from(APIError.unauthenticated), .unauthenticated)
        XCTAssertEqual(ReelServerFailure.from(APIError.rejected(500, "SERVER_UNAVAILABLE")), .server)
        XCTAssertEqual(ReelServerFailure.from(APIError.invalidResponse), .invalidResponse)
        XCTAssertEqual(ReelServerFailure.from(URLError(.notConnectedToInternet)), .offline)
        // Codes win over status, and only a call that never reached a live
        // route may become device-only storage.
        XCTAssertEqual(ReelServerFailure.from(APIError.rejected(403, "CONFLICT")), .conflict)
        XCTAssertTrue(ReelServerFailure.offline.allowsDeviceOnlyFallback)
        XCTAssertTrue(ReelServerFailure.unavailable.allowsDeviceOnlyFallback)
        for failure in [ReelServerFailure.forbidden, .conflict, .validation, .server, .unknown] {
            XCTAssertFalse(failure.allowsDeviceOnlyFallback)
        }
    }

    func testRemixSettingsDecodeIsStrict() {
        let value: JSONValue = .object([
            "reelId": .string("reel-1"),
            "allowDuet": .bool(true), "allowStitch": .bool(false), "allowRemix": .bool(true),
            "updatedAt": .null,
        ])
        let settings = ReelRemixSettings.decode(from: value, expectedReelID: "reel-1")
        XCTAssertEqual(settings, ReelRemixSettings(allowDuet: true, allowStitch: false, allowRemix: true))
        XCTAssertNil(ReelRemixSettings.decode(from: value, expectedReelID: "other-reel"))
        // A missing flag is not permission.
        XCTAssertNil(ReelRemixSettings.decode(
            from: .object(["allowDuet": .bool(true), "allowRemix": .bool(true)]),
            expectedReelID: "reel-1"
        ))
    }

    func testContinueFailsClosedAndStitchNeverHandsOff() {
        let allowed = ReelRemixSettingsState.loaded(
            ReelRemixSettings(allowDuet: true, allowStitch: true, allowRemix: false))
        XCTAssertTrue(allowed.canContinue(kind: .duet))
        XCTAssertFalse(allowed.canContinue(kind: .remix))
        // Even a creator who allows stitch cannot be stitched today: no clip
        // from the original is taken, and none is invented.
        XCTAssertFalse(allowed.canContinue(kind: .stitch))
        XCTAssertFalse(ReelRemixSettingsState.checking.canContinue(kind: .duet))
        XCTAssertFalse(ReelRemixSettingsState.failed(.offline).canContinue(kind: .duet))
        XCTAssertTrue(ReelRemixSettingsState.failed(.offline)
            .continueBlockReason(kind: .duet)?.contains("offline") == true)
    }

    func testTrialNotStartedIsVisibleOnTheDraft() {
        var draft = ReelRemixDraft.fresh(source: sampleReel(), kind: .duet, template: nil)
        draft.trial = true
        XCTAssertTrue(draft.outcomeNotes.isEmpty)
        draft.status = .published
        draft.serverLinked = true
        draft.trialState = .notStarted
        draft.trialFailure = .conflict
        XCTAssertTrue(draft.outcomeNotes.contains { $0.contains("Trial did not start") && $0.contains("conflicts") })
        draft.trialState = .notAttempted
        draft.trialFailure = nil
        draft.serverLinked = false
        draft.status = .serverPending
        draft.linkFailure = .forbidden
        XCTAssertEqual(draft.status.label, "Published — not linked")
        XCTAssertTrue(draft.outcomeNotes.contains { $0.contains("not linked") && $0.contains("did not allow") })
        XCTAssertTrue(draft.outcomeNotes.contains { $0.contains("Trial was not requested") })
        XCTAssertFalse(draft.outcomeNotes.joined().contains("pending"))
    }

    func testLocalSeriesIsDeviceOnlyAndServerSeriesIsConfirmed() {
        let decoded = ReelSeries.decode(from: .object([
            "id": .string("series-1"), "title": .string("Mine"),
        ]))
        XCTAssertEqual(decoded?.serverConfirmed, true)
        XCTAssertEqual(decoded?.storageLabel, "On the server")
        var local = ReelSeries(
            id: "local-1", title: "Local", detail: "", creatorID: "creator-1",
            reelIDs: [], createdAt: Date(), updatedAt: Date(), serverConfirmed: false)
        XCTAssertTrue(local.storageLabel.contains("will not sync"))
        local.serverConfirmed = nil
        XCTAssertTrue(local.storageLabel.contains("unknown"))
    }

    func testExplainersPromiseNoComposition() {
        XCTAssertTrue(ReelRemixKind.duet.explainer.contains("standalone"))
        XCTAssertTrue(ReelRemixKind.duet.explainer.contains("nothing plays side by side"))
        XCTAssertTrue(ReelRemixKind.stitch.explainer.contains("cannot be published today"))
        XCTAssertTrue(ReelRemixKind.remix.explainer.contains("not added to your video"))
    }

    func testDraftSavedBeforeCM2StillDecodes() throws {
        // No linkFailure / trialState / trialFailure keys.
        var draft = ReelRemixDraft.fresh(source: sampleReel(), kind: .remix, template: nil)
        draft.status = .published
        let data = try JSONEncoder().encode(draft)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "linkFailure")
        object.removeValue(forKey: "trialState")
        object.removeValue(forKey: "trialFailure")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(ReelRemixDraft.self, from: legacy)
        XCTAssertNil(decoded.linkFailure)
        XCTAssertTrue(decoded.outcomeNotes.contains { $0.contains("was not recorded") })
    }
}
