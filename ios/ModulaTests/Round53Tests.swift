import XCTest
@testable import Modula

@MainActor
final class Round53Tests: XCTestCase {
    private let url = URL(string: "https://example.com/v.mp4")!

    func testPositionsSaveAndIgnoreEdges() {
        ModulaViewerPositions.reset()
        ModulaViewerPositions.save(2, duration: 100, for: url)
        XCTAssertNil(ModulaViewerPositions.position(for: url))
        ModulaViewerPositions.save(40, duration: 100, for: url)
        XCTAssertEqual(ModulaViewerPositions.position(for: url), 40)
        ModulaViewerPositions.save(98, duration: 100, for: url)
        XCTAssertNil(ModulaViewerPositions.position(for: url))
        ModulaViewerPositions.save(.nan, duration: nil, for: url)
        XCTAssertNil(ModulaViewerPositions.position(for: url))
    }

    func testPositionsAreCapped() {
        ModulaViewerPositions.reset()
        for i in 0..<(ModulaViewerPositions.limit + 3) {
            ModulaViewerPositions.save(30, duration: nil, for: URL(string: "https://example.com/\(i).mp4")!)
        }
        XCTAssertNil(ModulaViewerPositions.position(for: URL(string: "https://example.com/0.mp4")!))
        XCTAssertEqual(ModulaViewerPositions.position(for: URL(string: "https://example.com/\(ModulaViewerPositions.limit + 2).mp4")!), 30)
    }
}
