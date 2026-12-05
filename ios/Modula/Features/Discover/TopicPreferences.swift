import Foundation

/// P10 — "Your Algorithm" topic controls (IG model).
///
/// A topic IS a hashtag in Modula (no separate topic store), so preferences are keyed
/// by the normalised hashtag (lowercased, no leading '#'; see `HashtagTag`).
///
/// The server is the source of truth (`GET|PUT|DELETE /v1/me/algorithm/topics`,
/// server #364): the server enforces the preference in Explore ranking — `more`
/// boosts, `less` demotes, `muted` excludes the topic from Explore. A muted topic
/// stays muted until the viewer changes it; a refresh alone never unhides it, and
/// the controls never affect an explicit hashtag timeline or topic feed.
///
/// The on-device store below is ONLY the offline fallback cache: when the fetch
/// fails the sheet shows these cached preferences marked stale; when it succeeds
/// the server wins. The cache is cleared on sign-out / account switch so one
/// account's preferences are never served to the next.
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
        case .more: "Show it first in Explore"
        case .less: "Show it last in Explore"
        case .hidden: "Never show it in Explore"
        }
    }

    /// Server wire value: the server calls `.hidden` "muted".
    var serverValue: String {
        switch self {
        case .more: "more"
        case .less: "less"
        case .hidden: "muted"
        }
    }

    /// Server wire value → local case. Accepts "muted" (server) and "hidden"
    /// (older local cache); unknown values are dropped, never stored.
    static func fromServerValue(_ raw: String?) -> TopicPreference? {
        switch raw?.lowercased() {
        case "more": .more
        case "less": .less
        case "muted", "hidden": .hidden
        default: nil
        }
    }
}

enum TopicPreferences {
    static let storageKey = "discover.topics.preferences.v1"
    static let limit = 200

    /// Tolerant decode: unknown values and malformed JSON fall back to empty rather
    /// than crashing the sheet (preferences are best-effort, never load-bearing).
    /// Decodes per value so one unknown preference never drops the rest, and
    /// accepts both the server "muted" and the older local "hidden" spellings.
    static func decode(_ raw: String) -> [String: TopicPreference] {
        guard let data = raw.data(using: .utf8), !data.isEmpty else { return [:] }
        guard let decoded = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        var out: [String: TopicPreference] = [:]
        for (key, value) in decoded {
            if let preference = TopicPreference.fromServerValue(value) {
                out[HashtagTag.normalized(key)] = preference
            }
        }
        return out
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
