import Foundation
import CryptoKit

/// Present on `401 STEP_UP_REQUIRED` when the server sends it. Older servers omit both fields.
struct StepUpRequirement: Equatable, Sendable {
    var action: String?
    var maxAgeSeconds: Int?
}

/// One entry of the structured dependency details the server sends with
/// `DEPENDENCY_UNSATISFIED` (in `error.details.missing`) and
/// `DEPENDENCY_BLOCKED` (in `error.details.dependants`).
/// The validated `error.details.reason` of a refusal whose top-level
/// code is from the frozen v1 set (Live sends FORBIDDEN/CONFLICT/… with
/// the Live-specific meaning in the reason), plus the follower counts
/// the Live follower refusal carries. Only `LIVE_` reasons are carried:
/// every other caller's `.rejected` handling is exactly as it was.
struct APIErrorReason: Equatable, Sendable {
    var reason: String
    var followers: Int?
    var minFollowers: Int?
}

struct APIDependencyDetail: Equatable, Sendable {
    let moduleId: String
    let versionRange: String?
    let state: String?
}

enum APIError: Error, LocalizedError, Equatable {
    case unconfigured, unauthenticated, secureStorage, invalidResponse, accountChanged
    /// A non-envelope 404: the route is not registered on this server
    /// build (Fastify's default `{"message":"Route ... not found"}`),
    /// as opposed to an envelope 404, where a live route says the
    /// RESOURCE is missing. Deliberately its own case, not
    /// `rejected(404, "NOT_FOUND")`: that spelling would make the
    /// messaging v2 probe (envelope NOT_FOUND = deployed) read an
    /// undeployed route as live, and would let every "404 = already
    /// gone" caller — session revocation, draft/collection delete
    /// queues, installation descriptors — treat a missing route as a
    /// completed delete. Only `isRouteNotFound` callers change.
    case routeNotFound
    case rejected(Int, String)
    /// A dependency guard refused the request (409 `DEPENDENCY_UNSATISFIED` or
    /// `DEPENDENCY_BLOCKED`); the third value names the modules involved, from
    /// `error.details.missing` / `error.details.dependants`.
    case dependencyRejected(Int, String, [APIDependencyDetail])
    /// A refusal carrying a validated `LIVE_` `details.reason`. The
    /// top-level code stays the frozen one the server sent; the reason
    /// is never guessed from it.
    case reasonRejected(Int, String, APIErrorReason)
    /// Session is still valid; the action needs a recent re-auth. Optional `action` and
    /// `maxAgeSeconds` come from `error.details` when the server provides them.
    case stepUpRequired(StepUpRequirement)

    var errorDescription: String? { userFacingMessage }

    /// Safe copy for UI. Raw status/code stay available via `diagnosticDescription`.
    var userFacingMessage: String {
        switch self {
        case .unconfigured: "Greenfield is not configured."
        case .unauthenticated: "Sign in to modula to continue."
        case .secureStorage: "Secure session storage is unavailable."
        case .invalidResponse: "Greenfield returned an unsupported response."
        case .routeNotFound: "This isn’t available on this server yet."
        case .accountChanged: "The account changed. Open the module again."
        case .rejected(_, "INVALID_CREDENTIALS"): "Email or password is incorrect."
        case .rejected(_, "UNAUTHENTICATED"): "Sign in to modula to continue."
        case .rejected(_, "ACCOUNT_INACTIVE"), .rejected(_, "ACCOUNT_DISABLED"):
            "This account is not active. Verify your email or contact support."
        case .rejected(_, "EMAIL_NOT_VERIFIED"), .rejected(_, "VERIFICATION_REQUIRED"), .rejected(_, "EMAIL_VERIFICATION_REQUIRED"):
            "Verify your email before signing in."
        case .rejected(_, "RATE_LIMITED"), .rejected(_, "TOO_MANY_REQUESTS"):
            "Too many attempts. Try again shortly."
        case .rejected(_, "STEP_UP_REQUIRED"), .rejected(_, "FORBIDDEN_STEP_UP"), .stepUpRequired:
            "Confirm your password to continue."
        case .dependencyRejected(_, "DEPENDENCY_UNSATISFIED", _):
            "Some modules this one needs are not installed and enabled yet."
        case .dependencyRejected(_, "DEPENDENCY_BLOCKED", _):
            "Another enabled module needs this module, so it cannot be changed yet."
        case .dependencyRejected:
            "A module dependency is not satisfied. Check the module's dependencies and try again."
        case .rejected(_, "VALIDATION_FAILED"): "Check the details you entered and try again."
        case .rejected(_, "FORBIDDEN"), .rejected(_, "PERMISSION_DENIED"):
            "This module doesn't have permission to change your records. Review its permissions, then try again."
        case .rejected(_, "REVISION_CONFLICT"), .rejected(_, "NOTE_REVISION_CONFLICT"):
            "This record changed. Open it again, then save."
        case .rejected(413, _), .rejected(_, "PAYLOAD_TOO_LARGE"):
            "That file is too large to upload. Try a smaller photo."
        case .rejected(_, "SERVER_UNAVAILABLE"):
            "modula is having trouble right now. Try again in a moment."
        case .rejected(let status, _) where status >= 500:
            "modula is having trouble right now. Try again in a moment."
        case .rejected: "Unable to complete the request. Try again."
        case .reasonRejected(let status, let code, _):
            // Live maps its own reasons; anything reaching here unmapped
            // gets the frozen code's copy, except bare FORBIDDEN module
            // wording, which would be false for a Live refusal.
            code == "FORBIDDEN" ? "Unable to complete the request. Try again."
                : APIError.rejected(status, code).userFacingMessage
        }
    }

    /// Same priority as `userFacingMessage`: specific codes win, then `SERVER_UNAVAILABLE`, then status >= 500.
    /// (Restores #271, lost when Collections/Drafts sync was ported onto main.)
    var isGenericServerFailure: Bool {
        switch self {
        case .rejected(_, "INVALID_CREDENTIALS"),
             .rejected(_, "UNAUTHENTICATED"),
             .rejected(_, "ACCOUNT_INACTIVE"), .rejected(_, "ACCOUNT_DISABLED"),
             .rejected(_, "EMAIL_NOT_VERIFIED"), .rejected(_, "VERIFICATION_REQUIRED"), .rejected(_, "EMAIL_VERIFICATION_REQUIRED"),
             .rejected(_, "RATE_LIMITED"), .rejected(_, "TOO_MANY_REQUESTS"),
             .rejected(_, "STEP_UP_REQUIRED"), .rejected(_, "FORBIDDEN_STEP_UP"),
             .rejected(_, "VALIDATION_FAILED"),
             .rejected(_, "FORBIDDEN"), .rejected(_, "PERMISSION_DENIED"),
             .rejected(_, "REVISION_CONFLICT"), .rejected(_, "NOTE_REVISION_CONFLICT"),
             .rejected(413, _), .rejected(_, "PAYLOAD_TOO_LARGE"):
            false
        case .rejected(_, "SERVER_UNAVAILABLE"):
            true
        case .rejected(let status, _) where status >= 500:
            true
        case .reasonRejected(let status, _, _) where status >= 500:
            true
        default:
            false
        }
    }

    var diagnosticDescription: String {
        switch self {
        case .rejected(let status, let code): return "Greenfield request failed (\(status), \(code))."
        case .dependencyRejected(let status, let code, let details):
            return "Greenfield request failed (\(status), \(code), dependencies=\(details.map(\.moduleId).joined(separator: ",")))."
        case .reasonRejected(let status, let code, let reason):
            return "Greenfield request failed (\(status), \(code), reason=\(reason.reason))."
        case .stepUpRequired(let requirement):
            let action = requirement.action ?? "unspecified"
            let age = requirement.maxAgeSeconds.map(String.init) ?? "unspecified"
            return "Greenfield request failed (401, STEP_UP_REQUIRED, action=\(action), maxAgeSeconds=\(age))."
        default: return userFacingMessage
        }
    }

    var code: String? {
        switch self {
        case .rejected(_, let code): return code
        case .dependencyRejected(_, let code, _): return code
        case .reasonRejected(_, let code, _): return code
        case .stepUpRequired: return "STEP_UP_REQUIRED"
        default: return nil
        }
    }

    /// The modules named by a dependency guard refusal; empty for every other error.
    var dependencyDetails: [APIDependencyDetail] {
        if case .dependencyRejected(_, _, let details) = self { return details }
        return []
    }

    /// P10: a 404 on a GET list endpoint means the route is not registered on this
    /// server build yet (the P10 hashtag-timeline / Explore / topic-feed endpoints
    /// ship with server #364). Callers fall back to already-live data instead of
    /// failing the screen — the fallbacks are pre-deploy safety nets only: once
    /// the server routes answer, the server shapes are used verbatim. A 404 can
    /// also mean "unknown tag" if the server implements the timeline that way —
    /// the search fallback still returns the right content.
    var isRouteNotFound: Bool {
        // The non-envelope 404 is the one a missing route actually
        // sends; until 2026-12-11 it decoded as `invalidResponse`, so
        // every fallback behind this flag (Discover topics / hashtag /
        // explore, Handles) could never fire against a real older
        // server. An envelope 404 stays included for the Discover
        // "unknown tag" case above.
        if case .routeNotFound = self { return true }
        if case .rejected(let status, _) = self, status == 404 { return true }
        if case .reasonRejected(let status, _, _) = self, status == 404 { return true }
        return false
    }

    /// `401 STEP_UP_REQUIRED` means the session is still valid; the action needs a
    /// recent password / passkey / Apple confirmation. It must not be treated as a
    /// revoked token (refresh + sign-out).
    ///
    /// `action` and `maxAgeSeconds` are taken from `error.details` when present and
    /// are nil on older servers that omit them. Callers must not show `maxAgeSeconds`
    /// as a countdown.
    var requiresStepUp: StepUpRequirement? {
        switch self {
        case .stepUpRequired(let requirement):
            return requirement
        case .rejected(_, let code) where Self.isStepUpCode(code):
            return StepUpRequirement(action: nil, maxAgeSeconds: nil)
        default:
            return nil
        }
    }

    static func isStepUpCode(_ code: String) -> Bool {
        code == "STEP_UP_REQUIRED" || code == "FORBIDDEN_STEP_UP"
    }

    static func requiresStepUp(_ error: Error) -> StepUpRequirement? {
        (error as? APIError)?.requiresStepUp
    }

}

struct GreenfieldAccount: Codable, Sendable, Equatable {
    let accountId: String
    let primaryHandle: String
    let status: String
    let email: String?
    let displayName: String?

    init(accountId: String, primaryHandle: String, status: String, email: String? = nil, displayName: String? = nil) {
        self.accountId = accountId
        self.primaryHandle = primaryHandle
        self.status = status
        self.email = email
        self.displayName = displayName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accountId = try c.decode(String.self, forKey: .accountId)
        primaryHandle = try c.decode(String.self, forKey: .primaryHandle)
        status = try c.decode(String.self, forKey: .status)
        email = try c.decodeIfPresent(String.self, forKey: .email)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
    }

    private enum CodingKeys: String, CodingKey {
        case accountId, primaryHandle, status, email, displayName
    }
}

struct CatalogueProduct: Codable, Sendable, Identifiable, Hashable {
    var id: String { moduleId }
    let moduleId: String
    let productKind: String
    let name: String
    let description: String
    let publisherId: String
    let publisherName: String
    let latestVersion: String?
    let status: String
    let installable: Bool
    let platforms: [String]
    let betaClassification: String?
    let installability: Installability?
    /// Server-verified publisher trust (`firstParty`, `verifiedPublisher`,
    /// `reviewedCommunity`, …). The only basis for a verified seal on a
    /// card; absent means no seal, never a guessed one.
    var trustLevel: String? = nil
    /// Registry art for the latest published version (`presentation` on list items).
    var presentation: CataloguePresentation? = nil
    /// Server trust for the release this row names (`trustSummary` on list
    /// items). Absent on older servers and placeholders; absence never
    /// invents a revocation, and presence is never ignored.
    var trustSummary: TrustSummary? = nil
    struct TrustSummary: Codable, Sendable, Hashable {
        let revoked: Bool?
        let quarantined: Bool?
        let verified: Bool?
    }
    var latestRevoked: Bool { trustSummary?.revoked == true }
    var latestQuarantined: Bool { trustSummary?.quarantined == true }
    /// What may be offered as a download or an update. The server already
    /// sets `installable` from verified trust; checking the trust summary
    /// too keeps an inconsistent row fail-closed instead of offering a
    /// revoked, quarantined or explicitly unverified release. Older rows
    /// without a trust summary still use the server's installability flag.
    var downloadable: Bool {
        installable && !latestRevoked && !latestQuarantined && trustSummary?.verified != false
    }
    struct Installability: Codable, Sendable, Hashable { let status: String; let reasonCode: String?; let reason: String? }
}

/// Icon, cover and screenshots the registry serves for a product's latest published
/// version. URLs are registry asset URLs; anything missing means "draw a placeholder".
struct CataloguePresentation: Codable, Sendable, Hashable {
    var version: String?
    var icon: Asset?
    var cover: Asset?
    var screenshots: [Asset]?
    struct Asset: Codable, Sendable, Hashable {
        var url: String?
        var sha256: String?
        var width: Double?
        var height: Double?
        var alt: String?
        var available: Bool?
        /// Only available https assets are loaded.
        var source: URL? { available == false ? nil : ModuleListing.https(url) }
    }

    init(version: String? = nil, icon: Asset? = nil, cover: Asset? = nil, screenshots: [Asset]? = nil) {
        self.version = version; self.icon = icon; self.cover = cover; self.screenshots = screenshots
    }

    /// Lenient decode from a raw registry JSON value; nil when absent or malformed.
    static func from(_ value: JSONValue?) -> CataloguePresentation? {
        guard let value, value["icon"] != nil || value["cover"] != nil || value["screenshots"] != nil,
              let data = try? JSONEncoder().encode(value) else { return nil }
        return try? JSONDecoder().decode(CataloguePresentation.self, from: data)
    }
}

/// The Modula host contract this app implements, as the registry evaluates it: the
/// Product Standard `compatibility.host` / frontend `hostRuntime` range and the adapter
/// manifest's `minimumModulaHostVersion`. It is NOT the App Store marketing version and
/// not a module's version. Bump it only when the app gains host APIs; the registry then
/// blocks (HOST_INCOMPATIBLE) only releases that genuinely require a newer host.
enum ModulaHost {
    static let version = "1.1.0"
}

private struct CataloguePage: Codable, Sendable { let items: [CatalogueProduct] }

private struct SessionTokens: Codable, Sendable {
    let accessToken: String
    let refreshToken: String
    let sessionId: String
    let accessExpiresAt: String
    let refreshExpiresAt: String
    // Checked before every authenticated request: shared formatters instead of
    // allocating two ISO8601DateFormatters per call.
    var accessValid: Bool {
        (ModulaISODate.parse(accessExpiresAt)?.timeIntervalSinceNow ?? 0) > 30
    }
    var refreshValid: Bool {
        (ModulaISODate.parse(refreshExpiresAt)?.timeIntervalSinceNow ?? 0) > 0
    }
}

/// Bound to the current keychain session. This permits only a previously
/// authenticated account to reopen its verified local game cache while offline.
private struct OfflineAccountRecord: Codable, Sendable {
    let sessionId: String
    let account: GreenfieldAccount
}

private struct Envelope<T: Decodable>: Decodable {
    let ok: Bool
    let data: T?
    let error: Failure?
    struct Failure: Decodable {
        let code: String
        let details: Details?
        struct Details: Decodable {
            var action: String?
            var maxAgeSeconds: Int?
            /// Dependency guard details: the unsatisfied requirements on a
            /// `DEPENDENCY_UNSATISFIED` refusal, the enabled dependants on a
            /// `DEPENDENCY_BLOCKED` refusal. Absent on every other failure.
            var missing: [DependencyEntry]?
            var dependants: [DependencyEntry]?
            var reason: String?
            var followers: Int?
            var minFollowers: Int?

            struct DependencyEntry: Decodable {
                let moduleId: String
                let versionRange: String?
                let state: String?

                enum CodingKeys: String, CodingKey { case moduleId, versionRange, state }

                init(from decoder: Decoder) throws {
                    let container = try decoder.container(keyedBy: CodingKeys.self)
                    moduleId = try container.decode(String.self, forKey: .moduleId)
                    versionRange = try container.decodeIfPresent(String.self, forKey: .versionRange)
                    state = try container.decodeIfPresent(String.self, forKey: .state)
                }
            }

            enum CodingKeys: String, CodingKey { case action, maxAgeSeconds, missing, dependants, reason, followers, minFollowers }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                action = try container.decodeIfPresent(String.self, forKey: .action)
                if let int = try? container.decodeIfPresent(Int.self, forKey: .maxAgeSeconds) {
                    maxAgeSeconds = int
                } else if let double = try? container.decodeIfPresent(Double.self, forKey: .maxAgeSeconds) {
                    maxAgeSeconds = Int(double)
                } else {
                    maxAgeSeconds = nil
                }
                // A malformed dependency list must not fail the whole envelope.
                missing = try? container.decode([DependencyEntry].self, forKey: .missing)
                dependants = try? container.decode([DependencyEntry].self, forKey: .dependants)
                reason = try? container.decodeIfPresent(String.self, forKey: .reason)
                followers = try? container.decodeIfPresent(Int.self, forKey: .followers)
                minFollowers = try? container.decodeIfPresent(Int.self, forKey: .minFollowers)
            }
        }

        enum CodingKeys: String, CodingKey { case code, details }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            code = try container.decode(String.self, forKey: .code)
            // Older or partial details must not fail the whole envelope.
            details = try? container.decode(Details.self, forKey: .details)
        }
    }
}

struct PasswordResetRequestResult: Codable, Sendable {
    let requested: Bool
}

actor GreenfieldClient {
    private let baseURL: URL?
    private let transport: URLSession
    private let artifactTransport: URLSession
    private let keychain: KeychainStore
    private var studioGitHubStore: KeychainStore { KeychainStore(namespace: keychain.namespace + "|studio-github") }
    private let offlineAccountKeychain: KeychainStore
    private var tokens: SessionTokens?
    private var refreshTask: Task<SessionTokens, Error>?
    private var epoch = 0
    /// Which account revalidation started last. Only that one may write the
    /// account id and the offline cache: a slow read that a newer revalidation
    /// has superseded can land after it, carrying a state the server no longer
    /// holds (for example the username from before a change this device made).
    private var accountRevalidationSequence = 0
    private var accountID: String?
    private var sessionInvalidated: (@Sendable () -> Void)?
    private var authFailureDetails: [String: GreenfieldFailureDetails] = [:]

    /// Called (off the main actor) when the server rejects the session and a refresh
    /// can't recover it, so the app can leave the signed-in state instead of silently
    /// carrying a dead token (prod: POST /v1/stories → 401 after the session was revoked).
    func setSessionInvalidationHandler(_ handler: (@Sendable () -> Void)?) { sessionInvalidated = handler }

    // MARK: Acting-as (Company Pages §3)

    /// The acting actor the client currently writes as, when it is not
    /// the account's primary actor. Set only by `ActingActorStore`;
    /// client state is a convenience — the server authorises the
    /// `X-Acting-Actor` header per request and fails closed.
    private var actingActorId: String?
    private var actingActorRejectionHandler: (@Sendable () -> Void)?
    private var primaryOnlyEngagementHandler: (@Sendable (PrimaryOnlyEngagement) -> Void)?

    func setActingActorId(_ actorId: String?) { actingActorId = actorId }

    /// The current acting actor, for stores that key per-actor state
    /// (composer/comment drafts) by it.
    func currentActingActorId() -> String? { actingActorId }

    /// Called when a write carrying `X-Acting-Actor` is refused with
    /// FORBIDDEN — the acting context is stale (role revoked, identity
    /// transferred away). The handler drops the client back to the
    /// primary actor VISIBLY (DESIGN §8 rule 3); it never retries the
    /// write under another name.
    func setActingActorRejectionHandler(_ handler: (@Sendable () -> Void)?) {
        actingActorRejectionHandler = handler
    }

    func setPrimaryOnlyEngagementHandler(
        _ handler: (@Sendable (PrimaryOnlyEngagement) -> Void)?
    ) {
        primaryOnlyEngagementHandler = handler
    }

    /// The seam every primary-only engagement write checks BEFORE any
    /// optimistic state or request. While a non-primary identity is
    /// acting the write is paused and the shell is told why, in place;
    /// as the primary nothing changes. The client is the one acting
    /// state every store already holds, so feed, detail, Reels and
    /// profile cannot drift apart.
    func primaryOnlyEngagementIsPaused(_ action: PrimaryOnlyEngagement) -> Bool {
        guard actingActorId != nil else { return false }
        primaryOnlyEngagementHandler?(action)
        return true
    }

    /// Non-secret origin label for diagnostics (fixture vs production host).
    var apiOriginHost: String? { baseURL?.host }
    var apiOriginIdentifier: String? {
        guard let baseURL, let scheme = baseURL.scheme, let host = baseURL.host else { return nil }
        return "\(scheme)://\(host)\(baseURL.port.map { ":\($0)" } ?? "")"
    }

    /// A payload media URL made playable: absolute HTTPS as sent, or a
    /// relative `/v1/…` path resolved against this client's HTTPS origin.
    /// Anything else (plain HTTP, another host smuggled in a relative URL,
    /// credentials, traversal) is nil. See `GreenfieldMediaURLResolver`.
    func resolvedMediaURL(_ url: URL?) -> URL? {
        GreenfieldMediaURLResolver.resolve(url, baseURL: baseURL)
    }

    /// The same resolution as a value, so a page of payloads is resolved
    /// in one pass instead of an actor hop per URL.
    func mediaURLResolver() -> @Sendable (URL?) -> URL? {
        let baseURL = baseURL
        return { GreenfieldMediaURLResolver.resolve($0, baseURL: baseURL) }
    }

    init(baseURL: URL?, transport: URLSession = .shared) {
        self.keychain = KeychainStore(namespace: baseURL?.absoluteString ?? "unconfigured")
        self.offlineAccountKeychain = KeychainStore(namespace: (baseURL?.absoluteString ?? "unconfigured") + "|offline-account")
        self.baseURL = baseURL
        if transport === URLSession.shared {
            // Never use URLSession.shared (and its URLCache) for credential or API calls.
            // The server sends Cache-Control: no-store (#203); the client must not store them either.
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.httpCookieAcceptPolicy = .never
            configuration.httpShouldSetCookies = false
            let session = URLSession(configuration: configuration)
            self.transport = session
            self.artifactTransport = session
        } else {
            // Preserve injected transports, including the isolated-network test session.
            self.transport = transport
            self.artifactTransport = transport
        }
    }

    /// Instant launch: the account saved with this exact session, with no network.
    /// The caller revalidates with `restore()` right after the shell is on screen.
    func cachedRestore() -> GreenfieldAccount? {
        guard let data = try? keychain.load(),
              let stored = try? JSONDecoder().decode(SessionTokens.self, from: data),
              stored.refreshValid,
              let cached = try? offlineAccountKeychain.load(),
              let record = try? JSONDecoder().decode(OfflineAccountRecord.self, from: cached),
              record.sessionId == stored.sessionId,
              record.account.status == "active" else { return nil }
        tokens = stored
        accountID = record.account.accountId
        return record.account
    }

    func currentAccountID() -> String? { accountID }

    /// The account and session epoch a piece of work belongs to,
    /// captured together on the actor. Work that waits on something
    /// unauthenticated first (a module media download, say) threads
    /// this through to the authenticated write it ends in: the write
    /// refuses, on the actor and before any request is built, if the
    /// account changed or even the same account signed out and back
    /// in meanwhile. Capturing the epoch only when the request
    /// starts, as `authenticated` does on its own, would happily
    /// adopt whoever is signed in by then.
    struct AccountBinding: Equatable, Sendable {
        var accountID: String
        var epoch: Int
    }

    func currentAccountBinding() -> AccountBinding? {
        accountID.map { AccountBinding(accountID: $0, epoch: epoch) }
    }

    func isCurrent(_ binding: AccountBinding) -> Bool {
        accountID == binding.accountID && epoch == binding.epoch
    }

    func studioGitHubCredential(_ binding: AccountBinding, clientID: String) throws -> StudioGitHub.Credential? {
        try requireCurrent(binding)
        guard let session = tokens?.sessionId, !session.isEmpty else { throw APIError.unauthenticated }
        guard let data = try studioGitHubStore.load() else { return nil }
        guard let link = try? JSONDecoder().decode(StudioGitHub.LinkedSession.self, from: data),
              link.matches(binding.accountID, sessionID: session, clientID: clientID, now: Date()) else {
            try studioGitHubStore.clear()
            return nil
        }
        return link.credential
    }

    func linkStudioGitHub(_ credential: StudioGitHub.Credential, for binding: AccountBinding) throws {
        try Task.checkCancellation()
        try requireCurrent(binding)
        guard let session = tokens?.sessionId, !session.isEmpty else { throw APIError.unauthenticated }
        guard credential.usable(for: StudioGitHub().clientID, now: Date()),
              try studioGitHubCredential(binding, clientID: credential.clientID) == nil else {
            throw StudioGitHub.Failure.changed
        }
        let link = StudioGitHub.LinkedSession(credential: credential, account: binding.accountID, session: session)
        try studioGitHubStore.save(JSONEncoder().encode(link))
    }

    func disconnectStudioGitHub(_ binding: AccountBinding, ifMatching expected: StudioGitHub.Credential? = nil) throws {
        try requireCurrent(binding)
        if let expected, try studioGitHubCredential(binding, clientID: expected.clientID) != expected { return }
        try studioGitHubStore.clear()
    }

    private func requireCurrent(_ binding: AccountBinding?) throws {
        if let binding, !isCurrent(binding) { throw APIError.accountChanged }
    }

    /// The binding for work prepared under `expectedAccountID`, or nil
    /// when the work names no account. Throws, before any request is
    /// built, when a different account (or none) is signed in now, so
    /// work queued under one account can never adopt the next session
    /// just because it reached the network after a switch.
    func accountBinding(expectedAccountID: String?) throws -> AccountBinding? {
        guard let expectedAccountID, !expectedAccountID.isEmpty else { return nil }
        guard accountID == expectedAccountID else { throw APIError.accountChanged }
        return AccountBinding(accountID: expectedAccountID, epoch: epoch)
    }

    /// Background check after `cachedRestore()`, and the network-only refresh
    /// after an account change. Uses the live token state (no keychain
    /// re-read), so it can't race a token refresh that is already in flight.
    ///
    /// The read never joins a coalesced GET that is already in flight
    /// (`coalesceGET: false`): identical concurrent GETs normally share one
    /// round trip, so a slow `/v1/accounts/me` started before a username
    /// change — processed by the server before the POST committed, delivered
    /// after it — would otherwise be handed to the post-change refresh as a
    /// proven network read, and the pre-change handle would outrank the one
    /// the server just confirmed. A revalidation therefore always starts its
    /// own request, when it is called. Only the revalidation that started
    /// last writes the account id and the offline cache, so that slow earlier
    /// read cannot write the stale account back when it finally lands either.
    func revalidateAccount() async throws -> GreenfieldAccount {
        accountRevalidationSequence += 1
        let sequence = accountRevalidationSequence
        let account: GreenfieldAccount = try await authenticated("GET", path: "/v1/accounts/me", coalesceGET: false)
        guard account.status == "active" else { throw APIError.unauthenticated }
        if sequence == accountRevalidationSequence {
            accountID = account.accountId
            if let current = tokens {
                try? offlineAccountKeychain.save(JSONEncoder().encode(OfflineAccountRecord(sessionId: current.sessionId, account: account)))
            }
        }
        return account
    }

    func restore() async throws -> GreenfieldAccount? {
        guard let data = try keychain.load() else { return nil }
        let stored = try JSONDecoder().decode(SessionTokens.self, from: data)
        tokens = stored
        do {
            _ = try await accessToken()
            let account: GreenfieldAccount = try await authenticated("GET", path: "/v1/accounts/me")
            guard account.status == "active" else { throw APIError.unauthenticated }
            accountID = account.accountId
            if let current = tokens {
                try? offlineAccountKeychain.save(JSONEncoder().encode(OfflineAccountRecord(sessionId: current.sessionId, account: account)))
            }
            return account
        } catch {
            guard Self.isConnectivityFailure(error), stored.refreshValid,
                  let cached = try? offlineAccountKeychain.load(),
                  let record = try? JSONDecoder().decode(OfflineAccountRecord.self, from: cached),
                  record.sessionId == stored.sessionId,
                  record.account.status == "active" else { throw error }
            accountID = record.account.accountId
            return record.account
        }
    }

    func signIn(email: String, password: String) async throws -> GreenfieldAccount {
        epoch += 1
        let generation = epoch
        refreshTask?.cancel(); refreshTask = nil
        let issued: SessionTokens = try await send("POST", path: "/v1/sessions", body: .object([
            "email": .string(email),
            "password": .string(password)
        ]))
        let account: GreenfieldAccount = try await send("GET", path: "/v1/accounts/me", bearer: issued.accessToken)
        guard generation == epoch, account.status == "active" else { throw APIError.accountChanged }
        try? offlineAccountKeychain.clear()
        try? studioGitHubStore.clear()
        try keychain.save(JSONEncoder().encode(issued))
        try? offlineAccountKeychain.save(JSONEncoder().encode(OfflineAccountRecord(sessionId: issued.sessionId, account: account)))
        tokens = issued; accountID = account.accountId
        return account
    }

    /// Bounded retries for the sign-out revocation DELETE: 3 attempts total.
    private static let signOutRevocationAttempts = 3
    /// Shorter than the default 20s request timeout so a black-holed network
    /// can't stretch sign-out past ~30s (3 x 10s + 1.5s backoff). The server
    /// answers this call in milliseconds when it is reachable.
    private static let signOutRevocationTimeout: TimeInterval = 10

    /// Revokes the server session before local tokens are cleared, retrying
    /// transient failures while the bearer token is still held. A failed DELETE
    /// used to leave a live session the app could never revoke: local tokens
    /// were cleared first, then the DELETE fired once with no retry. Local
    /// sign-out still always completes -- even if revocation is never confirmed,
    /// the stored tokens are cleared and the last error is rethrown so the
    /// caller can say so (AuthenticationStore keeps its existing message).
    func signOut() async throws {
        let bearer = tokens?.accessToken
        epoch += 1; refreshTask?.cancel(); refreshTask = nil
        try? studioGitHubStore.clear()
        var revocationError: Error?
        if let bearer {
            for attempt in 0..<Self.signOutRevocationAttempts {
                do {
                    let _: JSONValue = try await send("DELETE", path: "/v1/sessions/current", bearer: bearer, timeout: Self.signOutRevocationTimeout)
                    revocationError = nil
                    break
                } catch {
                    revocationError = error
                    guard Self.isSignOutRetryable(error), attempt + 1 < Self.signOutRevocationAttempts else { break }
                    // Backoff 0.5s, then 1s. A cancelled sleep just retries at once.
                    try? await Task.sleep(nanoseconds: Self.signOutRetryDelayNanoseconds(attempt: attempt))
                }
            }
        }
        tokens = nil; accountID = nil
        try keychain.clear()
        try? offlineAccountKeychain.clear()
        if let revocationError { throw revocationError }
    }

    func requestPasswordReset(email: String) async throws -> PasswordResetRequestResult {
        try await send("POST", path: "/v1/accounts/forgot-password", body: .object(["email": .string(email)]))
    }

    func catalogue() async throws -> [CatalogueProduct] {
        let page: CataloguePage = try await send("GET", path: "/v1/registry/products")
        return page.items
    }

    func installedModuleIDs() async throws -> Set<String> {
        let value: JSONValue = try await authenticated("GET", path: "/v1/modules/installed")
        return Self.installedIDs(from: value)
    }

    nonisolated static func installedIDs(from value: JSONValue) -> Set<String> {
        let items: [JSONValue]
        if case .array(let values) = value { items = values }
        else if case .array(let values) = value["items"] { items = values }
        else { return [] }
        return Set(items.compactMap { item in
            item["moduleId"]?.string ?? item["module_id"]?.string ?? item["productId"]?.string
        })
    }

    /// Installations with their lifecycle status and version (`GET /v1/modules/installed`).
    func installedModules(expectedAccount: AccountBinding? = nil) async throws -> [ModuleInstallation] {
        let value: JSONValue = try await authenticated("GET", path: "/v1/modules/installed", expectedAccount: expectedAccount)
        return try Self.installations(from: value)
    }

    /// Only a well-formed list proves absence. A malformed response must
    /// never settle an uninstall or grant execution to a status-less row.
    nonisolated static func installations(from value: JSONValue) throws -> [ModuleInstallation] {
        guard let items = value.array ?? value["items"]?.array else { throw APIError.invalidResponse }
        var seen = Set<String>()
        return try items.map { item in
            guard let id = item["moduleId"]?.string ?? item["module_id"]?.string ?? item["productId"]?.string,
                  !id.isEmpty, seen.insert(id).inserted else { throw APIError.invalidResponse }
            // Legacy ID-only responses show ownership. Only an explicit
            // server state can make a row runnable or trigger enablement.
            return ModuleInstallation(moduleId: id, status: item["status"]?.string ?? "unknown", version: item["version"]?.string)
        }
    }

    /// Contribution rows for this account (`GET /v1/modules/contributions`).
    /// The envelope `data` is the row array; an `{items: [...]}` wrapper is
    /// tolerated, like `installations(from:)` (server `contribution-service.ts`).
    func moduleContributions() async throws -> [ModuleContribution] {
        let value: JSONValue = try await authenticated("GET", path: "/v1/modules/contributions")
        return Self.contributions(from: value)
    }

    nonisolated static func contributions(from value: JSONValue) -> [ModuleContribution] {
        let items = value.array ?? value["items"]?.array ?? []
        return items.compactMap { ModuleContribution(json: $0) }
    }

    /// Public store listing for one module (`GET /v1/registry/modules/:id`).
    func moduleListing(_ moduleID: String) async throws -> ModuleListing {
        guard let path = Self.modulePath(moduleID) else { throw APIError.invalidResponse }
        let value: JSONValue = try await send("GET", path: "/v1/registry/modules/\(path)")
        guard let listing = ModuleListing(json: value), listing.moduleId == moduleID else { throw APIError.invalidResponse }
        return listing
    }

    /// Account-relative dependency resolution for one module
    /// (`GET /v1/modules/:moduleId/dependency-resolution`): the declared
    /// dependencies with this account's state for each, the topological
    /// install order and whether the module is installable at all.
    func moduleDependencyResolution(_ moduleID: String) async throws -> ModuleDependencyResolution {
        guard let path = Self.modulePath(moduleID) else { throw APIError.invalidResponse }
        let resolution: ModuleDependencyResolution = try await authenticated("GET", path: "/v1/modules/\(path)/dependency-resolution")
        return resolution
    }

    /// Lifecycle mutations. All are idempotent on the server via `idempotencyKey`, so the
    /// single 401-refresh retry in `authenticated` cannot double-apply them.
    func installModule(_ moduleID: String, version: String?, approvedPermissions: [String], idempotencyKey: String,
                       packageLockSha256: String? = nil, cachedPublicDigests: [String] = [], expectedAccount: AccountBinding? = nil) async throws -> String? {
        guard let path = Self.modulePath(moduleID) else { throw APIError.invalidResponse }
        var body: [String: JSONValue] = ["platform": .string("ios"), "hostVersion": .string(ModulaHost.version), "idempotencyKey": .string(idempotencyKey)]
        if let version { body["version"] = .string(version) }
        if let packageLockSha256 {
            guard InstallDescriptorVerifier.isHex64(packageLockSha256) else { throw APIError.invalidResponse }
            body["packageLockSha256"] = .string(packageLockSha256)
            body["cachedPublicDigests"] = .array(cachedPublicDigests.map(JSONValue.string))
        }
        if !approvedPermissions.isEmpty { body["approvedPermissions"] = .array(approvedPermissions.map(JSONValue.string)) }
        let value: JSONValue = try await authenticated("POST", path: "/v1/modules/\(path)/install", body: .object(body), expectedAccount: expectedAccount)
        return value["status"]?.string
    }

    func packageInstallPlan(_ moduleID: String, version: String?, cachedPublicDigests: [String]) async throws -> PackageInstallPlan {
        guard let path = Self.modulePath(moduleID), cachedPublicDigests.allSatisfy(InstallDescriptorVerifier.isHex64) else {
            throw APIError.invalidResponse
        }
        var body: [String: JSONValue] = ["platform": .string("ios"), "hostVersion": .string(ModulaHost.version),
                                         "cachedPublicDigests": .array(cachedPublicDigests.map(JSONValue.string))]
        if let version { body["version"] = .string(version) }
        let value: JSONValue = try await authenticated("POST", path: "/v1/modules/\(path)/package-install-plan", body: .object(body))
        guard let plan = PackageInstallPlan(json: value, requested: moduleID) else { throw APIError.invalidResponse }
        return plan
    }

    /// GUBIC install-plan (`POST /v1/gubic/games/:gameId/install-plan`).
    /// Same `modula.package-lock.1` closure as the module plan, resolved
    /// game-side by the server: the game-content package plus its Gubic
    /// runtime. Games must use this endpoint, never the generic modules
    /// plan — the modules endpoint does not scope the closure to the game.
    func gameInstallPlan(_ gameID: String, cachedPublicDigests: [String]) async throws -> PackageInstallPlan {
        guard cachedPublicDigests.allSatisfy(InstallDescriptorVerifier.isHex64) else {
            throw APIError.invalidResponse
        }
        var body: [String: JSONValue] = ["platform": .string("ios"), "hostVersion": .string(ModulaHost.version),
                                         "cachedPublicDigests": .array(cachedPublicDigests.map(JSONValue.string))]
        let value: JSONValue = try await authenticated("POST", path: "/v1/gubic/games/\(GubicAPI.encode(gameID))/install-plan", body: .object(body))
        guard let plan = PackageInstallPlan(json: value, requested: gameID) else { throw APIError.invalidResponse }
        return plan
    }

    func enableModule(_ moduleID: String, idempotencyKey: String, expectedAccount: AccountBinding? = nil) async throws {
        guard let path = Self.modulePath(moduleID) else { throw APIError.invalidResponse }
        let _: JSONValue = try await authenticated("POST", path: "/v1/modules/\(path)/enable", body: .object(["idempotencyKey": .string(idempotencyKey)]), expectedAccount: expectedAccount)
    }

    /// Per-account, per-contribution toggle (server D6/S3, migration 139):
    /// one panel tab off while its module stays on. The server upsert is
    /// naturally idempotent, so no idempotency key is required.
    func setContributionEnabled(moduleID: String, contributionKey: String, enabled: Bool) async throws {
        guard let path = Self.modulePath(moduleID),
              contributionKey.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,255}$", options: .regularExpression) != nil
        else { throw APIError.invalidResponse }
        let _: JSONValue = try await authenticated(
            "POST",
            path: "/v1/modules/\(path)/contributions/\(contributionKey)/\(enabled ? "enable" : "disable")",
            body: .object([:]))
    }

    /// Permissions the account has already approved for the installed release.
    func grantedModulePermissions(_ moduleID: String) async throws -> [String] {
        guard let path = Self.modulePath(moduleID) else { throw APIError.invalidResponse }
        let value: JSONValue = try await authenticated("GET", path: "/v1/modules/\(path)/installation-descriptor")
        return try Self.grantedPermissions(from: value)
    }

    /// Audit 11: only a real `effectiveCapabilities` array of strings is a
    /// grant list — an empty one honestly means nothing is granted. A
    /// missing or malformed review throws instead of collapsing into `[]`,
    /// which the page would have shown as "nothing granted".
    nonisolated static func grantedPermissions(from value: JSONValue) throws -> [String] {
        guard let capabilities = value["permissionReview"]?["effectiveCapabilities"]?.array else {
            throw APIError.invalidResponse
        }
        let grants = capabilities.compactMap(\.string)
        guard grants.count == capabilities.count else { throw APIError.invalidResponse }
        return grants
    }

    func reviewModulePermissions(_ moduleID: String, approvedPermissions: [String], idempotencyKey: String) async throws {
        guard let path = Self.modulePath(moduleID) else { throw APIError.invalidResponse }
        let _: JSONValue = try await authenticated("POST", path: "/v1/modules/\(path)/permissions/review", body: .object([
            "approvedPermissions": .array(approvedPermissions.map(JSONValue.string)),
            "idempotencyKey": .string(idempotencyKey),
        ]))
    }

    func updateModule(_ moduleID: String, version: String, approvedPermissionIncrease: Bool, idempotencyKey: String, expectedAccount: AccountBinding? = nil) async throws {
        guard let path = Self.modulePath(moduleID) else { throw APIError.invalidResponse }
        let _: JSONValue = try await authenticated("POST", path: "/v1/modules/\(path)/update", body: .object([
            "version": .string(version), "platform": .string("ios"), "hostVersion": .string(ModulaHost.version),
            "approvedPermissionIncrease": .bool(approvedPermissionIncrease), "idempotencyKey": .string(idempotencyKey),
        ]), expectedAccount: expectedAccount)
    }

    /// Registry versions of a module relative to this account's installation
    /// (`GET /v1/modules/:id/versions`), gated by registry trust and iOS compatibility.
    func moduleVersions(_ moduleID: String) async throws -> ModuleVersionList {
        guard let path = Self.modulePath(moduleID) else { throw APIError.invalidResponse }
        let value: JSONValue = try await authenticated("GET", path: "/v1/modules/\(path)/versions?platform=ios&hostVersion=\(ModulaHost.version)")
        guard let list = ModuleVersionList(json: value) else { throw APIError.invalidResponse }
        return list
    }

    /// Dry run of a version switch: permission changes, warnings and the target release's
    /// install descriptor (`POST /v1/modules/:id/version-preview`). Changes nothing.
    func previewModuleVersion(_ moduleID: String, version: String) async throws -> ModuleVersionPreview {
        guard let path = Self.modulePath(moduleID) else { throw APIError.invalidResponse }
        let value: JSONValue = try await authenticated("POST", path: "/v1/modules/\(path)/version-preview", body: .object([
            "version": .string(version), "platform": .string("ios"), "hostVersion": .string(ModulaHost.version),
        ]))
        guard let preview = ModuleVersionPreview(json: value) else { throw APIError.invalidResponse }
        return preview
    }

    /// Public registry facts for one immutable release, used to verify descriptors.
    func registryReleaseFacts(_ moduleID: String, version: String) async throws -> ModuleRegistryReleaseFacts {
        guard let path = Self.modulePath(moduleID),
              let encoded = version.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: ".-+"))) else { throw APIError.invalidResponse }
        let value: JSONValue = try await send("GET", path: "/v1/registry/modules/\(path)/versions/\(encoded)")
        guard let facts = ModuleRegistryReleaseFacts(json: value) else { throw APIError.invalidResponse }
        return facts
    }

    /// Switches an installation to an exact registry version (upgrade or downgrade). Returns
    /// the target release's install descriptor issued with the transition.
    func switchModuleVersion(_ moduleID: String, version: String, approvedPermissions: [String], acknowledgeDowngradeRisk: Bool, idempotencyKey: String,
                             packageLockSha256: String? = nil, cachedPublicDigests: [String] = [], expectedAccount: AccountBinding? = nil) async throws -> ModuleInstallDescriptor? {
        guard let path = Self.modulePath(moduleID) else { throw APIError.invalidResponse }
        var body: [String: JSONValue] = [
            "version": .string(version),
            "platform": .string("ios"),
            "hostVersion": .string(ModulaHost.version),
            "approvedPermissions": .array(approvedPermissions.map(JSONValue.string)),
            "acknowledgeDowngradeRisk": .bool(acknowledgeDowngradeRisk),
            "idempotencyKey": .string(idempotencyKey),
        ]
        if let packageLockSha256 {
            guard InstallDescriptorVerifier.isHex64(packageLockSha256),
                  cachedPublicDigests.allSatisfy(InstallDescriptorVerifier.isHex64) else { throw APIError.invalidResponse }
            body["packageLockSha256"] = .string(packageLockSha256)
            body["cachedPublicDigests"] = .array(cachedPublicDigests.map(JSONValue.string))
        }
        let value: JSONValue = try await authenticated("POST", path: "/v1/modules/\(path)/update", body: .object(body), expectedAccount: expectedAccount)
        return value["descriptor"].flatMap(ModuleInstallDescriptor.init(json:))
    }

    /// The installed release's frontend, hosted on the API (`GET /v1/modules/:id/frontend`).
    /// The phone caches these bytes the way a game caches a downloaded patch.
    func installedProductFrontend(_ moduleID: String) async throws -> HostedModuleFrontend {
        guard let path = Self.modulePath(moduleID) else { throw APIError.invalidResponse }
        let value: JSONValue = try await authenticated("GET", path: "/v1/modules/\(path)/frontend")
        guard let hosted = HostedModuleFrontend(json: value) else { throw APIError.invalidResponse }
        return hosted
    }

    /// Module installation settings values (`GET /v1/modules/:id/settings`).
    func moduleSettings(_ moduleID: String) async throws -> JSONValue {
        guard let path = Self.modulePath(moduleID) else { throw APIError.invalidResponse }
        return try await authenticated("GET", path: "/v1/modules/\(path)/settings")
    }

    /// Module installation settings schema and defaults (`GET /v1/modules/:id/settings-schema`).
    func moduleSettingsSchema(_ moduleID: String) async throws -> JSONValue {
        guard let path = Self.modulePath(moduleID) else { throw APIError.invalidResponse }
        return try await authenticated("GET", path: "/v1/modules/\(path)/settings-schema")
    }

    /// Save module installation settings (`PATCH /v1/modules/:id/settings`).
    func patchModuleSettings(_ moduleID: String, values: JSONValue) async throws -> JSONValue {
        guard let path = Self.modulePath(moduleID) else { throw APIError.invalidResponse }
        return try await authenticated("PATCH", path: "/v1/modules/\(path)/settings", body: values)
    }

    /// The immutable distribution descriptor carries installation-scoped game
    /// artifact digests for the exact release selected by Product Hub.
    func gameReleaseDescriptor(_ releaseID: String) async throws -> JSONValue {
        guard releaseID.range(of: "^[A-Za-z0-9._:-]{3,240}$", options: .regularExpression) != nil else {
            throw APIError.invalidResponse
        }
        return try await authenticated("GET", path: "/v1/registry/releases/\(releaseID)/descriptor?platform=ios&hostVersion=\(ModulaHost.version)")
    }

    /// The account's exact installed release and permission review, issued by
    /// the distribution service. The release descriptor alone is public and
    /// cannot authorize a launch.
    func installedDistributionDescriptor(_ moduleID: String, expectedAccount: AccountBinding? = nil) async throws -> JSONValue {
        guard let path = Self.modulePath(moduleID) else { throw APIError.invalidResponse }
        return try await authenticated("GET", path: "/v1/modules/\(path)/installation-descriptor?platform=ios&hostVersion=\(ModulaHost.version)", expectedAccount: expectedAccount)
    }

    /// Downloads an immutable registry artifact and requires the expected SHA-256.
    func downloadVerifiedArtifact(ref: String, expectedSha256: String, maximumBytes: Int = 1_048_576,
                                  expectedAccount: AccountBinding? = nil) async throws -> Data {
        try requireCurrent(expectedAccount)
        guard InstallDescriptorVerifier.isHex64(expectedSha256) else { throw APIError.invalidResponse }
        guard let baseURL else { throw APIError.invalidResponse }
        let url = try Self.registryArtifactURL(ref: ref, expectedSha256: expectedSha256, baseURL: baseURL)
        var request = try await mediaRequest(for: url)
        try requireCurrent(expectedAccount)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.allowsCellularAccess = UserDefaults.standard.bool(forKey: "settings.downloads.allowCellular")
        let (data, response) = try await artifactTransport.data(for: request)
        try requireCurrent(expectedAccount)
        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              data.count <= maximumBytes else { throw APIError.invalidResponse }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == expectedSha256 else { throw APIError.invalidResponse }
        return data
    }

    /// Downloads one exact Moliboo release from the configured GreenField origin.
    /// The manifest identity supplies the path and digest; a catalogue URL is never
    /// allowed to redirect the client to a different host or package.
    func downloadVerifiedMolibooPack(
        packageID: String,
        version: String,
        expectedSha256: String,
        maximumBytes: Int
    ) async throws -> Data {
        guard packageID.range(of: "^moliboo\\.character\\.[0-9]{1,4}$", options: .regularExpression) != nil,
              version.range(of: "^[0-9]+\\.[0-9]+\\.[0-9]+(?:-[0-9A-Za-z.-]+)?$", options: .regularExpression) != nil,
              InstallDescriptorVerifier.isHex64(expectedSha256),
              let baseURL, baseURL.scheme == "https", baseURL.user == nil, baseURL.password == nil else {
            throw APIError.invalidResponse
        }
        let path = "/v1/moliboos/packs/\(packageID)/download?version=\(version)"
        guard let url = URL(string: path, relativeTo: baseURL)?.absoluteURL,
              url.host == baseURL.host, url.port == baseURL.port else { throw APIError.invalidResponse }
        var request = try await mediaRequest(for: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(PackageMediaCompatibility.moliboo.mediaType, forHTTPHeaderField: "Accept")
        request.allowsCellularAccess = UserDefaults.standard.bool(forKey: "settings.downloads.allowCellular")
        let (data, response) = try await artifactTransport.data(for: request)
        guard let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              http.expectedContentLength <= Int64(maximumBytes),
              data.count <= maximumBytes,
              http.value(forHTTPHeaderField: "X-Modula-Artifact-Sha256") == expectedSha256 else {
            throw APIError.invalidResponse
        }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == expectedSha256 else { throw APIError.invalidResponse }
        return data
    }

    /// Package locks may contain the registry's internal public URL. Fetch the
    /// pinned artifact from this app's configured GreenField origin instead.
    nonisolated static func registryArtifactURL(ref: String, expectedSha256: String, baseURL: URL) throws -> URL {
        let path = "/v1/registry/artifacts/\(expectedSha256)"
        guard InstallDescriptorVerifier.isHex64(expectedSha256), baseURL.scheme == "https",
              baseURL.user == nil, baseURL.password == nil,
              let declared = URL(string: ref, relativeTo: baseURL)?.absoluteURL,
              declared.scheme == "https", declared.user == nil, declared.password == nil,
              declared.path == path, declared.query == nil, declared.fragment == nil,
              let local = URL(string: path, relativeTo: baseURL)?.absoluteURL,
              local.host == baseURL.host, local.port == baseURL.port else { throw APIError.invalidResponse }
        return local
    }

    /// Uninstall keeps the account's module data so a reinstall restores it.
    func uninstallModule(_ moduleID: String, idempotencyKey: String) async throws {
        try await uninstallModule(moduleID, choice: .keepData, confirmDelete: false, idempotencyKey: idempotencyKey)
    }

    /// `DELETE /v1/modules/:id/install`. `deleteData` requires `confirmDelete: true`.
    /// Do not send `recentAuth`: Mosaic #201 ignores a client-asserted claim and reads
    /// recency only from the session (refreshed by sign-in or `/v1/auth/step-up/*`).
    func uninstallModule(
        _ moduleID: String,
        choice: ModuleUninstallChoice,
        confirmDelete: Bool,
        idempotencyKey: String,
        expectedAccount: AccountBinding? = nil
    ) async throws {
        guard let path = Self.modulePath(moduleID) else { throw APIError.invalidResponse }
        guard Self.isSafeIdempotencyKey(idempotencyKey) else { throw APIError.invalidResponse }
        var body: [String: JSONValue] = [
            "choice": .string(choice.rawValue),
            "idempotencyKey": .string(idempotencyKey),
        ]
        if choice == .deleteData {
            body["confirmDelete"] = .bool(confirmDelete)
        }
        let _: JSONValue = try await authenticated(
            "DELETE",
            path: "/v1/modules/\(path)/install",
            body: .object(body),
            headers: ["Idempotency-Key": idempotencyKey],
            expectedAccount: expectedAccount
        )
    }

    /// Re-authenticates the current session only (`POST /v1/auth/step-up/password`).
    /// Requires the current bearer. The body is exactly `{ "password" }` — no email
    /// or account id. The password is not stored. A successful result refreshes
    /// `recent_authentication_at` on this session; retry the original call with the
    /// same access token. Rate limits surface `Retry-After` when the server sends it.
    func passwordStepUp(password: String, expectedAccount: AccountBinding? = nil) async throws -> PasswordStepUpResult {
        if password.isEmpty || password.count > 1024 {
            throw PasswordStepUpFailure.validation("Enter your password")
        }
        try requireCurrent(expectedAccount)
        let generation = epoch
        let bearer = try await accessToken()
        guard generation == epoch else { throw APIError.accountChanged }
        let first = try await performRequest(
            "POST",
            path: "/v1/auth/step-up/password",
            body: .object(["password": .string(password)]),
            bearer: bearer
        )
        if first.response.statusCode == 401, generation == epoch, tokens != nil {
            let code = Self.peekErrorCode(first.data) ?? "UNAUTHENTICATED"
            if Self.shouldRefreshAfterStepUp401(code) {
                let renewed = try await accessToken(forceRefresh: true, rejected: bearer)
                guard generation == epoch else { throw APIError.accountChanged }
                let retry = try await performRequest(
                    "POST",
                    path: "/v1/auth/step-up/password",
                    body: .object(["password": .string(password)]),
                    bearer: renewed
                )
                guard generation == epoch else { throw APIError.accountChanged }
                return try Self.decodePasswordStepUp(retry.data, response: retry.response)
            }
        }
        guard generation == epoch else { throw APIError.accountChanged }
        return try Self.decodePasswordStepUp(first.data, response: first.response)
    }

    /// Re-authenticates the current session with an authenticator code
    /// (`POST /v1/auth/step-up/totp`). Requires the current bearer. The body is
    /// exactly `{ "code" }`. A successful result is `{stepUp:true, authenticationStrength:"strong"}`
    /// and refreshes `recent_authentication_at`. Wrong codes are `401 INVALID_CREDENTIALS`.
    /// No enrolled TOTP is `401 AUTH_METHOD_UNAVAILABLE`. The code is not stored.
    func totpStepUp(code: String, expectedAccount: AccountBinding? = nil) async throws -> PasswordStepUpResult {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.count > 16 {
            throw PasswordStepUpFailure.validation("Enter the 6-digit code from your authenticator app.")
        }
        try requireCurrent(expectedAccount)
        let generation = epoch
        let bearer = try await accessToken()
        guard generation == epoch else { throw APIError.accountChanged }
        let first = try await performRequest(
            "POST",
            path: "/v1/auth/step-up/totp",
            body: .object(["code": .string(trimmed)]),
            bearer: bearer
        )
        if first.response.statusCode == 401, generation == epoch, tokens != nil {
            let peeked = Self.peekErrorCode(first.data) ?? "UNAUTHENTICATED"
            if Self.shouldRefreshAfterStepUp401(peeked) {
                let renewed = try await accessToken(forceRefresh: true, rejected: bearer)
                guard generation == epoch else { throw APIError.accountChanged }
                let retry = try await performRequest(
                    "POST",
                    path: "/v1/auth/step-up/totp",
                    body: .object(["code": .string(trimmed)]),
                    bearer: renewed
                )
                guard generation == epoch else { throw APIError.accountChanged }
                return try Self.decodePasswordStepUp(
                    retry.data,
                    response: retry.response,
                    defaultValidationMessage: "That code wasn’t right. Try again."
                )
            }
        }
        guard generation == epoch else { throw APIError.accountChanged }
        return try Self.decodePasswordStepUp(
            first.data,
            response: first.response,
            defaultValidationMessage: "That code wasn’t right. Try again."
        )
    }

    /// Module ids are reverse-DNS; anything else never reaches a URL path.
    nonisolated static func modulePath(_ moduleID: String) -> String? {
        moduleID.range(of: "^[a-z][a-z0-9.-]{1,127}$", options: .regularExpression) == nil ? nil : moduleID
    }

    func moduleRequest(method: String, path: String, body: JSONValue?, expectedAccountID: String) async throws -> JSONValue {
        guard accountID == expectedAccountID else { throw APIError.accountChanged }
        let generation = epoch
        let result: JSONValue = try await authenticated(method, path: path, body: body, invalidatesOnRepeatedRejection: false)
        guard generation == epoch, accountID == expectedAccountID else { throw APIError.accountChanged }
        return result
    }

    /// Authenticated JSON fetch used by Activity and other native features.
    func authenticatedJSON(_ method: String, path: String, body: JSONValue? = nil, timeout: TimeInterval = 20, coalesceGET: Bool = true, expectedAccount: AccountBinding? = nil) async throws -> JSONValue {
        try await authenticated(method, path: path, body: body, timeout: timeout, coalesceGET: coalesceGET, expectedAccount: expectedAccount)
    }

    /// One attempt only. The reviewer must reload the application after an
    /// uncertain response, even if a token refresh would otherwise be possible.
    func submitVerificationReview(applicationID: String, body: JSONValue, expectedAccount: AccountBinding) async throws -> JSONValue {
        guard applicationID.wholeMatch(of: /[A-Za-z0-9_-]{10,80}/) != nil else { throw APIError.invalidResponse }
        try requireCurrent(expectedAccount)
        let bearer = try await accessToken()
        try Task.checkCancellation()
        try requireCurrent(expectedAccount)
        let result: JSONValue = try await send("POST", path: "/v1/admin/verification/applications/\(applicationID)/transitions",
                                               body: body, bearer: bearer, coalesceGET: false)
        try requireCurrent(expectedAccount)
        return result
    }

    nonisolated static func diagnosticPath(_ path: String) -> String {
        if path.hasPrefix("/v1/admin/verification/applications") { return "/v1/admin/verification/applications" }
        return path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? path
    }

    /// Authenticated JSON with an `Idempotency-Key` header (account data requests, support cases).
    /// `expectedAccount` binds the write to the account it was prepared
    /// for, exactly as the plain overload does; nil keeps the old behaviour.
    func authenticatedJSON(_ method: String, path: String, body: JSONValue? = nil, idempotencyKey: String, expectedAccount: AccountBinding? = nil) async throws -> JSONValue {
        guard Self.isSafeIdempotencyKey(idempotencyKey) else { throw APIError.invalidResponse }
        return try await authenticated(method, path: path, body: body, headers: ["Idempotency-Key": idempotencyKey], expectedAccount: expectedAccount)
    }

    /// Authenticated JSON for an acting-as write (Company Pages §3):
    /// post create and comment create/reply only — the routes whose
    /// server handlers resolve `X-Acting-Actor`. `explicitActorId` (a
    /// draft's recorded author context) wins over the client's current
    /// acting actor; when both are nil the request is a plain primary
    /// write and no header is sent. A FORBIDDEN rejection while a header
    /// was sent means the acting context is stale: the rejection
    /// handler fires (visible fallback to the primary actor) and the
    /// error still throws — the write is never silently re-issued
    /// under the primary's name.
    func authenticatedJSON(_ method: String, path: String, body: JSONValue? = nil, actingActorId explicitActorId: String?) async throws -> JSONValue {
        try await authenticatedJSON(
            method, path: path, body: body,
            boundActingActorId: explicitActorId ?? actingActorId
        )
    }

    /// Acting-as write whose identity is already decided: a non-nil
    /// `boundActorId` is the `X-Acting-Actor`, and nil means the
    /// account's primary actor explicitly — never the client's current
    /// acting actor. The overload above cannot express that (its nil
    /// falls back to the current context), which is how a primary post
    /// queued offline could go out under a company or page the person
    /// switched to before the retry. `expectedAccountID`, when named,
    /// binds the write to that account and session epoch as well.
    func authenticatedJSON(_ method: String, path: String, body: JSONValue? = nil, boundActingActorId boundActorId: String?, expectedAccountID: String? = nil) async throws -> JSONValue {
        let binding = try accountBinding(expectedAccountID: expectedAccountID)
        let target = (boundActorId?.isEmpty == false) ? boundActorId : nil
        guard let target else {
            return try await authenticated(method, path: path, body: body, expectedAccount: binding)
        }
        do {
            let value: JSONValue = try await authenticated(
                method, path: path, body: body, headers: ["X-Acting-Actor": target],
                expectedAccount: binding
            )
            return value
        } catch {
            if case APIError.rejected(403, _) = error {
                actingActorRejectionHandler?()
            }
            throw error
        }
    }

    nonisolated static func isSafeIdempotencyKey(_ key: String) -> Bool {
        key.range(of: "^[A-Za-z0-9._:-]{8,200}$", options: .regularExpression) != nil
    }

    /// Public JSON fetch (no bearer). Used by Discover/Search when signed out.
    func publicJSON(_ method: String, path: String, body: JSONValue? = nil) async throws -> JSONValue {
        try await send(method, path: path, body: body)
    }

    /// Prefer a restored session so `isFollowing` and similar viewer fields populate; fall back to public.
    func json(_ method: String, path: String, body: JSONValue? = nil) async throws -> JSONValue {
        if tokens != nil {
            return try await authenticated(method, path: path, body: body)
        }
        return try await send(method, path: path, body: body)
    }

    func hasSession() -> Bool { tokens != nil }

    #if DEBUG
    /// UITest-only: forget the local session without contacting the server.
    func discardLocalSession() {
        epoch += 1
        refreshTask?.cancel(); refreshTask = nil
        tokens = nil; accountID = nil
        try? studioGitHubStore.clear()
        try? keychain.clear()
        try? offlineAccountKeychain.clear()
    }
    #endif

    func authenticatedUpload(
        path: String,
        fileURL: URL,
        expectedAccount: AccountBinding? = nil,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> JSONValue {
        try requireCurrent(expectedAccount)
        guard let baseURL, baseURL.scheme == "https", baseURL.user == nil, baseURL.password == nil,
              path.hasPrefix("/v1/"), !path.contains(".."),
              let url = URL(string: path, relativeTo: baseURL)?.absoluteURL,
              url.host == baseURL.host else { throw APIError.unconfigured }
        let generation = epoch
        let bearer = try await accessToken()
        guard generation == epoch else { throw APIError.accountChanged }
        try requireCurrent(expectedAccount)
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.timeoutInterval = 300
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("ModulaNative/0.1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        let transfer = UploadTransfer(progress: progress)
        let (data, response) = try await withTaskCancellationHandler {
            try await transfer.start(request: request, fileURL: fileURL)
        } onCancel: {
            transfer.cancel()
        }
        guard generation == epoch else { throw APIError.accountChanged }
        return try Self.decodeEnvelope(data, response: response, method: "PUT", path: path)
    }

    /// Loads media through the same authenticated session as JSON requests. Greenfield
    /// attachment URLs are deliberately protected; raw `AsyncImage`/`URLSession.shared`
    /// requests cannot satisfy that contract for private or owner-only content.
    func mediaData(from url: URL, maximumBytes: Int = 32_000_000,
                   allowsCellularAccess: Bool? = nil) async throws -> Data {
        var request = try await mediaRequest(for: url)
        if let allowsCellularAccess { request.allowsCellularAccess = allowsCellularAccess }
        let (data, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        // A blocked or revoked attachment is a refusal, not a broken
        // response: callers can say it is unavailable rather than
        // inviting a retry that will never work.
        if http.statusCode == 403 { throw APIError.rejected(403, "FORBIDDEN") }
        guard (200...299).contains(http.statusCode),
              data.count <= maximumBytes else { throw APIError.invalidResponse }
        return data
    }

    func downloadMedia(from url: URL) async throws -> URL {
        let request = try await mediaRequest(for: url)
        let (temporaryURL, response) = try await transport.download(for: request)
        guard let http = response as? HTTPURLResponse else {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw APIError.invalidResponse
        }
        if http.statusCode == 403 {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw APIError.rejected(403, "FORBIDDEN")
        }
        guard (200...299).contains(http.statusCode) else {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw APIError.invalidResponse
        }
        return temporaryURL
    }

    /// The protected attachment routes, built from the configured
    /// origin rather than trusted from a payload: a chat attachment id
    /// is all a caller may name, and the variant is one of the three
    /// the server serves. The bearer rides the media request, never
    /// the URL.
    func attachmentURL(id: String, variant: String) -> URL? {
        guard ["content", "thumbnail", "preview"].contains(variant),
              id.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil,
              let baseURL, baseURL.scheme == "https",
              let url = URL(string: "/v1/attachments/\(id)/\(variant)", relativeTo: baseURL)?.absoluteURL,
              url.host == baseURL.host else { return nil }
        return url
    }

    func downloadModuleAttachment(_ assetID: String, expectedAccountID: String) async throws -> URL {
        guard accountID == expectedAccountID, UUID(uuidString: assetID) != nil,
              let baseURL, baseURL.scheme == "https",
              let url = URL(string: "/v1/attachments/\(assetID)/content", relativeTo: baseURL)?.absoluteURL,
              url.host == baseURL.host else { throw APIError.invalidResponse }
        let generation = epoch
        let temporary = try await downloadMedia(from: url)
        guard generation == epoch, accountID == expectedAccountID else {
            try? FileManager.default.removeItem(at: temporary)
            throw APIError.accountChanged
        }
        return temporary
    }

    /// One authenticated slice of a protected attachment, exactly as the
    /// server answered it. `rangeStart`/`totalLength` come from
    /// `Content-Range`, never from what was asked for.
    struct AttachmentBytes: Sendable {
        let data: Data
        let contentType: String?
        let rangeStart: Int64?
        let totalLength: Int64?
    }

    /// Governed record media bytes (media v1): the only way a poster or a
    /// ranged video chunk is read. Stricter than `mediaData` on purpose,
    /// because a package named the binding and the server named the asset:
    ///
    /// - the URL is built here from the configured HTTPS origin and a UUID,
    ///   so no caller can aim the bearer anywhere else;
    /// - redirects are refused outright, so the credential cannot follow
    ///   one to another host (or the same host) and a 3xx is a failure;
    /// - the answer must come from the configured origin, scheme, host and
    ///   port together;
    /// - the account binding is checked before the request is built and
    ///   again after it lands, so an account switch mid-stream cancels the
    ///   stream instead of handing one account's bytes to the next;
    /// - a ranged request must be answered `206` with a `Content-Range`
    ///   starting where it asked. A `200` is refused, never sliced: that
    ///   would be a whole-file download wearing a streaming costume;
    /// - a 401 refreshes once, the same single retry the JSON path makes.
    ///
    /// Nothing is cached: the transport is ephemeral and the request says
    /// so again, so private media never outlives the account that read it.
    func attachmentBytes(
        id: String, variant: String, range: ClosedRange<Int64>? = nil,
        maximumBytes: Int, binding: AccountBinding
    ) async throws -> AttachmentBytes {
        try requireCurrent(binding)
        guard UUID(uuidString: id) != nil, maximumBytes > 0,
              range.map({ $0.lowerBound >= 0 }) ?? true,
              let baseURL, let url = attachmentURL(id: id, variant: variant)
        else { throw APIError.invalidResponse }
        let generation = epoch
        func attempt(_ bearer: String) async throws -> (Data, HTTPURLResponse) {
            var request = URLRequest(url: url)
            request.timeoutInterval = 60
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("ModulaNative/0.1.0 (iOS)", forHTTPHeaderField: "User-Agent")
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
            if let range {
                request.setValue(
                    "bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range"
                )
            }
            let (data, response) = try await transport.data(
                for: request, delegate: RedirectRefusingDelegate()
            )
            guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
            return (data, http)
        }
        let bearer = try await accessToken()
        guard generation == epoch else { throw APIError.accountChanged }
        try requireCurrent(binding)
        var (data, http) = try await attempt(bearer)
        if http.statusCode == 401, generation == epoch, tokens != nil {
            let renewed = try await accessToken(forceRefresh: true, rejected: bearer)
            guard generation == epoch else { throw APIError.accountChanged }
            try requireCurrent(binding)
            (data, http) = try await attempt(renewed)
        }
        guard generation == epoch else { throw APIError.accountChanged }
        try requireCurrent(binding)
        guard let final = http.url, final.scheme == baseURL.scheme,
              final.host == baseURL.host, final.port == baseURL.port,
              final.user == nil, final.password == nil
        else { throw APIError.invalidResponse }
        if http.statusCode == 403 { throw APIError.rejected(403, "FORBIDDEN") }
        if http.statusCode == 401 { throw APIError.rejected(401, "UNAUTHENTICATED") }
        guard data.count <= maximumBytes else { throw APIError.invalidResponse }
        let contentType = http.value(forHTTPHeaderField: "Content-Type")?
            .split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) }
        guard let range else {
            guard http.statusCode == 200 else { throw APIError.invalidResponse }
            return AttachmentBytes(
                data: data, contentType: contentType, rangeStart: nil,
                totalLength: http.expectedContentLength > 0 ? http.expectedContentLength : nil
            )
        }
        guard http.statusCode == 206,
              let parsed = Self.parseContentRange(http.value(forHTTPHeaderField: "Content-Range")),
              parsed.start == range.lowerBound, parsed.end >= parsed.start,
              parsed.end <= range.upperBound,
              Int64(data.count) == parsed.end - parsed.start + 1
        else { throw APIError.invalidResponse }
        return AttachmentBytes(
            data: data, contentType: contentType,
            rangeStart: parsed.start, totalLength: parsed.total
        )
    }

    /// `bytes <start>-<end>/<total|*>`, strictly. Anything else is not a
    /// range answer this host will hand to a player.
    nonisolated static func parseContentRange(
        _ value: String?
    ) -> (start: Int64, end: Int64, total: Int64?)? {
        guard let value else { return nil }
        let parts = value.split(separator: " ")
        guard parts.count == 2, parts[0] == "bytes" else { return nil }
        let halves = parts[1].split(separator: "/")
        guard halves.count == 2 else { return nil }
        let bounds = halves[0].split(separator: "-")
        guard bounds.count == 2, let start = Int64(bounds[0]), let end = Int64(bounds[1]),
              start >= 0, end >= start else { return nil }
        if halves[1] == "*" { return (start, end, nil) }
        guard let total = Int64(halves[1]), total > end else { return nil }
        return (start, end, total)
    }

    /// Authenticated WebSocket request for Greenfield realtime routes (GUBIC lobbies).
    /// The bearer travels in the header, never in the URL.
    func webSocketRequest(path: String) async throws -> URLRequest {
        guard let baseURL else { throw APIError.unconfigured }
        guard path.hasPrefix("/v1/"), tokens != nil else { throw APIError.unauthenticated }
        guard var components = URLComponents(url: baseURL.appendingPathComponent(String(path.dropFirst())),
                                              resolvingAgainstBaseURL: false) else { throw APIError.invalidResponse }
        components.scheme = components.scheme?.lowercased() == "http" ? "ws" : "wss"
        guard let url = components.url else { throw APIError.invalidResponse }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("ModulaNative/0.1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Call signalling socket (`/v1/calls/:id/signalling`). The single-use, 60 s signalling
    /// ticket is the bearer: never the access token, and never in the URL. The host always
    /// comes from the configured base URL, not from the server's ticket response.
    func callSignallingRequest(path: String, ticket: String) throws -> URLRequest {
        guard let baseURL else { throw APIError.unconfigured }
        guard CallSignalling.isSignallingPath(path), tokens != nil,
              ticket.range(of: "^[A-Za-z0-9_-]{32,128}$", options: .regularExpression) != nil
        else { throw APIError.unauthenticated }
        guard var components = URLComponents(url: baseURL.appendingPathComponent(String(path.dropFirst())),
                                              resolvingAgainstBaseURL: false) else { throw APIError.invalidResponse }
        components.scheme = components.scheme?.lowercased() == "http" ? "ws" : "wss"
        guard let url = components.url else { throw APIError.invalidResponse }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("ModulaNative/0.1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer \(ticket)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Audio-room signalling socket (`/v1/audio-rooms/:id/signalling`). Same
    /// ticket-bearer shape as calls — kept separate because
    /// `callSignallingRequest` only accepts `/v1/calls/.../signalling` paths
    /// and would reject the audio-room path as unauthenticated.
    func audioRoomSignallingRequest(path: String, ticket: String) throws -> URLRequest {
        guard let baseURL else { throw APIError.unconfigured }
        guard AudioRoomSignalling.isSignallingPath(path), tokens != nil,
              ticket.range(of: "^[A-Za-z0-9_-]{32,128}$", options: .regularExpression) != nil
        else { throw APIError.unauthenticated }
        guard var components = URLComponents(url: baseURL.appendingPathComponent(String(path.dropFirst())),
                                              resolvingAgainstBaseURL: false) else { throw APIError.invalidResponse }
        components.scheme = components.scheme?.lowercased() == "http" ? "ws" : "wss"
        guard let url = components.url else { throw APIError.invalidResponse }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("ModulaNative/0.1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer \(ticket)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func mediaRequest(for url: URL) async throws -> URLRequest {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil else {
            throw APIError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("ModulaNative/0.1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        if url.host == baseURL?.host, url.path.hasPrefix("/v1/"), tokens != nil {
            request.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private func authenticated<T: Decodable & Sendable>(
        _ method: String, path: String, body: JSONValue? = nil, timeout: TimeInterval = 20,
        headers: [String: String] = [:], invalidatesOnRepeatedRejection: Bool = true,
        coalesceGET: Bool = true, expectedAccount: AccountBinding? = nil
    ) async throws -> T {
        try requireCurrent(expectedAccount)
        let generation = epoch
        let bearer = try await accessToken()
        guard generation == epoch else { throw APIError.accountChanged }
        try requireCurrent(expectedAccount)
        do {
            let result: T = try await send(method, path: path, body: body, bearer: bearer, timeout: timeout, headers: headers, coalesceGET: coalesceGET)
            guard generation == epoch else { throw APIError.accountChanged }
            return result
        } catch let error as APIError where error.requiresStepUp != nil && generation == epoch {
            // Session is valid; the action needs a recent re-auth. Do not refresh or sign out.
            throw error
        } catch APIError.rejected(401, _) where generation == epoch && tokens != nil {
            // The access token was rejected although it looked valid locally (revoked
            // session, clock skew). A 401 that is not STEP_UP_REQUIRED means the request
            // wasn't processed, so refresh once and retry; if the refresh is rejected too,
            // the session is gone. Concurrent callers share one in-flight refresh.
            let renewed = try await accessToken(forceRefresh: true, rejected: bearer)
            guard generation == epoch else { throw APIError.accountChanged }
            try requireCurrent(expectedAccount)
            do {
                let result: T = try await send(method, path: path, body: body, bearer: renewed, timeout: timeout, headers: headers, coalesceGET: coalesceGET)
                guard generation == epoch else { throw APIError.accountChanged }
                return result
            } catch let error as APIError where error.requiresStepUp != nil && generation == epoch {
                throw error
            } catch APIError.rejected(401, let code) where generation == epoch {
                // The refresh just succeeded, so the shell's own session is valid. For
                // module-scoped calls a repeated 401 is the module's rejection, not a
                // reason to sign the whole app out.
                guard invalidatesOnRepeatedRejection else { throw APIError.rejected(401, code) }
                invalidateSession()
                throw APIError.unauthenticated
            }
        }
    }

    private func invalidateSession() {
        epoch += 1
        refreshTask?.cancel(); refreshTask = nil
        tokens = nil; accountID = nil
        try? studioGitHubStore.clear()
        try? keychain.clear()
        try? offlineAccountKeychain.clear()
        sessionInvalidated?()
    }

    /// Backoff between sign-out revocation attempts: 0.5s after the first
    /// failure, 1s after the second.
    nonisolated static func signOutRetryDelayNanoseconds(attempt: Int) -> UInt64 {
        UInt64(500_000_000 * (attempt + 1))
    }

    /// Only transient failures are worth retrying at sign-out. A definitive
    /// rejection (401/403/404 -- expired token, session already gone) can never
    /// succeed with the same bearer, so it fails fast.
    nonisolated static func isSignOutRetryable(_ error: Error) -> Bool {
        if isConnectivityFailure(error) { return true }
        if case .rejected(let status, _) = error as? APIError {
            return status == 429 || status >= 500
        }
        return false
    }

    nonisolated static func isConnectivityFailure(_ error: Error) -> Bool {
        guard let network = error as? URLError else { return false }
        switch network.code {
        case .notConnectedToInternet, .networkConnectionLost, .timedOut,
             .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
            return true
        default: return false
        }
    }

    /// Only a definitive rejection of the refresh token ends the session. Offline, timeouts
    /// and 5xx keep the stored tokens so the user stays signed in and can retry.
    /// `401 STEP_UP_REQUIRED` is not a revoked session and must never sign the user out.
    nonisolated static func refreshFailureEndsSession(_ error: Error) -> Bool {
        if APIError.requiresStepUp(error) != nil { return false }
        switch error {
        case APIError.rejected(_, "UNAUTHENTICATED"): return true
        case APIError.rejected(let status, _): return status == 400 || status == 401 || status == 403
        case APIError.unauthenticated: return true
        default: return false
        }
    }

    /// One in-flight refresh shared by every caller (actor-isolated). Concurrent 401s
    /// all await this task so the same refresh token is never presented twice
    /// (GreenField #203 / #195). A 401 `UNAUTHENTICATED` (including reuse) clears the
    /// session once, with no retry loop.
    private func accessToken(forceRefresh: Bool = false, rejected: String? = nil) async throws -> String {
        if let refreshTask {
            return try await awaitSharedRefresh(refreshTask)
        }
        guard let current = tokens else { throw APIError.unauthenticated }
        // Another request may already have rotated the token that was rejected.
        if forceRefresh, let rejected, current.accessToken != rejected { return current.accessToken }
        if current.accessValid && !forceRefresh { return current.accessToken }
        let presented = current.refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !presented.isEmpty else {
            invalidateSession()
            throw APIError.unauthenticated
        }
        let generation = epoch
        let task = Task<SessionTokens, Error> {
            // Always a JSON object body; never an empty refreshToken (#198 / #203).
            let next: SessionTokens = try await self.send(
                "POST",
                path: "/v1/sessions/refresh",
                body: .object(["refreshToken": .string(presented)])
            )
            guard generation == self.epoch else { throw APIError.accountChanged }
            try self.keychain.save(JSONEncoder().encode(next))
            self.tokens = next
            return next
        }
        refreshTask = task
        defer { if generation == epoch { refreshTask = nil } }
        do { return try await task.value.accessToken }
        catch {
            if generation == epoch, Self.refreshFailureEndsSession(error) {
                invalidateSession()
                throw APIError.unauthenticated
            }
            throw error
        }
    }

    private func performRequest(
        _ method: String, path: String, body: JSONValue? = nil, bearer: String? = nil, timeout: TimeInterval = 20,
        headers: [String: String] = [:]
    ) async throws -> (data: Data, response: HTTPURLResponse) {
        guard let baseURL, baseURL.scheme == "https", baseURL.user == nil, baseURL.password == nil,
              path.hasPrefix("/v1/"), !path.contains(".."), let url = URL(string: path, relativeTo: baseURL)?.absoluteURL,
              url.host == baseURL.host else { throw APIError.unconfigured }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        request.setValue("ModulaNative/0.1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        // Same flags as send() (#203): no cookies, no cached auth envelopes.
        request.httpShouldHandleCookies = false
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        for (field, value) in headers where field == "Idempotency-Key" || field == "X-Acting-Actor" { request.setValue(value, forHTTPHeaderField: field) }
        request.httpBody = try body.map { try JSONEncoder().encode($0) }
        let (data, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse, data.count < 8_000_000 else { throw APIError.invalidResponse }
        return (data, http)
    }

    nonisolated static func peekErrorCode(_ data: Data) -> String? {
        guard let envelope = try? JSONDecoder().decode(Envelope<JSONValue>.self, from: data) else { return nil }
        return envelope.error?.code
    }

    /// 401s that are step-up or credential failures must not start a token refresh.
    nonisolated static func shouldRefreshAfterStepUp401(_ code: String) -> Bool {
        !APIError.isStepUpCode(code)
            && code != "VALIDATION_FAILED"
            && code != "INVALID_CREDENTIALS"
            && code != "AUTH_METHOD_UNAVAILABLE"
            && code != "CONFLICT"
    }

    nonisolated static func decodePasswordStepUp(
        _ data: Data,
        response: HTTPURLResponse,
        defaultValidationMessage: String = "That password is not correct."
    ) throws -> PasswordStepUpResult {
        struct StepUpEnvelope: Decodable {
            var ok: Bool
            var data: PasswordStepUpResult?
            var error: StepUpError?
            struct StepUpError: Decodable {
                var code: String?
                var message: String?
                var fieldErrors: [String: String]?
                var details: [String: JSONValue]?
                var retryable: Bool?
            }
        }
        let envelope: StepUpEnvelope
        do {
            envelope = try JSONDecoder().decode(StepUpEnvelope.self, from: data)
        } catch {
            if response.statusCode == 429 {
                let wait = GreenfieldFailureDetails.parse(data, response: response)?.retryAfterSeconds.map(TimeInterval.init)
                throw PasswordStepUpFailure.rateLimited(retryAfter: wait, message: "Too many attempts. Try again shortly.")
            }
            throw APIError.invalidResponse
        }
        if (200..<300).contains(response.statusCode), envelope.ok, let value = envelope.data {
            return value
        }
        let code = envelope.error?.code ?? (response.statusCode == 429 ? "RATE_LIMITED" : "REQUEST_FAILED")
        let fieldMessage = envelope.error?.fieldErrors?["password"] ?? envelope.error?.fieldErrors?["code"]
        let message = fieldMessage ?? envelope.error?.message
        // Precedence (GreenField #203 / Mosaic #207): Retry-After header, then
        // details.retryAfterSeconds, then the legacy details.retryAfter string.
        // If none are present, leave retryAfter nil — do not invent a timer.
        let retryAfter = GreenfieldFailureDetails.parse(data, response: response)?.retryAfterSeconds.map(TimeInterval.init)
        switch code {
        case "VALIDATION_FAILED", "INVALID_CREDENTIALS":
            throw PasswordStepUpFailure.validation(message ?? defaultValidationMessage)
        case "RATE_LIMITED", "TOO_MANY_REQUESTS":
            throw PasswordStepUpFailure.rateLimited(
                retryAfter: retryAfter,
                message: message ?? "Too many attempts. Try again in a few minutes."
            )
        case "CONFLICT":
            throw PasswordStepUpFailure.conflict(message ?? "This account has no password. Confirm with your authenticator or passkey instead.")
        case "AUTH_METHOD_UNAVAILABLE":
            throw PasswordStepUpFailure.methodUnavailable(message ?? "This account has no authenticator app set up.")
        default:
            if response.statusCode == 429 {
                throw PasswordStepUpFailure.rateLimited(
                    retryAfter: retryAfter,
                    message: message ?? "Too many attempts. Try again in a few minutes."
                )
            }
            throw PasswordStepUpFailure.failed(message ?? APIError.rejected(response.statusCode, code).userFacingMessage)
        }
    }

    /// Waiters of a shared refresh remap a revoked-refresh failure to `unauthenticated`
    /// so `authenticated()` cannot start a second refresh (no retry loop). The owner of
    /// the task is the one that calls `invalidateSession()`.
    private func awaitSharedRefresh(_ task: Task<SessionTokens, Error>) async throws -> String {
        do {
            return try await task.value.accessToken
        } catch {
            if Self.refreshFailureEndsSession(error) {
                throw APIError.unauthenticated
            }
            throw error
        }
    }

    private func send<T: Decodable & Sendable>(
        _ method: String, path: String, body: JSONValue? = nil, bearer: String? = nil, timeout: TimeInterval = 20,
        headers: [String: String] = [:], coalesceGET: Bool = true
    ) async throws -> T {
        guard let baseURL, baseURL.scheme == "https", baseURL.user == nil, baseURL.password == nil,
              path.hasPrefix("/v1/"), !path.contains(".."), let url = URL(string: path, relativeTo: baseURL)?.absoluteURL,
              url.host == baseURL.host else { throw APIError.unconfigured }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        request.setValue("ModulaNative/0.1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        // Greenfield authenticates with bearer tokens only (no cookies, CORS credentials off),
        // so nothing from an earlier request (e.g. a pending sign-up) can ride along.
        request.httpShouldHandleCookies = false
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        for (field, value) in headers where field == "Idempotency-Key" || field == "X-Acting-Actor" { request.setValue(value, forHTTPHeaderField: field) }
        request.httpBody = try body.map { try JSONEncoder().encode($0) }
        let started = Date()
        let safeSignpostPath = Self.diagnosticPath(path)
        let signpostState = ModulaSignpost.signposter.beginInterval("Request", id: ModulaSignpost.signposter.makeSignpostID(),
                                                                    "\(method, privacy: .public) \(safeSignpostPath, privacy: .public)")
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await transfer(request, method: method, path: path, bearer: bearer, coalesceGET: coalesceGET)
        } catch {
            ModulaSignpost.signposter.endInterval("Request", signpostState, "failed")
            throw error
        }
        ModulaSignpost.signposter.endInterval("Request", signpostState, "\(data.count, privacy: .public)B")
        if ModulaPreferences.verboseLogging {
            // Settings → Labs → "Verbose local logging": method, path (with the query
            // stripped), status, size and timing only — never headers or bodies.
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let safePath = safeSignpostPath
            let elapsed = Int(Date().timeIntervalSince(started) * 1_000)
            ModulaLog.network.notice(
                "verbose \(method, privacy: .public) \(safePath, privacy: .public) → \(status, privacy: .public) \(data.count, privacy: .public)B \(elapsed, privacy: .public)ms"
            )
        }
        let http = response as? HTTPURLResponse
        guard Self.recordsFailureDetails(path) else {
            // Speed: large bodies (feeds, threads, catalogue) decode on a background executor so the
            // client actor stays free for the parallel requests that follow them.
            if data.count > 32_768 {
                return try await Task.detached(priority: .userInitiated) {
                    try Self.decodeEnvelope(data, response: response, method: method, path: path) as T
                }.value
            }
            return try Self.decodeEnvelope(data, response: response, method: method, path: path)
        }
        do {
            let value: T
            if data.count > 32_768 {
                value = try await Task.detached(priority: .userInitiated) {
                    try Self.decodeEnvelope(data, response: response, method: method, path: path) as T
                }.value
            } else {
                value = try Self.decodeEnvelope(data, response: response, method: method, path: path)
            }
            authFailureDetails[path] = nil
            return value
        } catch {
            authFailureDetails[path] = GreenfieldFailureDetails.parse(data, response: http)
            throw error
        }
    }

    /// Speed: identical concurrent GETs (same path, same session) share one network round trip —
    /// e.g. Home, the side sheet and a badge refresh all asking for the same page at launch.
    /// Writes are never coalesced.
    private var inFlightGETs: [String: Task<(Data, URLResponse), Error>] = [:]

    private func transfer(_ request: URLRequest, method: String, path: String, bearer: String?,
                          coalesceGET: Bool = true) async throws -> (Data, URLResponse) {
        guard method == "GET" else { return try await transport.data(for: request) }
        let key = "\(path)|\(bearer?.suffix(16) ?? "anon")"
        // A caller that must prove its read started now (account revalidation
        // after a change) opts out: it never awaits a request begun earlier,
        // and its own request replaces the in-flight entry below, so callers
        // arriving after it join the fresh read rather than the older one.
        // The older task still finishes for whoever started it; its `defer`
        // can only clear the entry early, never hand its answer to anyone new.
        if coalesceGET, let existing = inFlightGETs[key] { return try await existing.value }
        let transport = self.transport
        let task = Task { try await transport.data(for: request) }
        inFlightGETs[key] = task
        defer { inFlightGETs[key] = nil }
        return try await task.value
    }

    /// Sign-in and account (register / verify / resend) answers carry structured failure
    /// details (403 EMAIL_VERIFICATION_REQUIRED challenge, 429 retry hints). Errors stay
    /// `APIError`; the details are read back with `lastFailureDetails(path:)`.
    nonisolated static func recordsFailureDetails(_ path: String) -> Bool {
        path == "/v1/sessions" || path.hasPrefix("/v1/accounts/register")
            || path.hasPrefix("/v1/accounts/verify-email") || path.hasPrefix("/v1/accounts/resend-verification")
            || path.hasPrefix("/v1/accounts/forgot-password") || path.hasPrefix("/v1/accounts/reset-password")
    }

    func lastFailureDetails(path: String) -> GreenfieldFailureDetails? { authFailureDetails[path] }

    /// Raw export fetch (profile packages, DESIGN §7): returns the exact
    /// bytes of the envelope's `data` member, sliced out of the raw
    /// response — the exported document is never re-serialised. Envelope
    /// validation and the 401 refresh/retry mirror `authenticated`.
    func authenticatedExportData(path: String) async throws -> Data {
        let generation = epoch
        let bearer = try await accessToken()
        do {
            let data = try await exportData(path: path, bearer: bearer)
            guard generation == epoch else { throw APIError.accountChanged }
            return data
        } catch APIError.rejected(401, _) where generation == epoch && tokens != nil {
            let renewed = try await accessToken(forceRefresh: true, rejected: bearer)
            let data = try await exportData(path: path, bearer: renewed)
            guard generation == epoch else { throw APIError.accountChanged }
            return data
        }
    }

    private func exportData(path: String, bearer: String) async throws -> Data {
        guard let baseURL, baseURL.scheme == "https", baseURL.user == nil, baseURL.password == nil,
              path.hasPrefix("/v1/"), !path.contains(".."),
              let url = URL(string: path, relativeTo: baseURL)?.absoluteURL,
              url.host == baseURL.host else { throw APIError.unconfigured }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("ModulaNative/0.1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        request.httpShouldHandleCookies = false
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transfer(request, method: "GET", path: path, bearer: bearer)
        // Validate status + envelope through the shared decoder first.
        let _: JSONValue = try Self.decodeEnvelope(data, response: response, method: "GET", path: path)
        guard let slice = Self.envelopeDataSlice(data) else { throw APIError.invalidResponse }
        return slice
    }

    /// Slices the raw byte range of the top-level `data` member's value out
    /// of an envelope body. A byte scanner (string/escape aware, depth
    /// tracked) — no parsing, no re-encoding, so the slice is byte-exact.
    nonisolated static func envelopeDataSlice(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        func scanString(_ start: Int) -> (end: Int, value: String?)? {
            guard start < bytes.count, bytes[start] == 0x22 else { return nil }
            var i = start + 1
            var scalars: [UInt8] = []
            while i < bytes.count {
                let b = bytes[i]
                if b == 0x5C { // backslash: skip the escaped byte (unicode escapes stay raw; keys compared are ASCII)
                    i += 2
                    continue
                }
                if b == 0x22 { return (i + 1, String(bytes: scalars, encoding: .utf8)) }
                scalars.append(b)
                i += 1
            }
            return nil
        }
        func scanValue(_ start: Int) -> Int? {
            var i = start
            while i < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[i]) { i += 1 }
            guard i < bytes.count else { return nil }
            switch bytes[i] {
            case 0x22:
                return scanString(i)?.end
            case 0x7B, 0x5B: // { or [
                let open = bytes[i]
                let close: UInt8 = open == 0x7B ? 0x7D : 0x5D
                var depth = 0
                var j = i
                while j < bytes.count {
                    let b = bytes[j]
                    if b == 0x22 {
                        guard let s = scanString(j) else { return nil }
                        j = s.end
                        continue
                    }
                    if b == open { depth += 1 }
                    if b == close {
                        depth -= 1
                        if depth == 0 { return j + 1 }
                    }
                    j += 1
                }
                return nil
            default:
                var j = i
                while j < bytes.count, ![0x2C, 0x7D, 0x5D, 0x20, 0x09, 0x0A, 0x0D].contains(bytes[j]) { j += 1 }
                return j
            }
        }
        var i = 0
        while i < bytes.count, bytes[i] != 0x7B { i += 1 }
        guard i < bytes.count else { return nil }
        i += 1
        // Walk top-level members until the `data` key.
        while i < bytes.count {
            while i < bytes.count, [0x20, 0x09, 0x0A, 0x0D, 0x2C].contains(bytes[i]) { i += 1 }
            guard i < bytes.count, bytes[i] == 0x22, let key = scanString(i) else { return nil }
            i = key.end
            while i < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[i]) { i += 1 }
            guard i < bytes.count, bytes[i] == 0x3A else { return nil }
            i += 1
            var valueStart = i
            while valueStart < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[valueStart]) { valueStart += 1 }
            guard let valueEnd = scanValue(i) else { return nil }
            if key.value == "data" {
                guard valueStart < valueEnd, valueEnd <= bytes.count else { return nil }
                return Data(bytes[valueStart..<valueEnd])
            }
            i = valueEnd
        }
        return nil
    }

    /// Decodes a Greenfield envelope. Responses that are not envelopes (for example the
    /// nginx HTML 413 page in front of both hosts, or an HTML 502/503 from the edge) are
    /// mapped by status to safe `APIError` codes instead of surfacing a decoding error,
    /// and are logged without the body (which may echo request data).
    nonisolated static func decodeEnvelope<T: Decodable>(
        _ data: Data,
        response: URLResponse,
        method: String,
        path: String
    ) throws -> T {
        guard let http = response as? HTTPURLResponse, data.count < 8_000_000 else { throw APIError.invalidResponse }
        let envelope: Envelope<T>
        let diagnostic = diagnosticPath(path)
        do {
            envelope = try JSONDecoder().decode(Envelope<T>.self, from: data)
        } catch {
            let mapped = nonEnvelopeError(status: http.statusCode)
            let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? "unknown"
            ModulaLog.network.error(
                "Greenfield \(method, privacy: .public) \(diagnostic, privacy: .public) returned a non-envelope \(http.statusCode, privacy: .public) response (\(contentType, privacy: .public), \(data.count, privacy: .public) bytes) → \(mapped.diagnosticDescription, privacy: .public)"
            )
            throw mapped
        }
        guard (200..<300).contains(http.statusCode), envelope.ok else {
            let rawCode = envelope.error?.code ?? "REQUEST_FAILED"
            let safeCode = rawCode.range(of: "^[A-Z0-9_]{1,80}$", options: .regularExpression) != nil ? rawCode : "REQUEST_FAILED"
            if http.statusCode >= 500 || http.statusCode == 413 {
                ModulaLog.network.error(
                    "Greenfield \(method, privacy: .public) \(diagnostic, privacy: .public) failed \(http.statusCode, privacy: .public) \(safeCode, privacy: .public)"
                )
            }
            if APIError.isStepUpCode(safeCode) {
                throw APIError.stepUpRequired(StepUpRequirement(
                    action: envelope.error?.details?.action,
                    maxAgeSeconds: envelope.error?.details?.maxAgeSeconds
                ))
            }
            if safeCode == "DEPENDENCY_UNSATISFIED" || safeCode == "DEPENDENCY_BLOCKED" {
                let entries = safeCode == "DEPENDENCY_UNSATISFIED"
                    ? envelope.error?.details?.missing ?? []
                    : envelope.error?.details?.dependants ?? []
                if !entries.isEmpty {
                    throw APIError.dependencyRejected(http.statusCode, safeCode, entries.map {
                        APIDependencyDetail(moduleId: $0.moduleId, versionRange: $0.versionRange, state: $0.state)
                    })
                }
            }
            if let reason = envelope.error?.details?.reason,
               reason.range(of: "^LIVE_[A-Z0-9_]{1,60}$", options: .regularExpression) != nil {
                throw APIError.reasonRejected(http.statusCode, safeCode, APIErrorReason(
                    reason: reason,
                    followers: envelope.error?.details?.followers,
                    minFollowers: envelope.error?.details?.minFollowers))
            }
            throw APIError.rejected(http.statusCode, safeCode)
        }
        guard let value = envelope.data else { throw APIError.invalidResponse }
        return value
    }

    /// Test and client helper: decode a failed envelope into `APIError`, including
    /// optional `details.action` and `details.maxAgeSeconds` on `STEP_UP_REQUIRED`.
    nonisolated static func decodedError(from data: Data, status: Int) -> APIError {
        let url = URL(string: "https://api.modula.test/v1/error")!
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        do {
            let _: JSONValue = try decodeEnvelope(data, response: response, method: "POST", path: "/v1/error")
            return .invalidResponse
        } catch let error as APIError {
            return error
        } catch {
            return .invalidResponse
        }
    }

    /// Status-only mapping for bodies that are not Greenfield JSON.
    nonisolated static func nonEnvelopeError(status: Int) -> APIError {
        switch status {
        case 404: .routeNotFound
        case 413: .rejected(413, "PAYLOAD_TOO_LARGE")
        case 429: .rejected(429, "RATE_LIMITED")
        case 500...599: .rejected(status, "SERVER_UNAVAILABLE")
        default: .invalidResponse
        }
    }
}

private final class UploadTransfer: NSObject, URLSessionTaskDelegate, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let progress: @Sendable (Double) -> Void
    private var received = Data()
    private var continuation: CheckedContinuation<(Data, URLResponse), Error>?
    private var task: URLSessionUploadTask?
    private var session: URLSession?

    init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

    func start(request: URLRequest, fileURL: URL) async throws -> (Data, URLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            self.continuation = continuation
            let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
            self.session = session
            let task = session.uploadTask(with: request, fromFile: fileURL)
            self.task = task
            lock.unlock()
            progress(0)
            task.resume()
        }
    }

    func cancel() {
        lock.lock(); let task = task; lock.unlock()
        task?.cancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        progress(min(max(Double(totalBytesSent) / Double(totalBytesExpectedToSend), 0), 1))
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock(); received.append(data); lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        let data = received
        let response = task.response
        self.task = nil
        self.session = nil
        lock.unlock()
        session.finishTasksAndInvalidate()
        if let error { continuation?.resume(throwing: error); return }
        guard let response else { continuation?.resume(throwing: APIError.invalidResponse); return }
        progress(1)
        continuation?.resume(returning: (data, response))
    }
}

/// Frontend bytes served by the API for an account's enabled installation.
struct HostedModuleFrontend: Equatable, Sendable {
    var productId: String
    var version: String
    var sha256: String?
    var frontend: Data

    init?(json: JSONValue) {
        guard let productId = json["productId"]?.string ?? json["moduleId"]?.string,
              let version = json["version"]?.string,
              let frontend = json["frontend"] else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let bytes = try? encoder.encode(frontend), !bytes.isEmpty else { return nil }
        self.productId = productId
        self.version = version
        let declared = json["artifact"]?["sha256"]?.string
        self.sha256 = declared?.count == 64 ? declared : nil
        self.frontend = bytes
    }
}
