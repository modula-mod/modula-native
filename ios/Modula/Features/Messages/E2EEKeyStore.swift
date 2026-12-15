import CryptoKit
import Foundation

/// P14 E2E DMs — on-device key material (design P14-E2E-DESIGN.md section 5).
///
/// Everything private lives only in the iOS Keychain, via the app's
/// KeychainStore (kSecAttrAccessibleWhenUnlockedThisDeviceOnly, the
/// design section 14 floor). Private keys never leave the device and are never backed up
/// to the server — there is no server-side key backup, by design (section
/// 5.5): lose the phone, lose the keys, and contacts see a key change.
/// A rotated-out KEM private key, retained for the 30-day grace
/// period (PQXDH design section 3.3) so a handshake fetched before
/// rotation can still decapsulate. Stored inside E2EEIdentity, which
/// lives only in the Keychain through the post-R10 KeychainStore
/// (WhenUnlockedThisDeviceOnly) — all KEM private material goes
/// through that helper, keyed by key id, exactly as the design
/// requires.
struct E2EERetiredKEMKey: Codable, Sendable {
    var privateRepresentation: Data
    var retiredAt: Date
}

struct E2EEIdentity: Codable, Sendable {
    /// Ed25519 signing key: signs the signed prekey (section 5.1).
    var signingPrivateKey: Data
    /// X25519 agreement key: the long-term identity used in X3DH.
    var agreementPrivateKey: Data
    var signedPrekeyPrivateKey: Data
    var signedPrekeyID: Int
    /// Previous signed prekey private keys, keyed by their key id
    /// (audit R4). Rotation used to overwrite the old SPK private key,
    /// which made any in-flight first message encrypted against the old
    /// SPK undecryptable. Retention rule: at most
    /// E2EEKeyStore.maxRetainedSignedPrekeys previous keys are kept,
    /// newest first; a retained key is dropped only when a newer
    /// rotation pushes it past that bound. Responders select the key by
    /// the handshake's usedSignedPrekeyID (see E2EESession.respond).
    var previousSignedPrekeys: [Int: Data] = [:]
    /// When the current signed prekey was created (rotation cadence,
    /// audit R3/R4). Nil for identities stored before this field
    /// existed; nil is treated as "rotation due".
    var signedPrekeyRotatedAt: Date? = nil
    var oneTimePrekeys: [Int: Data]
    /// PQXDH v2 KEM prekey (design section 3.3): the active key id and
    /// its private representation (seed form, see E2EEKEM.swift).
    /// Nil representation = this device has no KEM prekey (v1-only
    /// until enrolKEMIfNeeded succeeds). Additive fields: identities
    /// stored before S2 decode with the defaults.
    var kemKeyID: Int = 0
    var kemPrivateRepresentation: Data? = nil
    var kemRotatedAt: Date? = nil
    /// Retired KEM private keys by key id (grace retention, section 3.3).
    var retiredKEMKeys: [Int: E2EERetiredKEMKey] = [:]
    /// Key-store-local log of early retired-key deletions (section 3.3:
    /// a third rotation before the oldest grace expires deletes the
    /// oldest early and logs the event in the key store).
    var kemRetentionLog: [String] = []
    var deviceID: String
    var createdAt: Date

    var signingPublicKey: Data { (try! Curve25519.Signing.PrivateKey(rawRepresentation: signingPrivateKey)).publicKey.rawRepresentation }
    var agreementPublicKey: Data { (try! Curve25519.KeyAgreement.PrivateKey(rawRepresentation: agreementPrivateKey)).publicKey.rawRepresentation }
    var signedPrekeyPublicKey: Data { (try! Curve25519.KeyAgreement.PrivateKey(rawRepresentation: signedPrekeyPrivateKey)).publicKey.rawRepresentation }

    func signingKey() throws -> Curve25519.Signing.PrivateKey {
        try Curve25519.Signing.PrivateKey(rawRepresentation: signingPrivateKey)
    }
    func agreementKey() throws -> Curve25519.KeyAgreement.PrivateKey {
        try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: agreementPrivateKey)
    }
    func signedPrekeyKey() throws -> Curve25519.KeyAgreement.PrivateKey {
        try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: signedPrekeyPrivateKey)
    }
    /// The signed prekey private key for a specific key id: the current
    /// key when the id matches (or is nil, for handshakes that predate
    /// the id being carried), otherwise a retained previous key
    /// (audit R4). Nil when that key is gone — the caller must fail
    /// honestly rather than substitute the current key, because DH
    /// against the wrong SPK cannot produce the initiator's secret.
    func signedPrekeyPrivateKey(forID keyID: Int?) -> Data? {
        guard let keyID, keyID != signedPrekeyID else { return signedPrekeyPrivateKey }
        return previousSignedPrekeys[keyID]
    }
    func signedPrekeySignature() throws -> Data {
        try signingKey().signature(for: signedPrekeyPublicKey)
    }

    // MARK: PQXDH KEM prekey (design section 3.3)

    /// The active KEM public key, derived from the stored private
    /// representation on whichever provider this device uses.
    func kemPublicKey(provider: E2EEKEMProvider) throws -> Data {
        guard let representation = kemPrivateRepresentation else { throw E2EEKEMError.providerUnavailable }
        return try provider.publicKey(privateRepresentation: representation)
    }

    /// Ed25519 signature over the design section 3.3 input:
    /// "ModulaE2EE-KEM-v1" || kemKeyId (decimal) || publicKey (base64).
    func kemSignature(provider: E2EEKEMProvider) throws -> Data {
        let publicKey = try kemPublicKey(provider: provider)
        return try signingKey().signature(for: E2EEKEM.signatureInput(kemKeyID: kemKeyID, publicKey: publicKey))
    }

    /// The KEM private representation for a specific key id: the
    /// active key when the id matches, otherwise a retained retired
    /// key. Nil when that key is gone — responders must fail honestly
    /// rather than substitute the current key (design section 3.3,
    /// the R4 lesson applied to the new key type from birth).
    func kemPrivateRepresentation(forID keyID: Int) -> Data? {
        if keyID == kemKeyID { return kemPrivateRepresentation }
        return retiredKEMKeys[keyID]?.privateRepresentation
    }
}

enum E2EEKeyStore {
    private static let namespace = "e2ee.identity.v1"
    static let oneTimePrekeyPoolSize = 100
    static let oneTimePrekeyLowStock = 20
    /// Audit R4 retention bound: how many previous signed prekey
    /// private keys are kept alongside the current one.
    static let maxRetainedSignedPrekeys = 2
    /// Signed prekey rotation cadence (design section 5.1: every 7
    /// days or every 100 sessions, whichever first; the session-count
    /// trigger is not tracked, so the time trigger governs).
    static let signedPrekeyMaxAge: TimeInterval = 7 * 24 * 60 * 60
    /// PQXDH KEM retention (design section 3.3): retired KEM private
    /// keys are kept 30 days, at most two of them.
    static let kemRetiredGrace: TimeInterval = 30 * 24 * 60 * 60
    static let maxRetainedKEMKeys = 2

    static func load() -> E2EEIdentity? {
        guard let data = try? KeychainStore(namespace: namespace).load(),
              let identity = try? JSONDecoder().decode(E2EEIdentity.self, from: data) else { return nil }
        return identity
    }

    static func save(_ identity: E2EEIdentity) {
        guard let data = try? JSONEncoder().encode(identity) else { return }
        try? KeychainStore(namespace: namespace).save(data)
    }

    /// Generate a fresh identity for this device (section 5.1): identity
    /// signing + agreement keys, one signed prekey, and a pool of one-time
    /// prekeys. Called once per enrolment; the identity signing key for a
    /// device never rotates, so contacts can detect key changes.
    static func generate(deviceID: String = UUID().uuidString) -> E2EEIdentity {
        let signing = Curve25519.Signing.PrivateKey()
        let agreement = Curve25519.KeyAgreement.PrivateKey()
        let signedPrekey = Curve25519.KeyAgreement.PrivateKey()
        var pool: [Int: Data] = [:]
        for index in 1...oneTimePrekeyPoolSize {
            pool[index] = Curve25519.KeyAgreement.PrivateKey().rawRepresentation
        }
        let identity = E2EEIdentity(
            signingPrivateKey: signing.rawRepresentation,
            agreementPrivateKey: agreement.rawRepresentation,
            signedPrekeyPrivateKey: signedPrekey.rawRepresentation,
            signedPrekeyID: 1,
            signedPrekeyRotatedAt: Date(),
            oneTimePrekeys: pool,
            deviceID: deviceID,
            createdAt: Date()
        )
        save(identity)
        return identity
    }

    static func loadOrGenerate() -> E2EEIdentity {
        load() ?? generate()
    }

    /// Rotate the signed prekey and top the one-time pool back up
    /// (section 5.1: rotation limits prekey-compromise exposure).
    ///
    /// Audit R4: the outgoing SPK private key is RETAINED in
    /// previousSignedPrekeys (bounded by maxRetainedSignedPrekeys,
    /// newest kept) instead of being overwritten, so a first message
    /// whose handshake names the old key id can still be answered.
    static func rotateSignedPrekey() -> E2EEIdentity? {
        guard var identity = load() else { return nil }
        var retained = identity.previousSignedPrekeys
        retained[identity.signedPrekeyID] = identity.signedPrekeyPrivateKey
        if retained.count > maxRetainedSignedPrekeys {
            // Keep the newest previous keys by id; the oldest fall off.
            for staleID in retained.keys.sorted().prefix(retained.count - maxRetainedSignedPrekeys) {
                retained[staleID] = nil
            }
        }
        identity.previousSignedPrekeys = retained
        identity.signedPrekeyPrivateKey = Curve25519.KeyAgreement.PrivateKey().rawRepresentation
        identity.signedPrekeyID += 1
        identity.signedPrekeyRotatedAt = Date()
        topUpOneTimePrekeys(in: &identity)
        save(identity)
        return identity
    }

    /// Generate fresh one-time prekeys until the local pool is back at
    /// full size. Mutates the passed identity; the caller saves.
    static func topUpOneTimePrekeys(in identity: inout E2EEIdentity) {
        let nextID = (identity.oneTimePrekeys.keys.max() ?? 0) + 1
        if identity.oneTimePrekeys.count < oneTimePrekeyPoolSize {
            for index in nextID..<(nextID + (oneTimePrekeyPoolSize - identity.oneTimePrekeys.count)) {
                identity.oneTimePrekeys[index] = Curve25519.KeyAgreement.PrivateKey().rawRepresentation
            }
        }
    }

    /// Generate fresh one-time prekeys based on the SERVER's remaining
    /// count (audit R3, fix round note N3): exactly
    /// (oneTimePrekeyPoolSize - serverRemaining) new keys, however many
    /// private keys are held locally. The earlier local-count basis
    /// missed the drain case R3 exists to prevent: when the server hands
    /// out keys that never reach this device (a peer's fetch-and-discard,
    /// or a malicious drainer), those private keys stay in the local pool
    /// forever, so the local pool looks full while the server pool is
    /// empty and nothing was replenished. Fresh keys always take new ids
    /// above the current maximum, so a drained key is never re-issued
    /// under a different private key. Returns the updated identity when
    /// new keys were generated, nil when the server pool is already at
    /// (or above) the target size (the caller uploads only on a non-nil
    /// return, so a no-op top-up never spams the rotate endpoint).
    static func topUpOneTimePrekeys(serverRemaining: Int) -> E2EEIdentity? {
        let needed = oneTimePrekeyPoolSize - serverRemaining
        guard needed > 0, var identity = load() else { return nil }
        let nextID = (identity.oneTimePrekeys.keys.max() ?? 0) + 1
        for index in nextID..<(nextID + needed) {
            identity.oneTimePrekeys[index] = Curve25519.KeyAgreement.PrivateKey().rawRepresentation
        }
        save(identity)
        return identity
    }

    /// True when the current signed prekey is older than the rotation
    /// cadence (or predates rotation tracking).
    static func signedPrekeyRotationDue(_ identity: E2EEIdentity, now: Date = Date()) -> Bool {
        guard let rotatedAt = identity.signedPrekeyRotatedAt else { return true }
        return now.timeIntervalSince(rotatedAt) >= signedPrekeyMaxAge
    }

    // MARK: PQXDH KEM lifecycle (design sections 3.3 and 5.1)

    /// First v2 enrolment: run the provider self-test, and only on
    /// success generate and store the device's first KEM keypair.
    /// Failure = the path is treated as absent (fail closed to v1);
    /// no KEM material is stored. Returns true when this device holds
    /// an active KEM keypair afterwards.
    @discardableResult
    static func enrolKEMIfNeeded(provider: E2EEKEMProvider? = E2EEKEM.activeProvider) -> Bool {
        guard var identity = load() else { return false }
        if identity.kemPrivateRepresentation != nil { return true }
        guard let provider, E2EEKEM.selfTest(provider: provider) else { return false }
        guard let representation = try? provider.generatePrivateRepresentation() else { return false }
        identity.kemPrivateRepresentation = representation
        identity.kemKeyID = 1
        identity.kemRotatedAt = Date()
        save(identity)
        return true
    }

    /// Prune retired KEM keys: drop any past the 30-day grace, then
    /// enforce the at-most-two bound by deleting the oldest early.
    /// Every early deletion is logged in the key store (the identity's
    /// kemRetentionLog). Grace expiries are the designed schedule and
    /// are not logged as anomalies.
    static func pruneRetiredKEMKeys(in identity: inout E2EEIdentity, now: Date = Date()) {
        for (id, retired) in identity.retiredKEMKeys where now.timeIntervalSince(retired.retiredAt) >= kemRetiredGrace {
            identity.retiredKEMKeys[id] = nil
        }
        if identity.retiredKEMKeys.count > maxRetainedKEMKeys {
            for staleID in identity.retiredKEMKeys.keys.sorted().prefix(identity.retiredKEMKeys.count - maxRetainedKEMKeys) {
                identity.retiredKEMKeys[staleID] = nil
                identity.kemRetentionLog.append("early-delete retired KEM key \(staleID) at \(now.timeIntervalSince1970)")
            }
        }
    }

    /// One atomic bundle rotation (design section 3.3): new SPK + new
    /// KEM keypair, new ids, one save — the upload side (E2EEService)
    /// sends both in a single rotate call using the S1 payload fields.
    /// The outgoing KEM private key is NEVER overwritten: it moves to
    /// the retired store under its key id, pruned per the grace rules.
    /// When the device holds no KEM keypair and the provider self-test
    /// fails, the SPK rotation still happens and the device stays
    /// v1-only for KEM (fail closed, never broken v2).
    static func rotateBundle(provider: E2EEKEMProvider? = E2EEKEM.activeProvider) -> E2EEIdentity? {
        guard var identity = load() else { return nil }
        // SPK half: identical steps to rotateSignedPrekey.
        var retained = identity.previousSignedPrekeys
        retained[identity.signedPrekeyID] = identity.signedPrekeyPrivateKey
        if retained.count > maxRetainedSignedPrekeys {
            for staleID in retained.keys.sorted().prefix(retained.count - maxRetainedSignedPrekeys) {
                retained[staleID] = nil
            }
        }
        identity.previousSignedPrekeys = retained
        identity.signedPrekeyPrivateKey = Curve25519.KeyAgreement.PrivateKey().rawRepresentation
        identity.signedPrekeyID += 1
        identity.signedPrekeyRotatedAt = Date()
        topUpOneTimePrekeys(in: &identity)
        // KEM half.
        if let provider, E2EEKEM.selfTest(provider: provider),
           let representation = try? provider.generatePrivateRepresentation() {
            if let outgoing = identity.kemPrivateRepresentation {
                identity.retiredKEMKeys[identity.kemKeyID] = E2EERetiredKEMKey(privateRepresentation: outgoing, retiredAt: Date())
            }
            identity.kemPrivateRepresentation = representation
            identity.kemKeyID += 1
            identity.kemRotatedAt = Date()
            pruneRetiredKEMKeys(in: &identity)
        }
        save(identity)
        return identity
    }

    /// A used one-time prekey is deleted at once (section 5.2 step 3).
    static func consumeOneTimePrekey(id: Int) {
        guard var identity = load() else { return }
        identity.oneTimePrekeys[id] = nil
        save(identity)
    }

    /// Account isolation: an account change destroys every E2E key and
    /// session on this device, so the next account starts with no keys,
    /// no sessions and no trusted contacts from the previous account.
    /// Wired into AppEnvironment.resetAccountScopedStores.
    static func purgeAll() {
        try? KeychainStore(namespace: namespace).clear()
        E2EESessionStore.purgeAll()
        E2EETrustStore.purgeAll()
        E2EEEnabledStore.purgeAll()
        E2EEServerEncryptionStore.purgeAll()
        E2EEAppliedControlStore.purgeAll()
        // Chat P0: the enrolment binding, the own-actor cache and the
        // durable queued text are this account's too. Queued words in
        // particular must never survive into the next account.
        E2EEEnrolmentStore.purgeAll()
        E2EEOwnActorStore.purgeAll()
        E2EEQueuedTextStore.purgeAll()
    }
}

/// Per-contact trust state for safety numbers (section 5.4). Stored in the
/// Keychain alongside the identity; never on the server.
enum E2EETrustState: String, Codable, Sendable {
    case unverified
    case verified
    case changed
}

struct E2EETrustRecord: Codable, Sendable {
    var identityKey: Data
    var state: E2EETrustState
    var firstSeenAt: Date
}

enum E2EETrustStore {
    private static let namespace = "e2ee.trust.v1"

    static func records() -> [String: E2EETrustRecord] {
        guard let data = try? KeychainStore(namespace: namespace).load(),
              let decoded = try? JSONDecoder().decode([String: E2EETrustRecord].self, from: data) else { return [:] }
        return decoded
    }

    static func record(for actorID: String) -> E2EETrustRecord? { records()[actorID] }

    /// Trust on first use, but never silently re-trust: a different identity
    /// key for a known contact flips the record to .changed (section 5.4).
    @discardableResult
    static func observe(actorID: String, identityKey: Data) -> E2EETrustState {
        var all = records()
        if let existing = all[actorID] {
            if existing.identityKey == identityKey { return existing.state }
            all[actorID] = E2EETrustRecord(identityKey: identityKey, state: .changed, firstSeenAt: existing.firstSeenAt)
            persist(all)
            return .changed
        }
        all[actorID] = E2EETrustRecord(identityKey: identityKey, state: .unverified, firstSeenAt: Date())
        persist(all)
        return .unverified
    }

    static func markVerified(actorID: String) {
        var all = records()
        guard var record = all[actorID] else { return }
        // A changed key cannot be marked verified straight from the
        // changed state (section 5.4): the user must first explicitly
        // accept the new key, then verify it as its own step.
        guard record.state != .changed else { return }
        record.state = .verified
        all[actorID] = record
        persist(all)
    }

    /// The only way out of the .changed state: the user has seen the
    /// key-change warning and explicitly accepts the new identity key.
    /// Acceptance is not verification — the record returns to
    /// .unverified, and marking it verified remains a separate step
    /// taken after comparing safety numbers.
    @discardableResult
    static func acceptChangedIdentity(actorID: String) -> E2EETrustState? {
        var all = records()
        guard var record = all[actorID], record.state == .changed else {
            return all[actorID]?.state
        }
        record.state = .unverified
        all[actorID] = record
        persist(all)
        return .unverified
    }

    /// True while a key change for this contact is waiting for the
    /// user's explicit acceptance. Sending and decrypting under the new
    /// key are blocked in this state (section 5.4).
    static func keyChangeAwaitingAcceptance(actorID: String) -> Bool {
        record(for: actorID)?.state == .changed
    }

    static func purgeAll() {
        try? KeychainStore(namespace: namespace).clear()
    }

    private static func persist(_ records: [String: E2EETrustRecord]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? KeychainStore(namespace: namespace).save(data)
    }
}

/// The section 5.4 key-change gate, kept as one small decision so the
/// send path, the receive path and the tests all apply exactly the same
/// rule: while a contact's identity key change is unaccepted, nothing is
/// sent to that contact and nothing received from them is decrypted or
/// shown. Only E2EETrustStore.acceptChangedIdentity clears the block.
enum E2EEKeyChangeGate {
    static func isBlocked(trustState: E2EETrustState) -> Bool {
        trustState == .changed
    }
}

/// Safety numbers (section 5.4): SHA-256 over the two sorted identity keys,
/// rendered as 60 digits, Signal-style, so users can compare or scan.
enum E2EESafetyNumber {
    static func digits(localIdentity: Data, remoteIdentity: Data) -> String {
        let sorted = [localIdentity, remoteIdentity].sorted { $0.lexicographicallyPrecedes($1) }
        var data = Data()
        for key in sorted { data.append(key) }
        let digest = SHA256.hash(data: data)
        let bytes = Array(digest)
        var groups: [String] = []
        for index in 0..<12 {
            let value = (Int(bytes[index * 2]) << 8 | Int(bytes[index * 2 + 1])) % 100_000
            groups.append(String(format: "%05d", value))
        }
        return groups.joined(separator: " ")
    }
}
