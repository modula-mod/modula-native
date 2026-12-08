import XCTest
@testable import Modula

/// P19 Verification tiers + Trusted Verifiers: badge decoding, application /
/// appeal parsing, and the paid-tier boundary (no billing flow exists).
@MainActor
final class VerificationTests: XCTestCase {

    // MARK: - Routes

    func testVerificationRoutesMatchTheServerContract() {
        XCTAssertEqual(VerificationAPI.me, "/v1/me/verification")
        XCTAssertEqual(VerificationAPI.applications, "/v1/me/verification/applications")
        XCTAssertEqual(
            VerificationAPI.appeals(applicationId: "app-1"),
            "/v1/me/verification/applications/app-1/appeals"
        )
        // Verification is never a purchase and never touches the admin surface.
        XCTAssertFalse(VerificationAPI.me.contains("premium"))
        XCTAssertFalse(VerificationAPI.applications.contains("checkout"))
        XCTAssertFalse(VerificationAPI.applications.contains("/admin/"))
    }

    // MARK: - Badge decoding

    func testBadgeDecodesEveryServerMark() {
        let cases: [(String, VerificationMark, String)] = [
            ("blue_identity_seal", .blueIdentitySeal, "Verified identity"),
            ("ink_squircle", .inkSquircle, "Verified organisation"),
            ("slate_hexagon", .slateHexagon, "Verified public body"),
            ("developer_seal", .developerSeal, "Verified module developer"),
            ("trusted_verifier_scallop", .trustedVerifierScallop, "Trusted verifier organisation"),
        ]
        for (raw, expectedMark, expectedTitle) in cases {
            let badge = VerificationBadge(json: .object([
                "status": .string("verified"),
                "type": .string("person"),
                "mark": .string(raw),
            ]))
            XCTAssertTrue(badge.isVerified, raw)
            XCTAssertEqual(badge.mark, expectedMark, raw)
            XCTAssertEqual(badge.mark.title, expectedTitle, raw)
        }
    }

    func testBadgeFallsBackOnUnknownMarkInsteadOfFailing() {
        let badge = VerificationBadge(json: .object([
            "status": .string("verified"),
            "type": .string("person"),
            "mark": .string("some_future_mark"),
        ]))
        XCTAssertTrue(badge.isVerified)
        XCTAssertEqual(badge.mark, .unknown)
        XCTAssertEqual(badge.mark.title, "Verified account")
    }

    func testBadgeIsUnverifiedWithoutAVerificationObject() {
        XCTAssertEqual(VerificationBadge.from(payload: nil), .unverified)
        XCTAssertEqual(VerificationBadge.from(payload: .object([:])), .unverified)
        XCTAssertFalse(VerificationBadge(json: .object(["status": .string("unverified")])).isVerified)
    }

    func testBadgeFallsBackToTopLevelIsVerifiedFields() {
        let badge = VerificationBadge.from(payload: .object([
            "isVerified": .bool(true),
            "verifiedType": .string("organization"),
        ]))
        XCTAssertTrue(badge.isVerified)
        XCTAssertEqual(badge.type, .organization)
        XCTAssertEqual(badge.mark, .inkSquircle)
    }

    func testBadgeDerivesMarkFromTypeWhenMarkIsMissing() {
        for (type, mark) in [
            (VerificationType.person, VerificationMark.blueIdentitySeal),
            (.notablePerson, .blueIdentitySeal),
            (.organization, .inkSquircle),
            (.publicBody, .slateHexagon),
            (.officialModuleDeveloper, .developerSeal),
        ] {
            XCTAssertEqual(VerificationBadge.mark(for: type), mark, type.rawValue)
        }
    }

    func testTrustedVerifierScallopFromPublicIdentitySibling() {
        // The scallop belongs to the verifier organisation's own account and
        // arrives as a trustedVerifier sibling inside publicIdentity — never
        // inside the verification object.
        let badge = VerificationBadge.from(payload: .object([
            "publicIdentity": .object([
                "verification": .object([
                    "status": .string("verified"),
                    "type": .string("organization"),
                    "mark": .string("ink_squircle"),
                ]),
                "trustedVerifier": .object([
                    "orgId": .string("org-1"),
                    "name": .string("The Newsroom Trust"),
                    "mark": .string("trusted_verifier_scallop"),
                    "status": .string("active"),
                ]),
            ]),
        ]))
        XCTAssertTrue(badge.isVerified)
        XCTAssertTrue(badge.isTrustedVerifier)
        XCTAssertEqual(badge.trustedVerifier?.name, "The Newsroom Trust")
        XCTAssertEqual(badge.accessibilityLabel, "Trusted verifier organisation")
    }

    func testTrustedVerifierScallopRendersForAnUnverifiedOrgAccount() {
        let badge = VerificationBadge.from(payload: .object([
            "trustedVerifier": .object([
                "orgId": .string("org-2"),
                "name": .string("Press Association"),
                "mark": .string("trusted_verifier_scallop"),
                "status": .string("active"),
            ]),
        ]))
        XCTAssertFalse(badge.isVerified)
        XCTAssertTrue(badge.isTrustedVerifier)
    }

    func testSuspendedTrustedVerifierShowsNoScallop() {
        // A suspended org arrives with mark null and status suspended.
        let badge = VerificationBadge.from(payload: .object([
            "trustedVerifier": .object([
                "orgId": .string("org-1"),
                "name": .string("The Newsroom Trust"),
                "mark": .null,
                "status": .string("suspended"),
            ]),
        ]))
        XCTAssertFalse(badge.isTrustedVerifier)
        XCTAssertEqual(badge.trustedVerifier?.isActive, false)
    }

    func testVerifiedByInsideVerificationIsIgnored() {
        // The old assumed shape: a verifiedBy object inside verification.
        // The real server never sends it, and it must not produce a scallop.
        let badge = VerificationBadge(json: .object([
            "status": .string("verified"),
            "type": .string("person"),
            "mark": .string("blue_identity_seal"),
            "verifiedBy": .object([
                "orgId": .string("org-1"),
                "name": .string("The Newsroom Trust"),
            ]),
        ]))
        XCTAssertTrue(badge.isVerified)
        XCTAssertFalse(badge.isTrustedVerifier)
        XCTAssertNil(badge.trustedVerifier)
    }

    // MARK: - Status response

    private func statusJSON(state: String = "pending", applications: JSONValue = .array([]), appeals: JSONValue = .array([])) -> JSONValue {
        .object([
            "schemaVersion": .number(1),
            "status": .string(state),
            "type": .null,
            "effectiveAt": .null,
            "reverificationDueAt": .null,
            "revision": .number(3),
            "documentCollection": .object(["enabled": .bool(false)]),
            "applications": applications,
            "appeals": appeals,
        ])
    }

    func testStatusResponseRequiresSchemaVersionOne() {
        XCTAssertNil(VerificationStatusResponse(json: .object(["status": .string("pending")])))
        XCTAssertNotNil(VerificationStatusResponse(json: statusJSON()))
    }

    func testStatusResponseParsesApplicationsAndAppeals() throws {
        let status = try XCTUnwrap(VerificationStatusResponse(json: statusJSON(
            state: "denied",
            applications: .array([
                .object([
                    "applicationId": .string("app-1"),
                    "requestedType": .string("notable_person"),
                    "state": .string("denied"),
                    "statement": .string("I am a public figure."),
                    "reviewReason": .string("Not enough evidence."),
                    "reverificationDueAt": .null,
                    "revision": .number(2),
                    "createdAt": .string("2026-12-04T10:00:00Z"),
                    "updatedAt": .string("2026-12-04T11:00:00Z"),
                ]),
            ]),
            appeals: .array([
                .object([
                    "appealId": .string("apl-1"),
                    "applicationId": .string("app-1"),
                    "state": .string("pending"),
                    "statement": .string("Here is more evidence."),
                    "reviewReason": .null,
                    "revision": .number(1),
                    "createdAt": .string("2026-12-04T12:00:00Z"),
                    "updatedAt": .string("2026-12-04T12:00:00Z"),
                ]),
            ])
        )))
        XCTAssertEqual(status.state, .denied)
        XCTAssertEqual(status.revision, 3)
        XCTAssertEqual(status.applications.count, 1)
        XCTAssertEqual(status.applications.first?.requestedType, .notablePerson)
        XCTAssertEqual(status.applications.first?.reviewReason, "Not enough evidence.")
        XCTAssertTrue(status.applications.first?.canAppeal == true)
        XCTAssertEqual(status.appeals.count, 1)
        XCTAssertEqual(status.appeals.first?.state, .pending)
        XCTAssertEqual(status.appealableApplication?.applicationId, "app-1")
    }

    func testStatusResponseParsesSnakeCaseAppeals() throws {
        // The server spreads appeals raw from the database row: appeal_id,
        // application_id and review_reason are snake_case; only the dates
        // are camelCase.
        let status = try XCTUnwrap(VerificationStatusResponse(json: statusJSON(
            state: "denied",
            appeals: .array([
                .object([
                    "appeal_id": .string("apl-9"),
                    "application_id": .string("app-1"),
                    "state": .string("denied"),
                    "statement": .string("Here is more evidence."),
                    "review_reason": .string("Still not enough."),
                    "revision": .number(1),
                    "createdAt": .string("2026-12-04T12:00:00Z"),
                    "updatedAt": .string("2026-12-04T12:00:00Z"),
                ]),
            ])
        )))
        XCTAssertEqual(status.appeals.count, 1)
        XCTAssertEqual(status.appeals.first?.appealId, "apl-9")
        XCTAssertEqual(status.appeals.first?.applicationId, "app-1")
        XCTAssertEqual(status.appeals.first?.reviewReason, "Still not enough.")
    }

    func testStatusResponseParsesTrustedVerifierAndProvenance() throws {
        var object = statusJSON()
        guard case .object(var fields) = object else { return XCTFail("statusJSON shape") }
        fields["verifiedVia"] = .string("trusted_verifier")
        fields["verifiedByOrgId"] = .string("org-1")
        fields["trustedVerifier"] = .object([
            "orgId": .string("org-1"),
            "name": .string("The Newsroom Trust"),
            "mark": .string("trusted_verifier_scallop"),
            "status": .string("active"),
        ])
        object = .object(fields)
        let status = try XCTUnwrap(VerificationStatusResponse(json: object))
        XCTAssertEqual(status.verifiedVia, "trusted_verifier")
        XCTAssertEqual(status.verifiedByOrgId, "org-1")
        XCTAssertEqual(status.trustedVerifier?.name, "The Newsroom Trust")
        XCTAssertEqual(status.trustedVerifier?.showsScallop, true)
    }

    func testCanApplyBlocksWhileAnApplicationIsActive() throws {
        let active = try XCTUnwrap(VerificationStatusResponse(json: statusJSON(
            state: "pending",
            applications: .array([
                .object([
                    "applicationId": .string("app-1"),
                    "requestedType": .string("person"),
                    "state": .string("under_review"),
                    "statement": .null,
                    "reviewReason": .null,
                    "reverificationDueAt": .null,
                    "revision": .number(1),
                    "createdAt": .string("2026-12-04T10:00:00Z"),
                    "updatedAt": .string("2026-12-04T10:00:00Z"),
                ]),
            ])
        )))
        XCTAssertTrue(active.hasActiveApplication)
        XCTAssertFalse(active.canApply)

        let free = try XCTUnwrap(VerificationStatusResponse(json: statusJSON(state: "unverified")))
        XCTAssertFalse(free.hasActiveApplication)
        XCTAssertTrue(free.canApply)

        let verified = try XCTUnwrap(VerificationStatusResponse(json: statusJSON(state: "verified")))
        XCTAssertFalse(verified.canApply)
    }

    func testOnlyDeniedOrRevokedDecisionsCanBeAppealed() {
        for state in ["pending", "under_review", "verified", "paused"] {
            let application = VerificationApplication(json: .object([
                "applicationId": .string("app-1"),
                "requestedType": .string("person"),
                "state": .string(state),
                "statement": .null,
                "reviewReason": .null,
                "reverificationDueAt": .null,
                "revision": .number(1),
                "createdAt": .string("2026-12-04T10:00:00Z"),
                "updatedAt": .string("2026-12-04T10:00:00Z"),
            ]))
            XCTAssertEqual(application?.canAppeal, false, state)
        }
        for state in ["denied", "revoked"] {
            let application = VerificationApplication(json: .object([
                "applicationId": .string("app-1"),
                "requestedType": .string("person"),
                "state": .string(state),
                "statement": .null,
                "reviewReason": .null,
                "reverificationDueAt": .null,
                "revision": .number(1),
                "createdAt": .string("2026-12-04T10:00:00Z"),
                "updatedAt": .string("2026-12-04T10:00:00Z"),
            ]))
            XCTAssertEqual(application?.canAppeal, true, state)
        }
    }

    // MARK: - Statements

    func testStatementLimitsMatchTheServer() {
        XCTAssertEqual(VerificationModels.statementLimit, 1_000)
        XCTAssertTrue(VerificationModels.isValidStatement("", required: false))
        XCTAssertFalse(VerificationModels.isValidStatement("", required: true))
        XCTAssertFalse(VerificationModels.isValidStatement("   ", required: true))
        XCTAssertTrue(VerificationModels.isValidStatement("Hello", required: true))
        XCTAssertFalse(VerificationModels.isValidStatement(String(repeating: "a", count: 1_001), required: false))
        XCTAssertTrue(VerificationModels.isValidStatement(String(repeating: "a", count: 1_000), required: true))
    }

    // MARK: - Paid tier boundary

    func testPaidTierHasNoBillingFlow() {
        let tier = VerificationPaidTier.planned
        XCTAssertFalse(tier.isAvailable)
        // No price anywhere in the copy, and no purchase wording.
        XCTAssertFalse(tier.note.contains("£"))
        XCTAssertFalse(tier.note.contains("$"))
        XCTAssertFalse(tier.note.lowercased().contains("buy"))
        XCTAssertFalse(tier.note.lowercased().contains("subscribe"))
        XCTAssertTrue(tier.note.lowercased().contains("no payment"))
    }

    func testAllVerificationTypesAreOffered() {
        XCTAssertEqual(VerificationType.allCases.count, 5)
        XCTAssertEqual(
            VerificationType.allCases.map(\.rawValue),
            ["person", "notable_person", "organization", "public_body", "official_module_developer"]
        )
        for type in VerificationType.allCases {
            XCTAssertFalse(type.title.isEmpty)
            XCTAssertFalse(type.detail.isEmpty)
        }
    }
}
