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

    static func record(conversationID: String, encryption: String?) {
        var all = states()
        if let encryption { all[conversationID] = encryption } else { all[conversationID] = nil }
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
    static func isTreatedAsEncrypted(serverEncryption: String?, localEnabled: Bool) -> Bool {
        localEnabled || (serverEncryption ?? "").lowercased() == "e2ee"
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
    func route(conversationID: String, remoteActorID: String?) -> E2EEComposerRoute {
        let treated = E2EERoutingRule.isTreatedAsEncrypted(
            serverEncryption: serverEncryption(conversationID),
            localEnabled: isEnabled(conversationID)
        )
        guard treated else { return .plaintext }
        guard let remoteActorID, !remoteActorID.isEmpty else { return .blocked }
        return .encrypted
    }

    @discardableResult
    func perform(text: String, conversationID: String, remoteActorID: String?, disappearingSeconds: Int?, plaintext: () async throws -> Void) async throws -> E2EEComposerRoute {
        try await performWithEnvelopeID(text: text, conversationID: conversationID, remoteActorID: remoteActorID, disappearingSeconds: disappearingSeconds, plaintext: plaintext).route
    }

    /// perform, additionally surfacing the created envelope's server
    /// id on the encrypted route (nil on the plaintext route, and nil
    /// when the relay response carried no id).
    func performWithEnvelopeID(text: String, conversationID: String, remoteActorID: String?, disappearingSeconds: Int?, plaintext: () async throws -> Void) async throws -> (route: E2EEComposerRoute, envelopeID: String?) {
        switch route(conversationID: conversationID, remoteActorID: remoteActorID) {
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

    /// Production wiring: enablement from E2EEEnabledStore, server
    /// state from E2EEServerEncryptionStore, encrypted sends through
    /// E2EEService (enrolment, session setup and the key-change gate
    /// all live inside its sendText).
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
