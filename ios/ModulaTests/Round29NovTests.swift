import UIKit
import XCTest
@testable import Modula

/// Round 29 Nov: Board packing/persistence, off-main comment media IO and other round fixes.
final class Round29NovTests: XCTestCase {
    // MARK: Board grid packer

    func testPackerPlacesSmallWidgetsSideBySideThenWraps() {
        let a = BoardWidget(id: "a", kind: .clock, size: .small)
        let b = BoardWidget(id: "b", kind: .notes, size: .small)
        let c = BoardWidget(id: "c", kind: .water, size: .medium)
        let packed = BoardGridPacker.pack([a, b, c])
        XCTAssertEqual(packed.slots["a"], .init(x: 0, y: 0, w: 2, h: 2))
        XCTAssertEqual(packed.slots["b"], .init(x: 2, y: 0, w: 2, h: 2))
        XCTAssertEqual(packed.slots["c"], .init(x: 0, y: 2, w: 4, h: 2))
        XCTAssertEqual(packed.rows, 4)
    }

    func testPackerBackfillsGapsLikeTheGreedySetVersion() {
        let tall = BoardWidget(id: "t", kind: .today, size: .tall)
        let small1 = BoardWidget(id: "s1", kind: .clock, size: .small)
        let small2 = BoardWidget(id: "s2", kind: .notes, size: .small)
        let packed = BoardGridPacker.pack([tall, small1, small2])
        XCTAssertEqual(packed.slots["t"], .init(x: 0, y: 0, w: 2, h: 4))
        XCTAssertEqual(packed.slots["s1"], .init(x: 2, y: 0, w: 2, h: 2))
        XCTAssertEqual(packed.slots["s2"], .init(x: 2, y: 2, w: 2, h: 2))
        XCTAssertEqual(packed.rows, 4)
    }

    func testPackerClampsWidgetsWiderThanTheGridInsteadOfTrapping() {
        let wide = BoardWidget(id: "w", kind: .water, size: .medium)
        let packed = BoardGridPacker.pack([wide], columns: 2)
        XCTAssertEqual(packed.slots["w"], .init(x: 0, y: 0, w: 2, h: 2))
    }

    func testPackerHandlesAnEmptyPage() {
        let packed = BoardGridPacker.pack([])
        XCTAssertTrue(packed.slots.isEmpty)
        XCTAssertEqual(packed.rows, 0)
    }

    // MARK: Comment media IO

    func testCommentMediaReadAndWriteRunOffTheMainActor() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("r29-\(UUID().uuidString).bin")
        let payload = Data((0..<4096).map { UInt8($0 & 0xFF) })
        await PostCommentsStore.writeOffMain(payload, to: url)
        let read = await PostCommentsStore.readOffMain(url)
        XCTAssertEqual(read, payload)
        try? FileManager.default.removeItem(at: url)
        let missing = await PostCommentsStore.readOffMain(url)
        XCTAssertNil(missing)
    }

    // MARK: Shared ISO-8601 parsing

    func testSharedISOParsingAcceptsFractionalAndPlainTimestamps() {
        let plain = GreenfieldTimestamp.parse("2026-11-29T19:47:00Z")
        let fractional = GreenfieldTimestamp.parse("2026-11-29T19:47:00.250Z")
        XCTAssertNotNil(plain)
        XCTAssertNotNil(fractional)
        XCTAssertEqual(fractional!.timeIntervalSince(plain!), 0.25, accuracy: 0.001)
        XCTAssertNil(GreenfieldTimestamp.parse("not a date"))
        XCTAssertNil(GreenfieldTimestamp.parse(nil))
        XCTAssertEqual(ModulaISODate.string(plain!), "2026-11-29T19:47:00Z")
    }

    // MARK: Story filters off the main actor

    @MainActor
    func testAsyncStoryFilterMatchesTheMainActorRenderAndThumbnailsCoverTheCatalog() async {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24), format: format).image { ctx in
            UIColor(red: 0.85, green: 0.12, blue: 0.2, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
        let untouched = await StoryFilterEngine.applyAsync("none", to: image)
        XCTAssertTrue(untouched === image)
        let zero = await StoryFilterEngine.applyAsync("bw", to: image, intensity: 0)
        XCTAssertTrue(zero === image)
        let mono = await StoryFilterEngine.applyAsync("bw", to: image)
        XCTAssertFalse(mono === image)
        XCTAssertEqual(mono.size, image.size)
        let ids = StoryFilter.catalog.map(\.id)
        let thumbs = await StoryFilterEngine.thumbnails(for: image, filterIDs: ids)
        XCTAssertEqual(Set(thumbs.keys), Set(ids))
    }

    // MARK: Board undo remove

    @MainActor
    func testBoardUndoRemovePutsTheWidgetBackInItsSlot() {
        let store = BoardStore.shared
        let saved = store.layout
        defer { store.mutate { $0 = saved }; store.flush(); store.clearUndo() }
        let a = BoardWidget(id: "r29-a", kind: .clock, size: .small)
        let b = BoardWidget(id: "r29-b", kind: .notes, size: .small)
        let c = BoardWidget(id: "r29-c", kind: .water, size: .small)
        store.mutate { $0.pages = [BoardPage(name: "Test", widgets: [a, b, c])] }

        store.remove("r29-b")
        XCTAssertNil(store.widget("r29-b"))
        XCTAssertEqual(store.lastRemoved?.widget.id, "r29-b")
        XCTAssertEqual(store.lastRemoved?.index, 1)

        XCTAssertTrue(store.undoRemove())
        XCTAssertEqual(store.layout.pages[0].widgets.map(\.id), ["r29-a", "r29-b", "r29-c"])
        XCTAssertNil(store.lastRemoved)
        XCTAssertFalse(store.undoRemove())
    }

    @MainActor
    func testBoardUndoFallsBackToTheFirstPageWhenThePageIsGone() {
        let store = BoardStore.shared
        let saved = store.layout
        defer { store.mutate { $0 = saved }; store.flush(); store.clearUndo() }
        let keep = BoardPage(name: "Keep", widgets: [])
        let gone = BoardPage(name: "Gone", widgets: [BoardWidget(id: "r29-x", kind: .quote, size: .medium)])
        store.mutate { $0.pages = [keep, gone] }
        store.remove("r29-x")
        store.mutate { $0.pages.removeAll { $0.name == "Gone" } }
        XCTAssertTrue(store.undoRemove())
        XCTAssertEqual(store.layout.pages.count, 1)
        XCTAssertEqual(store.layout.pages[0].widgets.map(\.id), ["r29-x"])
    }

    // MARK: Incoming chat screen effects

    func testIncomingScreenEffectsOnlyForFreshMessagesFromOthers() {
        let key = "chat.screenEffects"
        let previous = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key) }
        UserDefaults.standard.set(true, forKey: key)
        let now = Date()
        XCTAssertEqual(ChatScreenEffect.incoming(text: "Happy birthday!", isOwn: false, isDeleted: false, sentAt: now, now: now), .balloons)
        XCTAssertEqual(ChatScreenEffect.incoming(text: "well done 🎉", isOwn: false, isDeleted: false, sentAt: now.addingTimeInterval(-30), now: now), .confetti)
        XCTAssertNil(ChatScreenEffect.incoming(text: "Happy birthday!", isOwn: true, isDeleted: false, sentAt: now, now: now))
        XCTAssertNil(ChatScreenEffect.incoming(text: "Happy birthday!", isOwn: false, isDeleted: true, sentAt: now, now: now))
        XCTAssertNil(ChatScreenEffect.incoming(text: "Happy birthday!", isOwn: false, isDeleted: false, sentAt: now.addingTimeInterval(-600), now: now))
        XCTAssertNil(ChatScreenEffect.incoming(text: "see you later", isOwn: false, isDeleted: false, sentAt: now, now: now))
        UserDefaults.standard.set(false, forKey: key)
        XCTAssertNil(ChatScreenEffect.incoming(text: "Happy birthday!", isOwn: false, isDeleted: false, sentAt: now, now: now))
    }

    // MARK: Shared link detection

    func testSharedLinkDetectorFindsWebLinksAndMemoisesMisses() {
        XCTAssertEqual(ModulaLinkDetector.firstWebURL(in: "Read this https://modula.digital/notes today")?.host, "modula.digital")
        // Repeat render: same answer from the memo.
        XCTAssertEqual(ModulaLinkDetector.firstWebURL(in: "Read this https://modula.digital/notes today")?.host, "modula.digital")
        XCTAssertNil(ModulaLinkDetector.firstWebURL(in: "no links here"))
        XCTAssertNil(ModulaLinkDetector.firstWebURL(in: "no links here"))
        XCTAssertNil(ModulaLinkDetector.firstWebURL(in: "mail me at someone@example.com"))
        XCTAssertNil(ModulaLinkDetector.firstWebURL(in: ""))
        XCTAssertEqual(ComposerLinkDetector.firstURL(in: "see example.com")?.host, "example.com")
    }

    // MARK: Round 2 · story effects off the main actor

    @MainActor
    func testAsyncStoryEffectsRenderOffMainAndKeepIdentityUntouched() async {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32), format: format).image { ctx in
            UIColor(red: 0.3, green: 0.6, blue: 0.8, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        let none = await StoryFilterEngine.applyFXAsync(StoryFX(), to: image)
        XCTAssertTrue(none === image)
        var fx = StoryFX()
        fx[.vignette] = 1
        fx[.glow] = 0.5
        let rendered = await StoryFilterEngine.applyFXAsync(fx, to: image)
        XCTAssertFalse(rendered === image)
        XCTAssertEqual(rendered.size, image.size)
        // Sync and async paths share one implementation.
        XCTAssertEqual(StoryFilterEngine.applyFX(fx, to: image).size, rendered.size)
    }

    // MARK: Round 2 · wallpapers

    func testTimeOfDayWallpaperFollowsTheHour() {
        var cal = Calendar.current
        cal.timeZone = .current
        func at(_ hour: Int) -> Date { cal.date(bySettingHour: hour, minute: 10, second: 0, of: Date())! }
        XCTAssertEqual(MessagesWallpaperTheme.timeOfDay.natureKind(at: at(7)), .sunset)
        XCTAssertEqual(MessagesWallpaperTheme.timeOfDay.natureKind(at: at(12)), .waves)
        XCTAssertEqual(MessagesWallpaperTheme.timeOfDay.natureKind(at: at(22)), .aurora)
        XCTAssertEqual(MessagesWallpaperTheme.timeOfDay.natureKind(at: at(3)), .starry)
        XCTAssertEqual(MessagesWallpaperTheme.sakura.natureKind(), .sakura)
    }

    func testNatureSceneClockNoLongerWrapsHourly() {
        let date = Date(timeIntervalSinceReferenceDate: 3600 * 5 + 12)
        XCTAssertEqual(NatureWallpaperView.sceneTime(date), 3600 * 5 + 12, accuracy: 0.001)
        XCTAssertLessThan(NatureWallpaperView.sceneTime(Date()), 86_400)
    }

    // MARK: Round 2 · converter remembers its units

    func testConverterUnitPairDecodingIsValidated() {
        XCTAssertEqual(BoardConverterFace.unitsKey(widgetID: "w1", category: "weight"), "board.converter.w1.weight")
        XCTAssertEqual(BoardConverterFace.decodeUnits("2,0", count: 5)?.from, 2)
        XCTAssertEqual(BoardConverterFace.decodeUnits("2,0", count: 5)?.to, 0)
        XCTAssertNil(BoardConverterFace.decodeUnits("4,7", count: 5))
        XCTAssertNil(BoardConverterFace.decodeUnits("-1,0", count: 3))
        XCTAssertNil(BoardConverterFace.decodeUnits("x", count: 3))
        XCTAssertNil(BoardConverterFace.decodeUnits(nil, count: 3))
    }

    // MARK: Round 2 · Replay Effect

    @MainActor
    func testReplayEffectIsOfferedOnlyForTriggeringTextWithMotionOn() {
        let key = "chat.screenEffects"
        let previous = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key) }
        UserDefaults.standard.set(true, forKey: key)
        XCTAssertTrue(MessageEffectReplay.isOffered(text: "Congrats!! 🎉", reduceMotion: false))
        XCTAssertFalse(MessageEffectReplay.isOffered(text: "Congrats!! 🎉", reduceMotion: true))
        XCTAssertFalse(MessageEffectReplay.isOffered(text: "ok see you", reduceMotion: false))
        UserDefaults.standard.set(false, forKey: key)
        XCTAssertFalse(MessageEffectReplay.isOffered(text: "Congrats!! 🎉", reduceMotion: false))
    }

    // MARK: Round 2 · Modula Number share link

    func testModulaNumberShareLinkIsAlwaysValid() {
        XCTAssertEqual(ModulaNumberStore.shareLink(for: "12345678").absoluteString, "https://modula.digital/n/12345678")
        XCTAssertEqual(ModulaNumberStore.shareLink(for: "1234 5678").absoluteString, "https://modula.digital/n/12345678")
        XCTAssertEqual(ModulaNumberStore.shareLink(for: "(+44) 77-00").absoluteString, "https://modula.digital/n/+447700")
        XCTAssertEqual(ModulaNumberStore.shareLink(for: "").absoluteString, "https://modula.digital/n/")
    }

    // MARK: Round 2 · live video scrubbing

    @MainActor
    func testScrubbingWithoutAPlayerIsANoOpAndSeekEndsAScrub() {
        let controller = ModulaVideoPlaybackController()
        controller.scrub(to: 0.5)
        XCTAssertFalse(controller.isScrubbing)
        XCTAssertEqual(controller.progress, 0)
        controller.seek(to: 0.3)
        XCTAssertFalse(controller.isScrubbing)
        controller.release()
        XCTAssertEqual(controller.state, .idle)
    }

    // MARK: Round 2 · chat grouping across midnight

    func testBubblesDoNotJoinAcrossMidnight() {
        let cal = Calendar.current
        let midnight = cal.startOfDay(for: Date())
        func m(_ id: String, _ offset: TimeInterval) -> Message {
            Message(id: id, conversationID: "c", sender: MessagingFixtures.sophia, body: .text(id), sentAt: midnight.addingTimeInterval(offset),
                    delivery: .read, isOwn: false, localDraft: nil)
        }
        let acrossMidnight = [m("a", -120), m("b", 60)]
        XCTAssertEqual(MessageGroupPosition.resolve(index: 0, in: acrossMidnight), .single)
        XCTAssertEqual(MessageGroupPosition.resolve(index: 1, in: acrossMidnight), .single)
        let sameDay = [m("c", 600), m("d", 660)]
        XCTAssertEqual(MessageGroupPosition.resolve(index: 0, in: sameDay), .first)
        XCTAssertEqual(MessageGroupPosition.resolve(index: 1, in: sameDay), .last)
    }

    // MARK: Round 2 · call ringing pulse

    func testRingingPulseRingsAreStaggeredAndWrap() {
        let t = 100.0
        let phases = (0..<3).map { CallRingingPulse.phase(t, ring: $0) }
        for p in phases { XCTAssertTrue((0..<1).contains(p)) }
        XCTAssertEqual(Set(phases.map { ($0 * 1000).rounded() }).count, 3)
        XCTAssertEqual(CallRingingPulse.phase(t, ring: 0), CallRingingPulse.phase(t + 2.4, ring: 0), accuracy: 1e-9)
    }

    // MARK: Round 2 · missed calls segment

    func testRecentMissedCountOnlyCountsLastWeeksIncomingMisses() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let party = CallParty(id: "p", handle: "sophia", displayName: "Sophia", avatarURL: nil)
        func call(_ id: String, _ state: CallState, _ direction: CallDirection, daysAgo: Double) -> CallRecord {
            CallRecord(id: id, conversationID: "c", mediaKind: .audio, state: state, revision: 1, initiatorActorID: "a",
                       recipientActorID: "b", direction: direction, other: party, ringDeadlineAt: nil,
                       createdAt: now.addingTimeInterval(-daysAgo * 86_400))
        }
        let records = [call("1", .missed, .incoming, daysAgo: 1), call("2", .cancelled, .incoming, daysAgo: 6),
                       call("3", .missed, .outgoing, daysAgo: 1), call("4", .missed, .incoming, daysAgo: 9),
                       call("5", .ended, .incoming, daysAgo: 0)]
        XCTAssertEqual(CallCopy.recentMissedCount(records, now: now), 2)
        XCTAssertEqual(CallCopy.missedSegmentTitle(count: 0), "Missed")
        XCTAssertEqual(CallCopy.missedSegmentTitle(count: 2), "Missed · 2")
        XCTAssertEqual(CallCopy.missedSegmentTitle(count: 250), "Missed · 99")
    }

    // MARK: Round 2 · inline video links

    func testVideoLinksClassifyAsInlineVideo() {
        let url = URL(string: "https://cdn.example.com/clips/demo.MP4")!
        XCTAssertEqual(MessageInlineContent.classify(url), .video(url))
        XCTAssertEqual(MessageInlineContent.detect(in: "look \(url.absoluteString)", inlineMedia: true, linkPreviews: true), .video(url))
        XCTAssertEqual(MessageInlineContent.detect(in: "look \(url.absoluteString)", inlineMedia: false, linkPreviews: true), .link(url))
        XCTAssertNil(MessageInlineContent.detect(in: "look \(url.absoluteString)", inlineMedia: false, linkPreviews: false))
        XCTAssertEqual(MessageInlineContent.classify(URL(string: "https://example.com/a.png")!), .image(URL(string: "https://example.com/a.png")!))
    }

    // MARK: Round 2 · player pool releases pre-rolled items in the background

    @MainActor
    func testPlayerPoolReleasesPreparedItems() {
        let pool = ModulaPlayerPool.shared
        pool.prepare(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("round29-a.mp4"))
        XCTAssertGreaterThanOrEqual(pool.preparedCount, 1)
        pool.releasePrepared()
        XCTAssertEqual(pool.preparedCount, 0)
    }

    // MARK: Round 3 · video attachment tiles

    func testVideoTileDurationLabelAndSize() {
        XCTAssertNil(MessageInlineVideoTile.durationLabel(ms: nil))
        XCTAssertNil(MessageInlineVideoTile.durationLabel(ms: 0))
        XCTAssertEqual(MessageInlineVideoTile.durationLabel(ms: 42_400), "0:42")
        XCTAssertEqual(MessageInlineVideoTile.durationLabel(ms: 725_000), "12:05")
        XCTAssertEqual(MessageInlineVideoTile.durationLabel(ms: 3_723_000), "1:02:03")
        XCTAssertEqual(MessageInlineVideoTile.tileSize(aspect: nil), CGSize(width: 220, height: 150))
        XCTAssertEqual(MessageInlineVideoTile.tileSize(aspect: 9.0 / 16.0), CGSize(width: 150, height: 240))
        XCTAssertEqual(MessageInlineVideoTile.tileSize(aspect: 2), CGSize(width: 220, height: 110))
    }

    func testAttachmentTilesKeepEverythingTheMessageCarried() {
        let url = URL(string: "https://cdn.example.com/v.mp4")
        func a(_ id: String, _ kind: MessageAttachmentKind, _ url: URL?, w: Int? = nil, h: Int? = nil) -> MessageAttachment {
            MessageAttachment(id: id, kind: kind, mimeType: "", byteSize: 0, durationMs: nil, waveform: [], width: w, height: h, url: url)
        }
        let items = [a("1", .audio, url), a("2", .video, url, w: 1080, h: 1920), a("3", .image, nil), a("4", .image, url)]
        // 2026-12-14: a sealed blob has no URL yet and a file is not a
        // picture tile, so nothing is dropped for lacking one. Voice
        // notes never come through here; their player owns the bubble.
        XCTAssertEqual(MessageAttachmentTiles.visible(items).map(\.id), ["1", "2", "3", "4"])
        XCTAssertEqual(MessageAttachmentTiles.aspect(items[1])!, 0.5625, accuracy: 1e-6)
        XCTAssertNil(MessageAttachmentTiles.aspect(items[3]))
    }

    // MARK: Round 3 · call quality

    func testCallLinkQualityThresholds() {
        XCTAssertNil(CallLinkQuality.from(rttMs: nil, lossFraction: nil))
        XCTAssertEqual(CallLinkQuality.from(rttMs: 80, lossFraction: 0.01), .good)
        XCTAssertEqual(CallLinkQuality.from(rttMs: 320, lossFraction: nil), .fair)
        XCTAssertEqual(CallLinkQuality.from(rttMs: 90, lossFraction: 0.05), .fair)
        XCTAssertEqual(CallLinkQuality.from(rttMs: 700, lossFraction: 0), .poor)
        XCTAssertEqual(CallLinkQuality.from(rttMs: nil, lossFraction: 0.2), .poor)
        XCTAssertTrue(CallLinkQuality.poor < .good)
    }

    func testCallStatsSampleReadsNominatedPairAndAudioCounters() {
        let sample = CallStatsSample([
            (type: "candidate-pair", values: ["state": "failed" as NSString, "currentRoundTripTime": NSNumber(value: 2.0)]),
            (type: "candidate-pair", values: ["state": "succeeded" as NSString, "nominated": NSNumber(value: true),
                                              "currentRoundTripTime": NSNumber(value: 0.12)]),
            (type: "inbound-rtp", values: ["kind": "video" as NSString, "packetsLost": NSNumber(value: 99)]),
            (type: "inbound-rtp", values: ["kind": "audio" as NSString, "packetsLost": NSNumber(value: 3),
                                           "packetsReceived": NSNumber(value: 297)]),
        ])
        XCTAssertEqual(sample.rttMs ?? 0, 120, accuracy: 0.001)
        XCTAssertEqual(sample.audioLost, 3)
        XCTAssertEqual(sample.audioReceived, 297)
    }

    // MARK: Round 3 · call history summary

    func testCallHistorySummary() {
        let party = CallParty(id: "p", handle: "sophia", displayName: "Sophia", avatarURL: nil)
        func call(_ id: String, _ state: CallState, _ direction: CallDirection, ms: Int?) -> CallRecord {
            CallRecord(id: id, conversationID: "c", mediaKind: .audio, state: state, revision: 1, initiatorActorID: "a",
                       recipientActorID: "b", direction: direction, other: party, ringDeadlineAt: nil, durationMs: ms,
                       createdAt: Date(timeIntervalSince1970: 0))
        }
        XCTAssertEqual(CallCopy.historySummary([]), "")
        XCTAssertEqual(CallCopy.historySummary([call("1", .missed, .incoming, ms: nil)]), "1 call · 1 missed")
        XCTAssertEqual(CallCopy.historySummary([call("1", .ended, .outgoing, ms: 30_000)]), "1 call · 1 min talked")
        XCTAssertEqual(CallCopy.historySummary([call("1", .ended, .outgoing, ms: 10_000)]), "1 call · under a minute talked")
        XCTAssertEqual(CallCopy.historySummary([call("1", .ended, .outgoing, ms: 3_600_000), call("2", .ended, .incoming, ms: 300_000),
                                                call("3", .missed, .incoming, ms: nil)]), "3 calls · 1 h 5 min talked · 1 missed")
    }

    // MARK: Round 3 · video mute memory and quality

    func testVideoMutePreferenceFollowsLastChoice() {
        let defaults = UserDefaults(suiteName: "round29.mute.\(UUID().uuidString)")!
        XCTAssertEqual(ModulaVideoPlaybackController.mutePreference(defaults), ModulaPreferences.videoStartsMuted)
        defaults.set(false, forKey: "modula.video.lastMuted")
        XCTAssertFalse(ModulaVideoPlaybackController.mutePreference(defaults))
        defaults.set(true, forKey: "modula.video.lastMuted")
        XCTAssertTrue(ModulaVideoPlaybackController.mutePreference(defaults))
    }

    func testStreamPeakBitRateFollowsPlaybackQuality() {
        XCTAssertEqual(ModulaPlayerPool.peakBitRate(quality: .high, expensiveNetwork: true, dataSaver: false), 0)
        XCTAssertEqual(ModulaPlayerPool.peakBitRate(quality: .auto, expensiveNetwork: false, dataSaver: false), 0)
        XCTAssertEqual(ModulaPlayerPool.peakBitRate(quality: .auto, expensiveNetwork: true, dataSaver: false), 2_500_000)
        XCTAssertEqual(ModulaPlayerPool.peakBitRate(quality: .saver, expensiveNetwork: false, dataSaver: false), 800_000)
        XCTAssertEqual(ModulaPlayerPool.peakBitRate(quality: .high, expensiveNetwork: false, dataSaver: true), 800_000)
    }

    // MARK: Round 3 · jumbo emoji

    func testJumboEmojiSizing() {
        XCTAssertEqual(MessageJumboEmoji.pointSize(for: "👍"), 48)
        XCTAssertEqual(MessageJumboEmoji.pointSize(for: " ❤️🔥 "), 40)
        XCTAssertEqual(MessageJumboEmoji.pointSize(for: "👍🏽 🎉 👨‍👩‍👧"), 34)
        XCTAssertNil(MessageJumboEmoji.pointSize(for: "🎉🎉🎉🎉"))
        XCTAssertNil(MessageJumboEmoji.pointSize(for: "ok 👍"))
        XCTAssertNil(MessageJumboEmoji.pointSize(for: "1"))
        XCTAssertNil(MessageJumboEmoji.pointSize(for: "#"))
        XCTAssertNil(MessageJumboEmoji.pointSize(for: ""))
    }

    // MARK: Round 3 · longest call toast

    func testLongestCallNeedsAMinuteAndTwoEarlierCalls() {
        let sophia = CallParty(id: "s", handle: "sophia", displayName: "Sophia", avatarURL: nil)
        let marcus = CallParty(id: "m", handle: "marcus", displayName: "Marcus", avatarURL: nil)
        func call(_ id: String, _ who: CallParty, ms: Int?) -> CallRecord {
            CallRecord(id: id, conversationID: "c", mediaKind: .audio, state: .ended, revision: 1, initiatorActorID: "a",
                       recipientActorID: "b", direction: .outgoing, other: who, ringDeadlineAt: nil, durationMs: ms,
                       createdAt: Date(timeIntervalSince1970: 0))
        }
        let history = [call("1", sophia, ms: 120_000), call("2", sophia, ms: 300_000), call("3", marcus, ms: 9_000_000), call("4", sophia, ms: nil)]
        XCTAssertTrue(CallCopy.isLongestCall(durationMs: 301_000, with: "s", excluding: "new", in: history))
        XCTAssertFalse(CallCopy.isLongestCall(durationMs: 299_000, with: "s", excluding: "new", in: history))
        XCTAssertFalse(CallCopy.isLongestCall(durationMs: 59_000, with: "s", excluding: "new", in: [call("1", sophia, ms: 1_000), call("2", sophia, ms: 2_000)]))
        XCTAssertFalse(CallCopy.isLongestCall(durationMs: 600_000, with: "m", excluding: "new", in: history), "only one earlier call with Marcus")
        // The finished call itself is excluded even if it's already in the list.
        XCTAssertTrue(CallCopy.isLongestCall(durationMs: 400_000, with: "s", excluding: "5", in: history + [call("5", sophia, ms: 400_000)]))
    }

    // MARK: Finds 418/421 - disclosures, real controls, data usage

    func testDisclosuresDecodeOnlyWhenServerSaysBoth() {
        let both: JSONValue = .object(["id": .string("p1"),
            "disclosures": .object(["aiMade": .bool(true), "paidPartnership": .bool(true)])])
        let post = SocialPayloadDecoder.post(both)
        XCTAssertEqual(post?.disclosures?.labels, ["Made with AI", "Paid partnership"])
        XCTAssertEqual(post?.disclosures?.spoken, "Author declares: Made with AI, Paid partnership")
        // Absent is not false, and a half-sent object is dropped whole.
        XCTAssertNil(SocialPayloadDecoder.post(.object(["id": .string("p2")]))?.disclosures)
        XCTAssertNil(PostDisclosures(json: .object(["aiMade": .bool(true)])))
        XCTAssertNil(PostDisclosures(json: .object(["aiMade": .string("yes"), "paidPartnership": .bool(false)])))
        XCTAssertTrue(PostDisclosures(aiMade: false, paidPartnership: false).labels.isEmpty)
        XCTAssertNil(PostDisclosures(aiMade: false, paidPartnership: false).spoken)
        // The mapped post carries them, so no skin drops the label.
        XCTAssertEqual(post.map { ModulaPostMapper.map($0).disclosures?.labels }, ["Made with AI", "Paid partnership"])
    }

    func testVideoControlsOnlyWhereReal() {
        XCTAssertTrue(ModulaVideoStreamLogic.isAdaptiveStream(URL(string: "https://api.modula.digital/v/x.m3u8?t=1")))
        XCTAssertFalse(ModulaVideoStreamLogic.isAdaptiveStream(URL(string: "https://api.modula.digital/v/x.mp4")))
        XCTAssertFalse(ModulaVideoStreamLogic.isAdaptiveStream(URL(fileURLWithPath: "/tmp/x.m3u8")))
        XCTAssertFalse(ModulaVideoStreamLogic.isAdaptiveStream(nil))
        XCTAssertFalse(ModulaVideoStreamLogic.showsCaptionsControl(hasCaptions: nil))
        XCTAssertFalse(ModulaVideoStreamLogic.showsCaptionsControl(hasCaptions: false))
        XCTAssertTrue(ModulaVideoStreamLogic.showsCaptionsControl(hasCaptions: true))
    }

    func testDataUsagePrefsEnforced() {
        let suite = "x418-421-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let previous = ModulaPreferences.store
        ModulaPreferences.store = defaults
        defer { ModulaPreferences.store = previous; defaults.removePersistentDomain(forName: suite) }
        // Master autoplay off beats every permissive condition.
        XCTAssertTrue(ModulaPreferences.allowsVideoAutoplay(systemReduceMotion: false, lowPowerMode: false, expensiveNetwork: false))
        defaults.set(false, forKey: ModulaPreferences.Key.networkAutoplayVideos)
        XCTAssertFalse(ModulaPreferences.allowsVideoAutoplay(systemReduceMotion: false, lowPowerMode: false, expensiveNetwork: false))
        // Preload off beats High quality (it used to prefetch anyway).
        defaults.set("high", forKey: ModulaPreferences.Key.mediaVideoQuality)
        XCTAssertTrue(ModulaPreferences.prefetchesVideo(expensiveNetwork: false))
        defaults.set(false, forKey: ModulaPreferences.Key.networkPreloadMedia)
        XCTAssertFalse(ModulaPreferences.prefetchesVideo(expensiveNetwork: false))
        XCTAssertEqual(ModulaImagePrefetcher.budget(dataSaver: false, expensive: false, lowPower: false, preload: false), 0)
        // Downloads: only the metered + Wi-Fi-only pair waits.
        XCTAssertTrue(ModulaPreferences.downloadAllowed(wifiOnly: false, expensiveNetwork: true))
        XCTAssertTrue(ModulaPreferences.downloadAllowed(wifiOnly: true, expensiveNetwork: false))
        XCTAssertFalse(ModulaPreferences.downloadAllowed(wifiOnly: true, expensiveNetwork: true))
        // Search lands on the new controls.
        XCTAssertEqual(SettingsAnchorResolver.anchor(for: .battery(.root), registered: nil, query: "downloads wifi"), "settings.network.downloadsWiFiOnly")
        XCTAssertEqual(SettingsAnchorResolver.anchor(for: .battery(.root), registered: nil, query: "autoplay"), "settings.network.autoplayVideos")
        XCTAssertEqual(SettingsAnchorResolver.anchor(for: .battery(.root), registered: nil, query: "video quality"), "settings.media.videoQuality")
    }
}
