import Foundation
import XCTest
@testable import Modula

/// Find 197a: the server capacity already decoded on CommunityEvent is
/// finally read. Derived truth only -- no queue, no held places, and the
/// server stays authoritative when a response is sent.
final class CommunityEventCapacityTests: XCTestCase {
    private func event(capacity: Int?, going: Int, interested: Int = 2,
                       viewer: CommunityEventResponse? = nil) -> CommunityEvent {
        CommunityEvent(
            id: "event-1", communityID: "community-1", creatorActorID: "actor-1",
            title: "Builders evening", description: "",
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            endsAt: Date(timeIntervalSince1970: 1_800_003_600),
            timezone: "Europe/London",
            location: CommunityEventLocation(type: "online", name: nil, onlineURL: nil),
            coverURL: nil, capacity: capacity, status: "scheduled",
            goingCount: going, interestedCount: interested,
            viewerResponse: viewer, version: 1)
    }

    func testNoCapacityKeepsPlainCountsAndNeverBlocks() {
        let e = event(capacity: nil, going: 40)
        XCTAssertNil(e.placesRemaining)
        XCTAssertFalse(e.isFull)
        XCTAssertFalse(e.goingBlockedByCapacity)
        XCTAssertNil(e.capacitySummary)
        XCTAssertEqual(e.attendanceSummary, "40 going · 2 interested")
    }

    func testPlacesLeft() {
        let e = event(capacity: 10, going: 3)
        XCTAssertEqual(e.placesRemaining, 7)
        XCTAssertFalse(e.isFull)
        XCTAssertFalse(e.goingBlockedByCapacity)
        XCTAssertEqual(e.capacitySummary, "3 of 10 places taken")
        XCTAssertEqual(e.attendanceSummary, "3 of 10 places taken · 2 interested")
    }

    func testExactlyFullBlocksGoingButNotTheInterestedLine() {
        let e = event(capacity: 10, going: 10)
        XCTAssertEqual(e.placesRemaining, 0)
        XCTAssertTrue(e.isFull)
        XCTAssertTrue(e.goingBlockedByCapacity)
        XCTAssertEqual(e.capacitySummary, "Full · 10 of 10 places taken")
        XCTAssertEqual(e.attendanceSummary, "Full · 10 of 10 places taken · 2 interested")
    }

    func testInterestedViewerOnAFullEventStillCannotChooseGoing() {
        // Interested holds no place, so it grants no way past capacity.
        let e = event(capacity: 10, going: 10, viewer: .interested)
        XCTAssertTrue(e.goingBlockedByCapacity)
    }

    func testOverFullClampsPlacesRemainingButShowsTheRealCount() {
        let e = event(capacity: 10, going: 12)
        XCTAssertEqual(e.placesRemaining, 0)
        XCTAssertTrue(e.isFull)
        XCTAssertEqual(e.capacitySummary, "Full · 12 of 10 places taken")
    }

    func testAlreadyGoingOnAFullEventCanStillWithdraw() {
        let e = event(capacity: 10, going: 10, viewer: .going)
        XCTAssertTrue(e.isFull)
        XCTAssertFalse(e.goingBlockedByCapacity)
    }
}
