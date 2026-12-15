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
        let matched = eligible.filter { door == .promptedOnly || !$0.isPinned }.compactMap { item -> NodusMemoryMatch? in
            let memoryTerms = terms(item.text)
            let overlap = Set(queryTerms).intersection(memoryTerms)
            guard !overlap.isEmpty else { return nil }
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

    private func terms(_ value: String) -> [String] {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count > 1 }
    }
}
