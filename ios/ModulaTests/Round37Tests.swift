import XCTest
@testable import Modula

@MainActor
final class Round37Tests: XCTestCase {
    func testSoundTitles() {
        XCTAssertEqual(ReelSoundPillText.title(audio: nil, creator: "Ana"), "Original audio · Ana")
        XCTAssertEqual(ReelSoundPillText.title(audio: ReelAudio(title: "Song", artist: "Band"), creator: "Ana"), "Band · Song")
        XCTAssertEqual(ReelSoundPillText.title(audio: ReelAudio(title: "Song", artist: nil), creator: "Ana"), "Song")
    }

    func testChipOverflow() {
        let few = ReelSoundPillText.chips(["#a", "#b"])
        XCTAssertEqual(few.shown, ["#a", "#b"])
        XCTAssertEqual(few.more, 0)
        let many = ReelSoundPillText.chips(["#a", "#b", "#c", "#d", "#e", "#f"])
        XCTAssertEqual(many.shown.count, 4)
        XCTAssertEqual(many.more, 2)
    }
}
