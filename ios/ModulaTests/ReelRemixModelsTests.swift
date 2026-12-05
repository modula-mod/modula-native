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
        let value: JSONValue = .object([
            "id": .string("side-by-side"),
            "title": .string("Side by side"),
            "detail": .string("You and the original, on screen together."),
            "kind": .string("duet"),
            "slotCount": .number(2),
            "suggestedDurationSeconds": .number(30),
            "captionPrompt": .string("React to this in real time"),
            "musicHint": .string("Use the original audio"),
        ])
        let template = ReelTemplate.decode(from: value)
        XCTAssertEqual(template?.id, "side-by-side")
        XCTAssertEqual(template?.kind, .duet)
        XCTAssertEqual(template?.slotCount, 2)
        XCTAssertNil(ReelTemplate.decode(from: .object(["title": .string("No id")])))
    }
}
