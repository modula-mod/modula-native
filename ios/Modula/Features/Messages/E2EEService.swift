import CryptoKit
import Foundation

/// P14 E2E DMs — client service: enrolment against the key server
/// (design section 5.3), session setup (section 5.2), encrypted send and
/// receive over the opaque relay (section 6), and the consented-disclosure
/// report call (section 10.2). The server only ever receives public key
/// material and ciphertext from this type.
@MainActor
final class E2EEService {
    private let client: GreenfieldClient

    init(client: GreenfieldClient) {
        self.client = client
    }

    struct RemoteDevice: Identifiable, Sendable {
        var id: String { deviceID }
        var deviceID: String
        var identityFingerprint: String
        var firstSeenAt: String?
        var lastSeenAt: String?
    }

    // MARK: - Enrolment (section 5.3)

    /// Upload this device's public bundle. Private keys stay in the
    /// Keychain; only public material is sent.
    func enrol() async throws {
        let identity = E2EEKeyStore.loadOrGenerate()
        var oneTime: [[String: JSONValue]] = []
        for (id, keyData) in identity.oneTimePrekeys.sorted(by: { $0.key < $1.key }) {
            let pub = (try Curve25519KeyAgreementPublic(from: keyData)).base64EncodedString()
            oneTime.append(["keyId": .number(Double(id)), "publicKey": .string(pub)])
        }
        let body: [String: JSONValue] = [
            "deviceId": .string(identity.deviceID),
            "identityKeyPublic": .string(identity.agreementPublicKey.base64EncodedString()),
            "identitySigningPublic": .string(identity.signingPublicKey.base64EncodedString()),
            "signedPrekey": .object([
                "keyId": .number(Double(identity.signedPrekeyID)),
                "publicKey": .string(identity.signedPrekeyPublicKey.base64EncodedString()),
                "signature": .string((try identity.signedPrekeySignature()).base64EncodedString()),
            ]),
            "oneTimePrekeys": .array(oneTime),
        ]
        _ = try await client.authenticatedJSON("POST", path: "/v1/e2ee/keys", body: .object(body))
    }

    func oneTimePrekeysRemaining() async -> Int? {
        let value = try? await client.authenticatedJSON("GET", path: "/v1/e2ee/keys/count")
        return value?["oneTimePrekeysRemaining"]?.int
    }

    /// Top up the pool server-side after a rotation (section 5.3).
    func rotateAndUpload() async throws {
        guard let identity = E2EEKeyStore.rotateSignedPrekey() else { return }
        var oneTime: [[String: JSONValue]] = []
        for (id, keyData) in identity.oneTimePrekeys.sorted(by: { $0.key < $1.key }) {
            let pub = (try Curve25519KeyAgreementPublic(from: keyData)).base64EncodedString()
            oneTime.append(["keyId": .number(Double(id)), "publicKey": .string(pub)])
        }
        let body: [String: JSONValue] = [
            "deviceId": .string(identity.deviceID),
            "signedPrekey": .object([
                "keyId": .number(Double(identity.signedPrekeyID)),
                "publicKey": .string(identity.signedPrekeyPublicKey.base64EncodedString()),
                "signature": .string((try identity.signedPrekeySignature()).base64EncodedString()),
            ]),
            "oneTimePrekeys": .array(oneTime),
        ]
        _ = try await client.authenticatedJSON("POST", path: "/v1/e2ee/keys/rotate", body: .object(body))
    }

    func devices(for actorID: String) async -> [RemoteDevice] {
        guard let value = try? await client.authenticatedJSON("GET", path: "/v1/e2ee/devices/\(actorID)"),
              let devices = value["devices"]?.array else { return [] }
        return devices.compactMap { device in
            guard let deviceID = device["deviceId"]?.string else { return nil }
            return RemoteDevice(
                deviceID: deviceID,
                identityFingerprint: device["identityFingerprint"]?.string ?? "",
                firstSeenAt: device["firstSeenAt"]?.string,
                lastSeenAt: device["lastSeenAt"]?.string
            )
        }
    }

    // MARK: - Sessions (section 5.2)

    /// Verify a fetched bundle's signed prekey, and only then record
    /// trust for its identity key. The order is the security property
    /// (section 5.2 step 1, section 5.4): an unverified or invalid bundle
    /// must never create a first-use trust record or flip a known
    /// contact to .changed, so observe runs strictly after
    /// verifySignedPrekey has passed. Kept as a separate step so the
    /// ordering is directly testable.
    static func verifyThenObserve(bundle: E2EEPrekeyBundle, actorID: String) throws -> E2EETrustState {
        guard bundle.verifySignedPrekey() else { throw E2EECryptoError.invalidBundle }
        return E2EETrustStore.observe(actorID: actorID, identityKey: bundle.identityKey)
    }

    /// Fetch a contact's bundle, verify it, record trust, and (if needed)
    /// run X3DH to create the session. A changed identity key surfaces as
    /// .changed so the UI can warn before anything sensitive is sent.
    ///
    /// The bundle is fetched and re-observed on every call, even when a
    /// session already exists: returning the stored trust state without
    /// re-observing would make a key change on the server undetectable
    /// for the life of the session (section 5.4). If the fetch fails
    /// (for example offline) and a session and trust record already
    /// exist, the stored state is returned — a change simply cannot be
    /// detected without the fetch, and nothing new is trusted.
    func ensureSession(conversationID: String, remoteActorID: String) async throws -> E2EETrustState {
        let identity = E2EEKeyStore.loadOrGenerate()
        let hasSession = E2EESessionStore.session(conversationID: conversationID, actorID: remoteActorID) != nil
        let bundle: E2EEPrekeyBundle
        let trust: E2EETrustState
        do {
            bundle = try await fetchBundle(remoteActorID: remoteActorID)
            trust = try Self.verifyThenObserve(bundle: bundle, actorID: remoteActorID)
        } catch {
            if hasSession, let record = E2EETrustStore.record(for: remoteActorID) {
                return record.state
            }
            throw error
        }
        if hasSession {
            return trust
        }
        let (session, _) = try E2EESession.initiate(myIdentity: identity, bundle: bundle)
        E2EESessionStore.save(session, conversationID: conversationID, actorID: remoteActorID)
        return trust
    }

    /// Fetch and parse a contact's prekey bundle. No trust is recorded
    /// here and nothing is verified here — verification happens in
    /// verifyThenObserve, before any trust is persisted.
    private func fetchBundle(remoteActorID: String) async throws -> E2EEPrekeyBundle {
        let value = try await client.authenticatedJSON("GET", path: "/v1/e2ee/keys/\(remoteActorID)")
        guard let device = value["devices"]?.array?.first,
              let identityKey = device["identityKeyPublic"]?.string.flatMap({ Data(base64Encoded: $0) }),
              let signingKey = device["identitySigningPublic"]?.string.flatMap({ Data(base64Encoded: $0) }),
              let spk = device["signedPrekey"],
              let spkPublic = spk["publicKey"]?.string.flatMap({ Data(base64Encoded: $0) }),
              let spkSignature = spk["signature"]?.string.flatMap({ Data(base64Encoded: $0) }),
              let deviceID = device["deviceId"]?.string else {
            throw E2EECryptoError.invalidBundle
        }
        var bundle = E2EEPrekeyBundle(
            deviceID: deviceID,
            identityKey: identityKey,
            identitySigningKey: signingKey,
            signedPrekeyID: spk["keyId"]?.int ?? 0,
            signedPrekey: spkPublic,
            signedPrekeySignature: spkSignature,
            oneTimePrekeyID: nil,
            oneTimePrekey: nil,
            kemPublicKey: device["kemPublicKey"]?.string.flatMap { Data(base64Encoded: $0) }
        )
        if let opk = device["oneTimePrekey"], case .object = opk {
            bundle.oneTimePrekeyID = opk["keyId"]?.int
            bundle.oneTimePrekey = opk["publicKey"]?.string.flatMap { Data(base64Encoded: $0) }
        }
        return bundle
    }

    /// Force a fresh X3DH session (section 5.6 escape hatch).
    func resetSession(conversationID: String, remoteActorID: String) async throws {
        E2EESessionStore.remove(conversationID: conversationID, actorID: remoteActorID)
        _ = try await ensureSession(conversationID: conversationID, remoteActorID: remoteActorID)
    }

    // MARK: - Relay (section 6)

    func enableEncryption(conversationID: String) async throws {
        _ = try await client.authenticatedJSON("POST", path: "/v1/conversations/\(conversationID)/e2ee/enable", body: .object([:]))
    }

    /// Encrypt and send one message. The first message in a session also
    /// carries the X3DH handshake values in its envelope metadata so the
    /// responder can rebuild the agreement.
    func sendText(_ text: String, conversationID: String, remoteActorID: String, contentType: String = "message", targetEnvelopeID: String? = nil, disappearingSeconds: Int? = nil) async throws {
        let trust = try await ensureSession(conversationID: conversationID, remoteActorID: remoteActorID)
        // Section 5.4: a changed identity key blocks sending until the
        // user explicitly accepts the new key. There is no silent
        // continuation past this point.
        if E2EEKeyChangeGate.isBlocked(trustState: trust) {
            throw E2EECryptoError.identityKeyChanged
        }
        guard var session = E2EESessionStore.session(conversationID: conversationID, actorID: remoteActorID) else {
            throw E2EECryptoError.noSession
        }
        let sealed = try session.encrypt(Data(text.utf8))
        E2EESessionStore.save(session, conversationID: conversationID, actorID: remoteActorID)
        var body: [String: JSONValue] = [
            "senderDeviceId": .string(E2EEKeyStore.loadOrGenerate().deviceID),
            "contentType": .string(contentType),
            "ciphertext": .string(sealed.envelopeCiphertext.base64EncodedString()),
        ]
        if let ephemeral = session.initiatorEphemeralPublic {
            // Handshake values for the responder (section 5.2): the X3DH
            // ephemeral public, our identity public, and which of the
            // responder's prekeys we used. Plain JSON, base64 on the wire;
            // these are public values, safe for the relay to carry.
            var handshake: [String: JSONValue] = [
                "e": .string(ephemeral.base64EncodedString()),
                "ik": .string(E2EEKeyStore.loadOrGenerate().agreementPublicKey.base64EncodedString()),
            ]
            if let opk = session.usedOneTimePrekeyID { handshake["opk"] = .number(Double(opk)) }
            if let spk = session.usedSignedPrekeyID { handshake["spk"] = .number(Double(spk)) }
            if let data = try? JSONEncoder().encode(JSONValue.object(handshake)) {
                body["ephemeralPublic"] = .string(data.base64EncodedString())
            }
        }
        if let targetEnvelopeID { body["targetEnvelopeId"] = .string(targetEnvelopeID) }
        if let disappearingSeconds { body["disappearingSeconds"] = .number(Double(disappearingSeconds)) }
        _ = try await client.authenticatedJSON("POST", path: "/v1/conversations/\(conversationID)/e2ee/envelopes", body: .object(body))
    }

    struct ReceivedEnvelope: Identifiable, Sendable {
        var id: String { envelopeID }
        var envelopeID: String
        var senderActorID: String
        var contentType: String
        var text: String?
        var createdAt: String?
        var targetEnvelopeID: String?
        /// True when this envelope was withheld because the sender's
        /// identity key changed and the user has not yet accepted the
        /// new key (section 5.4). The text is nil in that case: the
        /// message is not decrypted, not shown, and the new key is not
        /// silently re-trusted. The UI surfaces the blocking key-change
        /// warning from this flag.
        var identityKeyChanged: Bool = false
    }

    /// Fetch envelopes and decrypt locally. Envelopes that fail decryption
    /// (tampered ciphertext, wrong keys) are dropped, never shown garbled —
    /// that failure is the integrity guarantee working (section 13).
    func receive(conversationID: String, remoteActorID: String) async throws -> [ReceivedEnvelope] {
        let value = try await client.authenticatedJSON("GET", path: "/v1/conversations/\(conversationID)/e2ee/envelopes")
        guard let items = value["items"]?.array else { return [] }
        let identity = E2EEKeyStore.loadOrGenerate()
        var received: [ReceivedEnvelope] = []
        for item in items {
            guard let envelopeID = item["envelopeId"]?.string,
                  let sender = item["senderActorId"]?.string,
                  let type = item["contentType"]?.string,
                  let ciphertext = item["ciphertext"]?.string.flatMap({ Data(base64Encoded: $0) }),
                  let sealed = E2EESealedMessage.fromEnvelope(ciphertext) else { continue }
            var text: String?
            var keyChanged = false
            if sender != remoteActorID {
                text = nil // our own envelope echoed back; local copy already exists
            } else if var session = E2EESessionStore.session(conversationID: conversationID, actorID: remoteActorID) {
                // Re-observe the identity key carried in the handshake on
                // every message, not just the first: a changed key on an
                // existing session must surface here too (section 5.4).
                if let handshake = Self.parseHandshake(item["ephemeralPublic"]?.string) {
                    let observed = E2EETrustStore.observe(actorID: remoteActorID, identityKey: handshake.identityKey)
                    keyChanged = E2EEKeyChangeGate.isBlocked(trustState: observed)
                } else if E2EETrustStore.keyChangeAwaitingAcceptance(actorID: remoteActorID) {
                    keyChanged = true
                }
                if !keyChanged, let plain = try? session.decrypt(sealed) {
                    text = String(data: plain, encoding: .utf8)
                    E2EESessionStore.save(session, conversationID: conversationID, actorID: remoteActorID)
                }
            } else if let handshake = Self.parseHandshake(item["ephemeralPublic"]?.string) {
                // First message from this contact: rebuild X3DH as responder.
                // The observe result decides: a .changed identity is never
                // silently re-trusted — the envelope is withheld, no
                // session is created from the new key, and the caller
                // surfaces the blocking key-change warning.
                let observed = E2EETrustStore.observe(actorID: remoteActorID, identityKey: handshake.identityKey)
                if E2EEKeyChangeGate.isBlocked(trustState: observed) {
                    keyChanged = true
                } else {
                    var session = try E2EESession.respond(myIdentity: identity, remoteIdentityKey: handshake.identityKey, ephemeralPublic: handshake.ephemeral, usedOneTimePrekeyID: handshake.oneTimePrekeyID)
                    if let opkID = handshake.oneTimePrekeyID { E2EEKeyStore.consumeOneTimePrekey(id: opkID) }
                    if let plain = try? session.decrypt(sealed) {
                        text = String(data: plain, encoding: .utf8)
                        E2EESessionStore.save(session, conversationID: conversationID, actorID: remoteActorID)
                    }
                }
            }
            received.append(ReceivedEnvelope(
                envelopeID: envelopeID,
                senderActorID: sender,
                contentType: type,
                text: text,
                createdAt: item["createdAt"]?.string,
                targetEnvelopeID: item["targetEnvelopeId"]?.string,
                identityKeyChanged: keyChanged
            ))
        }
        return received
    }

    /// Decode the handshake JSON carried in an envelope's ephemeralPublic
    /// field (see sendText). Returns nil for envelopes without one.
    static func parseHandshake(_ value: String?) -> (ephemeral: Data, identityKey: Data, oneTimePrekeyID: Int?)? {
        guard let value, let data = Data(base64Encoded: value),
              let json = try? JSONDecoder().decode(JSONValue.self, from: data),
              let ephemeral = json["e"]?.string.flatMap({ Data(base64Encoded: $0) }),
              let identityKey = json["ik"]?.string.flatMap({ Data(base64Encoded: $0) }) else { return nil }
        return (ephemeral, identityKey, json["opk"]?.int)
    }

    func markRead(envelopeID: String) async {
        _ = try? await client.authenticatedJSON("POST", path: "/v1/e2ee/envelopes/\(envelopeID)/read", body: .object([:]))
    }

    /// Screenshot alert (section 9): a content-free envelope kind; the
    /// ciphertext is an empty ratchet message, the kind is the signal.
    func sendScreenshotAlert(conversationID: String, remoteActorID: String) async {
        try? await sendText("", conversationID: conversationID, remoteActorID: remoteActorID, contentType: "screenshot-alert")
    }

    // MARK: - Reporting (section 10.2)

    /// Report by consented disclosure: the caller passes messages the user
    /// selected in the preview screen. Only those leave the device.
    func reportWithDisclosure(conversationID: String, reportedActorID: String, messages: [(envelopeID: String?, text: String)]) async throws {
        let disclosed: [JSONValue] = messages.map { message in
            var object: [String: JSONValue] = ["text": .string(message.text)]
            if let envelopeID = message.envelopeID { object["envelopeId"] = .string(envelopeID) }
            return .object(object)
        }
        let body: [String: JSONValue] = [
            "reportedActorId": .string(reportedActorID),
            "conversationId": .string(conversationID),
            "disclosedMessages": .array(disclosed),
        ]
        _ = try await client.authenticatedJSON("POST", path: "/v1/e2ee/reports/disclosure", body: .object(body))
    }
}

/// Small helper so key-store code can derive a public key from stored
/// private material without repeating CryptoKit boilerplate.
func Curve25519KeyAgreementPublic(from privateRaw: Data) throws -> Data {
    try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateRaw).publicKey.rawRepresentation
}
