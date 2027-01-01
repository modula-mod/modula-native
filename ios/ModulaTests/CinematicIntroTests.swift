import UIKit
import XCTest
@testable import Modula

final class CinematicIntroTests: XCTestCase {
    func testScriptIsModulasOwnWordsInOrder() {
        XCTAssertEqual(CinematicIntroScript.lines, [
            "Software changed without asking.",
            "Your digital, assembled by you.",
            "Update only if you want.",
            "We own the infrastructure.",
            "You own the data.",
        ])
        XCTAssertEqual(CinematicIntroScript.logoBeat, 5)
    }

    func testFilmStaysShort() {
        XCTAssertGreaterThan(CinematicIntroScript.totalDuration, 6)
        XCTAssertLessThan(CinematicIntroScript.totalDuration, 10,
                          "A first launch is a door, not a forty-second lock")
    }

    func testTheHoldFollowsTheReading() {
        // No line is rushed under a floor, a longer thought stands
        // longer than a shorter one, and the promise before the
        // flower gets the longest beat of all.
        for index in CinematicIntroScript.lines.indices {
            XCTAssertGreaterThanOrEqual(CinematicIntroScript.hold(forLineAt: index), 0.9,
                                        CinematicIntroScript.lines[index])
            XCTAssertGreaterThan(CinematicIntroScript.wordCount(ofLineAt: index), 0)
        }
        XCTAssertGreaterThan(CinematicIntroScript.hold(forLineAt: 1),
                             CinematicIntroScript.hold(forLineAt: 0),
                             "Five words stand longer than four")
        XCTAssertEqual(CinematicIntroScript.hold(forLineAt: 4),
                       CinematicIntroScript.lines.indices
                           .map(CinematicIntroScript.hold(forLineAt:)).max(),
                       "You own the data. is the line the flower answers")
        XCTAssertEqual(CinematicIntroScript.hold(forLineAt: -1), 0)
        XCTAssertEqual(CinematicIntroScript.hold(forLineAt: CinematicIntroScript.logoBeat), 0)
        XCTAssertEqual(CinematicIntroScript.wordCount(ofLineAt: CinematicIntroScript.logoBeat), 0)
    }

    func testOnlyAGenuinelyNewFrontDoorGetsTheFilm() {
        XCTAssertTrue(CinematicIntroScript.shouldShow(
            hasSeenIntro: false, hasSeenOnboarding: false, hasPendingRoute: false))
        XCTAssertFalse(CinematicIntroScript.shouldShow(
            hasSeenIntro: true, hasSeenOnboarding: false, hasPendingRoute: false))
        XCTAssertFalse(CinematicIntroScript.shouldShow(
            hasSeenIntro: false, hasSeenOnboarding: true, hasPendingRoute: false),
            "Somebody already onboarded is not introduced again")
        XCTAssertFalse(CinematicIntroScript.shouldShow(
            hasSeenIntro: false, hasSeenOnboarding: false, hasPendingRoute: true),
            "A followed link never waits behind a film")
    }

    func testSeenStoreIsOnceAndDeviceLocal() throws {
        let suite = "intro-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CinematicIntroStore(defaults: defaults)
        XCTAssertFalse(store.hasSeenIntro)
        store.markSeen()
        XCTAssertTrue(store.hasSeenIntro)
        XCTAssertTrue(CinematicIntroStore(defaults: defaults).hasSeenIntro)
    }

    func testRealBrandAssetsExist() {
        XCTAssertNotNil(UIImage(named: "ModulaAppIcon"))
        XCTAssertNotNil(UIImage(named: "ModulaWordmark"))
    }
}


final class LaunchWordmarkLandingTests: XCTestCase {
    @MainActor
    func testReportsOnlyWhileArmed() {
        let landing = LaunchWordmarkLanding()
        XCTAssertTrue(landing.isArmed)
        XCTAssertNil(landing.headerFrame)

        let frame = CGRect(x: 16, y: 68, width: 93, height: 26)
        landing.reportHeaderFrame(frame)
        XCTAssertEqual(landing.headerFrame, frame)

        landing.disarm()
        XCTAssertFalse(landing.isArmed)
        XCTAssertNil(landing.headerFrame, "Disarming clears the last report")

        landing.reportHeaderFrame(frame)
        XCTAssertNil(landing.headerFrame, "A disarmed landing takes no reports")

        landing.arm()
        XCTAssertTrue(landing.isArmed)
        XCTAssertNil(landing.headerFrame, "Arming starts from no report")
        landing.reportHeaderFrame(frame)
        XCTAssertEqual(landing.headerFrame, frame)
    }

    @MainActor
    func testEmptyFramesAreNotReports() {
        let landing = LaunchWordmarkLanding()
        landing.reportHeaderFrame(.zero)
        XCTAssertNil(landing.headerFrame)
        landing.reportHeaderFrame(CGRect(x: 0, y: 0, width: 10, height: 0))
        XCTAssertNil(landing.headerFrame)
        landing.reportHeaderFrame(CGRect(x: 0, y: 0, width: 0, height: 10))
        XCTAssertNil(landing.headerFrame)
    }
}
