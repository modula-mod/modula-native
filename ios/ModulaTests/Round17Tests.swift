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
        layer.send(); layer.discard(); layer.identityChanged(to: nil); layer.pruneStale()
        XCTAssertNil(layer.session)
    }
}
