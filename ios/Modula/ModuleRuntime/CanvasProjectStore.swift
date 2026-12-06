import Foundation

/// Host-owned state for the `ui.canvas@1` capability, and the conversation
/// state for `ai.generate@1`.
///
/// Pure logic: no SwiftUI, no networking, no module-specific branches. The
/// palette catalogue comes from the product's own canvas node children (the
/// host never hard-codes a product's block kinds), and the structural rules
/// mirror the Builder Module's pure project logic
/// (`frontend/lib/builder.ts`). Semantic rules — what a contribution type
/// requires beyond a non-empty, well-formed project — belong to the module
/// and to Forge validation at submit time, not to this host.

// MARK: - Canvas

/// One palette entry: a block kind the product offers on its canvas.
/// `types` is empty when the kind is available for every contribution type
/// (the product omits `types` on the palette row's `addBlock` action).
struct CanvasBlockKind: Equatable, Sendable {
    let kind: String
    let label: String
    let description: String
    let types: [String]

    func available(forType type: String) -> Bool {
        types.isEmpty || types.contains(type)
    }
}

struct CanvasBlock: Equatable, Sendable, Identifiable {
    let id: String
    var kind: String
    var label: String
    var props: [String: String]

    /// Props in stable key order, for summaries and the property editor.
    var sortedProps: [(key: String, value: String)] {
        props.sorted { $0.key < $1.key }
    }

    var propsSummary: String {
        sortedProps.map(\.value).joined(separator: " · ")
    }
}

struct CanvasProject: Equatable, Sendable {
    var projectId: String
    var contributionType: String
    var name: String
    var contributionId: String
    var version: String
    var description: String
    var blocks: [CanvasBlock]
    var selectedBlockId: String?
    var createdAt: String
    var updatedAt: String
}

enum CanvasMoveDirection: String, Sendable {
    case up
    case down
}

/// The working copy of a contribution being composed on a canvas.
/// One store per capability binding, owned by the product-ui runtime.
final class CanvasProjectStore {
    private(set) var project: CanvasProject
    /// The palette catalogue, parsed from the product's canvas node children.
    var catalogue: [CanvasBlockKind] = []

    init(contributionType: String = "module") {
        let now = Self.isoNow()
        project = CanvasProject(
            projectId: UUID().uuidString,
            contributionType: contributionType,
            name: "",
            contributionId: "",
            version: "1.0.0",
            description: "",
            blocks: [],
            selectedBlockId: nil,
            createdAt: now,
            updatedAt: now
        )
    }

    /// The palette for the project's current contribution type.
    func palette() -> [CanvasBlockKind] {
        catalogue.filter { $0.available(forType: project.contributionType) }
    }

    /// Every contribution type the palette covers, in first-seen order.
    /// Drives the host's type picker; the host never hard-codes types.
    func contributionTypes() -> [String] {
        var seen: [String] = []
        for entry in catalogue {
            for type in entry.types where !seen.contains(type) {
                seen.append(type)
            }
        }
        return seen
    }

    @discardableResult
    func addBlock(kind: String, props: [String: String] = [:]) -> Bool {
        guard let entry = catalogue.first(where: { $0.kind == kind }),
              entry.available(forType: project.contributionType) else { return false }
        let block = CanvasBlock(
            id: UUID().uuidString,
            kind: kind,
            label: entry.label,
            props: props
        )
        project.blocks.append(block)
        project.selectedBlockId = block.id
        touch()
        return true
    }

    @discardableResult
    func removeBlock(id: String) -> Bool {
        guard project.blocks.contains(where: { $0.id == id }) else { return false }
        project.blocks.removeAll { $0.id == id }
        if project.selectedBlockId == id { project.selectedBlockId = nil }
        touch()
        return true
    }

    @discardableResult
    func moveBlock(id: String, direction: CanvasMoveDirection) -> Bool {
        guard let index = project.blocks.firstIndex(where: { $0.id == id }) else { return false }
        let target = direction == .up ? index - 1 : index + 1
        guard target >= 0, target < project.blocks.count else { return false }
        project.blocks.swapAt(index, target)
        touch()
        return true
    }

    func selectBlock(id: String?) {
        guard id == nil || project.blocks.contains(where: { $0.id == id }) else { return }
        project.selectedBlockId = id
    }

    var selectedBlock: CanvasBlock? {
        guard let id = project.selectedBlockId else { return nil }
        return project.blocks.first { $0.id == id }
    }

    @discardableResult
    func updateBlock(id: String, label: String?, props: [String: String]) -> Bool {
        guard let index = project.blocks.firstIndex(where: { $0.id == id }) else { return false }
        if let label { project.blocks[index].label = label }
        for (key, value) in props {
            project.blocks[index].props[key] = value
        }
        touch()
        return true
    }

    @discardableResult
    func removeBlockProp(id: String, key: String) -> Bool {
        guard let index = project.blocks.firstIndex(where: { $0.id == id }) else { return false }
        project.blocks[index].props.removeValue(forKey: key)
        touch()
        return true
    }

    /// Identity fields the canvas editor writes: name, contributionId,
    /// version, description. The contribution type goes through
    /// `setContributionType`, which drops blocks the new type cannot use.
    func updateIdentity(field: String, value: String) {
        switch field {
        case "name": project.name = value
        case "contributionId": project.contributionId = value
        case "version": project.version = value
        case "description": project.description = value
        default: return
        }
        touch()
    }

    func setContributionType(_ type: String) {
        let trimmed = type.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != project.contributionType else { return }
        project.contributionType = trimmed
        project.blocks.removeAll { block in
            !(catalogue.first(where: { $0.kind == block.kind })?.available(forType: trimmed) ?? false)
        }
        if let selected = project.selectedBlockId,
           !project.blocks.contains(where: { $0.id == selected }) {
            project.selectedBlockId = nil
        }
        touch()
    }

    /// Structural validation only: the host checks the project is
    /// well-formed (identity, semver, non-empty, kinds available for the
    /// type). Whether the project satisfies a type's semantic requirements
    /// is Forge's call at submit time.
    func validationErrors() -> [String] {
        var errors: [String] = []
        if project.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append("The project needs a name.")
        }
        if project.contributionId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append("The project needs an identifier.")
        }
        if project.version.trimmingCharacters(in: .whitespacesAndNewlines)
            .range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) == nil {
            errors.append("Version is not a valid semver (three numbers, for example 1.0.0).")
        }
        if project.blocks.isEmpty {
            errors.append("The canvas is empty — add a block from the palette, or ask the AI chat to build one.")
        }
        for block in project.blocks {
            let entry = catalogue.first(where: { $0.kind == block.kind })
            let available = entry?.available(forType: project.contributionType) ?? false
            if !available {
                errors.append("Block “\(block.label)” is not available for a \(project.contributionType).")
            }
        }
        return errors
    }

    /// The Forge draft body for this project. The blocks stay in the
    /// project — the draft is the submission, the project is the working
    /// copy — so the description summarises the blocks when the author
    /// left it blank.
    func draftBody() -> CanvasDraftBody {
        let summary = project.blocks.map(\.label).joined(separator: ", ")
        let description = project.description.trimmingCharacters(in: .whitespacesAndNewlines)
        return CanvasDraftBody(
            contributionType: project.contributionType,
            contributionId: project.contributionId.trimmingCharacters(in: .whitespacesAndNewlines),
            version: project.version.trimmingCharacters(in: .whitespacesAndNewlines),
            name: project.name.trimmingCharacters(in: .whitespacesAndNewlines),
            description: description.isEmpty
                ? "Built with the visual builder: \(project.blocks.count) block\(project.blocks.count == 1 ? "" : "s") (\(summary))."
                : description
        )
    }

    /// Append a generated plan's blocks to the canvas. Returns how many
    /// blocks landed. Every block gets a fresh host id.
    @discardableResult
    func applyPlan(_ plan: AiBuildPlan) -> Int {
        for planBlock in plan.blocks {
            project.blocks.append(CanvasBlock(
                id: UUID().uuidString,
                kind: planBlock.kind,
                label: planBlock.label,
                props: planBlock.props
            ))
        }
        if !plan.blocks.isEmpty { touch() }
        return plan.blocks.count
    }

    // MARK: - Product UI records

    /// The project as the selected record of its capability binding, so
    /// the product's declarative nodes can read identity fields through
    /// `valuePath` (name, contributionId, version, description,
    /// contributionType, blockCount, selectedBlockId).
    func projectRecord(id: String) -> ProductUIRecord {
        ProductUIRecord(
            id: id,
            revision: 1,
            data: [
                "contributionType": .string(project.contributionType),
                "name": .string(project.name),
                "contributionId": .string(project.contributionId),
                "version": .string(project.version),
                "description": .string(project.description),
                "blockCount": .number(Double(project.blocks.count)),
                "selectedBlockId": .string(project.selectedBlockId ?? ""),
            ],
            deleted: false,
            createdAt: project.createdAt,
            updatedAt: project.updatedAt
        )
    }

    /// The blocks as rows of the capability binding, so a `List` bound to
    /// the project can render them (kind, label, propsSummary).
    func blockRecords() -> [ProductUIRecord] {
        project.blocks.map { block in
            ProductUIRecord(
                id: block.id,
                revision: 1,
                data: [
                    "kind": .string(block.kind),
                    "label": .string(block.label),
                    "propsSummary": .string(block.propsSummary),
                    "props": .object(block.props.mapValues { .string($0) }),
                ],
                deleted: false,
                createdAt: "",
                updatedAt: ""
            )
        }
    }

    private func touch() {
        project.updatedAt = Self.isoNow()
    }

    static func isoNow() -> String {
        ISO8601DateFormatter().string(from: Date())
    }
}

/// The Forge draft body for a canvas project. The server's create endpoint
/// is still module-shaped, so `contributionId` is sent as `moduleId` and
/// `contributionType` is not sent; the caller records the type locally.
struct CanvasDraftBody: Equatable, Sendable {
    let contributionType: String
    let contributionId: String
    let version: String
    let name: String
    let description: String
    let permissions: [String]

    init(
        contributionType: String,
        contributionId: String,
        version: String,
        name: String,
        description: String,
        permissions: [String] = []
    ) {
        self.contributionType = contributionType
        self.contributionId = contributionId
        self.version = version
        self.name = name
        self.description = description
        self.permissions = permissions
    }

    /// The body for `POST /v1/forge/drafts`, mirroring the Builder
    /// Module's `createDraft` server body.
    var serverBody: [String: JSONValue] {
        [
            "moduleId": .string(contributionId),
            "version": .string(version),
            "name": .string(name),
            "description": .string(description),
            "permissions": .array(permissions.map { .string($0) }),
        ]
    }
}

/// A packaged draft the host should submit. The idempotency key makes a
/// retried submit safe: the same key returns the first draft.
struct CanvasDraftSubmission: Equatable, Sendable {
    let idempotencyKey: String
    let body: CanvasDraftBody
}

// MARK: - AI build plan

struct AiPlanBlock: Equatable, Sendable {
    let kind: String
    let label: String
    let props: [String: String]
}

struct AiBuildPlan: Equatable, Sendable {
    let summary: String
    let blocks: [AiPlanBlock]
}

enum CanvasPlanError: Error, LocalizedError, Equatable {
    case notJSON
    case missingSummary
    case invalidBlocks
    case unknownBlockKind(String)
    case invalidBlock(Int)

    var errorDescription: String? {
        switch self {
        case .notJSON:
            "The model did not return a plan. Try again."
        case .missingSummary:
            "The model's plan had no summary. Try again."
        case .invalidBlocks:
            "The model's plan had no blocks list. Try again."
        case .unknownBlockKind(let kind):
            "The model suggested a block kind this canvas does not have (“\(kind)”). Try again."
        case .invalidBlock(let index):
            "The model's plan had a block that could not be read (block \(index + 1)). Try again."
        }
    }
}

/// Parses a model's plan reply into an `AiBuildPlan`. The model is asked
/// for JSON only, but replies are parsed leniently — a fenced code block
/// or surrounding prose is tolerated — and strictly validated: every block
/// kind must be in the canvas palette. An unknown kind fails the whole
/// plan; the host never applies a block it cannot name.
enum CanvasPlanParser {
    static func parse(_ text: String, catalogue: [CanvasBlockKind]) throws -> AiBuildPlan {
        var candidate = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.hasPrefix("```") {
            candidate = String(candidate.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.hasPrefix("json") {
                candidate = String(candidate.dropFirst(4))
            }
            if let fence = candidate.range(of: "```") {
                candidate = String(candidate[..<fence.lowerBound])
            }
        }
        guard let start = candidate.firstIndex(of: "{"),
              let end = candidate.lastIndex(of: "}"),
              start <= end,
              let data = String(candidate[start...end]).data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data),
              let object = json as? [String: Any] else {
            throw CanvasPlanError.notJSON
        }
        guard let summary = object["summary"] as? String,
              !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CanvasPlanError.missingSummary
        }
        guard let rawBlocks = object["blocks"] as? [[String: Any]] else {
            throw CanvasPlanError.invalidBlocks
        }
        var blocks: [AiPlanBlock] = []
        for (index, raw) in rawBlocks.enumerated() {
            guard let kind = raw["kind"] as? String, !kind.isEmpty else {
                throw CanvasPlanError.invalidBlock(index)
            }
            guard let entry = catalogue.first(where: { $0.kind == kind }) else {
                throw CanvasPlanError.unknownBlockKind(kind)
            }
            let label = (raw["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            var props: [String: String] = [:]
            if let rawProps = raw["props"] as? [String: Any] {
                for (key, value) in rawProps {
                    // NSNumber bridges to Bool on a plain `as` cast, so a
                    // JSON number would read as a boolean. Tell them apart
                    // by the Obj-C type: booleans are `c` (char), numbers
                    // are not.
                    switch value {
                    case let string as String:
                        props[key] = string
                    case let number as NSNumber:
                        if String(cString: number.objCType) == "c" {
                            props[key] = number.boolValue ? "true" : "false"
                        } else {
                            props[key] = stringValue(of: number)
                        }
                    default:
                        break
                    }
                }
            }
            blocks.append(AiPlanBlock(
                kind: kind,
                label: label?.isEmpty == false ? label! : entry.label,
                props: props
            ))
        }
        return AiBuildPlan(summary: summary, blocks: blocks)
    }

    private static func stringValue(of number: NSNumber) -> String {
        let double = number.doubleValue
        if double.truncatingRemainder(dividingBy: 1) == 0, abs(double) < 9_000_000_000_000_000 {
            return String(Int(double))
        }
        return number.stringValue
    }
}

// MARK: - AI conversation

enum AiConversationRole: String, Sendable {
    case user
    case assistant
}

struct AiConversationMessage: Equatable, Sendable, Identifiable {
    let id: String
    let role: AiConversationRole
    var text: String
    let createdAt: String
    var pending: Bool
}

/// The host-owned conversation for an `ai.generate@1` binding. Messages
/// are rows of the binding; provider label, message count and the pending
/// flag live on the conversation itself (the selected record).
final class AiConversationStore {
    private(set) var messages: [AiConversationMessage] = []
    var providerId: String = ""
    var providerLabel: String = "Checking for a model provider…"
    private(set) var pending: Bool = false

    func appendUser(_ text: String) {
        messages.append(AiConversationMessage(
            id: UUID().uuidString,
            role: .user,
            text: text,
            createdAt: CanvasProjectStore.isoNow(),
            pending: false
        ))
    }

    func appendAssistant(_ text: String) {
        messages.append(AiConversationMessage(
            id: UUID().uuidString,
            role: .assistant,
            text: text,
            createdAt: CanvasProjectStore.isoNow(),
            pending: false
        ))
    }

    func setPending(_ value: Bool) {
        pending = value
    }

    func messageRecords() -> [ProductUIRecord] {
        messages.map { message in
            ProductUIRecord(
                id: message.id,
                revision: 1,
                data: [
                    "role": .string(message.role.rawValue),
                    "text": .string(message.text),
                    "createdAt": .string(message.createdAt),
                    "pending": .bool(message.pending),
                ],
                deleted: false,
                createdAt: message.createdAt,
                updatedAt: message.createdAt
            )
        }
    }

    /// The conversation as the selected record of its capability binding,
    /// so the product's declarative nodes can read the provider label,
    /// message count and pending flag through `valuePath`.
    func metaRecord(id: String) -> ProductUIRecord {
        ProductUIRecord(
            id: id,
            revision: 1,
            data: [
                "providerId": .string(providerId),
                "providerLabel": .string(providerLabel),
                "messageCount": .number(Double(messages.count)),
                "pending": .bool(pending),
            ],
            deleted: false,
            createdAt: "",
            updatedAt: ""
        )
    }
}
