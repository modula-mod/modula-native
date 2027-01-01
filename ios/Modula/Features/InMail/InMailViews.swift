import SwiftUI

struct InMailRouteView: View {
    let route: InMailRoute

    var body: some View {
        switch route {
        case .inbox: InMailInboxView()
        case .compose: InMailComposer()
        case .thread(let id): InMailThreadView(threadID: id)
        case .folders: InMailFoldersView()
        case .preferences: InMailPreferencesView()
        case .folder(let folder): InMailInboxView(lockedFilter: InMailListFilter(folder: folder))
        }
    }
}

struct InMailInboxView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.modulaHeroScope) private var heroScope
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("inmail.showCategoryTabs") private var showCategoryTabs = true
    /// A14: thread-list density, persisted like `showCategoryTabs` above.
    @AppStorage("inmail.listDensity") private var listDensity = InMailListDensity.comfortable

    /// When set, this list is locked to one filter (Sent tab, a folder route).
    /// Nil means the home inbox, where the folder menu picks the filter.
    let lockedFilter: InMailListFilter?
    let showsFolderPicker: Bool
    let showsNavigationTitle: Bool
    /// Hub pages only: draw the shared header action group (people, +,
    /// overflow) in the trailing toolbar, like every other hub page.
    /// Standalone folder routes keep the plain bar.
    let showsHeaderActions: Bool
    /// The Communications hub this list lives in (nil outside the hub).
    @Environment(CommunicationDockState.self) private var hub: CommunicationDockState?

    @State private var activeFilter: InMailListFilter
    @State private var moveRequest: InMailMoveRequest?
    /// A11: the search field owns focus so submit dismisses the keyboard;
    /// the clear button (in `ModulaSearchField`) clears without dismissing.
    @FocusState private var searchFocused: Bool

    init(
        lockedFilter: InMailListFilter? = nil,
        showsFolderPicker: Bool = true,
        showsNavigationTitle: Bool = true,
        showsHeaderActions: Bool = false
    ) {
        self.lockedFilter = lockedFilter
        self.showsFolderPicker = showsFolderPicker
        self.showsNavigationTitle = showsNavigationTitle
        self.showsHeaderActions = showsHeaderActions
        _activeFilter = State(initialValue: lockedFilter ?? InMailListFilter())
    }

    var body: some View {
        titledContent
            .toolbar {
                if showsHeaderActions, let hub {
                    ToolbarItem(placement: .topBarTrailing) {
                        CommunicationHeaderActions(dockState: hub)
                    }
                }
            }
            // "Search correspondence" (header overflow / create menu) lands
            // here: go to the inbox and focus its search field.
            .onChange(of: hub?.focusMailSearch ?? false) { _, focus in
                if focus {
                    hub?.focusMailSearch = false
                    searchFocused = true
                }
            }
            .task {
                await app.inMail.loadFoldersIfNeeded()
                await app.inMail.applyFilter(activeFilter)
            }
            .onChange(of: activeFilter) { _, filter in
                Task { await app.inMail.applyFilter(filter) }
            }
            .accessibilityIdentifier("inmail.inbox")
            .accessibilityValue(RouteSerializer.serialize(.messages(.inMail(.inbox))))
            .sheet(item: $moveRequest) { request in
                Group {
                    // Shared-sheet step 4d: a Form with push pickers, so
                    // .form (half at rest, pull to full) — not .card, which
                    // could never measure this content.
                    ModulaSheet(sizing: .form, contentScrolls: true) {
                        InMailMoveSheet(threadID: request.threadID)
                    }
                }
                .modulaSheetStyle()
            }
    }

    /// The hub scaffold sets the page title itself; a nested
    /// `.navigationTitle("")` would blank it, so the title is only applied
    /// for standalone routes (inbox, folder routes).
    @ViewBuilder
    private var titledContent: some View {
        if showsNavigationTitle {
            listContent
                .navigationTitle(navigationTitle)
                .navigationBarTitleDisplayMode(.inline)
        } else {
            listContent
        }
    }

    private var listContent: some View {
        VStack(spacing: 0) {
            // Light-mode pass: two tight rows instead of four stacked ones —
            // search + mailbox selector together, then one Home-style category strip.
            search
            categoryStrip
            if let note = triageNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.bottom, ModulaSpacing.xxs)
            }
            // List and triage failures used to be set on the store and
            // rendered nowhere in In-Mail.
            if let error = app.inMail.actionError {
                InMailActionErrorBanner(message: error) { app.inMail.clearActionError() }
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.bottom, ModulaSpacing.xs)
            }
            content
        }
        .modulaSoftScrollEdge()
    }

    private var navigationTitle: String {
        if let lockedFilter {
            return lockedFilter.folder.title(folders: app.inMail.folders)
        }
        return "In-Mail"
    }

    /// Short caption when a triage filter (Unread / Groups / Important) narrows the list.
    private var triageNote: String? {
        var parts: [String] = []
        if activeFilter.unreadOnly { parts.append("Unread") }
        if activeFilter.groupsOnly { parts.append("Groups") }
        if activeFilter.importantOnly, lockedFilter?.importantOnly != true { parts.append("Important") }
        return parts.isEmpty ? nil : "Showing " + parts.joined(separator: " · ").lowercased()
    }

    /// One Home-style strip: Primary / Social / … (inbox only) with the triage filter as a trailing pill.
    private var categoryStrip: some View {
        HStack(spacing: 8) {
            if showCategoryTabs, activeFilter.folder.isInbox, !app.inMail.foldersDisabled {
                categoryTabs
            } else {
                Spacer(minLength: 0)
            }
            triageMenu
                .padding(.trailing, ModulaLayout.contentInset)
        }
        .padding(.bottom, ModulaSpacing.xs)
        // Canonical progressive blur: held solid through the nav bar, search row and
        // this strip (measured), then the one 34 pt fade below, so scrolled rows and
        // the `Pinned` header dissolve under the strip instead of meeting the iOS 26
        // system soft edge's grey slab right under it.
        .background { ModulaEdgeBlurBarBackdrop(edge: .top) }
        .zIndex(1)
    }

    private var triageMenu: some View {
        let active = activeFilter.unreadOnly || activeFilter.groupsOnly
            || (activeFilter.importantOnly && lockedFilter?.importantOnly != true)
        return Menu {
            Picker("Show", selection: Binding(
                get: { triage == .none ? .all : triage },
                set: { choice in
                    activeFilter.unreadOnly = choice == .unread
                    activeFilter.groupsOnly = choice == .groups
                }
            )) {
                Label("All", systemImage: "tray.2").tag(InMailTriage.all)
                Label("Unread", systemImage: "envelope.badge").tag(InMailTriage.unread)
                Label("Groups", systemImage: "person.2").tag(InMailTriage.groups)
            }
            if lockedFilter?.importantOnly != true {
                Divider()
                Toggle(isOn: Binding(get: { activeFilter.importantOnly }, set: { activeFilter.importantOnly = $0 })) {
                    Label("Important only", systemImage: "star")
                }
            }
        } label: {
            Image(systemName: active ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(active ? app.appearance.liveAccent : Color.primary)
                .frame(width: 36, height: 36)
                .contentShape(Circle())
                .modulaGlass(in: Circle(), interactive: true)
        }
        .accessibilityLabel("Filter mail")
        .accessibilityIdentifier("inmail.triage.menu")
    }

    private var search: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ModulaSearchField(text: Bindable(app.inMail).query, prompt: "Search In-Mail", focus: $searchFocused, showsClearButton: true, onSubmit: { searchFocused = false })
                folderBar
            }
            if !app.inMail.query.isEmpty, !app.inMail.capabilities.serverSearch {
                // A11: local search now covers loaded message bodies too —
                // but only for threads already opened, so the copy names
                // that limit instead of claiming the whole mailbox.
                Text("Searches loaded threads and opened messages.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if app.inMail.foldersDisabled {
                Label("Folders aren’t turned on yet — showing all mail.", systemImage: "folder.badge.questionmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("inmail.folders.disabled")
            }
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.top, ModulaSpacing.hairline)
        .padding(.bottom, ModulaSpacing.xxs)
    }

    private var folderBar: some View {
        Group {
            if showsFolderPicker {
                Menu {
                    folderMenuItems
                } label: {
                    // The shared chip fill (ModulaChipFill): glass capsule, the
                    // same language as the triage chips below it and the segmented
                    // category row — no bespoke pill tint.
                    HStack(spacing: 4) {
                        Text(activeFilter.folder.title(folders: app.inMail.folders))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 40)
                    .modifier(ModulaChipFill(selected: false, interactive: true))
                    .fixedSize()
                }
                .disabled(app.inMail.foldersDisabled)
                .accessibilityIdentifier("inmail.folder.menu")
            } else {
                // Locked view (Sent, Important): the folder is fixed, so the
                // pill is a non-interactive label in the same chip language
                // instead of being omitted entirely.
                Label(activeFilter.folder.title(folders: app.inMail.folders), systemImage: "folder")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .modifier(ModulaChipFill(selected: false, interactive: false))
                    .accessibilityIdentifier("inmail.folder.label")
            }
        }
    }

    /// Triage chips (All / Unread / Groups + Important) under the folder
    /// menu. The triage is single-select — All / Unread / Groups — while
    /// Important is an independent flag that combines with any triage.
    /// Unread is the server `?unread=` filter; Groups is local-only (no
    /// server param). The row is a fixed HStack at the page inset — the four
    /// caption-size chips fit a phone width, so it never drifts sideways.
    private var triageChips: some View {
        HStack(spacing: 8) {
            filterChip(title: "All", symbol: "tray.2", active: triage == .all) {
                activeFilter.unreadOnly = false
                activeFilter.groupsOnly = false
            }
            filterChip(title: "Unread", symbol: "envelope.badge", active: triage == .unread) {
                activeFilter.unreadOnly = true
                activeFilter.groupsOnly = false
            }
            filterChip(title: "Groups", symbol: "person.2", active: triage == .groups) {
                activeFilter.unreadOnly = false
                activeFilter.groupsOnly = true
            }
            filterChip(title: "Important", symbol: activeFilter.importantOnly ? "star.fill" : "star", active: activeFilter.importantOnly) {
                activeFilter.importantOnly.toggle()
            }
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.bottom, ModulaSpacing.xxs)
    }

    /// The triage selection derived from the active filter: unread and
    /// groups are mutually exclusive; neither set means All — unless the
    /// Important flag is on, in which case no triage chip is selected and
    /// only the Important chip lights.
    private var triage: InMailTriage {
        if activeFilter.unreadOnly { return .unread }
        if activeFilter.groupsOnly { return .groups }
        if activeFilter.importantOnly { return .none }
        return .all
    }

    @ViewBuilder
    private var folderMenuItems: some View {
        Button {
            activeFilter = InMailListFilter(folder: .all, category: nil)
        } label: {
            Label("All Mail", systemImage: "tray.2")
        }
        ForEach(InMailSystemFolder.allCases, id: \.self) { system in
            Button {
                activeFilter = InMailListFilter(folder: .system(system))
            } label: {
                Label {
                    Text(system.title)
                } icon: {
                    Image(systemName: system.symbol)
                }
            }
        }
        if !app.inMail.folders.isEmpty {
            Divider()
            ForEach(app.inMail.folders) { folder in
                Button {
                    activeFilter = InMailListFilter(folder: .custom(folder.id), category: nil)
                } label: {
                    Label(folder.name, systemImage: "folder")
                }
            }
        }
        Divider()
        Button {
            app.navigation.push(.messages(.inMail(.folders)))
        } label: {
            Label("Manage folders…", systemImage: "folder.badge.gearshape")
        }
    }

    /// Important/Unread chips in the shared chip language (ModulaChipFill):
    /// selected is the black/white primary fill, unselected is a glass
    /// capsule — the same as the folder menu and the segmented control's
    /// neutral thumb, never the old accent tint.
    private func filterChip(title: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .modifier(ModulaChipFill(selected: active, interactive: true))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("inmail.filter.\(title.lowercased())")
    }

    /// Category filter as the shared segmented control in its fixed mode:
    /// five segments is exactly the control's fixed maximum, so it renders
    /// as a pinned row instead of a scrolling rail that drifted sideways.
    /// The control applies its own `modulaHorizontalRail` internally, so the
    /// rail fix A1 needed on the bespoke pills is not repeated here.
    /// `activeFilter.category` is nil outside the inbox (where this row is
    /// hidden); the binding reads nil as `.primary`, the filter default.
    private var categoryTabs: some View {
        ModulaSegmentedControl(
            segments: InMailCategory.allCases.map { .init(id: $0, title: $0.title) },
            selection: Binding(
                get: { activeFilter.category ?? .primary },
                set: { activeFilter.category = $0 }
            ),
            accessibilityLabel: "Mail categories",
            identifier: { "inmail.category.\($0.rawValue)" }
        )
        .quietTextTabs()
        .scrollInset(ModulaLayout.contentInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, ModulaSpacing.xxs)
    }

    /// Empty-state copy for the filter actually showing. activeFilter starts
    /// as the locked filter (or the plain inbox) and follows every filter
    /// change the user makes, so the copy always matches the list. The plain
    /// inbox returns nil and keeps the global "Your In-Mail is clear".
    private var emptyCopy: (title: String, message: String)? {
        InMailListFilter.emptyCopy(for: activeFilter, query: app.inMail.query, folders: app.inMail.folders)
    }

    /// A7: arm the hero morph so the thread zooms out of its row, then push.
    private func openThread(_ thread: InMailThread) {
        ModulaHeroMorph.arm(
            ModulaHeroMorph.sourceID(scope: heroScope, kind: "inmail.thread", key: thread.id),
            for: .messages(.inMail(.thread(thread.id)))
        )
        app.navigation.push(.messages(.inMail(.thread(thread.id))))
        HapticEngine.shared.play(.navigation)
    }

    /// One inbox row: tap opens the thread (with the hero morph). The
    /// trailing swipe is the triage set — Archive (Unarchive inside the
    /// archive folder) / Mark read (or Mark unread) / Move / Trash
    /// (A13, absent inside Trash itself; main's later triage already
    /// superseded A13's Archive, so only Trash is ported) — and the
    /// leading swipe is Important / Pin. The old trailing "Open" action is
    /// gone: tapping the row opens, so it was pure redundancy taking a slot
    /// triage needs.
    private func inboxRow(_ thread: InMailThread, pinned: Bool, isLast: Bool) -> some View {
        Button {
            openThread(thread)
        } label: {
            InMailRow(thread: thread, density: listDensity, pinned: pinned)
        }
        .buttonStyle(.plain)
        .listRowBackground(pinned ? Color.accentColor.opacity(0.06) : Color.clear)
        // A10: row entrance for list changes (filter, search,
        // load-more) — driven by the animation on the List below.
        .transition(.opacity.combined(with: .move(edge: .top)))
        .modulaHeroSource("inmail.thread", key: thread.id)
        .onAppear {
            if isLast {
                Task { await app.inMail.loadMore() }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if activeFilter.folder == .system(.archive) {
                Button {
                    HapticEngine.shared.play(.selection)
                    Task { await app.inMail.moveThread(thread.id, to: .system(.inbox), category: .primary) }
                } label: { Label("Unarchive", systemImage: "tray") }
                .tint(ModulaSwipeTint.blue.color)
            } else {
                Button {
                    HapticEngine.shared.play(.selection)
                    Task { await app.inMail.moveThread(thread.id, to: .system(.archive)) }
                } label: { Label("Archive", systemImage: "archivebox") }
                .tint(ModulaSwipeTint.blue.color)
            }
            Button {
                HapticEngine.shared.play(.selection)
                Task {
                    if thread.unread {
                        await app.inMail.markRead(thread.id)
                    } else {
                        await app.inMail.markUnread(thread.id)
                    }
                }
            } label: { Label(thread.unread ? "Mark read" : "Mark unread", systemImage: thread.unread ? "envelope.open" : "envelope.badge") }
            .tint(ModulaSwipeTint.neutralDark.color)
            Button {
                HapticEngine.shared.play(.selection)
                moveRequest = InMailMoveRequest(threadID: thread.id)
            } label: { Label("Move", systemImage: "folder") }
            .tint(ModulaSwipeTint.neutral.color)
            if thread.folder != "trash" {
                Button(role: .destructive) {
                    HapticEngine.shared.play(.selection)
                    Task { await app.inMail.moveThread(thread.id, to: .system(.trash)) }
                } label: { Label("Trash", systemImage: "trash") }
                .tint(ModulaSwipeTint.red.color)
                .accessibilityIdentifier("inmail.row.trash")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                HapticEngine.shared.play(.selection)
                Task { await app.inMail.setImportant(thread.id, important: !thread.important) }
            } label: { Label(thread.important ? "Unmark" : "Important", systemImage: thread.important ? "star.slash" : "star") }
            .tint(ModulaSwipeTint.neutralDark.color)
            Button {
                app.inMail.togglePin(thread.id)
            } label: { Label(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin") }
            .tint(ModulaSwipeTint.blue.color)
        }
    }

    @ViewBuilder
    private var content: some View {
        let items = app.inMail.visibleThreads
        switch app.inMail.loadState {
        case .loading where items.isEmpty, .idle where items.isEmpty:
            // The loading-state law (audit B3): the skeleton is bounded.
            // `.idle` waits here too — the inbox loads folders before the
            // list, and a stall in either must never read as an empty
            // mailbox. Try Again re-runs the pull-to-refresh load.
            ModulaBoundedLoading(onRetry: {
                Task {
                    await app.inMail.loadFoldersIfNeeded()
                    await app.inMail.refresh()
                }
            }) {
                MessagesSkeletonList(label: "Loading In-Mail")
            }
        case .failed(let message) where items.isEmpty:
            MessagesFriendlyEmpty(scope: .inMail, retryMessage: message, title: emptyCopy?.title, message: emptyCopy?.message) { await app.inMail.refresh() }
        case _ where items.isEmpty:
            MessagesFriendlyEmpty(scope: .inMail, title: emptyCopy?.title, message: emptyCopy?.message)
        default:
            // Pinned threads lead in their own section (tinted rows, pin
            // header) and never reorder into the rest of the list; the
            // rest follows below, still newest-first. Both halves come
            // from the same filtered list, so search and triage apply to
            // pins too — a pinned thread that does not match the filter
            // simply does not show.
            let pinned = items.filter { app.inMail.isPinned($0.id) }
            let rest = items.filter { !app.inMail.isPinned($0.id) }
            List {
                if !pinned.isEmpty {
                    Section {
                        ForEach(pinned) { thread in
                            inboxRow(thread, pinned: true, isLast: thread.id == items.last?.id)
                        }
                    } header: {
                        Label("Pinned", systemImage: "pin.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(rest) { thread in
                    inboxRow(thread, pinned: false, isLast: thread.id == items.last?.id)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            // The strip above draws the canonical `ModulaEdgeBlur`; the system soft
            // top edge would stack a second, grey blur under it.
            .modulaCustomScrollEdge(.top)
            // Pull-to-refresh lives on the List itself (not the outer
            // VStack), so the system spinner renders in the refresh area
            // above the list. The top edge blur overlay is dropped here:
            // it sat over the spinner region and faded it out.
            .modulaRefreshable {
                await app.inMail.loadFoldersIfNeeded()
                await app.inMail.refresh()
            }
            // A10: rows morph when the list changes (filter, search,
            // load-more) instead of swapping instantly. Animating on ids
            // plus the pinned set: read-state flips keep the same value
            // and stay still, while pinning moves the row between sections.
            .animation(ModulaEffectGate.reduceMotion(reduceMotion) ? nil : .snappy(duration: 0.25), value: items.map(\.id) + Array(app.inMail.pinnedThreadIDs).sorted())
            .contentMargins(.bottom, CommunicationDock.barClearance, for: .scrollContent)
        }
        if let error = app.inMail.folderActionError {
            Text(error)
                .font(.footnote)
                .foregroundStyle(.red)
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.bottom, ModulaSpacing.xs)
        }
    }
}

private struct InMailMoveRequest: Identifiable {
    let threadID: InMailThreadID
    var id: InMailThreadID { threadID }
}

/// The inbox triage selection: All / Unread / Groups. Unread and Groups
/// are mutually exclusive; neither set means All. Important is a separate
/// flag that combines with any triage; on its own it selects no triage
/// chip, so "All" and "Important" are never lit together.
private enum InMailTriage {
    case all, unread, groups, none
}

struct InMailRow: View {
    let thread: InMailThread
    /// A14: row density — comfortable is the A1 3-line row; compact
    /// tightens the padding, drops the preview to one line and shrinks the
    /// avatar. Defaults to comfortable so existing call sites are unchanged.
    var density: InMailListDensity = .comfortable
    /// True when the thread is pinned: a pin mark by the sender name, and
    /// the row sits in the pinned section (the list tints it). Defaults to
    /// false so existing call sites are unchanged.
    var pinned: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            avatar
            VStack(alignment: .leading, spacing: density == .compact ? 4 : 6) {
                HStack {
                    if thread.unread {
                        ModulaUnreadIndicator(count: 1, tone: .accent, maximum: 9).accessibilityHidden(true)
                    }
                    if pinned {
                        Image(systemName: "pin.fill")
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                            .accessibilityLabel("Pinned")
                    }
                    if thread.important {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                            .accessibilityLabel("Important")
                    }
                    Text(thread.displaySenderName)
                        .font(.subheadline.weight(thread.unread ? .semibold : .regular))
                    if thread.externalSender != nil {
                        Text("External")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("External mail")
                    }
                    if thread.hasAttachments {
                        Image(systemName: "paperclip")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Has attachments")
                    }
                    Spacer()
                    Text(ConversationRow.relative(thread.updatedAt))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(thread.subject)
                    .font(.body.weight(thread.unread ? .semibold : .regular))
                    .fixedSize(horizontal: false, vertical: true)
                Text(thread.preview)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(density == .compact ? 1 : 2)
            }
        }
        .padding(.vertical, density == .compact ? 2 : 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([
            thread.unread ? "Unread" : "Read",
            pinned ? "Pinned" : nil,
            thread.important ? "Important" : nil,
            thread.hasAttachments ? "Has attachments" : nil,
            thread.displaySenderName,
            thread.subject,
            thread.preview,
            ConversationRow.relative(thread.updatedAt)
        ].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("inmail.row.\(thread.id)")
    }

    /// Leading avatar: the real photo for internal participants, an initials
    /// circle for external senders (never a profile lookup — external
    /// correspondents are never actors), "?" when the thread names nobody.
    /// Attachment indicator: the server S0 hasAttachments field is on
    /// server main (PR 301), so the paperclip shows when the thread has
    /// one (boolean only - no count in the DTO).
    /// A14: compact rows use a smaller avatar to match the tighter row.
    private var avatarSize: CGFloat { density == .compact ? 32 : 40 }

    @ViewBuilder
    private var avatar: some View {
        if let participant = thread.participants.first {
            ModulaAvatar(initials: participant.initials, url: participant.avatarURL, size: avatarSize, name: participant.displayName)
        } else if let external = thread.externalSender {
            ModulaAvatar(initials: external.initials, size: avatarSize, name: external.display)
        } else {
            ModulaAvatar(initials: "?", size: avatarSize)
        }
    }
}

/// Destination picker for moving a thread: system folders + custom folders,
/// with a category picker when the destination is the inbox.
struct InMailMoveSheet: View {
    let threadID: InMailThreadID
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var destination: InMailFolderFilter = .system(.archive)
    @State private var category: InMailCategory = .primary
    @State private var moving = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Move to") {
                    Picker("Folder", selection: $destination) {
                        ForEach(moveDestinations, id: \.self) { folder in
                            Text(folder.title(folders: app.inMail.folders)).tag(folder)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    if destination.isInbox {
                        Picker("Category", selection: $category) {
                            ForEach(InMailCategory.allCases, id: \.self) { item in
                                Text(item.title).tag(item)
                            }
                        }
                    }
                }
                Section {
                    Text("Moving to Trash keeps the mail for 30 days, then it is emptied automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Move thread")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Move") {
                        moving = true
                        Task {
                            await app.inMail.moveThread(threadID, to: destination, category: destination.isInbox ? category : nil)
                            moving = false
                            dismiss()
                        }
                    }
                    .disabled(moving)
                }
            }
            .accessibilityIdentifier("inmail.move.sheet")
        }
    }

    /// Every folder a thread can move to. `all` is a view, not a folder.
    private var moveDestinations: [InMailFolderFilter] {
        InMailSystemFolder.allCases.map(InMailFolderFilter.system)
            + app.inMail.folders.map { InMailFolderFilter.custom($0.id) }
    }
}

struct InMailThreadView: View {
    let threadID: InMailThreadID
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingMove = false
    @State private var viewingAttachment: InMailViewableAttachment?
    /// A10: false until the first load lands, so the initial cards never
    /// replay an entrance — only messages appended after that animate in.
    @State private var listAnimationsEnabled = false

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                header
                threadLoadState
                ForEach(threadMessages) { message in
                    InMailMessageCard(
                        message: message,
                        showSendStatus: message.id == latestOwnMessageID || message.sendStatus == .failed,
                        onOpenSender: senderAction(for: message)
                    ) { attachment in
                        viewingAttachment = InMailViewableAttachment(attachment: attachment)
                    }
                    .id(message.id)
                    // A10: the send/reply entrance — the new card rises in
                    // with a spring; removal just fades. Gated by the
                    // animation above, so the first load stays still.
                    .transition(.asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity),
                        removal: .opacity
                    ))
                }
                // Sending and failed replies stay in the thread as their own
                // cards, after the server messages, so a refresh can never
                // take the words away and the live field is never rewritten.
                ForEach(app.inMail.replyAttempts(for: threadID)) { attempt in
                    InMailReplyAttemptCard(
                        attempt: attempt,
                        retryEnabled: !app.inMail.isReplying(to: threadID),
                        onRetry: { Task { await app.inMail.retryReply(attempt.id) } },
                        onCheck: { Task { await app.inMail.checkReply(attempt.id) } },
                        onDelete: { app.inMail.deleteFailedReply(attempt.id) }
                    )
                    .id(attempt.id)
                }
                if app.inMail.threadState[threadID] == .loaded, threadMessages.isEmpty,
                   app.inMail.replyAttempts(for: threadID).isEmpty {
                    Text("No messages in this thread.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.vertical, ModulaSpacing.md)
            .modulaReadableWidth()
            // A10: an appended reply springs in (insertion transition on
            // the card below); the count is the only driver, so quote
            // expands and read-state flips stay still.
            .animation(listAnimationsEnabled && !ModulaEffectGate.reduceMotion(reduceMotion) ? .snappy(duration: 0.3) : nil, value: threadMessages.count + app.inMail.replyAttempts(for: threadID).count)
        }
        .modulaSoftScrollEdge(edges: .bottom)
        .modulaCustomScrollEdge(.top)
        // Find 41: the reply bar is a bottom safeAreaInset, so iOS already moves it
        // in lockstep with the keyboard; interactive dismissal lets a drag on the
        // thread pull keyboard and composer down together instead of snapping.
        .scrollDismissesKeyboard(.interactively)
        // Plain refreshable, not the shared effect: that one announces
        // "Updated" to VoiceOver whatever happened, and this load can fail.
        .modulaRefreshable { await app.inMail.loadThread(threadID) }
        // A10: messages fade under the nav bar on the shared progressive
        // edge blur, the same treatment as the inbox list top.
        .modulaEdgeBlur(.top, height: ModulaEdgeBlur.restingFade)
        // A5: the reply composer is pinned under the thread instead of
        // sitting at the end of the scroll content, so it stays reachable
        // on a long thread (PostCommentsView pattern). The canvas backing
        // keeps messages from showing through as they scroll under it; the
        // dock hides while the keyboard is up.
        .safeAreaInset(edge: .bottom, spacing: 0) { reply(proxy: proxy) }
        .navigationTitle(thread?.subject ?? "In-Mail")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await app.inMail.loadThread(threadID)
            // A10: only now may appended messages animate in — the first
            // load must not replay an entrance for every card.
            listAnimationsEnabled = true
        }
        .accessibilityIdentifier("inmail.thread.\(threadID)")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showingMove = true
                    } label: {
                        Label("Move to…", systemImage: "folder")
                    }
                    // Only moving needs folders; Pin / Mark read / Mark
                    // Important below must stay live when folders are off.
                    .disabled(app.inMail.foldersDisabled)
                    if let thread {
                        Button {
                            app.inMail.togglePin(threadID)
                        } label: {
                            Label(app.inMail.isPinned(threadID) ? "Unpin" : "Pin", systemImage: app.inMail.isPinned(threadID) ? "pin.slash" : "pin")
                        }
                        Button {
                            Task {
                                if thread.unread {
                                    await app.inMail.markRead(threadID)
                                } else {
                                    await app.inMail.markUnread(threadID)
                                }
                            }
                        } label: {
                            Label(thread.unread ? "Mark read" : "Mark unread", systemImage: thread.unread ? "envelope.open" : "envelope.badge")
                        }
                        Button {
                            Task { await app.inMail.setImportant(threadID, important: !thread.important) }
                        } label: {
                            Label(thread.important ? "Remove Important" : "Mark Important", systemImage: thread.important ? "star.slash" : "star")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityIdentifier("inmail.thread.actions")
            }
        }
        .sheet(isPresented: $showingMove) {
            Group {
                // Shared-sheet step 4d: see the inbox move site above.
                ModulaSheet(sizing: .form, contentScrolls: true) {
                    InMailMoveSheet(threadID: threadID)
                }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $viewingAttachment) { viewable in
            AttachmentViewerRouter(attachment: viewable.attachment, shareGate: .ownFile) {
                viewingAttachment = nil
            }
        }
        // Mail links use the chat inspector: plain https opens in the
        // Modula browser, anything worth a second look (http, punycode,
        // text before an @) shows the real host first. Nothing is fetched
        // before a tap, and the person's link preference is honoured.
        .messageLinkInspector()
        }
    }

    /// Internal senders link to their identity; external mail, own mail
    /// and the decoder's unknown placeholder never pretend to be one.
    private func senderAction(for message: InMailMessage) -> (() -> Void)? {
        guard !message.isExternal, !message.isOwn,
              !message.sender.id.isEmpty, message.sender.id != "unknown" else { return nil }
        return {
            app.navigation.push(.profile(message.sender.routeID, .overview))
            HapticEngine.shared.play(.navigation)
        }
    }

    private var thread: InMailThread? { app.inMail.thread(id: threadID) }

    private var threadMessages: [InMailMessage] { app.inMail.messages[threadID] ?? [] }

    /// The latest own message is the only one that shows its send status —
    /// five "✓ Sent" rows in a row are noise (A3). A failed send keeps its
    /// red error line wherever it sits (that is load-bearing, not noise).
    private var latestOwnMessageID: InMailMessageID? { threadMessages.last(where: \.isOwn)?.id }

    /// Loading, refreshing and failed, in words. A failure keeps any
    /// messages already loaded and offers the load again; it is never a
    /// blank thread that looks like an empty one.
    @ViewBuilder
    private var threadLoadState: some View {
        switch app.inMail.threadState[threadID] {
        case .loading:
            HStack(spacing: ModulaSpacing.xs) {
                ProgressView().controlSize(.small)
                Text("Loading messages…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("inmail.thread.loading")
        case .refreshing:
            HStack(spacing: ModulaSpacing.xs) {
                ProgressView().controlSize(.small)
                Text("Refreshing…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("inmail.thread.refreshing")
        case .failed(let message):
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try again") {
                    Task { await app.inMail.loadThread(threadID) }
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .accessibilityIdentifier("inmail.thread.retry")
            }
            .accessibilityIdentifier("inmail.thread.failed")
        case .idle, .loaded, nil:
            EmptyView()
        }
    }

    /// A4: who the thread is with - DTO participants, else the DTO external
    /// sender, else derived from the loaded messages (most recent external
    /// sender, else the most frequent other sender). Never "Participants
    /// unavailable": when nothing is known the line is simply absent and
    /// the header shows the subject alone.
    private var headerParticipants: [InMailThreadHeaderParticipant] {
        InMailThreadHeader.resolve(
            participants: thread?.participants ?? [],
            externalSender: thread?.externalSender,
            messages: threadMessages
        )
    }

    private var participantLine: String {
        InMailThreadHeader.displayLine(for: headerParticipants)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            if !headerParticipants.isEmpty {
                avatarStack
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(thread?.subject ?? "In-Mail")
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if !participantLine.isEmpty {
                    Text(participantLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let external = thread?.externalSender {
                    Label("External mail · \(external.address)", systemImage: "envelope.badge")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let thread, thread.important {
                    Label("Important", systemImage: "star.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.yellow)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// Overlapping initials circles for the header participants (up to 3):
    /// the correspondent reads as a person, not a missing row. The stack is
    /// its own VoiceOver element; the avatars inside carry no label of their
    /// own (the combined text block next to it names everyone).
    private var avatarStack: some View {
        HStack(spacing: -8) {
            ForEach(Array(headerParticipants.prefix(3).enumerated()), id: \.offset) { _, participant in
                ModulaAvatar(initials: participant.initials, url: participant.avatarURL, size: 28, name: participant.name)
                    .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                    .accessibilityHidden(true)
            }
        }
        .accessibilityIdentifier("inmail.thread.participants")
        .accessibilityLabel("Participants: \(participantLine)")
    }

    /// A5: the pinned reply bar (see `body`'s safeAreaInset). After a send
    /// lands, scroll to the new message; a failed send leaves its own card
    /// in the thread and the count check keeps the view where it was.
    private func reply(proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            // Mark read / unread and reply-availability failures, pinned
            // with the composer so they are seen wherever the thread is
            // scrolled to. A failed reply itself is its card, not this.
            if let error = app.inMail.actionError {
                InMailActionErrorBanner(message: error) { app.inMail.clearActionError() }
            }
            // Move and Important failures were rendered only in the
            // inbox, and the move sheet dismisses either way, so a
            // failure here was seen on return or not at all.
            if let error = app.inMail.folderActionError {
                InMailActionErrorBanner(message: error, identifier: "inmail.folderActionError") {
                    app.inMail.clearFolderActionError()
                }
            }
            Text("Reply")
                .font(.headline)
            ModulaComposer(
                text: replyBinding,
                prompt: "Write a reply",
                enabled: app.inMail.capabilities.reply,
                sending: app.inMail.isReplying(to: threadID),
                showsAttachmentButton: false,
                modulaKeyboardSurface: true,
                onSend: {
                    Task {
                        let before = threadMessages.count
                        await app.inMail.reply(to: threadID)
                        if threadMessages.count > before, let latest = threadMessages.last {
                            withAnimation(ModulaEffectGate.reduceMotion(reduceMotion) ? nil : .easeOut(duration: 0.25)) {
                                proxy.scrollTo(latest.id, anchor: .bottom)
                            }
                        }
                    }
                }
            )
            .accessibilityIdentifier("inmail.reply.composer")
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.vertical, ModulaSpacing.sm)
        .background(ModulaPalette.resolve(app.appearance, scheme: colorScheme).canvas)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
        }
    }

    private var replyBinding: Binding<String> {
        Binding(
            get: { app.inMail.replyDrafts[threadID] ?? "" },
            set: { app.inMail.replyDrafts[threadID] = $0 }
        )
    }
}

/// One store action failure, in the store's fixed copy only, with a way
/// to put it away. No transport error, address or server detail reaches it.
private struct InMailActionErrorBanner: View {
    let message: String
    var identifier = "inmail.actionError"
    let onDismiss: () -> Void

    var body: some View {
        // Held in the island like every other store failure (2026-12-16);
        // the failed reply's own card in the thread is unchanged.
        ModulaErrorBanner(message: message, identifier: identifier, onDismiss: onDismiss)
    }
}

/// A reply this device is sending, could not send, or could not confirm.
/// The card owns the exact words; Retry (or, after checking the thread,
/// Send again) re-sends them with the attempt's own key and Delete drops
/// the card, and none of them touches the live reply field. An unconfirmed
/// reply is never called unsent and never offers a blind resend. State is
/// in words, never colour alone.
private struct InMailReplyAttemptCard: View {
    let attempt: InMailReplyAttempt
    let retryEnabled: Bool
    let onRetry: () -> Void
    let onCheck: () -> Void
    let onDelete: () -> Void

    var body: some View {
        ModulaCard(tint: Color.accentColor) {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                HStack(alignment: .top, spacing: 10) {
                    Text("You")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(ConversationRow.relative(attempt.createdAt))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(attempt.body)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                switch attempt.state {
                case .sending:
                    HStack(spacing: ModulaSpacing.xs) {
                        ProgressView().controlSize(.small)
                        Text("Sending…")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                case .failed:
                    Label("Couldn't send. Your reply is here — Retry sends these exact words.", systemImage: "exclamationmark.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: ModulaSpacing.md) {
                        Button("Retry", action: onRetry)
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                            .disabled(!retryEnabled)
                            .accessibilityIdentifier("inmail.reply.retry")
                        Button("Delete", role: .destructive, action: onDelete)
                            .font(.subheadline)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("inmail.reply.delete")
                    }
                case .unknown(let checked):
                    Label(checked
                          ? "We still couldn't confirm this reply. If it's already in the thread above, delete this card instead — sending again may post it twice."
                          : "We couldn't confirm this reply. It may have sent — check the thread before sending it again.",
                          systemImage: "questionmark.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: ModulaSpacing.md) {
                        if checked {
                            Button("Send again", action: onRetry)
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44)
                                .disabled(!retryEnabled)
                                .accessibilityIdentifier("inmail.reply.send-again")
                        } else {
                            Button("Check thread", action: onCheck)
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("inmail.reply.check")
                        }
                        Button("Delete", role: .destructive, action: onDelete)
                            .font(.subheadline)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("inmail.reply.delete")
                    }
                }
            }
        }
        .accessibilityIdentifier(identifier)
    }

    private var identifier: String {
        switch attempt.state {
        case .sending: "inmail.reply.sending"
        case .failed: "inmail.reply.failed"
        case .unknown(_): "inmail.reply.unknown"
        }
    }
}

/// Explicit http(s) addresses in plain mail, and nothing else. The body
/// stays byte-for-byte the plain text the server sent: no markup is parsed,
/// no bare domain or address is guessed into a link, no HTML or remote
/// image is loaded, and no preview is fetched. Trailing sentence
/// punctuation and an unmatched closing bracket stay outside the link.
enum InMailPlainTextLinks {
    private static let regex = try? NSRegularExpression(pattern: #"(?i)\bhttps?://[^\s<>"']+"#)

    static func urls(in text: String) -> [URL] { matches(in: text).map(\.url) }

    static func attributed(_ text: String) -> AttributedString {
        var result = AttributedString()
        var cursor = text.startIndex
        for match in matches(in: text) {
            guard match.range.lowerBound >= cursor else { continue }
            result.append(AttributedString(String(text[cursor..<match.range.lowerBound])))
            var token = AttributedString(String(text[match.range]))
            token.link = match.url
            result.append(token)
            cursor = match.range.upperBound
        }
        result.append(AttributedString(String(text[cursor...])))
        return result
    }

    private struct Match { let range: Range<String.Index>; let url: URL }

    private static func matches(in text: String) -> [Match] {
        guard let regex else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { found in
            guard let range = Range(found.range, in: text) else { return nil }
            var candidate = String(text[range])
            while let last = candidate.last {
                if ".,;:!?".contains(last) { candidate.removeLast(); continue }
                let pairs: [(Character, Character)] = [("(", ")"), ("[", "]"), ("{", "}")]
                if let pair = pairs.first(where: { $0.1 == last }),
                   candidate.filter({ $0 == pair.1 }).count > candidate.filter({ $0 == pair.0 }).count {
                    candidate.removeLast(); continue
                }
                break
            }
            guard let url = URL(string: candidate), let host = url.host, !host.isEmpty,
                  host == "localhost" || host.contains(".") else { return nil }
            let end = text.index(range.lowerBound, offsetBy: candidate.count)
            return Match(range: range.lowerBound..<end, url: url)
        }
    }
}

/// One message as a full-width card (D1: mail is not chat — cards, not
/// bubbles). Sender row with avatar/initials, body, collapsed quote,
/// attachments, send status. Own messages carry a faint accent tint over
/// the shared card surface; incoming ones are the plain surface.
/// The sender + body read as one VoiceOver element (as before); the quote
/// toggle, attachments and send status stay separately reachable.
private struct InMailMessageCard: View {
    let message: InMailMessage
    let showSendStatus: Bool
    var onOpenSender: (() -> Void)? = nil
    let onOpenAttachment: (ModulaAttachment) -> Void

    private var parsed: InMailParsedBody { InMailQuoteParser.parse(message.body) }

    var body: some View {
        ModulaCard(tint: message.isOwn ? Color.accentColor : nil) {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                senderRow
                // Plain text only — no HTML rendering, no remote images,
                // no fetched preview. Explicit http(s) addresses are the
                // one tappable thing, through the link inspector; sender,
                // body and links stay separate VoiceOver stops so a link
                // can actually be reached and opened.
                if !parsed.main.isEmpty {
                    Text(InMailPlainTextLinks.attributed(parsed.main))
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("inmail.thread.body.\(message.id)")
                }
                if let quote = parsed.quote {
                    InMailQuoteBlock(quote: quote)
                }
                if showSendStatus, let status = message.sendStatus {
                    sendStatusRow(status: status, error: message.sendError)
                }
                if message.totalAttachmentCount > 0 {
                    InMailAttachmentList(message: message, onOpen: onOpenAttachment)
                }
            }
        }
    }

    private var senderRow: some View {
        HStack(alignment: .top, spacing: 10) {
            if let onOpenSender {
                Button(action: onOpenSender) { senderIdentity }
                    .buttonStyle(.plain)
                    .accessibilityLabel("View \(message.senderDisplayName)")
                    .accessibilityIdentifier("inmail.thread.sender.\(message.id)")
            } else {
                senderIdentity
            }
            Spacer()
            if message.isExternal {
                Text("External")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("External mail")
            }
            Text(ConversationRow.relative(message.createdAt))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var senderIdentity: some View {
        HStack(alignment: .top, spacing: 10) {
            avatar
            VStack(alignment: .leading, spacing: 2) {
                Text(message.senderDisplayName)
                    .font(.subheadline.weight(.semibold))
                if let external = message.externalSender {
                    Text(external.address)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if onOpenSender != nil {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 44, alignment: .top)
        .contentShape(Rectangle())
    }

    /// Leading avatar: the real photo for internal participants, an initials
    /// circle for external senders (never a profile lookup), per D2/A1.
    @ViewBuilder
    private var avatar: some View {
        if let external = message.externalSender {
            ModulaAvatar(initials: external.initials, size: 32, name: external.display)
        } else {
            ModulaAvatar(initials: message.sender.initials, url: message.sender.avatarURL, size: 32, name: message.sender.displayName)
        }
    }

    /// Delivery state of an outbound send-as message (DESIGN.md §3).
    /// Queued means the API accepted it and the worker will send it;
    /// failed carries the user-facing reason, never a credential or SMTP
    /// transcript.
    private func sendStatusRow(status: InMailSendStatus, error: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(status.label, systemImage: status == .failed ? "exclamationmark.circle" : status == .sent ? "checkmark.circle" : "clock")
                .font(.caption.weight(.semibold))
                .foregroundStyle(status == .failed ? .red : .secondary)
            if status == .failed, let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(status == .failed && error != nil ? "\(status.label): \(error!)" : status.label)
    }
}

/// A Gmail-style quote, collapsed by default (D3): muted text behind a
/// left rule, one tap to expand. The plain-text body is untouched — only
/// the rendering changes. Reduce Motion expands without animation.
private struct InMailQuoteBlock: View {
    let quote: InMailQuote
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(ModulaEffectGate.reduceMotion(reduceMotion) ? nil : .snappy(duration: 0.25)) { expanded.toggle() }
                HapticEngine.shared.play(.selection)
            } label: {
                Label(expanded ? "Hide quoted text" : "Show quoted text", systemImage: expanded ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("inmail.thread.quote.toggle")
            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    Text(quote.header)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(Array(quote.lines.enumerated()), id: \.offset) { _, line in
                        if line.hasPrefix(">") {
                            // Nested one level: the extra rule is an indent.
                            Text(InMailPlainTextLinks.attributed(String(line.dropFirst()).trimmingCharacters(in: .whitespaces)))
                                .padding(.leading, 8)
                        } else {
                            Text(InMailPlainTextLinks.attributed(line))
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.4))
                        .frame(width: 2)
                }
                .accessibilityIdentifier("inmail.thread.quote.body")
            }
        }
    }
}

private struct InMailViewableAttachment: Identifiable {
    let attachment: ModulaAttachment
    var id: String { attachment.id }
}

/// Attachments on an external message (v1: ≤10 imported, ≤25 MB total).
/// Rows open the shared attachment viewer when the server provided a URL;
/// without one the file is listed but not openable, and a count beyond the
/// imported list is shown as "N more attachments not imported" — never
/// silently dropped.
struct InMailAttachmentList: View {
    let message: InMailMessage
    let onOpen: (ModulaAttachment) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Attachments (\(message.totalAttachmentCount))")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(message.attachments) { attachment in
                attachmentRow(attachment)
            }
            if message.totalAttachmentCount > message.attachments.count {
                Text("\(message.totalAttachmentCount - message.attachments.count) more attachment\(message.totalAttachmentCount - message.attachments.count == 1 ? "" : "s") not imported.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, ModulaSpacing.xxs)
        .accessibilityIdentifier("inmail.attachments")
    }

    @ViewBuilder
    private func attachmentRow(_ attachment: InMailAttachment) -> some View {
        if let platform = attachment.platformAttachment {
            Button { onOpen(platform) } label: {
                rowContent(attachment, openable: true)
            }
            .buttonStyle(.plain)
        } else {
            rowContent(attachment, openable: false)
        }
    }

    private func rowContent(_ attachment: InMailAttachment, openable: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: attachment.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 28)
            Text(attachment.filename)
                .font(.subheadline)
                .lineLimit(1)
            Spacer()
            if let size = attachment.displaySize {
                Text(size)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !openable {
                Text("Not downloaded")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(attachment.filename), \(attachment.displaySize ?? "unknown size")\(openable ? "" : ", not downloaded")")
    }
}

// MARK: - Folders management

struct InMailFoldersView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var editor: InMailFolderEditorRequest?
    @State private var deleteTarget: InMailFolder?

    var body: some View {
        Group {
            if app.inMail.foldersDisabled {
                ModulaEmptyState(
                    title: "Folders aren’t turned on yet",
                    message: "Mail folders live on the server, and they haven’t been switched on for this account yet. Your In-Mail inbox works today — folders will appear here when they’re turned on.",
                    symbol: "folder.badge.questionmark",
                    primaryTitle: "Open Inbox",
                    primarySymbol: "tray",
                    primaryAction: { app.navigation.push(.messages(.inMail(.inbox))) }
                )
                .padding(.bottom, CommunicationDock.barClearance)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    Section("Mailboxes") {
                        folderRow(filter: .all, title: "All Mail", symbol: "tray.2", counts: allCounts)
                        ForEach(InMailSystemFolder.allCases, id: \.self) { system in
                            folderRow(filter: .system(system), title: system.title, symbol: system.symbol, counts: app.inMail.count(for: system))
                        }
                    }
                    Section("Folders") {
                        if app.inMail.folders.isEmpty {
                            Text("No custom folders yet. Create one to organise mail your way.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(app.inMail.folders) { folder in
                            customFolderRow(folder)
                        }
                    }
                    Section {
                        Text("Trash is emptied automatically after 30 days. Deleting a folder never deletes its mail — threads move back to the inbox.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .modulaSoftScrollEdge()
            }
        }
        .navigationTitle("Folders")
        .navigationBarTitleDisplayMode(.inline)
        .task { await app.inMail.loadFolders() }
        .modulaRefreshable { await app.inMail.loadFolders() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editor = InMailFolderEditorRequest(folder: nil)
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .disabled(app.inMail.foldersDisabled)
                .accessibilityLabel("New folder")
                .accessibilityIdentifier("inmail.folders.create")
            }
        }
        .accessibilityIdentifier("inmail.folders")
        .sheet(item: $editor) { request in
            Group {
                // Shared-sheet step 4d: a Form with a push parent picker,
                // so .form (half at rest, pull to full).
                ModulaSheet(sizing: .form, contentScrolls: true) {
                    InMailFolderEditorSheet(request: request)
                }
            }
            .modulaSheetStyle()
        }
        .confirmationDialog(
            "Delete folder?",
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            ),
            presenting: deleteTarget
        ) { folder in
            Button("Delete folder", role: .destructive) {
                Task {
                    await app.inMail.deleteFolder(folder.id)
                    deleteTarget = nil
                }
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil }
        } message: { folder in
            Text("“\(folder.name)” will be deleted. Its mail moves back to the inbox.")
        }
    }

    /// All Mail is everything except spam and trash.
    private var allCounts: InMailFolderCounts {
        let excluded: [InMailSystemFolder] = [.spam, .trash]
        let included = InMailSystemFolder.allCases.filter { !excluded.contains($0) }
        return included.reduce(InMailFolderCounts()) { partial, system in
            let counts = app.inMail.count(for: system)
            return InMailFolderCounts(total: partial.total + counts.total, unread: partial.unread + counts.unread)
        }
    }

    private func folderRow(filter: InMailFolderFilter, title: String, symbol: String, counts: InMailFolderCounts) -> some View {
        Button {
            app.navigation.push(.messages(.inMail(.folder(filter))))
        } label: {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                if counts.unread > 0 {
                    ModulaUnreadIndicator(count: counts.unread, tone: .accent, maximum: 99)
                }
                Text("\(counts.total)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("inmail.folder.row.\(filter.queryValue)")
    }

    private func customFolderRow(_ folder: InMailFolder) -> some View {
        HStack(spacing: 0) {
            Button {
                app.navigation.push(.messages(.inMail(.folder(.custom(folder.id)))))
            } label: {
                HStack {
                    if let colour = folder.colourValue {
                        Circle().fill(colour).frame(width: 10, height: 10)
                    } else {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                    }
                    Text(folder.name)
                    Spacer()
                    if folder.counts.unread > 0 {
                        ModulaUnreadIndicator(count: folder.counts.unread, tone: .accent, maximum: 99)
                    }
                    Text("\(folder.counts.total)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, CGFloat(folder.depth(in: app.inMail.folders)) * 16)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                editor = InMailFolderEditorRequest(folder: folder)
            } label: { Label("Edit", systemImage: "pencil") }
            .tint(ModulaSwipeTint.blue.color)
            Button(role: .destructive) {
                deleteTarget = folder
            } label: { Label("Delete", systemImage: "trash") }
            .tint(ModulaSwipeTint.red.color)
        }
        .accessibilityIdentifier("inmail.folder.row.\(folder.id)")
    }
}

/// Editor-sheet request: nil folder = create, set = edit.
struct InMailFolderEditorRequest: Identifiable {
    let folder: InMailFolder?
    var id: String { folder?.id ?? "new" }
}

/// Create / rename / recolour / re-parent a custom folder.
/// The server caps names at 40 chars, nesting at depth 5, and rejects a
/// duplicate name under the same parent (409).
struct InMailFolderEditorSheet: View {
    let request: InMailFolderEditorRequest
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var colour: String?
    @State private var parentId: InMailFolderID?
    @State private var saving = false
    @State private var error: String?

    init(request: InMailFolderEditorRequest) {
        self.request = request
        _name = State(initialValue: request.folder?.name ?? "")
        _colour = State(initialValue: request.folder?.colour)
        _parentId = State(initialValue: request.folder?.parentId)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Folder") {
                    TextField("Name", text: $name)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("inmail.folder.name")
                    if let error = error ?? InMailFolderValidation.name(name) {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                Section("Colour") {
                    HStack(spacing: 12) {
                        ForEach(InMailFolderValidation.colours, id: \.self) { hex in
                            Button {
                                colour = hex
                            } label: {
                                Circle()
                                    .fill(Color(inMailHex: hex) ?? .gray)
                                    .frame(width: 28, height: 28).frame(minWidth: 44, minHeight: 44).contentShape(Circle())
                                    .overlay {
                                        if colour == hex {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Colour \(hex)")
                        }
                    }
                }
                Section("Location") {
                    Picker("Parent folder", selection: $parentId) {
                        Text("Top level").tag(nil as InMailFolderID?)
                        ForEach(parentOptions) { folder in
                            Text(folder.name).tag(folder.id as InMailFolderID?)
                        }
                    }
                }
            }
            .navigationTitle(request.folder == nil ? "New folder" : "Edit folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(saving || InMailFolderValidation.name(name) != nil)
                }
            }
            .accessibilityIdentifier("inmail.folder.editor")
        }
    }

    /// Parents this folder may sit under: never itself, never one of its own
    /// descendants (the server would reject the cycle anyway).
    private var parentOptions: [InMailFolder] {
        guard let editing = request.folder else { return app.inMail.folders }
        var excluded = Set<InMailFolderID>([editing.id])
        var frontier = [editing.id]
        while !frontier.isEmpty {
            let children = app.inMail.folders.filter { $0.parentId.map(frontier.contains) ?? false }
            for child in children { excluded.insert(child.id) }
            frontier = children.map(\.id)
        }
        return app.inMail.folders.filter { !excluded.contains($0.id) }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let folder = request.folder {
            let changedName = trimmed != folder.name ? trimmed : nil
            let changedParent: InMailFolderParentChange = parentId != folder.parentId
                ? (parentId.map(InMailFolderParentChange.folder) ?? .topLevel)
                : .unchanged
            let changedColour = colour != folder.colour ? colour : nil
            guard changedName != nil || changedParent != .unchanged || changedColour != nil else {
                dismiss()
                return
            }
            let ok = await app.inMail.updateFolder(folder.id, name: changedName, parentId: changedParent, colour: changedColour)
            if ok { dismiss() } else { error = app.inMail.folderActionError ?? "Couldn't save the folder." }
        } else {
            if await app.inMail.createFolder(name: trimmed, parentId: parentId, colour: colour) != nil {
                dismiss()
            } else {
                error = app.inMail.folderActionError ?? "Couldn't create the folder."
            }
        }
    }
}

// MARK: - Mail Preferences
//
// There is no dedicated "mail preferences" endpoint. This screen composes the
// existing surfaces: digests (`/v1/accounts/me/app-preferences`,
// DigestsSettingsView), notification categories
// (`/v1/accounts/me/notification-preferences`), push + quiet hours
// (`/v1/push/preferences`), plus client-side display choices and the 30-day
// trash note.

struct InMailPreferencesView: View {
    @Environment(AppEnvironment.self) private var app
    @AppStorage("inmail.showCategoryTabs") private var showCategoryTabs = true
    /// A14: persisted list density (same @AppStorage pattern as the
    /// category-tabs toggle above); the inbox row reads the same key.
    @AppStorage("inmail.listDensity") private var listDensity = InMailListDensity.comfortable

    var body: some View {
        // Canonical Settings pattern: SettingsScrollCanvas + SettingsGroup +
        // ModulaListRow (.settingsTile). Every destination and identifier is unchanged.
        SettingsScrollCanvas {
            SettingsGroup(title: "Mail") {
                SettingsToggleCard {
                    prefsRow("Folders", systemImage: "folder", id: "inmail.prefs.folders") {
                        app.navigation.push(.messages(.inMail(.folders)))
                    }
                    SettingsDivider()
                    prefsRow("Digests", systemImage: "envelope.open", id: "inmail.prefs.digests") {
                        app.navigation.push(.settings(.digests(.root)))
                    }
                    SettingsDivider()
                    prefsRow("Notifications", systemImage: "bell", id: "inmail.prefs.notifications") {
                        app.navigation.push(.settings(.notifications(.root)))
                    }
                    SettingsDivider()
                    prefsRow("Push notifications", systemImage: "app.badge", id: "inmail.prefs.push") {
                        app.navigation.push(.settings(.notifications(.push)))
                    }
                    SettingsDivider()
                    prefsRow("Quiet hours", systemImage: "moon.zzz", id: "inmail.prefs.quiet-hours") {
                        app.navigation.push(.settings(.notifications(.quietHours)))
                    }
                }
            }
            SettingsGroup(title: "Display") {
                SettingsToggleCard {
                    Toggle("Show category tabs", isOn: $showCategoryTabs)
                        .accessibilityIdentifier("inmail.prefs.category-tabs")
                }
                // A14: comfortable / compact thread-list density, in the
                // shared segmented control (never a system segmented Picker
                // — the boundary check forbids it). The inbox row reads the
                // same @AppStorage key, so the choice applies immediately.
                ModulaSegmentedControl(
                    "List density",
                    selection: $listDensity,
                    segments: InMailListDensity.allCases.map { ($0, $0.title) },
                    identifier: { "inmail.prefs.density.\($0.rawValue)" }
                )
            }
            SettingsAPIFootnote(text: "Trash is emptied automatically after 30 days. Drafts sync with your account and keep a private offline cache on this device. Mail you move to Spam stays out of the inbox.")
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Mail Preferences")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("inmail.preferences")
    }

    /// A navigation row in the Settings language: label on the left, chevron
    /// on the right. Destinations and identifiers are unchanged.
    private func prefsRow(_ title: String, systemImage: String, id: String, action: @escaping () -> Void) -> some View {
        ModulaListRow(title: title, symbol: systemImage, action: action, style: .settingsTile)
            .accessibilityIdentifier(id)
    }
}

struct InMailComposer: View {
    @Environment(AppEnvironment.self) private var app
    @AppStorage(ModulaPreferences.Key.modulaKeyboard) private var modulaKeyboard = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        @Bindable var mail = app.inMail
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                // A15: From row — the sending mailbox identity. Always
                // present so the layout does not shift when the identity
                // arrives; address only (the DTO carries no display name).
                switch mail.mailIdentityState {
                case .loaded:
                    if let identity = mail.mailIdentity {
                        field(title: "From") {
                            Text(identity.status == .active ? identity.address : "\(identity.address) · \(identity.status.label)")
                                .accessibilityIdentifier("inmail.compose.from")
                        }
                    } else {
                        field(title: "From") {
                            Text("No modula mailbox yet — you can still write to modula users.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("inmail.compose.from.unavailable")
                        }
                    }
                case .failed:
                    field(title: "From") {
                        Text("Couldn't load your mailbox address.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("inmail.compose.from.error")
                    }
                case .idle, .loading, .refreshing:
                    field(title: "From") {
                        ProgressView()
                            .accessibilityLabel("Loading sender address")
                            .accessibilityIdentifier("inmail.compose.from.loading")
                    }
                }
                ModulaSegmentedControl("Send to", selection: $mail.draft.isExternal, segments: [(false, "modula user"), (true, "Email address")])
                    .accessibilityIdentifier("inmail.compose.mode")
                if mail.draft.isExternal {
                    field(title: "To") {
                        TextField("name@example.com, …", text: $mail.draft.toEmailText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.emailAddress)
                            .accessibilityIdentifier("inmail.compose.toEmail")
                    }
                    field(title: "Cc") {
                        TextField("Cc (optional)", text: $mail.draft.ccEmailText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.emailAddress)
                            .accessibilityIdentifier("inmail.compose.ccEmail")
                    }
                    Text("Up to 10 recipients across To and Cc. No BCC in this version — everyone you add can see each other.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if mail.draft.totalRecipients > 0 {
                        Text("\(mail.draft.totalRecipients) of \(InMailValidation.maxRecipients) recipients")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    field(title: "To") {
                        TextField("Handle", text: $mail.draft.toHandle)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("inmail.compose.to")
                    }
                }
                field(title: "Subject") {
                    TextField("Subject", text: $mail.draft.subject)
                        .accessibilityIdentifier("inmail.compose.subject")
                }
                field(title: "Message") {
                    if modulaKeyboard {
                        ModulaKeyboardEditor(
                            prompt: "Message", text: $mail.draft.body,
                            identity: ModulaRecordingIdentity.key(accountId: app.auth.account?.accountId, actingActorId: app.actingActor.actingActorId))
                            .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 160 : 140, alignment: .topLeading)
                            .accessibilityIdentifier("inmail.compose.body")
                    } else {
                        TextField("Message", text: $mail.draft.body, axis: .vertical)
                            .lineLimit(6...16)
                            .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 160 : 140, alignment: .topLeading)
                            .accessibilityIdentifier("inmail.compose.body")
                    }
                }
                if let error = mail.sendError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Button {
                    Task {
                        // A synced In-Mail draft sends through the server's
                        // atomic send-from-draft endpoint (DESIGN.md §1.3) —
                        // no send-then-delete race. `.notApplicable`
                        // (send-as external mail, or sync off) keeps the
                        // direct send path; `.failed` must NOT fall back,
                        // or a send whose response was lost could duplicate.
                        switch await app.drafts.sendInMailDraft(id: "inmail-primary") {
                        case .sent:
                            app.inMail.completeServerDraftSend()
                            app.navigation.replaceTop(with: .messages(.inMail(.inbox)))
                        case .notApplicable:
                            if let thread = await app.inMail.sendDraft() {
                                app.drafts.discardInMail(keepForRecovery: false)
                                app.navigation.replaceTop(with: .messages(.inMail(.thread(thread.id))))
                            }
                        case .failed:
                            app.navigation.flash("Couldn’t send this draft. Open Drafts to review its sync state.", symbol: "exclamationmark.icloud")
                        }
                    }
                } label: {
                    Text(mail.sendState == .sending ? "Sending…" : "Send")
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.modulaPrimary)
                .disabled(mail.sendState == .sending || !mail.capabilities.send || (mail.draft.isExternal && mail.externalSendBlockedByMailbox))
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.vertical, ModulaSpacing.md)
            .modulaReadableWidth()
        }
        .modulaSoftScrollEdge()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("New In-Mail")
        .accessibilityIdentifier("inmail.compose")
        .onChange(of: mail.draft) { _, draft in
            app.drafts.upsertInMail(draft)
        }
        .overlay(alignment: .top) {
            if let error = app.drafts.saveError {
                Text(error)
                    .font(.caption)
                    .padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: ModulaRadius.control))
            } else if app.drafts.showSavedIndicator {
                Text("Draft saved")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .modulaGlass(in: Capsule(), interactive: false)
                    .padding(.top, ModulaSpacing.xs)
                    .accessibilityLabel("Draft saved")
            }
        }
        .onAppear {
            let resumeID = app.drafts.pendingResumeID.flatMap { id in app.drafts.inMailDraft(id: id) != nil ? id : nil }
            app.drafts.pendingResumeID = resumeID == nil ? app.drafts.pendingResumeID : nil
            if let persisted = app.drafts.inMailDraft(id: resumeID ?? "inmail-primary"),
               mail.draft.toHandle.isEmpty,
               mail.draft.subject.isEmpty,
               mail.draft.body.isEmpty {
                mail.draft = persisted.asComposerDraft()
            }
        }
        .task {
            await app.inMail.loadMailIdentityIfNeeded()
        }
        .accessibilityValue(RouteSerializer.serialize(.messages(.inMail(.compose))))
    }

    private func field<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        ModulaLabeledField(title: title, style: .filled) { content() }
    }
}
