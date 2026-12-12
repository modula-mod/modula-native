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
    /// Nil = quarantined: an unknown or corrupted partition key is never
    /// treated as Personal and is excluded from every retrieval.
    var partition: NodusMemoryPartition? { NodusMemoryPartition(key: partitionKey) }

    /// How this was learned. Legacy items have no learnedVia, so fall back
    /// to their source instead of mislabelling them as added by hand.
    var learnedViaLabel: String {
        switch learnedVia {
        case "automatic": return "Learned automatically"
        case "approved_suggestion", "suggestion": return "Approved by you"
        case "message": return "Saved from a message"
        case "manual": return "Added by you"
        default:
            switch source {
            case .manual: return "Added by you"
            case .suggestion: return "Approved by you"
            case .message: return "Saved from a message"
            }
        }
    }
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

    var partition: NodusMemoryPartition? { NodusMemoryPartition(key: partitionKey) }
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
    case invalidPartition

    var errorDescription: String? {
        switch self {
        case .empty: "Memory text is empty."
        case .invalidScope: "Conversation Memory requires a conversation."
        case .sensitiveInformation: "Sensitive information cannot be saved automatically."
        case .invalidPartition: "That memory partition is not valid."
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
            "Only clear preferences and standing instructions that pass a strict on-device check are saved straight away. Facts about people, projects and anything uncertain wait for your approval, and recognised credentials, financial, health, address, identifier or date-of-birth details are not learned at all. The check is pattern-based rather than perfect, so you can edit, disable or delete every entry here."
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

    /// Fail closed. Only a missing key (a pre-centre file) or the explicit
    /// Personal key is Personal; an empty, malformed or unknown key is nil
    /// (quarantined), never Personal memory.
    init?(key: String?) {
        guard let key else { self = .personal; return }
        if key == "personal" { self = .personal; return }
        guard key.hasPrefix("specialist:") else { return nil }
        let id = String(key.dropFirst("specialist:".count))
        guard Self.isValidSpecialistID(id) else { return nil }
        self = .specialist(id: id)
    }

    var isValid: Bool {
        switch self {
        case .personal: true
        case .specialist(let id): Self.isValidSpecialistID(id)
        }
    }

    static func isValidSpecialistID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.allSatisfy {
            $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "."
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

/// One recall: the memories actually included in the prompt for one
/// successfully generated reply (recorded after truncation and success).
/// On-device only, capped, and purged with the memories it names.
struct NodusMemoryRecallEvent: Identifiable, Sendable, Codable, Equatable {
    let id: UUID
    let at: Date
    let surface: NodusMemoryRecallSurface
    var conversationID: UUID?
    var partitionKey: String?
    var itemIDs: [UUID]

    var partition: NodusMemoryPartition? { NodusMemoryPartition(key: partitionKey) }
}

enum NodusMemoryLearnOutcome: Sendable, Equatable {
    case saved
    case queuedForApproval
    case skippedManualOnly
    case skippedSensitive
    case duplicate
}
