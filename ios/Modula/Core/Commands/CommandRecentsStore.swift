import Foundation
import Observation

/// Device-local recent commands, use counts and pinned favourites.
/// Never syncs to Greenfield. Never stores sensitive values.
@MainActor @Observable
final class CommandRecentsStore {
    private let store: PrivateFileStore
    private let filename = "recents.json"
    private let usageFilename = "usage.json"
    private let pinsFilename = "pins.json"
    private let limit: Int
    private let pinLimit = 8
    private(set) var recentIDs: [CommandID] = []
    /// How often each command has actually been run from the Command
    /// Centre on this device. Drives the usage-based Suggested order —
    /// a command only earns a count by being executed, never by showing.
    private(set) var useCounts: [CommandID: Int] = [:]
    /// Commands the user pinned to the Favourites strip by long-press.
    private(set) var pinnedIDs: [CommandID] = []

    init(limit: Int = 16, store: PrivateFileStore = PrivateFileStore(domain: .commands)) {
        self.limit = limit
        self.store = store
        load()
    }

    func record(_ command: ModulaCommand) {
        guard Self.isSafeForRecents(command) else { return }
        var next = recentIDs.filter { $0 != command.id }
        next.insert(command.id, at: 0)
        if next.count > limit { next = Array(next.prefix(limit)) }
        recentIDs = next
        useCounts[command.id, default: 0] += 1
        persist()
    }

    func useCount(for id: CommandID) -> Int {
        useCounts[id] ?? 0
    }

    /// Most-used command ids: count first, recency breaks ties, then the
    /// order commands were first counted so the result is deterministic.
    func frequentIDs(limit: Int = 8) -> [CommandID] {
        let recency = Dictionary(uniqueKeysWithValues: recentIDs.enumerated().map { ($0.element, $0.offset) })
        return useCounts
            .filter { $0.value > 0 }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                let l = recency[lhs.key] ?? Int.max
                let r = recency[rhs.key] ?? Int.max
                if l != r { return l < r }
                return lhs.key.rawValue < rhs.key.rawValue
            }
            .prefix(limit)
            .map(\.key)
    }

    func isPinned(_ id: CommandID) -> Bool {
        pinnedIDs.contains(id)
    }

    /// Pinning follows the same privacy filter as recents: a command that
    /// must not be remembered must not be pinnable either.
    func pin(_ command: ModulaCommand) {
        guard Self.isSafeForRecents(command) else { return }
        guard !pinnedIDs.contains(command.id), pinnedIDs.count < pinLimit else { return }
        pinnedIDs.append(command.id)
        persist()
    }

    func unpin(_ id: CommandID) {
        guard pinnedIDs.contains(id) else { return }
        pinnedIDs.removeAll { $0 == id }
        persist()
    }

    /// The sheet's Clear action: history and the counts derived from it
    /// go; deliberate pins stay (they are curation, not history).
    func clearRecents() {
        recentIDs = []
        useCounts = [:]
        try? store.remove(filename: filename)
        try? store.remove(filename: usageFilename)
    }

    /// Full wipe — account change. Pins are this account's curation, so
    /// they go with everything else.
    func clear() {
        clearRecents()
        pinnedIDs = []
        try? store.remove(filename: pinsFilename)
    }

    /// Privacy filter: reject commands whose titles/subtitles look like message bodies or draft text.
    static func isSafeForRecents(_ command: ModulaCommand) -> Bool {
        if command.category == .developer { return false }
        switch command.action {
        case .shareStart, .functionInvoke:
            return false
        case .searchStart(let query) where (query?.isEmpty == false):
            // Do not remember free-form search terms.
            return false
        default:
            break
        }
        let blob = ([command.title, command.subtitle].compactMap { $0 } + command.aliases).joined(separator: " ")
        if blob.count > 80 { return false }
        if blob.contains("\"") || blob.contains("“") || blob.contains("”") { return false }
        return true
    }

    private func load() {
        if let data = try? store.loadData(filename: filename),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            recentIDs = decoded.map(CommandID.init(rawValue:))
        } else {
            recentIDs = []
        }
        if let data = try? store.loadData(filename: usageFilename),
           let decoded = try? JSONDecoder().decode([String: Int].self, from: data) {
            useCounts = Dictionary(uniqueKeysWithValues: decoded.map { (CommandID(rawValue: $0.key), $0.value) })
        } else {
            useCounts = [:]
        }
        if let data = try? store.loadData(filename: pinsFilename),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            pinnedIDs = decoded.map(CommandID.init(rawValue:))
        } else {
            pinnedIDs = []
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(recentIDs.map(\.rawValue)) {
            try? store.saveData(data, filename: filename)
        }
        let counts = Dictionary(uniqueKeysWithValues: useCounts.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(counts) {
            try? store.saveData(data, filename: usageFilename)
        }
        if let data = try? JSONEncoder().encode(pinnedIDs.map(\.rawValue)) {
            try? store.saveData(data, filename: pinsFilename)
        }
    }
}
