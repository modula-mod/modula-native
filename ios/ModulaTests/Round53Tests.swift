import XCTest
@testable import Modula

@MainActor
final class Round53Tests: XCTestCase {
    private let url = URL(string: "https://example.com/v.mp4")!

    func testPositionsSaveAndIgnoreEdges() {
        ModulaPlaybackPositions.reset()
        ModulaPlaybackPositions.save(2, duration: 100, for: url)
        XCTAssertNil(ModulaPlaybackPositions.position(for: url))
        ModulaPlaybackPositions.save(40, duration: 100, for: url)
        XCTAssertEqual(ModulaPlaybackPositions.position(for: url), 40)
        ModulaPlaybackPositions.save(98, duration: 100, for: url)
        XCTAssertNil(ModulaPlaybackPositions.position(for: url))
        ModulaPlaybackPositions.save(.nan, duration: nil, for: url)
        XCTAssertNil(ModulaPlaybackPositions.position(for: url))
    }

    func testPositionsAreCapped() {
        ModulaPlaybackPositions.reset()
        for i in 0..<(ModulaPlaybackPositions.limit + 3) {
            ModulaPlaybackPositions.save(30, duration: nil, for: URL(string: "https://example.com/\(i).mp4")!)
        }
        XCTAssertNil(ModulaPlaybackPositions.position(for: URL(string: "https://example.com/0.mp4")!))
        XCTAssertEqual(ModulaPlaybackPositions.position(for: URL(string: "https://example.com/\(ModulaPlaybackPositions.limit + 2).mp4")!), 30)
    }
}
