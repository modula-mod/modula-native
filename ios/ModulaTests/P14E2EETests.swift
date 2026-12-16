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

    /// The E2EE P0 (2026-12-12): the header AD used to be
    /// JSONEncoder().encode(header) with no pinned key order, and
    /// unsorted JSONEncoder really does emit different orders for
    /// the same header within one process, so GCM authentication
    /// failed intermittently — some sessions could not open their
    /// first message. Pin the canonical bytes exactly, including a
    /// base64 public key containing "/" (which JSONEncoder escapes
    /// and the design's header JSON does not).
    func testCanonicalHeaderAssociatedDataIsPinnedByteForByte() {
        let header = E2EEHeader(ratchetPublic: Data(repeating: 0xFF, count: 32), previousCounter: 3, counter: 7)
        XCTAssertEqual(
            String(data: header.canonicalAssociatedData, encoding: .utf8),
            "{\"ratchetPublic\":\"//////////////////////////////////////////8=\",\"previousCounter\":3,\"counter\":7}"
        )
    }

    /// Intermittency can never hide behind one lucky run again:
    /// many fresh sessions, both directions and an out-of-order
    /// delivery each. Under the old JSONEncoder AD a loop like this
    /// failed roughly one session in a few hundred in a bare
    /// process and far more often in the test process, where the
    /// first encodes were the unstable ones.
    func testManyFreshSessionsRoundTripWithoutIntermittentFailure() throws {
        for iteration in 0..<100 {
            var (alice, bob) = try establishedSessions()
            let one = try alice.encrypt(Data("one \(iteration)".utf8))
            let two = try alice.encrypt(Data("two \(iteration)".utf8))
            XCTAssertEqual(try bob.decrypt(two), Data("two \(iteration)".utf8), "iteration \(iteration)")
            XCTAssertEqual(try bob.decrypt(one), Data("one \(iteration)".utf8), "iteration \(iteration)")
            let reply = try bob.encrypt(Data("reply \(iteration)".utf8))
            XCTAssertEqual(try alice.decrypt(reply), Data("reply \(iteration)".utf8), "iteration \(iteration)")
            let three = try alice.encrypt(Data("three \(iteration)".utf8))
            XCTAssertEqual(try bob.decrypt(three), Data("three \(iteration)".utf8), "iteration \(iteration)")
        }
    }

    /// A tampered header must fail authentication: the canonical AD
    /// binds every header field, not just the ciphertext.
    func testTamperedHeaderIsRejected() throws {
        var (alice, bob) = try establishedSessions()
        var sealed = try alice.encrypt(Data("Secret.".utf8))
        sealed.header.previousCounter += 1
        XCTAssertThrowsError(try bob.decrypt(sealed)) { error in
            XCTAssertEqual(error as? E2EECryptoError, .decryptionFailed)
        }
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
                return nil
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
            sendEncrypted: { _, _, _, _ in encryptedCalls += 1; return nil }
        )
        let route = try await router.perform(text: "Hello", conversationID: "conv-1", remoteActorID: "bob", disappearingSeconds: nil) {
            plaintextCalls += 1
        }
        XCTAssertEqual(route, .plaintext)
        XCTAssertEqual(plaintextCalls, 1)
        XCTAssertEqual(encryptedCalls, 0)
    }

    func testComposerNeverRoutesEncryptedWithoutARemote() async throws {
        // Corrected 2026-12-14: this test used to assert the bug. A
        // chat treated as encrypted with no single remote — a group
        // carrying an encryption record, a participant not loaded yet
        // — is a blocked send, never a plain one.
        var encryptedCalls = 0
        var plaintextCalls = 0
        let router = E2EEComposerRouter(
            isEnabled: { _ in true },
            sendEncrypted: { _, _, _, _ in encryptedCalls += 1; return nil }
        )
        do {
            _ = try await router.perform(text: "Hello", conversationID: "conv-1", remoteActorID: nil, disappearingSeconds: nil) {
                plaintextCalls += 1
            }
            XCTFail("An encrypted chat with no remote must not send")
        } catch {
            XCTAssertEqual(error as? E2EECryptoError, .encryptedRouteUnavailable)
        }
        XCTAssertEqual(plaintextCalls, 0)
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

    // MARK: - Audit R1: mixed-mode routing rule

    func testRoutingRuleTreatsEitherSignalAsEncrypted() {
        // Server on, local off (the reinstall / other-participant case):
        // treated as encrypted.
        XCTAssertTrue(E2EERoutingRule.isTreatedAsEncrypted(serverEncryption: "e2ee", localEnabled: false))
        // Local on, server off or unknown: treated as encrypted.
        XCTAssertTrue(E2EERoutingRule.isTreatedAsEncrypted(serverEncryption: "plaintext", localEnabled: true))
        XCTAssertTrue(E2EERoutingRule.isTreatedAsEncrypted(serverEncryption: nil, localEnabled: true))
        // Plaintext is allowed ONLY when both say off.
        XCTAssertTrue(E2EERoutingRule.plaintextAllowed(serverEncryption: "plaintext", localEnabled: false))
        XCTAssertTrue(E2EERoutingRule.plaintextAllowed(serverEncryption: nil, localEnabled: false))
        XCTAssertFalse(E2EERoutingRule.plaintextAllowed(serverEncryption: "e2ee", localEnabled: false))
        XCTAssertFalse(E2EERoutingRule.plaintextAllowed(serverEncryption: nil, localEnabled: true))
    }

    func testRouterServerOnLocalOffRoutesEncrypted() async throws {
        var encryptedCalls = 0
        var plaintextCalls = 0
        let router = E2EEComposerRouter(
            isEnabled: { _ in false },
            serverEncryption: { _ in "e2ee" },
            sendEncrypted: { _, _, _, _ in encryptedCalls += 1; return "env-1" }
        )
        let (route, envelopeID) = try await router.performWithEnvelopeID(text: "Hello", conversationID: "conv-1", remoteActorID: "bob", disappearingSeconds: nil) {
            plaintextCalls += 1
        }
        XCTAssertEqual(route, .encrypted)
        XCTAssertEqual(envelopeID, "env-1")
        XCTAssertEqual(encryptedCalls, 1)
        XCTAssertEqual(plaintextCalls, 0)
    }

    func testRouterServerOnUnestablishableSessionRefusesWithoutPlaintextFallback() async {
        // Server says e2ee but the encrypted send cannot establish a
        // session: the send must refuse, never fall back to plaintext.
        var plaintextCalls = 0
        let router = E2EEComposerRouter(
            isEnabled: { _ in false },
            serverEncryption: { _ in "e2ee" },
            sendEncrypted: { _, _, _, _ in throw E2EECryptoError.noSession }
        )
        do {
            _ = try await router.perform(text: "Hello", conversationID: "conv-1", remoteActorID: "bob", disappearingSeconds: nil) {
                plaintextCalls += 1
            }
            XCTFail("An unestablishable encrypted send must refuse")
        } catch {
            XCTAssertEqual(error as? E2EECryptoError, .noSession)
        }
        XCTAssertEqual(plaintextCalls, 0)
    }

    func testPlaintextInEncryptedConversationRendersAsViolationNotice() {
        let bob = ConversationParticipant(id: "bob", handle: "bob", displayName: "Bob", avatarURL: nil)
        let message = Message(
            id: "m1", conversationID: "conv-1", sender: bob,
            body: .text("words that were never protected"),
            sentAt: Date(), delivery: .sent, isOwn: false
        )
        let guarded = MessagingStore.applyingEncryptionGuard(to: [message], treatedAsEncrypted: true)
        XCTAssertEqual(guarded.count, 1)
        XCTAssertFalse(guarded[0].body.text.contains("never protected"))
        XCTAssertTrue(guarded[0].body.text.contains("was not encrypted"))
        // And with both signals off the message passes through untouched.
        let unguarded = MessagingStore.applyingEncryptionGuard(to: [message], treatedAsEncrypted: false)
        XCTAssertEqual(unguarded[0].body.text, "words that were never protected")
    }

    // MARK: - Audit R5: envelope merge (tombstone / edit / delete / reaction)

    private var mergerRemote: ConversationParticipant {
        ConversationParticipant(id: "bob", handle: "bob", displayName: "Bob", avatarURL: nil)
    }

    private func mergerInput(_ envelopeID: String, _ contentType: String, text: String? = nil, target: String? = nil, heldBack: Bool = false) -> E2EEEnvelopeMerger.Input {
        E2EEEnvelopeMerger.Input(
            envelopeID: envelopeID, contentType: contentType, text: text,
            targetEnvelopeID: target, identityKeyChanged: heldBack, createdAt: Date()
        )
    }

    private func mergedBaseThread() -> [Message] {
        E2EEEnvelopeMerger.apply(
            envelopes: [mergerInput("env-1", "message", text: "Hello")],
            tombstonedEnvelopeIDs: [], to: [], conversationID: "conv-1", remote: mergerRemote
        ).items
    }

    func testMergerAppendsMessageAndReportsItReadable() {
        let result = E2EEEnvelopeMerger.apply(
            envelopes: [mergerInput("env-1", "message", text: "Hello")],
            tombstonedEnvelopeIDs: [], to: [], conversationID: "conv-1", remote: mergerRemote
        )
        XCTAssertEqual(result.items.count, 1)
        XCTAssertEqual(result.items[0].id, "e2ee-env-1")
        XCTAssertEqual(result.items[0].body.text, "Hello")
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.readableEnvelopeIDs, ["env-1"])
        // The local-id to envelope-id mapping the report path relies on.
        XCTAssertEqual(E2EEEnvelopeMerger.envelopeID(forLocalID: "e2ee-env-1"), "env-1")
        XCTAssertNil(E2EEEnvelopeMerger.envelopeID(forLocalID: "plain-1"))
    }

    func testMergerTombstoneRemovesLocalCopy() {
        let result = E2EEEnvelopeMerger.apply(
            envelopes: [], tombstonedEnvelopeIDs: ["env-1"],
            to: mergedBaseThread(), conversationID: "conv-1", remote: mergerRemote
        )
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertTrue(result.changed)
    }

    func testMergerDeleteEnvelopeRemovesTarget() {
        let result = E2EEEnvelopeMerger.apply(
            envelopes: [mergerInput("env-2", "delete", target: "env-1")],
            tombstonedEnvelopeIDs: [], to: mergedBaseThread(), conversationID: "conv-1", remote: mergerRemote
        )
        XCTAssertTrue(result.items.isEmpty)
    }

    func testMergerEditEnvelopeReplacesTextAndMarksEdited() {
        let result = E2EEEnvelopeMerger.apply(
            envelopes: [mergerInput("env-2", "edit", text: "Hello, corrected", target: "env-1")],
            tombstonedEnvelopeIDs: [], to: mergedBaseThread(), conversationID: "conv-1", remote: mergerRemote
        )
        XCTAssertEqual(result.items.count, 1)
        XCTAssertEqual(result.items[0].body.text, "Hello, corrected")
        XCTAssertNotNil(result.items[0].editedAt)
    }

    func testMergerReactionEnvelopeAttachesAndRemoves() {
        let attached = E2EEEnvelopeMerger.apply(
            envelopes: [mergerInput("env-2", "reaction", text: "👍", target: "env-1")],
            tombstonedEnvelopeIDs: [], to: mergedBaseThread(), conversationID: "conv-1", remote: mergerRemote
        )
        XCTAssertEqual(attached.items[0].reactions.count, 1)
        XCTAssertEqual(attached.items[0].reactions[0].emoji, "👍")
        XCTAssertFalse(attached.items[0].reactions[0].mine)
        let removed = E2EEEnvelopeMerger.apply(
            envelopes: [mergerInput("env-3", "reaction", text: "remove:👍", target: "env-1")],
            tombstonedEnvelopeIDs: [], to: attached.items, conversationID: "conv-1", remote: mergerRemote
        )
        XCTAssertTrue(removed.items[0].reactions.isEmpty)
    }

    func testMergerControlEnvelopesAreNotAppliedTwice() {
        // Receive re-delivers every envelope on every pass; the store
        // persists applied control ids and passes them back, so a
        // reaction must never count twice.
        let first = E2EEEnvelopeMerger.apply(
            envelopes: [mergerInput("env-2", "reaction", text: "👍", target: "env-1")],
            tombstonedEnvelopeIDs: [], to: mergedBaseThread(), conversationID: "conv-1", remote: mergerRemote
        )
        XCTAssertEqual(first.newlyAppliedControlEnvelopeIDs, ["env-2"])
        let second = E2EEEnvelopeMerger.apply(
            envelopes: [mergerInput("env-2", "reaction", text: "👍", target: "env-1")],
            tombstonedEnvelopeIDs: [], to: first.items, conversationID: "conv-1", remote: mergerRemote,
            alreadyAppliedControlEnvelopeIDs: Set(first.newlyAppliedControlEnvelopeIDs)
        )
        XCTAssertEqual(second.items[0].reactions[0].count, 1)
        XCTAssertTrue(second.newlyAppliedControlEnvelopeIDs.isEmpty)
    }

    func testMergerVoiceEnvelopeRendersAsVoiceMessage() {
        let attachment = MessageAttachment(
            id: "e2ee-voice-env-7", kind: .audio, mimeType: "audio/mp4", byteSize: 42,
            durationMs: 1500, waveform: [0.5], width: nil, height: nil,
            url: URL(fileURLWithPath: "/tmp/e2ee-voice-env-7.m4a")
        )
        var input = mergerInput("env-7", "message", text: E2EEVoicePayload(attachmentID: "att-1", url: nil, fileKey: "AAAA", durationMs: 1500, waveform: [50]).encodedText())
        input.voiceAttachment = attachment
        let result = E2EEEnvelopeMerger.apply(
            envelopes: [input], tombstonedEnvelopeIDs: [], to: [],
            conversationID: "conv-1", remote: mergerRemote
        )
        XCTAssertEqual(result.items.count, 1)
        XCTAssertEqual(result.items[0].kind, .voice)
        XCTAssertEqual(result.items[0].voiceAttachment?.durationMs, 1500)
    }

    // MARK: - Audit R6: receive paging

    func testCollectPagesPagesUntilCaughtUp() async throws {
        var cursors: [String?] = []
        let merged = try await E2EEService.collectPages { cursor in
            cursors.append(cursor)
            switch cursor {
            case nil:
                return E2EEEnvelopePage(items: [.string("a"), .string("b")], tombstonedEnvelopeIDs: [], nextCursor: "c1")
            case "c1":
                return E2EEEnvelopePage(items: [.string("c")], tombstonedEnvelopeIDs: ["env-9"], nextCursor: "c2")
            default:
                return E2EEEnvelopePage(items: [.string("d")], tombstonedEnvelopeIDs: ["env-9", "env-10"], nextCursor: nil)
            }
        }
        // More than one page is fetched and merged in order, and the
        // loop terminates exactly when a page reports no next cursor.
        XCTAssertEqual(merged.items.count, 4)
        XCTAssertEqual(merged.tombstonedEnvelopeIDs, ["env-9", "env-10"])
        XCTAssertEqual(cursors.count, 3)
        XCTAssertNil(cursors[0])
        XCTAssertEqual(cursors[1], "c1")
        XCTAssertEqual(cursors[2], "c2")
    }

    func testCollectPagesSinglePageTerminates() async throws {
        var calls = 0
        let merged = try await E2EEService.collectPages { _ in
            calls += 1
            return E2EEEnvelopePage(items: [.string("only")], tombstonedEnvelopeIDs: [], nextCursor: nil)
        }
        XCTAssertEqual(merged.items.count, 1)
        XCTAssertEqual(calls, 1)
    }

    // MARK: - Audit R3: prekey economy

    func testBundleFetchStrategyConsumesOnlyWhenEstablishing() {
        // Session + trust record: peek (non-consuming) re-verification.
        XCTAssertEqual(E2EEBundleFetchStrategy.strategy(hasSession: true, hasTrustRecord: true), .peek)
        // Anything not yet established uses the consuming fetch.
        XCTAssertEqual(E2EEBundleFetchStrategy.strategy(hasSession: true, hasTrustRecord: false), .consuming)
        XCTAssertEqual(E2EEBundleFetchStrategy.strategy(hasSession: false, hasTrustRecord: true), .consuming)
        XCTAssertEqual(E2EEBundleFetchStrategy.strategy(hasSession: false, hasTrustRecord: false), .consuming)
    }

    func testOneTimePrekeyTopUpRefillsPoolOnce() {
        // Updated in the fix round (note N3): the top-up amount is now
        // computed from the server-reported remaining count, generating
        // (target - remaining) fresh keys.
        E2EEKeyStore.purgeAll()
        E2EEKeyStore.save(makeIdentity(deviceID: "bob-device")) // local pool of 5
        let topped = E2EEKeyStore.topUpOneTimePrekeys(serverRemaining: 5)
        XCTAssertEqual(topped?.oneTimePrekeys.count, 5 + (E2EEKeyStore.oneTimePrekeyPoolSize - 5))
        // A server pool already at target size is a no-op (nil), so the
        // caller never uploads when nothing is needed.
        XCTAssertNil(E2EEKeyStore.topUpOneTimePrekeys(serverRemaining: E2EEKeyStore.oneTimePrekeyPoolSize))
        XCTAssertNil(E2EEKeyStore.topUpOneTimePrekeys(serverRemaining: E2EEKeyStore.oneTimePrekeyPoolSize + 10))
        E2EEKeyStore.purgeAll()
    }

    func testOneTimePrekeyTopUpReplenishesServerDrainDespiteFullLocalPool() {
        // The drain case from note N3: the server handed out keys that
        // never reached this device, so the local pool still looks full
        // while the server pool is nearly empty. A local-count top-up
        // would upload nothing; the server-count top-up must generate
        // (target - remaining) fresh keys with fresh ids.
        E2EEKeyStore.purgeAll()
        var identity = makeIdentity(deviceID: "bob-device")
        E2EEKeyStore.topUpOneTimePrekeys(in: &identity) // local pool full at target size
        XCTAssertEqual(identity.oneTimePrekeys.count, E2EEKeyStore.oneTimePrekeyPoolSize)
        E2EEKeyStore.save(identity)
        let topped = E2EEKeyStore.topUpOneTimePrekeys(serverRemaining: 10)
        XCTAssertEqual(topped?.oneTimePrekeys.count, E2EEKeyStore.oneTimePrekeyPoolSize + (E2EEKeyStore.oneTimePrekeyPoolSize - 10))
        // Fresh ids sit above every pre-existing id, so drained keys are
        // never re-issued under a different private key.
        XCTAssertEqual(topped?.oneTimePrekeys.keys.max(), E2EEKeyStore.oneTimePrekeyPoolSize + (E2EEKeyStore.oneTimePrekeyPoolSize - 10))
        E2EEKeyStore.purgeAll()
    }

    // MARK: - Audit R1 fix round (blocker B2): scheduled sends obey the routing rule

    /// A store with the server scheduled-send capability switched on, so
    /// the only thing that can refuse a schedule is the encryption gate.
    private func schedulingStore() -> MessagingStore {
        var caps = MessagingBackendCapabilities.production
        caps.features4.scheduled = true
        return MessagingStore(
            client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")),
            capabilities: caps
        )
    }

    func testScheduleIsRefusedInTreatedAsEncryptedConversation() async {
        E2EEKeyStore.purgeAll()
        let conversationID = "conv-schedule-encrypted"
        E2EEEnabledStore.setEnabled(true, conversationID: conversationID)
        let store = schedulingStore()
        let scheduled = await store.schedule("Hello later", in: conversationID, at: Date().addingTimeInterval(3600))
        XCTAssertFalse(scheduled)
        XCTAssertEqual(store.actionError, MessagingStore.schedulingUnavailableInEncryptedChat)
        XCTAssertTrue(store.scheduled(for: conversationID).isEmpty)
        E2EEKeyStore.purgeAll()
    }

    func testScheduleIsNotRefusedByTheEncryptionGateWhenBothSignalsOff() async {
        E2EEKeyStore.purgeAll()
        let store = schedulingStore()
        let conversationID = "conv-schedule-plain"
        // Both signals off: the encryption gate must not fire. There is
        // no signed-in session in the test environment, so the schedule
        // call itself fails further down; the assertion is that the
        // failure is NOT the encryption refusal.
        _ = await store.schedule("Hello later", in: conversationID, at: Date().addingTimeInterval(3600))
        XCTAssertNotEqual(store.actionError, MessagingStore.schedulingUnavailableInEncryptedChat)
        E2EEKeyStore.purgeAll()
    }

    func testSendScheduledNowIsRefusedInTreatedAsEncryptedConversation() async {
        // An item scheduled BEFORE the conversation became encrypted:
        // send-now must refuse rather than deliver it as plaintext.
        E2EEKeyStore.purgeAll()
        let conversationID = "conv-schedule-send-now"
        E2EEEnabledStore.setEnabled(true, conversationID: conversationID)
        let store = schedulingStore()
        let item = ScheduledMessage(
            id: "sched-1", conversationID: conversationID, text: "Hello later",
            sendAt: Date(), state: .pending, sentMessageID: nil, failureReason: nil
        )
        await store.sendScheduledNow(item)
        XCTAssertEqual(store.actionError, MessagingStore.schedulingUnavailableInEncryptedChat)
        E2EEKeyStore.purgeAll()
    }

    func testLocalScheduledItemIsFlaggedNotSentWhenConversationBecomesEncrypted() async {
        // The on-device dispatcher path: an item scheduled before its
        // conversation became treated as encrypted is flagged as failed
        // (needs attention) and the send closure is never invoked.
        let defaults = UserDefaults(suiteName: "P14E2EETests.scheduled")!
        defaults.removePersistentDomain(forName: "P14E2EETests.scheduled")
        let extras = MessagingExtras(defaults: defaults)
        let conversationID = "conv-local-schedule-encrypted"
        let store = schedulingStore()
        XCTAssertEqual(extras.schedule(text: "Hello later", at: Date().addingTimeInterval(3600), in: conversationID), .ok)
        E2EEKeyStore.purgeAll()
        E2EEEnabledStore.setEnabled(true, conversationID: conversationID)
        // dispatchDue(using:) consults the store's routing rule itself:
        // the pre-encryption item must come out flagged, not sent.
        await extras.dispatchDue(using: store)
        XCTAssertEqual(extras.scheduled(for: conversationID).count, 1)
        XCTAssertTrue(extras.scheduled(for: conversationID).allSatisfy(\.failed))
        E2EEKeyStore.purgeAll()
        defaults.removePersistentDomain(forName: "P14E2EETests.scheduled")
    }

    // MARK: - Audit R4: signed prekey rotation safety

    func testRotateSignedPrekeyRetainsBoundedPreviousKeys() {
        E2EEKeyStore.purgeAll()
        E2EEKeyStore.save(makeIdentity(deviceID: "bob-device"))
        var rotated: E2EEIdentity?
        for _ in 0..<4 { rotated = E2EEKeyStore.rotateSignedPrekey() }
        XCTAssertEqual(rotated?.signedPrekeyID, 5)
        XCTAssertEqual(rotated?.previousSignedPrekeys.count, E2EEKeyStore.maxRetainedSignedPrekeys)
        // The two newest previous keys are retained, older ones dropped.
        XCTAssertNotNil(rotated?.signedPrekeyPrivateKey(forID: 4))
        XCTAssertNotNil(rotated?.signedPrekeyPrivateKey(forID: 3))
        XCTAssertNil(rotated?.signedPrekeyPrivateKey(forID: 2))
        // The current id resolves to the current key.
        XCTAssertEqual(rotated?.signedPrekeyPrivateKey(forID: 5), rotated?.signedPrekeyPrivateKey)
        XCTAssertEqual(rotated?.signedPrekeyPrivateKey(forID: nil), rotated?.signedPrekeyPrivateKey)
        E2EEKeyStore.purgeAll()
    }

    func testRespondUsesRetainedPreviousSignedPrekey() throws {
        let aliceIdentity = makeIdentity(deviceID: "alice-device")
        var bobIdentity = makeIdentity(deviceID: "bob-device")
        let bobBundle = try bundle(for: bobIdentity)
        let (aliceSession, ephemeral) = try E2EESession.initiate(myIdentity: aliceIdentity, bundle: bobBundle)
        var alice = aliceSession
        let first = try alice.encrypt(Data("first".utf8))

        // Bob rotates AFTER Alice fetched his bundle: the current SPK
        // is now a different key, and the old one is retained.
        bobIdentity.previousSignedPrekeys = [bobIdentity.signedPrekeyID: bobIdentity.signedPrekeyPrivateKey]
        bobIdentity.signedPrekeyPrivateKey = Curve25519.KeyAgreement.PrivateKey().rawRepresentation
        bobIdentity.signedPrekeyID += 1

        // Respond must select the retained key named by the handshake,
        // not the current key — with the current key the DH outputs
        // differ and the first message cannot decrypt.
        var bob = try E2EESession.respond(
            myIdentity: bobIdentity,
            remoteIdentityKey: aliceIdentity.agreementPublicKey,
            ephemeralPublic: ephemeral,
            usedOneTimePrekeyID: bobBundle.oneTimePrekeyID,
            usedSignedPrekeyID: bobBundle.signedPrekeyID
        )
        XCTAssertEqual(try bob.decrypt(first), Data("first".utf8))
    }

    func testRespondFailsHonestlyWhenNamedSignedPrekeyIsGone() throws {
        let aliceIdentity = makeIdentity(deviceID: "alice-device")
        let bobIdentity = makeIdentity(deviceID: "bob-device")
        let bobBundle = try bundle(for: bobIdentity)
        let (_, ephemeral) = try E2EESession.initiate(myIdentity: aliceIdentity, bundle: bobBundle)
        XCTAssertThrowsError(try E2EESession.respond(
            myIdentity: bobIdentity,
            remoteIdentityKey: aliceIdentity.agreementPublicKey,
            ephemeralPublic: ephemeral,
            usedOneTimePrekeyID: bobBundle.oneTimePrekeyID,
            usedSignedPrekeyID: 99
        )) { error in
            XCTAssertEqual(error as? E2EECryptoError, .signedPrekeyUnavailable)
        }
    }

    // MARK: - Audit R2: file encryption and voice payload

    func testFileCryptoRoundTripAndWrongKeyFails() throws {
        let audio = Data("pretend m4a bytes".utf8)
        let (fileKey, sealed) = try E2EEFileCrypto.encrypt(audio)
        XCTAssertNotEqual(sealed, audio)
        XCTAssertEqual(try E2EEFileCrypto.decrypt(sealed, fileKey: fileKey), audio)
        let wrongKey = Data(repeating: 7, count: 32)
        XCTAssertThrowsError(try E2EEFileCrypto.decrypt(sealed, fileKey: wrongKey)) { error in
            XCTAssertEqual(error as? E2EECryptoError, .decryptionFailed)
        }
    }

    func testVoicePayloadRoundTripsAndPlainTextIsNotAPayload() {
        let payload = E2EEVoicePayload(attachmentID: "att-1", url: "https://example.invalid/blob", fileKey: "a2V5", durationMs: 2300, waveform: [10, 90])
        let decoded = E2EEVoicePayload.decode(from: payload.encodedText())
        XCTAssertEqual(decoded?.attachmentID, "att-1")
        XCTAssertEqual(decoded?.durationMs, 2300)
        XCTAssertEqual(decoded?.waveform, [10, 90])
        XCTAssertNil(E2EEVoicePayload.decode(from: "just an ordinary message"))
        XCTAssertNil(E2EEVoicePayload.decode(from: nil))
    }

    // MARK: - Audit R13: handshake attachment rule

    func testHandshakeAttachedOnlyWhileEstablishing() {
        // No prior session: attach.
        XCTAssertTrue(E2EEService.shouldAttachHandshake(priorSession: nil))
        // Prior session with no receiving chain yet (responder has
        // never replied): still attach — they may not hold it yet.
        let establishing = E2EESession(
            rootKey: Data(count: 32), sendingChainKey: Data(count: 32), receivingChainKey: nil,
            sendingRatchetPrivate: Data(count: 32), receivingRatchetPublic: nil
        )
        XCTAssertTrue(E2EEService.shouldAttachHandshake(priorSession: establishing))
        // Fully established session (both directions): omit.
        let established = E2EESession(
            rootKey: Data(count: 32), sendingChainKey: Data(count: 32), receivingChainKey: Data(count: 32),
            sendingRatchetPrivate: Data(count: 32), receivingRatchetPublic: nil
        )
        XCTAssertFalse(E2EEService.shouldAttachHandshake(priorSession: established))
    }
}

/// Find 168 (native half): a switched-off receipt or typing signal
/// is not sent. These pin the one policy both send sites consult —
/// `MessagingStore.noteTyping` (the only typing sender, both
/// transports) and the E2EE read loop (the only envelope read
/// caller); neither has a network stub to count requests with, so
/// the PR records that limit instead of claiming a wire test.
final class Find168SignalPolicyTests: XCTestCase {
    private func privacy(receipts: Bool, typing: Bool) -> MessagingPrivacy {
        var value = MessagingPrivacy()
        value.readReceipts = receipts
        value.typingIndicators = typing
        return value
    }

    func testOrdinaryE2EEReadOnlyWhenReceiptsKnownOn() {
        let on = privacy(receipts: true, typing: true)
        let off = privacy(receipts: false, typing: true)
        XCTAssertTrue(MessagingSignalPolicy.maySendE2EERead(
            privacyControls: true, privacyLoaded: true, privacy: on, disappearingSeconds: nil))
        // Off: not sent.
        XCTAssertFalse(MessagingSignalPolicy.maySendE2EERead(
            privacyControls: true, privacyLoaded: true, privacy: off, disappearingSeconds: nil))
        // The all-on defaults are not evidence: unloaded, or no
        // privacy controls probed, fails closed.
        XCTAssertFalse(MessagingSignalPolicy.maySendE2EERead(
            privacyControls: true, privacyLoaded: false, privacy: MessagingPrivacy(), disappearingSeconds: nil))
        XCTAssertFalse(MessagingSignalPolicy.maySendE2EERead(
            privacyControls: false, privacyLoaded: false, privacy: MessagingPrivacy(), disappearingSeconds: nil))
        XCTAssertFalse(MessagingSignalPolicy.maySendE2EERead(
            privacyControls: false, privacyLoaded: true, privacy: on, disappearingSeconds: nil))
        // Typing is a separate switch and cannot veto or permit this.
        XCTAssertTrue(MessagingSignalPolicy.maySendE2EERead(
            privacyControls: true, privacyLoaded: true,
            privacy: privacy(receipts: true, typing: false), disappearingSeconds: nil))
    }

    func testDisappearingExceptionIsPositiveTimerOnly() {
        let off = privacy(receipts: false, typing: false)
        // The stated exception: the read call starts the server
        // timer, so it goes out even with receipts off or unknown.
        for controls in [true, false] {
            XCTAssertTrue(MessagingSignalPolicy.maySendE2EERead(
                privacyControls: controls, privacyLoaded: controls, privacy: off, disappearingSeconds: 3600))
        }
        // Zero or negative is not a timer and buys no exception.
        for seconds in [0, -60] {
            XCTAssertFalse(MessagingSignalPolicy.maySendE2EERead(
                privacyControls: true, privacyLoaded: true, privacy: off, disappearingSeconds: seconds))
        }
    }

    func testTypingNotSentWhenOffOrUnloaded() {
        XCTAssertTrue(MessagingSignalPolicy.maySendTyping(
            privacyControls: true, privacyLoaded: true, privacy: privacy(receipts: false, typing: true)))
        XCTAssertFalse(MessagingSignalPolicy.maySendTyping(
            privacyControls: true, privacyLoaded: true, privacy: privacy(receipts: true, typing: false)))
        XCTAssertFalse(MessagingSignalPolicy.maySendTyping(
            privacyControls: true, privacyLoaded: false, privacy: MessagingPrivacy()))
        // Typing is only a capability after the probe, so no privacy
        // controls means a server with no such setting.
        XCTAssertTrue(MessagingSignalPolicy.maySendTyping(
            privacyControls: false, privacyLoaded: false, privacy: MessagingPrivacy()))
    }
}

/// Find 432: every conversation states its real encryption state, and
/// no state claims a proven guarantee while the two-phone proof is owed.
final class ConversationEncryptionTruthTests: XCTestCase {

    private func state(_ kind: ConversationKind, _ treated: Bool, _ ids: [String] = []) -> ConversationEncryptionTruth.State {
        ConversationEncryptionTruth.state(kind: kind, treatedAsEncrypted: treated, loadedMessageIDs: ids)
    }

    func testPlainDirectNeverReadsEndToEnd() {
        let s = state(.direct, false, ["a", "b"])
        XCTAssertEqual(s.mode, .notEndToEnd)
        XCTAssertEqual(s.rowValue, "Standard")
        XCTAssertEqual(s.symbol, "lock.open")
        XCTAssertTrue(s.detail.contains("none of the 2"))
        XCTAssertTrue(s.visibleToModula.contains("readable form"))
    }

    func testGroupAndRequestAndUnknownAllStatePlain() {
        for kind in [ConversationKind.group, .request, .unknown] {
            let s = state(kind, false)
            XCTAssertEqual(s.mode, .notEndToEnd, "\(kind)")
            XCTAssertTrue(s.headline.contains("not end-to-end encrypted"), "\(kind)")
        }
        XCTAssertTrue(state(.group, false).detail.contains("no switch"))
        XCTAssertTrue(state(.request, false).detail.contains("Accepting it does not encrypt"))
    }

    func testEncryptionOnCarriesOutstandingProofAndMixedHistory() {
        let s = state(.direct, true, ["e2ee-1", "e2ee-2", "plain-1", "local-1"])
        XCTAssertEqual(s.mode, .encryptionOn)
        XCTAssertEqual(s.loadedEnvelopeCount, 2)
        XCTAssertEqual(s.loadedPlainCount, 1) // the local bubble has not travelled
        XCTAssertTrue(s.detail.contains(ConversationEncryptionTruth.proofOwed))
        XCTAssertTrue(s.detail.contains("the plain ones stay plain"))
        XCTAssertFalse(s.headline.contains("are end-to-end encrypted"))
        XCTAssertTrue(s.rowValue.contains("in testing"))
    }

    func testMetadataAndAIBoundaryAreNamed() {
        let on = state(.direct, true, ["e2ee-1"])
        for word in ["ciphertext", "which device", "disappearing", "read times", "attachments", "Reporting"] {
            XCTAssertTrue(on.visibleToModula.contains(word), word)
        }
        XCTAssertTrue(on.aiBoundary.contains("never handed the conversation"))
        XCTAssertTrue(on.aiBoundary.contains("agree each time"))
        XCTAssertTrue(on.aiBoundary.contains("not end-to-end encrypted"))
        XCTAssertTrue(on.aiBoundary.contains("No AI feature in this chat reads the conversation silently"))
        XCTAssertTrue(state(.group, false).aiBoundary.contains("never handed the conversation"))
    }

    func testNonDirectEncryptionRecordIsBlockedNotEncrypted() {
        for kind in [ConversationKind.group, .request, .unknown] {
            let s = state(kind, true, ["a"])
            XCTAssertEqual(s.mode, .blocked, "\(kind)")
            XCTAssertEqual(s.rowValue, "Paused")
            XCTAssertTrue(s.detail.contains("refuses to send"), "\(kind)")
            XCTAssertTrue(s.detail.contains("never") || s.detail.contains("rather than send in the clear"))
        }
    }

    func testEmptyAndAllEnvelopeLoadedSentences() {
        XCTAssertTrue(state(.direct, true).detail.contains("No sent messages are loaded"))
        XCTAssertTrue(state(.direct, true, ["e2ee-1", "local-2"]).detail.contains("all 1 travelled"))
    }
}

/// Find 493: the safety-number section stays dormant until the
/// two-phone proof is recorded. Pure decision, no Keychain.
final class SafetyNumberGateTests: XCTestCase {
    func testGateIsClosedToday() {
        XCTAssertFalse(SafetyNumberGate.twoPhoneProofRecorded)
        XCTAssertFalse(SafetyNumberGate.canShowHere(encryptionOn: true))
        XCTAssertFalse(SafetyNumberGate.canShowHere(encryptionOn: false))
    }

    func testProofAloneIsNotEnough() {
        XCTAssertFalse(SafetyNumberGate.canShow(proofRecorded: true, isDirect: false, encryptionOn: true))
        XCTAssertFalse(SafetyNumberGate.canShow(proofRecorded: true, isDirect: true, encryptionOn: false))
        XCTAssertFalse(SafetyNumberGate.canShow(proofRecorded: false, isDirect: true, encryptionOn: true))
        XCTAssertTrue(SafetyNumberGate.canShow(proofRecorded: true, isDirect: true, encryptionOn: true))
    }

    /// Review 6343195360: no merge order can show the long row title
    /// while the section behind it is gated off.
    func testChatInfoRowTitleReadsTheGate() {
        XCTAssertEqual(SafetyNumberGate.chatInfoRowTitle(isDirect: true, encryptionOn: true), "Encryption")
        XCTAssertEqual(SafetyNumberGate.chatInfoRowTitle(isDirect: true, encryptionOn: false), "Encryption")
        XCTAssertEqual(SafetyNumberGate.chatInfoRowTitle(proofRecorded: false, isDirect: true, encryptionOn: true), "Encryption")
        XCTAssertEqual(SafetyNumberGate.chatInfoRowTitle(proofRecorded: true, isDirect: true, encryptionOn: false), "Encryption")
        XCTAssertEqual(SafetyNumberGate.chatInfoRowTitle(proofRecorded: true, isDirect: false, encryptionOn: true), "Encryption")
        XCTAssertEqual(SafetyNumberGate.chatInfoRowTitle(proofRecorded: true, isDirect: true, encryptionOn: true),
                       "Encryption and safety number")
    }
}


/// Chat P0 (2026-12-15): production showed eight 404 NOT_FOUND key
/// reads, no enrolment POST and no envelope, because the recipient
/// had never enrolled, sends never enrolled the sender, and every
/// failure collapsed into a banner the thread did not render. These
/// pin the pure decisions under the fix: live-or-persisted routing,
/// server-authoritative encryption records, exactly-one-non-self participants,
/// recipient-missing versus route-missing, distinct content-free
/// failure copy, and the durable account-bound text queue.
@MainActor
final class ChatP0E2EETests: XCTestCase {

    override func setUp() {
        super.setUp()
        E2EEQueuedTextStore.purgeAll()
        E2EEOwnActorStore.purgeAll()
        E2EEEnrolmentStore.purgeAll()
    }

    override func tearDown() {
        E2EEQueuedTextStore.purgeAll()
        E2EEOwnActorStore.purgeAll()
        E2EEEnrolmentStore.purgeAll()
        super.tearDown()
    }

    private func person(_ id: String, _ name: String) -> ConversationParticipant {
        ConversationParticipant(id: id, handle: id, displayName: name, avatarURL: nil)
    }

    func testLiveEncryptionWinsWhenPersistedRecordLags() {
        // The cache and pagination divergence: live says e2ee, the
        // persisted record says nothing, local is off.
        XCTAssertTrue(E2EERoutingRule.isTreatedAsEncrypted(
            liveServerEncryption: "e2ee", persistedServerEncryption: nil, localEnabled: false))
        // Server #536: a recognised live value is authoritative in
        // BOTH directions. A fresh standard answer frees a chat the
        // records still call encrypted — that is the trapped chat
        // recovering — and a fresh encrypted answer blocks plain
        // whatever the records say.
        XCTAssertFalse(E2EERoutingRule.isTreatedAsEncrypted(
            liveServerEncryption: "plaintext", persistedServerEncryption: "e2ee", localEnabled: true))
        XCTAssertTrue(E2EERoutingRule.isTreatedAsEncrypted(
            liveServerEncryption: "e2ee", persistedServerEncryption: "plaintext", localEnabled: false))
        // No recognised live value: the records fail closed together,
        // so an enable whose refresh never landed is never read as
        // standard because the persisted record is older.
        XCTAssertTrue(E2EERoutingRule.isTreatedAsEncrypted(
            liveServerEncryption: nil, persistedServerEncryption: "plaintext", localEnabled: true))
        XCTAssertTrue(E2EERoutingRule.isTreatedAsEncrypted(
            liveServerEncryption: "something-new", persistedServerEncryption: "e2ee", localEnabled: false))
        XCTAssertFalse(E2EERoutingRule.isTreatedAsEncrypted(
            liveServerEncryption: "plaintext", persistedServerEncryption: nil, localEnabled: false))
    }

    func testRouterHonoursLiveEncryptionAndBlocksWithoutRemote() {
        let router = E2EEComposerRouter(
            isEnabled: { _ in false },
            serverEncryption: { _ in nil },
            sendEncrypted: { _, _, _, _ in nil }
        )
        XCTAssertEqual(
            router.route(conversationID: "c1", remoteActorID: "bob", liveServerEncryption: "e2ee"),
            .encrypted)
        XCTAssertEqual(
            router.route(conversationID: "c1", remoteActorID: nil, liveServerEncryption: "e2ee"),
            .blocked)
        XCTAssertEqual(
            router.route(conversationID: "c1", remoteActorID: nil, liveServerEncryption: nil),
            .plaintext)
    }

    func testEncryptionRecordFollowsTheServer() {
        // A recognised incoming value replaces the record, standard
        // included: nothing is sticky once the server can switch.
        XCTAssertEqual(E2EEServerEncryptionStore.merged(existing: "e2ee", incoming: "plaintext"), "plaintext")
        XCTAssertEqual(E2EEServerEncryptionStore.merged(existing: "plaintext", incoming: "e2ee"), "e2ee")
        XCTAssertEqual(E2EEServerEncryptionStore.merged(existing: nil, incoming: "e2ee"), "e2ee")
        // An omitted or unrecognised field is not evidence either way.
        XCTAssertEqual(E2EEServerEncryptionStore.merged(existing: "e2ee", incoming: nil), "e2ee")
        XCTAssertEqual(E2EEServerEncryptionStore.merged(existing: "plaintext", incoming: nil), "plaintext")
        XCTAssertEqual(E2EEServerEncryptionStore.merged(existing: "e2ee", incoming: "something-new"), "e2ee")
        XCTAssertNil(E2EEServerEncryptionStore.merged(existing: nil, incoming: nil))
    }

    func testParticipantResolverNeedsExactlyOneNonSelfActor() {
        let me = person("actor-me", "Me")
        let page = person("actor-page", "My Page")
        let bob = person("actor-bob", "Bob")
        let carol = person("actor-carol", "Carol")
        let own: Set<String> = ["actor-me", "actor-page"]
        // Self first must not win, which participants.first allowed.
        XCTAssertEqual(
            E2EEParticipantResolver.remote(kind: .direct, participants: [me, bob], ownActorIDs: own)?.id,
            "actor-bob")
        XCTAssertEqual(
            E2EEParticipantResolver.remote(kind: .direct, participants: [bob], ownActorIDs: own)?.id,
            "actor-bob")
        // Duplicate rows for one actor collapse.
        XCTAssertEqual(
            E2EEParticipantResolver.remote(kind: .direct, participants: [me, bob, bob], ownActorIDs: own)?.id,
            "actor-bob")
        XCTAssertNil(E2EEParticipantResolver.remote(kind: .direct, participants: [me, page], ownActorIDs: own))
        XCTAssertNil(E2EEParticipantResolver.remote(kind: .direct, participants: [me, bob, carol], ownActorIDs: own))
        XCTAssertNil(E2EEParticipantResolver.remote(kind: .group, participants: [me, bob], ownActorIDs: own))
        XCTAssertNil(E2EEParticipantResolver.remote(kind: .direct, participants: [bob], ownActorIDs: []))
        XCTAssertNil(E2EEParticipantResolver.remote(kind: .direct, participants: [], ownActorIDs: own))
    }

    func testRecipientMissingIsNotRouteMissing() {
        XCTAssertEqual(
            E2EEService.mapRecipientFetchError(APIError.rejected(404, "NOT_FOUND")) as? E2EECryptoError,
            .recipientNotEnrolled)
        XCTAssertEqual(
            E2EEService.mapRecipientFetchError(APIError.routeNotFound) as? APIError,
            .routeNotFound)
        XCTAssertThrowsError(try E2EEService.parseBundle(from: .object(["devices": .array([])]))) { error in
            XCTAssertEqual(error as? E2EECryptoError, .recipientNotEnrolled)
        }
    }

    func testFailureCopyIsDistinctAndContentFree() {
        let waiting = E2EEFailure.message(
            for: E2EECryptoError.recipientNotEnrolled, recipientName: "Bob", queued: true)
        XCTAssertTrue(waiting.contains("Waiting for Bob to set up encrypted messaging"))
        XCTAssertTrue(waiting.contains("open modula once"))
        XCTAssertTrue(waiting.contains("kept on this iPhone"))
        XCTAssertTrue(waiting.contains("not sent plain"))

        let trust = E2EEFailure.message(
            for: E2EECryptoError.identityKeyChanged, recipientName: "Bob", queued: true)
        XCTAssertTrue(trust.contains("new security code"))

        let offline = E2EEFailure.message(
            for: URLError(.notConnectedToInternet), recipientName: "Bob", queued: true)
        XCTAssertTrue(offline.contains("offline"))

        let server = E2EEFailure.message(
            for: APIError.rejected(500, "SERVER_ERROR"), recipientName: "Bob", queued: true)
        XCTAssertTrue(server.contains("500 SERVER_ERROR"))

        // A hostile or sloppy server code cannot put words, spaces or
        // punctuation into the thread.
        let sloppy = E2EEFailure.message(
            for: APIError.rejected(500, "secret words! <script>"), recipientName: "Bob", queued: false)
        XCTAssertFalse(sloppy.contains("secret words"))
        XCTAssertFalse(sloppy.contains("<"))

        let acting = E2EEFailure.message(
            for: E2EECryptoError.actingIdentityUnsupported, recipientName: "Bob", queued: true)
        XCTAssertTrue(acting.contains("only available as yourself"))

        // Media and voice pass queued: false and get no false promise.
        let unqueued = E2EEFailure.message(
            for: E2EECryptoError.recipientNotEnrolled, recipientName: "Bob", queued: false)
        XCTAssertFalse(unqueued.contains("kept on this iPhone"))
        XCTAssertTrue(unqueued.contains("Nothing was sent plain"))
    }

    private func queuedText(state: E2EEQueuedText.State = .queuedBeforeEncryption,
                            prepared: [String: JSONValue]? = nil) -> E2EEQueuedText {
        E2EEQueuedText(
            id: "11111111-2222-3333-4444-555555555555",
            accountID: "account-1",
            conversationID: "conv-1",
            remoteActorID: "actor-bob",
            remoteName: "Bob",
            text: "words that must survive",
            replyID: "m1", replySenderName: "Bob", replyBody: "earlier", replyDeleted: false,
            clientMessageId: "attempt-1",
            disappearingSeconds: nil,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            viewerID: "account-1", viewerHandle: "me", viewerName: "Me",
            state: state, preparedEnvelope: prepared,
            lastFailure: "Waiting for Bob"
        )
    }

    func testQueuedTextPersistsAccountBoundWithItsBubble() {
        let entry = queuedText()
        XCTAssertTrue(E2EEQueuedTextStore.save([entry]))
        XCTAssertEqual(E2EEQueuedTextStore.load(accountID: "account-1"), [entry])
        XCTAssertTrue(E2EEQueuedTextStore.load(accountID: "account-2").isEmpty)
        XCTAssertEqual(E2EEQueuedText.queueID(forLocalMessageID: entry.localMessageID), entry.id)
        XCTAssertNil(E2EEQueuedText.queueID(forLocalMessageID: "local-ordinary"))
        let bubble = entry.message()
        XCTAssertEqual(bubble.id, entry.localMessageID)
        XCTAssertEqual(bubble.body.text, "words that must survive")
        XCTAssertEqual(bubble.localDraft, "words that must survive")
        XCTAssertEqual(bubble.delivery, .failed)
        XCTAssertEqual(bubble.replyTo?.id, "m1")
    }

    func testPreparedEnvelopeRoundTripsExact() {
        // After the ratchet advances, retry may only re-post this
        // body. The queue must give it back field for field.
        let body: [String: JSONValue] = [
            "senderDeviceId": .string("device-1"),
            "contentType": .string("message"),
            "ciphertext": .string("aGVsbG8="),
            "clientEnvelopeId": .string("11111111-2222-3333-4444-555555555555"),
            "ephemeralPublic": .string("eHl6"),
        ]
        let entry = queuedText(state: .preparedEnvelope, prepared: body)
        XCTAssertTrue(E2EEQueuedTextStore.save([entry]))
        let loaded = E2EEQueuedTextStore.load(accountID: "account-1")
        XCTAssertEqual(loaded.first?.state, .preparedEnvelope)
        XCTAssertEqual(loaded.first?.preparedEnvelope, body)
    }

    func testOwnActorsAndEnrolmentAreAccountBound() {
        let actors = E2EEOwnActors(accountID: "account-1", actorIDs: ["actor-me"], primaryActorID: "actor-me")
        XCTAssertTrue(E2EEOwnActorStore.save(actors))
        XCTAssertEqual(E2EEOwnActorStore.load(accountID: "account-1"), actors)
        XCTAssertNil(E2EEOwnActorStore.load(accountID: "account-2"))

        let record = E2EEEnrolmentRecord(accountID: "account-1", deviceID: "d1", identityPublicKey: "a2V5")
        XCTAssertTrue(E2EEEnrolmentStore.save(record))
        XCTAssertEqual(E2EEEnrolmentStore.load(), record)
    }
}


/// Per-chat encrypted <-> standard switching (server #536): the
/// capability, the switch and events contracts, the timeline mixed
/// history is judged under, the system rows, the explicit words,
/// and the queued words that never follow a chat into standard on
/// their own. Pure decisions, no server.
@MainActor
final class ChatModeSwitchTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func event(_ id: String, _ mode: E2EEChatMode, _ seconds: TimeInterval,
                       actor: String = "bob") -> E2EEEncryptionEvent {
        E2EEEncryptionEvent(eventID: id, conversationID: "c1", mode: mode,
                            actorID: actor, at: at(seconds))
    }

    private func capabilities(e2ee: [String: JSONValue]?) -> MessagingBackendCapabilities? {
        var object: [String: JSONValue] = ["version": .number(3)]
        if let e2ee { object["e2ee"] = .object(e2ee) }
        return MessagingPayloadDecoder.capabilitiesV3(from: .object(object))
    }

    func testModeSwitchCapabilityAndOldServer() {
        let current = capabilities(e2ee: ["enabled": .bool(true), "modeSwitch": .bool(true)])
        XCTAssertEqual(current?.e2eeModeSwitch, true)
        XCTAssertEqual(current?.e2eeEnabled, true)
        // An old server never advertises it, so no switch is offered.
        XCTAssertEqual(capabilities(e2ee: ["enabled": .bool(true)])?.e2eeModeSwitch, false)
        XCTAssertEqual(capabilities(e2ee: nil)?.e2eeModeSwitch, false)
        // The way back to standard is not behind the feature flag.
        let flaggedOff = capabilities(e2ee: ["enabled": .bool(false), "modeSwitch": .bool(true)])
        XCTAssertEqual(flaggedOff?.e2eeModeSwitch, true)
        XCTAssertEqual(flaggedOff?.e2eeEnabled, false)
        XCTAssertTrue(E2EEChatModeSwitchCopy.unavailable.contains("isn't available on this server"))
    }

    func testSwitchResponseParsing() throws {
        let standard = try E2EEService.parseModeSwitch(from: .object([
            "conversationId": .string("c1"), "encryption": .string("plaintext"),
            "changed": .bool(true)]), conversationID: "c1")
        XCTAssertEqual(standard.mode, .standard)
        XCTAssertTrue(standard.changed)
        let idempotent = try E2EEService.parseModeSwitch(from: .object([
            "conversationId": .string("c1"), "encryption": .string("e2ee"),
            "changed": .bool(false)]), conversationID: "c1")
        XCTAssertEqual(idempotent.mode, .encrypted)
        XCTAssertFalse(idempotent.changed)
        // Another chat's answer, or a mode this phone does not know,
        // is not evidence this chat moved.
        XCTAssertThrowsError(try E2EEService.parseModeSwitch(from: .object([
            "conversationId": .string("c2"), "encryption": .string("plaintext")]),
            conversationID: "c1"))
        XCTAssertThrowsError(try E2EEService.parseModeSwitch(from: .object([
            "conversationId": .string("c1"), "encryption": .string("quantum")]),
            conversationID: "c1"))
    }

    func testEventsParsingSortsAndDropsInvalidRows() {
        func row(_ id: String, _ chat: String, _ mode: String, _ actor: String, _ time: String) -> JSONValue {
            .object(["eventId": .string(id), "conversationId": .string(chat),
                     "encryption": .string(mode), "actorId": .string(actor),
                     "at": .string(time)])
        }
        let events = E2EEService.parseEncryptionEvents(from: .object(["items": .array([
            row("e2", "c1", "plaintext", "bob", "2026-12-15T12:00:00.000Z"),
            row("e1", "c1", "e2ee", "me", "2026-12-15T11:00:00.000Z"),
            row("other", "c2", "e2ee", "bob", "2026-12-15T11:30:00.000Z"),
            row("bad-mode", "c1", "quantum", "bob", "2026-12-15T11:30:00.000Z"),
            row("", "c1", "e2ee", "bob", "2026-12-15T11:30:00.000Z"),
            row("no-actor", "c1", "e2ee", "", "2026-12-15T11:30:00.000Z"),
            row("no-time", "c1", "e2ee", "bob", "not a date"),
        ])]), conversationID: "c1")
        XCTAssertEqual(events.map(\.eventID), ["e1", "e2"])
        XCTAssertEqual(events.map(\.mode), [.encrypted, .standard])
        XCTAssertTrue(E2EEService.parseEncryptionEvents(from: .object([:]), conversationID: "c1").isEmpty)
    }

    func testTimelineJudgesEachMoment() {
        let events = [event("e1", .encrypted, 100), event("e2", .standard, 200),
                      event("e3", .encrypted, 300)]
        XCTAssertEqual(E2EEEncryptionTimeline.mode(at: at(0), events: events), .standard)
        XCTAssertEqual(E2EEEncryptionTimeline.mode(at: at(100), events: events), .encrypted)
        XCTAssertEqual(E2EEEncryptionTimeline.mode(at: at(150), events: events), .encrypted)
        XCTAssertEqual(E2EEEncryptionTimeline.mode(at: at(200), events: events), .standard)
        XCTAssertEqual(E2EEEncryptionTimeline.mode(at: at(999), events: events), .encrypted)
        XCTAssertNil(E2EEEncryptionTimeline.mode(at: at(0), events: []))
        // At the server's latest-100 bound, what came before the first
        // loaded switch is unknown, never guessed.
        let bounded = (0..<100).map { event("e\($0)", $0.isMultiple(of: 2) ? .encrypted : .standard,
                                             TimeInterval($0 * 10)) }
        XCTAssertNil(E2EEEncryptionTimeline.mode(at: at(-5), events: bounded))
        XCTAssertEqual(E2EEEncryptionTimeline.mode(at: at(0), events: bounded), .encrypted)
    }

    func testMixedHistoryGuard() {
        let bob = ConversationParticipant(id: "bob", handle: "bob", displayName: "Bob", avatarURL: nil)
        func plain(_ id: String, _ seconds: TimeInterval) -> Message {
            Message(id: id, conversationID: "c1", sender: bob, body: .text("words \(id)"),
                    sentAt: at(seconds), delivery: .sent, isOwn: false)
        }
        let events = [event("e1", .encrypted, 100), event("e2", .standard, 200)]
        // The chat is standard now: standard-period words stay
        // readable, a plain row from the encrypted period is held.
        let judged = MessagingStore.applyingEncryptionGuard(
            to: [plain("before", 0), plain("during", 150), plain("after", 250)],
            treatedAsEncrypted: false, events: events)
        XCTAssertEqual(judged[0].body.text, "words before")
        XCTAssertFalse(judged[1].body.text.contains("words during"))
        XCTAssertTrue(judged[1].body.text.contains("while this chat was encrypted"))
        XCTAssertEqual(judged[2].body.text, "words after")
        // And encrypted again, the standard periods stay readable.
        let again = MessagingStore.applyingEncryptionGuard(
            to: [plain("after", 250)], treatedAsEncrypted: true,
            events: events + [event("e3", .encrypted, 300)])
        XCTAssertEqual(again[0].body.text, "words after")
        // No history read: the current mode judges, as before.
        XCTAssertFalse(MessagingStore.applyingEncryptionGuard(
            to: [plain("x", 0)], treatedAsEncrypted: true, events: nil)[0].body.text.contains("words x"))
        XCTAssertEqual(MessagingStore.applyingEncryptionGuard(
            to: [plain("x", 0)], treatedAsEncrypted: false, events: [])[0].body.text, "words x")
    }

    func testEventPlacement() {
        let messages: [(id: String, sentAt: Date)] = [("m1", at(100)), ("m2", at(300))]
        let slots = E2EEEncryptionEventPlacement.place(
            events: [event("early", .encrypted, 0), event("middle", .standard, 200),
                     event("late", .encrypted, 400)],
            messages: messages, hasOlder: false)
        XCTAssertEqual(slots.before["m1"]?.map(\.eventID), ["early"])
        XCTAssertEqual(slots.before["m2"]?.map(\.eventID), ["middle"])
        XCTAssertEqual(slots.trailing.map(\.eventID), ["late"])
        // Older history unloaded: a switch older than the window waits
        // for the messages that would place it.
        let windowed = E2EEEncryptionEventPlacement.place(
            events: [event("early", .encrypted, 0), event("middle", .standard, 200)],
            messages: messages, hasOlder: true)
        XCTAssertNil(windowed.before["m1"])
        XCTAssertEqual(windowed.before["m2"]?.map(\.eventID), ["middle"])
        // A chat with switches and no messages still shows its rows.
        XCTAssertEqual(E2EEEncryptionEventPlacement.place(
            events: [event("only", .standard, 0)], messages: [], hasOlder: false
        ).trailing.map(\.eventID), ["only"])
    }

    func testEventActorWords() {
        let bob = ConversationParticipant(id: "bob", handle: "bob", displayName: "Bob", avatarURL: nil)
        XCTAssertEqual(event("e1", .standard, 0, actor: "me")
            .text(ownActorIDs: ["me"], participants: [bob]),
            "You switched this chat to standard.")
        XCTAssertEqual(event("e2", .encrypted, 0)
            .text(ownActorIDs: ["me"], participants: [bob]),
            "Bob switched this chat to encrypted.")
        XCTAssertEqual(event("e3", .standard, 0, actor: "stranger")
            .text(ownActorIDs: ["me"], participants: [bob]),
            "Someone in this chat switched this chat to standard.")
    }

    func testStandardConfirmationSaysWhatChanges() {
        let text = E2EEChatModeSwitchCopy.standardConfirmation(remoteName: "Bob", queuedCount: 2)
        XCTAssertTrue(text.contains("New messages in this chat will be standard"))
        XCTAssertTrue(text.contains("not end-to-end encrypted"))
        XCTAssertTrue(text.contains("already sent encrypted stay encrypted"))
        XCTAssertTrue(text.contains("Bob will see a note in the chat"))
        XCTAssertTrue(text.contains("2 encrypted messages"))
        XCTAssertTrue(text.contains("will not be sent as standard unless you choose"))
        let bare = E2EEChatModeSwitchCopy.standardConfirmation(remoteName: nil, queuedCount: 0)
        XCTAssertTrue(bare.contains("the other person will see a note"))
        XCTAssertFalse(bare.contains("kept on this iPhone"))
    }

    func testQueuedChoiceAndPreparedDuplicateWarning() {
        let waiting = E2EEChatModeSwitchCopy.queuedChoice(preparedEnvelope: false)
        XCTAssertTrue(waiting.contains("has not been sent as standard"))
        XCTAssertTrue(waiting.contains("Keep it queued"))
        XCTAssertFalse(waiting.contains("twice"))
        XCTAssertTrue(E2EEChatModeSwitchCopy.queuedChoice(preparedEnvelope: true)
            .contains("could deliver it twice"))
    }

    func testSwitchFailureCodesAreWaitingStates() {
        XCTAssertEqual(E2EEFailure.classify(APIError.rejected(409, "E2EE_SENDER_KEYS_MISSING")),
                       .senderKeysMissing)
        XCTAssertEqual(E2EEFailure.classify(APIError.rejected(409, "E2EE_RECIPIENT_KEYS_MISSING")),
                       .recipientNotEnrolled)
        XCTAssertEqual(E2EEFailure.classify(APIError.rejected(404, "E2EE_DEVICE_KEYS_NOT_FOUND")),
                       .recipientNotEnrolled)
        XCTAssertEqual(E2EEFailure.classify(E2EECryptoError.chatModeChanged), .modeChanged)
        let waiting = E2EEFailure.message(
            for: APIError.rejected(409, "E2EE_RECIPIENT_KEYS_MISSING"),
            recipientName: "Bob", queued: false, sendContext: false)
        XCTAssertTrue(waiting.contains("Bob"))
        XCTAssertFalse(waiting.contains("E2EE_RECIPIENT_KEYS_MISSING"))
    }

    func testTrappedChatNoDevicePointsAtExplicitStandardRecovery() {
        // The 2026-12-15 trapped chat: the bundle read answers 404
        // E2EE_DEVICE_KEYS_NOT_FOUND (mapped to recipientNotEnrolled
        // by mapRecipientFetchError) and the enable guard would say
        // 409 E2EE_RECIPIENT_KEYS_MISSING. In a chat already treated
        // as encrypted, both must name the missing device and point
        // at the person's own switch to standard, never Retry alone
        // and never an automatic downgrade.
        for error in [E2EECryptoError.recipientNotEnrolled as Error,
                      APIError.rejected(404, "E2EE_DEVICE_KEYS_NOT_FOUND") as Error,
                      APIError.rejected(409, "E2EE_RECIPIENT_KEYS_MISSING") as Error] {
            let trapped = E2EEFailure.message(
                for: error, recipientName: "Bob", queued: true,
                standardRecoveryAvailable: true)
            XCTAssertTrue(trapped.contains("Waiting for Bob to set up encrypted messaging"))
            XCTAssertTrue(trapped.contains("no encrypted device yet"))
            XCTAssertTrue(trapped.contains("not sent plain"))
            XCTAssertTrue(trapped.contains("switch this chat to standard yourself"))
            XCTAssertTrue(trapped.contains("modula will not do that for you"))
        }
        // A refused switch (still standard) or a server without the
        // mode switch offers no such control, so none is promised.
        let refused = E2EEFailure.message(
            for: E2EECryptoError.recipientNotEnrolled, recipientName: "Bob",
            queued: false, sendContext: false)
        XCTAssertTrue(refused.contains("no encrypted device yet"))
        XCTAssertFalse(refused.contains("switch this chat to standard"))
        // Own-device and network failures stay their own reasons:
        // the recovery pointer is the no-device state's alone.
        let sender = E2EEFailure.message(
            for: APIError.rejected(409, "E2EE_SENDER_KEYS_MISSING"),
            recipientName: "Bob", queued: true, standardRecoveryAvailable: true)
        XCTAssertTrue(sender.contains("This iPhone's encryption keys"))
        XCTAssertFalse(sender.contains("switch this chat to standard"))
        let offline = E2EEFailure.message(
            for: URLError(.notConnectedToInternet), recipientName: "Bob",
            queued: true, standardRecoveryAvailable: true)
        XCTAssertTrue(offline.contains("offline"))
        XCTAssertFalse(offline.contains("switch this chat to standard"))
        // No name in hand is still specific about the state, never an
        // invented identity.
        let unnamed = E2EEFailure.message(
            for: E2EECryptoError.recipientNotEnrolled, recipientName: "  ",
            queued: false, standardRecoveryAvailable: true)
        XCTAssertTrue(unnamed.contains("the other person"))
        XCTAssertTrue(unnamed.contains("no encrypted device yet"))
    }

    func testRouterStandardAnswerBeatsLocalRecord() {
        let router = E2EEComposerRouter(
            isEnabled: { _ in true },
            serverEncryption: { _ in "e2ee" },
            sendEncrypted: { _, _, _, _ in nil })
        XCTAssertEqual(router.route(conversationID: "c1", remoteActorID: "bob",
                                    liveServerEncryption: "plaintext"), .plaintext)
        XCTAssertEqual(router.route(conversationID: "c1", remoteActorID: "bob",
                                    liveServerEncryption: "e2ee"), .encrypted)
        XCTAssertEqual(router.route(conversationID: "c1", remoteActorID: nil,
                                    liveServerEncryption: nil), .blocked)
    }

    func testGraceWordsNeedAnExplicitChoice() throws {
        func entry(_ stamp: Bool?) -> ChatGraceOutboxEntry {
            ChatGraceOutboxEntry(
                id: "g1", conversationID: "c1", text: "words", replyID: nil,
                replySenderName: nil, replyBody: nil, replyDeleted: false,
                clientMessageId: nil, dispatchAt: t0, viewerID: "me",
                viewerHandle: "me", viewerName: "Me", state: .held,
                wasEncrypted: stamp)
        }
        XCTAssertTrue(entry(true).needsEncryptionChoice(currentEncrypted: false, everEncrypted: true))
        XCTAssertFalse(entry(true).needsEncryptionChoice(currentEncrypted: true, everEncrypted: true))
        XCTAssertFalse(entry(false).needsEncryptionChoice(currentEncrypted: false, everEncrypted: true))
        // Unstamped, from before switching: a chat with recorded
        // switches is judged encrypted, one without is not.
        XCTAssertTrue(entry(nil).needsEncryptionChoice(currentEncrypted: false, everEncrypted: true))
        XCTAssertFalse(entry(nil).needsEncryptionChoice(currentEncrypted: false, everEncrypted: false))
        // And an entry persisted before the stamp existed still decodes.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(entry(true))) as? [String: Any])
        object.removeValue(forKey: "wasEncrypted")
        let decoded = try JSONDecoder().decode(
            ChatGraceOutboxEntry.self,
            from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.wasEncrypted)
    }

    func testPlainReplyTargetMustBeAServerRow() {
        XCTAssertEqual(ChatSendAttempt.plainReplyID("m1"), "m1")
        XCTAssertNil(ChatSendAttempt.plainReplyID("e2ee-1"))
        XCTAssertNil(ChatSendAttempt.plainReplyID("local-1"))
        XCTAssertNil(ChatSendAttempt.plainReplyID(nil))
    }
}
