import Foundation
import Observation
import SwiftUI
import UIKit

enum NodusDeveloperRating: String, Sendable, Equatable, Codable, CaseIterable {
    case good
    case wrong
    case unsure
    case outdated
    case hallucinated

    var displayName: String { rawValue.capitalized }
    var needsCorrection: Bool { self == .wrong || self == .outdated || self == .hallucinated }
}

struct NodusDeveloperEvaluation: Identifiable, Sendable, Equatable, Codable {
    let id: UUID
    let modelID: String
    let modelStage: NodusModelStage
    let prompt: String
    let response: String
    let rating: NodusDeveloperRating
    let confidence: NodusConfidenceBand
    let freshness: NodusFreshness
    let note: String?
    let createdAt: Date
}

actor NodusDeveloperEvaluationStore {
    nonisolated let exportURL: URL
    private let fileURL: URL
    private var records: [NodusDeveloperEvaluation]

    init(fileURL: URL? = nil, exportURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let root = support.appending(path: "Modula/Nodus")
        let resolvedFile = fileURL ?? root.appending(path: "developer-evaluations.json")
        let resolvedExport = exportURL ?? root.appending(path: "developer-evaluations.jsonl")
        self.fileURL = resolvedFile
        self.exportURL = resolvedExport
        self.records = (try? Data(contentsOf: resolvedFile))
            .flatMap { try? JSONDecoder.modulaNodus.decode([NodusDeveloperEvaluation].self, from: $0) } ?? []
        try? FileManager.default.createDirectory(at: resolvedFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Self.writeExport(records, to: resolvedExport)
    }

    func upsert(_ evaluation: NodusDeveloperEvaluation) throws {
        records.removeAll { $0.id == evaluation.id }
        records.append(evaluation)
        let encoder = JSONEncoder.modulaNodus
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(records).write(to: fileURL, options: [.atomic, .completeFileProtection])
        try Self.writeExport(records, to: exportURL)
    }

    func snapshot() -> [NodusDeveloperEvaluation] { records }

    /// Account change: evaluations copy the previous account's prompts and
    /// responses. Clear the in-memory records and delete both the store
    /// file and its JSONL export.
    func purgeForAccountChange() {
        records = []
        try? FileManager.default.removeItem(at: fileURL)
        try? FileManager.default.removeItem(at: exportURL)
    }

    private static func writeExport(_ records: [NodusDeveloperEvaluation], to url: URL) throws {
        let encoder = JSONEncoder.modulaNodus
        encoder.outputFormatting = [.sortedKeys]
        var data = Data()
        for record in records {
            data.append(try encoder.encode(record))
            data.append(Data("\n".utf8))
        }
        try data.write(to: url, options: [.atomic, .completeFileProtection])
    }
}

private extension JSONEncoder {
    static var modulaNodus: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static var modulaNodus: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

// Ships in Release behind NodusChatFeature; developer-only affordances stay behind
// NodusChatPresentation.developerWorkspace and the DEBUG-only Developer settings routes.
typealias NodusChatMessage = NodusMessage

@MainActor @Observable
final class NodusChatViewModel {
    var input = ""
    private(set) var messages: [NodusMessage] = []
    private(set) var conversations: [NodusConversation] = []
    private(set) var activeConversation: NodusConversation?
    private(set) var availability: IntelligenceAvailability = .modelNotInstalled
    private(set) var loadState: NodusLoadState = .unloaded
    private(set) var modelIdentity: NodusModelIdentity?
    private(set) var isGenerating = false
    private(set) var errorMessage: String?
    private(set) var verificationStatus: String?
    private(set) var evaluationStatus: String?
    private(set) var progressText: String?
    private(set) var progressStage: NodusReasoningStage?
    private(set) var ratings: [UUID: NodusDeveloperRating] = [:]
    private(set) var attachmentImages: [UUID: UIImage] = [:]
    private(set) var reactions: [UUID: [String]] = [:]
    private(set) var library = NodusLibrarySnapshot()
    private(set) var molibooIdentity: NodusMolibooIdentity?
    /// Genesis persona for this session, set by the owning view once
    /// the resident loads; every later conversation reuses it.
    private(set) var genesisPersonaText: String?
    private(set) var activeMission: NodusMissionDetail?
    private(set) var missionError: String?
    private(set) var missionBusy = false
    /// Presence S5 (§4.3): governed-tool chips are promises — they may
    /// exist only when a mission client is configured to run them.
    var canRunTools: Bool { missionClient != nil }
    /// Presence S5 (§4.2): a server approval is waiting on the user —
    /// the Governor's real signal, from the mission detail itself.
    var hasPendingApproval: Bool { activeMission?.pendingApprovals.isEmpty == false }
    private var missionClient: NodusMissionClient?
    private var missionPollTask: Task<Void, Never>?
    private var generationTask: Task<Void, Never>?
    private var conversationStore: NodusConversationStore?
    private let attachmentFiles = PrivateFileStore(domain: .nodusConversations)
    private let reactionKey = "nodus.chat.reactions.v1"

    var thinkStep: NodusThinkStep {
        let stored = activeConversation.flatMap { library.placement(for: $0.id)?.thinkSteps } ?? 0
        return NodusThinkStep.resolve(stored: stored, mode: activeConversation?.reasoningMode ?? .standard)
    }

    var canSend: Bool {
        availability == .available
            && activeConversation != nil
            && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isGenerating
    }

    func configure(using app: AppEnvironment) async {
        conversationStore = app.nodusConversationStore
        conversations = await app.nodusConversationStore.all()
        if let first = conversations.first {
            setActive(first)
        } else if let created = try? await app.nodusConversationStore.create() {
            setActive(created)
            conversations = await app.nodusConversationStore.all()
        }
        loadReactions()
        hydrateImages()
        await reloadLibrary()
        missionClient = NodusMissionClient(client: app.client)
        await refresh(using: app.intelligence)
        await applyEquippedMolibooIdentity()
    }

    func refresh(using intelligence: ModulaIntelligence) async {
        let snapshot = await intelligence.diagnosticsSnapshot()
        availability = snapshot.nodusProviderAvailability ?? .modelNotInstalled
        loadState = snapshot.nodusLoadState ?? .unloaded
        modelIdentity = snapshot.nodusModelIdentity
    }

    func newConversation(projectID: UUID? = nil, folderID: UUID? = nil) async {
        guard let conversationStore, let created = try? await conversationStore.create() else { return }
        if projectID != nil || folderID != nil {
            library = (try? await conversationStore.place(conversationID: created.id, projectID: projectID, folderID: folderID)) ?? library
        }
        conversations = await conversationStore.all()
        setActive(created)
        await applyGenesisPersona(genesisPersonaText)
    }

    func duplicate(_ conversation: NodusConversation) async {
        guard let conversationStore else { return }
        let copy = NodusConversation(
            title: "\(conversation.title) copy",
            modelID: conversation.modelID,
            modelStage: conversation.modelStage,
            reasoningMode: conversation.reasoningMode,
            searchEnabled: conversation.searchEnabled,
            attachedKnowledgeCollectionIDs: conversation.attachedKnowledgeCollectionIDs,
            memoryEnabled: conversation.memoryEnabled,
            messages: conversation.messages
        )
        try? await conversationStore.upsert(copy)
        if let placement = library.placement(for: conversation.id) {
            library = (try? await conversationStore.place(conversationID: copy.id, projectID: placement.projectID, folderID: placement.folderID)) ?? library
            if !placement.note.isEmpty {
                library = (try? await conversationStore.setChatNote(id: copy.id, note: placement.note)) ?? library
            }
        }
        conversations = await conversationStore.all()
        setActive(copy)
        await applyGenesisPersona(genesisPersonaText)
    }

    func placeActive(projectID: UUID?, folderID: UUID?) async {
        guard let id = activeConversation?.id else { return }
        await place(id, projectID: projectID, folderID: folderID)
    }

    func place(_ conversationID: UUID, projectID: UUID?, folderID: UUID?) async {
        guard let conversationStore else { return }
        library = (try? await conversationStore.place(conversationID: conversationID, projectID: projectID, folderID: folderID)) ?? library
    }

    func createProject(name: String, symbol: String, brief: String) async {
        guard let conversationStore else { return }
        library = (try? await conversationStore.createProject(name: name, symbol: symbol, brief: brief)) ?? library
    }

    func updateProject(_ project: NodusProject, name: String, symbol: String, brief: String) async {
        guard let conversationStore else { return }
        library = (try? await conversationStore.updateProject(id: project.id, name: name, symbol: symbol, brief: brief)) ?? library
    }

    func setProjectArchived(_ project: NodusProject, archived: Bool) async {
        guard let conversationStore else { return }
        library = (try? await conversationStore.setProjectArchived(id: project.id, archived: archived)) ?? library
    }

    func deleteProject(_ project: NodusProject) async {
        guard let conversationStore else { return }
        library = (try? await conversationStore.deleteProject(id: project.id)) ?? library
    }

    func createFolder(name: String, projectID: UUID?) async {
        guard let conversationStore else { return }
        library = (try? await conversationStore.createFolder(name: name, projectID: projectID)) ?? library
    }

    func renameFolder(_ folder: NodusFolder, name: String) async {
        guard let conversationStore else { return }
        library = (try? await conversationStore.renameFolder(id: folder.id, name: name)) ?? library
    }

    func deleteFolder(_ folder: NodusFolder) async {
        guard let conversationStore else { return }
        library = (try? await conversationStore.deleteFolder(id: folder.id)) ?? library
    }

    func setArchived(_ conversation: NodusConversation, archived: Bool) async {
        guard let conversationStore else { return }
        library = (try? await conversationStore.setChatArchived(id: conversation.id, archived: archived)) ?? library
    }

    func setFavorite(_ conversation: NodusConversation, favorite: Bool) async {
        guard let conversationStore else { return }
        library = (try? await conversationStore.setChatFavorite(id: conversation.id, favorite: favorite)) ?? library
    }

    func setImportant(_ conversation: NodusConversation, important: Bool) async {
        guard let conversationStore else { return }
        library = (try? await conversationStore.setChatFlags(id: conversation.id, important: important)) ?? library
    }

    func setColor(_ conversation: NodusConversation, color: String) async {
        guard let conversationStore else { return }
        library = (try? await conversationStore.setChatFlags(id: conversation.id, color: color)) ?? library
    }

    func setInstructions(_ conversation: NodusConversation, instructions: String) async {
        guard let conversationStore else { return }
        library = (try? await conversationStore.setChatFlags(id: conversation.id, instructions: instructions)) ?? library
    }

    func setPersona(_ text: String) async {
        guard let id = activeConversation?.id, let conversationStore else { return }
        library = (try? await conversationStore.setChatFlags(id: id, persona: text)) ?? library
    }

    /// Applies the equipped Moliboo's identity to the active conversation,
    /// but only when it has no persona yet — never overwriting one the user
    /// set. Also refreshes `molibooIdentity` for the chat header.
    func applyEquippedMolibooIdentity() async {
        let identity = NodusMolibooIdentity.equipped()
        molibooIdentity = identity
        guard let identity, activePersona.isEmpty else { return }
        await setPersona(identity.personaText)
    }

    /// A0: the only Moliboo persona a Personal chat may carry.
    /// Remembers the text for conversations created later, fills an
    /// empty persona, and REPLACES an automatic one — the old kind/Pip
    /// persona or a stale Genesis persona (rename). A persona the user
    /// wrote themselves is never overwritten.
    func applyGenesisPersona(_ text: String?) async {
        molibooIdentity = nil
        if let text, !text.isEmpty { genesisPersonaText = text }
        guard let text = genesisPersonaText,
              Self.personaNeedsGenesis(activePersona) else { return }
        await setPersona(text)
    }

    nonisolated static func personaNeedsGenesis(_ stored: String) -> Bool {
        let t = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return true }
        // Automatic kind persona: "You are <Name>, Moliboo #072, … personal Moliboo companion…"
        if t.hasPrefix("You are "), t.contains(", Moliboo #"), t.contains("personal Moliboo companion") { return true }
        // Stale automatic Genesis persona (e.g. after a rename).
        if t.hasPrefix("You are "), t.contains("a Moliboo companion"), t.contains("Registry MLB-GEN-") { return true }
        return false
    }

    func toggleSkill(_ skill: NodusSkill) async {
        guard let id = activeConversation?.id, let conversationStore else { return }
        var enabled = NodusSkill.enabled(in: library.placement(for: id)?.skillIDs ?? "")
        if let index = enabled.firstIndex(of: skill) {
            enabled.remove(at: index)
        } else {
            enabled.append(skill)
        }
        library = (try? await conversationStore.setChatFlags(id: id, skillIDs: NodusSkill.stored(from: enabled))) ?? library
    }

    var activePersona: String {
        activeConversation.flatMap { library.placement(for: $0.id)?.persona } ?? ""
    }

    var activeSkills: [NodusSkill] {
        let stored = activeConversation.flatMap { library.placement(for: $0.id)?.skillIDs } ?? ""
        return NodusSkill.enabled(in: stored)
    }

    var messageDensity: String {
        let stored = activeConversation.flatMap { library.placement(for: $0.id)?.messageDensity } ?? ""
        return stored == "compact" ? "compact" : "comfortable"
    }

    var showMessageTimes: Bool {
        activeConversation.flatMap { library.placement(for: $0.id)?.showTimes } == true
    }

    var messageTextSize: String {
        let stored = activeConversation.flatMap { library.placement(for: $0.id)?.textSize } ?? ""
        return ["small", "regular", "large"].contains(stored) ? stored : "regular"
    }

    var messageFont: Font {
        switch messageTextSize {
        case "small": messageDensity == "compact" ? .caption : .subheadline
        case "large": messageDensity == "compact" ? .body : .title3
        default: messageDensity == "compact" ? .subheadline : .body
        }
    }

    func setMessageDensity(_ density: String) async {
        guard let id = activeConversation?.id, let conversationStore else { return }
        library = (try? await conversationStore.setChatFlags(id: id, messageDensity: density)) ?? library
    }

    func setShowTimes(_ show: Bool) async {
        guard let id = activeConversation?.id, let conversationStore else { return }
        library = (try? await conversationStore.setChatFlags(id: id, showTimes: show)) ?? library
    }

    func setMessageTextSize(_ size: String) async {
        guard let id = activeConversation?.id, let conversationStore else { return }
        library = (try? await conversationStore.setChatFlags(id: id, textSize: size)) ?? library
    }

    func savePrompt(title: String, body: String, projectID: UUID?, id: UUID? = nil) async {
        guard let conversationStore else { return }
        library = (try? await conversationStore.savePrompt(title: title, body: body, projectID: projectID, id: id)) ?? library
    }

    func deletePrompt(id: UUID) async {
        guard let conversationStore else { return }
        library = (try? await conversationStore.deletePrompt(id: id)) ?? library
    }

    func fork(_ conversation: NodusConversation, through messageID: UUID? = nil) async {
        guard let conversationStore else { return }
        let kept: [NodusMessage]
        if let messageID, let index = conversation.messages.firstIndex(where: { $0.id == messageID }) {
            kept = Array(conversation.messages[...index])
        } else {
            kept = conversation.messages
        }
        let copy = NodusConversation(
            title: "Fork of \(conversation.title)",
            modelID: conversation.modelID,
            modelStage: conversation.modelStage,
            reasoningMode: conversation.reasoningMode,
            searchEnabled: conversation.searchEnabled,
            attachedKnowledgeCollectionIDs: conversation.attachedKnowledgeCollectionIDs,
            memoryEnabled: conversation.memoryEnabled,
            messages: kept
        )
        try? await conversationStore.upsert(copy)
        let source = library.placement(for: conversation.id)
        library = (try? await conversationStore.setChatFlags(
            id: copy.id,
            forkedFrom: conversation.id,
            copy: source
        )) ?? library
        conversations = await conversationStore.all()
        setActive(copy)
    }

    func setNote(_ conversation: NodusConversation, note: String) async {
        guard let conversationStore else { return }
        library = (try? await conversationStore.setChatNote(id: conversation.id, note: note)) ?? library
    }

    private func reloadLibrary() async {
        guard let conversationStore else { return }
        library = await conversationStore.librarySnapshot()
    }

    func select(_ conversation: NodusConversation) { setActive(conversation); Task { await applyGenesisPersona(genesisPersonaText) } }

    func renameActive(to title: String) async {
        guard let id = activeConversation?.id, let conversationStore else { return }
        try? await conversationStore.rename(id: id, title: title)
        await reloadActive(id: id)
    }

    func setPinned(_ conversation: NodusConversation, pinned: Bool) async {
        guard let conversationStore else { return }
        var copy = conversation
        copy.pinned = pinned
        copy.updatedAt = Date()
        try? await conversationStore.upsert(copy)
        conversations = await conversationStore.all()
        if activeConversation?.id == conversation.id { setActive(copy) }
    }

    func delete(_ conversation: NodusConversation) async {
        if conversation.id == activeConversation?.id {
            await deleteActive()
            return
        }
        guard let conversationStore else { return }
        try? await conversationStore.delete(id: conversation.id)
        conversations = await conversationStore.all()
    }

    func deleteActive() async {
        guard let id = activeConversation?.id, let conversationStore else { return }
        cancel()
        try? await conversationStore.delete(id: id)
        conversations = await conversationStore.all()
        if let next = conversations.first { setActive(next) }
        else if let created = try? await conversationStore.create() {
            setActive(created)
            conversations = await conversationStore.all()
        }
    }

    func searchConversations(_ query: String) async {
        guard let conversationStore else { return }
        conversations = await conversationStore.search(query)
    }

    func setReasoningMode(_ mode: NodusReasoningMode) async {
        await setThinkSteps(mode == .deep ? NodusThinkStep.deep.rawValue : NodusThinkStep.standard.rawValue)
    }

    func setThinkSteps(_ steps: Int) async {
        guard var conversation = activeConversation, let conversationStore else { return }
        let step = NodusThinkStep.resolve(stored: steps, mode: conversation.reasoningMode)
        conversation.reasoningMode = step.reasoningMode
        conversation.updatedAt = Date()
        try? await conversationStore.upsert(conversation)
        library = (try? await conversationStore.setChatFlags(id: conversation.id, thinkSteps: step.rawValue)) ?? library
        setActive(conversation)
    }

    func setSearchEnabled(_ enabled: Bool) async {
        guard var conversation = activeConversation, let conversationStore else { return }
        conversation.searchEnabled = enabled
        conversation.updatedAt = Date()
        try? await conversationStore.upsert(conversation)
        setActive(conversation)
    }

    func setMemoryEnabled(_ enabled: Bool) async {
        guard var conversation = activeConversation, let conversationStore else { return }
        conversation.memoryEnabled = enabled
        conversation.updatedAt = Date()
        try? await conversationStore.upsert(conversation)
        setActive(conversation)
    }

    func setKnowledgeCollections(_ ids: Set<UUID>) async {
        guard var conversation = activeConversation, let conversationStore else { return }
        conversation.attachedKnowledgeCollectionIDs = ids
        conversation.updatedAt = Date()
        try? await conversationStore.upsert(conversation)
        setActive(conversation)
    }

    func toggleReaction(_ symbol: String, on messageID: UUID) {
        var current = reactions[messageID] ?? []
        if let index = current.firstIndex(of: symbol) {
            current.remove(at: index)
        } else {
            current.append(symbol)
        }
        reactions[messageID] = current.isEmpty ? nil : current
        let stored = Dictionary(uniqueKeysWithValues: reactions.map { ($0.key.uuidString, $0.value) })
        UserDefaults.standard.set(stored, forKey: reactionKey)
    }

    func send(using app: AppEnvironment, imageData: [Data] = []) {
        guard canSend, let conversation = activeConversation else { return }
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        input = ""
        errorMessage = nil
        verificationStatus = nil
        evaluationStatus = nil
        progressText = NodusReasoningStage.classifying.displayName
        progressStage = .classifying
        isGenerating = true
        messages.append(NodusMessage(role: .user, text: question))
        if loadState == .unloaded { loadState = .loading }
        let engine = app.makeNodusConversationEngine()
        let projectBrief = library.instructions(for: conversation.id)
        generationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await engine.send(
                    question: question,
                    conversationID: conversation.id,
                    projectBrief: projectBrief,
                    progress: { stage in
                        await MainActor.run { [weak self] in
                            self?.progressText = stage.displayName
                            self?.progressStage = stage
                        }
                    }
                )
                setActive(result.conversation)
                // Automatic memory capture: propose what the user just told
                // Nodus as suggestions (never saved without approval). Runs
                // after the reply is stored so it never blocks generation,
                // and is skipped entirely when memory is off for this
                // conversation. Failures are swallowed: memory capture must
                // never break the chat.
                if conversation.memoryEnabled {
                    do { await Self.proposeMemories(from: question, conversationID: conversation.id, using: app) }
                    catch { /* memory capture never fails the chat */ }
                }
                if !imageData.isEmpty,
                   let userID = result.conversation.messages.last(where: { $0.role == .user && $0.text == question })?.id {
                    store(imageData, for: userID)
                }
                conversations = await app.nodusConversationStore.all()
            } catch let error as NodusSearchError {
                errorMessage = error.localizedDescription
                await reloadActive(id: conversation.id)
            } catch let error as IntelligenceError {
                if error != .requestCancelled { errorMessage = error.code }
                await reloadActive(id: conversation.id)
            } catch is CancellationError {
                await reloadActive(id: conversation.id)
            } catch {
                errorMessage = "Nodus generation failed"
                await reloadActive(id: conversation.id)
            }
            isGenerating = false
            progressText = nil
            progressStage = nil
            generationTask = nil
            await refresh(using: app.intelligence)
        }
    }

    /// Compatibility seam for accepted NODUS-01D unit tests. Production workspace chat uses the
    /// persisted conversation engine above.
    func send(using intelligence: ModulaIntelligence) {
        guard availability == .available,
              !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !isGenerating else { return }
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let boundedHistory = messages.suffix(8)
        let context = boundedHistory.map { "\($0.role == .user ? "User" : "Nodus"): \($0.text)" }.joined(separator: "\n")
        let conversationInput = context.isEmpty ? question : "RECENT CONVERSATION:\n\(context)\n\nCURRENT USER MESSAGE:\n\(question)"
        input = ""
        messages.append(NodusMessage(role: .user, text: question))
        isGenerating = true
        generationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let response = try await intelligence.executeDiagnostic(
                    IntelligenceRequest(
                        capability: .generate,
                        input: .object([
                            "text": .string(conversationInput),
                            "taskMode": .string(NodusTaskMode.generalAnswer.rawValue),
                        ]),
                        privacy: .localOnly,
                        source: .developerDiagnostics
                    ),
                    usingProviderID: NodusIntelligenceProvider.providerID
                )
                guard let answer = NodusAnswer.parse(response.output) else {
                    throw IntelligenceError.providerFailure(providerID: NodusIntelligenceProvider.providerID, detail: "INVALID_NODUS_ENVELOPE")
                }
                messages.append(NodusMessage(role: .nodus, text: answer.answer, answer: answer, requestID: response.requestID))
            } catch let error as IntelligenceError {
                if error != .requestCancelled { errorMessage = error.code }
            } catch is CancellationError {
            } catch {
                errorMessage = "Nodus generation failed"
            }
            isGenerating = false
            generationTask = nil
            await refresh(using: intelligence)
        }
    }

    func cancel() {
        generationTask?.cancel()
        generationTask = nil
        missionPollTask?.cancel()
        missionPollTask = nil
        isGenerating = false
        progressText = nil
        progressStage = nil
    }

    func dismissMission() {
        missionPollTask?.cancel()
        missionPollTask = nil
        activeMission = nil
        missionError = nil
    }

    /// Runs one governed tool mission for an objective. The request is a
    /// real user turn, so it is stored in the conversation first — the
    /// mission card and its result then have somewhere to live. Planning,
    /// approval and execution all happen on the server; this side only
    /// polls the mission detail and renders what the server returns.
    func runTool(objective: String) {
        guard let missionClient else { missionError = "Greenfield is not configured."; return }
        guard !missionBusy else { return }
        missionBusy = true
        missionError = nil
        activeMission = nil
        missionPollTask?.cancel()
        missionPollTask = Task { [weak self] in
            guard let self else { return }
            do {
                if let id = activeConversation?.id, let store = conversationStore,
                   let updated = try? await store.append(NodusMessage(role: .user, text: objective), to: id) {
                    setActive(updated)
                }
                let missionID = try await missionClient.createMission(objective: objective)
                var detail = try await missionClient.startMission(id: missionID)
                activeMission = detail
                // Poll while the mission plans or runs. Stop early when it
                // ends, when it waits on the user (approval), or after
                // ~10 seconds — the card stays live for approvals either way.
                for _ in 0..<10 {
                    if detail.isTerminal || !detail.pendingApprovals.isEmpty { break }
                    try await Task.sleep(for: .seconds(1))
                    detail = try await missionClient.missionDetail(id: missionID)
                    activeMission = detail
                }
                if let execution = detail.completedExecution {
                    await appendMissionResult(execution.resultSummary, title: objective)
                } else if let failed = detail.failedExecution {
                    missionError = failed.errorCode.map { "The tool failed (\($0))." } ?? "The tool failed."
                } else if detail.isTerminal, detail.executions.isEmpty, detail.proposals.isEmpty {
                    missionError = "No tool is available for this right now — no installed module declares an AI-callable action."
                }
            } catch is CancellationError {
                // Dismissed or superseded; leave the card as it stands.
            } catch {
                missionError = (error as? LocalizedError)?.errorDescription ?? "The tool request failed."
            }
            missionBusy = false
            missionPollTask = nil
        }
    }

    /// Approves a pending step, then executes it — the server re-checks the
    /// approval, the permission and the registered action before it runs.
    func approveMission(_ approval: NodusMissionApproval) async {
        guard let missionClient, let mission = activeMission else { return }
        missionBusy = true
        defer { missionBusy = false }
        do {
            var detail = try await missionClient.approve(missionId: mission.id, approvalId: approval.id)
            activeMission = detail
            if let proposal = detail.proposals.first(where: { $0.id == approval.proposalId }) {
                detail = try await missionClient.execute(missionId: mission.id, proposalId: proposal.id)
                activeMission = detail
            }
            if let execution = detail.completedExecution {
                await appendMissionResult(execution.resultSummary, title: mission.objective)
            } else if let failed = detail.failedExecution {
                missionError = failed.errorCode.map { "The tool failed (\($0))." } ?? "The tool failed."
            }
        } catch {
            missionError = (error as? LocalizedError)?.errorDescription ?? "Approval failed."
        }
    }

    func rejectMission(_ approval: NodusMissionApproval) async {
        guard let missionClient, let mission = activeMission else { return }
        missionBusy = true
        defer { missionBusy = false }
        do {
            activeMission = try await missionClient.reject(missionId: mission.id, approvalId: approval.id)
        } catch {
            missionError = (error as? LocalizedError)?.errorDescription ?? "Rejection failed."
        }
    }

    private func appendMissionResult(_ summary: String, title: String) async {
        guard let id = activeConversation?.id, let store = conversationStore else { return }
        let message = NodusMessage(role: .nodus, text: "Tool result — \(title)\n\(summary)")
        if let updated = try? await store.append(message, to: id) { setActive(updated) }
    }

    func clear() {
        cancel()
        messages.removeAll()
        errorMessage = nil
        verificationStatus = nil
        evaluationStatus = nil
        if let id = activeConversation?.id, let conversationStore {
            Task { [weak self] in
                try? await conversationStore.clear(id: id)
                await self?.reloadActive(id: id)
            }
        }
    }

    func queueVerification(for message: NodusMessage, store: NodusVerificationStore) async {
        guard let answer = message.answer else { return }
        let question = prompt(before: message.id)
        do {
            _ = try await store.createMission(
                question: question, answer: answer,
                reason: answer.freshness == .currentDataRequired ? .freshnessRequired : .lowConfidence,
                connectivityAvailable: false
            )
            verificationStatus = "Verification queued locally"
        } catch {
            verificationStatus = "Could not queue verification"
        }
    }

    func rate(
        _ rating: NodusDeveloperRating,
        message: NodusMessage,
        store: NodusDeveloperEvaluationStore,
        correction: String? = nil,
        learningStore: NodusVerificationStore? = nil
    ) async {
        guard let answer = message.answer else { return }
        let prompt = prompt(before: message.id)
        let identity = modelIdentity ?? NodusModelIdentity(
            id: "nodus-unknown", displayName: answer.modelVersion,
            stage: .experimentalCandidate, shippingAllowed: false,
            baseModel: "Qwen/Qwen3-1.7B", baseRevision: "unknown",
            quantization: "unknown", runtimeFormat: "mlx"
        )
        do {
            try await store.upsert(NodusDeveloperEvaluation(
                id: message.id, modelID: identity.id, modelStage: identity.stage,
                prompt: prompt, response: message.text, rating: rating,
                confidence: answer.confidence.band, freshness: answer.freshness,
                note: correction, createdAt: Date()
            ))
            if rating.needsCorrection,
               let correction,
               !correction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let learningStore {
                _ = try await learningStore.createCorrectionCandidate(
                    prompt: prompt, answer: answer, rating: rating, correction: correction,
                    reasoningMode: message.details?.reasoningMode ?? .standard,
                    searchEnabled: message.details?.searchEnabled ?? false,
                    knowledgeSources: message.citations.filter { $0.kind == .knowledge }.map(\.sourceName),
                    memoryItemIDs: message.details?.memoryItemIDs ?? [],
                    searchSources: message.citations.compactMap { $0.kind == .web ? $0.url : nil }
                )
                evaluationStatus = "Saved locally · Learning Candidate created"
            } else {
                evaluationStatus = "Saved locally"
            }
            ratings[message.id] = rating
        } catch {
            evaluationStatus = "Could not save evaluation"
        }
    }

    func remember(
        _ message: NodusMessage,
        scope: NodusMemoryScope,
        using store: NodusMemoryStore
    ) async {
        do {
            _ = try await store.add(
                text: message.text, kind: .generalFact, scope: scope,
                conversationID: scope == .conversation ? activeConversation?.id : nil,
                source: .message,
                originConversationID: activeConversation?.id,
                learnedVia: "message"
            )
            evaluationStatus = "Remembered after confirmation"
        } catch {
            evaluationStatus = error.localizedDescription
        }
    }

    /// Learns memory candidates from the user's just-sent turn through
    /// the person's learning mode (find 23): manual only learns nothing,
    /// suggested queues for approval, automatic saves. The store drops
    /// anything sensitive and anything already known in every mode.
    /// This is the Personal Moliboo's chat, so it writes only the
    /// Personal partition — never a specialist casebook.
    private static func proposeMemories(from question: String, conversationID: UUID, using app: AppEnvironment) async {
        let candidates = NodusMemoryExtractor.candidates(question: question)
        guard !candidates.isEmpty else { return }
        let store = app.nodusMemoryStore
        for candidate in candidates.prefix(2) {
            _ = try? await store.learn(
                text: candidate.text, kind: candidate.kind, scope: candidate.scope,
                conversationID: candidate.scope == .conversation ? conversationID : nil,
                originConversationID: conversationID, partition: .personal)
        }
    }

    private func prompt(before messageID: UUID) -> String {
        let responseIndex = messages.firstIndex(where: { $0.id == messageID }) ?? messages.endIndex
        return messages[..<responseIndex].last(where: { $0.role == .user })?.text ?? ""
    }

    private func setActive(_ conversation: NodusConversation) {
        activeConversation = conversation
        messages = conversation.messages
        hydrateImages()
    }

    private func loadReactions() {
        let stored = UserDefaults.standard.dictionary(forKey: reactionKey) as? [String: [String]] ?? [:]
        reactions = Dictionary(uniqueKeysWithValues: stored.compactMap { key, value in
            UUID(uuidString: key).map { ($0, value) }
        })
    }

    private func hydrateImages() {
        for message in messages {
            let filename = "attachment-\(message.id.uuidString).jpg"
            guard attachmentImages[message.id] == nil,
                  let data = try? attachmentFiles.loadData(filename: filename),
                  let image = UIImage(data: data) else { continue }
            attachmentImages[message.id] = image
        }
    }

    private func store(_ payloads: [Data], for messageID: UUID) {
        guard let first = payloads.first else { return }
        let filename = "attachment-\(messageID.uuidString).jpg"
        try? attachmentFiles.saveData(first, filename: filename)
        if let image = UIImage(data: first) {
            attachmentImages[messageID] = image
        }
    }

    private func reloadActive(id: UUID) async {
        guard let conversationStore else { return }
        conversations = await conversationStore.all()
        if let conversation = await conversationStore.conversation(id: id) { setActive(conversation) }
    }
}
// MARK: - Equipped Moliboo → Nodus identity
//
// The Moliboo the user equipped (composer mascot selection) is the voice
// Nodus speaks with: its name, number, title and traits feed the
// per-conversation persona via `setPersona` (400-char cap, no global
// persona). Mirrors the Genesis companion seam (`MolibooGenesisPersona`):
// identity only, no memory. Applied only when the conversation has no
// persona yet — never overwriting one the user set. When the mascot is off,
// there is no identity and Nodus stays generic.
struct NodusMolibooIdentity: Equatable, Sendable {
    let kind: ModulaMascotKind

    var name: String { kind.name }
    var number: Int { kind.number }
    var catalogueNumber: String { kind.catalogueNumber }
    var title: String { kind.title }
    var traits: [String] { kind.traits }
    var familyName: String { kind.family.name }

    /// "Nebbi · #072 · The Nebula Dreamer".
    var identityLine: String { "\(name) · #\(catalogueNumber) · \(title)" }

    /// Persona instruction for a Nodus conversation. Short by construction —
    /// the per-conversation cap in `NodusConversationStore.setChatFlags` is
    /// 400 chars, and this text is capped again at 400 below.
    var personaText: String {
        let traitList = traits.joined(separator: ", ").lowercased()
        var text = "You are \(name), Moliboo #\(catalogueNumber), \(title)"
        if !traitList.isEmpty { text += " — \(traitList)" }
        text += ". You are the user's personal Moliboo companion. Speak warmly and directly, as \(name) — a friend who knows them, not a human, and not an agent that acts on their behalf."
        return String(text.prefix(400))
    }

    static func equipped() -> NodusMolibooIdentity? {
        // A0: composer.mascot.kind is a catalogue preview. It must never
        // become the Personal persona or receive Personal memory, and
        // an absent kind is never a default Pip. The Genesis persona is
        // applied explicitly via applyGenesisPersona(_:).
        nil
    }
}

// MARK: - Nodus tools: governed missions
//
// Nodus's first tools run through the server's governed-intelligence
// missions (POST /v1/intelligence/missions …), never through a local tool
// registry: the native side sends objective text, renders the mission's
// plan, approvals and result from server responses only, and never declares,
// constructs or executes a tool itself. Only the two record families can
// execute (`record.query`, `record.create`), and only when an installed
// module declares the action AI-callable — Vault Notes declares none, so in
// production today every mission ends with the server reporting that no tool
// is available. That empty state is shown honestly, not papered over.
//
// Response shapes follow the server's `toMission` / `toPlanStep` /
// `toProposal` / `toApproval` / `toExecution` mappers
// (`services/greenfield-api/src/intelligence/repository.ts`).

struct NodusMissionStep: Equatable, Sendable, Identifiable {
    let id: String
    let description: String
    let capability: String
    let state: String

    init?(json value: JSONValue) {
        guard let id = value["id"]?.string, let state = value["state"]?.string else { return nil }
        self.id = id
        self.description = value["description"]?.string ?? ""
        self.capability = value["capability"]?.string ?? ""
        self.state = state
    }
}

struct NodusMissionProposal: Equatable, Sendable, Identifiable {
    let id: String
    let family: String
    let capability: String
    let actionId: String?

    init?(json value: JSONValue) {
        guard let id = value["id"]?.string else { return nil }
        self.id = id
        self.family = value["family"]?.string ?? ""
        self.capability = value["capability"]?.string ?? ""
        self.actionId = value["actionId"]?.string
    }
}

struct NodusMissionApproval: Equatable, Sendable, Identifiable {
    let id: String
    let proposalId: String
    let reason: String
    let status: String
    let expiresAt: String?

    var isPending: Bool { status == "pending" }

    init?(json value: JSONValue) {
        guard let id = value["id"]?.string,
              let proposalId = value["proposalId"]?.string,
              let status = value["status"]?.string else { return nil }
        self.id = id
        self.proposalId = proposalId
        self.reason = value["reason"]?.string ?? ""
        self.status = status
        self.expiresAt = value["expiresAt"]?.string
    }
}

struct NodusMissionExecution: Equatable, Sendable, Identifiable {
    let id: String
    let proposalId: String
    let status: String
    let result: JSONValue?
    let errorCode: String?

    init?(json value: JSONValue) {
        guard let id = value["id"]?.string,
              let proposalId = value["proposalId"]?.string,
              let status = value["status"]?.string else { return nil }
        self.id = id
        self.proposalId = proposalId
        self.status = status
        self.result = value["result"]
        self.errorCode = value["errorCode"]?.string
    }

    /// Short human summary of a completed execution's result. Record lists
    /// render as a count plus the first few titles; anything else renders
    /// as compact JSON, capped so a large result cannot flood the chat.
    var resultSummary: String {
        guard let result else { return "Completed with no result." }
        if let items = result["items"]?.array {
            if items.isEmpty { return "No records found." }
            let titles = items.prefix(5).compactMap { item -> String? in
                item["title"]?.string ?? item["name"]?.string ?? item["data"]?["title"]?.string
            }
            var text = "\(items.count) record\(items.count == 1 ? "" : "s") found."
            if !titles.isEmpty { text += "\n" + titles.map { "• \($0)" }.joined(separator: "\n") }
            if items.count > 5 { text += "\n…and \(items.count - 5) more." }
            return text
        }
        let rendered = Self.compactJSON(result)
        return rendered.isEmpty ? "Completed." : rendered
    }

    private static func compactJSON(_ value: JSONValue) -> String {
        guard let data = try? JSONEncoder().encode(value),
              var text = String(data: data, encoding: .utf8) else { return "" }
        if text.count > 600 { text = String(text.prefix(600)) + "…" }
        return text
    }
}

struct NodusMissionDetail: Equatable, Sendable {
    let id: String
    let objective: String
    let status: String
    let steps: [NodusMissionStep]
    let proposals: [NodusMissionProposal]
    let approvals: [NodusMissionApproval]
    let executions: [NodusMissionExecution]

    var statusDisplay: String { status.replacingOccurrences(of: "_", with: " ").capitalized }
    var isTerminal: Bool { ["completed", "blocked", "cancelled", "failed"].contains(status) }
    var pendingApprovals: [NodusMissionApproval] { approvals.filter(\.isPending) }
    var completedExecution: NodusMissionExecution? { executions.first { $0.status == "completed" } }
    var failedExecution: NodusMissionExecution? { executions.first { $0.status == "failed" } }

    init(json value: JSONValue) throws {
        let mission = value["mission"] ?? value
        guard let id = mission["id"]?.string,
              let objective = mission["objective"]?.string,
              let status = mission["status"]?.string else { throw APIError.invalidResponse }
        self.id = id
        self.objective = objective
        self.status = status
        self.steps = (value["steps"]?.array ?? []).compactMap(NodusMissionStep.init(json:))
        self.proposals = (value["proposals"]?.array ?? []).compactMap(NodusMissionProposal.init(json:))
        self.approvals = (value["approvals"]?.array ?? []).compactMap(NodusMissionApproval.init(json:))
        self.executions = (value["executions"]?.array ?? []).compactMap(NodusMissionExecution.init(json:))
    }
}

/// Thin client over the governed-intelligence mission endpoints, in the same
/// style as `MolibooGenesisAPI`: every call goes through
/// `GreenfieldClient.authenticatedJSON`, so the envelope, the 401 → shared
/// refresh → single retry contract, and the step-up rule are all inherited
/// — this file adds no auth logic of its own.
struct NodusMissionClient: Sendable {
    let client: GreenfieldClient

    func createMission(objective: String) async throws -> String {
        let value = try await client.authenticatedJSON(
            "POST",
            path: "/v1/intelligence/missions",
            body: .object(["objective": .string(objective)])
        )
        if let id = value["id"]?.string { return id }
        if let id = value["mission"]?["id"]?.string { return id }
        throw APIError.invalidResponse
    }

    func startMission(id: String) async throws -> NodusMissionDetail {
        let value = try await client.authenticatedJSON("POST", path: "/v1/intelligence/missions/\(id)/start")
        return try NodusMissionDetail(json: value)
    }

    func missionDetail(id: String) async throws -> NodusMissionDetail {
        let value = try await client.authenticatedJSON("GET", path: "/v1/intelligence/missions/\(id)")
        return try NodusMissionDetail(json: value)
    }

    func approve(missionId: String, approvalId: String) async throws -> NodusMissionDetail {
        let value = try await client.authenticatedJSON(
            "POST",
            path: "/v1/intelligence/missions/\(missionId)/approvals/\(approvalId)/approve"
        )
        if let detail = try? NodusMissionDetail(json: value) { return detail }
        return try await missionDetail(id: missionId)
    }

    func reject(missionId: String, approvalId: String) async throws -> NodusMissionDetail {
        _ = try await client.authenticatedJSON(
            "POST",
            path: "/v1/intelligence/missions/\(missionId)/approvals/\(approvalId)/reject"
        )
        return try await missionDetail(id: missionId)
    }

    func execute(missionId: String, proposalId: String) async throws -> NodusMissionDetail {
        _ = try await client.authenticatedJSON(
            "POST",
            path: "/v1/intelligence/missions/\(missionId)/proposals/\(proposalId)/execute"
        )
        return try await missionDetail(id: missionId)
    }
}

/// Tool suggestions offered in Nodus chat. Read-only lookups only — the
/// only objectives the governed planner can turn into a real tool call
/// today. Writes are never offered as a suggestion: the planner has no
/// generic write path, and the one write fixture would create test data in
/// a real account.
struct NodusToolSuggestion: Identifiable, Sendable {
    let id: String
    let title: String
    let summary: String
    let symbol: String
    let objective: String

    static let all: [NodusToolSuggestion] = [
        NodusToolSuggestion(
            id: "recent-vault-notes",
            title: "My recent Vault Notes",
            summary: "Find my five most recently updated Vault Notes.",
            symbol: "note.text",
            objective: "Find my five most recently updated Vault Notes."
        ),
        NodusToolSuggestion(
            id: "recent-records",
            title: "Look up records",
            summary: "Find my most recently updated records.",
            symbol: "magnifyingglass",
            objective: "Find my most recently updated records."
        ),
    ]
}

// End of Release-shipped Nodus Chat surface.
