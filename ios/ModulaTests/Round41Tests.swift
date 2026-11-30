import XCTest
@testable import Modula

@MainActor
final class Round41Tests: XCTestCase {
    func testFindsCodes() {
        XCTAssertEqual(MessageOneTimeCode.scan("Your Modula code is 482913"), "482913")
        XCTAssertEqual(MessageOneTimeCode.scan("OTP: 5521. Don't share it."), "5521")
        XCTAssertEqual(MessageOneTimeCode.scan("Verification code 482 913"), "482913")
        XCTAssertEqual(MessageOneTimeCode.scan("Use 771-204 to sign in"), "771204")
        XCTAssertEqual(MessageOneTimeCode.scan("Your login code for 2026 is 90817"), "90817")
    }

    func testIgnoresNonCodes() {
        XCTAssertNil(MessageOneTimeCode.scan("See you at 1930 by the station"))
        XCTAssertNil(MessageOneTimeCode.scan("The code review is at 3"))
        XCTAssertNil(MessageOneTimeCode.scan("Went shopping, back at 1930"))
        XCTAssertNil(MessageOneTimeCode.scan("Codes 1234 and 5678"))
        XCTAssertNil(MessageOneTimeCode.extract("hello"))
    }

    func testDisplayAndMemo() {
        XCTAssertEqual(MessageOneTimeCode.display("482913"), "482 913")
        XCTAssertEqual(MessageOneTimeCode.display("5521"), "5521")
        let text = "Your security code: 123456"
        XCTAssertEqual(MessageOneTimeCode.extract(text), "123456")
        XCTAssertEqual(MessageOneTimeCode.extract(text), "123456")
    }

    func testPhoneNumbersBecomeTelLinks() {
        let attributed = MessageLinkText.attributed("Call me on +44 7700 900123 later")
        let links = attributed.runs.compactMap(\.link)
        XCTAssertEqual(links.first?.scheme, "tel")
        // Same text again comes from the memo and is identical.
        XCTAssertEqual(MessageLinkText.attributed("Call me on +44 7700 900123 later"), attributed)
    }
}
