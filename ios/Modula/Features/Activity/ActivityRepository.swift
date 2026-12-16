import Foundation

protocol ActivityRepository: Sendable {
    func page(mode: ActivityMode, cursor: String?, filter: ActivityFilter?) async throws -> ActivityPage
    func markRead(_ id: ActivityEventID) async throws
    /// Marks several events read. Fires the per-event endpoint concurrently
    /// (bounded) instead of one sequential POST per event; throws
    /// `ActivityBatchMarkReadError` carrying the IDs that failed.
    func markRead(_ ids: [ActivityEventID]) async throws
    func markAllRead(mode: ActivityMode?) async throws
    func acceptRequest(event: ActivityEvent) async throws
    func declineRequest(event: ActivityEvent) async throws
    /// Find 488 tray moves. Defaulted so test fakes keep working; the
    /// Greenfield repository is the real implementation.
    func dismissNotification(_ id: ActivityEventID) async throws
    func restoreNotification(_ id: ActivityEventID) async throws
    func snoozeNotification(_ id: ActivityEventID, hours: Int) async throws
}

extension ActivityRepository {
    func dismissNotification(_ id: ActivityEventID) async throws {}
    func restoreNotification(_ id: ActivityEventID) async throws {}
    func snoozeNotification(_ id: ActivityEventID, hours: Int) async throws {}
}

/// Thrown by batched mark-read when some events could not be marked read.
/// Carries the IDs that failed so the caller can revert only those.
struct ActivityBatchMarkReadError: Error {
    let failedIDs: [ActivityEventID]
}

/// Greenfield-backed Activity repository.
///
/// Contract (public probe + auth inventory, VPS source pending):
/// - `GET /v1/notifications` — authenticated timeline (All / Mentions)
/// - `GET /v1/profiles/me/follow-requests` — authenticated Requests mode (cursor page)
/// - `POST /v1/notifications/:id/read`
/// - `POST /v1/notifications/read-all`
/// - Accept: `POST /v1/follow-requests/:requestId/accept`
/// - Decline: `POST /v1/follow-requests/:requestId/reject`
///   (falls back to the actor follow routes only when a payload carries no request id)
///
/// Public `GET /v1/activity` is a static demo seed and is **not** used for signed-in acceptance.
actor GreenfieldActivityRepository: ActivityRepository {
    private let client: GreenfieldClient
    private var cache: [ActivityMode: ActivityPage] = [:]

    init(client: GreenfieldClient) {
        self.client = client
    }

    /// Events per page (`limit=` on the timeline endpoints).
    private static let pageSize = 30
    /// Upper bound on pages scanned to fill one filtered page. A selective
    /// filter can still come back short; `loadMore` continues from the
    /// returned cursor, so nothing is skipped, just fetched later.
    private static let maxFilterFillPages = 4
    /// Concurrent per-event read POSTs in a batched mark-read.
    private static let markReadConcurrency = 4

    func cachedPage(mode: ActivityMode) -> ActivityPage? { cache[mode] }

    func page(mode: ActivityMode, cursor: String?, filter: ActivityFilter?) async throws -> ActivityPage {
        guard let filter else {
            let page = try await loadPage(mode: mode, cursor: cursor)
            if cursor == nil { cache[mode] = page }
            return page
        }
        // Filtered: the server has no per-type filter (only `mode`), so a
        // single 30-event page can come back nearly empty for a selective
        // filter while matching events remain. Keep paging (bounded) until
        // the page is full or the timeline runs out, and return the cursor
        // *after* the last page scanned so loadMore continues where this
        // call stopped instead of re-scanning the same pages.
        var events: [ActivityEvent] = []
        var nextCursor = cursor
        var unreadCount: Int?
        var pagesFetched = 0
        while events.count < Self.pageSize && pagesFetched < Self.maxFilterFillPages {
            let raw = try await loadPage(mode: mode, cursor: nextCursor)
            if pagesFetched == 0 { unreadCount = raw.unreadCount }
            events.append(contentsOf: raw.events.filter(filter.matches))
            nextCursor = raw.nextCursor
            pagesFetched += 1
            if nextCursor == nil { break }
        }
        let filled = ActivityPage(events: events, nextCursor: nextCursor, unreadCount: unreadCount)
        if cursor == nil { cache[mode] = filled }
        return filled
    }

    private func loadPage(mode: ActivityMode, cursor: String?) async throws -> ActivityPage {
        switch mode {
        case .requests:
            return try await loadRequests(cursor: cursor)
        case .mentions:
            return try await loadNotifications(mode: "mentions", cursor: cursor)
        case .all:
            return try await loadNotifications(mode: nil, cursor: cursor)
        }
    }

    func markRead(_ id: ActivityEventID) async throws {
        try await postMarkRead(id)
        mutateCache { event in
            guard event.id == id else { return event }
            return ActivityEvent(
                id: event.id, kind: event.kind, actor: event.actor, actors: event.actors,
                createdAt: event.createdAt, isRead: true, subject: event.subject, preview: event.preview,
                destination: event.destination, descriptionText: event.descriptionText,
                groupHint: event.groupHint, requestID: event.requestID, priority: event.priority,
                isAnnouncement: event.isAnnouncement
            )
        }
    }

    /// One POST per event, but concurrent (bounded) instead of sequential:
    /// a 12-event cluster costs ~3 rounds of 4 in-flight requests rather
    /// than 12 round trips back-to-back. There is no batch-by-IDs endpoint
    /// on the server (only per-event `POST /v1/notifications/:id/read` and
    /// `POST /v1/notifications/read-all`, which would also mark unseen
    /// pages read), so this parallelises rather than collapsing to one call.
    /// Successful IDs are marked read in the cache in a single pass.
    func markRead(_ ids: [ActivityEventID]) async throws {
        let pending = Array(Set(ids))
        guard !pending.isEmpty else { return }
        var failed: [ActivityEventID] = []
        for start in stride(from: 0, to: pending.count, by: Self.markReadConcurrency) {
            let end = min(start + Self.markReadConcurrency, pending.count)
            let chunk = pending[start..<end]
            let chunkFailed = await withTaskGroup(of: ActivityEventID?.self) { group in
                for id in chunk {
                    group.addTask {
                        do {
                            try await self.postMarkRead(id)
                            return nil
                        } catch {
                            return id
                        }
                    }
                }
                var out: [ActivityEventID] = []
                for await result in group {
                    if let id = result { out.append(id) }
                }
                return out
            }
            failed.append(contentsOf: chunkFailed)
        }
        let succeeded = Set(pending).subtracting(Set(failed))
        if !succeeded.isEmpty {
            mutateCache { event in
                succeeded.contains(event.id) ? Self.read(event) : event
            }
        }
        if !failed.isEmpty {
            throw ActivityBatchMarkReadError(failedIDs: failed)
        }
    }

    private func postMarkRead(_ id: ActivityEventID) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/notifications/\(Self.pathEscaped(id))/read",
            body: .object([:])
        )
    }

    func markAllRead(mode: ActivityMode?) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/notifications/read-all",
            body: mode.map { .object(["mode": .string($0.rawValue)]) } ?? .object([:])
        )
        mutateCache { event in
            ActivityEvent(
                id: event.id, kind: event.kind, actor: event.actor, actors: event.actors,
                createdAt: event.createdAt, isRead: true, subject: event.subject, preview: event.preview,
                destination: event.destination, descriptionText: event.descriptionText,
                groupHint: event.groupHint, requestID: event.requestID, priority: event.priority,
                isAnnouncement: event.isAnnouncement
            )
        }
    }

    func acceptRequest(event: ActivityEvent) async throws {
        if let requestID = event.requestID, !requestID.isEmpty {
            let _: JSONValue = try await client.authenticatedJSON(
                "POST",
                path: "/v1/follow-requests/\(Self.pathEscaped(requestID))/accept",
                body: .object([:])
            )
            removeFromCache(id: event.id, mode: .requests)
            return
        }
        guard let actorID = event.actor?.id ?? event.actors.first?.id else {
            throw APIError.invalidResponse
        }
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/profiles/\(Self.pathEscaped(actorID))/follow",
            body: .object([:])
        )
        removeFromCache(id: event.id, mode: .requests)
    }

    func declineRequest(event: ActivityEvent) async throws {
        if let requestID = event.requestID, !requestID.isEmpty {
            let _: JSONValue = try await client.authenticatedJSON(
                "POST",
                path: "/v1/follow-requests/\(Self.pathEscaped(requestID))/reject",
                body: .object([:])
            )
            removeFromCache(id: event.id, mode: .requests)
            return
        }
        guard let actorID = event.actor?.id ?? event.actors.first?.id else {
            throw APIError.invalidResponse
        }
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/profiles/\(Self.pathEscaped(actorID))/follow",
            body: nil
        )
        removeFromCache(id: event.id, mode: .requests)
    }

    func dismissNotification(_ id: ActivityEventID) async throws {
        try await trayMove(id, action: "dismiss", body: .object([:]))
    }

    func restoreNotification(_ id: ActivityEventID) async throws {
        try await trayMove(id, action: "restore", body: .object([:]))
    }

    func snoozeNotification(_ id: ActivityEventID, hours: Int) async throws {
        try await trayMove(id, action: "snooze", body: .object(["hours": .number(Double(hours))]))
    }

    private func trayMove(_ id: ActivityEventID, action: String, body: JSONValue) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/notifications/\(Self.pathEscaped(id))/\(action)",
            body: body
        )
        // A cleared or snoozed row must not come back from a cached page.
        for mode in ActivityMode.allCases { removeFromCache(id: id, mode: mode) }
    }

    // MARK: - Private

    private func loadNotifications(mode: String?, cursor: String?) async throws -> ActivityPage {
        var path = "/v1/notifications?limit=\(Self.pageSize)"
        if let mode { path += "&mode=\(mode)" }
        if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "&cursor=\(encoded)"
        }
        let value = try await client.authenticatedJSON("GET", path: path)
        return ActivityPayloadDecoder.page(from: value, defaultKindHint: mode == "mentions" ? .mention : nil)
    }

    private func loadRequests(cursor: String?) async throws -> ActivityPage {
        var path = "/v1/profiles/me/follow-requests?limit=\(Self.pageSize)"
        if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "&cursor=\(encoded)"
        }
        let value = try await client.authenticatedJSON("GET", path: path)
        return ActivityPayloadDecoder.page(from: value, defaultKindHint: .followRequest)
    }

    private func mutateCache(_ transform: (ActivityEvent) -> ActivityEvent) {
        for mode in ActivityMode.allCases {
            guard let page = cache[mode] else { continue }
            cache[mode] = ActivityPage(
                events: page.events.map(transform),
                nextCursor: page.nextCursor,
                unreadCount: page.unreadCount
            )
        }
    }

    private func removeFromCache(id: ActivityEventID, mode: ActivityMode) {
        guard let page = cache[mode] else { return }
        cache[mode] = ActivityPage(
            events: page.events.filter { $0.id != id },
            nextCursor: page.nextCursor,
            unreadCount: page.unreadCount
        )
    }

    nonisolated private static func read(_ event: ActivityEvent) -> ActivityEvent {
        ActivityEvent(
            id: event.id, kind: event.kind, actor: event.actor, actors: event.actors,
            createdAt: event.createdAt, isRead: true, subject: event.subject, preview: event.preview,
            destination: event.destination, descriptionText: event.descriptionText,
            groupHint: event.groupHint, requestID: event.requestID, priority: event.priority,
            isAnnouncement: event.isAnnouncement
        )
    }

    nonisolated private static func pathEscaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }
}

enum ActivityPayloadDecoder {
    static func page(from value: JSONValue, defaultKindHint: ActivityEventKind? = nil) -> ActivityPage {
        let items: [JSONValue]
        let nextCursor: String?
        let unread: Int?

        if case .array(let array) = value {
            items = array
            nextCursor = nil
            unread = nil
        } else {
            if case .array(let array) = value["items"] { items = array }
            else if case .array(let array) = value["notifications"] { items = array }
            else if case .array(let array) = value["requests"] { items = array }
            else if case .array(let array) = value["events"] { items = array }
            else { items = [] }
            nextCursor = value["nextCursor"]?.string ?? value["next_cursor"]?.string ?? value["cursor"]?.string
            if case .number(let n) = value["unreadCount"] { unread = Int(n) }
            else if case .number(let n) = value["unread_count"] { unread = Int(n) }
            else { unread = nil }
        }

        let events = items.compactMap { decodeEvent($0, defaultKindHint: defaultKindHint) }
        return ActivityPage(events: events, nextCursor: nextCursor, unreadCount: unread)
    }

    static func decodeEvent(_ value: JSONValue, defaultKindHint: ActivityEventKind? = nil) -> ActivityEvent? {
        let id = value["id"]?.string
            ?? value["notificationId"]?.string
            ?? value["requestId"]?.string
            ?? value["request_id"]?.string
        guard let id else { return nil }

        let typeRaw = value["type"]?.string
            ?? value["kind"]?.string
            ?? value["eventType"]?.string
            ?? defaultKindHint?.rawValue
            ?? "unknown"
        let kind = ActivityEventKind(parsing: typeRaw)

        let actors = decodeActors(value)
        let actor = actors.first
        let createdAt = decodeDate(
            value["createdAt"]?.string
                ?? value["created_at"]?.string
                ?? value["timestamp"]?.string
                ?? value["occurredAt"]?.string
        ) ?? Date()

        let isRead: Bool = {
            if case .bool(let v) = value["isRead"] { return v }
            if case .bool(let v) = value["read"] { return v }
            if case .bool(let v) = value["is_read"] { return v }
            if value["readAt"]?.string != nil { return true }
            return false
        }()

        // Find 449, client fallback only: a type this version does not
        // recognise is never dressed up as a known one. The server's own
        // non-empty words are shown verbatim when it sent any; otherwise
        // the row says plainly that this version cannot show it yet
        // (defaultDescription). Supported-types negotiation and server
        // fallback templates are server work, not claimed here.
        // `admin_announcement` also parses to .unknown, but it IS
        // recognised (isAnnouncement below), so it keeps its behaviour.
        let isUnrecognised = kind == .unknown && typeRaw != "admin_announcement"
        let serverDescription = [value["description"]?.string, value["body"]?.string,
                                 value["message"]?.string, value["title"]?.string]
            .compactMap { $0 }
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let description = serverDescription
            ?? (typeRaw == "admin_announcement" ? "sent an announcement" : defaultDescription(for: kind))

        let previewText = value["preview"]?.string
            ?? value["excerpt"]?.string
            ?? value["previewText"]?.string
        let thumb = (value["thumbnailUrl"]?.string ?? value["mediaUrl"]?.string ?? value["preview"]?["url"]?.string)
            .flatMap(URL.init(string:))
        // Find 449: an unrecognised type shows its description words
        // only, never a preview or thumbnail whose meaning (or audience)
        // this version cannot judge.
        let preview = isUnrecognised ? nil
            : (previewText != nil || thumb != nil) ? ActivityPreview(text: previewText, thumbnailURL: thumb) : nil

        // Find 449: ids in an unrecognised payload are not interpreted.
        // Guessing a post, module or identity destination (or a request
        // to accept) from a type we do not understand could offer an
        // action the server never meant, so the row offers none.
        let subject = isUnrecognised ? nil : decodeSubject(value)
        let destination = isUnrecognised
            ? .none
            : decodeDestination(kind: kind, value: value, subject: subject, actor: actor)
        let requestID = isUnrecognised
            ? nil
            : value["requestId"]?.string ?? value["request_id"]?.string ?? (kind.isRequest ? id : nil)

        return ActivityEvent(
            id: id,
            kind: kind,
            actor: actor,
            actors: actors,
            createdAt: createdAt,
            isRead: isRead,
            subject: subject,
            preview: preview,
            destination: destination,
            descriptionText: description,
            groupHint: value["group"]?.string,
            requestID: requestID,
            priority: decodePriority(value),
            isAnnouncement: typeRaw == "admin_announcement"
        )
    }

    /// Only a tier AND its recorded reason count; a server that sends
    /// neither (or an unknown tier) leaves the row unlabelled.
    private static func decodePriority(_ value: JSONValue) -> ActivityPriority? {
        guard let raw = value["priorityTier"]?.string,
              let tier = NotificationPriorityTier(rawValue: raw),
              let reason = value["priorityReason"]?.string, !reason.isEmpty else { return nil }
        return ActivityPriority(tier: tier, reason: reason, digestDueAt: decodeDate(value["digestDueAt"]?.string))
    }

    private static func decodeActors(_ value: JSONValue) -> [ActivityActor] {
        var result: [ActivityActor] = []
        if let single = value["actor"], let actor = decodeActor(single) {
            result.append(actor)
        }
        if case .array(let array) = value["actors"] {
            result.append(contentsOf: array.compactMap(decodeActor))
        }
        if let from = value["from"] ?? value["requester"] ?? value["account"] ?? value["profile"],
           let actor = decodeActor(from) {
            if !result.contains(where: { $0.id == actor.id }) { result.append(actor) }
        }
        return result
    }

    private static func decodeActor(_ value: JSONValue) -> ActivityActor? {
        let id = value["id"]?.string ?? value["accountId"]?.string ?? value["userId"]?.string
        guard let id else { return nil }
        let display = value["displayName"]?.string
            ?? value["name"]?.string
            ?? value["handle"]?.string
            ?? "Member"
        let handle = value["handle"]?.string ?? value["primaryHandle"]?.string
        let avatar = (value["avatarUrl"]?.string ?? value["avatar"]?.string).flatMap(URL.init(string:))
        return ActivityActor(id: id, handle: handle, displayName: display, avatarURL: avatar)
    }

    private static func decodeSubject(_ value: JSONValue) -> ActivitySubject? {
        if let postId = value["postId"]?.string ?? value["post_id"]?.string ?? value["subject"]?["postId"]?.string {
            let title = value["preview"]?.string ?? value["subject"]?["title"]?.string
            return ActivitySubject(kind: .post, id: postId, title: title)
        }
        if let moduleId = value["moduleId"]?.string ?? value["module_id"]?.string {
            return ActivitySubject(kind: .module, id: moduleId, title: value["preview"]?.string)
        }
        if let profileId = value["profileId"]?.string ?? value["targetAccountId"]?.string {
            return ActivitySubject(kind: .profile, id: profileId, title: nil,
                                   handle: value["profileHandle"]?.string ?? value["targetHandle"]?.string ?? value["handle"]?.string)
        }
        if let subject = value["subject"], let id = subject["id"]?.string {
            let kind = ActivitySubjectKind(rawValue: subject["kind"]?.string ?? subject["type"]?.string ?? "system") ?? .system
            return ActivitySubject(kind: kind, id: id, title: subject["title"]?.string,
                                   handle: subject["handle"]?.string ?? subject["primaryHandle"]?.string)
        }
        return nil
    }

    private static func decodeDestination(
        kind: ActivityEventKind,
        value: JSONValue,
        subject: ActivitySubject?,
        actor: ActivityActor?
    ) -> ActivityDestination {
        if kind.isRequest { return .activityRequests }
        if let subject {
            switch subject.kind {
            case .post, .comment: return .post(subject.id)
            case .profile: return .profile(subject.routeID)
            case .module: return .module(subject.id)
            case .request: return .activityRequests
            case .team, .system: break
            }
        }
        if let postId = value["postId"]?.string { return .post(postId) }
        if let moduleId = value["moduleId"]?.string { return .module(moduleId) }
        if kind == .follow || kind == .followAccepted, let actor {
            return .profile(actor.routeID)
        }
        if let actor, kind == .mention { return .profile(actor.routeID) }
        return .none
    }

    private static func decodeDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        return ModulaISODate.parse(raw)
    }

    private static func defaultDescription(for kind: ActivityEventKind) -> String {
        switch kind {
        case .like: "liked your post"
        case .reaction: "reacted to your post"
        case .comment: "commented on your post"
        case .mention: "mentioned you"
        case .repost: "reposted your post"
        case .share: "shared your post"
        case .follow: "started following you"
        case .followRequest: "wants to follow you"
        case .followAccepted: "accepted your follow request"
        case .teamInvite: "invited you to a team"
        case .moduleEvent, .moduleUpdate: "updated a module"
        case .moliboo: "sent a Moliboo moment"
        case .system: "sent a system notice"
        case .unknown: "sent new activity this version of modula cannot show yet"
        }
    }
}
