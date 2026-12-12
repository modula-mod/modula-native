import XCTest
@testable import Modula

/// Find 241: the pure continuous-use stretch. No defaults history, no
/// notifications and no server are involved in any of these.
final class BreakReminderTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private let interval: TimeInterval = 30 * 60

    private func at(_ seconds: TimeInterval) -> Date {
        start.addingTimeInterval(seconds)
    }

    func testOffByDefaultAndIntervalValidation() {
        let defaults = UserDefaults(suiteName: "BreakReminderTests.settings")!
        defaults.removePersistentDomain(forName: "BreakReminderTests.settings")
        XCTAssertFalse(BreakReminderSettings.isEnabled(defaults: defaults))
        XCTAssertEqual(BreakReminderSettings.validatedIntervalMinutes(45), 45)
        XCTAssertEqual(BreakReminderSettings.validatedIntervalMinutes(7),
                       BreakReminderSettings.defaultIntervalMinutes)
        XCTAssertEqual(BreakReminderSettings.validatedIntervalMinutes(0),
                       BreakReminderSettings.defaultIntervalMinutes)
    }

    func testDisabledNeverAccruesOrPresents() {
        var stretch = BreakReminderStretch()
        XCTAssertFalse(stretch.evaluate(now: at(0), enabled: false, interval: interval,
                                        eligible: true, blocked: false))
        XCTAssertFalse(stretch.evaluate(now: at(4_000), enabled: false, interval: interval,
                                        eligible: true, blocked: false))
        XCTAssertEqual(stretch, BreakReminderStretch())
    }

    func testAccrualReachesDueOnceAtChosenInterval() {
        var stretch = BreakReminderStretch()
        XCTAssertFalse(stretch.evaluate(now: at(0), enabled: true, interval: interval,
                                        eligible: true, blocked: false))
        XCTAssertFalse(stretch.evaluate(now: at(1_799), enabled: true, interval: interval,
                                        eligible: true, blocked: false))
        XCTAssertTrue(stretch.evaluate(now: at(1_800), enabled: true, interval: interval,
                                       eligible: true, blocked: false))
        // Still the same one due reminder, not a growing total.
        XCTAssertTrue(stretch.evaluate(now: at(3_600), enabled: true, interval: interval,
                                       eligible: true, blocked: false))
        XCTAssertEqual(stretch.accrued, interval)
    }

    func testShortAbsencePausesWithoutCounting() {
        var stretch = BreakReminderStretch()
        _ = stretch.evaluate(now: at(0), enabled: true, interval: interval,
                             eligible: true, blocked: false)
        _ = stretch.evaluate(now: at(600), enabled: true, interval: interval,
                             eligible: false, blocked: false)
        // Four minutes away: neither counted nor a reset.
        XCTAssertFalse(stretch.evaluate(now: at(840), enabled: true, interval: interval,
                                        eligible: true, blocked: false))
        XCTAssertEqual(stretch.accrued, 600)
        XCTAssertFalse(stretch.evaluate(now: at(840 + 1_199), enabled: true, interval: interval,
                                        eligible: true, blocked: false))
        XCTAssertTrue(stretch.evaluate(now: at(840 + 1_200), enabled: true, interval: interval,
                                       eligible: true, blocked: false))
    }

    func testFiveMinuteAbsenceResetsIncludingDeferredDue() {
        var stretch = BreakReminderStretch()
        _ = stretch.evaluate(now: at(0), enabled: true, interval: interval,
                             eligible: true, blocked: false)
        _ = stretch.evaluate(now: at(600), enabled: true, interval: interval,
                             eligible: false, blocked: false)
        XCTAssertFalse(stretch.evaluate(now: at(900), enabled: true, interval: interval,
                                        eligible: true, blocked: false))
        XCTAssertEqual(stretch.accrued, 0)

        var due = BreakReminderStretch()
        _ = due.evaluate(now: at(0), enabled: true, interval: interval,
                         eligible: true, blocked: true)
        XCTAssertFalse(due.evaluate(now: at(1_800), enabled: true, interval: interval,
                                    eligible: true, blocked: true))
        XCTAssertTrue(due.isDue)
        _ = due.evaluate(now: at(1_800), enabled: true, interval: interval,
                         eligible: false, blocked: false)
        XCTAssertFalse(due.evaluate(now: at(2_100), enabled: true, interval: interval,
                                    eligible: true, blocked: false),
                       "a real break must not be greeted by the old reminder")
        XCTAssertFalse(due.isDue)
    }

    func testCallOrSheetBlockDefersThenOffersOnce() {
        var stretch = BreakReminderStretch()
        _ = stretch.evaluate(now: at(0), enabled: true, interval: interval,
                             eligible: true, blocked: false)
        // The host maps CallManager.session != nil and
        // navigation.presented != nil to this one blocked input.
        XCTAssertFalse(stretch.evaluate(now: at(1_800), enabled: true, interval: interval,
                                        eligible: true, blocked: true))
        XCTAssertFalse(stretch.evaluate(now: at(2_400), enabled: true, interval: interval,
                                        eligible: true, blocked: true))
        XCTAssertTrue(stretch.evaluate(now: at(2_401), enabled: true, interval: interval,
                                       eligible: true, blocked: false))
    }

    func testLockedOrSignedOutTimeDoesNotCount() {
        var stretch = BreakReminderStretch()
        // The host reports locked / signed-out / not-ready as ineligible.
        XCTAssertFalse(stretch.evaluate(now: at(0), enabled: true, interval: interval,
                                        eligible: false, blocked: false))
        XCTAssertFalse(stretch.evaluate(now: at(240), enabled: true, interval: interval,
                                        eligible: true, blocked: false))
        XCTAssertEqual(stretch.accrued, 0)
        XCTAssertFalse(stretch.evaluate(now: at(240 + 1_799), enabled: true, interval: interval,
                                        eligible: true, blocked: false))
    }

    func testDismissalResetAndLengthenedInterval() {
        var stretch = BreakReminderStretch()
        _ = stretch.evaluate(now: at(0), enabled: true, interval: interval,
                             eligible: true, blocked: false)
        XCTAssertTrue(stretch.evaluate(now: at(1_800), enabled: true, interval: interval,
                                       eligible: true, blocked: false))
        stretch.reset()
        XCTAssertFalse(stretch.evaluate(now: at(1_800), enabled: true, interval: interval,
                                        eligible: true, blocked: false))
        XCTAssertEqual(stretch.accrued, 0)

        var deferred = BreakReminderStretch()
        _ = deferred.evaluate(now: at(0), enabled: true, interval: interval,
                              eligible: true, blocked: true)
        _ = deferred.evaluate(now: at(1_800), enabled: true, interval: interval,
                              eligible: true, blocked: true)
        XCTAssertFalse(deferred.evaluate(now: at(1_801), enabled: true, interval: 60 * 60,
                                         eligible: true, blocked: false),
                       "lengthening the chosen interval un-dues the stretch")
    }
}
