import Foundation

/// Round 13: "3 min read" for long text posts (shown next to Show more while collapsed).
enum PostReadingTime {
    /// Average silent reading speed for screen text.
    static let wordsPerMinute = 230
    /// Below this a post reads in well under a minute, so no label.
    static let minimumWords = 180

    static func wordCount(_ text: String) -> Int {
        var count = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in
            count += 1
        }
        return count
    }

    /// Whole minutes, rounded up; nil when the post is too short to label.
    static func minutes(for text: String) -> Int? {
        let words = wordCount(text)
        guard words >= minimumWords else { return nil }
        return max(1, Int((Double(words) / Double(wordsPerMinute)).rounded(.up)))
    }

    static func label(for text: String) -> String? {
        minutes(for: text).map { "\($0) min read" }
    }
}
