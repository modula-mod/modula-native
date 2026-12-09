import CryptoKit
import XCTest
@testable import Modula

/// PQXDH S2 tests (PQXDH-DESIGN.md section 8) — KEM lifecycle, the v2
/// hybrid handshake, golden/ACVP vectors, the crypto-level downgrade
/// suite, and v1/v2 interop at the session-blob level.
///
/// *** UNEXECUTED *** — written on a host with no Xcode. These tests
/// have NOT been run. Their first execution is owed at the Mac
/// session (2026-12-10/11), together with the CryptoKit <-> swift-
/// crypto interop proof on iOS 26 and pre-26 targets. Nothing in
/// this file's presence should be read as a passing result.
///
/// Downgrade items 4, 5 and 7 of design section 8 (pinning, key-id
/// rollback, version floors) are slice S3 and are deliberately NOT
/// here; items 1, 2, 3, 6 and 8 are.
@MainActor
final class P14E2EEV2Tests: XCTestCase {

    override func setUp() {
        super.setUp()
        E2EEKeyStore.purgeAll()
    }

    override func tearDown() {
        E2EEKeyStore.purgeAll()
        super.tearDown()
    }

    // MARK: - Fixtures

    private func fixtureJSON(_ name: String) throws -> [String: Any] {
        let bundle = Bundle(for: type(of: self))
        let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") ?? bundle.url(forResource: name, withExtension: "json"))
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func b64(_ dict: [String: Any], _ key: String) throws -> Data {
        try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(dict[key] as? String)))
    }

    private func hex(_ string: String) -> Data {
        var data = Data()
        var index = string.startIndex
        while index < string.endIndex {
            let next = string.index(index, offsetBy: 2)
            data.append(UInt8(string[index..<next], radix: 16)!)
            index = next
        }
        return data
    }

    // MARK: - Identity helpers

    private func makeIdentity(deviceID: String, kemProvider: E2EEKEMProvider?, kemKeyID: Int = 1) throws -> E2EEIdentity {
        var pool: [Int: Data] = [:]
        for index in 1...5 {
            pool[index] = Curve25519.KeyAgreement.PrivateKey().rawRepresentation
        }
        var identity = E2EEIdentity(
            signingPrivateKey: Curve25519.Signing.PrivateKey().rawRepresentation,
            agreementPrivateKey: Curve25519.KeyAgreement.PrivateKey().rawRepresentation,
            signedPrekeyPrivateKey: Curve25519.KeyAgreement.PrivateKey().rawRepresentation,
            signedPrekeyID: 1,
            oneTimePrekeys: pool,
            deviceID: deviceID,
            createdAt: Date()
        )
        if let kemProvider {
            identity.kemPrivateRepresentation = try kemProvider.generatePrivateRepresentation()
            identity.kemKeyID = kemKeyID
            identity.kemRotatedAt = Date()
        }
        return identity
    }

    private func bundle(for identity: E2EEIdentity, kemProvider: E2EEKEMProvider?) throws -> E2EEPrekeyBundle {
        var bundle = E2EEPrekeyBundle(
            deviceID: identity.deviceID,
            identityKey: identity.agreementPublicKey,
            identitySigningKey: identity.signingPublicKey,
            signedPrekeyID: identity.signedPrekeyID,
            signedPrekey: identity.signedPrekeyPublicKey,
            signedPrekeySignature: try identity.signedPrekeySignature(),
            oneTimePrekeyID: nil,
            oneTimePrekey: nil,
            kemPublicKey: nil
        )
        if let opkID = identity.oneTimePrekeys.keys.sorted().first,
           let opkPrivate = identity.oneTimePrekeys[opkID] {
            bundle.oneTimePrekeyID = opkID
            bundle.oneTimePrekey = try Curve25519KeyAgreementPublic(from: opkPrivate)
        }
        if let kemProvider, identity.kemPrivateRepresentation != nil {
            let publicKey = try identity.kemPublicKey(provider: kemProvider)
            bundle.kemPublicKey = publicKey
            bundle.kemPrekey = E2EEKEMPrekey(keyID: identity.kemKeyID, publicKey: publicKey, signature: try identity.kemSignature(provider: kemProvider))
        }
        return bundle
    }

    private var providers: [E2EEKEMProvider] { E2EEKEM.allProviders }

    // MARK: - ACVP ML-KEM-1024 vectors (design section 8), both paths

    func testACVPKeyGenVectors() throws {
        let fixture = try fixtureJSON("mlkem1024-acvp-vectors")
        let vectors = try XCTUnwrap(fixture["keygen"] as? [[String: Any]])
        XCTAssertFalse(vectors.isEmpty)
        for provider in providers {
            for vector in vectors {
                let seed = try hex(XCTUnwrap(vector["d"] as? String)) + hex(XCTUnwrap(vector["z"] as? String))
                let representation = try provider.privateRepresentation(seed: seed)
                let publicKey = try provider.publicKey(privateRepresentation: representation)
                XCTAssertEqual(publicKey, try hex(XCTUnwrap(vector["ek"] as? String)), "\(provider.providerName) keygen ek mismatch tcId \(vector["tcId"] ?? "?")")
                // The expanded private key form must decode to the same key.
                let expanded = try hex(XCTUnwrap(vector["dk"] as? String))
                XCTAssertEqual(try provider.publicKey(privateRepresentation: expanded), publicKey, "\(provider.providerName) expanded dk mismatch")
            }
        }
    }

    func testACVPDecapsulateVectors() throws {
        let fixture = try fixtureJSON("mlkem1024-acvp-vectors")
        let vectors = try XCTUnwrap(fixture["encapsulate"] as? [[String: Any]])
        XCTAssertFalse(vectors.isEmpty)
        for provider in providers {
            for vector in vectors {
                let secret = try provider.decapsulate(
                    ciphertext: try hex(XCTUnwrap(vector["c"] as? String)),
                    privateRepresentation: try hex(XCTUnwrap(vector["dk"] as? String))
                )
                XCTAssertEqual(secret, try hex(XCTUnwrap(vector["k"] as? String)), "\(provider.providerName) decaps mismatch tcId \(vector["tcId"] ?? "?")")
            }
        }
    }

    /// Cross-path interop at the primitive level: a key generated on
    /// one path is encapsulated to on the other and decapsulated back
    /// on the first (design section 5.1's required proof, in tests).
    func testCrossProviderEncapsDecaps() throws {
        for generator in providers {
            for encapsulator in providers {
                let representation = try generator.generatePrivateRepresentation()
                let publicKey = try generator.publicKey(privateRepresentation: representation)
                let (secret, ciphertext) = try encapsulator.encapsulate(to: publicKey)
                let recovered = try generator.decapsulate(ciphertext: ciphertext, privateRepresentation: representation)
                XCTAssertEqual(recovered, secret, "\(encapsulator.providerName) -> \(generator.providerName)")
            }
        }
    }

    // MARK: - Golden vectors for the combination (design section 8)

    func testGoldenCombinationSK() throws {
        let golden = try fixtureJSON("pqxdh-golden-vectors")
        let dh = try XCTUnwrap(golden["dh"] as? [String: Any])
        let kem = try XCTUnwrap(golden["kem"] as? [String: Any])
        let dhOutputs = try ["dh1", "dh2", "dh3", "dh4"].map { try b64(dh, $0) }
        let sk = E2EESession.pqxdhSharedKey(dhOutputs: dhOutputs, kemSharedSecret: try b64(kem, "sharedSecret"))
        XCTAssertEqual(sk, try b64(golden, "sk"))
    }

    func testGoldenFirstMessage() throws {
        let golden = try fixtureJSON("pqxdh-golden-vectors")
        let alice = try XCTUnwrap(golden["alice"] as? [String: Any])
        let bob = try XCTUnwrap(golden["bob"] as? [String: Any])
        let kem = try XCTUnwrap(golden["kem"] as? [String: Any])
        let first = try XCTUnwrap(golden["firstMessage"] as? [String: Any])
        // Ratchet seeding from SK, exactly as v1 seeds from X3DH.
        let ratchetPrivate = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: b64(alice, "ratchetPrivate"))
        let spkPublic = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: b64(bob, "signedPrekeyPublic"))
        let ratchetDH = try ratchetPrivate.sharedSecretFromKeyAgreement(with: spkPublic).withUnsafeBytes { Data($0) }
        let (root, chain) = E2EESession.kdfRootForTesting(rootKey: try b64(golden, "sk"), dhOutput: ratchetDH)
        XCTAssertEqual(root, try b64(golden, "rootKey"))
        XCTAssertEqual(chain, try b64(golden, "sendingChainKey"))
        let (messageKey, _) = E2EESession.chainStepForTesting(chain)
        XCTAssertEqual(messageKey, try b64(golden, "firstMessageKey"))
        // AD prefix construction (design section 4.3).
        let prefix = E2EESession.v2FirstMessageADPrefix(
            initiatorIdentityKey: try b64(alice, "identityPublic"),
            responderIdentityKey: try b64(bob, "identityPublic"),
            kemKeyID: try XCTUnwrap(golden["kemKeyId"] as? Int),
            kemCiphertext: try b64(kem, "ciphertext")
        )
        XCTAssertEqual(prefix, try b64(first, "adPrefix"))
        // The pinned first-message ciphertext under the fixture nonce.
        let header = E2EEHeader(ratchetPublic: try b64(alice, "ratchetPublic"), previousCounter: 0, counter: 0)
        let headerData = try JSONEncoder().encode(header)
        XCTAssertEqual(String(data: headerData, encoding: .utf8), try XCTUnwrap(first["headerJSON"] as? String))
        let nonce = try AES.GCM.Nonce(data: b64(first, "nonce"))
        let sealed = try AES.GCM.seal(
            try b64(first, "plaintext"),
            using: SymmetricKey(data: messageKey),
            nonce: nonce,
            authenticating: prefix + headerData
        )
        XCTAssertEqual(sealed.combined, try b64(first, "ciphertextCombined"))
    }

    // MARK: - Property: initiate/respond agree, across provider pairs

    func testInitiateRespondAgreeAcrossProviders() throws {
        for initiatorProvider in providers {
            for responderProvider in providers {
                let alice = try makeIdentity(deviceID: "alice", kemProvider: nil)
                let bob = try makeIdentity(deviceID: "bob", kemProvider: responderProvider)
                let bobBundle = try bundle(for: bob, kemProvider: responderProvider)
                var (aliceSession, ephemeral, kemCT) = try E2EESession.initiateV2(myIdentity: alice, bundle: bobBundle, kemProvider: initiatorProvider)
                XCTAssertEqual(aliceSession.establishedVersion, 2)
                var bobSession = try E2EESession.respondV2(
                    myIdentity: bob,
                    remoteIdentityKey: alice.agreementPublicKey,
                    ephemeralPublic: ephemeral,
                    usedOneTimePrekeyID: bobBundle.oneTimePrekeyID,
                    usedSignedPrekeyID: bobBundle.signedPrekeyID,
                    kemKeyID: bob.kemKeyID,
                    kemCiphertext: kemCT,
                    kemProvider: responderProvider
                )
                XCTAssertEqual(bobSession.establishedVersion, 2)
                let first = try aliceSession.encrypt(Data("first v2 message".utf8))
                XCTAssertEqual(try bobSession.decrypt(first), Data("first v2 message".utf8), "\(initiatorProvider.providerName) -> \(responderProvider.providerName)")
                let reply = try bobSession.encrypt(Data("reply".utf8))
                XCTAssertEqual(try aliceSession.decrypt(reply), Data("reply".utf8))
            }
        }
    }

    // MARK: - Downgrade-attack suite, crypto level (items 1, 2, 3, 6, 8)

    /// Item 1: CT stripped from a v2 handshake -> rejected outright.
    func testCTStrippedRejected() throws {
        let provider = try XCTUnwrap(E2EEKEM.activeProvider)
        let bob = try makeIdentity(deviceID: "bob", kemProvider: provider)
        XCTAssertThrowsError(try E2EESession.respondV2(
            myIdentity: bob, remoteIdentityKey: Data(repeating: 1, count: 32),
            ephemeralPublic: Data(repeating: 2, count: 32),
            usedOneTimePrekeyID: nil, kemKeyID: bob.kemKeyID,
            kemCiphertext: Data(), kemProvider: provider
        )) { XCTAssertEqual($0 as? E2EECryptoError, .invalidV2Handshake) }
        // And at the payload layer: a v2 payload without kemCt does not decode.
        let stripped = E2EEHandshakePayload(v: 2, ik: Data(), ek: Data(), spkId: 1, opkId: nil, kemKeyId: 1, kemCt: nil)
        XCTAssertThrowsError(try E2EEHandshakePayload.decodeV2(stripped.encoded()))
    }

    /// Item 2: tampered CT -> wrong SS -> AEAD failure, and (by the
    /// persist-only-after-success rule the service follows) no session.
    func testCTTamperedFailsAEAD() throws {
        let provider = try XCTUnwrap(E2EEKEM.activeProvider)
        let alice = try makeIdentity(deviceID: "alice", kemProvider: nil)
        let bob = try makeIdentity(deviceID: "bob", kemProvider: provider)
        let bobBundle = try bundle(for: bob, kemProvider: provider)
        var (aliceSession, ephemeral, kemCT) = try E2EESession.initiateV2(myIdentity: alice, bundle: bobBundle, kemProvider: provider)
        let first = try aliceSession.encrypt(Data("secret".utf8))
        kemCT[kemCT.startIndex] ^= 0xFF
        var bobSession = try E2EESession.respondV2(
            myIdentity: bob, remoteIdentityKey: alice.agreementPublicKey,
            ephemeralPublic: ephemeral, usedOneTimePrekeyID: bobBundle.oneTimePrekeyID,
            usedSignedPrekeyID: bobBundle.signedPrekeyID, kemKeyID: bob.kemKeyID,
            kemCiphertext: kemCT, kemProvider: provider
        )
        XCTAssertThrowsError(try bobSession.decrypt(first))
    }

    /// Item 3: CT replayed from another conversation -> AD mismatch.
    func testCTReplayedCrossConversationFails() throws {
        let provider = try XCTUnwrap(E2EEKEM.activeProvider)
        let alice = try makeIdentity(deviceID: "alice", kemProvider: nil)
        let bob = try makeIdentity(deviceID: "bob", kemProvider: provider)
        let carol = try makeIdentity(deviceID: "carol", kemProvider: nil)
        let bobBundle = try bundle(for: bob, kemProvider: provider)
        var (aliceSession, _, kemCT) = try E2EESession.initiateV2(myIdentity: alice, bundle: bobBundle, kemProvider: provider)
        let first = try aliceSession.encrypt(Data("for bob only".utf8))
        // Carol's handshake values, Bob's replayed CT: decapsulation
        // succeeds (same key) but the AD binds Carol's identity, so
        // the first message must fail.
        let (_, carolEphemeral, _) = try E2EESession.initiateV2(myIdentity: carol, bundle: bobBundle, kemProvider: provider)
        var bobSession = try E2EESession.respondV2(
            myIdentity: bob, remoteIdentityKey: carol.agreementPublicKey,
            ephemeralPublic: carolEphemeral, usedOneTimePrekeyID: bobBundle.oneTimePrekeyID,
            usedSignedPrekeyID: bobBundle.signedPrekeyID, kemKeyID: bob.kemKeyID,
            kemCiphertext: kemCT, kemProvider: provider
        )
        XCTAssertThrowsError(try bobSession.decrypt(first))
    }

    /// Item 6: invalid KEM signature, or a signature over a different
    /// key id, is rejected before any trust is recorded.
    func testInvalidKEMSignatureRejected() throws {
        let provider = try XCTUnwrap(E2EEKEM.activeProvider)
        let alice = try makeIdentity(deviceID: "alice", kemProvider: nil)
        let bob = try makeIdentity(deviceID: "bob", kemProvider: provider)
        var bobBundle = try bundle(for: bob, kemProvider: provider)
        bobBundle.kemPrekey?.signature = Data(repeating: 0, count: 64)
        XCTAssertFalse(bobBundle.verifyKEMPrekey())
        XCTAssertThrowsError(try E2EESession.initiateV2(myIdentity: alice, bundle: bobBundle, kemProvider: provider)) {
            XCTAssertEqual($0 as? E2EECryptoError, .invalidBundle)
        }
        // Valid signature, but over key id 99 while the bundle says 1.
        var wrongIDBundle = try bundle(for: bob, kemProvider: provider)
        let publicKey = try XCTUnwrap(wrongIDBundle.kemPrekey?.publicKey)
        let signing = try bob.signingKey()
        wrongIDBundle.kemPrekey?.signature = try signing.signature(for: E2EEKEM.signatureInput(kemKeyID: 99, publicKey: publicKey))
        XCTAssertFalse(wrongIDBundle.verifyKEMPrekey())
        XCTAssertThrowsError(try E2EESession.initiateV2(myIdentity: alice, bundle: wrongIDBundle, kemProvider: provider))
    }

    /// Item 8 / D-5 regression: an X25519 key in the kemPrekey field
    /// is rejected by length validation, client-side.
    func testKeyTypeConfusionRejected() throws {
        let provider = try XCTUnwrap(E2EEKEM.activeProvider)
        let alice = try makeIdentity(deviceID: "alice", kemProvider: nil)
        let bob = try makeIdentity(deviceID: "bob", kemProvider: provider)
        var bobBundle = try bundle(for: bob, kemProvider: provider)
        bobBundle.kemPrekey = E2EEKEMPrekey(keyID: 1, publicKey: bob.agreementPublicKey, signature: Data(repeating: 0, count: 64))
        XCTAssertFalse(bobBundle.verifyKEMPrekey())
        XCTAssertThrowsError(try E2EESession.initiateV2(myIdentity: alice, bundle: bobBundle, kemProvider: provider))
        XCTAssertThrowsError(try provider.encapsulate(to: bob.agreementPublicKey)) {
            XCTAssertEqual($0 as? E2EEKEMError, .invalidPublicKeyLength)
        }
    }

    /// A handshake naming a KEM key id this device never published
    /// fails honestly — never decapsulates with the current key.
    func testUnknownKEMKeyIDRejected() throws {
        let provider = try XCTUnwrap(E2EEKEM.activeProvider)
        let bob = try makeIdentity(deviceID: "bob", kemProvider: provider)
        let representation = try provider.generatePrivateRepresentation()
        let publicKey = try provider.publicKey(privateRepresentation: representation)
        let (_, ciphertext) = try provider.encapsulate(to: publicKey)
        XCTAssertThrowsError(try E2EESession.respondV2(
            myIdentity: bob, remoteIdentityKey: Data(repeating: 1, count: 32),
            ephemeralPublic: Data(repeating: 2, count: 32),
            usedOneTimePrekeyID: nil, kemKeyID: 999,
            kemCiphertext: ciphertext, kemProvider: provider
        )) { XCTAssertEqual($0 as? E2EECryptoError, .kemPrekeyUnavailable) }
    }

    // MARK: - KEM lifecycle (design section 3.3 / 5.1)

    func testEnrolmentSelfTestGate() throws {
        XCTAssertTrue(E2EEKEM.selfTest(provider: try XCTUnwrap(E2EEKEM.activeProvider)))
        struct BrokenProvider: E2EEKEMProvider {
            var providerName: String { "broken" }
            func generatePrivateRepresentation() throws -> Data { throw E2EEKEMError.providerUnavailable }
            func privateRepresentation(seed: Data) throws -> Data { throw E2EEKEMError.providerUnavailable }
            func publicKey(privateRepresentation: Data) throws -> Data { throw E2EEKEMError.providerUnavailable }
            func encapsulate(to publicKey: Data) throws -> (sharedSecret: Data, ciphertext: Data) { throw E2EEKEMError.providerUnavailable }
            func decapsulate(ciphertext: Data, privateRepresentation: Data) throws -> Data { throw E2EEKEMError.providerUnavailable }
        }
        XCTAssertFalse(E2EEKEM.selfTest(provider: BrokenProvider()))
        // A broken path enrols nothing: the device stays v1-only.
        _ = E2EEKeyStore.generate()
        XCTAssertFalse(E2EEKeyStore.enrolKEMIfNeeded(provider: BrokenProvider()))
        XCTAssertNil(E2EEKeyStore.load()?.kemPrivateRepresentation)
        XCTAssertTrue(E2EEKeyStore.enrolKEMIfNeeded())
        XCTAssertNotNil(E2EEKeyStore.load()?.kemPrivateRepresentation)
    }

    func testRotationRetentionBoundAndGraceLookup() throws {
        let provider = try XCTUnwrap(E2EEKEM.activeProvider)
        _ = E2EEKeyStore.generate()
        XCTAssertTrue(E2EEKeyStore.enrolKEMIfNeeded(provider: provider))
        let firstID = try XCTUnwrap(E2EEKeyStore.load()?.kemKeyID)
        // Three rotations: at most two retired keys survive, the
        // oldest is deleted early and the deletion is logged.
        for _ in 0..<3 { _ = E2EEKeyStore.rotateBundle(provider: provider) }
        let identity = try XCTUnwrap(E2EEKeyStore.load())
        XCTAssertEqual(identity.kemKeyID, firstID + 3)
        XCTAssertLessThanOrEqual(identity.retiredKEMKeys.count, E2EEKeyStore.maxRetainedKEMKeys)
        XCTAssertNil(identity.kemPrivateRepresentation(forID: firstID))
        XCTAssertFalse(identity.kemRetentionLog.isEmpty)
        // A retained retired key still decapsulates (grace path).
        let retiredID = try XCTUnwrap(identity.retiredKEMKeys.keys.max())
        let retiredRepresentation = try XCTUnwrap(identity.kemPrivateRepresentation(forID: retiredID))
        let publicKey = try provider.publicKey(privateRepresentation: retiredRepresentation)
        let (secret, ciphertext) = try provider.encapsulate(to: publicKey)
        XCTAssertEqual(try provider.decapsulate(ciphertext: ciphertext, privateRepresentation: retiredRepresentation), secret)
        // Grace expiry: a key retired 31 days ago is pruned.
        var stale = identity
        stale.retiredKEMKeys[retiredID] = E2EERetiredKEMKey(privateRepresentation: retiredRepresentation, retiredAt: Date(timeIntervalSinceNow: -31 * 24 * 60 * 60))
        E2EEKeyStore.pruneRetiredKEMKeys(in: &stale)
        XCTAssertNil(stale.retiredKEMKeys[retiredID])
    }

    // MARK: - Ratchet regression on v2 (design section 8)

    /// Skipped-key carry-over across the first ratchet step of a v2
    /// session (the #517 fix class, re-pinned for the new path).
    func testV2SkippedKeyCarryOverAcrossFirstRatchetStep() throws {
        let provider = try XCTUnwrap(E2EEKEM.activeProvider)
        let alice = try makeIdentity(deviceID: "alice", kemProvider: nil)
        let bob = try makeIdentity(deviceID: "bob", kemProvider: provider)
        let bobBundle = try bundle(for: bob, kemProvider: provider)
        var (aliceSession, ephemeral, kemCT) = try E2EESession.initiateV2(myIdentity: alice, bundle: bobBundle, kemProvider: provider)
        var bobSession = try E2EESession.respondV2(
            myIdentity: bob, remoteIdentityKey: alice.agreementPublicKey,
            ephemeralPublic: ephemeral, usedOneTimePrekeyID: bobBundle.oneTimePrekeyID,
            usedSignedPrekeyID: bobBundle.signedPrekeyID, kemKeyID: bob.kemKeyID,
            kemCiphertext: kemCT, kemProvider: provider
        )
        let m0 = try aliceSession.encrypt(Data("m0".utf8))
        let m1 = try aliceSession.encrypt(Data("m1".utf8))
        XCTAssertEqual(try bobSession.decrypt(m0), Data("m0".utf8))
        XCTAssertEqual(try bobSession.decrypt(m1), Data("m1".utf8))
        let reply = try bobSession.encrypt(Data("reply".utf8))
        XCTAssertEqual(try aliceSession.decrypt(reply), Data("reply".utf8))
        // Alice's new chain: m2 and m3 arrive out of order at Bob.
        let m2 = try aliceSession.encrypt(Data("m2".utf8))
        let m3 = try aliceSession.encrypt(Data("m3".utf8))
        XCTAssertEqual(try bobSession.decrypt(m3), Data("m3".utf8))
        XCTAssertEqual(try bobSession.decrypt(m2), Data("m2".utf8))
    }

    // MARK: - Interop at the core (design section 8)

    func testV1BlobDecodesAsVersion1() throws {
        let alice = try makeIdentity(deviceID: "alice", kemProvider: nil)
        let bob = try makeIdentity(deviceID: "bob", kemProvider: nil)
        let bobBundle = try bundle(for: bob, kemProvider: nil)
        let (session, _) = try E2EESession.initiate(myIdentity: alice, bundle: bobBundle)
        let data = try JSONEncoder().encode(session)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "protocolVersion")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(E2EESession.self, from: legacyData)
        XCTAssertEqual(decoded.establishedVersion, 1)
    }

    func testV2SessionBlobRoundtripKeepsVersion() throws {
        let provider = try XCTUnwrap(E2EEKEM.activeProvider)
        let alice = try makeIdentity(deviceID: "alice", kemProvider: nil)
        let bob = try makeIdentity(deviceID: "bob", kemProvider: provider)
        let bobBundle = try bundle(for: bob, kemProvider: provider)
        let (session, _, _) = try E2EESession.initiateV2(myIdentity: alice, bundle: bobBundle, kemProvider: provider)
        let decoded = try JSONDecoder().decode(E2EESession.self, from: JSONEncoder().encode(session))
        XCTAssertEqual(decoded.establishedVersion, 2)
        XCTAssertEqual(decoded.usedKEMKeyID, bob.kemKeyID)
    }

    /// The v2 handshake payload round-trips in the section 4.2 shape.
    func testV2HandshakePayloadShape() throws {
        let payload = E2EEHandshakePayload.v2(
            identityKey: Data(repeating: 1, count: 32),
            ephemeralPublic: Data(repeating: 2, count: 32),
            signedPrekeyID: 3, oneTimePrekeyID: 5,
            kemKeyID: 7, kemCiphertext: Data(repeating: 9, count: E2EEKEMParameters.ciphertextLength)
        )
        let decoded = try E2EEHandshakePayload.decodeV2(payload.encoded())
        XCTAssertEqual(decoded.v, 2)
        XCTAssertEqual(decoded.kemKeyId, 7)
        XCTAssertEqual(decoded.kemCt?.count, E2EEKEMParameters.ciphertextLength)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(base64Encoded: payload.encoded())!) as? [String: Any])
        XCTAssertEqual(Set(json.keys), Set(["v", "ik", "ek", "spkId", "opkId", "kemKeyId", "kemCt"]))
    }
}
