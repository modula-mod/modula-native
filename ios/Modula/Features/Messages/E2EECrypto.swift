import CryptoKit
import Foundation

/// P14 E2E DMs — protocol layer (design P14-E2E-DESIGN.md sections 4-6).
///
/// Suite, pinned by the design (section 4.5): X25519 key agreement, Ed25519
/// signed prekeys, HKDF-SHA-256, AES-256-GCM message encryption, SHA-256
/// safety numbers. The constructions are the published Signal Protocol
/// constructions — X3DH for the initial agreement and the Double Ratchet
/// for messages — built on CryptoKit's audited primitives. No novel
/// cryptography is introduced here.
///
/// Two honest limits, both recorded in the design:
/// - PQXDH's ML-KEM-768 component (section 4.5) is not in CryptoKit; the
///   design's own fallback applies — v1 ships X3DH and the post-quantum
///   component follows with the libsignal integration, never by silently
///   downgrading the rest of the suite.
/// - The full libsignal Swift integration is the pre-launch audit target
///   (section 15); this layer is the v1 transport the audit reviews.

struct E2EEPrekeyBundle: Sendable {
    var deviceID: String
    var identityKey: Data        // X25519 agreement public
    var identitySigningKey: Data // Ed25519 public; verifies the signed prekey
    var signedPrekeyID: Int
    var signedPrekey: Data
    var signedPrekeySignature: Data
    var oneTimePrekeyID: Int?
    var oneTimePrekey: Data?
    var kemPublicKey: Data?

    /// Section 5.2 step 1: a bundle whose signed prekey does not verify
    /// against the identity signing key is refused.
    func verifySignedPrekey() -> Bool {
        guard let signing = try? Curve25519.Signing.PublicKey(rawRepresentation: identitySigningKey) else { return false }
        return signing.isValidSignature(signedPrekeySignature, for: signedPrekey)
    }
}

struct E2EEHeader: Codable, Sendable {
    var ratchetPublic: Data
    var previousCounter: Int
    var counter: Int
}

/// A sealed E2E message: header + AES-256-GCM combined ciphertext. This is
/// the whole payload that rides inside the server envelope's ciphertext
/// field; the server never sees any of its structure (section 6).
struct E2EESealedMessage: Codable, Sendable {
    var header: E2EEHeader
    var ciphertext: Data

    var envelopeCiphertext: Data { (try? JSONEncoder().encode(self)) ?? Data() }
    static func fromEnvelope(_ data: Data) -> E2EESealedMessage? {
        try? JSONDecoder().decode(E2EESealedMessage.self, from: data)
    }
}

enum E2EECryptoError: Error {
    case invalidBundle
    case noSession
    case decryptionFailed
    case tooManySkippedKeys
    /// The contact's identity key changed and the user has not yet
    /// explicitly accepted the new key (design section 5.4). Sending is
    /// blocked while this is thrown; it is never cleared implicitly.
    case identityKeyChanged
    /// The handshake names a signed prekey this device no longer holds
    /// (audit R4): it was rotated away and its retention bound passed.
    /// Failing honestly here is the only correct outcome — substituting
    /// the current SPK would derive a different secret and fail later,
    /// less diagnosably.
    case signedPrekeyUnavailable
}

/// Double Ratchet session state (section 5.6). Codable so the session store
/// can persist it in the Keychain; private ratchet keys never leave it.
struct E2EESession: Codable, Sendable {
    var rootKey: Data
    var sendingChainKey: Data?
    var receivingChainKey: Data?
    var sendingRatchetPrivate: Data
    var receivingRatchetPublic: Data?
    var sendCounter: Int = 0
    var receiveCounter: Int = 0
    var previousSendCounter: Int = 0
    var skippedMessageKeys: [String: Data] = [:]
    /// Set on the initiating side from the X3DH ephemeral + bundle ids, so
    /// the responder can rebuild the same agreement from its first message.
    var initiatorEphemeralPublic: Data?
    var usedSignedPrekeyID: Int?
    var usedOneTimePrekeyID: Int?

    static let maxSkippedKeys = 1_000 // section 6.4 bound

    private static func hkdf(ikm: Data, salt: Data, info: String, length: Int = 32) -> Data {
        let key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: ikm),
            salt: salt,
            info: Data(info.utf8),
            outputByteCount: length
        )
        return key.withUnsafeBytes { Data($0) }
    }

    private static func kdfRoot(rootKey: Data, dhOutput: Data) -> (Data, Data) {
        let derived = hkdf(ikm: dhOutput, salt: rootKey, info: "ModulaE2EE-RootKey", length: 64)
        return (Data(derived.prefix(32)), Data(derived.suffix(32)))
    }

    private static func chainStep(_ chainKey: Data) -> (messageKey: Data, nextChainKey: Data) {
        let key = SymmetricKey(data: chainKey)
        let messageKey = HMAC<SHA256>.authenticationCode(for: Data([0x01]), using: key)
        let next = HMAC<SHA256>.authenticationCode(for: Data([0x02]), using: key)
        return (messageKey.withUnsafeBytes { Data($0) }, next.withUnsafeBytes { Data($0) })
    }

    private static func dh(_ privateKey: Data, _ publicKey: Data) throws -> Data {
        let priv = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateKey)
        let pub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey)
        let secret = try priv.sharedSecretFromKeyAgreement(with: pub)
        return secret.withUnsafeBytes { Data($0) }
    }

    /// X3DH, initiating side (section 5.2). The caller must have verified
    /// the bundle's signed prekey first; this function refuses unverified
    /// bundles again so no call site can skip the check.
    static func initiate(myIdentity: E2EEIdentity, bundle: E2EEPrekeyBundle) throws -> (session: E2EESession, ephemeralPublic: Data) {
        guard bundle.verifySignedPrekey() else { throw E2EECryptoError.invalidBundle }
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let ik = try myIdentity.agreementKey()
        func agree(_ priv: Curve25519.KeyAgreement.PrivateKey, _ pub: Data) throws -> Data {
            let publicKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: pub)
            let secret = try priv.sharedSecretFromKeyAgreement(with: publicKey)
            return secret.withUnsafeBytes { Data($0) }
        }
        var ikm = Data(repeating: 0xFF, count: 32)
        ikm.append(try agree(ik, bundle.signedPrekey))          // DH1: IK mine x SPK theirs
        ikm.append(try agree(ephemeral, bundle.identityKey))    // DH2: EK mine x IK theirs
        ikm.append(try agree(ephemeral, bundle.signedPrekey))   // DH3: EK mine x SPK theirs
        if let oneTime = bundle.oneTimePrekey {
            ikm.append(try agree(ephemeral, oneTime))           // DH4: EK mine x OPK theirs
        }
        let shared = hkdf(ikm: ikm, salt: Data(repeating: 0, count: 32), info: "ModulaE2EE-X3DH")
        // The first ratchet key pair turns the X3DH secret into a session.
        let ratchet = Curve25519.KeyAgreement.PrivateKey()
        let (root, sendingChain) = kdfRoot(rootKey: shared, dhOutput: try dh(ratchet.rawRepresentation, bundle.signedPrekey))
        let session = E2EESession(
            rootKey: root,
            sendingChainKey: sendingChain,
            receivingChainKey: nil,
            sendingRatchetPrivate: ratchet.rawRepresentation,
            receivingRatchetPublic: nil,
            initiatorEphemeralPublic: ephemeral.publicKey.rawRepresentation,
            usedSignedPrekeyID: bundle.signedPrekeyID,
            usedOneTimePrekeyID: bundle.oneTimePrekeyID
        )
        return (session, ephemeral.publicKey.rawRepresentation)
    }

    /// X3DH, responding side: rebuilds the agreement from the initiator's
    /// identity + ephemeral keys carried in the first envelope, then deletes
    /// the used one-time prekey (the caller performs the deletion).
    ///
    /// Audit R4: the SPK private key is selected by the handshake's
    /// usedSignedPrekeyID, not assumed to be the current key — after a
    /// rotation, an in-flight first message was encrypted against the
    /// previous SPK, and only that key (retained by E2EEKeyStore)
    /// derives the initiator's secret. A named key this device no
    /// longer holds throws signedPrekeyUnavailable.
    static func respond(myIdentity: E2EEIdentity, remoteIdentityKey: Data, ephemeralPublic: Data, usedOneTimePrekeyID: Int?, usedSignedPrekeyID: Int? = nil) throws -> E2EESession {
        guard let spkPrivate = myIdentity.signedPrekeyPrivateKey(forID: usedSignedPrekeyID) else {
            throw E2EECryptoError.signedPrekeyUnavailable
        }
        let spk = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: spkPrivate)
        let ik = try myIdentity.agreementKey()
        func agree(_ priv: Curve25519.KeyAgreement.PrivateKey, _ pub: Data) throws -> Data {
            let publicKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: pub)
            let secret = try priv.sharedSecretFromKeyAgreement(with: publicKey)
            return secret.withUnsafeBytes { Data($0) }
        }
        var ikm = Data(repeating: 0xFF, count: 32)
        ikm.append(try agree(spk, remoteIdentityKey))   // DH1 mirror
        ikm.append(try agree(ik, ephemeralPublic))      // DH2 mirror
        ikm.append(try agree(spk, ephemeralPublic))     // DH3 mirror
        if let opkID = usedOneTimePrekeyID, let opkData = myIdentity.oneTimePrekeys[opkID],
           let opk = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: opkData) {
            ikm.append(try agree(opk, ephemeralPublic)) // DH4 mirror
        }
        let shared = hkdf(ikm: ikm, salt: Data(repeating: 0, count: 32), info: "ModulaE2EE-X3DH")
        return E2EESession(
            rootKey: shared,
            sendingChainKey: nil,
            receivingChainKey: nil,
            sendingRatchetPrivate: spkPrivate,
            receivingRatchetPublic: nil
        )
    }

    mutating func encrypt(_ plaintext: Data) throws -> E2EESealedMessage {
        guard let chain = sendingChainKey else { throw E2EECryptoError.noSession }
        let (messageKey, nextChain) = Self.chainStep(chain)
        sendingChainKey = nextChain
        let ratchetPublic = (try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: sendingRatchetPrivate)).publicKey.rawRepresentation
        let header = E2EEHeader(ratchetPublic: ratchetPublic, previousCounter: previousSendCounter, counter: sendCounter)
        sendCounter += 1
        let headerData = (try? JSONEncoder().encode(header)) ?? Data()
        let sealed = try AES.GCM.seal(plaintext, using: SymmetricKey(data: messageKey), authenticating: headerData)
        return E2EESealedMessage(header: header, ciphertext: sealed.combined ?? Data())
    }

    mutating func decrypt(_ message: E2EESealedMessage) throws -> Data {
        let header = message.header
        let skippedKey = "\(header.ratchetPublic.base64EncodedString()):\(header.counter)"
        if let messageKey = skippedMessageKeys.removeValue(forKey: skippedKey) {
            return try Self.open(message, messageKey: messageKey)
        }
        if header.ratchetPublic != receivingRatchetPublic {
            try ratchetStep(newRemotePublic: header.ratchetPublic, previousCounter: header.previousCounter)
        }
        guard receivingChainKey != nil else { throw E2EECryptoError.noSession }
        try storeSkippedMessageKeys(chainPublic: header.ratchetPublic, until: header.counter)
        let (messageKey, nextChain) = Self.chainStep(receivingChainKey!)
        receivingChainKey = nextChain
        receiveCounter += 1
        return try Self.open(message, messageKey: messageKey)
    }

    private static func open(_ message: E2EESealedMessage, messageKey: Data) throws -> Data {
        let headerData = (try? JSONEncoder().encode(message.header)) ?? Data()
        do {
            let box = try AES.GCM.SealedBox(combined: message.ciphertext)
            return try AES.GCM.open(box, using: SymmetricKey(data: messageKey), authenticating: headerData)
        } catch {
            throw E2EECryptoError.decryptionFailed
        }
    }

    /// Advance the current receiving chain, retaining the message key of
    /// every message skipped over so a late arrival can still decrypt it.
    private mutating func storeSkippedMessageKeys(chainPublic: Data, until targetCounter: Int) throws {
        while receiveCounter < targetCounter {
            guard skippedMessageKeys.count < Self.maxSkippedKeys else { throw E2EECryptoError.tooManySkippedKeys }
            guard let chain = receivingChainKey else { throw E2EECryptoError.noSession }
            let (messageKey, nextChain) = Self.chainStep(chain)
            receivingChainKey = nextChain
            skippedMessageKeys["\(chainPublic.base64EncodedString()):\(receiveCounter)"] = messageKey
            receiveCounter += 1
        }
    }

    private mutating func ratchetStep(newRemotePublic: Data, previousCounter: Int) throws {
        // Published Double Ratchet step: before the previous receiving
        // chain is replaced, retain its skipped message keys up to the
        // sender's previousCounter (the header value for the chain being
        // replaced), so messages from that chain which arrive out of
        // order after this step can still be decrypted.
        if let oldPublic = receivingRatchetPublic, receivingChainKey != nil {
            try storeSkippedMessageKeys(chainPublic: oldPublic, until: previousCounter)
        }
        previousSendCounter = sendCounter
        sendCounter = 0
        receiveCounter = 0
        receivingRatchetPublic = newRemotePublic
        let receivingDH = try Self.dh(sendingRatchetPrivate, newRemotePublic)
        let (rootAfterReceive, receivingChain) = Self.kdfRoot(rootKey: rootKey, dhOutput: receivingDH)
        rootKey = rootAfterReceive
        receivingChainKey = receivingChain
        let newRatchet = Curve25519.KeyAgreement.PrivateKey()
        sendingRatchetPrivate = newRatchet.rawRepresentation
        let sendingDH = try Self.dh(sendingRatchetPrivate, newRemotePublic)
        let (rootAfterSend, sendingChain) = Self.kdfRoot(rootKey: rootKey, dhOutput: sendingDH)
        rootKey = rootAfterSend
        sendingChainKey = sendingChain
    }
}

/// Keychain-backed session store, one session per (conversation, contact)
/// pair of devices (section 5.6). Purged on account change.
enum E2EESessionStore {
    private static let namespace = "e2ee.sessions.v1"

    static func session(conversationID: String, actorID: String) -> E2EESession? {
        all()["\(conversationID)|\(actorID)"]
    }

    static func save(_ session: E2EESession, conversationID: String, actorID: String) {
        var sessions = all()
        sessions["\(conversationID)|\(actorID)"] = session
        persist(sessions)
    }

    static func remove(conversationID: String, actorID: String) {
        var sessions = all()
        sessions["\(conversationID)|\(actorID)"] = nil
        persist(sessions)
    }

    static func purgeAll() {
        try? KeychainStore(namespace: namespace).clear()
    }

    private static func all() -> [String: E2EESession] {
        guard let data = try? KeychainStore(namespace: namespace).load(),
              let decoded = try? JSONDecoder().decode([String: E2EESession].self, from: data) else { return [:] }
        return decoded
    }

    private static func persist(_ sessions: [String: E2EESession]) {
        guard let data = try? JSONEncoder().encode(sessions) else { return }
        try? KeychainStore(namespace: namespace).save(data)
    }
}

/// Per-file symmetric encryption for attachments (design section 6.5,
/// audit R2): a fresh random AES-256 key encrypts the file blob with
/// AES-256-GCM; the blob is uploaded as an opaque attachment and the
/// key travels inside the ratchet-encrypted message, so the relay
/// stores and serves only ciphertext and can never thumbnail, scan or
/// transcode the plaintext. This is additive to the ratchet layer —
/// it does not touch the X3DH/Double Ratchet construction.
enum E2EEFileCrypto {
    /// Encrypt one blob. Returns the file key (which must only ever
    /// travel inside a ratchet-encrypted message) and the sealed blob
    /// (AES-GCM combined form: nonce, ciphertext, tag).
    static func encrypt(_ plaintext: Data) throws -> (fileKey: Data, sealed: Data) {
        let key = SymmetricKey(size: .bits256)
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else { throw E2EECryptoError.decryptionFailed }
        return (key.withUnsafeBytes { Data($0) }, combined)
    }

    /// Open a blob sealed by encrypt. A wrong key or a tampered blob
    /// fails closed with decryptionFailed.
    static func decrypt(_ sealed: Data, fileKey: Data) throws -> Data {
        do {
            let box = try AES.GCM.SealedBox(combined: sealed)
            return try AES.GCM.open(box, using: SymmetricKey(data: fileKey))
        } catch {
            throw E2EECryptoError.decryptionFailed
        }
    }
}
