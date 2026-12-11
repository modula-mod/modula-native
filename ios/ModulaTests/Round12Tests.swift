import AVFoundation
import XCTest
@testable import Modula

/// Round 12: calls UI, video playback, launch / memory / scrolling speed.
final class Round12Tests: XCTestCase {

    // MARK: Memory

    func testImageCacheLimitsScaleWithDeviceMemory() {
        let gb: UInt64 = 1_024 * 1_024 * 1_024
        let mb = 1_024 * 1_024
        XCTAssertEqual(ModulaRemoteImageCache.limits(physicalMemory: 2 * gb).large, 48 * mb)
        XCTAssertEqual(ModulaRemoteImageCache.limits(physicalMemory: 4 * gb - gb / 4).large, 96 * mb)
        XCTAssertEqual(ModulaRemoteImageCache.limits(physicalMemory: 6 * gb - gb / 4).large, 140 * mb)
        XCTAssertEqual(ModulaRemoteImageCache.limits(physicalMemory: 8 * gb).large, 180 * mb)
        // The small tier (avatars) always gets a budget, but never more than the large one.
        for memory in [1 * gb, 3 * gb, 6 * gb, 12 * gb] {
            let limits = ModulaRemoteImageCache.limits(physicalMemory: memory)
            XCTAssertGreaterThan(limits.small, 0)
            XCTAssertLessThan(limits.small, limits.large)
        }
    }

    // MARK: Launch

    func testBundledManifestJSONIsKeyedByIDOnDemand() {
        let data = Data(#"[{"id":"a","v":1},{"id":"b"},{"noid":true}]"#.utf8)
        let byID = ModuleRuntimeController.manifestJSONByID(data)
        XCTAssertEqual(Set(byID.keys), ["a", "b"])
        XCTAssertTrue(ModuleRuntimeController.manifestJSONByID(nil).isEmpty)
        XCTAssertTrue(ModuleRuntimeController.manifestJSONByID(Data("{}".utf8)).isEmpty)
    }

    // MARK: Calls

    func testReconnectCountdownUsesServerGraceWindow() {
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(CallReconnect.remainingSeconds(startedAt: start, graceMs: 30_000, now: start), 30)
        XCTAssertEqual(CallReconnect.remainingSeconds(startedAt: start, graceMs: 30_000, now: start.addingTimeInterval(12.4)), 18)
        XCTAssertEqual(CallReconnect.remainingSeconds(startedAt: start, graceMs: 30_000, now: start.addingTimeInterval(45)), 0)
        XCTAssertEqual(CallReconnect.fractionUsed(startedAt: start, graceMs: 30_000, now: start.addingTimeInterval(15)), 0.5, accuracy: 0.001)
        XCTAssertEqual(CallReconnect.fractionUsed(startedAt: start, graceMs: 0, now: start), 1)
        XCTAssertTrue(CallReconnect.detail(remaining: 5).contains("5s"))
        XCTAssertFalse(CallReconnect.detail(remaining: 0).contains("0s"))
    }

    private func call(_ state: CallState, _ direction: CallDirection, kind: CallMediaKind = .audio, durationMs: Int? = nil) -> CallRecord {
        let party = CallParty(id: "p", handle: "alex", displayName: "Alex", avatarURL: nil)
        var record = CallRecord(id: UUID().uuidString, conversationID: "c", mediaKind: kind, state: state, revision: 1,
                                initiatorActorID: "a", recipientActorID: "b", direction: direction, other: party,
                                ringDeadlineAt: nil, createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        record.durationMs = durationMs
        return record
    }

    func testCallDetailTitlesAndOutcomes() {
        XCTAssertEqual(CallDetailCopy.title(call(.missed, .incoming)), "Missed voice call")
        XCTAssertEqual(CallDetailCopy.title(call(.cancelled, .incoming, kind: .video)), "Missed video call")
        XCTAssertEqual(CallDetailCopy.title(call(.missed, .outgoing)), "Outgoing voice call")
        XCTAssertEqual(CallDetailCopy.outcome(call(.missed, .outgoing)), "No answer")
        XCTAssertEqual(CallDetailCopy.title(call(.declined, .incoming)), "Declined voice call")
        XCTAssertEqual(CallDetailCopy.title(call(.declined, .outgoing, kind: .video)), "Video call declined")
        XCTAssertEqual(CallDetailCopy.title(call(.ended, .outgoing, durationMs: 65_000)), "Outgoing voice call")
        XCTAssertEqual(CallDetailCopy.outcome(call(.ended, .outgoing, durationMs: 65_000)), "1:05")
        XCTAssertEqual(CallDetailCopy.title(call(.failed, .outgoing)), "Voice call failed")
    }

    func testCallDetailRowCarriesItsOwnDateAndTime() {
        let record = call(.ended, .incoming, durationMs: 65_000)
        XCTAssertEqual(CallDetailCopy.when(record),
                       record.createdAt.formatted(date: .abbreviated, time: .shortened))
        // Not the old time-only line that leaned on a header dated by the latest call.
        XCTAssertNotEqual(CallDetailCopy.when(record),
                          record.createdAt.formatted(date: .omitted, time: .shortened))
        var older = call(.missed, .incoming)
        older = CallRecord(id: older.id, conversationID: older.conversationID, mediaKind: older.mediaKind,
                           state: older.state, revision: older.revision, initiatorActorID: older.initiatorActorID,
                           recipientActorID: older.recipientActorID, direction: older.direction, other: older.other,
                           ringDeadlineAt: nil, createdAt: record.createdAt.addingTimeInterval(-3 * 86_400))
        XCTAssertNotEqual(CallDetailCopy.when(older), CallDetailCopy.when(record))
    }

    func testCallDetailConnectionReadsTheServerEvidence() {
        var connected = call(.ended, .incoming, durationMs: 65_000)
        connected.connectedAt = connected.createdAt.addingTimeInterval(9)
        XCTAssertTrue(CallDetailCopy.didConnect(connected))
        XCTAssertTrue(CallDetailCopy.connection(connected).hasPrefix("Connected at "))
        XCTAssertEqual(CallDetailCopy.outcome(connected), "1:05")

        // Talk time with no recorded timestamp still proves the connection, without inventing a time.
        let timed = call(.ended, .outgoing, durationMs: 4_000)
        XCTAssertEqual(CallDetailCopy.connection(timed), "Connected")

        // A brief connected call with no rounded duration is connected, ended, and not a
        // call-back-first row.
        var brief = call(.ended, .incoming)
        brief.connectedAt = brief.createdAt.addingTimeInterval(3)
        XCTAssertTrue(CallDetailCopy.didConnect(brief))
        XCTAssertEqual(CallDetailCopy.outcome(brief), "Ended")
        XCTAssertFalse(CallDetailCopy.needsCallBack(brief))

        let missed = call(.missed, .incoming)
        XCTAssertFalse(CallDetailCopy.didConnect(missed))
        XCTAssertEqual(CallDetailCopy.connection(missed), "Not connected")
        XCTAssertEqual(CallDetailCopy.outcome(missed), "Missed")

        XCTAssertEqual(CallDetailCopy.connection(call(.ringing, .outgoing)), "Not connected yet")
        XCTAssertEqual(CallDetailCopy.outcome(call(.ringing, .outgoing)), "In progress")
        XCTAssertEqual(CallDetailCopy.connection(call(.active, .incoming)), "Connected")
        XCTAssertEqual(CallDetailCopy.outcome(call(.reconnecting, .incoming)), "In progress")
        XCTAssertEqual(CallDetailCopy.outcome(call(.ended, .outgoing)), "Not connected")
    }

    func testNestedContactCardClosesBothSheetsBeforePushing() {
        // Recents info -> View Contact -> Message: the presenter-supplied dismiss-all
        // (close card, close Call Details) runs instead of the card's own dismiss,
        // and the destination pushes only after it.
        var nested: [String] = []
        CallsContactNavigation.perform(dismissAll: { nested.append("closeCard"); nested.append("closeDetail") },
                                       dismiss: { nested.append("dismissCardOnly") },
                                       navigate: { nested.append("push") })
        XCTAssertEqual(nested, ["closeCard", "closeDetail", "push"])

        // Presented directly from Contacts there is no dismiss-all: the card's own
        // dismiss, then the push, exactly as before.
        var direct: [String] = []
        CallsContactNavigation.perform(dismissAll: nil,
                                       dismiss: { direct.append("dismiss") },
                                       navigate: { direct.append("push") })
        XCTAssertEqual(direct, ["dismiss", "push"])
    }

    func testContactCallOnlyLeavesTheSheetsWhenItOpensTheStarterChat() {
        // No 1:1 chat yet and the kind is allowed: CallsActions pushes the starter
        // chat, so the sheet(s) must close first.
        XCTAssertTrue(CallsContactNavigation.callOpensStarterChat(conversationID: nil, canStartCall: true))
        // A chat exists (always, from Recents): the call dials in place, nothing pushes.
        XCTAssertFalse(CallsContactNavigation.callOpensStarterChat(conversationID: "c", canStartCall: true))
        // Not allowed, or already on a call: only a toast, so the card stays up.
        XCTAssertFalse(CallsContactNavigation.callOpensStarterChat(conversationID: nil, canStartCall: false))
        XCTAssertFalse(CallsContactNavigation.callOpensStarterChat(conversationID: "c", canStartCall: false))
    }

    func testCallBackOfferedOnlyForCallsThatNeverConnected() {
        XCTAssertTrue(CallDetailCopy.needsCallBack(call(.missed, .incoming)))
        XCTAssertTrue(CallDetailCopy.needsCallBack(call(.missed, .outgoing)))
        XCTAssertFalse(CallDetailCopy.needsCallBack(call(.ended, .incoming, durationMs: 4_000)))
        XCTAssertFalse(CallDetailCopy.needsCallBack(call(.active, .incoming)))
    }

    func testPictureInPicturePreferenceDefaultsOn() {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: CallPictureInPicturePreference.key)
        defer { defaults.set(saved, forKey: CallPictureInPicturePreference.key) }
        defaults.removeObject(forKey: CallPictureInPicturePreference.key)
        XCTAssertTrue(CallPictureInPicturePreference.isEnabled)
        defaults.set(false, forKey: CallPictureInPicturePreference.key)
        XCTAssertFalse(CallPictureInPicturePreference.isEnabled)
    }

    func testAudioRouteSymbols() {
        XCTAssertEqual(CallAudioRoute.symbol(for: .builtInSpeaker), "speaker.wave.2.fill")
        XCTAssertEqual(CallAudioRoute.symbol(for: .bluetoothA2DP), "airpods")
        XCTAssertEqual(CallAudioRoute.symbol(for: .carAudio), "car.fill")
        XCTAssertEqual(CallAudioRoute.symbol(for: .builtInReceiver), "iphone")
        XCTAssertEqual(CallAudioRoute.symbol(for: nil), "iphone")
    }

    // MARK: Video

    func testAutoplayHandoffKeepsThePlayingVideoUntilAnotherIsClearlyMoreVisible() {
        // Nothing playing: the most visible above the threshold wins.
        XCTAssertEqual(FeedVideoHandoff.pick(visibility: ["a": 0.6, "b": 0.8], current: nil, threshold: 0.55), "b")
        // Playing "a" at 0.6; "b" at 0.7 is not clearly more visible → keep "a".
        XCTAssertEqual(FeedVideoHandoff.pick(visibility: ["a": 0.6, "b": 0.7], current: "a", threshold: 0.55), "a")
        // "b" at 0.85 is → hand off.
        XCTAssertEqual(FeedVideoHandoff.pick(visibility: ["a": 0.6, "b": 0.85], current: "a", threshold: 0.55), "b")
        // "a" dips just under the threshold but within the hysteresis → keeps playing.
        XCTAssertEqual(FeedVideoHandoff.pick(visibility: ["a": 0.5], current: "a", threshold: 0.55), "a")
        // "a" scrolls mostly away → stops (nothing else qualifies).
        XCTAssertNil(FeedVideoHandoff.pick(visibility: ["a": 0.3, "b": 0.4], current: "a", threshold: 0.55))
    }

    func testRememberedVideoRate() {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: ModulaVideoRateMemory.key)
        defer { defaults.set(saved, forKey: ModulaVideoRateMemory.key) }
        defaults.removeObject(forKey: ModulaVideoRateMemory.key)
        XCTAssertEqual(ModulaVideoRateMemory.saved, 1)
        ModulaVideoRateMemory.save(1.5)
        XCTAssertEqual(ModulaVideoRateMemory.saved, 1.5)
        ModulaVideoRateMemory.save(3.7)   // not offered → normal speed
        XCTAssertEqual(ModulaVideoRateMemory.saved, 1)
        XCTAssertEqual(ModulaVideoRateMemory.label(1), "Normal")
        XCTAssertEqual(ModulaVideoRateMemory.label(1.25), "1.25×")
    }

    @MainActor
    func testReleasedFeedVideoResumesWhereYouLeftOff() {
        ModulaFeedVideoResume.reset()
        let url = URL(string: "https://example.invalid/v.mp4")!
        ModulaFeedVideoResume.remember(12, duration: 60, for: url)
        XCTAssertEqual(ModulaFeedVideoResume.take(url), 12)
        XCTAssertNil(ModulaFeedVideoResume.take(url), "a position is used once")
        ModulaFeedVideoResume.remember(0.4, duration: 60, for: url)
        XCTAssertNil(ModulaFeedVideoResume.take(url), "the first second isn't worth resuming")
        ModulaFeedVideoResume.remember(59, duration: 60, for: url)
        XCTAssertNil(ModulaFeedVideoResume.take(url), "a finished video starts over")
        for i in 0..<(ModulaFeedVideoResume.capacity + 5) {
            ModulaFeedVideoResume.remember(10, duration: 60, for: URL(string: "https://example.invalid/\(i).mp4")!)
        }
        XCTAssertNil(ModulaFeedVideoResume.take(URL(string: "https://example.invalid/0.mp4")!), "oldest evicted")
        XCTAssertEqual(ModulaFeedVideoResume.take(URL(string: "https://example.invalid/44.mp4")!), 10)
        ModulaFeedVideoResume.reset()
    }

    // MARK: Scrolling

    func testFractionFillWidthWithoutGeometryReader() {
        XCTAssertEqual(ModulaFractionFill.width(for: 0.5, in: 200, minimum: 0), 100)
        XCTAssertEqual(ModulaFractionFill.width(for: 0, in: 200, minimum: 4), 0, "empty stays empty")
        XCTAssertEqual(ModulaFractionFill.width(for: 0.001, in: 200, minimum: 4), 4, "a sliver is still visible")
        XCTAssertEqual(ModulaFractionFill.width(for: 1.7, in: 200, minimum: 0), 200)
        XCTAssertEqual(ModulaFractionFill.width(for: .nan, in: 200, minimum: 0), 0)
        let path = ModulaFractionFill(fraction: 0.25, cornerRadius: 4).path(in: CGRect(x: 0, y: 0, width: 80, height: 8))
        XCTAssertEqual(path.boundingRect.width, 20, accuracy: 0.5)
    }
}
