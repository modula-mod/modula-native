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

    func testMicrophoneLevelIsSilentAtSilenceAndBounded() {
        XCTAssertEqual(NodusDictation.normalisedLevel(rms: 0), 0)
        XCTAssertEqual(NodusDictation.normalisedLevel(rms: -1), 0)
        XCTAssertGreaterThan(NodusDictation.normalisedLevel(rms: 0.1),
                             NodusDictation.normalisedLevel(rms: 0.01))
        XCTAssertLessThanOrEqual(NodusDictation.normalisedLevel(rms: 2), 1)
        XCTAssertGreaterThanOrEqual(NodusDictation.normalisedLevel(rms: 0.000_01), 0)
    }
}
