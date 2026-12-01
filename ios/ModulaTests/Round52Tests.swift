import XCTest
@testable import Modula

final class Round52Tests: XCTestCase {
    func testHiddenPeopleRoundTrip() {
        var raw = DiscoverHiddenPeople.adding("a", to: "")
        raw = DiscoverHiddenPeople.adding("b", to: raw)
        raw = DiscoverHiddenPeople.adding("a", to: raw) // no duplicate
        XCTAssertEqual(DiscoverHiddenPeople.ids(raw), ["a", "b"])
        raw = DiscoverHiddenPeople.removing("a", from: raw)
        XCTAssertEqual(DiscoverHiddenPeople.ids(raw), ["b"])
        XCTAssertTrue(DiscoverHiddenPeople.ids("").isEmpty)
    }

    func testHiddenPeopleIsCapped() {
        var raw = ""
        for i in 0..<(DiscoverHiddenPeople.limit + 5) { raw = DiscoverHiddenPeople.adding("p\(i)", to: raw) }
        XCTAssertEqual(DiscoverHiddenPeople.ids(raw).count, DiscoverHiddenPeople.limit)
    }
}
