import SwiftUI

// Round 25: Settings search. Matched words are highlighted in results, and a "Did you mean…"
// chip appears when a typo finds nothing (edit distance over every setting's title and terms).

enum ModulaSearchHighlight {
    /// `text` with every case-insensitive occurrence of `query` in bold (and the rest unchanged).
    static func attributed(_ text: String, query: String) -> AttributedString {
        var out = AttributedString(text)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return out }
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let r = text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: searchStart..<text.endIndex) {
            if let lower = AttributedString.Index(r.lowerBound, within: out),
               let upper = AttributedString.Index(r.upperBound, within: out) {
                out[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
            }
            searchStart = r.upperBound
        }
        return out
    }
}

enum SettingsSearchSuggest {
    /// Every distinct lower-cased word a setting can be found by (titles + search terms), built once.
    /// Only destinations this build actually offers contribute, so a
    /// suggestion never leads to a hidden preview or developer page.
    static let vocabulary: [String] = vocabulary(developerMode: SettingsEligibility.currentDeveloperMode)

    static func vocabulary(developerMode: Bool) -> [String] {
        var seen = Set<String>()
        var words: [String] = []
        for d in SettingsRegistry.destinations where SettingsEligibility.decision(for: d, developerMode: developerMode) != .hidden {
            for phrase in [d.title] + d.searchTerms {
                for w in phrase.lowercased().split(whereSeparator: { !$0.isLetter }) where w.count >= 3 {
                    let s = String(w)
                    if seen.insert(s).inserted { words.append(s) }
                }
            }
        }
        return words
    }

    /// Closest vocabulary word to a mistyped query (distance ≤ 1 for short words, ≤ 2 from 6 letters).
    static func suggestion(for query: String, in words: [String] = vocabulary) -> String? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.count >= 3, !words.contains(q) else { return nil }
        let limit = q.count >= 6 ? 2 : 1
        var best: (word: String, distance: Int)?
        for w in words where abs(w.count - q.count) <= limit {
            let d = distance(q, w)
            if d <= limit, d < (best?.distance ?? .max) { best = (w, d) }
        }
        return best?.word
    }

    /// Levenshtein distance (small strings only).
    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }
}

/// "Did you mean ‘privacy’?" chip under the no-results state.
struct SettingsDidYouMean: View {
    let query: String
    var apply: (String) -> Void

    var body: some View {
        if let word = SettingsSearchSuggest.suggestion(for: query) {
            HStack(spacing: 8) {
                Text("Did you mean").font(.subheadline).foregroundStyle(.secondary)
                ModulaChip(title: word, symbol: "sparkle.magnifyingglass") { apply(word) }
                    .accessibilityIdentifier("settings.search.didYouMean")
            }
            .frame(maxWidth: .infinity)
            .transition(.opacity)
        }
    }
}
