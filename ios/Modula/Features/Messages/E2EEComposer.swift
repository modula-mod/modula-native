import Foundation

/// P14 composer swap — the enablement signal and the send-routing seam.
///
/// Where "E2EE is on for a conversation" lives now that either
/// participant can switch a direct chat between encrypted and
/// standard (server #536): the server's per-conversation encryption
/// value is authoritative whenever a FRESH conversation DTO (or a
/// switch response, or the latest durable switch event) carries a
/// recognised one. That answer overwrites both on-device records —
/// the persisted server record and the local enablement record — so
/// a chat the other person switched to standard is standard here
/// too, and a trapped chat really is recoverable. The on-device
/// records only answer when no recognised server value is in hand
/// (an omitted field, an older server, offline), and then they fail
/// closed: either record saying encrypted is enough. A cached or
/// archived DTO is not a fresh answer and never overwrites them;
/// MessagingStore adjusts those payloads from the records instead,
/// so a warm cache written before a switch on this iPhone cannot
/// undo it. The records live in the Keychain alongside the other
/// E2EE stores and are destroyed by the same account reset funnel
/// (E2EEKeyStore.purgeAll), so they never outlive the account's
/// keys, sessions or trust records.

/// The two modes a direct chat can be in, in the words the chat
/// shows. The wire values are the server's; "plaintext" is never
/// shown to a person, who chose "standard".
enum E2EEChatMode: String, Equatable, Sendable {
    case encrypted = "e2ee"
    case standard = "plaintext"

    init?(serverValue: String?) {
        guard let value = serverValue?.lowercased(), let mode = E2EEChatMode(rawValue: value) else { return nil }
        self = mode
    }

    var label: String { self == .encrypted ? "Encrypted" : "Standard" }
    var symbol: String { self == .encrypted ? "lock.fill" : "lock.open" }
    var opposite: E2EEChatMode { self == .encrypted ? .standard : .encrypted }
}

/// One durable switch from GET /v1/conversations/:id/e2ee/events:
/// who switched the chat, to what, and when. Rendered as the
/// in-thread system row, so a switch is visible to the other
/// participant whether they were connected at the time or not.
struct E2EEEncryptionEvent: Identifiable, Equatable, Sendable {
    let eventID: String
    let conversationID: ConversationID
    let mode: E2EEChatMode
    let actorID: String
    let at: Date

    var id: String { eventID }

    /// The system-row words. The actor is named only when this phone
    /// really knows who the actor id is; an unknown id is never
    /// dressed up as the other person.
    func text(ownActorIDs: Set<String>, participants: [ConversationParticipant]) -> String {
        let who: String
        if ownActorIDs.contains(actorID) {
            who = "You"
        } else if let person = participants.first(where: { $0.id == actorID }),
                  !person.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            who = person.displayName
        } else {
            who = "Someone in this chat"
        }
        return "\(who) switched this chat to \(mode.label.lowercased())."
    }
}

/// Which mode a chat was in at one moment, from its durable switch
/// events. Every real switch writes one event and an idempotent
/// call writes none, so the mode before the first loaded event is
/// that event's opposite — unless the server's latest-100 bound may
/// have cut earlier switches off, in which case moments before the
/// first loaded event are honestly unknown rather than guessed.
enum E2EEEncryptionTimeline {
    static let serverEventLimit = 100

    static func mode(at date: Date, events: [E2EEEncryptionEvent]) -> E2EEChatMode? {
        let ordered = events.sorted { ($0.at, $0.eventID) < ($1.at, $1.eventID) }
        guard let first = ordered.first else { return nil }
        if date < first.at {
            return ordered.count >= serverEventLimit ? nil : first.mode.opposite
        }
        return ordered.last(where: { $0.at <= date })?.mode
    }
}

/// Where durable switch rows sit among the loaded messages: before
/// the first message sent after the switch, trailing when the
/// switch is the newest thing in the chat, and held back while
/// older history that would place them is still unloaded (the same
/// placement call history uses).
enum E2EEEncryptionEventPlacement {
    struct Slots: Equatable {
        var before: [String: [E2EEEncryptionEvent]] = [:]
        var trailing: [E2EEEncryptionEvent] = []
    }

    static func place(events: [E2EEEncryptionEvent],
                      messages: [(id: String, sentAt: Date)],
                      hasOlder: Bool) -> Slots {
        var slots = Slots()
        let ordered = events.sorted { ($0.at, $0.eventID) < ($1.at, $1.eventID) }
        guard let first = messages.first else {
            slots.trailing = hasOlder ? [] : ordered
            return slots
        }
        var index = 0
        for event in ordered {
            if event.at < first.sentAt && hasOlder { continue }
            while index < messages.count && messages[index].sentAt <= event.at { index += 1 }
            if index < messages.count {
                slots.before[messages[index].id, default: []].append(event)
            } else {
                slots.trailing.append(event)
            }
        }
        return slots
    }
}

/// The exact words around a mode switch, in one pure place so the
/// thread menu, the encryption info screen and the tests can never
/// drift apart on what a switch does.
enum E2EEChatModeSwitchCopy {
    static let unavailable =
        "Switching this chat between encrypted and standard isn't available on this server yet."
    static let encryptedUnavailable =
        "Encrypted messaging isn't available on this server right now. This chat stays standard."
    static let switching =
        "This chat's encryption is changing, so nothing was sent. Try again in a moment."

    /// Switching to standard is explicit and informed, never a bare
    /// toggle: what new messages become, what old ones stay, who
    /// sees it, and what happens to encrypted words still queued on
    /// this iPhone.
    static func standardConfirmation(remoteName: String?, queuedCount: Int) -> String {
        let name = (remoteName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let person = name.isEmpty ? "the other person" : name
        var text = "New messages in this chat will be standard, not end-to-end encrypted, so modula's servers will handle them in readable form. Messages already sent encrypted stay encrypted. \(person) will see a note in the chat that you switched it."
        if queuedCount > 0 {
            text += queuedCount == 1
                ? " The encrypted message still kept on this iPhone will not be sent as standard unless you choose that for it."
                : " The \(queuedCount) encrypted messages still kept on this iPhone will not be sent as standard unless you choose that for each one."
        }
        return text
    }

    static func queuedChoice(preparedEnvelope: Bool) -> String {
        var text = "This message was written while the chat was encrypted, and the chat is standard now. It is kept on this iPhone and has not been sent as standard. Keep it queued until the chat is encrypted again, send it as a standard message, or delete it."
        if preparedEnvelope {
            text += " Its encrypted attempt may already have reached modula if the reply was lost, so sending it as standard could deliver it twice."
        }
        return text
    }
}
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
        apply([conversationID: enabled])
    }

    /// One Keychain read and write for a whole adopted page, never
    /// one per conversation.
    static func apply(_ values: [String: Bool]) {
        guard !values.isEmpty else { return }
        var all = enabledConversationIDs()
        for (id, enabled) in values {
            if enabled { all.insert(id) } else { all.remove(id) }
        }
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

    /// A recognised fresh server value replaces the record outright,
    /// standard included: encryption is a per-chat choice now, not a
    /// one-way door, and a sticky "e2ee" would trap a chat the other
    /// participant switched back. An omitted or unrecognised value
    /// changes nothing, so a payload without the field can never
    /// erase what this phone last heard from the server. Pure, so
    /// both halves are unit-tested. Callers must only pass fresh
    /// server answers here; caches are adjusted FROM this record.
    static func merged(existing: String?, incoming: String?) -> String? {
        E2EEChatMode(serverValue: incoming)?.rawValue ?? existing
    }

    static func record(conversationID: String, encryption: String?) {
        recordAll([conversationID: encryption])
    }

    /// One Keychain read and write for a whole adopted page.
    static func recordAll(_ values: [String: String?]) {
        let recognised = values.filter { E2EEChatMode(serverValue: $0.value) != nil }
        guard !recognised.isEmpty else { return }
        var all = states()
        for (id, encryption) in recognised {
            all[id] = merged(existing: all[id], incoming: encryption)
        }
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

/// The routing rule as one pure decision, so the composer router,
/// the voice-note path, the receive merge and the tests all apply
/// exactly the same rule. A recognised server value in hand is
/// authoritative over the on-device records, in both directions;
/// only when there is none do the records answer, and then either
/// one saying encrypted fails closed.
enum E2EERoutingRule {
    static func isE2EE(_ value: String?) -> Bool {
        E2EEChatMode(serverValue: value) == .encrypted
    }

    /// The records-only rule, for callers with no live Conversation
    /// in hand: the persisted server record and the local record
    /// fail closed together, because a local record from an enable
    /// whose refresh never landed can be newer than a persisted
    /// standard. A fresh standard DTO clears the local record, so
    /// this cannot re-trap a chat the server has answered for.
    static func isTreatedAsEncrypted(serverEncryption: String?, localEnabled: Bool) -> Bool {
        localEnabled || isE2EE(serverEncryption)
    }

    /// The full rule every live send uses. The live Conversation
    /// value wins when it is recognised — MessagingStore only lets a
    /// fresh DTO, a switch response or the latest switch event put a
    /// value there unadjusted, and adjusts cached payloads from the
    /// records, so "live" is never a stale cache undoing a switch.
    /// With no live value, the persisted server record and the local
    /// enablement record fail closed together: a local record from
    /// an enable whose refresh never landed must not be read as
    /// standard just because the persisted record is older.
    static func isTreatedAsEncrypted(
        liveServerEncryption: String?,
        persistedServerEncryption: String?,
        localEnabled: Bool
    ) -> Bool {
        if let mode = E2EEChatMode(serverValue: liveServerEncryption) { return mode == .encrypted }
        return localEnabled || isE2EE(persistedServerEncryption)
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
/// is off for the conversation (per E2EERoutingRule)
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
    case senderKeysMissing
    case trustChanged
    case offline
    case server(status: Int, code: String)
    case actingIdentity
    case invalidParticipant
    case routeUnavailable
    case modeChanged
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
            case .chatModeChanged: return .modeChanged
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
                // Server #536's named refusals are waiting states
                // with a person and a next step, never bare codes.
                switch code {
                case "E2EE_RECIPIENT_KEYS_MISSING", "E2EE_DEVICE_KEYS_NOT_FOUND":
                    return .recipientNotEnrolled
                case "E2EE_SENDER_KEYS_MISSING":
                    return .senderKeysMissing
                default:
                    return .server(status: status, code: sanitisedCode(code))
                }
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
    /// `standardRecoveryAvailable` is only true for a direct chat that
    /// is treated as encrypted right now on a server with the mode
    /// switch: a chat trapped encrypted before the other person ever
    /// enrolled a device must be pointed at the explicit way out the
    /// UI already offers, never left with Retry as its only door and
    /// never downgraded by modula itself. A switch that was refused
    /// (the chat is still standard) and a server without the switch
    /// pass false, so the copy never promises a control that is not
    /// there.
    static func message(for error: Error, recipientName: String?, queued: Bool, sendContext: Bool = true, standardRecoveryAvailable: Bool = false) -> String {
        let name = (recipientName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let person = name.isEmpty ? "the other person" : name
        let kept = queued
            ? "Your message is kept on this iPhone and was not sent plain. Tap Retry to check again."
            : (sendContext ? "Nothing was sent plain." : "Nothing was changed.")
        switch classify(error) {
        case .recipientNotEnrolled:
            let waiting = "Waiting for \(person) to set up encrypted messaging. They have no encrypted device yet, and need to open modula once on their phone. \(kept)"
            return standardRecoveryAvailable
                ? waiting + " If you need to message here now, you can switch this chat to standard yourself from the chat menu or Encryption — modula will not do that for you."
                : waiting
        case .senderKeysMissing:
            return "This iPhone's encryption keys are not on modula's server yet. Try again to set them up. \(kept)"
        case .trustChanged:
            return "Sending is paused until you accept the new security code. Open the encryption info for this chat to review it. \(kept)"
        case .offline:
            return "You appear to be offline, so encrypted messaging could not continue. \(kept)"
        case .server(let status, let code):
            return "modula's server refused the request (\(status) \(code)). \(kept)"
        case .actingIdentity:
            return "Encrypted messaging is only available as yourself, not while acting as another identity. Switch back to yourself, then retry. \(kept)"
        case .modeChanged:
            return "This chat's encryption changed, so the message was not sent in the wrong mode. \(kept)"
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
