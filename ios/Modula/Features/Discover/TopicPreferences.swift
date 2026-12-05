import Foundation

/// P10 — "Your Algorithm" topic controls (IG model).
///
/// A topic IS a hashtag in Modula (no separate topic store), so preferences are keyed
/// by the normalised hashtag (lowercased, no leading '#'; see `HashtagTag`).
///
/// Stored on this iPhone only (one AppStorage JSON string, same pattern as
/// `DiscoverHiddenPeople`). There is no server-side topic-preferences endpoint yet —
/// the server P10 agent is building the hashtag timeline + Explore ranking in
/// parallel. When a preferences endpoint lands, this type is the seam: swap
/// `load()` / `save()` for repository calls and keep the model and the UI untouched.
///
/// Preferences are device-level on purpose (like hidden people): they survive
/// sign-out / account switch, because they describe what this person wants to see,
/// not what an account owns.
enum TopicPreference: String, Codable, CaseIterable, Sendable {
    case more
    case less
    case hidden

    var title: String {
        switch self {
        case .more: "See more"
        case .less: "See less"
        case .hidden: "Hide"
        }
    }

    var detail: String {
        switch self {
        case .more: "Show it first in Explore and Topics"
        case .less: "Show it last in Explore and Topics"
        case .hidden: "Never show it in Discover or Explore"
        }
    }
}

enum TopicPreferences {
    static let storageKey = "discover.topics.preferences.v1"
    static let limit = 200

    /// Tolerant decode: unknown values and malformed JSON fall back to empty rather
    /// than crashing the sheet (preferences are best-effort, never load-bearing).
    static func decode(_ raw: String) -> [String: TopicPreference] {
        guard let data = raw.data(using: .utf8), !data.isEmpty else { return [:] }
        do {
            let decoded = try JSONDecoder().decode([String: TopicPreference].self, from: data)
            return Dictionary(uniqueKeysWithValues: decoded.map { (HashtagTag.normalized($0.key), $0.value) })
        } catch {
            return [:]
        }
    }

    static func encode(_ prefs: [String: TopicPreference]) -> String {
        let trimmed = prefs.count > limit ? Dictionary(uniqueKeysWithValues: Array(prefs.prefix(limit))) : prefs
        guard let data = try? JSONEncoder().encode(trimmed),
              let raw = String(data: data, encoding: .utf8) else { return "{}" }
        return raw
    }

    static func preference(for key: String, in prefs: [String: TopicPreference]) -> TopicPreference? {
        prefs[HashtagTag.normalized(key)]
    }

    /// Returns the new map after setting (or clearing, when `preference` is nil)
    /// one topic. Keys are always stored normalised.
    static func setting(_ preference: TopicPreference?, for key: String, in prefs: [String: TopicPreference]) -> [String: TopicPreference] {
        var next = prefs
        let normalized = HashtagTag.normalized(key)
        guard !normalized.isEmpty else { return prefs }
        if let preference {
            next[normalized] = preference
        } else {
            next.removeValue(forKey: normalized)
        }
        if next.count > limit {
            // Oldest-first is unknowable from a dictionary; drop an arbitrary
            // non-hidden entry before a hidden one (hiding is the deliberate act).
            if let droppable = next.first(where: { $0.value != .hidden })?.key {
                next.removeValue(forKey: droppable)
            }
        }
        return next
    }
}
