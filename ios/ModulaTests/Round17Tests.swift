import XCTest
@testable import Modula

final class Round17Tests: XCTestCase {
    func testWaveformLayoutMatchesOldSpacingAndProgress() {
        let bars = ModulaWaveformLayout.bars(levels: [0.5, 1, 0, 0.25], progress: 0.5, size: CGSize(width: 40, height: 20))
        XCTAssertEqual(bars.count, 4)
        // width / count - 2 = 8, spacing 2 → x = 0, 10, 20, 30.
        XCTAssertEqual(bars.map(\.rect.minX), [0, 10, 20, 30])
        XCTAssertEqual(bars[0].rect.width, 8)
        XCTAssertEqual(bars[1].rect.height, 20)
        XCTAssertEqual(bars[2].rect.height, 3, "silent bars keep a 3pt minimum")
        XCTAssertEqual(bars[1].rect.midY, 10, "bars are centred vertically")
        XCTAssertEqual(bars.map(\.opacity), [1, 1, 1, 0.35])
        XCTAssertEqual(ModulaWaveformLayout.bars(levels: [0.3], progress: nil, size: CGSize(width: 10, height: 10)).first?.opacity, 0.9)
        XCTAssertTrue(ModulaWaveformLayout.bars(levels: [], progress: nil, size: CGSize(width: 10, height: 10)).isEmpty)
        XCTAssertTrue(ModulaWaveformLayout.bars(levels: [1], progress: nil, size: .zero).isEmpty)
    }

    @MainActor
    func testVoicePlayedStorePersistsAndCaps() {
        let defaults = UserDefaults(suiteName: "Round17Tests.voice")!
        defaults.removePersistentDomain(forName: "Round17Tests.voice")
        let store = MessageVoicePlayedStore(defaults: defaults)
        XCTAssertFalse(store.isPlayed("a"))
        store.markPlayed("a")
        store.markPlayed("a")
        store.markPlayed("")
        XCTAssertEqual(store.played, ["a"])
        XCTAssertTrue(MessageVoicePlayedStore(defaults: defaults).isPlayed("a"))
        for i in 0..<(MessageVoicePlayedStore.capacity + 5) { store.markPlayed("n\(i)") }
        XCTAssertEqual(store.played.count, MessageVoicePlayedStore.capacity)
        XCTAssertFalse(store.isPlayed("a"), "oldest drop off first")
    }

    func testVoiceClockCountsUpWhilePlaying() {
        XCTAssertEqual(MessageVoiceClock.label(durationMs: 34_000, progress: 0, active: false), "0:34")
        XCTAssertEqual(MessageVoiceClock.label(durationMs: 34_000, progress: 0.5, active: true), "0:17")
        XCTAssertEqual(MessageVoiceClock.label(durationMs: 125_000, progress: 2, active: true), "2:05")
        XCTAssertEqual(MessageVoiceClock.label(durationMs: -5, progress: 0, active: false), "0:00")
    }

    func testIdeaStarterSetsAreDistinctAndRotate() {
        let first = ComposerIdeaBank.set(seed: 0)
        XCTAssertEqual(first.count, ComposerIdeaBank.setSize)
        XCTAssertEqual(Set(first).count, first.count)
        XCTAssertNotEqual(first, ComposerIdeaBank.set(seed: 1))
        XCTAssertEqual(ComposerIdeaBank.set(seed: -1).count, ComposerIdeaBank.setSize)
        XCTAssertTrue(ComposerIdeaBank.all.allSatisfy { $0.starter.hasSuffix(" ") })
        XCTAssertEqual(Set(ComposerIdeaBank.all.map(\.id)).count, ComposerIdeaBank.all.count)
    }

    func testBrowserProgressBarCompletesBeforeFading() {
        XCTAssertEqual(ModulaBrowserProgressBar.displayFraction(progress: 0, isLoading: true), 0.06, accuracy: 0.0001)
        XCTAssertEqual(ModulaBrowserProgressBar.displayFraction(progress: 0.4, isLoading: true), 0.4, accuracy: 0.0001)
        XCTAssertEqual(ModulaBrowserProgressBar.displayFraction(progress: 0.4, isLoading: false), 1)
        XCTAssertTrue(ModulaBrowserProgressBar.isVisible(progress: 0.4, isLoading: true))
        XCTAssertFalse(ModulaBrowserProgressBar.isVisible(progress: 1, isLoading: true))
        XCTAssertFalse(ModulaBrowserProgressBar.isVisible(progress: 0.4, isLoading: false))
    }
}

/// I09: a recording that stops by itself is kept for a decision, and a
/// microphone that refuses says so. Real capture, the limit on a clock, calls
/// and backgrounding are device checks; these pin the state those paths land
/// in, which is where the note used to be thrown away.
@MainActor
final class VoiceRecorderReviewTests: XCTestCase {
    @MainActor
    private final class PermissionProbe {
        var calls = 0
        var granted: Bool
        init(granted: Bool) { self.granted = granted }
    }

    private func noteFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("voice-review-\(UUID().uuidString).m4a")
        try Data("note".utf8).write(to: url)
        return url
    }

    func testLimitIsFiveMinutes() {
        XCTAssertEqual(ModulaVoiceRecorder.maximumDuration, 300)
        XCTAssertFalse(ModulaVoiceRecorder.reachedLimit(elapsed: 299.9))
        XCTAssertTrue(ModulaVoiceRecorder.reachedLimit(elapsed: 300))
        XCTAssertTrue(ModulaVoiceRecorder.reachedLimit(elapsed: 301))
    }

    func testStoppedNoteWaitsForADecisionAndIsHandedOverOnce() throws {
        let recorder = ModulaVoiceRecorder()
        let url = try noteFile()
        recorder.hold(ModulaVoiceNote(fileURL: url, durationMs: 300_000, waveform: [10, 80]), stop: .limit)
        XCTAssertEqual(recorder.review?.stop, .limit)
        XCTAssertEqual(recorder.review?.note.durationMs, 300_000)
        XCTAssertFalse(recorder.isRecording)
        XCTAssertEqual(recorder.takeReviewNote()?.fileURL, url)
        XCTAssertNil(recorder.review)
        XCTAssertNil(recorder.takeReviewNote(), "a note is handed over once")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "taking it is not deleting it")
        try? FileManager.default.removeItem(at: url)
    }

    func testAHeldNoteIsNeverRecordedOverOrReplaced() async throws {
        let probe = PermissionProbe(granted: true)
        let recorder = ModulaVoiceRecorder(requestPermission: {
            probe.calls += 1
            return probe.granted
        })
        let held = try noteFile()
        recorder.hold(ModulaVoiceNote(fileURL: held, durationMs: 1_000, waveform: []), stop: .interrupted)
        let started = await recorder.start()
        XCTAssertFalse(started)
        XCTAssertEqual(probe.calls, 0, "the strip is the way out, not a new recording")
        let other = try noteFile()
        recorder.hold(ModulaVoiceNote(fileURL: other, durationMs: 1_000, waveform: []), stop: .limit)
        XCTAssertEqual(recorder.review?.note.fileURL, held)
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.path),
                       "the note that could not be held leaves no orphan behind")
        recorder.discardReviewNote()
    }

    func testDiscardDeletesTheFileAndTooShortHoldsNothing() throws {
        let recorder = ModulaVoiceRecorder()
        recorder.hold(nil, stop: .backgrounded)
        XCTAssertNil(recorder.review)
        let url = try noteFile()
        recorder.hold(ModulaVoiceNote(fileURL: url, durationMs: 2_000, waveform: []), stop: .backgrounded)
        recorder.discardReviewNote()
        XCTAssertNil(recorder.review)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testPermissionDeniedIsSurfacedAndDismissable() async {
        let recorder = ModulaVoiceRecorder(requestPermission: { false })
        let started = await recorder.start()
        XCTAssertFalse(started)
        XCTAssertEqual(recorder.failure, .permissionDenied)
        XCTAssertTrue(recorder.permissionDenied)
        XCTAssertTrue(ModulaVoiceRecorderFailure.permissionDenied.message.contains("Microphone is off"))
        XCTAssertTrue(ModulaVoiceRecorderFailure.couldNotStart.message.contains("Nothing was recorded"))
        recorder.dismissFailure()
        XCTAssertNil(recorder.failure)
    }

    func testEveryStopSaysTheNoteIsHere() {
        for stop in [ModulaVoiceNoteStop.limit, .interrupted, .backgrounded] {
            XCTAssertTrue(stop.message.hasSuffix("Your voice note is here."), stop.message)
        }
    }

    func testRecordingLayerRefusesAnythingButALiveNamedIdentifiedNote() {
        // Find 382: the layer never starts a recording of its own, never
        // carries an unnamed destination, and never exists signed out.
        let layer = ModulaRecordingLayer()
        let recorder = ModulaVoiceRecorder()
        XCTAssertFalse(layer.adopt(recorder: recorder, destination: "Ana", identityKey: "a|") { _ in },
                       "a recorder that is not recording is not adopted")
        XCTAssertNil(layer.session)
        XCTAssertNil(ModulaRecordingIdentity.key(accountId: nil, actingActorId: "page"))
        XCTAssertNil(ModulaRecordingIdentity.key(accountId: "  ", actingActorId: nil))
        XCTAssertEqual(ModulaRecordingIdentity.key(accountId: " a ", actingActorId: nil), "a|")
        XCTAssertNotEqual(ModulaRecordingIdentity.key(accountId: "a", actingActorId: nil),
                          ModulaRecordingIdentity.key(accountId: "a", actingActorId: "page"),
                          "switching acting identity is a different identity for audio")
        XCTAssertTrue(ModulaVoiceRecorderFailure.alreadyRecording.message.contains("already recording"))
        // No session: send, discard and identity changes are all no-ops.
        layer.send(currentIdentityKey: nil); layer.discard(); layer.identityChanged(to: nil); layer.pruneStale()
        XCTAssertNil(layer.session)
        XCTAssertFalse(layer.isKeptRecordingRunning)
    }

    /// A kept note in the state tests can reach honestly: stopped by itself
    /// into review, with its real temporary file and destination closure.
    private func keptReviewLayer(identityKey: String = "a|", probe: RecordingSentProbe) throws -> (ModulaRecordingLayer, ModulaVoiceRecorder, URL) {
        let recorder = ModulaVoiceRecorder()
        let url = try noteFile()
        recorder.hold(ModulaVoiceNote(fileURL: url, durationMs: 2_000, waveform: []), stop: .limit)
        let layer = ModulaRecordingLayer(sessionForTesting: .init(
            recorder: recorder, destination: "Ana", identityKey: identityKey,
            onUse: { probe.urls.append($0.fileURL) }))
        return (layer, recorder, url)
    }

    func testSendRevalidatesIdentityAndDestroysAnotherIdentitysNote() throws {
        // The singleton outliving a rebuilt shell host is the case view
        // lifecycle cannot cover: send itself must refuse and destroy.
        for current in ["b|", "a|page", nil] as [String?] {
            let probe = RecordingSentProbe()
            let (layer, recorder, url) = try keptReviewLayer(probe: probe)
            layer.send(currentIdentityKey: current)
            XCTAssertTrue(probe.urls.isEmpty, "never sent under \(String(describing: current))")
            XCTAssertNil(layer.session)
            XCTAssertNil(recorder.review)
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "the audio is deleted, not parked")
        }
    }

    func testSendUnderTheSameIdentityHandsTheNoteOverOnce() throws {
        let probe = RecordingSentProbe()
        let (layer, _, url) = try keptReviewLayer(probe: probe)
        XCTAssertFalse(layer.isKeptRecordingRunning, "a held review has released the microphone")
        layer.send(currentIdentityKey: "a|")
        layer.send(currentIdentityKey: "a|")
        XCTAssertEqual(probe.urls, [url], "once, to the named destination closure")
        XCTAssertNil(layer.session)
        try? FileManager.default.removeItem(at: url)
    }

    func testInitialPurgeDecisionDestroysAMismatchedSessionAndKeepsItsOwn() throws {
        // identityChanged is what the host now runs with initial: true, so a
        // host created after the switch purges on arrival.
        let probe = RecordingSentProbe()
        let (stale, _, staleURL) = try keptReviewLayer(probe: probe)
        stale.identityChanged(to: "b|")
        XCTAssertNil(stale.session)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleURL.path))
        let (own, _, ownURL) = try keptReviewLayer(probe: probe)
        own.identityChanged(to: "a|")
        XCTAssertNotNil(own.session, "the same identity keeps its note")
        own.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: ownURL.path))
    }

    func testPillPrunesWhenThePreservedComposerDecidesTheReview() throws {
        // Self-stop into review, then discard or send in the composer that
        // lent the recorder: only the review changes, and the empty pill
        // must go rather than blocking every other recorder.
        let probe = RecordingSentProbe()
        let (discarded, discardedRecorder, _) = try keptReviewLayer(probe: probe)
        discarded.pruneStale()
        XCTAssertNotNil(discarded.session, "a held note is not stale")
        discardedRecorder.discardReviewNote()
        discarded.pruneStale()
        XCTAssertNil(discarded.session)
        let (taken, takenRecorder, takenURL) = try keptReviewLayer(probe: probe)
        XCTAssertEqual(takenRecorder.takeReviewNote()?.fileURL, takenURL)
        taken.pruneStale()
        XCTAssertNil(taken.session)
        try? FileManager.default.removeItem(at: takenURL)
    }

    func testDictationRefusesWhileAKeptRecordingRuns() {
        // Tap, hold and the VoiceOver Dictate action all land in toggle or
        // startListening; neither may open the microphone or a permission
        // chain while the red pill is recording, and both say why.
        let dictation = NodusDictation(keptRecordingIsRunning: { true })
        var applied: [String] = []
        dictation.toggle(current: { "draft" }, apply: { applied.append($0) })
        XCTAssertFalse(dictation.isListening)
        XCTAssertFalse(dictation.isPending, "no permission chain was started")
        XCTAssertEqual(dictation.status, NodusDictation.keptRecordingStatus)
        dictation.startListening(current: { "draft" }, apply: { applied.append($0) })
        XCTAssertFalse(dictation.isListening)
        XCTAssertFalse(dictation.isPending)
        XCTAssertEqual(dictation.status, NodusDictation.keptRecordingStatus)
        XCTAssertTrue(applied.isEmpty, "the draft was never touched")
    }
}

/// Outside the MainActor test class: the destination closure is a plain
/// closure, exactly as the composer hands it over.
private final class RecordingSentProbe { var urls: [URL] = [] }

/// Find 240, comment voice scrub maths. Written, not run in this slice.
final class CommentVoiceScrubTests: XCTestCase {
    func testFractionClampsAndRefusesAWidthlessTrack() {
        XCTAssertEqual(CommentVoiceScrub.fraction(x: 50, width: 100), 0.5)
        XCTAssertEqual(CommentVoiceScrub.fraction(x: -20, width: 100), 0)
        XCTAssertEqual(CommentVoiceScrub.fraction(x: 140, width: 100), 1)
        XCTAssertNil(CommentVoiceScrub.fraction(x: 10, width: 0))
        XCTAssertNil(CommentVoiceScrub.fraction(x: .nan, width: 100))
    }

    func testSeekTimeNeverFinishesTheNoteOrInventsOne() {
        XCTAssertEqual(CommentVoiceScrub.seekTime(fraction: 0.5, duration: 40), 20)
        XCTAssertEqual(CommentVoiceScrub.seekTime(fraction: 1, duration: 40), 39.95, accuracy: 0.0001)
        XCTAssertEqual(CommentVoiceScrub.seekTime(fraction: 2, duration: 40), 39.95, accuracy: 0.0001)
        XCTAssertEqual(CommentVoiceScrub.seekTime(fraction: -1, duration: 40), 0)
        XCTAssertEqual(CommentVoiceScrub.seekTime(fraction: 0.5, duration: 0), 0)
        XCTAssertEqual(CommentVoiceScrub.seekTime(fraction: .nan, duration: 40), 0)
    }

    func testRatesCycleAndAbsentPeaksStayAbsent() {
        XCTAssertEqual(CommentVoiceScrub.nextRate(1), 1.5)
        XCTAssertEqual(CommentVoiceScrub.nextRate(1.5), 2)
        XCTAssertEqual(CommentVoiceScrub.nextRate(2), 1)
        XCTAssertEqual(CommentVoiceScrub.rateTitle(1.5), "1.5×")
        XCTAssertNil(CommentVoiceScrub.levels([]), "no peaks sent means no waveform drawn")
        XCTAssertEqual(CommentVoiceScrub.levels([0, 50, 100, 140, -5]), [0, 0.5, 1, 1, 0])
    }
}
