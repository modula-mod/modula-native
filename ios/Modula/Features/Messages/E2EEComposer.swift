import Foundation

/// P14 composer swap — the enablement signal and the send-routing seam.
///
/// Where "E2EE is on for a conversation" lives after the audit R1 fix:
/// TWO signals, and either one is enough. (1) The server's
/// per-conversation encryption value, now surfaced in the conversation
/// DTO (Conversation.encryption) and recorded by MessagingStore into
/// E2EEServerEncryptionStore whenever a conversation payload is
/// adopted. (2) The local E2EEEnabledStore Keychain record, written at
/// the moment the user turns encryption on in the encryption info
/// screen — after the server enable call has succeeded.
///
/// Routing rule (audit R1): a conversation is treated as encrypted if
/// EITHER the server state or the local enablement record says so.
/// Plaintext sending is allowed only when both say off. If the server
/// says e2ee but this device has no local record or session material,
/// the encrypted path is still taken: E2EEService establishes the
/// session from server state, or the send fails with honest copy —
/// it never falls back to plaintext. The records live in the Keychain
/// alongside the other E2EE stores and are destroyed by the same
/// account reset funnel (E2EEKeyStore.purgeAll), so they never outlive
/// the account's keys, sessions or trust records.
enum E2EEEnabledStore {
    private static let namespace = "e2ee.enabled.v1"

    static func enabledConversationIDs() -> Set<String> {
        guard let data = try? KeychainStore(namespace: namespace).load(),
              let decoded = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(decoded)
    }

    static func isEnabled(conversationID: String) -> Bool {
        enabledConversationIDs().contains(conversationID)
    }

    static func setEnabled(_ enabled: Bool, conversationID: String) {
        var all = enabledConversationIDs()
        if enabled { all.insert(conversationID) } else { all.remove(conversationID) }
        guard let data = try? JSONEncoder().encode(Array(all).sorted()) else { return }
        try? KeychainStore(namespace: namespace).save(data)
    }

    static func purgeAll() {
        try? KeychainStore(namespace: namespace).clear()
    }
}

/// The server-surfaced encryption state per conversation (audit R1),
/// recorded by MessagingStore from Conversation.encryption whenever a
/// conversation payload is adopted, and read by the routing rule.
/// Persisted in the Keychain so the rule still holds offline and
/// across relaunches: a reinstall loses this record AND the local
/// enablement record, but the server state is re-fetched with the
/// conversation list before any send can happen, so the rule is
/// re-established from the server on first load.
enum E2EEServerEncryptionStore {
    private static let namespace = "e2ee.serverEncryption.v1"

    static func states() -> [String: String] {
        guard let data = try? KeychainStore(namespace: namespace).load(),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return decoded
    }

    static func encryption(for conversationID: String) -> String? {
        states()[conversationID]
    }

    /// Encryption is sticky on this iPhone. There is no disable route,
    /// and a cache, pagination or older-server payload that omits the
    /// field (or still carries a pre-enable value) must never erase a
    /// known "e2ee" record and reopen the plaintext route. Pure, so
    /// the no-downgrade rule is unit-tested.
    static func merged(existing: String?, incoming: String?) -> String? {
        if E2EERoutingRule.isE2EE(existing) || E2EERoutingRule.isE2EE(incoming) {
            return "e2ee"
        }
        return incoming
    }

    static func record(conversationID: String, encryption: String?) {
        var all = states()
        all[conversationID] = merged(existing: all[conversationID], incoming: encryption)
        guard let data = try? JSONEncoder().encode(all) else { return }
        try? KeychainStore(namespace: namespace).save(data)
    }

    static func purgeAll() {
        try? KeychainStore(namespace: namespace).clear()
    }
}

/// Envelope ids of control envelopes (edit / delete / reaction) the
/// merge layer has already applied, per conversation (audit R5).
/// Receive re-delivers every envelope on every pass, and control
/// application is not idempotent (a reaction would count twice), so
/// applied ids are persisted in the Keychain alongside the other
/// E2EE stores and purged by the same account reset funnel. Bounded:
/// only the most recent 500 ids per conversation are kept — control
/// envelopes older than that have long since been applied and their
/// targets are settled.
enum E2EEAppliedControlStore {
    private static let namespace = "e2ee.appliedControl.v1"
    private static let maxPerConversation = 500

    static func all() -> [String: [String]] {
        guard let data = try? KeychainStore(namespace: namespace).load(),
              let decoded = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [:] }
        return decoded
    }

    static func appliedEnvelopeIDs(conversationID: String) -> Set<String> {
        Set(all()[conversationID] ?? [])
    }

    static func recordApplied(_ envelopeIDs: [String], conversationID: String) {
        var all = all()
        var existing = all[conversationID] ?? []
        for id in envelopeIDs where !existing.contains(id) { existing.append(id) }
        if existing.count > maxPerConversation { existing = Array(existing.suffix(maxPerConversation)) }
        all[conversationID] = existing
        guard let data = try? JSONEncoder().encode(all) else { return }
        try? KeychainStore(namespace: namespace).save(data)
    }

    static func purgeAll() {
        try? KeychainStore(namespace: namespace).clear()
    }
}

/// The audit R1 routing rule as one pure decision, so the composer
/// router, the voice-note path, the receive merge and the tests all
/// apply exactly the same rule: treated as encrypted when the server
/// state is "e2ee" OR the local enablement record is on; plaintext is
/// allowed only when both say off.
enum E2EERoutingRule {
    static func isE2EE(_ value: String?) -> Bool {
        (value ?? "").lowercased() == "e2ee"
    }

    static func isTreatedAsEncrypted(serverEncryption: String?, localEnabled: Bool) -> Bool {
        localEnabled || isE2EE(serverEncryption)
    }

    /// The full rule every live send uses (chat P0, 2026-12-15): the
    /// live Conversation value, the persisted server record and the
    /// local enablement record are ORed, never ranked. Ranking them
    /// was the divergence: the store could see live "e2ee" from a
    /// cache or pagination path that had not persisted it while the
    /// composer router, reading only the persisted record, still
    /// answered plaintext — and a stale live value could hide a
    /// persisted "e2ee" the other way. Any signal saying encrypted
    /// wins; plaintext needs every signal off.
    static func isTreatedAsEncrypted(
        liveServerEncryption: String?,
        persistedServerEncryption: String?,
        localEnabled: Bool
    ) -> Bool {
        localEnabled || isE2EE(liveServerEncryption) || isE2EE(persistedServerEncryption)
    }

    static func plaintextAllowed(serverEncryption: String?, localEnabled: Bool) -> Bool {
        !isTreatedAsEncrypted(serverEncryption: serverEncryption, localEnabled: localEnabled)
    }
}

/// Which transport a composer send takes.
enum E2EEComposerRoute: Equatable, Sendable {
    case plaintext
    case encrypted
    /// Treated as encrypted, but there is no single remote to encrypt
    /// to. A hard stop, never plaintext (2026-12-14 audit: the router
    /// used to answer plaintext when the remote was nil, so an
    /// encrypted chat whose participant had not loaded, or a group
    /// carrying an encryption record, sent in the clear).
    case blocked
}

/// The thinnest seam that makes the composer's routing decision
/// testable: MessagingStore's send paths call `perform` with their
/// existing plaintext send as the `plaintext` closure. When encryption
/// is off for the conversation (both signals off, per E2EERoutingRule)
/// the closure runs exactly as before — same call, same ordering, same
/// optimistic UI and retry handling in the caller. When it is on, the
/// send goes through E2EEService (whose sendText honours the section
/// 5.4 key-change gate) and the plaintext closure never runs. An
/// encrypted send that fails — above all a blocked .changed trust
/// state, or a server-e2ee conversation this device cannot yet
/// establish a session for — throws out of `perform`; there is
/// deliberately no fallback to plaintext, because silently downgrading
/// an encrypted chat is the one failure this feature must never have.
@MainActor
struct E2EEComposerRouter {
    var isEnabled: @MainActor (String) -> Bool
    /// The server-surfaced encryption value for a conversation
    /// (Conversation.encryption, via E2EEServerEncryptionStore in
    /// production). Defaults to nil so older call sites and tests that
    /// predate the server field keep their local-only behaviour.
    var serverEncryption: @MainActor (String) -> String? = { _ in nil }
    /// Returns the server envelope id of the created envelope, when
    /// the service reports one, so the caller can key its local copy
    /// by it (own-message edit/delete depend on that mapping).
    var sendEncrypted: @MainActor (_ text: String, _ conversationID: String, _ remoteActorID: String, _ disappearingSeconds: Int?) async throws -> String?

    /// The treated-as-encrypted rule is asked FIRST. Enablement is a
    /// direct-chat-only signal (the server enable endpoint rejects
    /// everything else) and callers pass a nil remote for groups, but
    /// a missing remote in a chat either signal calls encrypted is a
    /// blocked send, not a plain one: which of the two records is
    /// wrong is not something the composer may guess with the user's
    /// words.
    func route(
        conversationID: String,
        remoteActorID: String?,
        liveServerEncryption: String? = nil
    ) -> E2EEComposerRoute {
        let treated = E2EERoutingRule.isTreatedAsEncrypted(
            liveServerEncryption: liveServerEncryption,
            persistedServerEncryption: serverEncryption(conversationID),
            localEnabled: isEnabled(conversationID)
        )
        guard treated else { return .plaintext }
        guard let remoteActorID, !remoteActorID.isEmpty else { return .blocked }
        return .encrypted
    }

    @discardableResult
    func perform(text: String, conversationID: String, remoteActorID: String?, disappearingSeconds: Int?, liveServerEncryption: String? = nil, plaintext: () async throws -> Void) async throws -> E2EEComposerRoute {
        try await performWithEnvelopeID(text: text, conversationID: conversationID, remoteActorID: remoteActorID, disappearingSeconds: disappearingSeconds, liveServerEncryption: liveServerEncryption, plaintext: plaintext).route
    }

    /// perform, additionally surfacing the created envelope's server
    /// id on the encrypted route (nil on the plaintext route, and nil
    /// when the relay response carried no id).
    func performWithEnvelopeID(text: String, conversationID: String, remoteActorID: String?, disappearingSeconds: Int?, liveServerEncryption: String? = nil, plaintext: () async throws -> Void) async throws -> (route: E2EEComposerRoute, envelopeID: String?) {
        switch route(conversationID: conversationID, remoteActorID: remoteActorID, liveServerEncryption: liveServerEncryption) {
        case .plaintext:
            try await plaintext()
            return (.plaintext, nil)
        case .blocked:
            throw E2EECryptoError.encryptedRouteUnavailable
        case .encrypted:
            guard let remoteActorID, !remoteActorID.isEmpty else {
                throw E2EECryptoError.encryptedRouteUnavailable
            }
            let envelopeID = try await sendEncrypted(text, conversationID, remoteActorID, disappearingSeconds)
            return (.encrypted, envelopeID)
        }
    }

    /// Production wiring: enablement from E2EEEnabledStore, persisted
    /// server state from E2EEServerEncryptionStore (callers pass the
    /// live Conversation value beside it), encrypted sends through
    /// E2EEService. Automatic own-device enrolment, the acting-
    /// identity refusal, session setup and the key-change gate all
    /// live inside its prepareText, so no caller can skip them.
    static func live(client: GreenfieldClient) -> E2EEComposerRouter {
        E2EEComposerRouter(
            isEnabled: { E2EEEnabledStore.isEnabled(conversationID: $0) },
            serverEncryption: { E2EEServerEncryptionStore.encryption(for: $0) },
            sendEncrypted: { text, conversationID, remoteActorID, disappearingSeconds in
                try await E2EEService(client: client).sendText(
                    text,
                    conversationID: conversationID,
                    remoteActorID: remoteActorID,
                    disappearingSeconds: disappearingSeconds
                )
            }
        )
    }
}

// MARK: - Chat P0 (2026-12-15): participant, failure and queue types

/// Exactly one non-self actor, or nothing. The server's
/// participants[].id is an actor id (the same namespace the key
/// server uses), while the composer's viewer id is an account id, so
/// self-exclusion needs the account's real actor ids — never the
/// account id and never participants.first. Duplicate rows for the
/// same actor collapse; a group, an empty list, a chat only with
/// your own identities, or more than one other actor all refuse.
enum E2EEParticipantResolver {
    static func remote(
        kind: ConversationKind,
        participants: [ConversationParticipant],
        ownActorIDs: Set<String>
    ) -> ConversationParticipant? {
        guard kind == .direct, !ownActorIDs.isEmpty else { return nil }
        var byID: [String: ConversationParticipant] = [:]
        for participant in participants {
            let id = participant.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !ownActorIDs.contains(id) else { continue }
            if byID[id] == nil { byID[id] = participant }
        }
        guard byID.count == 1 else { return nil }
        return byID.values.first
    }
}

/// One content-free classification for every encrypted-send failure,
/// so the thread can say what actually happened instead of collapsing
/// a recipient who never enrolled, a trust change, being offline and
/// a server refusal into "Couldn't send". Server codes are sanitised
/// to a short token; no message text, key material or response body
/// ever reaches the copy.
enum E2EEFailure: Equatable, Sendable {
    case recipientNotEnrolled
    case trustChanged
    case offline
    case server(status: Int, code: String)
    case actingIdentity
    case invalidParticipant
    case routeUnavailable
    case unverifiedKeys
    case accountMismatch
    case secureStorage
    case other

    static func classify(_ error: Error) -> E2EEFailure {
        if let crypto = error as? E2EECryptoError {
            switch crypto {
            case .recipientNotEnrolled: return .recipientNotEnrolled
            case .identityKeyChanged: return .trustChanged
            case .actingIdentityUnsupported: return .actingIdentity
            case .invalidParticipantSet: return .invalidParticipant
            case .encryptedRouteUnavailable: return .routeUnavailable
            case .invalidBundle, .invalidV2Handshake: return .unverifiedKeys
            case .enrolmentAccountMismatch: return .accountMismatch
            case .noSession, .decryptionFailed, .tooManySkippedKeys,
                 .signedPrekeyUnavailable, .kemPrekeyUnavailable:
                return .other
            }
        }
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut,
                 .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
                 .dataNotAllowed, .internationalRoamingOff:
                return .offline
            default:
                return .other
            }
        }
        if let api = error as? APIError {
            switch api {
            case .rejected(let status, let code),
                 .dependencyRejected(let status, let code, _),
                 .reasonRejected(let status, let code, _):
                return .server(status: status, code: sanitisedCode(code))
            case .routeNotFound:
                return .server(status: 404, code: "ROUTE_NOT_FOUND")
            case .secureStorage:
                return .secureStorage
            case .accountChanged:
                return .accountMismatch
            default:
                return .other
            }
        }
        return .other
    }

    static func sanitisedCode(_ raw: String) -> String {
        // A server code is a short upper-case token or it is not
        // shown at all: no spaces, no punctuation, no words smuggled
        // through an error field.
        guard !raw.isEmpty, raw.count <= 64,
              raw.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber || $0 == "_" || $0 == "-") })
        else { return "UNKNOWN" }
        return raw
    }

    /// `queued` is only true when the words really are in the durable
    /// Keychain queue; media and voice callers pass false and get the
    /// same reason without a promise this build cannot keep.
    static func message(for error: Error, recipientName: String?, queued: Bool, sendContext: Bool = true) -> String {
        let name = (recipientName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let person = name.isEmpty ? "the other person" : name
        let kept = queued
            ? "Your message is kept on this iPhone and was not sent plain. Tap Retry to check again."
            : (sendContext ? "Nothing was sent plain." : "Nothing was changed.")
        switch classify(error) {
        case .recipientNotEnrolled:
            return "Waiting for \(person) to set up encrypted messaging. They need to open modula once on their phone. \(kept)"
        case .trustChanged:
            return "Sending is paused until you accept the new security code. Open the encryption info for this chat to review it. \(kept)"
        case .offline:
            return "You appear to be offline, so encrypted messaging could not continue. \(kept)"
        case .server(let status, let code):
            return "modula's server refused the request (\(status) \(code)). \(kept)"
        case .actingIdentity:
            return "Encrypted messaging is only available as yourself, not while acting as another identity. Switch back to yourself, then retry. \(kept)"
        case .invalidParticipant:
            return "This encrypted chat does not have exactly one other person, so modula cannot choose who to encrypt to. \(kept)"
        case .routeUnavailable:
            return "This chat is encrypted, but modula can't reach the person to encrypt to right now. \(kept)"
        case .unverifiedKeys:
            return "\(person)'s encryption keys could not be verified, so nothing was encrypted to them. \(kept)"
        case .accountMismatch:
            return "The encryption keys on this iPhone belong to a different account, so they were not used. \(kept)"
        case .secureStorage:
            return "This iPhone could not store encryption data safely. Unlock this iPhone and try again."
        case .other:
            return "Encrypted messaging could not continue. \(kept)"
        }
    }
}

/// The account this iPhone's E2EE identity was enrolled under.
/// Written only after a successful enrolment POST; a mismatch stops
/// the old identity ever being uploaded under a new account if an
/// account-change purge was somehow missed.
struct E2EEEnrolmentRecord: Codable, Equatable, Sendable {
    var accountID: String
    var deviceID: String
    var identityPublicKey: String
}

enum E2EEEnrolmentStore {
    private static let namespace = "e2ee.enrolment.v1"

    static func load() -> E2EEEnrolmentRecord? {
        guard let data = try? KeychainStore(namespace: namespace).load(),
              let decoded = try? JSONDecoder().decode(E2EEEnrolmentRecord.self, from: data)
        else { return nil }
        return decoded
    }

    @discardableResult
    static func save(_ record: E2EEEnrolmentRecord) -> Bool {
        guard let data = try? JSONEncoder().encode(record) else { return false }
        return (try? KeychainStore(namespace: namespace).save(data)) != nil
    }

    static func purgeAll() {
        try? KeychainStore(namespace: namespace).clear()
    }
}

/// The signed-in account's real actor ids, cached in the Keychain so
/// participant resolution still works when the identities read is the
/// request that fails. Account-bound: another account's cache is
/// never returned.
struct E2EEOwnActors: Codable, Equatable, Sendable {
    var accountID: String
    var actorIDs: [String]
    var primaryActorID: String?
}

enum E2EEOwnActorStore {
    private static let namespace = "e2ee.ownActors.v1"

    static func load(accountID: String) -> E2EEOwnActors? {
        guard let data = try? KeychainStore(namespace: namespace).load(),
              let decoded = try? JSONDecoder().decode(E2EEOwnActors.self, from: data),
              decoded.accountID == accountID, !decoded.actorIDs.isEmpty
        else { return nil }
        return decoded
    }

    @discardableResult
    static func save(_ actors: E2EEOwnActors) -> Bool {
        guard let data = try? JSONEncoder().encode(actors) else { return false }
        return (try? KeychainStore(namespace: namespace).save(data)) != nil
    }

    static func purgeAll() {
        try? KeychainStore(namespace: namespace).clear()
    }
}

/// One encrypted text message kept durably on this iPhone.
///
/// Two states, and the distinction is the crypto safety rule:
/// - queuedBeforeEncryption: enrolment, participant resolution, the
///   recipient key read or the trust gate stopped the send before the
///   ratchet advanced. Retry re-checks everything and encrypts then.
/// - preparedEnvelope: the ratchet HAS advanced and the exact wire
///   body was persisted before the first POST. Retry posts that body
///   again and never re-encrypts, so a lost response cannot become a
///   different payload under the same clientEnvelopeId. The id rides
///   on the wire only when the server advertises the envelope
///   contract that knows it (the e2ee media capability); against an
///   older server the exact body is still reused, but only an explicit
///   retry ever re-posts it, because that server cannot deduplicate.
struct E2EEQueuedText: Codable, Identifiable, Equatable, Sendable {
    enum State: String, Codable, Sendable {
        case queuedBeforeEncryption
        case preparedEnvelope
    }

    /// A UUID. Also the clientEnvelopeId when the server knows one.
    let id: String
    let accountID: String
    let conversationID: ConversationID
    var remoteActorID: String
    var remoteName: String
    let text: String
    let replyID: String?
    let replySenderName: String?
    let replyBody: String?
    let replyDeleted: Bool
    let clientMessageId: String?
    let disappearingSeconds: Int?
    let createdAt: Date
    let viewerID: String
    let viewerHandle: String
    let viewerName: String
    var state: State
    var preparedEnvelope: [String: JSONValue]?
    /// The last content-free failure copy, so the thread still says
    /// why after a relaunch instead of showing a bare failed bubble.
    var lastFailure: String?

    var localMessageID: MessageID { "local-e2ee-queue-" + id }

    static func queueID(forLocalMessageID localID: MessageID) -> String? {
        let prefix = "local-e2ee-queue-"
        guard localID.hasPrefix(prefix) else { return nil }
        let id = String(localID.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }

    var replyTo: MessageReplyPreview? {
        replyID.map {
            MessageReplyPreview(id: $0, senderName: replySenderName ?? "",
                                body: replyBody ?? "", deleted: replyDeleted)
        }
    }

    var viewer: ConversationParticipant {
        ConversationParticipant(id: viewerID, handle: viewerHandle,
                                displayName: viewerName, avatarURL: nil)
    }

    func message(delivery: MessageDeliveryState = .failed) -> Message {
        Message(id: localMessageID, conversationID: conversationID, sender: viewer,
                body: .text(text), sentAt: createdAt, delivery: delivery, isOwn: true,
                localDraft: text, replyTo: replyTo, clientMessageId: clientMessageId)
    }
}

/// Keychain, when-unlocked-this-device-only, exactly like the grace
/// outbox: queued-before-encryption text is plaintext until the retry
/// encrypts it, so it never goes in UserDefaults or a disk cache.
/// Purged by the same account-reset funnel as the keys themselves.
enum E2EEQueuedTextStore {
    private static let namespace = "e2ee.queuedText.v1"
    static let maximumEntries = 200

    static func load(accountID: String) -> [E2EEQueuedText] {
        guard let data = try? KeychainStore(namespace: namespace).load(),
              let decoded = try? JSONDecoder().decode([E2EEQueuedText].self, from: data)
        else { return [] }
        return decoded.filter { $0.accountID == accountID }
            .sorted { $0.createdAt < $1.createdAt }
    }

    @discardableResult
    static func save(_ entries: [E2EEQueuedText]) -> Bool {
        if entries.isEmpty {
            return (try? KeychainStore(namespace: namespace).clear()) != nil
        }
        guard entries.count <= maximumEntries,
              let data = try? JSONEncoder().encode(entries) else { return false }
        return (try? KeychainStore(namespace: namespace).save(data)) != nil
    }

    static func purgeAll() {
        try? KeychainStore(namespace: namespace).clear()
    }
}
