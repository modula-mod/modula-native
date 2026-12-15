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
    /// PQXDH v2: the structured signed KEM prekey (design section 3.2).
    /// Nil = a v1-only device.
    var kemPrekey: E2EEKEMPrekey? = nil

    /// Design section 3.4 fetch-side verification of the KEM prekey:
    /// exact ML-KEM-1024 length, 64-byte signature, and the Ed25519
    /// signature over "ModulaE2EE-KEM-v1" || keyId || publicKey(base64)
    /// against the bundle's identity signing key. A KEM signature
    /// failure is a bundle failure (section 1.1 step 1): no trust is
    /// recorded and there is no classical fallback.
    func verifyKEMPrekey() -> Bool {
        guard let kem = kemPrekey else { return false }
        guard kem.publicKey.count == E2EEKEMParameters.publicKeyLength, kem.signature.count == 64 else { return false }
        guard let signing = try? Curve25519.Signing.PublicKey(rawRepresentation: identitySigningKey) else { return false }
        return signing.isValidSignature(kem.signature, for: E2EEKEM.signatureInput(kemKeyID: kem.keyID, publicKey: kem.publicKey))
    }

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

    /// The header term of the AES-256-GCM associated data, as one
    /// explicitly canonical byte string:
    /// `{"ratchetPublic":"<base64>","previousCounter":<n>,"counter":<n>}`
    ///
    /// This must NEVER go through JSONEncoder. Unsorted JSONEncoder
    /// does not promise an object key order, and in execution it
    /// really does vary: encoding one header repeatedly in one
    /// process produced 3-5 distinct byte strings (key orders), so
    /// the AD sealed by encrypt and the AD rebuilt by open differed
    /// intermittently and GCM authentication failed on the very
    /// first message of some sessions — the E2EE decryptionFailed
    /// P0 (XCTEST-TRIAGE-1211, proven 2026-12-12 by looping the
    /// exact session code with the AD bytes captured on both sides:
    /// on every failure the sealed and opened AD were the same
    /// header in different key orders). JSONEncoder also escapes
    /// "/" in base64 by default, which no other implementation of
    /// the design's header JSON does.
    ///
    /// The layout above is the design's header JSON pinned byte for
    /// byte — the same bytes the independent Node reference in
    /// Tools/pqxdh/generate_vectors.mjs produces, so the golden
    /// first-message vector is unchanged. Base64 contains no quote
    /// or backslash and the counters are decimal integers, so the
    /// construction is unambiguous with no escaping rules at all.
    /// One function, used by both encrypt and open; there is no
    /// encoding-failure path and therefore no empty-AD fallback.
    var canonicalAssociatedData: Data {
        Data("{\"ratchetPublic\":\"\(ratchetPublic.base64EncodedString())\",\"previousCounter\":\(previousCounter),\"counter\":\(counter)}".utf8)
    }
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
    /// A conversation treated as encrypted has no single remote to
    /// encrypt to (no participant loaded, a group, a conversation this
    /// device cannot resolve). The send is refused outright: the one
    /// outcome that must never happen is the words leaving plain.
    case encryptedRouteUnavailable
    /// The recipient actor has no enrolled device keys on the server
    /// (an envelope 404 from the key read, or an empty devices list).
    /// This is a waiting state, not a generic send failure: the other
    /// person only has to open modula once for automatic enrolment to
    /// publish their keys, and the queued text must never go plain
    /// while waiting.
    case recipientNotEnrolled
    /// A direct encrypted chat did not resolve to exactly one
    /// non-self actor. Guessing with participants.first could encrypt
    /// to yourself or to the wrong person, so the send stops here.
    case invalidParticipantSet
    /// The server enrols and relays E2EE under the account's primary
    /// actor and ignores X-Acting-Actor. While acting as another
    /// identity, encrypted messaging is refused visibly rather than
    /// silently sending as the primary.
    case actingIdentityUnsupported
    /// Key material on this iPhone is bound to a different account.
    /// It is never uploaded under the current account.
    case enrolmentAccountMismatch
    /// The handshake names a signed prekey this device no longer holds
    /// (audit R4): it was rotated away and its retention bound passed.
    /// Failing honestly here is the only correct outcome — substituting
    /// the current SPK would derive a different secret and fail later,
    /// less diagnosably.
    case signedPrekeyUnavailable
    /// The handshake names a KEM key id this device never published or
    /// no longer retains (PQXDH design section 3.3): decapsulation is
    /// impossible and substituting the current key is forbidden.
    case kemPrekeyUnavailable
    /// A v2 handshake payload is malformed: missing or wrong-length
    /// KEM ciphertext, or a version this build does not speak. The
    /// responder rejects outright — no session, no classical
    /// derivation (design section 1.2).
    case invalidV2Handshake
    /// The chat is not in the mode this message was written for, or
    /// its mode is being switched right now. A message written
    /// encrypted is never sent as standard on a retry's word, and a
    /// standard send never races a flip to encrypted.
    case chatModeChanged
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
    /// PQXDH session versioning (design section 4.1): absent = 1
    /// (every pre-S2 session blob), 2 = hybrid PQXDH. Fixed at
    /// establishment and never changed in place.
    var protocolVersion: Int? = nil
    /// The KEM key id this v2 session was established against.
    var usedKEMKeyID: Int? = nil
    /// v2 first-message AD prefixes (design section 4.3): the bytes
    /// IK_A || IK_B || kemKeyId || SHA-256(CT) that precede the
    /// ratchet header term in the first message's associated data.
    /// Each is consumed by exactly one message — the initiator's
    /// first send, the responder's first receive — then cleared, so
    /// subsequent messages use the v1 AD convention (header only).
    var pendingFirstSendADPrefix: Data? = nil
    var pendingFirstReceiveADPrefix: Data? = nil
    /// Blocker-5 fix (review 6265311911): when the v2 counter-0
    /// message key goes into the skipped-key store (a later counter
    /// arrived first), its first-message AD prefix travels with the
    /// stored key under the same dictionary key, so the skipped path
    /// opens counter 0 with the prefix it was sealed with while
    /// every other skipped counter opens without one. Optional so
    /// session blobs written before this field still decode.
    var skippedMessageKeyADPrefixes: [String: Data]? = nil

    var establishedVersion: Int { protocolVersion ?? 1 }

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

    /// Test-visible wrappers (blocker-4 fix, review 6265311911): the
    /// golden-vector suite pins kdfRoot and chainStep exactly; the
    /// helpers themselves stay private and these wrappers add no
    /// behaviour, only visibility for the test target.
    static func kdfRootForTesting(rootKey: Data, dhOutput: Data) -> (Data, Data) {
        kdfRoot(rootKey: rootKey, dhOutput: dhOutput)
    }

    static func chainStepForTesting(_ chainKey: Data) -> (messageKey: Data, nextChainKey: Data) {
        chainStep(chainKey)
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

    // MARK: PQXDH v2 handshake (design sections 1.1, 4.2, 4.3)

    /// The pooled-input SK derivation, factored out so the golden
    /// vectors pin exactly the code the handshake runs: one HKDF
    /// call, IKM = 0xFF x 32 || DH1 || DH2 || DH3 || [DH4] || SS.
    static func pqxdhSharedKey(dhOutputs: [Data], kemSharedSecret: Data) -> Data {
        var ikm = Data(repeating: 0xFF, count: 32)
        for output in dhOutputs { ikm.append(output) }
        ikm.append(kemSharedSecret)
        return hkdf(ikm: ikm, salt: Data(repeating: 0, count: 32), info: "ModulaE2EE-PQXDH_CURVE25519_SHA-256_ML-KEM-1024")
    }

    /// The design section 4.3 AD prefix: canonical base64 identity
    /// agreement keys (initiator, then responder) || kemKeyId
    /// (decimal) || SHA-256(CT). The ratchet header term is appended
    /// by encrypt/decrypt, preserving the v1 per-message convention.
    static func v2FirstMessageADPrefix(initiatorIdentityKey: Data, responderIdentityKey: Data, kemKeyID: Int, kemCiphertext: Data) -> Data {
        var prefix = Data()
        prefix.append(Data(initiatorIdentityKey.base64EncodedString().utf8))
        prefix.append(Data(responderIdentityKey.base64EncodedString().utf8))
        prefix.append(Data(String(kemKeyID).utf8))
        prefix.append(SHA256.hash(data: kemCiphertext).withUnsafeBytes { Data($0) })
        return prefix
    }

    /// PQXDH, initiating side. Verification order is the design's
    /// (section 1.1 step 1): SPK signature, then KEM prekey signature,
    /// both BEFORE any trust is recorded by the caller; a KEM
    /// signature failure throws invalidBundle exactly like an SPK
    /// failure — there is no ignore-the-KEM-key classical path.
    static func initiateV2(myIdentity: E2EEIdentity, bundle: E2EEPrekeyBundle, kemProvider: E2EEKEMProvider) throws -> (session: E2EESession, ephemeralPublic: Data, kemCiphertext: Data) {
        guard bundle.verifySignedPrekey() else { throw E2EECryptoError.invalidBundle }
        guard let kem = bundle.kemPrekey, bundle.verifyKEMPrekey() else { throw E2EECryptoError.invalidBundle }
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let ik = try myIdentity.agreementKey()
        func agree(_ priv: Curve25519.KeyAgreement.PrivateKey, _ pub: Data) throws -> Data {
            let publicKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: pub)
            let secret = try priv.sharedSecretFromKeyAgreement(with: publicKey)
            return secret.withUnsafeBytes { Data($0) }
        }
        var dhOutputs: [Data] = []
        dhOutputs.append(try agree(ik, bundle.signedPrekey))          // DH1
        dhOutputs.append(try agree(ephemeral, bundle.identityKey))    // DH2
        dhOutputs.append(try agree(ephemeral, bundle.signedPrekey))   // DH3
        if let oneTime = bundle.oneTimePrekey {
            dhOutputs.append(try agree(ephemeral, oneTime))           // DH4
        }
        let (kemSecret, kemCiphertext) = try kemProvider.encapsulate(to: kem.publicKey)
        let shared = pqxdhSharedKey(dhOutputs: dhOutputs, kemSharedSecret: kemSecret)
        let ratchet = Curve25519.KeyAgreement.PrivateKey()
        let (root, sendingChain) = kdfRoot(rootKey: shared, dhOutput: try dh(ratchet.rawRepresentation, bundle.signedPrekey))
        var session = E2EESession(
            rootKey: root,
            sendingChainKey: sendingChain,
            receivingChainKey: nil,
            sendingRatchetPrivate: ratchet.rawRepresentation,
            receivingRatchetPublic: nil,
            initiatorEphemeralPublic: ephemeral.publicKey.rawRepresentation,
            usedSignedPrekeyID: bundle.signedPrekeyID,
            usedOneTimePrekeyID: bundle.oneTimePrekeyID
        )
        session.protocolVersion = 2
        session.usedKEMKeyID = kem.keyID
        session.pendingFirstSendADPrefix = v2FirstMessageADPrefix(
            initiatorIdentityKey: myIdentity.agreementPublicKey,
            responderIdentityKey: bundle.identityKey,
            kemKeyID: kem.keyID,
            kemCiphertext: kemCiphertext
        )
        return (session, ephemeral.publicKey.rawRepresentation, kemCiphertext)
    }

    /// PQXDH, responding side. The KEM private key is selected by the
    /// handshake's kemKeyId across {active} + {retained retired} —
    /// never "the current key" (design section 3.3). A payload lacking
    /// CT, with a wrong-length CT, or naming a never-published/gone
    /// key id is rejected outright: no session, no classical
    /// derivation (design section 1.2).
    static func respondV2(myIdentity: E2EEIdentity, remoteIdentityKey: Data, ephemeralPublic: Data, usedOneTimePrekeyID: Int?, usedSignedPrekeyID: Int? = nil, kemKeyID: Int, kemCiphertext: Data, kemProvider: E2EEKEMProvider) throws -> E2EESession {
        guard kemCiphertext.count == E2EEKEMParameters.ciphertextLength else { throw E2EECryptoError.invalidV2Handshake }
        guard let kemPrivate = myIdentity.kemPrivateRepresentation(forID: kemKeyID) else { throw E2EECryptoError.kemPrekeyUnavailable }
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
        var dhOutputs: [Data] = []
        dhOutputs.append(try agree(spk, remoteIdentityKey))   // DH1 mirror
        dhOutputs.append(try agree(ik, ephemeralPublic))      // DH2 mirror
        dhOutputs.append(try agree(spk, ephemeralPublic))     // DH3 mirror
        if let opkID = usedOneTimePrekeyID, let opkData = myIdentity.oneTimePrekeys[opkID],
           let opk = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: opkData) {
            dhOutputs.append(try agree(opk, ephemeralPublic)) // DH4 mirror
        }
        let kemSecret = try kemProvider.decapsulate(ciphertext: kemCiphertext, privateRepresentation: kemPrivate)
        let shared = pqxdhSharedKey(dhOutputs: dhOutputs, kemSharedSecret: kemSecret)
        var session = E2EESession(
            rootKey: shared,
            sendingChainKey: nil,
            receivingChainKey: nil,
            sendingRatchetPrivate: spkPrivate,
            receivingRatchetPublic: nil
        )
        session.protocolVersion = 2
        session.usedKEMKeyID = kemKeyID
        session.usedSignedPrekeyID = usedSignedPrekeyID
        session.pendingFirstReceiveADPrefix = v2FirstMessageADPrefix(
            initiatorIdentityKey: remoteIdentityKey,
            responderIdentityKey: myIdentity.agreementPublicKey,
            kemKeyID: kemKeyID,
            kemCiphertext: kemCiphertext
        )
        return session
    }

    mutating func encrypt(_ plaintext: Data) throws -> E2EESealedMessage {
        guard let chain = sendingChainKey else { throw E2EECryptoError.noSession }
        let (messageKey, nextChain) = Self.chainStep(chain)
        sendingChainKey = nextChain
        let ratchetPublic = (try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: sendingRatchetPrivate)).publicKey.rawRepresentation
        let header = E2EEHeader(ratchetPublic: ratchetPublic, previousCounter: previousSendCounter, counter: sendCounter)
        sendCounter += 1
        let headerData = header.canonicalAssociatedData
        var authenticating = headerData
        if establishedVersion == 2, let prefix = pendingFirstSendADPrefix {
            // Design section 4.3: the first v2 message binds both
            // identity keys, the KEM key id and a hash of CT into AD.
            authenticating = prefix + headerData
            pendingFirstSendADPrefix = nil
        }
        let sealed = try AES.GCM.seal(plaintext, using: SymmetricKey(data: messageKey), authenticating: authenticating)
        return E2EESealedMessage(header: header, ciphertext: sealed.combined ?? Data())
    }

    mutating func decrypt(_ message: E2EESealedMessage) throws -> Data {
        let header = message.header
        let skippedKey = "\(header.ratchetPublic.base64EncodedString()):\(header.counter)"
        if let messageKey = skippedMessageKeys.removeValue(forKey: skippedKey) {
            // The v2 AD prefix binds to counter 0 only; a skipped
            // counter-0 key carries its prefix in the side store
            // (see storeSkippedMessageKeys), all other skipped
            // counters open with no prefix, exactly as sealed.
            let skippedPrefix = skippedMessageKeyADPrefixes?.removeValue(forKey: skippedKey)
            return try Self.open(message, messageKey: messageKey, adPrefix: skippedPrefix)
        }
        if header.ratchetPublic != receivingRatchetPublic {
            try ratchetStep(newRemotePublic: header.ratchetPublic, previousCounter: header.previousCounter)
        }
        guard receivingChainKey != nil else { throw E2EECryptoError.noSession }
        try storeSkippedMessageKeys(chainPublic: header.ratchetPublic, until: header.counter)
        let (messageKey, nextChain) = Self.chainStep(receivingChainKey!)
        receivingChainKey = nextChain
        receiveCounter += 1
        let adPrefix = (establishedVersion == 2 && header.counter == 0) ? pendingFirstReceiveADPrefix : nil
        let plaintext = try Self.open(message, messageKey: messageKey, adPrefix: adPrefix)
        // The prefix binds exactly one message; it is cleared only on
        // success, and callers persist the session only after a
        // successful decrypt, so a failed first message leaves no
        // half-established v2 session behind.
        if adPrefix != nil { pendingFirstReceiveADPrefix = nil }
        return plaintext
    }

    private static func open(_ message: E2EESealedMessage, messageKey: Data, adPrefix: Data?) throws -> Data {
        let headerData = message.header.canonicalAssociatedData
        let authenticating = adPrefix.map { $0 + headerData } ?? headerData
        do {
            let box = try AES.GCM.SealedBox(combined: message.ciphertext)
            return try AES.GCM.open(box, using: SymmetricKey(data: messageKey), authenticating: authenticating)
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
            let storedKey = "\(chainPublic.base64EncodedString()):\(receiveCounter)"
            skippedMessageKeys[storedKey] = messageKey
            if receiveCounter == 0, establishedVersion == 2, let prefix = pendingFirstReceiveADPrefix {
                // Counter 0 is being skipped over: its AD prefix
                // moves with its stored key (the prefix binds to
                // counter 0 only, never to the message that caused
                // the skip), and the pending slot is cleared so no
                // other counter can consume it.
                if skippedMessageKeyADPrefixes == nil { skippedMessageKeyADPrefixes = [:] }
                skippedMessageKeyADPrefixes?[storedKey] = prefix
                pendingFirstReceiveADPrefix = nil
            }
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

/// The versioned handshake payload carried in the envelope's
/// ephemeral_public field (design section 4.2). v1 keeps its shipped
/// shape (the service's compact e/ik/opk/spk JSON); v2 is this
/// structure: { v: 2, ik, ek, spkId, opkId?, kemKeyId, kemCt } with
/// base64 field values. Nothing in S2 routes a real conversation
/// through v2 — the payload is exercised by tests and fixtures only,
/// selected by session protocolVersion; S3 wires the service paths.
struct E2EEHandshakePayload: Codable, Sendable {
    var v: Int
    var ik: Data
    var ek: Data
    var spkId: Int
    var opkId: Int?
    var kemKeyId: Int?
    var kemCt: Data?

    enum CodingKeys: String, CodingKey {
        case v, ik, ek, spkId, opkId, kemKeyId, kemCt
    }

    /// Build the v2 payload for a session established by initiateV2.
    static func v2(identityKey: Data, ephemeralPublic: Data, signedPrekeyID: Int, oneTimePrekeyID: Int?, kemKeyID: Int, kemCiphertext: Data) -> E2EEHandshakePayload {
        E2EEHandshakePayload(v: 2, ik: identityKey, ek: ephemeralPublic, spkId: signedPrekeyID, opkId: oneTimePrekeyID, kemKeyId: kemKeyID, kemCt: kemCiphertext)
    }

    func encoded() throws -> String {
        try JSONEncoder().encode(self).base64EncodedString()
    }

    /// Parse a v2 payload. Rejects (design section 1.2): any version
    /// other than 2 in this shape, a missing KEM key id, a missing
    /// ciphertext, or a ciphertext that is not exactly 1,568 bytes.
    static func decodeV2(_ base64: String) throws -> E2EEHandshakePayload {
        guard let data = Data(base64Encoded: base64),
              let payload = try? JSONDecoder().decode(E2EEHandshakePayload.self, from: data),
              payload.v == 2,
              let kemCt = payload.kemCt, kemCt.count == E2EEKEMParameters.ciphertextLength,
              payload.kemKeyId != nil else {
            throw E2EECryptoError.invalidV2Handshake
        }
        return payload
    }
}
