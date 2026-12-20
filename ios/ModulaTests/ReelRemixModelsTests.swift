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
        let kinds = Set(ReelTemplate.builtIn.compactMap { $0.declaredKind })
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
            "description": .string("A server idea."),
            "clipCount": .number(2),
            "clipDurationsMs": .array([.number(15000), .number(15000)]),
            "slotCount": .number(2),
            "suggestedDurationSeconds": .number(30),
        ])
        let template = ReelTemplate.decode(from: value)
        XCTAssertEqual(template?.id, "side-by-side")
        XCTAssertEqual(template?.detail, "A server idea.")
        XCTAssertNil(template?.declaredKind)
        XCTAssertEqual(template?.slotCount, 2)
        XCTAssertEqual(template?.suggestedDurationSeconds, 30)
        XCTAssertNil(ReelTemplate.decode(from: .object(["title": .string("No id")])))
    }

    func testTemplateUsesDeclaredSlotsAndDuration() {
        // Without the native aliases, slots come from clipCount and the
        // duration from the clip durations (was: hardcoded 2 clips / 30s).
        let value: JSONValue = .object([
            "id": .string("countdown"),
            "title": .string("Countdown"),
            "clipCount": .number(3),
            "clipDurationsMs": .array([.number(5000), .number(5000), .number(5000)]),
            "slotCount": .number(3), "suggestedDurationSeconds": .number(15),
            "description": .null,
        ])
        let template = ReelTemplate.decode(from: value)
        XCTAssertEqual(template?.slotCount, 3)
        XCTAssertEqual(template?.suggestedDurationSeconds, 15)
    }

    func testSeriesDecodesOwnerActorIdAndItems() {
        let value: JSONValue = .object([
            "id": .string("series-1"),
            "title": .string("My series"),
            "ownerActorId": .string("actor-1"), "description": .null,
            "reelIds": .array([.string("reel-1"), .string("reel-2")]),
            "createdAt": .string("2026-12-12T10:00:00.000Z"),
            "updatedAt": .string("2026-12-12T10:00:00.000Z"),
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
        XCTAssertEqual(ReelServerFailure.from(APIError.rejected(500, "SERVER_ERROR")), .server)
        XCTAssertEqual(ReelServerFailure.from(APIError.invalidResponse), .invalidResponse)
        XCTAssertEqual(ReelServerFailure.from(URLError(.notConnectedToInternet)), .offline)
        // Codes win over status, and only a call that never reached a live
        // route may become device-only storage.
        XCTAssertEqual(ReelServerFailure.from(APIError.rejected(403, "CAPABILITY_DISABLED")), .unavailable)
        XCTAssertEqual(ReelServerFailure.from(APIError.rejected(429, "RATE_LIMITED")), .rateLimited)
        XCTAssertEqual(ReelServerFailure.from(APIError.rejected(400, "BAD_REQUEST")), .validation)
        XCTAssertEqual(ReelServerFailure.from(APIError.accountChanged), .accountChanged)
        // A reason-carrying refusal (#682: validated LIVE_ details.reason,
        // frozen top-level code) maps by the same code/status table as a
        // plain rejection; the Live reason is not remix copy.
        let liveReason = APIErrorReason(reason: "LIVE_MIN_FOLLOWERS", followers: nil, minFollowers: nil)
        XCTAssertEqual(ReelServerFailure.from(APIError.reasonRejected(403, "FORBIDDEN", liveReason)), .forbidden)
        let reasonServer = ReelServerFailure.from(APIError.reasonRejected(503, "SERVER_ERROR", liveReason))
        XCTAssertEqual(reasonServer, .server)
        XCTAssertTrue(reasonServer.mayHaveLanded)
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

    func testSettingsRequireMatchingReelID() {
        XCTAssertNil(ReelRemixSettings.decode(from: .object([
            "allowDuet": .bool(true), "allowStitch": .bool(true), "allowRemix": .bool(true)]),
            expectedReelID: "reel-1"))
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
        XCTAssertEqual(draft.status.label, "Published — link not confirmed")
        XCTAssertTrue(draft.outcomeNotes.contains { $0.contains("not linked") && $0.contains("did not allow") })
        XCTAssertTrue(draft.outcomeNotes.contains { $0.contains("Trial was not requested") })
        XCTAssertFalse(draft.outcomeNotes.joined().contains("pending"))
    }

    func testLocalSeriesIsDeviceOnlyAndServerSeriesIsConfirmed() {
        let decoded = ReelSeries.decode(from: .object([
            "id": .string("series-1"), "title": .string("Mine"),
            "ownerActorId": .string("a1"), "description": .null, "reelIds": .array([]),
            "createdAt": .string("2026-12-12T10:00:00.000Z"),
            "updatedAt": .string("2026-12-12T10:00:00.000Z"),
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
    func testAccountScopeRejectsSwitchAndNewSession() {
        let a = GreenfieldClient.AccountBinding(accountID: "a", epoch: 1)
        let scope = ReelAccountScope(generation: 2, binding: a)
        XCTAssertTrue(scope.matches(generation: 2, binding: a))
        XCTAssertFalse(scope.matches(generation: 3, binding: a))
        XCTAssertFalse(scope.matches(generation: 2, binding: GreenfieldClient.AccountBinding(accountID: "b", epoch: 1)))
        XCTAssertFalse(scope.matches(generation: 2, binding: GreenfieldClient.AccountBinding(accountID: "a", epoch: 2)))
        XCTAssertFalse(scope.matches(generation: 2, binding: nil))
        XCTAssertFalse(ReelServerFailure.accountChanged.allowsDeviceOnlyFallback)
    }

    func testUnknownOutcomesNeverReadAsDefiniteFailure() {
        for code in [URLError.Code.timedOut, .networkConnectionLost] {
            let failure = ReelServerFailure.from(URLError(code))
            XCTAssertEqual(failure, .outcomeUnknown)
            XCTAssertTrue(failure.mayHaveLanded)
            XCTAssertFalse(failure.allowsDeviceOnlyFallback)
        }
        XCTAssertTrue(ReelServerFailure.server.mayHaveLanded)
        var draft = ReelRemixDraft.fresh(source: sampleReel(), kind: .duet, template: nil)
        draft.trial = true; draft.status = .serverPending
        draft.linkFailure = .outcomeUnknown; draft.trialState = .notAttempted
        XCTAssertTrue(draft.outcomeNotes.joined().contains("unknown"))
        XCTAssertFalse(draft.outcomeNotes.joined().contains("not linked to the original, because"))
        draft.status = .published; draft.serverLinked = true
        draft.trialState = .notStarted; draft.trialFailure = .outcomeUnknown
        XCTAssertTrue(draft.outcomeNotes.joined().contains("Whether the trial started is unknown"))
    }

    func testMalformedAndEmptyListsAreDistinct() {
        XCTAssertEqual(ReelTemplate.decodeList(from: .object(["items": .array([])])), [])
        XCTAssertNil(ReelTemplate.decodeList(from: .object([:])))
        XCTAssertNil(ReelTemplate.decodeList(from: .object(["items": .array([.object(["id": .string("x")])])])))
        XCTAssertEqual(ReelSeries.decodeList(from: .object(["items": .array([])])), [])
        XCTAssertNil(ReelSeries.decodeList(from: .object(["items": .array([.object(["id": .string("x"), "title": .string("X")])])])))
        // Built-ins promise no layout, clip or audio reuse.
        let copy = ReelTemplate.builtIn.map { "\($0.title) \($0.detail) \($0.musicHint)" }.joined()
        XCTAssertFalse(copy.contains("on screen together"))
        XCTAssertFalse(copy.contains("original audio"))
        XCTAssertFalse(copy.contains("plays first"))
    }

    func testSeriesReconciliationDropsDeletedAndResolvesLegacy() {
        func item(_ id: String, _ confirmed: Bool?) -> ReelSeries {
            ReelSeries(id: id, title: id, detail: "", creatorID: "a", reelIDs: [],
                       createdAt: Date(), updatedAt: Date(), serverConfirmed: confirmed)
        }
        let result = ReelSeries.reconciled(
            local: [item("gone", true), item("local", false), item("legacy", nil), item("kept", nil)],
            server: [item("kept", true)])
        XCTAssertEqual(Set(result.map(\.id)), ["local", "legacy", "kept"])
        XCTAssertEqual(result.first { $0.id == "legacy" }?.serverConfirmed, false)
        XCTAssertEqual(result.first { $0.id == "kept" }?.serverConfirmed, true)
    }

    func testPublishedAndCandidateDraftsAreImmutableAndTrialTimeIsHonest() {
        var draft = ReelRemixDraft.fresh(source: sampleReel(), kind: .duet, template: nil)
        XCTAssertFalse(draft.isImmutable)
        draft.linkCandidate = ReelLinkCandidate(
            postID: "post-9", caption: "My take", publishedAt: Date(),
            recordedAt: Date(), thumbnailURL: nil, duration: 12)
        XCTAssertTrue(draft.isImmutable)
        XCTAssertTrue(draft.outcomeNotes.joined().contains("Nothing is linked yet"))
        XCTAssertTrue(draft.outcomeNotes.joined().contains("Private or scheduled"))
        draft.linkCandidate = nil; draft.status = .published
        draft.serverLinked = true; draft.trial = true; draft.trialState = .started
        draft.trialStartedAt = Date(timeIntervalSince1970: 0)
        XCTAssertTrue(draft.isImmutable)
        XCTAssertTrue(draft.outcomeNotes(now: Date(timeIntervalSince1970: 90_000)).joined().contains("have passed"))
    }

    func testLinkCandidateIdentifiesThePublishedVideoAndExpires() throws {
        let recorded = Date(timeIntervalSince1970: 1_784_000_100)
        let candidate = ReelLinkCandidate(reel: sampleReel(), recordedAt: recorded)
        XCTAssertEqual(candidate.postID, "reel-1")
        XCTAssertEqual(candidate.caption, "Original caption")
        XCTAssertEqual(candidate.publishedAt, Date(timeIntervalSince1970: 1_784_000_000))
        XCTAssertFalse(candidate.isExpired(now: recorded.addingTimeInterval(24 * 60 * 60 - 1)))
        XCTAssertTrue(candidate.isExpired(now: recorded.addingTimeInterval(24 * 60 * 60)))
        XCTAssertFalse(ReelServerFailure.candidateExpired.mayHaveLanded)

        var draft = ReelRemixDraft.fresh(source: sampleReel(), kind: .duet, template: nil)
        draft.trial = true
        draft.linkCandidate = candidate
        let live = draft.outcomeNotes(now: recorded).joined(separator: " ")
        XCTAssertTrue(live.contains("Nothing is linked yet"))
        XCTAssertTrue(live.contains("not backdated"))
        let expired = draft.outcomeNotes(now: candidate.expiresAt).joined(separator: " ")
        XCTAssertTrue(expired.contains("confirmation window ended"))
        XCTAssertTrue(expired.contains("no longer be linked"))
        XCTAssertFalse(expired.contains("not backdated"))

        // The snapshot survives persistence, so identification does not
        // depend on the reel still being in the feed.
        let decoded = try JSONDecoder().decode(
            ReelRemixDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(decoded.linkCandidate, candidate)
    }

    // Finds 427/428: published provenance, server word only.
    func testProvenanceDecodesLegacyAndWindowShapes() {
        let legacy = ReelProvenance.decode(from: .object([
            "sourceReelId": .string("reel-0"), "kind": .string("duet"),
        ]), ownReelID: "reel-1")
        XCTAssertEqual(legacy?.label, "Duet · linked to the original reel")
        XCTAssertNil(legacy?.clipStartMs)
        let window = ReelProvenance.decode(from: .object([
            "sourceReelId": .string("reel-0"), "kind": .string("stitch"),
            "clipStartMs": .number(5_900), "clipEndMs": .number(72_000),
        ]), ownReelID: "reel-1")
        XCTAssertEqual(window?.label, "Stitch · original 0:05–1:12")
        XCTAssertTrue(window?.accessibilityLabel.contains("Opens the original reel") ?? false)
    }

    func testProvenanceRefusesWhatTheServerDidNotSay() {
        XCTAssertNil(ReelProvenance.decode(from: nil, ownReelID: "reel-1"))
        XCTAssertNil(ReelProvenance.decode(from: .object([
            "sourceReelId": .string("reel-1"), "kind": .string("remix"),
        ]), ownReelID: "reel-1"), "a reel is never its own original")
        XCTAssertNil(ReelProvenance.decode(from: .object([
            "sourceReelId": .string("reel-0"), "kind": .string("quote"),
        ]), ownReelID: "reel-1"))
        XCTAssertNil(ReelProvenance.decode(from: .object([
            "sourceReelId": .string("  "), "kind": .string("remix"),
        ]), ownReelID: "reel-1"))
        // A half or impossible window drops the window, not the credit.
        for bad: [String: JSONValue] in [
            ["clipStartMs": .number(5_000)],
            ["clipStartMs": .number(9_000), "clipEndMs": .number(9_000)],
            ["clipStartMs": .number(-1), "clipEndMs": .number(9_000)],
        ] {
            var fields: [String: JSONValue] = ["sourceReelId": .string("reel-0"), "kind": .string("stitch")]
            fields.merge(bad) { _, new in new }
            let decoded = ReelProvenance.decode(from: .object(fields), ownReelID: "reel-1")
            XCTAssertNotNil(decoded); XCTAssertNil(decoded?.clipStartMs); XCTAssertNil(decoded?.clipEndMs)
        }
        XCTAssertEqual(ReelProvenance.timestamp(ms: 3_723_999), "1:02:03")
    }

    func testReelDecoderCarriesProvenanceAndItsAbsence() {
        let base: [String: JSONValue] = [
            "id": .string("reel-1"), "caption": .string("Mine"),
        ]
        XCTAssertNil(ReelPayloadDecoder.reel(.object(base))?.provenance)
        var linked = base
        linked["remixOf"] = .object(["sourceReelId": .string("reel-0"), "kind": .string("remix")])
        let reel = ReelPayloadDecoder.reel(.object(linked))
        XCTAssertEqual(reel?.provenance?.sourceReelID, "reel-0")
        XCTAssertEqual(reel?.resolvingURLs { $0 }.provenance, reel?.provenance)
    }
}
