import XCTest
@testable import Modula

/// Host capabilities: `ui.canvas@1` project state, `ai.generate@1`
/// provider selection and plan parsing, and the broker/document wiring.
/// Pure-logic tests — no SwiftUI, no networking, no model weights.
final class HostCapabilitiesTests: XCTestCase {

    // MARK: - Fixtures

    private var catalogue: [CanvasBlockKind] {
        [
            CanvasBlockKind(kind: "heading", label: "Heading", description: "A title for a section.", types: []),
            CanvasBlockKind(kind: "text", label: "Text", description: "A paragraph of text.", types: []),
            CanvasBlockKind(kind: "form", label: "Form", description: "A form with fields.", types: ["module", "panel", "extension", "other"]),
            CanvasBlockKind(kind: "game-canvas", label: "Game canvas", description: "The play area of a game.", types: ["game"]),
        ]
    }

    private func store() -> CanvasProjectStore {
        let store = CanvasProjectStore()
        store.catalogue = catalogue
        return store
    }

    private func nodusIdentity(shippingAllowed: Bool) -> NodusModelIdentity {
        NodusModelIdentity(
            id: "nodus-r7",
            displayName: "Nodus R7",
            stage: .experimentalCandidate,
            shippingAllowed: shippingAllowed,
            baseModel: "Qwen3-1.7B",
            baseRevision: "r1",
            quantization: "4-bit",
            runtimeFormat: "mlx"
        )
    }

    // MARK: - Canvas project store

    func testAddBlockUsesPaletteLabelAndProps() {
        let store = store()
        XCTAssertTrue(store.addBlock(kind: "heading", props: ["text": "Hello"]))
        XCTAssertEqual(store.project.blocks.count, 1)
        let block = store.project.blocks[0]
        XCTAssertEqual(block.kind, "heading")
        XCTAssertEqual(block.label, "Heading")
        XCTAssertEqual(block.props, ["text": "Hello"])
        XCTAssertEqual(store.project.selectedBlockId, block.id)
    }

    func testAddBlockRejectsKindOutsideTypeAndUnknownKind() {
        let store = store()
        store.setContributionType("game")
        XCTAssertFalse(store.addBlock(kind: "form"))
        XCTAssertFalse(store.addBlock(kind: "nope"))
        XCTAssertTrue(store.project.blocks.isEmpty)
        XCTAssertTrue(store.addBlock(kind: "game-canvas"))
        XCTAssertEqual(store.project.blocks.count, 1)
    }

    func testMoveRemoveUpdateAndSelect() {
        let store = store()
        XCTAssertTrue(store.addBlock(kind: "heading"))
        XCTAssertTrue(store.addBlock(kind: "text"))
        XCTAssertTrue(store.addBlock(kind: "form"))
        let ids = store.project.blocks.map(\.id)
        XCTAssertTrue(store.moveBlock(id: ids[1], direction: .up))
        XCTAssertEqual(store.project.blocks.map(\.kind), ["text", "heading", "form"])
        XCTAssertFalse(store.moveBlock(id: ids[1], direction: .up))
        XCTAssertTrue(store.removeBlock(id: ids[0]))
        XCTAssertEqual(store.project.blocks.map(\.kind), ["text", "form"])
        XCTAssertTrue(store.updateBlock(id: ids[2], label: "Signup", props: ["fields": "Name\nEmail"]))
        XCTAssertEqual(store.project.blocks[1].label, "Signup")
        XCTAssertEqual(store.project.blocks[1].props["fields"], "Name\nEmail")
        store.selectBlock(id: ids[2])
        XCTAssertEqual(store.selectedBlock?.id, ids[2])
        store.selectBlock(id: "missing")
        XCTAssertEqual(store.selectedBlock?.id, ids[2])
        store.selectBlock(id: nil)
        XCTAssertNil(store.selectedBlock)
    }

    func testSetContributionTypeDropsIncompatibleBlocks() {
        let store = store()
        XCTAssertTrue(store.addBlock(kind: "form"))
        XCTAssertTrue(store.addBlock(kind: "heading"))
        store.setContributionType("game")
        XCTAssertEqual(store.project.blocks.map(\.kind), ["heading"])
    }

    func testValidationErrorsAreStructuralOnly() {
        let store = store()
        let errors = store.validationErrors()
        XCTAssertTrue(errors.contains("The project needs a name."))
        XCTAssertTrue(errors.contains("The project needs an identifier."))
        XCTAssertTrue(errors.contains(where: { $0.hasPrefix("The canvas is empty") }))
        store.updateIdentity(field: "name", value: "My module")
        store.updateIdentity(field: "contributionId", value: "digital.modula.example")
        store.updateIdentity(field: "version", value: "1.0")
        XCTAssertTrue(store.validationErrors().contains(where: { $0.hasPrefix("Version is not a valid semver") }))
        store.updateIdentity(field: "version", value: "2.3.4")
        XCTAssertTrue(store.addBlock(kind: "heading"))
        XCTAssertTrue(store.validationErrors().isEmpty)
    }

    func testDraftBodySummarisesBlocksAndMapsToServerBody() {
        let store = store()
        store.updateIdentity(field: "name", value: "My Game")
        store.updateIdentity(field: "contributionId", value: "digital.modula.game")
        store.setContributionType("game")
        XCTAssertTrue(store.addBlock(kind: "game-canvas"))
        XCTAssertTrue(store.addBlock(kind: "heading"))
        let body = store.draftBody()
        XCTAssertEqual(body.contributionType, "game")
        XCTAssertEqual(body.contributionId, "digital.modula.game")
        XCTAssertEqual(body.description, "Built with the visual builder: 2 blocks (Game canvas, Heading).")
        XCTAssertEqual(body.serverBody["moduleId"]?.string, "digital.modula.game")
        XCTAssertNil(body.serverBody["contributionType"])
        store.updateIdentity(field: "description", value: "A custom description.")
        XCTAssertEqual(store.draftBody().description, "A custom description.")
    }

    func testApplyPlanAppendsBlocksWithFreshIds() {
        let store = store()
        let plan = AiBuildPlan(summary: "Built two blocks.", blocks: [
            AiPlanBlock(kind: "heading", label: "Welcome", props: ["text": "Hello"]),
            AiPlanBlock(kind: "text", label: "Intro", props: ["text": "Words."]),
        ])
        XCTAssertEqual(store.applyPlan(plan), 2)
        XCTAssertEqual(store.project.blocks.map(\.kind), ["heading", "text"])
        XCTAssertNotEqual(store.project.blocks[0].id, store.project.blocks[1].id)
    }

    func testProjectAndBlockRecordsExposeBindingFields() {
        let store = store()
        store.updateIdentity(field: "name", value: "My module")
        XCTAssertTrue(store.addBlock(kind: "heading", props: ["text": "Hello"]))
        let project = store.projectRecord(id: "project")
        XCTAssertEqual(project.value("name"), "My module")
        XCTAssertEqual(project.value("blockCount"), "1")
        let blocks = store.blockRecords()
        XCTAssertEqual(blocks.count, 1)
        XCTAssertEqual(blocks[0].value("kind"), "heading")
        XCTAssertEqual(blocks[0].value("label"), "Heading")
        XCTAssertEqual(blocks[0].value("propsSummary"), "Hello")
    }

    // MARK: - Plan parsing

    func testPlanParserAcceptsPlainJSON() throws {
        let plan = try CanvasPlanParser.parse(
            #"{"summary": "Built a heading.", "blocks": [{"kind": "heading", "label": "Welcome", "props": {"text": "Hello"}}]}"#,
            catalogue: catalogue
        )
        XCTAssertEqual(plan.summary, "Built a heading.")
        XCTAssertEqual(plan.blocks.count, 1)
        XCTAssertEqual(plan.blocks[0].kind, "heading")
        XCTAssertEqual(plan.blocks[0].props["text"], "Hello")
    }

    func testPlanParserAcceptsFencedAndProseWrappedJSON() throws {
        let plan = try CanvasPlanParser.parse(
            "Here is your plan:\n```json\n{\"summary\": \"Built a heading.\", \"blocks\": [{\"kind\": \"heading\", \"label\": \"Welcome\", \"props\": {}}]}\n```\nEnjoy!",
            catalogue: catalogue
        )
        XCTAssertEqual(plan.blocks.count, 1)
    }

    func testPlanParserRejectsUnknownKind() {
        XCTAssertThrowsError(
            try CanvasPlanParser.parse(
                #"{"summary": "Built one.", "blocks": [{"kind": "teleporter", "label": "Beam", "props": {}}]}"#,
                catalogue: catalogue
            )
        ) { error in
            XCTAssertEqual(error as? CanvasPlanError, .unknownBlockKind("teleporter"))
        }
    }

    func testPlanParserRejectsNonJSONAndMissingSummary() {
        XCTAssertThrowsError(
            try CanvasPlanParser.parse("just some words", catalogue: catalogue)
        ) { error in
            XCTAssertEqual(error as? CanvasPlanError, .notJSON)
        }
        XCTAssertThrowsError(
            try CanvasPlanParser.parse(#"{"blocks": []}"#, catalogue: catalogue)
        ) { error in
            XCTAssertEqual(error as? CanvasPlanError, .missingSummary)
        }
    }

    // MARK: - Provider resolution

    func testResolveExcludesDeterministicProvider() async {
        let deterministic = FakeGenerateProvider(
            id: "modula.test.local",
            availabilityState: .available,
            output: "{}"
        )
        let availability = await AiGenerateService().resolve(from: [deterministic])
        XCTAssertEqual(availability, .unavailable(reason: "No model provider is available on this device."))
    }

    func testResolveSkipsUnapprovedNodus() async {
        let nodus = FakeNodusProvider(
            availabilityState: .available,
            identity: nodusIdentity(shippingAllowed: false),
            output: "{}"
        )
        let availability = await AiGenerateService().resolve(from: [nodus])
        XCTAssertEqual(availability, .unavailable(reason: "The installed Nodus model is experimental and not approved for use yet."))
    }

    func testResolvePicksApprovedNodus() async {
        let nodus = FakeNodusProvider(
            availabilityState: .available,
            identity: nodusIdentity(shippingAllowed: true),
            output: "{}"
        )
        let availability = await AiGenerateService().resolve(from: [nodus])
        XCTAssertEqual(availability, .available(providerID: "modula.nodus", providerLabel: "Nodus"))
    }

    func testResolveFallsThroughToNextProvider() async {
        let nodus = FakeNodusProvider(
            availabilityState: .available,
            identity: nodusIdentity(shippingAllowed: false),
            output: "{}"
        )
        let apple = FakeGenerateProvider(
            id: "apple.system",
            availabilityState: .available,
            output: "{}"
        )
        let availability = await AiGenerateService().resolve(from: [nodus, apple])
        XCTAssertEqual(availability, .available(providerID: "apple.system", providerLabel: "Apple Intelligence"))
    }

    func testResolveReportsUnavailableProvider() async {
        let provider = FakeGenerateProvider(
            id: "apple.system",
            availabilityState: .modelNotInstalled,
            output: "{}"
        )
        let availability = await AiGenerateService().resolve(from: [provider])
        guard case .unavailable(let reason) = availability else {
            return XCTFail("Expected unavailable, got \(availability)")
        }
        XCTAssertTrue(reason.contains("model not installed"))
    }

    func testResolveWithNoProvidersIsUnavailable() async {
        let availability = await AiGenerateService().resolve(from: [])
        XCTAssertEqual(availability, .unavailable(reason: "No model provider is available on this device."))
    }

    // MARK: - Generation

    func testPromptTextCarriesTypePaletteAndRequest() {
        let text = AiGenerateService.promptText(
            prompt: "A notes module with a list.",
            contributionType: "module",
            existingBlocks: [CanvasBlock(id: "b1", kind: "heading", label: "Title", props: [:])],
            catalogue: catalogue
        )
        XCTAssertTrue(text.contains("Contribution type: module"))
        XCTAssertTrue(text.contains("heading — A title for a section."))
        XCTAssertTrue(text.contains("A notes module with a list."))
        XCTAssertTrue(text.contains("Reply with JSON only"))
        XCTAssertFalse(text.contains("game-canvas"))
    }

    func testGenerateParsesProviderPlan() async throws {
        let provider = FakeGenerateProvider(
            id: "apple.system",
            availabilityState: .available,
            output: #"{"summary": "Built a heading and text.", "blocks": [{"kind": "heading", "label": "Welcome", "props": {"text": "Hello"}}, {"kind": "text", "label": "Intro", "props": {"text": "Words."}}]}"#
        )
        let plan = try await AiGenerateService().generate(
            prompt: "A welcome screen.",
            contributionType: "module",
            existingBlocks: [],
            catalogue: catalogue,
            provider: provider
        )
        XCTAssertEqual(plan.summary, "Built a heading and text.")
        XCTAssertEqual(plan.blocks.map(\.kind), ["heading", "text"])
    }

    func testGenerateRejectsGarbageOutput() async {
        let provider = FakeGenerateProvider(
            id: "apple.system",
            availabilityState: .available,
            output: "hello, I am a model"
        )
        do {
            _ = try await AiGenerateService().generate(
                prompt: "Anything.",
                contributionType: "module",
                existingBlocks: [],
                catalogue: catalogue,
                provider: provider
            )
            XCTFail("Expected an invalid-plan error")
        } catch let error as AiGenerateError {
            XCTAssertEqual(error, .invalidPlan(.notJSON))
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    // MARK: - Conversation, broker, document

    func testConversationStoreExposesMessagesAndMeta() {
        let conversation = AiConversationStore()
        conversation.appendUser("Build me a list.")
        conversation.appendAssistant("Done — one list block.")
        conversation.setPending(true)
        XCTAssertEqual(conversation.messages.count, 2)
        XCTAssertEqual(conversation.messages[0].role, .user)
        XCTAssertEqual(conversation.messages[1].text, "Done — one list block.")
        let meta = conversation.metaRecord(id: "conversation")
        XCTAssertEqual(meta.value("messageCount"), "2")
        XCTAssertEqual(meta.data["pending"]?.bool, true)
        let rows = conversation.messageRecords()
        XCTAssertEqual(rows[0].value("role"), "user")
        XCTAssertEqual(rows[0].value("text"), "Build me a list.")
    }

    func testBrokerSupportsHostCapabilities() {
        XCTAssertTrue(ModuleCapabilityBroker.hostSupports("ui.canvas@1"))
        XCTAssertTrue(ModuleCapabilityBroker.hostSupports("ai.generate@1"))
    }

    func testDocumentMapsCanvasToItsCapability() {
        XCTAssertEqual(ProductUIDocument.advancedComponents["canvas"], "ui.canvas@1")
    }
}

// MARK: - Test-only providers

/// A real-model-shaped provider for tests. Never networks.
private struct FakeGenerateProvider: IntelligenceProvider {
    let id: String
    let executionKind: IntelligenceExecutionKind = .local
    let capabilities: Set<IntelligenceCapability> = [.generate]
    let availabilityState: IntelligenceAvailability
    let output: String

    func availability() async -> IntelligenceAvailability { availabilityState }

    func execute(
        _ request: IntelligenceRequest,
        context: IntelligenceExecutionContext
    ) async throws -> IntelligenceResponse {
        IntelligenceResponse(
            requestID: request.id,
            capability: request.capability,
            output: .string(output),
            providerID: id,
            executionKind: executionKind
        )
    }
}

/// A Nodus-shaped provider with a configurable model identity, so tests
/// can pin the shipping-approval gate without model weights.
private struct FakeNodusProvider: IntelligenceProvider, AiGenerateModelIdentityProvider {
    let id = "modula.nodus"
    let executionKind: IntelligenceExecutionKind = .local
    let capabilities: Set<IntelligenceCapability> = [.generate]
    let availabilityState: IntelligenceAvailability
    let identity: NodusModelIdentity?
    let output: String

    func availability() async -> IntelligenceAvailability { availabilityState }

    func modelIdentity() async -> NodusModelIdentity? { identity }

    func execute(
        _ request: IntelligenceRequest,
        context: IntelligenceExecutionContext
    ) async throws -> IntelligenceResponse {
        IntelligenceResponse(
            requestID: request.id,
            capability: request.capability,
            output: .string(output),
            providerID: id,
            executionKind: executionKind
        )
    }
}
