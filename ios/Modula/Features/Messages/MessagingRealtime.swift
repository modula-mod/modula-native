import Foundation

/// Authenticated messaging socket (`GET /v1/messaging/socket`). The bearer travels in the
/// request header via `GreenfieldClient.webSocketRequest`. Events carry ids only; the store
/// refetches over REST. Polling stays as the fallback when this is not connected.
@MainActor
final class MessagingRealtimeClient {
    enum Event: Sendable {
        case hello(actorId: String, heartbeatMs: Int)
        case messageCreated(conversationID: ConversationID, messageID: MessageID, senderID: String, kind: MessageKind)
        case messageUpdated(conversationID: ConversationID, messageID: MessageID)
        case messageDeleted(conversationID: ConversationID, messageID: MessageID)
        case reactionChanged(conversationID: ConversationID, messageID: MessageID)
        case typing(conversationID: ConversationID, actorID: String, expiresAt: Date?)
        case read(conversationID: ConversationID, actorID: String, readAt: Date?)
        case conversationUpdated(conversationID: ConversationID, reason: String)
        case presence(PresenceItem)
        case callUpdated(CallRealtimeUpdate)
        /// My own "mark unread" from any of my devices.
        case conversationUnread(conversationID: ConversationID, markedUnread: Bool)
        /// Live comments: ids/counts only; listeners refetch over REST.
        case postComments(postID: String)
        case postEngagement(postID: String, likeCount: Int?, reactionCount: Int?, replyCount: Int?)
        /// Server ack: this post's comments are live now (listeners may pause their poll).
        case postSubscribed(postID: String)
        /// Someone reacted to (or cleared a reaction on) one of my stories (`story.reaction`).
        case storyReaction(itemID: String)
        /// Messaging features 4.
        case messagePinned(conversationID: ConversationID)
        case messageSaved(messageID: MessageID, saved: Bool)
        case messagesExpired(conversationID: ConversationID, messageIDs: [MessageID])
        case scheduledUpdated(conversationID: ConversationID)
        case foldersUpdated
        case quickRepliesUpdated
        case error(String)
        case disconnected
    }

    private let client: GreenfieldClient
    private let path: String
    private var task: URLSessionWebSocketTask?
    private var pump: Task<Void, Never>?
    private var heart: Task<Void, Never>?
    private var heartbeatMs: Int
    private let session: URLSession = URLSession(configuration: .default)
    var onEvent: ((Event) -> Void)?
    private(set) var isConnected = false

    init(client: GreenfieldClient, path: String, heartbeatMs: Int) {
        self.client = client
        self.path = path
        self.heartbeatMs = max(heartbeatMs, 10_000)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    func start() {
        stop()
        pump = Task { [weak self] in await self?.run() }
    }

    func stop() {
        pump?.cancel(); pump = nil
        heart?.cancel(); heart = nil
        task?.cancel(); task = nil
        isConnected = false
    }

    /// Post topics to (re)subscribe on every `hello`, so reconnects keep live comments.
    private var postTopics: [String: (subscribe: String, unsubscribe: String)] = [:]

    func subscribePost(_ postID: String, frame: String, unsubscribeFrame: String) {
        postTopics[postID] = (frame, unsubscribeFrame)
        if isConnected { send(object: ["type": .string(frame), "postId": .string(postID)]) }
    }

    func unsubscribePost(_ postID: String) {
        guard let topic = postTopics.removeValue(forKey: postID) else { return }
        if isConnected { send(object: ["type": .string(topic.unsubscribe), "postId": .string(postID)]) }
    }

    func sendTyping(conversationID: ConversationID) {
        send(object: ["type": .string("typing"), "conversationId": .string(conversationID)])
    }

    private func run() async {
        while !Task.isCancelled {
            do {
                let request = try await client.webSocketRequest(path: path)
                // One session for the client's lifetime: a reconnect must not
                // orphan the previous session (an un-invalidated URLSession
                // keeps its sockets and file descriptors alive forever).
                let socket = session.webSocketTask(with: request)
                task = socket
                socket.resume()
                await listen(socket)
            } catch {
                isConnected = false
                onEvent?(.disconnected)
            }
            guard !Task.isCancelled else { return }
            try? await Task.sleep(for: .seconds(4))
        }
    }

    private func listen(_ socket: URLSessionWebSocketTask) async {
        while !Task.isCancelled, task === socket {
            do {
                let message = try await socket.receive()
                let data: Data
                switch message {
                case .string(let text): data = Data(text.utf8)
                case .data(let value): data = value
                @unknown default: continue
                }
                handle(data)
            } catch {
                break
            }
        }
        if task === socket {
            isConnected = false
            heart?.cancel(); heart = nil
            onEvent?(.disconnected)
        }
    }

    private func handle(_ data: Data) {
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: data) else { return }
        let type = value["type"]?.string ?? ""
        switch type {
        case "hello":
            isConnected = true
            if let ms = value["heartbeatMs"]?.int, ms > 0 { heartbeatMs = ms }
            startHeartbeat()
            for (postID, topic) in postTopics {
                send(object: ["type": .string(topic.subscribe), "postId": .string(postID)])
            }
            onEvent?(.hello(actorId: value["actorId"]?.string ?? "", heartbeatMs: heartbeatMs))
        case "pong":
            break
        case "message.created":
            guard let conversation = value["conversationId"]?.string, let message = value["messageId"]?.string else { return }
            onEvent?(.messageCreated(conversationID: conversation, messageID: message, senderID: value["senderId"]?.string ?? "", kind: MessageKind(parsing: value["kind"]?.string)))
        case "message.updated":
            guard let conversation = value["conversationId"]?.string, let message = value["messageId"]?.string else { return }
            onEvent?(.messageUpdated(conversationID: conversation, messageID: message))
        case "message.deleted":
            guard let conversation = value["conversationId"]?.string, let message = value["messageId"]?.string else { return }
            onEvent?(.messageDeleted(conversationID: conversation, messageID: message))
        case "reaction.changed":
            guard let conversation = value["conversationId"]?.string, let message = value["messageId"]?.string else { return }
            onEvent?(.reactionChanged(conversationID: conversation, messageID: message))
        case "typing":
            guard let conversation = value["conversationId"]?.string, let actor = value["actorId"]?.string else { return }
            onEvent?(.typing(conversationID: conversation, actorID: actor, expiresAt: MessagingPayloadDecoder.decodeDate(value["expiresAt"]?.string)))
        case "read":
            guard let conversation = value["conversationId"]?.string, let actor = value["actorId"]?.string else { return }
            onEvent?(.read(conversationID: conversation, actorID: actor, readAt: MessagingPayloadDecoder.decodeDate(value["readAt"]?.string)))
        case "conversation.updated":
            guard let conversation = value["conversationId"]?.string else { return }
            onEvent?(.conversationUpdated(conversationID: conversation, reason: value["reason"]?.string ?? ""))
        case "presence":
            guard let actor = value["actorId"]?.string else { return }
            onEvent?(.presence(PresenceItem(actorId: actor, status: PresenceStatus(parsing: value["status"]?.string), lastActiveAt: MessagingPayloadDecoder.decodeDate(value["lastActiveAt"]?.string))))
        case "call.updated":
            if let update = CallPayloadDecoder.realtimeUpdate(value) { onEvent?(.callUpdated(update)) }
        case "conversation.unread":
            guard let conversation = value["conversationId"]?.string else { return }
            onEvent?(.conversationUnread(conversationID: conversation, markedUnread: value["markedUnread"]?.bool ?? false))
        case "post.comment.created", "post.comment.updated", "post.comment.deleted", "post.comment.reactions":
            guard let post = value["postId"]?.string else { return }
            onEvent?(.postComments(postID: post))
        case "post.engagement":
            guard let post = value["postId"]?.string else { return }
            onEvent?(.postEngagement(postID: post, likeCount: value["likeCount"]?.int,
                                     reactionCount: value["reactionCount"]?.int, replyCount: value["replyCount"]?.int))
        case "post.subscribed":
            // Only an ack makes a topic live; refusals (`not-found`, `too-many-posts`) carry no
            // post id, so un-acked topics simply keep their REST poll.
            guard let post = value["postId"]?.string, postTopics[post] != nil else { return }
            onEvent?(.postSubscribed(postID: post))
        case "post.unsubscribed":
            break
        case "message.pinned":
            guard let conversation = value["conversationId"]?.string else { return }
            onEvent?(.messagePinned(conversationID: conversation))
        case "message.saved":
            guard let message = value["messageId"]?.string else { return }
            onEvent?(.messageSaved(messageID: message, saved: value["saved"]?.bool ?? false))
        case "message.expired":
            guard let conversation = value["conversationId"]?.string else { return }
            onEvent?(.messagesExpired(conversationID: conversation, messageIDs: (value["messageIds"]?.array ?? []).compactMap(\.string)))
        case "scheduled.updated":
            guard let conversation = value["conversationId"]?.string else { return }
            onEvent?(.scheduledUpdated(conversationID: conversation))
        case "messaging.folders.updated":
            onEvent?(.foldersUpdated)
        case "messaging.quick-replies.updated":
            onEvent?(.quickRepliesUpdated)
        case "story.reaction":
            guard let item = value["itemId"]?.string else { return }
            onEvent?(.storyReaction(itemID: item))
        case "error":
            onEvent?(.error(value["reason"]?.string ?? "socket"))
        default:
            break
        }
    }

    private func startHeartbeat() {
        heart?.cancel()
        let interval = heartbeatMs
        heart = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(interval))
                self?.send(object: ["type": .string("ping")])
            }
        }
    }

    private func send(object: [String: JSONValue]) {
        guard let task, let data = try? JSONEncoder().encode(JSONValue.object(object)),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }
}

enum MessagingV3FlagStore {
    static let key = "messages.v3.flags.v1"

    static func save(_ caps: MessagingBackendCapabilities) {
        UserDefaults.standard.set([
            "idempotentSend": caps.idempotentSend,
            "notificationMarkRead": caps.notificationMarkRead,
            "notificationReply": caps.notificationReply,
        ] as [String: Bool], forKey: key)
    }

    static var idempotentSend: Bool { flag("idempotentSend") }
    static var notificationMarkRead: Bool { flag("notificationMarkRead") }

    private static func flag(_ name: String) -> Bool {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: Bool])?[name] ?? false
    }
}
