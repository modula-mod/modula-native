import XCTest
@testable import Modula

/// Moliboo Genesis: decoding against the REAL server shapes, verified live
/// against modula-latest @ 4cfa1101 (register-moliboo-genesis-routes.ts +
/// domains/moliboo-genesis/service.ts). The Nov 2026 prepared client was
/// written against a guessed contract and would have failed in three
/// places: the name endpoint rejects any body field besides `name`, the
/// certificates list lives at /v1/me/moliboo/certificates (singular), and
/// certificates carry `registryId` (the MLB-CERT id) +
/// `instanceRegistryId` (the MLB-GEN id) with `signatureState` — no `id`
/// field at all. These tests pin the verified contract.
final class MolibooGenesisTests: XCTestCase {

    /// The exact companion DTO shape `GET /v1/me/moliboo/genesis` returns:
    /// companion fields spread at top level, DNA nested, the Certificate
    /// of Origin embedded, and the reveal block alongside.
    private func companionJSON(name: JSONValue = .null, signatureState: String = "unsigned") -> JSONValue {
        .object([
            "instanceId": .string("018e0000-0000-7000-8000-000000000001"),
            "registryId": .string("MLB-GEN-018e0000-0000-7000-8000-000000000002"),
            "name": name,
            "characterId": .null,
            "origin": .string("Modula Genesis"),
            "bond": .string("Original"),
            "transferStatus": .string("non-transferable"),
            "bornAt": .string("2026-12-08T10:00:00.000Z"),
            "revealedAt": .null,
            "dna": .object([
                "version": .number(1),
                "appearance": .object([
                    "body": .string("puff"),
                    "silhouette": .string("round"),
                    "eyes": .string("sparkle"),
                    "palette": .object([
                        "name": .string("dawn"),
                        "primary": .string("#FFD45C"),
                        "secondary": .string("#FF9E7A"),
                        "accent": .string("#7A5CFF"),
                    ]),
                ]),
                "temperament": .object([
                    "curiosity": .number(72),
                    "energy": .number(41),
                    "sociability": .number(58),
                ]),
                "personality": .object([
                    "humour": .string("playful"),
                    "patience": .string("high"),
                    "communication": .string("warm"),
                ]),
                "aptitudes": .array([.string("research"), .string("creative-arts")]),
                "lineage": .object([
                    "family": .string("Unique lineage"),
                    "origin": .string("Modula Genesis"),
                    "generation": .number(1),
                    "kind": .string("personal"),
                ]),
            ]),
            "certificate": .object([
                "registryId": .string("MLB-CERT-018e0000-0000-7000-8000-000000000003"),
                "type": .string("origin"),
                "bornAt": .string("2026-12-08T10:00:00.000Z"),
                "origin": .string("Modula Genesis"),
                "family": .string("Unique lineage"),
                "bond": .string("Original"),
                "transferStatus": .string("non-transferable"),
                "hash": .string("abc123"),
                "signatureState": .string(signatureState),
                "issuedAt": .string("2026-12-08T10:00:00.000Z"),
            ]),
            "reveal": .object([
                "isNew": .bool(true),
                "bornAt": .string("2026-12-08T10:00:00.000Z"),
                "certificateRegistryId": .string("MLB-CERT-018e0000-0000-7000-8000-000000000003"),
            ]),
        ])
    }

    func testDecodesCompanionWithDNAAndEmbeddedCertificate() throws {
        let companion = try XCTUnwrap(MolibooGenesisCompanion(json: companionJSON()))
        XCTAssertEqual(companion.registryID, "MLB-GEN-018e0000-0000-7000-8000-000000000002")
        XCTAssertNil(companion.name)
        XCTAssertFalse(companion.isNamed)
        XCTAssertFalse(companion.transferable)
        XCTAssertEqual(companion.revealIsNew, true)
        XCTAssertEqual(companion.displayFamilyLabel, "Unique lineage")

        let dna = try XCTUnwrap(companion.dna)
        XCTAssertEqual(dna.body, "puff")
        XCTAssertEqual(dna.paletteName, "dawn")
        XCTAssertEqual(dna.palettePrimary, "#FFD45C")
        XCTAssertEqual(dna.curiosity, 72)
        XCTAssertEqual(dna.aptitudes, ["research", "creative-arts"])

        let certificate = try XCTUnwrap(companion.embeddedCertificate)
        XCTAssertEqual(certificate.id, "MLB-CERT-018e0000-0000-7000-8000-000000000003")
        XCTAssertTrue(certificate.isOriginCertificate)
        // Certificates ship UNSIGNED awaiting a signing ceremony: the UI
        // must show pending, never signed.
        XCTAssertEqual(certificate.verificationState, .pending)
        XCTAssertFalse(certificate.verificationState.isSigned)
        // The server provides no verification URL field — no QR may render.
        XCTAssertNil(certificate.verificationURL)
    }

    func testDecodesNamedCompanion() throws {
        let companion = try XCTUnwrap(MolibooGenesisCompanion(json: companionJSON(name: .string("Pip"))))
        XCTAssertTrue(companion.isNamed)
        XCTAssertEqual(companion.displayName, "Pip")
    }

    /// The certificates-list DTO (`GET /v1/me/moliboo/certificates` →
    /// `{ certificates: [...] }`): `registryId` is the certificate id and
    /// `instanceRegistryId` is the companion it belongs to. The prepared
    /// decoder required an `id` field and dropped every certificate.
    func testDecodesCertificateListEntry() throws {
        let json: JSONValue = .object([
            "registryId": .string("MLB-CERT-018e0000-0000-7000-8000-000000000003"),
            "instanceRegistryId": .string("MLB-GEN-018e0000-0000-7000-8000-000000000002"),
            "type": .string("origin"),
            "bornAt": .string("2026-12-08T10:00:00.000Z"),
            "origin": .string("Modula Genesis"),
            "family": .string("Unique lineage"),
            "bond": .string("Original"),
            "transferStatus": .string("non-transferable"),
            "hash": .string("abc123"),
            "signatureState": .string("unsigned"),
            "signatureKeyId": .null,
            "issuedAt": .string("2026-12-08T10:00:00.000Z"),
        ])
        let certificate = try XCTUnwrap(MolibooGenesisCertificate(json: json))
        XCTAssertEqual(certificate.id, "MLB-CERT-018e0000-0000-7000-8000-000000000003")
        XCTAssertEqual(certificate.registryID, "MLB-GEN-018e0000-0000-7000-8000-000000000002")
        XCTAssertEqual(certificate.verificationState, .pending)
    }

    /// The exact public verification payload shape
    /// (`GET /v1/moliboos/certificates/:id` →
    /// `CertificateVerification` in the server service): the certificate
    /// DTO (`certificateDto`, with `signatureState`) nested beside the
    /// `verification` object (`recordValid`, `signatureStatus`,
    /// `signatureValid`, `verified`). Decoding MUST go through
    /// `MolibooGenesisCertificate(publicVerificationJSON:)` on the whole
    /// payload — the same entry point `MolibooGenesisAPI.certificate(id:)`
    /// uses — so the verification object is merged in, never dropped.
    private func publicVerificationJSON(
        signatureState: String,
        signatureKeyId: JSONValue,
        recordValid: Bool,
        signatureStatus: String,
        signatureValid: JSONValue,
        verified: Bool
    ) -> JSONValue {
        .object([
            "certificate": .object([
                "registryId": .string("MLB-CERT-018e0000-0000-7000-8000-000000000003"),
                "instanceRegistryId": .string("MLB-GEN-018e0000-0000-7000-8000-000000000002"),
                "type": .string("origin"),
                "bornAt": .string("2026-12-08T10:00:00.000Z"),
                "origin": .string("Modula Genesis"),
                "family": .string("Unique lineage"),
                "bond": .string("Original"),
                "transferStatus": .string("non-transferable"),
                "hash": .string("abc123"),
                "signatureState": .string(signatureState),
                "signatureKeyId": signatureKeyId,
                "issuedAt": .string("2026-12-08T10:00:00.000Z"),
            ]),
            "verification": .object([
                "recordValid": .bool(recordValid),
                "signatureStatus": .string(signatureStatus),
                "signatureValid": signatureValid,
                "verified": .bool(verified),
            ]),
        ])
    }

    /// "unsigned-awaiting-signature" is the honest pre-ceremony state
    /// and must decode as pending.
    func testDecodesPublicVerificationPayload() throws {
        let json = publicVerificationJSON(
            signatureState: "unsigned",
            signatureKeyId: .null,
            recordValid: true,
            signatureStatus: "unsigned-awaiting-signature",
            signatureValid: .null,
            verified: false
        )
        let certificate = try XCTUnwrap(MolibooGenesisCertificate(publicVerificationJSON: json))
        XCTAssertEqual(certificate.id, "MLB-CERT-018e0000-0000-7000-8000-000000000003")
        XCTAssertEqual(certificate.registryID, "MLB-GEN-018e0000-0000-7000-8000-000000000002")
        XCTAssertEqual(certificate.verificationState, .pending)
        XCTAssertFalse(certificate.verificationState.isSigned)
    }

    /// The Blocker-1 case: the certificate DTO says `signatureState`
    /// "signed", but the Registry's verification says the signature is
    /// "invalid" (stored signature fails, or its key is not ACTIVE).
    /// The verification object wins — this must NEVER decode as signed,
    /// or the card would print "Signed · Verified by the Moliboo
    /// Registry" for a failed verification.
    func testPublicVerificationInvalidOverridesSignedCertificateState() throws {
        let json = publicVerificationJSON(
            signatureState: "signed",
            signatureKeyId: .string("test-key-01"),
            recordValid: true,
            signatureStatus: "invalid",
            signatureValid: .bool(false),
            verified: false
        )
        let certificate = try XCTUnwrap(MolibooGenesisCertificate(publicVerificationJSON: json))
        XCTAssertEqual(certificate.verificationState, .invalid)
        XCTAssertFalse(certificate.verificationState.isSigned)
    }

    /// Signed AND verified: DTO `signatureState` "signed" and the
    /// verification object confirming `signatureStatus` "signed" with
    /// `verified` true — only this combination decodes as signed.
    func testPublicVerificationSignedAndVerifiedDecodesAsSigned() throws {
        let json = publicVerificationJSON(
            signatureState: "signed",
            signatureKeyId: .string("test-key-01"),
            recordValid: true,
            signatureStatus: "signed",
            signatureValid: .bool(true),
            verified: true
        )
        let certificate = try XCTUnwrap(MolibooGenesisCertificate(publicVerificationJSON: json))
        XCTAssertEqual(certificate.verificationState, .signed)
        XCTAssertTrue(certificate.verificationState.isSigned)
    }

    func testSignedStateDecodesAsSignedOnlyFromServerValue() throws {
        let companion = try XCTUnwrap(MolibooGenesisCompanion(json: companionJSON(signatureState: "signed")))
        XCTAssertEqual(companion.embeddedCertificate?.verificationState, .signed)
        XCTAssertEqual(
            MolibooCertificateVerificationState(serverValue: "invalid"), .invalid)
        XCTAssertEqual(
            MolibooCertificateVerificationState(serverValue: nil), .unknown)
    }

    // MARK: - Certificate presentation (2026-12-12 UI overhaul)

    /// The keepsake card prints the server's facts, humanises the wire
    /// transfer value, and gives each copy button its own VoiceOver name.
    func testCertificatePresentationPrintsServerFactsOnly() throws {
        let companion = try XCTUnwrap(MolibooGenesisCompanion(json: companionJSON(name: .string("Nebbi"))))
        let fields = MolibooCertificatePresentation.fields(
            genesis: companion, certificate: companion.embeddedCertificate)
        XCTAssertEqual(fields.map(\.label),
                       ["Registry ID", "Certificate ID", "Born", "Origin", "Family",
                        "Bond", "Transfer status", "Issued"])
        XCTAssertEqual(fields.first { $0.label == "Transfer status" }?.value, "Non-transferable")
        XCTAssertEqual(fields.first { $0.label == "Registry ID" }?.copyLabel, "Copy registry id")
        XCTAssertEqual(fields.first { $0.label == "Certificate ID" }?.copyLabel, "Copy certificate id")
        XCTAssertEqual(fields.filter(\.copyable).map(\.label), ["Registry ID", "Certificate ID"])
    }

    /// A payload that omits origin, bond, dates and the certificate must
    /// produce no invented rows — the old card defaulted "Modula Genesis"
    /// and "Original" into the record.
    func testCertificatePresentationOmitsMissingFields() throws {
        let companion = try XCTUnwrap(MolibooGenesisCompanion(json: .object([
            "registryId": .string("MLB-GEN-1"),
            "transferStatus": .string("non-transferable"),
        ])))
        let fields = MolibooCertificatePresentation.fields(genesis: companion, certificate: nil)
        // No Family row (no server, DNA, certificate or canon-number
        // source) and no Transfer row (no certificate status; the
        // companion flag also reads false when the field is omitted).
        XCTAssertEqual(fields.map(\.label), ["Registry ID"])
        XCTAssertFalse(fields.contains {
            ["Modula Genesis", "Original", "Unique lineage", "Non-transferable"].contains($0.value)
        })
    }

    /// A server-sent character number is a real family source (canon
    /// label); a number the canon does not cover produces no Family row.
    func testCertificatePresentationFamilyFromCanonNumberOnly() throws {
        let numbered = try XCTUnwrap(MolibooGenesisCompanion(json: .object([
            "registryId": .string("MLB-GEN-2"),
            "characterNumber": .number(72),
        ])))
        let fields = MolibooCertificatePresentation.fields(genesis: numbered, certificate: nil)
        XCTAssertEqual(fields.first { $0.label == "Family" }?.value, "Stardust / Cosmic")
        let uncovered = try XCTUnwrap(MolibooGenesisCompanion(json: .object([
            "registryId": .string("MLB-GEN-3"),
            "characterNumber": .number(999),
        ])))
        XCTAssertFalse(MolibooCertificatePresentation.fields(genesis: uncovered, certificate: nil)
            .contains { $0.label == "Family" })
    }

    /// Only the signed state may say signed or verified. The recorded,
    /// unsigned certificate is stated plainly.
    func testCertificateVerificationCopyNeverClaimsUnsignedIsSigned() {
        for state in [MolibooCertificateVerificationState.pending, .invalid, .unknown] {
            let copy = MolibooCertificatePresentation.verificationTitle(state)
                + " " + MolibooCertificatePresentation.verificationDetail(state)
            XCTAssertFalse(copy.contains("Verified by"), "\(state) must not claim verification")
            XCTAssertFalse(copy.hasPrefix("Signed"), "\(state) must not claim a signature")
        }
        XCTAssertTrue(MolibooCertificatePresentation.verificationTitle(.pending)
            .contains("awaiting countersignature"))
        XCTAssertTrue(MolibooCertificatePresentation.verificationTitle(.signed).hasPrefix("Signed"))
    }
}
