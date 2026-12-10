import Foundation
import Observation

/// Where an account refresh got its answer. There is deliberately no cached case:
/// a caller deciding what the server now holds must be able to tell a proven
/// network read from no answer at all, and the offline cache can be older than
/// changes this device already confirmed in memory.
enum AccountRefreshOutcome: Equatable {
    /// `/v1/accounts/me` answered over the network for the captured account, and
    /// that account was still the signed-in one, so the store adopted it.
    case network(GreenfieldAccount)
    /// No network answer. The in-memory account is untouched; the offline cache
    /// is never served in its place.
    case failed
    /// Nobody was signed in when the refresh started, or the captured account was
    /// no longer the signed-in one (sign-out, switch) or the answer named another
    /// account by the time it landed. Nothing was adopted.
    case discarded
    /// A newer post-change refresh started (or a server-confirmed handle was
    /// adopted) while this one was in flight, so this refresh is stale whole:
    /// its answer and its failure alike are dropped, and the caller must not
    /// apply the handle it was refreshing after or claim any outcome for it.
    /// Deliberately distinct from `failed` and `discarded`, which both leave
    /// a server-confirmed handle standing.
    case superseded
}

@MainActor @Observable
final class AuthenticationStore {
    private let client: GreenfieldClient
    private let pendingStore: PendingSignupStore
    private let now: () -> Date
    private(set) var account: GreenfieldAccount? { didSet { onAccountChange?(account) } }
    var onAccountChange: ((GreenfieldAccount?) -> Void)?
    /// Runs before tokens are revoked (e.g. unregister this device's push token).
    var willSignOut: (@MainActor () async -> Void)?
    private(set) var busy = false
    var error: String?
    #if DEBUG
    var lastDiagnostic: String?
    #endif

    // MARK: Pending sign-up (email verification)

    /// The sign-up waiting for its emailed code, restored from the Keychain on launch.
    private(set) var pendingSignup: PendingSignup?
    /// One-off information for the auth screens (for example: the code expired).
    var pendingNotice: String?
    /// Error from the last verify/resend attempt.
    var signupError: String?
    private(set) var verifying = false
    private(set) var resending = false
    /// Email that was just verified, offered to Sign In so it needn't be retyped.
    private(set) var lastVerifiedEmail: String?
    /// Set when sign-in found the account still unverified and a fresh code was emailed;
    /// Sign In then continues at the code step and clears it.
    var resumeVerificationRequested = false
    /// Greenfield's per-route limit (429, retryable, `details.retryAfter`): sign-in and
    /// create-account stay disabled with a countdown until this moment.
    private(set) var rateLimitedUntil: Date?

    init(client: GreenfieldClient,
         pendingStore: PendingSignupStore = PendingSignupStore(namespace: "unconfigured"),
         now: @escaping () -> Date = { Date() }) {
        self.client = client
        self.pendingStore = pendingStore
        self.now = now
    }

    var isSignedIn: Bool { account != nil }

    #if DEBUG
    /// UI-test session with no tokens and no production authority.
    func adoptUITestLocalModuleSession() {
        let arguments = ProcessInfo.processInfo.arguments
        var accountId = "uitest-local-modules"
        if let index = arguments.firstIndex(of: "--uitest-local-account"),
           arguments.indices.contains(arguments.index(after: index)) {
            let candidate = arguments[arguments.index(after: index)]
            let allowed = candidate.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
            if allowed, (8...80).contains(candidate.count) { accountId = candidate }
        }
        account = GreenfieldAccount(
            accountId: accountId,
            primaryHandle: "modules",
            status: "active",
            displayName: "Module Fixture"
        )
    }
    #endif

    /// Called when the background check after an instant (cached) restore finds the
    /// session is no longer valid.
    /// Set late in boot (after `restoreFast()` already launched the check): a failure that
    /// lands first is parked in `revalidationFailurePending` and replayed here, instead of
    /// leaving a revoked session's cached shell on screen for the whole launch.
    var onRevalidationFailed: (@MainActor () async -> Void)? {
        didSet {
            guard revalidationFailurePending, let handler = onRevalidationFailed else { return }
            revalidationFailurePending = false
            Task { await handler() }
        }
    }
    @ObservationIgnored private var revalidationFailurePending = false
    /// Bumped whenever a post-change refresh starts or a server-confirmed
    /// handle is adopted. The background launch check captures it and is
    /// discarded whole — answer and failure alike — if it moved while the
    /// check was in flight: that check may have been processed by the server
    /// before the change, so landing last must not let it put the old
    /// account back, or fail a session the newer refresh already judged.
    /// `refreshAccount()` captures its own bump the same way, so a slow
    /// earlier refresh can never land last over a newer one either.
    @ObservationIgnored private var accountRefreshRevision = 0
    /// The one account change (the username POST) that may be unsettled at
    /// a time, across every view: the token `beginAccountChange()` issued
    /// for it, or nil. The username page's working flag is per-view state
    /// and its save runs in a task navigation does not cancel, so without
    /// this a reopened page could submit a second change while the first
    /// POST was still in flight — and submission order proves intent, not
    /// commit order: the older POST itself can reach or commit on the
    /// server after the newer one, leaving no client-side ordering of the
    /// refreshes that can tell which handle the server holds when a read
    /// fails. Single-flight at the POST removes the overlap instead of
    /// trying to order it. The token is monotonic, so a stale release can
    /// never clear a later change's flight.
    @ObservationIgnored private var accountChangeSequence = 0
    @ObservationIgnored private var inFlightAccountChange: Int?
    /// Whether an account change POST is unsettled, for the page to show:
    /// a reopened page locks its field and button, with the spinner, until
    /// the earlier change settles.
    private(set) var accountChangeInFlight = false

    /// Cold launch: adopt the account saved with this session immediately and verify
    /// `/v1/accounts/me` in the background, instead of holding the boot gate on a
    /// network round trip (and a token refresh). Falls back to the blocking path.
    func restoreFast() async {
        guard !busy else { return }
        guard let cached = await client.cachedRestore() else {
            await restore()
            return
        }
        account = cached
        error = nil
        let client = self.client
        let cachedID = cached.accountId
        let revision = accountRefreshRevision
        Task { [weak self] in
            do {
                let fresh = try await client.revalidateAccount()
                // Signed out / switched while the check was in flight, or a
                // post-change refresh started after it: not ours to touch.
                guard let self, self.account?.accountId == cachedID,
                      self.accountRefreshRevision == revision else { return }
                if fresh != self.account { self.account = fresh }
            } catch {
                guard let self, !GreenfieldClient.isConnectivityFailure(error),
                      self.account?.accountId == cachedID,
                      self.accountRefreshRevision == revision else { return }
                if let handler = self.onRevalidationFailed {
                    await handler()
                } else {
                    self.revalidationFailurePending = true
                }
            }
        }
    }

    func restore() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            account = try await client.restore()
            error = nil
            #if DEBUG
            lastDiagnostic = nil
            #endif
        } catch {
            account = nil
            self.error = "Session could not be restored. Sign in again."
            #if DEBUG
            lastDiagnostic = (error as? APIError)?.diagnosticDescription ?? String(describing: error)
            #endif
        }
    }

    /// Re-reads `/v1/accounts/me` after an account change (for example a new username),
    /// over the network only, and reports where the answer came from.
    ///
    /// `restore()` is deliberately not used here: on a connectivity failure it serves
    /// the offline cached account with no epoch guard and no provenance, so a cache
    /// older than a change this device already confirmed could be mistaken for a
    /// newer read (change A to B with the refresh offline, then B to C the same way,
    /// and the cache still says A). `revalidateAccount()` either gets a network
    /// answer — epoch-checked by the client, and it refreshes the offline cache on
    /// success — or throws, leaving the in-memory account as the best known.
    ///
    /// The client's revalidation starts its own request rather than joining a
    /// coalesced GET already in flight, so the answer is proven to postdate
    /// the call — a slow read the server processed before the change can never
    /// be handed back as the network answer. Starting the refresh also
    /// supersedes the background launch check (see `accountRefreshRevision`).
    ///
    /// Bound to the account captured at entry: the answer is adopted only while that
    /// account is still the signed-in one and the answer names it. Sign-out sets
    /// `account` to nil before the client spends its revocation attempts, so a
    /// refresh landing in that window (or after a switch) can never resurrect the
    /// departing account.
    ///
    /// Bound to its revision too. Refreshes can still overlap, because the
    /// single flight covers the POST, not the read after it: change A to B,
    /// leave and reopen the page while that refresh is still being
    /// delivered, change to C, and the newer refresh lands first. This
    /// refresh captures the revision its own start bumped to; if a newer
    /// refresh (or a confirmed-handle adoption) moved it while the read was
    /// in flight, the outcome is `superseded` whether the read answered or
    /// failed — nothing is adopted here, and the caller must not apply its
    /// older confirmed handle or claim its outcome. The revision is checked
    /// before the account, so a stale refresh stays inert even if the
    /// account also moved; the checks and the adoption run on the main actor
    /// with no suspension between them.
    ///
    /// The race one step earlier — an older POST committing or answering
    /// after a newer one — cannot be ordered here at all: a read started
    /// after the older response would tell the truth, but a failed one
    /// could not say which confirmed handle stands, in either submission
    /// order. It is prevented instead, by `beginAccountChange()`: no
    /// second change can be submitted while an earlier POST is unsettled,
    /// and the page releases the flight and enters this refresh in one
    /// main-actor segment, so a refresh always starts before the next
    /// change can be submitted. Refresh order is therefore settlement
    /// order, which is what the revision needs.
    @discardableResult
    func refreshAccount() async -> AccountRefreshOutcome {
        guard let capturedID = account?.accountId else { return .discarded }
        accountRefreshRevision += 1
        let revision = accountRefreshRevision
        let fresh: GreenfieldAccount
        do {
            fresh = try await client.revalidateAccount()
        } catch {
            if accountRefreshRevision != revision { return .superseded }
            return account?.accountId == capturedID ? .failed : .discarded
        }
        guard accountRefreshRevision == revision else { return .superseded }
        guard Self.mayAdoptRefresh(capturedAccountID: capturedID,
                                   currentAccountID: account?.accountId,
                                   freshAccountID: fresh.accountId) else { return .discarded }
        account = fresh
        return .network(fresh)
    }

    /// Takes the single account-change flight for a change about to be
    /// submitted, or nil while an earlier change's POST is still unsettled
    /// — a reopened page cannot submit over it, so two POSTs from this
    /// device can never commit out of submission order. Taken before the
    /// first await, with the submission snapshot; the caller releases it
    /// with `endAccountChange(_:)` the moment the POST settles, answer or
    /// error alike, before any refresh.
    func beginAccountChange() -> Int? {
        guard inFlightAccountChange == nil else { return nil }
        accountChangeSequence += 1
        inFlightAccountChange = accountChangeSequence
        accountChangeInFlight = true
        return accountChangeSequence
    }

    /// Releases the flight `beginAccountChange()` issued. Only its own token
    /// can: a repeat release, or one arriving after a later change took the
    /// flight, clears nothing.
    func endAccountChange(_ change: Int) {
        guard inFlightAccountChange == change else { return }
        inFlightAccountChange = nil
        accountChangeInFlight = false
    }

    /// The adoption rule for `refreshAccount()`, as a seam: only the account that
    /// was captured when the refresh started, still signed in, and named by the
    /// answer. A nil current account is sign-out; a different one is a switch.
    nonisolated static func mayAdoptRefresh(capturedAccountID: String,
                                            currentAccountID: String?,
                                            freshAccountID: String) -> Bool {
        currentAccountID == capturedAccountID && freshAccountID == capturedAccountID
    }

    /// Adopts a handle the server itself confirmed for this account (the username
    /// change response), when the refresh after it failed or was discarded.
    /// Same account only; every other field is kept as read.
    func applyConfirmedHandle(_ handle: String, accountID: String) {
        guard let current = account, current.accountId == accountID,
              !handle.isEmpty, current.primaryHandle != handle else { return }
        accountRefreshRevision += 1
        account = GreenfieldAccount(
            accountId: current.accountId,
            primaryHandle: handle,
            status: current.status,
            email: current.email,
            displayName: current.displayName
        )
    }

    func signIn(email: String, password: String) async -> Bool {
        guard !busy else { return false }
        // Signing in to another account abandons the pending sign-up: it never blocks or
        // rides along with a normal sign-in. (Same email: keep it until sign-in succeeds,
        // because an unverified account can't sign in yet.)
        if let pending = pendingSignup, pending.email != PendingSignup.normalizedEmail(email) {
            abandonPendingSignup()
        }
        busy = true; error = nil
        defer { busy = false }
        let host = await client.apiOriginHost
        do {
            account = try await client.signIn(email: email, password: password)
            abandonPendingSignup()
            lastVerifiedEmail = nil
            #if DEBUG
            lastDiagnostic = nil
            #endif
            return true
        } catch let api as APIError {
            let details = await client.lastFailureDetails(path: "/v1/sessions")
            if api.code == "EMAIL_VERIFICATION_REQUIRED" {
                // modula-latest #190: right password, unverified account → 403 with a fresh
                // challenge. Persist it and continue at the code step.
                resumeVerification(email: email, details: details)
                #if DEBUG
                lastDiagnostic = api.diagnosticDescription
                #endif
                return false
            }
            if Self.isRateLimited(api) {
                self.error = applyRateLimit(details)
                return false
            }
            if case .rejected(_, "VALIDATION_FAILED") = api {
                self.error = Self.validationMessage(details: details)
                return false
            }
            if let pending = pendingSignup, pending.email == PendingSignup.normalizedEmail(email),
               case .rejected(_, let code) = api,
               code == "INVALID_CREDENTIALS" || code == "EMAIL_NOT_VERIFIED" || code == "VERIFICATION_REQUIRED" {
                // Greenfield answers INVALID_CREDENTIALS for an unverified account even with the
                // right password (authentication/service.ts), so point at the real next step.
                self.error = "Finish verifying \(pending.email) first. Enter the code we emailed you."
            } else {
                self.error = Self.userFacing(api, host: host)
            }
            #if DEBUG
            lastDiagnostic = api.diagnosticDescription + (host.map { " · \($0)" } ?? "")
            #endif
            return false
        } catch {
            self.error = "Unable to sign in. Check your connection and try again."
            #if DEBUG
            lastDiagnostic = String(describing: error)
            #endif
            return false
        }
    }

    private static func userFacing(_ api: APIError, host: String?) -> String {
        if case .rejected(_, "INVALID_CREDENTIALS") = api {
            return invalidCredentialsMessage
        }
        return api.userFacingMessage
    }

    /// Greenfield gives an unverified account the same answer as a wrong password.
    static let invalidCredentialsMessage = "Email or password is incorrect. If you just created this account, verify your email first."

    /// Whether a failed sign-in for `email` should continue at the enter-code step.
    func signInNeedsVerification(email: String) -> Bool {
        guard let pending = pendingSignup else { return false }
        return pending.email == PendingSignup.normalizedEmail(email)
    }

    // MARK: Sign-up and verification

    /// Re-reads the pending sign-up (launch, foreground). An expired one is cleared with a notice.
    @discardableResult
    func restorePendingSignup() -> PendingSignup? {
        guard let stored = pendingStore.load() else {
            pendingSignup = nil
            return nil
        }
        if stored.isExpired(at: now()) {
            expire(stored)
            return nil
        }
        pendingSignup = stored
        return stored
    }

    /// Creates the account. Any 2xx — including 202 "check your email" and a GreenField
    /// #196 decoy for an email that already has an account — saves the pending record
    /// (never the password) so the code step survives the app closing. `accountId` is
    /// optional: a decoy may omit it or send a fake one.
    ///
    /// A legacy 409 `EMAIL_TAKEN` / `CONFLICT` is treated the same way, so the UI never
    /// reveals that the account exists.
    func register(payload: RegistrationPayload) async throws -> RegistrationResult {
        let result: RegistrationResult
        do {
            result = try await client.register(payload: payload)
        } catch let api as APIError where Self.isRateLimited(api) {
            let details = await client.lastFailureDetails(path: "/v1/accounts/register")
            rateLimitNotice = applyRateLimit(details)
            throw api
        } catch let api as APIError where Self.isExistingAccountConflict(api) {
            let details = await client.lastFailureDetails(path: "/v1/accounts/register")
            return persistPendingFromRegister(
                email: payload.email,
                handle: payload.handle,
                result: RegistrationResult(
                    accountID: nil,
                    status: nil,
                    challengeID: details?.challengeID,
                    verificationRequired: true,
                    handle: nil,
                    recipient: details?.recipient,
                    expiresAt: details?.expiresAt
                )
            )
        }
        return persistPendingFromRegister(email: payload.email, handle: payload.handle, result: result)
    }

    /// Saves the pending sign-up for a successful (or legacy-409) register and returns `result`.
    @discardableResult
    private func persistPendingFromRegister(email: String, handle: String, result: RegistrationResult) -> RegistrationResult {
        let started = now()
        pendingNotice = nil
        signupError = nil
        persist(PendingSignup(
            email: PendingSignup.normalizedEmail(email),
            handle: result.handle ?? handle,
            accountID: result.accountID,
            challengeID: result.challengeID,
            recipient: result.recipient,
            createdAt: started,
            expiresAt: PendingSignupStore.expiry(server: result.expiresAt, from: started),
            lastCodeSentAt: started,
            resendAvailableAt: started.addingTimeInterval(PendingSignupStore.resendCooldown)
        ))
        return result
    }

    /// Starts (or restarts) verification for an email typed on the verify screen, by asking for
    /// a new code. Used when nothing is pending on this device (expired, or another device).
    func requestCode(for email: String) async -> Bool {
        let normalized = PendingSignup.normalizedEmail(email)
        guard !resending, !normalized.isEmpty else { return false }
        if let pending = pendingSignup, pending.email == normalized { return await resendPendingCode() }
        resending = true; signupError = nil
        defer { resending = false }
        let started = now()
        do {
            let result = try await client.resendVerification(email: normalized)
            pendingNotice = Self.resendNotice(result, email: normalized)
            persist(PendingSignup(
                email: normalized,
                handle: nil,
                accountID: nil,
                challengeID: result.challengeID,
                recipient: result.recipient,
                createdAt: started,
                expiresAt: PendingSignupStore.expiry(server: result.expiresAt, from: started),
                lastCodeSentAt: started,
                resendAvailableAt: started.addingTimeInterval(PendingSignupStore.resendCooldown)
            ))
            return true
        } catch let api as APIError {
            if Self.isRateLimited(api) {
                let details = await client.lastFailureDetails(path: "/v1/accounts/resend-verification")
                signupError = Self.rateLimitMessage(details)
            } else {
                signupError = Self.verificationMessage(api)
            }
            return false
        } catch {
            signupError = Self.offlineMessage
            return false
        }
    }

    /// Seconds until "Resend code" is available again (0 when it is).
    func resendWait() -> TimeInterval {
        pendingSignup?.resendWait(at: now()) ?? 0
    }

    func resendPendingCode() async -> Bool {
        guard !resending, var pending = pendingSignup else { return false }
        let started = now()
        guard pending.resendWait(at: started) == 0 else { return false }
        resending = true; signupError = nil
        defer { resending = false }
        do {
            let result = try await client.resendVerification(email: pending.email)
            // Greenfield supersedes the previous code on resend. At ab0efa4f it does not return
            // the replacement challenge, so the old id is dropped rather than kept as if valid.
            pending.challengeID = result.challengeID
            pending.recipient = result.recipient ?? pending.recipient
            pending.lastCodeSentAt = started
            pending.resendAvailableAt = started.addingTimeInterval(PendingSignupStore.resendCooldown)
            pending.expiresAt = PendingSignupStore.expiry(server: result.expiresAt, from: started)
            pending.failedAttempts = 0
            // Don't present a resend as usable when the server didn't name the new code.
            pendingNotice = Self.resendNotice(result, email: pending.email)
            persist(pending)
            return true
        } catch let api as APIError {
            if Self.isRateLimited(api) {
                let details = await client.lastFailureDetails(path: "/v1/accounts/resend-verification")
                let wait = Self.rateLimitWait(details)
                pending.resendAvailableAt = started.addingTimeInterval(wait)
                persist(pending)
                signupError = Self.rateLimitMessage(details)
            } else {
                signupError = Self.verificationMessage(api)
            }
            return false
        } catch {
            signupError = Self.offlineMessage
            return false
        }
    }

    func verifyPendingCode(_ code: String) async -> Bool {
        let trimmed = code.filter { !$0.isWhitespace }
        guard !verifying, var pending = pendingSignup, !trimmed.isEmpty else { return false }
        if pending.isExpired(at: now()) {
            expire(pending)
            return false
        }
        guard !pending.isLocked else {
            signupError = Self.lockedMessage
            return false
        }
        verifying = true; signupError = nil
        defer { verifying = false }
        do {
            try await client.verifyEmail(challengeID: pending.challengeID, code: trimmed, token: nil)
            lastVerifiedEmail = pending.email
            abandonPendingSignup()
            return true
        } catch let api as APIError {
            // Only the resend-without-a-new-id path uses this notice. A #196 decoy
            // (or a legacy 409 with no challenge id) must look like an ordinary wrong code.
            if pending.challengeID == nil, pendingNotice == Self.resendUnconfirmableNotice,
               Self.isInvalidVerificationCode(api) {
                signupError = Self.resendUnconfirmableNotice
            } else if Self.isInvalidVerificationCode(api) {
                pending.failedAttempts += 1
                persist(pending)
                signupError = pending.isLocked
                    ? Self.lockedMessage
                    : Self.verificationMessage(api) + " \(PendingSignupStore.attemptLimit - pending.failedAttempts) tries left."
            } else if Self.isRateLimited(api) {
                let details = await client.lastFailureDetails(path: "/v1/accounts/verify-email")
                signupError = Self.rateLimitMessage(details)
            } else {
                signupError = Self.verificationMessage(api)
            }
            return false
        } catch {
            signupError = Self.offlineMessage
            return false
        }
    }

    /// "Use a different account", or any sign-in to another account: forget the pending
    /// sign-up on this device. Nothing server-side needs revoking (no session exists yet).
    func abandonPendingSignup() {
        pendingStore.clear()
        pendingSignup = nil
        signupError = nil
    }

    private func expire(_ pending: PendingSignup) {
        pendingStore.clear()
        pendingSignup = nil
        signupError = nil
        pendingNotice = "The code for \(pending.email) expired. Request a new code to finish creating your account, or sign in with another account."
    }

    /// Message shown by Create Account after a 429.
    private(set) var rateLimitNotice: String?

    /// Seconds left on the per-route limit (0 when sign-in/create may be tried again).
    func rateLimitWait(at date: Date? = nil) -> TimeInterval {
        guard let until = rateLimitedUntil else { return 0 }
        return max(0, until.timeIntervalSince(date ?? now()))
    }

    /// 403 EMAIL_VERIFICATION_REQUIRED: store the fresh challenge and send the person to the code.
    private func resumeVerification(email: String, details: GreenfieldFailureDetails?) {
        let normalized = PendingSignup.normalizedEmail(email)
        let started = now()
        let previous = pendingSignup?.email == normalized ? pendingSignup : nil
        persist(PendingSignup(
            email: normalized,
            handle: previous?.handle,
            accountID: previous?.accountID,
            challengeID: details?.challengeID,
            recipient: details?.recipient ?? previous?.recipient,
            createdAt: previous?.createdAt ?? started,
            expiresAt: PendingSignupStore.expiry(server: details?.expiresAt, from: started),
            lastCodeSentAt: started,
            resendAvailableAt: started.addingTimeInterval(PendingSignupStore.resendCooldown)
        ))
        let message = "Your email isn’t verified yet. We sent a fresh code to \(details?.recipient ?? normalized)."
        pendingNotice = message
        signupError = nil
        error = message
        resumeVerificationRequested = true
    }

    /// Applies a 429 to sign-in/create-account and returns the message to show.
    private func applyRateLimit(_ details: GreenfieldFailureDetails?) -> String {
        rateLimitedUntil = now().addingTimeInterval(Self.rateLimitWait(details))
        return Self.rateLimitMessage(details)
    }

    static func isRateLimited(_ api: APIError) -> Bool {
        if case .rejected(let status, let code) = api {
            return status == 429 || code == "RATE_LIMITED" || code == "TOO_MANY_REQUESTS"
        }
        return false
    }

    /// Greenfield has two 429s: the per-route limit (retryable, `retryAfter` "<n> seconds")
    /// and the verification-send limit (5 per 10 min, not retryable, no details).
    /// Prefer the seconds already resolved by `GreenfieldFailureDetails` (Retry-After
    /// header, then `details.retryAfterSeconds`, then the legacy `retryAfter` string).
    /// When no duration is given, fall back to the verification-send 10-minute window.
    static func rateLimitWait(_ details: GreenfieldFailureDetails?) -> TimeInterval {
        if let seconds = details?.retryAfterSeconds {
            return TimeInterval(max(1, seconds))
        }
        return PendingSignupStore.rateLimitedCooldown
    }

    static func rateLimitMessage(_ details: GreenfieldFailureDetails?) -> String {
        if let seconds = details?.retryAfterSeconds {
            return "Too many attempts. Try again in \(max(1, seconds)) seconds."
        }
        return "Too many codes requested. Try again in about 10 minutes."
    }

    /// Plain-language 400 `VALIDATION_FAILED` copy. Prefers a short server message
    /// such as "Email required" (#203 / #198). Never invents other sign-in methods.
    static func validationMessage(details: GreenfieldFailureDetails?, fallback: String? = nil) -> String {
        if let text = details?.message?.trimmingCharacters(in: .whitespacesAndNewlines),
           isPlainValidationMessage(text) {
            return text
        }
        return fallback ?? "Check the details you entered and try again."
    }

    static func isPlainValidationMessage(_ text: String) -> Bool {
        (2...80).contains(text.count) && !text.contains("{") && !text.contains("\n")
    }

    /// Resend copy that never claims the account exists (unknown emails get a decoy reply).
    static func resendNotice(_ result: ResendVerificationResult, email: String) -> String {
        guard result.challengeID != nil else { return resendUnconfirmableNotice }
        let target = result.recipient ?? email
        return "If \(target) has a sign-up waiting, a new code is on its way. Codes from earlier emails no longer work."
    }

    private func persist(_ pending: PendingSignup) {
        pendingSignup = pending
        do { try pendingStore.save(pending) } catch {
            // Still usable in memory for this launch; say plainly that it won't survive a restart.
            pendingNotice = "This device couldn’t save your sign-up securely. Keep Modula open until you’ve entered the code."
        }
    }

    static let offlineMessage = "We couldn’t reach Modula. Check your connection and try again."
    static let lockedMessage = "Too many wrong codes. That code is now locked: tap Resend code to get a new one."
    /// Greenfield at ab0efa4f supersedes the old code on resend without returning the new
    /// challenge id, so the app has nothing to confirm the new code against. Said plainly.
    static let resendUnconfirmableNotice = "A new code was sent, but this version of Modula can’t confirm resent codes yet, and your earlier code no longer works. Contact support to finish verifying, or sign in with another account."
    static let rateLimitedRegisterMessage = "Too many attempts. Try again in about 10 minutes."

    /// Legacy 409 / `EMAIL_TAKEN` (and close variants) that must not reveal the account.
    /// `HANDLE_TAKEN` is not included: that only says the username is taken.
    static func isExistingAccountConflict(_ api: APIError) -> Bool {
        guard case .rejected(let status, let code) = api else { return false }
        if isHandleTaken(code) { return false }
        if existingAccountCodes.contains(code) { return true }
        return status == 409
    }

    static func isHandleTaken(_ code: String) -> Bool {
        code == "HANDLE_TAKEN" || code == "USERNAME_TAKEN" || code == "HANDLE_UNAVAILABLE"
    }

    private static let existingAccountCodes: Set<String> = [
        "EMAIL_TAKEN", "EMAIL_EXISTS", "ACCOUNT_EXISTS", "ALREADY_REGISTERED", "CONFLICT"
    ]

    /// Wrong-code answers, including a #196 decoy challenge that will never verify.
    static func isInvalidVerificationCode(_ api: APIError) -> Bool {
        guard case .rejected(_, let code) = api else { return false }
        switch code {
        case "CHALLENGE_INVALID", "INVALID_CODE", "VERIFICATION_FAILED", "CHALLENGE_NOT_FOUND":
            return true
        default:
            return false
        }
    }

    /// Neutral copy used only as a safety net if a 409 ever surfaces as an error.
    static let checkEmailMessage = "Check your email. If you already have an account, you’ll get a message about signing in or resetting your password instead."

    /// Plain-language copy for Greenfield's sign-up errors.
    static func signupMessage(_ api: APIError, details: GreenfieldFailureDetails? = nil) -> String {
        if isHandleTaken(api.code ?? "") {
            return "That username is taken. Pick another one."
        }
        if isExistingAccountConflict(api) {
            return checkEmailMessage
        }
        switch api {
        case .rejected(_, "VALIDATION_FAILED"):
            return validationMessage(
                details: details,
                fallback: "Check your details: a valid email, a display name of 2 to 80 characters and a password of at least 10 characters."
            )
        case .rejected(_, "FORBIDDEN"):
            return "New accounts aren’t open right now."
        case .rejected(_, "RATE_LIMITED"), .rejected(_, "TOO_MANY_REQUESTS"), .rejected(429, _):
            return rateLimitedRegisterMessage
        default:
            return api.userFacingMessage
        }
    }

    /// Plain-language copy for Greenfield's verification (challenge) errors.
    static func verificationMessage(_ api: APIError) -> String {
        switch api {
        case .rejected(_, "CHALLENGE_INVALID"), .rejected(_, "INVALID_CODE"),
             .rejected(_, "VERIFICATION_FAILED"), .rejected(_, "CHALLENGE_NOT_FOUND"):
            return "That code didn’t work. Check the latest email from Modula and try again."
        case .rejected(_, "CHALLENGE_EXPIRED"):
            return "That code has expired. Tap Resend code to get a new one."
        case .rejected(_, "CHALLENGE_REPLAYED"):
            return "That code was already used. If your email is verified, sign in."
        default:
            return api.userFacingMessage
        }
    }

    func signOut() async {
        guard !busy else { return }
        await willSignOut?()
        busy = true; account = nil
        defer { busy = false }
        do {
            try await client.signOut()
            error = nil
        } catch {
            self.error = "Signed out locally. Server revocation could not be confirmed."
        }
    }

    /// The server ended the session (revoked, or refresh returned 401 UNAUTHENTICATED).
    /// Tokens are already cleared by the client; drop the account so the app returns to
    /// Sign In with a neutral notice. The pending sign-up record is kept.
    func sessionInvalidated() {
        guard account != nil else { return }
        account = nil
        error = "Your session ended. Sign in again to continue."
    }

    func requestPasswordReset(email: String) async -> Bool {
        let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy else { return false }
        guard !normalized.isEmpty else {
            error = "Email required"
            return false
        }
        busy = true; error = nil
        defer { busy = false }
        do {
            _ = try await client.requestPasswordReset(email: normalized)
            return true
        } catch let api as APIError {
            let details = await client.lastFailureDetails(path: "/v1/accounts/forgot-password")
            if case .rejected(_, "VALIDATION_FAILED") = api {
                self.error = Self.validationMessage(details: details, fallback: "Email required")
            } else {
                self.error = api.userFacingMessage
            }
            return false
        } catch {
            self.error = "Unable to request a password reset right now."
            return false
        }
    }
}
