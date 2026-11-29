import XCTest
@testable import Modula

/// Round 12: calls UI, video playback, launch / memory / scrolling speed.
final class Round12Tests: XCTestCase {

    // MARK: Memory

    func testImageCacheLimitsScaleWithDeviceMemory() {
        let gb: UInt64 = 1_024 * 1_024 * 1_024
        let mb = 1_024 * 1_024
        XCTAssertEqual(ModulaRemoteImageCache.limits(physicalMemory: 2 * gb).large, 48 * mb)
        XCTAssertEqual(ModulaRemoteImageCache.limits(physicalMemory: 4 * gb - gb / 4).large, 96 * mb)
        XCTAssertEqual(ModulaRemoteImageCache.limits(physicalMemory: 6 * gb - gb / 4).large, 140 * mb)
        XCTAssertEqual(ModulaRemoteImageCache.limits(physicalMemory: 8 * gb).large, 180 * mb)
        // The small tier (avatars) always gets a budget, but never more than the large one.
        for memory in [1 * gb, 3 * gb, 6 * gb, 12 * gb] {
            let limits = ModulaRemoteImageCache.limits(physicalMemory: memory)
            XCTAssertGreaterThan(limits.small, 0)
            XCTAssertLessThan(limits.small, limits.large)
        }
    }

    // MARK: Launch

    func testBundledManifestJSONIsKeyedByIDOnDemand() {
        let data = Data(#"[{"id":"a","v":1},{"id":"b"},{"noid":true}]"#.utf8)
        let byID = ModuleRuntimeController.manifestJSONByID(data)
        XCTAssertEqual(Set(byID.keys), ["a", "b"])
        XCTAssertTrue(ModuleRuntimeController.manifestJSONByID(nil).isEmpty)
        XCTAssertTrue(ModuleRuntimeController.manifestJSONByID(Data("{}".utf8)).isEmpty)
    }
}
