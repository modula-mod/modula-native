import Foundation

struct NodusMemorySnapshot: Sendable, Codable, Equatable {
    var schemaVersion = 1
    var items: [NodusMemoryItem] = []
    var suggestions: [NodusMemorySuggestion] = []
    // Optional so pre-memory-centre files decode: nil mode = suggested
    // (the shipped behaviour), nil log = empty.
    var learningMode: NodusMemoryLearningMode? = nil
    var recallLog: [NodusMemoryRecallEvent]? = nil

    var mode: NodusMemoryLearningMode { learningMode ?? .suggested }
    var recalls: [NodusMemoryRecallEvent] { recallLog ?? [] }
}

actor NodusMemoryStore {
    private let files: PrivateFileStore
    private let filename: String
    private var state: NodusMemorySnapshot

    init(files: PrivateFileStore = PrivateFileStore(domain: .nodusMemory), filename: String = "memory.json") {
        self.files = files
        self.filename = filename
        if let data = try? files.loadData(filename: filename),
           let decoded = try? Self.decoder.decode(NodusMemorySnapshot.self, from: data) {
            state = decoded
        } else {
            state = NodusMemorySnapshot()
        }
    }

    func snapshot() -> NodusMemorySnapshot { state }

    func items(query: String = "") -> [NodusMemoryItem] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return state.items.filter { clean.isEmpty || $0.text.lowercased().contains(clean) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    @discardableResult
    func add(
        text: String,
        kind: NodusMemoryKind,
        scope: NodusMemoryScope,
        conversationID: UUID? = nil,
        source: NodusMemorySource = .manual,
        sensitivity: NodusMemorySensitivity? = nil,
        now: Date = Date(),
        partition: NodusMemoryPartition = .personal,
        originConversationID: UUID? = nil,
        learnedVia: String? = nil
    ) throws -> NodusMemoryItem {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw NodusMemoryError.empty }
        guard scope == .global || conversationID != nil else { throw NodusMemoryError.invalidScope }
        let classification = sensitivity ?? NodusSensitiveMemoryClassifier.classify(clean)
        let item = NodusMemoryItem(
            id: UUID(), scope: scope,
            conversationID: scope == .conversation ? conversationID : nil,
            kind: kind, text: clean, source: source,
            createdAt: now, updatedAt: now, confirmedAt: now,
            active: true, sensitivity: classification,
            partitionKey: partition.key, originConversationID: originConversationID,
            learnedVia: learnedVia ?? (source == .manual ? "manual" : source.rawValue)
        )
        state.items.append(item)
        try persist()
        return item
    }

    @discardableResult
    func suggest(
        text: String,
        kind: NodusMemoryKind,
        scope: NodusMemoryScope,
        conversationID: UUID? = nil,
        now: Date = Date(),
        partition: NodusMemoryPartition = .personal,
        originConversationID: UUID? = nil
    ) throws -> NodusMemorySuggestion? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw NodusMemoryError.empty }
        guard scope == .global || conversationID != nil else { throw NodusMemoryError.invalidScope }
        let classification = NodusSensitiveMemoryClassifier.classify(clean)
        guard classification == .normal else { return nil }
        let suggestion = NodusMemorySuggestion(
            id: UUID(), scope: scope, conversationID: scope == .conversation ? conversationID : nil,
            kind: kind, text: clean, createdAt: now, sensitivity: classification,
            partitionKey: partition.key, originConversationID: originConversationID
        )
        state.suggestions.append(suggestion)
        try persist()
        return suggestion
    }

    @discardableResult
    func approveSuggestion(id: UUID, editedText: String? = nil, now: Date = Date()) throws -> NodusMemoryItem? {
        guard let suggestion = state.suggestions.first(where: { $0.id == id }) else { return nil }
        let text = editedText ?? suggestion.text
        let item = try add(
            text: text, kind: suggestion.kind, scope: suggestion.scope,
            conversationID: suggestion.conversationID, source: .suggestion,
            sensitivity: NodusSensitiveMemoryClassifier.classify(text), now: now,
            partition: suggestion.partition,
            originConversationID: suggestion.originConversationID,
            learnedVia: "approved_suggestion"
        )
        state.suggestions.removeAll { $0.id == id }
        try persist()
        return item
    }

    func rejectSuggestion(id: UUID) throws {
        state.suggestions.removeAll { $0.id == id }
        try persist()
    }

    func edit(id: UUID, text: String, kind: NodusMemoryKind? = nil, now: Date = Date()) throws {
        guard let index = state.items.firstIndex(where: { $0.id == id }) else { return }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw NodusMemoryError.empty }
        state.items[index].text = clean
        state.items[index].kind = kind ?? state.items[index].kind
        state.items[index].updatedAt = now
        state.items[index].sensitivity = NodusSensitiveMemoryClassifier.classify(clean)
        try persist()
    }

    func setActive(id: UUID, active: Bool, now: Date = Date()) throws {
        guard let index = state.items.firstIndex(where: { $0.id == id }) else { return }
        state.items[index].active = active
        state.items[index].updatedAt = now
        try persist()
    }

    /// Delete actually deletes: the entry and every recall-log reference
    /// to it. Disabled (setActive false) is the reversible choice and is
    /// labelled differently everywhere.
    func delete(id: UUID) throws {
        state.items.removeAll { $0.id == id }
        state.recallLog = state.recalls.compactMap { event in
            var event = event
            event.itemIDs.removeAll { $0 == id }
            return event.itemIDs.isEmpty ? nil : event
        }
        try persist()
    }

    func setPinned(id: UUID, pinned: Bool, now: Date = Date()) throws {
        guard let index = state.items.firstIndex(where: { $0.id == id }) else { return }
        state.items[index].pinned = pinned
        state.items[index].updatedAt = now
        try persist()
    }

    func setLearningMode(_ mode: NodusMemoryLearningMode) throws {
        state.learningMode = mode
        try persist()
    }

    /// One extracted candidate through the person's learning mode.
    /// Manual only learns nothing; suggested queues; automatic saves.
    /// Sensitive candidates are never saved or queued in any mode, and a
    /// fact already stored or pending in the same partition is never
    /// learned twice. Partition-scoped: a specialist thread learning
    /// into its casebook cannot write Personal memory, or the reverse.
    @discardableResult
    func learn(
        text: String,
        kind: NodusMemoryKind,
        scope: NodusMemoryScope,
        conversationID: UUID? = nil,
        originConversationID: UUID? = nil,
        partition: NodusMemoryPartition = .personal,
        now: Date = Date()
    ) throws -> NodusMemoryLearnOutcome {
        guard state.mode != .manualOnly else { return .skippedManualOnly }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw NodusMemoryError.empty }
        guard NodusSensitiveMemoryClassifier.classify(clean) == .normal else { return .skippedSensitive }
        let key = Self.normalised(clean)
        let known = state.items.filter { $0.partition == partition }.map { Self.normalised($0.text) }
            + state.suggestions.filter { $0.partition == partition }.map { Self.normalised($0.text) }
        guard !known.contains(where: { $0.contains(key) || key.contains($0) }) else { return .duplicate }
        switch state.mode {
        case .automatic:
            _ = try add(text: clean, kind: kind, scope: scope, conversationID: conversationID,
                        source: .suggestion, now: now, partition: partition,
                        originConversationID: originConversationID, learnedVia: "automatic")
            return .saved
        case .suggested:
            _ = try suggest(text: clean, kind: kind, scope: scope, conversationID: conversationID,
                            now: now, partition: partition, originConversationID: originConversationID)
            return .queuedForApproval
        case .manualOnly:
            return .skippedManualOnly
        }
    }

    /// Exact duplicates (same normalised text, partition, scope and
    /// conversation), however they got in.
    func duplicateCount() -> Int {
        duplicateGroups().reduce(0) { $0 + $1.count - 1 }
    }

    /// Keeps one of each duplicate set — pinned first, then the oldest,
    /// so provenance survives — and deletes the rest for real.
    @discardableResult
    func deduplicate() throws -> Int {
        var removed = 0
        for group in duplicateGroups() {
            let ordered = group.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned }
                return $0.createdAt < $1.createdAt
            }
            for extra in ordered.dropFirst() {
                try delete(id: extra.id)
                removed += 1
            }
        }
        return removed
    }

    private func duplicateGroups() -> [[NodusMemoryItem]] {
        Dictionary(grouping: state.items) {
            "\($0.partition.key)|\($0.scope.rawValue)|\($0.conversationID?.uuidString ?? "-")|\(Self.normalised($0.text))"
        }.values.filter { $0.count > 1 }
    }

    static func normalised(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    /// The person's own copy: mode, entries with provenance, the approval
    /// queue and the recall log, as readable JSON. Generated on device;
    /// where it goes next is the person's choice in the share sheet.
    func exportJSON(now: Date = Date()) throws -> String {
        struct Export: Codable {
            var exportedAt: Date
            var learningMode: NodusMemoryLearningMode
            var items: [NodusMemoryItem]
            var suggestions: [NodusMemorySuggestion]
            var recallLog: [NodusMemoryRecallEvent]
        }
        let encoder = Self.encoder
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(Export(
            exportedAt: now, learningMode: state.mode, items: state.items,
            suggestions: state.suggestions, recallLog: state.recalls))
        return String(decoding: data, as: UTF8.self)
    }

    func clear() throws {
        state.items = []
        state.suggestions = []
        state.recallLog = []
        try persist()
    }

    /// Account change: personal memory belongs to the previous account.
    /// Clear the in-memory state and delete the persisted file outright
    /// (unlike the manual clear(), which keeps an empty file on disk).
    func purgeForAccountChange() {
        state = NodusMemorySnapshot()
        try? files.remove(filename: filename)
    }

    /// Retrieval is the recall: what this returns is what the model is
    /// handed, so the log is written here rather than trusted to callers.
    /// Capped, on-device, and purged with the entries it names.
    func retrieve(
        query: String, conversationID: UUID?, topK: Int = 5,
        partition: NodusMemoryPartition = .personal,
        surface: NodusMemoryRecallSurface = .nodusChat,
        now: Date = Date()
    ) -> [NodusMemoryMatch] {
        let matches = NodusMemoryRetriever().retrieve(
            query: query, snapshot: state, conversationID: conversationID,
            topK: topK, partition: partition)
        if !matches.isEmpty {
            var log = state.recalls
            log.append(NodusMemoryRecallEvent(
                id: UUID(), at: now, surface: surface, conversationID: conversationID,
                partitionKey: partition.key, itemIDs: matches.map(\.item.id)))
            state.recallLog = Array(log.suffix(200))
            try? persist()
        }
        return matches
    }

    private func persist() throws {
        let encoder = Self.encoder
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try files.saveData(try encoder.encode(state), filename: filename)
    }

    private static var encoder: JSONEncoder {
        let value = JSONEncoder()
        value.dateEncodingStrategy = .iso8601
        return value
    }

    private static var decoder: JSONDecoder {
        let value = JSONDecoder()
        value.dateDecodingStrategy = .iso8601
        return value
    }
}

enum NodusSensitiveMemoryClassifier {
    static func classify(_ value: String) -> NodusMemorySensitivity {
        let text = value.lowercased()
        let prohibited = [
            "password", "passcode", "api key", "secret key", "access token", "refresh token",
            "authentication token", "private key", "seed phrase", "credit card", "cvv",
        ]
        if prohibited.contains(where: text.contains) { return .prohibited }
        let sensitive = [
            "bank account", "social security", "national insurance", "medical diagnosis",
            "precise location", "home address", "passport number",
        ]
        if sensitive.contains(where: text.contains) { return .sensitive }
        return .normal
    }
}


// MARK: - Automatic memory extraction (feature 3)
//
// Deterministic, high-precision extraction of memory candidates from a user
// turn. Only the user's own words are mined; the assistant's reply is never
// a source. Candidates go through `learn()`, which drops anything
// classified above `.normal` in every mode and then follows the person's
// learning mode: manual only saves nothing, suggested waits for approval
// in the queue, automatic saves. At most two candidates per
// turn, and only from clear statement patterns ("my birthday is…",
// "I like…", "remember that…") so questions and small talk never become
// memories. No model call, no new dependency: pure string matching.

enum NodusMemoryExtractor {
    struct Candidate: Sendable, Equatable {
        let text: String
        let kind: NodusMemoryKind
        let scope: NodusMemoryScope
    }

    static func candidates(question: String) -> [Candidate] {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 12 else { return [] }
        var found: [Candidate] = []
        var seen = Set<String>()
        func add(_ sentence: String, kind: NodusMemoryKind, scope: NodusMemoryScope) {
            let clean = normalized(sentence)
            guard clean.count >= 8, clean.count <= 200 else { return }
            let key = clean.lowercased()
            guard seen.insert(key).inserted else { return }
            found.append(Candidate(text: clean, kind: kind, scope: scope))
        }
        // 1. Birthdays — a fact about a person.
        if let s = sentence(containing: "birthday is", in: text) { add(s, kind: .personReference, scope: .global) }
        // 2. What the user is working on.
        if let s = sentence(containing: "i'm working on", in: text) ?? sentence(containing: "i am working on", in: text) { add(s, kind: .project, scope: .conversation) }
        if let s = sentence(containing: "my project is", in: text) { add(s, kind: .project, scope: .conversation) }
        // 3. Likes and preferences.
        if let s = sentence(containing: "i like ", in: text) ?? sentence(containing: "i love ", in: text) ?? sentence(containing: "i prefer ", in: text) { add(s, kind: .preference, scope: .global) }
        if let s = sentence(containing: "i don't like ", in: text) ?? sentence(containing: "i dislike ", in: text) { add(s, kind: .preference, scope: .global) }
        // 4. Explicit "remember that".
        if let clause = clause(after: "remember that ", in: text) ?? clause(after: "remember my ", in: text) {
            add(clause, kind: .generalFact, scope: .global)
        }
        // 5. Standing instructions ("always…", "never…").
        if let s = sentence(startingWith: "always ", in: text) ?? sentence(startingWith: "never ", in: text) { add(s, kind: .instruction, scope: .conversation) }
        // 6. Facts about a person ("my sister is a doctor").
        if let s = sentence(startingWith: "my ", containing: " is ", in: text) { add(s, kind: .personReference, scope: .global) }
        return Array(found.prefix(2))
    }

    /// The sentence containing `marker` (case-insensitive), or nil.
    private static func sentence(containing marker: String, in text: String) -> String? {
        for part in splitSentences(text) {
            if part.lowercased().contains(marker) { return part }
        }
        return nil
    }

    /// The first sentence starting with `prefix` (case-insensitive), or nil.
    private static func sentence(startingWith prefix: String, in text: String) -> String? {
        for part in splitSentences(text) {
            if part.lowercased().hasPrefix(prefix) { return part }
        }
        return nil
    }

    /// The first sentence starting with `prefix` and containing `marker`, or nil.
    private static func sentence(startingWith prefix: String, containing marker: String, in text: String) -> String? {
        for part in splitSentences(text) {
            let lower = part.lowercased()
            if lower.hasPrefix(prefix) && lower.contains(marker) { return part }
        }
        return nil
    }

    /// The text after `marker` in the sentence that contains it (for "remember that …").
    private static func clause(after marker: String, in text: String) -> String? {
        for part in splitSentences(text) {
            let lower = part.lowercased()
            guard let range = lower.range(of: marker) else { continue }
            let rest = String(part[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rest.isEmpty else { continue }
            return rest
        }
        return nil
    }

    private static func splitSentences(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: ".!?\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Capitalise, collapse whitespace, cap at 200 characters, end with a full stop.
    private static func normalized(_ s: String) -> String {
        var t = s.components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
        if t.count > 200 { t = String(t.prefix(200)).trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !t.isEmpty else { return t }
        t = String(t.prefix(1)).uppercased() + String(t.dropFirst())
        if !t.hasSuffix(".") { t += "." }
        return t
    }
}
