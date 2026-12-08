import CryptoKit
import XCTest
@testable import Modula

/// P14 E2E DMs (design P14-E2E-DESIGN.md sections 5 and 6, test list in
/// section 13): round-trip, tampered-ciphertext rejection, invalid-bundle
/// refusal, trust recorded only after signed-prekey verification,
/// key-change blocking on send and receive until explicit acceptance,
/// and skipped message keys retained across a ratchet step so
/// out-of-order messages from the previous chain still decrypt.
///
/// These are pure protocol and trust-store tests: they run wherever the
/// unit-test target runs (the deferred Mac check) and need no server.
@MainActor
final class P14E2EETests: XCTestCase {

    override func setUp() {
        super.setUp()
        E2EETrustStore.purgeAll()
    }

    override func tearDown() {
        E2EETrustStore.purgeAll()
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeIdentity(deviceID: String) -> E2EEIdentity {
        var pool: [Int: Data] = [:]
        for index in 1...5 {
            pool[index] = Curve25519.KeyAgreement.PrivateKey().rawRepresentation
        }
        return E2EEIdentity(
            signingPrivateKey: Curve25519.Signing.PrivateKey().rawRepresentation,
            agreementPrivateKey: Curve25519.KeyAgreement.PrivateKey().rawRepresentation,
            signedPrekeyPrivateKey: Curve25519.KeyAgreement.PrivateKey().rawRepresentation,
            signedPrekeyID: 1,
            oneTimePrekeys: pool,
            deviceID: deviceID,
            createdAt: Date()
        )
    }

    private func bundle(for identity: E2EEIdentity, includeOneTimePrekey: Bool = true) throws -> E2EEPrekeyBundle {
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
        if includeOneTimePrekey, let opkID = identity.oneTimePrekeys.keys.sorted().first,
           let opkPrivate = identity.oneTimePrekeys[opkID] {
            bundle.oneTimePrekeyID = opkID
            bundle.oneTimePrekey = try Curve25519KeyAgreementPublic(from: opkPrivate)
        }
        return bundle
    }

    /// Alice initiates to Bob and Bob responds; returns both sessions.
    private func establishedSessions() throws -> (alice: E2EESession, bob: E2EESession) {
        let aliceIdentity = makeIdentity(deviceID: "alice-device")
        let bobIdentity = makeIdentity(deviceID: "bob-device")
        let bobBundle = try bundle(for: bobIdentity)
        let (aliceSession, ephemeral) = try E2EESession.initiate(myIdentity: aliceIdentity, bundle: bobBundle)
        let bobSession = try E2EESession.respond(
            myIdentity: bobIdentity,
            remoteIdentityKey: aliceIdentity.agreementPublicKey,
            ephemeralPublic: ephemeral,
            usedOneTimePrekeyID: bobBundle.oneTimePrekeyID
        )
        return (aliceSession, bobSession)
    }

    // MARK: - Round trip (section 13)

    func testRoundTripBothDirections() throws {
        var (alice, bob) = try establishedSessions()
        let first = try alice.encrypt(Data("Hello, Bob.".utf8))
        XCTAssertEqual(try bob.decrypt(first), Data("Hello, Bob.".utf8))
        let reply = try bob.encrypt(Data("Hello, Alice.".utf8))
        XCTAssertEqual(try alice.decrypt(reply), Data("Hello, Alice.".utf8))
        let second = try alice.encrypt(Data("Second message.".utf8))
        XCTAssertEqual(try bob.decrypt(second), Data("Second message.".utf8))
    }

    func testTamperedCiphertextIsRejected() throws {
        var (alice, bob) = try establishedSessions()
        var sealed = try alice.encrypt(Data("Secret.".utf8))
        // Flip a byte in the AEAD ciphertext: decryption must fail closed.
        var bytes = [UInt8](sealed.ciphertext)
        bytes[bytes.count - 1] ^= 0xFF
        sealed.ciphertext = Data(bytes)
        XCTAssertThrowsError(try bob.decrypt(sealed)) { error in
            XCTAssertEqual(error as? E2EECryptoError, .decryptionFailed)
        }
    }

    // MARK: - Bundle verification (section 5.2)

    func testInvalidBundleIsRefusedByInitiate() throws {
        let aliceIdentity = makeIdentity(deviceID: "alice-device")
        let bobIdentity = makeIdentity(deviceID: "bob-device")
        var badBundle = try bundle(for: bobIdentity)
        badBundle.signedPrekeySignature = Data(repeating: 0, count: 64)
        XCTAssertFalse(badBundle.verifySignedPrekey())
        XCTAssertThrowsError(try E2EESession.initiate(myIdentity: aliceIdentity, bundle: badBundle)) { error in
            XCTAssertEqual(error as? E2EECryptoError, .invalidBundle)
        }
    }

    // MARK: - Blocker 1: trust is recorded only after SPK verification

    func testTrustIsNotRecordedForAnUnverifiedBundle() throws {
        let bobIdentity = makeIdentity(deviceID: "bob-device")
        var badBundle = try bundle(for: bobIdentity)
        badBundle.signedPrekeySignature = Data(repeating: 0, count: 64)
        XCTAssertThrowsError(try E2EEService.verifyThenObserve(bundle: badBundle, actorID: "bob")) { error in
            XCTAssertEqual(error as? E2EECryptoError, .invalidBundle)
        }
        // The failed verification must leave no trust record behind:
        // observe runs strictly after verification has passed.
        XCTAssertNil(E2EETrustStore.record(for: "bob"))
    }

    func testTrustIsRecordedAfterVerificationPasses() throws {
        let bobIdentity = makeIdentity(deviceID: "bob-device")
        let goodBundle = try bundle(for: bobIdentity)
        let state = try E2EEService.verifyThenObserve(bundle: goodBundle, actorID: "bob")
        XCTAssertEqual(state, .unverified)
        XCTAssertEqual(E2EETrustStore.record(for: "bob")?.identityKey, bobIdentity.agreementPublicKey)
    }

    func testUnverifiedBundleDoesNotFlipAKnownContactToChanged() throws {
        let bobIdentity = makeIdentity(deviceID: "bob-device")
        let otherIdentity = makeIdentity(deviceID: "mallory-device")
        _ = try E2EEService.verifyThenObserve(bundle: try bundle(for: bobIdentity), actorID: "bob")
        // A bundle carrying a different identity key but a signature that
        // does not verify against its own signing key must be refused
        // before observe can flip the record to .changed.
        var forged = try bundle(for: otherIdentity)
        forged.signedPrekeySignature = Data(repeating: 0, count: 64)
        XCTAssertThrowsError(try E2EEService.verifyThenObserve(bundle: forged, actorID: "bob"))
        XCTAssertEqual(E2EETrustStore.record(for: "bob")?.state, .unverified)
        XCTAssertEqual(E2EETrustStore.record(for: "bob")?.identityKey, bobIdentity.agreementPublicKey)
    }

    // MARK: - Blockers 2 and 3: a key change blocks until explicit acceptance

    func testKeyChangeBlocksUntilExplicitlyAccepted() throws {
        let bobIdentity = makeIdentity(deviceID: "bob-device")
        let bobNewIdentity = makeIdentity(deviceID: "bob-new-device")

        let first = try E2EEService.verifyThenObserve(bundle: try bundle(for: bobIdentity), actorID: "bob")
        XCTAssertEqual(first, .unverified)
        XCTAssertFalse(E2EEKeyChangeGate.isBlocked(trustState: first))

        // The same contact presents a new, validly signed identity key:
        // the state flips to .changed and the gate blocks send/receive.
        let changed = try E2EEService.verifyThenObserve(bundle: try bundle(for: bobNewIdentity), actorID: "bob")
        XCTAssertEqual(changed, .changed)
        XCTAssertTrue(E2EEKeyChangeGate.isBlocked(trustState: changed))
        XCTAssertTrue(E2EETrustStore.keyChangeAwaitingAcceptance(actorID: "bob"))

        // Re-observing the same new key does not clear the block: there
        // is no silent re-trust on either the send or the receive path.
        let observedAgain = E2EETrustStore.observe(actorID: "bob", identityKey: bobNewIdentity.agreementPublicKey)
        XCTAssertEqual(observedAgain, .changed)

        // A changed key cannot be marked verified from the changed state.
        E2EETrustStore.markVerified(actorID: "bob")
        XCTAssertEqual(E2EETrustStore.record(for: "bob")?.state, .changed)

        // Only explicit acceptance clears the block, and acceptance is
        // not verification: the record returns to .unverified.
        let accepted = E2EETrustStore.acceptChangedIdentity(actorID: "bob")
        XCTAssertEqual(accepted, .unverified)
        XCTAssertFalse(E2EETrustStore.keyChangeAwaitingAcceptance(actorID: "bob"))
        XCTAssertEqual(E2EETrustStore.record(for: "bob")?.identityKey, bobNewIdentity.agreementPublicKey)

        // After acceptance, verification is a separate step that works.
        E2EETrustStore.markVerified(actorID: "bob")
        XCTAssertEqual(E2EETrustStore.record(for: "bob")?.state, .verified)
        // And the verified state survives re-observation of the same key.
        XCTAssertEqual(E2EETrustStore.observe(actorID: "bob", identityKey: bobNewIdentity.agreementPublicKey), .verified)
    }

    func testKeyChangeGateBlocksOnlyTheChangedState() {
        XCTAssertTrue(E2EEKeyChangeGate.isBlocked(trustState: .changed))
        XCTAssertFalse(E2EEKeyChangeGate.isBlocked(trustState: .unverified))
        XCTAssertFalse(E2EEKeyChangeGate.isBlocked(trustState: .verified))
    }

    // MARK: - Blocker 4: skipped keys survive a ratchet step

    func testOutOfOrderWithinOneChainDecrypts() throws {
        var (alice, bob) = try establishedSessions()
        let one = try alice.encrypt(Data("one".utf8))
        let two = try alice.encrypt(Data("two".utf8))
        let three = try alice.encrypt(Data("three".utf8))
        XCTAssertEqual(try bob.decrypt(two), Data("two".utf8))
        XCTAssertEqual(try bob.decrypt(one), Data("one".utf8))
        XCTAssertEqual(try bob.decrypt(three), Data("three".utf8))
    }

    func testSkippedKeysFromPreviousChainSurviveRatchetStep() throws {
        var (alice, bob) = try establishedSessions()
        // Alice sends three messages on her first sending chain; Bob
        // reads only the first before replying.
        let one = try alice.encrypt(Data("one".utf8))
        let two = try alice.encrypt(Data("two".utf8))
        let three = try alice.encrypt(Data("three".utf8))
        XCTAssertEqual(one.header.previousCounter, 0)
        XCTAssertEqual(try bob.decrypt(one), Data("one".utf8))

        // Bob's reply makes Alice ratchet: her next message is on a new
        // sending chain and its header reports previousCounter 3.
        let reply = try bob.encrypt(Data("reply".utf8))
        XCTAssertEqual(try alice.decrypt(reply), Data("reply".utf8))
        let four = try alice.encrypt(Data("four".utf8))
        XCTAssertEqual(four.header.previousCounter, 3)
        XCTAssertNotEqual(four.header.ratchetPublic, one.header.ratchetPublic)

        // Bob decrypts the new-chain message first. The ratchet step
        // must retain the previous chain's skipped keys for counters 1
        // and 2, so the two late messages still decrypt afterwards.
        XCTAssertEqual(try bob.decrypt(four), Data("four".utf8))
        XCTAssertEqual(try bob.decrypt(two), Data("two".utf8))
        XCTAssertEqual(try bob.decrypt(three), Data("three".utf8))
    }

    // MARK: - Safety numbers (section 5.4)

    // MARK: - Composer swap: routing, off-path invariance, key-change block

    func testComposerRoutesThroughEncryptedSendWhenEnabled() async throws {
        var encrypted: [(text: String, conversationID: String, remoteActorID: String)] = []
        var plaintextCalls = 0
        let router = E2EEComposerRouter(
            isEnabled: { $0 == "conv-1" },
            sendEncrypted: { text, conversationID, remoteActorID, _ in
                encrypted.append((text, conversationID, remoteActorID))
            }
        )
        let route = try await router.perform(text: "Hello", conversationID: "conv-1", remoteActorID: "bob", disappearingSeconds: nil) {
            plaintextCalls += 1
        }
        XCTAssertEqual(route, .encrypted)
        XCTAssertEqual(encrypted.count, 1)
        XCTAssertEqual(encrypted.first?.text, "Hello")
        XCTAssertEqual(encrypted.first?.conversationID, "conv-1")
        XCTAssertEqual(encrypted.first?.remoteActorID, "bob")
        XCTAssertEqual(plaintextCalls, 0)
    }

    func testComposerUsesPlaintextSendWhenEncryptionOff() async throws {
        var encryptedCalls = 0
        var plaintextCalls = 0
        let router = E2EEComposerRouter(
            isEnabled: { _ in false },
            sendEncrypted: { _, _, _, _ in encryptedCalls += 1 }
        )
        let route = try await router.perform(text: "Hello", conversationID: "conv-1", remoteActorID: "bob", disappearingSeconds: nil) {
            plaintextCalls += 1
        }
        XCTAssertEqual(route, .plaintext)
        XCTAssertEqual(plaintextCalls, 1)
        XCTAssertEqual(encryptedCalls, 0)
    }

    func testComposerNeverRoutesEncryptedWithoutARemote() async throws {
        // Groups and participant-less chats can never route encrypted:
        // enablement is a direct-chat-only signal, and callers pass a
        // nil remote for anything that is not a direct chat.
        var encryptedCalls = 0
        var plaintextCalls = 0
        let router = E2EEComposerRouter(
            isEnabled: { _ in true },
            sendEncrypted: { _, _, _, _ in encryptedCalls += 1 }
        )
        let route = try await router.perform(text: "Hello", conversationID: "conv-1", remoteActorID: nil, disappearingSeconds: nil) {
            plaintextCalls += 1
        }
        XCTAssertEqual(route, .plaintext)
        XCTAssertEqual(plaintextCalls, 1)
        XCTAssertEqual(encryptedCalls, 0)
    }

    func testBlockedKeyChangeBlocksComposerSendWithoutPlaintextFallback() async {
        var plaintextCalls = 0
        let router = E2EEComposerRouter(
            isEnabled: { _ in true },
            sendEncrypted: { _, _, _, _ in
                // Exactly what E2EEService.sendText throws when the
                // section 5.4 gate blocks (trust state .changed).
                throw E2EECryptoError.identityKeyChanged
            }
        )
        do {
            _ = try await router.perform(text: "Hello", conversationID: "conv-1", remoteActorID: "bob", disappearingSeconds: nil) {
                plaintextCalls += 1
            }
            XCTFail("A blocked key change must block the composer send")
        } catch {
            XCTAssertEqual(error as? E2EECryptoError, .identityKeyChanged)
        }
        // The blocked send must never silently fall back to plaintext.
        XCTAssertEqual(plaintextCalls, 0)
    }

    func testEnabledStoreRoundTripsAndPurges() {
        E2EEEnabledStore.purgeAll()
        XCTAssertFalse(E2EEEnabledStore.isEnabled(conversationID: "conv-1"))
        E2EEEnabledStore.setEnabled(true, conversationID: "conv-1")
        XCTAssertTrue(E2EEEnabledStore.isEnabled(conversationID: "conv-1"))
        XCTAssertFalse(E2EEEnabledStore.isEnabled(conversationID: "conv-2"))
        E2EEEnabledStore.setEnabled(false, conversationID: "conv-1")
        XCTAssertFalse(E2EEEnabledStore.isEnabled(conversationID: "conv-1"))
        E2EEEnabledStore.setEnabled(true, conversationID: "conv-1")
        E2EEEnabledStore.purgeAll()
        XCTAssertFalse(E2EEEnabledStore.isEnabled(conversationID: "conv-1"))
    }

    func testSafetyNumberIsSymmetricAndSixtyDigits() {
        let aliceIdentity = makeIdentity(deviceID: "alice-device")
        let bobIdentity = makeIdentity(deviceID: "bob-device")
        let forward = E2EESafetyNumber.digits(localIdentity: aliceIdentity.agreementPublicKey, remoteIdentity: bobIdentity.agreementPublicKey)
        let backward = E2EESafetyNumber.digits(localIdentity: bobIdentity.agreementPublicKey, remoteIdentity: aliceIdentity.agreementPublicKey)
        XCTAssertEqual(forward, backward)
        XCTAssertEqual(forward.split(separator: " ").count, 12)
        XCTAssertTrue(forward.split(separator: " ").allSatisfy { $0.count == 5 })
    }
}
