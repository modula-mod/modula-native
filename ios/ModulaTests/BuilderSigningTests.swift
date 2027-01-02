import XCTest
@testable import Modula

final class BuilderSigningTests: XCTestCase {
    private let packageDigest = String(repeating: "a", count: 64)
    private let approval = String(repeating: "b", count: 64)
    private let product = BuilderProduct(id: "example.tools.notes", publisher: "tools", name: "Notes",
                                         visibility: "PUBLIC", state: "ACTIVE")

    private func replacing(_ row: JSONValue, _ key: String, _ replacement: JSONValue) -> JSONValue {
        guard case var .object(values) = row else { return .null }
        values[key] = replacement
        return .object(values)
    }

    private func candidate(_ state: String) -> JSONValue {
        let identity: JSONValue = .object(["moduleId": .string(product.id), "publisherId": .string(product.publisher)])
        let preview: JSONValue = .object([
            "identity": identity, "permissions": .array([]), "commit": .string("commit"),
            "digests": .object(["package": .string(packageDigest)]), "releaseTag": .string("notes-v1")
        ])
        return .object([
            "moduleId": .string(product.id), "publisherId": .string(product.publisher),
            "jobId": .string("prj_00000000-0000-0000-0000-000000000001"),
            "releaseTag": .string("notes-v1"), "sourceRepository": .string("publisher/notes"),
            "state": .string(state), "version": .string("1.0.0"), "sourceCommit": .string("commit"),
            "artifactSha256": .string(packageDigest), "preview": preview,
            "validation": .object(["passed": .bool(true)]),
            "signature": .object(["state": .string("verified")]),
            "signing": .object([
                "approval": .object(["sha256": .string(approval)]),
                "receipt": .object(["provider": .string("VAULT_TRANSIT"), "approvalSha256": .string(approval),
                                    "grantId": .string("grant"), "productEpoch": .number(1),
                                    "verifiedAt": .string("2026-01-03T00:00:00.000Z")])
            ]),
            "actions": .object(["canValidate": .bool(true), "canRequestSigning": .bool(true), "canPublish": .bool(true)])
        ])
    }

    func testOnlyActiveBuildersSeeTheirOwnProducts() {
        let item: JSONValue = .object(["productId": .string(product.id), "publisherId": .string(product.publisher),
                                       "ownerAccountId": .string("me"), "state": .string("ACTIVE"),
                                       "visibility": .string("PUBLIC"), "displayName": .string("Notes")])
        let board: JSONValue = .object([
            "profile": .object(["accountId": .string("me"), "status": .string("ACTIVE")]),
            "programme": .object(["state": .string("ACTIVE")]),
            "products": .array([item, replacing(item, "ownerAccountId", .string("other")),
                                replacing(item, "productId", .string("../unsafe"))])
        ])
        XCTAssertEqual(BuilderProduct.owned(on: board, by: "me"), [product])
        XCTAssertNil(BuilderProduct.owned(on: board, by: "other"))
        XCTAssertNil(BuilderProduct.owned(on: replacing(board, "profile", .null), by: "me"))
        for state in ["PENDING", "SUSPENDED", "TERMINATED"] {
            XCTAssertNil(BuilderProduct.owned(on: replacing(board, "programme", .object(["state": .string(state)])), by: "me"))
            let profile = replacing(board["profile"] ?? .null, "status", .string(state))
            XCTAssertNil(BuilderProduct.owned(on: replacing(board, "profile", profile), by: "me"))
        }
    }

    func testTimeWindowPublisherProbationClosureAmbiguityAndSuspension() {
        let row: JSONValue = .object(["grantId": .string("grant"), "publisherId": .string(product.publisher),
                                      "state": .string("ACTIVE"), "grantKind": .string("STANDARD"), "closedAt": .null,
                                      "validFrom": .string("1970-01-01T00:00:01.000Z"),
                                      "validUntil": .string("1970-01-01T00:00:03.000Z")])
        let now = Date(timeIntervalSince1970: 1)
        XCTAssertEqual(product.grant(in: .array([row]), at: now), "grant")
        XCTAssertNil(product.grant(in: .array([row]), at: now.addingTimeInterval(-1)))
        XCTAssertNil(product.grant(in: .array([row]), at: now.addingTimeInterval(2)))
        XCTAssertNil(product.grant(in: .array([row, row]), at: now))
        for (field, value) in [("publisherId","other"), ("grantKind","PROBATIONARY"), ("state","SUSPENDED"),
                               ("state","REVOKED"), ("closedAt","closed"), ("validUntil","")] {
            XCTAssertNil(product.grant(in: .array([replacing(row, field, .string(value))]), at: now))
        }
    }

    func testOnlyNewCompleteReleaseTagsAreSelectable() {
        let row: JSONValue = .object(["valid": .bool(true), "draft": .bool(false), "hasProvenance": .bool(true),
                                      "existingJobId": .null, "repository": .string("publisher/notes"),
                                      "releaseTag": .string("notes-v1"), "packageAssetName": .string("notes.tgz")])
        XCTAssertNotNil(BuilderTag(row))
        XCTAssertNil(BuilderTag(replacing(row, "draft", .bool(true))))
        XCTAssertNil(BuilderTag(replacing(row, "existingJobId", .string("job"))))
        XCTAssertNil(BuilderTag(replacing(row, "hasProvenance", .bool(false))))
        XCTAssertNil(BuilderTag(replacing(row, "valid", .bool(false))))
        XCTAssertNil(BuilderTag(replacing(row, "packageAssetName", .null)))
    }

    func testStudioBetaRequiresTheBoundProductTagAndGrant() {
        let version = "1.0.0-beta.3"
        let tag = JSONValue.string(product.id + "-v" + version)
        for audience in ["BETA", "PRIVATE"] {
            let item = BuilderProduct(id: product.id, publisher: product.publisher, name: product.name,
                                      visibility: audience, state: "ACTIVE")
            for (state, step) in [("ready_for_signing", BuilderJob.Step.sign), ("ready_for_review", .publish)] {
                let row = replacing(candidate(state), "version", .string(version))
                XCTAssertNil(BuilderJob(row, for: item)?.next(for: item, grant: "grant"))
                let preview = replacing(row["preview"] ?? .null, "releaseTag", tag)
                let bound = replacing(replacing(row, "releaseTag", tag), "preview", preview)
                let job = BuilderJob(bound, for: item)
                XCTAssertEqual(job?.next(for: item, grant: "grant"), step)
                XCTAssertNil(job?.next(for: item, grant: nil))
                let changed = replacing(bound, "version", .string("1.0.0"))
                XCTAssertNil(BuilderJob(changed, for: item)?.next(for: item, grant: "grant"))
            }
        }
    }

    func testOnlyTheAllowedNextActionAppears() {
        for (state, action) in [("created", BuilderJob.Step.validate), ("ready_for_signing", .sign), ("ready_for_review", .publish)] {
            let row = candidate(state)
            XCTAssertEqual(BuilderJob(row, for: product)?.next(for: product, grant: "grant"), action)
            XCTAssertNil(BuilderJob(replacing(row, "actions", .null), for: product)?.next(for: product, grant: "grant"))
        }
        for state in ["awaiting_approval", "validating", "cancelled", "signing", "publishing", "published"] {
            XCTAssertNil(BuilderJob(candidate(state), for: product)?.next(for: product, grant: "grant"))
        }
    }

    func testChangedCandidateAndMissingApprovalFailClosed() throws {
        let row = candidate("ready_for_signing")
        let current = try XCTUnwrap(BuilderJob(row, for: product))
        XCTAssertNil(current.next(for: product, grant: nil))
        XCTAssertNil(BuilderJob(replacing(row, "jobId", .string("../sign")), for: product))
        XCTAssertNil(BuilderJob(replacing(row, "moduleId", .string("other")), for: product))
        XCTAssertNil(BuilderJob(replacing(row, "publisherId", .string("other")), for: product))
        for key in ["signing", "validation", "sourceCommit", "preview", "artifactSha256", "releaseTag"] {
            let changed = BuilderJob(replacing(row, key, .string(approval)), for: product)
            XCTAssertNotEqual(current, changed)
            XCTAssertNil(changed?.next(for: product, grant: "grant"))
        }
        XCTAssertNotEqual(current, BuilderJob(replacing(row, "revision", .number(2)), for: product))
    }

    func testPublishingNeedsVerifiedVaultReceiptForSameApproval() {
        let row = candidate("ready_for_review")
        for key in ["signature", "signing", "validation"] {
            XCTAssertNil(BuilderJob(replacing(row, key, .null), for: product)?.next(for: product, grant: "grant"))
        }
        let signing = row["signing"] ?? .null
        for (key, value) in [("approvalSha256", packageDigest), ("provider", "DISPOSABLE_TEST")] {
            let receipt = replacing(signing["receipt"] ?? .null, key, .string(value))
            let changed = replacing(row, "signing", replacing(signing, "receipt", receipt))
            XCTAssertNil(BuilderJob(changed, for: product)?.next(for: product, grant: "grant"))
        }
    }

    func testNativeWorkspaceUsesOnlyAllowlistedSigningDestinations() {
        let tools = StudioTool.allCases
        XCTAssertEqual(tools.count, 13)
        for tool in tools {
            let url = tool.consoleURL
            XCTAssertEqual(url.scheme, "https")
            XCTAssertEqual(url.host, tool == .verification ? "verify.modula.digital" : "sign.modula.digital")
            XCTAssertNil(url.user)
            XCTAssertNil(url.password)
            XCTAssertFalse(url.path.contains("/signing"))
            XCTAssertTrue(tool.visible(to: "modula.digital"))
        }
        XCTAssertEqual(StudioTool.verification.consoleURL.absoluteString, "https://verify.modula.digital/")
        for role in ["member", "modula.digital.example", "", "MUSE", "nicola", "modula.digital "] {
            XCTAssertFalse(StudioTool.verification.visible(to: role))
        }
        XCTAssertEqual(StudioTool.accounts.consoleURL.path, "/accounts")
        XCTAssertEqual(StudioTool.packages.consoleURL.query, "tab=packages")
        for role in ["member", "modula.digital.example", "", "MUSE "] {
            XCTAssertTrue(StudioTool.programme.visible(to: role))
            XCTAssertFalse(StudioTool.grants.visible(to: role))
            XCTAssertFalse(StudioTool.recovery.visible(to: role))
            XCTAssertFalse(StudioTool.accounts.visible(to: role))
            XCTAssertFalse(StudioTool.approval.visible(to: role))
        }
        XCTAssertTrue(StudioTool.approval.visible(to: "nicola"))
        XCTAssertFalse(StudioTool.grants.visible(to: "nicola"))
        XCTAssertTrue(StudioTool.builders.visible(to: "muse"))
        XCTAssertFalse(StudioTool.approval.visible(to: "muse"))
    }

    func testNativeInputRejectsPathAndRepositorySubstitution() throws {
        for value in ["../other", "x/y", "x?state=ACTIVE", "x#frag", "%2F", "", "a\\b"] {
            XCTAssertThrowsError(try StudioInput.id(value))
        }
        for value in ["https://github.com.evil.test/u/r", "https://x@github.com/u/r", "a/..", "u/r?ref=two", "u/r/tree/main"] {
            XCTAssertThrowsError(try StudioInput.repository(value))
        }
        XCTAssertEqual(try StudioInput.repository("https://github.com/example/repo.git"), "example/repo")
    }

    func testStudioGrantIsExplicitBoundedAndNeverSelfIssued() throws {
        func grant(_ target: String, _ elevated: Bool, _ probationary: Bool, _ reason: String = "Approved review") throws -> [String: JSONValue] {
            try StudioInput.grant(publisher: "publisher", account: target, actor: "actor",
                                  firstParty: elevated, probation: probationary, reason: reason)
        }
        XCTAssertThrowsError(try grant("Actor", true, false))
        XCTAssertThrowsError(try grant("recipient", true, true))
        XCTAssertThrowsError(try grant("recipient", false, false, " "))
        let body = try grant("recipient", false, true)
        XCTAssertEqual(body["probationary"], .bool(true))
        XCTAssertEqual(body["firstPartyAuthorized"], .bool(false))
        XCTAssertNil(body["validUntil"])
        XCTAssertNil(body["grantedByAccountId"])
    }

    func testApprovalUsesCandidateHashAndRequiresIndependentReview() throws {
        let jobID = "prj_00000000-0000-0000-0000-000000000001"
        let data = JSONValue.object([
            "job_id": .string(jobID), "publisher_id": .string("tools"), "module_id": .string(product.id),
            "created_by_account_id": .string("creator"), "source_commit": .string("abc"),
            "source_repository": .string("publisher/notes"), "release_tag": .string("v1"),
            "artifact_sha256": .string(packageDigest), "approval_candidate_sha256": .string(approval),
            "approval_sha256": .null, "approval_candidate_facts": .object(["version": .string("1.0")]),
            "permission_delta": .object([:]), "state": .string("awaiting_approval")
        ])
        let item = try StudioCandidate(data, job: jobID)
        XCTAssertThrowsError(try StudioCandidate(data, job: jobID + "0"))
        XCTAssertThrowsError(try item.approval(actor: "creator", reviewed: true, evidence: "ticket-123"))
        XCTAssertThrowsError(try item.approval(actor: "another", reviewed: false, evidence: "ticket-123"))
        XCTAssertThrowsError(try item.approval(actor: "another", reviewed: true, evidence: "bad\nref"))
        for key in ["permission_delta", "approval_candidate_facts", "source_commit", "approval_candidate_sha256", "artifact_sha256"] {
            let changed = try StudioCandidate(replacing(data, key, .null), job: jobID)
            XCTAssertFalse(changed.canApprove(actor: "another"))
        }
        let body = try item.approval(actor: "another", reviewed: true, evidence: "ticket-123")
        XCTAssertEqual(body["candidateSha256"], .string(approval))
        XCTAssertNotEqual(body["candidateSha256"], .string(packageDigest))
    }

    func testInstallInvitationHasSeparateLimitsAndCannotGrantSigning() throws {
        let now = Date(timeIntervalSince1970: 0)
        let invitation = try StudioInput.invitation(days: 1, limit: 3, release: "abc", now: now)
        XCTAssertEqual(invitation["expiresAt"]?.string, "1970-01-02T00:00:00Z")
        XCTAssertEqual(invitation["maxAccounts"], .number(3))
        XCTAssertEqual(invitation["maxUses"], .number(3))
        XCTAssertEqual(invitation["developerReleaseId"], .string("abc"))
        XCTAssertNil(invitation["firstPartyAuthorized"])
        for (days, limit) in [(0, 1), (91, 1), (1, 0), (1, 1001)] {
            XCTAssertThrowsError(try StudioInput.invitation(days: days, limit: limit, release: ""))
        }
    }

    func testStaleOrMalformedVaultStatusCannotLookCurrent() {
        let now = Date(timeIntervalSince1970: 200)
        let sample = JSONValue.object(["observedAt": .number(200000), "vault": .string("sealed"), "credential": .string("present")])
        XCTAssertTrue(StudioInput.freshHealth(sample, now: now))
        XCTAssertFalse(StudioInput.freshHealth(sample, now: now.addingTimeInterval(90)))
        XCTAssertFalse(StudioInput.freshHealth(sample, now: now.addingTimeInterval(-6)))
        XCTAssertFalse(StudioInput.freshHealth(replacing(sample, "credential", .null), now: now))
        XCTAssertFalse(StudioInput.freshHealth(replacing(sample, "vault", .string("online")), now: now))
    }

    func testManifestListRejectsDuplicatesMixedStandardsAndArchivesWithoutGzip() throws {
        let manifest = JSONValue.object([
            "schema": .string("modula.product.1.0"), "productStandard": .string("1.0"),
            "identity": .object(["id": .string("tools.clock"), "kind": .string("module"),
                                 "displayName": .string("Clock"), "version": .string("0.1.0")]),
            "source": .object(["provider": .string("github"), "repository": .string("team/clock")]),
            "publisher": .object(["id": .string("tools")]), "frontend": .object(["mode": .string("declarative")])
        ])
        let encoder = JSONEncoder()
        let valid = try StudioPackage.manifests(encoder.encode(manifest))
        XCTAssertEqual(valid.first?.repository, "team/clock")
        XCTAssertNil(valid.first?.archiveHash)
        let list = JSONValue.object(["schema": .string("modula.product-list.1"), "products": .array([manifest,manifest])])
        XCTAssertThrowsError(try StudioPackage.manifests(encoder.encode(list)))
        XCTAssertThrowsError(try StudioPackage.manifests(encoder.encode(replacing(manifest, "productStandard", .string("1.1")))))
        XCTAssertThrowsError(try StudioPackage.check(encoder.encode(manifest)))
        XCTAssertThrowsError(try StudioPackage.manifests(Data(repeating: 0, count: 524289)))
    }

    func testReceiptBoundToEarlierEpisodeCannotPublishAfterRenewal() {
        let row = candidate("ready_for_review")
        XCTAssertNil(BuilderJob(row, for: product)?.next(for: product, grant: "replacement"))
        let signing = row["signing"] ?? .null
        for key in ["productEpoch", "grantId"] {
            let receipt = replacing(signing["receipt"] ?? .null, key, .null)
            let changed = replacing(row, "signing", replacing(signing, "receipt", receipt))
            XCTAssertNil(BuilderJob(changed, for: product)?.next(for: product, grant: "grant"))
        }
    }

}

extension BuilderSigningTests {
    func testControlRequiresAllowedActionAndCurrentState() {
        let actions: JSONValue = .object(["canCancel": .bool(true), "canResume": .bool(true)])
        func job(_ state: String) -> BuilderJob? {
            BuilderJob(replacing(candidate(state), "actions", actions), for: product)
        }
        XCTAssertEqual(job("awaiting_approval")?.control, .cancel)
        XCTAssertEqual(job("cancelled")?.control, .resume)
        XCTAssertNil(job("published")?.control)
        XCTAssertNil(job("conflicted")?.control)
        XCTAssertNil(BuilderJob(candidate("signing"), for: product)?.control)
    }

    func testSidecarBindsOriginalFilenamesAndBytes() throws {
        let pack = Data([1, 2, 3])
        let provenance: JSONValue = .object([
            "productId": .string(product.id), "version": .string("1.0.0"), "repository": .string("owner/notes"),
            "releaseTag": .string("notes-v1"), "releaseCommit": .string(String(repeating: "2", count: 40)),
            "packageFile": .string("notes.tgz"), "packageChecksum": .string(WebGamePackage.digest(pack))
        ])
        func pair(_ data: Data, _ name: String, _ proof: JSONValue) throws -> StudioReleasePair {
            try StudioReleasePair(pack: data, filename: name, provenance: JSONEncoder().encode(proof),
                                  sidecar: "notes-v1.provenance.json")
        }
        let checked = try pair(pack, "notes.tgz", provenance)
        XCTAssertEqual(checked.product, product.id)
        XCTAssertThrowsError(try pair(pack, "copy.tgz", provenance))
        XCTAssertThrowsError(try pair(Data([1, 2, 4]), "notes.tgz", provenance))
        XCTAssertThrowsError(try pair(pack, "notes.tgz", replacing(provenance, "releaseTag", .string("notes-v2"))))
        XCTAssertThrowsError(try pair(pack, "notes.tgz", replacing(provenance, "moduleId", .string("spoof"))))
    }

    func testPlanAssetAndSourceArchiveMustEachMatchTheRelease() throws {
        let data = Data([1, 2, 3])
        let commit = String(repeating: "7", count: 40)
        let checksum = WebGamePackage.digest(data)
        let provenance: JSONValue = .object([
            "productId": .string(product.id), "version": .string("1.0.0"), "repository": .string("owner/notes"),
            "releaseTag": .string("notes-v1"), "releaseCommit": .string(commit),
            "packageFile": .string("notes.tgz"), "packageChecksum": .string(checksum)
        ])
        let pair = try StudioReleasePair(pack: data, filename: "notes.tgz", provenance: JSONEncoder().encode(provenance),
                                         sidecar: "notes-v1.provenance.json")
        let signature: JSONValue = .object(["algorithm": .string("Ed25519"), "keyId": .string("key"),
                                            "signature": .string(Data(repeating: 4, count: 64).base64EncodedString())])
        let root: JSONValue = .object(["releaseId": .string("r1"), "signature": signature,
            "artifact": .object(["sha256": .string(packageDigest), "compressedSizeBytes": .number(2)])])
        let asset: JSONValue = .object(["kind": .string("asset"), "immutable": .bool(true),
                                        "digest": .string(packageDigest), "size": .number(2)])
        let archive: JSONValue = .object(["kind": .string("module-package"), "immutable": .bool(true),
                                          "digest": .string(checksum), "size": .number(3)])
        let descriptor: JSONValue = .object([
            "moduleId": .string(product.id), "version": .string("1.0.0"), "releaseId": .string("r1"),
            "revoked": .bool(false), "packageDigest": .string(checksum), "signature": signature,
            "trust": .object(["verified": .bool(true), "publisherVerified": .bool(true),
                               "signerRevoked": .bool(false), "signatureState": .string("verified")]),
            "provenance": .object(["releaseTag": .string("notes-v1"), "commit": .string(commit), "repository": .string("owner/notes")]),
            "artifacts": .array([asset, archive])
        ])
        XCTAssertNoThrow(try pair.compare(descriptor, root: root))
        for entries in [[asset], [archive], [asset, archive, archive],
                        [asset, replacing(archive, "digest", .string(approval))],
                        [replacing(asset, "digest", .string(approval)), archive]] {
            XCTAssertThrowsError(try pair.compare(replacing(descriptor, "artifacts", .array(entries)), root: root))
        }
        XCTAssertThrowsError(try pair.compare(replacing(descriptor, "revoked", .bool(true)), root: root))
    }

    func testExportBoundToCurrentInstallationPermissionAndImmutableArtifact() throws {
        let item: JSONValue = .object([
            "moduleId": .string(product.id), "version": .string("1.0.0"), "installationId": .string("inst"),
            "status": .string("enabled"), "permissionReviewRequired": .bool(false)
        ])
        let artifact: JSONValue = .object([
            "kind": .string("module-package"), "digestAlgorithm": .string("sha256"), "digest": .string(packageDigest),
            "immutable": .bool(true), "access": .string("installation"), "size": .number(42)
        ])
        let trust: JSONValue = .object(["verified": .bool(true), "signerRevoked": .bool(false), "signatureState": .string("verified")])
        let row: JSONValue = .object([
            "releaseId": .string("release"), "moduleId": .string(product.id), "version": .string("1.0.0"),
            "revoked": .bool(false), "packageDigest": .string(packageDigest), "trust": trust,
            "signature": .object(["algorithm": .string("Ed25519"), "keyId": .string("key-1")]),
            "artifacts": .array([artifact])
        ])
        let descriptor: JSONValue = .object([
            "moduleId": .string(product.id), "enabled": .bool(true), "launchEligible": .bool(true),
            "installationId": .string("inst"), "currentRelease": row,
            "permissionReview": .object(["releaseId": .string("release"), "status": .string("approved")])
        ])
        let result = try StudioDownload(item, descriptor: descriptor)
        XCTAssertEqual(result.size, 42)
        XCTAssertEqual(result.name, product.id + "-1.0.0.tgz")
        for changed in [replacing(item, "installationId", .string("other")), replacing(item, "permissionReviewRequired", .bool(true))] {
            XCTAssertThrowsError(try StudioDownload(changed, descriptor: descriptor))
        }
        for changed in [
            replacing(row, "version", .string("1.0.1")), replacing(row, "revoked", .bool(true)),
            replacing(row, "trust", replacing(trust, "signerRevoked", .bool(true))),
            replacing(row, "artifacts", .array([artifact, artifact])),
            replacing(row, "artifacts", .array([replacing(artifact, "size", .number(1e25))])),
            replacing(row, "artifacts", .array([replacing(artifact, "immutable", .bool(false))])),
            replacing(row, "packageDigest", .string(approval))
        ] {
            XCTAssertThrowsError(try StudioDownload(item, descriptor: replacing(descriptor, "currentRelease", changed)))
        }
    }

    func testPlanRequiresLockDigestTrustAndClosedDependencyGraph() throws {
        let signature = Data(repeating: 3, count: 64).base64EncodedString()
        let root: JSONValue = .object([
            "schemaVersion": .string("modula.package.1"), "packageId": .string(product.id), "version": .string("1.0.0"),
            "releaseId": .string("release"), "platforms": .array([.string("ios"), .string("web")]),
            "dependencies": .array([]), "category": .string("module"), "requiredCapabilities": .array([]),
            "sharing": .string("account-private"), "minimumHostVersion": .string("1.0.0"),
            "artifact": .object(["sha256": .string(packageDigest), "compressedSizeBytes": .number(42),
                "installedSizeEstimateBytes": .number(100), "mediaType": .string("application/gzip"),
                "download": .object(["pathOrUrl": .string("/v1/registry/artifacts/" + packageDigest),
                                       "authorization": .string("bearer"), "range": .bool(true)])]),
            "signature": .object(["algorithm": .string("Ed25519"), "keyId": .string("key"),
                                   "signature": .string(signature), "statementDigest": .string(approval)]),
            "trust": .object(["verified": .bool(true), "publisherVerified": .bool(true), "revoked": .bool(false)])
        ])
        func plan(_ entry: JSONValue, hash: String? = nil, platform: String = "ios") throws -> StudioPlan {
            let lock: JSONValue = .object([
                "schemaVersion": .string("modula.package-lock.1"), "requested": .array([.string(product.id)]),
                "packages": .array([entry]), "aggregateCompressedBytes": .number(42),
                "aggregateInstalledEstimateBytes": .number(100), "newDownloadBytes": .number(42),
                "reusedArtifactDigests": .array([])
            ])
            let response: JSONValue = .object(["lock": lock, "lockSha256": .string(hash ?? CanonicalJSON.sha256Hex(lock))])
            return try StudioPlan(response, id: product.id, version: "1.0.0", platform: platform, host: "1.1.0")
        }
        XCTAssertEqual(try plan(root).compressed, 42)
        XCTAssertEqual(try plan(root, platform: "web").packages.count, 1)
        XCTAssertThrowsError(try plan(root, hash: approval))
        XCTAssertThrowsError(try plan(root, platform: "android"))
        XCTAssertThrowsError(try plan(replacing(root, "trust", .null)))
        XCTAssertThrowsError(try plan(replacing(root, "releaseId", .string("../unsafe"))))
        let missing: JSONValue = .object(["packageId": .string("unknown")])
        XCTAssertThrowsError(try plan(replacing(root, "dependencies", .array([missing]))))
    }

    func testStudioRecipeBuildsOnlyBoundedModulesAndPanels() throws {
        var recipe = StudioRecipe()
        XCTAssertThrowsError(try recipe.request(beta: false))
        recipe.title = "My trip"
        recipe.product = "digital.modula.trip"
        recipe.publisher = "modula"
        recipe.repository = "https://github.com/acme/trip"
        recipe.lines = " Pack  \n\nBuy tickets"
        XCTAssertEqual(recipe.rows, ["Pack", "Buy tickets"])
        XCTAssertEqual(try recipe.request(beta: false)["recipe"]?["repository"]?.string, "acme/trip")
        XCTAssertThrowsError(try recipe.request(beta: true))
        recipe.contact = "https://modula.digital"
        recipe.notes = "Adds a short travel checklist."
        recipe.kind = "panel"
        XCTAssertEqual(try recipe.request(beta: true)["recipe"]?["kind"]?.string, "panel")
        recipe.lines = Array(repeating: "Another row", count: 33).joined(separator: "\n")
        XCTAssertThrowsError(try recipe.request(beta: true))
        recipe.lines = "Pack"
        recipe.version = "1.0.0"
        XCTAssertThrowsError(try recipe.request(beta: false))
        recipe.version = "1.0.0-beta.1"
        recipe.kind = "extension"
        XCTAssertThrowsError(try recipe.request(beta: false))
    }

    func testDeviceRecipeIsPrivateAndKeepsBetaVersionSeparate() throws {
        for kind in ["module", "panel"] {
            var recipe = StudioRecipe(kind: kind, title: "Lunch", publisher: "tools", product: "example.tools.lunch",
                                      repository: "acme/lunch", version: "2.0.0-beta.3", lines: "Pack lunch",
                                      contact: "https://modula.digital", notes: "A checklist for a day trip.")
            recipe.deviceTest = true
            let body = try recipe.request(beta: false)
            XCTAssertEqual(body["beta"], .bool(false))
            XCTAssertEqual(body["recipe"]?["version"], .string("0.0.0"))
            XCTAssertEqual(body["recipe"]?["contact"], .string(""))
            XCTAssertEqual(body["recipe"]?["notes"], .string(""))
            XCTAssertThrowsError(try recipe.request(beta: true))
            recipe.deviceTest = false
            XCTAssertEqual(try recipe.request(beta: true)["recipe"]?["version"], .string("2.0.0-beta.3"))
            recipe.version = "0.0.0"
            XCTAssertThrowsError(try recipe.request(beta: true))
        }
    }

    func testReleasePackageHasOneUnambiguousRoot() throws {
        let contents = ["modula.product.json": Data([1]), "hashes.json": Data([2])]
        let wrapped = Dictionary(uniqueKeysWithValues: contents.map { ("package/" + $0.key, $0.value) })
        XCTAssertEqual(try StudioPackage.packageFiles(wrapped), contents)
        XCTAssertEqual(try StudioPackage.packageFiles(contents), contents)
        XCTAssertThrowsError(try StudioPackage.packageFiles(wrapped.merging(contents) { first, _ in first }))
    }

    func testBuildFromMainRequiresAnOwnedActiveVerifiedSource() throws {
        let item = BuilderProduct(id: "example.tools.notes", publisher: "tools", name: "Notes", visibility: "BETA", state: "ACTIVE")
        func detail(_ branch: String, _ verified: Bool) -> JSONValue {
            .object([
                "product": .object(["productId": .string(item.id), "ownerAccountId": .string("alice"),
                                    "publisherId": .string("tools"), "visibility": .string("BETA"), "state": .string("ACTIVE")]),
                "sources": .array([.object(["product_id": .string(item.id), "state": .string("ACTIVE"),
                                            "repository": .string("https://github.com/example/tools.git"), "default_branch": .string(branch),
                                            "signing_verified_at": verified ? .string("2026-01-01T00:00:00Z") : .null])])
            ])
        }
        let source = try StudioMainSource(detail("main", true), product: item, account: "alice")
        XCTAssertEqual(source.repositories, ["example/tools"])
        XCTAssertEqual(source.request(beta: true), ["mainProductId": .string(item.id), "beta": .bool(true)])
        XCTAssertThrowsError(try StudioMainSource(detail("main", false), product: item, account: "alice"))
        XCTAssertThrowsError(try StudioMainSource(detail("feature", true), product: item, account: "alice"))
        XCTAssertThrowsError(try StudioMainSource(detail("main", true), product: item, account: "other"))
        XCTAssertThrowsError(try StudioMainSource(detail("main", true), product: product, account: "alice"))
        XCTAssertThrowsError(try StudioMainBuild(.object([:]), source: source, beta: true))
    }

    func testStudioCreatorRefusesMissingArchiveAndUnboundReview() {
        let row: JSONValue = .object(["archive": .string(Data("invalid".utf8).base64EncodedString())])
        XCTAssertThrowsError(try StudioBuild(row, recipe: StudioRecipe(), beta: true, actor: "alice"))
        XCTAssertThrowsError(try StudioBuild(row, recipe: StudioRecipe(), beta: false, actor: ""))
    }

    func testBoardActivityIsAccountBoundAndRejectsBadCounts() throws {
        let counts: JSONValue = .object(["builds": .number(2), "releases": .number(1),
                                         "pendingReviews": .number(3), "testers": .number(4)])
        let board: JSONValue = .object([
            "profile": .object(["accountId": .string("me"), "status": .string("ACTIVE")]),
            "programme": .object(["state": .string("ACTIVE")]),
            "products": .array([]), "counts": counts
        ])
        let summary = try XCTUnwrap(StudioOverview(board, account: "me"))
        XCTAssertEqual([summary.builds, summary.releases, summary.reviews, summary.testers], [2, 1, 3, 4])
        XCTAssertNil(StudioOverview(board, account: "other"))
        XCTAssertNil(StudioOverview(replacing(board, "programme", .null), account: "me"))
        for bad in [JSONValue.null, .number(-1), .number(1.2), .number(1e40), .string("7")] {
            let changed = replacing(board, "counts", replacing(counts, "testers", bad))
            XCTAssertNil(StudioOverview(changed, account: "me"))
        }
    }

    func testProductSearchFindsIDPublisherNameAndState() {
        let other = BuilderProduct(id: "example.clock", publisher: "studio", name: "Clock", visibility: "BETA", state: "DRAFT")
        let owned = [product, other]
        for term in ["Example.Cl", "clock", "  StUdio ", "beta", "draft"] {
            XCTAssertEqual(StudioOverview.filter(owned, search: term), [other])
        }
        XCTAssertEqual(StudioOverview.filter(owned, search: " "), owned)
        XCTAssertEqual(StudioOverview.filter(owned, search: "missing"), [])
    }

    private func localProduct(settings: Bool) -> JSONValue {
        let required = JSONValue.array(settings ? [.string("settings.own@1")] : [])
        let rn: JSONValue = .object([
            "kind": .string("panel"), "collections": .array([]),
            "capabilities": .object(["required": required, "optional": .array([])])
        ])
        return .object([
            "identity": .object(["kind": .string("panel"), "status": .string("development"),
                                 "visibility": .string("private"), "version": .string("3.0.0")]),
            "release": .object(["channel": .string("development")]),
            "frontend": .object(["reactNative": rn]),
            "network": .object(["class": .string("none")]),
            "backend": .object(["mode": .string("none")]), "permissions": .array([]),
            "capabilities": .object(["requires": required, "requests": .array([]), "provides": .array([])])
        ])
    }

    func testPrivateCopyMustMatchBothCapabilityListsAndExcludeRemoteWork() {
        for settings in [false, true] {
            let root = localProduct(settings: settings)
            XCTAssertTrue(StudioReleaseReadiness.frontendOnly(root, settings: settings))
            XCTAssertFalse(StudioReleaseReadiness.frontendOnly(root, settings: !settings))
            let mixed = replacing(root, "frontend", localProduct(settings: !settings)["frontend"] ?? .null)
            let permission: JSONValue = .array([.string("records.write")])
            for denied in [mixed, replacing(root, "network", .object(["class": .string("outbound")])),
                           replacing(root, "permissions", permission), replacing(root, "jobs", permission),
                           replacing(root, "backend", .null), replacing(root, "distribution", .object([:]))] {
                XCTAssertFalse(StudioReleaseReadiness.frontendOnly(denied, settings: settings))
            }
        }
    }

    func testBetaReportRequiresHashedFinalArtAndScreenshot() {
        let root = localProduct(settings: true)
        let draft = StudioReleaseReadiness(root, files: [:])
        XCTAssertTrue(draft.privateDevelopment)
        XCTAssertTrue(draft.needsSettings)
        XCTAssertEqual(draft.issues, StudioReleaseReadiness.Issue.allCases)
        let bytes = Data("example".utf8)
        func asset(_ role: String) -> JSONValue {
            .object(["role": .string("product." + role), "path": .string("assets/" + role),
                     "sha256": .string(WebGamePackage.digest(bytes))])
        }
        let art: JSONValue = .object(["icon": asset("icon"), "cover": asset("cover"),
                                      "screenshots": .array([asset("screenshot")])])
        let withArt = replacing(root, "presentation", art)
        var files = ["assets/icon": bytes, "assets/cover": bytes, "assets/screenshot": bytes]
        let report = StudioReleaseReadiness(withArt, files: files)
        XCTAssertFalse(report.issues.contains(.artwork))
        XCTAssertFalse(report.issues.contains(.screenshot))
        files["assets/screenshot"] = Data("changed".utf8)
        XCTAssertTrue(StudioReleaseReadiness(withArt, files: files).issues.contains(.screenshot))
        let placeholder = replacing(art, "icon", replacing(asset("icon"), "developmentAsset", .bool(true)))
        XCTAssertTrue(StudioReleaseReadiness(replacing(root, "presentation", placeholder), files: files).issues.contains(.artwork))
    }

    func testWebsiteSectionsHaveMatchingLabelsOrderAndAccountPermissions() {
        let founder = StudioTool.sections(for: "modula.digital")
        XCTAssertEqual(founder.map(\.label), [
            "Overview", "Builder Programme", "My publishing", "Packages", "Install codes",
            "Accounts", "Builder governance", "Signing grants", "Release approval", "Vault recovery", "Identity verification", "Security"
        ])
        XCTAssertTrue(founder.allSatisfy { !$0.hint.isEmpty })
        let common: [StudioTool] = [.overview, .programme, .publishing, .packages, .codes, .security]
        XCTAssertEqual(StudioTool.sections(for: "builder"), common)
        XCTAssertEqual(StudioTool.sections(for: "nicola"), common.dropLast() + [.approval, .security])
        XCTAssertEqual(StudioTool.sections(for: "muse"), common.dropLast() + [.builders, .grants, .security])
        XCTAssertEqual(StudioTool.shortcuts(for: "modula.digital").first, .accounts)
        for actor in ["modula.digital", "muse", "builder", "nicola"] {
            let links = StudioTool.shortcuts(for: actor)
            XCTAssertEqual(Set(links), Set(StudioTool.sections(for: actor)).subtracting([.overview, .publishing]))
            XCTAssertEqual(Set(links).count, links.count)
        }
    }

    func testOverviewRoutesToFirstMissingPrerequisiteAndRejectsChangedAccounts() throws {
        var board: JSONValue = .object(["profile": .null, "programme": .null, "counts": .object(["products": .number(0)])])
        func summary() throws -> StudioActivity { try StudioActivity(board, account: "me") }
        XCTAssertEqual(try summary().next, "Create your developer profile")
        board = replacing(board, "profile", .object(["accountId": .string("me"), "status": .string("SUSPENDED")]))
        XCTAssertEqual(try summary().next, "Review your profile status")
        board = replacing(board, "profile", .object(["accountId": .string("me"), "status": .string("ACTIVE")]))
        XCTAssertEqual(try summary().next, "Join the Builder Programme")
        board = replacing(board, "programme", .object(["state": .string("PENDING")]))
        XCTAssertEqual(try summary().destination, .programme)
        board = replacing(board, "programme", .object(["state": .string("ACTIVE")]))
        XCTAssertEqual(try summary().destination, .publishing)
        XCTAssertEqual(try summary().next, "Create your first product")
        board = replacing(board, "counts", .object(["products": .number(7), "builds": .number(-1),
                                                  "pendingReviews": .number(0.5), "releases": .number(12)]))
        let ready = try summary()
        XCTAssertEqual(ready.next, "Manage products and releases")
        XCTAssertEqual(ready.products, 7)
        XCTAssertEqual(ready.releases, 12)
        XCTAssertNil(ready.pendingReviews)
        XCTAssertNil(ready.builds)
        XCTAssertThrowsError(try StudioActivity(board, account: "other"))
        board = replacing(board, "programme", .object(["state": .string("ACTIVE"), "accountId": .string("other")]))
        XCTAssertThrowsError(try summary())
        XCTAssertThrowsError(try StudioActivity(.null, account: ""))
    }

    func testGuidePreservesStepNumbersAndDoesNotGrantAccessByRoleFilter() {
        XCTAssertEqual(StudioGuide.Kind.allCases.map(\.rawValue), ["React Native", "Module", "Panel", "Game", "Other"])
        XCTAssertTrue(StudioGuide.Kind.allCases.allSatisfy { !$0.detail.isEmpty })
        XCTAssertEqual(StudioGuide.steps(role: .all, query: "").map(\.id), Array(1...32))
        XCTAssertEqual(StudioGuide.steps(role: .founder, query: "identity applications").map(\.tool), [.verification])
        XCTAssertEqual(StudioGuide.steps(role: .tester, query: "").map(\.id), [1, 12, 29, 30, 31])
        XCTAssertEqual(StudioGuide.steps(role: .approver, query: " CANDIDATE ").map(\.id), [23])
        XCTAssertEqual(StudioGuide.steps(role: .founder, query: "vault").map(\.tool), [.recovery])
        XCTAssertFalse(StudioGuide.steps(role: .founder, query: "vault").contains { $0.tool.visible(to: "builder") })
        XCTAssertTrue(StudioGuide.steps(role: .tester, query: "grant operator").isEmpty)
        let added = StudioGuide.all.filter { [8, 9, 17, 18, 19].contains($0.id) }
        XCTAssertEqual(added.map(\.title), [
            "Create a module or panel", "Choose who can install", "Build directly from main",
            "Submit a beta from main", "Submit a Studio beta",
        ])
        XCTAssertTrue(added.allSatisfy { $0.role == .builder && $0.tool == .publishing })
        XCTAssertEqual(StudioGuide.all.filter(\.offersLocalImport).map(\.title), ["Try a private iOS build"])
        XCTAssertTrue(StudioGuide.steps(role: .builder, query: "from main").contains { $0.id == 17 })
        XCTAssertTrue(StudioGuide.all.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty && !$0.action.isEmpty })
    }

    func testAccountGrantAndPublisherHistoryUseMatchingEpisodesAndDenyStaleChanges() throws {
        let deadline = "2026-12-28T01:02:03.000Z"
        let one: JSONValue = .object(["grantId": .string("grant-01"), "publisherId": .string("tools"),
            "state": .string("ACTIVE"), "firstPartyAuthorized": .bool(true), "kind": .string("STANDARD"),
            "validUntil": .string(deadline)])
        let many: JSONValue = .object(["grant_id": .string("grant-01"), "publisher_id": .string("tools"),
            "account_id": .string("alice"), "grant_kind": .string("STANDARD"), "state": .string("ACTIVE"),
            "first_party_authorized": .bool(true), "valid_until": .string(deadline), "closed_at": .null])
        let record = try XCTUnwrap(StudioGrantRecord(one, source: .account("alice")))
        let end = try XCTUnwrap(record.expiry)
        let before = end.addingTimeInterval(-1)
        XCTAssertEqual(record, StudioGrantRecord(many, source: .publisher("tools")))
        XCTAssertNotEqual(record, StudioGrantRecord(one, source: .account("bob")))
        XCTAssertNotEqual(record, StudioGrantRecord(replacing(one, "grantId", .string("grant-02")), source: .account("alice")))
        XCTAssertNil(StudioGrantRecord(many, source: .publisher("another")))
        XCTAssertNil(StudioGrantRecord(replacing(one, "grantId", .string("../invalid")), source: .account("alice")))
        XCTAssertEqual(record.transitions(actor: "grantor", at: before), [.suspend, .revoke])
        XCTAssertEqual(record.transitions(actor: "ALICE", at: before), [])
        XCTAssertEqual(record.transitions(actor: "grantor", at: end), [])
        XCTAssertTrue(record.matches("  EXpIRED ", at: end))
        XCTAssertTrue(record.matches("grant-01", at: end))
        XCTAssertFalse(record.matches("alice2", at: end))
        let suspended = try XCTUnwrap(StudioGrantRecord(replacing(one, "state", .string("SUSPENDED")), source: .account("alice")))
        XCTAssertEqual(suspended.transitions(actor: "grantor", at: before), [.resume, .revoke])
        XCTAssertEqual(suspended.transitions(actor: "grantor", at: end), [])
        for state in ["REVOKED", "CLOSED", "EXPIRED", "unknown"] {
            let row = try XCTUnwrap(StudioGrantRecord(replacing(one, "state", .string(state)), source: .account("alice")))
            XCTAssertTrue(row.transitions(actor: "grantor", at: before).isEmpty)
        }
        let closed = try XCTUnwrap(StudioGrantRecord(replacing(many, "closed_at", .string(deadline)), source: .publisher("tools")))
        XCTAssertEqual(closed.status(at: before), "CLOSED")
        let malformed = try XCTUnwrap(StudioGrantRecord(replacing(one, "validUntil", .null), source: .account("alice")))
        XCTAssertTrue(malformed.transitions(actor: "grantor", at: before).isEmpty)
    }

    func testInventorySearchShowsOnlyTheSelectedAccountsReturnedFields() {
        XCTAssertEqual(StudioAccountTab.allCases.map(\.rawValue), ["Profile", "Membership", "Publisher access", "Signing grants", "Inventory"])
        let result: JSONValue = .object([
            "products": .array([.object(["displayName": .string("Clock"), "publisherId": .string("example.tools")])]),
            "installedModules": .array([.object(["moduleId": .string("clock"), "status": .string("ENABLED")])]),
            "modulePermissions": .array([.object(["moduleId": .string("clock"), "required": .bool(true), "permission": .string("storage")])]),
            "entitlements": .array([.object(["productId": .string("clock"), "capabilities": .array([.string("extra.zones")])])]),
            "organisations": .array([.object(["displayName": .string("Builders"), "role": .string("OWNER")])])
        ])
        XCTAssertEqual(StudioInventory.products.entries(in: result, query: "TOOLS").first?.name, "Clock")
        XCTAssertEqual(StudioInventory.installedModules.entries(in: result, query: "enabled").count, 1)
        XCTAssertEqual(StudioInventory.modulePermissions.entries(in: result, query: "REQUIRED").count, 1)
        XCTAssertTrue(StudioInventory.modulePermissions.entries(in: result, query: "optional").isEmpty)
        XCTAssertEqual(StudioInventory.organisations.entries(in: result, query: " owner ").count, 1)
        XCTAssertEqual(StudioInventory.entitlements.entries(in: result, query: "zones").count, 1)
        XCTAssertTrue(StudioInventory.allCases.allSatisfy { $0.entries(in: .null, query: "").isEmpty })
    }

    func testRunnerGuidanceRequiresRecentEvidenceAndNeverConfusesAFileWithVerification() {
        let now = Date(timeIntervalSince1970: 12345)
        func advice(_ status: String, _ credential: String = "present", age: Double = 0) -> StudioRunnerAdvice {
            StudioRunnerAdvice(sample: .object(["observedAt": .number(12345000 - age), "vault": .string(status),
                                                 "credential": .string(credential)]), at: now)
        }
        XCTAssertEqual(advice("active"), .ready)
        XCTAssertTrue(StudioRunnerAdvice.ready.guidance.contains("receipt"))
        XCTAssertEqual(advice("active", "unavailable"), .credential)
        XCTAssertEqual(advice("sealed"), .sealed)
        XCTAssertEqual(advice("standby"), .unavailable)
        XCTAssertEqual(advice("uninitialized"), .uninitialized)
        XCTAssertEqual(advice("active", age: 90000), .stale)
        XCTAssertEqual(advice("active", age: 0.1), .stale)
        XCTAssertEqual(StudioRunnerAdvice(sample: nil, at: now), .stale)
    }

    func testOpenJobChecksExactPublisherProductAndIdentity() {
        let row = candidate("awaiting_approval")
        let id = row.studioText("jobId")
        XCTAssertEqual(StudioOwnedJob(row, id: id, products: [product])?.job.id, id)
        XCTAssertNil(StudioOwnedJob(row, id: id, products: []))
        XCTAssertNil(StudioOwnedJob(row, id: id + "a", products: [product]))
        XCTAssertNil(StudioOwnedJob(replacing(row, "moduleId", .string("other")), id: id, products: [product]))
        XCTAssertNil(StudioOwnedJob(replacing(row, "publisherId", .string("other")), id: id, products: [product]))
        XCTAssertNil(StudioOwnedJob(row, id: id, products: [product, product]))
    }

    func testManualReleaseReferenceHonoursRegisteredReleaseChecksAndReservedTags() throws {
        for tag in ["", "modula-main-123", "MODULA-MAIN-test", "x..y", "/escape", "tag?draft=true"] {
            XCTAssertNil(StudioReleaseReference("tools/clock", tag: tag))
        }
        XCTAssertNil(StudioReleaseReference("https://elsewhere.test/tools/clock", tag: "v1"))
        let reference = try XCTUnwrap(StudioReleaseReference("tools/clock", tag: "v1"))
        let row: JSONValue = .object(["repository": .string("Tools/Clock"), "releaseTag": .string("v1"),
            "valid": .bool(true), "hasProvenance": .bool(true), "draft": .bool(false),
            "existingJobId": .null, "packageAssetName": .string("clock.tgz")])
        XCTAssertEqual(try reference.check([row])?.tag, "v1")
        XCTAssertNil(try reference.check([]))
        XCTAssertThrowsError(try reference.check([row, row]))
        XCTAssertThrowsError(try reference.check([replacing(row, "draft", .bool(true))]))
        XCTAssertThrowsError(try reference.check([replacing(row, "existingJobId", .string("prj_test"))]))
        XCTAssertThrowsError(try reference.check([replacing(row, "hasProvenance", .bool(false))]))
    }


    func testPreflightChecksTheSelectedPublisherSourceAndFirstPartyScope() throws {
        let publisher: JSONValue = .object([
            "publisherId": .string(product.publisher), "trustLevel": .string("firstParty"),
            "status": .string("verified"), "verificationStatus": .string("verified"),
            "namespaces": .array([.object(["namespace": .string("example.tools"), "verified": .bool(true)])])
        ])
        let source: JSONValue = .object(["state": .string("ACTIVE"), "provider": .string("github"),
            "product_id": .string(product.id), "repository": .string("Tools/Notes"),
            "signing_verified_at": .string("2026-12-01T00:00:00Z")])
        let detail: JSONValue = .object(["product": .object(["publisherId": .string(product.publisher),
            "ownerAccountId": .string("me"), "state": .string(product.state), "productId": .string(product.id)]),
            "sources": .array([source])])
        let grant: JSONValue = .object(["grantId": .string("one"), "publisherId": .string(product.publisher),
            "state": .string("ACTIVE"), "grantKind": .string("STANDARD"), "closedAt": .null,
            "firstPartyAuthorized": .bool(true), "validFrom": .string("1970-01-01T00:00:01.000Z"),
            "validUntil": .string("1970-01-01T00:00:03.000Z")])
        let now = Date(timeIntervalSince1970: 2)
        func snapshot(owner: JSONValue, grants: JSONValue, detail: JSONValue) throws -> StudioSigningChecks {
            try StudioSigningChecks(product: product, account: "me", publishers: .array([owner]), detail: detail, grants: grants)
        }
        let current = try snapshot(owner: publisher, grants: .array([grant]), detail: detail)
        XCTAssertTrue(current.issues(repository: "tools/notes", now: now).isEmpty)
        XCTAssertEqual(current.issues(repository: "tools/notes", now: now.addingTimeInterval(1)).count, 1)
        XCTAssertEqual(current.issues(repository: "other/notes", now: now).count, 1)
        let ordinary = replacing(grant, "firstPartyAuthorized", .bool(false))
        let missing = try snapshot(owner: replacing(publisher, "namespaces", .array([])), grants: .array([ordinary]),
                                   detail: replacing(detail, "sources", .array([replacing(source, "product_id", .string("wrong"))])))
        XCTAssertEqual(missing.issues(repository: "tools/notes", now: now).count, 3)
        XCTAssertThrowsError(try StudioSigningChecks(product: product, account: "other", publishers: .array([publisher]),
                                                    detail: detail, grants: .array([grant])))
    }
}

extension BuilderSigningTests {
    private func reviewFixture(_ state: String = "pending", own: Bool = false) -> JSONValue {
        .object([
            "applicationId": .string("application-test-1"), "handle": .string("person.test"),
            "type": .string("person"), "state": .string(state), "revision": .number(2),
            "selfApplication": .bool(own), "updatedAt": .string("2027-01-02T10:00:00Z"),
            "statement": .string("A statement"), "documentCollection": .object(["enabled": .bool(false)])
        ])
    }

    func testReviewQueueRejectsMalformedRowsCyclesAndMismatchedDetails() throws {
        let row = reviewFixture()
        let applicant = try StudioReview(row)
        let page: JSONValue = .object(["applications": .array([row]), "nextCursor": .string("page_2")])
        XCTAssertEqual(try StudioReview.Page(page, state: .pending, visited: []).items, [applicant])
        XCTAssertThrowsError(try StudioReview.Page(page, state: .paused, visited: []))
        XCTAssertThrowsError(try StudioReview.Page(page, state: nil, visited: ["page_2"]))
        XCTAssertThrowsError(try StudioReview.Page(replacing(page, "applications", .array([row, row])), state: nil, visited: []))
        XCTAssertThrowsError(try StudioReview(replacing(row, "revision", .number(1.5))))
        XCTAssertThrowsError(try StudioReview(replacing(row, "applicationId", .string("../invalid/path"))))
        XCTAssertThrowsError(try StudioReview(replacing(row, "selfApplication", .null)))
        for stale in [replacing(row, "revision", .number(3)), replacing(row, "handle", .string("other")),
                      replacing(row, "applicationId", .string("application-test-2"))] {
            XCTAssertThrowsError(try StudioReview.Detail(.object(["application": stale, "history": .array([])]), selected: applicant))
        }
    }

    func testVerificationReviewRequiresExplicitSelfConfirmationReasonAndCurrentRevision() throws {
        let row = reviewFixture("under_review", own: true)
        let applicant = try StudioReview(row)
        func detail(_ raw: JSONValue) throws -> StudioReview.Detail {
            try StudioReview.Detail(.object(["application": raw, "history": .array([])]), selected: applicant)
        }
        let view = try detail(row)
        XCTAssertThrowsError(try view.body(for: .approve, reason: "", confirmOwn: false, dueAt: nil))
        XCTAssertThrowsError(try view.body(for: .deny, reason: " ", confirmOwn: true, dueAt: nil))
        XCTAssertThrowsError(try view.body(for: .revoke, reason: "test", confirmOwn: true, dueAt: nil))
        XCTAssertThrowsError(try view.body(for: .approve, reason: "", confirmOwn: true, dueAt: .distantPast))
        XCTAssertThrowsError(try view.body(for: .deny, reason: String(repeating: "😀", count: 501), confirmOwn: true, dueAt: nil))
        XCTAssertEqual(try view.body(for: .deny, reason: " Test ", confirmOwn: true, dueAt: nil),
                       ["expectedRevision": .number(2), "action": .string("deny"), "reason": .string("Test")])
        for doc in [JSONValue.null, .object(["enabled": .bool(true)])] {
            let restricted = try detail(replacing(row, "documentCollection", doc))
            XCTAssertThrowsError(try restricted.body(for: .approve, reason: "", confirmOwn: true, dueAt: nil))
        }
        let verified = replacing(row, "state", .string("verified"))
        XCTAssertFalse(view.confirms(.object(["application": verified]), decision: .approve))
        let updated = replacing(verified, "revision", .number(3))
        XCTAssertFalse(view.confirms(.object(["application": updated]), decision: .deny))
        XCTAssertTrue(view.confirms(.object(["application": updated]), decision: .approve))
        XCTAssertFalse(view.confirms(.object(["application": replacing(updated, "applicationId", .string("application-test-2"))]), decision: .approve))
    }

    func testIdentityReviewKeepsItsOwnStateMachineAndRedactsPrivateIdentifiers() throws {
        let roles: [(String, [StudioReview.Decision])] = [
            ("pending", [.start, .deny]), ("under_review", [.approve, .deny, .pause]),
            ("verified", [.pause, .revoke]), ("paused", [.resume, .reopen, .revoke]), ("denied", []), ("revoked", [])
        ]
        for (state, choices) in roles { XCTAssertEqual(try StudioReview(reviewFixture(state)).decisions, choices) }
        XCTAssertEqual(GreenfieldClient.diagnosticPath(StudioReview.path + "/private-application/transitions"), StudioReview.path)
        XCTAssertEqual(GreenfieldClient.diagnosticPath(StudioReview.path + "?cursor=private"), StudioReview.path)
    }
}

/// Dedicated ephemeral transport. A refusal or a dropped response must never
/// result in an automatic second decision, even if the session can refresh.
private final class StudioReviewTransport: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var counts: [String: Int] = [:]
    static func count(_ host: String) -> Int { lock.withLock { counts[host] ?? 0 } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, let host = url.host else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let status: Int
        let payload: String
        switch (request.httpMethod, url.path) {
        case ("POST", "/v1/sessions"), ("POST", "/v1/sessions/refresh"):
            let expires = Date.now.addingTimeInterval(900).ISO8601Format()
            let refresh = Date.now.addingTimeInterval(86400).ISO8601Format()
            status = 200
            payload = #"{"ok":true,"data":{"accessToken":"fixture","refreshToken":"fixture","sessionId":"fixture","accessExpiresAt":"\#(expires)","refreshExpiresAt":"\#(refresh)"}}"#
        case ("GET", "/v1/accounts/me"):
            status = 200
            payload = #"{"ok":true,"data":{"accountId":"fixture-id","primaryHandle":"fixture","status":"active"}}"#
        case ("DELETE", "/v1/sessions/current"):
            status = 200
            payload = #"{"ok":true,"data":{}}"#
        case ("POST", "/v1/admin/verification/applications/fixture-review-1/transitions"):
            Self.lock.withLock { Self.counts[host, default: 0] += 1 }
            status = 401
            payload = #"{"ok":false,"error":{"code":"UNAUTHENTICATED","message":"Rejected"}}"#
        case ("POST", "/v1/admin/verification/applications/fixture-review-2/transitions"):
            Self.lock.withLock { Self.counts[host, default: 0] += 1 }
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        default:
            status = 404
            payload = "{}"
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

extension BuilderSigningTests {
    @MainActor
    func testVerificationWriteDoesNotReplayOrCrossSessionGenerations() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StudioReviewTransport.self]
        let host = "review-\(UUID().uuidString.lowercased()).modula.test"
        let client = GreenfieldClient(baseURL: URL(string: "https://\(host)")!, transport: URLSession(configuration: config))
        _ = try await client.signIn(email: "reviewer@example.invalid", password: "fixture")
        let current = await client.currentAccountBinding()
        let binding = try XCTUnwrap(current)
        let fields: JSONValue = .object(["action": .string("start_review"), "expectedRevision": .number(1)])
        for index in 1...2 {
            do {
                _ = try await client.submitVerificationReview(applicationID: "fixture-review-\(index)",
                    body: fields, expectedAccount: binding)
                XCTFail("No confirmation was returned")
            } catch {
                XCTAssertEqual(StudioReviewTransport.count(host), index)
            }
        }
        try await client.signOut()
        _ = try await client.signIn(email: "reviewer@example.invalid", password: "fixture")
        do {
            _ = try await client.submitVerificationReview(applicationID: "fixture-review-1", body: fields, expectedAccount: binding)
            XCTFail("An earlier sign-in cannot authorize a decision")
        } catch {
            XCTAssertEqual(StudioReviewTransport.count(host), 2)
        }
        try await client.signOut()
    }
}
