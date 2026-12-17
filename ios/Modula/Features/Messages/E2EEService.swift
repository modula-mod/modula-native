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

    /// Enrolments that have already succeeded this launch, keyed by
    /// account AND device identity, plus the one upload in flight per
    /// account. Keying by identity matters: after an account-change
    /// purge the same account signing back in holds a fresh identity,
    /// which must enrol again instead of trusting a stale success.
    private static var enrolledKeys: Set<String> = []
    private static var enrolmentTasks: [String: Task<Void, Error>] = [:]

    private static func enrolmentKey(accountID: String, identity: E2EEIdentity) -> String {
        accountID + "|" + identity.deviceID + "|" + identity.agreementPublicKey.base64EncodedString()
    }

    /// Automatic own-device enrolment and repair (chat P0,
    /// 2026-12-15). Called on sign-in and app launch through the
    /// messaging probe, when messaging opens, and inside every
    /// encrypted send, so a person only has to open modula once for
    /// their keys to exist. Idempotent: a success this launch for
    /// this exact account and identity is not re-uploaded, concurrent
    /// callers share one POST, and a failure is thrown to the caller
    /// to show — never swallowed here. The upload itself is the
    /// existing bundle POST, bound to the account it started under.
    func ensureEnrolled() async throws {
        guard let binding = await client.currentAccountBinding() else {
            throw APIError.unauthenticated
        }
        if let identity = E2EEKeyStore.load(),
           Self.enrolledKeys.contains(Self.enrolmentKey(accountID: binding.accountID, identity: identity)) {
            return
        }
        if let inFlight = Self.enrolmentTasks[binding.accountID] {
            try await inFlight.value
            return
        }
        let client = client
        let task = Task { @MainActor in
            try await E2EEService(client: client).enrol(binding: binding)
        }
        Self.enrolmentTasks[binding.accountID] = task
        do {
            try await task.value
        } catch {
            Self.enrolmentTasks[binding.accountID] = nil
            throw error
        }
        Self.enrolmentTasks[binding.accountID] = nil
    }

    /// The server enrols and relays E2EE under the token's primary
    /// actor and ignores X-Acting-Actor, so an encrypted action while
    /// acting as another identity would silently go out as the
    /// primary. Refuse visibly instead. Automatic enrolment itself
    /// is not refused: publishing the primary's keys is exactly what
    /// it says it does, whichever identity the shell is showing.
    func requirePrimaryIdentity() async throws {
        if await client.currentActingActorId() != nil {
            throw E2EECryptoError.actingIdentityUnsupported
        }
    }

    /// The signed-in account's real actor ids (primary first), for
    /// participant resolution. Cached account-bound in the Keychain;
    /// a failed refresh falls back to that cache, and no cache plus a
    /// failed read throws rather than guessing who "self" is.
    func ownActors(forceRefresh: Bool = false) async throws -> E2EEOwnActors {
        guard let binding = await client.currentAccountBinding() else {
            throw APIError.unauthenticated
        }
        let cached = E2EEOwnActorStore.load(accountID: binding.accountID)
        if let cached, !forceRefresh { return cached }
        let identities: [OwnedIdentity]
        do {
            identities = try await client.listOwnIdentities()
        } catch {
            if let cached { return cached }
            throw error
        }
        guard await client.isCurrent(binding) else { throw APIError.accountChanged }
        var actorIDs: [String] = []
        for identity in identities where !identity.actorId.isEmpty && !actorIDs.contains(identity.actorId) {
            actorIDs.append(identity.actorId)
        }
        guard !actorIDs.isEmpty else { throw APIError.invalidResponse }
        let actors = E2EEOwnActors(
            accountID: binding.accountID,
            actorIDs: actorIDs,
            primaryActorID: identities.first(where: \.isPrimary)?.actorId ?? actorIDs.first
        )
        E2EEOwnActorStore.save(actors)
        return actors
    }

    /// Upload this device's public bundle. Private keys stay in the
    /// Keychain; only public material is sent.
    func enrol() async throws {
        guard let binding = await client.currentAccountBinding() else {
            throw APIError.unauthenticated
        }
        try await enrol(binding: binding)
    }

    private func enrol(binding: GreenfieldClient.AccountBinding) async throws {
        // An identity bound to another account is never uploaded
        // under this one, even if an account-change purge was missed.
        if let record = E2EEEnrolmentStore.load(), record.accountID != binding.accountID,
           E2EEKeyStore.load() != nil {
            throw E2EECryptoError.enrolmentAccountMismatch
        }
        // PQXDH S2: first v2 enrolment runs the KEM self-test and
        // generates the device KEM keypair (design section 5.1). This
        // only PUBLISHES a key — no session uses PQ until S3/S4; all
        // sessions established by this service remain v1.
        _ = E2EEKeyStore.loadOrGenerate()
        E2EEKeyStore.enrolKEMIfNeeded()
        let identity = E2EEKeyStore.loadOrGenerate()
        var oneTime: [[String: JSONValue]] = []
        for (id, keyData) in identity.oneTimePrekeys.sorted(by: { $0.key < $1.key }) {
            let pub = (try Curve25519KeyAgreementPublic(from: keyData)).base64EncodedString()
            oneTime.append(["keyId": .number(Double(id)), "publicKey": .string(pub)])
        }
        var body: [String: JSONValue] = [
            "deviceId": .string(identity.deviceID),
            "identityKeyPublic": .string(identity.agreementPublicKey.base64EncodedString()),
            "identitySigningPublic": .string(identity.signingPublicKey.base64EncodedString()),
            "signedPrekey": .object([
                "keyId": .number(Double(identity.signedPrekeyID)),
                "publicKey": .string(identity.signedPrekeyPublicKey.base64EncodedString()),
                "signature": .string((try identity.signedPrekeySignature()).base64EncodedString()),
            ]),
            "oneTimePrekeys": .array(oneTime.map(JSONValue.object)),
        ]
        for (field, value) in Self.kemUploadFields(for: identity) { body[field] = value }
        _ = try await client.authenticatedJSON(
            "POST", path: "/v1/e2ee/keys", body: .object(body), expectedAccount: binding
        )
        guard await client.isCurrent(binding) else { throw APIError.accountChanged }
        E2EEEnrolmentStore.save(E2EEEnrolmentRecord(
            accountID: binding.accountID,
            deviceID: identity.deviceID,
            identityPublicKey: identity.agreementPublicKey.base64EncodedString()
        ))
        Self.enrolledKeys.insert(Self.enrolmentKey(accountID: binding.accountID, identity: identity))
    }

    /// The S1 payload fields for the KEM prekey (PQXDH design
    /// section 3.2): kemKeyId / kemSignature / kemPublicKey, flat on
    /// the upload and rotate bodies beside the existing fields.
    /// Empty when the device holds no KEM keypair (v1-only device).
    /// NOTE (S2, held-for-S1): the server side of these fields is
    /// slice S1, building in parallel; the shapes are re-verified
    /// against landed S1 before this PR merges.
    static func kemUploadFields(for identity: E2EEIdentity) -> [String: JSONValue] {
        guard identity.kemPrivateRepresentation != nil,
              let provider = E2EEKEM.activeProvider,
              let publicKey = try? identity.kemPublicKey(provider: provider),
              let signature = try? identity.kemSignature(provider: provider) else { return [:] }
        return [
            "kemKeyId": .number(Double(identity.kemKeyID)),
            "kemSignature": .string(signature.base64EncodedString()),
            "kemPublicKey": .string(publicKey.base64EncodedString()),
        ]
    }

    func oneTimePrekeysRemaining() async -> Int? {
        let value = try? await client.authenticatedJSON("GET", path: "/v1/e2ee/keys/count")
        return value?["oneTimePrekeysRemaining"]?.int
    }

    /// Top up the pool server-side after a rotation (section 5.3).
    func rotateAndUpload() async throws {
        // PQXDH S2: the SPK rotation IS the bundle rotation — one
        // atomic rotation producing a new SPK and a new KEM keypair,
        // uploaded in this single call (design section 3.3).
        guard let identity = E2EEKeyStore.rotateBundle() else { return }
        var oneTime: [[String: JSONValue]] = []
        for (id, keyData) in identity.oneTimePrekeys.sorted(by: { $0.key < $1.key }) {
            let pub = (try Curve25519KeyAgreementPublic(from: keyData)).base64EncodedString()
            oneTime.append(["keyId": .number(Double(id)), "publicKey": .string(pub)])
        }
        var body: [String: JSONValue] = [
            "deviceId": .string(identity.deviceID),
            "signedPrekey": .object([
                "keyId": .number(Double(identity.signedPrekeyID)),
                "publicKey": .string(identity.signedPrekeyPublicKey.base64EncodedString()),
                "signature": .string((try identity.signedPrekeySignature()).base64EncodedString()),
            ]),
            "oneTimePrekeys": .array(oneTime.map(JSONValue.object)),
        ]
        for (field, value) in Self.kemUploadFields(for: identity) { body[field] = value }
        _ = try await client.authenticatedJSON("POST", path: "/v1/e2ee/keys/rotate", body: .object(body))
    }

    /// Upload freshly generated one-time prekeys WITHOUT rotating the
    /// signed prekey (audit R3). The server rotate endpoint accepts an
    /// OPK-only body (its signedPrekey input is optional and defaults
    /// to the stored one). The number generated is driven by the
    /// server's remaining count (fix round note N3), not the local pool
    /// size; no-op when the server pool is already at target size, so
    /// callers can invoke this on a threshold check without spamming
    /// the endpoint. The upload carries the full local pool as before:
    /// the server insert is on-conflict-do-nothing, so re-uploading an
    /// existing (or already-consumed) key id changes nothing there.
    func topUpOneTimePrekeysAndUpload(serverRemaining: Int) async throws {
        guard let identity = E2EEKeyStore.topUpOneTimePrekeys(serverRemaining: serverRemaining) else { return }
        var oneTime: [[String: JSONValue]] = []
        for (id, keyData) in identity.oneTimePrekeys.sorted(by: { $0.key < $1.key }) {
            let pub = (try Curve25519KeyAgreementPublic(from: keyData)).base64EncodedString()
            oneTime.append(["keyId": .number(Double(id)), "publicKey": .string(pub)])
        }
        let body: [String: JSONValue] = [
            "deviceId": .string(identity.deviceID),
            "oneTimePrekeys": .array(oneTime.map(JSONValue.object)),
        ]
        _ = try await client.authenticatedJSON("POST", path: "/v1/e2ee/keys/rotate", body: .object(body))
    }

    /// Key maintenance lifecycle (audit R3 + R4), wired at enablement
    /// and at app session start (MessagingStore.probeCapabilities):
    /// - One-time prekeys: when the SERVER reports the remaining pool
    ///   below the low-stock threshold (the server's count is the only
    ///   trustworthy consumption accounting — a bundle fetch by a peer
    ///   consumes one, a peek or an existing session consumes none),
    ///   generate (target - remaining) fresh keys and upload them
    ///   (fix round note N3: the amount comes from that same server
    ///   count, so server-side consumption this device never saw is
    ///   replenished too).
    /// - Signed prekey: rotate when older than the cadence in
    ///   E2EEKeyStore (7 days). Rotation is safe to run now that the
    ///   previous SPK private key is retained and respond selects by
    ///   key id (audit R4).
    /// Best-effort by design: every step is individually guarded, and a
    /// network failure simply defers maintenance to the next lifecycle
    /// point. It never throws and never blocks a send.
    func performKeyMaintenance() async {
        // Maintenance only: automatic enrolment is ensureEnrolled,
        // called beside this at the same lifecycle points, and it is
        // the one that may generate and publish an identity.
        guard let identity = E2EEKeyStore.load() else { return }
        if let remaining = await oneTimePrekeysRemaining(), remaining < E2EEKeyStore.oneTimePrekeyLowStock {
            try? await topUpOneTimePrekeysAndUpload(serverRemaining: remaining)
        }
        if E2EEKeyStore.signedPrekeyRotationDue(identity) {
            try? await rotateAndUpload()
        }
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
    /// Audit R3: the bundle fetch strategy depends on whether a session
    /// already exists (see E2EEBundleFetchStrategy). With a session, the
    /// identity is re-verified CHEAPLY through the server's
    /// non-consuming bundle read (fetchBundlePeek): re-observing still
    /// happens on every call — returning the stored trust state without
    /// re-observing would make a key change on the server undetectable
    /// for the life of the session (section 5.4) — but no one-time
    /// prekey is consumed and none is discarded unused, which is what
    /// drained peers' pools on every send before this fix. Only session
    /// establishment uses the consuming fetch, because only it needs a
    /// one-time prekey. Consumption accounting matches the server: a
    /// fetch is assumed to have consumed a key ONLY on the establishing
    /// path.
    ///
    /// If the peek read is unavailable (an older server without the
    /// endpoint) and a session and trust record already exist, the
    /// stored state is returned — a change simply cannot be detected
    /// without a read, nothing new is trusted, and the client does NOT
    /// fall back to the consuming fetch, which would reintroduce the
    /// drain this fix removes. With no trust record yet, the consuming
    /// fetch is the only way to establish first trust, so it is used.
    /// The same stored-state fallback covers a failed fetch (offline).
    func ensureSession(conversationID: String, remoteActorID: String) async throws -> E2EETrustState {
        let identity = E2EEKeyStore.loadOrGenerate()
        let hasSession = E2EESessionStore.session(conversationID: conversationID, actorID: remoteActorID) != nil
        let hasTrustRecord = E2EETrustStore.record(for: remoteActorID) != nil
        switch E2EEBundleFetchStrategy.strategy(hasSession: hasSession, hasTrustRecord: hasTrustRecord) {
        case .peek:
            do {
                let bundle = try await fetchBundlePeek(remoteActorID: remoteActorID)
                return try Self.verifyThenObserve(bundle: bundle, actorID: remoteActorID)
            } catch {
                if let record = E2EETrustStore.record(for: remoteActorID) {
                    return record.state
                }
                throw error
            }
        case .consuming:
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
    }

    /// Fetch and parse a contact's prekey bundle via the CONSUMING
    /// read: the server hands out (and marks consumed) one one-time
    /// prekey per call. Used only when establishing a session or first
    /// trust (audit R3). No trust is recorded here and nothing is
    /// verified here — verification happens in verifyThenObserve,
    /// before any trust is persisted.
    private func fetchBundle(remoteActorID: String) async throws -> E2EEPrekeyBundle {
        do {
            let value = try await client.authenticatedJSON("GET", path: "/v1/e2ee/keys/\(remoteActorID)")
            return try Self.parseBundle(from: value)
        } catch {
            throw Self.mapRecipientFetchError(error)
        }
    }

    /// An envelope 404 from a live key route means that actor has no
    /// enrolled devices (production, 2026-12-15: eight 404
    /// NOT_FOUND reads and no envelope ever posted; server #536 now
    /// names it E2EE_DEVICE_KEYS_NOT_FOUND, same status). A missing ROUTE
    /// is APIError.routeNotFound and stays a server failure, never a
    /// claim about the person. Pure, so the distinction is tested.
    static func mapRecipientFetchError(_ error: Error) -> Error {
        if case APIError.rejected(404, _) = error {
            return E2EECryptoError.recipientNotEnrolled
        }
        return error
    }

    /// Enable-time recipient preflight (chat P0): enrol this device,
    /// then prove the other person has verifiable keys BEFORE the
    /// conversation is flipped to e2ee, so turning encryption on can
    /// never trap a chat whose recipient has not enrolled yet. The
    /// non-consuming peek is preferred; only a server without that
    /// route falls back to the consuming read, because an explicit
    /// enable still needs a real answer. A changed identity key
    /// blocks here exactly as it blocks a send.
    func preflightRecipient(remoteActorID: String) async throws {
        try await requirePrimaryIdentity()
        try await ensureEnrolled()
        let bundle: E2EEPrekeyBundle
        do {
            bundle = try await fetchBundlePeek(remoteActorID: remoteActorID)
        } catch APIError.routeNotFound {
            bundle = try await fetchBundle(remoteActorID: remoteActorID)
        }
        let trust = try Self.verifyThenObserve(bundle: bundle, actorID: remoteActorID)
        if E2EEKeyChangeGate.isBlocked(trustState: trust) {
            throw E2EECryptoError.identityKeyChanged
        }
    }

    /// The NON-CONSUMING bundle read (audit R3, server contract:
    /// GET /v1/e2ee/keys/:userId/peek returns the same bundle shape as
    /// the consuming fetch but with no one-time prekey attached and
    /// nothing marked consumed). Used to re-verify a contact's identity
    /// cheaply when a session already exists. Clearly named so the
    /// contract dependency is greppable; ensureSession falls back to
    /// the stored trust state when this read is unavailable.
    func fetchBundlePeek(remoteActorID: String) async throws -> E2EEPrekeyBundle {
        do {
            let value = try await client.authenticatedJSON("GET", path: "/v1/e2ee/keys/\(remoteActorID)/peek")
            return try Self.parseBundle(from: value)
        } catch {
            throw Self.mapRecipientFetchError(error)
        }
    }

    /// Parse the first device bundle out of a key-server response.
    static func parseBundle(from value: JSONValue) throws -> E2EEPrekeyBundle {
        // No devices is the waiting state, not a malformed bundle.
        if let devices = value["devices"]?.array, devices.isEmpty {
            throw E2EECryptoError.recipientNotEnrolled
        }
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
        // PQXDH S2: the structured kemPrekey (design section 3.2)
        // when the server sends it; the legacy flat kemPublicKey
        // above remains the transition-cycle fallback.
        if let kem = device["kemPrekey"], case .object = kem,
           let keyID = kem["keyId"]?.int,
           let publicKey = kem["publicKey"]?.string.flatMap({ Data(base64Encoded: $0) }),
           let signature = kem["signature"]?.string.flatMap({ Data(base64Encoded: $0) }) {
            bundle.kemPrekey = E2EEKEMPrekey(keyID: keyID, publicKey: publicKey, signature: signature)
        }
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

    /// One switch answer (server #536): the mode the server holds
    /// now, and whether this call changed it. An idempotent call is
    /// a success with changed false and no new event.
    struct ModeSwitch: Equatable, Sendable {
        let conversationID: String
        let mode: E2EEChatMode
        let changed: Bool
    }

    /// The explicit per-chat switch, and the only calls that ever
    /// move a chat. Encrypted is key-guarded by the server (409
    /// E2EE_SENDER_KEYS_MISSING / E2EE_RECIPIENT_KEYS_MISSING, chat
    /// unchanged); the caller enrols this device and preflights the
    /// recipient first, so the waiting explanation is the usual
    /// answer. Standard needs no keys at all, which is what frees a
    /// trapped chat. Bound to the account that started the POST and
    /// refused while another identity is acting, exactly like every
    /// other encrypted action: the server keys these routes to the
    /// token's primary actor.
    func switchEncryption(conversationID: String, to mode: E2EEChatMode) async throws -> ModeSwitch {
        try await requirePrimaryIdentity()
        guard let binding = await client.currentAccountBinding() else {
            throw APIError.unauthenticated
        }
        let route = mode == .encrypted ? "enable" : "disable"
        let value = try await client.authenticatedJSON(
            "POST", path: "/v1/conversations/\(conversationID)/e2ee/\(route)",
            body: .object([:]), expectedAccount: binding
        )
        return try Self.parseModeSwitch(from: value, conversationID: conversationID)
    }

    static func parseModeSwitch(from value: JSONValue, conversationID: String) throws -> ModeSwitch {
        // The answer must be about this chat and name a real mode:
        // anything else is not evidence the chat moved, and the
        // records must not be rewritten on its word.
        guard value["conversationId"]?.string == conversationID,
              let mode = E2EEChatMode(serverValue: value["encryption"]?.string)
        else { throw APIError.invalidResponse }
        return ModeSwitch(conversationID: conversationID, mode: mode,
                          changed: value["changed"]?.bool ?? false)
    }

    /// The durable switch history, latest 100, oldest first. Rows
    /// for another conversation, with an unrecognised mode or with
    /// no real time are dropped rather than rendered as a switch
    /// this phone cannot place or name.
    /// `coalesceGET: false` is a thread-load retry: it must not
    /// rejoin the identical GET that already hung once.
    func encryptionEvents(conversationID: String, coalesceGET: Bool = true) async throws -> [E2EEEncryptionEvent] {
        guard let binding = await client.currentAccountBinding() else {
            throw APIError.unauthenticated
        }
        let value = try await client.authenticatedJSON(
            "GET", path: "/v1/conversations/\(conversationID)/e2ee/events",
            coalesceGET: coalesceGET, expectedAccount: binding
        )
        return Self.parseEncryptionEvents(from: value, conversationID: conversationID)
    }

    static func parseEncryptionEvents(from value: JSONValue, conversationID: String) -> [E2EEEncryptionEvent] {
        (value["items"]?.array ?? []).compactMap { item in
            guard let eventID = item["eventId"]?.string, !eventID.isEmpty,
                  item["conversationId"]?.string == conversationID,
                  let mode = E2EEChatMode(serverValue: item["encryption"]?.string),
                  let actorID = item["actorId"]?.string, !actorID.isEmpty,
                  let at = MessagingPayloadDecoder.decodeDate(item["at"]?.string)
            else { return nil }
            return E2EEEncryptionEvent(eventID: eventID, conversationID: conversationID,
                                       mode: mode, actorID: actorID, at: at)
        }
        .sorted { ($0.at, $0.eventID) < ($1.at, $1.eventID) }
    }

    /// Encrypt and send one message. The first message in a session also
    /// carries the X3DH handshake values in its envelope metadata so the
    /// responder can rebuild the agreement. Returns the server-assigned
    /// envelope id of the created envelope (from the relay's response),
    /// so callers can key the local copy by it — the local-id to
    /// envelope-id mapping own-message edit/delete/report rely on.
    @discardableResult
    func sendText(_ text: String, conversationID: String, remoteActorID: String, contentType: String = "message", targetEnvelopeID: String? = nil, disappearingSeconds: Int? = nil, attachmentIDs: [String] = [], clientEnvelopeId: String? = nil) async throws -> String? {
        let body = try await prepareText(
            text, conversationID: conversationID, remoteActorID: remoteActorID,
            contentType: contentType, targetEnvelopeID: targetEnvelopeID,
            disappearingSeconds: disappearingSeconds, attachmentIDs: attachmentIDs,
            clientEnvelopeId: clientEnvelopeId
        )
        return try await postEnvelope(conversationID: conversationID, body: body)
    }

    /// Encrypt once and hand back the exact wire body. A media retry
    /// must post this body byte-identical: the ratchet has already
    /// advanced, and the server's clientEnvelopeId idempotency returns
    /// the existing envelope for the same payload but 409s a different
    /// one under the same id — re-encrypting on retry would be exactly
    /// that different payload.
    func prepareText(_ text: String, conversationID: String, remoteActorID: String, contentType: String = "message", targetEnvelopeID: String? = nil, disappearingSeconds: Int? = nil, attachmentIDs: [String] = [], clientEnvelopeId: String? = nil) async throws -> [String: JSONValue] {
        // Chat P0: every encrypted send repairs this device's own
        // enrolment first, and refuses to go out as the primary while
        // another identity is acting. Both stop the send before the
        // ratchet advances, so queued text can retry cleanly.
        try await requirePrimaryIdentity()
        try await ensureEnrolled()
        // Audit R13: whether the session was already fully established
        // before this send decides whether the X3DH handshake values
        // ride on the envelope (see shouldAttachHandshake). Captured
        // BEFORE ensureSession, which may create the session.
        let priorSession = E2EESessionStore.session(conversationID: conversationID, actorID: remoteActorID)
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
        if Self.shouldAttachHandshake(priorSession: priorSession), let ephemeral = session.initiatorEphemeralPublic {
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
        // Sealed-media envelopes (2026-12-14): the blob ids ride
        // outside the ciphertext so the relay can ACL them to the
        // recipient, and the client envelope id makes a retry the
        // same logical send. Names, types, keys and the caption stay
        // inside the ciphertext. Both keys are sent only when the
        // caller has them: the durable text queue (2026-12-15) passes
        // its id only when the server advertises the envelope
        // contract that knows it, so text envelopes keep their exact
        // shape against a server that knows neither field.
        if !attachmentIDs.isEmpty {
            body["attachmentIds"] = .array(attachmentIDs.prefix(4).map { .string($0) })
        }
        if let clientEnvelopeId { body["clientEnvelopeId"] = .string(clientEnvelopeId) }
        if let disappearingSeconds { body["disappearingSeconds"] = .number(Double(disappearingSeconds)) }
        return body
    }

    func postEnvelope(conversationID: String, body: [String: JSONValue]) async throws -> String? {
        // A prepared-envelope retry gets the same honesty as a fresh
        // send: never posted as the primary while another identity is
        // acting, and bound to the account that started the POST.
        try await requirePrimaryIdentity()
        guard let binding = await client.currentAccountBinding() else {
            throw APIError.unauthenticated
        }
        let response = try await client.authenticatedJSON(
            "POST", path: "/v1/conversations/\(conversationID)/e2ee/envelopes",
            body: .object(body), expectedAccount: binding
        )
        return response["envelopeId"]?.string ?? response["envelope"]?["id"]?.string ?? response["id"]?.string
    }

    /// Audit R13 disposition: the handshake transcript (initiator
    /// ephemeral + identity publics and the used prekey ids) is
    /// attached only while the session is being established — there
    /// was no prior session, or the prior session has no receiving
    /// chain yet (the responder has never replied, so it may not hold
    /// the handshake; this also keeps a retried first send working).
    /// Once both directions exist, the responder provably holds
    /// everything the handshake carried, and later initiator messages
    /// omit it: the relay no longer receives a per-message handshake
    /// transcript it does not need. Pure decision, unit-tested.
    static func shouldAttachHandshake(priorSession: E2EESession?) -> Bool {
        guard let priorSession else { return true }
        return priorSession.receivingChainKey == nil
    }

    /// Encrypted voice note (design section 6.5, audit R2): encrypt
    /// the audio under a fresh per-file key, upload the sealed blob
    /// through the ordinary attachment pipeline as an opaque
    /// application/octet-stream attachment (that pipeline stores and
    /// serves bytes; it does not transcode them, and the declared
    /// opaque type gives it nothing to process as audio), then send
    /// the file key + blob reference + duration + waveform inside a
    /// ratchet-encrypted message via sendText. The plaintext audio
    /// never leaves the device. Throws whatever sendText throws — in
    /// particular the key-change gate — and never falls back to the
    /// plaintext voice path.
    @discardableResult
    func sendVoiceNote(audio: Data, durationMs: Int, waveform: [Int], conversationID: String, remoteActorID: String) async throws -> String? {
        let (fileKey, sealed) = try E2EEFileCrypto.encrypt(audio)
        let prepared = PreparedMedia(
            id: UUID().uuidString, kind: .audio, data: sealed,
            mimeType: "application/octet-stream", filename: "voice-note.bin", altText: "Voice note"
        )
        let uploaded = try await GreenfieldMediaUploader(client: client).upload(prepared, progress: { _ in }, sessionCreated: { _, _ in })
        let payload = E2EEVoicePayload(
            attachmentID: uploaded.remoteID,
            url: uploaded.url?.absoluteString,
            fileKey: fileKey.base64EncodedString(),
            durationMs: durationMs,
            waveform: waveform
        )
        return try await sendText(payload.encodedText(), conversationID: conversationID, remoteActorID: remoteActorID)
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
        /// Find 168: the server's disappearing timer for this
        /// envelope, if any. Plumbed through so the read-signal
        /// decision can tell an ordinary envelope from one whose
        /// expiry that signal starts — never guessed from the
        /// conversation's current timer, which may have changed.
        var disappearingSeconds: Int? = nil
    }

    /// The result of one receive pass: the decrypted envelopes plus the
    /// server tombstones (envelope ids deleted for everyone, audit R5)
    /// the merge layer must apply to its local copies.
    struct ReceiveBatch: Sendable {
        var envelopes: [ReceivedEnvelope]
        var tombstonedEnvelopeIDs: [String]
    }

    /// Page the envelope list until caught up (audit R6): each page is
    /// requested with the previous page's nextCursor, all pages are
    /// merged, and the merged set is decrypted — so there is no fixed
    /// envelope ceiling. A hard page cap guards against a server that never
    /// stops returning a cursor; reaching it simply means the next
    /// receive pass continues where this one stopped. Delivered
    /// semantics stay server-driven (the server marks delivery).
    static let maxReceivePages = 200

    /// The paging loop as a pure, stub-able fold (audit R6): fetchPage
    /// is called with nil first, then with each page's nextCursor,
    /// until a page arrives with no nextCursor. Items accumulate in
    /// order; tombstones union across pages.
    static func collectPages(fetchPage: (String?) async throws -> E2EEEnvelopePage) async throws -> E2EEEnvelopePage {
        var merged = E2EEEnvelopePage(items: [], tombstonedEnvelopeIDs: [], nextCursor: nil)
        var cursor: String?
        var pages = 0
        while true {
            let page = try await fetchPage(cursor)
            merged.items.append(contentsOf: page.items)
            for id in page.tombstonedEnvelopeIDs where !merged.tombstonedEnvelopeIDs.contains(id) {
                merged.tombstonedEnvelopeIDs.append(id)
            }
            pages += 1
            guard let next = page.nextCursor, !next.isEmpty, pages < maxReceivePages else { break }
            cursor = next
        }
        return merged
    }

    /// Fetch envelopes and decrypt locally. Envelopes that fail decryption
    /// (tampered ciphertext, wrong keys) are dropped, never shown garbled —
    /// that failure is the integrity guarantee working (section 13).
    /// `coalesceGET: false` is a thread-load retry: it must not
    /// rejoin an envelope page GET that already hung once.
    func receive(conversationID: String, remoteActorID: String, coalesceGET: Bool = true) async throws -> ReceiveBatch {
        let page = try await Self.collectPages { cursor in
            var path = "/v1/conversations/\(conversationID)/e2ee/envelopes?limit=100"
            if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
                path += "&cursor=\(encoded)"
            }
            let value = try await client.authenticatedJSON("GET", path: path, coalesceGET: coalesceGET)
            return E2EEEnvelopePage.parse(from: value)
        }
        let items = page.items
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
                    // Audit R4: respond selects the SPK private key by
                    // the handshake's usedSignedPrekeyID; if that key
                    // has been rotated away past retention, respond
                    // throws and the envelope is dropped (decryption
                    // cannot succeed against the wrong key).
                    if var session = try? E2EESession.respond(myIdentity: identity, remoteIdentityKey: handshake.identityKey, ephemeralPublic: handshake.ephemeral, usedOneTimePrekeyID: handshake.oneTimePrekeyID, usedSignedPrekeyID: handshake.signedPrekeyID) {
                        if let opkID = handshake.oneTimePrekeyID { E2EEKeyStore.consumeOneTimePrekey(id: opkID) }
                        if let plain = try? session.decrypt(sealed) {
                            text = String(data: plain, encoding: .utf8)
                            E2EESessionStore.save(session, conversationID: conversationID, actorID: remoteActorID)
                        }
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
                identityKeyChanged: keyChanged,
                disappearingSeconds: item["disappearingSeconds"]?.int
            ))
        }
        return ReceiveBatch(envelopes: received, tombstonedEnvelopeIDs: page.tombstonedEnvelopeIDs)
    }

    /// Decode the handshake JSON carried in an envelope's ephemeralPublic
    /// field (see sendText). Returns nil for envelopes without one.
    static func parseHandshake(_ value: String?) -> (ephemeral: Data, identityKey: Data, oneTimePrekeyID: Int?, signedPrekeyID: Int?)? {
        guard let value, let data = Data(base64Encoded: value),
              let json = try? JSONDecoder().decode(JSONValue.self, from: data),
              let ephemeral = json["e"]?.string.flatMap({ Data(base64Encoded: $0) }),
              let identityKey = json["ik"]?.string.flatMap({ Data(base64Encoded: $0) }) else { return nil }
        return (ephemeral, identityKey, json["opk"]?.int, json["spk"]?.int)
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

/// Which bundle read ensureSession uses (audit R3). Pure decision so
/// the prekey economy is testable without a server: a one-time prekey
/// may be consumed only when there is something to establish with it —
/// a new session, or a first trust record. When both a session and a
/// trust record already exist, identity re-verification uses the
/// non-consuming peek read and consumes nothing.
enum E2EEBundleFetchStrategy: Equatable, Sendable {
    case peek
    case consuming

    static func strategy(hasSession: Bool, hasTrustRecord: Bool) -> E2EEBundleFetchStrategy {
        (hasSession && hasTrustRecord) ? .peek : .consuming
    }
}

/// One page of the envelope list (audit R6). The server contract adds
/// cursor + nextCursor to the list endpoint: a request carries the
/// previous page's nextCursor, and a nil nextCursor in the response
/// means the client is caught up.
struct E2EEEnvelopePage: Sendable {
    var items: [JSONValue]
    var tombstonedEnvelopeIDs: [String]
    var nextCursor: String?

    static func parse(from value: JSONValue) -> E2EEEnvelopePage {
        let tombstones = (value["tombstones"]?.array ?? []).compactMap { $0["envelopeId"]?.string }
        return E2EEEnvelopePage(
            items: value["items"]?.array ?? [],
            tombstonedEnvelopeIDs: tombstones,
            nextCursor: value["nextCursor"]?.string ?? value["next_cursor"]?.string
        )
    }
}

/// The payload of an encrypted voice note (design section 6.5, audit
/// R2), carried INSIDE a ratchet-encrypted message: the audio blob was
/// encrypted under a per-file random key (E2EEFileCrypto) and uploaded
/// as an opaque attachment; this payload carries the blob reference,
/// the file key, and the playback metadata. The prefix marker keeps a
/// voice payload unambiguous against ordinary user text.
struct E2EEVoicePayload: Codable, Sendable {
    var attachmentID: String
    var url: String?
    var fileKey: String // base64
    var durationMs: Int
    var waveform: [Int] // 0...100 samples, as recorded

    static let marker = "modula-e2ee-voice-v1:"

    func encodedText() -> String {
        guard let data = try? JSONEncoder().encode(self),
              let json = String(data: data, encoding: .utf8) else { return Self.marker }
        return Self.marker + json
    }

    static func decode(from text: String?) -> E2EEVoicePayload? {
        guard let text, text.hasPrefix(marker) else { return nil }
        let json = String(text.dropFirst(marker.count))
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(E2EEVoicePayload.self, from: data)
    }
}
