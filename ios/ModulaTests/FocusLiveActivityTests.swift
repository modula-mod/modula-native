import XCTest
@testable import Modula

/// Find 31: the planner is the whole honesty contract of the Focus Live
/// Activity — real end dates, exact paused time, nothing unbounded, and a
/// clean end. ActivityKit itself is not exercised here (no simulator
/// Live Activity in a unit test); the controller is a thin switch on this.
final class FocusLiveActivityTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testRunningTimerEndsAtItsRealDate() {
        let started = now.addingTimeInterval(-5 * 60)
        XCTAssertEqual(
            FocusLiveActivityPlan.make(started: started, elapsed: 0, length: 25 * 60, now: now),
            .running(endsAt: now.addingTimeInterval(20 * 60), total: 25 * 60))
    }

    func testResumedTimerCountsTheTimeAlreadyUsed() {
        // Ten minutes used before the pause, resumed a minute ago:
        // fourteen of the twenty-five remain, not twenty-four.
        let started = now.addingTimeInterval(-60)
        XCTAssertEqual(
            FocusLiveActivityPlan.make(started: started, elapsed: 10 * 60, length: 25 * 60, now: now),
            .running(endsAt: now.addingTimeInterval(14 * 60), total: 25 * 60))
    }

    func testPausedTimerKeepsItsExactRemainingTime() {
        XCTAssertEqual(
            FocusLiveActivityPlan.make(started: nil, elapsed: 10 * 60 + 30, length: 25 * 60, now: now),
            .paused(remaining: 14 * 60 + 30, total: 25 * 60))
    }

    func testUnstartedAndResetTimersHaveNoActivity() {
        XCTAssertEqual(
            FocusLiveActivityPlan.make(started: nil, elapsed: 0, length: 25 * 60, now: now), .ended)
    }

    func testFinishedTimerEndsInsteadOfGoingStale() {
        let started = now.addingTimeInterval(-26 * 60)
        XCTAssertEqual(
            FocusLiveActivityPlan.make(started: started, elapsed: 0, length: 25 * 60, now: now), .ended)
        XCTAssertEqual(
            FocusLiveActivityPlan.make(started: nil, elapsed: 25 * 60, length: 25 * 60, now: now), .ended)
    }

    func testShorteningTheLengthPastTheTimeUsedEndsIt() {
        // Twenty minutes into a session the person shortens to ten.
        let started = now.addingTimeInterval(-20 * 60)
        XCTAssertEqual(
            FocusLiveActivityPlan.make(started: started, elapsed: 0, length: 10 * 60, now: now), .ended)
    }

    func testNothingBeyondApplesEightHourBound() {
        XCTAssertEqual(
            FocusLiveActivityPlan.make(started: now, elapsed: 0, length: 9 * 60 * 60, now: now), .ended)
        XCTAssertEqual(
            FocusLiveActivityPlan.make(started: now, elapsed: 0, length: 0, now: now), .ended)
        // The presets are inside the bound; every wheel length is checked below.
        for minutes in [10, 25, 45, 60] {
            XCTAssertEqual(
                FocusLiveActivityPlan.make(started: now, elapsed: 0, length: TimeInterval(minutes * 60), now: now),
                .running(endsAt: now.addingTimeInterval(TimeInterval(minutes * 60)),
                         total: TimeInterval(minutes * 60)))
        }
    }

    func testActivityCarriesNoPersonalContent() throws {
        // The attributes are a local widget identifier and the timer's own
        // dates; encoding one must never grow identity or message fields.
        let attributes = FocusLiveActivityAttributes(widgetID: "board-widget-1")
        let data = try JSONEncoder().encode(attributes)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["widgetID"])
        let state = FocusLiveActivityAttributes.ContentState(
            totalSeconds: 1500, endsAt: now, pausedRemaining: nil)
        let stateObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        XCTAssertTrue(Set(stateObject.keys).isSubset(of: ["totalSeconds", "endsAt", "pausedRemaining"]))
    }

    func testBoardDeepLinkParsesToTheBoard() {
        XCTAssertEqual(RouteParser.parse("modula://board"), .board)
    }
}

/// Find 465: the Focus length wheel's numbers. The drum, its detents
/// and its limits are pure, so the feel is tested without a finger;
/// `HapticEngine`'s own gate (Settings haptics Off) is tested where it
/// lives, and the wheel only ever asks it to play.
final class BoardFocusLengthWheelTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testPresetsAreTheOnesTheEditorHasAlwaysOffered() {
        XCTAssertEqual(BoardFocusLength.presets, [10, 25, 45, 60])
        for preset in BoardFocusLength.presets {
            XCTAssertTrue(BoardFocusLength.range.contains(preset))
        }
    }

    func testStoredLengthsSurviveAndImpossibleOnesDoNot() {
        XCTAssertEqual(BoardFocusLength.minutes(stored: "25"), 25)
        XCTAssertEqual(BoardFocusLength.minutes(stored: "37"), 37)
        XCTAssertEqual(BoardFocusLength.minutes(stored: "1"), 1)
        XCTAssertEqual(BoardFocusLength.minutes(stored: "120"), 120)
        // Nothing here could have written these.
        XCTAssertEqual(BoardFocusLength.minutes(stored: "0"), 1)
        XCTAssertEqual(BoardFocusLength.minutes(stored: "-30"), 1)
        XCTAssertEqual(BoardFocusLength.minutes(stored: "999"), 120)
        XCTAssertEqual(BoardFocusLength.minutes(stored: "nonsense"), 25)
        XCTAssertEqual(BoardFocusLength.minutes(stored: ""), 25)
    }

    func testDraggingLeftBringsLongerLengthsIn() {
        // Ten points a minute, the same spacing the ticks are drawn at.
        XCTAssertEqual(BoardFocusLength.minutes(start: 25, translation: -120), 37)
        XCTAssertEqual(BoardFocusLength.minutes(start: 25, translation: 100), 15)
        XCTAssertEqual(BoardFocusLength.minutes(start: 25, translation: 0), 25)
        // Nearest minute, so a drag left short of halfway stays put.
        XCTAssertEqual(BoardFocusLength.minutes(start: 25, translation: -4), 25)
        XCTAssertEqual(BoardFocusLength.minutes(start: 25, translation: -6), 26)
    }

    func testTheDrumStopsAtBothEnds() {
        XCTAssertEqual(BoardFocusLength.minutes(start: 25, translation: -10_000), 120)
        XCTAssertEqual(BoardFocusLength.minutes(start: 25, translation: 10_000), 1)
        XCTAssertEqual(BoardFocusLength.continuous(start: 120, translation: -500), 120)
        XCTAssertEqual(BoardFocusLength.continuous(start: 1, translation: 500), 1)
        XCTAssertEqual(BoardFocusLength.continuous(start: 25, translation: -25), 27.5)
    }

    func testDetentsAreMinutesAndLandmarksNeverPixels() {
        XCTAssertNil(BoardFocusLength.detent(from: 25, to: 25))
        XCTAssertEqual(BoardFocusLength.detent(from: 25, to: 26), .minute)
        XCTAssertEqual(BoardFocusLength.detent(from: 37, to: 38), .minute)
        // Landing on a five-minute mark, in either direction.
        XCTAssertEqual(BoardFocusLength.detent(from: 24, to: 25), .landmark)
        XCTAssertEqual(BoardFocusLength.detent(from: 46, to: 45), .landmark)
        // A fast drag jumping over the mark still feels it.
        XCTAssertEqual(BoardFocusLength.detent(from: 24, to: 27), .landmark)
        XCTAssertEqual(BoardFocusLength.detent(from: 27, to: 24), .landmark)
        // Leaving a mark does not repeat it.
        XCTAssertEqual(BoardFocusLength.detent(from: 25, to: 24), .minute)
        // Both ends are landmarks; leaving one is an ordinary minute.
        XCTAssertEqual(BoardFocusLength.detent(from: 2, to: 1), .landmark)
        XCTAssertEqual(BoardFocusLength.detent(from: 119, to: 120), .landmark)
        XCTAssertEqual(BoardFocusLength.detent(from: 1, to: 2), .minute)
    }

    func testOnlySidewaysDragsTurnTheWheel() {
        XCTAssertTrue(BoardFocusLength.acceptsDrag(translation: CGSize(width: -30, height: 6)))
        XCTAssertTrue(BoardFocusLength.acceptsDrag(translation: CGSize(width: 12, height: -12)))
        XCTAssertFalse(BoardFocusLength.acceptsDrag(translation: CGSize(width: 4, height: 40)))
        XCTAssertFalse(BoardFocusLength.acceptsDrag(translation: CGSize(width: -4, height: -40)))
    }

    func testOnlyTheVisibleWindowOfTicksIsDrawn() {
        XCTAssertEqual(BoardFocusLength.visibleMinutes(around: 25, width: 300), 9...41)
        XCTAssertEqual(BoardFocusLength.visibleMinutes(around: 1, width: 300), 1...17)
        XCTAssertEqual(BoardFocusLength.visibleMinutes(around: 120, width: 300), 104...120)
        XCTAssertEqual(BoardFocusLength.visibleMinutes(around: 25, width: 0), 24...26)
    }

    func testExactTextReadsProperly() {
        XCTAssertEqual(BoardFocusLength.label(1), "1 minute")
        XCTAssertEqual(BoardFocusLength.label(37), "37 minutes")
        XCTAssertEqual(BoardFocusLength.label(120), "120 minutes")
    }

    func testEveryWheelLengthIsARealTimerTheLiveActivityCanCarry() {
        for minutes in BoardFocusLength.range {
            let length = TimeInterval(minutes * 60)
            XCTAssertEqual(
                FocusLiveActivityPlan.make(started: now, elapsed: 0, length: length, now: now),
                .running(endsAt: now.addingTimeInterval(length), total: length),
                "\(minutes) minutes")
        }
    }
}
