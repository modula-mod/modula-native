import XCTest
@testable import Modula

/// Moliboo Presence S5 (DESIGN §4, §7 row S5): chat presence — the
/// header figure, working-status lines bound ONLY to signals that
/// actually reach `NodusChatViewModel`, approvals stopping the working
/// presence, chips-as-promises gating, and hero numbers that exist only
/// for a real count from a module's own result.
///
/// UNEXECUTED: written on the VPS, which has no Xcode. They are owed a
/// run in the Thu/Fri Mac session together with the compile-check.
final class MolibooPresenceS5Tests: XCTestCase {

    // MARK: - Status-line binding (§4.2 — a line exists only while its signal is true)

    func testIdleShowsNoLine() {
        let state = MolibooChatPresence.workingState(for: MolibooChatPresenceInputs())
        XCTAssertEqual(state, .idle)
        XCTAssertNil(MolibooChatPresence.statusLine(for: state),
                     "At rest there is no working line — presence is the figure, not a label.")
    }

    func testStaleStageWithoutGenerationShowsNoLine() {
        // The stage value alone is not a signal: unless generation is
        // actually running, a leftover stage must never light a line.
        var inputs = MolibooChatPresenceInputs()
        inputs.stage = .drafting
        inputs.isGenerating = false
        let state = MolibooChatPresence.workingState(for: inputs)
        XCTAssertEqual(state, .idle)
        XCTAssertNil(MolibooChatPresence.statusLine(for: state))
    }

    func testGatheringLinesNameTheActualSourceBeingRead() {
        let cases: [(NodusReasoningStage, String)] = [
            (.checkingMemory, "Reading your memory…"),
            (.searchingKnowledge, "Searching your knowledge…"),
            (.searchingWeb, "Searching the web…"),
        ]
        for (stage, line) in cases {
            var inputs = MolibooChatPresenceInputs()
            inputs.isGenerating = true
            inputs.stage = stage
            let state = MolibooChatPresence.workingState(for: inputs)
            XCTAssertEqual(MolibooChatPresence.statusLine(for: state), line,
                           "\(stage) must name the source the engine is really reading.")
            XCTAssertEqual(MolibooChatPresence.mood(for: state, mode: .companion), .curious,
                           "Gathering is the attentive expression (§4.2).")
        }
    }

    func testPlanningAndVerifyingAndWritingLines() {
        let cases: [(NodusReasoningStage, String, MascotMood)] = [
            (.drafting, "Thinking it through…", .thinking),
            (.reviewing, "Double-checking that…", .thinking),
            (.finalizing, "Writing…", .typing),
        ]
        for (stage, line, mood) in cases {
            var inputs = MolibooChatPresenceInputs()
            inputs.isGenerating = true
            inputs.stage = stage
            let state = MolibooChatPresence.workingState(for: inputs)
            XCTAssertEqual(MolibooChatPresence.statusLine(for: state), line)
            XCTAssertEqual(MolibooChatPresence.mood(for: state, mode: .companion), mood)
        }
    }

    func testClassifyingHasNoInventedLine() {
        // Classifying is freshness routing — §4.2 has no row for it, so
        // S5 shows no line rather than dressing routing up as a stage.
        var inputs = MolibooChatPresenceInputs()
        inputs.isGenerating = true
        inputs.stage = .classifying
        let state = MolibooChatPresence.workingState(for: inputs)
        XCTAssertEqual(state, .unlabelledWork)
        XCTAssertNil(MolibooChatPresence.statusLine(for: state))
    }

    func testExecutingLineOnlyWhileAMissionIsReallyRunning() {
        var inputs = MolibooChatPresenceInputs()
        inputs.missionBusy = true
        let state = MolibooChatPresence.workingState(for: inputs)
        XCTAssertEqual(state, .executing)
        XCTAssertEqual(MolibooChatPresence.statusLine(for: state), "Carrying it out…")
        XCTAssertEqual(MolibooChatPresence.mood(for: state, mode: .companion), .typing)
    }

    func testBlockedStatesTheRealFailurePlainly() {
        var inputs = MolibooChatPresenceInputs()
        inputs.errorMessage = "Search provider not configured"
        let state = MolibooChatPresence.workingState(for: inputs)
        XCTAssertEqual(state, .blocked("Search provider not configured"))
        XCTAssertEqual(MolibooChatPresence.statusLine(for: state), "Search provider not configured",
                       "A failure is shown in its own words, never smoothed over.")
        XCTAssertEqual(MolibooChatPresence.mood(for: state, mode: .companion), .idle,
                       "Blocked is honest and still (§4.2).")
    }

    func testMissionErrorIsABlockedState() {
        var inputs = MolibooChatPresenceInputs()
        inputs.missionError = "The tool failed."
        XCTAssertEqual(MolibooChatPresence.workingState(for: inputs), .blocked("The tool failed."))
    }

    func testFailureDoesNotOverrideLiveWork() {
        // A stale error from a previous turn must not label work that is
        // running now (the view model clears errors on send; the
        // resolver's precedence keeps that guarantee structural).
        var inputs = MolibooChatPresenceInputs()
        inputs.isGenerating = true
        inputs.stage = .drafting
        inputs.errorMessage = "Nodus generation failed"
        XCTAssertEqual(MolibooChatPresence.workingState(for: inputs), .planning)
    }

    // MARK: - Approvals stop the working presence (§4.3)

    func testPendingApprovalStopsEverythingAndLooksAtTheUser() {
        var inputs = MolibooChatPresenceInputs()
        inputs.hasPendingApproval = true
        inputs.isGenerating = true
        inputs.stage = .drafting
        inputs.missionBusy = true
        let state = MolibooChatPresence.workingState(for: inputs)
        XCTAssertEqual(state, .awaitingApproval,
                       "An approval request replaces working presence, whatever else is running.")
        XCTAssertNil(MolibooChatPresence.statusLine(for: state),
                     "The request itself is the presentation — there is no status line over it.")
        XCTAssertTrue(MolibooChatPresence.looksAtUser(for: state))
        XCTAssertEqual(MolibooChatPresence.mood(for: state, mode: .companion), .pleased)
    }

    func testNothingElseLooksAtTheUser() {
        for state in [MolibooChatWorkingState.idle, .planning, .verifying, .writing, .executing] {
            XCTAssertFalse(MolibooChatPresence.looksAtUser(for: state))
        }
    }

    // MARK: - Header mode control (§2.3 secondary, §2.4.4)

    func testChatStartingModeIsTheConversationsOwnThenTheHomeDefault() {
        XCTAssertEqual(MolibooChatPresence.startingMode(conversationMode: .coach, homeDefault: .planner), .coach)
        XCTAssertEqual(MolibooChatPresence.startingMode(conversationMode: nil, homeDefault: .planner), .planner)
        XCTAssertEqual(MolibooChatPresence.startingMode(conversationMode: nil, homeDefault: .companion), .companion)
    }

    func testIdleExpressionIsTheModeWeightedRestingFace() {
        XCTAssertEqual(MolibooChatPresence.mood(for: .idle, mode: .companion), .happy,
                       "Companion returns the resting emotion untouched (S3).")
        XCTAssertEqual(MolibooChatPresence.mood(for: .idle, mode: .planner), .curious)
        XCTAssertEqual(MolibooChatPresence.mood(for: .idle, mode: .focus), .idle,
                       "Focus rests calm — the figure's neutral face.")
    }

    // MARK: - Chips as promises (§4.3)

    func testToolChipsDoNotExistWhenThePipelineCannotRunThem() {
        XCTAssertTrue(MolibooChatChipGate.visibleToolSuggestions(canRunTools: false, mode: .companion).isEmpty,
                      "No mission client / no sign-in: tapping could only error, so the chip does not exist.")
    }

    func testToolChipsExistWhenAMissionCanReallyRun() {
        let chips = MolibooChatChipGate.visibleToolSuggestions(canRunTools: true, mode: .planner)
        XCTAssertEqual(chips.map(\.id), NodusToolSuggestion.all.map(\.id))
    }

    func testFocusModeOffersNoChips() {
        XCTAssertTrue(MolibooChatChipGate.visibleToolSuggestions(canRunTools: true, mode: .focus).isEmpty,
                      "Focus does not initiate (§2.1) — it offers no follow-ups.")
    }

    // MARK: - Hero numbers (§4.3 — the true value or nothing)

    private func execution(result: JSONValue?) throws -> NodusMissionExecution {
        let json: JSONValue = .object([
            "id": .string("exec-1"),
            "proposalId": .string("prop-1"),
            "status": .string("completed"),
            "result": result ?? .null,
        ])
        return try XCTUnwrap(NodusMissionExecution(json: json))
    }

    func testHeroNumberIsTheServersOwnRecordCount() throws {
        let exec = try execution(result: .object(["items": .array([.object(["title": .string("A")]),
                                                                  .object(["title": .string("B")]),
                                                                  .object(["title": .string("C")])])]))
        XCTAssertEqual(MolibooHeroNumber.recordCount(from: exec), 3,
                       "The hero counts to the true value from the module's own result — nothing else.")
    }

    func testHeroNumberForAnEmptyResultIsZero() throws {
        let exec = try execution(result: .object(["items": .array([])]))
        XCTAssertEqual(MolibooHeroNumber.recordCount(from: exec), 0)
    }

    func testNoHeroNumberWhenTheResultIsNotARecordList() throws {
        let exec = try execution(result: .object(["note": .string("done")]))
        XCTAssertNil(MolibooHeroNumber.recordCount(from: exec),
                     "No real numeric source in the result — no hero number.")
        let noResult = try execution(result: nil)
        XCTAssertNil(MolibooHeroNumber.recordCount(from: noResult))
    }

    // MARK: - Tone profile (§2.2 — exposed to chat, bounded, not rewritten client-side)

    func testToneProfileStaysBoundedByTemperamentForChatModes() {
        // The chat header resolves the S3 profile for the current mode;
        // S5 exposes it (the engine's request contract has no tone
        // parameter, so it is not applied to generation — see the PR).
        // What must hold here: the bounds themselves, for a gentle DNA.
        let dna = MolibooGenesisDNA(body: nil, silhouette: nil, eyes: nil,
                                    paletteName: nil, palettePrimary: nil,
                                    paletteSecondary: nil, paletteAccent: nil,
                                    curiosity: nil, energy: 41, sociability: 58,
                                    humour: nil, patience: "high", communication: "warm",
                                    aptitudes: [], lineageFamily: nil,
                                    lineageOrigin: nil, generation: nil)
        let coach = MolibooToneProfile.resolve(mode: .coach, dna: dna)
        XCTAssertLessThanOrEqual(coach.directness, 0.7,
                                 "A gentle Moliboo's Coach is still gentle (§2.2).")
        XCTAssertTrue(coach.mayUseImperativesAboutUserCommitments)
        let focus = MolibooToneProfile.resolve(mode: .focus, dna: dna)
        XCTAssertLessThanOrEqual(focus.verbosity, 0.25, "Focus is terse (§2.1).")
        XCTAssertFalse(focus.mayUseImperativesAboutUserCommitments)
    }

    // MARK: - Engine stage emission (§4.2 fix round — a stage fires only when its retrieval runs)

    private actor StageRecorder {
        private(set) var stages: [NodusReasoningStage] = []
        func record(_ stage: NodusReasoningStage) { stages.append(stage) }
    }

    private func sendAndRecordStages(
        memoryEnabled: Bool,
        attachedCollections: Set<UUID> = [],
        question: String
    ) async throws -> [NodusReasoningStage] {
        let conversationFiles = PrivateFileStore(domain: .nodusConversations)
        let knowledgeFiles = PrivateFileStore(domain: .nodusKnowledge)
        let memoryFiles = PrivateFileStore(domain: .nodusMemory)
        let suffix = UUID().uuidString
        defer {
            try? conversationFiles.remove(filename: "\(suffix).json")
            try? knowledgeFiles.remove(filename: "\(suffix).json")
            try? memoryFiles.remove(filename: "\(suffix).json")
        }
        let conversations = NodusConversationStore(files: conversationFiles, filename: "\(suffix).json")
        var conversation = try await conversations.create()
        conversation.memoryEnabled = memoryEnabled
        conversation.attachedKnowledgeCollectionIDs = attachedCollections
        try await conversations.upsert(conversation)
        let runtime = FakeNodusRuntime(text: "The Moon has phases because its sunlit half is seen from changing angles.")
        let registry = try IntelligenceProviderRegistry(providers: [NodusIntelligenceProvider(runtime: runtime)])
        let intelligence = ModulaIntelligence(providers: registry, registerDeterministicLocalProvider: false)
        let engine = NodusConversationEngine(
            conversations: conversations,
            knowledge: NodusKnowledgeStore(files: knowledgeFiles, filename: "\(suffix).json"),
            memory: NodusMemoryStore(files: memoryFiles, filename: "\(suffix).json", personalDoorAccess: { .allowed }),
            intelligence: intelligence, searchProvider: nil
        )
        let recorder = StageRecorder()
        _ = try await engine.send(question: question, conversationID: conversation.id) { stage in
            await recorder.record(stage)
        }
        return await recorder.stages
    }

    func testMemoryOffEmitsNoCheckingMemoryStage() async throws {
        // Memory is a per-chat toggle: with it off, nothing is read, so
        // the "Reading your memory..." stage must never fire.
        let stages = try await sendAndRecordStages(
            memoryEnabled: false,
            question: "Explain why the Moon has phases."
        )
        XCTAssertFalse(stages.contains(.checkingMemory),
                       "Memory off: no memory retrieval runs, so no checkingMemory stage may be emitted.")
    }

    func testMemoryOnEmitsCheckingMemoryStage() async throws {
        let stages = try await sendAndRecordStages(
            memoryEnabled: true,
            question: "Explain why the Moon has phases."
        )
        XCTAssertTrue(stages.contains(.checkingMemory),
                      "Memory on: the retrieve runs, so the stage fires (positive case).")
    }

    func testNoCollectionsEmitsNoSearchingKnowledgeStage() async throws {
        // No collections attached and a non-Modula question: the eligible
        // set is empty, nothing is searched, so the "Searching your
        // knowledge…" stage must never fire.
        let stages = try await sendAndRecordStages(
            memoryEnabled: true,
            question: "Explain why the Moon has phases."
        )
        XCTAssertFalse(stages.contains(.searchingKnowledge),
                       "No eligible collections: no knowledge search runs, so no searchingKnowledge stage may be emitted.")
    }

    func testAttachedCollectionEmitsSearchingKnowledgeStage() async throws {
        let stages = try await sendAndRecordStages(
            memoryEnabled: true,
            attachedCollections: [UUID()],
            question: "Explain why the Moon has phases."
        )
        XCTAssertTrue(stages.contains(.searchingKnowledge),
                      "A collection is attached: the search runs, so the stage fires (positive case).")
    }

    func testModulaQuestionEmitsSearchingKnowledgeStage() async throws {
        // A Modula question makes the core collection eligible even with
        // nothing attached, so the search really runs and the stage fires.
        let stages = try await sendAndRecordStages(
            memoryEnabled: true,
            question: "What is Modula?"
        )
        XCTAssertTrue(stages.contains(.searchingKnowledge),
                      "Modula question: the core collection is searched, so the stage fires (positive case).")
    }
}
