import Foundation
import Observation

@MainActor @Observable
final class InMailStore {
    private let repository: any InMailRepository
    let capabilities: InMailBackendCapabilities

    private(set) var threads: [InMailThread] = []
    private(set) var loadState: MessagingLoadState = .idle
    /// Cursor for the next inbox page, and whether the server has more threads.
    /// The inbox used to be capped at the first 30 threads with no way to page.
    private(set) var nextCursor: String?
    private(set) var hasMore = false
    private(set) var loadingMore = false
    var query = ""
    var draft = InMailDraft()
    private(set) var sendState: MessageDeliveryState = .sent
    private(set) var sendError: String?
    private(set) var messages: [InMailThreadID: [InMailMessage]] = [:]
    private(set) var threadState: [InMailThreadID: MessagingLoadState] = [:]
    var replyDrafts: [InMailThreadID: String] = [:]
    /// Threads with a reply in flight. A second tap while a reply is sending
    /// is a no-op: without this, two taps 85 ms apart each posted their own
    /// message (2026-12-02 double-send — one tap, two "Hi"s, two SENT jobs).
    private(set) var replyingIDs: Set<InMailThreadID> = []
    /// Sending and failed replies, each owning its exact words and its
    /// idempotency key. Kept apart from the server messages so a thread
    /// refresh can merge those without touching a reply in flight or a
    /// failed card, and apart from `replyDrafts` so no completion handler
    /// ever writes to the live field.
    private(set) var replyAttempts: [InMailReplyAttempt] = []
    /// Bumped on account change. Thread and reply work captures it before
    /// its await and publishes nothing if it moved, so a slow answer for
    /// the previous account cannot land in the next account's mail. This
    /// covers the thread and reply regions only; list request ownership
    /// is separate work and is not claimed here.
    private var threadEpoch = 0
    /// When each reply the server acknowledged to this device was
    /// acknowledged, as a monotonic sequence. A thread load captures the
    /// sequence before its request starts, so a snapshot that began
    /// before an acknowledgement can be told apart from one that began
    /// after it: the first must not erase that reply, the second is the
    /// server's current truth and wins outright.
    private var replyAckSequence = 0
    private var locallyAcknowledged: [InMailThreadID: [InMailMessageID: Int]] = [:]
    private(set) var actionError: String?

    // MARK: - Pins (local-only triage)

    /// Pinned thread IDs, stored on this device only
    /// (`inmail.pinnedThreadIDs` in UserDefaults). There is no server pin
    /// route for In-Mail — chat has a `pinned_at` member column, a
    /// `chatPins` capability and a pin route (`POST /v1/conversations/:id/pin`),
    /// but that route is chat-scoped and 404s for In-Mail — so pins do
    /// not sync yet; a server pin route is the follow-up. A pinned thread
    /// stays in a fixed section at the top of the inbox until unpinned.
    private static let pinnedThreadIDsKey = "inmail.pinnedThreadIDs"
    private(set) var pinnedThreadIDs: Set<InMailThreadID> = [] {
        didSet { UserDefaults.standard.set(Array(pinnedThreadIDs), forKey: Self.pinnedThreadIDsKey) }
    }

    // MARK: - Folders (server migration 106)

    /// The list request the inbox is showing. Default: inbox, Primary tab.
    /// When the folders flag is off (`foldersDisabled`), requests are sent
    /// without folder params and the list is filtered locally instead.
    private(set) var filter = InMailListFilter()
    private(set) var folders: [InMailFolder] = []
    private(set) var systemCounts: [InMailSystemFolder: InMailFolderCounts] = [:]
    private(set) var foldersState: MessagingLoadState = .idle
    /// True once the server has answered 403 CAPABILITY_DISABLED to a folder
    /// route: the folders flag is off in production. Folder UI degrades to a
    /// notice + the unfiltered inbox; nothing here flips the flag (server
    /// team follow-up, needs Andrei's go).
    private(set) var foldersDisabled = false
    private(set) var foldersError: String?
    private(set) var folderActionError: String?

    // MARK: - List request ownership (audit 5 / C7)

    /// Incremented by every list refresh and by account change, never
    /// reset. Refresh, its transient retry, the cached-page fallback,
    /// load-more and every failure capture it before their await and
    /// publish nothing if it moved: a slow Sent page cannot land in the
    /// inbox, a stale error cannot fail a fresher list, and the previous
    /// account's mail cannot repopulate the next account's. The captured
    /// request is the server filter; `query` and `groupsOnly` are applied
    /// locally today, so typing must not invalidate a valid list. When
    /// server search (C9) sends the query, it joins the captured request
    /// here rather than growing a second guard.
    private var listGeneration = 0
    /// Same rule for the folders list, plus the in-flight task below.
    private var foldersGeneration = 0
    /// The folders load in flight, so a concurrent cold caller joins it
    /// instead of returning at once and listing mail before the server has
    /// said whether folder params are accepted at all.
    private var foldersInFlight: Task<Void, Never>?
    /// False from account change until this account has loaded an
    /// unfiltered page of its own. Clearing the repository cache is a
    /// fire-and-forget task, so a failed first refresh could otherwise be
    /// served the previous account's cached page before the clear ran.
    private var cachedPageIsCurrentAccount = true

    // MARK: - Mail identity (A9)

    /// The account's own Modula mailbox identity, or nil when the account
    /// has none yet. Loaded on demand from More — not with the inbox — so
    /// opening mail never pays for a second request it doesn't show.
    private(set) var mailIdentity: InMailMailIdentity?
    private(set) var mailIdentityState: MessagingLoadState = .idle

    /// Whether a definitively loaded mailbox state blocks an external
    /// send (A15, adapted on port). Traced in production server code:
    /// internal In-Mail compose inserts without any mailbox, while
    /// external compose requires an active mailbox with a credential.
    /// The original Addition-1 gate disabled every send without an
    /// identity, which would have broken internal mail for anyone with
    /// no mailbox or a transient load failure, and let a pending
    /// mailbox through. So only a loaded missing-or-inactive mailbox
    /// blocks, and only the external mode reads this; before the load
    /// or after a failed one the server stays authoritative.
    var externalSendBlockedByMailbox: Bool {
        mailIdentityState == .loaded && mailIdentity?.status != .active
    }

    init(client: GreenfieldClient, capabilities: InMailBackendCapabilities = .production) {
        self.repository = GreenfieldInMailRepository(client: client, capabilities: capabilities)
        self.capabilities = capabilities
        self.pinnedThreadIDs = Set(UserDefaults.standard.stringArray(forKey: Self.pinnedThreadIDsKey) ?? [])
    }

    init(repository: any InMailRepository, capabilities: InMailBackendCapabilities = .production) {
        self.repository = repository
        self.capabilities = capabilities
        self.pinnedThreadIDs = Set(UserDefaults.standard.stringArray(forKey: Self.pinnedThreadIDsKey) ?? [])
    }

    /// Sign-out / account switch: drop the previous account's in-memory data so the next
    /// account never sees it while its own first page loads (stores outlive the session).
    /// `loadState` / `foldersState` return to `.idle`, which re-arms `loadIfNeeded()` /
    /// `loadFoldersIfNeeded()` — their guards otherwise refuse to refresh over stale data.
    /// Pins go too: the central purge removes the key, but keeping the
    /// in-memory ids meant a thread both accounts belong to arrived
    /// pinned by the previous account, and the next pin toggle wrote
    /// every old id back through the didSet.
    func resetForAccountChange() {
        threads = []
        loadState = .idle
        nextCursor = nil
        hasMore = false
        loadingMore = false
        query = ""
        draft = InMailDraft()
        sendState = .sent
        sendError = nil
        messages = [:]
        threadState = [:]
        replyDrafts = [:]
        replyingIDs = []
        replyAttempts = []
        locallyAcknowledged = [:]
        pinnedThreadIDs = []
        UserDefaults.standard.removeObject(forKey: Self.pinnedThreadIDsKey)
        threadEpoch += 1
        actionError = nil
        filter = InMailListFilter()
        folders = []
        systemCounts = [:]
        foldersState = .idle
        foldersDisabled = false
        mailIdentity = nil
        mailIdentityState = .idle
        foldersError = nil
        folderActionError = nil
        // In-flight list and folders work belongs to the previous account:
        // both generations move so nothing it publishes can land here, and
        // nobody joins its folders task.
        listGeneration += 1
        foldersGeneration += 1
        boardSnapshot = nil
        boardLoadError = nil
        boardIsLoading = false
        boardLoadedAt = nil
        boardGeneration += 1
        foldersInFlight?.cancel()
        foldersInFlight = nil
        cachedPageIsCurrentAccount = false
        // The repository's cached first page is the previous account's too:
        // clear it or a failed first refresh serves it to the new account.
        let repository = self.repository
        Task { await repository.clearMemory() }
    }

    /// Threads for the inbox list: server-filtered normally; when the folders
    /// flag is off the server list is unfiltered, so the current filter is
    /// applied locally from the folder state each thread carries.
    /// Search (A11) is local-only: subject, sender (participant name, or
    /// external display name / address), preview, and — for threads whose
    /// messages are already loaded (opened at least once) — the message
    /// bodies. A thread never opened cannot match on body text; the inbox
    /// copy says so. Server search (`?q=`) is a separate follow-up; the
    /// endpoint does not exist in production yet.
    var visibleThreads: [InMailThread] {
        let base = foldersDisabled ? localThreads(matching: filter) : threads.sorted { $0.updatedAt > $1.updatedAt }
        // Groups is local-only: a group thread has more than one
        // participant; external threads have none, so they never match.
        // Applied before search, so a search inside Groups stays inside it.
        let grouped = filter.groupsOnly ? base.filter { $0.participants.count > 1 } : base
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return grouped }
        return grouped.filter {
            $0.subject.lowercased().contains(q)
            || $0.participants.contains { $0.displayName.lowercased().contains(q) }
            || $0.externalSender.map { $0.display.lowercased().contains(q) || $0.address.lowercased().contains(q) } ?? false
            || $0.preview.lowercased().contains(q)
            || messages[$0.id]?.contains { $0.body.lowercased().contains(q) } ?? false
        }
    }

    /// Threads in `threads` that match `filter`, for the folders-off fallback:
    /// the server list is unfiltered, so the view filters locally by the
    /// folder/category/important/unread the thread DTO carries.
    func localThreads(matching filter: InMailListFilter) -> [InMailThread] {
        threads.filter { thread in
            switch filter.folder {
            case .all:
                thread.folder != "spam" && thread.folder != "trash"
            case .system(let system):
                thread.folder == system.rawValue
            case .custom(let id):
                thread.folder == id
            }
        }.filter { thread in
            guard filter.folder.isInbox, let category = filter.category else { return true }
            return thread.category == category || thread.category == nil && category == .primary
        }.filter { thread in
            !filter.importantOnly || thread.important
        }.filter { thread in
            !filter.unreadOnly || thread.unread
        }.filter { thread in
            !filter.groupsOnly || thread.participants.count > 1
        }.sorted { $0.updatedAt > $1.updatedAt }
    }

#if DEBUG
    /// UITest-only fixture threads, enabled by the `--uitest-inmail-fixture`
    /// launch argument (with `--uitest-local-module-session`). Lets UI tests
    /// exercise the real inbox layout — rows, avatars, filters — with no
    /// signed-in session and no network. The store serves these instead of
    /// calling the repository; nothing else in the app sees a difference.
    /// Never compiled into Release.
    static var fixtureEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("--uitest-inmail-fixture")
    }

    /// UITest-only: `--uitest-inmail-load-fails` makes the fixture load fail
    /// instead of serving threads, so UI tests can pin the failed-load
    /// empty state (scoped copy + retry banner) with no network.
    /// Never compiled into Release.
    static var fixtureLoadFails: Bool {
        ProcessInfo.processInfo.arguments.contains("--uitest-inmail-load-fails")
    }

    /// Seven realistic threads: internal + external senders, unread/important
    /// mix, every category — plus one group thread (two participants) so the
    /// Groups triage filter has something to match. Dates are relative to
    /// now so relative-time rendering stays stable.
    static var fixtureThreads: [InMailThread] {
        let now = Date()
        func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }
        return [
            InMailThread(
                id: "fx-inmail-1", subject: "Testing again",
                participants: [], preview: "Hi — just checking the reply lands in the same thread.",
                unread: true, updatedAt: ago(60 * 12),
                category: .primary, important: true,
                externalSender: InMailExternalSender(address: "msjoy.andre@gmail.com", displayName: "Ms Joy"),
                hasAttachments: true
            ),
            InMailThread(
                id: "fx-inmail-2", subject: "Partnership idea",
                participants: [ConversationParticipant(id: "u-sophia", handle: "sophia.chen", displayName: "Sophia Chen", avatarURL: nil)],
                preview: "I wanted to ask about the module marketplace and how listings work.",
                unread: false, updatedAt: ago(60 * 60 * 2),
                category: .primary
            ),
            InMailThread(
                id: "fx-inmail-3", subject: "Your weekly digest",
                participants: [], preview: "This week in Modula: new modules, community picks and more.",
                unread: false, updatedAt: ago(60 * 60 * 5),
                category: .promotions,
                externalSender: InMailExternalSender(address: "newsletter@example.com", displayName: nil)
            ),
            InMailThread(
                id: "fx-inmail-4", subject: "Weekend plans",
                participants: [ConversationParticipant(id: "u-marcus", handle: "marcus", displayName: "Marcus Lee", avatarURL: nil)],
                preview: "Are we still on for Saturday morning?",
                unread: true, updatedAt: ago(60 * 60 * 26),
                category: .social
            ),
            InMailThread(
                id: "fx-inmail-5", subject: "Re: Testing again",
                participants: [], preview: "Looks good on my end — the reply came through.",
                unread: false, updatedAt: ago(60 * 60 * 49),
                category: .updates,
                externalSender: InMailExternalSender(address: "modula.digital@modula.digital", displayName: "Andrei milea")
            ),
            InMailThread(
                id: "fx-inmail-6", subject: "Board widgets",
                participants: [ConversationParticipant(id: "u-noor", handle: "noor", displayName: "Noor Haddad", avatarURL: nil)],
                preview: "The new care widget is looking really nice.",
                unread: false, updatedAt: ago(60 * 60 * 73),
                category: .forums
            ),
            InMailThread(
                id: "fx-inmail-7", subject: "Module launch planning",
                participants: [
                    ConversationParticipant(id: "u-sophia", handle: "sophia.chen", displayName: "Sophia Chen", avatarURL: nil),
                    ConversationParticipant(id: "u-marcus", handle: "marcus", displayName: "Marcus Lee", avatarURL: nil),
                ],
                preview: "Agenda for Friday: launch checklist, demo script and the store listing.",
                unread: false, updatedAt: ago(60 * 60 * 8),
                category: .primary
            ),
        ]
    }

    /// Thread chains for the fixture inbox (A3): the "Testing again" thread
    /// carries the Gmail quote, two own sends (only the latest shows "Sent")
    /// and a failed send (keeps its error line); other threads get one
    /// message built from the thread row itself.
    static func fixtureMessages(for id: InMailThreadID) -> [InMailMessage] {
        let now = Date()
        func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }
        let stranger = ConversationParticipant(id: "unknown", handle: "", displayName: "Member", avatarURL: nil)
        let msjoy = InMailExternalSender(address: "msjoy.andre@gmail.com", displayName: "Ms Joy")
        if id == "fx-inmail-1" {
            return [
                InMailMessage(
                    id: "fx-im-1", subject: "Testing again",
                    body: "Hi — just checking the reply lands in the same thread.",
                    sender: stranger, createdAt: ago(60 * 60 * 3),
                    isOwn: false, externalSender: msjoy, hasFullBody: true
                ),
                InMailMessage(
                    id: "fx-im-2", subject: "Re: Testing again",
                    body: "Hi",
                    sender: MessagingFixtures.me, createdAt: ago(60 * 60 * 2 + 60 * 50),
                    isOwn: true, hasFullBody: true, sendStatus: .sent
                ),
                InMailMessage(
                    id: "fx-im-3", subject: "Re: Testing again",
                    body: "Sounds good — see you then.\n\nOn Tue, 1 Dec 2026 at 14:56, Andrei milea <modula.digital@modula.digital> wrote:\n> Hi\n>\n> — Ms Joy",
                    sender: stranger, createdAt: ago(60 * 60 * 2 + 60 * 40),
                    isOwn: false, externalSender: msjoy, hasFullBody: true
                ),
                InMailMessage(
                    id: "fx-im-4", subject: "Re: Testing again",
                    body: "Hi again — resending, the first one didn't go through.",
                    sender: MessagingFixtures.me, createdAt: ago(60 * 30),
                    isOwn: true, hasFullBody: true, sendStatus: .failed, sendError: "Couldn't send message."
                ),
                InMailMessage(
                    id: "fx-im-5", subject: "Re: Testing again",
                    body: "Looks good on my end — the reply came through.",
                    sender: MessagingFixtures.me, createdAt: ago(60 * 12),
                    isOwn: true, hasFullBody: true, sendStatus: .sent
                ),
            ]
        }
        let thread = fixtureThreads.first { $0.id == id }
        return [
            InMailMessage(
                id: "fx-im-\(id)", subject: thread?.subject,
                body: thread?.preview ?? "",
                sender: thread?.participants.first ?? stranger,
                createdAt: thread?.updatedAt ?? now,
                isOwn: false, externalSender: thread?.externalSender, hasFullBody: true
            )
        ]
    }
#endif

    func loadIfNeeded() async {
        guard loadState == .idle || threads.isEmpty else { return }
        await loadFoldersIfNeeded()
        await refresh()
    }

    // MARK: - Board snapshot

    /// The Board's own inbox read, kept apart from `filter`/`threads`.
    /// The inbox screen can sit in Sent, a category, Important, Unread
    /// or Groups, and even its default is Primary only — a tile reading
    /// that list shows a subset and can claim "Your In-Mail is clear."
    /// from it. There is no single unfiltered inbox query either: an
    /// uncategorised inbox request silently means Primary on the
    /// server, so the snapshot unions the first page of every category
    /// (concurrently), with `hasMore` when any category has more.
    /// While the folders flag is off it is the plain unfiltered list,
    /// narrowed to the inbox locally; `hasMore` still travels, so an
    /// empty first page with more behind it never claims clear.
    /// `counts` is the server's inbox count when folders answered.
    struct BoardSnapshot: Equatable, Sendable {
        var threads: [InMailThread] = []
        var hasMore = false
        var counts: InMailFolderCounts?
    }

    private(set) var boardSnapshot: BoardSnapshot?
    private(set) var boardLoadError: String?
    private var boardIsLoading = false
    private var boardLoadedAt: Date?
    /// Moved by account change, so a snapshot fetched for the departing
    /// account can never land under the next one.
    private var boardGeneration = 0

    func loadBoardSnapshotIfNeeded(now: Date = Date()) async {
        if let boardLoadedAt, boardSnapshot != nil, now.timeIntervalSince(boardLoadedAt) < 300 { return }
        guard !boardIsLoading else { return }
        boardIsLoading = true
        let generation = boardGeneration
        defer { if generation == boardGeneration { boardIsLoading = false } }
        #if DEBUG
        if Self.fixtureEnabled {
            if Self.fixtureLoadFails {
                boardLoadError = "Couldn't load messages."
            } else {
                boardSnapshot = BoardSnapshot(
                    threads: Self.fixtureThreads.sorted { $0.updatedAt > $1.updatedAt })
                boardLoadedAt = now
                boardLoadError = nil
            }
            return
        }
        #endif
        guard capabilities.list else {
            boardSnapshot = BoardSnapshot()
            boardLoadedAt = now
            return
        }
        await loadFoldersIfNeeded()
        guard generation == boardGeneration else { return }
        do {
            let snapshot: BoardSnapshot
            if foldersDisabled {
                snapshot = try await plainBoardSnapshot()
            } else {
                do {
                    snapshot = try await categorisedBoardSnapshot()
                } catch let api as APIError where api.isFoldersDisabled {
                    // The flag is off and folders had not said so yet:
                    // learn it here, as `refresh` does, and serve the
                    // plain list the server accepts.
                    guard generation == boardGeneration else { return }
                    foldersDisabled = true
                    foldersState = .loaded
                    snapshot = try await plainBoardSnapshot()
                }
            }
            guard generation == boardGeneration else { return }
            boardSnapshot = snapshot
            boardLoadedAt = now
            boardLoadError = nil
        } catch {
            guard generation == boardGeneration else { return }
            boardLoadError = "Couldn't load messages."
        }
    }

    private func categorisedBoardSnapshot() async throws -> BoardSnapshot {
        let repository = repository
        let pages = try await withThrowingTaskGroup(of: InMailPage.self) { group in
            for category in InMailCategory.allCases {
                group.addTask {
                    try await repository.threads(
                        cursor: nil,
                        filter: InMailListFilter(folder: .system(.inbox), category: category))
                }
            }
            var pages: [InMailPage] = []
            for try await page in group { pages.append(page) }
            return pages
        }
        var seen = Set<InMailThreadID>()
        let threads = pages.flatMap(\.items)
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.updatedAt > $1.updatedAt }
        return BoardSnapshot(threads: threads,
                             hasMore: pages.contains(where: \.hasMore),
                             counts: systemCounts[.inbox])
    }

    private func plainBoardSnapshot() async throws -> BoardSnapshot {
        let page = try await repository.threads(cursor: nil, filter: nil)
        return BoardSnapshot(
            threads: page.items
                .filter { $0.folder == InMailSystemFolder.inbox.rawValue }
                .sorted { $0.updatedAt > $1.updatedAt },
            hasMore: page.hasMore,
            counts: nil)
    }

    /// Folder params for a list request: nil while the flag is off, so the
    /// request stays the plain unfiltered list (which the server serves).
    private var requestFilter: InMailListFilter? { foldersDisabled ? nil : filter }

    func refresh() async {
        listGeneration += 1
        let generation = listGeneration
        // A page in flight is stale from this moment; its completion is
        // dropped by the generation, and the spinner is this refresh's.
        loadingMore = false
#if DEBUG
        if Self.fixtureEnabled, Self.fixtureLoadFails {
            loadState = .failed("Couldn't load messages.")
            return
        }
        if Self.fixtureEnabled {
            threads = Self.fixtureThreads
            nextCursor = nil
            hasMore = false
            loadState = .loaded
            return
        }
#endif
        guard capabilities.list else { loadState = .loaded; return }
        let hasContent = !threads.isEmpty
        // Captured once: the retry and the fallback answer this request,
        // never whatever filter is live when they happen to run.
        var requestedFilter = requestFilter
        loadState = hasContent ? .refreshing : .loading
        do {
            let page: InMailPage
            do {
                // One retry on a transient failure before landing in .failed:
                // a single dropped request used to stick the inbox there.
                page = try await fetchThreadsRetryingTransient(filter: requestedFilter)
            } catch let api as APIError where api.isFoldersDisabled && requestedFilter != nil {
                // The folders flag is off and this list went out with folder
                // params anyway (a direct refresh before folders answered).
                // Learn it here and serve the plain list the server accepts,
                // instead of failing an inbox that works unfiltered.
                guard generation == listGeneration else { return }
                foldersDisabled = true
                foldersState = .loaded
                requestedFilter = nil
                page = try await fetchThreadsRetryingTransient(filter: nil)
            }
            guard generation == listGeneration else { return }
            threads = page.items
            nextCursor = page.nextCursor
            hasMore = page.hasMore
            loadState = .loaded
            if requestedFilter == nil { cachedPageIsCurrentAccount = true }
        } catch let api as APIError {
            guard generation == listGeneration else { return }
            if hasContent {
                loadState = .loaded
                actionError = "Couldn't load messages."
            } else {
                // The cache holds only the unfiltered first page, so it can
                // answer only an unfiltered request from this account:
                // serving it as Sent, or to the next account, is the wrong
                // mailbox wearing the right title.
                var cached: InMailPage?
                if requestedFilter == nil, cachedPageIsCurrentAccount {
                    cached = await repository.cached()
                }
                guard generation == listGeneration else { return }
                if let cached, !cached.items.isEmpty {
                    threads = cached.items
                    nextCursor = cached.nextCursor
                    hasMore = cached.hasMore
                    loadState = .loaded
                } else {
                    loadState = .failed(api == .unauthenticated ? api.userFacingMessage : "Couldn't load messages.")
                }
            }
        } catch {
            guard generation == listGeneration else { return }
            loadState = hasContent ? .loaded : .failed("Couldn't load messages.")
        }
    }

    /// One fetch with a single retry on a transient failure only (dropped
    /// connection, 5xx). Auth, validation and other 4xx failures throw at
    /// once — retrying those would just repeat the same answer.
    private func fetchThreadsRetryingTransient(filter: InMailListFilter?) async throws -> InMailPage {
        do {
            return try await repository.threads(cursor: nil, filter: filter)
        } catch {
            guard Self.isTransientListError(error) else { throw error }
            return try await repository.threads(cursor: nil, filter: filter)
        }
    }

    private static func isTransientListError(_ error: any Error) -> Bool {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut, .networkConnectionLost, .notConnectedToInternet,
                 .cannotConnectToHost, .dnsLookupFailed:
                return true
            default:
                return false
            }
        }
        if let apiError = error as? APIError,
           case .rejected(let status, let code) = apiError {
            return status >= 500 || code == "SERVER_UNAVAILABLE"
        }
        return false
    }

    /// Loads the next page of inbox threads, mirroring `SavedStore.loadMore()`.
    /// The inbox previously stopped at the first 30 threads (`limit=30`) with no
    /// paging at all, so older threads were silently unreachable.
    func loadMore() async {
        // Only a settled list pages: a cursor read mid-refresh belongs to
        // the list being replaced. Generation, filter and cursor are
        // captured together, and a completion that lost ownership
        // publishes no rows, cursor or error, and does not clear a newer
        // page's spinner.
        guard capabilities.list, loadState == .loaded, hasMore,
              let cursor = nextCursor, !loadingMore else { return }
        let generation = listGeneration
        let requestedFilter = requestFilter
        loadingMore = true
        defer { if generation == listGeneration { loadingMore = false } }
        do {
            let page = try await repository.threads(cursor: cursor, filter: requestedFilter)
            guard generation == listGeneration else { return }
            let seen = Set(threads.map(\.id))
            threads.append(contentsOf: page.items.filter { !seen.contains($0.id) })
            nextCursor = page.nextCursor
            hasMore = page.hasMore
        } catch {
            guard generation == listGeneration else { return }
            actionError = "Couldn't load more messages."
        }
    }

    // MARK: Folders

    func loadFoldersIfNeeded() async {
        // Cold start, two callers: the second joins the load in flight.
        // Returning at once let it list mail with folder params before
        // the server had said the folders flag was off.
        if let inFlight = foldersInFlight {
            await inFlight.value
            return
        }
        guard foldersState == .idle, !foldersDisabled else { return }
        await loadFolders()
    }

    func loadFolders() async {
        foldersGeneration += 1
        let generation = foldersGeneration
#if DEBUG
        if Self.fixtureEnabled {
            folders = []
            systemCounts = [:]
            foldersState = .loaded
            return
        }
#endif
        guard !foldersDisabled else { return }
        foldersState = .loading
        foldersError = nil
        // An explicit reload replaces the task joiners wait on, so a
        // mutation's reload is never answered by a load that started
        // before the mutation; the older load drops its result.
        let task = Task { @MainActor in await self.performLoadFolders(generation: generation) }
        foldersInFlight = task
        await task.value
        if generation == foldersGeneration { foldersInFlight = nil }
    }

    private func performLoadFolders(generation: Int) async {
        do {
            let list = try await repository.folders()
            guard generation == foldersGeneration else { return }
            folders = list.folders
            systemCounts = list.system
            foldersState = .loaded
        } catch let api as APIError where api.isFoldersDisabled {
            guard generation == foldersGeneration else { return }
            foldersDisabled = true
            foldersState = .loaded
        } catch {
            guard generation == foldersGeneration else { return }
            foldersState = .failed("Couldn't load folders.")
            foldersError = "Couldn't load folders."
        }
    }

    func loadMailIdentityIfNeeded() async {
        // A failed load may be retried on the next visit; a loaded or
        // in-flight one is not refetched.
        if mailIdentityState == .loaded || mailIdentityState == .loading { return }
        await loadMailIdentity()
    }

    func loadMailIdentity() async {
#if DEBUG
        if Self.fixtureEnabled {
            mailIdentity = InMailFixtures.mailIdentity
            mailIdentityState = .loaded
            return
        }
#endif
        let epoch = threadEpoch
        mailIdentityState = .loading
        do {
            let identity = try await repository.mailIdentity()
            guard epoch == threadEpoch else { return }
            mailIdentity = identity
            mailIdentityState = .loaded
        } catch {
            guard epoch == threadEpoch else { return }
            mailIdentityState = .failed("Couldn't load your mailbox.")
        }
    }

    /// Shows `filter` in the inbox. Reloads when the filter changed; when the
    /// folders flag is off the same list is re-filtered locally instead.
    func applyFilter(_ filter: InMailListFilter) async {
        // `groupsOnly` is client-side only — the server request is identical
        // with or without it, so toggling it alone must not refetch.
        let serverFilterChanged = filter.folder != self.filter.folder
            || filter.category != self.filter.category
            || filter.importantOnly != self.filter.importantOnly
            || filter.unreadOnly != self.filter.unreadOnly
        self.filter = filter
        if serverFilterChanged, !foldersDisabled {
            // The rows on screen are the old folder's. They go before the
            // load starts rather than showing under the new title, and
            // their cursor cannot page the new folder. While folders are
            // off the list is unfiltered and re-filtered locally, so the
            // same rows stay correct.
            threads = []
            nextCursor = nil
            hasMore = false
            loadingMore = false
        }
        if serverFilterChanged || threads.isEmpty {
            await refresh()
        }
    }

    func selectCategory(_ category: InMailCategory) async {
        guard filter.folder.isInbox else { return }
        await applyFilter(InMailListFilter(folder: filter.folder, category: category, importantOnly: filter.importantOnly, unreadOnly: filter.unreadOnly, groupsOnly: filter.groupsOnly))
    }

    func toggleImportantOnly() async {
        await applyFilter(InMailListFilter(folder: filter.folder, category: filter.category, importantOnly: !filter.importantOnly, unreadOnly: filter.unreadOnly, groupsOnly: filter.groupsOnly))
    }

    /// Unread is one side of the triage (All / Unread / Groups), so turning
    /// it on clears Groups; turning it off returns to All.
    func toggleUnreadOnly() async {
        await applyFilter(InMailListFilter(folder: filter.folder, category: filter.category, importantOnly: filter.importantOnly, unreadOnly: !filter.unreadOnly, groupsOnly: false))
    }

    func count(for system: InMailSystemFolder) -> InMailFolderCounts {
        systemCounts[system] ?? InMailFolderCounts()
    }

    func folder(id: InMailFolderID) -> InMailFolder? {
        folders.first { $0.id == id }
    }

    func moveThread(_ id: InMailThreadID, to folder: InMailFolderFilter, category: InMailCategory? = nil) async {
        folderActionError = nil
        do {
            let state = try await repository.move(thread: id, to: folder, category: category)
            applyFolderState(state)
            HapticEngine.shared.play(.confirmation)
        } catch let api as APIError where api.isFoldersDisabled {
            foldersDisabled = true
            folderActionError = "Folders aren't turned on yet."
        } catch {
            folderActionError = "Couldn't move the thread."
            HapticEngine.shared.play(.failure)
        }
    }

    func setImportant(_ id: InMailThreadID, important: Bool) async {
        folderActionError = nil
        guard let index = threads.firstIndex(where: { $0.id == id }) else { return }
        let previous = threads[index].important
        threads[index].important = important
        do {
            let confirmed = try await repository.setImportant(thread: id, important: important)
            threads[index].important = confirmed
            if filter.importantOnly, !confirmed {
                threads.remove(at: index)
            }
            HapticEngine.shared.play(.lightImpact)
        } catch let api as APIError where api.isFoldersDisabled {
            foldersDisabled = true
            threads[index].important = previous
            folderActionError = "Folders aren't turned on yet."
        } catch {
            threads[index].important = previous
            folderActionError = "Couldn't update Important."
            HapticEngine.shared.play(.failure)
        }
    }

    // MARK: - Triage (pins, read state)

    func isPinned(_ id: InMailThreadID) -> Bool { pinnedThreadIDs.contains(id) }

    /// Pin / unpin a thread. Local-only (see `pinnedThreadIDs`): the inbox
    /// splits pinned threads into their own top section.
    func togglePin(_ id: InMailThreadID) {
        if pinnedThreadIDs.contains(id) { pinnedThreadIDs.remove(id) } else { pinnedThreadIDs.insert(id) }
        HapticEngine.shared.play(.selection)
    }

    /// Swipe "Mark read": optimistic flip, reverted on failure. The server
    /// route is ungated (A12); opening a thread already marks it read
    /// through the thread GET, so this is the list-side path.
    func markRead(_ id: InMailThreadID) async {
        guard let index = threads.firstIndex(where: { $0.id == id }), threads[index].unread else { return }
        threads[index].unread = false
        do {
            try await repository.markRead(thread: id)
            HapticEngine.shared.play(.lightImpact)
        } catch {
            if let index = threads.firstIndex(where: { $0.id == id }) { threads[index].unread = true }
            actionError = "Couldn't mark the thread read."
            HapticEngine.shared.play(.failure)
        }
    }

    /// Swipe "Mark unread": optimistic flip, reverted on failure. The
    /// server route is gated by MODULA_MESSAGING_MARK_UNREAD_ENABLED and
    /// answers 403 CAPABILITY_DISABLED while it is off — that surfaces as
    /// honest copy, never a silent no-op.
    func markUnread(_ id: InMailThreadID) async {
        guard let index = threads.firstIndex(where: { $0.id == id }), !threads[index].unread else { return }
        threads[index].unread = true
        do {
            let marked = try await repository.markUnread(thread: id, unread: true)
            if let index = threads.firstIndex(where: { $0.id == id }) { threads[index].unread = marked }
            HapticEngine.shared.play(.lightImpact)
        } catch let api as APIError where api.isCapabilityDisabled {
            if let index = threads.firstIndex(where: { $0.id == id }) { threads[index].unread = false }
            actionError = "Marking unread isn't turned on yet."
            HapticEngine.shared.play(.failure)
        } catch {
            if let index = threads.firstIndex(where: { $0.id == id }) { threads[index].unread = false }
            actionError = "Couldn't mark the thread unread."
            HapticEngine.shared.play(.failure)
        }
    }

    func createFolder(name: String, parentId: InMailFolderID?, colour: String?) async -> InMailFolder? {
        folderActionError = nil
        do {
            let created = try await repository.createFolder(name: name, parentId: parentId, colour: colour)
            await loadFolders()
            HapticEngine.shared.play(.confirmation)
            return created
        } catch let api as APIError where api.isFoldersDisabled {
            foldersDisabled = true
            folderActionError = "Folders aren't turned on yet."
            return nil
        } catch let api as APIError {
            folderActionError = api.userFacingMessage
            HapticEngine.shared.play(.failure)
            return nil
        } catch {
            folderActionError = "Couldn't create the folder."
            HapticEngine.shared.play(.failure)
            return nil
        }
    }

    func updateFolder(_ id: InMailFolderID, name: String?, parentId: InMailFolderParentChange, colour: String?) async -> Bool {
        folderActionError = nil
        do {
            _ = try await repository.updateFolder(id, name: name, parentId: parentId, colour: colour)
            await loadFolders()
            HapticEngine.shared.play(.confirmation)
            return true
        } catch let api as APIError where api.isFoldersDisabled {
            foldersDisabled = true
            folderActionError = "Folders aren't turned on yet."
            return false
        } catch let api as APIError {
            folderActionError = api.userFacingMessage
            HapticEngine.shared.play(.failure)
            return false
        } catch {
            folderActionError = "Couldn't update the folder."
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    func deleteFolder(_ id: InMailFolderID) async -> Bool {
        folderActionError = nil
        do {
            _ = try await repository.deleteFolder(id)
            if case .custom(let selected) = filter.folder, selected == id {
                filter = InMailListFilter()
            }
            await loadFolders()
            if !threads.isEmpty { await refresh() }
            HapticEngine.shared.play(.confirmation)
            return true
        } catch let api as APIError where api.isFoldersDisabled {
            foldersDisabled = true
            folderActionError = "Folders aren't turned on yet."
            return false
        } catch {
            folderActionError = "Couldn't delete the folder."
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    /// Applies a move result to the local thread: updates its folder state,
    /// and drops it from the current list when it no longer belongs there
    /// (e.g. moved out of the folder being viewed).
    private func applyFolderState(_ state: InMailThreadFolderState) {
        guard let index = threads.firstIndex(where: { $0.id == state.id }) else { return }
        threads[index].folder = state.folder
        threads[index].category = state.category
        threads[index].important = state.important
        threads[index].trashedAt = state.trashedAt
        let stillMatches: Bool = {
            switch filter.folder {
            case .all: return state.folder != "spam" && state.folder != "trash"
            case .system(let system): return state.folder == system.rawValue
            case .custom(let id): return state.folder == id
            }
        }()
        let categoryMatches = !filter.folder.isInbox || filter.category == nil || state.category == filter.category
        let importantMatches = !filter.importantOnly || state.important
        if !stillMatches || !categoryMatches || !importantMatches {
            threads.remove(at: index)
        }
    }

    /// Loads a thread, and loads it again on every visit and pull to
    /// refresh. This used to return as soon as any messages existed, so a
    /// thread stayed stale for the whole session, and a failure set a
    /// state no view rendered. Messages already loaded stay on screen
    /// while a refresh runs and if it fails; the reply draft and every
    /// reply attempt live outside `messages`, so a refresh cannot touch
    /// them. One load per thread at a time.
    func loadThread(_ id: InMailThreadID) async {
        if threadState[id] == .loading || threadState[id] == .refreshing { return }
        // `actionError` and `folderActionError` are store-wide strings. A
        // list, folder or other-thread failure must not be shown as this
        // thread's, so opening or refreshing a thread starts its banners
        // clean.
        actionError = nil
        folderActionError = nil
        let epoch = threadEpoch
        // Captured before the request: any reply acknowledged after this
        // point may be missing from the snapshot through no fault of the
        // server, and the merge below keeps it.
        let ackSequenceAtStart = replyAckSequence
        let hadMessages = !(messages[id] ?? []).isEmpty
        threadState[id] = hadMessages ? .refreshing : .loading
#if DEBUG
        if Self.fixtureEnabled {
            messages[id] = Self.fixtureMessages(for: id)
            threadState[id] = .loaded
            return
        }
#endif
        do {
            let result = try await repository.thread(id)
            guard epoch == threadEpoch else { return }
            upsert(result.0)
            messages[id] = mergedMessages(for: id, snapshot: result.1,
                                          ackSequenceAtStart: ackSequenceAtStart)
            threadState[id] = .loaded
        } catch {
            guard epoch == threadEpoch else { return }
            // Fixed copy only: the transport error can carry addresses or
            // server detail, and none of it belongs on screen.
            threadState[id] = .failed(hadMessages
                ? "Couldn't refresh this thread. Showing the messages already loaded."
                : "Couldn't load this thread.")
        }
    }

    func clearActionError() { actionError = nil }

    func clearFolderActionError() { folderActionError = nil }

    /// A thread snapshot merged with what this device already holds,
    /// never a wholesale replace. The composer stays live while a
    /// refresh runs, so a slow refresh whose server snapshot predates a
    /// reply can land after that reply was acknowledged and its card
    /// removed; replacing erased the sent reply until a later refresh,
    /// inviting a manual resend. The snapshot stays authoritative -
    /// messages it no longer carries go, and its copy of a message wins -
    /// except a reply acknowledged after this load started and absent
    /// from the snapshot, which is kept. One copy per server id, sorted.
    private func mergedMessages(for id: InMailThreadID, snapshot: [InMailMessage],
                                ackSequenceAtStart: Int) -> [InMailMessage] {
        var byID: [InMailMessageID: InMailMessage] = [:]
        for message in snapshot { byID[message.id] = message }
        let snapshotIDs = Set(byID.keys)
        let acknowledged = locallyAcknowledged[id] ?? [:]
        for message in messages[id] ?? [] where byID[message.id] == nil {
            if let sequence = acknowledged[message.id], sequence > ackSequenceAtStart {
                byID[message.id] = message
            }
        }
        // Acknowledgements this snapshot could already see, and ones it
        // carried, need no more protecting: a later load starts after
        // them and its snapshot is the truth. Only a reply this load
        // started too early to see stays recorded, and only until the
        // next load settles it.
        locallyAcknowledged[id] = acknowledged.filter {
            $0.value > ackSequenceAtStart && !snapshotIDs.contains($0.key)
        }
        return Self.sortedMessages(Array(byID.values))
    }

    /// Oldest first, server id breaking a tie so the order is stable
    /// whatever order messages arrived or were acknowledged in.
    private static func sortedMessages(_ items: [InMailMessage]) -> [InMailMessage] {
        items.sorted {
            $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt
        }
    }

    /// A reply the server just acknowledged: recorded with its sequence
    /// so an older in-flight snapshot cannot erase it, one copy by
    /// server id if a refresh already brought it in, and sorted into
    /// place - a retried older card can acknowledge after newer
    /// messages and must not sit at the end out of time order.
    private func recordAcknowledged(_ message: InMailMessage, in id: InMailThreadID) {
        replyAckSequence += 1
        locallyAcknowledged[id, default: [:]][message.id] = replyAckSequence
        var items = messages[id] ?? []
        if let index = items.firstIndex(where: { $0.id == message.id }) {
            items[index] = message
        } else {
            items.append(message)
        }
        messages[id] = Self.sortedMessages(items)
    }

    /// The synced draft was sent through the server's atomic
    /// send-from-draft endpoint (DESIGN.md §1.3); the composer copy is
    /// simply cleared — the server already holds the sent message.
    func completeServerDraftSend() {
        draft = InMailDraft()
        sendState = .sent
        sendError = nil
    }

    func sendDraft() async -> InMailThread? {
        if draft.isExternal {
            if let error = InMailValidation.externalRecipients(draft) {
                sendError = error; sendState = .failed; return nil
            }
        } else if let error = InMailValidation.recipient(draft.toHandle) {
            sendError = error; sendState = .failed; return nil
        }
        if let error = InMailValidation.subject(draft.subject) {
            sendError = error; sendState = .failed; return nil
        }
        if let error = InMailValidation.body(draft.body) {
            sendError = error; sendState = .failed; return nil
        }
        guard capabilities.send else {
            sendError = "Couldn't send message."
            sendState = .failed
            return nil
        }
        sendState = .sending
        sendError = nil
        HapticEngine.shared.play(.lightImpact)
        do {
            let thread = try await repository.send(draft)
            upsert(thread)
            draft = InMailDraft()
            sendState = .sent
            HapticEngine.shared.play(.success)
            return thread
        } catch let api as APIError where api.isMailboxCredentialUnavailable {
            sendState = .failed
            sendError = "Your mailbox isn't connected yet — try again shortly."
            HapticEngine.shared.play(.failure)
            return nil
        } catch {
            sendState = .failed
            sendError = "Couldn't send message."
            HapticEngine.shared.play(.failure)
            return nil
        }
    }

    /// True while a reply to `id` is in flight; the composer binds `sending:`
    /// to this so the send button disables and shows a spinner.
    func isReplying(to id: InMailThreadID) -> Bool { replyingIDs.contains(id) }

    /// This thread's sending, failed and unconfirmed replies, oldest first.
    func replyAttempts(for id: InMailThreadID) -> [InMailReplyAttempt] {
        replyAttempts.filter { $0.threadID == id }
    }

    func reply(to id: InMailThreadID) async {
        let text = (replyDrafts[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard !replyingIDs.contains(id) else { return }
        guard capabilities.reply else {
            actionError = "Replies aren't available yet."
            return
        }
        // The attempt owns the exact words and one idempotency key from
        // here on. Clearing the field before the await means a second tap
        // finds nothing to send, and anything typed next is a new draft
        // that no outcome of this attempt may touch. The old path removed
        // the optimistic card on failure and restored the words only if
        // the field was still empty, so typing B during a slow A lost A.
        let attempt = InMailReplyAttempt(
            id: "im-reply-\(UUID().uuidString)",
            threadID: id,
            body: text,
            idempotencyKey: UUID().uuidString,
            createdAt: Date(),
            state: .sending
        )
        replyAttempts.append(attempt)
        replyDrafts[id] = ""
        HapticEngine.shared.play(.lightImpact)
#if DEBUG
        if Self.fixtureEnabled {
            // Fixture inbox has no network session: the reply lands locally
            // so the send -> append -> scroll path is testable on the
            // simulator (A5). Same DEBUG-gated fixture pattern as loadThread.
            replyAttempts.removeAll { $0.id == attempt.id }
            messages[id] = Self.sortedMessages((messages[id] ?? []) + [InMailMessage(
                id: "fx-im-reply-\(UUID().uuidString.prefix(8))",
                subject: nil,
                body: text,
                sender: MessagingFixtures.me,
                createdAt: Date(),
                isOwn: true,
                hasFullBody: true,
                sendStatus: .sent
            )])
            HapticEngine.shared.play(.success)
            return
        }
#endif
        await send(attempt)
    }

    /// Reloads the authoritative thread for an unconfirmed card and,
    /// only when that reload actually ran and succeeded, marks the card
    /// checked so the person can decide with the thread in front of
    /// them. It never matches by body or time and never deletes the
    /// card: identical short replies, clock skew and another device
    /// would make any such guess a fake success. A load already in
    /// flight is not this check (loadThread would return early), and a
    /// failed reload leaves the card unchecked.
    func checkReply(_ attemptID: String) async {
        guard let attempt = replyAttempts.first(where: { $0.id == attemptID }),
              case .unknown(_) = attempt.state else { return }
        let state = threadState[attempt.threadID]
        guard state != .loading, state != .refreshing else { return }
        let epoch = threadEpoch
        await loadThread(attempt.threadID)
        guard epoch == threadEpoch,
              threadState[attempt.threadID] == .loaded,
              let current = replyAttempts.first(where: { $0.id == attemptID }),
              case .unknown(_) = current.state else { return }
        setAttemptState(attemptID, .unknown(checked: true))
    }

    /// Re-sends a definitively failed card, or an unconfirmed card the
    /// person has checked against the reloaded thread and explicitly
    /// chosen to send again: same words, same idempotency key, live
    /// draft untouched. An unchecked unknown card can never be resent
    /// blind. The key is never re-minted, because that would defeat the
    /// external replay that works today; an external card stuck on a
    /// 409 ledger conflict may therefore conflict again, and Delete is
    /// its resolution until server #439. Whether a lost response
    /// replays the same message or posts a second one is the server's
    /// half: honoured for external replies, still pending for internal
    /// In-Mail, so this claims the stable key and nothing more. A server
    /// commit landing after the check can still duplicate on send-again;
    /// the card copy says so, and only #439 removes that residual.
    func retryReply(_ attemptID: String) async {
        guard let attempt = replyAttempts.first(where: { $0.id == attemptID }),
              attempt.state == .failed || attempt.state == .unknown(checked: true),
              !replyingIDs.contains(attempt.threadID) else { return }
        guard capabilities.reply else {
            actionError = "Replies aren't available yet."
            return
        }
        setAttemptState(attemptID, .sending)
        await send(attempt)
    }

    /// Drops a failed or unconfirmed card at the person's own tap. A
    /// reply still sending cannot be deleted out from under its request.
    func deleteFailedReply(_ attemptID: String) {
        replyAttempts.removeAll { $0.id == attemptID && $0.state != .sending }
    }

    /// Definitively not executed, or not knowable from this device.
    /// Only a refusal that proves the server did not commit the reply
    /// is `failed`: local/session errors, a dependency or step-up
    /// refusal, and a 4xx other than 408 (timeout) and 409 (a ledger
    /// conflict or in-progress attempt may have landed). Everything
    /// else is unknown: transport errors propagate raw from the client,
    /// an invalid response can follow a 2xx, and a 5xx can follow a
    /// commit. There is no capability flag or key lookup to ask, and
    /// probing by sending mail would be unacceptable.
    private static func replyOutcome(for error: Error) -> InMailReplyAttempt.State {
        guard let error = error as? APIError else { return .unknown(checked: false) }
        switch error {
        case .unconfigured, .unauthenticated, .secureStorage, .accountChanged,
             .dependencyRejected, .stepUpRequired:
            return .failed
        case .rejected(let status, _) where (400..<500).contains(status) && status != 408 && status != 409:
            return .failed
        case .reasonRejected(let status, _, _) where (400..<500).contains(status) && status != 408 && status != 409:
            return .failed
        case .invalidResponse, .routeNotFound, .rejected, .reasonRejected:
            return .unknown(checked: false)
        }
    }

    private func send(_ attempt: InMailReplyAttempt) async {
        let epoch = threadEpoch
        replyingIDs.insert(attempt.threadID)
        defer {
            // After an account change this set belongs to the next account;
            // an old completion must not clear its in-flight guard.
            if epoch == threadEpoch { replyingIDs.remove(attempt.threadID) }
        }
        do {
            let message = try await repository.reply(
                thread: attempt.threadID, body: attempt.body,
                idempotencyKey: attempt.idempotencyKey
            )
            guard epoch == threadEpoch else { return }
            replyAttempts.removeAll { $0.id == attempt.id }
            recordAcknowledged(message, in: attempt.threadID)
            HapticEngine.shared.play(.success)
        } catch {
            guard epoch == threadEpoch else { return }
            // The card itself is the error, with the words on it, so no
            // separate banner repeats it and the live draft stays. An
            // ambiguous outcome is unknown, never "couldn't send".
            setAttemptState(attempt.id, Self.replyOutcome(for: error))
            HapticEngine.shared.play(.failure)
        }
    }

    private func setAttemptState(_ attemptID: String, _ state: InMailReplyAttempt.State) {
        guard let index = replyAttempts.firstIndex(where: { $0.id == attemptID }) else { return }
        replyAttempts[index].state = state
    }

    func thread(id: InMailThreadID) -> InMailThread? {
        threads.first { $0.id == id }
    }

    #if DEBUG
    func installDebugThreads(_ items: [InMailThread]) {
        threads = items
        loadState = .loaded
    }

    func installDebugMessages(_ id: InMailThreadID, items: [InMailMessage]) {
        messages[id] = items
        threadState[id] = .loaded
    }

    func installDebugFolders(_ list: InMailFolderList) {
        folders = list.folders
        systemCounts = list.system
        foldersState = .loaded
    }

    func markFoldersDisabledForTesting() {
        foldersDisabled = true
    }
    #endif

    private func upsert(_ thread: InMailThread) {
        if let index = threads.firstIndex(where: { $0.id == thread.id }) {
            threads[index] = thread
        } else {
            threads.insert(thread, at: 0)
        }
    }
}
