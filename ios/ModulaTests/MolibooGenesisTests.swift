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

final class AliveMolibooA0Tests: XCTestCase {
    private func companion(name: String? = nil, characterName: String? = "Nebbi") -> MolibooGenesisCompanion {
        MolibooGenesisCompanion(registryID: "MLB-GEN-1", instanceId: "i1", characterID: nil,
            characterNumber: 72, characterKey: "nebbi", characterName: characterName,
            familyID: nil, familyLabel: "Unique lineage", name: name, bornAt: nil,
            origin: "Modula Genesis", bond: "Original", transferable: false, status: "born",
            dna: nil, embeddedCertificate: nil, revealIsNew: true)
    }
    func testBornUnnamedNeverNebbiPipOrForm() {
        let c = companion()
        XCTAssertEqual(c.displayName, "Your Moliboo")
        XCTAssertEqual(c.nameStateLabel, "Not named yet")
        XCTAssertTrue(c.firstNamingAvailable)
        let p = MolibooGenesisPersona(genesis: c)!
        XCTAssertFalse(p.personaText.contains("Nebbi"))
        XCTAssertTrue(p.personaText.contains("not named yet"))
        XCTAssertEqual(companion(name: "  Luna ").displayName, "Luna")
        XCTAssertFalse(companion(name: "Luna").firstNamingAvailable)
    }
    func testResidentOnlyGenesisAndPreviewHasNoCareOrMemory() {
        XCTAssertEqual(MolibooResidentState.resolve(accountID: nil, phase: .loaded, companion: companion()), .signedOut)
        XCTAssertEqual(MolibooResidentState.resolve(accountID: "a", phase: .notBorn, companion: nil), .notBorn)
        XCTAssertEqual(MolibooResidentState.resolve(accountID: "a", phase: .failed, companion: nil), .failed)
        let r = MolibooResidentState.resolve(accountID: "a", phase: .loaded, companion: companion())
        XCTAssertEqual(r.careID, "MLB-GEN-1"); XCTAssertEqual(r.personalMemoryID, "MLB-GEN-1")
        let preview = MolibooCataloguePreview(kindRaw: "nebbi")
        XCTAssertNil(preview.careID); XCTAssertNil(preview.personalMemoryID)
        XCTAssertFalse(preview.canDressResident)
        XCTAssertNil(NodusMolibooIdentity.equipped(), "preview/default kind must never be the Personal")
    }
    func testTruthfulCatalogueStates() {
        XCTAssertEqual(MolibooCatalogueState.resolve(isPersonal: true), .yoursBonded)
        XCTAssertEqual(MolibooCatalogueState.resolve(isDraft: true, hasEarnRule: true), .notYetAvailable)
        XCTAssertEqual(MolibooCatalogueState.resolve(), .meet)
        XCTAssertEqual(MolibooCatalogueState.resolve(hasSpecialistEntitlement: true), .meet, "no bench, no Specialist")
        XCTAssertEqual(MolibooCatalogueState.resolve(specialistBenchReal: true, hasSpecialistEntitlement: true), .unlockableSpecialist)
        XCTAssertEqual(MolibooCatalogueState.resolve(hasEarnRule: true), .earnable)
        XCTAssertEqual(MolibooCatalogueState.resolve(ownsCollectible: true), .collectible)
    }
    @MainActor func testNoResidentNoCareAndMigrationInventoryReadOnly() {
        let d = UserDefaults(suiteName: "a0-\(UUID().uuidString)")!
        let care = MolibooCareStore(defaults: d)
        care.interact("", mood: 5, bond: 5)
        XCTAssertNil(d.data(forKey: "moliboo.care.v1."))
        d.set("nebbi", forKey: "composer.mascot.kind")
        d.set(Data([1]), forKey: "moliboo.care.v1.nebbi")
        d.set(Data([1]), forKey: "moliboo.care.v1.MLB-GEN-1")
        let inv = MolibooLegacyMigrationInventory.read(d)
        XCTAssertEqual(inv.previewKindRaw, "nebbi")
        XCTAssertEqual(inv.legacyCareKindIDs, ["nebbi"])
        XCTAssertTrue(inv.needsDecision)
        XCTAssertEqual(d.string(forKey: "composer.mascot.kind"), "nebbi", "inventory deletes nothing")
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeys.contains("composer.mascot.outfit"))
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeys.contains("composer.mascot.progress"))
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeyPrefixes.contains("moliboo.greeting.shown."))
    }

    func testUnresolvedStatesNeverClaimBonded() {
        for state in [MolibooResidentState.signedOut, .loading, .notBorn, .failed] {
            XCTAssertFalse(state.isResident); XCTAssertNil(state.careID)
            let copy = (state.unresolvedTitle ?? "") + " " + (state.unresolvedMessage ?? "")
            XCTAssertFalse(copy.lowercased().contains("bonded"), copy)
            XCTAssertFalse(copy.contains("Pip"), copy)
        }
        XCTAssertNotEqual(MolibooResidentState.notBorn.unresolvedTitle, MolibooResidentState.loading.unresolvedTitle)
        XCTAssertNil(MolibooResidentState.resident(companion()).unresolvedTitle)
    }
    @MainActor func testEmptyCareReportsFailureNotSuccess() {
        let d = UserDefaults(suiteName: "a0-\(UUID().uuidString)")!
        let care = MolibooCareStore(defaults: d)
        if case .done = care.perform(.feed, for: "", name: "Your Moliboo") { XCTFail("empty care must block") }
        if case .done = care.perform(.photo, for: " ", name: "Your Moliboo") { XCTFail("empty photo must block") }
        XCTAssertFalse(care.checkIn("", name: "x"))
        XCTAssertFalse(care.recordGame("", name: "x", game: "g", score: 9))
        XCTAssertFalse(care.perform(.play, for: ""))
        XCTAssertTrue(d.dictionaryRepresentation().keys.filter { $0.hasPrefix("moliboo.") }.isEmpty)
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeyPrefixes.contains("composer.mascot.ootd."))
        XCTAssertEqual(MascotSelection.resolve(raw: "nope"), .off)
        XCTAssertEqual(MascotSelection.resolve(raw: ""), .off)
    }
    func testAutomaticKindPersonaIsReplacedUserPersonaIsNot() {
        let kind = NodusMolibooIdentity(kind: .pip).personaText
        XCTAssertTrue(NodusChatViewModel.personaNeedsGenesis(kind))
        XCTAssertTrue(NodusChatViewModel.personaNeedsGenesis(""))
        XCTAssertTrue(NodusChatViewModel.personaNeedsGenesis(MolibooGenesisPersona(genesis: companion(name: "Old"))!.personaText), "rename refreshes")
        XCTAssertFalse(NodusChatViewModel.personaNeedsGenesis("You are a terse pirate."))
    }
    @MainActor func testDayMoodWithoutResidentClaimsNoMoliboo() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let night = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 2))!
        XCTAssertFalse(MolibooDayMood.resolve(now: night, resident: nil, streak: 9, calendar: cal).line.contains("Moliboo"))
    }
    @MainActor func testNoResidentCelebrationConsumesNothingAndWhitespaceFeeling() async {
        let probe = A0Probe()
        let store = MolibooCelebrationStore(
            fetchRecordedKeys: { await probe.markFetched(); return [] },
            recordMilestone: { _ in await probe.markRecorded() },
            fetchCompletedGoals: { [] },
            fetchFirstCompletedTask: { _ in nil })
        await store.evaluateAtWorldArrival(companion: nil, bonding: nil,
                                           hasOriginCertificate: false, suppressed: false)
        XCTAssertNil(store.presented); let fetched = await probe.fetched; let recorded = await probe.recorded; XCTAssertFalse(fetched); XCTAssertFalse(recorded)
        let d = UserDefaults(suiteName: "a0-\(UUID().uuidString)")!
        MolibooCareStore(defaults: d).shareFeeling(.good, id: "  \n", name: "x")
        XCTAssertTrue(d.dictionaryRepresentation().keys.filter { $0.hasPrefix("moliboo.") }.isEmpty)
    }
    @MainActor func testCentreAdoptsRenameAndReloadsWhenStale() {
        let c = MolibooResidentCenter.shared; c.resetForAccountChange()
        defer { c.resetForAccountChange() }
        c.activate(accountID: "a")
        let token = c.adoptionToken(accountID: "a")
        c.adoptFromStore(.resident(companion(name: "Old")), accountID: "a", token: token)
        c.adoptFromStore(.resident(companion(name: "Luna")), accountID: "a", token: token)
        XCTAssertEqual(c.state.companion?.displayName, "Luna")
        c.adoptFromStore(.resident(companion(name: "Other")), accountID: "b", token: token)
        XCTAssertEqual(c.state.companion?.displayName, "Luna", "departed account never lands")
        let now = Date()
        XCTAssertFalse(MolibooResidentCenter.shouldReload(state: c.state, lastLoadedAt: now, now: now))
        XCTAssertTrue(MolibooResidentCenter.shouldReload(state: c.state, lastLoadedAt: now.addingTimeInterval(-61), now: now))
        XCTAssertTrue(MolibooResidentCenter.shouldReload(state: .failed, lastLoadedAt: now, now: now))
        XCTAssertTrue(MolibooResidentCenter.shouldReload(state: c.state, lastLoadedAt: now, now: now, force: true))
    }
    @MainActor func testSignOutDuringLoadNeverReAdoptsAndNewAccountLoads() {
        let c = MolibooResidentCenter.shared; c.resetForAccountChange()
        defer { c.resetForAccountChange() }
        // No nil acceptance: signed out, nothing lands.
        XCTAssertNil(c.adoptionToken(accountID: "a"))
        c.adoptFromStore(.resident(companion(name: "Ghost")), accountID: "a", token: nil)
        XCTAssertEqual(c.state, .signedOut)
        // A load starts for a, the user signs out, the late result arrives.
        let old = c.beginLoad(accountID: "a"); XCTAssertNotNil(old)
        XCTAssertNil(c.beginLoad(accountID: "a", force: true), "one load per generation")
        c.resetForAccountChange()
        c.adoptFromStore(.resident(companion(name: "Departed")), accountID: "a", token: old)
        XCTAssertEqual(c.state, .signedOut, "departed load never re-adopts after sign-out")
        XCTAssertNil(c.accountID)
        // A new account loads at once even though the old load never ended,
        // and the old load ending does not free the new account's slot.
        let fresh = c.beginLoad(accountID: "b"); XCTAssertNotNil(fresh)
        XCTAssertNotEqual(fresh, old)
        if let old { c.endLoad(token: old) }
        XCTAssertNil(c.beginLoad(accountID: "b", force: true))
        c.adoptFromStore(.resident(companion(name: "Departed")), accountID: "a", token: old)
        XCTAssertNil(c.state.companion, "departed result never lands in the new account")
        c.adoptFromStore(.resident(companion(name: "Miso")), accountID: "b", token: fresh)
        XCTAssertEqual(c.state.companion?.displayName, "Miso")
        // Even signing back into the same account is a new generation.
        c.resetForAccountChange(); c.activate(accountID: "b")
        c.adoptFromStore(.resident(companion(name: "Stale")), accountID: "b", token: fresh)
        XCTAssertNil(c.state.companion, "a pre-sign-out result is stale for its own account too")
    }
}

private actor A0Probe { var fetched = false; var recorded = false; func markFetched() { fetched = true }; func markRecorded() { recorded = true } }

/// 2026-12-13 video: named in the reveal flow, Home still said
/// "Your Moliboo / Not named yet" until re-entry, because World,
/// reveal, Settings and the studio each own a Genesis store and only
/// the centre was updated. Every store now reads the centre's
/// resident for its account, so one adoption lands everywhere.
final class MolibooNamePropagationTests: XCTestCase {
    private func companion(name: String?) -> MolibooGenesisCompanion {
        MolibooGenesisCompanion(registryID: "MLB-GEN-1", instanceId: "i1", characterID: nil,
            characterNumber: nil, characterKey: nil, characterName: nil,
            familyID: nil, familyLabel: "Unique lineage", name: name, bornAt: nil,
            origin: "Modula Genesis", bond: "Original", transferable: false, status: "born",
            dna: nil, embeddedCertificate: nil, revealIsNew: false)
    }

    @MainActor func testARenameThroughOneStoreLandsInEveryStoreAtOnce() {
        let centre = MolibooResidentCenter.shared; centre.resetForAccountChange()
        defer { centre.resetForAccountChange() }
        centre.activate(accountID: "a")
        let token = centre.adoptionToken(accountID: "a")
        centre.adoptFromStore(.resident(companion(name: nil)), accountID: "a", token: token)
        let client = GreenfieldClient(baseURL: URL(string: "https://api.modula.digital"))
        // World, Settings, the reveal flow: three stores, one being.
        let stores = (0..<3).map { _ in MolibooGenesisStore(client: client, accountID: "a") }
        XCTAssertTrue(stores.allSatisfy { $0.genesis?.displayName == "Your Moliboo" })
        XCTAssertTrue(stores.allSatisfy { $0.genesis?.isNamed == false })
        // The reveal store saves the name and adopts the server answer.
        centre.adoptFromStore(.resident(companion(name: "Matei")), accountID: "a", token: token)
        for store in stores {
            XCTAssertEqual(store.genesis?.displayName, "Matei", "no re-entry, no stale store")
            XCTAssertEqual(store.genesis?.nameStateLabel, "Matei")
            XCTAssertEqual(store.residentState.companion?.displayName, "Matei")
            XCTAssertFalse(store.genesis?.firstNamingAvailable ?? true)
        }
        XCTAssertEqual(centre.state.companion?.displayName, "Matei", "floating host and settings read the centre")
        // A store for somebody else never borrows this resident.
        let other = MolibooGenesisStore(client: client, accountID: "b")
        XCTAssertNil(other.genesis)
        // Sign-out leaves no name standing anywhere.
        centre.resetForAccountChange()
        XCTAssertNil(centre.state.companion)
    }
}

/// Birth journey (2026-12-17): chapters, two skippable questions and a
/// hand-ticked starter plan. Pure policy and a throwaway defaults suite —
/// no view, no server, and nothing that can reroll who was born.
final class MolibooBirthJourneyTests: XCTestCase {
    func testSuggestionsAreNeverADefaultOrARepeat() {
        XCTAssertFalse(MolibooBirthNames.suggestions.contains("Nebbi"))
        for seed in 0..<60 {
            let first = MolibooBirthNames.suggestion(avoiding: "", seed: seed)
            XCTAssertTrue(MolibooBirthNames.suggestions.contains(first))
            XCTAssertNotEqual(MolibooBirthNames.suggestion(avoiding: first, seed: seed), first,
                              "shuffling again always moves")
        }
    }

    func testEachPostureAnswersWithItsOwnRealClip() {
        let companion = MolibooBirthReaction.plan(mode: .companion, reduceMotion: false)
        let planner = MolibooBirthReaction.plan(mode: .planner, reduceMotion: false)
        let coach = MolibooBirthReaction.plan(mode: .coach, reduceMotion: false)
        let focus = MolibooBirthReaction.plan(mode: .focus, reduceMotion: false)
        XCTAssertEqual(companion.clipIDs.first, "jump")
        XCTAssertEqual(planner.clipIDs.first, "walk")
        XCTAssertEqual(coach.clipIDs.first, "run")
        XCTAssertEqual(focus.clipIDs.first, "idle")
        XCTAssertEqual(Set([companion, planner, coach, focus].map { $0.clipIDs.joined() }).count, 4)
        XCTAssertEqual(MolibooBirthReaction.greeting(reduceMotion: false).clipIDs.first, "jump")
    }

    func testReduceMotionHoldsAStillPoseForEveryPosture() {
        for mode in MolibooMode.allCases {
            let plan = MolibooBirthReaction.plan(mode: mode, reduceMotion: true)
            XCTAssertTrue(plan.isStill, "\(mode) must not travel under Reduce Motion")
            XCTAssertFalse(plan.allowsRoaming)
            XCTAssertEqual(plan.clipIDs.first, "idle")
        }
        XCTAssertTrue(MolibooBirthReaction.greeting(reduceMotion: true).isStill)
    }

    func testAChoiceOnlyReordersThePlan() {
        var journey = MolibooBirthJourney()
        XCTAssertEqual(journey.orderedSteps, MolibooBirthFirstStep.allCases)
        journey.firstStep = .identity
        XCTAssertEqual(journey.orderedSteps.first, .identity)
        XCTAssertEqual(Set(journey.orderedSteps), Set(MolibooBirthFirstStep.allCases),
                       "no step dropped, none invented")
        XCTAssertFalse(journey.planComplete, "an unkept plan is never complete")
        journey.planSaved = true
        journey.tickedSteps = [.identity, .world]
        XCTAssertFalse(journey.planComplete)
        journey.tickedSteps.append(.productHub)
        XCTAssertTrue(journey.planComplete)
    }

    func testAnswersArePerAccountAndPurgedOnAccountChange() {
        let suite = "birth-journey-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = MolibooBirthJourneyStore(defaults: defaults)
        var journey = MolibooBirthJourney()
        journey.mode = .planner; journey.firstStep = .productHub; journey.planSaved = true
        store.save(journey, accountID: "a")
        XCTAssertEqual(store.load(accountID: "a"), journey)
        XCTAssertEqual(store.load(accountID: "b"), MolibooBirthJourney(),
                       "the next account never inherits answers")
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeyPrefixes
            .contains(MolibooBirthJourneyStore.keyPrefix),
            "account-keying alone is not a purge")
        store.clear(accountID: "a")
        XCTAssertEqual(store.load(accountID: "a"), MolibooBirthJourney())
    }

    func testChaptersAreTheFourTheFlowShows() {
        XCTAssertEqual(MolibooBirthChapter.allCases.map(\.title),
                       ["Meet", "Name", "Together", "Certificate"])
    }
}


/// The World store binding decision (cold-start fix, 2026-12-18): the
/// World could be presented before the session finished restoring the
/// account, its one-shot arrival task then never created the Genesis
/// store, and residentState sat at .loading for the whole visit while
/// the resident centre resolved the same account in parallel.
final class MolibooWorldStoreBindingTests: XCTestCase {

    func testBindsWhenTheVisitHasNoStoreYet() {
        XCTAssertTrue(MolibooWorldStoreBinding.needsStore(existingAccountID: nil,
                                                          currentAccountID: "account-1"))
    }

    func testStandsWhenBoundToTheSameAccount() {
        XCTAssertFalse(MolibooWorldStoreBinding.needsStore(existingAccountID: "account-1",
                                                           currentAccountID: "account-1"))
    }

    func testRebindsWhenTheAccountChangedUnderTheVisit() {
        XCTAssertTrue(MolibooWorldStoreBinding.needsStore(existingAccountID: "account-1",
                                                          currentAccountID: "account-2"))
    }

    func testNeverBindsWhileTheAccountIsUnknown() {
        XCTAssertFalse(MolibooWorldStoreBinding.needsStore(existingAccountID: nil,
                                                           currentAccountID: nil))
        XCTAssertFalse(MolibooWorldStoreBinding.needsStore(existingAccountID: nil,
                                                           currentAccountID: ""))
        XCTAssertFalse(MolibooWorldStoreBinding.needsStore(existingAccountID: "account-1",
                                                           currentAccountID: nil))
    }

    /// The live shape for an account whose in-app reveal never ran
    /// (verified live 2026-12-18, @muse): revealedAt is null and the
    /// reveal block says isNew — the companion is still a RESIDENT.
    /// Reveal state must never gate residency into a loading state.
    func testUnrevealedCompanionResolvesAsResident() throws {
        let json: JSONValue = .object([
            "instanceId": .string("018e0000-0000-7000-8000-000000000001"),
            "registryId": .string("MLB-GEN-018e0000-0000-7000-8000-000000000002"),
            "name": .string("Matei"),
            "characterId": .null,
            "origin": .string("Modula Genesis"),
            "bond": .string("Original"),
            "transferStatus": .string("non-transferable"),
            "bornAt": .string("2026-12-08T10:00:00.000Z"),
            "revealedAt": .null,
            "reveal": .object([
                "isNew": .bool(true),
                "bornAt": .string("2026-12-08T10:00:00.000Z"),
                "certificateRegistryId": .string("MLB-CERT-018e0000-0000-7000-8000-000000000003"),
            ]),
        ])
        let companion = try XCTUnwrap(MolibooGenesisCompanion(json: json))
        XCTAssertEqual(companion.revealIsNew, true)
        let state = MolibooResidentState.resolve(accountID: "account-1",
                                                 phase: .loaded,
                                                 companion: companion)
        XCTAssertEqual(state, .resident(companion))
        XCTAssertTrue(state.isResident)
    }
}
