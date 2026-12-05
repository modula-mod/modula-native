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
// The trusted-verifier organisation shape is NOT in the live server yet — the
// P19 server agent builds it in parallel (migration 154). The native client
// therefore decodes it defensively: `verifiedBy` is optional, both
// organisation/organization spellings are accepted, and an unknown `mark`
// falls back to the standard seal instead of failing the whole payload.
// If the server names the trusted-verifier mark differently, the scalloped
// badge still renders whenever `verifiedBy` is present.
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
/// `trustedVerifierSeal` is the P19 addition for accounts verified by an
/// approved trusted-verifier organisation (Bluesky model). The exact server
/// string for that mark is an assumption — see the file header. Unknown marks
/// decode to `.unknown` and render as the standard seal.
enum VerificationMark: String, Hashable, Sendable {
    case blueIdentitySeal = "blue_identity_seal"
    case inkSquircle = "ink_squircle"
    case slateHexagon = "slate_hexagon"
    case developerSeal = "developer_seal"
    case trustedVerifierSeal = "trusted_verifier_seal"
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
        case .trustedVerifierSeal: "Verified by a trusted verifier"
        case .unknown: "Verified account"
        }
    }
}

// MARK: - Trusted-verifier organisation

/// The organisation that verified this account, when verification came
/// through a trusted verifier rather than Modula directly (P19, Bluesky
/// model). Optional everywhere: the live server does not send it yet.
struct VerificationVerifierOrganisation: Hashable, Sendable {
    let id: String
    let name: String
    let handle: String?

    init?(json: JSONValue?) {
        guard let json else { return nil }
        let id = json["organisationId"]?.string ?? json["organizationId"]?.string ?? json["id"]?.string
        let name = json["organisationName"]?.string ?? json["organizationName"]?.string ?? json["name"]?.string
        guard let id, !id.isEmpty, let name, !name.isEmpty else { return nil }
        self.id = id
        self.name = name
        self.handle = json["organisationHandle"]?.string ?? json["organizationHandle"]?.string ?? json["handle"]?.string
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
    let verifiedBy: VerificationVerifierOrganisation?

    static let unverified = VerificationBadge(isVerified: false, type: nil, mark: .unknown, verifiedBy: nil)

    /// A verified badge with no mark or type (legacy `isVerified: true`
    /// payloads). Renders as the standard blue seal.
    static let legacyVerified = VerificationBadge(isVerified: true, type: nil, mark: .blueIdentitySeal, verifiedBy: nil)

    init(isVerified: Bool, type: VerificationType?, mark: VerificationMark, verifiedBy: VerificationVerifierOrganisation?) {
        self.isVerified = isVerified
        self.type = type
        self.mark = mark
        self.verifiedBy = verifiedBy
    }

    /// Decode from a `verification` object (`{status, type, mark, verifiedBy?}`).
    init(json: JSONValue?) {
        guard let json else {
            self = .unverified
            return
        }
        let status = json["status"]?.string?.lowercased()
        let verified = status == "verified"
        let type = VerificationType(parsing: json["type"]?.string)
        let mark = VerificationMark(parsing: json["mark"]?.string)
        let verifiedBy = VerificationVerifierOrganisation(json: json["verifiedBy"] ?? json["verifier"])
        self.init(
            isVerified: verified,
            type: type,
            mark: verified ? (mark == .unknown && verifiedBy != nil ? .trustedVerifierSeal : mark) : .unknown,
            verifiedBy: verified ? verifiedBy : nil
        )
    }

    /// Decode from a whole profile/author payload: reads
    /// `verification` (or `publicIdentity.verification`), then falls back to
    /// the top-level `isVerified` / `verifiedType` fields.
    static func from(payload: JSONValue?) -> VerificationBadge {
        guard let payload else { return .unverified }
        if let verification = payload["verification"] ?? payload["publicIdentity"]?["verification"] {
            let badge = VerificationBadge(json: verification)
            if badge.isVerified { return badge }
        }
        let verified = payload["isVerified"]?.bool ?? payload["verified"]?.bool ?? false
        guard verified else { return .unverified }
        let type = VerificationType(parsing: payload["verifiedType"]?.string ?? payload["verificationType"]?.string)
        if let type {
            return VerificationBadge(isVerified: true, type: type, mark: mark(for: type), verifiedBy: nil)
        }
        return .legacyVerified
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

    /// True when the account was verified by a trusted-verifier organisation
    /// (Bluesky model): either the mark says so or a verifier is named.
    var isTrustedVerifier: Bool {
        verifiedBy != nil || mark == .trustedVerifierSeal
    }

    var accessibilityLabel: String {
        if let verifiedBy {
            return "Verified by \(verifiedBy.name)"
        }
        return mark.title
    }

    /// One-line explainer for the badge sheet and the settings page.
    var explainer: String {
        if let verifiedBy {
            return "This account was verified by \(verifiedBy.name), an approved trusted verifier. Verification confirms identity — it is never bought."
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
        case .trustedVerifierSeal:
            return "This account was verified by an approved trusted verifier. Verification confirms identity — it is never bought."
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
        guard let appealId = json["appealId"]?.string, !appealId.isEmpty,
              let applicationId = json["applicationId"]?.string, !applicationId.isEmpty,
              let revision = json["revision"]?.int else { return nil }
        self.appealId = appealId
        self.applicationId = applicationId
        self.state = VerificationAccountState(parsing: json["state"]?.string)
        self.statement = VerificationModels.trimmed(json["statement"]?.string)
        self.reviewReason = VerificationModels.trimmed(json["reviewReason"]?.string)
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
