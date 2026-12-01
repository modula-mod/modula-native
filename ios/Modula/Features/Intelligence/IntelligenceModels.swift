import Foundation

/// Governed-intelligence (GAI-01) models, parsed leniently from Greenfield JSON.
///
/// The server predating PR #220 returns bare arrays for the list endpoints; the
/// page parser accepts both the bare array and the paginated
/// `{items, nextCursor, limit, total}` shape, so the UI degrades gracefully
/// instead of failing on an older server. Nothing here invents data: every
/// field comes from the server response, and empty collections stay empty.

enum IntelligenceMissionStatus: String, Sendable, CaseIterable, Hashable {
    case draft
    case planning
    case awaitingVerification = "awaiting_verification"
    case awaitingAuthorization = "awaiting_authorization"
    case awaitingApproval = "awaiting_approval"
    case running
    case completed
    case failed
    case cancelled
    case blocked
    case unknown

    init(raw: String?) {
        guard let raw else { self = .unknown; return }
        self = IntelligenceMissionStatus(rawValue: raw) ?? .unknown
    }

    var displayName: String {
        switch self {
        case .draft: "Draft"
        case .planning: "Planning"
        case .awaitingVerification: "Awaiting verification"
        case .awaitingAuthorization: "Awaiting authorisation"
        case .awaitingApproval: "Needs approval"
        case .running: "Running"
        case .completed: "Completed"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        case .blocked: "Blocked"
        case .unknown: "Unknown"
        }
    }

    /// States only observable when the cycle was started from another
    /// device/session (start/approve are synchronous from this client).
    var isTransient: Bool {
        switch self {
        case .planning, .awaitingVerification, .awaitingAuthorization, .running: true
        default: false
        }
    }

    var isTerminal: Bool {
        switch self {
        case .completed, .failed, .cancelled, .blocked: true
        default: false
        }
    }
}

struct IntelligenceMission: Identifiable, Hashable, Sendable {
    let id: String
    let objective: String
    let status: IntelligenceMissionStatus
    let createdAt: Date?
    let updatedAt: Date?
    let completedAt: Date?

    static func from(_ value: JSONValue) -> IntelligenceMission? {
        guard let id = value["id"]?.string,
              let objective = value["objective"]?.string else { return nil }
        return IntelligenceMission(
            id: id,
            objective: objective,
            status: IntelligenceMissionStatus(raw: value["status"]?.string),
            createdAt: GreenfieldTimestamp.parse(value["createdAt"]?.string),
            updatedAt: GreenfieldTimestamp.parse(value["updatedAt"]?.string),
            completedAt: GreenfieldTimestamp.parse(value["completedAt"]?.string)
        )
    }
}

struct IntelligenceProposal: Identifiable, Hashable, Sendable {
    let id: String
    let missionId: String
    let moduleId: String?
    let family: String
    let capability: String
    let actionId: String?
    let input: JSONValue?

    static func from(_ value: JSONValue) -> IntelligenceProposal? {
        guard let id = value["id"]?.string,
              let missionId = value["missionId"]?.string,
              let family = value["family"]?.string,
              let capability = value["capability"]?.string else { return nil }
        return IntelligenceProposal(
            id: id,
            missionId: missionId,
            moduleId: value["moduleId"]?.string,
            family: family,
            capability: capability,
            actionId: value["actionId"]?.string,
            input: value["input"]
        )
    }

    /// One-line summary of the proposal input for the detail screen.
    var inputSummary: String? {
        guard let input else { return nil }
        return IntelligenceJSON.summary(input)
    }

    // Manual Hashable: the synthesized one needs every stored property to be
    // Hashable, but JSONValue is not. Hashing the identity is consistent with
    // the synthesized == (equal values have the same id, hence the same hash).
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct IntelligenceAkiCheck: Identifiable, Hashable, Sendable {
    let id: String
    let source: String
    let status: String
    let reasonCode: String
    let detail: String?

    static func from(_ value: JSONValue) -> IntelligenceAkiCheck? {
        guard let id = value["id"]?.string,
              let reasonCode = value["reasonCode"]?.string else { return nil }
        return IntelligenceAkiCheck(
            id: id,
            source: value["source"]?.string ?? "unknown",
            status: value["status"]?.string ?? "unknown",
            reasonCode: reasonCode,
            detail: value["detail"]?.string
        )
    }
}

struct IntelligenceAkiDecision: Identifiable, Hashable, Sendable {
    let id: String
    let verdict: String
    let risk: String
    let reversibility: String
    let checks: [IntelligenceAkiCheck]
    let evidenceState: String
    let conditions: [String]
    let conflicts: [String]
    let confidence: Double?

    static func from(_ value: JSONValue) -> IntelligenceAkiDecision? {
        guard let id = value["id"]?.string else { return nil }
        return IntelligenceAkiDecision(
            id: id,
            verdict: value["verdict"]?.string ?? "unknown",
            risk: value["risk"]?.string ?? "unknown",
            reversibility: value["reversibility"]?.string ?? "unknown",
            checks: value["checks"]?.array?.compactMap(IntelligenceAkiCheck.from) ?? [],
            evidenceState: value["evidenceState"]?.string ?? "NO_EVIDENCE",
            conditions: value["conditions"]?.array?.compactMap(\.string) ?? [],
            conflicts: value["conflicts"]?.array?.compactMap(\.string) ?? [],
            confidence: value["confidence"]?.number
        )
    }
}

struct IntelligenceGovernorDecision: Identifiable, Hashable, Sendable {
    let id: String
    let authorization: String
    let allowedCapabilities: [String]
    let constraints: [String]

    static func from(_ value: JSONValue) -> IntelligenceGovernorDecision? {
        guard let id = value["id"]?.string else { return nil }
        return IntelligenceGovernorDecision(
            id: id,
            authorization: value["authorization"]?.string ?? "unknown",
            allowedCapabilities: value["allowedCapabilities"]?.array?.compactMap(\.string) ?? [],
            constraints: value["constraints"]?.array?.compactMap(\.string) ?? []
        )
    }
}

enum IntelligenceApprovalStatus: String, Sendable, CaseIterable, Hashable {
    case pending
    case approved
    case rejected
    case expired
    case cancelled
    case unknown

    init(raw: String?) {
        guard let raw else { self = .unknown; return }
        self = IntelligenceApprovalStatus(rawValue: raw) ?? .unknown
    }

    var displayName: String {
        switch self {
        case .pending: "Pending"
        case .approved: "Approved"
        case .rejected: "Rejected"
        case .expired: "Expired"
        case .cancelled: "Cancelled"
        case .unknown: "Unknown"
        }
    }
}

struct IntelligenceApproval: Identifiable, Hashable, Sendable {
    let id: String
    let missionId: String
    let proposalId: String
    let reason: String
    let status: IntelligenceApprovalStatus
    let requestedAt: Date?
    let resolvedAt: Date?
    let expiresAt: Date?

    static func from(_ value: JSONValue) -> IntelligenceApproval? {
        guard let id = value["id"]?.string,
              let missionId = value["missionId"]?.string,
              let proposalId = value["proposalId"]?.string else { return nil }
        return IntelligenceApproval(
            id: id,
            missionId: missionId,
            proposalId: proposalId,
            reason: value["reason"]?.string ?? "",
            status: IntelligenceApprovalStatus(raw: value["status"]?.string),
            requestedAt: GreenfieldTimestamp.parse(value["requestedAt"]?.string),
            resolvedAt: GreenfieldTimestamp.parse(value["resolvedAt"]?.string),
            expiresAt: GreenfieldTimestamp.parse(value["expiresAt"]?.string)
        )
    }
}

struct IntelligenceExecution: Identifiable, Hashable, Sendable {
    let id: String
    let status: String
    let result: JSONValue?
    let errorCode: String?

    // Manual Hashable: see IntelligenceProposal — JSONValue is not Hashable.
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    static func from(_ value: JSONValue) -> IntelligenceExecution? {
        guard let id = value["id"]?.string else { return nil }
        return IntelligenceExecution(
            id: id,
            status: value["status"]?.string ?? "unknown",
            result: value["result"],
            errorCode: value["errorCode"]?.string
        )
    }
}

struct IntelligenceArtifact: Identifiable, Hashable, Sendable {
    let id: String
    let kind: String
    let mediaType: String
    let uri: String?

    static func from(_ value: JSONValue) -> IntelligenceArtifact? {
        guard let id = value["id"]?.string else { return nil }
        return IntelligenceArtifact(
            id: id,
            kind: value["kind"]?.string ?? "unknown",
            mediaType: value["mediaType"]?.string ?? "",
            uri: value["uri"]?.string
        )
    }
}

struct IntelligenceLedgerEvent: Identifiable, Hashable, Sendable {
    let id: String
    let type: String
    let timestamp: Date?
    let actorType: String
    let actorId: String?
    let correlationId: String?

    static func from(_ value: JSONValue) -> IntelligenceLedgerEvent? {
        guard let id = value["id"]?.string,
              let type = value["type"]?.string else { return nil }
        return IntelligenceLedgerEvent(
            id: id,
            type: type,
            timestamp: GreenfieldTimestamp.parse(value["timestamp"]?.string),
            actorType: value["actor"]?["type"]?.string ?? "system",
            actorId: value["actor"]?["id"]?.string,
            correlationId: value["correlationId"]?.string
        )
    }
}

struct IntelligenceApprovalQueueItem: Identifiable, Hashable, Sendable {
    let approval: IntelligenceApproval
    let missionId: String
    let missionObjective: String
    let missionStatus: IntelligenceMissionStatus
    let proposalId: String
    let proposalFamily: String
    let proposalCapability: String
    let proposalModuleId: String?

    var id: String { approval.id }

    static func from(_ value: JSONValue) -> IntelligenceApprovalQueueItem? {
        guard let approvalValue = value["approval"],
              let approval = IntelligenceApproval.from(approvalValue),
              let mission = value["mission"],
              let missionId = mission["id"]?.string,
              let missionObjective = mission["objective"]?.string,
              let proposal = value["proposal"],
              let proposalId = proposal["id"]?.string,
              let proposalFamily = proposal["family"]?.string,
              let proposalCapability = proposal["capability"]?.string else { return nil }
        return IntelligenceApprovalQueueItem(
            approval: approval,
            missionId: missionId,
            missionObjective: missionObjective,
            missionStatus: IntelligenceMissionStatus(raw: mission["status"]?.string),
            proposalId: proposalId,
            proposalFamily: proposalFamily,
            proposalCapability: proposalCapability,
            proposalModuleId: proposal["moduleId"]?.string
        )
    }
}

/// One page of a governed-intelligence list. Accepts both the paginated shape
/// (`{items, nextCursor, limit, total}`) and the historical bare-array shape
/// (pre-#220 servers), which is treated as a single page.
struct IntelligenceListPage<T: Sendable>: Sendable {
    var items: [T]
    var nextCursor: String?
    var total: Int?

    static func parse(_ value: JSONValue, item: (JSONValue) -> T?) -> IntelligenceListPage<T> {
        if let array = value.array {
            let items = array.compactMap(item)
            return IntelligenceListPage(items: items, nextCursor: nil, total: items.count)
        }
        let items = value["items"]?.array?.compactMap(item) ?? []
        return IntelligenceListPage(
            items: items,
            nextCursor: value["nextCursor"]?.string,
            total: value["total"]?.int
        )
    }
}

struct IntelligenceMissionDetail: Sendable {
    let mission: IntelligenceMission
    let plans: [JSONValue]
    let steps: [JSONValue]
    let proposals: [IntelligenceProposal]
    let akiDecisions: [IntelligenceAkiDecision]
    let governorDecisions: [IntelligenceGovernorDecision]
    let approvals: [IntelligenceApproval]
    let executions: [IntelligenceExecution]
    let artifacts: [IntelligenceArtifact]

    var firstProposal: IntelligenceProposal? { proposals.first }
    var firstAkiDecision: IntelligenceAkiDecision? { akiDecisions.first }
    var firstGovernorDecision: IntelligenceGovernorDecision? { governorDecisions.first }
    var pendingApproval: IntelligenceApproval? { approvals.first { $0.status == .pending } }
    var firstExecution: IntelligenceExecution? { executions.first }

    /// The detail endpoint returns `{mission, plans, steps, proposals, ...}`.
    /// The reject endpoint returns the bare mission instead; wrap that so the
    /// store can keep one detail type.
    static func from(_ value: JSONValue) -> IntelligenceMissionDetail? {
        if let missionValue = value["mission"],
           let mission = IntelligenceMission.from(missionValue) {
            return IntelligenceMissionDetail(
                mission: mission,
                plans: value["plans"]?.array ?? [],
                steps: value["steps"]?.array ?? [],
                proposals: value["proposals"]?.array?.compactMap(IntelligenceProposal.from) ?? [],
                akiDecisions: value["akiDecisions"]?.array?.compactMap(IntelligenceAkiDecision.from) ?? [],
                governorDecisions: value["governorDecisions"]?.array?.compactMap(IntelligenceGovernorDecision.from) ?? [],
                approvals: value["approvals"]?.array?.compactMap(IntelligenceApproval.from) ?? [],
                executions: value["executions"]?.array?.compactMap(IntelligenceExecution.from) ?? [],
                artifacts: value["artifacts"]?.array?.compactMap(IntelligenceArtifact.from) ?? []
            )
        }
        guard let mission = IntelligenceMission.from(value) else { return nil }
        return IntelligenceMissionDetail(
            mission: mission,
            plans: [], steps: [], proposals: [], akiDecisions: [],
            governorDecisions: [], approvals: [], executions: [], artifacts: []
        )
    }
}

enum IntelligenceJSON {
    /// Compact one-line summary of an arbitrary JSON value, for proposal inputs.
    static func summary(_ value: JSONValue, maxLength: Int = 200) -> String {
        let text: String
        switch value {
        case .string(let s): text = s
        case .number(let n): text = n.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(n)) : String(n)
        case .bool(let b): text = b ? "true" : "false"
        case .null: text = "—"
        case .array(let items):
            text = items.prefix(3).map { summary($0, maxLength: 60) }.joined(separator: ", ")
        case .object(let object):
            text = object.sorted(by: { $0.key < $1.key }).prefix(4)
                .map { "\($0.key): \(summary($0.value, maxLength: 60))" }
                .joined(separator: ", ")
        }
        return text.count > maxLength ? String(text.prefix(maxLength)) + "…" : text
    }
}
