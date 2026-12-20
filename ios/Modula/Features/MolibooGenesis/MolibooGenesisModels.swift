import Foundation

// MARK: - Moliboo Genesis models (MOLIBOOS_complete_ecosystem.md §3–§6)
//
// Server is the source of truth for every value here. The client never invents
// a Genesis companion: a companion exists only when the server returns one.
// The contract was verified live against modula-latest @ 4cfa1101
// (services/greenfield-api/src/app/register-moliboo-genesis-routes.ts and
// src/domains/moliboo-genesis/service.ts) on 2026-12-08. Decoding stays
// tolerant — each field is read from the verified name first and a likely
// alias second, and unknown/missing optional fields degrade to "not shown"
// instead of failing the whole payload.
//
// Canon (master doc §1, §14 — the only names this file asserts):
//   First 100: 001–025 The Originals, 026–040 Angels / Celestial,
//   041–055 Tech / Neon, 056–070 Underground / Nature,
//   071–085 Stardust / Cosmic, 086–100 Dreamers.
//   Pip #001, Somna #100. Dreamers: 086 Dozi, 087 Lulli, 088 Moona,
//   089 Nuzzle, 090 Drifty, 091 Hushby, 092 Swayla, 093 Snoomi, 094 Velvi,
//   095 Minku, 096 Tufti, 097 Winkle, 098 Sonata, 099 Comfi, 100 Somna.
//   Pebble has substantial design work but NO number in the master doc —
//   it is deliberately absent from the name map below. Do not assign it one.
//   Family names follow the master doc as written; the earlier family bibles
//   used different names for 041–070 (Underground 041–055, Enchanted 056–070).
//   That discrepancy is still open (see REPORT.md) — this file does NOT
//   resolve it, and the server-provided family label always wins over the
//   fallback map below.
//   Nothing here renumbers the code registry (215 characters, #001–215).
//   The registry is untouched by this feature.

/// A Genesis companion: the personal Moliboo born at registration (§3).
/// Non-transferable, private. Its private memory is never part of any
/// certificate payload (§7.3) — this struct carries no memory at all.
struct MolibooGenesisCompanion: Codable, Equatable, Sendable, Identifiable {
    /// Permanent registry identity, e.g. "MLB-GEN-000001" (§4.1, §5).
    var registryID: String
    /// Genesis instance UUID, as sent by the server on every Genesis
    /// response. This is the id the bonding routes are keyed by
    /// (/v1/me/moliboos/:instanceId/...) — Presence S2's care reflection
    /// reads it; nothing else changes.
    var instanceId: String?
    /// Server character id for the canonical character this companion is
    /// based on, when the server sends one (e.g. "moliboo.072").
    var characterID: String?
    /// Canonical character number (1–100 for the First 100), when known.
    var characterNumber: Int?
    /// Server key for the canonical character (e.g. "nebbi"), when known.
    /// Used only to pick the built-in 2D art; nil means "no art, hatch first".
    var characterKey: String?
    /// Canonical character name from the server (e.g. "Nebbi"), when known.
    var characterName: String?
    /// Family id from the server, when known.
    var familyID: String?
    /// Family label from the server (e.g. "Stardust / Cosmic"), when known.
    var familyLabel: String?
    /// The name the user chose, if any. Mutable — renaming never changes
    /// the registry ID, the birth date, or the certificate (§4.1).
    var name: String?
    /// Birth date (registration day, §4.1).
    var bornAt: Date?
    /// Origin string, expected "Modula Genesis".
    var origin: String?
    /// Bond string, expected "Original".
    var bond: String?
    /// Always false for a Genesis companion (§2, §4.1).
    var transferable: Bool
    /// Raw status string from the server ("born", "named", …). Kept as a
    /// string so a new server status degrades instead of failing decode.
    var status: String?
    /// Digital DNA derived server-side from the companion's stored seed
    /// (§6). The server sends it on every Genesis response; nil only when
    /// an older payload omits it.
    var dna: MolibooGenesisDNA?
    /// The Certificate of Origin embedded in the Genesis response.
    var embeddedCertificate: MolibooGenesisCertificate?
    /// True when the server says this GET performed the birth
    /// (`reveal.isNew`). Nil when the payload carries no reveal block.
    var revealIsNew: Bool?

    var id: String { registryID }

    /// Display name: the chosen name when set, else the canonical character
    /// name, else a neutral fallback. The fallback is UI text only — it is
    /// never written back to the server as a name.
    /// Only a name the person gave their own Moliboo. A form/catalogue
    /// name (Nebbi, Pip, ...) is never copied into a Personal (A0).
    var personalName: String? {
        let chosen = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return chosen.isEmpty ? nil : chosen
    }
    var displayName: String { personalName ?? "Your Moliboo" }
    var nameStateLabel: String { personalName ?? "Not named yet" }
    /// First naming is a free state on the companion, not an item: it
    /// stays available, skippable, until first used.
    var firstNamingAvailable: Bool { personalName == nil }

    /// True once the user has chosen a name.
    var isNamed: Bool { !(name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Family label for display: server first (companion field, DNA
    /// lineage, or the certificate's family), canon fallback second.
    var displayFamilyLabel: String {
        if let familyLabel, !familyLabel.isEmpty { return familyLabel }
        if let lineageFamily = dna?.lineageFamily, !lineageFamily.isEmpty { return lineageFamily }
        if let certFamily = embeddedCertificate?.familyLabel, !certFamily.isEmpty { return certFamily }
        if let number = characterNumber { return MolibooGenesisCanon.familyLabel(for: number) ?? "Unique lineage" }
        return "Unique lineage"
    }

    /// Canonical character name for display: server first, canon fallback
    /// second (only the names the master doc confirms).
    var displayCharacterName: String? {
        if let characterName, !characterName.isEmpty { return characterName }
        if let number = characterNumber { return MolibooGenesisCanon.characterName(for: number) }
        return nil
    }
}

// MARK: - Certificates (§4)

/// Verification state of a certificate. Honesty rule: only the literal
/// server values "signed" / "verified" count as signed. Anything else —
/// including a missing field — is pending, never signed.
enum MolibooCertificateVerificationState: String, Codable, Equatable, Sendable {
    case signed
    case pending
    case invalid
    case unknown

    init(serverValue: String?) {
        switch (serverValue ?? "").lowercased() {
        case "signed", "verified": self = .signed
        case "pending", "awaiting_signature", "awaiting-signature",
             "unsigned", "unsigned-awaiting-signature": self = .pending
        case "invalid": self = .invalid
        default: self = .unknown
        }
    }

    /// True only when the Registry has countersigned the certificate.
    var isSigned: Bool { self == .signed }
}

/// One certificate. The Certificate of Origin (§4.1) is the core type;
/// the same shape carries authenticity / ownership / creation / adoption
/// certificates (§4.2–§4.6) via `type`. No private memory, no credentials,
/// no connected-account data is ever in a certificate payload (§7.3).
struct MolibooGenesisCertificate: Codable, Equatable, Sendable, Identifiable {
    /// Certificate id, e.g. "MLB-CERT-…" (§5).
    var id: String
    /// Registry id of the Moliboo this certificate belongs to ("MLB-GEN-…").
    var registryID: String
    /// "origin" | "authenticity" | "ownership" | "creation" | "adoption" | …
    var type: String
    /// When the certificate was issued.
    var issuedAt: Date?
    /// Birth date of the companion (origin certificates).
    var bornAt: Date?
    /// Origin string, expected "Modula Genesis".
    var origin: String?
    /// Family / lineage label.
    var familyLabel: String?
    /// Bond string, expected "Original".
    var bond: String?
    /// Transfer status text from the server, e.g. "Non-transferable".
    var transferStatus: String?
    /// Chosen name at issue time. A rename does not invalidate the
    /// certificate (§4.1) — the live name is read from the companion,
    /// not from a stale copy on the certificate.
    var nameAtIssue: String?
    /// Canonical character name, when the certificate is about one.
    var characterName: String?
    var verificationState: MolibooCertificateVerificationState
    /// Link to the Registry verification page (§5). The QR code is rendered
    /// from this URL only when the server provides one — never guessed.
    var verificationURL: URL?
    /// Signature metadata for display (algorithm / key id only). The
    /// signature value itself is never shown or stored on the client.
    var signatureAlgorithm: String?
    var signatureKeyID: String?

    var isOriginCertificate: Bool { type.lowercased() == "origin" }

    var title: String {
        switch type.lowercased() {
        case "origin": "Certificate of Origin"
        case "authenticity": "Certificate of Authenticity"
        case "ownership": "Certificate of Ownership"
        case "creation": "Creator Certificate"
        case "adoption": "Certificate of Adoption"
        default: "Certificate"
        }
    }
}

// MARK: - Digital DNA (§6)

/// The companion's digital DNA, derived on the server from its stored
/// seed and returned on the Genesis response. Every value here is a real
/// server value — the reveal renders these traits, it never invents them.
struct MolibooGenesisDNA: Codable, Equatable, Sendable {
    var body: String?
    var silhouette: String?
    var eyes: String?
    var paletteName: String?
    var palettePrimary: String?
    var paletteSecondary: String?
    var paletteAccent: String?
    var curiosity: Int?
    var energy: Int?
    var sociability: Int?
    var humour: String?
    var patience: String?
    var communication: String?
    var aptitudes: [String]
    var lineageFamily: String?
    var lineageOrigin: String?
    var generation: Int?
    var version: Int? = nil
    var v2Traits: MolibooDNAV2Traits? = nil
}

// MARK: - Canon fallback (§1, §14; display-only, server always wins)

/// Display-only canon from the master doc. Used ONLY when the server omits
/// a family label or character name. Never used to renumber anything, and
/// never sent to the server.
enum MolibooGenesisCanon {
    /// Family label for a First-100 number, per the master doc §1.
    static func familyLabel(for number: Int) -> String? {
        switch number {
        case 1...25: "The Originals"
        case 26...40: "Angels / Celestial"
        case 41...55: "Tech / Neon"
        case 56...70: "Underground / Nature"
        case 71...85: "Stardust / Cosmic"
        case 86...100: "Dreamers"
        default: nil
        }
    }

    /// Character name for a number, ONLY where the master doc confirms it.
    /// Every other number returns nil — the name is unknown, not guessed.
    /// (Pebble is intentionally absent: the doc gives it no number.)
    static func characterName(for number: Int) -> String? {
        switch number {
        case 1: "Pip"
        case 86: "Dozi"
        case 87: "Lulli"
        case 88: "Moona"
        case 89: "Nuzzle"
        case 90: "Drifty"
        case 91: "Hushby"
        case 92: "Swayla"
        case 93: "Snoomi"
        case 94: "Velvi"
        case 95: "Minku"
        case 96: "Tufti"
        case 97: "Winkle"
        case 98: "Sonata"
        case 99: "Comfi"
        case 100: "Somna"
        default: nil
        }
    }
}

// MARK: - Tolerant JSONValue decoding

extension MolibooGenesisCompanion {
    init?(json: JSONValue) {
        guard let registryID = json["registryId"]?.string ?? json["registryID"]?.string,
              !registryID.isEmpty else { return nil }
        self.registryID = registryID
        self.instanceId = json["instanceId"]?.string ?? json["instanceID"]?.string
        self.characterID = json["characterId"]?.string ?? json["characterID"]?.string
        self.characterNumber = json["characterNumber"]?.int ?? json["number"]?.int
        self.characterKey = json["characterKey"]?.string ?? json["key"]?.string
        self.characterName = json["characterName"]?.string ?? json["character"]?.string
        self.familyID = json["familyId"]?.string ?? json["familyID"]?.string
        self.familyLabel = json["familyLabel"]?.string ?? json["family"]?.string
        self.name = json["name"]?.string
        self.bornAt = MolibooGenesisDate.parse(json["bornAt"]?.string ?? json["born"]?.string)
        self.origin = json["origin"]?.string
        self.bond = json["bond"]?.string
        self.transferable = json["transferable"]?.bool ?? (json["transferStatus"]?.string?.lowercased() == "transferable")
        self.status = json["status"]?.string
        self.dna = json["dna"].flatMap { $0 == .null ? nil : MolibooGenesisDNA(json: $0) }
        self.embeddedCertificate = json["certificate"].flatMap(MolibooGenesisCertificate.init(json:))
        self.revealIsNew = json["reveal"]?["isNew"]?.bool
    }
}

extension MolibooGenesisDNA {
    init(json: JSONValue) {
        let appearance = json["appearance"]
        let palette = appearance?["palette"]
        self.body = appearance?["body"]?.string
        self.silhouette = appearance?["silhouette"]?.string
        self.eyes = appearance?["eyes"]?.string
        self.paletteName = palette?["name"]?.string
        self.palettePrimary = palette?["primary"]?.string
        self.paletteSecondary = palette?["secondary"]?.string
        self.paletteAccent = palette?["accent"]?.string
        let temperament = json["temperament"]
        self.curiosity = temperament?["curiosity"]?.int
        self.energy = temperament?["energy"]?.int
        self.sociability = temperament?["sociability"]?.int
        let personality = json["personality"]
        self.humour = personality?["humour"]?.string
        self.patience = personality?["patience"]?.string
        self.communication = personality?["communication"]?.string
        self.aptitudes = json["aptitudes"]?.array?.compactMap(\.string) ?? []
        let lineage = json["lineage"]
        self.lineageFamily = lineage?["family"]?.string
        self.lineageOrigin = lineage?["origin"]?.string
        self.generation = lineage?["generation"]?.int
        self.version = json["version"]?.int
        if let t = appearance?["traits"] {
            self.v2Traits = MolibooDNAV2Traits(
                motif: t["motif"]?.string, bodyShape: t["body_shape"]?.string,
                widthStep: t["width_step"]?.int, heightStep: t["height_step"]?.int,
                eyeSet: t["eye_set"]?.string, mouthSet: t["mouth_set"]?.string,
                cheekSet: t["cheek_set"]?.string, faceMarking: t["face_marking"]?.string,
                browStyle: t["brow_style"]?.string, ramp: t["ramp"]?.string,
                pattern: t["pattern"]?.string, texture: t["texture"]?.string,
                posture: t["posture"]?.string,
                crest: t["crest"]?.string, ears: t["ears"]?.string,
                wings: t["wings"]?.string, sideFeature: t["side_feature"]?.string,
                tailTrail: t["tail_trail"]?.string,
                featureScaleStep: t["feature_scale_step"]?.int)
        }
    }
}

extension MolibooGenesisCertificate {
    /// Decodes the server's real certificate shape (verified against
    /// modula-latest @ 4cfa1101, `MolibooGenesisService` DTOs):
    /// `registryId` is the certificate's own MLB-CERT id, and
    /// `instanceRegistryId` is the companion's MLB-GEN id. The list and
    /// companion payloads carry `signatureState` ("unsigned" | "signed");
    /// the public verification payload instead carries
    /// `verification.signatureStatus` ("unsigned-awaiting-signature" |
    /// "signed" | "invalid"). No payload carries a verification URL, so
    /// `verificationURL` stays nil and no QR is rendered — the server
    /// provides the verification page route, not a URL field.
    init?(json: JSONValue) {
        guard let id = json["registryId"]?.string ?? json["registryID"]?.string
            ?? json["id"]?.string ?? json["certificateId"]?.string,
              !id.isEmpty else { return nil }
        self.id = id
        self.registryID = json["instanceRegistryId"]?.string ?? json["instanceRegistryID"]?.string
            ?? json["molibooRegistryId"]?.string ?? ""
        self.type = json["type"]?.string ?? json["kind"]?.string ?? "origin"
        self.issuedAt = MolibooGenesisDate.parse(json["issuedAt"]?.string ?? json["issued"]?.string)
        self.bornAt = MolibooGenesisDate.parse(json["bornAt"]?.string ?? json["born"]?.string)
        self.origin = json["origin"]?.string
        self.familyLabel = json["familyLabel"]?.string ?? json["family"]?.string
        self.bond = json["bond"]?.string
        self.transferStatus = json["transferStatus"]?.string
        self.nameAtIssue = json["name"]?.string ?? json["nameAtIssue"]?.string
        self.characterName = json["characterName"]?.string ?? json["character"]?.string
        self.verificationState = MolibooCertificateVerificationState(
            serverValue: json["verification"]?["signatureStatus"]?.string
                ?? json["signatureState"]?.string
                ?? json["verificationState"]?.string
        )
        if let urlString = json["verificationUrl"]?.string ?? json["verificationURL"]?.string,
           let url = URL(string: urlString), url.scheme == "https" {
            self.verificationURL = url
        } else {
            self.verificationURL = nil
        }
        self.signatureAlgorithm = json["signature"]?["algorithm"]?.string
        self.signatureKeyID = json["signatureKeyId"]?.string ?? json["signatureKeyID"]?.string
            ?? json["signature"]?["keyId"]?.string ?? json["signature"]?["keyID"]?.string
    }

    /// Decodes the PUBLIC verification payload (`GET
    /// /v1/moliboos/certificates/:id`) as ONE value: `{ certificate,
    /// verification }`. The sibling `verification` object is merged into
    /// the certificate object before decoding, because it — not the
    /// certificate DTO's own `signatureState` — carries the Registry's
    /// verification verdict: the server returns `signatureStatus`
    /// "invalid" when a stored signature fails or its key is not ACTIVE,
    /// while the DTO in the same payload still says `signatureState`
    /// "signed". Decoding the certificate alone would surface such a
    /// certificate as signed/verified — a false claim. The decoder above
    /// already prefers `verification.signatureStatus` over
    /// `signatureState`, so the merge is all that is needed. A payload
    /// with no `certificate` object falls back to decoding the value
    /// itself (the tolerant legacy path).
    init?(publicVerificationJSON json: JSONValue) {
        guard let certificate = json["certificate"], certificate != .null else {
            guard let decoded = MolibooGenesisCertificate(json: json) else { return nil }
            self = decoded
            return
        }
        guard case .object(var fields) = certificate,
              let verification = json["verification"], verification != .null else {
            guard let decoded = MolibooGenesisCertificate(json: certificate) else { return nil }
            self = decoded
            return
        }
        fields["verification"] = verification
        guard let decoded = MolibooGenesisCertificate(json: .object(fields)) else { return nil }
        self = decoded
    }
}

/// ISO-8601 parsing with a fractional-seconds fallback. Kept local to this
/// feature so it does not depend on another file's date helper.
enum MolibooGenesisDate {
    // The local pair this type deliberately keeps, built once instead of
    // per certificate field. Read-only after configuration. display(_:)
    // below is current-locale and stays uncached.
    nonisolated(unsafe) private static let withFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func parse(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        return withFraction.date(from: string) ?? plain.date(from: string)
    }

    static func display(_ date: Date?) -> String {
        guard let date else { return "—" }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}

// MARK: - A0 resident authority (Alive Moliboo P0)
//
// Exactly one resident: the server Genesis Personal. The device-local
// `composer.mascot.kind` is a catalogue-preview selection at most. A
// preview has no care id, no Personal-memory id and cannot be dressed
// as the resident. Signed-out / not-born / failed are honest states,
// never a local Pip. Nothing here rewrites a certificate or DNA, maps
// an existing account to a catalogue character, or renumbers canon.
enum MolibooResidentState: Equatable, Sendable {
    case signedOut, loading, notBorn, failed
    case resident(MolibooGenesisCompanion)
    var companion: MolibooGenesisCompanion? {
        if case .resident(let c) = self { return c }; return nil
    }
    /// Care and Personal memory key only ever to the Genesis registry id.
    var careID: String? { companion?.registryID }
    var personalMemoryID: String? { companion?.registryID }
    var isResident: Bool { companion != nil }
    /// Honest unresolved copy, shared by every resident surface. Nil
    /// only for a real resident: no surface may print a bonded claim,
    /// a care stat or a name while this is non-nil.
    var unresolvedTitle: String? {
        switch self {
        case .resident: nil
        case .signedOut: "Sign in to meet your Moliboo"
        case .loading: "Meeting your Moliboo…"
        case .notBorn: "No Moliboo born yet"
        case .failed: "Couldn’t reach your Moliboo"
        }
    }
    var unresolvedMessage: String? {
        switch self {
        case .resident: nil
        case .signedOut: "Your Moliboo belongs to your identity. Sign in and their real record loads here."
        case .loading: "Loading their real record from Modula."
        case .notBorn: "Modula has no Genesis companion for this identity yet. Nothing is invented in the meantime — the catalogue below is only to meet."
        case .failed: "Modula could not be reached, so nothing about your Moliboo is shown or recorded. Try again."
        }
    }
    static func resolve(accountID: String?, phase: MolibooGenesisLoadPhase?,
                        companion: MolibooGenesisCompanion?) -> MolibooResidentState {
        guard let accountID, !accountID.isEmpty else { return .signedOut }
        if let companion { return .resident(companion) }
        switch phase {
        case .notBorn: return .notBorn
        case .failed: return .failed
        default: return .loading
        }
    }
}

/// A catalogue preview selection. Deliberately incapable of carrying
/// care, Personal memory or resident wardrobe authority.
struct MolibooCataloguePreview: Equatable, Sendable {
    var kindRaw: String
    var careID: String? { nil }
    var personalMemoryID: String? { nil }
    var canDressResident: Bool { false }
}

enum MolibooCatalogueState: String, Equatable, Sendable {
    case yoursBonded, meet, earnable, unlockableSpecialist, collectible, notYetAvailable
    var label: String {
        switch self {
        case .yoursBonded: "Yours · bonded"
        case .meet: "Meet"
        case .earnable: "Earnable"
        case .unlockableSpecialist: "Unlockable Specialist"
        case .collectible: "Collectible"
        case .notYetAvailable: "Not yet available"
        }
    }
    /// Truthful by construction: bonded is the Personal only; earnable
    /// needs a real rule/record; a Specialist needs a real bench AND an
    /// entitlement path (neither exists yet, so Ember/Sprout are not
    /// consultable); collectible needs ownership; drafts are draft.
    static func resolve(isDraft: Bool = false, isPersonal: Bool = false,
                        hasEarnRule: Bool = false, specialistBenchReal: Bool = false,
                        hasSpecialistEntitlement: Bool = false,
                        ownsCollectible: Bool = false,
                        canPreview: Bool = true) -> MolibooCatalogueState {
        if isPersonal { return .yoursBonded }
        if isDraft { return .notYetAvailable }
        if ownsCollectible { return .collectible }
        if specialistBenchReal && hasSpecialistEntitlement { return .unlockableSpecialist }
        if hasEarnRule { return .earnable }
        return canPreview ? .meet : .notYetAvailable
    }
}

/// Read-only inventory of legacy device state for Andrei's migration
/// decision. Reading it migrates, grants and deletes nothing: local
/// kind is at most a last-viewed preview unless he grants a one-time
/// form/collectible; wardrobe/customs/coins need his explicit call.
struct MolibooLegacyMigrationInventory: Equatable, Sendable {
    var previewKindRaw: String?
    var hasLocalOutfit: Bool
    var hasOutfitPresets: Bool
    var hasProgressOrCoins: Bool
    var hasCustoms: Bool
    var legacyCareKindIDs: [String]
    var needsDecision: Bool {
        previewKindRaw != nil || hasLocalOutfit || hasOutfitPresets
            || hasProgressOrCoins || hasCustoms || !legacyCareKindIDs.isEmpty
    }
    static func read(_ defaults: UserDefaults = .standard) -> MolibooLegacyMigrationInventory {
        let keys = defaults.dictionaryRepresentation().keys
        return .init(
            previewKindRaw: defaults.string(forKey: "composer.mascot.kind"),
            hasLocalOutfit: defaults.data(forKey: "composer.mascot.outfit") != nil,
            hasOutfitPresets: defaults.data(forKey: "composer.mascot.outfitPresets") != nil,
            hasProgressOrCoins: defaults.data(forKey: "composer.mascot.progress") != nil,
            hasCustoms: defaults.data(forKey: "composer.mascot.customs") != nil,
            legacyCareKindIDs: keys.filter { $0.hasPrefix("moliboo.care.v1.") }
                .map { String($0.dropFirst("moliboo.care.v1.".count)) }
                .filter { !$0.hasPrefix("MLB-GEN-") }.sorted())
    }
}

// Load phase lives with the models it describes (wearables closure, 2026-12-13).
enum MolibooGenesisLoadPhase: Equatable, Sendable {
    case idle
    case loading
    /// Server answered, but no companion exists for this account yet.
    case notBorn
    case loaded
    case failed
}
