import Foundation

/// P14 composer swap — the enablement signal and the send-routing seam.
///
/// Where "E2EE is on for a conversation" lives (grounded in the merged
/// #517 code, stated precisely because there is no richer signal): the
/// server keeps a per-conversation `encryption` column and flips it to
/// "e2ee" via POST /v1/conversations/:id/e2ee/enable
/// (E2EEService.enableEncryption), and the server flag
/// MODULA_E2EE_DMS_ENABLED only decides whether those routes exist at
/// all. Neither is surfaced back to the client: the conversation
/// payloads do not carry the `encryption` field and the messaging
/// capabilities payload has no e2ee entry, so the client cannot read
/// the server state back. The one enablement point that exists in the
/// merged client is the encryption info screen for a direct chat, so
/// enablement is recorded on this device at the moment the user turns
/// encryption on there — after the server enable call has succeeded —
/// and the composer honours that record. The record lives in the
/// Keychain alongside the other E2EE stores and is destroyed by the
/// same account reset funnel (E2EEKeyStore.purgeAll), so it never
/// outlives the account's keys, sessions or trust records.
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

/// Which transport a composer send takes.
enum E2EEComposerRoute: Equatable, Sendable {
    case plaintext
    case encrypted
}

/// The thinnest seam that makes the composer's routing decision
/// testable: MessagingStore's send paths call `perform` with their
/// existing plaintext send as the `plaintext` closure. When encryption
/// is off for the conversation the closure runs exactly as before —
/// same call, same ordering, same optimistic UI and retry handling in
/// the caller. When it is on, the send goes through E2EEService (whose
/// sendText honours the section 5.4 key-change gate) and the plaintext
/// closure never runs. An encrypted send that fails — above all a
/// blocked .changed trust state — throws out of `perform`; there is
/// deliberately no fallback to plaintext, because silently downgrading
/// an encrypted chat is the one failure this feature must never have.
@MainActor
struct E2EEComposerRouter {
    var isEnabled: @MainActor (String) -> Bool
    var sendEncrypted: @MainActor (_ text: String, _ conversationID: String, _ remoteActorID: String, _ disappearingSeconds: Int?) async throws -> Void

    /// Encrypted routing needs both the per-conversation enablement
    /// record and a single remote participant: enablement is a
    /// direct-chat-only signal (the server enable endpoint rejects
    /// everything else), and callers pass a nil remote for groups.
    func route(conversationID: String, remoteActorID: String?) -> E2EEComposerRoute {
        guard let remoteActorID, !remoteActorID.isEmpty, isEnabled(conversationID) else { return .plaintext }
        return .encrypted
    }

    @discardableResult
    func perform(text: String, conversationID: String, remoteActorID: String?, disappearingSeconds: Int?, plaintext: () async throws -> Void) async throws -> E2EEComposerRoute {
        switch route(conversationID: conversationID, remoteActorID: remoteActorID) {
        case .plaintext:
            try await plaintext()
            return .plaintext
        case .encrypted:
            guard let remoteActorID else {
                try await plaintext()
                return .plaintext
            }
            try await sendEncrypted(text, conversationID, remoteActorID, disappearingSeconds)
            return .encrypted
        }
    }

    /// Production wiring: enablement from E2EEEnabledStore, encrypted
    /// sends through E2EEService (enrolment, session setup and the
    /// key-change gate all live inside its sendText).
    static func live(client: GreenfieldClient) -> E2EEComposerRouter {
        E2EEComposerRouter(
            isEnabled: { E2EEEnabledStore.isEnabled(conversationID: $0) },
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
