import Foundation

/// Round 14: the story quick-reaction row leads with the emoji you actually use.
/// Stored on this iPhone as a short newline-separated list (newest first).
enum StoryQuickReactionOrder {
    static let storageKey = "stories.quickReactions.recent.v1"
    static let maxRecent = 4

    static func decode(_ raw: String) -> [String] {
        raw.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    /// Records a use: moves the emoji to the front and keeps the list short.
    static func recording(_ emoji: String, into raw: String) -> String {
        var list = decode(raw).filter { $0 != emoji }
        list.insert(emoji, at: 0)
        return list.prefix(maxRecent).joined(separator: "\n")
    }

    /// Recent picks first (only ones in the row), then the rest in their usual order; same count.
    static func ordered(_ defaults: [String], recentRaw: String) -> [String] {
        let recent = decode(recentRaw).filter { defaults.contains($0) }
        return recent + defaults.filter { !recent.contains($0) }
    }
}
