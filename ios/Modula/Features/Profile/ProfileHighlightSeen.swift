import SwiftUI

// Round 27: highlights you haven't opened keep the bright story ring; opened ones settle to a quiet
// grey ring, like stories. "N new" sits beside the Highlights title. Kept on this iPhone only.

@MainActor @Observable
final class ProfileHighlightSeen {
    static let shared = ProfileHighlightSeen()
    static let key = "profile.highlightSeen.v1"
    nonisolated static let cap = 300

    private(set) var seen: [String]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        seen = defaults.stringArray(forKey: Self.key) ?? []
    }

    func isSeen(_ id: String) -> Bool { seen.contains(id) }

    func markSeen(_ id: String) {
        guard id != "new", !seen.contains(id) else { return }
        seen = Self.appending(id, to: seen)
        defaults.set(seen, forKey: Self.key)
    }

    /// Live (story-backed) highlights not opened yet.
    func newCount(_ items: [ProfileHighlightItem]) -> Int {
        items.filter { $0.id != "new" && $0.imageURL != nil && !seen.contains($0.id) }.count
    }

    /// Newest last; drops the oldest beyond `cap`.
    nonisolated static func appending(_ id: String, to list: [String]) -> [String] {
        var out = list.filter { $0 != id }
        out.append(id)
        return Array(out.suffix(cap))
    }
}
