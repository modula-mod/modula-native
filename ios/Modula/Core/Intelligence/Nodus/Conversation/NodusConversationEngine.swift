import Foundation

struct NodusConversationEngineResult: Sendable, Equatable {
    let conversation: NodusConversation
    let message: NodusMessage
}

actor NodusConversationEngine {
    private let conversations: NodusConversationStore
    private let knowledge: NodusKnowledgeStore
    private let memory: NodusMemoryStore
    private let intelligence: ModulaIntelligence
    private let searchProvider: (any NodusSearchProvider)?
    /// For the personal-memory door refresh before retrieval. Nil
    /// (tests, fixtures) means no refresh: the cache alone governs,
    /// and a stale or absent confirmation is closed.
    private let doorsClient: GreenfieldClient?
    private let freshness = NodusFreshnessClassifier()
    private let deepCoordinator = NodusDeepReasoningCoordinator()

    init(
        conversations: NodusConversationStore,
        knowledge: NodusKnowledgeStore,
        memory: NodusMemoryStore,
        intelligence: ModulaIntelligence,
        searchProvider: (any NodusSearchProvider)?,
        doorsClient: GreenfieldClient? = nil
    ) {
        self.conversations = conversations
        self.knowledge = knowledge
        self.memory = memory
        self.intelligence = intelligence
        self.searchProvider = searchProvider
        self.doorsClient = doorsClient
    }

    func send(
        question: String,
        conversationID: UUID,
        projectBrief: String? = nil,
        progress: @escaping @Sendable (NodusReasoningStage) async -> Void = { _ in }
    ) async throws -> NodusConversationEngineResult {
        let clean = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, var conversation = await conversations.conversation(id: conversationID) else {
            throw IntelligenceError.invalidRequest(detail: "Nodus conversation or message is missing")
        }
        try Task.checkCancellation()
        await progress(.classifying)
        let requestFreshness = freshness.classify(clean)
        let taskMode: NodusTaskMode = Self.isModulaRelated(clean) ? .modulaAnswer : .generalAnswer
        let userMessage = NodusMessage(role: .user, text: clean)
        _ = try await conversations.append(userMessage, to: conversationID)

        if requestFreshness == .currentDataRequired, !conversation.searchEnabled {
            let answer = NodusAnswer(
                answer: "Current information is required. Turn on Search to check.",
                confidence: NodusConfidence(answer: 1, evidence: 0, freshness: 0, band: .needsVerification),
                freshness: .currentDataRequired, evidenceState: .noReliableEvidence,
                verificationRecommended: true, abstained: true,
                reasons: ["Current evidence is required"], modelVersion: "Nodus routing policy",
                latencySeconds: 0, tokensPerSecond: nil, taskMode: taskMode
            )
            let details = NodusResponseDetails(
                reasoningMode: conversation.reasoningMode, searchEnabled: false, searchedWeb: false,
                knowledgeChunkCount: 0, memoryItemIDs: [], searchResultCount: 0,
                generationDuration: 0, retrievalDuration: 0, searchDuration: nil, inferencePasses: 0
            )
            let message = NodusMessage(role: .nodus, text: answer.answer, answer: answer, details: details)
            guard let updated = try await conversations.append(message, to: conversationID) else {
                throw IntelligenceError.providerFailure(providerID: NodusIntelligenceProvider.providerID, detail: "CONVERSATION_PERSIST_FAILED")
            }
            return NodusConversationEngineResult(conversation: updated, message: message)
        }

        // Content-free openers ("Hi", "Good morning", "Thanks") carry no
        // question, so they never reach the model: the full-history prompt
        // would let a small local model echo the previous reply instead of
        // greeting the user. Answered locally, the same way the search-off
        // abstain path above answers without inference.
        if let greeting = Self.greetingReply(for: clean) {
            let answer = Self.routingAnswer(
                greeting, taskMode: taskMode, freshness: requestFreshness,
                reason: "Greeting — answered locally without inference"
            )
            let details = NodusResponseDetails(
                reasoningMode: conversation.reasoningMode, searchEnabled: conversation.searchEnabled, searchedWeb: false,
                knowledgeChunkCount: 0, memoryItemIDs: [], searchResultCount: 0,
                generationDuration: 0, retrievalDuration: 0, searchDuration: nil, inferencePasses: 0
            )
            let message = NodusMessage(role: .nodus, text: answer.answer, answer: answer, details: details)
            guard let updated = try await conversations.append(message, to: conversationID) else {
                throw IntelligenceError.providerFailure(providerID: NodusIntelligenceProvider.providerID, detail: "CONVERSATION_PERSIST_FAILED")
            }
            return NodusConversationEngineResult(conversation: updated, message: message)
        }

        let retrievalStart = ContinuousClock.now
        // A gathering stage is emitted only when its retrieval actually
        // runs (DESIGN §4.2): with memory off for this chat, no memory is
        // read, so no "Reading your memory…" line may show; likewise the
        // knowledge stage fires only when a collection will be searched.
        // (The web stage already follows this pattern below, inside the
        // searchEnabled branch after the provider guard.)
        let memories: [NodusMemoryMatch]
        if conversation.memoryEnabled {
            await progress(.checkingMemory)
            // Doors: re-ask a stale or absent personal-memory
            // confirmation before reading memory; any failure leaves
            // the door closed inside the store's cache gate.
            if let doorsClient {
                await MolibooDoorsAPI(client: doorsClient).refreshPersonalMemoryIfStale()
            }
            memories = await memory.retrieve(query: clean, conversationID: conversation.id, topK: 5)
        } else {
            memories = []
        }
        try Task.checkCancellation()

        var eligibleCollections = conversation.attachedKnowledgeCollectionIDs
        if Self.isModulaRelated(clean) { eligibleCollections.insert(NodusKnowledgeStore.modulaCoreCollectionID) }
        let knowledgeMatches: [NodusKnowledgeMatch]
        if eligibleCollections.isEmpty {
            knowledgeMatches = []
        } else {
            await progress(.searchingKnowledge)
            knowledgeMatches = await knowledge.search(clean, collectionIDs: eligibleCollections, topK: 6)
        }
        let retrievalDuration = Self.seconds(since: retrievalStart)
        try Task.checkCancellation()

        var web: NodusSearchResponse?
        var searchDuration: Double?
        if conversation.searchEnabled {
            guard let searchProvider else { throw NodusSearchError.notConfigured }
            await progress(.searchingWeb)
            let started = ContinuousClock.now
            web = try await searchProvider.search(query: clean, limit: 6)
            searchDuration = Self.seconds(since: started)
            try Task.checkCancellation()
        }

        let storedSteps = await conversations.librarySnapshot().placement(for: conversation.id)?.thinkSteps ?? 0
        let thinkStep = NodusThinkStep.resolve(stored: storedSteps, mode: conversation.reasoningMode)
        let budget = NodusContextBudget.forThinkSteps(thinkStep.rawValue)
        let reasoningMode = thinkStep.reasoningMode
        let prompt = NodusContextBuilder.build(
            question: clean, conversation: conversation, memory: memories,
            knowledge: knowledgeMatches, search: web, budget: budget,
            projectBrief: projectBrief
        )
        // What the prompt includes after the memory budget, not what was
        // retrieved. The echo-guard retry below rebuilds with the same
        // memories and budget, so this set covers both dispatches.
        let includedMemoryIDs = NodusContextBuilder.includedMemoryItemIDs(memory: memories, budget: budget)
        let generationStart = ContinuousClock.now
        // Hoisted so the echo guard below can retry with the same call.
        let generateAnswer: @Sendable (String, Int) async throws -> (NodusAnswer, UUID) = { [intelligence] generationPrompt, maxTokens in
            let request = IntelligenceRequest(
                capability: .generate,
                input: .object([
                    "text": .string(generationPrompt),
                    "taskMode": .string(taskMode.rawValue),
                    "maxOutputTokens": .integer(maxTokens),
                    "reasoningMode": .string(reasoningMode.rawValue),
                    "freshness": .string(requestFreshness.rawValue),
                ]),
                privacy: .localOnly,
                source: .developerDiagnostics
            )
            let response = try await intelligence.executeDiagnostic(
                request, usingProviderID: NodusIntelligenceProvider.providerID
            )
            guard let answer = NodusAnswer.parse(response.output) else {
                throw IntelligenceError.providerFailure(
                    providerID: NodusIntelligenceProvider.providerID,
                    detail: "INVALID_NODUS_ENVELOPE"
                )
            }
            return (answer, response.requestID)
        }
        let generated = try await deepCoordinator.run(
            prompt: prompt, taskMode: taskMode, budget: budget,
            generate: generateAnswer,
            progress: progress
        )

        // Echo guard: a history-dominated turn can make the model repeat the
        // previous reply word for word (seen when "Hi" followed a rewrite
        // request — the prompt's history was the only substantive content and
        // the near-greedy deep passes preserved the echo). Never ship a
        // duplicate of the previous Nodus reply for a different question.
        // A repeated question is not an echo: asking the same thing twice
        // correctly gets the same answer.
        var finalAnswer = generated.answer
        var finalRequestID = generated.requestID
        var finalPasses = generated.passes
        if let previousReply = conversation.messages.last(where: { $0.role == .nodus }),
           Self.isEcho(finalAnswer.answer, of: previousReply.text),
           !Self.isSameQuestion(clean, as: conversation.messages.last(where: { $0.role == .user })?.text) {
            do {
                try Task.checkCancellation()
                var historyFree = conversation
                historyFree.messages = []
                let retryPrompt = NodusContextBuilder.build(
                    question: clean, conversation: historyFree, memory: memories,
                    knowledge: knowledgeMatches, search: web, budget: budget,
                    projectBrief: projectBrief
                )
                let retried = try await generateAnswer(retryPrompt, budget.maximumOutputTokens)
                finalPasses += 1
                if !Self.isEcho(retried.0.answer, of: previousReply.text) {
                    finalAnswer = retried.0
                    finalRequestID = retried.1
                } else {
                    finalAnswer = Self.clarificationAnswer(taskMode: taskMode, freshness: requestFreshness)
                }
            } catch is CancellationError {
                throw IntelligenceError.requestCancelled
            } catch {
                // A failed retry must not fail the turn: ask for more detail
                // instead of shipping the duplicate.
                finalAnswer = Self.clarificationAnswer(taskMode: taskMode, freshness: requestFreshness)
            }
        }

        let generationDuration = Self.seconds(since: generationStart)
        let citations = Self.citations(knowledge: knowledgeMatches, search: web)
        let details = NodusResponseDetails(
            reasoningMode: conversation.reasoningMode,
            searchEnabled: conversation.searchEnabled,
            searchedWeb: web != nil,
            knowledgeChunkCount: knowledgeMatches.count,
            memoryItemIDs: includedMemoryIDs,
            searchResultCount: web?.results.count ?? 0,
            generationDuration: generationDuration,
            retrievalDuration: retrievalDuration,
            searchDuration: searchDuration,
            inferencePasses: finalPasses
        )
        let message = NodusMessage(
            role: .nodus, text: finalAnswer.answer, answer: finalAnswer,
            requestID: finalRequestID, citations: citations, details: details
        )
        guard let updated = try await conversations.append(message, to: conversationID) else {
            throw IntelligenceError.providerFailure(providerID: NodusIntelligenceProvider.providerID, detail: "CONVERSATION_PERSIST_FAILED")
        }
        conversation = updated
        // Only now — a reply was generated and stored — is the recall
        // real. Cancelled, failed and no-model turns log nothing.
        await memory.recordRecall(
            itemIDs: includedMemoryIDs, conversationID: conversationID,
            partition: .personal, surface: .nodusChat)
        return NodusConversationEngineResult(conversation: conversation, message: message)
    }

    private static func isModulaRelated(_ value: String) -> Bool {
        let text = value.lowercased()
        return ["modula", "nodus", "gaia", "aki", "governor", "vault notes", "module runtime"]
            .contains(where: text.contains)
    }

    private static func citations(
        knowledge: [NodusKnowledgeMatch],
        search: NodusSearchResponse?
    ) -> [NodusCitation] {
        let knowledgeCitations = knowledge.map {
            NodusCitation(
                kind: .knowledge, title: $0.item.title, sourceName: $0.item.sourceName,
                collectionName: $0.collection.name, location: $0.chunk.location,
                url: $0.item.sourceURL, excerpt: $0.chunk.text
            )
        }
        let searchCitations = search?.results.map {
            NodusCitation(
                kind: .web, title: $0.title, sourceName: $0.domain,
                url: $0.url, retrievedAt: $0.retrievedAt, excerpt: $0.snippet
            )
        } ?? []
        return knowledgeCitations + searchCitations
    }

    private static func seconds(since start: ContinuousClock.Instant) -> Double {
        let components = (ContinuousClock.now - start).components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }

    /// A deterministic local reply for a routing decision (greeting,
    /// repeated-reply clarification). Mirrors the search-off abstain path:
    /// no model call, no evidence consulted, labelled as routing policy.
    private static func routingAnswer(
        _ text: String,
        taskMode: NodusTaskMode,
        freshness: NodusFreshness,
        reason: String
    ) -> NodusAnswer {
        NodusAnswer(
            answer: text,
            confidence: NodusConfidence(answer: 1, evidence: 0, freshness: 0, band: .high),
            freshness: freshness, evidenceState: .noReliableEvidence,
            verificationRecommended: false, abstained: false,
            reasons: [reason], modelVersion: "Nodus routing policy",
            latencySeconds: 0, tokensPerSecond: nil, taskMode: taskMode
        )
    }

    /// The reply used when the model would otherwise repeat its previous
    /// answer: a brief local clarification instead of a duplicate.
    private static func clarificationAnswer(taskMode: NodusTaskMode, freshness: NodusFreshness) -> NodusAnswer {
        routingAnswer(
            "Could you say a bit more about what you'd like? I don't want to repeat my last answer.",
            taskMode: taskMode, freshness: freshness,
            reason: "Repeated reply suppressed — asked for more detail"
        )
    }

    /// Returns a greeting reply for a content-free opener, or nil when the
    /// message carries real content and must go to the model. Deliberately
    /// narrow: the whole message must be the greeting (optionally addressed
    /// to Nodus, optionally punctuated). "Hi, rewrite this…" is not a
    /// greeting — it has content after the opener.
    private static func greetingReply(for clean: String) -> String? {
        var text = clean.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        text = Self.strippingTrailingPunctuation(text)
        if text.hasSuffix("nodus") {
            text = Self.strippingTrailingPunctuation(
                String(text.dropLast("nodus".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        switch text {
        case "hi", "hello", "hey", "hey there", "hi there", "hello there", "yo", "hiya":
            return "Hi — how can I help?"
        case "good morning":
            return "Good morning — how can I help?"
        case "good afternoon":
            return "Good afternoon — how can I help?"
        case "good evening":
            return "Good evening — how can I help?"
        case "thanks", "thank you", "thanks a lot", "thank you so much":
            return "You're welcome — anything else I can help with?"
        case "bye", "goodbye", "good night", "goodnight", "see you later":
            return "Goodbye — I'll be here when you need me."
        default:
            return nil
        }
    }

    private static func strippingTrailingPunctuation(_ value: String) -> String {
        var text = value
        while let last = text.last, ".!?,;:".contains(last) { text.removeLast() }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when the generated text is (near-)identical to the previous
    /// reply. Normalised so casing, punctuation and whitespace cannot hide
    /// a repeat; a long shared span also counts, so the model adding or
    /// dropping a word or two does not slip past the guard.
    private static func isEcho(_ answer: String, of previous: String) -> Bool {
        let a = Self.normalizedForComparison(answer)
        let b = Self.normalizedForComparison(previous)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        let shorter = a.count <= b.count ? a : b
        let longer = a.count <= b.count ? b : a
        return shorter.count >= 40 && longer.contains(shorter)
    }

    private static func isSameQuestion(_ current: String, as previous: String?) -> Bool {
        guard let previous else { return false }
        return normalizedForComparison(current) == normalizedForComparison(previous)
    }

    private static func normalizedForComparison(_ value: String) -> String {
        value.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .joined(separator: " ")
    }
}
