import XCTest
@testable import Modula

@MainActor
final class Round62Tests: XCTestCase {
    private let container = CGSize(width: 390, height: 700)
    private let bar = CGSize(width: 320, height: ModulaReactionPicker.height)

    func testPickerSitsAboveTheHeart() {
        let heart = CGRect(x: 180, y: 600, width: 30, height: 30)
        let c = ImmersiveReactionPlacement.center(heart: heart, barSize: bar, container: container)
        XCTAssertEqual(c.y, heart.minY - ImmersiveReactionPlacement.gap - bar.height / 2, accuracy: 0.01)
        XCTAssertEqual(c.x, heart.midX, accuracy: 0.01)
    }

    func testPickerClampsToEdges() {
        let left = ImmersiveReactionPlacement.center(heart: CGRect(x: 4, y: 600, width: 30, height: 30), barSize: bar, container: container)
        XCTAssertGreaterThanOrEqual(left.x - bar.width / 2, ImmersiveReactionPlacement.margin - 0.01)
        let right = ImmersiveReactionPlacement.center(heart: CGRect(x: 370, y: 600, width: 30, height: 30), barSize: bar, container: container)
        XCTAssertLessThanOrEqual(right.x + bar.width / 2, container.width - ImmersiveReactionPlacement.margin + 0.01)
        let top = ImmersiveReactionPlacement.center(heart: CGRect(x: 180, y: 10, width: 30, height: 30), barSize: bar, container: container)
        XCTAssertGreaterThanOrEqual(top.y - bar.height / 2, ImmersiveReactionPlacement.margin - 0.01)
    }

    func testPostAndChatShareOnePickerHeight() {
        XCTAssertEqual(ModulaReactionPicker.height, MessageFocusLayout.barHeight)
    }

    func testQuickReactionsStartWithHeartAndAreUnique() {
        XCTAssertEqual(PostEmojiReaction.quick.first, PostEmojiReaction.heart)
        XCTAssertEqual(Set(PostEmojiReaction.quick.map(\.id)).count, PostEmojiReaction.quick.count)
    }

    func testCompanionConcealedBySheetOrKeyboard() {
        XCTAssertFalse(HomeMascotCompanion.concealed(hidden: false, keyboardUp: false))
        XCTAssertTrue(HomeMascotCompanion.concealed(hidden: true, keyboardUp: false))
        XCTAssertTrue(HomeMascotCompanion.concealed(hidden: false, keyboardUp: true))
    }
}


/// Finds 435/436/439: honest waiting, a ripple bound to a measured
/// signal, and a meter that is silent when the microphone is.
@MainActor
final class WaitingRippleVoiceTests: XCTestCase {
    func testWaitingRoomNeverClaimsMoreThanTheJoinDid() {
        let asking = LiveWaitingRoomState.make(phase: .requestingAccess, roomFailed: false, hostName: "Ada")
        XCTAssertEqual(asking.steps.map(\.state), [.current, .pending, .pending])
        XCTAssertFalse(asking.canRetry)
        let connecting = LiveWaitingRoomState.make(phase: .connecting, roomFailed: false, hostName: "Ada")
        XCTAssertEqual(connecting.steps.map(\.state), [.done, .current, .pending])
        let joined = LiveWaitingRoomState.make(phase: .joined, roomFailed: false, hostName: "Ada")
        XCTAssertEqual(joined.steps.map(\.state), [.done, .done, .current])
        XCTAssertTrue(joined.detail.contains("not arrived yet"))
    }

    func testLostRoomOutranksAStaleJoinedPhase() {
        let lost = LiveWaitingRoomState.make(phase: .joined, roomFailed: true, hostName: "Ada")
        XCTAssertTrue(lost.canRetry)
        XCTAssertEqual(lost.steps.map(\.state), [.done, .failed, .pending])
        XCTAssertTrue(LiveWaitingRoomState.make(phase: .failedAccess, roomFailed: false, hostName: "Ada").canRetry)
    }

    func testRippleRestsWithoutASignalAndUnderReduceMotion() {
        XCTAssertEqual(ModulaDotRipple.scale(distance: 0, signal: 0, intensity: 1, reduceMotion: false), 1)
        XCTAssertEqual(ModulaDotRipple.scale(distance: 0, signal: 1, intensity: 0, reduceMotion: false), 1)
        XCTAssertEqual(ModulaDotRipple.scale(distance: 0, signal: 1, intensity: 1, reduceMotion: true), 1)
        XCTAssertEqual(ModulaDotRipple.scale(distance: 10_000, signal: 1, intensity: 1, reduceMotion: false), 1)
    }

    func testRippleGrowsWithTheMeasuredSignal() {
        let quiet = ModulaDotRipple.scale(distance: 0, signal: 0.2, intensity: 1, reduceMotion: false)
        let loud = ModulaDotRipple.scale(distance: 0, signal: 0.9, intensity: 1, reduceMotion: false)
        XCTAssertGreaterThan(quiet, 1)
        XCTAssertGreaterThan(loud, quiet)
        // Out-of-range inputs clamp rather than exploding the grid.
        XCTAssertEqual(ModulaDotRipple.scale(distance: 0, signal: 5, intensity: 5, reduceMotion: false),
                       ModulaDotRipple.scale(distance: 0, signal: 1, intensity: 1, reduceMotion: false))
    }

    /// Review 6342667164: on a retry the engine stays failed until the
    /// new connection starts, so the old failure must not relabel the
    /// fresh attempt.
    func testStaleRoomFailureDoesNotRelabelARetry() {
        let asking = LiveWaitingRoomState.make(phase: .requestingAccess, roomFailed: true, hostName: "Ada")
        XCTAssertEqual(asking.headline, "Asking to join")
        XCTAssertEqual(asking.steps.map(\.state), [.current, .pending, .pending])
        XCTAssertFalse(asking.canRetry, "the retry already running is not offered again")
        let connecting = LiveWaitingRoomState.make(phase: .connecting, roomFailed: true, hostName: "Ada")
        XCTAssertEqual(connecting.steps.map(\.state), [.done, .current, .pending])
        XCTAssertFalse(connecting.canRetry)
        let refused = LiveWaitingRoomState.make(phase: .failedAccess, roomFailed: true, hostName: "Ada")
        XCTAssertEqual(refused.steps.map(\.state), [.failed, .pending, .pending],
                       "a retry token failure is an access failure, never access done")
        XCTAssertTrue(refused.detail.contains("Access to the live was not granted"))
        XCTAssertTrue(refused.canRetry)
        // The one case the engine still outranks: a room lost after joining.
        let lost = LiveWaitingRoomState.make(phase: .joined, roomFailed: true, hostName: "Ada")
        XCTAssertEqual(lost.steps.map(\.state), [.done, .failed, .pending])
    }

    /// Review 6342667164: a sheet dismissed, or consent withdrawn,
    /// while the permission answer is pending must cancel that session
    /// so the late answer can never open the microphone — and must
    /// never kill a session the sheet did not start.
    func testPendingVoiceSessionCancelledByItsOwnSheetOnly() async {
        var answer: ((Bool) -> Void)?
        let dictation = NodusDictation(keptRecordingIsRunning: { false },
                                       requestSpeechAuthorization: { answer = $0 })
        var applied: [String] = []
        let session = dictation.startListening(current: { "draft" }, apply: { applied.append($0) })
        XCTAssertNotNil(session)
        XCTAssertTrue(dictation.isPending)
        XCTAssertFalse(dictation.isListening)

        // Another host's session, or none, cannot end this one.
        dictation.finishSession(nil)
        dictation.stopSession((session ?? 0) + 1)
        XCTAssertTrue(dictation.isPending, "an unrelated session is untouched")
        XCTAssertTrue(dictation.isSessionActive(session))

        // The sheet is dismissed while pending, then iOS says yes.
        dictation.finishSession(session)
        XCTAssertFalse(dictation.isPending)
        XCTAssertFalse(dictation.isSessionActive(session))
        answer?(true)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { done.resume() }
        }
        XCTAssertFalse(dictation.isListening, "the late permission answer opened no microphone")
        XCTAssertFalse(dictation.isPending)
        XCTAssertTrue(applied.isEmpty)

        // Consent withdrawn while pending is the same hard stop.
        let second = dictation.startListening(current: { "draft" }, apply: { applied.append($0) })
        XCTAssertNotNil(second)
        XCTAssertNotEqual(second, session)
        XCTAssertTrue(dictation.isPending)
        dictation.stopSession(second)
        answer?(true)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { done.resume() }
        }
        XCTAssertFalse(dictation.isListening)
        XCTAssertFalse(dictation.isPending)
        XCTAssertTrue(applied.isEmpty)
    }

    func testMicrophoneLevelIsSilentAtSilenceAndBounded() {
        XCTAssertEqual(NodusDictation.normalisedLevel(rms: 0), 0)
        XCTAssertEqual(NodusDictation.normalisedLevel(rms: -1), 0)
        XCTAssertGreaterThan(NodusDictation.normalisedLevel(rms: 0.1),
                             NodusDictation.normalisedLevel(rms: 0.01))
        XCTAssertLessThanOrEqual(NodusDictation.normalisedLevel(rms: 2), 1)
        XCTAssertGreaterThanOrEqual(NodusDictation.normalisedLevel(rms: 0.000_01), 0)
    }
}
