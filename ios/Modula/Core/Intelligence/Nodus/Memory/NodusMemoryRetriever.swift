import Foundation

struct NodusMemoryRetriever: Sendable {
    /// Partition-scoped by construction: a specialist casebook retrieval
    /// can never see Personal memory, and the Personal can never see a
    /// casebook; quarantined (unknown-partition) items match nothing.
    /// Pinned active in-scope entries come first, most recently updated
    /// first, within the topK bound the caller sets (5 in chat, 3 in
    /// Moliboo chat — stated in the memory centre); the rest need keyword
    /// overlap.
    func retrieve(
        query: String,
        snapshot: NodusMemorySnapshot,
        conversationID: UUID?,
        topK: Int = 5,
        partition: NodusMemoryPartition = .personal,
        door: MolibooDoorAccess = .denied
    ) -> [NodusMemoryMatch] {
        // Doors (187), fail closed: the default is denied, so a caller
        // that forgets the door retrieves nothing rather than everything.
        // A never door also retrieves nothing; ask-first is prompted-only,
        // so pinned memories are not injected unprompted and only what the
        // person's own words matched can surface.
        guard topK > 0, partition.isValid, door != .denied else { return [] }
        let queryTerms = terms(query)
        let eligible = snapshot.items.filter { item in
            guard item.active, item.partition == partition else { return false }
            if item.scope == .conversation, item.conversationID != conversationID { return false }
            return true
        }
        let pinned = (door == .allowed ? eligible.filter(\.isPinned) : [])
            .sorted { $0.updatedAt > $1.updatedAt }
            .map { NodusMemoryMatch(item: $0, relevance: 1) }
        guard !queryTerms.isEmpty else { return Array(pinned.prefix(topK)) }
        let promptedQuery = door == .promptedOnly ? Self.meaningful(queryTerms) : []
        // Ask first with nothing meaningful asked ("the", "what do
        // you remember?") surfaces nothing at all.
        if door == .promptedOnly, promptedQuery.isEmpty { return [] }
        let matched = eligible.filter { door == .promptedOnly || !$0.isPinned }.compactMap { item -> NodusMemoryMatch? in
            let memoryTerms = terms(item.text)
            let overlap: Set<String>
            if door == .promptedOnly {
                // Pinned items are in this pool on exactly the same
                // terms as everything else: pinning never bypasses
                // the door, earns no boost, and a shared common word
                // is not being asked about a memory.
                let meaningful = promptedQuery.intersection(Self.meaningful(memoryTerms))
                guard Self.isMeaningfulOverlap(meaningful, query: promptedQuery) else { return nil }
                overlap = meaningful
            } else {
                overlap = Set(queryTerms).intersection(memoryTerms)
                guard !overlap.isEmpty else { return nil }
            }
            var score = Double(overlap.count) / Double(max(1, Set(queryTerms).count))
            if item.kind == .instruction || item.kind == .preference { score += 0.15 }
            if item.scope == .conversation { score += 0.1 }
            return NodusMemoryMatch(item: item, relevance: score)
        }
        .sorted { lhs, rhs in
            if lhs.relevance != rhs.relevance { return lhs.relevance > rhs.relevance }
            return lhs.item.updatedAt > rhs.item.updatedAt
        }
        return Array((pinned + matched).prefix(topK))
    }

    /// Prompted-only matching, tightened to what was actually asked
    /// about. Stopwords (English and the common Romanian ones, both
    /// diacritic-folded by `terms`) and one-or-two-letter scraps are
    /// never meaningful. An overlap then counts only when it is at
    /// least two meaningful terms, one distinctive term of six or
    /// more characters, or the single meaningful thing the person
    /// asked about (four or more characters: "Porto?" is a question
    /// about Porto; "the build and the weather" is not a question
    /// about a build memory).
    static func meaningful(_ terms: [String]) -> Set<String> {
        Set(terms.filter { $0.count >= 3 && !stopwords.contains($0) })
    }

    static func isMeaningfulOverlap(_ overlap: Set<String>, query: Set<String>) -> Bool {
        if overlap.count >= 2 { return true }
        guard let only = overlap.first, overlap.count == 1 else { return false }
        if only.count >= 6 { return true }
        return query.count == 1 && only.count >= 4
    }

    private static let stopwords: Set<String> = [
        "the", "and", "for", "with", "without", "about", "into", "onto", "from",
        "that", "this", "these", "those", "there", "here", "where", "when",
        "what", "which", "whom", "whose", "why", "how", "who", "was", "were",
        "are", "isn", "aren", "wasn", "weren", "has", "have", "had", "having",
        "will", "would", "shall", "should", "can", "could", "may", "might",
        "must", "does", "did", "doing", "done", "don", "didn", "doesn",
        "not", "nor", "but", "then", "than", "too", "very", "just", "also",
        "only", "own", "same", "such", "any", "all", "each", "few", "more",
        "most", "other", "some", "over", "under", "again", "once", "always",
        "never", "ever", "still", "yet", "now", "today", "yesterday", "tomorrow",
        "you", "your", "yours", "yourself", "she", "her", "hers", "him", "his",
        "they", "them", "their", "theirs", "our", "ours", "its", "itself",
        "mine", "myself", "remember", "remind", "tell", "know", "think",
        "say", "said", "ask", "asked", "please", "thanks", "thank", "hello",
        "use", "using", "used", "get", "got", "make", "made", "like", "want",
        "need", "really", "actually", "thing", "things", "stuff", "something",
        "anything", "everything", "nothing", "way", "one", "two", "first",
        // Romanian, diacritic-folded.
        "si", "este", "sunt", "care", "pentru", "despre", "cum", "cand",
        "unde", "ceva", "asta", "acest", "aceasta", "meu", "mea", "mei",
        "mele", "tau", "ta", "lui", "ei", "noi", "voi", "lor", "mai",
        "foarte", "doar", "tot", "toate", "fost", "fi", "sa", "nu", "da",
        "azi", "ieri", "maine", "acum", "atunci", "spune", "stii", "tine",
        "minte", "rog", "multumesc",
    ]

    private func terms(_ value: String) -> [String] {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count > 1 }
    }
}
