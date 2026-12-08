import Foundation
import Observation

// MARK: - P19 Verification tiers + Trusted Verifiers
//
// Server contract: `services/greenfield-api/src/premium/badges.ts`
// (`VERIFICATION_TYPES`, `VerificationMark`, `PublicIdentitySummary`) and
// `services/greenfield-api/src/premium/verification-service.ts`
// (`GET /v1/me/verification`, `POST /v1/me/verification/applications`,
// `POST /v1/me/verification/applications/:applicationId/appeals`).
// FEATURES.md §12 P19: Bluesky Trusted Verifiers model (approved organisations
// verify accounts directly, scalloped badge) + a paid Meta Verified-style tier.
//
// Trusted-verifier contract (server PR 365, merged; `premium/badges.ts` +
// `premium/trusted-verifiers.ts`): the scalloped badge belongs to the
// trusted-verifier organisation's OWN account. It is carried in a top-level
// `trustedVerifier` object ({orgId, name, mark, status}) inside
// `publicIdentity` and in the `GET /v1/me/verification` response — never
// inside `verification`, and accounts verified BY a trusted verifier carry
// no verifier field at all (provenance lives only on the me response as
// `verifiedVia` / `verifiedByOrgId`). The mark string is
// `trusted_verifier_scallop`, present only while the org is active.
// Appeals in the me response are spread raw from the database row, so they
// arrive with snake_case keys (`appeal_id`, `application_id`,
// `review_reason`); applications are presented camelCase. Both spellings
// are decoded below.
//
// Paid tier: billing depends on P2 (Stripe). This file carries NO billing
// flow, NO price and NO purchase action — see `VerificationPaidTier` below.

// MARK: - Verification type

/// The five verification types the server accepts on application
/// (`VERIFICATION_TYPES` in `premium/badges.ts`).
enum VerificationType: String, CaseIterable, Hashable, Sendable {
    case person
    case notablePerson = "notable_person"
    case organization
    case publicBody = "public_body"
    case officialModuleDeveloper = "official_module_developer"

    init?(parsing raw: String?) {
        guard let raw else { return nil }
        self.init(rawValue: raw)
    }

    var title: String {
        switch self {
        case .person: "Person"
        case .notablePerson: "Notable person"
        case .organization: "Organisation"
        case .publicBody: "Public body"
        case .officialModuleDeveloper: "Official module developer"
        }
    }

    /// Plain-English help shown on the application form, en-GB.
    var detail: String {
        switch self {
        case .person:
            "For an individual account. We check that you are who you say you are."
        case .notablePerson:
            "For a public figure — someone widely known outside Modula."
        case .organization:
            "For a company or organisation. We check the organisation exists and you speak for it."
        case .publicBody:
            "For a government department, council or other public institution."
        case .officialModuleDeveloper:
            "For an approved module developer publishing through Forge."
        }
    }
}

// MARK: - Verification mark

/// The mark the server assigns per verified type (`verificationMark(type)` in
/// `premium/badges.ts`): blue seal for people, squircle for organisations,
/// hexagon for public bodies, developer seal for module developers.
/// `trustedVerifierScallop` is the P19 trusted-verifier mark. It never
/// appears inside `verification.mark` — it is the `mark` of the top-level
/// `trustedVerifier` object on the verifier organisation's own account.
/// Unknown marks decode to `.unknown` and render as the standard seal.
enum VerificationMark: String, Hashable, Sendable {
    case blueIdentitySeal = "blue_identity_seal"
    case inkSquircle = "ink_squircle"
    case slateHexagon = "slate_hexagon"
    case developerSeal = "developer_seal"
    case trustedVerifierScallop = "trusted_verifier_scallop"
    case unknown

    init(parsing raw: String?) {
        guard let raw, let mark = VerificationMark(rawValue: raw) else {
            self = .unknown
            return
        }
        self = mark
    }

    /// Accessibility + explainer title for the mark.
    var title: String {
        switch self {
        case .blueIdentitySeal: "Verified identity"
        case .inkSquircle: "Verified organisation"
        case .slateHexagon: "Verified public body"
        case .developerSeal: "Verified module developer"
        case .trustedVerifierScallop: "Trusted verifier organisation"
        case .unknown: "Verified account"
        }
    }
}

// MARK: - Trusted-verifier organisation

/// The trusted-verifier organisation this account OWNS, if any (P19,
/// Bluesky model). The server sends it as a top-level `trustedVerifier`
/// object in `publicIdentity` and in the `me` response:
/// `{orgId, name, mark, status}`. The scalloped badge renders for the
/// organisation's own account while the org is active; a suspended org
/// carries `mark: null` and shows no scallop.
struct VerificationTrustedVerifier: Hashable, Sendable {
    let orgId: String
    let name: String
    let mark: VerificationMark
    let status: String

    var isActive: Bool { status == "active" }

    /// The scallop shows only for an active org (the server sends the mark
    /// only then, but both conditions are checked so a stale payload cannot
    /// resurrect it).
    var showsScallop: Bool { isActive && mark == .trustedVerifierScallop }

    init?(json: JSONValue?) {
        guard let json else { return nil }
        guard let orgId = json["orgId"]?.string, !orgId.isEmpty,
              let name = json["name"]?.string, !name.isEmpty else { return nil }
        self.orgId = orgId
        self.name = name
        self.mark = VerificationMark(parsing: json["mark"]?.string)
        self.status = json["status"]?.string ?? ""
    }
}

// MARK: - Badge

/// The public verification badge carried on profile and post-author payloads
/// (`verification: {status, type, mark}` in `PublicIdentitySummary`).
/// Decodes tolerantly: a payload without a `verification` object falls back
/// to the top-level `isVerified` / `verifiedType` fields, and from there to
/// unverified — never a decoding failure.
struct VerificationBadge: Hashable, Sendable {
    let isVerified: Bool
    let type: VerificationType?
    let mark: VerificationMark
    /// The trusted-verifier organisation this account owns, if any. A
    /// sibling of `verification` in the payload — never inside it.
    let trustedVerifier: VerificationTrustedVerifier?

    static let unverified = VerificationBadge(isVerified: false, type: nil, mark: .unknown, trustedVerifier: nil)

    /// A verified badge with no mark or type (legacy `isVerified: true`
    /// payloads). Renders as the standard blue seal.
    static let legacyVerified = VerificationBadge(isVerified: true, type: nil, mark: .blueIdentitySeal, trustedVerifier: nil)

    init(isVerified: Bool, type: VerificationType?, mark: VerificationMark, trustedVerifier: VerificationTrustedVerifier?) {
        self.isVerified = isVerified
        self.type = type
        self.mark = mark
        self.trustedVerifier = trustedVerifier
    }

    /// Decode from a `verification` object (`{status, type, mark}`). The
    /// trusted-verifier object is NOT part of it — see `from(payload:)`.
    init(json: JSONValue?) {
        guard let json else {
            self = .unverified
            return
        }
        let status = json["status"]?.string?.lowercased()
        let verified = status == "verified"
        let type = VerificationType(parsing: json["type"]?.string)
        let mark = VerificationMark(parsing: json["mark"]?.string)
        self.init(
            isVerified: verified,
            type: type,
            mark: verified ? mark : .unknown,
            trustedVerifier: nil
        )
    }

    /// Decode from a whole profile/author payload: reads
    /// `verification` (or `publicIdentity.verification`), then falls back to
    /// the top-level `isVerified` / `verifiedType` fields. The
    /// `trustedVerifier` sibling (top-level or inside `publicIdentity`) is
    /// attached on every path, including the unverified one — the scallop
    /// belongs to the verifier organisation's own account, verified or not.
    static func from(payload: JSONValue?) -> VerificationBadge {
        guard let payload else { return .unverified }
        let trustedVerifier = VerificationTrustedVerifier(
            json: payload["trustedVerifier"] ?? payload["publicIdentity"]?["trustedVerifier"]
        )
        if let verification = payload["verification"] ?? payload["publicIdentity"]?["verification"] {
            let decoded = VerificationBadge(json: verification)
            let badge = VerificationBadge(
                isVerified: decoded.isVerified,
                type: decoded.type,
                mark: decoded.mark,
                trustedVerifier: trustedVerifier
            )
            if badge.isVerified || badge.isTrustedVerifier { return badge }
        }
        let verified = payload["isVerified"]?.bool ?? payload["verified"]?.bool ?? false
        guard verified else {
            return VerificationBadge(isVerified: false, type: nil, mark: .unknown, trustedVerifier: trustedVerifier)
        }
        let type = VerificationType(parsing: payload["verifiedType"]?.string ?? payload["verificationType"]?.string)
        if let type {
            return VerificationBadge(isVerified: true, type: type, mark: mark(for: type), trustedVerifier: trustedVerifier)
        }
        return VerificationBadge(isVerified: true, type: nil, mark: .blueIdentitySeal, trustedVerifier: trustedVerifier)
    }

    /// The server's mark for a type, mirroring `verificationMark(type)`.
    static func mark(for type: VerificationType) -> VerificationMark {
        switch type {
        case .person, .notablePerson: .blueIdentitySeal
        case .organization: .inkSquircle
        case .publicBody: .slateHexagon
        case .officialModuleDeveloper: .developerSeal
        }
    }

    /// True when this account IS an active trusted-verifier organisation
    /// (Bluesky model) and so carries the scalloped badge.
    var isTrustedVerifier: Bool {
        trustedVerifier?.showsScallop ?? false
    }

    var accessibilityLabel: String {
        if isTrustedVerifier {
            return "Trusted verifier organisation"
        }
        return mark.title
    }

    /// One-line explainer for the badge sheet and the settings page.
    var explainer: String {
        if let trustedVerifier, trustedVerifier.showsScallop {
            return "This is the account of \(trustedVerifier.name), an approved trusted verifier organisation. It can verify other accounts directly. Verification confirms identity — it is never bought."
        }
        switch mark {
        case .blueIdentitySeal:
            return "Modula confirmed this is the real account for this person. Verification confirms identity — it is never bought."
        case .inkSquircle:
            return "Modula confirmed this is the official account for this organisation."
        case .slateHexagon:
            return "Modula confirmed this is the official account for this public body."
        case .developerSeal:
            return "Modula confirmed this is an official module developer."
        case .trustedVerifierScallop:
            return "This account is an approved trusted verifier organisation. Verification confirms identity — it is never bought."
        case .unknown:
            return "This account is verified. Verification confirms identity — it is never bought."
        }
    }
}

// MARK: - My verification (GET /v1/me/verification)

/// The states `GET /v1/me/verification` reports (`VerificationState` in
/// `verification-service.ts`). Appeal states add `accepted`.
enum VerificationAccountState: String, Hashable, Sendable {
    case unverified, pending, underReview = "under_review", verified, paused, denied, revoked
    case accepted

    init(parsing raw: String?) {
        guard let raw, let state = VerificationAccountState(rawValue: raw) else {
            self = .unverified
            return
        }
        self = state
    }

    var title: String {
        switch self {
        case .unverified: "Not verified"
        case .pending: "Application pending"
        case .underReview: "Under review"
        case .verified: "Verified"
        case .paused: "Verification paused"
        case .denied: "Application declined"
        case .revoked: "Verification revoked"
        case .accepted: "Appeal accepted"
        }
    }

    var detail: String {
        switch self {
        case .unverified:
            "You have not applied for verification yet."
        case .pending:
            "Your application is waiting for review. We will let you know the outcome here."
        case .underReview:
            "A reviewer is looking at your application now."
        case .verified:
            "Your identity is verified. The badge shows next to your name."
        case .paused:
            "Your verification is paused while we re-check your details."
        case .denied:
            "Your application was declined. You can appeal below, or apply again with more detail."
        case .revoked:
            "Your verification was revoked. You can appeal below, or apply again."
        case .accepted:
            "Your appeal was accepted and your application is under review again."
        }
    }
}

struct VerificationApplication: Hashable, Sendable, Identifiable {
    var id: String { applicationId }
    let applicationId: String
    let requestedType: VerificationType?
    let state: VerificationAccountState
    let statement: String?
    let reviewReason: String?
    let reverificationDueAt: Date?
    let revision: Int
    let createdAt: Date?
    let updatedAt: Date?

    /// Only declined or revoked decisions may be appealed (server rule).
    var canAppeal: Bool { state == .denied || state == .revoked }

    init?(json: JSONValue) {
        guard let applicationId = json["applicationId"]?.string, !applicationId.isEmpty,
              let revision = json["revision"]?.int else { return nil }
        self.applicationId = applicationId
        self.requestedType = VerificationType(parsing: json["requestedType"]?.string)
        self.state = VerificationAccountState(parsing: json["state"]?.string)
        self.statement = VerificationModels.trimmed(json["statement"]?.string)
        self.reviewReason = VerificationModels.trimmed(json["reviewReason"]?.string)
        self.reverificationDueAt = VerificationModels.date(json["reverificationDueAt"]?.string)
        self.revision = revision
        self.createdAt = VerificationModels.date(json["createdAt"]?.string)
        self.updatedAt = VerificationModels.date(json["updatedAt"]?.string)
    }
}

struct VerificationAppeal: Hashable, Sendable, Identifiable {
    var id: String { appealId }
    let appealId: String
    let applicationId: String
    let state: VerificationAccountState
    let statement: String?
    let reviewReason: String?
    let revision: Int
    let createdAt: Date?
    let updatedAt: Date?

    init?(json: JSONValue) {
        // The server spreads appeals raw from the database row, so the id
        // and reason keys arrive snake_case (only the dates are camelCase).
        // Decode both spellings so the history actually parses.
        guard let appealId = json["appealId"]?.string ?? json["appeal_id"]?.string, !appealId.isEmpty,
              let applicationId = json["applicationId"]?.string ?? json["application_id"]?.string, !applicationId.isEmpty,
              let revision = json["revision"]?.int else { return nil }
        self.appealId = appealId
        self.applicationId = applicationId
        self.state = VerificationAccountState(parsing: json["state"]?.string)
        self.statement = VerificationModels.trimmed(json["statement"]?.string)
        self.reviewReason = VerificationModels.trimmed(json["reviewReason"]?.string ?? json["review_reason"]?.string)
        self.revision = revision
        self.createdAt = VerificationModels.date(json["createdAt"]?.string)
        self.updatedAt = VerificationModels.date(json["updatedAt"]?.string)
    }
}

/// `GET /v1/me/verification` (schemaVersion 1). The server returns the
/// current status plus the full application and appeal history.
struct VerificationStatusResponse: Hashable, Sendable {
    let state: VerificationAccountState
    let type: VerificationType?
    let effectiveAt: Date?
    let reverificationDueAt: Date?
    let revision: Int
    /// How this account was verified: "application" or "trusted_verifier".
    let verifiedVia: String?
    /// The trusted-verifier org that verified this account, by id only
    /// (the server sends no name here).
    let verifiedByOrgId: String?
    /// The trusted-verifier organisation this account owns, if any.
    let trustedVerifier: VerificationTrustedVerifier?
    let applications: [VerificationApplication]
    let appeals: [VerificationAppeal]

    init?(json: JSONValue) {
        guard json["schemaVersion"]?.int == 1,
              let revision = json["revision"]?.int else { return nil }
        self.state = VerificationAccountState(parsing: json["status"]?.string)
        self.type = VerificationType(parsing: json["type"]?.string)
        self.effectiveAt = VerificationModels.date(json["effectiveAt"]?.string)
        self.reverificationDueAt = VerificationModels.date(json["reverificationDueAt"]?.string)
        self.revision = revision
        self.verifiedVia = json["verifiedVia"]?.string
        self.verifiedByOrgId = json["verifiedByOrgId"]?.string
        self.trustedVerifier = VerificationTrustedVerifier(json: json["trustedVerifier"])
        self.applications = (json["applications"]?.array ?? []).compactMap(VerificationApplication.init(json:))
        self.appeals = (json["appeals"]?.array ?? []).compactMap(VerificationAppeal.init(json:))
    }

    /// The server rejects a new application while one is pending, under
    /// review, verified or paused (`createApplication` conflict).
    var hasActiveApplication: Bool {
        applications.contains { [.pending, .underReview, .verified, .paused].contains($0.state) }
    }

    var canApply: Bool { state != .verified && !hasActiveApplication }

    var latestApplication: VerificationApplication? { applications.first }

    /// The most recent decision that can be appealed, if any.
    var appealableApplication: VerificationApplication? {
        applications.first(where: \.canAppeal)
    }
}

// MARK: - Paid verified tier (P2 dependency, no billing here)

/// The planned paid verified tier (Meta Verified-style, FEATURES.md §12 P19).
/// It is NOT available: paid-tier billing depends on P2, and this app build
/// must not take payment for verification. The value exists so the UI can
/// say so honestly, in one place, with no price invented and no purchase
/// action anywhere in the code.
struct VerificationPaidTier: Hashable, Sendable {
    static let planned = VerificationPaidTier(
        isAvailable: false,
        note: "A paid verified tier is planned, with impersonation monitoring. It arrives with creator billing — there is no payment for verification here yet, and applying above is free."
    )

    let isAvailable: Bool
    let note: String
}

// MARK: - Statement validation

enum VerificationModels {
    /// Server limit: application and appeal statements are at most
    /// 1,000 characters (`optionalText` / `requiredText` in
    /// `verification-service.ts`).
    static let statementLimit = 1_000

    static func trimmed(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    static func date(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        return ModulaISODate.parse(raw)
    }

    /// Application statements are optional; appeal statements are required.
    static func isValidStatement(_ text: String, required: Bool) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return !required }
        return value.count <= statementLimit
    }
}

// MARK: - Remote

enum VerificationAPI {
    static let me = "/v1/me/verification"
    static let applications = "/v1/me/verification/applications"

    static func appeals(applicationId: String) -> String {
        "/v1/me/verification/applications/\(applicationId)/appeals"
    }
}

enum VerificationRemote {
    /// `GET /v1/me/verification`. The response schema is declared (schemaVersion 1).
    static func loadStatus(client: GreenfieldClient) async throws -> VerificationStatusResponse {
        let value = try await client.authenticatedJSON("GET", path: VerificationAPI.me)
        guard let status = VerificationStatusResponse(json: value) else { throw APIError.invalidResponse }
        return status
    }

    /// `POST /v1/me/verification/applications` with `{type, statement?}`.
    /// Returns the refreshed `me` response on success (201).
    static func submitApplication(type: VerificationType, statement: String?, client: GreenfieldClient) async throws -> VerificationStatusResponse {
        var body: [String: JSONValue] = ["type": .string(type.rawValue)]
        if let statement = VerificationModels.trimmed(statement) {
            body["statement"] = .string(statement)
        }
        let value = try await client.authenticatedJSON("POST", path: VerificationAPI.applications, body: .object(body))
        guard let status = VerificationStatusResponse(json: value) else { throw APIError.invalidResponse }
        return status
    }

    /// `POST /v1/me/verification/applications/:applicationId/appeals` with
    /// `{statement}` (required). Returns the refreshed `me` response (201).
    static func submitAppeal(applicationId: String, statement: String, client: GreenfieldClient) async throws -> VerificationStatusResponse {
        let value = try await client.authenticatedJSON(
            "POST",
            path: VerificationAPI.appeals(applicationId: applicationId),
            body: .object(["statement": .string(statement)])
        )
        guard let status = VerificationStatusResponse(json: value) else { throw APIError.invalidResponse }
        return status
    }
}

// MARK: - Store

enum VerificationLoadState: Equatable, Sendable {
    case idle, loading, loaded, failed(String)
}

@MainActor @Observable
final class VerificationStore {
    private let client: GreenfieldClient

    var status: VerificationStatusResponse?
    var loadState: VerificationLoadState = .idle
    var isSubmitting = false
    var submitError: String?

    init(client: GreenfieldClient) {
        self.client = client
    }

    func load() async {
        guard loadState != .loading else { return }
        loadState = .loading
        submitError = nil
        do {
            status = try await VerificationRemote.loadStatus(client: client)
            loadState = .loaded
        } catch {
            loadState = .failed(error.userFacingMessage)
        }
    }

    /// Submits the application. Returns true on success; the status is
    /// refreshed from the server response. The server conflicts (409) when
    /// an active application already exists — that surfaces as `submitError`.
    @discardableResult
    func submitApplication(type: VerificationType, statement: String) async -> Bool {
        guard !isSubmitting else { return false }
        isSubmitting = true
        submitError = nil
        defer { isSubmitting = false }
        do {
            status = try await VerificationRemote.submitApplication(type: type, statement: statement, client: client)
            loadState = .loaded
            return true
        } catch {
            submitError = error.userFacingMessage
            return false
        }
    }

    @discardableResult
    func submitAppeal(applicationId: String, statement: String) async -> Bool {
        guard !isSubmitting else { return false }
        isSubmitting = true
        submitError = nil
        defer { isSubmitting = false }
        do {
            status = try await VerificationRemote.submitAppeal(applicationId: applicationId, statement: statement, client: client)
            loadState = .loaded
            return true
        } catch {
            submitError = error.userFacingMessage
            return false
        }
    }
}

private extension Error {
    /// Safe copy for UI. `APIError` already carries one; anything else gets a
    /// generic line so raw diagnostics never reach the screen.
    var userFacingMessage: String {
        if let apiError = self as? APIError { return apiError.userFacingMessage }
        return "Something went wrong. Please try again."
    }
}
