import Foundation
import SwiftUI

/// P13 — scheduled posts, server contract (migration 151, server PR #368).
///
/// - `POST /v1/me/scheduled-posts` — body is the post content + `publishAt`
///   (ISO 8601) + optional `idempotencyKey`. Answers `{ scheduledPost: {...} }`
///   with `state: 'pending'`.
/// - `GET /v1/me/scheduled-posts?state=pending&limit=50` — cursor page
///   `{ items, nextCursor, hasMore }`. Filter by `state`.
/// - `GET /v1/me/scheduled-posts/:id` — one scheduled post.
/// - `PATCH /v1/me/scheduled-posts/:id` — reschedule / edit content; the body
///   carries `expectedVersion`.
/// - `DELETE /v1/me/scheduled-posts/:id?expectedVersion=N` — cancel.
/// - `POST /v1/me/scheduled-posts/:id/send-now` — publish immediately.
/// - `POST /v1/me/scheduled-posts/:id/retry` — queue a failed post again
///   (find 179); `expectedVersion` plus an optional `publishAt`. Cancel
///   accepts a failed post too, so a dead row can be discarded.
/// Responses wrap the DTO as `{ scheduledPost: {...} }`. On a version conflict
/// the server returns 409 CONFLICT: reload and surface it, never silently
/// retry with a stale version. Cancel checks the state before the version
/// and answers the same 409 CONFLICT for both, so a server without the
/// retry route refuses a failed row with a code the wire cannot tell apart
/// from a stale version; the store refetches the row to tell them apart.
///
/// There is no `scheduledAt` anywhere on the wire: the server ignores it on
/// POST /v1/posts (the post publishes immediately) and rejects it as an
/// unknown field in the draft sync body. `scheduledAt` survives only as a
/// local-only field on the draft model; the wire field is `publishAt`.
enum ScheduledPostState: String, Codable, CaseIterable, Sendable {
    case pending, publishing, sent, failed, cancelled

    var title: String {
        switch self {
        case .pending: "Pending"
        case .publishing: "Publishing"
        case .sent: "Sent"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        }
    }
}

struct ScheduledPost: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String
    var text: String
    var publishAt: Date
    var state: ScheduledPostState
    var version: Int
    var publishedPostId: String?
    var failureReason: String?
    var attempts: Int
    var feed: String?
    var audience: String?
    var replyPermission: String?
    var publishToAtproto: Bool

    var preview: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Scheduled post" : String(trimmed.prefix(80))
    }

    var isPending: Bool { state == .pending }

    /// Find 179: the server's failure code in plain language. The raw code
    /// ("attempts-exhausted") used to be shown as-is; an unknown or missing
    /// code says only what is known, never a guessed cause.
    static func plainFailureReason(forCode code: String?) -> String {
        switch code {
        case "attachment-unavailable":
            "A photo or video is no longer available."
        case "attempts-exhausted":
            "modula couldn’t publish this after several tries."
        case "author-unavailable":
            "The account that scheduled this wasn’t available when it was due."
        default:
            "modula couldn’t publish this post."
        }
    }

    var plainFailureReason: String { Self.plainFailureReason(forCode: failureReason) }

    /// The honest rescue when the media is gone: the text, audience, feed
    /// and reply permission as a brand-new draft. No media comes with it
    /// (this DTO never carried the attachments), no schedule, and no server
    /// binding, so it cannot be mistaken for the scheduled post itself.
    /// A missing audience stays empty, which the draft model reads as
    /// Only Me rather than guessing Everyone. Nil when there is no text.
    func textOnlyDraft(id: String = UUID().uuidString, now: Date = Date()) -> PostDraft? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return PostDraft(
            id: id,
            text: text,
            mediaReferences: [],
            audience: audience ?? "",
            lastEdited: now,
            feed: feed ?? "following",
            replyPermission: replyPermission ?? "everyone",
            publishToATProto: publishToAtproto
        )
    }

    /// Tolerates the `{ scheduledPost: {...} }` wrapper as well as a bare DTO.
    /// (`authenticatedJSON` already unwraps the `{ ok, data }` envelope.)
    static func decode(_ value: JSONValue) -> ScheduledPost? {
        let payload = value["scheduledPost"] ?? value
        guard let id = payload["id"]?.string,
              let publishAt = SocialPayloadDecoder.decodeDate(payload["publishAt"]?.string) else {
            return nil
        }
        return ScheduledPost(
            id: id,
            text: payload["text"]?.string ?? payload["caption"]?.string ?? "",
            publishAt: publishAt,
            state: ScheduledPostState(rawValue: payload["state"]?.string ?? "pending") ?? .pending,
            version: payload["version"]?.int ?? 1,
            publishedPostId: payload["publishedPostId"]?.string,
            failureReason: payload["failureReason"]?.string,
            attempts: payload["attempts"]?.int ?? 0,
            feed: payload["feed"]?.string,
            audience: payload["audience"]?.string,
            replyPermission: payload["replyPermission"]?.string,
            publishToAtproto: payload["publishToAtproto"]?.bool ?? false
        )
    }
}

/// Find 179: the zone a scheduled time is being shown in, named. The
/// instant was always correct (ISO 8601 to TIMESTAMPTZ), but nothing said
/// which zone rendered it, so travel silently re-rendered the same instant
/// unexplained. This is display truth only: no chosen zone is stored, and
/// the label never claims the post was scheduled in this zone.
enum ScheduledPostTimeZone {
    static func label(_ timeZone: TimeZone = .current) -> String { timeZone.identifier }

    static func line(for date: Date, timeZone: TimeZone = .current) -> String {
        let style = Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: timeZone)
        return "\(date.formatted(style)) · \(label(timeZone))"
    }

    /// Find 417: one preview sentence naming the exact instant the
    /// server will be given and the zone it is shown in. Callers pass
    /// the effective date, so a Quiet Hours adjustment is the time
    /// named here, never the raw picker selection. Display truth only,
    /// as above: no chosen zone is stored with the post.
    static func previewSentence(for date: Date, timeZone: TimeZone = .current) -> String {
        "This post will be sent \(line(for: date, timeZone: timeZone))."
    }
}

struct ScheduledPostPage: Sendable {
    var items: [ScheduledPost]
    var nextCursor: String?
}

/// Read/cancel side of scheduling. Creating a scheduled post goes through
/// `PublishingRepository.schedule` (it shares the publish path and its media upload).
protocol ScheduledPostRepository: Sendable {
    func list(state: ScheduledPostState?, cursor: String?) async throws -> ScheduledPostPage
    func fetch(id: String) async throws -> ScheduledPost
    func cancel(id: String, version: Int) async throws -> ScheduledPost
    func update(id: String, expectedVersion: Int, publishAt: Date?, text: String?) async throws -> ScheduledPost
    func sendNow(id: String) async throws -> ScheduledPost
    func retry(id: String, expectedVersion: Int, publishAt: Date?) async throws -> ScheduledPost
}

struct GreenfieldScheduledPostRepository: ScheduledPostRepository {
    var client: GreenfieldClient

    func list(state: ScheduledPostState?, cursor: String?) async throws -> ScheduledPostPage {
        var components = URLComponents()
        var queryItems = [URLQueryItem(name: "limit", value: "50")]
        if let state { queryItems.append(URLQueryItem(name: "state", value: state.rawValue)) }
        if let cursor { queryItems.append(URLQueryItem(name: "cursor", value: cursor)) }
        components.queryItems = queryItems
        let path = "/v1/me/scheduled-posts?\(components.percentEncodedQuery ?? "limit=50")"
        let value = try await client.authenticatedJSON("GET", path: path)
        let items = (value["items"]?.array ?? []).compactMap(ScheduledPost.decode)
        return ScheduledPostPage(items: items, nextCursor: value["nextCursor"]?.string)
    }

    func fetch(id: String) async throws -> ScheduledPost {
        let value = try await client.authenticatedJSON("GET", path: Self.path(id))
        guard let post = ScheduledPost.decode(value) else { throw APIError.invalidResponse }
        return post
    }

    func cancel(id: String, version: Int) async throws -> ScheduledPost {
        let value = try await client.authenticatedJSON(
            "DELETE",
            path: "\(Self.path(id))?expectedVersion=\(version)"
        )
        guard let post = ScheduledPost.decode(value) else { throw APIError.invalidResponse }
        return post
    }

    func update(id: String, expectedVersion: Int, publishAt: Date?, text: String?) async throws -> ScheduledPost {
        var body: [String: JSONValue] = ["expectedVersion": .number(Double(expectedVersion))]
        if let publishAt { body["publishAt"] = .string(ModulaISODate.string(publishAt)) }
        if let text { body["text"] = .string(text) }
        let value = try await client.authenticatedJSON("PATCH", path: Self.path(id), body: .object(body))
        guard let post = ScheduledPost.decode(value) else { throw APIError.invalidResponse }
        return post
    }

    func sendNow(id: String) async throws -> ScheduledPost {
        let value = try await client.authenticatedJSON("POST", path: "\(Self.path(id))/send-now", body: .object([:]))
        guard let post = ScheduledPost.decode(value) else { throw APIError.invalidResponse }
        return post
    }

    func retry(id: String, expectedVersion: Int, publishAt: Date?) async throws -> ScheduledPost {
        var body: [String: JSONValue] = ["expectedVersion": .number(Double(expectedVersion))]
        if let publishAt { body["publishAt"] = .string(ModulaISODate.string(publishAt)) }
        let value = try await client.authenticatedJSON("POST", path: "\(Self.path(id))/retry", body: .object(body))
        guard let post = ScheduledPost.decode(value) else { throw APIError.invalidResponse }
        return post
    }

    nonisolated private static func path(_ id: String) -> String {
        let escaped = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return "/v1/me/scheduled-posts/\(escaped)"
    }
}

/// In-memory list behind the Drafts library's Scheduled section. The server is the
/// source of truth; `noteScheduled` only avoids a refetch right after scheduling.
@MainActor @Observable
final class ScheduledPostsStore {
    private(set) var items: [ScheduledPost] = []
    private(set) var isLoading = false
    private(set) var loadError: String?
    private(set) var nextCursor: String?
    var filter: ScheduledPostState = .pending

    /// Shown when a cancel/reschedule/send-now hits a version conflict: the
    /// schedule changed on the server (another device, or the worker moved it).
    static let versionConflictMessage = "This schedule changed — review and try again."

    /// A retry the server refused while the post is still failed: its media
    /// is gone, or the pending cap is full. The wire message names which,
    /// but `APIError` keeps only the code, so this names both.
    static let retryRefusedMessage =
        "modula couldn’t queue this again. A photo or video may no longer be available, or you may already have 50 pending scheduled posts. You can copy the text to a new draft."

    /// A failed row the server refused to discard while it was still
    /// failed at the exact version sent: that server only cancels pending
    /// posts. It is not a version conflict, and reviewing the unchanged
    /// row will never make it one, so say what is actually unavailable.
    /// Discard stays offered, so it simply works once the server updates.
    static let discardUnavailableMessage =
        "Discarding a failed post isn’t available on this server yet."

    /// The discard was refused and the row could not be refetched, so
    /// neither a change nor an old server can honestly be claimed.
    static let discardUncheckedMessage =
        "modula couldn’t discard this failed post or check whether it changed. Try again."

    /// The Board's own read: pending and failed, fetched by state and
    /// kept apart from `items`/`filter` above. The Drafts list shows one
    /// filter at a time, so a widget reading `items` would show Sent or
    /// Cancelled rows under "Scheduled", and a widget calling `load()`
    /// or `setFilter` would move the list out from under the person.
    struct BoardSnapshot: Equatable, Sendable {
        var pending: [ScheduledPost] = []
        var failed: [ScheduledPost] = []
        /// The repository pages at 50: when a cursor came back, the rows
        /// here are a page, not a total, and the tile must say "50+"
        /// rather than print the page size as fact.
        var pendingHasMore = false
        var failedHasMore = false
        var next: ScheduledPost? { pending.min { $0.publishAt < $1.publishAt } }
        var pendingCountText: String { pendingHasMore ? "\(pending.count)+" : "\(pending.count)" }
        var failedCountText: String { failedHasMore ? "\(failed.count)+" : "\(failed.count)" }
    }

    private(set) var boardSnapshot: BoardSnapshot?
    private(set) var boardIsLoading = false
    private(set) var boardLoadError: String?
    private var boardLoadedAt: Date?
    /// Moved by account change, so a snapshot fetched for the departing
    /// account can never land under the next one.
    private var boardGeneration = 0

    func loadBoardSnapshotIfNeeded(now: Date = Date()) async {
        if let boardLoadedAt, boardSnapshot != nil, now.timeIntervalSince(boardLoadedAt) < 300 { return }
        guard !boardIsLoading else { return }
        boardIsLoading = true
        defer { boardIsLoading = false }
        let generation = boardGeneration
        do {
            let pending = try await repository.list(state: .pending, cursor: nil)
            let failed = try await repository.list(state: .failed, cursor: nil)
            guard generation == boardGeneration else { return }
            boardSnapshot = BoardSnapshot(
                pending: pending.items.sorted { $0.publishAt < $1.publishAt },
                failed: failed.items.sorted { $0.publishAt > $1.publishAt },
                pendingHasMore: pending.nextCursor != nil,
                failedHasMore: failed.nextCursor != nil)
            boardLoadedAt = now
            boardLoadError = nil
        } catch {
            guard generation == boardGeneration else { return }
            boardLoadError = (error as? APIError)?.userFacingMessage ?? "Couldn’t load scheduled posts."
        }
    }

    private let repository: any ScheduledPostRepository

    init(repository: any ScheduledPostRepository) {
        self.repository = repository
    }

    /// Sign-out / account switch: drop the previous account's scheduled posts
    /// (including their text) so the next account never sees them in Drafts
    /// while its own first load runs — or indefinitely, when that load fails.
    /// This store is in-memory only; the server is the source of truth and it
    /// owns no files or defaults of its own (scheduled posts do not persist
    /// through DraftStore), so clearing memory is the complete purge here.
    func resetForAccountChange() {
        items = []
        isLoading = false
        loadError = nil
        nextCursor = nil
        filter = .pending
        boardSnapshot = nil
        boardIsLoading = false
        boardLoadError = nil
        boardLoadedAt = nil
        boardGeneration += 1
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await repository.list(state: filter, cursor: nil)
            items = page.items.sorted { $0.publishAt < $1.publishAt }
            nextCursor = page.nextCursor
            loadError = nil
        } catch {
            loadError = (error as? APIError)?.userFacingMessage ?? "Couldn’t load scheduled posts."
        }
    }

    func loadMore() async {
        guard !isLoading, let cursor = nextCursor else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await repository.list(state: filter, cursor: cursor)
            var merged = items
            for post in page.items where !merged.contains(where: { $0.id == post.id }) {
                merged.append(post)
            }
            items = merged.sorted { $0.publishAt < $1.publishAt }
            nextCursor = page.nextCursor
        } catch {
            loadError = (error as? APIError)?.userFacingMessage ?? "Couldn’t load scheduled posts."
        }
    }

    func setFilter(_ state: ScheduledPostState) async {
        guard state != filter else { return }
        filter = state
        await load()
    }

    func noteScheduled(_ post: ScheduledPost) {
        // Only track posts that belong in the current filter; the list reloads
        // from the server whenever Drafts opens.
        guard post.state == filter else { return }
        items.removeAll { $0.id == post.id }
        items.append(post)
        items.sort { $0.publishAt < $1.publishAt }
    }

    func cancel(id: String) async -> Bool {
        guard let post = items.first(where: { $0.id == id }) else { return false }
        do {
            _ = try await repository.cancel(id: id, version: post.version)
            items.removeAll { $0.id == id }
            loadError = nil
            HapticEngine.shared.play(.success)
            return true
        } catch {
            if Self.isConflict(error), post.state == .failed {
                // Cancel checks state before version and uses 409 CONFLICT
                // for both, so the code alone cannot separate a stale
                // version from a server that only cancels pending posts.
                // The row itself can: still failed at the exact version
                // sent means the state was refused (a current server would
                // have discarded it); a different version or state is the
                // real change the conflict message describes.
                if let fresh = try? await repository.fetch(id: id) {
                    await load()
                    loadError = fresh.state == .failed && fresh.version == post.version
                        ? Self.discardUnavailableMessage
                        : Self.versionConflictMessage
                } else {
                    loadError = Self.discardUncheckedMessage
                }
            } else if Self.isVersionConflict(error) {
                await load()
                loadError = Self.versionConflictMessage
            } else {
                loadError = (error as? APIError)?.userFacingMessage ?? "Couldn’t cancel that scheduled post."
            }
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    /// Move a pending post to a new time. On a version conflict the list reloads
    /// and the conflict is surfaced; the stale version is never retried.
    func reschedule(id: String, to date: Date) async -> Bool {
        guard let post = items.first(where: { $0.id == id }) else { return false }
        do {
            let updated = try await repository.update(id: id, expectedVersion: post.version, publishAt: date, text: nil)
            replace(updated)
            loadError = nil
            HapticEngine.shared.play(.success)
            return true
        } catch {
            if Self.isVersionConflict(error) {
                await load()
                loadError = Self.versionConflictMessage
            } else {
                loadError = (error as? APIError)?.userFacingMessage ?? "Couldn’t reschedule that post."
            }
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    /// Publish a pending post right now, ahead of schedule.
    func sendNow(id: String) async -> Bool {
        do {
            let updated = try await repository.sendNow(id: id)
            replace(updated)
            loadError = nil
            HapticEngine.shared.play(.success)
            return true
        } catch {
            if Self.isVersionConflict(error) {
                await load()
                loadError = Self.versionConflictMessage
            } else {
                loadError = (error as? APIError)?.userFacingMessage ?? "Couldn’t send that post now."
            }
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    /// Queue a failed post again, now or at a chosen time. The server
    /// re-validates the attachments and the pending cap before queueing, so
    /// a refusal here is real information, not a version conflict in
    /// disguise: a stale version answers REVISION_CONFLICT, the rest are
    /// CONFLICT, and this client keeps only the code, so the copy names
    /// both remaining causes instead of picking one.
    func retry(id: String, publishAt: Date? = nil) async -> Bool {
        guard let post = items.first(where: { $0.id == id }), post.state == .failed else { return false }
        do {
            let updated = try await repository.retry(id: id, expectedVersion: post.version, publishAt: publishAt)
            replace(updated)
            loadError = nil
            HapticEngine.shared.play(.success)
            return true
        } catch {
            if Self.isRevisionConflict(error) {
                await load()
                loadError = Self.versionConflictMessage
            } else if Self.isConflict(error) {
                await load()
                loadError = items.contains(where: { $0.id == id && $0.state == .failed })
                    ? Self.retryRefusedMessage
                    : Self.versionConflictMessage
            } else {
                loadError = (error as? APIError)?.userFacingMessage ?? "Couldn’t try that post again."
            }
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    private func replace(_ post: ScheduledPost) {
        if let index = items.firstIndex(where: { $0.id == post.id }) {
            // A post that left the current filter (e.g. sent while viewing
            // pending) drops out of the list instead of lingering.
            if post.state == filter {
                items[index] = post
                items.sort { $0.publishAt < $1.publishAt }
            } else {
                items.remove(at: index)
            }
        } else if post.state == filter {
            noteScheduled(post)
        }
    }

    /// The older mutations answer a stale `expectedVersion` with 409
    /// CONFLICT, so any 409 from them is read as a change. Retry must not
    /// use this: it has other 409s, and its stale version has its own code.
    /// Cancelling a failed post must not use it alone either: an old server
    /// refuses the state with the same code, so that path refetches first.
    nonisolated static func isVersionConflict(_ error: any Error) -> Bool {
        if case .rejected(409, _) = error as? APIError ?? .invalidResponse { return true }
        return false
    }

    nonisolated static func isRevisionConflict(_ error: any Error) -> Bool {
        (error as? APIError)?.code == "REVISION_CONFLICT"
    }

    nonisolated static func isConflict(_ error: any Error) -> Bool {
        if case .rejected(409, _) = error as? APIError ?? .invalidResponse { return true }
        return false
    }
}

// MARK: - Schedule picker

/// Date/time picker for the composer. The range is clamped to the schedule policy
/// (server: at least 1 minute out when capabilities were fetched; fallback: at
/// least 5 minutes out; at most 30 days out either way); the validator re-checks
/// on save, so a draft restored after its time passed cannot be scheduled in
/// the past.
struct PostScheduleSheet: View {
    var initial: Date?
    var policy: PostSchedulePolicy = .fallback
    var onSave: (Date) -> Void
    var onClear: () -> Void
    var onCancel: () -> Void

    @State private var selection: Date
    /// Slice C: on by default only when the person actually has Quiet
    /// Hours; turning it off posts at the exact time picked.
    @State private var respectQuietHours = QuietHoursWindow.stored().enabled
    private let quietWindow = QuietHoursWindow.stored()

    /// What will really be sent: the picked time, moved to the end of
    /// Quiet Hours when it falls inside them and the person left that
    /// on. Shown before saving, never applied silently.
    private var effectiveDate: Date {
        respectQuietHours
            ? DraftTimeMachineLogic.quietAdjusted(selection, window: quietWindow)
            : selection
    }

    init(initial: Date?, policy: PostSchedulePolicy = .fallback, onSave: @escaping (Date) -> Void, onClear: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.initial = initial
        self.policy = policy
        self.onSave = onSave
        self.onClear = onClear
        self.onCancel = onCancel
        _selection = State(initialValue: initial ?? Self.defaultDate())
    }

    /// Tomorrow at 09:00 — a useful default that is always inside the policy window.
    static func defaultDate(now: Date = Date()) -> Date {
        let calendar = Calendar.current
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) {
            return nine
        }
        return now.addingTimeInterval(3_600)
    }

    private var isValid: Bool { policy.isValid(effectiveDate) }

    var body: some View {
        Form {
            Section {
                DatePicker(
                    "Date and time",
                    selection: $selection,
                    in: policy.earliest()...policy.latest(),
                    displayedComponents: [.date, .hourAndMinute]
                )
                .datePickerStyle(.graphical)
                .accessibilityIdentifier("compose.schedule.date")
                if !isValid {
                    Text("Choose a time at least \(policy.minimumLeadDescription) from now, and no more than 30 days ahead.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section("Quick times") {
                ForEach(presets, id: \.title) { preset in
                    Button {
                        selection = preset.date
                        HapticEngine.shared.play(.selection)
                    } label: {
                        HStack {
                            Text(preset.title)
                            Spacer()
                            Text(preset.date.formatted(date: .abbreviated, time: .shortened))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("compose.schedule.preset.\(preset.title)")
                }
            }

            ScheduleEventStartSection(selection: $selection, policy: policy)

            if quietWindow.enabled || quietWindow.manualActive {
                Section {
                    Toggle("Hold during my Quiet Hours", isOn: $respectQuietHours)
                        .accessibilityIdentifier("compose.schedule.quietHours")
                    if respectQuietHours, effectiveDate != selection {
                        Text("That time is inside your Quiet Hours (\(QuietHoursWindow.clock(quietWindow.startMinutes))–\(QuietHoursWindow.clock(quietWindow.endMinutes))\(quietWindow.timezoneIdentifier.map { ", \($0)" } ?? "")). This post will go out \(effectiveDate.formatted(date: .abbreviated, time: .shortened)) instead.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("compose.schedule.quietAdjusted")
                    }
                    if quietWindow.manualActive, quietWindow.manualUntil == nil {
                        Text("Quiet Hours are on until you turn them off, so there is no end time to hold this post to. It will go out at the time shown.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Quiet Hours")
                } footer: {
                    Text("Your Quiet Hours from Settings, in their saved time zone. The adjusted time is what the server is given.")
                }
            }

            Section {
                // Finds 179/417: the exact effective instant and the
                // zone it is shown in, in one sentence, before saving.
                // It is this iPhone's zone; no chosen zone is stored.
                Text(ScheduledPostTimeZone.previewSentence(for: effectiveDate))
                    .font(.footnote.weight(.semibold))
                    .accessibilityIdentifier("compose.schedule.preview")
                Text("You can cancel it from Drafts until then.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Schedule post")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", action: onCancel)
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button("Schedule post", action: { onSave(effectiveDate) })
                    .buttonStyle(.modulaPrimary)
                    .frame(maxWidth: .infinity)
                    .disabled(!isValid)
                    .accessibilityIdentifier("compose.schedule.save")
                if initial != nil {
                    Button("Remove schedule", role: .destructive, action: onClear)
                        .accessibilityIdentifier("compose.schedule.clear")
                }
            }
            .padding()
        }
    }

    private struct Preset {
        var title: String
        var date: Date
    }

    private var presets: [Preset] {
        let now = Date()
        let calendar = Calendar.current
        var result: [Preset] = [Preset(title: "In 1 hour", date: now.addingTimeInterval(3_600))]
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) {
            result.append(Preset(title: "Tomorrow, 09:00", date: nine))
        }
        if let monday = calendar.nextDate(
            after: now,
            matching: DateComponents(hour: 9, minute: 0, weekday: 2),
            matchingPolicy: .nextTime
        ) {
            result.append(Preset(title: "Next Monday, 09:00", date: monday))
        }
        return result.filter { policy.isValid($0.date, now: now) }
    }
}
