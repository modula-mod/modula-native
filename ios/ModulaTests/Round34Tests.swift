import XCTest
@testable import Modula

@MainActor
final class Round34Tests: XCTestCase {
    func testPreviewLength() {
        XCTAssertFalse(ActivityPreviewLength.isLong("Short reply"))
        XCTAssertTrue(ActivityPreviewLength.isLong(String(repeating: "a", count: 141)))
        XCTAssertTrue(ActivityPreviewLength.isLong("one\ntwo\nthree\nfour"))
        XCTAssertFalse(ActivityPreviewLength.isLong("one\ntwo\nthree"))
    }

    func testSectionsCacheBuildsOncePerInput() {
        ActivitySectionsCache.reset()
        let start = ActivitySectionsCache.builds
        var calls = 0
        let build: () -> ActivitySectionsCache.Sections = { calls += 1; return [] }
        _ = ActivitySectionsCache.sections(events: [], newIDs: [], build: build)
        _ = ActivitySectionsCache.sections(events: [], newIDs: [], build: build)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(ActivitySectionsCache.builds - start, 1)
        // A new day rebuilds (Today / This week labels move).
        _ = ActivitySectionsCache.sections(events: [], newIDs: [], now: Date().addingTimeInterval(2 * 86_400), build: build)
        XCTAssertEqual(calls, 2)
        ActivitySectionsCache.reset()
    }
}
