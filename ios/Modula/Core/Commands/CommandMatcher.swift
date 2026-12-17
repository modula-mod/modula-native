import Foundation

/// Deterministic command ranking. Not AI. No third-party fuzzy library.
enum CommandMatcher {
    static func match(
        query: String,
        in commands: [ModulaCommand],
        recentIDs: [CommandID] = [],
        limit: Int = 40
    ) -> [CommandMatch] {
        let normalized = normalize(query)
        guard !normalized.isEmpty else { return [] }

        let recentBoost: [CommandID: Int] = Dictionary(
            uniqueKeysWithValues: recentIDs.enumerated().map { ($0.element, max(0, 12 - $0.offset)) }
        )

        var matches: [CommandMatch] = []
        matches.reserveCapacity(min(commands.count, limit * 2))

        for command in commands {
            guard command.availability == .available || command.availability == .requiresSignIn else { continue }
            // Recency only ranks a real match: adding the boost first made
            // every recent command "match" every query.
            let base = score(command: command, query: normalized)
            let score = base + (recentBoost[command.id] ?? 0)
            if base > 0 {
                matches.append(CommandMatch(command: command, score: score))
            }
        }

        matches.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.command.title.localizedCaseInsensitiveCompare($1.command.title) == .orderedAscending
        }
        if matches.count > limit {
            matches = Array(matches.prefix(limit))
        }
        return matches
    }

    static func score(command: ModulaCommand, query: String) -> Int {
        let q = normalize(query)
        guard !q.isEmpty else { return 0 }

        let candidates = ([command.title, command.subtitle].compactMap { $0 } + command.aliases)
            .map(normalize)
            .filter { !$0.isEmpty }

        var best = 0
        for candidate in candidates {
            best = max(best, tierScore(candidate: candidate, query: q))
        }

        // Multi-word queries ("open saved", "notif settings"): the whole
        // phrase rarely appears verbatim in one field, so score word by
        // word against everything the command calls itself. Every word
        // must hit somewhere; the weakest word caps the result.
        if best == 0 {
            let words = q.split(separator: " ").map(String.init)
            if words.count > 1 {
                let blob = candidates.joined(separator: " ")
                var weakest = Int.max
                for word in words {
                    let wordBest = candidates.reduce(0) { max($0, tierScore(candidate: $1, query: word)) }
                    let hit = max(wordBest, tierScore(candidate: blob, query: word))
                    if hit == 0 { weakest = 0; break }
                    weakest = min(weakest, hit)
                }
                if weakest > 0 { best = max(best, weakest) }
            }
        }
        return best
    }

    /// One candidate string against one query: exact, prefix, word
    /// prefix, substring, then subsequence fuzzy — in that order.
    private static func tierScore(candidate: String, query: String) -> Int {
        if candidate == query { return 100 }
        if candidate.hasPrefix(query) { return 80 }
        if wordPrefix(candidate, query: query) { return 65 }
        if candidate.contains(query) { return 40 }
        return fuzzyScore(candidate, query: query)
    }

    static func normalize(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    }

    private static func wordPrefix(_ candidate: String, query: String) -> Bool {
        let words = candidate.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "_" })
        return words.contains { $0.hasPrefix(query) }
    }

    /// Subsequence fuzzy: every query character appears in the candidate
    /// in order ("crpst" finds "Create Post"). The score starts at 30 and
    /// loses a point per skipped character after the match begins, so
    /// tight matches outrank sprawling ones and any fuzzy hit stays
    /// below a plain substring hit (40). Deterministic, no library.
    private static func fuzzyScore(_ candidate: String, query: String) -> Int {
        guard query.count >= 2, candidate.count >= query.count else { return 0 }
        let c = Array(candidate)
        let q = Array(query)
        var ci = 0
        var qi = 0
        var gaps = 0
        var started = false
        while ci < c.count && qi < q.count {
            if c[ci] == q[qi] {
                started = true
                qi += 1
            } else if started {
                gaps += 1
            }
            ci += 1
        }
        guard qi == q.count else { return 0 }
        return max(10, 30 - gaps)
    }
}
