import Foundation

/// Round 53: where you stopped in a video opened in the full-screen viewer, so swiping away and
/// back (or reopening it this session) resumes instead of starting over. Memory only, main actor,
/// at most `limit` videos; the near-start and near-end are treated as "from the beginning".
@MainActor
enum ModulaPlaybackPositions {
    static let limit = 50
    static let margin: Double = 5
    private static var positions: [String: Double] = [:]
    private static var order: [String] = []

    static func position(for url: URL) -> Double? { positions[url.absoluteString] }

    static func save(_ seconds: Double, duration: Double?, for url: URL) {
        let key = url.absoluteString
        let nearEnd = duration.map { $0.isFinite && $0 > 0 && seconds >= $0 - margin } ?? false
        guard seconds.isFinite, seconds > margin, !nearEnd else {
            clear(url)
            return
        }
        positions[key] = seconds
        order.removeAll { $0 == key }
        order.append(key)
        if order.count > limit {
            let drop = order.removeFirst()
            positions[drop] = nil
        }
    }

    static func clear(_ url: URL) {
        let key = url.absoluteString
        positions[key] = nil
        order.removeAll { $0 == key }
    }

    static func reset() {
        positions = [:]
        order = []
    }
}
