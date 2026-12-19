import Foundation
import SwiftUI

typealias ConversationID = String
typealias MessageID = String

enum ConversationKind: String, Hashable, Sendable {
    case direct
    case group
    case request
    /// Tempo Chat (spec v1): a one-to-one chat with a lifetime; the
    /// record also carries expires_at, and the whole conversation is
    /// deleted for both parties when it passes.
    case tempo
    case unknown

    init(parsing raw: String?) {
        switch (raw ?? "").lowercased() {
        case "direct", "dm", "one_to_one", "1:1": self = .direct
        case "group": self = .group
        case "tempo", "temporary": self = .tempo
        case "request", "pending": self = .request
        default: self = .unknown
        }
    }
}

struct ConversationParticipant: Hashable, Sendable, Identifiable {
    let id: String
    let handle: String
    let displayName: String
    let avatarURL: URL?
    /// Company Pages affiliations (DESIGN §2.4): the messaging
    /// ParticipantDto carries only displayable rows (server-applied
    /// §2.3 rule); message headers render the badge only from this.
    var affiliations: [AffiliationByline] = []

    var initials: String {
        let parts = displayName.split(separator: " ")
        if parts.count >= 2 {
            return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
        }
        return String(displayName.prefix(2)).uppercased()
    }

    /// Identity routes resolve handles, not account ids (story-tap fault, 2026-12-13).
    var routeID: String { handle.isEmpty ? id : handle }

    var asAuthor: SocialAuthor {
        SocialAuthor(id: id, handle: handle, displayName: displayName, avatarURL: avatarURL, affiliations: affiliations)
    }
}

struct MessagePreview: Hashable, Sendable {
    let id: MessageID
    let body: String
    let sentAt: Date
    let senderID: String?
    var kind: MessageKind = .text
    /// "Photo", "3 photos", "PDF · report.pdf" when the last message
    /// carried attachments and the payload named them. Nil on older
    /// servers, where the inbox keeps its generic media words.
    var attachmentSummary: String? = nil
}

enum MessageDeliveryState: String, Hashable, Sendable {
    case sending
    case sent
    case failed
    case delivered
    case read
    case unknown

    init(parsing raw: String?) {
        switch (raw ?? "").lowercased() {
        case "sending", "pending": self = .sending
        case "sent": self = .sent
        case "failed": self = .failed
        case "delivered": self = .delivered
        case "read", "seen": self = .read
        default: self = .unknown
        }
    }
}

enum MessageBody: Hashable, Sendable {
    case text(String)
    case unsupported(String)

    var text: String {
        switch self {
        case .text(let value): value
        case .unsupported(let value): value
        }
    }
}

struct Conversation: Identifiable, Hashable, Sendable {
    let id: ConversationID
    let kind: ConversationKind
    let participants: [ConversationParticipant]
    var lastMessage: MessagePreview?
    let unreadCount: Int
    var updatedAt: Date
    let titleOverride: String?
    var isMuted = false
    var isArchived = false
    var group: ConversationGroupSummary? = nil
    /// Manually marked unread by me (`markUnread` capability). Never moves read receipts.
    var markedUnread = false
    /// Messaging features 4 (all optional; nil / defaults on older servers).
    var serverPinnedAt: Date? = nil
    var serverPinned = false
    var notificationLevel: String? = nil
    var disappearingTtlSeconds: Int? = nil
    /// Shared chat theme preset id (`chatThemes`); nil = default.
    var theme: String? = nil
    /// Tempo Chat (spec v1): the moment the whole conversation is
    /// deleted for both parties, when the server carries kind=tempo.
    /// Nil on every other kind — and nil on a tempo DTO that omitted
    /// it, where no timer is drawn rather than a fake one invented.
    var tempoExpiresAt: Date? = nil
    /// The lifetime the chat was created with (the spec's 1h / 3h /
    /// 24h, in seconds) when the server says; drives the countdown
    /// ring's fraction. Nil = the ring shows the marker only.
    var tempoLifetimeSeconds: Int? = nil
    /// Actor id of whoever asked to keep this chat, while a keep
    /// request is outstanding; nil otherwise.
    var tempoKeepRequestedBy: String? = nil
    /// Server-surfaced per-conversation encryption state: "e2ee" or
    /// "plaintext". A recognised value from a fresh DTO is
    /// authoritative over the on-device records in both directions
    /// (either participant can switch a direct chat); nil on older
    /// servers leaves the records to answer, fail closed. Cached
    /// payloads are adjusted from the records by MessagingStore
    /// before they reach this list.
    var encryption: String? = nil

    var title: String {
        if let titleOverride, !titleOverride.isEmpty { return titleOverride }
        if let group, !group.title.isEmpty { return group.title }
        let names = participants.map(\.displayName).filter { !$0.isEmpty }
        if names.isEmpty { return "Conversation" }
        return names.joined(separator: ", ")
    }

    var handleLabel: String? {
        participants.first.flatMap { $0.handle.isEmpty ? nil : "@\($0.handle)" }
    }

    var isUnread: Bool { unreadCount > 0 || markedUnread }
}

/// Who a conversation header shows. The conversation record's first
/// participant when the record is loaded; otherwise the newest
/// incoming message's sender — a thread's own messages always know
/// who has been writing, even when the conversation was opened by
/// route before the inbox page carrying its record arrived, which
/// left the header on the "?" avatar and the "Conversation" fallback
/// while the chat list showed the real name and photo (B5).
/// `messages` are in chronological order, as `MessagingStore`
/// returns them.
enum ConversationHeaderPeer {
    static func resolve(record: Conversation?, messages: [Message]) -> ConversationParticipant? {
        if let record, let peer = record.participants.first { return peer }
        return messages.last(where: { !$0.isOwn })?.sender
    }
}

struct Message: Identifiable, Hashable, Sendable {
    let id: MessageID
    let conversationID: ConversationID
    let sender: ConversationParticipant
    let body: MessageBody
    let sentAt: Date
    var delivery: MessageDeliveryState
    let isOwn: Bool
    var localDraft: String?
    var reactions: [MessageReaction] = []
    var replyTo: MessageReplyPreview? = nil
    var editedAt: Date? = nil
    var isDeleted = false
    var kind: MessageKind = .text
    var attachments: [MessageAttachment] = []
    var mentions: [MessageMention] = []
    var clientMessageId: String? = nil
    /// Forwarded with attribution; `forwardedName == nil` + `isForwarded` = hidden by a block.
    var isForwarded = false
    var forwardedName: String? = nil
    /// Disappearing timer at send time; dropped locally once passed.
    var expiresAt: Date? = nil

    var previewText: String {
        if kind == .voice { return body.text.isEmpty ? "Voice note" : body.text }
        if !attachments.isEmpty {
            let label = ChatMediaPreview.label(attachments: attachments)
            return body.text.isEmpty ? label : "\(label) · \(body.text)"
        }
        return body.text
    }

    var voiceAttachment: MessageAttachment? { attachments.first(where: { $0.kind == .audio }) }
}

struct MessageDraft: Hashable, Sendable {
    var conversationID: ConversationID
    var text: String
    var replyToID: MessageID? = nil
    var kind: MessageKind = .text
    var clientMessageId: String? = nil
    var attachments: [MessageDraftAttachment] = []
}

struct ConversationPage: Sendable, Equatable {
    var items: [Conversation]
    var nextCursor: String?
    var hasMore: Bool
}

struct MessagePage: Sendable, Equatable {
    var items: [Message]
    var nextCursor: String?
    var hasMore: Bool
}

struct MessageRequest: Identifiable, Hashable, Sendable {
    let id: String
    let conversationID: ConversationID?
    let sender: ConversationParticipant
    let preview: String
    let createdAt: Date
    var kind: ConversationKind = .request
    var group: ConversationGroupSummary? = nil
}

enum MessagingLoadState: Equatable, Sendable {
    case idle
    case loading
    case refreshing
    case loaded
    case failed(String)
}

struct MessagingBackendCapabilities: Sendable, Equatable {
    var listConversations = false
    var listMessages = false
    var send = false
    /// `POST /v1/conversations` {handle, text?} — start (or reuse) a 1:1 chat.
    var startConversation = false
    var markRead = false
    var messageRequests = false
    var acceptRequest = false
    var declineRequest = false
    var unreadSummary = false
    var readReceipts = false
    var presence = false
    var typing = false
    var attachments = false
    var reply = false
    var edit = false
    var deleteOwn = false
    var report = false
    var mute = false
    var archive = false
    var realtime = false
    /// Client-side quote reply: quotes the message into the text (no reply-to field on the send route).
    var quoteReply = true
    /// Messaging v2 (`PUT /v1/conversations/:id/messages/:messageId/reactions`). Probed at runtime.
    var reactions = false
    /// `POST /v1/profiles/:id/block` (live).
    var block = false

    // MARK: Messaging v3 (migration 089). All default off so production without 089 stays honest.
    var groups = false
    var maxGroupMembers = 0
    var mentions = false
    var voiceNotes = false
    var voiceNoteMaxMs = 0
    var voiceNoteMimeTypes: [String] = []
    /// Photo and video in media messages, as the server reports it.
    /// The native pipeline landed 2026-12-14; before that this was
    /// forced off so no tray could offer a dead tile.
    var photoVideo = false
    var maxAttachmentsPerMessage = 0
    /// Files (audio, PDF, documents) in media messages. Off until the
    /// server advertises them; the mime list and byte cap are the
    /// server's own, empty and zero when it sends neither.
    var files = false
    var attachmentMimeTypes: [String] = []
    var attachmentMaxBytesByKind: [String: Int] = [:]
    /// Encrypted media: sealed blobs referenced from E2EE envelopes.
    /// Off unless the e2ee capability block says media, so an encrypted
    /// chat never falls back to the plain pipeline.
    var e2eeMedia = false
    /// The e2ee block's own enabled flag. Switching back to standard
    /// and reading switch history answer even when this is false, so
    /// it is kept apart from modeSwitch below.
    var e2eeEnabled = false
    /// `e2ee.modeSwitch` (server #536): key-guarded enable, explicit
    /// disable and the durable switch history. Absent on an older
    /// server, where no switch control is offered at all — a one-way
    /// enable there could trap the chat.
    var e2eeModeSwitch = false
    var e2eeMaxBlobBytes = 0
    var e2eeMaxAttachmentsPerMessage = 0
    var reactionDetails = false
    var groupReadReceipts = false
    var historySearch = false
    var presenceOnlineWindowMs = 0
    var privacyControls = false
    var idempotentSend = false
    var notificationReply = false
    var notificationMarkRead = false
    var realtimeSocketPath: String? = nil
    var realtimeHeartbeatMs = 0
    var realtimeSingleInstance = false
    /// 1:1 voice/video calls (`calls` block, migration 090). Off unless the server says enabled.
    var calls: CallsCapabilities = .disabled
    /// `POST /v1/conversations/:id/unread` (migration 092). Off unless the server says so.
    var markUnread = false
    /// Live comment updates over this socket (`liveComments.enabled`). Off unless advertised.
    var liveComments: LiveCommentsCapability = .disabled
    /// Messaging features 4 (migration 093). Every block off unless `enabled: true`.
    var features4 = MessagingFeatures4()

    /// Live on api.modula.digital since backend migration 075_greenfield_messaging.
    static let production = MessagingBackendCapabilities(
        listConversations: true,
        listMessages: true,
        send: true,
        startConversation: true,
        markRead: true,
        messageRequests: true,
        acceptRequest: true,
        declineRequest: true,
        unreadSummary: true,
        readReceipts: true
    )

    enum Paths {
        static func conversations(cursor: String?) -> String {
            var path = "/v1/conversations?limit=30"
            if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                path += "&cursor=\(encoded)"
            }
            return path
        }

        static func messages(conversationID: String, cursor: String?) -> String {
            var path = "/v1/conversations/\(escape(conversationID))/messages?limit=40"
            if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                path += "&cursor=\(encoded)"
            }
            return path
        }

        static func send(conversationID: String) -> String {
            "/v1/conversations/\(escape(conversationID))/messages"
        }

        static func read(conversationID: String) -> String {
            "/v1/conversations/\(escape(conversationID))/read"
        }

        static let startConversation = "/v1/conversations"
        static let requests = "/v1/message-requests"
        static func acceptRequest(id: String) -> String { "/v1/message-requests/\(escape(id))/accept" }
        static func declineRequest(id: String) -> String { "/v1/message-requests/\(escape(id))/decline" }
        static func markUnread(conversationID: String) -> String {
            "/v1/conversations/\(escape(conversationID))/unread"
        }
        static let unreadSummary = "/v1/conversations/unread"
        static let capabilities = "/v1/messaging/capabilities"
        static let privacy = "/v1/messaging/privacy"
        static let historySearch = "/v1/messages/search"
        static let presenceHeartbeat = "/v1/presence/heartbeat"
        static let presence = "/v1/presence"
        static let groups = "/v1/groups"
        static func group(_ id: String) -> String { "/v1/groups/\(escape(id))" }
        static func groupMembers(_ id: String) -> String { "/v1/groups/\(escape(id))/members" }
        static func groupMember(_ id: String, actor: String) -> String { "/v1/groups/\(escape(id))/members/\(escape(actor))" }
        static func groupMemberRole(_ id: String, actor: String) -> String { "/v1/groups/\(escape(id))/members/\(escape(actor))/role" }
        static func groupLeave(_ id: String) -> String { "/v1/groups/\(escape(id))/leave" }
        static func reactions(_ conversation: String, _ message: String) -> String {
            "/v1/conversations/\(escape(conversation))/messages/\(escape(message))/reactions"
        }
        static func messagePin(_ conversation: String, _ message: String) -> String {
            "/v1/conversations/\(escape(conversation))/messages/\(escape(message))/pin"
        }
        static func messageSaved(_ conversation: String, _ message: String) -> String {
            "/v1/conversations/\(escape(conversation))/messages/\(escape(message))/saved"
        }
        static func messageEdits(_ conversation: String, _ message: String) -> String {
            "/v1/conversations/\(escape(conversation))/messages/\(escape(message))/edits"
        }
        static func conversationPins(_ conversation: String) -> String { "/v1/conversations/\(escape(conversation))/pins" }
        static func chatPin(_ conversation: String) -> String { "/v1/conversations/\(escape(conversation))/pin" }
        static func notificationLevel(_ conversation: String) -> String { "/v1/conversations/\(escape(conversation))/notifications" }
        static func disappearing(_ conversation: String) -> String { "/v1/conversations/\(escape(conversation))/disappearing" }
        static func scheduled(_ conversation: String) -> String { "/v1/conversations/\(escape(conversation))/scheduled" }
        static func scheduledItem(_ conversation: String, _ id: String) -> String {
            "/v1/conversations/\(escape(conversation))/scheduled/\(escape(id))"
        }
        static func scheduledSendNow(_ conversation: String, _ id: String) -> String { scheduledItem(conversation, id) + "/send-now" }
        static let folders = "/v1/messaging/folders"
        static func folder(_ id: String) -> String { "/v1/messaging/folders/\(escape(id))" }
        static let quickReplies = "/v1/messaging/quick-replies"
        static func quickReply(_ id: String) -> String { "/v1/messaging/quick-replies/\(escape(id))" }
        static func forward(_ conversation: String, _ message: String) -> String {
            "/v1/conversations/\(escape(conversation))/messages/\(escape(message))/forward"
        }
        static func theme(_ conversation: String) -> String { "/v1/conversations/\(escape(conversation))/theme" }
        static func savedMessages(cursor: String?) -> String {
            var path = "/v1/messages/saved?limit=30"
            if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .alphanumerics) { path += "&cursor=\(encoded)" }
            return path
        }
        static func receipts(_ conversation: String, _ message: String) -> String {
            "/v1/conversations/\(escape(conversation))/messages/\(escape(message))/receipts"
        }

        /// Tempo Chat keep handshake (spec v1): POST an action —
        /// "request", "confirm" or "decline" — and the server answers
        /// with the updated conversation.
        static func tempoKeep(_ conversation: String) -> String {
            "/v1/conversations/\(escape(conversation))/tempo/keep"
        }

        private static func escape(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
        }
    }
}

enum MessagingPayloadDecoder {
    static func conversationPage(from value: JSONValue) -> ConversationPage {
        let items = (value["items"]?.array ?? value["conversations"]?.array ?? []).compactMap(conversation)
        let next = value["nextCursor"]?.string ?? value["next_cursor"]?.string
        let hasMore = value["hasMore"]?.bool ?? value["has_more"]?.bool ?? (next != nil)
        return ConversationPage(items: items, nextCursor: next, hasMore: hasMore)
    }

    static func messagePage(from value: JSONValue, conversationID: ConversationID, viewerID: String?) -> MessagePage {
        let items = (value["items"]?.array ?? value["messages"]?.array ?? []).compactMap {
            message($0, conversationID: conversationID, viewerID: viewerID)
        }
        let next = value["nextCursor"]?.string ?? value["next_cursor"]?.string
        let hasMore = value["hasMore"]?.bool ?? value["has_more"]?.bool ?? (next != nil)
        return MessagePage(items: items, nextCursor: next, hasMore: hasMore)
    }

    static func conversation(_ value: JSONValue) -> Conversation? {
        let id = value["id"]?.string ?? value["conversationId"]?.string
        guard let id else { return nil }
        let participants = (value["participants"]?.array ?? []).compactMap(participant)
        let last = value["lastMessage"].flatMap(preview)
        let updated = decodeDate(value["updatedAt"]?.string ?? value["updated_at"]?.string)
            ?? last?.sentAt
            ?? Date()
        return Conversation(
            id: id,
            kind: ConversationKind(parsing: value["kind"]?.string ?? value["type"]?.string),
            participants: participants,
            lastMessage: last,
            unreadCount: value["unreadCount"]?.int ?? value["unread_count"]?.int ?? 0,
            updatedAt: updated,
            titleOverride: emptyToNil(value["title"]?.string ?? value["name"]?.string ?? value["group"]?["title"]?.string),
            isMuted: value["muted"]?.bool ?? false,
            isArchived: value["archived"]?.bool ?? false,
            group: value["group"].flatMap(groupSummary),
            markedUnread: value["markedUnread"]?.bool ?? false,
            serverPinnedAt: decodeDate(value["pinnedAt"]?.string),
            serverPinned: value["pinned"]?.bool ?? false,
            notificationLevel: value["notificationLevel"]?.string,
            disappearingTtlSeconds: value["disappearingTtlSeconds"]?.int,
            theme: value["theme"]?.string,
            tempoExpiresAt: decodeDate(value["expiresAt"]?.string ?? value["expires_at"]?.string),
            tempoLifetimeSeconds: value["tempoLifetimeSeconds"]?.int ?? value["tempo_ttl_seconds"]?.int,
            tempoKeepRequestedBy: emptyToNil(value["tempoKeepRequestedBy"]?.string ?? value["tempo_keep_requested_by"]?.string),
            encryption: value["encryption"]?.string
        )
    }

    static func message(_ value: JSONValue, conversationID: ConversationID, viewerID: String?) -> Message? {
        let id = value["id"]?.string ?? value["messageId"]?.string
        guard let id else { return nil }
        let sender = value["sender"].flatMap(participant) ?? ConversationParticipant(
            id: value["senderId"]?.string ?? "unknown",
            handle: "",
            displayName: "Member",
            avatarURL: nil
        )
        let text = value["body"]?.string ?? value["text"]?.string ?? ""
        let sentAt = decodeDate(value["sentAt"]?.string ?? value["createdAt"]?.string) ?? Date()
        let own = value["isOwn"]?.bool ?? (viewerID != nil && sender.id == viewerID)
        let kind = MessageKind(parsing: value["kind"]?.string)
        return Message(
            id: id,
            conversationID: value["conversationId"]?.string ?? conversationID,
            sender: sender,
            body: kind == .text || !text.isEmpty ? .text(text) : .text(text),
            sentAt: sentAt,
            delivery: MessageDeliveryState(parsing: value["delivery"]?.string ?? value["status"]?.string),
            isOwn: own,
            localDraft: nil,
            reactions: (value["reactions"]?.array ?? []).compactMap { r in
                r["emoji"]?.string.map { MessageReaction(emoji: $0, count: r["count"]?.int ?? 1, mine: r["mine"]?.bool ?? false) }
            },
            replyTo: value["replyTo"].flatMap { r in
                r["id"]?.string.map {
                    MessageReplyPreview(id: $0, senderName: r["senderName"]?.string ?? "", body: r["body"]?.string ?? "", deleted: r["deleted"]?.bool ?? false)
                }
            },
            editedAt: decodeDate(value["editedAt"]?.string),
            isDeleted: value["deleted"]?.bool ?? false,
            kind: kind,
            attachments: (value["attachments"]?.array ?? []).compactMap(attachment),
            mentions: (value["mentions"]?.array ?? []).compactMap(mention),
            clientMessageId: value["clientMessageId"]?.string,
            isForwarded: { if case .object = value["forwardedFrom"] { return true } else { return false } }(),
            forwardedName: value["forwardedFrom"]?["sender"]?["displayName"]?.string,
            expiresAt: decodeDate(value["expiresAt"]?.string)
        )
    }

    static func request(_ value: JSONValue) -> MessageRequest? {
        let id = value["id"]?.string
        let sender = value["sender"].flatMap(participant)
        guard let id, let sender else { return nil }
        return MessageRequest(
            id: id,
            conversationID: value["conversationId"]?.string,
            sender: sender,
            preview: value["preview"]?.string ?? value["body"]?.string ?? "Wants to send you a message.",
            createdAt: decodeDate(value["createdAt"]?.string) ?? Date(),
            kind: ConversationKind(parsing: value["kind"]?.string ?? "request"),
            group: value["group"].flatMap(groupSummary)
        )
    }

    static func participant(_ value: JSONValue) -> ConversationParticipant? {
        let id = value["id"]?.string ?? value["accountId"]?.string
        guard let id else { return nil }
        let handle = value["handle"]?.string ?? ""
        let display = value["displayName"]?.string ?? value["name"]?.string ?? (handle.isEmpty ? "Member" : handle)
        return ConversationParticipant(
            id: id,
            handle: handle,
            displayName: display,
            avatarURL: (value["avatarUrl"]?.string ?? value["avatarUri"]?.string).flatMap(URL.init(string:)),
            affiliations: AffiliationByline.decodeList(value["affiliations"])
        )
    }

    static func preview(_ value: JSONValue) -> MessagePreview? {
        let id = value["id"]?.string ?? "preview"
        let body = value["body"]?.string ?? value["text"]?.string ?? ""
        let attached = (value["attachments"]?.array ?? []).compactMap(attachment)
        return MessagePreview(
            id: id,
            body: body,
            sentAt: decodeDate(value["sentAt"]?.string ?? value["createdAt"]?.string) ?? Date(),
            senderID: value["senderId"]?.string,
            kind: MessageKind(parsing: value["kind"]?.string),
            attachmentSummary: attached.isEmpty ? nil : ChatMediaPreview.label(attachments: attached)
        )
    }

    static func decodeDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        return ModulaISODate.parse(raw)
    }

    private static func emptyToNil(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func groupSummary(_ value: JSONValue) -> ConversationGroupSummary? {
        let title = value["title"]?.string ?? ""
        guard !title.isEmpty || value["memberCount"]?.int != nil || value["myRole"]?.string != nil else { return nil }
        return ConversationGroupSummary(
            title: title.isEmpty ? "Group" : title,
            description: emptyToNil(value["description"]?.string),
            memberCount: value["memberCount"]?.int ?? 0,
            myRole: GroupRole(parsing: value["myRole"]?.string)
        )
    }

    static func attachment(_ value: JSONValue) -> MessageAttachment? {
        guard let id = value["id"]?.string ?? value["attachmentId"]?.string else { return nil }
        let mime = value["mimeType"]?.string ?? ""
        // An unknown kind is kept, not dropped: a message that carried
        // something this build cannot render must say so in the bubble
        // instead of looking like an empty message. The mime type is
        // the fallback when the server names no kind we know.
        let kind: MessageAttachmentKind
        switch (value["kind"]?.string ?? "").lowercased() {
        case "audio": kind = .audio
        case "image", "photo": kind = .image
        case "video": kind = .video
        case "pdf": kind = .pdf
        case "document", "file": kind = .document
        default: kind = ChatAttachmentPolicy.kind(mimeType: mime) ?? .unknown
        }
        let durationMs = value["durationMs"]?.int
            ?? (value["durationSeconds"]?.number).map { Int(($0 * 1_000).rounded()) }
        return MessageAttachment(
            id: id,
            kind: kind,
            mimeType: mime,
            byteSize: value["byteSize"]?.int ?? value["size"]?.int ?? 0,
            durationMs: durationMs,
            waveform: (value["waveform"]?.array ?? []).compactMap(\.number),
            width: value["width"]?.int,
            height: value["height"]?.int,
            url: (value["url"]?.string ?? value["contentUrl"]?.string ?? value["originalURL"]?.string)
                .flatMap(URL.init(string:)),
            filename: emptyToNil(value["filename"]?.string ?? value["fileName"]?.string),
            checksum: value["checksum"]?.string,
            thumbnailURL: value["thumbnailUrl"]?.string.flatMap(URL.init(string:)),
            previewURL: value["previewUrl"]?.string.flatMap(URL.init(string:))
        )
    }

    static func mention(_ value: JSONValue) -> MessageMention? {
        guard let actorId = value["actorId"]?.string ?? value["id"]?.string else { return nil }
        return MessageMention(actorId: actorId, handle: value["handle"]?.string ?? "")
    }

    static func capabilitiesV3(from value: JSONValue) -> MessagingBackendCapabilities? {
        let version = value["version"]?.int ?? 0
        guard version >= 3 else { return nil }
        var caps = MessagingBackendCapabilities.production
        caps.groups = value["groups"]?.bool ?? false
        caps.maxGroupMembers = value["maxGroupMembers"]?.int ?? 0
        caps.mentions = value["mentions"]?.bool ?? false
        caps.voiceNotes = value["voiceNotes"]?.bool ?? false
        caps.voiceNoteMaxMs = value["voiceNoteMaxMs"]?.int ?? 0
        caps.voiceNoteMimeTypes = (value["voiceNoteMimeTypes"]?.array ?? []).compactMap(\.string)
        caps.photoVideo = value["photoVideo"]?.bool ?? false
        // Server #489, exact shape: files is a boolean, the mime list
        // covers every kind (no GIF, no octet-stream), and the caps
        // are per kind. Absent on an older server, where files stay
        // off and the built-in photo/video policy stands.
        caps.files = value["files"]?.bool ?? false
        caps.attachmentMimeTypes = (value["attachmentMimeTypes"]?.array ?? [])
            .compactMap(\.string).map { $0.lowercased() }
        if let limits = value["attachmentMaxBytesByKind"] {
            for kind in ["image", "video", "audio", "pdf", "document"] {
                if let bytes = limits[kind]?.int, bytes > 0 {
                    caps.attachmentMaxBytesByKind[kind] = bytes
                }
            }
        }
        if let e2ee = value["e2ee"] {
            caps.e2eeMedia = (e2ee["enabled"]?.bool ?? true) && (e2ee["media"]?.bool ?? false)
            caps.e2eeEnabled = e2ee["enabled"]?.bool ?? false
            caps.e2eeModeSwitch = e2ee["modeSwitch"]?.bool ?? false
            caps.e2eeMaxBlobBytes = e2ee["maxBlobBytes"]?.int ?? 0
            caps.e2eeMaxAttachmentsPerMessage = e2ee["maxAttachmentsPerMessage"]?.int ?? 0
        }
        caps.maxAttachmentsPerMessage = value["maxAttachmentsPerMessage"]?.int ?? 0
        caps.reactionDetails = value["reactionDetails"]?.bool ?? false
        caps.groupReadReceipts = value["groupReadReceipts"]?.bool ?? false
        caps.historySearch = value["historySearch"]?.bool ?? false
        caps.presence = value["presence"]?.bool ?? false
        caps.presenceOnlineWindowMs = value["presenceOnlineWindowMs"]?.int ?? 0
        let realtime = value["realtime"]
        caps.realtime = realtime != nil
        caps.realtimeSocketPath = realtime?["socketPath"]?.string
        caps.realtimeHeartbeatMs = realtime?["heartbeatMs"]?.int ?? 0
        caps.realtimeSingleInstance = realtime?["singleInstance"]?.bool ?? false
        caps.calls = CallPayloadDecoder.capabilities(value["calls"])
        caps.markUnread = value["markUnread"]?.bool ?? false
        caps.liveComments = LiveCommentsCapability(value["liveComments"])
        caps.features4 = MessagingFeatures4(value)
        caps.privacyControls = !(value["privacyControls"]?.array ?? []).isEmpty
        caps.idempotentSend = value["idempotentSend"]?.bool ?? false
        let actions = Set((value["notificationActions"]?.array ?? []).compactMap(\.string))
        caps.notificationReply = actions.contains("reply")
        caps.notificationMarkRead = actions.contains("markRead")
        caps.reactions = true
        caps.reply = true
        caps.edit = true
        caps.deleteOwn = true
        caps.typing = true
        caps.mute = true
        caps.archive = true
        caps.report = true
        caps.block = true
        return caps
    }

    static func privacy(_ value: JSONValue) -> MessagingPrivacy {
        MessagingPrivacy(
            readReceipts: value["readReceipts"]?.bool ?? true,
            typingIndicators: value["typingIndicators"]?.bool ?? true,
            presenceVisibility: PresenceVisibility(parsing: value["presenceVisibility"]?.string),
            notificationPreview: NotificationPreviewSetting(parsing: value["notificationPreview"]?.string),
            version: value["version"]?.int ?? 0
        )
    }

    static func groupDetail(_ value: JSONValue) -> GroupDetail? {
        guard let id = value["id"]?.string else { return nil }
        let members = (value["members"]?.array ?? []).compactMap(groupMember)
        return GroupDetail(
            id: id,
            title: value["title"]?.string ?? "Group",
            description: emptyToNil(value["description"]?.string),
            memberCount: value["memberCount"]?.int ?? members.filter { $0.state == "active" }.count,
            myRole: GroupRole(parsing: value["myRole"]?.string),
            myState: value["myState"]?.string ?? "active",
            maxMembers: value["maxMembers"]?.int ?? 0,
            members: members
        )
    }

    static func groupMember(_ value: JSONValue) -> GroupMember? {
        guard let person = value["participant"].flatMap(participant) else { return nil }
        return GroupMember(
            participant: person,
            role: GroupRole(parsing: value["role"]?.string),
            state: value["state"]?.string ?? "active",
            joinedAt: decodeDate(value["joinedAt"]?.string),
            isMe: value["isMe"]?.bool ?? false,
            blocked: value["blocked"]?.bool ?? false
        )
    }

    static func reactionDetails(_ value: JSONValue) -> [MessageReactionDetail] {
        (value["reactions"]?.array ?? value.array ?? []).compactMap { r in
            guard let emoji = r["emoji"]?.string else { return nil }
            return MessageReactionDetail(
                emoji: emoji,
                count: r["count"]?.int ?? 0,
                mine: r["mine"]?.bool ?? false,
                actors: (r["actors"]?.array ?? []).compactMap(participant)
            )
        }
    }

    static func receipts(_ value: JSONValue) -> MessageReceipts {
        MessageReceipts(
            readBy: (value["readBy"]?.array ?? []).compactMap { row in
                guard let person = row["participant"].flatMap(participant) else { return nil }
                return MessageReadReceipt(participant: person, readAt: decodeDate(row["readAt"]?.string))
            },
            notYet: (value["notYet"]?.array ?? []).compactMap(participant),
            hiddenCount: value["hiddenCount"]?.int ?? 0,
            receiptsDisabled: value["receiptsDisabled"]?.bool ?? false
        )
    }

    static func searchPage(from value: JSONValue) -> HistorySearchPage {
        let items = (value["items"]?.array ?? []).compactMap(searchHit)
        let next = value["nextCursor"]?.string
        return HistorySearchPage(items: items, nextCursor: next, hasMore: value["hasMore"]?.bool ?? (next != nil))
    }

    static func searchHit(_ value: JSONValue) -> HistorySearchHit? {
        guard let messageId = value["messageId"]?.string, let conversationId = value["conversationId"]?.string else { return nil }
        return HistorySearchHit(
            id: messageId,
            conversationID: conversationId,
            conversationKind: ConversationKind(parsing: value["conversationKind"]?.string),
            groupTitle: emptyToNil(value["groupTitle"]?.string),
            sender: value["sender"].flatMap(participant) ?? ConversationParticipant(id: "unknown", handle: "", displayName: "Member", avatarURL: nil),
            isOwn: value["isOwn"]?.bool ?? false,
            snippet: value["snippet"]?.string ?? "",
            kind: MessageKind(parsing: value["kind"]?.string),
            sentAt: decodeDate(value["sentAt"]?.string) ?? Date()
        )
    }

    static func presenceItems(_ value: JSONValue) -> [PresenceItem] {
        (value["items"]?.array ?? value.array ?? []).compactMap { row in
            guard let actorId = row["actorId"]?.string else { return nil }
            return PresenceItem(
                actorId: actorId,
                status: PresenceStatus(parsing: row["status"]?.string),
                lastActiveAt: decodeDate(row["lastActiveAt"]?.string)
            )
        }
    }
}

enum MessagingOrdering {
    static func conversationsNewestFirst(_ items: [Conversation]) -> [Conversation] {
        items.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Pinned chats first, in pin order (pins not in `items` are skipped), then the rest in their existing order.
    static func pinnedFirst(_ items: [Conversation], pinnedIDs: [ConversationID]) -> [Conversation] {
        guard !pinnedIDs.isEmpty else { return items }
        let pinRank = Dictionary(pinnedIDs.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        var pinned: [(Int, Conversation)] = []
        var rest: [Conversation] = []
        rest.reserveCapacity(items.count)
        for item in items {
            if let rank = pinRank[item.id] { pinned.append((rank, item)) } else { rest.append(item) }
        }
        return pinned.sorted { $0.0 < $1.0 }.map(\.1) + rest
    }

    /// Case- and diacritic-insensitive substring test without allocating lower-cased copies.
    static func contains(_ text: String?, _ query: String) -> Bool {
        guard let text, !text.isEmpty else { return false }
        return text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    static func messagesChronological(_ items: [Message]) -> [Message] {
        // Usually already in order (pages arrive sorted): skip the O(n log n) sort then.
        if zip(items, items.dropFirst()).allSatisfy({ $0.sentAt <= $1.sentAt }) { return items }
        return items.sorted { $0.sentAt < $1.sentAt }
    }
}


struct MessageReaction: Hashable, Sendable {
    let emoji: String
    var count: Int
    var mine: Bool
}

struct MessageReplyPreview: Hashable, Sendable {
    let id: MessageID
    let senderName: String
    let body: String
    let deleted: Bool
}


enum MessageKind: String, Hashable, Sendable {
    case text, voice, media, unknown
    init(parsing raw: String?) {
        switch (raw ?? "text").lowercased() {
        case "text": self = .text
        case "voice": self = .voice
        case "media": self = .media
        default: self = .unknown
        }
    }
}

enum MessageAttachmentKind: String, Hashable, Sendable { case audio, image, video, pdf, document, unknown }

struct MessageAttachment: Hashable, Sendable, Identifiable {
    let id: String
    var kind: MessageAttachmentKind
    var mimeType: String
    var byteSize: Int
    var durationMs: Int?
    var waveform: [Double]
    var width: Int?
    var height: Int?
    var url: URL?
    /// The sender's filename, when the server DTO carries one. For an
    /// encrypted attachment this came from inside the ciphertext; the
    /// relay only ever saw a generic blob name.
    var filename: String? = nil
    var checksum: String? = nil
    var thumbnailURL: URL? = nil
    var previewURL: URL? = nil
    /// A sealed blob this device has not decrypted yet. In memory
    /// only, like the envelope it arrived in: never persisted, never
    /// logged, and gone with the thread on an account change.
    var encrypted: EncryptedRef? = nil

    struct EncryptedRef: Hashable, Sendable {
        /// The server blob UUID, and nothing else to fetch by: no
        /// sender-chosen URL is kept, so no caller can be talked into
        /// fetching an external host (PR 751 review blocker).
        var blobID: String
        var fileKey: String // base64, from inside the ratchet envelope
    }

    var waveformPercents: [Int] { waveform.map { Int((min(1, max(0, $0)) * 100).rounded()) } }

    var isVisual: Bool { kind == .image || kind == .video }
}

struct MessageDraftAttachment: Hashable, Sendable {
    var attachmentId: String
    /// Voice notes and videos carry one; a photo or a file sends no
    /// duration key at all rather than a made-up zero.
    var durationMs: Int?
    var waveform: [Double]

    init(attachmentId: String, durationMs: Int?, waveform: [Double] = []) {
        self.attachmentId = attachmentId
        self.durationMs = durationMs
        self.waveform = waveform
    }
}

struct MessageMention: Hashable, Sendable {
    var actorId: String
    var handle: String
}

enum GroupRole: String, Hashable, Sendable {
    case owner, admin, member
    init(parsing raw: String?) {
        switch (raw ?? "").lowercased() {
        case "owner": self = .owner
        case "admin": self = .admin
        default: self = .member
        }
    }

    var title: String {
        switch self {
        case .owner: "Owner"
        case .admin: "Admin"
        case .member: "Member"
        }
    }
}

struct ConversationGroupSummary: Hashable, Sendable {
    var title: String
    var description: String?
    var memberCount: Int
    var myRole: GroupRole
}

struct GroupMember: Identifiable, Hashable, Sendable {
    var participant: ConversationParticipant
    var role: GroupRole
    var state: String
    var joinedAt: Date?
    var isMe: Bool
    var blocked: Bool
    var id: String { participant.id }
}

struct GroupDetail: Identifiable, Hashable, Sendable {
    var id: ConversationID
    var title: String
    var description: String?
    var memberCount: Int
    var myRole: GroupRole
    var myState: String
    var maxMembers: Int
    var members: [GroupMember]
    var canAdmin: Bool { myRole == .owner || myRole == .admin }
    var isOwner: Bool { myRole == .owner }
}

enum PresenceVisibility: String, Hashable, Sendable, CaseIterable, Identifiable {
    case contacts, nobody
    var id: String { rawValue }
    init(parsing raw: String?) { self = raw == "nobody" ? .nobody : .contacts }
    var title: String { self == .contacts ? "People I chat with" : "Nobody" }
}

enum NotificationPreviewSetting: String, Hashable, Sendable, CaseIterable, Identifiable {
    case full, nameOnly = "name_only", none
    var id: String { rawValue }
    init(parsing raw: String?) {
        switch raw {
        case "name_only": self = .nameOnly
        case "none": self = .none
        default: self = .full
        }
    }
    var title: String {
        switch self {
        case .full: "Name and message"
        case .nameOnly: "Name only"
        case .none: "No preview"
        }
    }
}

struct MessagingPrivacy: Hashable, Sendable, Equatable {
    var readReceipts = true
    var typingIndicators = true
    var presenceVisibility: PresenceVisibility = .contacts
    var notificationPreview: NotificationPreviewSetting = .full
    var version = 0
}

/// Find 168 (native half): a signal the user switched off is not
/// sent, not sent-and-hidden.
///
/// `MessagingPrivacy` defaults to everything on, so the defaults are
/// never evidence: where the server has privacy controls, nothing
/// goes out until the real settings have loaded for this account.
/// The plaintext conversation mark-read is deliberately not gated
/// here — the server needs it for the reader's own unread state and
/// already keeps receipts reciprocal; the E2EE read call has no such
/// job, it is purely a receipt (plus the disappearing timer below).
enum MessagingSignalPolicy {
    /// Typing only becomes a capability after the server probe, so
    /// `privacyControls == false` here means a server with no such
    /// setting to switch off, not "not probed yet".
    static func maySendTyping(privacyControls: Bool, privacyLoaded: Bool, privacy: MessagingPrivacy) -> Bool {
        !privacyControls || (privacyLoaded && privacy.typingIndicators)
    }

    /// Ordinary encrypted envelopes: the read call is sent only when
    /// receipts are known to be on. Unknown (not probed, not loaded,
    /// load failed, or a server without privacy controls) fails
    /// closed — a missed receipt, never a leaked one.
    ///
    /// Disappearing envelopes are the stated exception, in Settings
    /// copy as well as here: the server timer starts on that read
    /// call, so withholding it would quietly keep a message the
    /// sender set to disappear. Opening one therefore sends the
    /// signal even with receipts off, and its disappearance can
    /// reveal roughly when it was opened. Suppressing the exact
    /// peer-visible `readAt` is the server half of find 168.
    static func maySendE2EERead(privacyControls: Bool, privacyLoaded: Bool, privacy: MessagingPrivacy, disappearingSeconds: Int?) -> Bool {
        if let disappearingSeconds, disappearingSeconds > 0 { return true }
        return privacyControls && privacyLoaded && privacy.readReceipts
    }
}

enum PresenceStatus: String, Hashable, Sendable {
    case online, offline, hidden
    init(parsing raw: String?) {
        switch raw {
        case "online": self = .online
        case "hidden": self = .hidden
        default: self = .offline
        }
    }
}

struct PresenceItem: Hashable, Sendable {
    var actorId: String
    var status: PresenceStatus
    var lastActiveAt: Date?
}

struct MessageReactionDetail: Hashable, Sendable, Identifiable {
    var emoji: String
    var count: Int
    var mine: Bool
    var actors: [ConversationParticipant]
    var id: String { emoji }
}

struct MessageReadReceipt: Hashable, Sendable, Identifiable {
    var participant: ConversationParticipant
    var readAt: Date?
    var id: String { participant.id }
}

struct MessageReceipts: Hashable, Sendable {
    var readBy: [MessageReadReceipt]
    var notYet: [ConversationParticipant]
    var hiddenCount: Int
    var receiptsDisabled: Bool
}

struct HistorySearchHit: Identifiable, Hashable, Sendable {
    var id: MessageID
    var conversationID: ConversationID
    var conversationKind: ConversationKind
    var groupTitle: String?
    var sender: ConversationParticipant
    var isOwn: Bool
    var snippet: String
    var kind: MessageKind
    var sentAt: Date
    var title: String { groupTitle ?? (isOwn ? "You" : sender.displayName) }
}

struct HistorySearchPage: Sendable, Equatable {
    var items: [HistorySearchHit]
    var nextCursor: String?
    var hasMore: Bool
}


/// `liveComments` block of `/v1/messaging/capabilities`. Frame names come from the server.
struct LiveCommentsCapability: Hashable, Sendable {
    var enabled = false
    var subscribeFrame = "post.subscribe"
    var unsubscribeFrame = "post.unsubscribe"
    var maxPostsPerSocket = 0

    static let disabled = LiveCommentsCapability()

    init() {}

    init(_ value: JSONValue?) {
        guard let value, value["enabled"]?.bool == true,
              let subscribe = value["subscribeFrame"]?.string, !subscribe.isEmpty,
              let unsubscribe = value["unsubscribeFrame"]?.string, !unsubscribe.isEmpty else { return }
        enabled = true
        subscribeFrame = subscribe
        unsubscribeFrame = unsubscribe
        maxPostsPerSocket = max(value["maxPostsPerSocket"]?.int ?? 1, 1)
    }
}

/// Messaging features 4 capability blocks (`/v1/messaging/capabilities`, additive keys).
struct MessagingFeatures4: Hashable, Sendable {
    var pinnedMessages = false
    var pinnedGroupAdminsOnly = true
    var savedMessages = false
    var editHistory = false
    var disappearing = false
    var disappearingOptions: [Int] = []
    var chatPins = false
    var chatPinsMax = 0
    var notificationLevels: [String] = []
    /// Parsed for later rounds (no UI yet): scheduled, folders, quick replies, forwarding, themes.
    var scheduled = false
    var scheduledMinLeadSeconds = 10
    var scheduledMaxLeadDays = 365
    var scheduledMaxPending = 50
    var chatFolders = false
    var chatFoldersMax = 20
    var quickReplies = false
    var quickRepliesMax = 50
    var forwarding = false
    var forwardingMaxTargets = 1
    var forwardingKinds: [String] = []
    var chatThemes: [String] = []

    init() {}

    init(_ value: JSONValue) {
        func on(_ key: String) -> JSONValue? { value[key]?["enabled"]?.bool == true ? value[key] : nil }
        if let block = on("pinnedMessages") {
            pinnedMessages = true
            pinnedGroupAdminsOnly = block["groupAdminsOnly"]?.bool ?? true
        }
        savedMessages = on("savedMessages") != nil
        editHistory = on("editHistory") != nil
        if let block = on("disappearingMessages") {
            disappearingOptions = (block["ttlOptionsSeconds"]?.array ?? []).compactMap(\.int).filter { $0 > 0 }
            disappearing = !disappearingOptions.isEmpty
        }
        if let block = on("chatPins") {
            chatPins = true
            chatPinsMax = block["max"]?.int ?? 10
        }
        if let block = on("notificationLevels") {
            notificationLevels = (block["levels"]?.array ?? []).compactMap(\.string)
        }
        if let block = on("scheduledMessages") {
            scheduled = true
            scheduledMinLeadSeconds = max(block["minLeadSeconds"]?.int ?? 10, 0)
            scheduledMaxLeadDays = max(block["maxLeadDays"]?.int ?? 365, 1)
            scheduledMaxPending = max(block["maxPending"]?.int ?? 50, 1)
        }
        if let block = on("chatFolders") {
            chatFolders = true
            chatFoldersMax = max(block["maxFolders"]?.int ?? 20, 1)
        }
        if let block = on("quickReplies") {
            quickReplies = true
            quickRepliesMax = max(block["max"]?.int ?? 50, 1)
        }
        if let block = on("forwarding") {
            forwardingKinds = (block["kinds"]?.array ?? []).compactMap(\.string)
            forwardingMaxTargets = max(block["maxTargets"]?.int ?? 1, 1)
            forwarding = !forwardingKinds.isEmpty
        }
        chatThemes = (on("chatThemes")?["themes"]?.array ?? []).compactMap(\.string)
    }

    static func ttlTitle(_ seconds: Int) -> String {
        switch seconds {
        case 3600: return "1 hour"
        case 86400: return "1 day"
        case 604800: return "1 week"
        case 7776000: return "90 days"
        default:
            let days = seconds / 86400
            let hours = max(seconds / 3600, 1)
            if days > 0 { return days == 1 ? "1 day" : "\(days) days" }
            return hours == 1 ? "1 hour" : "\(hours) hours"
        }
    }
}

struct MessageEditVersion: Hashable, Sendable, Identifiable {
    let text: String
    let at: Date?
    let current: Bool
    var id: String { "\(current)-\(at?.timeIntervalSince1970 ?? 0)-\(text)" }
}

// MARK: - Messaging features 4: DTOs and pure logic (decoders are covered by MessagingFeatures4UITests)

struct ScheduledMessage: Identifiable, Hashable, Sendable {
    enum State: String, Sendable { case pending, sending, sent, failed, cancelled }
    let id: String
    let conversationID: ConversationID
    var text: String
    var sendAt: Date
    var state: State
    var sentMessageID: MessageID?
    var failureReason: String?
    /// Still editable / cancellable from the list.
    var isOpen: Bool { state == .pending || state == .failed }
}

struct ChatFolder: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var emoji: String?
    var sortOrder: Int
    var conversationIDs: [ConversationID]
}

struct QuickReply: Identifiable, Hashable, Sendable {
    let id: String
    var shortcut: String
    var text: String
}

struct PinnedMessagePreview: Identifiable, Hashable, Sendable {
    let messageID: MessageID
    let text: String
    let senderName: String
    var id: MessageID { messageID }
}

struct SavedMessageItem: Identifiable, Hashable, Sendable {
    let messageID: MessageID
    let conversationID: ConversationID
    let savedAt: Date?
    let text: String
    let senderName: String
    let sentAt: Date?
    var id: MessageID { messageID }
}

struct ForwardResult: Identifiable, Hashable, Sendable {
    let conversationID: ConversationID
    let ok: Bool
    let reason: String?
    var id: ConversationID { conversationID }
}

struct MessagingSystemNote: Identifiable, Hashable, Sendable {
    let id = UUID()
    let text: String
    let at: Date
}

enum MessagingFeatures4Decoder {
    static func scheduled(_ value: JSONValue) -> ScheduledMessage? {
        guard let id = value["id"]?.string, let conversation = value["conversationId"]?.string,
              let sendAt = MessagingPayloadDecoder.decodeDate(value["sendAt"]?.string) else { return nil }
        return ScheduledMessage(id: id, conversationID: conversation, text: value["text"]?.string ?? "", sendAt: sendAt,
                                state: ScheduledMessage.State(rawValue: value["state"]?.string ?? "") ?? .pending,
                                sentMessageID: value["sentMessageId"]?.string, failureReason: value["failureReason"]?.string)
    }

    static func folder(_ value: JSONValue) -> ChatFolder? {
        guard let id = value["id"]?.string, let name = value["name"]?.string else { return nil }
        return ChatFolder(id: id, name: name, emoji: value["emoji"]?.string, sortOrder: value["sortOrder"]?.int ?? 0,
                          conversationIDs: (value["conversationIds"]?.array ?? []).compactMap(\.string))
    }

    static func quickReply(_ value: JSONValue) -> QuickReply? {
        guard let id = value["id"]?.string, let shortcut = value["shortcut"]?.string else { return nil }
        return QuickReply(id: id, shortcut: shortcut, text: value["text"]?.string ?? "")
    }

    static func pin(_ value: JSONValue) -> PinnedMessagePreview? {
        guard let id = value["messageId"]?.string else { return nil }
        return PinnedMessagePreview(messageID: id, text: value["message"]?["body"]?.string ?? "",
                                    senderName: value["message"]?["sender"]?["displayName"]?.string ?? "")
    }

    static func saved(_ value: JSONValue) -> SavedMessageItem? {
        guard let id = value["messageId"]?.string, let conversation = value["conversationId"]?.string else { return nil }
        let message = value["message"]
        return SavedMessageItem(messageID: id, conversationID: conversation,
                                savedAt: MessagingPayloadDecoder.decodeDate(value["savedAt"]?.string),
                                text: message?["body"]?.string ?? "",
                                senderName: message?["sender"]?["displayName"]?.string ?? "",
                                sentAt: MessagingPayloadDecoder.decodeDate(message?["sentAt"]?.string))
    }

    static func forwardResults(_ value: JSONValue) -> [ForwardResult] {
        (value["results"]?.array ?? []).compactMap { item in
            guard let id = item["conversationId"]?.string else { return nil }
            let ok = item["ok"]?.bool ?? false
            return ForwardResult(conversationID: id, ok: ok,
                                 reason: ok ? nil : (item["error"]?["reason"]?.string ?? item["error"]?["code"]?.string ?? "failed"))
        }
    }

    /// Folders sorted the way the server lists them (sortOrder, then name for ties).
    static func sorted(_ folders: [ChatFolder]) -> [ChatFolder] {
        folders.sorted { ($0.sortOrder, $0.name.lowercased()) < ($1.sortOrder, $1.name.lowercased()) }
    }
}

/// "/omw" in the composer: the typed shortcut prefix, or nil when the text isn't a shortcut query.
enum QuickReplyMatcher {
    static func query(in text: String) -> String? {
        guard text.hasPrefix("/"), !text.contains(" "), !text.contains("\n") else { return nil }
        let q = text.dropFirst().lowercased()
        guard q.count <= 24, q.allSatisfy({ $0.isLetter && $0.isASCII || $0.isNumber && $0.isASCII || $0 == "_" || $0 == "-" }) else { return nil }
        return String(q)
    }

    static func matches(_ replies: [QuickReply], text: String, limit: Int = 8) -> [QuickReply] {
        guard let q = query(in: text) else { return [] }
        let hits = replies.filter { q.isEmpty || $0.shortcut.hasPrefix(q) }
        return Array(hits.sorted { $0.shortcut < $1.shortcut }.prefix(limit))
    }

    static func isValidShortcut(_ s: String) -> Bool {
        let lower = s.lowercased()
        return (1...24).contains(lower.count)
            && lower.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "_" || $0 == "-" }
    }
}

/// Quick presets for "Schedule message", clamped to the server's lead window.
enum ScheduleSendPresets {
    struct Preset: Hashable, Identifiable { let title: String; let date: Date; var id: String { title } }

    static func presets(now: Date, calendar: Calendar = .current, minLead: Int = 10, maxLeadDays: Int = 365) -> [Preset] {
        var out: [Preset] = []
        if let hour = calendar.date(byAdding: .hour, value: 1, to: now) { out.append(.init(title: "In 1 hour", date: hour)) }
        if let tonight = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: now), tonight.timeIntervalSince(now) > 3600 {
            out.append(.init(title: "Tonight, 8 PM", date: tonight))
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) {
            out.append(.init(title: "Tomorrow, 9 AM", date: morning))
        }
        if let monday = calendar.nextDate(after: now, matching: DateComponents(hour: 9, minute: 0, weekday: 2), matchingPolicy: .nextTime),
           !out.contains(where: { calendar.isDate($0.date, equalTo: monday, toGranularity: .minute) }) {
            out.append(.init(title: "Monday, 9 AM", date: monday))
        }
        let range = window(now: now, minLead: minLead, maxLeadDays: maxLeadDays)
        return out.filter { range.contains($0.date) }
    }

    static func window(now: Date, minLead: Int, maxLeadDays: Int) -> ClosedRange<Date> {
        let start = now.addingTimeInterval(TimeInterval(max(minLead, 0) + 30))
        let end = now.addingTimeInterval(TimeInterval(max(maxLeadDays, 1)) * 86400)
        return start...max(end, start)
    }
}

enum DisappearingNote {
    static func text(ttlSeconds: Int?) -> String {
        guard let ttl = ttlSeconds, ttl > 0 else { return "Disappearing messages turned off" }
        return "Messages now disappear after \(MessagingFeatures4.ttlTitle(ttl))"
    }
}

/// Server chat theme ids -> native palettes (bubbles + background). Unknown ids fall back to default.
enum ChatThemePalette {
    static func accent(_ id: String?) -> Color? {
        switch id {
        case "coral": Color(red: 1.0, green: 0.45, blue: 0.40)
        case "ocean": Color(red: 0.10, green: 0.50, blue: 0.90)
        case "forest": Color(red: 0.16, green: 0.58, blue: 0.36)
        case "sunset": Color(red: 0.98, green: 0.55, blue: 0.18)
        case "midnight": Color(red: 0.22, green: 0.24, blue: 0.55)
        case "lavender": Color(red: 0.60, green: 0.48, blue: 0.90)
        case "mono": Color(white: 0.28)
        default: nil
        }
    }

    static func background(_ id: String?) -> [Color] {
        switch id {
        case "coral": [Color(red: 1.0, green: 0.62, blue: 0.55), Color(red: 1.0, green: 0.82, blue: 0.70)]
        case "ocean": [Color(red: 0.20, green: 0.60, blue: 0.95), Color(red: 0.40, green: 0.85, blue: 0.90)]
        case "forest": [Color(red: 0.20, green: 0.55, blue: 0.35), Color(red: 0.60, green: 0.80, blue: 0.45)]
        case "sunset": [Color(red: 1.0, green: 0.50, blue: 0.30), Color(red: 0.85, green: 0.35, blue: 0.60)]
        case "midnight": [Color(red: 0.10, green: 0.12, blue: 0.35), Color(red: 0.35, green: 0.25, blue: 0.60)]
        case "lavender": [Color(red: 0.70, green: 0.60, blue: 0.95), Color(red: 0.90, green: 0.75, blue: 0.95)]
        case "mono": [Color(white: 0.55), Color(white: 0.80)]
        default: []
        }
    }

    static func title(_ id: String) -> String { id == "default" ? "Default" : id.capitalized }
}

extension EnvironmentValues {
    /// Per-chat theme accent for own bubbles (nil = app accent).
    @Entry var chatThemeAccent: Color? = nil
}

/// Speed (long threads): grouping and time separators for a whole thread, worked out in one pass with
/// one calendar, and memoised until the thread's messages or the day change. The thread used to
/// re-resolve every bubble's group position and separator (two `Calendar.current` lookups and a date
/// format each) on every render, including typing dots and draft saves.
struct MessageThreadLayout: Sendable {
    struct Row: Identifiable, Sendable {
        let index: Int
        let message: Message
        let position: MessageGroupPosition
        let separator: String?
        var id: MessageID { message.id }
    }

    let rows: [Row]

    static func build(_ items: [Message], calendar: Calendar = .current, now: Date = Date()) -> MessageThreadLayout {
        guard !items.isEmpty else { return MessageThreadLayout(rows: []) }
        var sameDayAsPrevious = [Bool](repeating: false, count: items.count)
        for index in items.indices.dropFirst() {
            sameDayAsPrevious[index] = calendar.isDate(items[index - 1].sentAt, inSameDayAs: items[index].sentAt)
        }
        func joined(_ index: Int) -> Bool { // joins items[index - 1] → items[index]
            let a = items[index - 1], b = items[index]
            return a.sender.id == b.sender.id && a.isOwn == b.isOwn
                && abs(b.sentAt.timeIntervalSince(a.sentAt)) < 5 * 60 && sameDayAsPrevious[index]
        }
        var rows: [Row] = []
        rows.reserveCapacity(items.count)
        for index in items.indices {
            let joinsPrevious = index > 0 && joined(index)
            let joinsNext = index + 1 < items.count && joined(index + 1)
            let position: MessageGroupPosition
            switch (joinsPrevious, joinsNext) {
            case (false, false): position = .single
            case (false, true): position = .first
            case (true, true): position = .middle
            case (true, false): position = .last
            }
            var separator: String?
            if index == 0 || !sameDayAsPrevious[index]
                || items[index].sentAt.timeIntervalSince(items[index - 1].sentAt) >= 60 * 60 {
                separator = MessageTimeline.label(for: items[index].sentAt, calendar: calendar, now: now)
            }
            rows.append(Row(index: index, message: items[index], position: position, separator: separator))
        }
        return MessageThreadLayout(rows: rows)
    }

    /// Last layout per thread. Main-actor only; keyed by the message list itself (edits/reactions included)
    /// plus the day, so "Today"/"Yesterday" labels roll over at midnight.
    @MainActor private static var memo: [ConversationID: (items: [Message], day: Date, layout: MessageThreadLayout)] = [:]

    @MainActor static func cached(_ items: [Message], for conversation: ConversationID) -> MessageThreadLayout {
        let calendar = Calendar.current
        let now = Date()
        let day = calendar.startOfDay(for: now)
        if let hit = memo[conversation], hit.day == day, hit.items == items { return hit.layout }
        let layout = build(items, calendar: calendar, now: now)
        if memo.count > 12 { memo.removeAll(keepingCapacity: true) }
        memo[conversation] = (items, day, layout)
        return layout
    }
}


// MARK: - Incoming message island notification (2026-12-16)

/// A vetted, ready-to-draw incoming-message notification. The store
/// composes it only from a message or inbox preview it actually loaded
/// after the realtime poll; the environment opens the chat on tap.
struct IncomingMessageNotification: Equatable, Sendable {
    var conversationID: ConversationID
    var messageID: MessageID = ""
    var title: String
    var body: String?
    var avatarURL: URL?
    var avatarInitials: String?
}

/// Every suppression rule in one pure place, so the matrix is tested
/// rather than hoped at. Typing, presence, read receipts, reactions
/// and engagement counts are live state and never reach this at all.
enum IncomingMessageNotificationPolicy {
    /// What only the app shell knows: the gate, the open chat, quiet.
    struct HostContext: Equatable, Sendable {
        var gateReady: Bool
        var isOpenConversation: Bool
        /// Quiet hours / manual Do Not Disturb, or an iOS Focus filter
        /// that dims Activity.
        var quiet: Bool
    }

    struct Context: Equatable, Sendable {
        var host: HostContext
        var isOwn: Bool
        /// False only for an inbox preview whose sender cannot yet be
        /// checked against the person's own actors. Suppressed outright,
        /// not made generic: a generic island would still notify the
        /// person about a message they sent from another device.
        var ownIdentityKnown: Bool = true
        var isMuted: Bool
        var isHidden: Bool
        var isBlockedDirect: Bool
        var isPendingRequest: Bool
        var mentionsMe: Bool
        var encrypted: Bool
        var preview: NotificationPreviewSetting
    }

    /// An inbox preview carries no isOwn, so it is checkable only once
    /// the own-actor set is known. That set starts empty, fills
    /// asynchronously, and stays empty when enrolment fails with no
    /// cache (review 6382509642) -- empty therefore means unknown,
    /// never "nobody is me". A loaded thread message carries the
    /// server's own isOwn and does not go through this.
    static func previewOwnIdentityKnown(ownActorIDs: Set<String>) -> Bool {
        !ownActorIDs.isEmpty
    }

    static func compose(conversation: Conversation,
                        sender: ConversationParticipant?,
                        text: String,
                        isDeleted: Bool = false,
                        context: Context) -> IncomingMessageNotification? {
        guard context.host.gateReady, !context.host.quiet,
              !context.host.isOpenConversation, context.ownIdentityKnown,
              !context.isOwn, !context.isMuted, !context.isHidden,
              !context.isBlockedDirect, !context.isPendingRequest,
              !isDeleted else { return nil }
        let level = conversation.notificationLevel ?? "all"
        // An unknown future level fails closed rather than falling
        // through as all: its promise is not ours to guess.
        guard ["all", "mentions", "generic", "none"].contains(level) else { return nil }
        if level == "none" { return nil }
        if level == "mentions", !context.mentionsMe { return nil }

        // Encrypted, no-names, or preview off: generic only. Never a
        // decrypted body, never a name the person switched off.
        if context.encrypted || level == "generic" || context.preview == .none {
            return IncomingMessageNotification(
                conversationID: conversation.id, title: "New message",
                body: nil, avatarURL: nil, avatarInitials: nil)
        }
        let isGroup = conversation.kind == .group
        let title = isGroup ? conversation.title
            : (sender?.displayName.isEmpty == false ? sender!.displayName : conversation.title)
        if context.preview == .nameOnly {
            return IncomingMessageNotification(
                conversationID: conversation.id, title: title, body: "New message",
                avatarURL: isGroup ? nil : sender?.avatarURL,
                avatarInitials: isGroup ? nil : sender?.initials)
        }
        let words = MessagePreviewText.plain(text)
        let body = words.isEmpty ? "New message"
            : (isGroup && sender != nil ? "\(sender!.displayName): \(words)" : words)
        return IncomingMessageNotification(
            conversationID: conversation.id, title: title, body: body,
            avatarURL: isGroup ? nil : sender?.avatarURL,
            avatarInitials: isGroup ? nil : sender?.initials)
    }
}
