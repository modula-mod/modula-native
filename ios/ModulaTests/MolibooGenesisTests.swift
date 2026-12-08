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

    /// The public verification payload nests the certificate and carries
    /// `verification.signatureStatus`; "unsigned-awaiting-signature" is
    /// the honest pre-ceremony state and must decode as pending.
    func testDecodesPublicVerificationPayload() throws {
        let json: JSONValue = .object([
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
                "signatureState": .string("unsigned"),
                "signatureKeyId": .null,
                "issuedAt": .string("2026-12-08T10:00:00.000Z"),
            ]),
            "verification": .object([
                "recordValid": .bool(true),
                "signatureStatus": .string("unsigned-awaiting-signature"),
                "signatureValid": .null,
                "verified": .bool(false),
            ]),
        ])
        let certificate = try XCTUnwrap(MolibooGenesisCertificate(json: json["certificate"] ?? .null))
        XCTAssertEqual(certificate.verificationState, .pending)
    }

    func testSignedStateDecodesAsSignedOnlyFromServerValue() throws {
        let companion = try XCTUnwrap(MolibooGenesisCompanion(json: companionJSON(signatureState: "signed")))
        XCTAssertEqual(companion.embeddedCertificate?.verificationState, .signed)
        XCTAssertEqual(
            MolibooCertificateVerificationState(serverValue: "invalid"), .invalid)
        XCTAssertEqual(
            MolibooCertificateVerificationState(serverValue: nil), .unknown)
    }
}
