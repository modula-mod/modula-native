import SwiftUI

private enum DraftLibraryFilter: String, CaseIterable, Identifiable {
    case all, posts, stories, inMail, reels
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "All"
        case .posts: "Posts"
        case .stories: "Stories"
        case .inMail: "In-Mail"
        case .reels: "Reels"
        }
    }
    var symbol: String {
        switch self {
        case .all: "square.stack"
        case .posts: "square.and.pencil"
        case .stories: "circle.dashed"
        case .inMail: "envelope"
        case .reels: "film"
        }
    }
}

/// Finds 694 and 696, pure so they can be tested without a screen.
enum ScheduledPostPresentation {
    /// How long until a pending post is due, at minute granularity — the
    /// granularity the label's declared schedule actually redraws at. A
    /// post past its time is "due", never claimed published: the server
    /// state beside it is the truth.
    static func countdown(publishAt: Date, now: Date) -> String {
        let seconds = publishAt.timeIntervalSince(now)
        guard seconds > 0 else { return "Due now — waiting for the server" }
        let minutes = Int((seconds / 60).rounded(.down))
        if minutes < 1 { return "Publishes in under a minute" }
        if minutes < 60 { return "Publishes in \(minutes) \(minutes == 1 ? "minute" : "minutes")" }
        let hours = minutes / 60
        if hours < 24 {
            let rest = minutes % 60
            return rest == 0 ? "Publishes in \(hours) \(hours == 1 ? "hour" : "hours")"
                             : "Publishes in \(hours)h \(rest)m"
        }
        let days = hours / 24
        let rest = hours % 24
        return rest == 0 ? "Publishes in \(days) \(days == 1 ? "day" : "days")"
                         : "Publishes in \(days)d \(rest)h"
    }

    /// Find 696: a gauge only for a bounded measure whose limit the server
    /// actually sent and whose count is the whole pending list, not a
    /// page. Over the limit keeps the true count in words.
    static func pendingGauge(count: Int, limit: Int, limitIsServerProvided: Bool,
                             hasMorePages: Bool) -> (value: Int, limit: Int, words: String)? {
        guard limitIsServerProvided, !hasMorePages, limit > 0, count >= 0 else { return nil }
        let words = count > limit
            ? "\(count) pending, over the limit of \(limit)"
            : "\(count) of \(limit) pending"
        return (min(count, limit), limit, words)
    }
}

struct DraftsView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pendingDiscard: (DraftKind, String)?
    @State private var pendingCancelScheduled: ScheduledPost?
    @State private var rescheduleTarget: ScheduledPost?
    @State private var filter: DraftLibraryFilter = .all
    @State private var timeMachineDraftID: String?

    private var items: [DraftLibraryItem] {
        switch filter {
        case .all: app.drafts.libraryItems
        case .posts: app.drafts.libraryItems.filter { $0.kind == .post }
        case .stories: app.drafts.libraryItems.filter { $0.kind == .story }
        case .inMail: app.drafts.libraryItems.filter { $0.kind == .inMail }
        case .reels: []
        }
    }

    var body: some View {
        List {
            // P13: scheduled posts from GET /v1/me/scheduled-posts, filtered by
            // server state. They publish on the server at the scheduled time;
            // pending ones can be sent now, rescheduled, or cancelled here.
            if app.creationCapabilities.scheduledPublish {
                Section("Scheduled") {
                    ModulaSegmentedControl(
                        "Show",
                        selection: Binding(
                            get: { app.scheduledPosts.filter },
                            set: { state in Task { await app.scheduledPosts.setFilter(state) } }
                        ),
                        options: ScheduledPostState.allCases,
                        title: { $0.title }
                    )
                    if app.scheduledPosts.filter == .pending, !app.scheduledPosts.isLoading,
                       let gauge = ScheduledPostPresentation.pendingGauge(
                           count: app.scheduledPosts.items.count,
                           limit: app.creationCapabilities.schedulePolicy.maxPending,
                           limitIsServerProvided: app.creationCapabilities.schedulePolicyIsServerProvided,
                           hasMorePages: app.scheduledPosts.nextCursor != nil) {
                        // Find 696: the range is the server's own pending
                        // limit and the words carry it too — no decorative
                        // ring, and no gauge at all from the fallback limit
                        // or from one page of a longer list.
                        Gauge(value: Double(gauge.value), in: 0...Double(gauge.limit)) {
                            Text("Pending scheduled posts")
                        } currentValueLabel: {
                            Text(gauge.words)
                        }
                        .gaugeStyle(.linearCapacity)
                        .accessibilityLabel("Pending scheduled posts")
                        .accessibilityValue(gauge.words)
                        .accessibilityIdentifier("drafts.scheduled.gauge")
                    }
                    if app.scheduledPosts.filter == .failed && !app.scheduledPosts.items.isEmpty {
                        Label(
                            "Needs attention — these posts didn’t publish. Try again, pick a new time, copy the text to a draft, or discard them.",
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("drafts.scheduled.needsAttention")
                    }
                    if app.scheduledPosts.isLoading && app.scheduledPosts.items.isEmpty {
                        ProgressView()
                    } else if app.scheduledPosts.items.isEmpty {
                        Text(app.scheduledPosts.filter == .pending
                            ? "No scheduled posts. Schedule one from the composer."
                            : "No \(app.scheduledPosts.filter.title.lowercased()) posts.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(app.scheduledPosts.items) { item in
                            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                                HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                                    Image(systemName: "calendar.badge.clock")
                                        .foregroundStyle(app.appearance.liveAccent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.preview)
                                            .lineLimit(2)
                                        // Find 179: the zone this time is
                                        // shown in, and a plain reason
                                        // instead of the server's code.
                                        Text(ScheduledPostTimeZone.line(for: item.publishAt))
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                        if item.isPending {
                                            // Find 694: only this label redraws,
                                            // on the minute schedule its words
                                            // actually need — not the list, and
                                            // not every second.
                                            TimelineView(.everyMinute) { context in
                                                Text(ScheduledPostPresentation.countdown(
                                                    publishAt: item.publishAt, now: context.date))
                                                    .font(.footnote.weight(.semibold))
                                                    .foregroundStyle(.secondary)
                                                    .monospacedDigit()
                                            }
                                            .id(item.publishAt)
                                        }
                                        if item.state == .failed {
                                            Text(item.plainFailureReason)
                                                .font(.footnote)
                                                .foregroundStyle(.secondary)
                                        } else if item.state != .pending {
                                            Text(item.state.title)
                                                .font(.footnote)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer(minLength: 8)
                                }
                                if item.isPending {
                                    HStack {
                                        Button("Send now") { Task { await app.scheduledPosts.sendNow(id: item.id) } }
                                        Button("Reschedule") { rescheduleTarget = item }
                                        Button("Cancel") { pendingCancelScheduled = item }
                                    }
                                    .font(.footnote.weight(.semibold))
                                    .buttonStyle(.bordered)
                                }

                                if item.state == .failed {
                                    // Find 179: needs attention, with a way out.
                                    // Try again and Reschedule go through the
                                    // server retry, which re-checks the media
                                    // and the pending cap; the text copy is
                                    // local and says the media stays behind.
                                    HStack {
                                        Button("Try again") { Task { await app.scheduledPosts.retry(id: item.id) } }
                                        Button("Reschedule") { rescheduleTarget = item }
                                        Button("Discard") { pendingCancelScheduled = item }
                                    }
                                    .font(.footnote.weight(.semibold))
                                    .buttonStyle(.bordered)
                                    if !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        Button("Copy text to a new draft") { copyTextToDraft(item) }
                                            .font(.footnote.weight(.semibold))
                                            .buttonStyle(.bordered)
                                    }
                                }
                            }
                            .accessibilityIdentifier("drafts.scheduled.\(item.id)")
                        }
                        if app.scheduledPosts.nextCursor != nil {
                            Button("Load more") { Task { await app.scheduledPosts.loadMore() } }
                                .font(.footnote)
                        }
                    }
                    if let error = app.scheduledPosts.loadError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            DraftOfflineQueueSection()
            if let error = app.drafts.saveError {
                Section {
                    Label(error, systemImage: "exclamationmark.icloud")
                    Button {
                        HapticEngine.shared.play(app.drafts.flush() ? .success : .failure)
                    } label: {
                        Text("Retry Save").font(.body.weight(.semibold))
                            .padding(.horizontal, ModulaSpacing.lg).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .modulaPrimaryCTA()
                }
            }
            // Find 61: draft-sync exceptions in one place. Counts come from
            // the same per-item states the rows show; this covers drafts
            // only and claims nothing about notes, collections or settings.
            if app.drafts.capabilities.anyServerDraftSync, !syncExceptions.isEmpty {
                Section("Draft sync") {
                    ForEach(syncExceptions, id: \.self) { line in
                        Label(line, systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if filter != .all {
                        Button("Show all drafts") { filter = .all }
                    }
                    Button("Try syncing again") { Task { await app.drafts.refresh() } }
                        .disabled(app.drafts.isRefreshing)
                }
                .accessibilityIdentifier("drafts.syncExceptions")
            }
            if let error = app.drafts.syncError {
                Section {
                    Label(error, systemImage: "arrow.triangle.2.circlepath.icloud")
                        .foregroundStyle(.secondary)
                    Button("Retry Sync") { Task { await app.drafts.refresh() } }
                }
            }
            if filter == .reels {
                Section {
                    Text("Reel drafts aren’t stored on this device.")
                        .foregroundStyle(.secondary)
                }
            } else if items.isEmpty {
                Section {
                    ModulaEmptyState(
                        title: "No drafts",
                        message: "Unfinished posts, stories and letters appear here.",
                        symbol: "doc.text",
                        primaryTitle: "Start a post",
                        primaryAction: { app.presentComposer(.post) },
                        fillsHeight: false
                    )
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            } else {
                Section {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                            DraftRow(item: item) {
                                continueDraft(kind: item.kind, id: item.id)
                            } onDelete: {
                                pendingDiscard = (item.kind, item.id)
                            }
                            if syncEnabled(for: item.kind), item.syncState == .conflict {
                                Text("This draft changed on another device. Both versions are preserved until you choose.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                HStack {
                                    Button("Use Server") { resolveConflictUsingServer(item) }
                                    Button("Keep Both") { resolveConflictKeepingLocal(item) }
                                }
                                .buttonStyle(.bordered)
                                conflictDetail(item)
                            }
                            if item.kind == .post {
                                HStack {
                                    Button("History & versions") { timeMachineDraftID = item.id }
                                        .accessibilityIdentifier("drafts.time.open.\(item.id)")
                                    if let label = app.drafts.branchLabel(for: item.id) {
                                        Label(label, systemImage: "arrow.triangle.branch")
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                    if app.drafts.queuedItem(for: item.id) != nil {
                                        Label("Waiting to post", systemImage: "wifi.slash")
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                                .font(.footnote.weight(.semibold))
                                .buttonStyle(.bordered)
                            }
                            if item.kind == .inMail, app.drafts.capabilities.serverInMailDrafts, item.syncState == .synced {
                                HStack {
                                    Button("Send") {
                                        Task { _ = await app.drafts.sendInMailDraft(id: item.id) }
                                    }
                                }
                                .buttonStyle(.bordered)
                            }
                            if item.kind == .story, app.drafts.capabilities.serverStoryDrafts, item.syncState == .synced {
                                HStack {
                                    Button("Publish") {
                                        Task {
                                            await app.stories.probeCapabilities()
                                            _ = await app.drafts.publishStoryDraft(id: item.id, closeFriendsEnabled: app.stories.capabilities.closeFriends)
                                        }
                                    }
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                }
            }
            DraftCaptureInboxSection()
            DraftDeletedSection()
            Section {
                if let saved = app.drafts.lastSavedAt {
                    ModulaAutosaveIndicator(savedAt: saved)
                }
                Text(app.drafts.capabilities.anyServerDraftSync
                     ? "Drafts sync with your account and keep a private offline cache on this device. A draft that hasn’t synced yet — for example an offline edit — lives only on this device until it syncs."
                     : "Drafts are saved automatically. They’re stored on this device for now — sync follows you across devices once the server draft service is ready.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .modulaSoftScrollEdge()
        .refreshableIf(app.drafts.capabilities.anyServerDraftSync) { await app.drafts.refresh() }
        .task {
            if app.drafts.capabilities.anyServerDraftSync {
                await app.drafts.refresh()
            }
            if app.creationCapabilities.scheduledPublish {
                await app.scheduledPosts.load()
            }
        }
        .modulaCanvas()
        .navigationTitle("Drafts")
        // Inline like the rest of the app: an inherited large title stuck over the first row.
        .navigationBarTitleDisplayMode(.inline)
        .modulaPinnedTopBar { draftsFilterBar }
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: filter)
        .accessibilityIdentifier("drafts.root")
        .confirmationDialog(
            "Discard draft?",
            isPresented: Binding(
                get: { pendingDiscard != nil },
                set: { if !$0 { pendingDiscard = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Discard", role: .destructive) {
                if let pending = pendingDiscard {
                    app.drafts.discard(kind: pending.0, id: pending.1)
                    HapticEngine.shared.play(.warning)
                }
                pendingDiscard = nil
            }
            Button("Cancel", role: .cancel) { pendingDiscard = nil }
        } message: {
            Text("It stays in Recently deleted on this iPhone for 30 days. The server copy is deleted now.")
        }
        .sheet(item: Binding(
            get: { timeMachineDraftID.map { TimeMachineTarget(id: $0) } },
            set: { timeMachineDraftID = $0?.id }
        )) { target in
            DraftTimeMachineSheet(draftID: target.id)
        }
        .confirmationDialog(
            pendingCancelScheduled?.state == .failed
                ? "Discard this failed post?"
                : "Cancel this scheduled post?",
            isPresented: Binding(
                get: { pendingCancelScheduled != nil },
                set: { if !$0 { pendingCancelScheduled = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(pendingCancelScheduled?.state == .failed ? "Discard post" : "Cancel post", role: .destructive) {
                if let pending = pendingCancelScheduled {
                    Task {
                        if await app.scheduledPosts.cancel(id: pending.id) {
                            HapticEngine.shared.play(.warning)
                        }
                    }
                    pendingCancelScheduled = nil
                }
            }
            Button("Keep it", role: .cancel) { pendingCancelScheduled = nil }
        } message: {
            Text(pendingCancelScheduled?.state == .failed
                ? "It will be removed from Failed. Copy the text to a draft first if you want to keep it."
                : "It won’t publish at the scheduled time.")
        }
        .sheet(item: $rescheduleTarget) { item in
            NavigationStack {
                PostScheduleSheet(
                    // A failed post's time is in the past, outside the
                    // picker's range: start from the sheet's own default.
                    initial: item.state == .failed ? nil : item.publishAt,
                    policy: app.creationCapabilities.schedulePolicy,
                    onSave: { date in
                        Task {
                            if item.state == .failed {
                                await app.scheduledPosts.retry(id: item.id, publishAt: date)
                            } else {
                                await app.scheduledPosts.reschedule(id: item.id, to: date)
                            }
                        }
                        rescheduleTarget = nil
                    },
                    onClear: { rescheduleTarget = nil },
                    onCancel: { rescheduleTarget = nil }
                )
            }
        }
    }

    /// Find 179: text only, and the message says so. The scheduled post
    /// stays where it is until the user discards it.
    private func copyTextToDraft(_ item: ScheduledPost) {
        guard let draft = item.textOnlyDraft() else { return }
        app.drafts.upsertPost(draft, debounce: false)
        HapticEngine.shared.play(.success)
        app.navigation.flash(
            "Text copied to a new draft. Photos and videos were not copied.",
            symbol: "doc.text"
        )
    }

    private func syncEnabled(for kind: DraftKind) -> Bool {
        switch kind {
        case .post: app.drafts.capabilities.serverPostDrafts
        case .inMail: app.drafts.capabilities.serverInMailDrafts
        case .story: app.drafts.capabilities.serverStoryDrafts
        }
    }

    private var syncExceptions: [String] {
        let all = app.drafts.libraryItems.filter { syncEnabled(for: $0.kind) }
        func line(_ count: Int, _ one: String, _ many: String) -> String? {
            count == 0 ? nil : "\(count) \(count == 1 ? one : many)"
        }
        return [
            line(all.filter { $0.syncState == .conflict }.count,
                 "draft needs review — it changed on another device",
                 "drafts need review — they changed on another device"),
            line(all.filter { $0.syncState == .failed }.count,
                 "draft couldn\u{2019}t sync and is kept on this phone",
                 "drafts couldn\u{2019}t sync and are kept on this phone"),
            line(all.filter { $0.syncState == .pending && !$0.isSyncing }.count,
                 "draft is waiting to sync", "drafts are waiting to sync"),
        ].compactMap { $0 }
    }

    @ViewBuilder
    private func conflictDetail(_ item: DraftLibraryItem) -> some View {
        let fields = app.drafts.conflictFields(for: item)
        if fields.isEmpty {
            Text("The two copies differ in details this screen can\u{2019}t show. Keep Both preserves everything.")
                .font(.footnote).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                ForEach(fields) { field in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(field.name).font(.footnote.weight(.semibold))
                        Text("On this phone: \(field.onThisPhone)").font(.footnote).lineLimit(3)
                        Text("On the server: \(field.onServer)")
                            .font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                    }
                }
            }
            .accessibilityIdentifier("drafts.conflict.\(item.id)")
        }
    }

    private func resolveConflictUsingServer(_ item: DraftLibraryItem) {
        switch item.kind {
        case .post: app.drafts.resolveConflictUsingServer(id: item.id)
        case .inMail: app.drafts.resolveInMailConflictUsingServer(id: item.id)
        case .story: app.drafts.resolveStoryConflictUsingServer(id: item.id)
        }
    }

    private func resolveConflictKeepingLocal(_ item: DraftLibraryItem) {
        switch item.kind {
        case .post: app.drafts.resolveConflictKeepingLocal(id: item.id)
        case .inMail: app.drafts.resolveInMailConflictKeepingLocal(id: item.id)
        case .story: app.drafts.resolveStoryConflictKeepingLocal(id: item.id)
        }
    }

    private func continueDraft(kind: DraftKind, id: String) {
        HapticEngine.shared.play(.navigation)
        switch kind {
        case .post:
            app.drafts.pendingResumeID = id
            app.navigation.present(.composer(.post))
        case .inMail:
            // Resume this exact draft (not always the primary one).
            app.drafts.pendingResumeID = id
            app.navigation.open(.messages(.inMail(.compose)))
        case .story:
            if app.stories.capabilities.create {
                app.drafts.pendingResumeID = id
                app.navigation.open(.stories(.create))
            } else {
                // Was a silent no-op.
                app.navigation.flash("Stories can’t be published yet. Your draft is kept.", symbol: "exclamationmark.circle")
            }
        }
    }


    /// Same shared segmented control as Activity: icon + label, counts as badges, edge-faded when it scrolls.
    ///
    /// Motion step 4: the bar is pinned to scrolling mode. With the default fixed row,
    /// `ViewThatFits` flips between the fixed and scrolling layouts whenever badge counts
    /// change the segments' intrinsic widths, and the whole bar shifts. A width gate would
    /// not fix it: 402-440 pt phones (including the 440 pt iPhone 17 Pro Max) sit in the
    /// flip zone, so the bar stays scrolling on every width and the thumb does the moving.
    private var draftsFilterBar: some View {
        let items = app.drafts.libraryItems
        let counts: [DraftLibraryFilter: Int] = [
            .all: items.count,
            .posts: items.filter { $0.kind == .post }.count,
            .stories: items.filter { $0.kind == .story }.count,
            .inMail: items.filter { $0.kind == .inMail }.count,
            .reels: 0
        ]
        return ModulaSegmentedControl(
            segments: DraftLibraryFilter.allCases.map { option in
                let count = counts[option] ?? 0
                return .init(id: option, title: option.title, systemImage: option.symbol,
                             badgeCount: option == .all ? nil : (count > 0 ? count : nil))
            },
            selection: $filter,
            forceScroll: true,
            accessibilityLabel: "Drafts filter",
            identifier: { "drafts.filter.\($0.rawValue)" }
        )
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("drafts.filters")
    }
}

private extension View {
    /// Pins the shared segmented control under the navigation bar, matching Activity.
    @ViewBuilder
    func modulaPinnedTopBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        if #available(iOS 26.0, *) {
            let content = bar()
            self.safeAreaBar(edge: .top, spacing: 0) { content }
        } else {
            let content = bar()
            self.safeAreaInset(edge: .top, spacing: 0) {
                content.background { ModulaEdgeBlur(edge: .top, solid: 0.6).padding(.bottom, -ModulaEdgeBlur.restingFade) }
            }
        }
    }
}

struct DraftRow: View {
    @Environment(AppEnvironment.self) private var app
    let item: DraftLibraryItem
    var onContinue: () -> Void
    var onDelete: () -> Void

    var body: some View {
        Button(action: onContinue) {
            HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color(hex: "#D66056"))
                    .frame(width: 36, height: 36)
                    .background(Color(hex: "#D66056").opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(item.preview)
                        .font(.body.weight(.semibold))
                        .lineLimit(2)
                        .foregroundStyle(.primary)
                    Text("Edited \(ModulaTimeFormat.short(item.lastEdited))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if item.mediaCount > 0 || item.audienceTitle != nil {
                        HStack(spacing: ModulaSpacing.xs) {
                            if item.mediaCount > 0 {
                                Label("\(item.mediaCount) \(item.mediaCount == 1 ? "media item" : "media items")", systemImage: "photo")
                            }
                            if let audience = item.audienceTitle {
                                Label(audience, systemImage: "person.2")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    if syncLabelVisible {
                        Label(syncLabel, systemImage: syncSymbol)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, ModulaSpacing.xxs)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) draft")
        .accessibilityValue("\(item.preview). Last edited \(ModulaTimeFormat.short(item.lastEdited))")
        .accessibilityHint("Continue draft")
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button("Continue", systemImage: "arrow.right.circle", action: onContinue)
                .tint(ModulaSwipeTint.blue.color)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
            .tint(ModulaSwipeTint.red.color)
            Button("Continue", systemImage: "arrow.right.circle", action: onContinue)
                .tint(ModulaSwipeTint.blue.color)
        }
        .contextMenu {
            Button("Continue", systemImage: "arrow.right.circle", action: onContinue)
            Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }

    private var title: String {
        switch item.kind {
        case .post: "Post"
        case .inMail: "In-Mail"
        case .story: "Story"
        }
    }

    private var icon: String {
        switch item.kind {
        case .post: "square.and.pencil"
        case .inMail: "envelope"
        case .story: "circle.dashed"
        }
    }

    private var syncLabelVisible: Bool {
        switch item.kind {
        case .post: app.drafts.capabilities.serverPostDrafts
        case .inMail: app.drafts.capabilities.serverInMailDrafts
        case .story: app.drafts.capabilities.serverStoryDrafts
        }
    }

    private var syncLabel: String {
        if item.isSyncing { return "Syncing" }
        switch item.syncState {
        case .synced: return "Synced"
        case .pending: return "Waiting to sync"
        case .conflict: return "Needs review"
        case .failed: return "Couldn\u{2019}t sync"
        case .localOnly: return "On this phone"
        }
    }

    private var syncSymbol: String {
        switch item.syncState {
        case .synced: "checkmark.icloud"
        case .pending: "arrow.triangle.2.circlepath.icloud"
        case .conflict: "exclamationmark.arrow.triangle.2.circlepath"
        case .failed: "icloud.slash"
        case .localOnly: "iphone"
        }
    }
}

/// Offered when opening compose with an existing draft (presented via
/// `AppEnvironment.presentComposer` as the `.draftRestore` sheet).
/// The handlers own the presentation state: each one replaces this sheet
/// with the composer (or clears it), so the buttons must not also call
/// `dismiss()` — that would clear the presentation the handler just set.
struct DraftRestorePrompt: View {
    var onContinue: () -> Void
    var onStartNew: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            Text("Continue your draft?")
                .font(.title3.weight(.semibold))
            Text("You have an unfinished post. Continue editing or start a new one.")
                .foregroundStyle(.secondary)
            HStack {
                Button("Start New") {
                    onStartNew()
                }
                .buttonStyle(.modulaSecondary)
                Spacer()
                Button {
                    HapticEngine.shared.play(.navigation)
                    onContinue()
                } label: {
                    Text("Continue Draft").font(.body.weight(.semibold))
                        .padding(.horizontal, ModulaSpacing.lg).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .modulaPrimaryCTA()
            }
        }
        .padding(20)
        .accessibilityIdentifier("drafts.restore")
    }
}


private extension View {
    @ViewBuilder
    func refreshableIf(_ enabled: Bool, action: @escaping @Sendable () async -> Void) -> some View {
        if enabled {
            self.modulaRefreshable(action)
        } else {
            self
        }
    }
}

private struct TimeMachineTarget: Identifiable { let id: String }
