import SwiftUI

/// Drafts widget — count of unfinished drafts + the latest draft's preview
/// with a "Resume" affordance.
///
/// Data (on-device first, no new permissions/backend): `AppEnvironment.drafts`
/// (`DraftStore`, `@MainActor @Observable`). `allPreviews` is local-first
/// (PrivateFileStore + UserDefaults, server sync when enabled), sorted
/// latest-first. Each preview carries id, kind (post / inMail / story),
/// preview text and lastEdited.
///
/// Sizes: small (the count), medium (the latest), large (the list).
/// Tap resumes the latest draft in its composer (handled in
/// `BoardView.resumeLatestDraft`, which mirrors `DraftsView.continueDraft`).
/// Empty state: "No drafts — start something" (tap opens the drafts library).
struct BoardDraftsFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    /// Latest-first previews from the local draft store (nil app -> empty).
    private var previews: [(id: String, kind: DraftKind, preview: String, lastEdited: Date)] {
        app?.drafts.allPreviews ?? []
    }

    var body: some View {
        Group {
            if previews.isEmpty {
                BoardStatusFace(size: size, title: "Drafts", symbol: "doc.text.fill",
                                message: "No drafts — start something.")
            } else if BoardFamily(size) == .square || BoardFamily(size) == .round || BoardFamily(size) == .inline {
                BoardMetricFace(size: size, value: "\(previews.count)",
                                label: previews.count == 1 ? "draft" : "drafts", symbol: "doc.text.fill")
            } else {
                list
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            BoardFaceHeader(
                title: "Drafts",
                symbol: "doc.text.fill",
                trailing: previews.isEmpty ? nil : "\(previews.count)"
            )
            if let latest = previews.first {
                Text(latest.preview)
                    .font(.system(size: 16, weight: .medium))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Text(kindLabel(latest.kind))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("·")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(latest.lastEdited, format: .relative(presentation: .named))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Label("Resume", systemImage: "arrow.right.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.modulaPrimaryFill)
                }
                .accessibilityLabel("Resume latest draft, \(kindLabel(latest.kind))")
                if size == .large || size == .extraLarge {
                    ForEach(Array(previews.dropFirst().prefix(4).enumerated()), id: \.offset) { _, draft in
                        HStack(spacing: 8) {
                            Text(draft.preview).font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 4)
                            Text(kindLabel(draft.kind)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(BoardMetrics.padding)
    }

    private func kindLabel(_ kind: DraftKind) -> String {
        switch kind {
        case .post: "Post"
        case .inMail: "Mail"
        case .story: "Story"
        }
    }
}

// MARK: - Real Modula widgets (2026-12-14 Board overhaul)
//
// Notifications, In-Mail, Scheduled, Recents and Stories: the surfaces a
// person actually checks, which the Board could not show while it offered
// a week number and a year percentage. Every one loads on appear, tells
// loading from failed from empty, and never prints a zero it was not
// given. Saved is deliberately absent: its store was not verified
// end to end for a tile, and a guessed tile is worse than none.

/// Unread notifications and the latest ones, from `AppEnvironment.activity`.
/// Tap opens Activity.
struct BoardNotificationsFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    var body: some View {
        Group { content }
            .task {
                guard let app else { return }
                await app.activity.loadIfNeeded(.all, signedIn: app.auth.isSignedIn)
            }
    }

    @ViewBuilder
    private var content: some View {
        let state = app?.activity.state(for: .all)
        let events = state?.events ?? []
        let loadState = state?.loadState ?? .idle
        let presentation = BoardLoadPresentation.resolve(
            loaded: loadState == .loaded || loadState == .refreshing || loadState == .loadingMore,
            failed: { if case .failed = loadState { return true }; return false }(),
            hasContent: !events.isEmpty)
        switch presentation {
        case .loading:
            BoardStatusFace(size: size, title: "Notifications", symbol: "bell.fill",
                            message: "Loading notifications…", isLoading: true)
        case .failed:
            BoardStatusFace(size: size, title: "Notifications", symbol: "bell.fill",
                            message: "Couldn't load notifications.")
        case .empty:
            BoardStatusFace(size: size, title: "Notifications", symbol: "bell.fill",
                            message: "Nothing new.")
        case .content:
            latest(events, unread: state?.unreadCount)
        }
    }

    @ViewBuilder
    private func latest(_ events: [ActivityEvent], unread: Int?) -> some View {
        switch BoardFamily(size) {
        case .inline, .round, .square:
            BoardMetricFace(size: size, value: unread.map { "\($0)" } ?? "—", label: "unread", symbol: "bell.fill")
        case .wide, .big, .tall:
            VStack(alignment: .leading, spacing: 10) {
                BoardFaceHeader(title: "Notifications", symbol: "bell.fill",
                                trailing: (unread ?? 0) > 0 ? "\(unread ?? 0) unread" : nil)
                ForEach(events.prefix(size == .medium ? 2 : 5)) { event in
                    HStack(spacing: 10) {
                        if let actor = event.primaryActors.first {
                            ModulaAvatar(initials: actor.initials, url: actor.avatarURL, size: 34, name: actor.displayName)
                        } else {
                            Image(systemName: "bell.fill").font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.secondary).frame(width: 34, height: 34)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(Self.line(event))
                                .font(.system(size: 14, weight: event.isRead ? .medium : .bold))
                                .lineLimit(2).minimumScaleFactor(0.8)
                            Text(event.createdAt, format: .relative(presentation: .named))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        if !event.isRead { Circle().fill(Color.primary).frame(width: 8, height: 8) }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(BoardMetrics.padding)
        }
    }

    static func line(_ event: ActivityEvent) -> String {
        let names = event.primaryActors.map(\.displayName)
        let who: String? = switch names.count {
        case 0: nil
        case 1: names[0]
        case 2: "\(names[0]) and \(names[1])"
        default: "\(names[0]) and \(names.count - 1) others"
        }
        return [who, event.descriptionText.isEmpty ? nil : event.descriptionText]
            .compactMap { $0 }.joined(separator: " ")
    }
}

/// Unread In-Mail and the latest inbox threads. The count is the server's
/// inbox count when folders answered; while the folders flag is off it is
/// the unread threads in the page that loaded, with a "+" when the server
/// has more pages — never a total nobody gave us. Rows only ever come
/// from an inbox list: if In-Mail is sitting in Sent, the tile shows the
/// count and no rows rather than Sent mail under an Inbox heading.
struct BoardInMailFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    var body: some View {
        Group { content }
            .task {
                guard let app else { return }
                await app.inMail.loadIfNeeded()
                await app.inMail.loadMailIdentityIfNeeded()
            }
    }

    private var inboxThreads: [InMailThread] {
        guard let store = app?.inMail else { return [] }
        if store.foldersDisabled {
            var inbox = InMailListFilter()
            inbox.category = nil
            return store.localThreads(matching: inbox)
        }
        guard store.filter.folder.isInbox else { return [] }
        return store.threads.sorted { $0.updatedAt > $1.updatedAt }
    }

    @ViewBuilder
    private var content: some View {
        let store = app?.inMail
        let rows = inboxThreads
        let counts = store?.systemCounts[.inbox]
        let state = store?.loadState ?? .idle
        let presentation = BoardLoadPresentation.resolve(
            loaded: state == .loaded,
            failed: { if case .failed = state { return true }; return false }(),
            hasContent: !rows.isEmpty || (counts?.total ?? 0) > 0)
        switch presentation {
        case .loading:
            BoardStatusFace(size: size, title: "In-Mail", symbol: "envelope.fill",
                            message: "Loading your mail…", isLoading: true)
        case .failed:
            BoardStatusFace(size: size, title: "In-Mail", symbol: "envelope.fill",
                            message: "Couldn't load your mail.")
        case .empty:
            BoardStatusFace(size: size, title: "In-Mail", symbol: "envelope.fill",
                            message: emptyMessage)
        case .content:
            mail(rows: rows, counts: counts)
        }
    }

    /// An empty inbox and a mailbox that does not exist yet are different
    /// facts, and only a loaded identity may claim the second.
    private var emptyMessage: String {
        guard let store = app?.inMail, store.mailIdentityState == .loaded else { return "Your In-Mail is clear." }
        guard let identity = store.mailIdentity else { return "Your mailbox isn't set up yet." }
        return identity.status == .active
            ? "Your In-Mail is clear."
            : "Your mailbox is \(identity.status.label.lowercased())."
    }

    private func unreadText(rows: [InMailThread], counts: InMailFolderCounts?) -> String {
        if let counts { return "\(counts.unread)" }
        let loaded = rows.filter(\.unread).count
        return app?.inMail.hasMore == true ? "\(loaded)+" : "\(loaded)"
    }

    @ViewBuilder
    private func mail(rows: [InMailThread], counts: InMailFolderCounts?) -> some View {
        switch BoardFamily(size) {
        case .inline, .round, .square:
            BoardMetricFace(size: size, value: unreadText(rows: rows, counts: counts), label: "unread", symbol: "envelope.fill")
        case .wide, .big, .tall:
            VStack(alignment: .leading, spacing: 10) {
                BoardFaceHeader(title: "In-Mail", symbol: "envelope.fill",
                                trailing: "\(unreadText(rows: rows, counts: counts)) unread")
                if rows.isEmpty {
                    Spacer(minLength: 0)
                    Text("Tap to open your inbox.").font(.system(size: 15)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                } else {
                    ForEach(rows.prefix(size == .medium ? 2 : 5)) { thread in
                        Button {
                            app?.navigation.push(.messages(.inMail(.thread(thread.id))))
                            HapticEngine.shared.play(.navigation)
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(thread.displaySenderName)
                                        .font(.system(size: 14, weight: thread.unread ? .bold : .semibold))
                                        .foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8)
                                    Text(thread.subject.isEmpty ? thread.preview : thread.subject)
                                        .font(.system(size: 13)).foregroundStyle(.secondary)
                                        .lineLimit(1).minimumScaleFactor(0.8)
                                }
                                Spacer(minLength: 4)
                                if thread.unread { Circle().fill(Color.primary).frame(width: 8, height: 8) }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: nil))
                        .accessibilityLabel(thread.unread ? "\(thread.displaySenderName), unread" : thread.displaySenderName)
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(BoardMetrics.padding)
        }
    }
}

/// The next scheduled post and anything that failed, from the store's own
/// Board snapshot — never the Drafts list's shared filter. Tap opens
/// Drafts, where Scheduled lives.
struct BoardScheduledFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    var body: some View {
        Group { content }
            .task { await app?.scheduledPosts.loadBoardSnapshotIfNeeded() }
    }

    @ViewBuilder
    private var content: some View {
        let store = app?.scheduledPosts
        let snapshot = store?.boardSnapshot
        let presentation = BoardLoadPresentation.resolve(
            loaded: snapshot != nil,
            failed: snapshot == nil && store?.boardLoadError != nil,
            hasContent: !(snapshot?.pending.isEmpty ?? true) || !(snapshot?.failed.isEmpty ?? true))
        switch presentation {
        case .loading:
            BoardStatusFace(size: size, title: "Scheduled", symbol: "clock.badge.checkmark",
                            message: "Loading scheduled posts…", isLoading: true)
        case .failed:
            BoardStatusFace(size: size, title: "Scheduled", symbol: "clock.badge.checkmark",
                            message: "Couldn't load scheduled posts.")
        case .empty:
            BoardStatusFace(size: size, title: "Scheduled", symbol: "clock.badge.checkmark",
                            message: "Nothing scheduled.")
        case .content:
            if let snapshot { posts(snapshot) }
        }
    }

    @ViewBuilder
    private func posts(_ snapshot: ScheduledPostsStore.BoardSnapshot) -> some View {
        switch BoardFamily(size) {
        case .inline, .round, .square:
            BoardMetricFace(size: size, value: "\(snapshot.pending.count)",
                            label: snapshot.failed.isEmpty ? "scheduled" : "scheduled · \(snapshot.failed.count) failed",
                            symbol: "clock.badge.checkmark")
        case .wide, .big, .tall:
            VStack(alignment: .leading, spacing: 8) {
                BoardFaceHeader(title: "Scheduled", symbol: "clock.badge.checkmark",
                                trailing: snapshot.pending.isEmpty ? nil : "\(snapshot.pending.count)")
                if let next = snapshot.next {
                    Text(next.preview).font(.system(size: 16, weight: .medium))
                        .lineLimit(2).minimumScaleFactor(0.8)
                    Label(ScheduledPostTimeZone.line(for: next.publishAt), systemImage: "clock")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    if size != .medium {
                        ForEach(snapshot.pending.dropFirst().prefix(3)) { post in
                            HStack(spacing: 8) {
                                Text(post.preview).font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.8)
                                Spacer(minLength: 4)
                                Text(post.publishAt, format: .dateTime.weekday(.abbreviated).hour().minute())
                                    .font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                if !snapshot.failed.isEmpty {
                    Label(snapshot.failed.count == 1
                          ? "1 post couldn't be published"
                          : "\(snapshot.failed.count) posts couldn't be published",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.red)
                        .lineLimit(2).minimumScaleFactor(0.8)
                }
            }
            .padding(BoardMetrics.padding)
        }
    }
}

/// Places opened recently on this iPhone (`SpatialRecents`, on-device
/// only). Modules appear only when the catalogue can name them and they
/// are still installed; the Board itself is left out.
struct BoardRecentsFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    struct Row: Identifiable {
        let route: AppRoute
        let title: String
        let symbol: String
        var id: String { RouteSerializer.serialize(route) }
    }

    private var rows: [Row] {
        var seen = Set<String>()
        var result: [Row] = []
        for route in SpatialRecents.load() {
            if route == .board { continue }
            let row: Row?
            if case .module(let id, _) = route {
                row = app.flatMap { app in
                    app.catalogue.installedIDs.contains(id)
                        ? app.catalogue.product(id).map { Row(route: route, title: $0.name, symbol: "shippingbox.fill") }
                        : nil
                }
            } else {
                row = SpatialRecents.label(for: route).map { Row(route: route, title: $0.title, symbol: $0.symbol) }
            }
            guard let row, seen.insert(row.id).inserted else { continue }
            result.append(row)
        }
        return result
    }

    var body: some View {
        Group {
            let rows = rows
            if rows.isEmpty {
                BoardStatusFace(size: size, title: "Recents", symbol: "clock.arrow.circlepath",
                                message: "Places you open will show here.")
            } else if BoardFamily(size) == .square || BoardFamily(size) == .round || BoardFamily(size) == .inline {
                BoardMetricFace(size: size, value: "\(rows.count)", label: "recent places", symbol: "clock.arrow.circlepath")
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    BoardFaceHeader(title: "Recents", symbol: "clock.arrow.circlepath")
                    ForEach(rows.prefix(size == .medium ? 3 : 6)) { row in
                        Button {
                            app?.navigation.open(row.route)
                            HapticEngine.shared.play(.navigation)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: row.symbol).font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.secondary).frame(width: 24)
                                Text(row.title).font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: nil))
                    }
                    Spacer(minLength: 0)
                }
                .padding(BoardMetrics.padding)
            }
        }
        .task {
            guard let app, !app.catalogue.installationsLoaded else { return }
            await app.catalogue.load()
        }
    }
}

/// Stories from people you follow: real rail groups, avatars and names.
/// No seen or unseen claim is made here — the rail summary's ring is the
/// Stories surface's to draw, and a tile must not invent a badge from it.
/// Tap opens Stories.
struct BoardStoriesFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    var body: some View {
        Group { content }
            .task { await app?.stories.loadIfNeeded() }
    }

    @ViewBuilder
    private var content: some View {
        let groups = StoryStore.homeTrayGroups(app?.stories.groups ?? []).filter(\.hasStories)
        let state = app?.stories.loadState ?? .idle
        let presentation = BoardLoadPresentation.resolve(
            loaded: state == .loaded,
            failed: { if case .failed = state { return true }; return false }(),
            hasContent: !groups.isEmpty)
        switch presentation {
        case .loading:
            BoardStatusFace(size: size, title: "Stories", symbol: "circle.dashed",
                            message: "Loading stories…", isLoading: true)
        case .failed:
            BoardStatusFace(size: size, title: "Stories", symbol: "circle.dashed",
                            message: "Couldn't load stories.")
        case .empty:
            BoardStatusFace(size: size, title: "Stories", symbol: "circle.dashed",
                            message: "No stories right now.")
        case .content:
            people(groups)
        }
    }

    @ViewBuilder
    private func people(_ groups: [StoryGroup]) -> some View {
        switch BoardFamily(size) {
        case .inline:
            HStack(spacing: 10) {
                ForEach(groups.prefix(5)) { group in
                    ModulaAvatar(initials: group.author.initials, url: group.author.avatarURL, size: 44, name: group.author.displayName)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22)
        case .round, .square:
            BoardMetricFace(size: size, value: "\(groups.count)",
                            label: groups.count == 1 ? "person with a story" : "people with stories",
                            symbol: "circle.dashed")
        case .wide, .big, .tall:
            VStack(alignment: .leading, spacing: 12) {
                BoardFaceHeader(title: "Stories", symbol: "circle.dashed")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: size == .tall ? 2 : 4), spacing: 14) {
                    ForEach(groups.prefix(size == .medium ? 4 : 8)) { group in
                        VStack(spacing: 5) {
                            ModulaAvatar(initials: group.author.initials, url: group.author.avatarURL, size: 56, name: group.author.displayName)
                            Text(group.author.displayName).font(.system(size: 12, weight: .semibold))
                                .lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(BoardMetrics.padding)
        }
    }
}
