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
        // Every length the Board actually offers is inside the bound.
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
