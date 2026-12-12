import XCTest
@testable import Modula

@MainActor
final class Round48Tests: XCTestCase {
    func testChecklistItemsParse() {
        XCTAssertEqual(BoardChecklistStore.items(from: " Milk \n\nRun\nCall mum\na\nb\nc"), ["Milk", "Run", "Call mum", "a", "b"])
        XCTAssertTrue(BoardChecklistStore.items(from: "  \n ").isEmpty)
    }

    func testChecklistToggleRoundTripsAndClearsDaily() {
        let today = Date()
        var raw = BoardChecklistStore.toggling(1, for: "w", in: "", daily: true, now: today)
        raw = BoardChecklistStore.toggling(3, for: "w", in: raw, daily: true, now: today)
        XCTAssertEqual(BoardChecklistStore.done("w", in: raw, daily: true, now: today), [1, 3])
        raw = BoardChecklistStore.toggling(1, for: "w", in: raw, daily: true, now: today)
        XCTAssertEqual(BoardChecklistStore.done("w", in: raw, daily: true, now: today), [3])
        let tomorrow = today.addingTimeInterval(86_400 * 1.5)
        XCTAssertTrue(BoardChecklistStore.done("w", in: raw, daily: true, now: tomorrow).isEmpty)
        XCTAssertEqual(BoardChecklistStore.done("w", in: raw, daily: false, now: tomorrow), [3])
    }

    func testDayLeftPhases() {
        let midnight = Calendar.current.startOfDay(for: .now)
        let early = BoardDayLeft.progress(at: midnight.addingTimeInterval(3 * 3600), startHour: 7, endHour: 23)
        XCTAssertEqual(early.phase, .before)
        let mid = BoardDayLeft.progress(at: midnight.addingTimeInterval(15 * 3600), startHour: 7, endHour: 23)
        XCTAssertEqual(mid.phase, .during)
        XCTAssertEqual(mid.fraction, 0.5, accuracy: 0.001)
        XCTAssertEqual(BoardDayLeft.remainingText(mid.remaining), "8h")
        XCTAssertEqual(BoardDayLeft.progress(at: midnight.addingTimeInterval(23.5 * 3600), startHour: 7, endHour: 23).phase, .after)
    }

    func testNewKindsAreRegistered() {
        XCTAssertEqual(BoardWidgetKind.checklist.category, .productivity)
        XCTAssertEqual(BoardWidgetKind.dayLeft.category, .time)
        XCTAssertFalse(BoardWidgetKind.dayLeft.sizes.isEmpty)
    }

    func testSmallChecklistShowsWhatIsStillToDo() {
        XCTAssertEqual(BoardChecklistStore.visibleIndices(itemCount: 5, done: [], limit: 3), [0, 1, 2])
        XCTAssertEqual(BoardChecklistStore.visibleIndices(itemCount: 5, done: [0, 1], limit: 3), [2, 3, 4],
                       "The fourth and fifth things must become reachable, not stay hidden")
        XCTAssertEqual(BoardChecklistStore.visibleIndices(itemCount: 5, done: [0, 1, 2, 3], limit: 3), [4, 0, 1])
        XCTAssertEqual(BoardChecklistStore.visibleIndices(itemCount: 3, done: [0], limit: 5), [0, 1, 2],
                       "Room for everything keeps the written order")
        XCTAssertTrue(BoardChecklistStore.visibleIndices(itemCount: 0, done: [], limit: 3).isEmpty)
    }

    // MARK: Screen pass C — changed settings (here, not Round47Tests,
    // which open PR #648 owns; its count/coverage assertions need
    // 56 -> 68 and "chat effects" -> "Gesture Navigation" when it lands)

    private func scratchDefaults() -> UserDefaults {
        let name = "screenC.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testGestureAndDeviceControlsAreListedAndResettable() {
        let d = scratchDefaults()
        d.set(false, forKey: "settings.gestures.pullToSearch")
        d.set("archive", forKey: "messages.swipe.leading")
        d.set(true, forKey: "settings.downloads.allowCellular")
        XCTAssertEqual(Set(SettingsChangedDefaults.changed(in: d).map(\.key)),
                       ["settings.gestures.pullToSearch", "messages.swipe.leading",
                        "settings.downloads.allowCellular"])
        XCTAssertEqual(SettingsChangedDefaults.entries.count, 68)
        XCTAssertTrue(SettingsChangedDefaults.resetAll(in: d).isEmpty)
        XCTAssertTrue(SettingsChangedDefaults.changed(in: d).isEmpty)
    }

    func testRawGestureValuesAreDescribedInTheControlsOwnWords() {
        XCTAssertEqual(SettingsChangedDefaults.describe(.string(""), forKey: "messages.doubleTapReaction"), "Last used")
        XCTAssertEqual(SettingsChangedDefaults.describe(.string(""), forKey: "messages.swipe.trailing"), "Pin, Archive, Mute")
        XCTAssertEqual(SettingsChangedDefaults.describe(.string("readToggle"), forKey: "messages.swipe.leading"), "Read / Unread")
        XCTAssertEqual(SettingsChangedDefaults.describe(.string("nope"), forKey: "messages.swipe.leading"), "Not recognised")
    }

    func testSameSwipeBothWaysIsSaidOutLoudAndNothingElseIs() {
        let d = scratchDefaults()
        XCTAssertTrue(SettingsChangedDefaults.gestureConflicts(in: d).isEmpty)
        d.set("archive", forKey: "messages.swipe.leading")
        XCTAssertTrue(SettingsChangedDefaults.gestureConflicts(in: d).isEmpty)
        d.set("archive", forKey: "messages.swipe.trailing")
        XCTAssertEqual(SettingsChangedDefaults.gestureConflicts(in: d).count, 1)
        d.set("mute", forKey: "messages.swipe.trailing")
        XCTAssertTrue(SettingsChangedDefaults.gestureConflicts(in: d).isEmpty)
    }
}
