import Foundation

struct NodusMemorySnapshot: Sendable, Codable, Equatable {
    // 2 = the memory-centre fields (pin, partition, provenance, mode,
    // recall log). Deliberate note on the version doctrine: a pre-centre
    // build does not check this number, so if one ever read a v2 file it
    // would ignore the new fields and strip them on its next persist.
    // That is why specialist partitions must not hold real data until a
    // downgrade path is decided; today no specialist caller exists and
    // the app only moves forward on device.
    var schemaVersion = 2
    var items: [NodusMemoryItem] = []
    var suggestions: [NodusMemorySuggestion] = []
    // Optional so pre-memory-centre files decode: nil mode = suggested
    // (the shipped behaviour), nil log = empty.
    var learningMode: NodusMemoryLearningMode? = nil
    var recallLog: [NodusMemoryRecallEvent]? = nil

    var mode: NodusMemoryLearningMode { learningMode ?? .suggested }
    var recalls: [NodusMemoryRecallEvent] { recallLog ?? [] }

    // Presentation uses exactly the same boundary as retrieval. A
    // Personal screen must never count, preview, export or clear a
    // Specialist casebook by reaching for the unfiltered arrays, and an
    // unknown partition belongs to neither side.
    func items(in partition: NodusMemoryPartition) -> [NodusMemoryItem] {
        items.filter { $0.partition == partition }
    }
    func suggestions(in partition: NodusMemoryPartition) -> [NodusMemorySuggestion] {
        suggestions.filter { $0.partition == partition }
    }
    /// Recall events for one partition, with any item reference that does
    /// not resolve inside that same partition dropped. The store only
    /// records same-partition ids, but a corrupted or hand-edited file
    /// must not turn a Personal recall row or export into a casebook
    /// disclosure (or the reverse).
    func recalls(in partition: NodusMemoryPartition) -> [NodusMemoryRecallEvent] {
        let itemIDs = Set(items(in: partition).map(\.id))
        return recalls.compactMap { event in
            guard event.partition == partition else { return nil }
            var event = event
            // A hand-edited file may also repeat a reference inside one
            // event; one memory was recalled once, and SwiftUI identity
            // for the row must stay unique.
            var seen = Set<UUID>()
            event.itemIDs = event.itemIDs.filter { itemIDs.contains($0) && seen.insert($0).inserted }
            return event.itemIDs.isEmpty ? nil : event
        }
    }
    /// Only casebooks that actually hold an entry or a pending suggestion
    /// in this snapshot. No roster is consulted and no casebook is
    /// invented for a Specialist who has never written one.
    var specialistPartitions: [NodusMemoryPartition] {
        let present = Set(items.compactMap(\.partition) + suggestions.compactMap(\.partition))
        return present.filter { $0 != .personal }.sorted { $0.key < $1.key }
    }
    /// Entries whose partition key is unknown or malformed. Their content
    /// is never displayed as Personal or as a casebook; only this count
    /// is shown, beside a way to delete them.
    var quarantinedCount: Int {
        items.filter { $0.partition == nil }.count
            + suggestions.filter { $0.partition == nil }.count
            + recalls.filter { $0.partition == nil }.count
    }

    // "This chat" (find 23). Legacy entries may carry only their scoped
    // conversationID, so both identifiers count, for pending items too.
    // Personal by default: a chat screen does not pull a casebook in
    // merely because a conversation identifier matches.
    func items(inChat id: UUID, partition: NodusMemoryPartition = .personal) -> [NodusMemoryItem] {
        items(in: partition).filter { $0.originConversationID == id || $0.conversationID == id }
    }
    func pendingSuggestions(inChat id: UUID, partition: NodusMemoryPartition = .personal) -> [NodusMemorySuggestion] {
        suggestions(in: partition).filter { $0.originConversationID == id || $0.conversationID == id }
    }
    func recalls(inChat id: UUID, partition: NodusMemoryPartition = .personal) -> [NodusMemoryRecallEvent] {
        recalls(in: partition).filter { $0.conversationID == id }
    }
}

// A UUID alone is not an identity in this store: a corrupted, hand-edited
// or future file may hold the same UUID in Personal memory and in a
// casebook, and that must never let one side mutate, delete or reveal the
// other. Every mutation below is scoped to (id, partition), and views use
// these composite identities so SwiftUI cannot merge rows across the
// boundary either. Duplicate UUIDs *within* one partition are repaired on
// load (see repairingDuplicateIDs), so a composite identity is unique.
extension NodusMemoryItem {
    var partitionScopedID: String { "item|\(partition?.key ?? "quarantined")|\(id.uuidString)" }
}
extension NodusMemorySuggestion {
    var partitionScopedID: String { "suggestion|\(partition?.key ?? "quarantined")|\(id.uuidString)" }
}
extension NodusMemoryRecallEvent {
    var partitionScopedID: String { "recall|\(partition?.key ?? "quarantined")|\(id.uuidString)" }
}

actor NodusMemoryStore {
    private let files: PrivateFileStore
    private let filename: String
    /// The Personal-memory door, read at retrieval time. Production is
    /// the server-confirmed cache, which is closed while no state has
    /// been confirmed; tests that are not about doors inject an
    /// explicitly open door instead of touching real defaults.
    private let personalDoorAccess: @Sendable () -> MolibooDoorAccess
    private var state: NodusMemorySnapshot

    init(
        files: PrivateFileStore = PrivateFileStore(domain: .nodusMemory),
        filename: String = "memory.json",
        personalDoorAccess: @escaping @Sendable () -> MolibooDoorAccess = {
            MolibooDoorsCache.retrievalAccess(.personalMemory)
        }
    ) {
        self.files = files
        self.filename = filename
        self.personalDoorAccess = personalDoorAccess
        if let data = try? files.loadData(filename: filename),
           var decoded = try? Self.decoder.decode(NodusMemorySnapshot.self, from: data) {
            decoded.schemaVersion = 2
            let repaired = Self.repairingDuplicateIDs(decoded)
            state = repaired
            if repaired != decoded {
                // Best effort only: if this write fails the repaired
                // identities still hold for the session, the next
                // successful mutation persists them, and a relaunch
                // simply repairs the same file again. No entry is ever
                // dropped to make an identity unique.
                try? Self.write(repaired, to: files, filename: filename)
            }
        } else {
            state = NodusMemorySnapshot()
        }
    }

    func snapshot() -> NodusMemorySnapshot { state }

    func items(query: String = "", partition: NodusMemoryPartition = .personal) -> [NodusMemoryItem] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return state.items(in: partition).filter { clean.isEmpty || $0.text.lowercased().contains(clean) }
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
        let item = try makeItem(
            text: text, kind: kind, scope: scope, conversationID: conversationID,
            source: source, sensitivity: sensitivity, now: now, partition: partition,
            originConversationID: originConversationID, learnedVia: learnedVia)
        var candidate = state
        candidate.items.append(item)
        try commit(candidate)
        return item
    }

    private func makeItem(
        text: String,
        kind: NodusMemoryKind,
        scope: NodusMemoryScope,
        conversationID: UUID?,
        source: NodusMemorySource,
        sensitivity: NodusMemorySensitivity?,
        now: Date,
        partition: NodusMemoryPartition,
        originConversationID: UUID?,
        learnedVia: String?
    ) throws -> NodusMemoryItem {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw NodusMemoryError.empty }
        guard scope == .global || conversationID != nil else { throw NodusMemoryError.invalidScope }
        guard partition.isValid else { throw NodusMemoryError.invalidPartition }
        let classification = sensitivity ?? NodusSensitiveMemoryClassifier.classify(clean)
        return NodusMemoryItem(
            id: freshID(in: partition), scope: scope,
            conversationID: scope == .conversation ? conversationID : nil,
            kind: kind, text: clean, source: source,
            createdAt: now, updatedAt: now, confirmedAt: now,
            active: true, sensitivity: classification,
            partitionKey: partition.key, originConversationID: originConversationID,
            learnedVia: learnedVia ?? (source == .manual ? "manual" : source.rawValue)
        )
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
        guard partition.isValid else { throw NodusMemoryError.invalidPartition }
        let classification = NodusSensitiveMemoryClassifier.classify(clean)
        guard classification == .normal else { return nil }
        let suggestion = NodusMemorySuggestion(
            id: freshID(in: partition), scope: scope,
            conversationID: scope == .conversation ? conversationID : nil,
            kind: kind, text: clean, createdAt: now, sensitivity: classification,
            partitionKey: partition.key, originConversationID: originConversationID
        )
        var candidate = state
        candidate.suggestions.append(suggestion)
        try commit(candidate)
        return suggestion
    }

    /// Approving is scoped to (id, partition) and is one transaction: the
    /// entry is added and exactly that partition's suggestion removed in
    /// the same candidate, so a failed write can neither approve another
    /// partition's text, remove its suggestion, nor leave this suggestion
    /// queued beside its own approved copy. The Personal default is only
    /// for callers that genuinely mean Personal (chat, the DEBUG runner);
    /// a casebook control passes its partition explicitly. A quarantined
    /// suggestion matches no valid partition, so it is never approved.
    @discardableResult
    func approveSuggestion(
        id: UUID, partition: NodusMemoryPartition = .personal,
        editedText: String? = nil, now: Date = Date()
    ) throws -> NodusMemoryItem? {
        guard partition.isValid else { throw NodusMemoryError.invalidPartition }
        guard let index = state.suggestions.firstIndex(where: { $0.id == id && $0.partition == partition })
        else { return nil }
        let suggestion = state.suggestions[index]
        let text = editedText ?? suggestion.text
        let item = try makeItem(
            text: text, kind: suggestion.kind, scope: suggestion.scope,
            conversationID: suggestion.conversationID, source: .suggestion,
            sensitivity: NodusSensitiveMemoryClassifier.classify(text), now: now,
            partition: partition,
            originConversationID: suggestion.originConversationID ?? suggestion.conversationID,
            learnedVia: "approved_suggestion"
        )
        var candidate = state
        candidate.items.append(item)
        candidate.suggestions.remove(at: index)
        try commit(candidate)
        return item
    }

    func rejectSuggestion(id: UUID, partition: NodusMemoryPartition = .personal) throws {
        guard partition.isValid else { throw NodusMemoryError.invalidPartition }
        guard let index = state.suggestions.firstIndex(where: { $0.id == id && $0.partition == partition })
        else { return }
        var candidate = state
        candidate.suggestions.remove(at: index)
        try commit(candidate)
    }

    func edit(
        id: UUID, partition: NodusMemoryPartition = .personal,
        text: String, kind: NodusMemoryKind? = nil, now: Date = Date()
    ) throws {
        guard partition.isValid else { throw NodusMemoryError.invalidPartition }
        guard let index = itemIndex(id: id, partition: partition, in: state) else { return }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw NodusMemoryError.empty }
        var candidate = state
        candidate.items[index].text = clean
        candidate.items[index].kind = kind ?? candidate.items[index].kind
        candidate.items[index].updatedAt = now
        candidate.items[index].sensitivity = NodusSensitiveMemoryClassifier.classify(clean)
        try commit(candidate)
    }

    func setActive(
        id: UUID, partition: NodusMemoryPartition = .personal,
        active: Bool, now: Date = Date()
    ) throws {
        guard partition.isValid else { throw NodusMemoryError.invalidPartition }
        guard let index = itemIndex(id: id, partition: partition, in: state) else { return }
        var candidate = state
        candidate.items[index].active = active
        candidate.items[index].updatedAt = now
        try commit(candidate)
    }

    /// Delete actually deletes: that partition's entry and every
    /// recall-log reference to it in that partition. An entry sharing the
    /// UUID in another partition (or quarantined) and that side's recall
    /// log are untouched. Disabled (setActive false) is the reversible
    /// choice and is labelled differently everywhere.
    func delete(id: UUID, partition: NodusMemoryPartition = .personal) throws {
        guard partition.isValid else { throw NodusMemoryError.invalidPartition }
        var candidate = state
        guard removeItem(id: id, partition: partition, from: &candidate) else { return }
        try commit(candidate)
    }

    func setPinned(
        id: UUID, partition: NodusMemoryPartition = .personal,
        pinned: Bool, now: Date = Date()
    ) throws {
        guard partition.isValid else { throw NodusMemoryError.invalidPartition }
        guard let index = itemIndex(id: id, partition: partition, in: state) else { return }
        var candidate = state
        candidate.items[index].pinned = pinned
        candidate.items[index].updatedAt = now
        try commit(candidate)
    }

    func setLearningMode(_ mode: NodusMemoryLearningMode) throws {
        var candidate = state
        candidate.learningMode = mode
        try commit(candidate)
    }

    private func itemIndex(
        id: UUID, partition: NodusMemoryPartition, in snapshot: NodusMemorySnapshot
    ) -> Int? {
        snapshot.items.firstIndex { $0.id == id && $0.partition == partition }
    }

    /// Removes exactly (id, partition) and strips the reference only from
    /// that partition's recall events. Other partitions' events are
    /// returned as they were, even when they name the same UUID.
    @discardableResult
    private func removeItem(
        id: UUID, partition: NodusMemoryPartition,
        from candidate: inout NodusMemorySnapshot
    ) -> Bool {
        guard let index = itemIndex(id: id, partition: partition, in: candidate) else { return false }
        candidate.items.remove(at: index)
        candidate.recallLog = candidate.recalls.compactMap { event in
            guard event.partition == partition else { return event }
            var event = event
            event.itemIDs.removeAll { $0 == id }
            return event.itemIDs.isEmpty ? nil : event
        }
        return true
    }

    /// A new identity that is unused inside the partition across entries,
    /// suggestions and recall events, so the store never creates the
    /// ambiguity a corrupted file can arrive with.
    private func freshID(in partition: NodusMemoryPartition) -> UUID {
        let used = Set(state.items(in: partition).map(\.id)
            + state.suggestions(in: partition).map(\.id)
            + state.recalls.filter { $0.partition == partition }.map(\.id))
        var id = UUID()
        while used.contains(id) { id = UUID() }
        return id
    }

    /// One extracted candidate through the person's learning mode.
    /// Manual only learns nothing; suggested queues. Automatic is
    /// fail-closed: only a clear preference or standing instruction that
    /// passes NodusAutomaticMemoryGate is saved straight away, and
    /// everything else that is not recognised as sensitive waits in the
    /// approval queue exactly as in suggested mode. Recognised sensitive
    /// candidates (credentials/PINs, financial, health, address,
    /// identifiers, dates of birth) are never saved or queued in any
    /// mode, and a fact already stored or pending in the same partition
    /// is never learned twice. Partition-scoped: a specialist thread
    /// learning into its casebook cannot write Personal memory, or the
    /// reverse.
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
        guard partition.isValid else { throw NodusMemoryError.invalidPartition }
        guard state.mode != .manualOnly else { return .skippedManualOnly }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw NodusMemoryError.empty }
        guard NodusSensitiveMemoryClassifier.classify(clean) == .normal else { return .skippedSensitive }
        let key = Self.normalised(clean)
        let known = state.items.filter { $0.partition == partition }.map { Self.normalised($0.text) }
            + state.suggestions.filter { $0.partition == partition }.map { Self.normalised($0.text) }
        guard !known.contains(where: { $0.contains(key) || key.contains($0) }) else { return .duplicate }
        switch state.mode {
        case .automatic where NodusAutomaticMemoryGate.isClearlySafe(text: clean, kind: kind):
            _ = try add(text: clean, kind: kind, scope: scope, conversationID: conversationID,
                        source: .suggestion, now: now, partition: partition,
                        originConversationID: originConversationID, learnedVia: "automatic")
            return .saved
        case .automatic, .suggested:
            _ = try suggest(text: clean, kind: kind, scope: scope, conversationID: conversationID,
                            now: now, partition: partition, originConversationID: originConversationID)
            return .queuedForApproval
        case .manualOnly:
            return .skippedManualOnly
        }
    }

    /// Exact duplicates (same normalised text, scope and conversation)
    /// inside one partition, however they got in. Counting Personal
    /// duplicates never reveals that a casebook has any.
    func duplicateCount(partition: NodusMemoryPartition = .personal) -> Int {
        duplicateGroups(partition: partition).reduce(0) { $0 + $1.count - 1 }
    }

    /// Keeps one of each duplicate set — active before disabled (one tap
    /// must never silently stop a memory being recalled), then pinned,
    /// then the oldest so provenance survives — carries a pin from any
    /// copy onto the survivor, and deletes the rest for real. The pin and
    /// every deletion are scoped to (id, partition) and land as one
    /// candidate: a duplicate UUID in another partition is never pinned
    /// or deleted, and a failed write removes nothing and reports no
    /// count at all (it throws) rather than a made-up zero.
    @discardableResult
    func deduplicate(partition: NodusMemoryPartition = .personal) throws -> Int {
        guard partition.isValid else { throw NodusMemoryError.invalidPartition }
        var candidate = state
        var removed = 0
        for group in duplicateGroups(partition: partition) {
            let ordered = group.sorted {
                if $0.active != $1.active { return $0.active }
                if $0.isPinned != $1.isPinned { return $0.isPinned }
                return $0.createdAt < $1.createdAt
            }
            if group.contains(where: \.isPinned),
               let survivor = ordered.first,
               let index = itemIndex(id: survivor.id, partition: partition, in: candidate) {
                candidate.items[index].pinned = true
            }
            for extra in ordered.dropFirst() {
                if removeItem(id: extra.id, partition: partition, from: &candidate) {
                    removed += 1
                }
            }
        }
        if removed > 0 { try commit(candidate) }
        return removed
    }

    private func duplicateGroups(partition: NodusMemoryPartition) -> [[NodusMemoryItem]] {
        // Quarantined items are left alone: only the person deletes them.
        // The other partitions are left alone too — one tap in the
        // Personal centre must not rewrite a casebook.
        Dictionary(grouping: state.items(in: partition)) {
            "\($0.scope.rawValue)|\($0.conversationID?.uuidString ?? "-")|\(Self.normalised($0.text))"
        }.values.filter { $0.count > 1 }
    }

    static func normalised(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    /// The person's own copy of ONE partition: entries with provenance,
    /// the approval queue and the recall entries that still resolve to a
    /// saved entry in that partition, as readable JSON naming the
    /// partition it came from. A Personal export holds no casebook text,
    /// suggestion or recall reference, and a casebook export holds no
    /// Personal memory. Quarantined entries are in neither, and orphaned
    /// recall events (no surviving entry) are not exported as if they
    /// named something. The learning mode is one device-wide preference,
    /// not partition content, and is named as such in every export until
    /// a per-partition mode is designed. Generated on device; where it
    /// goes next is the person's choice in the share sheet.
    func exportJSON(partition: NodusMemoryPartition = .personal, now: Date = Date()) throws -> String {
        guard partition.isValid else { throw NodusMemoryError.invalidPartition }
        struct Export: Codable {
            var exportedAt: Date
            var partition: String
            var learningMode: NodusMemoryLearningMode
            var items: [NodusMemoryItem]
            var suggestions: [NodusMemorySuggestion]
            var recallLog: [NodusMemoryRecallEvent]
        }
        let encoder = Self.encoder
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(Export(
            exportedAt: now, partition: partition.key, learningMode: state.mode,
            items: state.items(in: partition),
            suggestions: state.suggestions(in: partition),
            recallLog: state.recalls(in: partition)))
        return String(decoding: data, as: UTF8.self)
    }

    /// Clear one partition only. Clearing Personal memory leaves every
    /// casebook (and anything quarantined) exactly as it was, and
    /// deleting a casebook leaves Personal memory alone. Account change
    /// is the only whole-store wipe, below.
    func clear(partition: NodusMemoryPartition = .personal) throws {
        guard partition.isValid else { throw NodusMemoryError.invalidPartition }
        var candidate = state
        candidate.items.removeAll { $0.partition == partition }
        candidate.suggestions.removeAll { $0.partition == partition }
        candidate.recallLog = candidate.recalls.filter { $0.partition != partition }
        try commit(candidate)
    }

    /// The person's way out for entries whose partition key is unknown
    /// or malformed: never displayed, never recalled, and deletable
    /// without touching a valid partition.
    func deleteQuarantined() throws {
        var candidate = state
        candidate.items.removeAll { $0.partition == nil }
        candidate.suggestions.removeAll { $0.partition == nil }
        candidate.recallLog = candidate.recalls.filter { $0.partition != nil }
        try commit(candidate)
    }

    /// Account change: personal memory belongs to the previous account.
    /// Clear the in-memory state and delete the persisted file outright
    /// (unlike the manual clear(), which keeps an empty file on disk).
    func purgeForAccountChange() {
        MolibooDoorsCache.purgeForAccountChange()
        state = NodusMemorySnapshot()
        try? files.remove(filename: filename)
    }

    /// Retrieval alone logs nothing: a retrieved memory may be truncated
    /// out of the prompt, or the turn may be cancelled, fail, or find no
    /// on-device model. Callers record the recall only once a reply has
    /// actually been generated, with the ids the built prompt included.
    func retrieve(
        query: String, conversationID: UUID?, topK: Int = 5,
        partition: NodusMemoryPartition = .personal
    ) -> [NodusMemoryMatch] {
        NodusMemoryRetriever().retrieve(
            query: query, snapshot: state, conversationID: conversationID,
            topK: topK, partition: partition,
            // A Personal door governs Personal memory only; a
            // Specialist casebook is that Specialist's own domain
            // record, and the owner's reads never come through here.
            door: partition == .personal ? personalDoorAccess() : .allowed)
    }

    /// The transparency log: exactly the memories included in the prompt
    /// for one successfully generated reply. Ids that no longer exist or
    /// belong to another partition are dropped rather than resurrected.
    /// Capped per partition, so casebook activity can never evict
    /// Personal recall history or the reverse; on-device, and purged
    /// with the entries it names. This one write stays best effort and
    /// keeps the event in memory if it fails: the recall really
    /// happened, the next successful write persists it, and there is no
    /// screen in a finished reply to report a logging failure on.
    func recordRecall(
        itemIDs: [UUID], conversationID: UUID?,
        partition: NodusMemoryPartition = .personal,
        surface: NodusMemoryRecallSurface = .nodusChat,
        now: Date = Date()
    ) {
        guard partition.isValid else { return }
        var seen = Set<UUID>()
        let valid = itemIDs.filter { id in
            seen.insert(id).inserted
                && state.items.contains { $0.id == id && $0.partition == partition }
        }
        guard !valid.isEmpty else { return }
        var log = state.recalls
        log.append(NodusMemoryRecallEvent(
            id: freshID(in: partition), at: now, surface: surface,
            conversationID: conversationID, partitionKey: partition.key, itemIDs: valid))
        // The newest 200 of each partition, in the order they happened.
        // Quarantined events keep their own bucket per stored key and are
        // never evicted by a valid partition's activity.
        var kept: [String: Int] = [:]
        state.recallLog = Array(log.reversed().filter { event in
            let bucket = event.partition?.key ?? "quarantined|\(event.partitionKey ?? "")"
            kept[bucket, default: 0] += 1
            return kept[bucket, default: 0] <= 200
        }.reversed())
        try? persist()
    }

    /// Persist the candidate first and only then make it the state. A
    /// failed write therefore changes nothing the person can see: a
    /// privacy control must never show memory as gone, edited or
    /// deduplicated while memory.json still holds the old truth and
    /// would bring it back on relaunch. Callers surface the throw.
    private func commit(_ candidate: NodusMemorySnapshot) throws {
        try Self.write(candidate, to: files, filename: filename)
        state = candidate
    }

    private func persist() throws {
        try Self.write(state, to: files, filename: filename)
    }

    private static func write(
        _ snapshot: NodusMemorySnapshot, to files: PrivateFileStore, filename: String
    ) throws {
        let encoder = Self.encoder
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try files.saveData(try encoder.encode(snapshot), filename: filename)
    }

    /// Duplicate UUIDs within one partition, decided: nothing is dropped
    /// and nothing stays ambiguous. Entries keep their identities first
    /// (recall references name entries), then suggestions, then recall
    /// events; a later record sharing a UUID already used in its own
    /// partition is given a fresh one, with every other field exactly as
    /// stored. The same UUID in *different* partitions is left alone —
    /// mutations are scoped to (id, partition), so it is not ambiguous —
    /// and quarantined records are repaired within quarantine only.
    private static func repairingDuplicateIDs(
        _ snapshot: NodusMemorySnapshot
    ) -> NodusMemorySnapshot {
        var used: [String: Set<UUID>] = [:]
        func uniqueID(_ id: UUID, partition: NodusMemoryPartition?) -> UUID {
            let bucket = partition?.key ?? "quarantined"
            var candidate = id
            while used[bucket, default: []].contains(candidate) { candidate = UUID() }
            used[bucket, default: []].insert(candidate)
            return candidate
        }
        var repaired = snapshot
        repaired.items = snapshot.items.map { item in
            let id = uniqueID(item.id, partition: item.partition)
            guard id != item.id else { return item }
            return NodusMemoryItem(
                id: id, scope: item.scope, conversationID: item.conversationID,
                kind: item.kind, text: item.text, source: item.source,
                createdAt: item.createdAt, updatedAt: item.updatedAt,
                confirmedAt: item.confirmedAt, active: item.active,
                sensitivity: item.sensitivity, pinned: item.pinned,
                partitionKey: item.partitionKey,
                originConversationID: item.originConversationID,
                learnedVia: item.learnedVia)
        }
        repaired.suggestions = snapshot.suggestions.map { suggestion in
            let id = uniqueID(suggestion.id, partition: suggestion.partition)
            guard id != suggestion.id else { return suggestion }
            return NodusMemorySuggestion(
                id: id, scope: suggestion.scope,
                conversationID: suggestion.conversationID, kind: suggestion.kind,
                text: suggestion.text, createdAt: suggestion.createdAt,
                sensitivity: suggestion.sensitivity,
                partitionKey: suggestion.partitionKey,
                originConversationID: suggestion.originConversationID)
        }
        repaired.recallLog = snapshot.recallLog.map { events in
            events.map { event in
                let id = uniqueID(event.id, partition: event.partition)
                guard id != event.id else { return event }
                return NodusMemoryRecallEvent(
                    id: id, at: event.at, surface: event.surface,
                    conversationID: event.conversationID,
                    partitionKey: event.partitionKey, itemIDs: event.itemIDs)
            }
        }
        return repaired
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

/// Recognised sensitive content, dropped by learning in every mode.
/// Pattern-based and deliberately broad: a false positive only means a
/// statement is not learned, and the person can always add it by hand.
/// Automatic saving has a second, stricter gate below, because no keyword
/// list can recognise everything sensitive.
enum NodusSensitiveMemoryClassifier {
    static func classify(_ value: String) -> NodusMemorySensitivity {
        let text = value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        let tokens = Set(text.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        let prohibitedPhrases = [
            "password", "passcode", "passphrase", "api key", "secret key", "access token",
            "refresh token", "authentication token", "private key", "seed phrase",
            "recovery phrase", "recovery code", "one-time code", "one time code",
            "verification code", "security code", "login credential", "credit card",
            "debit card", "card number", "sort code", "account number", "ssh key",
            "two-factor", "two factor", "authenticator code", "backup code",
        ]
        let prohibitedTokens: Set<String> = ["pin", "otp", "cvv", "cvc", "iban", "2fa", "credentials"]
        if prohibitedPhrases.contains(where: text.contains) || !tokens.isDisjoint(with: prohibitedTokens) {
            return .prohibited
        }
        let sensitivePhrases = [
            // Financial
            "bank account", "bank details", "tax id", "tax code", "credit score",
            "how much i earn", "i earn", "my pay", "per month", "per year", "per annum",
            // Identifiers and documents
            "social security", "national insurance", "passport number", "nhs number",
            "driving licence", "driving license", "licence number", "license number",
            "identity card", "id number", "phone number", "mobile number", "email address",
            "date of birth", "born on", "born in 1", "born in 2", "birthday is",
            // Health
            "medical diagnosis", "medical condition", "health condition", "diagnosed with",
            "i was diagnosed", "mental health", "blood type", "blood pressure",
            "i take medication", "my medication", "my prescription", "in therapy",
            "my therapist", "my illness", "my disease", "my disability",
            // Address and location
            "home address", "my address", "precise location", "i live at", "i live in",
            "lives at", "my postcode", "zip code", "my street",
        ]
        let sensitiveTokens: Set<String> = [
            "salary", "wage", "wages", "income", "mortgage", "debt", "savings", "loan",
            "passport", "postcode", "ssn", "dob", "birthday", "birthdate", "address",
            "diagnosed", "diagnosis", "medication", "prescription", "pregnant", "cancer",
            "diabetes", "diabetic", "asthma", "depression", "anxiety", "adhd", "autism",
            "autistic", "epilepsy", "hiv", "illness", "disease", "disability", "disabled",
            "therapy", "therapist", "antidepressant", "insulin", "chemotherapy", "surgery",
            "hospitalised", "hospitalized", "allergic", "allergy", "allergies",
            "street", "avenue", "boulevard",
        ]
        if sensitivePhrases.contains(where: text.contains) || !tokens.isDisjoint(with: sensitiveTokens) {
            return .sensitive
        }
        // Shapes, whatever the words around them: an email address, a money
        // amount, a date, or a long run of digits (phone, card, account,
        // document numbers, with or without spaces and hyphens).
        if text.contains("@") || text.contains("\u{00A3}") || text.contains("$") || text.contains("\u{20AC}") {
            return .sensitive
        }
        if text.range(of: "[0-9]{1,2}[/.-][0-9]{1,2}[/.-][0-9]{2,4}", options: .regularExpression) != nil {
            return .sensitive
        }
        var runDigits = 0
        for character in text {
            if character.isNumber { runDigits += 1 }
            else if character == " " || character == "-" { continue }
            else { runDigits = 0 }
            if runDigits >= 7 { return .sensitive }
        }
        return .normal
    }
}

/// The fail-closed gate for saving without approval. A keyword list cannot
/// prove a statement is safe, so automatic mode saves only what is clearly
/// a preference or a standing instruction and carries nothing that could
/// be a value: no digits at all (PINs, dates, amounts, house numbers,
/// phone numbers), no address or link shape, no long token that could be a
/// key, and nothing the classifier recognises. Everything else waits for
/// the person in the approval queue.
enum NodusAutomaticMemoryGate {
    static func isClearlySafe(text: String, kind: NodusMemoryKind) -> Bool {
        guard kind == .preference || kind == .instruction else { return false }
        guard NodusSensitiveMemoryClassifier.classify(text) == .normal else { return false }
        guard !text.contains(where: \.isNumber) else { return false }
        let lower = text.lowercased()
        guard !lower.contains("@"), !lower.contains("http"), !lower.contains("www.") else { return false }
        let words = text.split { $0.isWhitespace }
        guard words.allSatisfy({ $0.count <= 24 }) else { return false }
        return true
    }
}

// MARK: - Automatic memory extraction (feature 3)
//
// Deterministic, high-precision extraction of memory candidates from a user
// turn. Only the user's own words are mined; the assistant's reply is never
// a source. Candidates go through `learn()`, which drops anything
// classified above `.normal` in every mode and then follows the person's
// learning mode: manual only saves nothing, suggested waits for approval
// in the queue, and automatic saves only a clear preference or standing
// instruction that passes the fail-closed gate (the rest queue). At most
// two candidates per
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
