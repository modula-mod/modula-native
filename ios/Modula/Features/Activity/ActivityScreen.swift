import SwiftUI

/// Where a tap on an Activity row goes. A real post, identity, module or
/// requests destination keeps the established navigation. A row the server
/// gave no destination (system, team, Moliboo and unknown kinds can all
/// decode that way), and a request row tapped while already in Requests,
/// opens the notification's own detail screen instead of marking itself
/// read and going nowhere. The detail is pushed, so Back returns to the
/// exact Activity list the person came from.
enum ActivityRowOpenTarget: Equatable {
    case destination(AppRoute)
    case detail(String)

    static func resolve(event: ActivityEvent, mode: ActivityMode) -> Self {
        if mode == .requests, event.destination == .activityRequests {
            return .detail(event.id)
        }
        if let route = event.destination.route { return .destination(route) }
        return .detail(event.id)
    }
}

struct ActivityScreen: View {
    let mode: ActivityMode
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var requestBusyID: ActivityEventID?
    @State private var chip: ActivityChip = .all
    /// Unread IDs captured at load, so read rows stay in "New" until the next refresh.
    @State private var newIDs: Set<ActivityEventID> = []
    @State private var scrollPosition = ScrollPosition(edge: .top)
    @State private var showsTray = false

    var body: some View {
        Group {
            if app.auth.account == nil {
                signedOut
            } else {
                signedIn
            }
        }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .navigationTitle("Activity")
        // Compact header, consistent with the other tabs (Messages and the
        // rest use the inline title): the large title block ate roughly a
        // seventh of the screen before the first notification (Andrei,
        // 2026-12-17: "too much wasted vertical space").
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("activity.\(mode.rawValue)")
        .task(id: mode) {
            await app.activity.loadIfNeeded(mode, signedIn: app.auth.isSignedIn)
            if mode == .all { await app.activity.loadIfNeeded(.requests, signedIn: app.auth.isSignedIn) }
            captureNew()
            // Value moment for the push soft pre-prompt (policy decides; never on first launch).
            if mode == .all {
                try? await Task.sleep(for: .seconds(1.2))
                app.push.noteMoment(.activityViewed)
            }
            #if DEBUG
            if let c = ActivityDebugFixture.initialChip { chip = c }
            if ActivityDebugFixture.startsScrolled {
                try? await Task.sleep(for: .seconds(1.5))
                scrollPosition.scrollTo(y: 300)
            }
            #endif
        }
        .onChange(of: app.activity.state(for: mode).lastRefresh) { _, _ in captureNew() }
        .onChange(of: app.auth.account?.accountId) { _, _ in
            Task {
                await app.activity.refresh(mode, signedIn: app.auth.isSignedIn)
                if mode == .all { await app.activity.loadIfNeeded(.requests, signedIn: app.auth.isSignedIn) }
            }
        }
        .overlay(alignment: .bottom) {
            if let message = app.activity.actionError {
                ModulaErrorBanner(message: message, identifier: "activity.banner") {
                    app.activity.clearActionError()
                }
            }
        }
    }

    private var calm: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }

    private func captureNew() {
        newIDs = Set(app.activity.state(for: mode).events.filter { !$0.isRead }.map(\.id))
    }

    private var signedOut: some View {
        ContentUnavailableView {
            Label("Sign in to see your activity", systemImage: "bell.badge")
        } description: {
            Text("Mentions, reactions, and requests appear here after you sign in.")
        } actions: {
            Button {
                app.navigation.requestAuthentication(returningTo: .activity(mode))
                HapticEngine.shared.play(.navigation)
            } label: {
                Text("Sign In")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, GeneratedDesignContract.Spacing.lg)
                    .frame(minHeight: GeneratedDesignContract.Layout.minimumTouchTarget)
                    .contentShape(Capsule())
            }
            .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
            .modulaPrimaryCTA()
            .accessibilityIdentifier("activity.sign-in")
        }
        .padding(.horizontal, ModulaLayout.contentInset)
    }

    private var signedIn: some View {
        let state = app.activity.state(for: mode)
        let dismissed = app.activity.dismissedIDs
        let visible = state.events.filter { !dismissed.contains($0.id) }
        let shown = visible.filter(chip.matches)
        let unread = state.unreadCount ?? visible.filter { !$0.isRead }.count
        let requests = mode == .all ? app.activity.state(for: .requests).events.filter { !dismissed.contains($0.id) } : []
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if mode == .all, chip == .all || chip == .follows, !requests.isEmpty {
                    ActivityRequestsEntry(requests: requests) {
                        app.navigation.open(.activity(.requests))
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 4)
                    .transition(.opacity)
                }
                Group {
                    switch state.loadState {
                    case .loading where state.events.isEmpty, .idle where state.events.isEmpty:
                        // The loading-state law (audit B3): the skeleton is
                        // bounded — past the shared limit it becomes the
                        // shared error state, and Try Again re-runs the load.
                        // `.idle` waits here too, so a load that never
                        // started can never read as an empty feed.
                        ModulaBoundedLoading(onRetry: {
                            Task { await app.activity.refresh(mode, signedIn: true) }
                        }) {
                            ActivityCardSkeleton()
                        }
                    case .failed(let message) where state.events.isEmpty:
                        ModulaEmptyState(
                            title: "Couldn't load activity",
                            message: message,
                            symbol: "wifi.exclamationmark",
                            primaryTitle: "Try Again",
                            primaryAction: { Task { await app.activity.refresh(mode, signedIn: true) } },
                            fillsHeight: false
                        )
                        .padding(.top, 40)
                        .accessibilityIdentifier("activity.error")
                    case _ where shown.isEmpty:
                        empty.padding(.top, 24)
                    default:
                        // No `.id(chip)` here: the feed's grouping derives only
                        // from `events`/`newIDs`, so it updates in place when the
                        // chip changes — scroll position and the feed's
                        // expanded/folded state survive a chip tap instead of
                        // the whole feed being destroyed and recreated.
                        ActivityClusterFeed(
                            events: shown, mode: mode, newIDs: newIDs, onOpen: open,
                            onMarkRead: { events in Task { await app.activity.markRead(events, mode: mode) } },
                            onMarkAllRead: {
                                Task {
                                    await app.activity.markAllRead(mode: mode)
                                    HapticEngine.shared.play(.success)
                                    app.navigation.flash("All caught up", symbol: "checkmark.circle.fill")
                                }
                            },
                            onDelete: { events in
                                withAnimation(calm ? nil : .snappy(duration: 0.3)) { app.activity.dismiss(events, mode: mode) }
                                // New: removed by mistake? Undo puts it straight back.
                                app.navigation.flash(events.count > 1 ? "\(events.count) notifications removed" : "Notification removed",
                                                     symbol: "trash", actionTitle: "Undo") {
                                    withAnimation(calm ? nil : .snappy(duration: 0.3)) { app.activity.restore(events, mode: mode) }
                                    HapticEngine.shared.play(.selection)
                                }
                            },
                            onMute: { cluster in mute(cluster) },
                            onAccept: { event in
                                guard requestBusyID == nil else { return }
                                Task { requestBusyID = event.id; await app.activity.accept(event); requestBusyID = nil }
                            },
                            onDecline: { event in
                                guard requestBusyID == nil else { return }
                                Task { requestBusyID = event.id; await app.activity.decline(event); requestBusyID = nil }
                            },
                            onLoadMore: { Task { await app.activity.loadMore(mode) } },
                            hasMore: state.nextCursor != nil,
                            loadingMore: state.loadState == .loadingMore,
                            busyEventID: requestBusyID
                        )
                        .transition(.opacity)
                    }
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .animation(calm ? nil : .snappy(duration: 0.3), value: chip)
            .padding(.bottom, 110)
            .modulaScrollsToTopOnReselect(.activity)
        }
        .scrollPosition($scrollPosition)
        .environment(\.modulaHeroScope, "activity.\(mode.rawValue)")
        // The pinned chip strip draws the canonical `ModulaEdgeBlur`; the iOS 26
        // system soft top edge under `safeAreaBar` left scrolled rows readable
        // right beneath the chips (Andrei, 2026-12-21), so it is hidden here.
        .modifier(ActivityTopScrollEdge(custom: mode == .all))
        .activityTopBar(enabled: mode == .all) {
            ActivityChipBar(selection: $chip, unread: chipUnread(visible))
        }
        .modulaShellPullActions { await refreshAll() }
        .toolbar {
            // Search is always one visible tap away; the pull-down slide is
            // only an accelerator into the same full-body Search panel.
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    app.navigation.open(.search(.root(nil)))
                    HapticEngine.shared.play(.navigation)
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .accessibilityLabel("Search")
                .accessibilityIdentifier("activity.search")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Mark All as Read", systemImage: "checkmark.circle") {
                        Task { await app.activity.markAllRead(mode: mode) }
                    }
                    .disabled(unread == 0)
                    if mode != .requests {
                        Button("Follow Requests", systemImage: "person.badge.plus") { app.navigation.open(.activity(.requests)) }
                        Button("Cleared and Snoozed", systemImage: "tray") { showsTray = true }
                            .accessibilityIdentifier("activity.tray.open")
                    }
                    Divider()
                    Button("Notification Settings", systemImage: "bell.badge") {
                        app.navigation.open(.settings(.notifications(.root)))
                    }
                } label: {
                    Label("Activity options", systemImage: "ellipsis")
                }
                .accessibilityIdentifier("activity.options")
            }
        }
        .sheet(isPresented: $showsTray) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack { NotificationTrayView() }
                }
            }
            .modulaSheetStyle()
        }
    }

    private func refreshAll() async {
        await app.activity.refresh(mode, signedIn: true)
        if mode == .all { await app.activity.refresh(.requests, signedIn: true) }
    }

    /// Swipe left: mute the person behind the notification, and hide it.
    private func mute(_ cluster: ActivityCluster) {
        withAnimation(calm ? nil : .snappy(duration: 0.3)) { app.activity.dismiss(cluster.events, mode: mode) }
        guard let actor = cluster.actors.first else { return }
        Task {
            if await app.profile.mute(profileID: actor.id) {
                app.navigation.flash("Muted \(actor.displayName)", symbol: "speaker.slash")
            }
        }
    }

    /// Unread counts per chip in a single pass over the events, instead of
    /// one filter per chip (7 chips × n) on every body pass.
    private func chipUnread(_ events: [ActivityEvent]) -> [ActivityChip: Int] {
        var out: [ActivityChip: Int] = [:]
        for chip in ActivityChip.allCases where chip != .all { out[chip] = 0 }
        for event in events where !event.isRead {
            for chip in ActivityChip.allCases where chip != .all && chip.matches(event) {
                out[chip, default: 0] += 1
            }
        }
        return out
    }

    @ViewBuilder private var empty: some View {
        let copy: (String, String, String) = {
            switch (mode, chip) {
            case (.all, .mentions): ("No mentions yet", "When someone mentions you, you'll see it here.", "at")
            case (.all, .reactions): ("No reactions yet", "Likes and reactions to your posts land here.", "heart")
            case (.all, .follows): ("No new followers", "New followers will show up here.", "person.2")
            case (.all, .replies): ("No replies yet", "Replies to your posts and comments land here.", "arrowshape.turn.up.left")
            case (.all, .reposts): ("No reposts yet", "When someone reposts you, it shows up here.", "arrow.2.squarepath")
            case (.all, .modules): ("No module updates", "Installs and updates for your modules appear here.", "shippingbox")
            case (.all, .moliboos): ("Moliboo moments", "When your Moliboo levels up or a friend's Moliboo visits, it'll show up here.", "pawprint")
            case (.all, _): ("You're all caught up", "New likes, replies and follows will appear here.", "bell")
            case (.mentions, _): ("No mentions yet", "When someone mentions you, you'll see it here.", "at")
            case (.requests, _): ("No pending requests", "Follow and connection requests show up here.", "person.badge.plus")
            }
        }()
        let isMoliboo = chip == .moliboos
        let offersPeople = chip == .all || chip == .follows
        VStack(alignment: .leading, spacing: 0) {
            ModulaEmptyState(
                title: copy.0, message: copy.1, symbol: copy.2,
                footnote: nil,
                primaryTitle: isMoliboo ? "Visit your Moliboo" : (offersPeople ? "Find people" : nil),
                primaryAction: emptyAction(moliboo: isMoliboo),
                fillsHeight: false
            )
            if chip == .all || chip == .follows { ActivitySuggestedPeople() }
        }
        .accessibilityIdentifier("activity.empty.\(mode.rawValue)")
    }

    private func emptyAction(moliboo: Bool) -> () -> Void {
        if moliboo {
            return { app.navigation.open(.settings(.moliboo)); HapticEngine.shared.play(.navigation) }
        }
        return { app.navigation.open(.discover(.people)); HapticEngine.shared.play(.navigation) }
    }

    private func open(_ event: ActivityEvent) {
        Task { await app.activity.markRead(event, mode: mode) }
        switch ActivityRowOpenTarget.resolve(event: event, mode: mode) {
        case .destination(let route): app.navigation.open(route)
        case .detail(let id): app.navigation.push(.notification(id))
        }
        HapticEngine.shared.play(.navigation)
    }
}

/// With the pinned chip strip (All), the strip's own `ModulaEdgeBlur` is the
/// top edge, so the system soft edge is hidden there; Requests has no strip
/// and keeps the system soft edge.
private struct ActivityTopScrollEdge: ViewModifier {
    let custom: Bool
    func body(content: Content) -> some View {
        if custom {
            content.modulaCustomScrollEdge(.top)
        } else {
            content.modulaSoftScrollEdge()
        }
    }
}

private extension View {
    /// Pins the chip strip under the navigation bar, over the canonical
    /// progressive edge blur: held solid through the nav bar and the chip
    /// strip (measured), then the one fade below it, reaching up behind the
    /// nav bar — the same contract as In-Mail's strip (4e8fb20d, 88408a6e).
    /// This used to be `safeAreaBar` on iOS 26, which leaned on the system
    /// soft edge and left rows sharp under the chips.
    @ViewBuilder
    func activityTopBar<Bar: View>(enabled: Bool, @ViewBuilder _ bar: () -> Bar) -> some View {
        if !enabled {
            self
        } else {
            let content = bar()
            self.safeAreaInset(edge: .top, spacing: 0) {
                content.background { ModulaEdgeBlurBarBackdrop(edge: .top) }
            }
        }
    }
}

struct ActivitySummarySheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let mode: ActivityMode = {
            if case .activity(let mode) = app.navigation.currentRoute { return mode }
            return .all
        }()
        let summary = app.activity.summary(for: mode)
        List {
            Section("Overview") {
                LabeledContent("Unread", value: "\(summary.unreadCount)")
                LabeledContent("Mentions", value: "\(summary.mentionCount)")
                LabeledContent("Requests", value: "\(summary.requestCount)")
                LabeledContent("Reactions", value: "\(summary.reactionCount)")
                LabeledContent("Comments", value: "\(summary.commentCount)")
            }
            if !summary.mostActiveNames.isEmpty {
                Section("Most active") {
                    Text(summary.mostActiveNames.joined(separator: ", "))
                }
            }
            if !summary.highlights.isEmpty {
                Section("Highlights") {
                    ForEach(summary.highlights, id: \.self) { Text($0) }
                }
            }
            Section {
                Text(summary.source == .aggregates
                      ? "Deterministic summary from loaded Activity data. AI summaries can replace this later."
                      : "AI-generated summary")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .modulaSoftScrollEdge()
        // Find 946: a short sheet that fits does not bounce; overflow at
        // large Dynamic Type still gets end feedback. No pull-to-refresh here.
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle("Activity Summary")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
        }
        .accessibilityIdentifier("activity.summary")
    }
}

struct ActivityFilterSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// Row being applied; blocks repeat taps and shows inline progress.
    @State private var applying: String?

    var body: some View {
        let mode: ActivityMode = {
            if case .activity(let mode) = app.navigation.currentRoute { return mode }
            return .all
        }()
        let current = app.activity.state(for: mode).filter
        List {
            Section("Status") {
                filterRow(id: "all", title: Self.allTitle(for: mode), symbol: "bell", selected: current == nil) {
                    apply(nil, id: "all")
                }
                filterRow(id: ActivityFilter.unread.rawValue, title: ActivityFilter.unread.title, symbol: ActivityFilter.unread.symbol, selected: current == .unread) {
                    apply(.unread, id: ActivityFilter.unread.rawValue)
                }
            }
            Section("Types") {
                ForEach([ActivityFilter.following, .mentions, .reactions, .comments, .requests, .modules, .system]) { filter in
                    filterRow(id: filter.rawValue, title: filter.title, symbol: filter.symbol, selected: current == filter) {
                        apply(filter, id: filter.rawValue)
                    }
                    .accessibilityIdentifier("activity.filter.\(filter.rawValue)")
                }
            }
            Section("Broader") {
                ForEach([ActivityFilter.people, .posts]) { filter in
                    filterRow(id: filter.rawValue, title: filter.title, symbol: filter.symbol, selected: current == filter) {
                        apply(filter, id: filter.rawValue)
                    }
                    .accessibilityIdentifier("activity.filter.\(filter.rawValue)")
                }
            }
        }
        .modulaSoftScrollEdge()
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle("Options")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
        }
        .accessibilityIdentifier("activity.filter")
    }

    /// User-facing mode names (never raw enum values).
    static func allTitle(for mode: ActivityMode) -> String {
        switch mode {
        case .all: "All Activity"
        case .mentions: "All Mentions"
        case .requests: "All Requests"
        }
    }

    private func apply(_ filter: ActivityFilter?, id: String) {
        guard applying == nil else { return }
        let mode: ActivityMode = {
            if case .activity(let mode) = app.navigation.currentRoute { return mode }
            return .all
        }()
        applying = id
        Task {
            await app.activity.setFilter(filter, mode: mode, signedIn: app.auth.isSignedIn)
            HapticEngine.shared.play(.selection)
            applying = nil
            dismiss()
        }
    }

    private func filterRow(id: String, title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                if applying == id {
                    ProgressView().controlSize(.small)
                } else if selected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.primary)
                }
            }
            .frame(minHeight: ModulaLayout.minimumTouch)
            .contentShape(Rectangle())
        }
        .disabled(applying != nil)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}


/// The outcome of resolving a notification id against the loaded timelines.
/// The not-found case is only reachable after every searched timeline has
/// actually loaded: a failed load or a signed-out session must never be
/// presented as "this notification isn't in your recent activity".
enum NotificationDetailResolution: Equatable {
    case found(ActivityEvent, ActivityMode)
    case notFound
    case loadFailed(String?)
    case signedOut
}

/// Pure resolution logic for `NotificationDetailView`, kept separate from
/// the view so the detail states are unit-testable.
enum NotificationDetailResolver {
    /// Every timeline the detail screen searches, in search order. All of
    /// these must be loaded before a not-found claim is honest.
    static let searchedModes: [ActivityMode] = [.all, .mentions, .requests]

    static func resolve(
        notificationID: String?,
        signedIn: Bool,
        states: [ActivityMode: ActivityModeState]
    ) -> NotificationDetailResolution {
        guard let notificationID, !notificationID.isEmpty else { return .notFound }
        for mode in searchedModes {
            if let found = states[mode]?.events.first(where: { $0.id == notificationID }) {
                return .found(found, mode)
            }
        }
        guard signedIn else { return .signedOut }
        let allLoaded = searchedModes.allSatisfy { states[$0]?.loadState == .loaded }
        guard !allLoaded else { return .notFound }
        let failureMessage = searchedModes
            .compactMap { mode -> String? in
                guard case .failed(let message) = states[mode]?.loadState else { return nil }
                return message
            }
            .first
        return .loadFailed(failureMessage)
    }
}

/// E-D2: the `.notification(id)` deep-link route used to land on the honest
/// placeholder page. A notification's own payload is the ActivityEvent the
/// timeline already carries, so this screen resolves the event from the
/// loaded timeline (loading it first when needed), shows the full payload,
/// marks it read, and offers its real destination when it has one. An id
/// that is not in the timeline gets an honest not-found state — nothing is
/// fabricated for it. That state is shown only after the timelines loaded
/// successfully; a failed load gets an error/retry state instead.
struct NotificationDetailView: View {
    let notificationID: String?
    @Environment(AppEnvironment.self) private var app
    @State private var event: ActivityEvent?
    @State private var resolution: NotificationDetailResolution?

    var body: some View {
        Group {
            if let event {
                content(event)
            } else if let resolution {
                switch resolution {
                case .notFound:
                    ContentUnavailableView {
                        Label("Notification not found", systemImage: "bell.slash")
                    } description: {
                        Text("This notification isn't in your recent activity, so there's nothing to show for it here.")
                    } actions: {
                        Button("Open Activity") {
                            // Pop this detail first: opening a context root
                            // alone would leave it on top of the stack.
                            app.navigation.close()
                            app.navigation.open(.activity(.all))
                            HapticEngine.shared.play(.navigation)
                        }
                    }
                case .loadFailed(let message):
                    ContentUnavailableView {
                        Label("Couldn't load this notification", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(message ?? "Your activity couldn't be loaded, so this notification can't be checked right now.")
                    } actions: {
                        Button("Try Again") { Task { await resolve(forceRefresh: true) } }
                    }
                case .signedOut:
                    ContentUnavailableView {
                        Label("Sign in to see this notification", systemImage: "bell.badge")
                    } description: {
                        Text("Notifications appear here after you sign in.")
                    } actions: {
                        Button("Sign In") {
                            app.navigation.requestAuthentication(returningTo: .notification(notificationID))
                        }
                    }
                case .found:
                    ProgressView("Loading…")
                }
            } else {
                ProgressView("Loading…")
            }
        }
        .modulaCanvas()
        .navigationTitle("Notification")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .accessibilityIdentifier("notification.detail")
        .task { await resolve() }
    }

    private func content(_ event: ActivityEvent) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(app.appearance.liveAccent.opacity(0.15))
                        Text(event.primaryActors.first?.initials ?? "M")
                            .font(.headline)
                            .foregroundStyle(app.appearance.liveAccent)
                    }
                    .frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(event.primaryActors.map(\.displayName).joined(separator: ", "))
                            .font(.headline)
                            .lineLimit(2)
                        Text(ActivityRelativeTime.string(from: event.createdAt))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(event.descriptionText)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                if let subject = event.subject, let title = subject.title, !title.isEmpty {
                    Label(title, systemImage: "doc.text")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let preview = event.preview?.text, !preview.isEmpty {
                    Text(preview)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !uniqueActors(event).isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Identities")
                            .font(.subheadline.weight(.semibold))
                        ForEach(uniqueActors(event)) { actor in
                            Button {
                                app.navigation.push(.profile(actor.routeID, .overview))
                                HapticEngine.shared.play(.navigation)
                            } label: {
                                HStack(spacing: 10) {
                                    ModulaAvatar(initials: actor.initials, url: actor.avatarURL, size: 36, name: actor.displayName)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(actor.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                                        if let handle = actor.handle, !handle.isEmpty {
                                            Text("@\(handle)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("View \(actor.displayName)")
                            .accessibilityIdentifier("notification.actor.\(actor.id)")
                        }
                    }
                }
                if let route = destinationRoute(for: event) {
                    Button {
                        app.navigation.push(route)
                        HapticEngine.shared.play(.navigation)
                    } label: {
                        Label(destinationTitle(for: event), systemImage: "arrow.up.forward.app")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.modulaPrimary)
                    .accessibilityIdentifier("notification.destination")
                } else {
                    // Honest end of the line, with a real next step: this
                    // payload links nowhere else, and Back returns to origin.
                    VStack(alignment: .leading, spacing: 8) {
                        Text("This update doesn't link to another screen.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button("Notification Settings", systemImage: "bell.badge") {
                            app.navigation.open(.settings(.notifications(.root)))
                            HapticEngine.shared.play(.navigation)
                        }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("notification.settings")
                    }
                }
                Text(event.isRead ? "Read" : "Unread")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
    }

    private func uniqueActors(_ event: ActivityEvent) -> [ActivityActor] {
        var seen = Set<String>()
        return event.primaryActors.filter { seen.insert($0.id).inserted }
    }

    private func destinationTitle(for event: ActivityEvent) -> String {
        switch event.destination {
        case .post: "Open post"
        case .profile: "View identity"
        case .module: "Open module"
        case .activityRequests: "Open follow requests"
        case .notification, .none: "Open"
        }
    }

    /// The event's real destination, unless it points back at this screen.
    private func destinationRoute(for event: ActivityEvent) -> AppRoute? {
        guard let route = event.destination.route else { return nil }
        if case .notification = route { return nil }
        return route
    }

    private func resolve() async {
        await resolve(forceRefresh: false)
    }

    private func resolve(forceRefresh: Bool) async {
        guard let notificationID, !notificationID.isEmpty else { resolution = .notFound; return }
        // Load every timeline that will be searched — including .requests,
        // which holds follow-request and invite notifications (B1).
        for mode in NotificationDetailResolver.searchedModes {
            if forceRefresh, app.activity.state(for: mode).loadState != .loaded {
                await app.activity.refresh(mode, signedIn: app.auth.isSignedIn)
            } else {
                await app.activity.loadIfNeeded(mode, signedIn: app.auth.isSignedIn)
            }
        }
        let states = Dictionary(uniqueKeysWithValues: NotificationDetailResolver.searchedModes.map {
            ($0, app.activity.state(for: $0))
        })
        let result = NotificationDetailResolver.resolve(
            notificationID: notificationID,
            signedIn: app.auth.isSignedIn,
            states: states
        )
        resolution = result
        if case .found(let found, let mode) = result {
            event = found
            await app.activity.markRead(found, mode: mode)
            // N1: markRead replaces the event inside the store (and reverts
            // on failure), so re-read the local copy from the store — the
            // footer must agree with the store's read state.
            if let updated = app.activity.state(for: mode).events.first(where: { $0.id == notificationID }) {
                event = updated
            }
        }
    }
}
