import Foundation

enum NodusMemoryScope: String, Sendable, Codable, CaseIterable {
    case global
    case conversation
}

enum NodusMemoryKind: String, Sendable, Codable, CaseIterable {
    case preference
    case instruction
    case project
    case personReference = "person-reference"
    case generalFact = "general-fact"
    case workflow

    var displayName: String {
        switch self {
        case .personReference: "Person / reference"
        case .generalFact: "General fact"
        default: rawValue.capitalized
        }
    }
}

enum NodusMemorySource: String, Sendable, Codable {
    case manual
    case suggestion
    case message
}

enum NodusMemorySensitivity: String, Sendable, Codable, CaseIterable {
    case normal
    case privateData = "private"
    case sensitive
    case prohibited
}

struct NodusMemoryItem: Identifiable, Sendable, Codable, Equatable {
    let id: UUID
    var scope: NodusMemoryScope
    var conversationID: UUID?
    var kind: NodusMemoryKind
    var text: String
    let source: NodusMemorySource
    let createdAt: Date
    var updatedAt: Date
    let confirmedAt: Date
    var active: Bool
    var sensitivity: NodusMemorySensitivity
    // Find 23 additions. All optional so a memory.json written before the
    // memory centre decodes unchanged (nil = unpinned, Personal, no origin).
    var pinned: Bool? = nil
    var partitionKey: String? = nil
    var originConversationID: UUID? = nil
    /// "manual", "message", "approved_suggestion" or "automatic".
    var learnedVia: String? = nil

    var isPinned: Bool { pinned == true }
    var partition: NodusMemoryPartition { NodusMemoryPartition(key: partitionKey) }
}

struct NodusMemorySuggestion: Identifiable, Sendable, Codable, Equatable {
    let id: UUID
    var scope: NodusMemoryScope
    var conversationID: UUID?
    var kind: NodusMemoryKind
    var text: String
    let createdAt: Date
    let sensitivity: NodusMemorySensitivity
    var partitionKey: String? = nil
    var originConversationID: UUID? = nil

    var partition: NodusMemoryPartition { NodusMemoryPartition(key: partitionKey) }
}

struct NodusMemoryMatch: Identifiable, Sendable, Equatable {
    let item: NodusMemoryItem
    let relevance: Double
    var id: UUID { item.id }
}

enum NodusMemoryError: Error, LocalizedError, Equatable {
    case empty
    case invalidScope
    case sensitiveInformation

    var errorDescription: String? {
        switch self {
        case .empty: "Memory text is empty."
        case .invalidScope: "Conversation Memory requires a conversation."
        case .sensitiveInformation: "Sensitive information cannot be saved automatically."
        }
    }
}


/// How new memories may be learned (find 23). The default keeps the
/// behaviour that shipped before the choice existed: candidates wait in
/// the approval queue and nothing is saved without the person.
enum NodusMemoryLearningMode: String, Sendable, Codable, CaseIterable {
    case automatic
    case suggested
    case manualOnly = "manual-only"

    var displayName: String {
        switch self {
        case .automatic: "Automatic"
        case .suggested: "Suggested for approval"
        case .manualOnly: "Manual only"
        }
    }

    var explanation: String {
        switch self {
        case .automatic:
            "Clear statements in your own words are saved straight away. Anything sensitive is still never saved automatically, and you can edit, disable or delete every entry here."
        case .suggested:
            "Clear statements in your own words wait in the approval queue. Nothing is saved until you approve it."
        case .manualOnly:
            "Nothing is learned from chats. Memory only holds what you add yourself."
        }
    }
}

/// Strict memory separation (find 23, Moliboo doctrine). The Personal
/// Moliboo's memory and each specialist's domain casebook are different
/// partitions of the one on-device store: retrieval, learning, dedupe and
/// the recall log are all partition-scoped, so a specialist can never
/// receive Personal episodic or relationship memory and the Personal
/// never auto-learns from a specialist's direct thread. No specialist
/// threads exist yet; the boundary is enforced in the store now so they
/// cannot be built across it later.
enum NodusMemoryPartition: Sendable, Equatable, Hashable {
    case personal
    case specialist(id: String)

    var key: String {
        switch self {
        case .personal: "personal"
        case .specialist(let id): "specialist:\(id)"
        }
    }

    init(key: String?) {
        if let key, key.hasPrefix("specialist:") {
            let id = String(key.dropFirst("specialist:".count))
            self = id.isEmpty ? .personal : .specialist(id: id)
        } else {
            self = .personal
        }
    }
}

enum NodusMemoryRecallSurface: String, Sendable, Codable {
    case nodusChat = "nodus-chat"
    case molibooChat = "moliboo-chat"

    var displayName: String {
        switch self {
        case .nodusChat: "Chat"
        case .molibooChat: "Moliboo"
        }
    }
}

/// One recall: exactly the memories handed to the model for one reply.
/// On-device only, capped, and purged with the memories it names.
struct NodusMemoryRecallEvent: Identifiable, Sendable, Codable, Equatable {
    let id: UUID
    let at: Date
    let surface: NodusMemoryRecallSurface
    var conversationID: UUID?
    var partitionKey: String?
    var itemIDs: [UUID]

    var partition: NodusMemoryPartition { NodusMemoryPartition(key: partitionKey) }
}

enum NodusMemoryLearnOutcome: Sendable, Equatable {
    case saved
    case queuedForApproval
    case skippedManualOnly
    case skippedSensitive
    case duplicate
}
