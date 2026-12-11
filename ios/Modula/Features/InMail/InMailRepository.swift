import Foundation

protocol InMailRepository: Sendable {
    func cached() async -> InMailPage?
    func clearMemory() async
    func threads(cursor: String?) async throws -> InMailPage
    func threads(cursor: String?, filter: InMailListFilter?) async throws -> InMailPage
    func thread(_ id: InMailThreadID) async throws -> (InMailThread, [InMailMessage])
    func send(_ draft: InMailDraft) async throws -> InMailThread
    func reply(thread: InMailThreadID, body: String, idempotencyKey: String) async throws -> InMailMessage
    func folders() async throws -> InMailFolderList
    func createFolder(name: String, parentId: InMailFolderID?, colour: String?) async throws -> InMailFolder
    func updateFolder(_ id: InMailFolderID, name: String?, parentId: InMailFolderParentChange, colour: String?) async throws -> InMailFolder
    func deleteFolder(_ id: InMailFolderID) async throws -> Int
    func move(thread id: InMailThreadID, to folder: InMailFolderFilter, category: InMailCategory?) async throws -> InMailThreadFolderState
    func setImportant(thread id: InMailThreadID, important: Bool) async throws -> Bool
    func markRead(thread id: InMailThreadID) async throws
    func markUnread(thread id: InMailThreadID, unread: Bool) async throws -> Bool

    /// The account's own Modula mailbox identity (A9). Nil when the
    /// account has no mail identity yet.
    func mailIdentity() async throws -> InMailMailIdentity?
}

extension InMailRepository {
    /// Unfiltered list — the plain inbox the server serves while the folders
    /// flag is off (no `?folder=` params, so no 403).
    func threads(cursor: String?) async throws -> InMailPage {
        try await threads(cursor: cursor, filter: nil)
    }

    /// Repositories with no in-memory page cache have nothing to clear.
    func clearMemory() async {}
}

extension APIError {
    /// The folders flag (`MODULA_MESSAGING_INMAIL_FOLDERS_ENABLED`) is off in
    /// production. Folder routes answer 403 CAPABILITY_DISABLED; the UI
    /// degrades to the unfiltered inbox instead of failing.
    var isFoldersDisabled: Bool { code == "CAPABILITY_DISABLED" }

    /// Any 403 CAPABILITY_DISABLED — a server feature flag is off
    /// (folders, mark-unread, …). The caller names the feature; the code
    /// alone does not say which one.
    var isCapabilityDisabled: Bool { code == "CAPABILITY_DISABLED" }

    /// 409 from the send-as path when the caller's mailbox has no usable
    /// credential (DESIGN.md §3): the UI says the mailbox isn't connected
    /// yet, and the server enqueues a credential-rotation repair job.
    /// Never a password hint, never a 500.
    var isMailboxCredentialUnavailable: Bool { code == "MAILBOX_CREDENTIAL_UNAVAILABLE" }
}

actor GreenfieldInMailRepository: InMailRepository {
    private let client: GreenfieldClient
    let capabilities: InMailBackendCapabilities
    private var memory: InMailPage?

    init(client: GreenfieldClient, capabilities: InMailBackendCapabilities = .production) {
        self.client = client
        self.capabilities = capabilities
    }

    func cached() async -> InMailPage? { memory }

    /// Account change: the cached first page belongs to the previous account
    /// (twin of the reels repository slot); a failed first refresh for the
    /// new account must not serve it.
    func clearMemory() async {
        memory = nil
    }

    func threads(cursor: String?, filter: InMailListFilter?) async throws -> InMailPage {
        guard capabilities.list else { throw APIError.unavailable("Couldn't load messages.") }
        let started = Date()
        let value: JSONValue = try await client.authenticatedJSON(
            "GET",
            path: InMailBackendCapabilities.Paths.inbox(cursor: cursor, filter: filter)
        )
        log(op: "list", id: nil, started: started)
        let page = InMailPayloadDecoder.page(from: value)
        if cursor == nil && filter == nil { memory = page }
        return page
    }

    func thread(_ id: InMailThreadID) async throws -> (InMailThread, [InMailMessage]) {
        guard capabilities.thread else { throw APIError.unavailable("Couldn't load messages.") }
        let started = Date()
        let value: JSONValue = try await client.authenticatedJSON(
            "GET",
            path: InMailBackendCapabilities.Paths.thread(id)
        )
        log(op: "thread", id: id, started: started)
        guard let thread = InMailPayloadDecoder.thread(value["thread"] ?? value) else {
            throw APIError.invalidResponse
        }
        return (thread, InMailPayloadDecoder.messages(from: value, viewerID: nil))
    }

    func send(_ draft: InMailDraft) async throws -> InMailThread {
        guard capabilities.send else { throw APIError.unavailable("Couldn't send message.") }
        let started = Date()
        // Internal: `to` is one handle string. Send-as (DESIGN.md §3):
        // `to`/`cc` are arrays of email addresses, ≤10 total, no BCC v1.
        // The array shape is the contract PR 4 will serve; the API answers
        // 409 MAILBOX_CREDENTIAL_UNAVAILABLE when the mailbox has no
        // usable credential.
        let body: JSONValue
        if draft.isExternal {
            body = .object([
                "to": .array(draft.parsedToEmails.map(JSONValue.string)),
                "cc": .array(draft.parsedCcEmails.map(JSONValue.string)),
                "subject": .string(draft.subject),
                "body": .string(draft.body)
            ])
        } else {
            body = .object([
                "to": .string(draft.toHandle),
                "subject": .string(draft.subject),
                "body": .string(draft.body)
            ])
        }
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: InMailBackendCapabilities.Paths.compose,
            body: body
        )
        log(op: "send", id: nil, started: started)
        if let thread = InMailPayloadDecoder.thread(value["thread"] ?? value) { return thread }
        throw APIError.invalidResponse
    }

    func reply(thread: InMailThreadID, body: String, idempotencyKey: String) async throws -> InMailMessage {
        guard capabilities.reply else { throw APIError.unavailable("Couldn't send message.") }
        let started = Date()
        // The key belongs to the reply attempt in the store, never to this
        // call: minting one here gave every retry a fresh key. The server
        // honours the key on the external reply path only today; the
        // internal path ignores it, so internal lost-response dedupe
        // depends on the separate, pending server prerequisite and is not
        // claimed here. The 401 retry inside `authenticated` reuses the
        // attempt's key too.
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: InMailBackendCapabilities.Paths.reply(thread),
            body: .object(["body": .string(body)]),
            idempotencyKey: idempotencyKey
        )
        log(op: "reply", id: thread, started: started)
        if let message = InMailPayloadDecoder.message(value["message"] ?? value, viewerID: nil) { return message }
        throw APIError.invalidResponse
    }

    func folders() async throws -> InMailFolderList {
        let started = Date()
        let value: JSONValue = try await client.authenticatedJSON(
            "GET",
            path: InMailBackendCapabilities.Paths.folders
        )
        log(op: "folders", id: nil, started: started)
        return InMailPayloadDecoder.folders(from: value)
    }

    func createFolder(name: String, parentId: InMailFolderID?, colour: String?) async throws -> InMailFolder {
        let started = Date()
        var fields: [String: JSONValue] = ["name": .string(name)]
        if let parentId { fields["parentId"] = .string(parentId) }
        if let colour { fields["colour"] = .string(colour) }
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: InMailBackendCapabilities.Paths.folders,
            body: .object(fields)
        )
        log(op: "folder.create", id: nil, started: started)
        guard let folder = InMailPayloadDecoder.folder(value["folder"] ?? value) else {
            throw APIError.invalidResponse
        }
        return folder
    }

    func updateFolder(_ id: InMailFolderID, name: String?, parentId: InMailFolderParentChange, colour: String?) async throws -> InMailFolder {
        let started = Date()
        // Only changed keys are sent: the server rejects unknown fields, and a
        // PATCH with nothing to update is a VALIDATION_FAILED. A missing
        // parentId means "unchanged"; an explicit null moves to top level.
        var fields: [String: JSONValue] = [:]
        if let name { fields["name"] = .string(name) }
        switch parentId {
        case .unchanged: break
        case .topLevel: fields["parentId"] = .null
        case .folder(let parent): fields["parentId"] = .string(parent)
        }
        if let colour { fields["colour"] = .string(colour) }
        let value: JSONValue = try await client.authenticatedJSON(
            "PATCH",
            path: InMailBackendCapabilities.Paths.folder(id),
            body: .object(fields)
        )
        log(op: "folder.update", id: id, started: started)
        guard let folder = InMailPayloadDecoder.folder(value["folder"] ?? value) else {
            throw APIError.invalidResponse
        }
        return folder
    }

    func deleteFolder(_ id: InMailFolderID) async throws -> Int {
        let started = Date()
        let value: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: InMailBackendCapabilities.Paths.folder(id)
        )
        log(op: "folder.delete", id: id, started: started)
        // Server: {deleted: true, movedToInbox: n} — threads move back to the
        // inbox, never deleted.
        return value["movedToInbox"]?.int ?? 0
    }

    func move(thread id: InMailThreadID, to folder: InMailFolderFilter, category: InMailCategory?) async throws -> InMailThreadFolderState {
        let started = Date()
        var fields: [String: JSONValue] = ["folder": .string(folder.queryValue)]
        if folder.isInbox, let category { fields["category"] = .string(category.rawValue) }
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: InMailBackendCapabilities.Paths.move(id),
            body: .object(fields)
        )
        log(op: "move", id: id, started: started)
        guard let state = InMailPayloadDecoder.folderState(from: value) else {
            throw APIError.invalidResponse
        }
        return state
    }

    func setImportant(thread id: InMailThreadID, important: Bool) async throws -> Bool {
        let started = Date()
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: InMailBackendCapabilities.Paths.important(id),
            body: .object(["important": .bool(important)])
        )
        log(op: "important", id: id, started: started)
        return value["important"]?.bool ?? important
    }

    /// A12: mark read for the caller only. Ungated server-side.
    func markRead(thread id: InMailThreadID) async throws {
        let started = Date()
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: InMailBackendCapabilities.Paths.read(id)
        )
        log(op: "read", id: id, started: started)
    }

    /// A12: mark unread for the caller only. The server answers
    /// CAPABILITY_DISABLED while MODULA_MESSAGING_MARK_UNREAD_ENABLED is
    /// off; the store turns that into honest copy instead of a silent
    /// no-op. Returns the server's `markedUnread` when present.
    func markUnread(thread id: InMailThreadID, unread: Bool) async throws -> Bool {
        let started = Date()
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: InMailBackendCapabilities.Paths.unread(id),
            body: .object(["unread": .bool(unread)])
        )
        log(op: "unread", id: id, started: started)
        return value["markedUnread"]?.bool ?? unread
    }

    func mailIdentity() async throws -> InMailMailIdentity? {
        let started = Date()
        let value: JSONValue
        do {
            value = try await client.authenticatedJSON(
                "GET",
                path: InMailBackendCapabilities.Paths.mailIdentity
            )
        } catch APIError.invalidResponse {
            // The endpoint answers `data: null` when the account has no
            // mail identity yet, and the envelope decoder reads a null
            // `data` as absent (`decodeEnvelope` throws invalidResponse).
            // Null here means "no mailbox", not a broken response — so a
            // missing identity is nil, while 401/403/5xx still throw.
            return nil
        }
        log(op: "mail-identity", id: nil, started: started)
        if value == .null { return nil }
        return InMailPayloadDecoder.mailIdentity(value)
    }

    private func log(op: String, id: String?, started: Date) {
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        if let id {
            ModulaLog.network.debug("in-mail \(op, privacy: .public) id=\(id, privacy: .public) \(ms, privacy: .public)ms")
        } else {
            ModulaLog.network.debug("in-mail \(op, privacy: .public) \(ms, privacy: .public)ms")
        }
    }
}
