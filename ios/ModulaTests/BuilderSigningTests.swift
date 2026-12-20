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
}
