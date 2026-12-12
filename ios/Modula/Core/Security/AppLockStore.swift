import Foundation
import Observation

@MainActor @Observable
final class AppLockStore {
    private let credentials: AppLockCredentialStoring
    private let biometrics: BiometricAuthenticating
    private let defaults: UserDefaults
    private let settingsKey = "modula.native.applock.settings.v1"

    private(set) var settings: AppLockSettings
    private(set) var isLocked: Bool
    private(set) var failedAttempts = 0
    private(set) var cooldownUntil: ContinuousClock.Instant?
    private(set) var lastError: String?
    private var backgroundedAt: ContinuousClock.Instant?
    /// True while our own LAContext prompt is on screen. The Face ID sheet makes the
    /// scene go .inactive → .active; that must never relock or show the privacy cover.
    private(set) var isAuthenticating = false
    /// Armed on cold launch and after a real background relock; consumed by the lock
    /// screen so Face ID auto-prompts at most once per foreground.
    private var autoPromptArmed = false
    /// Speed: Keychain presence of each secret, and the LocalAuthentication availability. The lock
    /// screen redraws every second (clock) and read `isSlideOnly` / `hasPasscode` / biometrics in
    /// several places per frame: ~18 Keychain queries and ~5 LAContexts a second. Only this store
    /// writes the secrets, so it invalidates on every write; availability refreshes on foreground.
    @ObservationIgnored private var secretPresenceCache: [AppLockSecretKind: AppLockSecretPresence] = [:]
    /// Bumped whenever storage is re-read, so the lock screen redraws out of (or
    /// into) the storage-unavailable state; the cache itself is not observed.
    private(set) var storageRevision = 0
    @ObservationIgnored private var cachedBiometricAvailability: BiometricAvailability?
    /// Epoch of the current lock session. It advances on every lock/unlock,
    /// credential write, enable change and sign-out reset — and the sign-out
    /// reset is the account-change hook, so this also binds an in-flight
    /// biometric prompt to the account that started it. A Face ID success
    /// that returns into a different epoch unlocks nothing.
    @ObservationIgnored private var lockGeneration = 0

    init(
        credentials: AppLockCredentialStoring = AppLockCredentialStore(),
        biometrics: BiometricAuthenticating = SystemBiometricAuthService(),
        defaults: UserDefaults = .standard,
        startsLockedIfEnabled: Bool = true
    ) {
        self.credentials = credentials
        self.biometrics = biometrics
        self.defaults = defaults
        if credentials is AppLockCredentialStore { AppLockCredentialStore.purgeRetiredVerifiers() }
        var settings = defaults.data(forKey: settingsKey).flatMap {
            try? JSONDecoder().decode(AppLockSettings.self, from: $0)
        } ?? .default
        let presences = Dictionary(uniqueKeysWithValues: AppLockSecretKind.allCases.map {
            ($0, Self.readPresence(of: $0, from: credentials))
        })
        self.secretPresenceCache = presences
        // Only PROVEN absence of every secret may turn the lock off. The basis
        // is any present or unreadable secret (passcode, pattern or Orbit), or
        // the explicit slide-only choice: a legacy pattern/Orbit-only lock, or
        // an unreadable one, is still a lock. A storage error is not absence.
        // A pending reset is the one other off state: its verifiers belong to a
        // signed-out account, are quarantined, and lock nobody.
        if settings.resetPending {
            settings.enabled = false
            settings.slideOnlyAllowed = false
        } else if !Self.hasLockBasis(presences: presences, slideOnlyAllowed: settings.slideOnlyAllowed) {
            settings.enabled = false
        }
        if !settings.resetPending {
            settings.method = Self.reconciledMethod(settings.method, presences: presences)
        }
        self.settings = settings
        // Restore rate limiting across relaunches so killing the app doesn't reset it.
        let savedFailures = defaults.integer(forKey: "modula.native.applock.failures.v1")
        self.failedAttempts = savedFailures
        if let until = defaults.object(forKey: "modula.native.applock.cooldown.v1") as? Date, until > Date() {
            self.cooldownUntil = ContinuousClock.now.advanced(by: .seconds(until.timeIntervalSinceNow))
        }
        // Enabled here already means some secret is present or unreadable, or
        // the user chose slide-only. Unreadable locks; it never waves anyone through.
        self.isLocked = startsLockedIfEnabled && settings.enabled
        self.autoPromptArmed = isLocked
    }

    /// Returns true exactly once per lock-from-foreground, and only when Face ID is usable.
    func consumeAutoPrompt() -> Bool {
        guard autoPromptArmed, isLocked, !isAuthenticating, canUseBiometrics else { return false }
        autoPromptArmed = false
        return true
    }

    var enabled: Bool { settings.enabled }
    var requiresUnlock: Bool { settings.enabled && isLocked }
    var biometricAvailability: BiometricAvailability {
        if let cachedBiometricAvailability { return cachedBiometricAvailability }
        let value = biometrics.availability()
        cachedBiometricAvailability = value
        return value
    }

    private static func readPresence(of kind: AppLockSecretKind,
                                     from credentials: AppLockCredentialStoring) -> AppLockSecretPresence {
        do {
            let exists = kind == .passcode ? try credentials.hasPasscode() : try credentials.hasSecret(kind)
            return exists ? .present : .absent
        } catch {
            return .unavailable
        }
    }

    /// The chosen method while its secret is proven present; otherwise any secret
    /// that is proven present (passcode first), so one corrupt pattern record can
    /// never lock out a working passcode. With nothing proven present the choice
    /// is kept: the storage-unavailable screen, not a pad, is what shows.
    private static func reconciledMethod(_ method: AppLockMethod,
                                         presences: [AppLockSecretKind: AppLockSecretPresence]) -> AppLockMethod {
        if presences[method.secretKind] == .present { return method }
        if presences[.passcode] == .present { return .passcode }
        if presences[.pattern] == .present { return .pattern }
        if presences[.orbit] == .present { return .orbit }
        return method
    }

    /// Cached Keychain presence, tri-state. `unavailable` is cached too (the lock
    /// screen redraws every second); retry, foreground and cold launch re-read.
    private func presence(of kind: AppLockSecretKind) -> AppLockSecretPresence {
        _ = storageRevision
        if let known = secretPresenceCache[kind] { return known }
        let value = Self.readPresence(of: kind, from: credentials)
        secretPresenceCache[kind] = value
        return value
    }

    private var allPresences: [AppLockSecretKind: AppLockSecretPresence] {
        Dictionary(uniqueKeysWithValues: AppLockSecretKind.allCases.map { ($0, presence(of: $0)) })
    }

    /// The lock is on, no secret is proven present, and at least one read failed:
    /// Modula cannot tell whether a secret exists, so it stays locked. One proven
    /// secret is enough to unlock normally, so a single corrupt record does not
    /// force a sign-out while another method still works.
    var isStorageUnavailable: Bool {
        guard settings.enabled, !settings.resetPending else { return false }
        let values = AppLockSecretKind.allCases.map { presence(of: $0) }
        return !values.contains(.present) && values.contains(.unavailable)
    }

    /// Something to lock with: any secret that is present or unreadable, or the
    /// user's explicit slide-only choice. Proven absence of all three without
    /// the choice is not a lock; one absent passcode beside a present or
    /// unreadable pattern/Orbit still is.
    private static func hasLockBasis(presences: [AppLockSecretKind: AppLockSecretPresence],
                                     slideOnlyAllowed: Bool) -> Bool {
        slideOnlyAllowed || AppLockSecretKind.allCases.contains { presences[$0] != .absent }
    }

    private var hasLockBasis: Bool {
        !settings.resetPending
            && Self.hasLockBasis(presences: allPresences, slideOnlyAllowed: settings.slideOnlyAllowed)
    }

    /// A sign-out reset whose deletion is not yet proven. Setup retries the
    /// clear and refuses until absence is proven; nothing unlocks with the
    /// quarantined verifiers.
    var hasPendingReset: Bool { settings.resetPending }

    /// Re-read every secret from storage, never the cache. Every transition
    /// that can lock, unlock or prompt goes through here first, so storage
    /// that failed mid-session cannot be waved through on a stale presence.
    @discardableResult
    private func freshPresences() -> [AppLockSecretKind: AppLockSecretPresence] {
        invalidateSecretCache()
        let presences = allPresences
        if !settings.resetPending {
            settings.method = Self.reconciledMethod(settings.method, presences: presences)
        }
        storageRevision += 1
        return presences
    }

    /// The only place a fresh read may turn an enabled lock off: every secret
    /// proven absent and no slide-only choice. That state has nothing to
    /// unlock with, so it resolves honestly instead of leaving a pad that can
    /// only fail and accrue cooldown. Returns whether a basis remains.
    @discardableResult
    private func reconcileLockBasis(_ presences: [AppLockSecretKind: AppLockSecretPresence]) -> Bool {
        if settings.resetPending {
            if settings.enabled || isLocked {
                lockGeneration += 1
                settings.enabled = false
                settings.slideOnlyAllowed = false
                isLocked = false
                autoPromptArmed = false
                persist()
            }
            return false
        }
        let basis = Self.hasLockBasis(presences: presences, slideOnlyAllowed: settings.slideOnlyAllowed)
        if settings.enabled, !basis {
            lockGeneration += 1
            settings.enabled = false
            isLocked = false
            autoPromptArmed = false
            lastError = nil
            persist()
        }
        return basis
    }

    /// "Try Again" on the storage-unavailable lock screen. Recovering to
    /// proven absence of everything, without a slide choice, turns the lock
    /// off; recovering to a secret keeps it locked on that secret.
    func retryStorage() {
        reconcileLockBasis(freshPresences())
        if !isStorageUnavailable { lastError = nil }
    }

    /// A verify that throws may mean storage just became unreadable: re-read so
    /// the lock screen shows the unavailable state, not a pad that can only fail.
    private func noteStorageError() {
        reconcileLockBasis(freshPresences())
    }

    private func invalidateSecretCache() { secretPresenceCache = [:] }
    var canUseBiometrics: Bool {
        settings.enabled && !settings.resetPending && hasLockBasis
            && settings.biometricsEnabled && !isStorageUnavailable && biometricAvailability.isUsable
    }
    var shouldCoverAppSwitcher: Bool { settings.hideInAppSwitcher || requiresUnlock }

    func refreshColdLaunchLock() {
        cachedBiometricAvailability = nil
        let presences = freshPresences()
        guard settings.enabled, reconcileLockBasis(presences) else {
            isLocked = false
            return
        }
        lockGeneration += 1
        isLocked = true
        autoPromptArmed = true
    }

    /// "Lock Now": locks immediately without leaving the app. Storage is
    /// re-read first, never the cache: a Keychain that failed mid-session
    /// locks into the storage-unavailable screen, and no armed Face ID prompt
    /// can unlock over it on a stale "present".
    @discardableResult
    func lockNow() -> Bool {
        let presences = freshPresences()
        guard settings.enabled, !isLocked, reconcileLockBasis(presences) else { return false }
        lockGeneration += 1
        isLocked = true
        // Face ID prompts straight away, as after a background relock — and
        // only if the fresh read left a proven basis for it.
        autoPromptArmed = true
        return true
    }

    func recordBackground() {
        guard !isAuthenticating else { return }
        backgroundedAt = ContinuousClock.now
        if settings.interval == .immediately, settings.enabled, !isLocked {
            guard reconcileLockBasis(freshPresences()) else { return }
            lockGeneration += 1
            isLocked = true
            autoPromptArmed = true
        }
    }

    func evaluateForeground() {
        // Face ID may have been turned off / re-enrolled in iOS Settings while we were away.
        cachedBiometricAvailability = nil
        let presences = freshPresences()
        // Unreadable storage keeps (or makes) the lock; only proven absence of
        // every secret, without a slide-only choice, may clear it.
        guard settings.enabled, reconcileLockBasis(presences) else {
            isLocked = false
            return
        }
        // Only a real trip to the background can relock. An .inactive → .active bounce
        // (Face ID sheet, Control Centre, notification shade) leaves the lock state alone.
        guard !isAuthenticating, let backgroundedAt else { return }
        self.backgroundedAt = nil
        if settings.interval == .immediately || ContinuousClock.now - backgroundedAt >= settings.interval.duration {
            if !isLocked {
                lockGeneration += 1
                autoPromptArmed = true
            }
            isLocked = true
        }
    }

    var hasPasscode: Bool { !settings.resetPending && presence(of: .passcode) == .present }

    /// Slide to unlock is a privacy screen the user chose, over PROVEN absence of
    /// every secret. An unreadable Keychain is not absence, no secret without
    /// the slide-only choice is not slide-only either, and a quarantined
    /// pending reset is never slide-only.
    var isSlideOnly: Bool {
        let allAbsent = AppLockSecretKind.allCases.allSatisfy { presence(of: $0) == .absent }
        return !settings.resetPending && settings.slideOnlyAllowed && allAbsent
    }

    /// Slide to unlock. Storage is re-read at the moment of the slide, so a
    /// cached "all absent" from before storage failed unlocks nothing. Only
    /// ever succeeds on the slide-only privacy screen above, never as a bypass
    /// of a real (or unreadable) passcode/pattern/Orbit.
    func unlockBySlide() -> Bool {
        freshPresences()
        guard settings.enabled, isLocked, isSlideOnly else { return false }
        succeed()
        return true
    }

    /// `allowSlideOnly`: the user explicitly chose App Lock without a passcode.
    func setEnabled(_ enabled: Bool, allowSlideOnly: Bool = false) throws {
        if enabled {
            // A previous account's un-cleared verifiers are never a basis to
            // re-enable on: the clear is retried and absence must be proven.
            try resolvePendingReset()
            let presences = freshPresences()
            if allowSlideOnly {
                // Never record a slide-only choice over unreadable storage: the
                // secret that might be there must stay in charge.
                guard !presences.values.contains(.unavailable) else {
                    lastError = "Lock storage is unavailable."
                    throw APIError.secureStorage
                }
                settings.slideOnlyAllowed = true
            } else if presences.values.contains(.present) || settings.slideOnlyAllowed {
                // Any proven secret is a basis, pattern/Orbit included.
            } else if presences.values.contains(.unavailable) {
                lastError = "Lock storage is unavailable."
                throw APIError.secureStorage
            } else {
                lastError = "Create a 6-digit Modula passcode first."
                throw APIError.secureStorage
            }
        } else {
            settings.slideOnlyAllowed = false
        }
        lockGeneration += 1
        settings.enabled = enabled
        isLocked = enabled
        autoPromptArmed = false
        persist()
    }

    func setInterval(_ interval: AppLockInterval) {
        settings.interval = interval
        persist()
    }

    func setBiometricsEnabled(_ enabled: Bool) {
        // Turning biometrics off mid-prompt must strand that prompt's success.
        if !enabled { lockGeneration += 1 }
        settings.biometricsEnabled = enabled
        persist()
    }

    func setHideInAppSwitcher(_ enabled: Bool) {
        settings.hideInAppSwitcher = enabled
        persist()
    }

    func setPasscode(_ passcode: String) throws {
        // Never layer a new passcode over a previous account's un-cleared
        // pattern/Orbit: a pending reset must be proven clear first.
        try resolvePendingReset()
        defer { invalidateSecretCache() }
        try credentials.setPasscode(passcode)
        lockGeneration += 1
        lastError = nil
        failedAttempts = 0
        cooldownUntil = nil
        persistFailures()
    }

    // MARK: - Methods, effects, alternative secrets

    var attemptsBeforeCooldown: Int {
        max(0, AppLockAttemptPolicy.freeAttempts - failedAttempts)
    }

    func hasSecret(for method: AppLockMethod) -> Bool {
        !settings.resetPending && presence(of: method.secretKind) == .present
    }

    /// Stores a pattern/Orbit verifier (salted PBKDF2, Keychain, this device only) and switches to it.
    func setAlternativeSecret(_ value: String, for method: AppLockMethod) throws {
        guard method != .passcode else { try setPasscode(value); return }
        try resolvePendingReset()
        defer { invalidateSecretCache() }
        try credentials.setSecret(value, kind: method.secretKind)
        lockGeneration += 1
        settings.method = method
        persist()
    }

    func setMethod(_ method: AppLockMethod) {
        guard method == .passcode || hasSecret(for: method) else { return }
        settings.method = method
        persist()
    }

    func setEffectsEnabled(_ value: Bool) { settings.effectsEnabled = value; persist() }
    func setShowsGreeting(_ value: Bool) { settings.showsGreeting = value; persist() }
    func setHidesPatternTrail(_ value: Bool) { settings.hidesPatternTrail = value; persist() }
    func setHapticsEnabled(_ value: Bool) { settings.hapticsEnabled = value; persist() }
    func setClockStyle(_ style: AppLockClockStyle) { settings.clockStyle = style; persist() }

    func haptic(_ semantic: HapticSemantic) {
        guard settings.hapticsEnabled else { return }
        HapticEngine.shared.play(semantic)
    }

    /// Verifies a pattern/Orbit attempt. Shares the passcode's attempt counter and cooldown.
    func unlock(withSecret value: String, method: AppLockMethod) -> Bool {
        if method == .passcode { return unlock(withPasscode: value) }
        guard settings.enabled, isLocked, !settings.resetPending else { return false }
        // Fresh basis, and this method's secret proven present: an attempt on
        // a vanished or unreadable secret is not a wrong attempt.
        let presences = freshPresences()
        guard reconcileLockBasis(presences), presences[method.secretKind] == .present else {
            if presences[method.secretKind] == .unavailable { lastError = "Lock storage is unavailable." }
            return false
        }
        if let cooldownUntil, ContinuousClock.now < cooldownUntil {
            lastError = "Too many attempts. Try again shortly."
            return false
        }
        do {
            if try credentials.verifySecret(value, kind: method.secretKind) {
                succeed()
                return true
            }
            registerFailure()
            lastError = switch method {
            case .pattern: "Wrong pattern."
            default: "Rings don’t line up."
            }
            return false
        } catch {
            noteStorageError()
            lastError = "Lock storage is unavailable."
            return false
        }
    }

    private func succeed() {
        lockGeneration += 1
        isLocked = false
        failedAttempts = 0
        cooldownUntil = nil
        lastError = nil
        persistFailures()
    }

    private func persistFailures() {
        defaults.set(failedAttempts, forKey: "modula.native.applock.failures.v1")
        if let cooldownUntil {
            let remaining = cooldownUntil - ContinuousClock.now
            let secs = Double(remaining.components.seconds) + Double(remaining.components.attoseconds) / 1e18
            defaults.set(Date().addingTimeInterval(max(0, secs)), forKey: "modula.native.applock.cooldown.v1")
        } else {
            defaults.removeObject(forKey: "modula.native.applock.cooldown.v1")
        }
    }

    func unlock(withPasscode passcode: String) -> Bool {
        guard settings.enabled, isLocked, !settings.resetPending else { return false }
        let presences = freshPresences()
        guard reconcileLockBasis(presences), presences[.passcode] == .present else {
            if presences[.passcode] == .unavailable { lastError = "Passcode storage is unavailable." }
            return false
        }
        if let cooldownUntil, ContinuousClock.now < cooldownUntil {
            lastError = "Too many attempts. Try again shortly."
            return false
        }
        do {
            let ok = try credentials.verifyPasscode(passcode)
            if ok {
                succeed()
                return true
            }
            registerFailure()
            lastError = "Incorrect passcode."
            return false
        } catch {
            noteStorageError()
            lastError = "Passcode storage is unavailable."
            return false
        }
    }

    func unlockWithBiometrics() async -> Bool {
        // Biometrics unlock a lock with a proven basis: a secret known to
        // exist, or the chosen all-absent privacy screen. Storage is re-read
        // before the prompt, so they never run over unreadable storage or a
        // stale cache, and never while already unlocked.
        guard settings.enabled, isLocked, !settings.resetPending else { return false }
        guard reconcileLockBasis(freshPresences()) else { return false }
        guard !isStorageUnavailable else {
            lastError = "Lock storage is unavailable."
            return false
        }
        guard canUseBiometrics else {
            lastError = biometricAvailability.explanation
            return false
        }
        // Only one evaluatePolicy at a time.
        guard !isAuthenticating else { return false }
        let generation = lockGeneration
        isAuthenticating = true
        let result = await biometrics.authenticate(reason: "Unlock Modula")
        isAuthenticating = false
        // A failed scan can move Face ID into lockout: re-read availability next time.
        cachedBiometricAvailability = nil
        autoPromptArmed = false
        switch result {
        case .success:
            // The prompt took time, and anything may have happened behind it:
            // storage failing, a sign-out or account switch, a credential
            // change, biometrics turned off, another unlock and relock. The
            // success counts only for the exact lock session that asked, with
            // a freshly proven basis and biometrics still allowed.
            let presences = freshPresences()
            guard generation == lockGeneration, settings.enabled, isLocked,
                  !settings.resetPending, reconcileLockBasis(presences),
                  !isStorageUnavailable, canUseBiometrics else {
                if isStorageUnavailable { lastError = "Lock storage is unavailable." }
                return false
            }
            succeed()
            return true
        case .cancelled:
            lastError = nil
            return false
        case .unavailable:
            lastError = biometricAvailability.explanation
            return false
        case .failed:
            lastError = "Biometric unlock didn’t succeed. Enter your Modula passcode."
            return false
        }
    }

    func remainingCooldown() -> Duration {
        guard let cooldownUntil else { return .seconds(0) }
        let remaining = cooldownUntil - ContinuousClock.now
        return remaining < .seconds(0) ? .seconds(0) : remaining
    }

    /// Delete every secret kind, attempting all of them even when one fails,
    /// then prove it: deletion counts only when no delete threw and a fresh
    /// read shows every kind absent. Unreadable is not deleted.
    private func clearEverySecret() -> Bool {
        var everyDeleteSucceeded = true
        for kind in AppLockSecretKind.allCases {
            do { try credentials.clearSecret(kind) } catch { everyDeleteSucceeded = false }
        }
        let presences = freshPresences()
        return everyDeleteSucceeded && presences.values.allSatisfy { $0 == .absent }
    }

    /// Retry a pending reset's clear. Setup and re-enable call this first and
    /// refuse while it throws, so a previous account's passcode, pattern or
    /// Orbit can never become the next account's lock or survive under a new
    /// passcode. The pending flag and the error stay until absence is proven.
    private func resolvePendingReset() throws {
        guard settings.resetPending else { return }
        guard clearEverySecret() else {
            lastError = "The previous App Lock could not be removed from this device yet. Try again shortly."
            throw APIError.secureStorage
        }
        lockGeneration += 1
        settings.resetPending = false
        lastError = nil
        persist()
    }

    func resetAfterSignOut() {
        lockGeneration += 1
        // Quarantine first, persisted, then delete: even a kill mid-reset
        // leaves the old verifiers untrusted. The flag is dropped only when
        // deletion of every kind is proven; otherwise it stays, with the
        // error surfaced, and the next setup retries the clear.
        settings = .default
        settings.resetPending = true
        isLocked = false
        autoPromptArmed = false
        backgroundedAt = nil
        failedAttempts = 0
        cooldownUntil = nil
        persist()
        persistFailures()
        if clearEverySecret() {
            settings = .default
            lastError = nil
            defaults.removeObject(forKey: settingsKey)
        } else {
            lastError = "The previous App Lock could not be removed from this device yet. Try again shortly."
        }
    }

    func disableAndClearPasscode() throws {
        // Every kind attempted, absence proven, and only then off: a partial
        // clear leaves the lock enabled on whatever secret remains.
        guard clearEverySecret() else {
            lastError = "Lock storage is unavailable."
            throw APIError.secureStorage
        }
        lockGeneration += 1
        settings.enabled = false
        settings.slideOnlyAllowed = false
        settings.resetPending = false
        isLocked = false
        autoPromptArmed = false
        persist()
    }

    private func registerFailure() {
        failedAttempts += 1
        let delay = AppLockAttemptPolicy.delay(afterFailureCount: failedAttempts)
        if delay > .seconds(0) {
            cooldownUntil = ContinuousClock.now.advanced(by: delay)
        }
        persistFailures()
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(settings), forKey: settingsKey)
    }
}
