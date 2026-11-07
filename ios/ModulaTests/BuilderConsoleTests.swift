import XCTest
@testable import Modula

final class BuilderConsoleRouteTests: XCTestCase {
    func testBuilderRoutesRoundTrip() {
        let moduleId = "digital.modula.vault-notes"
        let releaseId = "rel-1"
        let routes: [AppRoute] = [
            .builder(.myModules),
            .builder(.moduleDetails(moduleId)),
            .builder(.versions(moduleId)),
            .builder(.createRelease(moduleId)),
            .builder(.releaseHistory(moduleId)),
            .builder(.releaseValidation(moduleId: moduleId, releaseId: releaseId)),
            .builder(.signatureStatus(moduleId: moduleId, releaseId: releaseId)),
            .builder(.publicationReview(moduleId: moduleId, releaseId: releaseId)),
            .builder(.buildLogs(moduleId: moduleId, releaseId: releaseId)),
            .builder(.failedRelease(moduleId: moduleId, releaseId: releaseId)),
        ]
        XCTAssertEqual(RouteSerializer.serialize(.builder(.myModules)), "/builder")
        XCTAssertEqual(
            RouteSerializer.serialize(.builder(.moduleDetails(moduleId))),
            "/builder/modules/digital.modula.vault-notes"
        )
        XCTAssertEqual(
            RouteSerializer.serialize(.builder(.createRelease(moduleId))),
            "/builder/modules/digital.modula.vault-notes/releases/new"
        )
        XCTAssertEqual(RouteParser.parse("/builder/modules"), .builder(.myModules))
        for route in routes {
            let path = RouteSerializer.serialize(route)
            XCTAssertEqual(RouteParser.parse(path), route, path)
        }
    }

    func testBuilderUsesModulesTab() {
        XCTAssertEqual(AppRoute.builder(.myModules).tab, .modules)
    }
}

final class BuilderStatusKindTests: XCTestCase {
    func testOnlyPublishedTokenIsPublished() {
        XCTAssertEqual(BuilderStatusKind.parse("published"), .published)
        XCTAssertTrue(BuilderStatusKind.parse("published")?.isPublished == true)
        XCTAssertEqual(BuilderStatusKind.parse("live"), .unknown("live"))
        XCTAssertEqual(BuilderStatusKind.parse("released"), .unknown("released"))
        XCTAssertEqual(BuilderStatusKind.parse("public"), .unknown("public"))
        XCTAssertFalse(BuilderStatusKind.parse("live")?.isPublished == true)
        XCTAssertFalse(BuilderStatusKind.parse("released")?.isPublished == true)
        XCTAssertFalse(BuilderStatusKind.parse("ok")?.isPublished == true)
        XCTAssertNil(BuilderStatusKind.parse(nil))
        XCTAssertNil(BuilderStatusKind.parse(""))
        XCTAssertNil(BuilderStatusKind.parse("   "))
    }

    func testKnownReleaseStates() {
        XCTAssertEqual(BuilderStatusKind.parse("validating"), .validating)
        XCTAssertEqual(BuilderStatusKind.parse("validation-in-progress"), .validating)
        XCTAssertEqual(BuilderStatusKind.parse("validation_failed"), .validationFailed)
        XCTAssertEqual(BuilderStatusKind.parse("signature_missing"), .signatureMissing)
        XCTAssertEqual(BuilderStatusKind.parse("unsigned"), .signatureMissing)
        XCTAssertEqual(BuilderStatusKind.parse("signature_invalid"), .signatureInvalid)
        XCTAssertEqual(BuilderStatusKind.parse("signature_verified"), .signatureVerified)
        XCTAssertEqual(BuilderStatusKind.parse("pending_review"), .publicationReview)
        XCTAssertEqual(BuilderStatusKind.parse("cancelled"), .cancelled)
        XCTAssertEqual(BuilderStatusKind.parse("canceled"), .cancelled)
        XCTAssertEqual(BuilderStatusKind.parse("resumed"), .resumed)
        XCTAssertEqual(BuilderStatusKind.parse("failed"), .failed)
    }
}

final class BuilderSessionMappingTests: XCTestCase {
    func testMapsAuthorizationAndMissingAPI() {
        XCTAssertEqual(BuilderStore.session(for: APIError.unauthenticated), .unauthorized(.signedOut))
        XCTAssertEqual(BuilderStore.session(for: APIError.rejected(401, "UNAUTHENTICATED")), .unauthorized(.signedOut))
        XCTAssertEqual(BuilderStore.session(for: APIError.rejected(403, "FORBIDDEN")), .unauthorized(.notAPublisher))
        XCTAssertEqual(BuilderStore.session(for: APIError.rejected(403, "NOT_A_PUBLISHER")), .unauthorized(.notAPublisher))
        XCTAssertEqual(BuilderStore.session(for: APIError.rejected(403, "PUBLISHER_UNAUTHORIZED")), .unauthorized(.notAPublisher))
        if case .unavailable = BuilderStore.session(for: APIError.rejected(404, "NOT_FOUND")) {
        } else {
            XCTFail("404 must be unavailable, not empty or published")
        }
        if case .unavailable = BuilderStore.session(for: APIError.unconfigured) {
        } else {
            XCTFail("unconfigured must be unavailable")
        }
        if case .failed = BuilderStore.session(for: APIError.rejected(500, "SERVER_UNAVAILABLE")) {
        } else {
            XCTFail("server errors stay failed")
        }
    }
}

final class BuilderJSONDecodingTests: XCTestCase {
    func testDoesNotInventPublishedFromUnknownStatus() {
        let json = JSONValue.object([
            "items": .array([
                .object([
                    "moduleId": .string("digital.modula.vault-notes"),
                    "name": .string("Vault Notes"),
                    "status": .string("live"),
                ]),
            ]),
        ])
        let modules = BuilderJSON.modules(from: json)
        XCTAssertEqual(modules.count, 1)
        XCTAssertEqual(modules[0].moduleId, "digital.modula.vault-notes")
        XCTAssertEqual(modules[0].status, .unknown("live"))
        XCTAssertFalse(modules[0].isPublished)
    }

    func testEmptyItemsIsEmpty() {
        XCTAssertTrue(BuilderJSON.modules(from: .object(["items": .array([])])).isEmpty)
    }

    func testPublishedOnlyWhenBackendSaysPublished() {
        let json = JSONValue.object([
            "moduleId": .string("digital.modula.example"),
            "name": .string("Example"),
            "status": .string("published"),
        ])
        let module = try XCTUnwrap(BuilderJSON.module(from: json))
        XCTAssertTrue(module.isPublished)
    }
}

@MainActor
final class BuilderStoreBehaviorTests: XCTestCase {
    func testSignedOutDoesNotLoadModules() async {
        let store = BuilderStore(client: MockBuilderClient())
        await store.refresh(.myModules, signedIn: false)
        XCTAssertEqual(store.session, .unauthorized(.signedOut))
        XCTAssertTrue(store.modules.isEmpty)
    }

    func testEmptyCatalogueIsEmptyNotPublished() async {
        let store = BuilderStore(client: MockBuilderClient())
        await store.refresh(.myModules, signedIn: true)
        XCTAssertEqual(store.session, .empty)
        XCTAssertTrue(store.modules.isEmpty)
    }

    func testReadyWhenBackendReturnsModules() async {
        let client = MockBuilderClient()
        client.modulesResult = [
            BuilderModuleSummary(
                moduleId: "digital.modula.example",
                name: "Example",
                summary: nil,
                latestVersion: "1.0.0",
                latestReleaseId: "rel-1",
                rawStatus: "validation_failed",
                status: .validationFailed
            ),
        ]
        let store = BuilderStore(client: client)
        await store.refresh(.myModules, signedIn: true)
        XCTAssertEqual(store.session, .ready)
        XCTAssertEqual(store.modules.first?.status, .validationFailed)
        XCTAssertFalse(store.modules.first?.isPublished == true)
    }

    func testMissingCollectionIsUnavailableNotEmpty() async {
        let client = MockBuilderClient()
        client.modulesError = APIError.rejected(404, "NOT_FOUND")
        let store = BuilderStore(client: client)
        await store.refresh(.myModules, signedIn: true)
        if case .unavailable = store.session {
        } else {
            XCTFail("missing publisher API must be unavailable")
        }
        XCTAssertTrue(store.modules.isEmpty)
    }

    func testPublishDoesNotMarkUnknownStatusPublished() async {
        let client = MockBuilderClient()
        client.releaseResult = BuilderReleaseDetail(
            releaseId: "rel-1",
            moduleId: "digital.modula.example",
            version: "1.0.1",
            rawStatus: "live",
            status: .unknown("live"),
            sourceRepository: "modula-mod/example",
            sourceTag: "v1.0.1",
            signatureRawStatus: nil,
            signatureStatus: nil,
            jobId: nil,
            jobRawStatus: nil,
            canCancelJob: false,
            canResumeJob: false,
            issues: [],
            logs: [],
            reviewNotes: nil,
            history: []
        )
        let store = BuilderStore(client: client)
        await store.publish(releaseId: "rel-1")
        XCTAssertFalse(store.release?.isPublished == true)
        XCTAssertTrue(store.lastAction.contains("not shown as published"))
    }
}

final class MockBuilderClient: BuilderPublishingClient, @unchecked Sendable {
    var modulesResult: [BuilderModuleSummary] = []
    var modulesError: Error?
    var releaseResult: BuilderReleaseDetail?

    func modules() async throws -> [BuilderModuleSummary] {
        if let modulesError { throw modulesError }
        return modulesResult
    }

    func module(id: String) async throws -> BuilderModuleSummary {
        if let match = modulesResult.first(where: { $0.moduleId == id }) { return match }
        throw APIError.rejected(404, "NOT_FOUND")
    }

    func versions(moduleId: String) async throws -> [BuilderVersion] { [] }
    func history(moduleId: String) async throws -> [BuilderHistoryEvent] { [] }

    func release(id: String) async throws -> BuilderReleaseDetail {
        if let releaseResult { return releaseResult }
        throw APIError.rejected(404, "NOT_FOUND")
    }

    func createRelease(_ request: BuilderCreateReleaseRequest) async throws -> BuilderReleaseDetail {
        throw APIError.rejected(404, "NOT_FOUND")
    }

    func submitForReview(releaseId: String) async throws -> BuilderReleaseDetail {
        throw APIError.rejected(404, "NOT_FOUND")
    }

    func publish(releaseId: String) async throws -> BuilderReleaseDetail {
        if let releaseResult { return releaseResult }
        throw APIError.rejected(404, "NOT_FOUND")
    }

    func cancelJob(id: String) async throws -> BuilderReleaseDetail? { nil }
    func resumeJob(id: String) async throws -> BuilderReleaseDetail? { nil }
}
