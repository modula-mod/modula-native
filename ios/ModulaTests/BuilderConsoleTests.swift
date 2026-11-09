import XCTest
@testable import Modula

final class BuilderConsoleRouteTests: XCTestCase {
    func testBuilderRoutesRoundTrip() {
        let moduleId = "digital.modula.example"
        let jobId = "job-1"
        let routes: [AppRoute] = [
            .builder(.myModules),
            .builder(.moduleDetails(moduleId)),
            .builder(.versions(moduleId)),
            .builder(.createRelease(moduleId)),
            .builder(.releaseHistory(moduleId)),
            .builder(.releaseValidation(moduleId: moduleId, jobId: jobId)),
            .builder(.signatureStatus(moduleId: moduleId, jobId: jobId)),
            .builder(.publicationReview(moduleId: moduleId, jobId: jobId)),
            .builder(.buildLogs(moduleId: moduleId, jobId: jobId)),
            .builder(.failedRelease(moduleId: moduleId, jobId: jobId)),
        ]
        XCTAssertEqual(RouteSerializer.serialize(.builder(.myModules)), "/builder")
        XCTAssertEqual(
            RouteSerializer.serialize(.builder(.moduleDetails(moduleId))),
            "/builder/modules/digital.modula.example"
        )
        XCTAssertEqual(
            RouteSerializer.serialize(.builder(.createRelease(moduleId))),
            "/builder/modules/digital.modula.example/jobs/new"
        )
        XCTAssertEqual(
            RouteSerializer.serialize(.builder(.publicationReview(moduleId: moduleId, jobId: jobId))),
            "/builder/modules/digital.modula.example/jobs/job-1/review"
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
        XCTAssertEqual(BuilderStatusKind.parse("review"), .unknown("review"))
        XCTAssertEqual(BuilderStatusKind.parse("unsigned"), .unknown("unsigned"))
        XCTAssertFalse(BuilderStatusKind.parse("live")?.isPublished == true)
        XCTAssertFalse(BuilderStatusKind.parse("ready_for_review")?.isPublished == true)
        XCTAssertFalse(BuilderStatusKind.parse("publishing")?.isPublished == true)
        XCTAssertNil(BuilderStatusKind.parse(nil))
        XCTAssertNil(BuilderStatusKind.parse(""))
        XCTAssertNil(BuilderStatusKind.parse("   "))
    }

    func testExactJobStates() {
        XCTAssertEqual(BuilderStatusKind.parse("created"), .created)
        XCTAssertEqual(BuilderStatusKind.parse("fetching"), .fetching)
        XCTAssertEqual(BuilderStatusKind.parse("validating"), .validating)
        XCTAssertEqual(BuilderStatusKind.parse("signature_missing"), .signatureMissing)
        XCTAssertEqual(BuilderStatusKind.parse("signature-invalid"), .signatureInvalid)
        XCTAssertEqual(BuilderStatusKind.parse("signature_verified"), .signatureVerified)
        XCTAssertEqual(BuilderStatusKind.parse("validation_failed"), .validationFailed)
        XCTAssertEqual(BuilderStatusKind.parse("ready_for_review"), .readyForReview)
        XCTAssertEqual(BuilderStatusKind.parse("publishing"), .publishing)
        XCTAssertEqual(BuilderStatusKind.parse("cancelled"), .cancelled)
        XCTAssertEqual(BuilderStatusKind.parse("failed"), .failed)
        XCTAssertEqual(BuilderStatusKind.parse("conflicted"), .conflicted)
        XCTAssertEqual(BuilderStatusKind.parse("canceled"), .unknown("canceled"))
        XCTAssertEqual(BuilderStatusKind.parse("resumed"), .unknown("resumed"))
        XCTAssertEqual(BuilderStatusKind.parse("running"), .unknown("running"))
        XCTAssertEqual(BuilderStatusKind.parse("queued"), .unknown("queued"))
        XCTAssertEqual(BuilderStatusKind.parse("error"), .unknown("error"))
    }

    func testPublicationRules() {
        XCTAssertTrue(BuilderStatusKind.parse("ready_for_review")?.isPublishable == true)
        XCTAssertTrue(BuilderStatusKind.parse("signature_missing")?.blocksPublication == true)
        XCTAssertTrue(BuilderStatusKind.parse("signature_invalid")?.blocksPublication == true)
        XCTAssertTrue(BuilderStatusKind.parse("validation_failed")?.blocksPublication == true)
        XCTAssertFalse(BuilderStatusKind.parse("signature_verified")?.isPublishable == true)
        XCTAssertFalse(BuilderStatusKind.parse("created")?.isPublishable == true)
        XCTAssertFalse(BuilderStatusKind.parse("publishing")?.isPublishable == true)
    }

    func testCanStartValidationMatchesFrozenStates() {
        XCTAssertTrue(BuilderStatusKind.parse("created")?.canStartValidation == true)
        XCTAssertTrue(BuilderStatusKind.parse("signature_missing")?.canStartValidation == true)
        XCTAssertTrue(BuilderStatusKind.parse("signature_invalid")?.canStartValidation == true)
        XCTAssertTrue(BuilderStatusKind.parse("validation_failed")?.canStartValidation == true)
        XCTAssertTrue(BuilderStatusKind.parse("failed")?.canStartValidation == true)
        XCTAssertFalse(BuilderStatusKind.parse("signature_verified")?.canStartValidation == true)
        XCTAssertFalse(BuilderStatusKind.parse("ready_for_review")?.canStartValidation == true)
        XCTAssertFalse(BuilderStatusKind.parse("fetching")?.canStartValidation == true)
        XCTAssertFalse(BuilderStatusKind.parse("validating")?.canStartValidation == true)
        XCTAssertFalse(BuilderStatusKind.parse("published")?.canStartValidation == true)
        XCTAssertTrue(BuilderStatusKind.parse("signature_verified")?.isActive == true)
        XCTAssertTrue(BuilderStatusKind.parse("fetching")?.isActive == true)
        XCTAssertTrue(BuilderStatusKind.parse("publishing")?.isActive == true)
        XCTAssertFalse(BuilderStatusKind.parse("ready_for_review")?.isActive == true)
    }
}

final class BuilderSessionMappingTests: XCTestCase {
    func testMapsAuthorizationAndMissingAPI() {
        XCTAssertEqual(BuilderStore.session(for: APIError.unauthenticated), .unauthorized(.signedOut))
        XCTAssertEqual(BuilderStore.session(for: APIError.rejected(401, "UNAUTHENTICATED")), .unauthorized(.signedOut))
        XCTAssertEqual(BuilderStore.session(for: APIError.rejected(403, "FORBIDDEN")), .unauthorized(.notAPublisher))
        XCTAssertEqual(BuilderStore.session(for: APIError.rejected(403, "NOT_A_PUBLISHER")), .unauthorized(.notAPublisher))
        XCTAssertEqual(BuilderStore.session(for: APIError.rejected(403, "PUBLISHER_UNAUTHORIZED")), .unauthorized(.notAPublisher))
        XCTAssertEqual(BuilderStore.session(for: APIError.rejected(403, "FORBIDDEN_NOT_PUBLISHER")), .unauthorized(.notAPublisher))
        if case .failed(let message) = BuilderStore.session(for: APIError.rejected(409, "INVALID_JOB_STATE")) {
            XCTAssertTrue(message.contains("INVALID_JOB_STATE"))
        } else {
            XCTFail("INVALID_JOB_STATE must surface the publisher console code")
        }
        if case .failed(let message) = BuilderStore.session(for: APIError.rejected(409, "RESUME_NOT_ALLOWED")) {
            XCTAssertTrue(message.contains("RESUME_NOT_ALLOWED"))
        } else {
            XCTFail("RESUME_NOT_ALLOWED must surface the publisher console code")
        }
        if case .unavailable = BuilderStore.session(for: APIError.rejected(404, "NOT_FOUND")) {
        } else {
            XCTFail("404 must be unavailable, not empty or published")
        }
        if case .unavailable = BuilderStore.session(for: APIError.unconfigured) {
        } else {
            XCTFail("unconfigured must be unavailable")
        }
        if case .failed(let message) = BuilderStore.session(for: APIError.rejected(409, "CONFLICT")) {
            XCTAssertTrue(message.lowercased().contains("conflict"))
        } else {
            XCTFail("409 without a current job stays failed")
        }
    }
}

final class BuilderJSONDecodingTests: XCTestCase {
    func testDoesNotInventPublishedFromUnknownStatus() {
        let json = JSONValue.object([
            "items": .array([
                .object([
                    "moduleId": .string("digital.modula.example"),
                    "name": .string("Example"),
                    "status": .string("live"),
                ]),
            ]),
        ])
        let modules = BuilderJSON.modules(from: json)
        XCTAssertEqual(modules.count, 1)
        XCTAssertEqual(modules[0].status, .unknown("live"))
        XCTAssertFalse(modules[0].isPublished)
    }

    func testEmptyItemsIsEmpty() {
        XCTAssertTrue(BuilderJSON.modules(from: .object(["items": .array([])])).isEmpty)
    }

    func testPublishedOnlyWhenBackendSaysPublished() throws {
        let json = JSONValue.object([
            "moduleId": .string("digital.modula.example"),
            "name": .string("Example"),
            "status": .string("published"),
        ])
        let module = try XCTUnwrap(BuilderJSON.module(from: json))
        XCTAssertTrue(module.isPublished)
    }

    func testJobPreviewFieldsAndExactStatus() throws {
        let json = JSONValue.object([
            "jobId": .string("job-1"),
            "moduleId": .string("digital.modula.example"),
            "status": .string("ready_for_review"),
            "sourceRepository": .string("modula-mod/example"),
            "releaseTag": .string("v1.0.1"),
            "preview": .object([
                "version": .string("1.0.1"),
                "identity": .string("digital.modula.example@1.0.1"),
                "packageDigest": .string("aaa"),
                "manifestDigest": .string("bbb"),
                "frontendDigest": .string("ccc"),
            ]),
        ])
        let job = try BuilderJSON.job(from: json)
        XCTAssertEqual(job.status, .readyForReview)
        XCTAssertTrue(job.isPublishable)
        XCTAssertFalse(job.isPublished)
        XCTAssertEqual(job.version, "1.0.1")
        XCTAssertEqual(job.sourceTag, "v1.0.1")
        XCTAssertEqual(job.packageDigest, "aaa")
    }

    func testJobDecodesSignaturePermissionDiffAndReview() throws {
        let json = JSONValue.object([
            "jobId": .string("job-1"),
            "moduleId": .string("digital.modula.example"),
            "status": .string("ready_for_review"),
            "signature": .object(["status": .string("signature_verified")]),
            "permissionDiff": .object([
                "summary": .string("Adds notes:write"),
                "added": .array([.string("notes:write")]),
                "removed": .array([.string("notes:delete")]),
            ]),
            "review": .object(["notes": .string("Ready for founder review")]),
            "validation": .object([
                "issues": .array([
                    .object(["message": .string("ok"), "code": .string("INFO")]),
                ]),
            ]),
        ])
        let job = try BuilderJSON.job(from: json)
        XCTAssertEqual(job.signatureRawStatus, "signature_verified")
        XCTAssertEqual(job.permissionDiffSummary, "Adds notes:write")
        XCTAssertEqual(job.addedPermissions, ["notes:write"])
        XCTAssertEqual(job.removedPermissions, ["notes:delete"])
        XCTAssertEqual(job.reviewNotes, "Ready for founder review")
        XCTAssertEqual(job.issues.first?.message, "ok")
        XCTAssertFalse(job.isPublished)
    }

    func testJobDecodesActionsAndPermissionDelta() throws {
        let json = JSONValue.object([
            "jobId": .string("job-1"),
            "moduleId": .string("digital.modula.example"),
            "state": .string("ready_for_review"),
            "permissionDelta": .object([
                "reviewRequired": .bool(true),
                "reason": .string("Adds notes:write"),
                "added": .array([.object(["permission": .string("notes:write"), "reason": .null, "risk": .string("high")])]),
                "removed": .array([.object(["permission": .string("notes:delete"), "reason": .null, "risk": .string("low")])]),
            ]),
            "actions": .object([
                "canValidate": .bool(false),
                "canPublish": .bool(true),
                "canCancel": .bool(true),
                "canResume": .bool(false),
            ]),
            "permissionChangeAcknowledged": .bool(false),
            "preview": .object([
                "identity": .object(["moduleId": .string("digital.modula.example"), "name": .string("Example"), "publisherId": .string("pub-1")]),
                "version": .string("1.0.1"),
                "digests": .object(["package": .string("aaa"), "manifest": .string("bbb"), "frontend": .string("ccc")]),
                "permissions": .array([.object(["permission": .string("notes:read"), "reason": .null, "risk": .string("low")])]),
            ]),
            "signature": .object(["state": .string("verified")]),
        ])
        let job = try BuilderJSON.job(from: json)
        XCTAssertEqual(job.status, .readyForReview)
        XCTAssertEqual(job.actions?.canPublish, true)
        XCTAssertEqual(job.actions?.canValidate, false)
        XCTAssertTrue(job.isPublishable)
        XCTAssertFalse(job.allowsValidation)
        XCTAssertTrue(job.allowsCancel)
        XCTAssertFalse(job.allowsResume)
        XCTAssertEqual(job.permissionReviewRequired, true)
        XCTAssertEqual(job.permissionChangeAcknowledged, false)
        XCTAssertEqual(job.addedPermissions, ["notes:write"])
        XCTAssertEqual(job.removedPermissions, ["notes:delete"])
        XCTAssertEqual(job.permissionDiffSummary, "Adds notes:write")
        XCTAssertEqual(job.identity, "Example")
        XCTAssertEqual(job.packageDigest, "aaa")
        XCTAssertEqual(job.permissions, ["notes:read"])
        XCTAssertEqual(job.signatureRawStatus, "verified")
        XCTAssertFalse(job.isPublished)
    }

    func testJobActionsOverrideDerivedValidationAndResume() throws {
        let blockedPublish = JSONValue.object([
            "jobId": .string("job-1"),
            "moduleId": .string("digital.modula.example"),
            "state": .string("ready_for_review"),
            "actions": .object([
                "canValidate": .bool(false),
                "canPublish": .bool(false),
                "canCancel": .bool(false),
                "canResume": .bool(false),
            ]),
        ])
        let publishBlocked = try BuilderJSON.job(from: blockedPublish)
        XCTAssertFalse(publishBlocked.isPublishable)
        XCTAssertFalse(publishBlocked.allowsValidation)
        XCTAssertFalse(publishBlocked.allowsResume)

        let cancelledWithoutActions = JSONValue.object([
            "jobId": .string("job-2"),
            "moduleId": .string("digital.modula.example"),
            "state": .string("cancelled"),
        ])
        let cancelled = try BuilderJSON.job(from: cancelledWithoutActions)
        XCTAssertTrue(cancelled.allowsResume)
        XCTAssertFalse(cancelled.isPublishable)
    }

    func testJobDecodesFailedChecksAndLogEntries() throws {
        let json = JSONValue.object([
            "jobId": .string("job-1"),
            "moduleId": .string("digital.modula.example"),
            "state": .string("validation_failed"),
            "validation": .object([
                "passed": .bool(false),
                "checks": .array([
                    .object(["id": .string("signature"), "status": .string("failed"), "message": .string("Missing provenance"), "code": .string("SIGNATURE_MISSING")]),
                    .object(["id": .string("ownership"), "status": .string("passed"), "message": .string("ok")]),
                ]),
            ]),
            "logSummary": .array([
                .object(["sequence": .number(1), "at": .string("2026-11-07T21:00:00Z"), "level": .string("error"), "step": .string("validate"), "message": .string("signature missing")]),
            ]),
        ])
        let job = try BuilderJSON.job(from: json)
        XCTAssertEqual(job.status, .validationFailed)
        XCTAssertEqual(job.issues.count, 1)
        XCTAssertEqual(job.issues.first?.message, "Missing provenance")
        XCTAssertEqual(job.issues.first?.code, "SIGNATURE_MISSING")
        XCTAssertEqual(job.logs.first?.message, "signature missing")
        XCTAssertEqual(job.logs.first?.timestamp, "2026-11-07T21:00:00Z")
        XCTAssertFalse(job.isPublished)
        XCTAssertTrue(job.allowsValidation)
    }

    func testLogsPageDecodesEntries() {
        let json = JSONValue.object([
            "jobId": .string("job-1"),
            "entries": .array([
                .object(["sequence": .number(1), "at": .string("2026-11-07T21:00:00Z"), "level": .string("info"), "message": .string("created")]),
            ]),
            "nextAfter": .number(1),
        ])
        let logs = BuilderJSON.logs(from: json)
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual(logs[0].message, "created")
        XCTAssertEqual(logs[0].timestamp, "2026-11-07T21:00:00Z")
    }

    func testVersionsUseJobStateAndReleaseState() {
        let json = JSONValue.object([
            "versions": .array([
                .object([
                    "version": .string("1.0.2"),
                    "origin": .string("job"),
                    "jobId": .string("job-2"),
                    "jobState": .string("cancelled"),
                    "releaseTag": .string("v1.0.2"),
                ]),
                .object([
                    "version": .string("1.0.1"),
                    "origin": .string("registry"),
                    "releaseState": .string("published"),
                    "publishedAt": .string("2026-11-01T00:00:00Z"),
                ]),
                .object([
                    "version": .string("1.0.0"),
                    "origin": .string("registry"),
                    "releaseState": .string("verified"),
                ]),
            ]),
        ])
        let versions = BuilderJSON.versions(from: json)
        XCTAssertEqual(versions.count, 3)
        XCTAssertEqual(versions[0].status, .cancelled)
        XCTAssertFalse(versions[0].isPublished)
        XCTAssertEqual(versions[1].status, .published)
        XCTAssertTrue(versions[1].isPublished)
        XCTAssertEqual(versions[2].status, .unknown("verified"))
        XCTAssertFalse(versions[2].isPublished)
    }

    func testReadsPublisherConsoleCodeFromErrorEnvelope() {
        let body = Data(#"{"ok":false,"error":{"code":"CONFLICT","message":"Job is not resumable","requestId":"r1","retryable":false,"details":{"publisherConsoleCode":"RESUME_NOT_ALLOWED"}}}"#.utf8)
        let response = HTTPURLResponse(
            url: URL(string: "https://example.invalid/v1/publisher/release-jobs/job-1/resume")!,
            statusCode: 409,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        XCTAssertThrowsError(
            try GreenfieldClient.decodeEnvelope(body, response: response, method: "POST", path: "/v1/publisher/release-jobs/job-1/resume") as JSONValue
        ) { error in
            XCTAssertEqual(error as? APIError, .rejected(409, "RESUME_NOT_ALLOWED"))
        }
    }

    func testReleaseJobsListDecodesJobs() throws {
        let json = JSONValue.object([
            "jobs": .array([
                .object([
                    "jobId": .string("job-2"),
                    "moduleId": .string("digital.modula.example"),
                    "status": .string("cancelled"),
                    "version": .string("1.0.2"),
                ]),
            ]),
        ])
        let jobs = BuilderJSON.jobs(from: json)
        XCTAssertEqual(jobs.count, 1)
        XCTAssertEqual(jobs[0].status, .cancelled)
        XCTAssertFalse(jobs[0].isPublished)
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
                latestJobId: "job-1",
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
        client.jobResult = sampleJob(status: .readyForReview, raw: "ready_for_review")
        client.publishResult = sampleJob(status: .unknown("live"), raw: "live")
        let store = BuilderStore(client: client)
        store.job = client.jobResult
        await store.publish(permissionChangeAcknowledged: true)
        XCTAssertFalse(store.job?.isPublished == true)
        XCTAssertTrue(store.lastAction.contains("not shown as published"))
    }

    func testPublishRequiresAcknowledgementWhenReviewRequired() async {
        let client = MockBuilderClient()
        var job = sampleJob(status: .readyForReview, raw: "ready_for_review")
        job.permissionReviewRequired = true
        let store = BuilderStore(client: client)
        store.job = job
        await store.publish(permissionChangeAcknowledged: false)
        XCTAssertFalse(client.publishCalled)
        XCTAssertTrue(store.lastAction.contains("PERMISSION_EXPANSION_UNACKNOWLEDGED"))
        XCTAssertFalse(store.job?.isPublished == true)
    }

    func testInvalidJobStateDoesNotMarkJobConflicted() async {
        let client = MockBuilderClient()
        client.jobResult = sampleJob(status: .readyForReview, raw: "ready_for_review")
        client.publishError = APIError.rejected(409, "INVALID_JOB_STATE")
        let store = BuilderStore(client: client)
        store.job = client.jobResult
        await store.publish(permissionChangeAcknowledged: true)
        XCTAssertEqual(store.job?.status, .readyForReview)
        XCTAssertNotEqual(store.job?.status, .conflicted)
        XCTAssertFalse(store.job?.isPublished == true)
        XCTAssertTrue(store.lastAction.contains("INVALID_JOB_STATE"))
    }

    func testValidateIsRefusedFromSignatureVerified() async {
        let client = MockBuilderClient()
        let store = BuilderStore(client: client)
        store.job = sampleJob(status: .signatureVerified, raw: "signature_verified")
        await store.validate()
        XCTAssertFalse(client.validateCalled)
        XCTAssertTrue(store.lastAction.contains("signature verified"))
    }

    func testResumeIsRefusedUnlessCancelledOrActionAllows() async {
        let client = MockBuilderClient()
        let store = BuilderStore(client: client)
        store.job = sampleJob(status: .failed, raw: "failed")
        await store.resumeJob()
        XCTAssertFalse(client.resumeCalled)
        XCTAssertTrue(store.lastAction.contains("RESUME_NOT_ALLOWED"))
    }

    func testPublishIsRefusedUnlessReadyForReview() async {
        let client = MockBuilderClient()
        let store = BuilderStore(client: client)
        store.job = sampleJob(status: .validationFailed, raw: "validation_failed")
        await store.publish(permissionChangeAcknowledged: true)
        XCTAssertTrue(store.lastAction.contains("only after validation succeeds"))
        XCTAssertFalse(client.publishCalled)
    }

    func testConflictUpdatesCurrentJob() async {
        let client = MockBuilderClient()
        client.jobResult = sampleJob(status: .readyForReview, raw: "ready_for_review")
        client.publishError = APIError.rejected(409, "CONFLICT")
        let store = BuilderStore(client: client)
        store.job = client.jobResult
        await store.publish(permissionChangeAcknowledged: true)
        XCTAssertEqual(store.job?.status, .conflicted)
        XCTAssertEqual(store.session, .ready)
        XCTAssertFalse(store.job?.isPublished == true)
    }

    func testResumeDoesNotPublish() async {
        let client = MockBuilderClient()
        client.jobResult = sampleJob(status: .fetching, raw: "fetching")
        client.resumeResult = sampleJob(status: .fetching, raw: "fetching")
        let store = BuilderStore(client: client)
        store.job = sampleJob(status: .cancelled, raw: "cancelled")
        await store.resumeJob()
        XCTAssertTrue(client.resumeCalled)
        XCTAssertFalse(client.publishCalled)
        XCTAssertEqual(store.job?.status, .fetching)
        XCTAssertFalse(store.job?.isPublished == true)
        XCTAssertTrue(store.lastAction.contains("will not publish automatically"))
    }

    func testResumeToReadyForReviewDoesNotAutoPublish() async {
        let client = MockBuilderClient()
        client.jobResult = sampleJob(status: .readyForReview, raw: "ready_for_review")
        client.resumeResult = sampleJob(status: .readyForReview, raw: "ready_for_review")
        let store = BuilderStore(client: client)
        store.job = sampleJob(status: .cancelled, raw: "cancelled")
        await store.resumeJob()
        XCTAssertTrue(client.resumeCalled)
        XCTAssertFalse(client.publishCalled)
        XCTAssertEqual(store.job?.status, .readyForReview)
        XCTAssertFalse(store.job?.isPublished == true)
        XCTAssertTrue(store.job?.isPublishable == true)
    }

    func testReleaseHistoryUsesJobList() async {
        let client = MockBuilderClient()
        client.jobsResult = [sampleJob(status: .cancelled, raw: "cancelled")]
        let store = BuilderStore(client: client)
        await store.refresh(.releaseHistory("digital.modula.example"), signedIn: true)
        XCTAssertEqual(store.session, .ready)
        XCTAssertEqual(store.history.first?.jobId, "job-1")
        XCTAssertEqual(store.history.first?.status, .cancelled)
        XCTAssertFalse(store.history.first?.status?.isPublished == true)
    }
}

private func sampleJob(status: BuilderStatusKind, raw: String) -> BuilderReleaseJob {
    BuilderReleaseJob(
        jobId: "job-1",
        moduleId: "digital.modula.example",
        version: "1.0.1",
        identity: "digital.modula.example@1.0.1",
        permissions: ["notes:read"],
        packageDigest: "aaa",
        manifestDigest: "bbb",
        frontendDigest: "ccc",
        rawStatus: raw,
        status: status,
        sourceRepository: "modula-mod/example",
        sourceTag: "v1.0.1",
        sourceCommit: "abc123",
        issues: [],
        logs: [],
        canCancelJob: true,
        canResumeJob: status == .cancelled,
        materialPermissionChanges: false,
        signatureRawStatus: nil,
        permissionDiffSummary: nil,
        addedPermissions: [],
        removedPermissions: [],
        reviewNotes: nil,
        createdAt: nil,
        actions: nil,
        permissionReviewRequired: nil,
        permissionChangeAcknowledged: nil
    )
}

final class MockBuilderClient: BuilderPublishingClient, @unchecked Sendable {
    var modulesResult: [BuilderModuleSummary] = []
    var modulesError: Error?
    var jobResult: BuilderReleaseJob?
    var publishResult: BuilderReleaseJob?
    var publishError: Error?
    var publishCalled = false
    var resumeCalled = false
    var resumeResult: BuilderReleaseJob?
    var jobsResult: [BuilderReleaseJob] = []
    var validateCalled = false

    func modules() async throws -> [BuilderModuleSummary] {
        if let modulesError { throw modulesError }
        return modulesResult
    }

    func module(id: String) async throws -> BuilderModuleSummary {
        if let match = modulesResult.first(where: { $0.moduleId == id }) { return match }
        throw APIError.rejected(404, "NOT_FOUND")
    }

    func versions(moduleId: String) async throws -> [BuilderVersion] { [] }
    func githubReleases(moduleId: String) async throws -> [BuilderGitHubRelease] { [] }
    func jobs(moduleId: String) async throws -> [BuilderReleaseJob] { jobsResult }

    func job(id: String) async throws -> BuilderReleaseJob {
        if let jobResult { return jobResult }
        throw APIError.rejected(404, "NOT_FOUND")
    }

    func logs(jobId: String) async throws -> [BuilderLogLine] { [] }

    func createJob(_ request: BuilderCreateJobRequest) async throws -> BuilderReleaseJob {
        throw APIError.rejected(404, "NOT_FOUND")
    }

    func validate(jobId: String) async throws -> BuilderReleaseJob {
        validateCalled = true
        throw APIError.rejected(404, "NOT_FOUND")
    }

    func publish(jobId: String, permissionChangeAcknowledged: Bool) async throws -> BuilderReleaseJob {
        publishCalled = true
        if let publishError { throw publishError }
        if let publishResult { return publishResult }
        throw APIError.rejected(404, "NOT_FOUND")
    }

    func cancel(jobId: String) async throws -> BuilderReleaseJob? { nil }

    func resume(jobId: String) async throws -> BuilderReleaseJob? {
        resumeCalled = true
        return resumeResult
    }
}
