import XCTest
@testable import Modula

@MainActor
final class Round26Tests: XCTestCase {
    private let ids = ["photo", "camera", "file", "location", "poll", "voice"]

    func testDefaultOrderUnchanged() {
        XCTAssertEqual(ComposerAttachUsage.order(ids: ids, counts: [:], pins: []), ids)
    }

    func testPinsComeFirstInPinOrder() {
        let order = ComposerAttachUsage.order(ids: ids, counts: [:], pins: ["poll", "file", "missing"])
        XCTAssertEqual(Array(order.prefix(2)), ["poll", "file"])
        XCTAssertEqual(order.count, ids.count)
    }

    func testRecentNeedsTwoUsesAndCapsAtTwo() {
        let counts = ["voice": 5, "location": 3, "camera": 3, "file": 1]
        let order = ComposerAttachUsage.order(ids: ids, counts: counts, pins: [])
        XCTAssertEqual(Array(order.prefix(3)), ["voice", "camera", "photo"])
    }

    func testStoreRecordsAndBadges() {
        let defaults = UserDefaults(suiteName: "Round26Tests")!
        defaults.removePersistentDomain(forName: "Round26Tests")
        let store = ComposerAttachUsage(defaults: defaults)
        let options = ids.map { ModulaComposerAttachmentOption(id: $0, title: $0, systemImage: "circle") }
        store.record("file"); store.record("file")
        store.togglePin("poll")
        XCTAssertEqual(store.badge(for: "poll", among: options), .pinned)
        XCTAssertEqual(store.badge(for: "file", among: options), .recent)
        XCTAssertNil(store.badge(for: "photo", among: options))
        XCTAssertEqual(store.ordered(options).map(\.id).prefix(2), ["poll", "file"])
        store.togglePin("poll")
        XCTAssertFalse(store.isPinned("poll"))
    }
}
