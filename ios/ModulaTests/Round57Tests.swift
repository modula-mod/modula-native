import XCTest
@testable import Modula

final class Round57Tests: XCTestCase {
    func testParcelNumbers() {
        let ups = MessageSmartDetail.scan("Your parcel 1Z999AA10123456784 is on its way")
        XCTAssertEqual(ups.first { $0.kind == .parcel }?.value, "1Z999AA10123456784")
        let rm = MessageSmartDetail.scan("Royal Mail tracking AB123456789GB, arriving today")
        XCTAssertEqual(rm.first { $0.kind == .parcel }?.url.host, "www.royalmail.com")
    }

    func testCheapRejects() {
        XCTAssertFalse(MessageSmartDetail.mightContain("hello there"))
        XCTAssertFalse(MessageSmartDetail.mightContain("ok 1"))
        XCTAssertTrue(MessageSmartDetail.scan("see you at 5").filter { $0.kind == .parcel }.isEmpty)
    }

    func testTitles() {
        let d = MessageSmartDetail(kind: .address, value: "1 Infinite Loop", url: URL(string: "https://maps.apple.com/?q=x")!)
        XCTAssertEqual(d.title, "Open in Maps")
        XCTAssertEqual(d.id, "address:1 Infinite Loop")
    }
}
