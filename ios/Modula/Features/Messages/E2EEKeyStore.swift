import CryptoKit
import Foundation

/// P14 E2E DMs — on-device key material (design P14-E2E-DESIGN.md section 5).
///
/// Everything private lives only in the iOS Keychain, via the app's
/// KeychainStore (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly or
/// stricter). Private keys never leave the device and are never backed up
/// to the server — there is no server-side key backup, by design (section
/// 5.5): lose the phone, lose the keys, and contacts see a key change.
struct E2EEIdentity: Codable, Sendable {
    /// Ed25519 signing key: signs the signed prekey (section 5.1).
    var signingPrivateKey: Data
    /// X25519 agreement key: the long-term identity used in X3DH.
    var agreementPrivateKey: Data
    var signedPrekeyPrivateKey: Data
    var signedPrekeyID: Int
    var oneTimePrekeys: [Int: Data]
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
    func signedPrekeySignature() throws -> Data {
        try signingKey().signature(for: signedPrekeyPublicKey)
    }
}

enum E2EEKeyStore {
    private static let namespace = "e2ee.identity.v1"
    static let oneTimePrekeyPoolSize = 100
    static let oneTimePrekeyLowStock = 20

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
    static func rotateSignedPrekey() -> E2EEIdentity? {
        guard var identity = load() else { return nil }
        identity.signedPrekeyPrivateKey = Curve25519.KeyAgreement.PrivateKey().rawRepresentation
        identity.signedPrekeyID += 1
        let nextID = (identity.oneTimePrekeys.keys.max() ?? 0) + 1
        if identity.oneTimePrekeys.count < oneTimePrekeyPoolSize {
            for index in nextID..<(nextID + (oneTimePrekeyPoolSize - identity.oneTimePrekeys.count)) {
                identity.oneTimePrekeys[index] = Curve25519.KeyAgreement.PrivateKey().rawRepresentation
            }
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
        record.state = .verified
        all[actorID] = record
        persist(all)
    }

    static func purgeAll() {
        try? KeychainStore(namespace: namespace).clear()
    }

    private static func persist(_ records: [String: E2EETrustRecord]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? KeychainStore(namespace: namespace).save(data)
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
