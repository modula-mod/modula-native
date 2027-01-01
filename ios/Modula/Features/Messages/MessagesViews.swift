import AVFoundation
import PhotosUI
import SwiftUI
import Translation
import UIKit

/// Find 387: pull depth grades the reveal in the Chats inbox, the one
/// list with no system pull-to-refresh to conflict with (a spinner and
/// pull-to-search used to fight over the same pull). A shallow pull
/// refreshes, a deep one focuses search, and the stage is named on
/// screen before release, so depth is never a guess. Both actions are
/// also visible taps in the title menu, and the search field itself is
/// always on screen; the pull is an accelerator only. The shared pull
/// chooser (ModulaPullActions) is deliberately untouched: it grades by
/// sideways slide, this grades by depth, and they never share a list.
enum InboxPullStage: Equatable, Sendable {
    case none
    case refresh
    case search

    static let refreshDistance: CGFloat = 70
    /// The inbox's long-standing pull-to-search distance.
    static let searchDistance: CGFloat = 150

    /// With pull-to-search off in Settings > Gestures there is no deep
    /// stage at all: any committed pull simply refreshes.
    static func resolve(pull: CGFloat, pullToSearch: Bool) -> Self {
        if pullToSearch, pull >= searchDistance { return .search }
        if pull >= refreshDistance { return .refresh }
        return .none
    }

    var releaseTitle: String? {
        switch self {
        case .none: nil
        case .refresh: "Release to refresh"
        case .search: "Release to search"
        }
    }

    var symbol: String {
        switch self {
        case .none: "arrow.down"
        case .refresh: "arrow.clockwise"
        case .search: "magnifyingglass"
        }
    }
}

/// One Chats title at a time. The old fixed 44 pt threshold knew
/// nothing about the real large title — bigger at accessibility
/// sizes, and still readable through the soft translucent bar after
/// it scrolled under it — so the large and inline titles stood on
/// screen together. The collapse point is the measured title
/// height, with a holding band below it so a finger resting on the
/// boundary never flickers either title; the large row leaves
/// entirely while collapsed instead of ghosting through the bar.
enum InboxTitleCollapse: Equatable, Sendable {
    case expanded, holding, collapsed

    static let hysteresis: CGFloat = 12

    static func resolve(scrolled: CGFloat, titleHeight: CGFloat) -> Self {
        guard titleHeight > 0 else { return .expanded }
        if scrolled >= titleHeight { return .collapsed }
        if scrolled <= max(0, titleHeight - hysteresis) { return .expanded }
        return .holding
    }
}

struct MessagesRootView: View {
    let route: MessagesRoute
    @Environment(AppEnvironment.self) private var app
    @Environment(\.routeTransitionNamespace) private var routeTransitions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// True when Chats / Phone / In-Mail is a tab root (Custom navigation): keep the tab bar.
    @Environment(\.modulaTabRoot) private var isTabRoot

    var body: some View {
        // Round 59: list routes (inbox, requests, calls, In-Mail inbox) open the hub, which swaps
        // its tabs in place; the split view on iPad keeps its sidebar.
        CommunicationShell(route: .messages(route), usesSplit: sizeClass == .regular && usesSplit) {
            Group {
            if sizeClass == .regular, usesSplit {
                NavigationSplitView {
                    ConversationListView()
                } detail: {
                    switch route {
                    case .conversation(let id):
                        ConversationRouteView(conversationID: id)
                            .modulaZoomDestination(id: "conversation.\(id)", namespace: routeTransitions, reduceMotion: reduceMotion)
                    default:
                        ContentUnavailableView(
                            "Select a chat",
                            systemImage: "bubble.left.and.bubble.right",
                            description: Text("Choose a conversation from the list.")
                        )
                    }
                }
                .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 400)
            } else {
                switch route {
                case .inbox:
                    ConversationListView()
                case .requests:
                    MessageRequestsView()
                case .saved:
                    SavedMessagesView()
                case .calls:
                    CallsHomeView()
                case .inMail(let mail):
                    InMailRouteView(route: mail)
                case .new:
                    NewConversationView()
                case .direct(let person):
                    DirectMessageView(person: person)
                case .conversation(let id):
                    // Plain push (t217u #10): the zoom morph snapshotted the whole thread, which read
                    // as a coloured flash plus a lag on open. A standard push starts drawing at once.
                    ConversationRouteView(conversationID: id)
                }
            }
            }
        }
        .modulaCanvas()
        .navigationBarBackButtonHidden(hidesSystemBackButton)
        .toolbar(isTabRoot ? .automatic : .hidden, for: .tabBar)
    }

    /// Inbox and an open thread share a sidebar on iPad; requests, In-Mail and new-chat stay full screen.
    private var usesSplit: Bool {
        switch route {
        case .inbox, .conversation: true
        default: false
        }
    }

    /// The conversation route draws its own Back (custom chevron + avatar +
    /// name) and hides the system back on the pushed screen itself. An
    /// explicit `false` on this wrapper overrode that inner `true`: the leaked
    /// system back took the leading slot's width and the name was squeezed to
    /// nothing (PR 3). Every other route keeps the system back.
    private var hidesSystemBackButton: Bool {
        if case .conversation = route { return true }
        return false
    }
}

/// Find 455: the one door into a thread. The folder already asked for
/// Face ID, but a push tap, a deep link or a restored route went
/// straight to `ConversationView` — the lock held only where it was
/// drawn. Now every conversation route asks, and the locked screen
/// names nobody: no title, no avatar, no preview.
struct ConversationRouteView: View {
    let conversationID: ConversationID
    @Environment(AppEnvironment.self) private var app
    @State private var notice: String?

    var body: some View {
        if LockedChatPolicy.mayOpen(
            hidden: app.messaging.isHidden(conversationID),
            unlockedThisSession: app.messaging.hiddenUnlockedThisSession) {
            ConversationView(conversationID: conversationID)
        } else {
            VStack(spacing: 16) {
                Image(systemName: "lock.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("This chat is hidden")
                    .font(.headline)
                Text(LockedChatPolicy.honestLimits)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if let notice {
                    Text(notice).font(.footnote).foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
                Button("Unlock with Face ID or passcode") {
                    Task {
                        guard MessagePrivacyAuth.isAvailable else {
                            notice = "Turn on a device passcode or Face ID in iOS Settings to open hidden chats."
                            return
                        }
                        if await MessagePrivacyAuth.confirm(reason: "Open hidden chats") {
                            app.messaging.unlockHiddenFolder()
                        }
                    }
                }
                .buttonStyle(.modulaPrimary)
            }
            .padding(ModulaLayout.contentInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("messages.hidden.gate")
        }
    }
}

struct ConversationListView: View {
    @AppStorage(InboxSwipeAction.storageKey) private var leadingSwipeRaw = InboxSwipeAction.readToggle.rawValue
    /// "" = the standard Pin · Archive · Mute set; otherwise that action leads (and full-swipes).
    @AppStorage(InboxSwipeAction.trailingKey) private var trailingSwipeRaw = ""
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Remembered across launches, so "Unread" stays on if that's how you triage.
    @AppStorage("messages.inbox.filter") private var filterRaw = InboxFilter.all.rawValue
    private var filter: InboxFilter {
        get { InboxFilter(rawValue: filterRaw) ?? .all }
        nonmutating set { filterRaw = newValue.rawValue }
    }
    /// Remembered, so "Your circle" doesn't pop in and out each time you come back to the inbox.
    @State private var circleExpanded = false
    @Namespace private var circleNamespace
    @State private var showCompose = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var selecting = false
    @State private var selectedIDs: Set<ConversationID> = []
    @State private var searchKind: InboxSearchKind = .all
    @State private var folderSheetIDs: [ConversationID]?
    @State private var muteSheetIDs: [ConversationID]?
    @State private var inboxDestination: InboxDestination?
    /// Round 59: the Communications hub this list lives in (nil on iPad split / outside the hub).
    @Environment(CommunicationDockState.self) private var hub: CommunicationDockState?
    @State private var hideNotice: String?
    @State private var showNewGroup = false
    /// Server chat folder chip (`chatFolders`); nil = no folder filter.
    @State private var serverFolderID: String?
    @State private var managingFolders = false
    @State private var titleCollapsed = false
    /// Bumped by the nav-bar circle pill: the list scrolls back to the top so the expanded card shows.
    @State private var inboxScrollTopTick = 0
    /// The large title row as measured, Dynamic Type included;
    /// zero until first layout, which keeps the large title up.
    @State private var largeTitleHeight: CGFloat = 0
    /// Inbox › title menu › "Show filter chips" (off: the ▾ title menu is the filter).
    @AppStorage("messages.inbox.showChips") private var showFilterChips = false
    @AppStorage(MessagesPinnedGridPreference.key) private var pinnedAsGrid = true
    @State private var showsQuickReactions = false
    @State private var showsModulaNumber = false
    /// Round 61: Chat Settings opened from a row's menu (sheet over the inbox).
    @State private var infoSheetID: ConversationID?
    /// Round 61: the row whose trailing "More" swipe opened the action sheet.
    @State private var moreFor: Conversation?
    @State private var leaveConfirm: Conversation?
    /// Round 61: bumps focus the search field (pull further down, the create menu, the hub).
    @State private var searchFocusTick = 0
    /// Chats polish: the "Find a conversation" field is hidden by default and
    /// revealed by the toolbar Search button (or any existing search entry point).
    @State private var isSearchPresented = false
    @State private var pullStage: InboxPullStage = .none
    @State private var pullInteracting = false
    @State private var pullRefreshing = false
    /// Settings > Gestures. Off removes the deep search stage; the
    /// visible search field and title menu are untouched.
    @AppStorage("settings.gestures.pullToSearch") private var pullToSearch = true

    private enum InboxDestination: Hashable, Identifiable {
        case archived, hidden, folder(String)
        var id: String {
            switch self {
            case .archived: "archived"
            case .hidden: "hidden"
            case .folder(let name): "folder:\(name)"
            }
        }
    }


    /// "Your circle": the people from your most recent 1:1 chats (real data, no guessing).
    /// Round 49: memoised per inbox change (see InboxCircle).
    private var circle: [(ConversationID, ConversationParticipant)] {
        InboxCircle.compute(app.messaging.conversations).people
    }

    enum InboxFilter: String, CaseIterable, Identifiable {
        case all, unread, needsReply, groups, favourites, drafts, direct, muted
        /// Four short choices (Hick's law). "Needs reply" stays reachable from code paths only.
        static var allCases: [InboxFilter] { [.all, .unread, .favourites, .groups] }
        var id: Self { self }
        var title: String {
            switch self {
            case .all: "All"
            case .unread: "Unread"
            case .needsReply: "Needs reply"
            case .groups: "Groups"
            case .favourites: "Pinned"
            case .drafts: "Drafts"
            case .direct: "Direct"
            case .muted: "Muted"
            }
        }
        var symbol: String {
            switch self {
            case .all: "bubble.left.and.bubble.right"
            case .unread: "message.badge"
            case .needsReply: "arrowshape.turn.up.left"
            case .groups: "person.2"
            case .favourites: "pin"
            case .drafts: "pencil.line"
            case .direct: "person"
            case .muted: "bell.slash"
            }
        }
        /// "Needs reply": the last message came from someone else (Zeigarnik effect: open loops are easy to
        /// spot and close). Uses the real `lastMessage.senderID` from `GET /v1/conversations`.
        func matches(_ c: Conversation, viewerID: String?, pinned: Set<ConversationID> = [], drafts: Set<ConversationID> = []) -> Bool {
            switch self {
            case .all: true
            case .unread: c.isUnread
            case .needsReply:
                if let sender = c.lastMessage?.senderID, let viewerID { sender != viewerID } else { false }
            case .groups: c.kind == .group || c.participants.count > 1
            case .favourites: pinned.contains(c.id)
            case .drafts: drafts.contains(c.id)
            case .direct: c.kind == .direct && c.participants.count == 1
            case .muted: c.isMuted
            }
        }
    }

    // Compile fix (30 Nov): the inbox modifier chain was split in two so it type-checks in time.
    var body: some View {
        inboxPresentations(inboxDialogs(inboxPrimary))
    }

    private var inboxPrimary: some View {
        content
            // The list itself is transparent; without this the tab is flat canvas.
            // Same wallpaper family as an open chat (the user's default wallpaper),
            // so the inbox stops reading as empty grey. Renders nothing when no
            // default wallpaper is set. (New main retired the old `.accent` theme
            // and MessagesWallpaper takes conversationID, not theme.)
            // Round 59: inside the hub the scaffold draws the shared wallpaper behind every tab.
            .background { if hub == nil { MessagesWallpaper(conversationID: nil) } }
            .modulaSoftScrollEdge()
            .navigationTitle("Chats")
            // One title: the big "Messages" is the first row of the list, and the small bar title
            // only fades in once it has scrolled away (the system large title showed both at once
            // during scroll/back-swipe and stretched on pull-down).
            .navigationBarTitleDisplayMode(.inline)
            // Select mode: plain "Done" text button, no back chevron beside it.
            .navigationBarBackButtonHidden(selecting)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    // Light-mode pass: once scrolled, the compact "Your circle" pill docks
                    // inside the nav bar beside "Chats" instead of floating over list rows.
                    HStack(spacing: 8) {
                        Text("Chats")
                            .font(.headline)
                            .opacity(titleCollapsed ? 1 : 0)
                            .accessibilityHidden(!titleCollapsed)
                        if titleCollapsed && showCircleInHeader {
                            circleCollapsedPill(onTap: {
                                HapticEngine.shared.play(.selection)
                                inboxScrollTopTick &+= 1
                                withAnimation(circleBloomAnimation) {
                                    circleExpanded = true
                                }
                            }, pinned: true)
                            .scaleEffect(0.82)
                            .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        }
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: titleCollapsed)
                }
                // Round 61: no "Select" beside Back any more; select mode is reached from the ••• menu,
                // a row's menu, or ⌘⇧A. While selecting, only "Done" sits on the leading side.
                if selecting {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Done") {
                            setSelecting(false)
                        }
                        .accessibilityIdentifier("messages.inbox.done")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // Light-mode pass: one ••• menu. New chat / group / folder live in the
                    // bottom + orb beside the dock and in this menu's "New" section.
                    if selecting {
                        Menu {
                            Section {
                                Button { folderSheetIDs = Array(selectedIDs) } label: {
                                    Label("Move to Folder…", systemImage: "folder")
                                }
                                if app.messaging.capabilities.archive {
                                    Button { Task { await hideSelected() } } label: {
                                        Label("Hide", systemImage: "eye.slash")
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .disabled(selectedIDs.isEmpty)
                        .accessibilityLabel("Actions for selected chats")
                    } else {
                        // Chats polish: the shared grouped header toolbar (same pill
                        // and dividers as Home's [search | bell | messages]), with
                        // Search beside the ••• options.
                        ModulaHeaderActionGroup {
                            Button {
                                toggleInboxSearch()
                            } label: {
                                Image(systemName: "magnifyingglass")
                            }
                            .accessibilityLabel(inboxSearchVisible ? "Hide search" : "Search chats")
                            .accessibilityIdentifier("messages.inbox.search")
                            Menu {
                                inboxOptionsMenu
                            } label: {
                                Image(systemName: "ellipsis")
                            }
                            .accessibilityLabel("Inbox options")
                            .accessibilityIdentifier("messages.inbox.menu")
                        }
                    }
                }
            }
            // Round 61: select mode swaps the dock for a Read · Pin · Mute · Archive bar.
            .safeAreaInset(edge: .bottom) {
                if selecting {
                    InboxSelectionBar(
                        count: selectedIDs.count,
                        canMarkRead: app.messaging.capabilities.markRead,
                        canMute: app.messaging.capabilities.mute,
                        canArchive: app.messaging.capabilities.archive,
                        onRead: { Task { await markSelectedRead() } },
                        onPin: {
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
                                for id in selectedIDs { app.messaging.togglePin(id) }
                            }
                            setSelecting(false)
                        },
                        onMute: { muteSheetIDs = Array(selectedIDs) },
                        onArchive: {
                            if app.messaging.capabilities.archive { Task { await archiveSelected() } }
                            else { Task { await hideSelected() } }
                        }
                    )
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.25), value: selecting)
            .onChange(of: selecting) { _, value in hub?.selectingChats = value }
            .onDisappear { hub?.selectingChats = false }
            .onChange(of: hub?.focusInboxSearch ?? false) { _, focus in
                guard focus else { return }
                hub?.focusInboxSearch = false
                presentInboxSearch()
            }
    }

    private func inboxDialogs<Content: View>(_ content: Content) -> some View {
        content
            .sheet(item: Binding(
                get: { infoSheetID.map { IdentifiedIDList(ids: [$0]) } },
                set: { infoSheetID = $0?.ids.first }
            )) { wrapper in
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .full) {
                        if let id = wrapper.ids.first {
                            ChatInfoSheet(conversationID: id) { _ in
                                infoSheetID = nil
                                app.navigation.push(.messages(.conversation(id)))
                            }
                            .messageLinkInspector()
                        }
                    }
                    }
                .modulaSheetStyle()
            }
            .confirmationDialog(moreFor.map { app.messaging.title(for: $0) } ?? "Chat",
                                isPresented: Binding(get: { moreFor != nil }, set: { if !$0 { moreFor = nil } }),
                                titleVisibility: .visible, presenting: moreFor) { conversation in
                rowMoreActions(conversation)
            }
            .confirmationDialog("Leave this group?",
                                isPresented: Binding(get: { leaveConfirm != nil }, set: { if !$0 { leaveConfirm = nil } }),
                                titleVisibility: .visible, presenting: leaveConfirm) { conversation in
                Button("Leave Group", role: .destructive) {
                    Task { _ = await app.messaging.leaveGroup(conversation.id) }
                }
            } message: { _ in
                Text("You'll stop getting messages from this group.")
            }
            .task {
                // Find 181a: a chat encrypted since its global hits loaded
                // loses them on return to the inbox, not only on re-search.
                app.messaging.pruneEncryptedHistoryHits()
                #if DEBUG
                if MessagingDebugFixture.isEnabled {
                    if app.messaging.conversations.isEmpty {
                        app.messaging.installDebugInbox(MessagingDebugFixture.inbox())
                        for id in ["fx-crew", "fx-sophia"] where !app.messaging.isPinned(id) { app.messaging.togglePin(id) }
                    }
                    return
                }
                #endif
                await app.messaging.loadInboxIfNeeded()
                await app.messaging.loadRequestsIfNeeded()
                await app.messaging.probeCapabilities()
                await app.messaging.expireTimedMutesIfNeeded()
                await app.messaging.loadFolders()
                await app.messaging.prefetchInboxThreads(app.messaging.visibleConversations.map(\.id))
            }
            .sheet(isPresented: $managingFolders) {
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .form) {
                        ManageChatFoldersSheet()
                    }
                }
                .modulaSheetStyle()
            }
            .background { inboxKeyboardShortcuts }
            .task(id: app.messaging.conversationQuery) {
                guard app.messaging.capabilities.historySearch else { return }
                try? await Task.sleep(for: .milliseconds(280))
                guard !Task.isCancelled else { return }
                await app.messaging.searchHistory(app.messaging.conversationQuery)
            }
            // Socket live: message/conversation events drive inbox refreshes, so this is
            // only a 30 s safety net. Disconnected: the 20 s poll is the fallback that
            // keeps rows, unread counts and requests current.
            .task(id: "messages.inbox.poll") {
                #if DEBUG
                if MessagingDebugFixture.isEnabled { return }
                #endif
                while !Task.isCancelled {
                    let interval: Duration = app.messaging.realtimeConnected ? .seconds(30) : .seconds(20)
                    try? await Task.sleep(for: interval)
                    guard !Task.isCancelled else { return }
                    await app.messaging.pollInbox()
                }
            }
    }

    private func inboxPresentations<Content: View>(_ content: Content) -> some View {
        content
            // No .refreshable here: the system spinner and pull-to-search
            // fought over the same pull. Find 387 grades that pull by
            // depth instead (shallow refresh, deep search, one action on
            // release); the inbox also re-polls every 20-30 s.
            .sheet(isPresented: $showCompose) {
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .full) {
                        NavigationStack { NewConversationView(presentedAsSheet: true) }
                    }
                }
                .modulaSheetStyle()
            }
            .sheet(isPresented: $showNewGroup) {
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .full) {
                        NavigationStack { NewGroupView(presentedAsSheet: true) }
                    }
                }
                .modulaSheetStyle()
            }
            .sheet(item: Binding(
                get: { folderSheetIDs.map { IdentifiedIDList(ids: $0) } },
                set: { folderSheetIDs = $0?.ids }
            )) { wrapper in
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .form) {
                        MoveToFolderSheet(ids: wrapper.ids)
                    }
                    }
                .modulaSheetStyle()
            }
            .sheet(item: Binding(
                get: { muteSheetIDs.map { IdentifiedIDList(ids: $0) } },
                set: { muteSheetIDs = $0?.ids }
            )) { wrapper in
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .form) {
                        TimedMuteSheet(ids: wrapper.ids)
                    }
                    }
                .modulaSheetStyle()
            }
            .sheet(item: $inboxDestination) { destination in
                NavigationStack {
                    Group {
                        switch destination {
                        case .archived:
                            ArchivedChatsView { convo in
                                inboxDestination = nil
                                open(convo)
                            }
                        case .hidden:
                            HiddenChatsView { convo in
                                inboxDestination = nil
                                open(convo)
                            }
                        case .folder(let name):
                            FolderChatsView(name: name) { convo in
                                inboxDestination = nil
                                open(convo)
                            }
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { inboxDestination = nil }
                        }
                    }
                }
                .modulaSheetStyle()
            }
            .alert("Can't hide chats", isPresented: Binding(get: { hideNotice != nil }, set: { if !$0 { hideNotice = nil } })) {
                Button("OK", role: .cancel) { hideNotice = nil }
            } message: {
                Text(hideNotice ?? "")
            }
            .overlay(alignment: .bottom) { errorBanner }
            .accessibilityIdentifier("messages.inbox")
            .accessibilityValue(RouteSerializer.serialize(.messages(.inbox)))
    }

    /// Scope, search and filters scroll with the list (like Messages), so the large title
    /// collapses normally instead of starting half-faded under a tall pinned bar.
    private var showCircleInHeader: Bool {
        !circle.isEmpty && app.messaging.conversationQuery.isEmpty
    }

    private var circleBloomAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.44, dampingFraction: 0.80)
    }

    private func toggleCircle(_ expanded: Bool? = nil) {
        HapticEngine.shared.play(.selection)
        let next = expanded ?? !circleExpanded
        withAnimation(circleBloomAnimation) {
            circleExpanded = next
        }
    }

    private func header(matches: Int, visible: [Conversation], drafts: Set<ConversationID>) -> some View {
        ModulaGlassGroup(spacing: 12) {
            VStack(spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    inboxTitleMenu
                    Spacer(minLength: 8)
                    if showCircleInHeader {
                        if circleExpanded {
                            circleExpandedToggle
                                .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .trailing)))
                        } else {
                            circleCollapsedPill(onTap: { toggleCircle(true) })
                        }
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                // Visual only: the filter menu stays reachable to
                // VoiceOver, which scrolls it back into view.
                .opacity(titleCollapsed ? 0 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: titleCollapsed)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { largeTitleHeight = $0 }

                if circleExpanded && showCircleInHeader {
                    circleExpandedCard
                        .padding(.horizontal, ModulaLayout.contentInset)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .topTrailing)),
                            removal: .opacity.combined(with: .scale(scale: 0.94, anchor: .topTrailing))
                        ))
                }

                if inboxSearchVisible {
                    HStack(spacing: 10) {
                        MessagesGlassSearchField(text: Bindable(app.messaging).conversationQuery, prompt: "Find a conversation", focusTick: searchFocusTick)
                        Button("Cancel") { dismissInboxSearch() }
                            .font(.body)
                            .accessibilityIdentifier("messages.inbox.search.cancel")
                    }
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                }
            searchScopeCaption(matches: matches)
            if showFilterChips || serverFolderID != nil { filterRow(all: visible, drafts: drafts) }
            if !app.messaging.conversationQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                searchKindRow
            }
            // A single folder used to float as a lonely "Hello" chip; one folder lives in the
            // title menu, and the rail only appears when there are two or more.
            if app.messaging.folderNames.count >= 2, !app.messaging.capabilities.features4.chatFolders {
                folderRow
            }
            }
            .padding(.bottom, 6)
        }
    }

    /// Big "Chats" title + glass ▾ menu (filters, places, tools), like X's but fuller. The current
    /// filter shows beside the title, so the chip row can stay off.
    private var inboxTitleMenu: some View {
        let folderName = serverFolderID.flatMap { id in app.messaging.serverFolders.first { $0.id == id }?.name }
        let current = folderName ?? filter.title
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            // Chats polish: the "Chats" title itself is the filter dropdown; the
            // separate "All" pill is gone. When filtered, the active filter
            // name sits beside the title.
            Menu {
                // Round 61: four filters up front, the rest one level down, then places.
                Section {
                    titleFilterButton(.all)
                    titleFilterButton(.unread)
                    titleFilterButton(.favourites)
                    if app.messaging.capabilities.groups || filter == .groups { titleFilterButton(.groups) }
                    Menu("More Filters", systemImage: "line.3.horizontal.decrease") {
                        // Round 49: "Needs reply" is reachable from the menu too (not only as a chip when it has a count).
                        titleFilterButton(.needsReply)
                        titleFilterButton(.direct)
                        if app.messaging.capabilities.mute { titleFilterButton(.muted) }
                        titleFilterButton(.drafts)
                    }
                }
                Section {
                    Button { inboxDestination = .archived } label: {
                        Label("Archived", systemImage: "archivebox")
                    }
                    Button { Task { await openHidden() } } label: {
                        Label("Hidden", systemImage: "eye.slash")
                    }
                    Button { openRequests() } label: {
                        Label("Requests", systemImage: "tray.and.arrow.down")
                    }
                    if !app.messaging.folderNames.isEmpty, !app.messaging.capabilities.features4.chatFolders {
                        ForEach(app.messaging.folderNames, id: \.self) { name in
                            Button { inboxDestination = .folder(name) } label: {
                                Label(name, systemImage: "folder")
                            }
                        }
                    }
                }
                // Find 387: the graded pull's two actions as plain taps,
                // so the gesture is never the only route to either.
                Section {
                    Button { refreshInbox() } label: {
                        Label("Refresh chats", systemImage: "arrow.clockwise")
                    }
                    .disabled(pullRefreshing)
                    Button { presentInboxSearch() } label: {
                        Label("Search chats", systemImage: "magnifyingglass")
                    }
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Chats")
                        .font(.largeTitle.weight(.bold))
                        .fixedSize()
                    if serverFolderID != nil || filter != .all {
                        Text(current)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                            .transition(.opacity)
                    }
                    Image(systemName: "chevron.down")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityLabel("Chats filter: \(current)")
            .accessibilityHint("Opens filters and places")
            .accessibilityIdentifier("messages.inbox.titleMenu")
            Spacer(minLength: 0)
        }
        .sheet(isPresented: $showsModulaNumber) { ModulaNumberSheet() }
        .sheet(isPresented: $showsQuickReactions) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    QuickReactionsEditor()
                }
            }
            .modulaSheetStyle()
        }
    }

    private func titleFilterButton(_ item: InboxFilter) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
                serverFolderID = nil
                filter = item
            }
            HapticEngine.shared.play(.selection)
        } label: {
            if filter == item && serverFolderID == nil {
                Label(item.title, systemImage: "checkmark")
            } else {
                Label(item.title, systemImage: item.symbol)
            }
        }
    }

    private var searchKindRow: some View {
        ModulaSegmentedControl("Search in", selection: $searchKind, options: InboxSearchKind.allCases, compact: true) { $0.title }
            .padding(.horizontal, ModulaLayout.contentInset)
            .accessibilityIdentifier("messages.inbox.searchKind")
    }

    private var folderRow: some View {
        // Device-local folders (older servers). These used to render as a thumb-less segmented
        // control: one folder became a full-width "Hello" bar that looked like a stray chat row.
        // Now: small labelled glass folder chips, leading-aligned, that open the folder.
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(app.messaging.folderNames, id: \.self) { name in
                    Button {
                        inboxDestination = .folder(name)
                        HapticEngine.shared.play(.navigation)
                    } label: {
                        Label(name, systemImage: "folder")
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .contentShape(Capsule())
                    }
                    // C1: folder chips press like the composer accessory chips.
                    .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
                    .modulaGlass(in: Capsule(), interactive: true)
                    .accessibilityLabel("Folder \(name)")
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
        }
        .modulaHorizontalRail()
        .accessibilityIdentifier("messages.inbox.folders")
    }

    /// Roadmap #07: say exactly what a search covered, so a partial local search is never
    /// mistaken for a full account-history search.
    @ViewBuilder
    private func searchScopeCaption(matches: Int) -> some View {
        let query = app.messaging.conversationQuery.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            let loaded = app.messaging.conversations.count
            let found = matches == 1 ? "1 match" : "\(matches) matches"
            let scope = loaded == 1 ? "1 loaded conversation" : "\(loaded) loaded conversations"
            Label {
                Text(app.messaging.capabilities.historySearch
                    ? "\(found) locally · also searching your full history"
                    : "\(found) · searched \(scope) on this device: names, nicknames, handles and latest messages")
            } icon: {
                Image(systemName: "iphone")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, ModulaLayout.contentInset + 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("messages.search.scope")
        }
    }

    /// Compact Liquid Glass pill with overlapping circle avatars (adapted from liquid-glass-chat-ui).
    /// Morphs elastically into circleExpandedCard via shared ModulaGlassGroup + circleNamespace.
    private func circleCollapsedPill(onTap: @escaping () -> Void, pinned: Bool = false) -> some View {
        let value = InboxCircle.compute(app.messaging.conversations)
        let shown = Array(circle.prefix(4))
        return Button(action: onTap) {
            HStack(spacing: 6) {
                HStack(spacing: -10) {
                    ForEach(Array(shown.enumerated()), id: \.element.0) { idx, item in
                        let unread = value.unread.contains(item.0)
                        ModulaAvatar(initials: item.1.initials, url: item.1.avatarURL, size: 30)
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        unread ? app.appearance.liveAccent : Color(uiColor: .systemBackground).opacity(0.9),
                                        lineWidth: unread ? 1.8 : 1.5
                                    )
                            )
                            .overlay(alignment: .topTrailing) {
                                if unread {
                                    Circle().fill(app.appearance.liveAccent)
                                        .frame(width: 8, height: 8)
                                        .overlay(Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 1.3))
                                }
                            }
                            .matchedGeometryEffect(
                                id: pinned ? "chats.circle.pinned.\(item.0)" : "chats.circle.avatar.\(item.0)",
                                in: circleNamespace
                            )
                            .zIndex(Double(shown.count - idx))
                    }
                }
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 2)
            }
            .padding(.leading, 5)
            .padding(.trailing, 8)
            .padding(.vertical, 5)
            .modulaGlass(in: Capsule(), interactive: true, specular: true)
            .modulaGlassID(pinned ? "chats.circle.pinned.glass" : "chats.circle.glass", in: circleNamespace)
        }
        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
        .accessibilityLabel("Expand your circle, \(circle.count) people")
        .accessibilityIdentifier(pinned ? "messages.circle.pill.pinned" : "messages.circle.pill")
    }

    /// Subtle header collapse control shown beside "Chats" while the circle glass card is expanded.
    private var circleExpandedToggle: some View {
        Button {
            toggleCircle(false)
        } label: {
            HStack(spacing: 5) {
                Text("Your circle")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.up")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
        .accessibilityLabel("Collapse your circle")
        .accessibilityIdentifier("messages.circle.collapse")
    }

    /// Full-width Liquid Glass card that the compact pill elastically morphs into on tap.
    private var circleExpandedCard: some View {
        let value = InboxCircle.compute(app.messaging.conversations)
        let cardShape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                ForEach(circle, id: \.0) { item in
                    let unread = value.unread.contains(item.0)
                    Button {
                        if let convo = app.messaging.conversations.first(where: { $0.id == item.0 }) { open(convo) }
                    } label: {
                        VStack(spacing: 7) {
                            ZStack {
                                Circle()
                                    .strokeBorder(
                                        unread ? app.appearance.liveAccent.opacity(0.85) : Color.primary.opacity(0.12),
                                        lineWidth: unread ? 2.0 : 1.0
                                    )
                                    .frame(width: 68, height: 68)
                                ModulaAvatar(initials: item.1.initials, url: item.1.avatarURL, size: 60)
                                    .matchedGeometryEffect(id: "chats.circle.avatar.\(item.0)", in: circleNamespace)
                                    .overlay(alignment: .topTrailing) {
                                        if unread {
                                            Circle().fill(app.appearance.liveAccent)
                                                .frame(width: 12, height: 12)
                                                .overlay(Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 2))
                                        }
                                    }
                            }
                            Text(item.1.displayName.split(separator: " ").first.map(String.init) ?? item.1.displayName)
                                .font(.caption.weight(unread ? .semibold : .medium))
                                .foregroundStyle(unread ? .primary : .secondary)
                                .lineLimit(1)
                                .frame(width: 68)
                        }
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
                    .accessibilityLabel(unread ? "Chat with \(item.1.displayName), unread" : "Chat with \(item.1.displayName)")
                    .accessibilityIdentifier("messages.circle.member.\(item.0)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .modulaGlass(in: cardShape, interactive: false, specular: true)
        .modulaGlassID("chats.circle.glass", in: circleNamespace)
        .accessibilityIdentifier("messages.circle.expanded")
    }

    /// When scrolled past the large title, keep the compact overlapping-avatar glass pill
    /// cleanly accessible under the collapsed nav bar without clipping.
    private func scrolledCircleInset(proxy: ScrollViewProxy) -> some View {
        HStack {
            Spacer(minLength: 0)
            circleCollapsedPill(onTap: {
                HapticEngine.shared.play(.selection)
                withAnimation(circleBloomAnimation) {
                    proxy.scrollTo(Self.topRowID, anchor: .top)
                    circleExpanded = true
                }
            }, pinned: true)
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
        .padding(.bottom, 6)
        .background(
            LinearGradient(
                colors: [Color(uiColor: .systemBackground).opacity(0.88),
                         Color(uiColor: .systemBackground).opacity(0.0)],
                startPoint: .top, endPoint: .bottom
            )
            .allowsHitTesting(false)
        )
    }

    /// Hardware keyboard, from the one registry (find 247): ⌘N new
    /// message, ⌥⌘1–4 filters (⌘1… stays the tabs, here too), ⇧⌘A
    /// select. This view's onAppear registers the Chats claim on ⌘N
    /// and its onDisappear removes it.
    private var inboxKeyboardShortcuts: some View {
        Group {
            Button(ModulaShortcutRegistry.newMessage.title) { showCompose = true }
                .modulaShortcut(ModulaShortcutRegistry.newMessage)
            ForEach(Array(InboxFilter.allCases.prefix(4).enumerated()), id: \.offset) { index, item in
                if let entry = ModulaShortcutRegistry.inboxFilter(index: index, title: item.title) {
                    Button(entry.title) { filterRaw = item.rawValue }
                        .modulaShortcut(entry)
                }
            }
            Button(selecting ? "Done" : "Select") {
                selecting.toggle()
                if !selecting { selectedIDs = [] }
            }
            .modulaShortcut(ModulaShortcutRegistry.inboxSelect)
        }
        .modulaKeyboardContext(.chatsInbox)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    /// Chats with an unsent draft (kept on this device and mirrored live into each row's preview).
    private var draftIDs: Set<ConversationID> {
        Set(app.messaging.drafts.compactMap { $0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0.key })
    }

    /// Inbox filters + synced chat folders in ONE shared segmented control (scrolls past 5, keeps the
    /// selection in view). Picking a folder resets the filter to All and vice versa.
    private func filterRow(all: [Conversation], drafts: Set<ConversationID>) -> some View {
        let viewerID = app.auth.account?.accountId
        let unread = all.reduce(0) { $0 + ($1.isUnread ? 1 : 0) }
        let needsReply = all.reduce(0) { $0 + (InboxFilter.needsReply.matches($1, viewerID: viewerID) ? 1 : 0) }
        // Groups chip only when the server offers groups (or the user is already on it).
        var filters: [InboxFilter] = InboxFilter.allCases.filter { $0 != .groups || app.messaging.capabilities.groups || filter == .groups }
        if needsReply > 0 || filter == .needsReply { filters.append(.needsReply) }
        let draftCount = drafts.count
        if draftCount > 0 || filter == .drafts { filters.append(.drafts) }
        let folders = app.messaging.capabilities.features4.chatFolders ? app.messaging.serverFolders : []
        var segments: [ModulaSegmentedControl<String>.Segment] = filters.map { item in
            .init(id: "filter:\(item.rawValue)", title: item.title,
                  badgeCount: item == .unread ? unread : (item == .needsReply ? needsReply : (item == .drafts ? draftCount : nil)))
        }
        segments += folders.map { .init(id: "folder:\($0.id)", title: [$0.emoji, $0.name].compactMap { $0 }.joined(separator: " ")) }
        let selection = Binding<String>(
            get: { serverFolderID.map { "folder:\($0)" } ?? "filter:\(filter.rawValue)" },
            set: { value in
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
                    if value.hasPrefix("folder:") {
                        serverFolderID = String(value.dropFirst(7))
                        filter = .all
                    } else {
                        serverFolderID = nil
                        filter = InboxFilter(rawValue: String(value.dropFirst(7))) ?? .all
                    }
                }
            }
        )
        return HStack(spacing: 8) {
            ModulaSegmentedControl(segments: segments, selection: selection, accessibilityLabel: "Inbox filter",
                                   identifier: { id in
                                       id.hasPrefix("folder:") ? "messages.folder.\(id.dropFirst(7))" : "messages.filter.\(id.dropFirst(7))"
                                   })
            if app.messaging.capabilities.features4.chatFolders {
                Button { managingFolders = true } label: {
                    Image(systemName: folders.isEmpty ? "folder.badge.plus" : "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(ModulaSecondaryButtonStyle(shape: .circle))
                .accessibilityLabel(folders.isEmpty ? "New folder" : "Manage folders")
                .accessibilityIdentifier("messages.folders.manage")
            }
        }
        .padding(.horizontal, ModulaLayout.contentInset)
    }

    /// Members of the selected server folder (nil when no folder chip is on, or the folder vanished).
    private var folderMembers: Set<ConversationID>? {
        guard app.messaging.capabilities.features4.chatFolders, let id = serverFolderID,
              let folder = app.messaging.serverFolders.first(where: { $0.id == id }) else { return nil }
        return Set(folder.conversationIDs)
    }

    @ViewBuilder
    private var content: some View {
        let viewerID = app.auth.account?.accountId
        let folderMembers = self.folderMembers
        let pinned = Set(app.messaging.pinnedIDs)
        let drafts = draftIDs
        // Speed: the sorted/pinned inbox is built once per render (the filter chips used to rebuild it).
        let visible = app.messaging.visibleConversations
        let items = visible.filter { conversation in
            filter.matches(conversation, viewerID: viewerID, pinned: pinned, drafts: drafts)
            && (folderMembers.map { $0.contains(conversation.id) } ?? true)
            && (searchKind == .all || searchKind.matches(conversation, query: app.messaging.conversationQuery, starredIDs: app.messaging.starredIDs, messages: app.messaging.messages(for: conversation.id)))
        }
        let searching = !app.messaging.conversationQuery.trimmingCharacters(in: .whitespaces).isEmpty
        let showHistoryBlock = searching && app.messaging.capabilities.historySearch
            && (app.messaging.historyState == .loading || !app.messaging.historyHits.isEmpty
                || app.messaging.historySearchCanSearchOlder || {
                if case .failed = app.messaging.historyState { return true }
                return false
            }())
        // C1: skeleton / empty ↔ list crossfades instead of popping when the inbox loads.
        Group {
        if items.isEmpty && !showHistoryBlock {
            VStack(spacing: 0) {
                header(matches: items.count, visible: visible, drafts: drafts)
                emptyState(searching: searching)
                    .frame(maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            // Nothing scrolls here, so a collapse left over from
            // the list must not keep the only title invisible.
            .onAppear { titleCollapsed = false }
            .transition(.opacity)
        } else {
            ScrollViewReader { proxy in
            List {
                header(matches: items.count, visible: visible, drafts: drafts)
                    .id(Self.topRowID)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                if showHistoryBlock {
                    historyHitsSection
                }
                if !app.messaging.requests.isEmpty, filter == .all, !searching {
                    requestsEntry
                }
                let pinnedCount = (filter == .all && !searching && !selecting)
                    ? items.prefix(while: { pinned.contains($0.id) }).count : 0
                if pinnedCount > 0 {
                    InboxSectionHeader(title: "Pinned", symbol: "pin.fill", count: pinnedCount)
                    if pinnedAsGrid {
                        // Round 15: pinned chats as big avatars (Settings › Chats › Inbox).
                        MessagesPinnedGrid(
                            conversations: Array(items.prefix(pinnedCount)),
                            onOpen: { open($0) },
                            onUnpin: { conversation in
                                withAnimation(reduceMotion ? nil : .snappy) { app.messaging.togglePin(conversation.id) }
                            }
                        )
                        .listRowInsets(EdgeInsets(top: 4, leading: ModulaLayout.contentInset, bottom: 4, trailing: ModulaLayout.contentInset))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    } else {
                        ForEach(items.prefix(pinnedCount)) { inboxRow($0, lastID: items.last?.id) }
                    }
                    if items.count > pinnedCount {
                        InboxSectionHeader(title: "Chats", symbol: "bubble.left.and.bubble.right.fill", count: items.count - pinnedCount)
                    }
                    ForEach(items.dropFirst(pinnedCount)) { inboxRow($0, lastID: items.last?.id) }
                } else {
                    ForEach(items) { inboxRow($0, lastID: items.last?.id) }
                }
                if filter == .all, !searching, !selecting {
                    inboxLibraryRows
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .modulaSoftScrollEdge()
            .scrollDismissesKeyboard(.interactively)
            .contentMargins(.bottom, CommunicationDock.barClearance, for: .scrollContent)
            // Zone output: only flips state when the measured title
            // fully crosses, not per frame, and the holding band
            // keeps whichever title is up.
            .onScrollGeometryChange(for: InboxTitleCollapse.self) { geo in
                InboxTitleCollapse.resolve(scrolled: geo.contentOffset.y + geo.contentInsets.top,
                                           titleHeight: largeTitleHeight)
            } action: { _, zone in
                switch zone {
                case .collapsed:
                    titleCollapsed = true
                    if circleExpanded {
                        withAnimation(circleBloomAnimation) {
                            circleExpanded = false
                        }
                    }
                case .expanded:
                    titleCollapsed = false
                case .holding: break
                }
            }
            // Find 387: depth grades the stage, release commits exactly
            // one action. Stage, not pixels, so state flips twice a pull
            // at most; a tick marks each stage the finger reaches.
            .onScrollGeometryChange(for: InboxPullStage.self) { geo in
                InboxPullStage.resolve(pull: -(geo.contentOffset.y + geo.contentInsets.top),
                                       pullToSearch: pullToSearch)
            } action: { _, stage in
                guard pullInteracting, !pullRefreshing, stage != pullStage else { return }
                pullStage = stage
                if stage != .none { HapticEngine.shared.play(.selection) }
            }
            .onScrollPhaseChange { _, phase in
                let touching = phase == .interacting || phase == .tracking
                if touching {
                    pullInteracting = true
                } else if pullInteracting {
                    pullInteracting = false
                    commitInboxPull()
                }
            }
            .overlay(alignment: .top) { inboxPullIndicator }
            // Round 61: tapping Chats in the dock again scrolls to the top, or (already at the
            // top) jumps to the first unread chat.
            .onChange(of: hub?.inboxReselectTick ?? 0) { _, _ in
                HapticEngine.shared.play(.selection)
                let target: AnyHashable = InboxReselect.target(scrolled: titleCollapsed,
                                                               firstUnread: items.first(where: { $0.isUnread || MessagingExtras.shared.isMarkedUnread($0.id) })?.id,
                                                               top: Self.topRowID)
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.35)) { proxy.scrollTo(target, anchor: .top) }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: filter)
            // Round 61: pinning, archiving and new messages move rows with a short spring.
            .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: items.map(\.id))
            .onChange(of: inboxScrollTopTick) { _, _ in
                withAnimation(circleBloomAnimation) { proxy.scrollTo(Self.topRowID, anchor: .top) }
            }
            }
            .transition(.opacity)
        }
        }
        .animation(.easeOut(duration: reduceMotion ? 0.1 : 0.2), value: items.isEmpty)
    }

    static let topRowID = "messages.inbox.top"

    /// Find 387: the stage named before release, then honest progress
    /// while the real inbox poll runs. Never takes touches.
    @ViewBuilder
    private var inboxPullIndicator: some View {
        Group {
            // Refreshing itself is the island's (2026-12-16); only the
            // stage the finger is choosing is drawn here.
            if !pullRefreshing, let title = pullStage.releaseTitle {
                Label(title, systemImage: pullStage.symbol)
                    .contentTransition(ModulaEffectGate.reduceMotion(reduceMotion) ? .identity : .symbolEffect(.replace))
            }
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 12)
        .frame(minHeight: 36)
        .modulaGlass(in: Capsule(), interactive: false)
        .padding(.top, 8)
        .opacity(!pullRefreshing && pullStage != .none ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: pullStage)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The search field shows while presented, and whenever a query is still
    /// active so a filtered list is never left without its visible search.
    private var inboxSearchVisible: Bool {
        isSearchPresented || !app.messaging.conversationQuery.isEmpty
    }

    private var searchRevealAnimation: Animation? {
        reduceMotion ? nil : .snappy(duration: 0.28)
    }

    /// Reveals the "Find a conversation" field and focuses it. The field focuses
    /// on a change of searchFocusTick, so the tick is bumped just after the
    /// field has been inserted.
    private func presentInboxSearch() {
        let wasVisible = inboxSearchVisible
        withAnimation(searchRevealAnimation) { isSearchPresented = true }
        Task { @MainActor in
            if !wasVisible { try? await Task.sleep(for: .milliseconds(60)) }
            searchFocusTick &+= 1
        }
    }

    private func dismissInboxSearch() {
        withAnimation(searchRevealAnimation) {
            app.messaging.conversationQuery = ""
            isSearchPresented = false
        }
    }

    private func toggleInboxSearch() {
        HapticEngine.shared.play(.navigation)
        if inboxSearchVisible { dismissInboxSearch() } else { presentInboxSearch() }
    }

    private func commitInboxPull() {
        let stage = pullStage
        pullStage = .none
        switch stage {
        case .none:
            break
        case .refresh:
            refreshInbox()
        case .search:
            HapticEngine.shared.play(.navigation)
            presentInboxSearch()
        }
    }

    private func refreshInbox() {
        guard !pullRefreshing else { return }
        pullRefreshing = true
        Task {
            await ModulaToastCenter.shared.runRefresh(id: "refresh.chats", title: "Refreshing chats") {
                await app.messaging.pollInbox()
            }
            pullRefreshing = false
        }
    }

    @ViewBuilder
    private func inboxRow(_ conversation: Conversation, lastID: ConversationID?) -> some View {
                    Button {
                        if selecting {
                            if selectedIDs.contains(conversation.id) { selectedIDs.remove(conversation.id) }
                            else { selectedIDs.insert(conversation.id) }
                        } else {
                            open(conversation)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            if selecting {
                                Image(systemName: selectedIDs.contains(conversation.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .contentTransition(ModulaEffectGate.reduceMotion(reduceMotion) ? .identity : .symbolEffect(.replace))
                                    .foregroundStyle(selectedIDs.contains(conversation.id) ? Color.primary : Color.secondary)
                                    .accessibilityHidden(true)
                            }
                            // Speed: a new message in one chat re-renders that row only — the others
                            // compare equal (same conversation value, pin and draft) and skip their body.
                            let viewerID = app.auth.account?.accountId
                            let pinned = app.messaging.isPinned(conversation.id)
                            let draft = app.messaging.draftPreview(for: conversation.id)
                            ModulaEquatableRow(key: InboxRowKey(conversation: conversation, viewerID: viewerID, pinned: pinned, draft: draft, selecting: selecting)) {
                                ConversationRow(conversation: conversation, viewerID: viewerID, pinned: pinned, draft: draft, affiliationNavigationEnabled: !selecting)
                            }
                            .equatable()
                                // Long-press lifts exactly this row (not a detached slab below it).
                                .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                    }
                    // Round 61: a soft press-in on every row (no extra haptic; opening plays one).
                    .buttonStyle(ModulaPressStyle(scale: 0.985, haptic: nil))
                    .listRowInsets(EdgeInsets(top: 4, leading: ModulaLayout.contentInset, bottom: 4, trailing: ModulaLayout.contentInset))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .swipeActions(edge: .leading, allowsFullSwipe: true) { leadingSwipe(conversation) }
                    .swipeActions(edge: .trailing, allowsFullSwipe: InboxSwipeAction(rawValue: trailingSwipeRaw) != nil || app.messaging.capabilities.archive) { trailingSwipe(conversation) }
                    // Round 61: Messenger-style long-press: a live preview card of the chat above a short menu.
                    .contextMenu {
                        contextMenu(conversation)
                    } preview: {
                        // Crash fix (30 Nov 19:09 log): context-menu previews render in their own
                        // hosting view without the app's environment objects; the card (and its
                        // ConversationAvatar / ModulaEmptyState) read AppEnvironment, so pass it in.
                        InboxChatPreviewCard(conversation: conversation, viewerID: app.auth.account?.accountId)
                            .environment(app)
                    }
                    .onAppear {
                        if conversation.id == lastID {
                            Task { await app.messaging.loadMoreConversations() }
                        }
                    }
    }

    @ViewBuilder
    private var historyHitsSection: some View {
        Section {
            if app.messaging.historyState == .loading && app.messaging.historyHits.isEmpty {
                ProgressView("Searching your history")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowBackground(Color.clear)
            }
            ForEach(app.messaging.historyHits) { hit in
                Button {
                    app.navigation.push(.messages(.conversation(hit.conversationID)))
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(hit.title).font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(MessageTimeline.label(for: hit.sentAt)).font(.caption2).foregroundStyle(.secondary)
                        }
                        Text(hit.kind == .voice && hit.snippet.isEmpty ? "Voice note" : hit.snippet)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .onAppear {
                    if hit.id == app.messaging.historyHits.last?.id {
                        Task { await app.messaging.loadMoreHistory() }
                    }
                }
            }
            if app.messaging.historySearchCanSearchOlder {
                // Find 181a B1: the bounded batch stopped with older pages
                // left (or normal paging has more). Say so and offer the
                // next batch explicitly — an empty filtered page has no
                // last hit whose appearance could trigger paging.
                VStack(alignment: .leading, spacing: 4) {
                    Text("Older messages have not been searched yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Search older messages") {
                        Task { await app.messaging.loadMoreHistory() }
                    }
                }
                .padding(.vertical, 4)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("messages.inbox.history.older")
            }
        } header: {
            Text("From your history")
        }
        .accessibilityIdentifier("messages.inbox.history")
    }

    @ViewBuilder
    private func emptyState(searching: Bool) -> some View {
        switch app.messaging.conversationState {
        case .loading:
            MessagesSkeletonList(label: "Loading conversations")
        case .failed(let message):
            MessagesFriendlyEmpty(scope: .inbox, retryMessage: message) {
                await app.messaging.refreshInbox()
            }
        case _ where searching || filter != .all:
            ModulaEmptyState(
                title: searching ? "No matching chats"
                    : filter == .unread ? "You're all caught up"
                    : filter == .needsReply ? "Nobody's waiting on you"
                    : filter == .favourites ? "Pin a chat to make it a favourite"
                    : (filter == .groups && app.messaging.capabilities.groups) ? "No groups yet"
                    : "Group chats are coming soon",
                message: searching ? (app.messaging.capabilities.historySearch
                    ? "Looking through chats on this device, and your full history when the server has it."
                    : "Search looks through the chats loaded on this device.")
                    : (filter == .groups && app.messaging.capabilities.groups)
                    ? "Start a group with people you already chat with."
                    : "Nothing here right now.",
                symbol: searching ? "magnifyingglass" : (filter == .groups ? "person.3" : "sparkles")
            )
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, 40)
            if !searching, filter == .groups, app.messaging.capabilities.groups {
                Button {
                    showNewGroup = true
                    HapticEngine.shared.play(.navigation)
                } label: {
                    Label("New group", systemImage: "person.3")
                        .font(.body.weight(.semibold))
                        .padding(.horizontal, 22).frame(height: 44)
                }
                .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
                .modulaPrimaryCTA()
                .padding(.top, 8)
                .accessibilityIdentifier("messages.empty.newGroup")
            }
        default:
            MessagesFriendlyEmpty(scope: .inbox)
        }
    }

    @ViewBuilder
    private func contextMenu(_ conversation: Conversation) -> some View {
        // Round 61: was a flat list of 12. Now: Open, three primary actions in one row, three
        // sub-menus (Move, Copy, More) and the destructive Leave for groups.
        Button("Open Chat", systemImage: "bubble.left.and.bubble.right") { open(conversation) }
        // #675: the sighted route to the page from a one-to-one row —
        // a real menu row, never a Button nested in the row Button,
        // and never in selection mode.
        if !selecting, conversation.kind != .group, conversation.participants.count == 1,
           let other = conversation.participants.first,
           let affiliation = AffiliationBadgeModel(other.affiliations) {
            Button(affiliation.actionTitle, systemImage: "building.2") {
                app.navigation.open(.profile(affiliation.destinationHandle, .overview))
                HapticEngine.shared.play(.navigation)
            }
        }
        ControlGroup {
            Button(app.messaging.isPinned(conversation.id) ? "Unpin" : "Pin",
                   systemImage: app.messaging.isPinned(conversation.id) ? "pin.slash" : "pin") { togglePin(conversation) }
            if app.messaging.capabilities.mute {
                Button(conversation.isMuted ? "Unmute" : "Mute", systemImage: conversation.isMuted ? "bell" : "bell.slash") {
                    HapticEngine.shared.play(.selection)
                    if conversation.isMuted { Task { await app.messaging.unmuteNow(conversation.id) } }
                    else { muteSheetIDs = [conversation.id] }
                }
            }
            readToggleButton(conversation)
        }
        Menu("Move", systemImage: "folder") {
            if app.messaging.capabilities.archive, !app.messaging.isArchived(conversation.id) {
                Button("Archive", systemImage: "archivebox") { archiveWithUndo(conversation) }
            }
            Button(app.messaging.isHidden(conversation.id) ? "Unhide" : "Hide", systemImage: app.messaging.isHidden(conversation.id) ? "eye" : "eye.slash") {
                if app.messaging.isHidden(conversation.id) {
                    Task { await app.messaging.unhide(conversation.id) }
                } else {
                    Task { await hideSelected(ids: [conversation.id]) }
                }
            }
            Button("Move to Folder…", systemImage: "folder.badge.plus") { folderSheetIDs = [conversation.id] }
            if app.messaging.capabilities.features4.chatFolders, !app.messaging.serverFolders.isEmpty {
                Menu("Folders", systemImage: "folder") {
                    ForEach(app.messaging.serverFolders) { folder in
                        let inside = folder.conversationIDs.contains(conversation.id)
                        Button {
                            let ids = inside ? folder.conversationIDs.filter { $0 != conversation.id } : folder.conversationIDs + [conversation.id]
                            let generation = app.messaging.accountGeneration
                            Task { await app.messaging.setFolderChats(folder, ids, generation: generation) }
                        } label: {
                            Label(folder.name, systemImage: inside ? "checkmark" : "folder")
                        }
                    }
                }
            }
        }
        Menu("Copy", systemImage: "doc.on.doc") {
            Button("Name", systemImage: "textformat") {
                UIPasteboard.general.string = conversation.title
                HapticEngine.shared.play(.confirmation)
            }
            if conversation.participants.count == 1, let handle = conversation.participants.first?.handle, !handle.isEmpty {
                Button("@\(handle.hasPrefix("@") ? String(handle.dropFirst()) : handle)", systemImage: "at") {
                    UIPasteboard.general.string = handle.hasPrefix("@") ? handle : "@\(handle)"
                    HapticEngine.shared.play(.confirmation)
                }
            }
            if let raw = conversation.lastMessage?.body,
               !ModulaSelectableBody.message(raw).isEmpty {
                Button("Last Message", systemImage: "text.bubble") {
                    // Find 607: the body alone, never its quote block
                    // or a raw sticker token.
                    UIPasteboard.general.string = ModulaSelectableBody.message(raw)
                    HapticEngine.shared.play(.confirmation)
                }
            }
        }
        Menu("More", systemImage: "ellipsis.circle") {
            if conversation.kind == .direct, let person = conversation.participants.first {
                Button("View Identity", systemImage: "person.crop.circle") { app.navigation.push(.profile(person.routeID, .overview)) }
            }
            Button("Chat Settings", systemImage: "slider.horizontal.3") { infoSheetID = conversation.id }
            Button("Select", systemImage: "checkmark.circle") {
                setSelecting(true)
                selectedIDs = [conversation.id]
            }
            if !app.messaging.capabilities.features4.notificationLevels.isEmpty {
                Menu("Notifications", systemImage: "bell.badge") {
                    ForEach(app.messaging.capabilities.features4.notificationLevels, id: \.self) { level in
                        Button {
                            Task { await app.messaging.setNotificationLevel(conversation.id, level: level) }
                        } label: {
                            Label(MessagingNotificationLevel.title(level),
                                  systemImage: (conversation.notificationLevel ?? "all") == level ? "checkmark" : MessagingNotificationLevel.icon(level))
                        }
                    }
                }
            }
            if app.messaging.capabilities.features4.disappearing {
                Menu("Disappearing Messages", systemImage: "timer") {
                    Button {
                        Task { await app.messaging.setDisappearing(conversation.id, ttlSeconds: nil) }
                    } label: { Label("Off", systemImage: conversation.disappearingTtlSeconds == nil ? "checkmark" : "xmark.circle") }
                    ForEach(app.messaging.capabilities.features4.disappearingOptions, id: \.self) { ttl in
                        Button {
                            Task { await app.messaging.setDisappearing(conversation.id, ttlSeconds: ttl) }
                        } label: { Label(MessagingFeatures4.ttlTitle(ttl), systemImage: conversation.disappearingTtlSeconds == ttl ? "checkmark" : "timer") }
                    }
                }
            }
        }
        if canLeave(conversation) {
            Button("Leave Group", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { leaveConfirm = conversation }
        }
    }

    /// Leave exists only for server groups (`groups` capability); there is no delete-chat API.
    private func canLeave(_ conversation: Conversation) -> Bool {
        app.messaging.capabilities.groups && conversation.kind == .group
    }

    /// Read / Unread, mirroring the swipe's rules (server state, the on-device mark, capabilities).
    @ViewBuilder
    private func readToggleButton(_ conversation: Conversation) -> some View {
        if conversation.isUnread, app.messaging.capabilities.markRead {
            Button("Read", systemImage: "checkmark.message") {
                HapticEngine.shared.play(.selection)
                MessagingExtras.shared.clearUnreadMark(conversation.id)
                Task { await app.messaging.markConversationRead(conversation.id) }
            }
        } else if MessagingExtras.shared.isMarkedUnread(conversation.id) {
            Button("Read", systemImage: "checkmark.message") {
                HapticEngine.shared.play(.selection)
                MessagingExtras.shared.clearUnreadMark(conversation.id)
            }
        } else {
            Button("Unread", systemImage: "message.badge") {
                MessagingExtras.shared.markUnread(conversation.id)
                HapticEngine.shared.play(.selection)
            }
        }
    }

    /// Round 61: the trailing swipe's "More" opens this action sheet for one chat.
    @ViewBuilder
    private func rowMoreActions(_ conversation: Conversation) -> some View {
        Button("Open Chat") { open(conversation) }
        Button("Chat Settings") { infoSheetID = conversation.id }
        Button("Move to Folder…") { folderSheetIDs = [conversation.id] }
        Button(app.messaging.isHidden(conversation.id) ? "Unhide" : "Hide") {
            if app.messaging.isHidden(conversation.id) { Task { await app.messaging.unhide(conversation.id) } }
            else { Task { await hideSelected(ids: [conversation.id]) } }
        }
        Button("Select") {
            setSelecting(true)
            selectedIDs = [conversation.id]
        }
        Button("Copy Name") {
            UIPasteboard.general.string = conversation.title
            HapticEngine.shared.play(.confirmation)
        }
        if canLeave(conversation) {
            Button("Leave Group", role: .destructive) { leaveConfirm = conversation }
        }
        Button("Cancel", role: .cancel) {}
    }

    private func setSelecting(_ on: Bool) {
        HapticEngine.shared.play(.selection)
        selecting = on
        if !on { selectedIDs = [] }
    }

    /// Round 61: the ••• menu in three sections: New, View, Settings.
    @ViewBuilder
    private var inboxOptionsMenu: some View {
        Section("New") {
            Button { startNewChat() } label: { Label("Chat", systemImage: "square.and.pencil") }
            if app.messaging.capabilities.groups {
                Button { startNewGroup() } label: { Label("Group", systemImage: "person.2.badge.plus") }
            }
            Button { startNewFolder() } label: { Label("Folder", systemImage: "folder.badge.plus") }
        }
        Section("View") {
            Button { setSelecting(true) } label: { Label("Select Chats", systemImage: "checkmark.circle") }
            Button { presentInboxSearch() } label: { Label("Search", systemImage: "magnifyingglass") }
            if app.messaging.capabilities.markRead {
                Button { Task { await app.messaging.markAllVisibleRead() } } label: {
                    Label("Mark All as Read", systemImage: "checkmark.message")
                }
            }
            Button { showFilterChips.toggle() } label: {
                Label(showFilterChips ? "Hide Filter Chips" : "Show Filter Chips", systemImage: "line.3.horizontal.decrease")
            }
        }
        Section("Settings") {
            Button { app.navigation.push(.settings(.chats(.root))) } label: {
                Label("Chat Settings", systemImage: "gearshape")
            }
            Button { showsQuickReactions = true } label: {
                Label("Quick Reactions", systemImage: "face.smiling")
            }
            Button { showsModulaNumber = true } label: {
                Label("modula Number", systemImage: "circle.grid.3x3")
            }
            Button {
                if let hub { hub.showHome(.voice) } else { app.navigation.push(.messages(.calls)) }
            } label: {
                Label("Calls", systemImage: "phone")
            }
        }
    }

    /// Round 61: + in the header group. Tap starts a chat; long-press offers Group or Folder.
    private var inboxCreateMenu: some View {
        Menu {
            if app.messaging.capabilities.groups {
                Button { startNewGroup() } label: { Label("New Group", systemImage: "person.2.badge.plus") }
            }
            Button { startNewFolder() } label: { Label("New Folder", systemImage: "folder.badge.plus") }
        } label: {
            Image(systemName: "plus")
                .font(.body.weight(.bold))
                .frame(width: CallHeaderButtons.cell, height: CallHeaderButtons.cell)
                .contentShape(Rectangle())
        } primaryAction: {
            startNewChat()
        }
        .accessibilityLabel("New chat")
        .accessibilityHint("Touch and hold for a new group or folder")
        .accessibilityIdentifier("messages.inbox.create")
    }

    private func startNewChat() {
        HapticEngine.shared.play(.navigation)
        if let hub { hub.showNewChat = true } else { showCompose = true }
    }

    private func startNewGroup() {
        HapticEngine.shared.play(.navigation)
        if let hub { hub.showNewGroup = true } else { showNewGroup = true }
    }

    private func startNewFolder() {
        HapticEngine.shared.play(.navigation)
        if let hub { hub.showManageFolders = true } else { managingFolders = true }
    }

    /// Instagram/WhatsApp pattern: strangers wait behind one calm row instead of mixing into chats
    /// (control + safety; the count creates a gentle open loop without shouting).
    private var requestsEntry: some View {
        let count = app.messaging.requests.count
        return Button {
            HapticEngine.shared.play(.navigation)
            openRequests()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.badge.clock")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 54, height: 54)
                    .modulaGlass(in: Circle(), interactive: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Message requests").font(.body.weight(.semibold))
                    Text(count == 1 ? "1 person wants to chat" : "\(count) people want to chat")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                Text("\(count)")
                    .font(.caption2.weight(.bold)).monospacedDigit()
                    .padding(.horizontal, 7).frame(minWidth: 22, minHeight: 22)
                    .modulaPrimaryCTA()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 6, leading: ModulaLayout.contentInset, bottom: 6, trailing: ModulaLayout.contentInset))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .accessibilityLabel("Message requests, \(count) waiting")
        .accessibilityIdentifier("messages.requestsEntry")
    }

    /// Settings › Gestures › "Swipe left on a chat": the standard set, or one action first (full swipe) then the rest.
    /// Round 61: trailing swipe = Archive (full swipe, with Undo) · Mute · More. A chosen
    /// Settings › Gestures action still leads. Colours come from ModulaSwipeTint: the root .primary tint was white under a white label in dark mode.
    @ViewBuilder
    private func trailingSwipe(_ conversation: Conversation) -> some View {
        let order = InboxSwipeAction.trailingOrder(first: InboxSwipeAction(rawValue: trailingSwipeRaw),
                                                   canArchive: app.messaging.capabilities.archive,
                                                   canMute: app.messaging.capabilities.mute)
        ForEach(order) { swipeButton($0, conversation) }
        Button {
            HapticEngine.shared.play(.selection)
            moreFor = conversation
        } label: { Label("More", systemImage: "ellipsis.circle.fill") }
        .tint(ModulaSwipeTint.neutral.color)
    }

    /// Round 61: leading swipe = the chosen action (Read/Unread by default, full swipe) + Pin.
    @ViewBuilder
    private func leadingSwipe(_ conversation: Conversation) -> some View {
        ForEach(InboxSwipeAction.leadingOrder(first: InboxSwipeAction(rawValue: leadingSwipeRaw) ?? .readToggle)) {
            swipeButton($0, conversation)
        }
    }

    @ViewBuilder
    private func swipeButton(_ action: InboxSwipeAction, _ conversation: Conversation) -> some View {
        switch action {
        case .pin:
            Button { togglePin(conversation) } label: {
                Label(app.messaging.isPinned(conversation.id) ? "Unpin" : "Pin",
                      systemImage: app.messaging.isPinned(conversation.id) ? "pin.slash.fill" : "pin.fill")
            }
            .tint(ModulaSwipeTint.neutralDark.color)
        case .mute where app.messaging.capabilities.mute:
            Button {
                HapticEngine.shared.play(.selection)
                Task { await app.messaging.toggleMute(conversation.id) }
            } label: {
                Label(conversation.isMuted ? "Unmute" : "Mute", systemImage: conversation.isMuted ? "bell.fill" : "bell.slash.fill")
            }
            .tint(ModulaSwipeTint.neutralDark.color)
        case .archive where app.messaging.capabilities.archive:
            Button { archiveWithUndo(conversation) } label: { Label("Archive", systemImage: "archivebox.fill") }
                .tint(ModulaSwipeTint.indigo.color)
        default:
            // Fix: the swipe ignored the on-device "marked unread" flag (the row showed a dot but the swipe
            // offered "Unread" again), and offered nothing when the server can't mark unread. It now
            // mirrors the context menu: read clears the local mark too; unread falls back to the local mark.
            switch MessageInboxReadSwipe.choice(serverUnread: conversation.isUnread,
                                                locallyMarkedUnread: MessagingExtras.shared.isMarkedUnread(conversation.id),
                                                canMarkRead: app.messaging.capabilities.markRead,
                                                canMarkUnreadOnServer: app.messaging.capabilities.markUnread) {
            case .markRead(let server):
                Button {
                    HapticEngine.shared.play(.selection)
                    MessagingExtras.shared.clearUnreadMark(conversation.id)
                    if server { Task { await app.messaging.markConversationRead(conversation.id) } }
                } label: { Label("Read", systemImage: "checkmark.message.fill") }
                .tint(ModulaSwipeTint.blue.color)
            case .markUnread(let server):
                Button {
                    HapticEngine.shared.play(.selection)
                    if server { Task { await app.messaging.markConversationUnread(conversation.id) } }
                    else { MessagingExtras.shared.markUnread(conversation.id) }
                } label: { Label("Unread", systemImage: "message.badge.filled.fill") }
                .tint(ModulaSwipeTint.blue.color)
            case .none:
                EmptyView()
            }
        }
    }

    /// Archive from a swipe, then offer Undo in a toast (only when the archive actually took).
    private func archiveWithUndo(_ conversation: Conversation) {
        let id = conversation.id
        let title = app.messaging.title(for: conversation)
        HapticEngine.shared.play(.confirmation)
        Task {
            await app.messaging.archive(id)
            guard app.messaging.isArchived(id) else { return }
            ModulaToastCenter.shared.show("Archived \(title)", symbol: "archivebox", actionTitle: "Undo") {
                HapticEngine.shared.play(.selection)
                Task { await app.messaging.unarchive(id) }
            }
        }
    }

    private func togglePin(_ conversation: Conversation) {
        HapticEngine.shared.play(.selection)
        withAnimation(ModulaSurfaceMotion.animation(reduce: ModulaEffectGate.reduceMotion(reduceMotion))) {
            app.messaging.togglePin(conversation.id)
        }
    }

    /// Round 59: Requests is a hub tab (in place); outside the hub it is pushed, so Back returns here.
    private func openRequests() {
        if let hub { hub.show(.requests, in: .chat) } else { app.navigation.push(.messages(.requests)) }
    }

    private func open(_ conversation: Conversation) {
        let route = AppRoute.messages(.conversation(conversation.id))
        if sizeClass == .regular, case .messages(.conversation) = app.navigation.currentRoute {
            app.navigation.replaceTop(with: route)
        } else {
            app.navigation.push(route)
        }
        HapticEngine.shared.play(.navigation)
    }

    @ViewBuilder
    private var inboxLibraryRows: some View {
        // Speed: each of these rebuilds and sorts a list, so read them once.
        let archivedCount = app.messaging.archivedConversations.count
        let hiddenCount = app.messaging.hiddenConversations.count
        if archivedCount > 0 {
            Button { inboxDestination = .archived } label: {
                libraryRow(title: "Archived", symbol: "archivebox", count: archivedCount)
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 4, leading: ModulaLayout.contentInset, bottom: 4, trailing: ModulaLayout.contentInset))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .accessibilityIdentifier("messages.inbox.archived")
        }
        if hiddenCount > 0 {
            Button { Task { await openHidden() } } label: {
                libraryRow(title: "Hidden", symbol: "eye.slash", count: hiddenCount)
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 4, leading: ModulaLayout.contentInset, bottom: 4, trailing: ModulaLayout.contentInset))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .accessibilityIdentifier("messages.inbox.hidden")
        }
    }

    private func libraryRow(title: String, symbol: String, count: Int) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .modulaGlass(in: Circle(), interactive: false)
            Text(title).font(.body.weight(.medium))
            Spacer()
            Text("\(count)").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .accessibilityLabel("\(title), \(count)")
    }

    private func markSelectedRead() async {
        for id in selectedIDs { await app.messaging.markConversationRead(id) }
        selectedIDs = []
        selecting = false
    }

    private func archiveSelected() async {
        for id in selectedIDs { await app.messaging.archive(id) }
        selectedIDs = []
        selecting = false
    }

    private func hideSelected(ids: [ConversationID]? = nil) async {
        let targets = ids ?? Array(selectedIDs)
        guard MessagePrivacyAuth.isAvailable else {
            hideNotice = "Turn on a device passcode or Face ID in iOS Settings first. Hidden chats are locked with that, not a new modula password."
            return
        }
        let ok = await MessagePrivacyAuth.confirm(reason: "Hide these chats")
        guard ok else { return }
        // Hiding can refuse (notifications not confirmed private):
        // say so, and keep the refused chats selected for a retry.
        var refused = false
        for id in targets {
            if await app.messaging.hide(id) { selectedIDs.remove(id) } else { refused = true }
        }
        if refused {
            hideNotice = app.messaging.actionError ?? "Some chats were not hidden."
            app.messaging.clearActionError()
        } else {
            selectedIDs = []
            selecting = false
        }
    }

    private func openHidden() async {
        guard MessagePrivacyAuth.isAvailable else {
            hideNotice = "Turn on a device passcode or Face ID in iOS Settings to open hidden chats."
            return
        }
        var unlocked = app.messaging.hiddenUnlockedThisSession
        if !unlocked { unlocked = await MessagePrivacyAuth.confirm(reason: "Open hidden chats") }
        if unlocked {
            app.messaging.unlockHiddenFolder()
            inboxDestination = .hidden
        }
    }

    @ViewBuilder
    private var errorBanner: some View {
        if let enrolment = app.messaging.e2eeEnrolmentError {
            MessagesRetryBanner(message: enrolment) {
                await app.messaging.ensureE2EEEnrolled()
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 12)
            .accessibilityIdentifier("messages.e2ee.enrolmentError")
        }
        if let message = app.messaging.actionError {
            MessagesRetryBanner(message: "Showing saved messages. \(message)") {
                app.messaging.clearActionError()
                await app.messaging.refreshInbox()
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 12)
        }
    }
}

/// Roadmap #03: marks where this device's unread messages start.
struct MessageUnreadSeparator: View {
    @Environment(AppEnvironment.self) private var app
    var body: some View {
        // Round 28: glass capsule with fading rules; Round 42: the shared ModulaLabeledDivider.
        ModulaLabeledDivider(title: "New messages", symbol: "sparkles", accessibilityText: "New messages start here")
        .accessibilityIdentifier("messages.unreadSeparator")
    }
}

/// Roadmap #07: bold, accent-coloured search matches (case and accent insensitive).
enum MessageSearchHighlight {
    /// Subtle bubble tint while searching — never a full-width outline.
    static func rowFillOpacity(isCurrent: Bool) -> Double { isCurrent ? 0.14 : 0.07 }

    static func attributed(_ text: String, query: String, accent: Color) -> AttributedString {
        // Fast path: not searching → no trimming/scanning per row per redraw.
        if query.isEmpty { return AttributedString(text) }
        var result = AttributedString(text)
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return result }
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let found = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: searchStart..<text.endIndex) {
            if let lower = AttributedString.Index(found.lowerBound, within: result),
               let upper = AttributedString.Index(found.upperBound, within: result) {
                result[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
                result[lower..<upper].foregroundColor = accent
            }
            searchStart = found.upperBound
        }
        return result
    }
}

/// Liquid Glass search capsule (local filter over loaded chats).
/// The Messages search field. Forwarding shim: the rendering now lives in
/// the one shared `ModulaSearchField` (style `.compact`), which reproduces
/// it exactly.
struct MessagesGlassSearchField: View {
    @Binding var text: String
    var prompt = "Search"
    /// Thread search uses a single Cancel beside the field, so the in-field clear is hidden there.
    var showsClear = true
    /// Round 61: each change focuses the field (pull-to-search, "Search" in a menu).
    var focusTick = 0
    var body: some View {
        ModulaSearchField(text: $text, prompt: prompt, style: .compact, showsClear: showsClear, focusTick: focusTick, identifier: "messages.search")
    }
}

extension View {
    /// Pins chrome under the nav bar; on iOS 26 `safeAreaBar` extends the soft scroll edge
    /// beneath it so rows blur progressively instead of sliding under it.
    @ViewBuilder
    func messagesTopBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        let content = bar()
        if #available(iOS 26.0, *) {
            self.safeAreaBar(edge: .top, spacing: 0) { content }
        } else {
            // iOS 18: the shared edge blur behind the bar, ramping out below it (was a hard `.bar` slab).
            self.safeAreaInset(edge: .top, spacing: 0) {
                // Canonical contract: held solid through the nav bar and the pinned bar
                // (measured), then the one fade below it, reaching up behind the nav bar.
                content.background { ModulaEdgeBlurBarBackdrop(edge: .top) }
            }
        }
    }
}

enum MessagesScope: Hashable {
    case inbox, inMail, requests, calls
}

struct ConversationRow: View {
    let conversation: Conversation
    var viewerID: String? = nil
    var pinned = false
    /// Unsent text left in this chat's composer (device-local).
    var draft: String? = nil
    /// False in selection mode: the named affiliation action must not
    /// navigate away from selecting.
    var affiliationNavigationEnabled = true
    @Environment(AppEnvironment.self) private var app
    @Environment(\.routeTransitionNamespace) private var routeTransitions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isGroup: Bool { conversation.kind == .group || conversation.participants.count > 1 }
    /// One-to-one chats only, from the same pure model as the bylines.
    private var affiliationModel: AffiliationBadgeModel? {
        guard !isGroup, let other = conversation.participants.first else { return nil }
        return AffiliationBadgeModel(other.affiliations)
    }
    private var lastIsOwn: Bool {
        guard let sender = conversation.lastMessage?.senderID, let viewerID else { return false }
        return sender == viewerID
    }

    var body: some View {
        // #675 B1: one row element, no nested control. The mark is
        // visual, the page names are in the row label, and this named
        // action (on the single .ignore element below, the one
        // VoiceOver sees) opens the first page.
        if affiliationNavigationEnabled, let affiliation = affiliationModel {
            rowContent
                .accessibilityAction(named: Text(affiliation.actionTitle)) {
                    app.navigation.open(.profile(affiliation.destinationHandle, .overview))
                    HapticEngine.shared.play(.navigation)
                }
        } else {
            rowContent
        }
    }

    @ViewBuilder private var rowContent: some View {
        let unread = conversation.isUnread || MessagingExtras.shared.isMarkedUnread(conversation.id)
        let accent = app.appearance.liveAccent
        HStack(alignment: .center, spacing: 12) {
            ConversationAvatar(participants: conversation.participants, unread: unread, size: dynamicTypeSize.isAccessibilitySize ? 40 : 50)
                .modulaZoomSource(id: "conversation.\(conversation.id)", namespace: routeTransitions)
                .fixedSize()
                .overlay {
                    // Tempo Chat: the countdown ring around the avatar
                    // (spec v1) — only when the record carries a real
                    // expires_at; tempoClock is nil otherwise.
                    if let clock = conversation.tempoClock {
                        TempoCountdownRing(clock: clock)
                            .padding(-4)
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                // Roadmap #18: at accessibility sizes the time moves under the name instead of
                // squeezing it.
                let titleLayout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
                titleLayout {
                    // #675 B2: title, mark and muted/pin stay in one
                    // HStack line at every size (the title wraps); at
                    // accessibility sizes only the time moves below,
                    // so the mark is never its own line.
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(MessageSearchHighlight.attributed(app.messaging.title(for: conversation), query: app.messaging.conversationQuery, accent: accent))
                            .font(.body.weight(unread ? .bold : .medium))
                            .fixedSize(horizontal: false, vertical: true)
                            // The name keeps its room while a swipe narrows the row; the time gives way first.
                            .layoutPriority(1)
                        if isGroup {
                            Image(systemName: "person.2.fill").font(.caption2).foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        if conversation.isTempo {
                            HStack(spacing: 2) {
                                Image(systemName: "timer")
                                Text("Tempo")
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        }
                        if let affiliation = affiliationModel {
                            // Company Pages §2.4, visual only here: the
                            // row is one swipeable, selectable Button.
                            AffiliationBylineMark(model: affiliation, size: 15)
                                .accessibilityHidden(true)
                        }
                        if conversation.isMuted {
                            Image(systemName: "bell.slash.fill").font(.caption2).foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        if pinned {
                            // Round 61: a quiet pin, not a black one.
                            Image(systemName: "pin.fill").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
                                .rotationEffect(.degrees(45))
                                .accessibilityHidden(true)
                        }
                    }
                    if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 6) }
                    // Fix: "now"/"5m" froze while the inbox sat open (rows only redraw on data changes);
                    // the stamp now ticks once a minute on its own, without redrawing the row.
                    TimelineView(.everyMinute) { context in
                        if let clock = conversation.tempoClock {
                            Text(clock.remainingText(at: context.date))
                                .foregroundStyle(clock.isWarning(at: context.date) ? Color.orange : Color.secondary)
                        } else {
                            Text(Self.relative(conversation.updatedAt))
                        }
                    }
                        .font(.caption.weight(unread ? .semibold : .regular))
                        .foregroundStyle(unread ? accent : Color.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                HStack(alignment: .center, spacing: 8) {
                    // Round 36: live typing replaces the preview while someone types.
                    Group {
                        if draft == nil, let typers = app.messaging.typingPeople[conversation.id], !typers.isEmpty {
                            InboxTypingPreview(caption: InboxRowPreview.typingCaption(typers, isGroup: isGroup))
                        } else {
                            previewText
                                .foregroundStyle(unread ? Color.primary.opacity(0.85) : Color.secondary)
                                .lineLimit(2)
                        }
                    }
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if unread {
                        // Count badge (2+) in the chat's theme colour; a dot for one / marked-unread.
                        // Round 36: grey when the chat is muted.
                        let tint = InboxRowPreview.badgeTint(muted: conversation.isMuted,
                                                             theme: ChatThemePalette.accent(app.messaging.theme(for: conversation.id)),
                                                             accent: accent)
                        Group {
                            if conversation.unreadCount > 1 {
                                Text(conversation.unreadCount > 99 ? "99+" : "\(conversation.unreadCount)")
                                    .font(.caption2.weight(.bold)).monospacedDigit()
                                    .foregroundStyle(tint == accent ? Color.modulaOnPrimary : .white)
                                    .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20)
                                    .background(Capsule().fill(tint))
                                    .contentTransition(.numericText())
                            } else {
                                Circle().fill(tint).frame(width: 10, height: 10).padding(.trailing, 4)
                            }
                        }
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                        .accessibilityHidden(true)
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7), value: conversation.unreadCount)
                .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7), value: unread)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("messages.row.\(conversation.id)")
    }

    private var previewText: Text {
        if let draft {
            return Text("Draft · ").fontWeight(.semibold).foregroundStyle(.secondary) + Text(MessagePreviewText.plain(draft))
        }
        if conversation.lastMessage?.kind == .voice {
            let body = Text(Image(systemName: "waveform")) + Text(" Voice note")
            if lastIsOwn { return Text("You: ").fontWeight(.medium) + body }
            return body
        }
        let raw = MessagePreviewText.plain(conversation.lastMessage?.body ?? "")
        // Round 36: media messages read "Photo or video" (caption after it) instead of a blank line.
        if conversation.lastMessage?.kind == .media {
            var media = Text(Image(systemName: "photo.on.rectangle"))
                + Text(" \(conversation.lastMessage?.attachmentSummary ?? "Photo or video")")
            if !raw.isEmpty { media = media + Text(" · ") + Text(raw) }
            if lastIsOwn { return Text("You: ").fontWeight(.medium) + media }
            return media
        }
        if raw.isEmpty { return Text("No messages yet").italic() }
        // Roadmap #07: matched words are highlighted while searching.
        var body = Text(MessageSearchHighlight.attributed(raw, query: app.messaging.conversationQuery, accent: Color.primary))
        // Content glyph: a photo link reads "📷 Photo", other links get a link glyph.
        // Round 36 speed: one classification per preview.
        switch InboxRowPreview.glyph(for: raw) {
        case .photo: body = Text(Image(systemName: "photo")) + Text(" Photo")
        case .video: body = Text(Image(systemName: "video")) + Text(" Video")
        case .link: body = Text(Image(systemName: "link")) + Text(" ") + body
        case .none: break
        }
        if lastIsOwn { return Text("You: ").fontWeight(.medium) + body }
        if isGroup, let senderID = conversation.lastMessage?.senderID,
           let sender = conversation.participants.first(where: { $0.id == senderID }) {
            let first = sender.displayName.split(separator: " ").first.map(String.init) ?? sender.displayName
            return Text("\(first): ").fontWeight(.medium) + body
        }
        return body
    }

    private var accessibilityLabel: String {
        var parts = [app.messaging.title(for: conversation)]
        if let clock = conversation.tempoClock {
            parts.append("Tempo chat, \(clock.remainingText(at: Date())) left")
        }
        if let affiliation = affiliationModel { parts.append(affiliation.rowLabelFragment) }
        if pinned { parts.append("Pinned") }
        if conversation.isMuted { parts.append("Muted") }
        if let draft { parts.append("Draft: \(draft)") }
        if let body = conversation.lastMessage?.body {
            let preview = MessagePreviewText.plain(body)
            parts.append(lastIsOwn ? "You: \(preview)" : preview)
        }
        parts.append(Self.relative(conversation.updatedAt))
        if conversation.unreadCount > 0 {
            parts.append(String(localized: "\(conversation.unreadCount) unread"))
        } else if MessagingExtras.shared.isMarkedUnread(conversation.id) {
            parts.append("Marked as unread")
        } else {
            parts.append("Read")
        }
        return parts.joined(separator: ", ")
    }

    @MainActor private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    @MainActor static func relative(_ date: Date) -> String {
        guard ModulaPreferences.relativeTimestamps else { return ModulaTimeFormat.absolute(date) }
        if abs(Date().timeIntervalSince(date)) < 45 { return String(localized: "now") }
        return relativeFormatter.localizedString(for: min(date, Date()), relativeTo: Date())
    }
}

struct ConversationAvatar: View {
    var participants: [ConversationParticipant]
    var unread = false
    var size: CGFloat = 48
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    init(participant: ConversationParticipant?, unread: Bool = false, size: CGFloat = 48) {
        self.participants = participant.map { [$0] } ?? []
        self.unread = unread
        self.size = size
    }

    init(participants: [ConversationParticipant], unread: Bool = false, size: CGFloat = 48) {
        self.participants = participants
        self.unread = unread
        self.size = size
    }

    var body: some View {
        let canvas = ModulaPalette.resolve(app.appearance, scheme: colorScheme).canvas
        ZStack {
            if participants.count >= 2 {
                let small = size * 0.7
                ModulaAvatar(initials: participants[1].initials, url: participants[1].avatarURL, size: small, name: participants[1].displayName)
                    .offset(x: -(size - small) / 2, y: -(size - small) / 2)
                ModulaAvatar(initials: participants[0].initials, url: participants[0].avatarURL, size: small, name: participants[0].displayName)
                    .overlay(Circle().stroke(canvas, lineWidth: 2))
                    .offset(x: (size - small) / 2, y: (size - small) / 2)
            } else {
                let p = participants.first
                ModulaAvatar(initials: p?.initials ?? "?", url: p?.avatarURL, size: size, name: p?.displayName)
            }
        }
        .frame(width: size, height: size)
        // Unread = an accent ring around the avatar (pre-attentive, no extra dot to parse).
        .overlay {
            if unread {
                Circle()
                    .strokeBorder(Color.primary.opacity(0.85), lineWidth: 2.5)
                    .padding(-4)
                    .accessibilityHidden(true)
            }
        }
    }
}

struct ConversationView: View {
    let conversationID: ConversationID
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var reply: ModulaComposerReply?
    @State private var replyQuote: String?
    @State private var composerFocused = false
    @State private var isAtBottom = true
    /// Jump-to-latest visibility: the thread can scroll AND the reader is
    /// more than ~120 pt above the end.
    @State private var isAwayFromBottom = false
    @State private var didInitialScroll = false
    @State private var floatingDay: String?
    @State private var showsFloatingDay = false
    @State private var floatingDayHide: Task<Void, Never>?
    @State private var pinnedBeforeKeyboard = false
    @State private var pinnedBeforeInfo = false
    /// Find 491: explicit pause plus the genuinely-new tail IDs.
    @State private var autoScroll = ChatAutoScrollTracker()
    @Namespace private var rotorNamespace
    @State private var forwarding: Message?
    @State private var editHistoryFor: Message?
    @State private var showInfo = false
    @State private var jumpTarget: MessageID?
    @State private var showsJumpToDate = false
    @State private var jumpDate = Date()
    @State private var replyTarget: Message?
    @State private var editing: Message?
    @State private var unsending: Message?
    /// Audit R8 / design section 10.2: the message whose decrypted
    /// content the user is about to disclose with a report from an
    /// encrypted chat. Drives the preview-and-confirm dialog.
    @State private var disclosureReportFor: Message?
    @State private var flyText: String?
    @State private var flyUp = false
    @State private var firstUnreadID: MessageID?
    @State private var resolvedUnread = false
    @State private var highlightedID: MessageID?
    @State private var focusRequest: MessageFocusRequest?
    @State private var reactionGridFor: Message?
    @State private var pendingReactionGridMessage: Message?
    @State private var reactorsFor: Message?
    @State private var receiptsFor: Message?
    @State private var remindFor: Message?
    private var chatLock: ChatLockStore { ChatLockStore.shared }
    @AppStorage("messages.gestureTip.dismissed") private var gestureTipDismissed = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var searching = false
    @State private var searchQuery = ""
    @State private var searchScope: MessageThreadSearchScope = .all
    @State private var searchIndex = 0
    @State private var selectingMessages = false
    @State private var selectedMessageIDs: Set<MessageID> = []
    @State private var prefetchingOlder = false
    @State private var replyStackFor: MessageID?
    @State private var selectingText: IdentifiedMessageText?
    @State private var sharingText: IdentifiedMessageText?
    @State private var showTranslate = false
    @State private var translateText = ""
    @State private var showSchedule = false
    /// Sticker drawer open or a voice note recording: floating thread controls step aside.
    @State private var composerBusy = false
    @State private var confirmStandardSwitch = false
    @State private var tempoPullStage: TempoPullStage = .idle
    @State private var tempoPullInteracting = false
    @State private var showTempoSlider = false
    @State private var tempoStarting = false
    /// Tempo Chat: the local "now" the header line, thread bar and
    /// ended state read; advanced by runTempoClock while this is a
    /// live tempo chat. Starts at now so the first frame is honest.
    @State private var tempoNow = Date()
    @State private var tempoWarningToastShown = false

    /// Explicitly typed titles, kept out of the long modifier chain
    /// below: an inline ternary inside Text made the compiler give up
    /// type-checking the whole body in reasonable time (CI 2026-12-10).
    private var selectionTitle: String {
        selectedMessageIDs.count == 1 ? "1 selected" : "\(selectedMessageIDs.count) selected"
    }

    /// Selection names itself in the bar; otherwise the title is
    /// empty, because the chat name lives in the leading item beside
    /// Back (Round 60). This used to set the chat title and then
    /// hide it behind a 1x1 clear principal item in a second toolbar
    /// modifier — one of three stacked, conditional toolbars on this
    /// screen, the prime suspect when a push left the previous
    /// screen's pill standing and no header at all (2026-12-16).
    private var conversationNavigationTitle: String {
        selectingMessages ? selectionTitle : ""
    }

    /// The header's one toolbar. Selection swaps the leading item
    /// for Done and drops the trailing capsule; the selection count
    /// is the navigation title. Kept out of the long modifier chain
    /// for the same type-checking reason as the titles above.
    @ToolbarContentBuilder
    private var conversationToolbar: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarLeading) { leadingToolbarContent }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { leadingToolbarContent }
        }
        if !selectingMessages {
            ToolbarItem(placement: .topBarTrailing) { trailingToolbarContent }
        }
    }

    @ViewBuilder
    private var leadingToolbarContent: some View {
        if selectingMessages {
            Button("Done") {
                selectingMessages = false
                selectedMessageIDs = []
            }
            .accessibilityLabel("Done selecting")
        } else {
            // One leading item: custom Back + avatar + name. A name sitting in a
            // *second* leading item next to the system Back was clipped to nothing
            // by the iOS 26 toolbar width.
            HStack(spacing: 4) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .frame(width: 36, height: 36)
                        .contentShape(Circle())
                        .modulaGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                header
            }
        }
    }

    private var trailingToolbarContent: some View {
        // One Liquid Glass capsule: Call, Video, Options (thin dividers, no separate circles).
        ModulaHeaderActionGroup {
            if showsCallButtons {
                CallHeaderButtons(conversationID: conversationID, showsVideo: true)
            }
            Menu {
                Section {
                    Button {
                        HapticEngine.shared.play(.navigation)
                        showInfo = true
                    } label: {
                        Label("Chat Settings", systemImage: "slider.horizontal.3")
                    }
                }
                encryptionMenuItems
                if canStartTempoFromThread {
                    Section {
                        Button {
                            HapticEngine.shared.play(.selection)
                            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)) {
                                showTempoSlider = true
                            }
                        } label: {
                            Label("Tempo chat…", systemImage: "timer")
                        }
                        .accessibilityIdentifier("messages.conversation.tempoMenu")
                    }
                }
                Section {
                    Button {
                        searching = true
                    } label: {
                        Label("Search in Chat", systemImage: "magnifyingglass")
                    }
                    .accessibilityIdentifier("messages.conversation.search")
                    Button {
                        selectingMessages = true
                        selectedMessageIDs = []
                    } label: {
                        Label("Select Messages", systemImage: "checkmark.circle")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("Chat options")
            .accessibilityIdentifier("messages.conversation.info")
        }
    }

    /// Body split into three opaque stages (decorated, presented,
    /// lifecycle): as one several-hundred-line modifier chain the
    /// compiler could not type-check it in reasonable time, and the
    /// error only moved when single expressions were extracted
    /// (CI 2026-12-10). Modifier order is unchanged.
    private var decoratedThread: some View {
        thread
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Round 8: celebration words + send/receive flourishes (ChatAmbientWallpapers.swift).
            .chatMessageEffects(conversationID)
            .modifier(E2EEScreenshotDetectionModifier(conversationID: conversationID, remoteActorID: app.messaging.cachedE2EERemote(for: conversationID)?.id ?? ""))
            .modifier(E2EEKeyChangeBannerModifier(conversationID: conversationID, remoteActorID: app.messaging.cachedE2EERemote(for: conversationID)?.id ?? "", remoteName: app.messaging.cachedE2EERemote(for: conversationID)?.displayName ?? "This contact"))
            .environment(\.chatThemeAccent, app.messaging.bubbleAccent(for: conversationID))
            // Tempo Chat media is view-only (spec decision 4): the
            // image viewer in this subtree offers no save action.
            .environment(\.modulaTempoMediaRestricted, conversation?.kind == .tempo)
            .background {
                if let theme = app.messaging.theme(for: conversationID), !ChatThemePalette.background(theme).isEmpty {
                    ChatThemeBackground(theme: theme)
                } else {
                    MessagesWallpaper(conversationID: conversationID, extendsUnderSidebar: true)
                }
            }
            .environment(\.messagesWallpaperActive, app.messaging.wallpaper(for: conversationID) != .none
                         || !(app.messaging.theme(for: conversationID).map { ChatThemePalette.background($0).isEmpty } ?? true))
            .safeAreaInset(edge: .top, spacing: 0) {
                if app.messaging.capabilities.features4.pinnedMessages, !searching,
                   let pins = app.messaging.pinnedMessages[conversationID], !pins.isEmpty {
                    PinnedMessagesBanner(pins: pins) { pin in jumpToOriginal(pin.messageID, deleted: false) }
                        .padding(.horizontal, ModulaLayout.contentInset)
                        .padding(.bottom, 6)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            // Tempo Chat bar: remaining time + Keep while alive, the
            // keep prompt when asked, the warning near the end. At
            // expiry the thread itself is replaced (see `thread`).
            .safeAreaInset(edge: .top, spacing: 0) {
                if let conversation, conversation.kind == .tempo, tempoPhase != .ended {
                    TempoThreadBar(conversation: conversation,
                                   peerName: headerPeer?.displayName ?? "They",
                                   viewerID: app.profile.ownProfile?.id,
                                   onKeep: { Task { await keepTempoChat() } },
                                   onConfirmKeep: { Task { await answerTempoKeep(accept: true) } },
                                   onDeclineKeep: { Task { await answerTempoKeep(accept: false) } })
                        .padding(.horizontal, ModulaLayout.contentInset)
                        .padding(.bottom, 6)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .task(id: conversationID) { await runTempoClock() }
            .overlay(alignment: .bottomTrailing) { flyOverlayWithEffects }
            .background { keyboardShortcuts }
            .confirmationDialog(
                "Unsend this message?",
                isPresented: Binding(get: { unsending != nil }, set: { if !$0 { unsending = nil } }),
                titleVisibility: .visible
            ) {
                Button("Unsend", role: .destructive) {
                    if let message = unsending { Task { await app.messaging.unsend(message) } }
                    unsending = nil
                }
            } message: {
                Text("It disappears for everyone in this chat.")
            }
            .confirmationDialog(
                "Report this message?",
                isPresented: Binding(get: { disclosureReportFor != nil }, set: { if !$0 { disclosureReportFor = nil } }),
                titleVisibility: .visible
            ) {
                Button("Report and share this message", role: .destructive) {
                    if let message = disclosureReportFor { Task { _ = await app.messaging.report(message: message) } }
                    disclosureReportFor = nil
                }
                Button("Cancel", role: .cancel) { disclosureReportFor = nil }
            } message: {
                // Design section 10.2 preview: exactly what will be
                // sent, in plain language, before anything leaves the
                // device. Only the reported message is disclosed.
                Text("Encryption is turned on for this chat, so this message travelled as ciphertext. Reporting shares the message you selected — \u{201C}\(disclosureReportFor?.body.text ?? "")\u{201D} — with modula's safety team, exactly as it appears on your phone. Nothing else from this chat is sent.")
            }
            // Composer floats over the thread so messages scroll under its glass.
            .safeAreaInset(edge: .top, spacing: 0) {
                if searching {
                    VStack(spacing: 0) {
                        ConversationSearchBar(
                            query: $searchQuery,
                            scope: $searchScope,
                            fromCount: searchMatches.count,
                            total: searchMatches.count,
                            index: searchIndex,
                            onPrevious: { stepSearch(-1) },
                            onNext: { stepSearch(1) },
                            onClose: {
                                searching = false
                                searchQuery = ""
                                searchScope = .all
                                app.messaging.clearThreadSearch()
                            },
                            historyCaption: threadHistoryCaption,
                            historyLoading: !app.messaging.isTreatedAsEncrypted(conversationID)
                                && app.messaging.threadSearchState == .loading
                        )
                        if showThreadHistoryList { threadHistoryHits }
                    }
                    .padding(.bottom, 6)
                    .transition(.opacity)
                } else {
                    ConversationExtrasHeader(
                        conversationID: conversationID,
                        onJump: { jumpTarget = $0 },
                        onScheduled: { showSchedule = true }
                    )
                }
            }
            .sheet(isPresented: $showsJumpToDate) {
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .form) {
                        ConversationJumpToDateSheet(
                            messages: app.messaging.messages(for: conversationID),
                            date: $jumpDate
                        ) { id in
                            showsJumpToDate = false
                            jumpTarget = id
                        }
                    }
                }
                .modulaSheetStyle()
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    if selectingMessages {
                        MessageSelectionBar(
                            count: selectedMessageIDs.count,
                            onCopy: copySelectedMessages,
                            onForward: forwardSelectedMessages,
                            onDelete: deleteSelectedMessages,
                            onStar: starSelectedMessages,
                            onCancel: {
                                selectingMessages = false
                                selectedMessageIDs = []
                            }
                        )
                    } else if searching {
                        // Search owns the keyboard; hiding the composer (and its GIF / "Hi" chips)
                        // stops them overlapping the field and stops bubbles bleeding through.
                        EmptyView()
                    } else if tempoPhase == .ended {
                        // Tempo Chat ended: no composer — there is
                        // nothing left to write to.
                        EmptyView()
                    } else {
                        ConversationActionErrorBanner(conversationID: conversationID)
                        callHistoryErrorBanner
                        ChatE2EEQueueBar(conversationID: conversationID)
                        ChatGraceOutboxBar(conversationID: conversationID)
                        gestureTip
                        ConversationComposerDock(
                            conversationID: conversationID,
                            reply: reply,
                            onCancelReply: cancelReply,
                            focus: $composerFocused,
                            busy: $composerBusy,
                            onSend: sendNow
                        )
                    }
                }
            }
            .overlay {
                if chatLock.needsUnlock(conversationID) {
                    ChatLockOverlay(conversationID: conversationID, title: conversation?.title ?? "Chat")
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: chatLock.needsUnlock(conversationID))
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { chatLock.relockAll() }
            }
    }

    private var presentedThread: some View {
        decoratedThread
            .modifier(ChatStandardSwitchConfirmationModifier(
                presented: $confirmStandardSwitch, conversationID: conversationID
            ) { result in
                if let result { app.messaging.setActionError(result, conversationID: conversationID) }
            })
            .confirmationDialog("Remind me", isPresented: Binding(get: { remindFor != nil }, set: { if !$0 { remindFor = nil } }),
                                titleVisibility: .visible, presenting: remindFor) { message in
                ForEach(MessageReminders.When.allCases) { when in
                    Button(when.title) {
                        MessageReminders.schedule(message, chatTitle: conversation?.title ?? "Chat", when: when, app: app)
                    }
                }
            } message: { _ in
                Text("You'll get a notification that opens this chat.")
            }
            .sheet(item: $forwarding) { message in
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .form) {
                        let f4 = app.messaging.capabilities.features4
                        if f4.forwarding, f4.forwardingKinds.contains(message.kind.rawValue), !message.id.hasPrefix("local-") {
                            MultiForwardSheet(message: message, excluding: conversationID)
                        } else {
                            ForwardMessageSheet(message: message, excluding: conversationID)
                        }
                    }
                    }
                .modulaSheetStyle()
            }
            .sheet(item: $editHistoryFor) { message in
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .form) {
                        MessageEditHistorySheet(message: message)
                    }
                }
                .modulaSheetStyle()
            }
            // Hold to react: full-screen, transparent, presented without the slide-up animation so
            // the bubble appears to lift in place over a blurred thread.
            .fullScreenCover(item: $focusRequest, onDismiss: {
                if let pending = pendingReactionGridMessage {
                    pendingReactionGridMessage = nil
                    reactionGridFor = pending
                }
            }) { request in
                MessageFocusOverlay(
                    request: request,
                    currentReaction: request.message.reactions.first(where: \.mine)?.emoji,
                    onSelect: { action in handle(action, message: request.message) },
                    onMoreReactions: {
                        pendingReactionGridMessage = request.message
                        dismissFocus()
                    },
                    onDismiss: { dismissFocus() }
                )
                .presentationBackground(.clear)
            }
            .sheet(item: $reactionGridFor) { message in
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .form) {
                        MessageReactionPickerSheet { emoji in
                            reactionGridFor = nil
                            MessageRecentTokenStore.rememberReaction(emoji)
                            handle(.init(id: "react:\(emoji)", title: emoji), message: message)
                        }
                    }
                }
                .modulaSheetStyle()
            }
            .sheet(item: $reactorsFor) { message in
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .form) {
                        MessageReactorsSheet(message: message) { emoji in
                            handle(.init(id: "react:\(emoji)", title: emoji), message: message)
                        }
                    }
                    }
                .modulaSheetStyle()
            }
            .sheet(item: $receiptsFor) { message in
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .form) {
                        MessageReceiptsSheet(message: message)
                    }
                    }
                .modulaSheetStyle()
            }
            .sheet(isPresented: $showInfo) {
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .full) {
                        ChatInfoSheet(conversationID: conversationID) { id in jumpTarget = id }
                            .messageLinkInspector()
                    }
                    }
                .modulaSheetStyle()
            }
            // Roadmap #14: links in this chat (bubbles and Chat info) open an inspector first,
            // so the real destination is visible before leaving the conversation.
            .messageLinkInspector()
            // t177u: the in-app browser shows which chat a link came from (no post card).
            .environment(\.modulaChatLinkContext, ModulaChatLinkContext(chatTitle: conversation?.title))
            .modifier(ConversationExtrasPresenter(
                conversationID: conversationID,
                selectingText: $selectingText,
                sharingText: $sharingText,
                showTranslate: $showTranslate,
                translateText: translateText,
                showSchedule: $showSchedule
            ))
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .modulaSoftScrollEdge()
            .navigationTitle(conversationNavigationTitle)
            // ONE toolbar for the whole header (2026-12-16 freeze):
            // leading and trailing together, no principal item, no
            // conditional second or third modifier for the bar
            // transition to half-commit. t217u #21 still holds: no
            // shared glass slab behind the avatar/name.
            .toolbar { conversationToolbar }
    }

    var body: some View {
        presentedThread
        .task {
            #if DEBUG
            if MessagingDebugFixture.isEnabled {
                if app.messaging.messages(for: conversationID).isEmpty {
                    app.messaging.installDebugThread(conversationID, messages: MessagingDebugFixture.thread(conversationID))
                }
                // Item 13 test seams (see MessagingStore): seed the saved read
                // position, and schedule one incoming fixture message.
                app.messaging.applyDebugMarkReadArgument()
                app.messaging.scheduleDebugIncomingMessage(to: conversationID)
                // `--debug-autoscroll-chat`: bounce between the oldest and newest message for the
                // 12 s hitch window (MODULA_PERF hitch), so chat scrolling can be compared in the simulator.
                if ProcessInfo.processInfo.arguments.contains("--debug-autoscroll-chat") {
                    let ids = app.messaging.messages(for: conversationID).map(\.id)
                    guard let first = ids.first, let last = ids.last else { return }
                    try? await Task.sleep(for: .milliseconds(600))
                    for _ in 0..<6 {
                        jumpTarget = first
                        try? await Task.sleep(for: .milliseconds(800))
                        jumpTarget = last
                        try? await Task.sleep(for: .milliseconds(800))
                    }
                }
                return
            }
            #endif
            // Speed: the thread page and the capability probe run together, then the secondary
            // fetches (pins, group, presence, call history) run in parallel instead of four
            // sequential round trips before the header settles.
            let messaging = app.messaging
            let calls = app.calls
            let id = conversationID
            async let thread: Void = messaging.loadThreadIfNeeded(id)
            async let probe: Void = messaging.probeCapabilities()
            // B5: a conversation opened by route may not have its
            // record in the store yet, and the header reads the record
            // for the peer's name and photo. Load the inbox page that
            // carries it alongside; until it lands, the header falls
            // back to the thread's own senders (headerPeer).
            async let inbox: Void = messaging.loadInboxIfNeeded()
            _ = await (thread, probe, inbox)
            // The probe may have landed after the thread: switch
            // history, and the thread judged under it, are owed once.
            if messaging.capabilities.e2eeModeSwitch, messaging.encryptionEvents[id] == nil,
               messaging.conversation(id: id)?.kind == .direct {
                await messaging.refreshThread(id)
            }
            let kind = conversation?.kind
            let firstParticipant = conversation?.participants.first?.id
            // build fix: the TaskGroup form tripped the region-based isolation checker.
            async let pins: Void = messaging.loadMessagePins(id)
            if messaging.capabilities.groups, kind == .group { await messaging.loadGroup(id) }
            if messaging.capabilities.presence, let actor = firstParticipant {
                await messaging.refreshPresence(for: [actor])
            }
            if calls.capabilities.enabled, kind == .direct { await calls.loadHistory(id) }
            _ = await pins
        }
        .onAppear { ModulaSignpost.begin("ChatOpen", conversationID) }
        .onDisappear { ModulaSignpost.end("ChatOpen", conversationID) }
        .task(id: conversationID) { await pollLoop() }
        // Server-side in-chat search (debounced like the inbox): the same
        // GET /v1/messages/search the inbox uses, scoped to this conversation.
        .task(id: searchQuery) {
            // Find 181a: an encrypted chat's typed query never leaves
            // this iPhone. searchThread refuses it too; this keeps the
            // debounced task from even starting.
            guard searching, app.messaging.capabilities.historySearch,
                  !app.messaging.isTreatedAsEncrypted(conversationID) else { return }
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            await app.messaging.searchThread(searchQuery, conversationID: conversationID)
        }
        .onChange(of: searchQuery) { _, _ in
            searchIndex = 0
            if let id = currentSearchID { jumpTarget = id }
        }
        .onChange(of: searchScope) { _, _ in
            searchIndex = 0
            if let id = currentSearchID { jumpTarget = id }
        }
        .accessibilityIdentifier("messages.conversation.\(conversationID)")
        .accessibilityValue(RouteSerializer.serialize(.messages(.conversation(conversationID))))
    }

    private var conversation: Conversation? { app.messaging.conversation(id: conversationID) }

    /// Calls only in an accepted 1:1 chat, and only when the server reports calls enabled.
    /// The server re-checks blocks, privacy and acceptance on every start.
    private var showsCallButtons: Bool {
        // Shown (disabled, "coming soon") even before the server enables calls.
        guard let conversation, conversation.kind == .direct,
              !conversationID.hasPrefix("pending-direct:") else { return false }
        return !app.messaging.requests.contains { $0.conversationID == conversationID }
    }

    private var callSlots: CallHistoryPlacement.Slots {
        guard app.calls.capabilities.enabled, conversation?.kind == .direct else { return .init() }
        let calls = app.calls.history(for: conversationID)
        guard !calls.isEmpty else { return .init() }
        return CallHistoryPlacement.place(
            calls: calls,
            messages: app.messaging.messages(for: conversationID).map { (id: $0.id, sentAt: $0.sentAt) },
            hasOlder: app.messaging.threadHasMore[conversationID] ?? false
        )
    }

    private var showsCallHistory: Bool {
        app.calls.capabilities.enabled && conversation?.kind == .direct
    }

    /// Known calls keep a chat out of its empty starter even with no
    /// messages (placement already puts them in the trailing slot,
    /// and is tested for it); a load still running does too, because
    /// it has not yet proven there are no calls. A failed load
    /// settles instead: the error banner carries it, with its retry.
    private var hasCallHistory: Bool {
        showsCallHistory && !app.calls.history(for: conversationID).isEmpty
    }

    private var callHistoryUnsettled: Bool {
        // Loading only. An errored load used to count as unsettled
        // forever, so a message-less direct chat whose call history
        // failed never reached its starter/empty state: the thread
        // body fell through to an empty scroll view and sat blank,
        // looking stuck (2027-01-01 regression pass). The error
        // itself is carried by callHistoryErrorBanner, with its
        // own retry.
        showsCallHistory
            && app.calls.historyLoadingConversationIDs.contains(conversationID)
    }

    @ViewBuilder
    private var callHistoryErrorBanner: some View {
        if showsCallHistory, let message = app.calls.historyErrorByConversation[conversationID] {
            MessagesRetryBanner(message: message) {
                await app.calls.loadHistory(conversationID, force: true)
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 6)
            .accessibilityIdentifier("messages.conversation.callHistoryError")
        }
    }

    private func callRow(_ record: CallRecord) -> some View {
        CallHistoryRow(record: record, canCallBack: showsCallButtons && app.calls.canStartCall(record.mediaKind)) { kind in
            Task { await app.calls.startCall(conversationID: conversationID, mediaKind: kind) }
        }
        .padding(.vertical, 8)
        .id("call.\(record.id)")
    }

    /// The per-chat switch in the thread menu, on the same terms as
    /// the encryption info screen: nothing offered on a server
    /// without e2ee.modeSwitch, standard only after the explicit
    /// confirmation, encrypted only when both phones are set up.
    @ViewBuilder
    private var encryptionMenuItems: some View {
        if conversation?.kind == .direct {
            Section {
                if !app.messaging.capabilities.e2eeModeSwitch {
                    Label("Encryption switching unavailable", systemImage: "lock.slash")
                } else if app.messaging.isTreatedAsEncrypted(conversationID) {
                    Button {
                        confirmStandardSwitch = true
                    } label: {
                        Label("Switch to standard", systemImage: "lock.open")
                    }
                    .disabled(app.messaging.encryptionSwitchBusyIDs.contains(conversationID))
                    .accessibilityIdentifier("messages.conversation.switchStandard")
                } else if app.messaging.capabilities.e2eeEnabled {
                    Button {
                        Task {
                            if let error = await app.messaging.switchChatEncryption(conversationID, to: .encrypted) {
                                app.messaging.setActionError(error, conversationID: conversationID)
                            }
                        }
                    } label: {
                        Label("Switch to encrypted", systemImage: "lock.fill")
                    }
                    .disabled(app.messaging.encryptionSwitchBusyIDs.contains(conversationID))
                    .accessibilityIdentifier("messages.conversation.switchEncrypted")
                } else {
                    Label("Encrypted messaging unavailable", systemImage: "lock.slash")
                }
            }
        }
    }

    /// The chat's mode, always in the header: Encrypted or Standard
    /// for a one-to-one chat, Standard for the rest, and a paused
    /// warning for the non-direct encryption record that fails
    /// closed. Nobody has to open a settings screen to know which
    /// mode their next message will travel in.
    /// This chat as a Tempo Chat: the phase the thread chrome (bar,
    /// ended state, composer) renders from tempoNow.
    private var tempoPhase: TempoPhase {
        guard let conversation else { return .notTempo }
        return conversation.tempoPhase(viewerID: app.profile.ownProfile?.id, now: tempoNow)
    }

    /// Advances tempoNow while this is a live tempo chat, and fires
    /// the island toast once at the five-minute warning (spec v1 —
    /// the shared island, never a forked one). The store record is
    /// re-read every pass: a keep conversion or a server-side end
    /// stops the clock on its own.
    private func runTempoClock() async {
        guard let record = conversation, record.kind == .tempo, record.tempoExpiresAt != nil else { return }
        tempoNow = Date()
        while !Task.isCancelled {
            guard let current = app.messaging.conversation(id: conversationID),
                  current.kind == .tempo, let expires = current.tempoExpiresAt else { return }
            let now = Date()
            tempoNow = now
            let remaining = expires.timeIntervalSince(now)
            if remaining <= TempoClock.warningWindow, remaining > 0, !tempoWarningToastShown {
                tempoWarningToastShown = true
                ModulaToastCenter.shared.show("This Tempo Chat ends in 5 minutes", symbol: "timer", tone: .warning)
            }
            if remaining <= 0 { return }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    private func keepTempoChat() async {
        guard let viewerID = app.profile.ownProfile?.id else { return }
        if let error = await app.messaging.requestTempoKeep(conversation: conversationID, viewerID: viewerID) {
            ModulaToastCenter.shared.show(error, symbol: "exclamationmark.triangle", tone: .error)
        } else {
            ModulaToastCenter.shared.show("Keep request sent — the chat stays only if you both agree", symbol: "bookmark", tone: .info)
        }
    }

    private func answerTempoKeep(accept: Bool) async {
        if let error = await app.messaging.respondTempoKeep(conversation: conversationID, accept: accept) {
            ModulaToastCenter.shared.show(error, symbol: "exclamationmark.triangle", tone: .error)
        } else if accept {
            ModulaToastCenter.shared.show("This chat is now a normal chat — the timer is off", symbol: "checkmark.circle", tone: .success)
        }
    }

    /// The header's second line: the chat mode, and — for a Tempo
    /// Chat — the time it has left, on the same line. The toolbar
    /// has no room for a third line, and the countdown is the fact
    /// that matters most here.
    private func headerModeLine(mode: (label: String, symbol: String), clock: TempoClock?) -> String {
        guard let clock else { return mode.label }
        return "\(mode.label) · \(clock.remainingText(at: tempoNow)) left"
    }

    private var headerMode: (label: String, symbol: String)? {
        guard let conversation, !conversationID.hasPrefix("pending-direct:") else { return nil }
        if app.messaging.isTreatedAsEncrypted(conversationID) {
            return conversation.kind == .direct
                ? (E2EEChatMode.encrypted.label, E2EEChatMode.encrypted.symbol)
                : ("Encryption paused", "exclamationmark.triangle")
        }
        return (E2EEChatMode.standard.label, E2EEChatMode.standard.symbol)
    }

    private func encryptionSlots(items: [Message]) -> E2EEEncryptionEventPlacement.Slots {
        E2EEEncryptionEventPlacement.place(
            events: app.messaging.encryptionEvents[conversationID] ?? [],
            messages: items.map { (id: $0.id, sentAt: $0.sentAt) },
            hasOlder: app.messaging.threadHasMore[conversationID] ?? false)
    }

    /// Name and avatar in the navigation bar; a direct chat's header opens that profile.
    private var header: some View {
        // Tapping the avatar or name opens Chat Settings.
        Button {
            HapticEngine.shared.play(.navigation)
            showInfo = true
        } label: {
            HStack(spacing: 8) {
                ZStack {
                    ModulaAvatar(initials: headerPeer?.initials ?? "?",
                                 url: headerPeer?.avatarURL, size: 32)
                    // Tempo Chat: the countdown ring in the header too
                    // (spec v1), on the same real expires_at.
                    if let clock = conversation?.tempoClock {
                        TempoCountdownRing(clock: clock, lineWidth: 2)
                            .frame(width: 38, height: 38)
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(headerTitle)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if let mode = headerMode {
                        Label(headerModeLine(mode: mode, clock: conversation?.tempoClock), systemImage: mode.symbol)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .accessibilityIdentifier("messages.conversation.mode")
                    }
                }
                // The iOS 26 toolbar measured this Text at zero width (avatar
                // showed, name never did, with room to spare): take the ideal
                // width, capped so long group titles still truncate.
                .frame(maxWidth: 180, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(headerMode.map { "\(headerTitle), \($0.label)" } ?? headerTitle)
        .accessibilityHint("Opens chat settings")
        .accessibilityIdentifier("messages.conversation.header")
    }

    /// Who the header shows: the record's first participant, or —
    /// when the conversation was opened by route before its record
    /// loaded — the newest incoming sender (B5).
    private var headerPeer: ConversationParticipant? {
        app.messaging.headerPeer(for: conversationID)
    }

    /// Display name (or nickname), then the username/handle if the name is missing.
    private var headerTitle: String {
        if let conversation {
            let titled = app.messaging.title(for: conversation).trimmingCharacters(in: .whitespacesAndNewlines)
            if !titled.isEmpty, titled != "Conversation" { return titled }
        }
        if let person = headerPeer {
            let name = person.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return name }
            let handle = person.handle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !handle.isEmpty { return handle.hasPrefix("@") ? handle : "@\(handle)" }
        }
        return "Conversation"
    }

    @ViewBuilder
    private var thread: some View {
        let items = app.messaging.messages(for: conversationID)
        // Captured with the snapshot, in the same evaluation: every
        // closure below that closes over items (scroll, appear, the
        // parting onDisappear, items change) writes its read anchor
        // under this generation, so a branch rendered for the previous
        // account can never write that account anchor back after a
        // reset cleared the thread and the anchor.
        let threadGeneration = app.messaging.accountGeneration
        // Tempo Chat: at expiry the content is gone. The ended state
        // replaces the thread outright — no message stays on screen.
        if tempoPhase == .ended {
            TempoEndedView()
                .transition(.opacity)
        } else {
        // C1: skeleton / error / starter ↔ thread crossfades instead of popping when the thread loads.
        Group {
        switch app.messaging.threadState[conversationID] ?? .idle {
        case .loading where items.isEmpty:
            MessagesThreadSkeleton()
                .transition(.opacity)
        case .failed(let message) where items.isEmpty:
            ModulaErrorState(message: message) {
                Task { await app.messaging.retryThread(conversationID) }
            }
            .transition(.opacity)
        case _ where items.isEmpty && (app.messaging.encryptionEvents[conversationID] ?? []).isEmpty
            && !hasCallHistory && !callHistoryUnsettled:
            Group {
            if app.messaging.capabilities.send {
                MessageStarterView(conversation: conversation) { text in
                    app.messaging.drafts[conversationID] = text
                    HapticEngine.shared.play(.selection)
                }
            } else {
                ModulaEmptyState(
                    title: "No messages yet",
                    message: "This conversation isn’t available yet.",
                    symbol: "text.bubble"
                )
            }
            }
            .transition(.opacity)
        default:
            ScrollViewReader { proxy in
                withThreadLifecycle(withThreadScroll(ScrollView { threadRows(items: items, proxy: proxy) }, items: items, proxy: proxy, threadGeneration: threadGeneration), items: items, proxy: proxy, threadGeneration: threadGeneration)
            }
            .transition(.opacity)
        }
        }
        .animation(.easeOut(duration: reduceMotion ? 0.1 : 0.2), value: app.messaging.threadState[conversationID])
        .overlay(alignment: .bottom) {
            if tempoPullStage != .idle && !showTempoSlider {
                TempoPullIndicator(stage: tempoPullStage)
                    .padding(.bottom, 14)
                    .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .bottom)))
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if showTempoSlider {
                TempoDurationSliderOverlay(
                    peerName: headerTitle,
                    isStarting: tempoStarting,
                    onStart: { stop in
                        startTempoFromThread(duration: stop.serverDuration)
                    },
                    onCancel: {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                            showTempoSlider = false
                        }
                    }
                )
                .transition(.opacity)
            }
        }
        }
    }



    /// Roadmap #21: a one-time, dismissible card that names the hidden chat gestures and their
    /// visible alternative (touch and hold / VoiceOver actions), with a link to Gesture settings.
    private func withThreadScroll<V: View>(_ content: V, items: [Message], proxy: ScrollViewProxy, threadGeneration: Int) -> some View {
        withThreadGeometry(withThreadFloatingDay(withThreadScrollBasics(content, items: items, proxy: proxy, threadGeneration: threadGeneration), items: items, proxy: proxy, threadGeneration: threadGeneration), items: items, proxy: proxy, threadGeneration: threadGeneration)
    }

    private func withThreadScrollBasics<V: View>(_ content: V, items: [Message], proxy: ScrollViewProxy, threadGeneration: Int) -> some View {
        content
                // Only pin to the newest message while the reader is already there.
                // Leaving this on while scrolling history yanks the thread when content size changes.
                .modifier(BottomAnchorIfNeeded(pinned: isAtBottom && !autoScroll.isPaused))
                .modifier(ChatRotorModifier(items: items, namespace: rotorNamespace, proxy: proxy))
                // A little room under the newest bubble; the composer's safe-area inset (which tracks
                // the keyboard) does the rest, so no big dead gap above the composer.
                .contentMargins(.bottom, 12, for: .scrollContent)
                .scrollBounceBehavior(.always, axes: .vertical)
                .scrollDismissesKeyboard(.interactively)
                .modulaSoftScrollEdge()
                // Hold-to-react: the thread must not scroll under the focused bubble / reaction bar.
                .scrollDisabled(focusRequest != nil)
    }

    private func withThreadFloatingDay<V: View>(_ content: V, items: [Message], proxy: ScrollViewProxy, threadGeneration: Int) -> some View {
        content
                // Floating day chip (Liquid Glass) while scrolling history: fires only when
                // the visible set changes, and only writes state when the day label does.
                .onScrollTargetVisibilityChange(idType: MessageID.self, threshold: 0.3) { ids in
                    let visible = Set(ids)
                    guard !visible.isEmpty, let earliest = items.first(where: { visible.contains($0.id) })?.sentAt else { return }
                    let label = MessageDayLabel.string(for: earliest)
                    if label != floatingDay { floatingDay = label }
                }
                .onScrollPhaseChange { _, phase in
                    let touching = phase == .interacting || phase == .tracking
                    if touching {
                        tempoPullInteracting = true
                    } else if tempoPullInteracting {
                        tempoPullInteracting = false
                        commitTempoPull()
                    }
                    if phase.isScrolling {
                        floatingDayHide?.cancel()
                        if !showsFloatingDay, !isAtBottom { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { showsFloatingDay = true } }
                    } else if showsFloatingDay {
                        floatingDayHide?.cancel()
                        floatingDayHide = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(1400))
                            guard !Task.isCancelled else { return }
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { showsFloatingDay = false }
                        }
                    }
                }
                .overlay(alignment: .top) {
                    if showsFloatingDay, let floatingDay {
                        // Round 60: the floating day stamp is the same shared ModulaLabeledDivider as the
                        // inline day separators (was a one-off glass capsule).
                        MessageTimeSeparator(label: floatingDay)
                            .padding(.horizontal, ModulaLayout.contentInset)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                // Jump to the first message of that day.
                                if let target = items.first(where: { MessageDayLabel.string(for: $0.sentAt) == floatingDay })?.id {
                                    jumpTarget = target
                                    HapticEngine.shared.play(.selection)
                                }
                            }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityHint("Jumps to the first message of this day")
                            .padding(.top, 8)
                            .transition(.opacity.combined(with: .scale(scale: 0.94)))
                            .accessibilityHidden(true)
                    }
                }
    }

    private func withThreadGeometry<V: View>(_ content: V, items: [Message], proxy: ScrollViewProxy, threadGeneration: Int) -> some View {
        content
                // Bottom test from the visible rect, which already accounts for the
                // top and bottom safe-area insets (composer). The old offset formula
                // ignored the bottom inset, so a thread resting at its end — and any
                // short thread that cannot scroll at all — read as "not at bottom"
                // and showed the jump-to-latest chevron.
                .onScrollGeometryChange(for: ThreadBottomGeometry.self) { geo in
                    let visible = geo.visibleRect
                    let scrollable = geo.contentSize.height > visible.height + 1
                    let distance = geo.contentSize.height + geo.contentInsets.bottom - visible.maxY
                    return ThreadBottomGeometry(atBottom: !scrollable || distance <= 80,
                                                awayFromBottom: scrollable && distance > 120)
                } action: { _, geometry in
                    let away = geometry.awayFromBottom
                    if away != isAwayFromBottom {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { isAwayFromBottom = away }
                    }
                    let atBottom = geometry.atBottom
                    guard atBottom != isAtBottom else { return }
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                        isAtBottom = atBottom
                        if atBottom { autoScroll.reachedBottom() }
                    }
                    if atBottom, let last = items.last?.id { app.messaging.markReadLocally(last, in: conversationID, generation: threadGeneration) }
                }
                // Bool output: the action runs only when crossing the 280 pt line, not every frame.
                .onScrollGeometryChange(for: Bool.self) { geo in
                    geo.contentOffset.y < 280
                } action: { _, nearTop in
                    if nearTop { prefetchOlderIfNeeded(y: 0, items: items, proxy: proxy) }
                }
                .onScrollGeometryChange(for: TempoPullStage.self) { geo in
                    guard canStartTempoFromThread, !showTempoSlider else { return .idle }
                    let maxOffset = max(0, geo.contentSize.height - geo.containerSize.height) - geo.contentInsets.top
                    let bottomOverscroll = max(0, geo.contentOffset.y - maxOffset)
                    return TempoPullStage.resolve(pull: bottomOverscroll)
                } action: { previous, next in
                    guard tempoPullInteracting, !tempoStarting, next != tempoPullStage else { return }
                    let crossedSnap = (!previous.isSnapped && next.isSnapped) || (previous != .sliderReady && next == .sliderReady)
                    tempoPullStage = next
                    if crossedSnap {
                        HapticEngine.shared.play(.selection)
                    }
                }

    }

    private var canStartTempoFromThread: Bool {
        guard let peer = headerPeer, !peer.handle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if conversation?.isTempo == true { return false }
        if conversation?.kind == .group { return false }
        return true
    }

    private func commitTempoPull() {
        let stage = tempoPullStage
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)) {
            tempoPullStage = .idle
        }
        switch stage {
        case .idle, .drawing:
            break
        case .tempoReady:
            startTempoFromThread(duration: .oneHour)
        case .sliderReady:
            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)) {
                showTempoSlider = true
            }
        }
    }

    private func startTempoFromThread(duration: TempoDuration) {
        guard let handle = headerPeer?.handle.trimmingCharacters(in: .whitespacesAndNewlines),
              !handle.isEmpty,
              !tempoStarting else { return }
        tempoStarting = true
        Task {
            defer { tempoStarting = false }
            if let created = await app.messaging.startTempoConversation(handle: handle, duration: duration) {
                showTempoSlider = false
                app.navigation.push(.messages(.conversation(created.id)))
            } else {
                ModulaToastCenter.shared.show(
                    app.messaging.actionError ?? "Couldn't start this Tempo Chat.",
                    symbol: "timer.slash", tone: .error)
            }
        }
    }

    private func withThreadLifecycle<V: View>(_ content: V, items: [Message], proxy: ScrollViewProxy, threadGeneration: Int) -> some View {
        content
                // First open lands on the first unread message when the chat has
                // unread incoming messages, otherwise on the newest message
                // (Andrei, 2026-12-21; supersedes the 2026-12-03 newest-only rule).
                // The first unread also renders the "New messages" divider.
                .onAppear {
                    guard !resolvedUnread else { return }
                    resolvedUnread = true
                    firstUnreadID = openingUnreadAnchor(items: items, conversation: conversation)
                    if firstUnreadID == nil, let last = items.last?.id {
                        app.messaging.markReadLocally(last, in: conversationID, generation: threadGeneration)
                    }
                }
                .onDisappear {
                    if isAtBottom, let last = items.last?.id { app.messaging.markReadLocally(last, in: conversationID, generation: threadGeneration) }
                }
                // Follow the conversation only when the reader is already at the end or just sent:
                // never yank someone reading history (respect for the user's place = control).
                // First page on screen (cache, fixture or network): start at the first
                // unread message, or at the newest message when there is none,
                // without animation, exactly once.
                .task(id: items.isEmpty) {
                    guard !items.isEmpty, !didInitialScroll, jumpTarget == nil else { return }
                    didInitialScroll = true
                    _ = autoScroll.observe(ids: items.map(\.id))
                    ModulaSignpost.end("ChatOpen", conversationID)
                    if !resolvedUnread {
                        resolvedUnread = true
                        firstUnreadID = openingUnreadAnchor(items: items, conversation: conversation)
                    } else if firstUnreadID == nil {
                        firstUnreadID = openingUnreadAnchor(items: items, conversation: conversation)
                    }
                    let unread = firstUnreadID
                    try? await Task.sleep(for: .milliseconds(30))
                    var t = Transaction(); t.disablesAnimations = true
                    withTransaction(t) {
                        if let unread, items.contains(where: { $0.id == unread }) {
                            proxy.scrollTo(unread, anchor: .top)
                        } else if !items.isEmpty {
                            proxy.scrollTo(Self.threadBottomID, anchor: .bottom)
                        }
                    }
                }
                .onChange(of: items.map(\.id)) { _, ids in
                    // Find 491: genuinely new tail IDs, each once. A
                    // batch counts its whole batch, an edit or a
                    // deletion counts nothing, and older history paged
                    // in at the top is never news. Following happens
                    // only at the end and unpaused; sending resumes.
                    let fresh = autoScroll.observe(ids: ids)
                    guard !fresh.isEmpty else { return }
                    let freshMessages = items.filter { fresh.contains($0.id) }
                    if freshMessages.contains(where: \.isOwn) {
                        autoScroll.resume()
                        scrollToLatest(items, proxy: proxy)
                        if let last = items.last { app.messaging.markReadLocally(last.id, in: conversationID, generation: threadGeneration) }
                    } else if isAtBottom && !autoScroll.isPaused {
                        scrollToLatest(items, proxy: proxy)
                        if let last = items.last { app.messaging.markReadLocally(last.id, in: conversationID, generation: threadGeneration) }
                    } else {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { autoScroll.noteNew(fresh) }
                    }
                    // Screen effects also play for a fresh incoming 🎉 / "happy birthday" / ❤️ while the chat is open
                    // (never for history, the first page, or old messages arriving late). Overlay is skipped under Reduce Motion.
                    if didInitialScroll, let last = freshMessages.last,
                       let kind = ChatScreenEffect.incoming(text: last.body.text, isOwn: last.isOwn, isDeleted: last.isDeleted, sentAt: last.sentAt) {
                        ChatScreenEffectCenter.shared.play(kind)
                    }
                }
                // The typing dots join the end of the thread; follow them only if the reader is there.
                .onChange(of: app.messaging.typingPeople[conversationID]?.isEmpty == false) { _, typing in
                    guard typing, isAtBottom, !autoScroll.isPaused else { return }
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { proxy.scrollTo("messages.typing", anchor: .bottom) }
                }
                .onChange(of: jumpTarget) { _, target in
                    guard let target else { return }
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.35)) { proxy.scrollTo(target, anchor: .center) }
                    jumpTarget = nil
                }
                // Roadmap #02: the keyboard shrinks the viewport without moving the content, so a
                // reader pinned to the newest message lost it behind the keyboard. Remember "pinned"
                // before the keyboard animates, and re-pin once it is up. Readers in history keep
                // their place (the top of the viewport doesn't move).
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                    pinnedBeforeKeyboard = isAtBottom && !autoScroll.isPaused
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                    guard pinnedBeforeKeyboard else { return }
                    scrollToLatest(items, proxy: proxy)
                }
                // Returning from Chat info: a reader who was at the end comes back at the end,
                // including anything that arrived while the sheet was up.
                .onChange(of: showInfo) { _, open in
                    if open {
                        pinnedBeforeInfo = isAtBottom && !autoScroll.isPaused
                    } else if pinnedBeforeInfo {
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(80))
                            scrollToLatest(items, proxy: proxy)
                        }
                    }
                }
                .overlay(alignment: .bottomLeading) { unreadJump(proxy: proxy) }
                .overlay(alignment: .bottom) { jumpControl(items: items, proxy: proxy) }
                .sheet(item: Binding(
                    get: { replyStackFor.map { IdentifiedMessageID(id: $0) } },
                    set: { replyStackFor = $0?.id }
                )) { wrapper in
                    Group {
                        // Shared-sheet step 5.
                        ModulaSheet(sizing: .form) {
                            replyStackSheet(id: wrapper.id, items: items)
                        }
                        }
                    .modulaSheetStyle()
                }
    }

    // Extracted: the full thread expression exceeds the compiler
    // type-check budget (exact-head compile, #801).
    private func threadRows(items: [Message], proxy: ScrollViewProxy) -> some View {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        olderHeader(items: items, proxy: proxy)
                        let replyCounts = MessageReplyGrouping.counts(in: items)
                        let lastOwnID = items.last(where: \.isOwn)?.id
                        let calls = callSlots
                        let encryptionEvents = encryptionSlots(items: items)
                        // Speed: one Set for search highlighting instead of a linear scan per bubble.
                        let matchIDs: Set<MessageID> = searching ? Set(searchMatches.map(\.id)) : []
                        // Speed: grouping + separators come from a memoised one-pass layout (see MessageThreadLayout).
                        ForEach(MessageThreadLayout.cached(items, for: conversationID).rows) { row in
                            let index = row.index
                            let message = row.message
                            let position = row.position
                            ForEach(calls.before[message.id] ?? []) { record in callRow(record) }
                            ForEach(encryptionEvents.before[message.id] ?? []) { event in
                                E2EEEncryptionEventRow(event: event)
                                    .padding(.vertical, 8)
                                    .id("encryption.\(event.eventID)")
                            }
                            if let label = row.separator {
                                MessageTimeSeparator(label: label)
                                    .padding(.top, index == 0 ? 0 : 12)
                                    .padding(.bottom, 8)
                            }
                            if message.id == firstUnreadID {
                                MessageUnreadSeparator()
                                    .padding(.top, 14)
                                    .padding(.bottom, 6)
                            }
                            let replyCount = replyCounts[message.id] ?? 0
                            let isSelected = selectedMessageIDs.contains(message.id)
                            // Speed: a bubble whose inputs didn't change skips its body when the thread
                            // re-renders (typing dots, a new message, a draft save). Closures read live state.
                            ModulaEquatableRow(key: BubbleRowKey(message: message, position: position, showsStatus: message.id == lastOwnID,
                                                                 selecting: selectingMessages, isSelected: isSelected, replyCount: replyCount)) {
                            MessageBubble(
                                message: message,
                                position: position,
                                showsStatus: message.id == lastOwnID,
                                selecting: selectingMessages,
                                isSelected: isSelected,
                                onToggleSelect: {
                                    if selectedMessageIDs.contains(message.id) { selectedMessageIDs.remove(message.id) }
                                    else { selectedMessageIDs.insert(message.id) }
                                },
                                replyCount: replyCount,
                                onOpenReplies: { replyStackFor = message.id },
                                onFocus: { request in
                                    presentFocus(request)
                                }
                            ) { action in
                                handle(action, message: message)
                            }
                            }
                            .equatable()
                            // Links in this bubble: the browser shows who shared it.
                            .modifier(ModulaChatLinkSenderModifier(sender: message.isOwn ? "you" : message.sender.displayName))
                            .environment(\.modulaChatLinkContext, ModulaChatLinkContext(
                                senderName: message.isOwn ? "you" : message.sender.displayName,
                                chatTitle: conversation?.title
                            ))
                            // The held bubble is lifted into the overlay; leave its slot empty meanwhile.
                            .opacity(focusRequest?.id == message.id ? 0 : 1)
                            .background {
                                if searching, matchIDs.contains(message.id) {
                                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                                        .fill(Color.primary.opacity(MessageSearchHighlight.rowFillOpacity(isCurrent: message.id == currentSearchID)))
                                        .padding(-4)
                                        .allowsHitTesting(false)
                                }
                            }
                            // Roadmap #09: the original of a tapped reply quote glows briefly.
                            .background {
                                if highlightedID == message.id {
                                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                                        .fill(Color.primary.opacity(0.18))
                                        .padding(-6)
                                        .transition(.opacity)
                                }
                            }
                            // …and gives a small nudge so the eye lands on it (still under Reduce Motion).
                            .scaleEffect(highlightedID == message.id && !reduceMotion ? 1.03 : 1,
                                         anchor: message.isOwn ? .trailing : .leading)
                            // Tight spacing inside a run of messages, roomier between senders.
                            .padding(.top, index == 0 ? 0 : (position.startsGroup ? 8 : 2))
                            .id(message.id)
                            .accessibilityRotorEntry(id: message.id, in: rotorNamespace)
                            // New bubbles pop up from their side with a spring; plain fade under Reduce Motion.
                            .transition(reduceMotion
                                ? .opacity
                                : .asymmetric(
                                    insertion: .scale(scale: 0.82, anchor: message.isOwn ? .bottomTrailing : .bottomLeading)
                                        .combined(with: .offset(y: 14))
                                        .combined(with: .opacity),
                                    removal: .opacity.combined(with: .scale(scale: 0.9))))
                        }
                        ForEach(calls.trailing) { record in callRow(record) }
                        ForEach(encryptionEvents.trailing) { event in
                            E2EEEncryptionEventRow(event: event)
                                .padding(.vertical, 8)
                                .id("encryption.\(event.eventID)")
                        }
                        ForEach(app.messaging.systemNotes[conversationID] ?? []) { note in
                            MessagingSystemNoteRow(note: note)
                                .padding(.top, 10)
                                .id(note.id)
                        }
                        if let people = app.messaging.typingPeople[conversationID], !people.isEmpty {
                            MessagesTypingBubble(people: people)
                                .padding(.top, 10)
                                .id("messages.typing")
                                .transition(.opacity)
                        }
                        // Bottom sentinel: scrolling here (anchor .bottom) rests the newest
                        // message / typing dots above the composer stack with breathing room.
                        Color.clear
                            .frame(height: 14)
                            .id(Self.threadBottomID)
                            .accessibilityHidden(true)
                    }
                    // 16 pt side margins (bubbles keep their own max width, so nothing clips).
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    // Send/receive spring: only when the newest message changes (older pages don't animate).
                    .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.78), value: items.last?.id)
                    .scrollTargetLayout()
    }

    @ViewBuilder
    private var gestureTip: some View {
        if !gestureTipDismissed, !app.messaging.messages(for: conversationID).isEmpty {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "hand.tap").font(.title3).foregroundStyle(.primary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Chat shortcuts").font(.subheadline.weight(.semibold))
                    Text("Touch and hold a message for Reply, React, Copy and more. Shortcuts: double-tap to ❤️, swipe right to reply. Tap a quote to see the original.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Gesture settings") {
                        app.navigation.open(.settings(.gestures(.root)))
                    }
                    .font(.caption.weight(.semibold))
                    .accessibilityIdentifier("messages.gestureTip.settings")
                }
                Spacer(minLength: 0)
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { gestureTipDismissed = true }
                } label: {
                    Image(systemName: "xmark").font(.caption.weight(.bold)).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss chat shortcuts")
                .accessibilityIdentifier("messages.gestureTip.dismiss")
            }
            .padding(12)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: false)
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 6)
            .transition(.opacity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("messages.gestureTip")
        }
    }

    /// Endless history: the top row pages in the previous server page and keeps the reader's place.
    @ViewBuilder
    private func olderHeader(items: [Message], proxy: ScrollViewProxy) -> some View {
        if app.messaging.threadHasMore[conversationID] == true {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityLabel("Loading earlier messages")
                .onAppear {
                    let anchor = items.first?.id
                    Task {
                        if await app.messaging.loadOlderMessages(conversationID), let anchor {
                            proxy.scrollTo(anchor, anchor: .top)
                        }
                    }
                }
        }
    }

    /// Find 491: Pause while following; Latest, with the genuinely
    /// new count, while paused or reading history. The count is new
    /// message IDs since the reader stopped following -- not unread,
    /// and no read receipt is inferred from it. Both are real visible
    /// buttons, so assistive tech never needs the scroll gesture.
    @ViewBuilder
    private func jumpControl(items: [Message], proxy: ScrollViewProxy) -> some View {
        if !composerBusy {
            if threadScrollsAway(items: items) {
                let count = autoScroll.newCount
                let liftsAboveFirstUnread = firstUnreadID != nil && count > 0
                // Chevron-only circular Liquid Glass button; a count badge replaces the "Latest" text.
                Button {
                    autoScroll.resume()
                    scrollToLatest(items, proxy: proxy)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                        .modulaGlass(in: Circle(), interactive: true, specular: true)
                        .overlay(alignment: .topTrailing) {
                            if count > 0 {
                                ModulaUnreadIndicator(count: count, tone: .accent, maximum: 99)
                                    .scaleEffect(0.8)
                                    .offset(x: 6, y: -6)
                                    .accessibilityHidden(true)
                            }
                        }
                }
                .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
                .accessibilityIdentifier("messages.jumpToLatest")
                .padding(.bottom, liftsAboveFirstUnread ? 56 : 10)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
                .accessibilityLabel(count > 0 ? "\(count) new messages. Jump to latest" : "Jump to latest message")
            } else if !items.isEmpty {
                HStack {
                    Spacer()
                    ModulaFloatingPill(title: "Pause", symbol: "pause", compact: true, identifier: "messages.pauseAutoScroll") {
                        autoScroll.pause()
                    }
                    .accessibilityLabel("Pause following new messages")
                    .accessibilityHint("New messages stop moving the thread until you choose Latest or send one")
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
                .transition(.opacity)
            }
        }
    }

    /// While the messaging socket is live it pushes message/typing/read events and
    /// `handleRealtime` refetches on each, so the REST re-read is only a 30 s safety
    /// net then. The 4 s cadence is the no-socket fallback. New incoming messages
    /// tap a light haptic.
    private func pollLoop() async {
        #if DEBUG
        if MessagingDebugFixture.isEnabled { return }
        #endif
        while !Task.isCancelled {
            let interval: Duration = app.messaging.realtimeConnected ? .seconds(30) : .seconds(4)
            try? await Task.sleep(for: interval)
            guard !Task.isCancelled else { return }
            guard scenePhase == .active else { continue }
            let added = await app.messaging.pollThread(conversationID)
            if added > 0 {
                HapticEngine.shared.play(.selection)
                announceIncoming(count: added)
            }
        }
    }

    /// Roadmap #09: scroll to (and briefly highlight) the message a reply quotes, when it is in
    /// the loaded history. Otherwise say so plainly rather than reconstructing it.
    private func jumpToOriginal(_ id: MessageID, deleted: Bool, pagesLoaded: Int = 0) {
        let items = app.messaging.messages(for: conversationID)
        guard let original = items.first(where: { $0.id == id }) else {
            // Fix: a quote of an older message used to dead-end at "isn’t loaded". Page back through history
            // (up to 6 pages) until the original turns up, then jump to it.
            if !deleted, pagesLoaded < 6, app.messaging.threadHasMore[conversationID] == true {
                if pagesLoaded == 0 { app.navigation.flash("Finding the original…", symbol: "arrow.up.message") }
                Task { @MainActor in
                    if await app.messaging.loadOlderMessages(conversationID) {
                        jumpToOriginal(id, deleted: deleted, pagesLoaded: pagesLoaded + 1)
                    } else {
                        app.navigation.flash("The original message isn’t loaded", symbol: "text.bubble")
                    }
                }
                return
            }
            app.navigation.flash(deleted ? "The original message was unsent" : "The original message isn’t loaded", symbol: "text.bubble")
            return
        }
        if original.isDeleted {
            app.navigation.flash("The original message was unsent", symbol: "text.bubble")
            return
        }
        HapticEngine.shared.play(.selection)
        jumpTarget = id
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { highlightedID = id }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.4)) { if highlightedID == id { highlightedID = nil } }
        }
        AccessibilityNotification.Announcement("Showing the original message from \(original.isOwn ? "you" : original.sender.displayName)").post()
    }

    /// Roadmap #13: tell VoiceOver users something arrived without moving their focus or
    /// reading the message aloud (they choose when to go and read it).
    private func announceIncoming(count: Int) {
        guard UIAccessibility.isVoiceOverRunning else { return }
        let sender = app.messaging.messages(for: conversationID).last(where: { !$0.isOwn })?.sender.displayName
        let text = count == 1
            ? "New message" + (sender.map { " from \($0)" } ?? "")
            : "\(count) new messages"
        var announcement = AttributedString(text)
        announcement.accessibilitySpeechAnnouncementPriority = .low
        AccessibilityNotification.Announcement(announcement).post()
    }

    private func presentFocus(_ request: MessageFocusRequest) {
        composerFocused = false
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { focusRequest = request }
    }

    private func dismissFocus() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { focusRequest = nil }
    }

    /// C1 (motion-plan spot 7): focus the composer only once the hold-to-react
    /// overlay has finished dismissing (see ChatComposerFocusDelay). Reply /
    /// edit state is set immediately by the caller; only the focus waits, so
    /// the keyboard + reply banner arrive together after the overlay is gone.
    /// Paths without an overlay (swipe-to-reply, keyboard) focus at once.
    private func focusComposerAfterOverlay() {
        guard focusRequest != nil else {
            composerFocused = true
            return
        }
        let delay = ChatComposerFocusDelay.milliseconds(overlayUp: true, reduceMotion: reduceMotion)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(delay))
            composerFocused = true
        }
    }

    static let threadBottomID = "messages.thread.bottom"

    /// Jump-to-latest shows only when the thread can scroll and the reader
    /// has moved up away from the end (see the geometry reader above).
    private func threadScrollsAway(items: [Message]) -> Bool {
        !items.isEmpty && (isAwayFromBottom || (autoScroll.isPaused && !isAtBottom))
    }

    /// Where a freshly opened chat should land: the first unread incoming
    /// message after this device's read anchor. When no local anchor exists
    /// yet but the inbox says the chat has N unread, the Nth-from-last
    /// incoming message starts the unread block.
    private func openingUnreadAnchor(items: [Message], conversation: Conversation?) -> MessageID? {
        if let local = app.messaging.firstUnreadLocally(in: conversationID) { return local }
        guard let unread = conversation?.unreadCount, unread > 0 else { return nil }
        let incoming = items.filter { !$0.isOwn && !$0.isDeleted }
        guard !incoming.isEmpty else { return nil }
        return incoming[max(0, incoming.count - unread)].id
    }

    private func scrollToLatest(_ items: [Message], proxy: ScrollViewProxy) {
        guard !items.isEmpty else { return }
        withAnimation(ModulaMotion.animation(.contentTransition, personality: app.appearance.motion, reduceMotion: reduceMotion)) {
            proxy.scrollTo(Self.threadBottomID, anchor: .bottom)
        }
    }

    private func sendNow() {
        let text = (app.messaging.drafts[conversationID] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // Files staged in the strip: media-only is a real message, and
        // the words beside them are its caption. An edit in progress
        // keeps the text path and leaves the strip staged — an edit
        // has no attachment contract, and silently attaching files to
        // one would be a lie.
        if editing == nil, !app.messaging.stagedAttachments(for: conversationID).isEmpty {
            guard let items = app.messaging.takeStagedAttachments(conversation: conversationID) else { return }
            let target = replyTarget
            var caption = text
            if let quote = replyQuote, target == nil {
                caption = caption.isEmpty ? quote : quote + "\n" + caption
            }
            reply = nil
            replyQuote = nil
            replyTarget = nil
            app.messaging.drafts[conversationID] = ""
            HapticEngine.shared.play(.lightImpact)
            Task {
                guard let sent = await app.messaging.sendChatMedia(
                    items: items, text: caption, conversation: conversationID,
                    viewer: viewer, replyTo: target
                ) else { return }
                if app.messaging.capabilities.deleteOwn, !sent.id.hasPrefix("local-"),
                   !app.messaging.isTreatedAsEncrypted(conversationID) {
                    app.navigation.flash("Message sent", symbol: "arrow.uturn.backward", actionTitle: "Undo") {
                        Task { await app.messaging.unsend(sent) }
                    }
                }
            }
            return
        }
        guard !text.isEmpty else { return }
        if let editing {
            self.editing = nil
            reply = nil
            app.messaging.drafts[conversationID] = ""
            // Audit I02: a late edit failure is held by the store against
            // that message, never written back over the live draft.
            Task {
                if await app.messaging.edit(editing, text: text),
                   let kind = ChatScreenEffect.match(text) { ChatScreenEffectCenter.shared.play(kind) }
            }
            return
        }
        let target = replyTarget
        if let quote = replyQuote, target == nil {
            app.messaging.drafts[conversationID] = quote + "\n" + text
        }
        reply = nil
        replyQuote = nil
        replyTarget = nil
        // The draft changes hands here, before any Task starts: words
        // typed from now on are the next message, and nothing this send
        // does later can read or replace them.
        guard let attempt = app.messaging.takeDraftForSend(conversation: conversationID, replyTo: target) else { return }
        // Find 492: opt-in grace holds the attempt in the local outbox
        // before any fly-in or success signal. The bar above the
        // composer says "Sending in Xs", never "Sent"; a failed hold
        // puts the words back instead of sending or losing them.
        let grace = UndoSendGrace.seconds()
        if grace > 0 {
            if !app.messaging.enqueueGrace(attempt, conversation: conversationID, viewer: viewer, seconds: grace) {
                app.messaging.drafts[conversationID] = ChatGraceOutboxEntry.restoredDraft(
                    held: attempt.text, current: app.messaging.drafts[conversationID] ?? "")
            }
            return
        }
        HapticEngine.shared.play(.lightImpact)
        let cleanText = ModulaLocalSticker.extract(text).text
        // Words, or "GIF" alone: a provider address never flies.
        let flyIn = MessagePreviewText.flyInText(text)
        if !flyIn.isEmpty { launchFlyIn(flyIn) }
        if !cleanText.isEmpty, cleanText.count <= 8 { MessageRecentTokenStore.remember(cleanText) }
        Task {
            // Audit I01: no success island, and no success haptic from it,
            // until the server or the relay has acknowledged the message.
            // The optimistic bubble and the fly-in say sending, not sent.
            guard let sent = await app.messaging.send(attempt, conversation: conversationID, viewer: viewer) else { return }
            // Keyword screen effects celebrate a delivered message, so
            // they wait for the same acknowledgement.
            if let kind = ChatScreenEffect.match(text) { ChatScreenEffectCenter.shared.play(kind) }
            if app.messaging.capabilities.deleteOwn, !sent.id.hasPrefix("local-") {
                app.navigation.flash("Message sent", symbol: "arrow.uturn.backward", actionTitle: "Undo") {
                    Task { await app.messaging.unsend(sent) }
                }
            }
        }
    }

    /// The words lift off the composer and settle into the thread (peak-end: sending feels good).
    /// Roadmap #19: under Reduce Motion the sent words fade out in place instead of
    /// lifting off, so the "sent" confirmation is still there without movement.
    private func launchFlyIn(_ text: String) {
        flyUp = false
        flyText = text
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(16))
            withAnimation(reduceMotion ? .easeOut(duration: 0.28) : .easeOut(duration: 0.32)) { flyUp = true }
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 300 : 340))
            flyText = nil
            flyUp = false
        }
    }

    @ViewBuilder
    /// Fly-in text plus the keyword screen effects, as one overlay (keeps `body` cheap to type-check).
    private var flyOverlayWithEffects: some View {
        ZStack(alignment: .bottomTrailing) {
            ChatScreenEffectOverlay()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
            flyOverlay
        }
    }

    @ViewBuilder
    private var flyOverlay: some View {
        if let flyText {
            Text(flyText)
                .font(.body)
                .lineLimit(3)
                .foregroundStyle(Color.modulaOnPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.modulaPrimaryFill))
                .frame(maxWidth: 280, alignment: .trailing)
                .scaleEffect(reduceMotion || flyUp ? 1 : 0.9, anchor: .bottomTrailing)
                .offset(y: reduceMotion ? 0 : (flyUp ? -96 : 0))
                .opacity(flyUp ? 0 : 1)
                .padding(.trailing, ModulaLayout.contentInset)
                .padding(.bottom, 4)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Hardware keyboard, from the one registry (find 247): ⌘↩ send,
    /// ⌘I chat info, ⌘F find (⌘G / ⇧⌘G step matches), ⌘↓ latest, Esc
    /// closes search or cancels a reply or edit. This view's
    /// onAppear registers the chat claim on ⌘F and its onDisappear
    /// removes it.
    private var keyboardShortcuts: some View {
        Group {
            Button(ModulaShortcutRegistry.chatSend.title) { sendNow() }.modulaShortcut(ModulaShortcutRegistry.chatSend)
            Button(ModulaShortcutRegistry.chatInfo.title) { showInfo = true }.modulaShortcut(ModulaShortcutRegistry.chatInfo)
            Button(ModulaShortcutRegistry.chatCancel.title) {
                if searching { searching = false; searchQuery = ""; searchScope = .all } else { cancelReply() }
            }
            .modulaShortcut(ModulaShortcutRegistry.chatCancel)
            Button(ModulaShortcutRegistry.chatFind.title) { searching = true }.modulaShortcut(ModulaShortcutRegistry.chatFind)
            Button(ModulaShortcutRegistry.chatNextMatch.title) { stepSearch(1) }.modulaShortcut(ModulaShortcutRegistry.chatNextMatch)
            Button(ModulaShortcutRegistry.chatPreviousMatch.title) { stepSearch(-1) }.modulaShortcut(ModulaShortcutRegistry.chatPreviousMatch)
            Button(ModulaShortcutRegistry.chatLatest.title) {
                if let last = app.messaging.messages(for: conversationID).last?.id { jumpTarget = last }
            }
            .modulaShortcut(ModulaShortcutRegistry.chatLatest)
        }
        .modulaKeyboardContext(.chat)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func cancelReply() {
        replyTarget = nil
        if let editing {
            app.messaging.discardFailedEdit(for: editing)
            self.editing = nil
            app.messaging.drafts[conversationID] = ""
        }
        if let replyQuote {
            let prefix = replyQuote + "\n"
            var draft = app.messaging.drafts[conversationID] ?? ""
            if draft.hasPrefix(prefix) {
                draft.removeFirst(prefix.count)
                app.messaging.drafts[conversationID] = draft
            }
        }
        reply = nil
        replyQuote = nil
    }

    private var viewer: ConversationParticipant {
        ConversationParticipant(
            id: app.auth.account?.accountId ?? "me",
            handle: app.auth.account?.primaryHandle ?? "",
            displayName: app.auth.account?.displayName ?? "You",
            avatarURL: nil
        )
    }

    private func handle(_ action: ModulaContextAction, message: Message) {
        switch action.id {
        case "transcript":
            if let attachment = message.voiceAttachment {
                MessageVoiceTranscripts.shared.show(attachment, client: app.client)
            }
        case "translate":
            // On-device Translation popover (iOS 17.4+); nothing is sent to Modula.
            // The words alone, never a sticker token or a GIF address,
            // and no popover at all when there are no words.
            let text = MessagePreviewText.translationText(message.body.text)
            if !text.isEmpty {
                translateText = text
                showTranslate = true
            }
        case "copy":
            // Find 607: Copy and Select text hand over the same
            // body-only words; the quote block is not the sender's.
            UIPasteboard.general.string = ModulaSelectableBody.message(message.body.text)
            HapticEngine.shared.play(.confirmation)
        case "retry":
            Task { await app.messaging.retry(message: message, viewer: viewer) }
        case "forward":
            forwarding = message
        case "remind":
            remindFor = message
        case "reactors":
            reactorsFor = message
        case "receipts":
            receiptsFor = message
        case "speak":
            MessageSpeech.speak(MessagePreviewText.humanText(message.body.text))
        case "reply" where app.messaging.capabilities.reply:
            replyTarget = message
            replyQuote = nil
            let who = message.isOwn ? "yourself" : message.sender.displayName
            reply = ModulaComposerReply(title: "Replying to \(who)", excerpt: MessagePreviewText.plain(message.body.text))
            focusComposerAfterOverlay()
            HapticEngine.shared.play(.selection)
        case "edit":
            editing = message
            replyTarget = nil
            // Audit I02: an edit the server refused is waiting on this
            // message, so editing it again starts from those words.
            let editText = app.messaging.failedEditText(for: message) ?? message.body.text
            app.messaging.drafts[conversationID] = editText
            reply = ModulaComposerReply(title: "Editing message", excerpt: MessagePreviewText.plain(editText))
            focusComposerAfterOverlay()
        case "delete":
            unsending = message
        case "star":
            app.messaging.toggleSaved(message)
        case "pinMessage":
            HapticEngine.shared.play(.selection)
            Task { await app.messaging.toggleMessagePin(message) }
        case "replayEffect":
            if let kind = ChatScreenEffect.match(message.body.text) { ChatScreenEffectCenter.shared.play(kind) }
        case "editHistory":
            editHistoryFor = message
        case "report":
            // Audit R8 / design section 10.2: reporting from an
            // encrypted chat discloses the message's decrypted content
            // to Modula, so it goes through the preview-and-confirm
            // dialog first. Plaintext chats keep the existing
            // immediate generic report.
            if message.id.hasPrefix("e2ee-") {
                disclosureReportFor = message
            } else {
                Task { _ = await app.messaging.report(message: message) }
            }
        case "pinMessage":
            MessagingExtras.shared.togglePin(message)
            HapticEngine.shared.play(.confirmation)
        case "selectText":
            selectingText = IdentifiedMessageText(text: ModulaSelectableBody.message(message.body.text))
        case "shareMessage":
            sharingText = IdentifiedMessageText(text: MessagePreviewText.humanText(MessageQuoteText.split(message.body.text).body))
        case let id where id.hasPrefix("remind:"):
            if let option = MessageReminderOption(rawValue: String(id.dropFirst(7))) {
                let title = conversation.map { app.messaging.title(for: $0) } ?? "Chat"
                HapticEngine.shared.play(.confirmation)
                Task { await MessagingExtras.shared.remind(about: message, chatTitle: title, option: option) }
            }
        case let id where id.hasPrefix("react:"):
            let emoji = String(id.dropFirst(6))
            MessageRecentTokenStore.rememberReaction(emoji)
            HapticEngine.shared.play(.confirmation)
            Task { await app.messaging.toggleReaction(emoji, on: message) }
        case let id where id.hasPrefix("jumpReply:"):
            jumpToOriginal(MessageID(id.dropFirst(10)), deleted: message.replyTo?.deleted == true)
        case "reply":
            // Swipe-to-reply (Settings → Gestures): quote the message into the composer.
            // There is no reply-to field on POST /v1/conversations/:id/messages, so the quote stays in the text.
            let quoted = message.body.text
                .split(separator: "\n", omittingEmptySubsequences: false)
                .prefix(3)
                .map { "> " + $0 }
                .joined(separator: "\n")
            let who = message.sender.handle.isEmpty ? message.sender.displayName : "@\(message.sender.handle)"
            reply = ModulaComposerReply(title: "Replying to \(who)", excerpt: MessagePreviewText.plain(message.body.text))
            // The quote is added when sending, so the field only holds what you type.
            replyQuote = quoted
            focusComposerAfterOverlay()
            HapticEngine.shared.play(.selection)
        default:
            break
        }
    }

    private var searchMatches: [Message] {
        let items = app.messaging.messages(for: conversationID)
        let query = searchQuery
        let scope = searchScope
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, scope == .all { return [] }
        return items.filter { scope.matches($0, query: query, starredIDs: app.messaging.starredIDs, senderNeedle: nil) }
    }

    private var currentSearchID: MessageID? {
        let items = searchMatches
        guard !items.isEmpty else { return nil }
        let i = ((searchIndex % items.count) + items.count) % items.count
        return items[i].id
    }

    private func stepSearch(_ step: Int) {
        let items = searchMatches
        guard !items.isEmpty else { return }
        searchIndex = ((searchIndex + step) % items.count + items.count) % items.count
        jumpTarget = items[searchIndex].id
    }

    /// Server hits for the in-chat search: only while searching this chat, and only
    /// the hits the server returned for this conversation (never another chat's).
    private var showThreadHistory: Bool {
        searching && app.messaging.capabilities.historySearch
            && !app.messaging.isTreatedAsEncrypted(conversationID)
            && app.messaging.threadSearchConversationID == conversationID
            && app.messaging.threadSearchState != .idle
    }

    /// One-line caption in the compact search bar. An empty glass card is never shown for "no hits yet".
    private var threadHistoryCaption: String? {
        // Find 181a: the truth for a chat the server cannot read, in
        // place of "Also searches your full history on the server".
        if app.messaging.isTreatedAsEncrypted(conversationID) {
            return MessagingStore.encryptedSearchCaption
        }
        guard app.messaging.capabilities.historySearch else {
            return "Search covers the messages loaded on this device."
        }
        if !showThreadHistory {
            return searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Also searches your full history on the server."
                : "Searching your full history…"
        }
        switch app.messaging.threadSearchState {
        case .loading, .refreshing:
            return "Searching your full history…"
        case .failed(let message):
            return message
        case .loaded:
            let n = app.messaging.threadSearchHits.count
            if n == 0 { return "Nothing older in your full history matches." }
            if n == 1 { return "1 older match in your full history." }
            return "\(n) older matches in your full history."
        case .idle:
            return "Also searches your full history on the server."
        }
    }

    /// Only reveal the compact hit list when there is something to tap.
    private var showThreadHistoryList: Bool {
        showThreadHistory && !app.messaging.threadSearchHits.isEmpty
    }

    private var threadHistoryHits: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("From your full history")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if app.messaging.threadSearchState == .loading { ProgressView() }
            }
            if case .failed(let message) = app.messaging.threadSearchState {
                Text(message).font(.caption).foregroundStyle(.secondary)
            } else if app.messaging.threadSearchHits.isEmpty, app.messaging.threadSearchState == .loaded {
                Text("Nothing in your full history matches.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(app.messaging.threadSearchHits) { hit in
                            Button {
                                Task { await jumpToHistoryHit(hit) }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(hit.isOwn ? "You" : hit.sender.displayName)
                                            .font(.subheadline.weight(.semibold))
                                        Spacer()
                                        Text(MessageTimeline.label(for: hit.sentAt))
                                            .font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Text(hit.kind == .voice && hit.snippet.isEmpty ? "Voice note" : hit.snippet)
                                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        if app.messaging.threadSearchHasMore {
                            Button("Load more results") { Task { await app.messaging.loadMoreThreadSearch() } }
                                .font(.caption.weight(.semibold))
                                .padding(.vertical, 4)
                        }
                    }
                }
                .frame(maxHeight: 160)
            }
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.vertical, 4)
    }

    /// A server hit may predate the loaded thread: page older messages in until it
    /// is on screen, then jump to it. Capped so a missing hit can't spin forever;
    /// if it never loads, the search simply stays open (no fake jump).
    private func jumpToHistoryHit(_ hit: HistorySearchHit) async {
        for _ in 0..<20 {
            if app.messaging.messages(for: conversationID).contains(where: { $0.id == hit.id }) { break }
            guard app.messaging.threadHasMore[conversationID] == true else { break }
            guard await app.messaging.loadOlderMessages(conversationID) else { break }
        }
        if app.messaging.messages(for: conversationID).contains(where: { $0.id == hit.id }) {
            jumpTarget = hit.id
        }
    }

    private func prefetchOlderIfNeeded(y: CGFloat, items: [Message], proxy: ScrollViewProxy) {
        guard y < 280, app.messaging.threadHasMore[conversationID] == true, !prefetchingOlder else { return }
        prefetchingOlder = true
        let anchor = items.first?.id
        Task {
            if await app.messaging.loadOlderMessages(conversationID), let anchor {
                proxy.scrollTo(anchor, anchor: .top)
            }
            prefetchingOlder = false
        }
    }

    @ViewBuilder
    private func unreadJump(proxy: ScrollViewProxy) -> some View {
        if let target = firstUnreadID, threadScrollsAway(items: app.messaging.messages(for: conversationID)) {
            Button {
                HapticEngine.shared.play(.selection)
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.28)) {
                    proxy.scrollTo(target, anchor: .top)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up")
                    Text("First unread")
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
            .modulaGlass(in: Capsule(), interactive: true)
            // C1: same entrance as the jump-to-latest pill — no more popping in/out.
            .transition(reduceMotion ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
            .padding(.leading, ModulaLayout.contentInset)
            .padding(.bottom, 6)
            .accessibilityLabel("Jump to first unread message")
            .accessibilityIdentifier("messages.jumpToFirstUnread")
        }
    }

    private func copySelectedMessages() {
        let items = app.messaging.messages(for: conversationID).filter { selectedMessageIDs.contains($0.id) }
        let text = items.map { message in
            "\(message.isOwn ? "You" : message.sender.displayName): \(MessagePreviewText.plain(message.body.text))"
        }.joined(separator: "\n")
        guard !text.isEmpty else { return }
        UIPasteboard.general.string = text
        HapticEngine.shared.play(.confirmation)
        app.navigation.flash("Copied \(items.count == 1 ? "message" : "\(items.count) messages")", symbol: "doc.on.doc")
    }

    private func forwardSelectedMessages() {
        let items = app.messaging.messages(for: conversationID).filter { selectedMessageIDs.contains($0.id) }
        guard let first = items.first else { return }
        if items.count == 1 {
            forwarding = first
        } else {
            copySelectedMessages()
            app.navigation.flash("Copied \(items.count) messages. Forward them one at a time.", symbol: "arrowshape.turn.up.right")
        }
    }

    private func starSelectedMessages() {
        let items = app.messaging.messages(for: conversationID).filter { selectedMessageIDs.contains($0.id) }
        guard !items.isEmpty else { return }
        for message in items where !app.messaging.isStarred(message.id) {
            app.messaging.toggleStar(message.id)
        }
        HapticEngine.shared.play(.confirmation)
        app.navigation.flash(items.count == 1 ? "Starred" : "Starred \(items.count) messages", symbol: "star")
    }

    private func deleteSelectedMessages() {
        let own = app.messaging.messages(for: conversationID).filter {
            selectedMessageIDs.contains($0.id) && $0.isOwn && !$0.id.hasPrefix("local-") && !$0.isDeleted
        }
        guard let first = own.first, app.messaging.capabilities.deleteOwn else {
            app.navigation.flash("You can only unsend your own messages.", symbol: "trash")
            return
        }
        unsending = first
    }

    @ViewBuilder
    private func replyStackSheet(id: MessageID, items: [Message]) -> some View {
        let replies = MessageReplyGrouping.replies(to: id, in: items)
        NavigationStack {
            List(replies) { message in
                Button {
                    replyStackFor = nil
                    jumpToOriginal(message.id, deleted: message.isDeleted)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(message.isOwn ? "You" : message.sender.displayName)
                            .font(.subheadline.weight(.semibold))
                        Text(MessagePreviewText.plain(message.body.text))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle(replies.count == 1 ? "1 reply" : "\(replies.count) replies")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { replyStackFor = nil } } }
        }
    }
}

/// Position of a bubble inside a run of consecutive messages from the
/// same sender (within a few minutes). Drives corner shape, spacing and
/// whether the incoming avatar is shown (only on the last bubble).
enum MessageGroupPosition: Sendable {
    case single, first, middle, last

    var startsGroup: Bool { self == .single || self == .first }
    var endsGroup: Bool { self == .single || self == .last }

    static func resolve(index: Int, in items: [Message]) -> MessageGroupPosition {
        func joined(_ a: Message, _ b: Message) -> Bool {
            a.sender.id == b.sender.id
                && a.isOwn == b.isOwn
                && abs(b.sentAt.timeIntervalSince(a.sentAt)) < 5 * 60
                // Fix: two messages either side of midnight got a day separator between them but were still
                // drawn as one joined run (tail and corners connected across the label).
                && Calendar.current.isDate(a.sentAt, inSameDayAs: b.sentAt)
        }
        let current = items[index]
        let joinsPrevious = index > 0 && joined(items[index - 1], current)
        let joinsNext = index + 1 < items.count && joined(current, items[index + 1])
        switch (joinsPrevious, joinsNext) {
        case (false, false): return .single
        case (false, true): return .first
        case (true, true): return .middle
        case (true, false): return .last
        }
    }
}


/// Emoji-only messages (1–3 emoji, nothing else) render large and bubble-free, iMessage style.
enum MessageJumboEmoji {
    /// 48 / 40 / 34 pt for one / two / three emoji; nil for anything else.
    static func pointSize(for text: String) -> CGFloat? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 12 else { return nil }
        let glyphs = trimmed.filter { !$0.isWhitespace }
        guard (1...3).contains(glyphs.count), glyphs.allSatisfy(isEmoji) else { return nil }
        switch glyphs.count {
        case 1: return 48
        case 2: return 40
        default: return 34
        }
    }

    /// A character that shows as an emoji: emoji presentation by default, or an emoji scalar with a modifier /
    /// variation selector / ZWJ sequence (so "1" or "#" alone don't count, but "❤️" and "👍🏽" do).
    static func isEmoji(_ character: Character) -> Bool {
        guard let first = character.unicodeScalars.first, first.properties.isEmoji else { return false }
        return first.properties.isEmojiPresentation || character.unicodeScalars.count > 1
    }
}

/// Which message attachments draw as tiles in the bubble.
enum MessageAttachmentTiles {
    static func visible(_ attachments: [MessageAttachment]) -> [MessageAttachment] {
        // Everything the message carried: a sealed blob has no URL yet,
        // a file is not a tile with a picture, and an unknown type must
        // say so rather than vanish. Voice notes never come through
        // here; their player owns the bubble.
        attachments
    }

    static func aspect(_ attachment: MessageAttachment) -> CGFloat? {
        guard let w = attachment.width, let h = attachment.height, w > 0, h > 0 else { return nil }
        return CGFloat(w) / CGFloat(h)
    }
}

struct IdentifiedMessageID: Identifiable {
    let id: MessageID
}

struct ThreadBottomGeometry: Equatable {
    var atBottom: Bool
    var awayFromBottom: Bool
}

struct BottomAnchorIfNeeded: ViewModifier {
    var pinned: Bool
    func body(content: Content) -> some View {
        content.defaultScrollAnchor(pinned ? .bottom : nil)
    }
}

/// Leaf composer so typing does not redraw the thread. Drafts are flushed on send and when the dock disappears.
struct ConversationComposerDock: View {
    let conversationID: ConversationID
    var reply: ModulaComposerReply?
    var onCancelReply: () -> Void
    var focus: Binding<Bool>
    var busy: Binding<Bool> = .constant(false)
    var onSend: () -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var text = ""
    @State private var pendingStickers: [PendingChatSticker] = []
    @State private var pendingGif: PendingChatGif?
    @State private var sentStickerIDs: Set<UUID> = []
    @State private var sentGifID: UUID?
    @State private var panelTabRequest: ModulaComposerMediaPanel.Tab? = nil
    @State private var recent = MessageRecentTokenStore.load()
    @State private var saveTask: Task<Void, Never>?
    /// Owned here so panel picks insert at the caret, not the end (I12).
    @State private var editor = ModulaRichEditorController()
    @State private var mentionQuery: String?
    @State private var schedulingText: String?
    @State private var showsScheduled = false
    @State private var showsMoliboo = false
    @State private var mediaStage: ComposeMediaStage = .collapsed
    @State private var showsFileImporter = false
    @StateObject private var photoLibrary = ModulaPhotoLibraryModel(includeVideos: true)
    /// The account generation this field and strip were loaded under.
    /// Nil until the first load, so nothing is ever written unowned.
    @State private var draftGeneration: Int?

    private var f4: MessagingFeatures4 { app.messaging.capabilities.features4 }

    var body: some View {
        VStack(spacing: 0) {
            scheduledChip
            // One row attached to the composer: GIF · recent stickers · suggested replies.
            // The attach tray, stickers or a recording own the dock, so the
            // quick replies and the row step away instead of stacking above
            // the tray; suggestions also hide while typing.
            if !busy.wrappedValue {
                quickReplyStrip
                // Keyboard up, the Moliboo / GIF pills step away: as
                // floating glass they sat straight over the newest
                // message and the words bled through them (Andrei's
                // 2026-12-16 screenshot). GIF and stickers stay one tap
                // away in the + tray while typing, recents and suggested
                // replies already hid on focus, and the row returns whole
                // when the keyboard goes down.
                if !focus.wrappedValue {
                    accessoryRow
                        .transition(.opacity)
                }
            }
            MessagePendingStickersStrip(stickers: pendingStickers, gif: pendingGif, onRemove: removePendingSticker, onRemoveGif: { pendingGif = nil })
            ChatAttachmentStage(conversationID: conversationID, stage: $mediaStage, photoLibrary: photoLibrary)
            if !app.messaging.stagedAttachments(for: conversationID).isEmpty {
                Text("Attachments aren't saved in the draft — send them before closing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.bottom, 2)
                    .accessibilityIdentifier("messages.attachments-not-saved")
            }
            composerField
        }
        .onAppear { loadDraftIntoComposer() }
        .task(id: conversationID) {
            await app.messaging.loadScheduled(conversationID)
            if app.messaging.quickReplies.isEmpty { await app.messaging.loadQuickReplies() }
        }
        .sheet(item: Binding(get: { schedulingText.map(ScheduleDraft.init) }, set: { schedulingText = $0?.text })) { draft in
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    ScheduleMessageSheet(text: draft.text, features: f4) { date in
                        Task {
                            if await app.messaging.schedule(draft.text, in: conversationID, at: date) {
                                text = ""
                                pendingStickers = []
                                pendingGif = nil
                                if let draftGeneration {
                                    app.messaging.writeDraft("", for: conversationID, generation: draftGeneration)
                                }
                            }
                        }
                    }
                }
                }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsScheduled) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    ScheduledMessagesSheet(conversationID: conversationID)
                }
                }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsMoliboo) {
            Group {
                ModulaSheet(sizing: .form) {
                    // Only the encryption fact crosses into the sheet, and
                    // Insert lands in the draft at the caret through the
                    // same path as every other composer pick. Nothing here
                    // can send: Send stays the user's own tap.
                    MolibooComposerSheet(
                        isEncrypted: app.messaging.isTreatedAsEncrypted(conversationID)
                    ) { piece in
                        insert(piece)
                        focus.wrappedValue = true
                    }
                }
                }
            .modulaSheetStyle()
        }
        .onChange(of: conversationID) { _, _ in
            flushDraft()
            loadDraftIntoComposer()
        }
        .onChange(of: text) { _, new in
            scheduleDraft(new)
            if !new.isEmpty { app.messaging.noteTyping(conversationID) }
        }
        .onChange(of: app.messaging.drafts[conversationID] ?? "") { _, stored in
            handleStoredDraftChange(stored)
        }
        .onDisappear { flushDraft() }
        .fileImporter(
            isPresented: $showsFileImporter,
            allowedContentTypes: ChatAttachmentTray.fileTypes,
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                Task { await app.messaging.stageChatFiles(urls, conversation: conversationID) }
            }
        }
    }

    /// Suggested replies only while the field is empty and the keyboard is down.
    private var replySuggestions: [String] {
        guard !focus.wrappedValue, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let last = app.messaging.messages(for: conversationID).last, !last.isOwn else { return [] }
        return MessageSmartReplies.suggestions(for: last.body.text)
    }

    private var accessoryRow: some View {
        let suggestions = replySuggestions
        let tokens = focus.wrappedValue ? [] : recent
        return ScrollView(.horizontal, showsIndicators: false) {
            ModulaGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    // Find 28: Moliboo summoned in the composer. The sheet
                    // is handed no chat content at all (MolibooComposer.swift).
                    Button { showsMoliboo = true } label: {
                        Label("Moliboo", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: .selection))
                    .modulaGlass(in: Capsule(), interactive: true)
                    .accessibilityLabel("Ask Moliboo to find")
                    .accessibilityHint("Finds identities, posts and modules to put in your draft")
                    .accessibilityIdentifier("messages.composer.moliboo")
                    Button { panelTabRequest = .gifs } label: {
                        Text("GIF")
                            .font(.subheadline.weight(.bold))
                            .padding(.horizontal, 14)
                            .frame(minWidth: 52, minHeight: 36)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: .selection))
                    .modulaGlass(in: Capsule(), interactive: true)
                    .accessibilityLabel("GIFs")
                    .accessibilityIdentifier("messages.composer.gif")
                    ForEach(tokens, id: \.self) { token in
                        Button { insertToken(token) } label: {
                            MessageRecentTokenLabel(token: token)
                                .frame(minWidth: 36, minHeight: 36)
                                .padding(.horizontal, 6)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: .selection))
                        .modulaGlass(in: Capsule(), interactive: true)
                        .accessibilityLabel("Insert \(ChatPendingStickers.recentTokenLabel(token))")
                    }
                    // Round 60: suggested replies read as their own little group: a quiet sparkle,
                    // then compact chips that pop in one after another (fade only under Reduce Motion).
                    if !suggestions.isEmpty {
                        Image(systemName: "sparkles")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 4)
                            .accessibilityHidden(true)
                    }
                    ForEach(Array(suggestions.enumerated()), id: \.element) { offset, option in
                        Button {
                            text = option
                            focus.wrappedValue = true
                            HapticEngine.shared.play(.selection)
                        } label: {
                            Text(option)
                                .font(.footnote.weight(.semibold))
                                .fixedSize()
                                .padding(.horizontal, 13)
                                .frame(minHeight: 36)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
                        .modulaGlass(in: Capsule(), interactive: true)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
                        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8).delay(Double(offset) * 0.04), value: suggestions)
                        .accessibilityLabel("Suggested reply: \(option)")
                        .accessibilityHint("Puts this reply in the message box")
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
            }
        }
        .modulaHorizontalRail()
        .scrollClipDisabled()
        .padding(.top, 6)
        .padding(.bottom, -2)
        .animation(.easeOut(duration: reduceMotion ? 0.1 : 0.2), value: suggestions)
        .accessibilityIdentifier("messages.smartReplies")
    }

    /// "2 scheduled" glass chip above the composer; opens the per-chat list.
    @ViewBuilder
    private var scheduledChip: some View {
        let pending = f4.scheduled ? app.messaging.scheduled(for: conversationID) : []
        if !pending.isEmpty {
            Button { showsScheduled = true } label: {
                Label(pending.count == 1 ? "1 scheduled" : "\(pending.count) scheduled", systemImage: "calendar.badge.clock")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 32)
                    .contentShape(Capsule())
            }
            .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: .selection))
            .modulaGlass(in: Capsule(), interactive: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 6)
            .accessibilityHint("Shows messages waiting to send")
            .accessibilityIdentifier("messages.scheduled.chip")
        }
    }

    /// Typing "/" shows matching quick replies; tapping one replaces the shortcut with its text.
    @ViewBuilder
    private var quickReplyStrip: some View {
        let hits = f4.quickReplies ? QuickReplyMatcher.matches(app.messaging.quickReplies, text: text) : []
        if !hits.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                ModulaGlassGroup(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(hits) { reply in
                            Button {
                                text = reply.text
                                focus.wrappedValue = true
                                HapticEngine.shared.play(.selection)
                            } label: {
                                HStack(spacing: 6) {
                                    Text("/\(reply.shortcut)").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                    Text(reply.text).font(.subheadline).lineLimit(1).frame(maxWidth: 180, alignment: .leading)
                                }
                                .padding(.horizontal, 14)
                                .frame(minHeight: 36)
                                .contentShape(Capsule())
                            }
                            .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
                            .modulaGlass(in: Capsule(), interactive: true)
                            .accessibilityLabel("Quick reply \(reply.shortcut): \(reply.text)")
                        }
                    }
                    .padding(.horizontal, ModulaLayout.contentInset)
                }
            }
            .modulaHorizontalRail()
            .scrollClipDisabled()
            .padding(.top, 6)
            .transition(.opacity)
            .accessibilityIdentifier("messages.quickReplies")
        }
    }

    /// Emoji, GIF URLs, sticker emoji and recent tokens, at the caret and
    /// kept clear of the words on either side (I12). Appending is only the
    /// no-editor fallback, and never happens over an IME composition.
    private func insert(_ piece: String) {
        guard !editor.insert(piece, separated: true), !editor.hasMarkedText else { return }
        if text.isEmpty {
            text = piece
        } else {
            text += (text.hasSuffix(" ") ? "" : " ") + piece
        }
    }

    /// The chat attach tray: only options with a working chat path.
    /// Photo, Camera and File landed 2026-12-14 and are
    /// capability-gated per conversation — plain photo/video where the
    /// server reports it, files only where it advertises them, and in
    /// an encrypted chat only the sealed pipeline or a shut tile with
    /// the reason. GIF, Sticker and Faces open the shared panel, Link
    /// and Code finish inside the field, and Voice note records when
    /// the capability is real.
    private var chatAttachmentOptions: [ModulaComposerAttachmentOption] {
        typealias O = ModulaComposerAttachmentOption
        let access = app.messaging.chatMediaAccess(for: conversationID)
        var options = ChatAttachmentTray.mediaOptions(
            access: access,
            full: app.messaging.stagedAttachments(for: conversationID).count >= access.maxAttachments
                && access.maxAttachments > 0
        )
        options += [
            O(id: "gif", title: "GIF", systemImage: "play.square.stack", tint: .purple),
            O(id: "sticker", title: "Sticker", systemImage: "seal", tint: .orange),
            O(id: "faces", title: "Faces", systemImage: "textformat.abc.dottedunderline", tint: .teal),
        ]
        if app.messaging.capabilities.voiceNotes {
            options.append(O(id: "voice", title: "Voice note", systemImage: "waveform", tint: .red))
        }
        options += [
            O(id: "link", title: "Link", systemImage: "link", tint: .blue),
            O(id: "code", title: "Code", systemImage: "chevron.left.forwardslash.chevron.right", tint: .gray),
        ]
        return options
    }

    private func handleAttachmentOption(_ option: ModulaComposerAttachmentOption) {
        switch option.id {
        case "chat-photo":
            focus.wrappedValue = false
            mediaStage = .library
        case "chat-camera":
            focus.wrappedValue = false
            mediaStage = .camera
        case "chat-file": showsFileImporter = true
        case "gif": panelTabRequest = .gifs
        case "sticker": panelTabRequest = .stickers
        case "faces": panelTabRequest = .kaomoji
        default: break
        }
    }

    /// The composer itself, split out of the dock body so the type checker
    /// sees two smaller expressions instead of one giant one.
    private var composerField: some View {
        MessageComposer(
            text: $text,
            canSend: app.messaging.capabilities.send,
            hasSendableStagedContent: ChatPendingStickers.hasSendableContent(stickers: pendingStickers, gif: pendingGif),
            showsAttachments: true,
            showsFormatting: true,
            largeText: dynamicTypeSize.isAccessibilitySize,
            reply: reply,
            onCancelReply: onCancelReply,
            focus: focus,
            mentionSuggestions: app.messaging.mentionCandidates(in: conversationID, query: mentionQuery),
            onMentionQuery: app.messaging.capabilities.mentions ? { mentionQuery = $0 } : nil,
            onVoiceNote: app.messaging.capabilities.voiceNotes ? { note in
                Task { await app.messaging.sendVoice(note, conversation: conversationID, viewer: dockViewer) }
            } : nil,
            voiceNoteDestination: app.messaging.conversation(id: conversationID).map { app.messaging.title(for: $0) },
            // Audit R1 (fix round, blocker B2): no scheduling affordance
            // in a conversation treated as encrypted; the store refuses
            // scheduling there too (MessagingStore.schedule).
            onSchedule: f4.scheduled && !app.messaging.isTreatedAsEncrypted(conversationID) ? { schedulingText = combinedDraft } : nil,
            attachmentOptions: chatAttachmentOptions,
            onAttachmentOption: handleAttachmentOption,
            stagedAttachments: app.messaging.stagedAttachments(for: conversationID).map(\.composerAttachment),
            onRemoveStagedAttachment: { app.messaging.removeStagedAttachment($0.id, conversation: conversationID) },
            showsMascot: app.messaging.messages(for: conversationID).isEmpty,
            onBusyChange: { value in
                withAnimation(.easeOut(duration: reduceMotion ? 0.1 : 0.2)) { busy.wrappedValue = value }
            },
            onPickEmoji: { insert($0) },
            onPickSticker: { addSticker($0) },
            onPickGif: { pickGif($0) },
            onPickMediaURL: { pickMediaURL($0) },
            requestedPanelTab: $panelTabRequest,
            editorController: editor,
            onSend: flushAndSend
        )
    }

    private func removePendingSticker(_ pending: PendingChatSticker) {
        pendingStickers.removeAll { $0.id == pending.id }
    }

    /// Local stickers wait in the strip; server-pack stickers stay emoji text.
    private func addSticker(_ sticker: ModulaSticker) {
        if ModulaLocalSticker.from(sticker) != nil {
            guard pendingStickers.count < ChatPendingStickers.maxStickers else { return }
            pendingStickers.append(PendingChatSticker(sticker: sticker))
            HapticEngine.shared.play(.selection)
        } else {
            insert(sticker.emoji)
        }
    }

    /// A GIF waits in the strip as artwork, like a sticker; its address
    /// is assembled only into the stored draft and the send text. One
    /// per message, so a new pick replaces the staged one.
    private func pickGif(_ gif: ModulaGif) {
        pendingGif = PendingChatGif(url: gif.url, previewURL: gif.previewURL)
        MessageRecentTokenStore.remember(gif.url.absoluteString)
        recent = MessageRecentTokenStore.load()
        HapticEngine.shared.play(.selection)
    }

    /// Chat has no photo-send pipeline: a module media pick that is a
    /// GIF stages like one, anything else lands as its URL in the draft
    /// text, remembered in the recent strip.
    private func pickMediaURL(_ url: URL) {
        if ChatGifLink.isGIF(url) {
            pendingGif = PendingChatGif(url: url)
        } else {
            insert(url.absoluteString)
        }
        MessageRecentTokenStore.remember(url.absoluteString)
        recent = MessageRecentTokenStore.load()
    }

    private func insertToken(_ token: String) {
        if let url = ChatGifLink.url(fromToken: token) {
            pendingGif = PendingChatGif(url: url)
            HapticEngine.shared.play(.selection)
        } else if let local = ChatPendingStickers.stickerToken(token) {
            // A full strip drops the pick, like a panel pick; it must never
            // fall back to the raw token in the field.
            guard pendingStickers.count < ChatPendingStickers.maxStickers else { return }
            pendingStickers.append(PendingChatSticker(sticker: local.asSticker))
            HapticEngine.shared.play(.selection)
        } else if let unavailable = ChatPendingStickers.unavailableToken(token) {
            guard pendingStickers.count < ChatPendingStickers.maxStickers else { return }
            pendingStickers.append(.unavailable(token: unavailable))
            HapticEngine.shared.play(.selection)
        } else {
            insert(token)
        }
    }

    /// Tokens plus typed text; the single shape the draft store holds, so every
    /// load can pull the tokens back into the strip.
    private var combinedDraft: String {
        ChatPendingStickers.combinedText(typed: text, stickers: pendingStickers, gif: pendingGif)
    }

    private func loadDraftIntoComposer() {
        // Adopt the current generation only together with the current
        // account's stored draft: the field never carries one account's
        // words under another account's generation.
        draftGeneration = app.messaging.accountGeneration
        let content = ChatPendingStickers.extractContent(app.messaging.drafts[conversationID] ?? "")
        text = content.text
        pendingStickers = content.stickers
        pendingGif = content.gif
    }

    /// The store changed under the composer: our own write (ignore), a cleared
    /// draft after a send (drop only the stickers that were in flight, so a
    /// sticker picked while the send was away survives), or an outside write
    /// (reload the field and the strip from it).
    private func handleStoredDraftChange(_ stored: String) {
        if stored == combinedDraft { return }
        if stored.isEmpty {
            pendingStickers.removeAll { sentStickerIDs.contains($0.id) }
            sentStickerIDs = []
            if pendingGif?.id == sentGifID { pendingGif = nil }
            sentGifID = nil
            text = ""
        } else {
            loadDraftIntoComposer()
        }
    }

    private func scheduleDraft(_ value: String) {
        saveTask?.cancel()
        // Captured now, checked by the store at the write: an account
        // reset inside the 280 ms window refuses this save outright.
        guard let generation = draftGeneration else { return }
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            let combined = ChatPendingStickers.combinedText(typed: value, stickers: pendingStickers, gif: pendingGif)
            app.messaging.writeDraft(combined, for: conversationID, generation: generation)
        }
    }

    private func flushDraft() {
        saveTask?.cancel()
        // The parting flush is the dangerous one: after an account reset
        // this field and strip are the previous account's, and the store
        // refuses the write instead of resurrecting them.
        guard let generation = draftGeneration else { return }
        app.messaging.writeDraft(combinedDraft, for: conversationID, generation: generation)
    }

    private func flushAndSend() {
        sentStickerIDs = Set(pendingStickers.map(\.id))
        sentGifID = pendingGif?.id
        flushDraft()
        // Keyword screen effects are the send path's to play, after the
        // server acknowledges the message (audit I01), not at the tap.
        onSend()
    }

    private var dockViewer: ConversationParticipant {
        ConversationParticipant(
            id: app.auth.account?.accountId ?? "me",
            handle: app.auth.account?.primaryHandle ?? "",
            displayName: app.auth.account?.displayName ?? "You",
            avatarURL: nil
        )
    }
}


struct MessageBubble: View {
    let message: Message
    var position: MessageGroupPosition = .single
    /// Sending / Sent / Delivered under the newest own message only.
    var showsStatus = false
    /// Rendered inside the hold-to-react overlay: no gestures, no menu.
    var isPreview = false
    /// Hold to react: when set, a long press lifts this bubble into `MessageFocusOverlay`
    /// (reaction bar above, menu below) instead of the system context menu.
    var selecting = false
    var isSelected = false
    var onToggleSelect: (() -> Void)? = nil
    var replyCount = 0
    var onOpenReplies: (() -> Void)? = nil
    var onFocus: ((MessageFocusRequest) -> Void)? = nil
    var onAction: (ModulaContextAction) -> Void
    @State private var showsTime = false
    @State private var textExpanded = false
    /// Double-tap reaction: the emoji pops up over the bubble and floats away (cleared after the animation).
    @State private var reactionBurst: MessageReactionBurst.Token?
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.chatThemeAccent) private var themeAccent
    @Environment(\.messagesWallpaperActive) private var wallpaperActive
    // Plain reference box: the row's on-screen frame is only needed when a long-press
    // opens the focus menu, so writing it every scroll frame must not re-render the bubble.
    @State private var rowFrameBox = ModulaFrameBox()
    private var rowFrame: CGRect { rowFrameBox.frame }
    /// Roadmap #18: at accessibility text sizes bubbles use nearly the full width (smaller side
    /// gutter, no avatar column) so large text wraps less and stays readable.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var largeText: Bool { dynamicTypeSize.isAccessibilitySize }
    private var sideGutter: CGFloat { largeText ? 12 : 48 }

    private static let avatarSize = 28.0

    var body: some View {
        HStack(alignment: selecting ? .center : .bottom, spacing: 8) {
            if selecting {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            if message.isOwn {
                Spacer(minLength: sideGutter)
            } else if !largeText {
                // Avatar only on the last bubble of an incoming run; keep the
                // gutter elsewhere so the run stays aligned.
                Group {
                    if position.endsGroup {
                        ModulaAvatar(initials: message.sender.initials, url: message.sender.avatarURL, size: Self.avatarSize)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: Self.avatarSize, height: Self.avatarSize)
                .accessibilityHidden(true)
            }
            VStack(alignment: message.isOwn ? .trailing : .leading, spacing: 6) {
                if let replyTo = message.replyTo, !message.isDeleted {
                    // Roadmap #09: tapping the quote jumps to the original message.
                    Button {
                        onAction(.init(id: "jumpReply:\(replyTo.id)", title: "Show original"))
                    } label: {
                        MessageReplyQuote(preview: replyTo)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows the original message")
                    .accessibilityIdentifier("messages.replyQuote")
                }
                if message.isDeleted {
                    Text(message.isOwn ? "You unsent a message" : "This message was unsent")
                        .font(.subheadline)
                        .italic()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .overlay(bubbleShape.strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                }
                let split = MessageQuoteText.split(message.isDeleted ? "" : message.body.text)
                if message.replyTo == nil, let quote = split.quote {
                    // Quote sent as "> " lines (servers without a reply field): a real quote block.
                    MessageReplyQuote(preview: MessageReplyPreview(id: "", senderName: "Reply", body: quote.isEmpty ? "Earlier message" : quote, deleted: false))
                        .accessibilityLabel("Quoting: \(MessagePreviewText.plain(quote))")
                }
                let parsed = MessageDisplayContent.resolve(body: split.body)
                Group {
                if !message.isDeleted, message.kind == .voice, let attachment = message.voiceAttachment {
                    MessageVoicePlayer(attachment: attachment,
                                       // Incoming voice notes pick up the chat theme's accent for the play circle + waveform.
                                       accent: message.isOwn ? ownInk : (themeAccent ?? Color.primary),
                                       glyph: message.isOwn ? (themeAccent ?? Color.modulaPrimaryFill) : (themeAccent == nil ? Color.modulaOnPrimary : .white),
                                       incoming: !message.isOwn)
                        .padding(6)
                        .background { bubbleBackground }
                }
                if !message.isDeleted, message.kind != .voice, let miniAppLink = MiniAppDeepLink.parse(parsed.text) {
                    // P18: a Mini App card is a deep link rendered from registry metadata; inert until tapped.
                    MiniAppCardView(link: miniAppLink)
                        .padding(6)
                        .background { bubbleBackground }
                } else if message.kind != .voice, !message.isDeleted, let jumbo = MessageJumboEmoji.pointSize(for: parsed.text) {
                    // Delight: one to three emoji on their own are drawn big, without a bubble.
                    // Animated (once, then rest) when the cell is visible; static under Reduce Motion / Low Power.
                    MessageJumboEmojiView(text: parsed.text, pointSize: jumbo)
                        .padding(.horizontal, 4)
                        .allowsHitTesting(!selecting && !isPreview)
                } else if !parsed.text.isEmpty && message.kind != .voice {
                    // Very long messages fold to 14 lines with Read more / Show less.
                    let long = !isPreview && parsed.text.count > 700
                    VStack(alignment: .leading, spacing: 6) {
                        Text(MessageLinkText.attributed(parsed.text))
                            .font(MessageBodyFont.font(for: parsed.text))
                            .lineLimit(long && !textExpanded ? 14 : nil)
                            .textSelection(.disabled)
                        if long {
                            Button(textExpanded ? "Show less" : "Read more") {
                                HapticEngine.shared.play(.selection)
                                withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { textExpanded.toggle() }
                            }
                            .font(.footnote.weight(.semibold))
                            .buttonStyle(.plain)
                            .opacity(0.85)
                        }
                    }
                    .tint(message.isOwn ? ownInk : Color.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background { bubbleBackground }
                    .foregroundStyle(message.isOwn ? ownInk : Color.primary)
                }
                if !parsed.stickers.isEmpty {
                    ModulaLocalStickerRow(stickers: parsed.stickers)
                }
                ModulaUnavailableStickerRow(count: parsed.unavailableStickerCount)
                if message.kind != .voice, let attachment = parsed.inline {
                    MessageInlineContentView(content: attachment)
                }
                // Round 41: incoming verification codes get a one-tap Copy chip.
                if !message.isOwn, !message.isDeleted, !isPreview, !selecting, message.kind != .voice,
                   let code = MessageOneTimeCode.extract(parsed.text) {
                    MessageCodeChip(code: code)
                }
                // Round 57: addresses open in Maps, parcel numbers open tracking.
                if !message.isOwn, !message.isDeleted, !isPreview, !selecting, message.kind != .voice,
                   MessageSmartDetail.mightContain(parsed.text) {
                    MessageSmartChips(text: parsed.text)
                }
                // P18: a bot message may carry a native inline keyboard.
                if !message.isOwn, !message.isDeleted, !isPreview {
                    BotMessageAccessoryView(messageId: message.id, conversationId: message.conversationID)
                }
                // Photo and video attachments (voice notes have their own player above): videos get the poster
                // tile with a duration badge and play full screen; photos use the inline image pipeline.
                if !message.isDeleted, message.kind != .voice, !message.attachments.isEmpty {
                    ChatAttachmentGrid(message: message)
                }
                }
                // Round 60: reactions no longer overlay the bubble (they covered short bubbles' text).
                // The badge row sits under the bubble's outer corner, tucked 4 pt into its bottom
                // padding only, and takes its own height so nothing below collides with it.
                if !message.reactions.isEmpty {
                    MessageReactionsRow(
                        reactions: message.reactions,
                        inspectsOnTap: app.messaging.capabilities.reactionDetails && !message.id.hasPrefix("local-")
                    ) { emoji in
                        onAction(.init(id: "react:\(emoji)", title: emoji))
                    } onInspect: {
                        onAction(.init(id: "reactors", title: "Who reacted"))
                    }
                    .padding(.horizontal, MessageReactionsRow.cornerInset)
                    .padding(.top, MessageReactionsRow.tuck)
                    .zIndex(1)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.6, anchor: message.isOwn ? .topTrailing : .topLeading).combined(with: .opacity))
                }
                if replyCount > 0, let onOpenReplies {
                    MessageReplyStack(count: replyCount, onOpen: onOpenReplies)
                }
                HStack(spacing: 8) {
                    // Round 60: the saved marker is a small secondary glyph inside the time/Read row,
                    // never a lone black star on its own line (Chat Settings › Starred lists them).
                    if app.messaging.isStarred(message.id), showsTime || showsStatus {
                        Image(systemName: "star.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    if message.isForwarded && !message.isDeleted {
                        Label(message.forwardedName.map { "Forwarded from \($0)" } ?? "Forwarded",
                              systemImage: "arrowshape.turn.up.right")
                            .font(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if app.messaging.isMessagePinned(message) {
                        Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
                            .accessibilityLabel("Pinned")
                    }
                    if message.editedAt != nil && !message.isDeleted {
                        if app.messaging.capabilities.features4.editHistory {
                            Button { onAction(.init(id: "editHistory", title: "Edit History")) } label: {
                                Text("Edited").font(.caption2).foregroundStyle(.secondary).underline()
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Shows earlier versions")
                        } else {
                            Text("Edited").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    if showsTime {
                        Text(MessageTimeline.label(for: message.sentAt))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("messages.bubble.time")
                        // Find 413: long-press is an accelerator, never the
                        // only door. Tapping a message already shows its
                        // time; the same tap now shows a visible way into
                        // the identical react / act / info tray.
                        if !isPreview, !selecting, !message.isDeleted, onFocus != nil {
                            Button { requestFocus() } label: {
                                Label("Actions", systemImage: "ellipsis.circle")
                                    .font(.caption.weight(.semibold))
                                    .frame(minHeight: ModulaLayout.minimumTouch)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("messages.bubble.actions")
                        }
                    }
                    if message.delivery == .failed {
                        Button("Retry") { onAction(.init(id: "retry", title: "Retry")) }
                            .font(.caption.weight(.semibold))
                            .frame(minHeight: ModulaLayout.minimumTouch)
                            .contentShape(Rectangle())
                    } else if (showsStatus || showsTime), message.isOwn, message.delivery != .unknown {
                        MessageDeliveryTicks.view(
                            for: message.delivery,
                            showRead: app.messaging.capabilities.readReceipts && ModulaPreferences.chatShowReadReceipts,
                            accent: Color.primary
                        )
                        .id(message.delivery)
                        .onTapGesture {
                            if app.messaging.capabilities.groupReadReceipts, message.isOwn, !message.id.hasPrefix("local-") {
                                onAction(.init(id: "receipts", title: "Seen by"))
                            }
                        }
                        .accessibilityAddTraits(app.messaging.capabilities.groupReadReceipts && message.isOwn ? .isButton : [])
                        .accessibilityHint(app.messaging.capabilities.groupReadReceipts && message.isOwn ? "Shows who has read this" : "")
                        // C1: the sending spinner → sent ticks swap morphs instead of popping.
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.85)))
                        // Read receipt avatar: the reader's tiny face under your last read message (1:1 chats).
                        if showsStatus, message.delivery == .read,
                           app.messaging.capabilities.readReceipts, ModulaPreferences.chatShowReadReceipts,
                           let chat = app.messaging.conversation(id: message.conversationID),
                           chat.kind == .direct, let reader = chat.participants.first {
                            ModulaAvatar(initials: reader.initials, url: reader.avatarURL, size: 14, name: reader.displayName)
                                .accessibilityLabel("Read by \(reader.displayName)")
                                .transition(.scale.combined(with: .opacity))
                        }
                        // Groups: up to three stacked reader faces (+n), from the Seen-by receipts.
                        if showsStatus, app.messaging.capabilities.groupReadReceipts, ModulaPreferences.chatShowReadReceipts,
                           !message.id.hasPrefix("local-"),
                           app.messaging.conversation(id: message.conversationID)?.kind == .group {
                            MessageReadAvatarStack(message: message) {
                                onAction(.init(id: "receipts", title: "Seen by"))
                            }
                        }
                    }
                }
                // C1: drives the delivery-status morph (sending → sent → delivered → read).
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: message.delivery)
            }
            if !message.isOwn { Spacer(minLength: sideGutter) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: message.reactions)
        .offset(x: replyOffset + timeReveal)
        // Swipe left: the exact send time slides in at the trailing edge (iMessage-style).
        .overlay(alignment: .trailing) {
            if timeReveal < -8 {
                Text(message.sentAt, format: .dateTime.hour().minute())
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .opacity(min(1, -timeReveal / Self.timeRevealMax))
                    .offset(x: Self.timeRevealMax + timeReveal + 4)
                    .accessibilityHidden(true)
            }
        }
        .background(alignment: .leading) {
            if replyOffset > 8 {
                Image(systemName: "arrowshape.turn.up.left.fill")
                    .foregroundStyle(.secondary)
                    .opacity(min(1, replyOffset / Self.replyThreshold))
                    .padding(.leading, 4)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: message.isOwn ? .topTrailing : .topLeading) {
            if let reactionBurst {
                MessageReactionBurst(emoji: reactionBurst.emoji)
                    .id(reactionBurst.id)
                    .padding(.horizontal, 28)
            }
        }
        .modifier(MessageBubbleInteractions(
            enabled: !isPreview,
            focusable: onFocus != nil,
            actions: actions,
            onDoubleTap: {
                guard app.messaging.capabilities.reactions, !message.isDeleted, !message.id.hasPrefix("local-") else { return }
                let chosen = UserDefaults.standard.string(forKey: "messages.doubleTapReaction") ?? ""
                let emoji = chosen.isEmpty ? (MessageRecentTokenStore.lastReaction() ?? "❤️") : chosen
                HapticEngine.shared.play(.reactionSelect)
                // Only when adding: double-tapping your existing reaction removes it, so no celebration.
                guard !message.reactions.contains(where: { $0.mine && $0.emoji == emoji }) else {
                    onAction(.init(id: "react:\(emoji)", title: emoji))
                    return
                }
                let token = MessageReactionBurst.Token(emoji: emoji)
                reactionBurst = token
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(900))
                    if reactionBurst?.id == token.id { reactionBurst = nil }
                }
                onAction(.init(id: "react:\(emoji)", title: emoji))
            },
            onTap: {
                if selecting {
                    onToggleSelect?()
                } else {
                    showsTime.toggle()
                }
            },
            onLongPress: { requestFocus() },
            swipe: swipeToReply,
            onAction: onAction
        ))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rowFrameBox.frame = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(message.delivery == .failed ? "Not sent. Swipe up or down for Retry." : "")
        .accessibilityActions {
            if message.delivery == .failed {
                Button("Retry") { onAction(.init(id: "retry", title: "Retry")) }
            }
            if !message.isDeleted, onFocus != nil {
                Button("Message actions and info") { requestFocus() }
            }
            ForEach(voiceOverActions) { action in
                Button(action.accessibilityLabel ?? action.title) { onAction(action) }
            }
        }
        .accessibilityIdentifier("messages.bubble.\(message.id)")
    }

    private enum SwipeAxis { case horizontal, vertical }
    @State private var replyOffset: CGFloat = 0
    @State private var timeReveal: CGFloat = 0
    @State private var swipeAxis: SwipeAxis?
    @State private var replyThresholdCrossed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let replyThreshold: CGFloat = 64
    private static let timeRevealMax: CGFloat = 56

    private func requestFocus() {
        guard let onFocus, !message.isDeleted, rowFrame != .zero else { return }
        let caps = app.messaging.capabilities
        let canReact = caps.reactions && !message.id.hasPrefix("local-")
        onFocus(MessageFocusRequest(
            message: message,
            position: position,
            frame: rowFrame,
            actions: actions,
            canReact: canReact
        ))
    }

    /// Settings → Gestures → "Swipe to reply in chats". Horizontal drags only, so the
    /// thread still scrolls vertically; under Reduce Motion the bubble doesn't follow
    /// the finger but the gesture still quotes the message.
    private var swipeToReply: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if swipeAxis == nil {
                    if abs(dx) > 10 || abs(dy) > 10 {
                        swipeAxis = abs(dx) > abs(dy) * 1.35 ? .horizontal : .vertical
                    } else {
                        return
                    }
                }
                guard swipeAxis == .horizontal else { return }
                if dx < 0 {
                    replyOffset = 0
                    replyThresholdCrossed = false
                    timeReveal = max(dx, -Self.timeRevealMax)
                    return
                }
                timeReveal = 0
                guard ModulaPreferences.swipeToReply else { return }
                let clamped = min(dx, Self.replyThreshold * 1.3)
                if !reduceMotion { replyOffset = clamped }
                let crossed = dx >= Self.replyThreshold
                if crossed && !replyThresholdCrossed {
                    replyThresholdCrossed = true
                    HapticEngine.shared.play(.selection)
                } else if !crossed && replyThresholdCrossed {
                    replyThresholdCrossed = false
                }
            }
            .onEnded { value in
                let wasHorizontal = swipeAxis == .horizontal
                let triggered = wasHorizontal
                    && ModulaPreferences.swipeToReply
                    && value.translation.width >= Self.replyThreshold
                swipeAxis = nil
                replyThresholdCrossed = false
                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
                    timeReveal = 0
                    replyOffset = 0
                }
                if triggered { onAction(.init(id: "reply", title: "Reply")) }
            }
    }

    /// Large outer corners, tighter corners where bubbles of a run meet.
    private var bubbleShape: UnevenRoundedRectangle {
        let large = 22.0, tight = 8.0
        let topJoin = !position.startsGroup
        let bottomJoin = !position.endsGroup
        if message.isOwn {
            return UnevenRoundedRectangle(
                topLeadingRadius: large,
                bottomLeadingRadius: large,
                bottomTrailingRadius: bottomJoin ? tight : large,
                topTrailingRadius: topJoin ? tight : large,
                style: .continuous
            )
        }
        return UnevenRoundedRectangle(
            topLeadingRadius: topJoin ? tight : large,
            bottomLeadingRadius: bottomJoin ? tight : large,
            bottomTrailingRadius: large,
            topTrailingRadius: large,
            style: .continuous
        )
    }

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// Sent: a soft top-lit accent gradient (one strong colour = "mine", Gestalt similarity).
    private var ownGradient: LinearGradient {
        // No accent/coral: black/white by appearance (t217u). A shared server chat theme
        // still colours sent bubbles when one is set.
        let fill = themeAccent ?? Color.modulaPrimaryFill
        return LinearGradient(colors: [fill.mix(with: .gray, by: themeAccent == nil ? 0.04 : 0.14), fill], startPoint: .top, endPoint: .bottom)
    }

    /// Text/icon colour on a sent bubble.
    private var ownInk: Color { themeAccent == nil ? Color.modulaOnPrimary : .white }

    /// Received: Liquid Glass; a solid tint under Reduce Transparency.
    @ViewBuilder
    private var bubbleBackground: some View {
        if message.isOwn {
            bubbleShape.fill(ownGradient)
        } else if reduceTransparency || (!ModulaGlassSettings.shared.glassBubbles && !wallpaperActive) {
            // Default: a flat fill + hairline. A live glass effect per received bubble
            // re-sampled the wallpaper on every scroll frame.
            bubbleShape.fill(bubbleFill)
                .overlay(bubbleShape.stroke(Color.primary.opacity(0.06), lineWidth: 0.5))
        } else {
            Color.clear.modulaGlass(in: bubbleShape, interactive: false)
        }
    }

    private var bubbleFill: Color {
        if message.isOwn {
            return themeAccent ?? Color.modulaPrimaryFill
        }
        // The canvas's own raised surface, on every theme: the old
        // OLED special case was a white wash because Standard dark and
        // OLED were the same black.
        return ModulaPalette.resolve(app.appearance, scheme: scheme).elevated
    }

    private var actions: [ModulaContextAction] {
        if message.isDeleted { return [] }
        let caps = app.messaging.capabilities
        let local = message.id.hasPrefix("local-")
        var items = message.isOwn
            ? MessageContextActions.own(capabilities: caps, delivery: message.delivery)
            : MessageContextActions.other(capabilities: caps)
        if message.isOwn {
            items.removeAll { $0.id == "edit" && (local || Date().timeIntervalSince(message.sentAt) > 15 * 60) }
            items.removeAll { $0.id == "delete" && local }
        }
        let starred = app.messaging.isStarred(message.id)
        let f4 = caps.features4
        if f4.savedMessages, !local {
            items.insert(.init(id: "star", title: starred ? "Unsave" : "Save", systemImage: starred ? "bookmark.slash" : "bookmark"), at: min(1, items.count))
        } else {
            items.insert(.init(id: "star", title: starred ? "Unstar" : "Star", systemImage: starred ? "star.slash" : "star"), at: min(1, items.count))
        }
        if message.kind == .voice, message.voiceAttachment != nil {
            items.removeAll { $0.id == "copy" || $0.id == "translate" || $0.id == "speak" }
            items.insert(.init(id: "transcript", title: "View Transcript", systemImage: "text.quote"), at: 0)
        }
        if f4.pinnedMessages, !local {
            let pinned = app.messaging.isMessagePinned(message)
            items.append(.init(id: "pinMessage", title: pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin"))
        }
        if f4.editHistory, message.editedAt != nil, !local {
            items.append(.init(id: "editHistory", title: "Edit History", systemImage: "clock.arrow.circlepath"))
        }
        // Replay the screen effect a message triggered (🎉, happy birthday, ❤️…). Local only, never sent.
        if MessageEffectReplay.isOffered(text: message.body.text) {
            items.append(.init(id: "replayEffect", title: "Replay Effect", systemImage: "sparkles"))
        }
        // Messaging batch 1: pin in chat, select text, translate (on-device), share, remind me.
        items.insert(contentsOf: MessageExtraActions.items(for: message, local: local), at: min(2, items.count))
        if caps.reactions, !local {
            let emojis = ["❤️", "👍", "😂", "😮", "😢", "🔥"]
            items.insert(.init(id: "react", title: "React", systemImage: "face.smiling",
                               children: emojis.map { ModulaContextAction(id: "react:\($0)", title: $0) }), at: 0)
        }
        // Trim, de-dupe (Translate used to appear twice) and put Reply first. Overflow goes in More.
        return MessageThreadMenu.organize(items).menuItems
    }

    /// Roadmap #13: every action the long-press menu offers is also a named VoiceOver action
    /// (React, Star, Edit, Forward, Unsend…), with Copy and Reply always first as before.
    private var voiceOverActions: [ModulaContextAction] {
        var flat: [ModulaContextAction] = [
            .init(id: "reply", title: "Reply"),
            .init(id: "copy", title: "Copy"),
        ]
        if app.messaging.capabilities.reactions, !message.isDeleted, !message.id.hasPrefix("local-") {
            for emoji in ["❤️", "👍", "😂", "😮", "😢", "🔥"] {
                flat.append(.init(id: "react:\(emoji)", title: "React \(emoji)"))
            }
        }
        if let replyTo = message.replyTo, !message.isDeleted {
            flat.append(.init(id: "jumpReply:\(replyTo.id)", title: "Show original message"))
        }
        for action in actions where !["copy", "reply", "retry"].contains(action.id) {
            if action.children.isEmpty {
                flat.append(action)
            } else {
                flat += action.children.map {
                    ModulaContextAction(id: $0.id, title: $0.title, accessibilityLabel: "\(action.title) \($0.title)")
                }
            }
        }
        return flat
    }

    private var accessibilityLabel: String {
        let who = message.isOwn ? "You" : message.sender.displayName
        let time = ConversationRow.relative(message.sentAt)
        let split = MessageQuoteText.split(message.body.text)
        let parsed = MessageDisplayContent.resolve(body: split.body)
        var parts = [who, time]
        if message.replyTo == nil, let quote = split.quote, !quote.isEmpty { parts.append("Quoting: \(MessagePreviewText.plain(quote))") }
        // Find 253a B2: the remaining source still holds a hidden token
        // or spoiler, so VoiceOver gets the visible text, never the raw.
        let visible = ModulaRichText.plainText(parsed.text)
        if !visible.isEmpty { parts.append(visible) }
        if !parsed.stickers.isEmpty { parts.append(parsed.stickers.map(\.label).joined(separator: ", ")) }
        if parsed.unavailableStickerCount > 0 {
            parts.append(ModulaUnavailableStickerRow.label(for: parsed.unavailableStickerCount))
        }
        if parsed.hasGIF { parts.append("GIF") }
        if message.isDeleted { parts.append("Unsent") }
        if message.replyTo != nil { parts.append("Reply") }
        if message.editedAt != nil { parts.append("Edited") }
        if !message.reactions.isEmpty {
            parts.append("Reactions: " + message.reactions.map { "\($0.emoji) \($0.count)" }.joined(separator: ", "))
        }
        if app.messaging.isStarred(message.id) { parts.append("Starred") }
        if message.delivery == .failed { parts.append("Failed to send") }
        if message.delivery == .sending { parts.append("Sending") }
        if app.messaging.capabilities.readReceipts, ModulaPreferences.chatShowReadReceipts, message.delivery == .read { parts.append("Read") }
        return parts.joined(separator: ", ")
    }
}

/// Gestures on a chat bubble. Long press lifts the bubble into the focus overlay when the
/// thread supports it, otherwise falls back to the system context menu.
private struct MessageBubbleInteractions<Swipe: Gesture>: ViewModifier {
    var enabled: Bool
    var focusable: Bool
    var actions: [ModulaContextAction]
    var onDoubleTap: () -> Void
    var onTap: () -> Void = {}
    var onLongPress: () -> Void
    var swipe: Swipe
    var onAction: (ModulaContextAction) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPressing = false

    func body(content: Content) -> some View {
        if !enabled {
            content
        } else if focusable {
            content
                .scaleEffect(isPressing && !reduceMotion ? 0.975 : 1.0)
                .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.80), value: isPressing)
                .onTapGesture(count: 1, perform: onTap)
                .simultaneousGesture(TapGesture(count: 2).onEnded { onDoubleTap() })
                .onLongPressGesture(minimumDuration: 0.30, perform: {
                    isPressing = false
                    onLongPress()
                }, onPressingChanged: { pressing in
                    isPressing = pressing
                    if pressing { HapticEngine.shared.play(.selection) }
                })
                .simultaneousGesture(swipe)
        } else {
            content
                .onTapGesture(count: 1, perform: onTap)
                .simultaneousGesture(TapGesture(count: 2).onEnded { onDoubleTap() })
                .simultaneousGesture(swipe)
                .modulaContextMenu(actions: actions, onSelect: onAction)
        }
    }
}

struct MessageComposer: View {
    @Binding var text: String
    /// The host capability flag (may this chat send at all), not the
    /// composer's content predicate.
    var canSend: Bool
    /// Pending local stickers in the host strip, which the field cannot
    /// see: without this a sticker-only message showed a mic and could
    /// not be sent (audit I13). Both hosts pass it.
    var hasSendableStagedContent = false
    var showsAttachments: Bool
    var showsFormatting = false
    var largeText: Bool
    var reply: ModulaComposerReply? = nil
    var onCancelReply: (() -> Void)? = nil
    var focus: Binding<Bool>? = nil
    var onGif: (() -> Void)? = nil
    var mentionSuggestions: [ModulaComposerMention] = []
    var onMentionQuery: ((String?) -> Void)? = nil
    var onVoiceNote: ((ModulaVoiceNote) -> Void)? = nil
    /// Find 382: the chat title, so a kept recording always names where it goes.
    var voiceNoteDestination: String? = nil
    var onSchedule: (() -> Void)? = nil
    /// Attach tray options (the + in the field pill). Empty means no tray: the +
    /// falls back to `onAttachment`, if any. Chats pass only options with a working
    /// chat path (GIF, Sticker, Voice note in an existing conversation; GIF, Sticker
    /// in a new chat — a voice note has nowhere to send yet); see
    /// ConversationComposerDock and DirectMessageView.
    var attachmentOptions: [ModulaComposerAttachmentOption] = []
    var onAttachmentOption: ((ModulaComposerAttachmentOption) -> Void)? = nil
    /// Files staged for this message, in the shared composer strip.
    /// The composer counts them as content and refuses to send while
    /// one is still preparing.
    var stagedAttachments: [ModulaComposerAttachment] = []
    var onRemoveStagedAttachment: ((ModulaComposerAttachment) -> Void)? = nil
    /// Chats: the mascot only perches on an empty thread so it never covers message bubbles.
    var showsMascot = true
    /// Attach tray, sticker drawer or recording up (host hides suggestion rows and floating buttons).
    var onBusyChange: ((Bool) -> Void)? = nil
    /// Panel picks. Emoji and GIF default to inserting at the caret (literal
    /// text); a sticker pick with no host stays out of the panel (the Stickers
    /// tab hides), so a sticker can never fall back to a raw token in the draft.
    var onPickEmoji: ((String) -> Void)? = nil
    var onPickSticker: ((ModulaSticker) -> Void)? = nil
    var onPickGif: ((ModulaGif) -> Void)? = nil
    /// A module panel media pick: its URL as draft text (chat has no
    /// photo-send pipeline), never a ModulaGif with a URL for a Giphy id.
    var onPickMediaURL: ((URL) -> Void)? = nil
    /// One-shot panel tab request from the host (accessory GIF button).
    var requestedPanelTab: Binding<ModulaComposerMediaPanel.Tab?> = .constant(nil)
    /// The host's editor controller when it inserts from outside the field;
    /// nil keeps this composer's own, so its panel picks are caret-aware
    /// either way (I12).
    var editorController: ModulaRichEditorController? = nil
    var onSend: () -> Void
    @State private var recording = false
    @State private var ownEditor = ModulaRichEditorController()
    private var editor: ModulaRichEditorController { editorController ?? ownEditor }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("settings.chats.enterToSend") private var enterToSend = false
    @AppStorage("settings.chats.spellCheck") private var spellCheck = true
    @Environment(AppEnvironment.self) private var app
    /// UserDefaults key for the chat panel last tab (shared with the panel).
    private static let mediaPanelTabKey = "messages.mediaPanelTab"

    @State private var showStickers = false
    @State private var attachTrayOpen = false
    @State private var panelInitialTab: ModulaComposerMediaPanel.Tab = .emoji

    var body: some View {
        // One stable bar, iMessage/WhatsApp style: [+] [field that grows · stickers] [mic ⇄ send].
        // It no longer collapses into a different-shaped pill when the keyboard goes down, and
        // no extra button appears beside it when you start typing.
        VStack(spacing: 0) {
            if let onGif {
                HStack {
                    Button(action: onGif) {
                        Label("GIF", systemImage: "play.square.stack.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 32)
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: .selection))
                    .modulaGlass(in: Capsule(), interactive: true)
                    .accessibilityIdentifier("messages.composer.gif")
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 6)
            }
            ModulaComposer(
                text: $text,
                prompt: "Message",
                enabled: canSend,
                attachments: stagedAttachments,
                hasSendableStagedContent: hasSendableStagedContent,
                showsAttachmentButton: showsAttachments,
                externalFocus: focus,
                returnSends: enterToSend,
                spellCheck: spellCheck,
                reply: reply,
                onCancelReply: onCancelReply,
                attachmentOptions: attachmentOptions,
                onAttachmentOption: onAttachmentOption,
                onRemoveAttachment: onRemoveStagedAttachment,
                mentionSuggestions: mentionSuggestions,
                onMentionQuery: onMentionQuery,
                mediaPanelActive: $showStickers,
                showsFormatting: showsFormatting,
                onVoiceNote: onVoiceNote,
                voiceNoteDestination: voiceNoteDestination,
                collapsesWhenUnfocused: false,
                hidesMascotWhileComposing: true,
                hidesMascot: !showsMascot,
                onTrayChange: { attachTrayOpen = $0 },
                onSchedule: onSchedule,
                onRecordingChange: { recording = $0 },
                editorController: editor,
                modulaKeyboardSurface: true,
                keyboardLearns: false,
                onSend: onSend
            )
            if showStickers {
                // The shared composer panel in the chat drawer language; the
                // panel sizes itself and owns its entrance transition.
                ModulaComposerMediaPanel(
                    client: app.client,
                    initialTab: panelInitialTab,
                    initialStickerSection: "sprout",
                    allowsGifs: onPickGif != nil,
                    persistTabKey: Self.mediaPanelTabKey,
                    onEmoji: { piece in
                        if let pick = onPickEmoji { pick(piece) } else { insertText(piece) }
                    },
                    onGif: { gif in onPickGif?(gif) },
                    onSticker: onPickSticker,
                    surface: .chat,
                    onPanelPick: { pick in
                        switch pick {
                        case .text(let piece):
                            if let pickEmoji = onPickEmoji { pickEmoji(piece) } else { insertText(piece) }
                        case .media(let url):
                            // Chat has no photo-send pipeline (see the attach
                            // tray): a GIF pick lands as URL text in the
                            // draft, and a module media pick does exactly the
                            // same, honestly. It is never dressed up as a
                            // ModulaGif with the full URL as a Giphy id.
                            if let onPickMediaURL { onPickMediaURL(url) } else {
                                insertText(url.absoluteString)
                                MessageRecentTokenStore.remember(url.absoluteString)
                            }
                        }
                    }
                )
                .padding(.top, 8)
                .accessibilityIdentifier("messages.mediaPanel")
            }
        }
        .animation(.smooth(duration: reduceMotion ? 0.12 : 0.28), value: showStickers)
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.vertical, 8)
        .onChange(of: showStickers || recording || attachTrayOpen) { _, value in onBusyChange?(value) }
        .onChange(of: requestedPanelTab.wrappedValue) { _, requested in
            if let requested {
                // The panel prefers its persisted tab over initialTab, so the
                // request has to win in storage too, not just in memory.
                UserDefaults.standard.set(requested.rawValue, forKey: Self.mediaPanelTabKey)
                panelInitialTab = requested
                // The GIF chip sits above a live keyboard: turn the keyboard
                // off first, exactly like the emoji button, so the panel
                // docks in its place instead of behind it. The composer
                // enforces the same rule if a host ever forgets.
                focus?.wrappedValue = false
                showStickers = true
                requestedPanelTab.wrappedValue = nil
            }
        }
        .accessibilityIdentifier("messages.composer")
    }

    /// Literal text into the field (emoji, GIF URLs), at the caret (I12).
    /// Stickers never come through here: they go to the host pending strip
    /// via onPickSticker. Appending is only the no-editor fallback, and
    /// never happens over an IME composition.
    private func insertText(_ piece: String) {
        guard !editor.insert(piece, separated: true), !editor.hasMarkedText else { return }
        if text.isEmpty {
            text = piece
        } else {
            text += (text.hasSuffix(" ") ? "" : " ") + piece
        }
    }
}

struct MessageRequestsView: View {
    @Environment(AppEnvironment.self) private var app
    /// The Communications hub this view lives in (nil outside the hub).
    @Environment(CommunicationDockState.self) private var hub: CommunicationDockState?
    /// Hub page only: draw the shared header action group (people, +,
    /// overflow) in the trailing toolbar, like every other hub page.
    var showsHeaderActions: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .modulaSoftScrollEdge()
        .toolbar {
            if showsHeaderActions, let hub {
                ToolbarItem(placement: .topBarTrailing) {
                    CommunicationHeaderActions(dockState: hub)
                }
            }
        }
        .navigationTitle("Requests")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            #if DEBUG
            if MessagingDebugFixture.isEnabled {
                if app.messaging.requests.isEmpty { app.messaging.installDebugRequests(MessagingDebugFixture.requests()) }
                return
            }
            #endif
            await app.messaging.loadRequestsIfNeeded()
        }
        .modulaRefreshable { await app.messaging.refreshRequests() }
        // Group element (see CommunicationDock): without this, this identifier
        // replaces the identifiers of the rows inside, and no otherElements
        // entry exists for the requests screen.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("messages.requests")
    }

    @ViewBuilder
    private var content: some View {
        switch app.messaging.requestState {
        case .loading where app.messaging.requests.isEmpty:
            MessagesSkeletonList(label: "Loading requests")
        case .failed(let message) where app.messaging.requests.isEmpty:
            MessagesFriendlyEmpty(scope: .requests, retryMessage: message) {
                await app.messaging.refreshRequests()
            }
        case _ where app.messaging.requests.isEmpty:
            MessagesFriendlyEmpty(scope: .requests)
        default:
            List(app.messaging.requests) { request in
                MessageRequestRow(
                    request: request,
                    busy: app.messaging.requestBusyIDs.contains(request.id),
                    canAct: app.messaging.capabilities.acceptRequest
                ) {
                    Task {
                        if let conversation = await app.messaging.acceptRequest(request) {
                            app.navigation.push(.messages(.conversation(conversation.id)))
                        }
                    }
                } onDecline: {
                    Task { await app.messaging.declineRequest(request) }
                }
                .listRowBackground(Color.clear)
                .swipeActions(edge: .trailing) {
                    if app.messaging.capabilities.block {
                        Button {
                            Task { _ = await app.messaging.block(request.sender) }
                        } label: { Label("Block", systemImage: "hand.raised.fill") }
                        .tint(ModulaSwipeTint.orange.color)
                    }
                    if app.messaging.capabilities.declineRequest {
                        Button(role: .destructive) {
                            Task { await app.messaging.declineRequest(request) }
                        } label: { Label("Decline", systemImage: "xmark") }
                        .tint(ModulaSwipeTint.red.color)
                    }
                }
                .swipeActions(edge: .leading) {
                    if app.messaging.capabilities.acceptRequest {
                        Button {
                            Task {
                                if let conversation = await app.messaging.acceptRequest(request) {
                                    app.navigation.push(.messages(.conversation(conversation.id)))
                                }
                            }
                        } label: { Label("Accept", systemImage: "checkmark") }
                        .tint(ModulaSwipeTint.green.color)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .modulaSoftScrollEdge()
            .contentMargins(.bottom, CommunicationDock.barClearance, for: .scrollContent)
        }
    }
}

struct MessageRequestRow: View {
    let request: MessageRequest
    var busy: Bool
    var canAct: Bool
    var onAccept: () -> Void
    var onDecline: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ConversationAvatar(participant: request.sender, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(request.kind == .group ? (request.group?.title ?? "Group invite") : request.sender.displayName)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                    Text(request.kind == .group ? "Invited by @\(request.sender.handle)" : "@\(request.sender.handle)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if !request.preview.isEmpty {
                        Text(request.preview)
                            .font(.subheadline)
                            .foregroundStyle(Color.primary.opacity(0.88))
                            .lineLimit(3)
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
                            .padding(.top, 4)
                    }
                }
            }
            if canAct {
                HStack(spacing: 10) {
                    Button(action: onAccept) {
                        HStack(spacing: 6) {
                            if busy { ProgressView().controlSize(.mini).tint(Color.modulaOnPrimary) }
                            Text("Accept").font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .modulaPrimaryCTA()
                    }
                    .accessibilityIdentifier("messages.request.accept")
                    Button(action: onDecline) {
                        Text("Decline").font(.subheadline.weight(.semibold))
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .modulaGlass(in: Capsule(), interactive: true)
                    }
                    .accessibilityIdentifier("messages.request.decline")
                }
                .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: .lightImpact))
                .disabled(busy)
                .padding(.leading, 60)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(request.sender.displayName). \(request.preview)")
    }
}

/// The "A little hello." picker, overhauled 2026-12-16 (Andrei: "This
/// one needs an overhaul! Big one. Better UI"). People first: a compact
/// greeting, search that answers from your own chats before the server
/// has even replied, the two things you can start in one quiet tray,
/// then the chats you actually have — newest first, with when you last
/// spoke, what is unread and who presence says is online — and only
/// then, quieter, people you might know. Nothing is dressed up as
/// data it is not: recency is the last message's own time (the time
/// the row shows), an online pip needs an answer from the presence
/// refresh this picker ran when it opened, not a cached guess (there
/// is no Focus state for other people yet), a suggestion's reason is
/// the follow relationship or the payload's bio field, and identity
/// kind is shown only when the payload carried it. Hidden chats are
/// absent entirely — no row, no count, no local search hit, no
/// presence ask — until the same session unlock the conversation
/// gate uses; a server people result carries only server people
/// data, so it says nothing about a hidden chat either.
///
/// The pure decisions behind that, so they can be tested without a
/// screen: which chats are recent, what a search matches, what may be
/// said about a suggestion, and which colour a person always wears.
enum HelloPickerRules {
    /// How many recent chats / suggestions show before "Show all".
    static let recentShown = 6
    static let suggestionsShown = 8

    /// Your 1:1 chats, newest first — sorted here rather than trusted
    /// from the inbox order, so "recent" is a fact, not an accident of
    /// whatever page landed last. A hidden chat is not in this list at
    /// all before the session unlock (`LockedChatPolicy`, the same
    /// rule the conversation route gate asks): the gate names nobody,
    /// so the picker must not name them first, in a row, a count or a
    /// search hit. Everything the picker derives from your chats is
    /// built from this list or `visibleDirectHandles`, so there is no
    /// second door. Archived chats stay in, as they always were:
    /// archiving tidies the inbox, it does not lock anything, and
    /// starting a chat with that person should find the thread.
    static func recent(_ conversations: [Conversation],
                       isHidden: (ConversationID) -> Bool,
                       unlockedThisSession: Bool) -> [Conversation] {
        conversations
            .filter { $0.kind == .direct && !$0.participants.isEmpty
                && LockedChatPolicy.mayOpen(hidden: isHidden($0.id),
                                            unlockedThisSession: unlockedThisSession) }
            .sorted { a, b in
                let (x, y) = (activityDate(a), activityDate(b))
                if x != y { return x > y }
                if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
                return a.id < b.id
            }
    }

    /// When you last spoke: the last message's time, which is the
    /// time the row shows, so the order and the trailing times cannot
    /// disagree. A chat with no messages yet has no time to show and
    /// sorts by when it last changed.
    static func activityDate(_ conversation: Conversation) -> Date {
        conversation.lastMessage?.sentAt ?? conversation.updatedAt
    }

    /// Handles this picker may know you already have a 1:1 with —
    /// the same shape `directConversation` matches (not a group, at
    /// most two participants), minus hidden chats before the unlock.
    /// Suggestions are filtered with this, never with the store's
    /// direct lookup: a hidden chat's person being quietly missing
    /// from suggestions would itself say the chat exists.
    static func visibleDirectHandles(_ conversations: [Conversation],
                                     isHidden: (ConversationID) -> Bool,
                                     unlockedThisSession: Bool) -> Set<String> {
        var handles: Set<String> = []
        for conversation in conversations
        where conversation.kind != .group && conversation.participants.count <= 2
            && LockedChatPolicy.mayOpen(hidden: isHidden(conversation.id),
                                        unlockedThisSession: unlockedThisSession) {
            handles.formUnion(conversation.participants.map { $0.handle.lowercased() })
        }
        return handles
    }

    /// Server search, tagged with the query it answered. The previous
    /// query's people can never show under a new query — not during
    /// the debounce, not during the request, not in the render before
    /// the search task restarts — because every read asks for the
    /// current query by name. A query with no answer yet is
    /// "searching", never an empty result.
    enum SearchState<Item> {
        case idle
        case loading(query: String)
        case failed(query: String)
        case loaded(query: String, items: [Item])

        func items(for current: String) -> [Item] {
            guard case .loaded(let query, let items) = self, query == current else { return [] }
            return items
        }

        func failed(for current: String) -> Bool {
            if case .failed(let query) = self { return query == current }
            return false
        }

        func isSearching(for current: String) -> Bool {
            guard !current.isEmpty else { return false }
            switch self {
            case .loaded(let query, _), .failed(let query): return query != current
            case .idle, .loading: return true
            }
        }
    }

    /// Instant local search: name or handle, case- and
    /// diacritic-insensitive, with a typed "@" forgiven.
    static func matches(query: String, name: String, handle: String, also: String? = nil) -> Bool {
        var needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if needle.hasPrefix("@") { needle = String(needle.dropFirst()) }
        guard !needle.isEmpty else { return false }
        return MessagingOrdering.contains(name, needle)
            || MessagingOrdering.contains(handle, needle)
            || MessagingOrdering.contains(also, needle)
    }

    /// A stable colour per handle (FNV-1a, never `hashValue`, which is
    /// salted per launch): the same person wears the same colour in
    /// every row, every search, every launch.
    static func colourIndex(for handle: String, count: Int) -> Int {
        guard count > 0 else { return 0 }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in handle.lowercased().utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return Int(hash % UInt64(count))
    }

    /// Company, page, team and service identities are not people, and
    /// the row says so — but only from the payload's own kind / page
    /// block. A person needs no label.
    static func kindLabel(kind: String?, isPage: Bool, pageCategory: String?) -> String? {
        if isPage {
            guard let pageCategory, !pageCategory.isEmpty else { return "Page" }
            return "\(PageCategory.label(for: pageCategory)) · Page"
        }
        switch kind?.lowercased() {
        case "organisation", "organization", "company": return "Organisation"
        case "team": return "Team"
        case "service": return "Service"
        default: return nil
        }
    }

    static func isOrganisation(kind: String?, isPage: Bool) -> Bool {
        kindLabel(kind: kind, isPage: isPage, pageCategory: nil) != nil
    }

    /// Why this person is here, in the only words the data supports:
    /// the real follow relationship first, then the payload's bio
    /// field — a search hit carries the index excerpt there, so the
    /// row shows the words and never labels them a bio. Never
    /// "Suggested for you", never an invented mutual friend.
    static func personContext(followsViewer: Bool, isFollowing: Bool, bio: String?) -> String? {
        if followsViewer && isFollowing { return "You follow each other" }
        if followsViewer { return "Follows you" }
        if isFollowing { return "You follow" }
        let cleaned = (bio ?? "")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return cleaned.isEmpty ? nil : cleaned
    }

    /// The one useful thing about a chat you already have, beyond when
    /// you last spoke (which the row shows separately). Typing wins,
    /// then unread, then being here now.
    static func chatContext(typing: Bool, unreadCount: Int, markedUnread: Bool,
                            online: Bool, hasMessages: Bool) -> String? {
        if typing { return "Typing…" }
        if unreadCount > 0 { return unreadCount == 1 ? "1 unread" : "\(unreadCount) unread" }
        if markedUnread { return "Marked unread" }
        if online { return "Online now" }
        if !hasMessages { return "No messages yet" }
        return nil
    }
}

/// Pick someone to talk to. Every row starts or opens a chat with that
/// person (never a Follow button): your recent 1:1 chats first, then
/// real suggested people (fixtures and machine-made accounts filtered).
/// Routing is unchanged — an existing chat opens as itself, a new one
/// goes through the same direct route, so the Standard / Encrypted
/// choice and its honest refusal without device keys live exactly
/// where they always did, in the chat.
struct NewConversationView: View {
    var presentedAsSheet = false
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// From the sheet: close it first, then open the chat underneath.
    private func go(_ route: AppRoute) {
        if presentedAsSheet {
            dismiss()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                app.navigation.push(route)
            }
        } else {
            app.navigation.push(route)
        }
    }

    @State private var people: [DiscoverPerson] = []
    @State private var peopleLoading = false
    @State private var peopleFailed = false
    @State private var query = ""
    @State private var searchState: HelloPickerRules.SearchState<DiscoverPerson> = .idle
    /// Actor ids the presence refresh actually answered for when this
    /// picker opened; anyone else gets no pip, whatever the store's
    /// cache remembers from earlier.
    @State private var presenceConfirmedIDs: Set<String> = []
    @State private var searchRetry = 0
    @State private var showAllRecent = false
    /// Tempo Chat creation: the lifetime the creation stage has
    /// armed (nil = not armed). While set, tapping a person starts
    /// a tempo chat with them instead of a normal one.
    @State private var tempoDuration: TempoDuration?
    @State private var tempoStarting = false
    @State private var showAllSuggestions = false
    @FocusState private var searchFocused: Bool

    private var reduceMotion: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isSearching: Bool { !trimmedQuery.isEmpty }

    private var searchingPeople: Bool { searchState.isSearching(for: trimmedQuery) }
    private var searchFailed: Bool { searchState.failed(for: trimmedQuery) }

    private var recentDirect: [Conversation] {
        HelloPickerRules.recent(app.messaging.conversations,
                                isHidden: { app.messaging.isHidden($0) },
                                unlockedThisSession: app.messaging.hiddenUnlockedThisSession)
    }

    /// Suggestions without people you already chat with (or yourself)
    /// — "already chat with" only as far as this picker may know, so
    /// a hidden chat neither removes nor marks its person here.
    private var suggestions: [DiscoverPerson] {
        let own = app.profile.ownProfile?.handle.lowercased()
        let chatted = HelloPickerRules.visibleDirectHandles(
            app.messaging.conversations,
            isHidden: { app.messaging.isHidden($0) },
            unlockedThisSession: app.messaging.hiddenUnlockedThisSession)
        return people.filter { p in
            p.handle.lowercased() != own && !chatted.contains(p.handle.lowercased())
        }
    }

    /// Your own chats answer a search at once, before the server does.
    private var localMatches: [Conversation] {
        recentDirect.filter { c in
            guard let p = c.participants.first else { return false }
            return HelloPickerRules.matches(query: trimmedQuery, name: app.messaging.title(for: c),
                                            handle: p.handle, also: p.displayName)
        }
    }

    /// Server people, minus anyone the local section already shows.
    private var serverMatches: [DiscoverPerson] {
        let shown = Set(localMatches.compactMap { $0.participants.first?.handle.lowercased() })
        return searchState.items(for: trimmedQuery)
            .filter { !shown.contains($0.handle.lowercased()) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                searchField
                Group {
                    if isSearching {
                        searchContent.transition(.opacity)
                    } else {
                        browseContent.transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86),
                           value: isSearching)
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 4)
            .padding(.bottom, 28)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .modulaSoftScrollEdge()
        // The greeting is in the content, at a person's size; the bar
        // keeps only the way out. No large title eating a third of the
        // sheet before a single person appears.
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if presentedAsSheet {
                ToolbarItem(placement: .topBarTrailing) {
                    ModulaGlassIconButton(title: "Close", systemImage: "xmark", size: 36) { dismiss() }
                }
            }
        }
        .task {
            await app.messaging.loadInboxIfNeeded()
            // Real presence for the people on screen, capability- and
            // privacy-gated inside the store, asked in recency order
            // and only for visible chats; no answer for a person, no
            // pip for them.
            presenceConfirmedIDs = await app.messaging.refreshPresence(
                for: recentDirect.compactMap { $0.participants.first?.id })
            await loadPeople()
        }
        // Real people search (`GET /v1/search?entityType=profile`), debounced 250 ms.
        .task(id: "\(searchRetry)|\(query)") {
            let q = trimmedQuery
            guard !q.isEmpty else { searchState = .idle; return }
            // Loading drops the previous query's people at once; the
            // query tag on every state means they were already
            // unshowable in the render before this task restarted.
            searchState = .loading(query: q)
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, trimmedQuery == q else { return }
            do {
                let page = try await GreenfieldDiscoverRepository(client: app.client)
                    .search(query: q, entityType: "profile", cursor: nil)
                // A response for a query nobody is asking any more is
                // dropped, not shown.
                guard !Task.isCancelled, trimmedQuery == q else { return }
                let own = app.profile.ownProfile?.handle.lowercased()
                searchState = .loaded(query: q, items: page.results.compactMap(\.person)
                    .filter { $0.handle.lowercased() != own })
            } catch {
                // A failed search is not "nobody exists": it says so.
                guard !Task.isCancelled, trimmedQuery == q else { return }
                searchState = .failed(query: q)
            }
        }
        .accessibilityIdentifier("messages.new")
    }

    /// Tempo Chat: start one with this person at the armed
    /// lifetime. The store is honest when the server has no Tempo
    /// yet — the refusal is shown, and nobody is routed into a
    /// pretend chat.
    private func startTempo(with handle: String) {
        guard let duration = tempoDuration, !tempoStarting else { return }
        tempoStarting = true
        Task {
            defer { tempoStarting = false }
            if let created = await app.messaging.startTempoConversation(handle: handle, duration: duration) {
                tempoDuration = nil
                go(.messages(.conversation(created.id)))
            } else {
                ModulaToastCenter.shared.show(
                    app.messaging.actionError ?? "Couldn't start this Tempo Chat.",
                    symbol: "timer.slash", tone: .error)
            }
        }
    }

    private func loadPeople() async {
        guard ModulaPreferences.showsSuggestedPeople else { return }
        peopleLoading = true
        do {
            people = try await GreenfieldDiscoverRepository(client: app.client).people(cursor: nil).items
                .filter { !ActivitySuggestedPeople.isFixture($0) }
            peopleFailed = false
        } catch {
            if !Task.isCancelled { peopleFailed = true }
        }
        peopleLoading = false
    }

    // MARK: Greeting and search

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("A little hello.")
                .font(.system(.title2, design: .rounded).weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Text("Someone you know, or someone new.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(searchFocused ? Color.primary : Color.secondary)
                    .accessibilityHidden(true)
                TextField("Name or @handle", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityLabel("Find someone")
                    .accessibilityIdentifier("messages.new.search")
                if searchingPeople {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("Searching people")
                }
                ModulaClearFieldButton(isVisible: !query.isEmpty) { query = "" }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .modulaGlass(in: Capsule(), interactive: true)
            .contentShape(Capsule())
            .onTapGesture { searchFocused = true }
            if searchFocused || isSearching {
                Button("Cancel") {
                    query = ""
                    searchFocused = false
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: .selection))
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.85),
                   value: searchFocused || isSearching)
    }

    // MARK: Browse

    @ViewBuilder
    private var browseContent: some View {
        VStack(alignment: .leading, spacing: 24) {
            TempoCreationStage(armedDuration: $tempoDuration)
            quickActions
            if recentDirect.isEmpty, app.messaging.conversationState == .loading {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Gathering your chats…").font(.subheadline).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if !recentDirect.isEmpty {
                recentSection
            }
            if !suggestions.isEmpty {
                suggestionsSection
            } else if peopleLoading {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Finding people…").font(.subheadline).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            } else if peopleFailed {
                quietFailure("Couldn't load suggestions.") { Task { await loadPeople() } }
            }
            if recentDirect.isEmpty, suggestions.isEmpty, !peopleLoading, !peopleFailed,
               app.messaging.conversationState != .loading {
                emptyState(symbol: "bubble.left.and.bubble.right",
                           title: "No chats yet",
                           message: "Search for someone by name or @handle, and say the first hello.")
            }
        }
    }

    /// The two things you can start, side by side in one tray — only
    /// the ones this server really offers. No call button, no requests
    /// count: neither is wired here, so neither is drawn.
    @ViewBuilder
    private var quickActions: some View {
        let mail = app.inMail.capabilities.send
        let group = app.messaging.capabilities.groups
        if mail || group {
            ModulaGlassGroup(spacing: 8) {
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(spacing: 8) { actionTiles(mail: mail, group: group) }
                    } else {
                        HStack(spacing: 8) { actionTiles(mail: mail, group: group) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func actionTiles(mail: Bool, group: Bool) -> some View {
        if mail {
            Button {
                // Through `go`, so the sheet closes before the composer
                // opens underneath it — this used to push behind the
                // still-open sheet.
                go(.messages(.inMail(.compose)))
            } label: {
                actionTile(symbol: "envelope.fill", colour: Color(hex: "#176B78"),
                           title: "In-Mail", detail: "For longer notes")
            }
            .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: .navigation))
            .accessibilityLabel("Write an In-Mail")
            .accessibilityIdentifier("messages.new.inmail")
        }
        if group {
            NavigationLink {
                NewGroupView()
            } label: {
                actionTile(symbol: "person.3.fill", colour: Color(hex: "#6D4470"),
                           title: "New group", detail: "Bring people together")
            }
            .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: .navigation))
            .accessibilityIdentifier("messages.new.group")
        }
    }

    private func actionTile(symbol: String, colour: Color, title: String, detail: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(colour, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
    }

    private var recentSection: some View {
        let shown = showAllRecent ? recentDirect : Array(recentDirect.prefix(HelloPickerRules.recentShown))
        return VStack(alignment: .leading, spacing: 4) {
            sectionHeader("Recent chats",
                          total: recentDirect.count, limit: HelloPickerRules.recentShown,
                          expanded: $showAllRecent)
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, c in
                recentRow(c)
                if index < shown.count - 1 { rowSeparator }
            }
        }
    }

    private var suggestionsSection: some View {
        let shown = showAllSuggestions ? suggestions : Array(suggestions.prefix(HelloPickerRules.suggestionsShown))
        return VStack(alignment: .leading, spacing: 4) {
            sectionHeader("Suggested",
                          total: suggestions.count, limit: HelloPickerRules.suggestionsShown,
                          expanded: $showAllSuggestions)
            ForEach(shown) { person in
                personRow(person, emphasis: .quiet)
                    .accessibilityIdentifier("messages.new.person.\(person.handle)")
            }
        }
    }

    private func sectionHeader(_ title: String, total: Int, limit: Int,
                               expanded: Binding<Bool>) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(.headline, design: .rounded))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if total > limit {
                Button(expanded.wrappedValue ? "Show less" : "Show all \(total)") {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.88)) {
                        expanded.wrappedValue.toggle()
                    }
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: .selection))
            }
        }
        .padding(.bottom, 4)
    }

    /// Hairlines only where rows are the main event, inset to the names
    /// so the faces stay one unbroken column.
    private var rowSeparator: some View {
        Divider().padding(.leading, 68).opacity(0.6)
    }

    // MARK: Rows

    @ViewBuilder
    private func recentRow(_ c: Conversation) -> some View {
        if let p = c.participants.first {
            let online = presenceConfirmedIDs.contains(p.id)
                && app.messaging.presence(for: p.id)?.status == .online
            let typing = !(app.messaging.typingPeople[c.id] ?? []).isEmpty
            MessagePersonRow(
                name: app.messaging.title(for: c),
                handle: p.handle,
                avatarURL: p.avatarURL ?? avatar(for: p.handle),
                context: HelloPickerRules.chatContext(
                    typing: typing,
                    unreadCount: c.unreadCount,
                    markedUnread: c.markedUnread || MessagingExtras.shared.isMarkedUnread(c.id),
                    online: online,
                    hasMessages: c.lastMessage != nil),
                time: c.lastMessage.map { ConversationRow.relative($0.sentAt) },
                unreadCount: c.unreadCount,
                markedUnread: c.markedUnread || MessagingExtras.shared.isMarkedUnread(c.id),
                online: online,
                affiliations: p.affiliations,
                emphasis: .recent
            ) {
                if tempoDuration != nil {
                    startTempo(with: p.handle)
                } else {
                    go(.messages(.conversation(c.id)))
                }
            }
            .accessibilityIdentifier("messages.new.recent.\(c.id)")
        }
    }

    private func personRow(_ person: DiscoverPerson, emphasis: HelloRowEmphasis) -> some View {
        MessagePersonRow(
            name: person.displayName,
            handle: person.handle,
            avatarURL: person.avatarURL ?? avatar(for: person.handle),
            context: HelloPickerRules.personContext(followsViewer: person.followsViewer,
                                                    isFollowing: person.isFollowing,
                                                    bio: person.bio),
            kindLabel: HelloPickerRules.kindLabel(kind: person.kind, isPage: person.page != nil,
                                                  pageCategory: person.page?.category),
            isOrganisation: HelloPickerRules.isOrganisation(kind: person.kind, isPage: person.page != nil),
            badge: person.effectiveBadge,
            affiliations: person.affiliations,
            emphasis: emphasis
        ) {
            // The row itself is server people data only. Routing is
            // the route every chat takes, so a hidden chat lands on
            // the conversation gate that names nobody and asks for
            // Face ID or the passcode — never opened from here.
            if tempoDuration != nil {
                startTempo(with: person.handle)
            } else if let existing = app.messaging.directConversation(with: person.handle) {
                go(.messages(.conversation(existing.id)))
            } else {
                go(.messages(.direct(person.handle)))
            }
        }
    }

    // MARK: Search

    @ViewBuilder
    private var searchContent: some View {
        VStack(alignment: .leading, spacing: 24) {
            if !localMatches.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your chats")
                        .font(.system(.headline, design: .rounded))
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, 4)
                    ForEach(Array(localMatches.enumerated()), id: \.element.id) { index, c in
                        recentRow(c)
                        if index < localMatches.count - 1 { rowSeparator }
                    }
                }
            }
            if searchFailed {
                quietFailure("Couldn't search modula just now.") {
                    searchState = .loading(query: trimmedQuery)
                    searchRetry += 1
                }
            } else if !serverMatches.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("People on modula")
                        .font(.system(.headline, design: .rounded))
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, 4)
                    ForEach(serverMatches) { person in
                        personRow(person, emphasis: .standard)
                            .accessibilityIdentifier("messages.new.result.\(person.handle)")
                    }
                }
            } else if searchingPeople {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Looking for “\(trimmedQuery)”…").font(.subheadline).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            } else if localMatches.isEmpty {
                emptyState(symbol: "magnifyingglass",
                           title: "No one matches “\(trimmedQuery)”",
                           message: "Check the spelling, or try their @handle.")
            }
        }
    }

    private func quietFailure(_ message: String, retry: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi.slash").foregroundStyle(.secondary).accessibilityHidden(true)
            Text(message).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Button("Try again", action: retry)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: .selection))
        }
        .padding(.vertical, 6)
    }

    private func emptyState(symbol: String, title: String, message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(.headline, design: .rounded))
                .multilineTextAlignment(.center)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 36)
        .padding(.horizontal, 24)
        .accessibilityElement(children: .combine)
    }

    /// Photo from a profile already loaded this session when the list payload has none.
    private func avatar(for handle: String) -> URL? {
        let key = handle.lowercased()
        return app.profile.sessions.values.lazy.compactMap(\.profile).first { $0.handle.lowercased() == key }?.avatarURL
    }
}

/// How loudly a row speaks: your own chats at full size, search
/// results a step down, suggestions quietest — hierarchy you can feel
/// before you read a word.
enum HelloRowEmphasis {
    case recent, standard, quiet
    var avatarSize: CGFloat {
        switch self {
        case .recent: 54
        case .standard: 48
        case .quiet: 42
        }
    }
}

/// One identity in the picker: the whole row is the button. A real
/// photo when there is one; otherwise a deep, stable colour of their
/// own — never the same pale disc for everyone. People are round,
/// organisations and pages are squircles, and the trailing edge
/// carries facts (when, how many unread, chosen or not), never a
/// decorative grey bubble.
struct MessagePersonRow: View {
    let name: String
    let handle: String
    var avatarURL: URL?
    var context: String?
    var time: String?
    var unreadCount = 0
    var markedUnread = false
    var online = false
    var kindLabel: String?
    var isOrganisation = false
    var badge: VerificationBadge = .unverified
    var affiliations: [AffiliationByline] = []
    var emphasis: HelloRowEmphasis = .standard
    /// Non-nil in the group picker: chosen, or not yet.
    var selected: Bool?
    /// Non-nil when the row cannot be tapped (a full group), in the
    /// words VoiceOver should give for why.
    var disabledHint: String?
    var action: () -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    private var reduceMotion: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }
    private var unread: Bool { unreadCount > 0 || markedUnread }
    private var avatarSize: CGFloat { dynamicTypeSize.isAccessibilitySize ? 44 : emphasis.avatarSize }

    private var accessibilityText: String {
        var parts = [name, "@\(handle)"]
        if let kindLabel { parts.append(kindLabel) }
        if badge.isVerified { parts.append("Verified") }
        if let affiliation = AffiliationBadgeModel(affiliations) { parts.append(affiliation.rowLabelFragment) }
        if online { parts.append("Online now") }
        if let context, !(online && context == "Online now") { parts.append(context) }
        if let time { parts.append("Last message \(time)") }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        Button {
            HapticEngine.shared.play(selected == nil ? .navigation : .selection)
            action()
        } label: {
            HStack(spacing: 13) {
                HelloAvatar(name: name, handle: handle, url: avatarURL,
                            size: avatarSize, isOrganisation: isOrganisation, online: online)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(name)
                            .font(emphasis == .quiet ? .subheadline.weight(.semibold)
                                                     : .body.weight(unread ? .bold : .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .layoutPriority(1)
                        if badge.isVerified || badge.isTrustedVerifier {
                            VerificationBadgeView(badge: badge, size: 13)
                                .accessibilityHidden(true)
                        }
                        if let affiliation = AffiliationBadgeModel(affiliations) {
                            AffiliationBylineMark(model: affiliation, size: 15)
                                .accessibilityHidden(true)
                        }
                        if let kindLabel, !dynamicTypeSize.isAccessibilitySize {
                            kindChip(kindLabel).fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    Text(context.map { "@\(handle) · \($0)" } ?? "@\(handle)")
                        .font(.caption)
                        .foregroundStyle(unread ? Color.primary.opacity(0.8) : Color.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    // At accessibility sizes the chip gets its own line
                    // instead of squeezing the name out of its row.
                    if let kindLabel, dynamicTypeSize.isAccessibilitySize {
                        kindChip(kindLabel)
                    }
                }
                Spacer(minLength: 8)
                trailing
            }
            .padding(.vertical, emphasis == .quiet ? 6 : 8)
            .padding(.horizontal, selected == nil ? 0 : 10)
            .background {
                if selected == true {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(app.appearance.liveAccent.opacity(0.12))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.985, haptic: nil))
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: selected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(selected == nil ? "Message \(accessibilityText)" : accessibilityText)
        .disabled(disabledHint != nil)
        .accessibilityAddTraits(selected == true ? AccessibilityTraits([.isButton, .isSelected]) : .isButton)
        .accessibilityHint(disabledHint ?? "")
    }

    private func kindChip(_ label: String) -> some View {
        Text(label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.06), in: Capsule())
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var trailing: some View {
        if let selected {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 23, weight: .medium))
                .foregroundStyle(selected ? app.appearance.liveAccent : Color.secondary.opacity(0.55))
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .accessibilityHidden(true)
        } else if time != nil || unread {
            VStack(alignment: .trailing, spacing: 5) {
                if let time {
                    Text(time)
                        .font(.caption.weight(unread ? .semibold : .regular))
                        .foregroundStyle(unread ? app.appearance.liveAccent : Color.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                if unreadCount > 1 {
                    Text(unreadCount > 99 ? "99+" : "\(unreadCount)")
                        .font(.caption2.weight(.bold)).monospacedDigit()
                        .foregroundStyle(Color.modulaOnPrimary)
                        .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20)
                        .background(Capsule().fill(app.appearance.liveAccent))
                } else if unread {
                    Circle().fill(app.appearance.liveAccent).frame(width: 10, height: 10)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// The picker's face. A real photo through the shared image cache (the
/// same `avatar:` key `ModulaAvatar` uses, so a face already on
/// screen anywhere is already here), and for someone without one a
/// deep colour picked stably from a small palette by their handle —
/// the same person always wears it, though with eight colours two
/// people can share one — with their initials in white. The shared
/// avatar elsewhere is untouched; this is the one screen where
/// telling people apart at a glance is the whole job, and a person
/// without a photo does look different here than on other screens.
struct HelloAvatar: View {
    let name: String
    let handle: String
    var url: URL?
    var size: CGFloat = 48
    var isOrganisation = false
    var online = false
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    /// Jewel colours, dark enough for white initials in both schemes,
    /// none of them a system grey or a washed tint.
    static let colours = ["#176B78", "#6D4470", "#9A4A2F", "#35694F",
                          "#44548C", "#7E3B4D", "#7A5A17", "#3D6470"]

    private var colour: Color {
        Color(hex: Self.colours[HelloPickerRules.colourIndex(for: handle.isEmpty ? name : handle,
                                                             count: Self.colours.count)])
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: isOrganisation ? size * 0.3 : size / 2, style: .continuous)
    }

    var body: some View {
        Group {
            if let url {
                ModulaRemoteImage(url: url,
                                  cacheKey: "avatar:\(url.path)",
                                  maximumPixelSize: max(160, size * UIScreen.main.scale)) { phase in
                    switch phase {
                    case .success(let image): Image(uiImage: image).resizable().scaledToFill()
                    case .loading, .failure: monogram
                    }
                }
            } else {
                monogram
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5) }
        .overlay(alignment: .bottomTrailing) {
            if online {
                Circle()
                    .fill(Color(hex: "#23A559"))
                    .frame(width: 13, height: 13)
                    .overlay(Circle().strokeBorder(
                        ModulaPalette.resolve(app.appearance, scheme: colorScheme).canvas,
                        lineWidth: 2.5))
                    .offset(x: 1, y: 1)
            }
        }
        .accessibilityHidden(true)
    }

    private var monogram: some View {
        ZStack {
            colour
            Text(ModulaAvatar.initials(from: name))
                .font(.system(size: max(10, size * 0.36), weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(size * 0.1)
        }
    }
}

#if DEBUG
#Preview("Inbox unread") {
    ConversationRow(conversation: MessagingFixtures.unreadConversation)
}
#Preview("Bubble long") {
    MessageBubble(message: MessagingFixtures.thread()[3]) { _ in }
}
#endif


// MARK: - Messages v2 chrome

/// Shimmering skeleton rows used while a list loads.
/// A10: the placeholder rows sweep with the shared `modulaShimmer`
/// instead of pulsing as a block — the same shimmer the skeleton kit
/// uses. Static under Reduce Motion (the shimmer gates itself via
/// `ModulaEffectGate`).
struct MessagesSkeletonList: View {
    var label: String

    var body: some View {
        VStack(spacing: 18) {
            ForEach(0..<6, id: \.self) { index in
                HStack(spacing: 12) {
                    Circle().fill(Color.primary.opacity(0.08)).frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Capsule().fill(Color.primary.opacity(0.09)).frame(width: CGFloat(110 + (index * 23) % 60), height: 12)
                            Spacer()
                            Capsule().fill(Color.primary.opacity(0.06)).frame(width: 28, height: 10)
                        }
                        Capsule().fill(Color.primary.opacity(0.06)).frame(height: 10)
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
            }
            Spacer()
        }
        .padding(.top, 14)
        .modulaShimmer()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

/// Friendly per-tab empty state. When a load failed it adds an inline retry
/// banner and retries on its own with backoff — never a full-screen error.
struct MessagesFriendlyEmpty: View {
    let scope: MessagesScope
    var retryMessage: String? = nil
    /// Overrides the scope's default title/message (e.g. In-Mail narrows
    /// the copy to the active filter). Nil keeps the scope copy. The symbol
    /// and actions stay per scope.
    var title: String? = nil
    var message: String? = nil
    var retry: (() async -> Void)? = nil
    @Environment(AppEnvironment.self) private var app
    @Environment(CommunicationDockState.self) private var hub: CommunicationDockState?

    private var copy: (title: String, message: String, symbol: String) {
        let scoped: (title: String, message: String, symbol: String) = switch scope {
        case .inbox: ("Your chats will bloom here", "Say hi to someone — a little hello goes a long way.", "bubble.left.and.bubble.right.fill")
        case .inMail: ("Your In-Mail is clear", "Longer, thoughtful messages live here. Tap the pencil to write one.", "envelope.open.fill")
        case .requests: ("No requests right now", "When someone new wants to chat, you’ll decide here first.", "person.crop.circle.badge.checkmark")
        case .calls: ("No calls yet", "Your voice and video calls will show up here.", "phone.fill")
        }
        return (title ?? scoped.title, message ?? scoped.message, scoped.symbol)
    }

    /// The empty state's primary action: start a chat for the inbox, write
    /// a mail for In-Mail (A16). Other scopes have no primary action.
    private var startAction: (() -> Void)? {
        switch scope {
        case .inbox:
            return {
                // Round 59: the hello composer is a sheet over the hub (the push overlapped its header).
                if let hub { hub.showNewChat = true } else { app.navigation.push(.messages(.new)) }
                HapticEngine.shared.play(.navigation)
            }
        case .inMail:
            return {
                // A16: the empty state opens the composer directly — the
                // same route the hub's "+" create button pushes.
                app.navigation.push(.messages(.inMail(.compose)))
                HapticEngine.shared.play(.navigation)
            }
        default:
            return nil
        }
    }

    /// A16: In-Mail's empty state gets a compose CTA ("Compose"), following
    /// the inbox's "Start a chat" pattern; other scopes keep no button.
    private var primaryButtonTitle: String? {
        switch scope {
        case .inbox: "Start a chat"
        case .inMail: "Compose"
        default: nil
        }
    }

    /// New identifiers follow the `inmail.*` scheme; the inbox keeps its own.
    private var primaryButtonIdentifier: String? {
        switch scope {
        case .inbox: "messages.empty.start"
        case .inMail: "inmail.empty.compose"
        default: nil
        }
    }

    /// Round 21: the copy stays per scope, the layout is the shared `ModulaEmptyState`.
    /// A retry banner replaces the empty state: showing both at once claims
    /// the load both failed and succeeded with nothing found.
    var body: some View {
        VStack(spacing: 14) {
            if let retryMessage, let retry {
                MessagesRetryBanner(message: retryMessage, autoRetry: true, action: retry)
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.top, 8)
            }
            if retryMessage == nil {
                ModulaEmptyState(
                title: copy.title,
                message: copy.message,
                symbol: copy.symbol,
                primaryTitle: primaryButtonTitle,
                primarySymbol: "square.and.pencil",
                primaryAction: startAction,
                mood: scope == .inbox ? .wave : nil,
                    primaryIdentifier: primaryButtonIdentifier
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("messages.empty.\(String(describing: scope))")
    }
}

/// Compact inline glass banner with a retry button and optional
/// automatic retries (2s, 4s, 8s, 16s).
struct MessagesRetryBanner: View {
    let message: String
    var autoRetry = false
    let action: () async -> Void
    @State private var busy = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark")
                .foregroundStyle(.orange)
            Text(message)
                .font(.footnote.weight(.medium))
                .lineLimit(2)
            Spacer(minLength: 6)
            Button {
                Task { await run() }
            } label: {
                Group {
                    if busy { ProgressView().controlSize(.small) } else { Text("Retry").font(.footnote.weight(.semibold)) }
                }
                .padding(.horizontal, GeneratedDesignContract.Spacing.sm)
                .frame(minHeight: GeneratedDesignContract.Layout.minimumTouchTarget)
                .contentShape(Capsule())
            }
            .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
            .modulaPrimaryCTA()
            .disabled(busy)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .messagesGlass(Capsule())
        .task {
            guard autoRetry else { return }
            for delay in [2.0, 4.0, 8.0, 16.0] {
                try? await Task.sleep(for: .seconds(delay))
                if Task.isCancelled { return }
                await run()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("messages.retryBanner")
    }

    private func run() async {
        guard !busy else { return }
        busy = true
        await action()
        busy = false
    }
}

extension View {
    /// Real Liquid Glass on iOS 26, material fallback on older systems.
    @ViewBuilder
    func messagesGlass<S: Shape>(_ shape: S, tint: Color? = nil) -> some View {
        // Shared primitive: Liquid Glass on iOS 26, opaque fallback under Reduce Transparency / Lighter effects.
        self.modulaGlass(in: shape, interactive: false, tint: tint)
    }
}


/// C1: how long the composer waits before taking focus after a hold-to-react
/// overlay action. The overlay calls onSelect BEFORE it fades out (0.16 s
/// fade, onDismiss at 140 ms), so focusing synchronously raises the keyboard
/// while the overlay is still dismissing. 320 ms clears the dismissal with
/// margin (80 ms under Reduce Motion, where the dismiss is instant). No
/// overlay up: focus immediately.
enum ChatComposerFocusDelay {
    static func milliseconds(overlayUp: Bool, reduceMotion: Bool) -> Int {
        guard overlayUp else { return 0 }
        return reduceMotion ? 80 : 320
    }
}

// MARK: - Thread timeline

enum MessageTimeline {
    /// A centred time label before a message that starts a new day or follows an hour-long gap.
    static func separator(at index: Int, in items: [Message], calendar: Calendar = .current, now: Date = Date()) -> String? {
        guard items.indices.contains(index) else { return nil }
        let current = items[index].sentAt
        if index > 0 {
            let previous = items[index - 1].sentAt
            if calendar.isDate(previous, inSameDayAs: current), current.timeIntervalSince(previous) < 60 * 60 { return nil }
        }
        return label(for: current, calendar: calendar, now: now)
    }

    static func label(for date: Date, calendar: Calendar = .current, now: Date = Date()) -> String {
        var timeStyle = Date.FormatStyle(date: .omitted, time: .shortened)
        timeStyle.timeZone = calendar.timeZone
        let time = date.formatted(timeStyle)
        if calendar.isDate(date, inSameDayAs: now) { return "Today \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday \(time)"
        }
        if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day,
           (0..<7).contains(days) {
            var weekday = Date.FormatStyle().weekday(.wide)
            weekday.timeZone = calendar.timeZone
            return "\(date.formatted(weekday)) \(time)"
        }
        var day = Date.FormatStyle().day().month(.abbreviated)
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) { day = day.year() }
        day.timeZone = calendar.timeZone
        return "\(date.formatted(day)), \(time)"
    }

    /// Honest delivery wording from the server state; nothing for unknown.
    static func status(for delivery: MessageDeliveryState) -> String? {
        switch delivery {
        case .sending: "Sending…"
        case .sent: "Sent"
        case .delivered: "Delivered"
        case .read, .failed, .unknown: nil
        }
    }
}

struct MessageTimeSeparator: View {
    let label: String

    var body: some View {
        // Round 28: fading hairlines + day symbol; Round 42: the shared ModulaLabeledDivider.
        ModulaLabeledDivider(title: label, symbol: MessageDaySymbol.symbol(for: label), style: .quiet, accessibilityText: label)
            .frame(maxWidth: .infinity)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Empty chat: who you're talking to and a few one-tap openers (they only fill the composer).
struct MessageStarterView: View {
    let conversation: Conversation?
    var onPick: (String) -> Void
    @Environment(AppEnvironment.self) private var app

    private let openers = ["👋", "Hey!", "How’s it going?"]

    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 24)
            let person = conversation?.participants.first
            ModulaAvatar(initials: person?.initials ?? "?", url: person?.avatarURL, size: 84, name: person?.displayName)
                .overlay(alignment: .bottomTrailing) {
                    // A little Moliboo waves you in.
                    MolibooEmptyArt(mood: .wave, size: 40)
                        .offset(x: 30, y: 10)
                        .accessibilityHidden(true)
                }
                // C1: the empty chat arrives staggered, not all at once.
                .modulaAppear(delay: 0)
            VStack(spacing: 4) {
                Text(conversation?.title ?? "New conversation")
                    .font(.title3.weight(.bold))
                if let handle = conversation?.handleLabel {
                    Text(handle).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .modulaAppear(delay: 0.05)
            Text("Say hi — your first message starts the chat.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .modulaAppear(delay: 0.08)
            ModulaGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(Array(openers.enumerated()), id: \.element) { index, opener in
                        Button { onPick(opener) } label: {
                            Text(opener)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .frame(height: 36)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .modulaGlass(in: Capsule(), interactive: true)
                        .modulaAppear(delay: 0.12 + Double(index) * 0.04)
                    }
                }
            }
            .padding(.top, 4)
            Spacer(minLength: 24)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, ModulaLayout.contentInset)
        .accessibilityIdentifier("messages.starter")
    }
}

// MARK: - Direct (profile → chat)

/// Opens the 1:1 chat with `person`. Looks the thread up in the inbox (loading it if needed) and swaps
/// itself for the live conversation. With no thread yet it is a real new chat: the composer is always
/// there, and the first send creates the conversation (`POST /v1/conversations` with the text), then
/// swaps in the live thread. Failed first sends stay as a red bubble with tap-to-retry.
struct DirectMessageView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let person: String
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var resolving = true
    @State private var showsDirectFailureHint = true
    @State private var composerFocused = false
    @State private var pendingStickers: [PendingChatSticker] = []
    @State private var pendingGif: PendingChatGif?
    /// The field owns its text while it is being typed, exactly as an
    /// existing chat's composer does. It is loaded from the store on
    /// arrival and stored back as typed; it is never a view of an
    /// extraction, so no keystroke can stage, trim or delete anything
    /// under the caret.
    @State private var draftText = ""
    /// The chat the field and strip were loaded for; nothing is
    /// written before that load, or for another person.
    @State private var loadedDraftKey: ConversationID?
    @State private var panelTabRequest: ModulaComposerMediaPanel.Tab? = nil
    @State private var mediaStage: ComposeMediaStage = .collapsed
    @State private var showsFileImporter = false
    @StateObject private var photoLibrary = ModulaPhotoLibraryModel(includeVideos: true)
    /// Owned here so a server-pack sticker lands at the caret (I12).
    @State private var editor = ModulaRichEditorController()

    private var handle: String { person.trimmingCharacters(in: CharacterSet(charactersIn: "@")) }
    private var key: ConversationID { MessagingStore.pendingDirectKey(handle) }
    private var profile: ModulaProfile? {
        let key = handle.lowercased()
        return app.profile.sessions.values.lazy.compactMap(\.profile)
            .first { $0.handle.lowercased() == key || $0.id.lowercased() == key }
    }
    private var name: String { profile?.displayName ?? "@\(handle)" }
    private var initials: String {
        let parts = name.trimmingCharacters(in: CharacterSet(charactersIn: "@")).split(separator: " ")
        if parts.count >= 2 { return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased() }
        return String(name.trimmingCharacters(in: CharacterSet(charactersIn: "@")).prefix(2)).uppercased()
    }
    private var pending: [Message] { app.messaging.messages(for: key) }

    var body: some View {
        Group {
            if resolving {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Opening your chat with \(name)…").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("messages.direct.resolving")
            } else {
                newChat
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        VStack(spacing: 0) {
                            if showsDirectFailureHint, !resolving,
                               pending.contains(where: { $0.delivery == .failed }) {
                                Text("Not sent — tap the message to try again.")
                                    .font(.caption).foregroundStyle(.red)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                                    .padding(.horizontal, ModulaLayout.contentInset)
                                    .padding(.bottom, 6)
                                    .accessibilityIdentifier("messages.direct.failed")
                                    .transition(.opacity)
                            }
                            composer
                        }
                    }
                    // Leaving the new chat (back to Chats, or replaced by the real
                    // thread) drops the hint, so it can never linger over the list.
                    .onDisappear { showsDirectFailureHint = false }
                    .onAppear { showsDirectFailureHint = true }
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .modulaSoftScrollEdge()
        .task(id: person) { await resolve() }
        .accessibilityIdentifier("messages.direct")
        .accessibilityValue(RouteSerializer.serialize(.messages(.direct(person))))
    }

    private func resolve() async {
        if let found = app.messaging.directConversation(with: person) { open(found); return }
        await app.messaging.loadInboxIfNeeded()
        if let found = app.messaging.directConversation(with: person) { open(found); return }
        // Older threads may sit beyond the first page; one refresh before showing a new chat.
        await app.messaging.refreshInbox()
        if let found = app.messaging.directConversation(with: person) { open(found); return }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) { resolving = false }
    }

    private func open(_ conversation: Conversation) {
        app.navigation.replaceTop(with: .messages(.conversation(conversation.id)))
    }

    private var viewer: ConversationParticipant {
        ConversationParticipant(
            id: app.auth.account?.accountId ?? "me",
            handle: app.auth.account?.primaryHandle ?? "",
            displayName: app.auth.account?.displayName ?? "You",
            avatarURL: nil
        )
    }

    private var composer: some View {
        VStack(spacing: 0) {
            MessagePendingStickersStrip(stickers: pendingStickers, gif: pendingGif, onRemove: removePendingSticker,
                                        onRemoveGif: { pendingGif = nil; flushPendingStickers() })
            ChatAttachmentStage(conversationID: key, stage: $mediaStage, photoLibrary: photoLibrary)
            if !app.messaging.stagedAttachments(for: key).isEmpty {
                Text("Attachments aren't saved in the draft — send them before closing.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .accessibilityIdentifier("messages.direct.attachments-not-saved")
            }
            MessageComposer(
                text: $draftText,
                canSend: app.messaging.capabilities.startConversation,
                hasSendableStagedContent: ChatPendingStickers.hasSendableContent(stickers: pendingStickers, gif: pendingGif),
                showsAttachments: true,
                showsFormatting: true,
                largeText: dynamicTypeSize.isAccessibilitySize,
                focus: $composerFocused,
                attachmentOptions: newChatAttachmentOptions,
                onAttachmentOption: handleNewChatAttachmentOption,
                stagedAttachments: app.messaging.stagedAttachments(for: key).map(\.composerAttachment),
                onRemoveStagedAttachment: { app.messaging.removeStagedAttachment($0.id, conversation: key) },
                onPickSticker: { addSticker($0) },
                onPickGif: { gif in
                    pendingGif = PendingChatGif(url: gif.url, previewURL: gif.previewURL)
                    flushPendingStickers()
                    HapticEngine.shared.play(.selection)
                },
                onPickMediaURL: { url in
                    if ChatGifLink.isGIF(url) {
                        pendingGif = PendingChatGif(url: url)
                        flushPendingStickers()
                    } else if !editor.insert(url.absoluteString, separated: true), !editor.hasMarkedText {
                        draftText = draftText.isEmpty ? url.absoluteString : draftText + " " + url.absoluteString
                        flushPendingStickers()
                    }
                },
                requestedPanelTab: $panelTabRequest,
                editorController: editor
            ) {
                flushPendingStickers()
                // Files first: the conversation is created with nothing,
                // its encryption state recorded, and only then do the
                // files route (MessagingStore.startDirectMedia).
                if !app.messaging.stagedAttachments(for: key).isEmpty {
                    guard let items = app.messaging.takeStagedAttachments(conversation: key) else { return }
                    let caption = (app.messaging.drafts[key] ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    pendingStickers = []
                    pendingGif = nil
                    draftText = ""
                    Task {
                        if let conversation = await app.messaging.startDirectMedia(
                            handle: handle, items: items, text: caption, viewer: viewer
                        ) {
                            open(conversation)
                        }
                    }
                    return
                }
                // Audit I02: the draft and its stickers change hands now,
                // not when the request settles, so a sticker picked or a
                // word typed while it is away belongs to the next message.
                guard let text = app.messaging.takePendingDirectDraft(handle: handle) else { return }
                pendingStickers = []
                pendingGif = nil
                draftText = ""
                Task {
                    if let conversation = await app.messaging.startDirect(handle: handle, viewer: viewer, text: text) {
                        // First message: no centre-screen "Message sent" card. The starter
                        // crossfades into the thread and the new bubble springs in.
                        open(conversation)
                    }
                }
            }
        }
        // The stored draft is the truth on arrival, tokens included: a
        // sticker left in a chat that does not exist yet comes back in
        // the strip, visible and removable, instead of staying hidden
        // in the draft for the next keystroke to overwrite. A change of
        // person reloads for the same reason; one strip never carries
        // another chat's stickers.
        .onAppear { restorePendingStickers() }
        .onChange(of: key) { _, _ in restorePendingStickers() }
        .onChange(of: draftText) { _, _ in flushPendingStickers() }
        .fileImporter(
            isPresented: $showsFileImporter,
            allowedContentTypes: ChatAttachmentTray.fileTypes,
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                Task { await app.messaging.stageChatFiles(urls, conversation: key) }
            }
        }
    }

    private func restorePendingStickers() {
        let content = ChatPendingStickers.extractContent(app.messaging.drafts[key] ?? "")
        pendingStickers = content.stickers
        pendingGif = content.gif
        draftText = content.text
        loadedDraftKey = key
    }

    /// Write the field and the strip into the existing draft store
    /// now, not on disappear. Every keystroke and strip change calls
    /// this, so leaving, relaunching or a sticker with no words beside
    /// it needs no parting flush -- and there is deliberately none:
    /// after a first send succeeds the store carries any next draft
    /// into the real chat and clears this key, and a disappear flush
    /// would write its stickers back here. The text is the field's
    /// own, stored as typed and never re-extracted from the store:
    /// extraction here is what staged a GIF the moment its extension
    /// completed, stranded the query typed after it, pulled a GIF out
    /// of an unclosed spoiler, and deleted pasted tokens past four.
    private func flushPendingStickers() {
        guard loadedDraftKey == key else { return }
        app.messaging.drafts[key] = ChatPendingStickers.storedDraft(
            typed: draftText, stickers: pendingStickers, gif: pendingGif)
    }

    private func removePendingSticker(_ pending: PendingChatSticker) {
        pendingStickers.removeAll { $0.id == pending.id }
        flushPendingStickers()
    }

    /// Local stickers wait in the strip; server-pack stickers stay emoji text.
    private func addSticker(_ sticker: ModulaSticker) {
        if ModulaLocalSticker.from(sticker) != nil {
            guard pendingStickers.count < ChatPendingStickers.maxStickers else { return }
            pendingStickers.append(PendingChatSticker(sticker: sticker))
            flushPendingStickers()
            HapticEngine.shared.play(.selection)
        } else if !editor.insert(sticker.emoji, separated: true), !editor.hasMarkedText {
            // No editor to insert into, so the emoji joins the end of
            // the field as it always did.
            draftText = draftText.isEmpty ? sticker.emoji
                : draftText + (draftText.hasSuffix(" ") ? "" : " ") + sticker.emoji
            flushPendingStickers()
        }
    }

    /// New-chat attach tray: only options with a working path before
    /// the conversation exists. Photo, Camera and File stage here and
    /// send through create-then-send, which records the created
    /// chat's encryption state before any file routes; a chat that
    /// turns out encrypted on a server without encrypted media refuses
    /// honestly and keeps the strip. Voice note still has no first-
    /// message path, so it stays out rather than shipping a dead tile.
    private var newChatAttachmentOptions: [ModulaComposerAttachmentOption] {
        typealias O = ModulaComposerAttachmentOption
        let access = app.messaging.chatMediaAccess(for: key)
        var options = ChatAttachmentTray.mediaOptions(
            access: access,
            full: app.messaging.stagedAttachments(for: key).count >= access.maxAttachments
                && access.maxAttachments > 0
        )
        options += [
            O(id: "gif", title: "GIF", systemImage: "play.square.stack", tint: .purple),
            O(id: "sticker", title: "Sticker", systemImage: "seal", tint: .orange),
            O(id: "faces", title: "Faces", systemImage: "textformat.abc.dottedunderline", tint: .teal),
            O(id: "link", title: "Link", systemImage: "link", tint: .blue),
            O(id: "code", title: "Code", systemImage: "chevron.left.forwardslash.chevron.right", tint: .gray),
        ]
        return options
    }

    private func handleNewChatAttachmentOption(_ option: ModulaComposerAttachmentOption) {
        switch option.id {
        case "chat-photo":
            composerFocused = false
            mediaStage = .library
        case "chat-camera":
            composerFocused = false
            mediaStage = .camera
        case "chat-file": showsFileImporter = true
        case "gif": panelTabRequest = .gifs
        case "sticker": panelTabRequest = .stickers
        case "faces": panelTabRequest = .kaomoji
        default: break
        }
    }

    @ViewBuilder
    private var newChat: some View {
        if pending.isEmpty {
            ScrollView {
                VStack(spacing: 14) {
                    ModulaAvatar(initials: initials, url: profile?.avatarURL, size: 88, name: name)
                        .padding(.top, 36)
                        // C1: the new chat arrives staggered, not all at once.
                        .modulaAppear(delay: 0)
                    VStack(spacing: 4) {
                        Text(name).font(.title3.weight(.bold))
                        if profile != nil { Text("@\(handle)").font(.subheadline).foregroundStyle(.secondary) }
                    }
                    .modulaAppear(delay: 0.05)
                    Text("Say hi — your first message starts the chat.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .modulaAppear(delay: 0.08)
                    ModulaGlassGroup(spacing: 8) {
                        HStack(spacing: 8) {
                            ForEach(Array(["👋", "Hey!", "How’s it going?"].enumerated()), id: \.element) { index, opener in
                                Button {
                                    // An opener replaces the words, as it
                                    // always did; a staged sticker is not
                                    // words and stays staged.
                                    draftText = opener
                                    flushPendingStickers()
                                    composerFocused = true
                                    HapticEngine.shared.play(.selection)
                                } label: {
                                    Text(opener)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .padding(.horizontal, 12)
                                        .frame(height: 36)
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .modulaGlass(in: Capsule(), interactive: true)
                                .modulaAppear(delay: 0.12 + Double(index) * 0.04)
                            }
                        }
                    }
                    Button {
                        app.navigation.push(.profile(handle, .overview))
                        HapticEngine.shared.play(.navigation)
                    } label: {
                        Label("View identity", systemImage: "person.crop.circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                    .accessibilityIdentifier("messages.direct.profile")
                }
                .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("messages.direct.starter")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(pending) { message in
                        MessageBubble(message: message, showsStatus: true) { action in
                            if action.id == "retry" { retry(message) }
                            if action.id == "copy" { UIPasteboard.general.string = ModulaSelectableBody.message(message.body.text) }
                        }
                        .onTapGesture { if message.delivery == .failed { retry(message) } }
                        .accessibilityHint(message.delivery == .failed ? "Not sent. Double tap to retry." : "")
                    }
                    // The failure hint lives in the composer stack above the input
                    // (see `composer`), never at the end of the scroll content where
                    // it could slide under the composer and the bottom dock.
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.vertical, 12)
            }
            .defaultScrollAnchor(.bottom)
        }
    }

    private func retry(_ message: Message) {
        Task {
            if let conversation = await app.messaging.retryStartDirect(message: message, handle: handle, viewer: viewer) {
                open(conversation)
            }
        }
    }
}


// MARK: - Bubble details

/// Detects links in message text so they are tappable (opened by the system `openURL`).
enum MessageLinkText {
    /// Round 41: phone numbers are detected too and open the dialer (tel:) when tapped.
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue | NSTextCheckingResult.CheckingType.phoneNumber.rawValue)
    /// Round 41 speed: every bubble body pass rebuilt this (markup parse or a data-detector scan).
    /// Distinct texts are built once into a bounded memo. Round 46: the memo is main-actor isolated
    /// (its only caller is MessageBubble.body) instead of a locked global.
    @MainActor private static var memo: [String: AttributedString] = [:]

    @MainActor
    static func attributed(_ text: String) -> AttributedString {
        if let hit = memo[text] { return hit }
        let built = build(text)
        if memo.count > 500 { memo.removeAll(keepingCapacity: true) }
        memo[text] = built
        return built
    }

    /// Links show as a short, domain-first label ("kl-cc.co.uk/menu") that still opens the
    /// full address (through the link inspector), instead of a long URL truncated mid-host.
    private static func build(_ text: String) -> AttributedString {
        // Formatted messages (<span color>, **bold**, ||spoiler||…) go through the shared markup
        // renderer (which also links URLs) instead of showing the raw tags.
        if text.contains("<") || text.contains("*") || text.contains("_") || text.contains("~") || text.contains("|") || text.contains("`") || text.contains("=") || text.contains("+") {
            if !ModulaMarkup.parse(text).isEmpty { return ModulaMarkup.render(text, revealSpoilers: false) }
        }
        guard let detector, text.contains(".") || text.filter(\.isNumber).count >= 7 else { return AttributedString(text) }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var result = AttributedString()
        var cursor = text.startIndex
        for match in detector.matches(in: text, range: range) {
            let phoneURL = match.phoneNumber.flatMap { number -> URL? in
                let dialable = number.filter { $0.isNumber || $0 == "+" }
                return dialable.count >= 7 ? URL(string: "tel:\(dialable)") : nil
            }
            guard let url = match.url ?? phoneURL, let r = Range(match.range, in: text), r.lowerBound >= cursor else { continue }
            result += AttributedString(String(text[cursor..<r.lowerBound]))
            let web = url.scheme == "http" || url.scheme == "https"
            var link = AttributedString(web ? MessagePreviewText.displayLink(url) : String(text[r]))
            link.link = url
            link.underlineStyle = .single
            result += link
            cursor = r.upperBound
        }
        result += AttributedString(String(text[cursor...]))
        return result
    }
}

/// The small curved tail on the last bubble of a run (drawn for the trailing side; mirrored for incoming).
struct MessageBubbleTail: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY),
                       control: CGPoint(x: rect.minX + rect.width * 0.15, y: rect.maxY * 0.9))
        p.addQuadCurve(to: CGPoint(x: rect.minX - 1, y: rect.maxY - 1),
                       control: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// Bubble-shaped placeholder while a chat loads (layout matches the real thread, so nothing jumps).
struct MessagesThreadSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false
    private let rows: [(own: Bool, width: CGFloat)] = [
        (false, 190), (false, 120), (true, 220), (false, 160), (true, 96), (true, 180), (false, 210)
    ]

    var body: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack {
                    if row.own { Spacer(minLength: 48) }
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.primary.opacity(row.own ? 0.11 : 0.07))
                        .frame(width: row.width, height: 38)
                    if !row.own { Spacer(minLength: 48) }
                }
            }
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.bottom, 16)
        .opacity(pulse ? 0.55 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading messages")
    }
}


// MARK: - Smart replies, read aloud, forward, chat info

/// Tiny on-device heuristics; no text leaves the phone.
enum MessageSmartReplies {
    static func suggestions(for text: String) -> [String] {
        let t = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count < 400 else { return [] }
        let words = Set(t.split { !$0.isLetter }.map(String.init))
        if t.contains("thank") { return ["You’re welcome!", "Anytime 😊", "❤️"] }
        if t.hasSuffix("?") {
            if words.contains("when") || t.contains("what time") { return ["Later today?", "Tomorrow works", "Let me check"] }
            if t.contains("how are") || t.contains("how’s it") || t.contains("how's it") { return ["Good, you?", "Pretty great!", "Busy but good"] }
            return ["Yes!", "Not sure yet", "Let me check"]
        }
        if !words.isDisjoint(with: ["hey", "hi", "hello", "yo", "hiya"]) { return ["Hey! 👋", "Hi!", "What’s up?"] }
        if !words.isDisjoint(with: ["haha", "lol", "lmao"]) || t.contains("😂") { return ["😂", "Haha", "Too good"] }
        return ["👍", "Sounds good", "Love it"]
    }
}

/// VoiceOver-independent read-aloud from the long-press menu.
@MainActor
enum MessageSpeech {
    private static let synthesizer = AVSpeechSynthesizer()
    static func speak(_ text: String) {
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(AVSpeechUtterance(string: text))
    }
}

/// Forward a message to other chats with the real send route. Each row confirms in place.
struct ForwardMessageSheet: View {
    let message: Message
    let excluding: ConversationID
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var sentTo: Set<ConversationID> = []
    @State private var busy: Set<ConversationID> = []

    var body: some View {
        NavigationStack {
            List(app.messaging.visibleConversations.filter { $0.id != excluding }) { conversation in
                HStack(spacing: 12) {
                    ConversationAvatar(participants: conversation.participants, size: 40)
                    Text(conversation.title).font(.body.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 8)
                    Button {
                        busy.insert(conversation.id)
                        Task {
                            if await app.messaging.sendPrepared(text: message.body.text, conversation: conversation.id) {
                                sentTo.insert(conversation.id)
                                HapticEngine.shared.play(.success)
                            }
                            busy.remove(conversation.id)
                        }
                    } label: {
                        Text(sentTo.contains(conversation.id) ? "Sent" : "Send")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .frame(minHeight: 36)
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: .lightImpact))
                    .modulaPrimaryCTA()
                    .disabled(sentTo.contains(conversation.id) || busy.contains(conversation.id))
                    .accessibilityLabel(sentTo.contains(conversation.id) ? "Sent to \(conversation.title)" : "Send to \(conversation.title)")
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .navigationTitle("Forward")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    MessagesDoneButton { dismiss() }
                }
            }
        }
        .accessibilityIdentifier("messages.forward")
    }
}

/// Chat info: who, quick actions, search inside this chat and the links you've shared.
struct ChatInfoSheet: View {
    let conversationID: ConversationID
    var onJump: (MessageID) -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var nickname = ""
    @State private var showsWallpaper = false
    @State private var confirmBlock = false
    @State private var blocked = false
    @State private var showSchedule = false
    @State private var nicknameGeneration: Int?

    private var conversation: Conversation? { app.messaging.conversation(id: conversationID) }
    private var messages: [Message] { app.messaging.messages(for: conversationID) }
    /// Find 432: every conversation states its real encryption state.
    /// The row used to exist only for one-to-one chats and always read
    /// "End-to-end", turned on or not.
    private var encryptionTruth: ConversationEncryptionTruth.State {
        ConversationEncryptionTruth.state(
            kind: conversation?.kind ?? .unknown,
            treatedAsEncrypted: app.messaging.isTreatedAsEncrypted(conversationID),
            loadedMessageIDs: messages.map(\.id))
    }
    private var starred: [Message] { messages.filter { app.messaging.isStarred($0.id) }.reversed() }

    private var matches: [Message] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        return Array(messages.filter { $0.body.text.lowercased().contains(q) }.reversed().prefix(50))
    }
    private var links: [URL] {
        var seen = Set<URL>()
        return messages.reversed().compactMap { MessageInlineContent.firstURL(in: $0.body.text) }.filter { seen.insert($0).inserted }
    }

    @FocusState private var searchFocused: Bool
    @State private var showsSearch = false

    private var imageURLs: [URL] {
        var seen = Set<URL>()
        return messages.reversed().compactMap { message -> URL? in
            guard let url = MessageInlineContent.firstURL(in: message.body.text),
                  case .image(let image) = MessageInlineContent.classify(url) else { return nil }
            return image
        }.filter { seen.insert($0).inserted }
    }

    /// Settings-style Chat info: header, quick actions, then grouped glass sections. Every row
    /// is wired to something the app really does; unsupported ideas are left out, not faked.
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    header
                    quickActions
                    if showsSearch || !query.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            MessagesGlassSearchField(text: $query, prompt: "Search this chat")
                                .focused($searchFocused)
                            if !query.isEmpty { searchResults }
                            Text("Search covers the messages loaded on this device.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    infoGroup("Chat info") {
                        NavigationLink {
                            ChatSharedContentView(images: imageURLs, links: links, messages: messages)
                        } label: {
                            infoRow("Media, links and files", symbol: "photo.on.rectangle",
                                    value: imageURLs.isEmpty && links.isEmpty ? "None yet" : "\(imageURLs.count + links.count)")
                        }
                        .buttonStyle(.plain)
                        infoDivider
                        NavigationLink {
                            ChatStarredView(messages: starred) { id in
                                dismiss()
                                onJump(id)
                            }
                        } label: {
                            infoRow("Starred messages", symbol: "star", value: starred.isEmpty ? "None" : "\(starred.count)")
                        }
                        .buttonStyle(.plain)
                    }
                    if let conversation {
                        infoGroup("Encryption", footer: encryptionTruth.headline) {
                            NavigationLink {
                                E2EEEncryptionInfoView(
                                    conversationID: conversationID,
                                    initialRemoteActorID: conversation.kind == .direct ? (app.messaging.cachedE2EERemote(for: conversationID)?.id ?? "") : "",
                                    initialRemoteName: conversation.kind == .direct ? (app.messaging.cachedE2EERemote(for: conversationID)?.displayName ?? "") : "",
                                    kind: conversation.kind,
                                    loadedMessageIDs: messages.map(\.id))
                            } label: {
                                // Find 493: the title reads the safety-number gate,
                                // so while it is closed this row promises only the
                                // encryption screen; symbol and value stay the real
                                // conversation encryption truth from main.
                                infoRow(SafetyNumberGate.chatInfoRowTitle(
                                            isDirect: conversation.kind == .direct,
                                            encryptionOn: app.messaging.isTreatedAsEncrypted(conversationID)),
                                        symbol: encryptionTruth.symbol, value: encryptionTruth.rowValue)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("messages.info.encryption")
                            .accessibilityLabel("Encryption. \(encryptionTruth.headline)")
                        }
                    }
                    if conversation?.kind == .group, app.messaging.capabilities.groups {
                        infoGroup("Group") {
                            NavigationLink {
                                GroupInfoView(conversationID: conversationID)
                            } label: {
                                infoRow("Group info", symbol: "person.3", value: conversation?.group.map { "\($0.memberCount) people" } ?? "Members")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if MessagePrivacyAuth.isAvailable {
                        infoGroup("Privacy", footer: "Locked chats ask for \(ChatLockStore.biometryTitle) each time you open the app. Only this iPhone is affected.") {
                            HStack(spacing: 12) {
                                rowIcon("lock")
                                Toggle("Lock with \(ChatLockStore.biometryTitle)", isOn: Binding(
                                    get: { ChatLockStore.shared.isLocked(conversationID) },
                                    set: { on in Task { _ = await ChatLockStore.shared.setLocked(on, conversationID) } }
                                ))
                            }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("messages.chatInfo.lock")
                        }
                    }
                    infoGroup("Sending") {
                        UndoSendGracePicker()
                    }
                    infoGroup("Customise", footer: "Only you see your nickname, wallpaper and bubble colour.") {
                        NavigationLink {
                            ChatCustomiseView(conversationID: conversationID)
                        } label: {
                            infoRow("Customise", symbol: "paintpalette", value: "Colour and wallpaper")
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("messages.info.customise")
                        infoDivider
                        // Labelled Nickname row (the bare field used to read as a stray "Hello" row).
                        HStack(spacing: 12) {
                            rowIcon("character.cursor.ibeam")
                            Text("Nickname").font(.body).foregroundStyle(.primary).fixedSize()
                            Spacer(minLength: 8)
                            TextField("Add", text: $nickname)
                                .multilineTextAlignment(.trailing)
                                .foregroundStyle(.secondary)
                                .submitLabel(.done)
                                .onSubmit { app.messaging.setNickname(nickname, for: conversationID) }
                                .accessibilityLabel("Nickname")
                                .accessibilityValue(nickname.isEmpty ? "None" : nickname)
                        }
                        .frame(minHeight: 50)
                        infoDivider
                        Button { showsWallpaper = true } label: {
                            infoRow("Wallpaper", symbol: "photo.artframe",
                                    value: app.messaging.wallpaperOverride(for: conversationID) == nil
                                        ? "Default" : app.messaging.wallpaper(for: conversationID).title)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("messages.info.wallpaper")
                        if !app.messaging.capabilities.features4.chatThemes.isEmpty {
                            infoDivider
                            ChatThemePicker(conversationID: conversationID)
                                .padding(.vertical, 10)
                        }
                    }
                    infoGroup("Tools", footer: "Scheduled messages and quick replies are kept on this iPhone.") {
                        ChatToolsSection(
                            conversationID: conversationID,
                            title: conversation.map { app.messaging.title(for: $0) } ?? "Chat",
                            exportText: {
                                ChatTranscriptExporter.transcript(
                                    title: conversation.map { app.messaging.title(for: $0) } ?? "Chat",
                                    messages: messages
                                )
                            },
                            onSchedule: { showSchedule = true }
                        ) { title, symbol, value, chevron in
                            infoRow(title, symbol: symbol, value: value, chevron: chevron)
                        }
                    }
                    infoGroup("Actions") {
                        Button {
                            showsSearch = true
                            searchFocused = true
                        } label: {
                            infoRow("Search in conversation", symbol: "magnifyingglass", chevron: false)
                        }
                        .buttonStyle(.plain)
                        if app.messaging.capabilities.mute || !app.messaging.capabilities.features4.notificationLevels.isEmpty {
                            infoDivider
                            ChatNotificationPresetsMenu(conversationID: conversationID) { title, symbol, value in
                                infoRow(title, symbol: symbol, value: value, chevron: false)
                            }
                        }
                        infoDivider
                        Button {
                            dismiss()
                            app.navigation.push(.settings(.chats(.root)))
                        } label: {
                            infoRow("Chat settings", symbol: "gearshape", value: "All chats")
                        }
                        .buttonStyle(.plain)
                    }
                    infoGroup("Privacy & support", footer: "Read receipts and previews are app-wide settings in Chats.") {
                        Button {
                            dismiss()
                            app.navigation.push(.settings(.chats(.privacy)))
                        } label: {
                            infoRow("Read receipts & privacy", symbol: "eye", value: "All chats")
                        }
                        .buttonStyle(.plain)
                        if let person = conversation?.participants.first, app.messaging.capabilities.block {
                            infoDivider
                            Button(role: .destructive) {
                                confirmBlock = true
                            } label: {
                                HStack(spacing: 12) {
                                    rowIcon("hand.raised", tint: .red)
                                    Text(blocked ? "Blocked" : "Block \(person.displayName)").foregroundStyle(.red)
                                    Spacer(minLength: 0)
                                }
                                .frame(minHeight: 50)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(blocked)
                            .confirmationDialog("Block \(person.displayName)?", isPresented: $confirmBlock, titleVisibility: .visible) {
                                Button("Block", role: .destructive) {
                                    Task { blocked = await app.messaging.block(person) }
                                }
                            } message: {
                                Text("They won't be able to message you. You can unblock them from their profile.")
                            }
                        }
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .navigationTitle("Chat info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    MessagesDoneButton { dismiss() }
                }
            }
        }
        // Translucent sheet (same precedent as ModulaMascotHost): the thread shows
        // through blurred instead of a solid white slab. The info sections are
        // already glass, so they stay readable over it.
        .presentationBackground(.thinMaterial)
        .sheet(isPresented: $showSchedule) {
            Group {
                // Shared-sheet step 5: no detents anywhere, so it opened
                // full height for a short form — .form now.
                ModulaSheet(sizing: .form) {
                    ChatScheduleSheet(conversationID: conversationID)
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsWallpaper) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .full) {
                    ChatWallpaperPickerSheet(conversationID: conversationID)
                }
            }
            .modulaSheetStyle()
        }
        .onAppear {
            nicknameGeneration = app.messaging.accountGeneration
            nickname = app.messaging.nicknames[conversationID] ?? ""
        }
        .onDisappear {
            if let nicknameGeneration {
                app.messaging.setNickname(nickname, for: conversationID, generation: nicknameGeneration)
            }
        }
        .accessibilityIdentifier("messages.info")
    }

    private var header: some View {
        VStack(spacing: 8) {
            ConversationAvatar(participants: conversation?.participants ?? [], size: 96)
                .padding(.top, 8)
            Text(conversation?.title ?? "Chat").font(.title2.weight(.bold)).multilineTextAlignment(.center)
            if let handle = conversation?.handleLabel {
                Text(handle).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var quickActions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: 12) {
            if let person = conversation?.participants.first {
                circleAction("Identity", symbol: "person.fill") {
                    dismiss()
                    app.navigation.push(.profile(person.routeID, .overview))
                }
            }
            NavigationLink {
                ChatCustomiseView(conversationID: conversationID)
            } label: {
                circleActionLabel("Customise", symbol: "paintpalette.fill")
            }
            .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: .lightImpact))
            .accessibilityLabel("Customise")
            .accessibilityIdentifier("messages.chatInfo.customise")
            circleAction("Search", symbol: "magnifyingglass") {
                showsSearch = true
                searchFocused = true
            }
            NavigationLink {
                ChatNicknameEditor(conversationID: conversationID)
            } label: {
                circleActionLabel("Nicknames", symbol: "character.cursor.ibeam")
            }
            .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: .lightImpact))
            .accessibilityLabel("Nicknames")
            if conversation?.kind == .direct {
                // Calls: disabled with "coming soon" until the server enables them.
                ForEach([CallMediaKind.audio, .video], id: \.self) { kind in
                    let allowed = app.calls.canStartCall(kind)
                    circleAction(kind == .video ? "Video" : "Call", symbol: kind == .video ? "video.fill" : "phone.fill") {
                        dismiss()
                        CallsActions.call(conversationID, kind: kind, app: app)
                    }
                    .opacity(allowed ? 1 : 0.4)
                    .accessibilityHint(allowed ? "" : "Calling is coming soon")
                }
            }
            if app.messaging.capabilities.mute {
                circleAction(conversation?.isMuted == true ? "Unmute" : "Mute",
                             symbol: conversation?.isMuted == true ? "bell.fill" : "bell.slash.fill") {
                    Task { await app.messaging.toggleMute(conversationID) }
                }
            }
            Menu {
                Button(app.messaging.isPinned(conversationID) ? "Unpin" : "Pin",
                       systemImage: app.messaging.isPinned(conversationID) ? "pin.slash" : "pin") {
                    app.messaging.togglePin(conversationID)
                }
                Button("Search in Chat", systemImage: "magnifyingglass") {
                    showsSearch = true
                    searchFocused = true
                }
                Button("Nudge", systemImage: "hand.wave") {
                    HapticEngine.shared.play(.confirmation)
                    Task { _ = await app.messaging.sendPrepared(text: "👋", conversation: conversationID) }
                }
            } label: {
                VStack(spacing: 6) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 50, height: 50)
                        .modulaGlass(in: Circle(), interactive: true)
                    Text("More").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(width: 58)
            }
            .accessibilityLabel("More actions")
        }
        }
        .scrollClipDisabled()
        .frame(maxWidth: .infinity)
    }

    private func circleAction(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            circleActionLabel(title, symbol: symbol)
        }
        .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: .lightImpact))
        .accessibilityLabel(title)
    }

    private func circleActionLabel(_ title: String, symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 50, height: 50)
                .modulaGlass(in: Circle(), interactive: true)
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(width: 58)
        .contentShape(Rectangle())
    }

    private func infoGroup<Content: View>(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 6)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content() }
                .padding(.horizontal, 14)
                .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
            if let footer {
                Text(footer).font(.caption).foregroundStyle(.secondary).padding(.leading, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func infoRow(_ title: String, symbol: String, value: String? = nil, chevron: Bool = true) -> some View {
        HStack(spacing: 12) {
            rowIcon(symbol)
            Text(title).font(.body).foregroundStyle(.primary)
            Spacer(minLength: 8)
            if let value { Text(value).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            if chevron {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }

    private func rowIcon(_ symbol: String, tint: Color? = nil) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            // Neutral monochrome symbol in a grey tile (destructive rows pass red).
            .foregroundStyle(tint ?? Color.primary)
            .frame(width: 32, height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill((tint ?? Color.primary).opacity(0.1)))
            .accessibilityHidden(true)
    }

    private var infoDivider: some View { Divider().padding(.leading, 44) }

    @ViewBuilder
    private var searchResults: some View {
        if matches.isEmpty {
            Text("No messages match “\(query)”.").font(.subheadline).foregroundStyle(.secondary).padding(.top, 12)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(matches) { message in
                    Button {
                        dismiss()
                        onJump(message.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(message.isOwn ? "You" : message.sender.displayName) · \(MessageTimeline.label(for: message.sentAt))")
                                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text(MessagePreviewText.plain(message.body.text)).font(.subheadline).foregroundStyle(.primary).lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
        }
    }

    private var linksSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Shared links").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(links.prefix(20), id: \.self) { url in
                Link(destination: url) {
                    HStack(spacing: 10) {
                        Image(systemName: "link").foregroundStyle(.primary)
                        Text(url.host() ?? url.absoluteString).font(.subheadline).lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .modulaGlass(in: Capsule(), interactive: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}


/// Chat info → Media, links and files, built only from messages loaded on this device.
struct ChatSharedContentView: View {
    let images: [URL]
    let links: [URL]
    /// Loaded messages, for photo attachments and voice notes (newest first in the lists).
    var messages: [Message] = []
    enum Tab: String, CaseIterable, Identifiable { case media = "Media", links = "Links", voice = "Voice", files = "Files"; var id: String { rawValue } }
    @State private var tab: Tab = .media
    @State private var viewing: ChatViewerItem?
    @Environment(AppEnvironment.self) private var app

    struct ChatViewerItem: Identifiable { let id = UUID(); let url: URL; let image: UIImage }

    /// Tempo Chat media is view-only (spec decision 4): when these
    /// messages belong to a tempo conversation, the viewer opened
    /// from here gets no save action either.
    private var sharedContentIsTempo: Bool {
        guard let id = messages.first?.conversationID else { return false }
        return app.messaging.conversation(id: id)?.kind == .tempo
    }

    var body: some View {
        VStack(spacing: 12) {
            ModulaSegmentedControl("Show", selection: $tab, options: Tab.allCases) { tabTitle($0) }
            .padding(.horizontal, ModulaLayout.contentInset)
            ScrollView {
                switch tab {
                case .media: mediaGrid
                case .links: linkList
                case .voice: voiceList
                case .files: fileList
                }
            }
        }
        .padding(.top, 8)
        .navigationTitle("Media, links and files")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $viewing) { item in
            MessageImageViewer(url: item.url, preview: item.image)
                .environment(\.modulaTempoMediaRestricted, sharedContentIsTempo)
        }
    }

    /// Linked images only. Real attachments render through their own
    /// tiles below — a protected or sealed attachment has no URL a
    /// general image view may fetch, and must never be flattened into
    /// one here.
    private var allImages: [URL] {
        var seen = Set<URL>()
        return images.filter { seen.insert($0).inserted }
    }

    private var visualAttachments: [(message: Message, attachment: MessageAttachment)] {
        messages.reversed().flatMap { message in
            message.kind == .voice ? [] : message.attachments.filter(\.isVisual).map { (message, $0) }
        }
    }

    private var fileAttachments: [(message: Message, attachment: MessageAttachment)] {
        messages.reversed().flatMap { message in
            message.kind == .voice ? [] : message.attachments.filter { !$0.isVisual }.map { (message, $0) }
        }
    }

    @ViewBuilder private var fileList: some View {
        if fileAttachments.isEmpty {
            empty("No files yet", "Files sent in this chat appear here.", symbol: "doc")
        } else {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(fileAttachments, id: \.attachment.id) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(item.message.isOwn ? "You" : item.message.sender.displayName) · \(MessageTimeline.label(for: item.message.sentAt))")
                            .font(.caption).foregroundStyle(.secondary)
                        ChatAttachmentTile(
                            attachment: item.attachment, message: item.message,
                            pending: app.messaging.isPendingRequest(item.message.conversationID) && !item.message.isOwn
                        )
                    }
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
        }
    }

    private var voiceNotes: [(message: Message, attachment: MessageAttachment)] {
        messages.reversed().compactMap { message in message.voiceAttachment.map { (message, $0) } }
    }

    @ViewBuilder private var voiceList: some View {
        if voiceNotes.isEmpty {
            empty("No voice notes yet", "Voice notes sent in this chat appear here.", symbol: "waveform")
        } else {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(voiceNotes, id: \.attachment.id) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(item.message.isOwn ? "You" : item.message.sender.displayName) · \(MessageTimeline.label(for: item.message.sentAt))")
                            .font(.caption).foregroundStyle(.secondary)
                        MessageVoicePlayer(attachment: item.attachment, accent: Color.modulaPrimaryFill)
                            .padding(10)
                            .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
        }
    }

    @ViewBuilder private var mediaGrid: some View {
        let images = allImages
        if images.isEmpty, visualAttachments.isEmpty {
            empty("No photos yet", "Photos, videos and image links shared in this chat appear here.", symbol: "photo")
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if !visualAttachments.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                        ForEach(visualAttachments, id: \.attachment.id) { item in
                            ChatAttachmentTile(
                                attachment: item.attachment, message: item.message,
                                pending: app.messaging.isPendingRequest(item.message.conversationID) && !item.message.isOwn,
                                square: true
                            )
                        }
                    }
                    .padding(.horizontal, 2)
                }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                ForEach(images, id: \.self) { url in
                    ModulaRemoteImage(url: url, cacheKey: "message-inline:\(url.absoluteString)", maximumPixelSize: 600) { phase in
                        switch phase {
                        case .success(let image):
                            Button { viewing = ChatViewerItem(url: url, image: image) } label: {
                                Color.clear
                                    .aspectRatio(1, contentMode: .fit)
                                    .overlay { Image(uiImage: image).resizable().scaledToFill() }
                                    .clipped()
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Photo from \(url.host() ?? "link")")
                        default:
                            Color.primary.opacity(0.06).aspectRatio(1, contentMode: .fit)
                        }
                    }
                }
            }
            .padding(.horizontal, 2)
            }
        }
    }

    @ViewBuilder private var linkList: some View {
        if links.isEmpty {
            empty("No links yet", "Links shared in this chat appear here.", symbol: "link")
        } else {
            LazyVStack(spacing: 8) {
                ForEach(links, id: \.self) { url in
                    Link(destination: url) {
                        HStack(spacing: 12) {
                            Image(systemName: "link").foregroundStyle(.primary).frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(MessagePreviewText.displayHost(url)).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                Text(MessagePreviewText.displayLink(url)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 56)
                        .modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
                    }
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .messageLinkInspector()
        }
    }

    private func tabTitle(_ tab: Tab) -> String {
        switch tab {
        case .media:
            let count = allImages.count + visualAttachments.count
            return count == 0 ? "Media" : "Media (\(count))"
        case .links: return links.isEmpty ? "Links" : "Links (\(links.count))"
        case .voice: return voiceNotes.isEmpty ? "Voice" : "Voice (\(voiceNotes.count))"
        case .files: return fileAttachments.isEmpty ? "Files" : "Files (\(fileAttachments.count))"
        }
    }

    private func empty(_ title: String, _ detail: String, symbol: String) -> some View {
        ContentUnavailableView(title, systemImage: symbol, description: Text(detail)).padding(.top, 40)
    }
}

/// Chat info → Starred messages (device-only stars), rendered without raw tokens.
struct ChatStarredView: View {
    let messages: [Message]
    var onJump: (MessageID) -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        ScrollView {
            if messages.isEmpty {
                ContentUnavailableView("No starred messages", systemImage: "star",
                                       description: Text("Touch and hold a message, then choose Star.")).padding(.top, 40)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(messages) { message in
                        Button { onJump(message.id) } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: "star.fill").foregroundStyle(.primary).padding(.top, 2)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(message.isOwn ? "You" : message.sender.displayName) · \(MessageTimeline.label(for: message.sentAt))")
                                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text(MessagePreviewText.plain(message.body.text)).font(.subheadline).foregroundStyle(.primary).lineLimit(3)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(14)
                            .modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
            }
        }
        .navigationTitle("Starred messages")
        .navigationBarTitleDisplayMode(.inline)
    }
}


/// Three overlapping faces from your circle (top right of the inbox).
struct MessagesCircleStack: View {
    let people: [(ConversationID, ConversationParticipant)]
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let canvas = ModulaPalette.resolve(app.appearance, scheme: colorScheme).canvas
        HStack(spacing: -12) {
            // Round 46: identity by conversation, so a reorder moves faces instead of rebuilding
            // (and re-fetching) every avatar.
            ForEach(Array(people.enumerated()), id: \.element.0) { index, item in
                ModulaAvatar(initials: item.1.initials, url: item.1.avatarURL, size: 30, name: item.1.displayName)
                    .overlay(Circle().stroke(canvas, lineWidth: 2))
                    .zIndex(Double(people.count - index))
            }
        }
        .frame(height: 36)
        .contentShape(Rectangle())
    }
}


// MARK: - Messaging v2 pieces

struct MessageReplyQuote: View {
    let preview: MessageReplyPreview
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        HStack(spacing: 8) {
            Capsule().fill(Color.primary).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(preview.senderName).font(.caption.weight(.semibold)).foregroundStyle(Color.primary)
                Text(preview.deleted ? "Unsent message" : MessagePreviewText.plain(preview.body))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            // A quoted sticker shows the sticker itself, not its internal name.
            if !preview.deleted, let sticker = ModulaLocalSticker.extract(MessageQuoteText.split(preview.body).body).stickers.first {
                ModulaLocalStickerView(sticker: sticker, size: 30)
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.06)))
        .accessibilityElement(children: .combine)
    }
}

/// The emoji that pops up and floats off a bubble when you double-tap to react. Under Reduce Motion it only
/// fades in and out in place.
struct MessageReactionBurst: View {
    struct Token: Equatable {
        let id = UUID()
        let emoji: String
    }

    struct Frame {
        var scale = 0.4
        var rise = 0.0
        var opacity = 0.0
    }

    let emoji: String
    @State private var fired = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(emoji)
            .font(.system(size: 40))
            .fixedSize()
            .keyframeAnimator(initialValue: Frame(), trigger: fired) { view, frame in
                view.scaleEffect(frame.scale).offset(y: -frame.rise).opacity(frame.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    SpringKeyframe(reduceMotion ? 1.0 : 1.3, duration: reduceMotion ? 0.01 : 0.22, spring: .bouncy)
                    SpringKeyframe(1.0, duration: 0.2)
                    LinearKeyframe(reduceMotion ? 1.0 : 0.9, duration: 0.4)
                }
                KeyframeTrack(\.rise) {
                    LinearKeyframe(0, duration: 0.3)
                    CubicKeyframe(reduceMotion ? 0 : 34, duration: 0.5)
                }
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(1, duration: 0.12)
                    LinearKeyframe(1, duration: 0.38)
                    LinearKeyframe(0, duration: 0.3)
                }
            }
            .onAppear { fired = true }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct MessageReactionsRow: View {
    /// Round 60: how far the badge row tucks up into the bubble's bottom padding (VStack spacing is 6).
    static let tuck: CGFloat = -10
    /// Inset from the bubble's outer edge so the badge reads as sitting on its corner.
    static let cornerInset: CGFloat = 10
    let reactions: [MessageReaction]
    var inspectsOnTap = false
    var onTap: (String) -> Void
    var onInspect: (() -> Void)? = nil
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 4) {
            ForEach(reactions, id: \.emoji) { reaction in
                Button {
                    if inspectsOnTap, let onInspect { onInspect() } else { onTap(reaction.emoji) }
                } label: {
                    HStack(spacing: 3) {
                        MessageEmojiLabel(emoji: reaction.emoji, fontSize: 16)
                        if reaction.count > 1 {
                            Text("\(reaction.count)").font(.caption2.weight(.semibold)).monospacedDigit()
                        }
                    }
                    .padding(.horizontal, 7)
                    .frame(minWidth: 36, minHeight: 26)
                    .contentShape(Capsule())
                    .modulaGlass(in: Capsule(), interactive: true)
                    .overlay {
                        // Own reaction: a soft fill, never a heavy black outline.
                        if reaction.mine { Capsule().fill(Color.primary.opacity(0.10)) }
                    }
                    .contentTransition(.numericText(value: Double(reaction.count)))
                }
                .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
                .transition(reduceMotion ? .opacity : .scale(scale: 0.3).combined(with: .opacity))
                .accessibilityLabel(Self.accessibilityLabel(reaction))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.6), value: reactions.map(\.emoji))
    }

    static func accessibilityLabel(_ reaction: MessageReaction) -> String {
        let who = reaction.mine ? "including you" : ""
        if reaction.count == 1 {
            return reaction.mine ? "Your \(reaction.emoji) reaction" : "1 \(reaction.emoji) reaction"
        }
        return "\(reaction.count) \(reaction.emoji) reactions \(who)".trimmingCharacters(in: .whitespaces)
    }
}

/// Three soft dots in a glass pill while the other person types (v2 typing route).
struct MessagesTypingBubble: View {
    let people: [ConversationParticipant]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Round 28 speed: the dot wave stops while the app isn't active.
    @Environment(\.scenePhase) private var scenePhase

    /// "Ana is typing", "Ana and Ben are typing", "Ana and 3 others are typing".
    private var caption: String {
        let names = people.map { $0.displayName.split(separator: " ").first.map(String.init) ?? $0.displayName }
        switch names.count {
        case 0: return "Someone is typing"
        case 1: return "\(names[0]) is typing"
        case 2: return "\(names[0]) and \(names[1]) are typing"
        default: return "\(names[0]) and \(names.count - 1) others are typing"
        }
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ZStack {
                ForEach(Array(people.prefix(2).enumerated().reversed()), id: \.offset) { index, person in
                    ModulaAvatar(initials: person.initials, url: person.avatarURL, size: 28)
                        .offset(x: CGFloat(index) * 10, y: CGFloat(index) * -6)
                }
            }
            .frame(width: people.count > 1 ? 38 : 28, height: 28, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                // Round 28: the caption shows in 1:1 chats too.
                if !people.isEmpty {
                    Text(caption).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                // One phase-driven wave (cheaper than three repeatForever animations).
                PhaseAnimator(reduceMotion || scenePhase != .active ? [0] : [0, 1, 2]) { phase in
                    HStack(spacing: 5) {
                        ForEach(0..<3, id: \.self) { index in
                            Circle()
                                .fill(Color.secondary)
                                .frame(width: 7, height: 7)
                                .opacity(reduceMotion ? 0.7 : (phase == index ? 1 : 0.4))
                                .offset(y: !reduceMotion && phase == index ? -3 : 0)
                        }
                    }
                } animation: { _ in .easeInOut(duration: 0.3) }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .modulaGlass(in: Capsule(), interactive: false)
                .overlay(alignment: .bottomLeading) {
                    MessageTypingTail().offset(x: -6, y: 8)
                }
            }
            Spacer(minLength: 48)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption)
    }
}

/// Per-chat wallpaper (device only). Soft, low-contrast washes so bubbles always stay legible.
enum MessagesWallpaperTheme: String, CaseIterable, Identifiable, Sendable {
    /// `accent` (coral glow) was retired; stored values of it read as no wallpaper.
    case none, graphite, dusk, ocean, meadow, sand, ember, spectral, photo
    /// Nature scenes (t237u), drawn procedurally with gentle motion.
    case aurora, waves, forest, rain, snow, starry, sunset, fireflies, sakura
    /// Changes through the day: sunrise/sunset, waves by day, aurora or stars at night.
    case timeOfDay
    /// Round 8: slowly drifting mesh gradients (ModulaAnimatedMeshBackground).
    case lagoon, nebula, lava, sorbet, midnight, citrus
    /// Original pattern wallpapers drawn in ChatPatternWallpaperView (Customise › Themes).
    case touchGrass, heartDrive, loFi, bubbleTea, foliage, love

    static let defaultKey = "__default"
    static let stills: [MessagesWallpaperTheme] = [.none, .graphite, .dusk, .ocean, .meadow, .sand, .ember]
    static let natureScenes: [MessagesWallpaperTheme] = [.aurora, .waves, .forest, .rain, .snow, .starry, .sunset, .fireflies, .sakura]
    static let meshMotion: [MessagesWallpaperTheme] = [.lagoon, .nebula, .lava, .sorbet, .midnight, .citrus]
    static let patterns: [MessagesWallpaperTheme] = [.touchGrass, .heartDrive, .loFi, .bubbleTea, .foliage, .love]

    /// The animated mesh palette this theme draws, if it's one of the round-8 meshes.
    var meshPalette: ModulaMeshPalette? { ModulaMeshPalette(rawValue: rawValue) }

    /// The nature scene this theme draws (time of day resolves to the scene for the current hour).
    func natureKind(at date: Date = Date()) -> NatureWallpaperView.Kind? {
        if self == .timeOfDay {
            let hour = Calendar.current.component(.hour, from: date)
            switch hour {
            case 6..<8, 18..<21: return .sunset
            case 8..<18: return .waves
            case 21..<24: return .aurora
            default: return .starry
            }
        }
        return NatureWallpaperView.Kind(rawValue: rawValue)
    }

    init?(stored: String?) {
        guard let stored, let value = MessagesWallpaperTheme(rawValue: stored) else { return nil }
        self = value
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "None"
        case .graphite: "Graphite"
        case .dusk: "Dusk"
        case .ocean: "Tide"
        case .meadow: "Meadow"
        case .sand: "Dune"
        case .ember: "Ember"
        case .spectral: "Spectral Drape"
        case .photo: "Photo"
        case .aurora: "Aurora"
        case .waves: "Ocean Waves"
        case .forest: "Forest"
        case .rain: "Rain"
        case .snow: "Snow"
        case .starry: "Starry Night"
        case .sunset: "Sunset"
        case .fireflies: "Fireflies"
        case .sakura: "Sakura"
        case .timeOfDay: "Time of Day"
        case .lagoon, .nebula, .lava, .sorbet, .midnight, .citrus: meshPalette?.title ?? rawValue.capitalized
        case .touchGrass: "Touch grass"
        case .heartDrive: "Heart drive"
        case .loFi: "Lo-Fi"
        case .bubbleTea: "Bubble tea"
        case .foliage: "Foliage"
        case .love: "Love"
        }
    }

    /// 3×3 mesh palettes, muted, with separate light and dark variants so bubbles stay legible.
    /// Highlight hue for the sheen on still wallpapers.
    var sheen: Color {
        switch self {
        case .graphite: Color(hex: "#9AA3B2")
        case .dusk: Color(hex: "#A77BFF")
        case .ocean: Color(hex: "#4FB3E8")
        case .meadow: Color(hex: "#5FCF8A")
        case .sand: Color(hex: "#E8C38A")
        case .ember: Color(hex: "#FF8A5C")
        default: Color.white
        }
    }

    func mesh(dark: Bool) -> [Color] {
        func h(_ hex: String) -> Color { Color(hex: hex) }
        switch (self, dark) {
        case (.graphite, true): return ["#101113", "#16181C", "#0D0E10", "#1A1D22", "#22262C", "#15171B", "#0B0C0E", "#14161A", "#0F1013"].map(h)
        case (.graphite, false): return ["#F2F3F5", "#E7E9ED", "#F6F7F8", "#E2E5EA", "#D9DDE3", "#ECEEF1", "#F7F8F9", "#E9EBEF", "#F1F2F4"].map(h)
        case (.dusk, true): return ["#120E1C", "#1E1430", "#140F22", "#251838", "#33204A", "#1B1329", "#0E0B16", "#1A1228", "#120E1D"].map(h)
        case (.dusk, false): return ["#F3EEF8", "#EADFF4", "#F6F1FA", "#E5D6F1", "#DCC8EC", "#EEE4F6", "#F7F3FB", "#EBE1F4", "#F2EDF8"].map(h)
        case (.ocean, true): return ["#08131A", "#0C1E28", "#071118", "#0F2733", "#143444", "#0B1C25", "#060E13", "#0B1A22", "#08121A"].map(h)
        case (.ocean, false): return ["#ECF4F7", "#DDEDF3", "#F1F7F9", "#D5E8F0", "#C8E1EB", "#E3F0F5", "#F3F8FA", "#E0EEF3", "#EBF4F7"].map(h)
        case (.meadow, true): return ["#0B130E", "#122016", "#0A110C", "#16291C", "#1D3524", "#111D15", "#080E0A", "#101A13", "#0B130E"].map(h)
        case (.meadow, false): return ["#EEF5EF", "#E1EEE3", "#F3F8F3", "#D9E9DC", "#CDE2D1", "#E6F0E8", "#F5F9F5", "#E3EFE5", "#EDF4EE"].map(h)
        case (.sand, true): return ["#15120E", "#211B14", "#13100C", "#2A2219", "#352B1F", "#1E1913", "#0F0D0A", "#1C1712", "#15120E"].map(h)
        case (.sand, false): return ["#F8F4EE", "#F1E9DD", "#FAF7F2", "#ECE2D2", "#E5D8C4", "#F3ECE2", "#FBF8F4", "#EFE7DA", "#F7F3ED"].map(h)
        case (.ember, true): return ["#160F0C", "#241711", "#140D0A", "#2D1C14", "#3A2418", "#21150F", "#100B09", "#1F140F", "#160F0C"].map(h)
        case (.ember, false): return ["#F9F1EC", "#F3E3D9", "#FBF5F1", "#EFDBCE", "#E9CFBF", "#F5E8DF", "#FCF7F4", "#F1E1D6", "#F8F0EB"].map(h)
        default: return []
        }
    }
}

/// Photo wallpapers live in Application Support, one file per key (chat id or the default).
enum ChatWallpaperPhotoStore {
    /// Speed (round 8): the folder is created once, not on every lookup.
    private static let folder: URL? = {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let folder = base.appendingPathComponent("ChatWallpapers", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    static func url(key: String) -> URL? {
        guard let folder else { return nil }
        let safe = key.replacingOccurrences(of: "/", with: "_")
        return folder.appendingPathComponent("\(safe).jpg")
    }

    /// Downsamples to ≤ 2400 px and stores as JPEG (off the main thread).
    static func save(_ data: Data, key: String) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            guard let image = ModulaRemoteImageDecoder.downsample(data: data, maximumPixelSize: 2400),
                  let jpeg = image.jpegData(compressionQuality: 0.85),
                  let url = url(key: key) else { return false }
            return (try? jpeg.write(to: url, options: .atomic)) != nil
        }.value
    }

    static func remove(key: String) {
        guard let url = url(key: key) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func exists(key: String) -> Bool {
        guard let url = url(key: key) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }
}

/// Draws one wallpaper choice (used by the thread background, the picker tiles and the preview).
struct MessagesWallpaperSurface: View {
    let theme: MessagesWallpaperTheme
    var photoKey: String = MessagesWallpaperTheme.defaultKey
    var dim: Double = 0.25
    var blur: Double = 0
    var revision = 0
    /// Picker tiles show the drape still, so a grid of them doesn't run several shaders.
    var animated = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            switch theme {
            case .none:
                Color.clear
            case .timeOfDay:
                // Fix: Time of Day was resolved once, so a chat left open kept the morning scene all night.
                // Re-resolve every minute (cheap) and crossfade when the scene changes.
                TimelineView(.everyMinute) { context in
                    let kind = theme.natureKind(at: context.date) ?? .waves
                    ZStack {
                        NatureWallpaperView(kind: kind, animated: animated)
                            .id(kind)
                            .transition(.opacity)
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 1.2), value: kind)
                }
            case .spectral:
                // Fills the thread, preview and tile edge to edge; tiles draw one still frame.
                SpectralRibbonsView(intensity: 0.8, animated: animated)
                // A light veil so bubbles and timestamps stay easy to read.
                (dark ? Color.black : Color.white).opacity(dark ? 0.18 : 0.22)
            case .photo:
                ChatWallpaperPhoto(key: photoKey, revision: revision)
                    .blur(radius: blur, opaque: true)
                Color.black.opacity(max(0.1, dim))
            case _ where theme.meshPalette != nil:
                if let palette = theme.meshPalette {
                    ModulaAnimatedMeshBackground(palette: palette, animated: animated)
                }
            case _ where theme.natureKind() != nil:
                if let kind = theme.natureKind() {
                    NatureWallpaperView(kind: kind, animated: animated)
                }
            case .touchGrass, .heartDrive, .loFi, .bubbleTea, .foliage, .love:
                if let kind = ChatPatternWallpaper(rawValue: theme.rawValue) {
                    ChatPatternWallpaperView(kind: kind)
                }
            default:
                MeshGradient(width: 3, height: 3,
                             points: [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [0.55, 0.45], [1, 0.5], [0, 1], [0.5, 1], [1, 1]],
                             colors: theme.mesh(dark: dark))
                // Depth instead of a flat wash: a soft sheen top-left and a gentle edge falloff,
                // both proportional to the box so tiles, preview and thread match.
                EllipticalGradient(colors: [theme.sheen.opacity(dark ? 0.22 : 0.30), .clear],
                                   center: UnitPoint(x: 0.22, y: 0.18), startRadiusFraction: 0, endRadiusFraction: 0.75)
                EllipticalGradient(colors: [.clear, .clear, Color.black.opacity(dark ? 0.35 : 0.06)],
                                   center: .center, startRadiusFraction: 0, endRadiusFraction: 0.8)
            }
            // Reduce Transparency: a flat veil so text never sits on busy art.
            if reduceTransparency, theme != .none {
                Color(uiColor: .systemBackground).opacity(0.55)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Loads a stored wallpaper photo downsampled to the screen, off the main thread.
struct ChatWallpaperPhoto: View {
    let key: String
    var revision = 0
    @State private var image: UIImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { geo in
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Color(uiColor: .secondarySystemBackground)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .task(id: "\(key)#\(revision)") {
            let pixels = 1400 * max(displayScale, 1) / 2
            // Speed (round 8): decoded photos are cached, so reopening a chat draws at once.
            let cacheKey = ChatWallpaperImageCache.key(key, revision: revision, pixels: pixels)
            if let cached = ChatWallpaperImageCache.image(cacheKey) { image = cached; return }
            let decoded = await Task.detached(priority: .utility) {
                guard let url = ChatWallpaperPhotoStore.url(key: key), let data = try? Data(contentsOf: url) else { return nil as UIImage? }
                return ModulaRemoteImageDecoder.downsample(data: data, maximumPixelSize: pixels)
            }.value
            if let decoded { ChatWallpaperImageCache.store(decoded, key: cacheKey) }
            image = decoded
        }
    }
}

/// The thread background for a chat (or the global default when `conversationID` is nil).
struct MessagesWallpaper: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.horizontalSizeClass) private var sizeClass
    let conversationID: ConversationID?
    /// Find 593: true only from an open thread, the detail column of
    /// Modula's one real NavigationSplitView. Lists, the hub and
    /// previews have no sidebar to extend under and never ask.
    var extendsUnderSidebar = false
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let store = app.messaging
        let theme = conversationID.map { store.wallpaper(for: $0) } ?? store.defaultWallpaper
        let extends = extendsUnderSidebar && ModulaArtworkExtensionPolicy.splitPhoto(
            regularWidth: sizeClass == .regular, isPhoto: theme == .photo,
            reduceTransparency: reduceTransparency)
        Group {
            if extends, #available(iOS 26.0, *) {
                // The real photo stays in the detail column and the
                // system mirrors and blurs it into the safe area under
                // the glass sidebar, instead of the sidebar hiding
                // part of the real picture. No ignoresSafeArea here: the safe
                // area is exactly what the effect extends into.
                wallpaper(theme).backgroundExtensionEffect()
            } else {
                wallpaper(theme).ignoresSafeArea()
            }
        }
        .allowsHitTesting(false)
    }

    private func wallpaper(_ theme: MessagesWallpaperTheme) -> some View {
        let store = app.messaging
        return ZStack {
            if theme != .none {
                let key = store.wallpaperKey(for: conversationID)
                let style = store.wallpaperStyle(key: key)
                MessagesWallpaperSurface(theme: theme, photoKey: key, dim: style.dim, blur: style.blur, revision: store.wallpaperRevision)
                    .id(theme)
                    .transition(.opacity)
                // Round 8: optional extra dim in Dark Mode (Wallpaper › Look).
                ChatWallpaperDarkDim()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Crossfade when you switch wallpapers (a dissolve, which suits Reduce Motion too).
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: theme)
    }
}

extension EnvironmentValues {
    /// True while the thread sits on a wallpaper: received bubbles switch to glass for legibility.
    @Entry var messagesWallpaperActive = false
}

/// Wallpaper picker: stills (mesh art, light/dark), the animated Spectral Drape, or your own photo
/// with dim/blur, previewed live behind sample bubbles. `conversationID == nil` edits the default.
struct ChatWallpaperPickerSheet: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let conversationID: ConversationID?
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var photoItem: PhotosPickerItem?
    @State private var importing = false
    @State private var importFailed = false
    @State private var dim = 0.25
    @State private var blur = 0.0

    private var store: MessagingStore { app.messaging }
    private var followsDefault: Bool { conversationID.map { store.wallpaperOverride(for: $0) == nil } ?? false }
    private var current: MessagesWallpaperTheme {
        conversationID.map { store.wallpaper(for: $0) } ?? store.defaultWallpaper
    }
    private var key: String { store.wallpaperKey(for: conversationID) }
    /// Where a newly picked photo is stored: the chat's own key when editing a chat.
    private var targetKey: String { conversationID ?? MessagesWallpaperTheme.defaultKey }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    preview
                    if let conversationID {
                        Button {
                            store.setWallpaper(nil, for: conversationID)
                            HapticEngine.shared.play(.selection)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: followsDefault ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Use default").font(.body.weight(.semibold))
                                    Text(store.defaultWallpaper.title).font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(.primary)
                            .padding(14)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
                        .accessibilityAddTraits(followsDefault ? .isSelected : [])
                    }
                    section("Stills") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 12) {
                            ForEach(MessagesWallpaperTheme.stills) { theme in tile(theme) }
                        }
                    }
                    section("Nature") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 12) {
                            ForEach(MessagesWallpaperTheme.natureScenes) { theme in tile(theme) }
                        }
                    }
                    section("Animated") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 12) {
                            tile(.spectral)
                            tile(.timeOfDay)
                            ForEach(MessagesWallpaperTheme.meshMotion) { theme in tile(theme) }
                        }
                        Text("Pauses with Reduce Motion, Low Power Mode and when the chat isn't on screen.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    section("Your photo") {
                        PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
                            Label(importing ? "Importing…" : "Choose Photo", systemImage: "photo.on.rectangle")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 48)
                        }
                        .buttonStyle(.modulaSecondary)
                        .disabled(importing)
                        .accessibilityIdentifier("messages.wallpaper.photo")
                        if importFailed {
                            Text("That photo couldn't be used. Try another one.").font(.caption).foregroundStyle(.secondary)
                        }
                        if current == .photo {
                            slider("Dim", value: $dim, range: 0...0.8)
                            slider("Blur", value: $blur, range: 0...30)
                            // Round 8: one tap to a frosted, blurred-photo look.
                            Button {
                                let target = ChatWallpaperLook.frosted
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { dim = target.dim; blur = target.blur }
                                HapticEngine.shared.play(.selection)
                            } label: {
                                Label("Frosted Glass Look", systemImage: "camera.filters")
                                    .font(.body.weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.modulaSecondary)
                            .accessibilityIdentifier("messages.wallpaper.frosted")
                        }
                    }
                    section("Look") {
                        ChatWallpaperLookControls()
                    }
                    Text(conversationID == nil
                         ? "Used in every chat that doesn't have its own wallpaper. Stored on this device only."
                         : "Only you see this wallpaper. Stored on this device only.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.bottom, 28)
            }
            .navigationTitle(conversationID == nil ? "Default Wallpaper" : "Wallpaper")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { MessagesDoneButton { dismiss() } } }
        }
        .onAppear {
            let style = store.wallpaperStyle(key: key)
            dim = style.dim
            blur = style.blur
        }
        .onChange(of: dim) { _, _ in store.setWallpaperStyle(key: key, dim: dim, blur: blur) }
        .onChange(of: blur) { _, _ in store.setWallpaperStyle(key: key, dim: dim, blur: blur) }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            importing = true
            importFailed = false
            Task { @MainActor in
                defer { importing = false; photoItem = nil }
                guard let data = try? await item.loadTransferable(type: Data.self),
                      await ChatWallpaperPhotoStore.save(data, key: targetKey) else {
                    importFailed = true
                    return
                }
                store.setWallpaper(.photo, for: conversationID)
                store.setWallpaperStyle(key: targetKey, dim: dim, blur: blur)
                store.noteWallpaperPhotoChanged()
                HapticEngine.shared.play(.success)
            }
        }
        .accessibilityIdentifier("messages.wallpaper.picker")
    }

    /// Live preview behind two sample bubbles (glass received, black/white sent).
    private var preview: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return ZStack {
            Color(uiColor: .systemBackground)
            MessagesWallpaperSurface(theme: current, photoKey: key, dim: dim, blur: blur, revision: store.wallpaperRevision)
            if current != .none { ChatWallpaperDarkDim() }
            VStack(spacing: 8) {
                HStack {
                    Text("Love this wallpaper")
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
                    Spacer(minLength: 40)
                }
                HStack {
                    Spacer(minLength: 40)
                    Text("Same! Still easy to read.")
                        .foregroundStyle(Color.modulaOnPrimary)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.modulaPrimaryFill))
                }
            }
            .font(.subheadline)
            .padding(16)
        }
        .frame(height: 220)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        // Round 8: the preview card shimmers and tilts like the glass it previews.
        .modulaGlassShimmer(shape)
        .modulaMotionTilt(maxDegrees: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview: \(current.title)")
    }

    private func tile(_ theme: MessagesWallpaperTheme) -> some View {
        // While a chat follows the default, "Use default" carries the checkmark instead of a tile.
        let on = current == theme && !followsDefault
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button {
            store.setWallpaper(theme, for: conversationID)
            HapticEngine.shared.play(.selection)
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Color(uiColor: .secondarySystemBackground)
                    MessagesWallpaperSurface(theme: theme, animated: false)
                    if theme == .none {
                        Image(systemName: "circle.slash").font(.title3).foregroundStyle(.secondary)
                    } else if theme == .spectral {
                        Image(systemName: "sparkles").font(.title3).foregroundStyle(.primary.opacity(0.8))
                    } else if theme == .timeOfDay {
                        Image(systemName: "clock.arrow.2.circlepath").font(.title3).foregroundStyle(.primary.opacity(0.85))
                    }
                }
                .frame(height: 120)
                .clipShape(shape)
                .overlay(shape.strokeBorder(on ? Color.primary : Color.primary.opacity(0.1), lineWidth: on ? 2.5 : 0.5))
                Text(theme.title)
                    .font(.caption.weight(on ? .semibold : .regular))
                    .foregroundStyle(on ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .contentShape(Rectangle())
            .scaleEffect(on ? 1 : 0.97)
            .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.7), value: on)
        }
        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
        .accessibilityLabel(theme.title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.subheadline).frame(width: 44, alignment: .leading)
                .accessibilityHidden(true)
            Slider(value: value, in: range).tint(.primary)
                .accessibilityLabel(title)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: false)
    }
}

/// Settings › Appearance › Chat wallpaper (global default).
struct ChatWallpaperSettingsRow: View {
    @Environment(AppEnvironment.self) private var app
    @State private var showsPicker = false

    var body: some View {
        Button { showsPicker = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "photo.artframe")
                    .font(.body.weight(.semibold))
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Chat wallpaper").font(.headline)
                    Text(app.messaging.defaultWallpaper.title).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(16)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .sheet(isPresented: $showsPicker) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .full) {
                    ChatWallpaperPickerSheet(conversationID: nil)
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityHint("Default background for your chats")
        .accessibilityIdentifier("appearance.chat-wallpaper")
    }
}

/// The idle composer's soft liquid edge. It melts away when you start typing.
struct MessagesComposerWave: View {
    var idle: Bool
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var drift = false

    var body: some View {
        MessagesLiquidEdge(amplitude: idle ? 1 : 0, phase: drift ? 1 : 0)
            .fill(Color.primary.opacity(reduceTransparency ? 0.35 : 0.22))
            .frame(width: 30)
            .padding(.vertical, 4)
            .offset(x: idle ? 14 : -6)
            .opacity(idle ? 1 : 0)
            .shadow(color: Color.primary.opacity(0.25), radius: 6, y: 2)
            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.7), value: idle)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) { drift = true }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct MessagesLiquidEdge: Shape {
    var amplitude: CGFloat
    var phase: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(amplitude, phase) }
        set { amplitude = newValue.first; phase = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width, h = rect.height
        let a = w * 0.35 * amplitude
        let shift = (phase - 0.5) * h * 0.15
        p.move(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: w * 0.4, y: 0))
        p.addCurve(
            to: CGPoint(x: w * 0.4, y: h),
            control1: CGPoint(x: w * 0.4 + a * 1.6, y: h * 0.25 + shift),
            control2: CGPoint(x: w * 0.4 - a * 0.4, y: h * 0.75 + shift)
        )
        p.addLine(to: CGPoint(x: 0, y: h))
        p.closeSubpath()
        return p
    }
}


/// "Today" / "Yesterday" / "Monday" / "3 Nov" / "3 Nov 2025" for the floating day chip.
enum MessageDayLabel {
    static func string(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days < 7 { return date.formatted(.dateTime.weekday(.wide)) }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.day().month(.abbreviated))
        }
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}


/// Liquid Glass section header for the inbox (Pinned / Chats). Static, so it costs nothing while scrolling.
private struct InboxSectionHeader: View {
    let title: String
    let symbol: String
    let count: Int

    var body: some View {
        // Round 21: the chip is the shared `ModulaSectionHeader(.capsule)`; only the List row styling lives here.
        ModulaSectionHeader(title: title, symbol: symbol, count: count, style: .capsule)
        .listRowInsets(EdgeInsets(top: 10, leading: ModulaLayout.contentInset, bottom: 2, trailing: ModulaLayout.contentInset))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

enum MessagingNotificationLevel {
    static func title(_ level: String) -> String {
        switch level {
        case "all": return "All Messages"
        case "mentions": return "Mentions Only"
        case "generic": return "No Names"
        case "none": return "Nothing"
        default: return level.capitalized
        }
    }
    static func icon(_ level: String) -> String {
        switch level {
        case "mentions": return "at"
        case "generic": return "bell.badge"
        case "none": return "bell.slash"
        default: return "bell"
        }
    }
}

/// Messaging features 4: `GET …/messages/:id/edits` (current + earlier versions, newest first here).
struct MessageEditHistorySheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    let message: Message
    @State private var versions: [MessageEditVersion]?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Group {
                if let versions {
                    List(versions.reversed()) { version in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(version.text.isEmpty ? " " : MessagePreviewText.humanText(version.text))
                            Text(version.current ? "Current" : (version.at.map { "Replaced \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Earlier"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } else if failed {
                    ContentUnavailableView("No history", systemImage: "clock.arrow.circlepath",
                                           description: Text("This message's edit history isn't available."))
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Edit History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task {
            if let result = await app.messaging.editHistory(message) { versions = result } else { failed = true }
        }
    }
}

// MARK: - Messaging features 4 UI (every entry point is gated on `capabilities.features4`)

struct ScheduleDraft: Identifiable {
    let text: String
    var id: String { text }
}

/// Long-press Send -> quick presets + a date picker, clamped to the server's lead window.
struct ScheduleMessageSheet: View {
    let text: String
    let features: MessagingFeatures4
    var initialDate: Date? = nil
    var title = "Schedule Message"
    let onSchedule: (Date) -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date().addingTimeInterval(3600)

    private var window: ClosedRange<Date> {
        ScheduleSendPresets.window(now: Date(), minLead: features.scheduledMinLeadSeconds, maxLeadDays: features.scheduledMaxLeadDays)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(MessagePreviewText.plain(text))
                        .font(.body)
                        .lineLimit(4)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
                    ModulaGlassGroup(spacing: 8) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                            ForEach(ScheduleSendPresets.presets(now: Date(), minLead: features.scheduledMinLeadSeconds,
                                                                maxLeadDays: features.scheduledMaxLeadDays)) { preset in
                                Button { finish(preset.date) } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(preset.title).font(.subheadline.weight(.semibold))
                                        Text(preset.date.formatted(date: .abbreviated, time: .shortened))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                                    .padding(.horizontal, 14)
                                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                }
                                .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: .selection))
                                .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
                            }
                        }
                    }
                    DatePicker("Send at", selection: $date, in: window)
                        .datePickerStyle(.graphical)
                        .tint(.primary)
                    Button { finish(date) } label: {
                        Text("Schedule for \(date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: .lightImpact))
                    .modulaPrimaryCTA()
                    .accessibilityIdentifier("messages.schedule.confirm")
                }
                .padding(ModulaLayout.contentInset)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .onAppear {
            let start = initialDate ?? Date().addingTimeInterval(3600)
            date = min(max(start, window.lowerBound), window.upperBound)
        }
    }

    private func finish(_ value: Date) {
        onSchedule(min(max(value, window.lowerBound), window.upperBound))
        dismiss()
    }
}

/// Per-chat scheduled list: edit text/time, send now, delete. Live via `scheduled.updated`.
struct ScheduledMessagesSheet: View {
    let conversationID: ConversationID
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var editing: ScheduledMessage?
    @State private var retiming: ScheduledMessage?
    @State private var draftText = ""
    /// The stickers and GIF of the message being edited, held out of
    /// the text field (ChatStagedTextEdit) and put back on save.
    @State private var editingStaged: ChatStagedTextEdit?

    private func beginEditing(_ item: ScheduledMessage) {
        let edit = ChatStagedTextEdit(stored: item.text)
        editingStaged = edit
        draftText = edit.words
        editing = item
    }

    var body: some View {
        NavigationStack {
            let items = app.messaging.scheduled(for: conversationID)
            Group {
                if items.isEmpty {
                    ContentUnavailableView("Nothing scheduled", systemImage: "calendar.badge.clock",
                                           description: Text("Hold the send button to schedule a message."))
                } else {
                    List(items) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(MessagePreviewText.plain(item.text)).font(.body).lineLimit(3)
                            HStack(spacing: 6) {
                                Image(systemName: item.state == .failed ? "exclamationmark.triangle.fill" : "clock")
                                    .foregroundStyle(item.state == .failed ? Color.orange : Color.secondary)
                                Text(item.state == .failed ? "Didn't send" : item.sendAt.formatted(date: .abbreviated, time: .shortened))
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(Color.clear)
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) { Task { await app.messaging.cancelScheduled(item) } }
                            .tint(ModulaSwipeTint.red.color)
                        }
                        .swipeActions(edge: .leading) {
                            Button("Send Now", systemImage: "paperplane") { Task { await app.messaging.sendScheduledNow(item) } }
                                .tint(ModulaSwipeTint.blue.color)
                        }
                        .contextMenu {
                            Button("Send Now", systemImage: "paperplane") { Task { await app.messaging.sendScheduledNow(item) } }
                            Button("Edit Text", systemImage: "pencil") { beginEditing(item) }
                            Button("Change Time", systemImage: "calendar") { retiming = item }
                            Button("Delete", systemImage: "trash", role: .destructive) { Task { await app.messaging.cancelScheduled(item) } }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityAction(named: "Send now") { Task { await app.messaging.sendScheduledNow(item) } }
                        .accessibilityAction(named: "Edit") { beginEditing(item) }
                        .accessibilityAction(named: "Delete") { Task { await app.messaging.cancelScheduled(item) } }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("Scheduled")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { MessagesDoneButton { dismiss() } } }
            .modulaRefreshable { await app.messaging.loadScheduled(conversationID) }
            .alert("Edit message", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil; editingStaged = nil } })) {
                TextField("Message", text: $draftText)
                Button("Save") {
                    if let item = editing {
                        // Words from the field, stickers and GIF exactly
                        // as they were staged; an edit with no staged
                        // state (never begun through beginEditing) saves
                        // the field alone, as before.
                        let text = editingStaged?.recombined(words: draftText) ?? draftText
                        Task { await app.messaging.updateScheduled(item, text: text, sendAt: nil) }
                    }
                    editing = nil
                    editingStaged = nil
                }
                Button("Cancel", role: .cancel) { editing = nil; editingStaged = nil }
            } message: {
                if let summary = editingStaged?.stagedSummary { Text(summary) }
            }
            .sheet(item: $retiming) { item in
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .form) {
                        ScheduleMessageSheet(text: item.text, features: app.messaging.capabilities.features4,
                                             initialDate: item.sendAt, title: "Change Time") { date in
                            Task { await app.messaging.updateScheduled(item, text: nil, sendAt: date) }
                        }
                    }
                    }
                .modulaSheetStyle()
            }
        }
        .task { await app.messaging.loadScheduled(conversationID) }
        .accessibilityIdentifier("messages.scheduled")
    }
}

/// Top-of-thread glass banner. Tap jumps to the shown pin, then steps to the next one (newest first).
struct PinnedMessagesBanner: View {
    let pins: [PinnedMessagePreview]
    let onJump: (PinnedMessagePreview) -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0

    var body: some View {
        let current = pins[min(index, pins.count - 1)]
        Button {
            onJump(current)
            HapticEngine.shared.play(.selection)
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { index = (index + 1) % max(pins.count, 1) }
        } label: {
            HStack(spacing: 10) {
                // Segment rail: one tick per pin, the shown one lit.
                VStack(spacing: 2) {
                    ForEach(Array(pins.prefix(4).indices), id: \.self) { i in
                        Capsule()
                            .fill(i == index % min(pins.count, 4) ? Color.primary : Color.secondary.opacity(0.3))
                            .frame(width: 3)
                    }
                }
                .frame(height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(pins.count > 1 ? "Pinned message \(index % pins.count + 1) of \(pins.count)" : "Pinned message")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.primary)
                    Text(MessagePreviewText.plain(current.text).isEmpty ? "Message" : MessagePreviewText.plain(current.text))
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                        .id(current.id)
                }
                Spacer(minLength: 0)
                Image(systemName: "pin.fill").font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: nil))
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: true)
        .onChange(of: pins.count) { _, count in if index >= count { index = 0 } }
        .accessibilityLabel("Pinned message \(index % max(pins.count, 1) + 1) of \(pins.count): \(MessagePreviewText.plain(current.text))")
        .accessibilityHint("Jumps to the message")
        .accessibilityIdentifier("messages.pinnedBanner")
    }
}

/// Centered system row inside the thread (e.g. the disappearing timer changed).
struct MessagingSystemNoteRow: View {
    let note: MessagingSystemNote

    var body: some View {
        Label(note.text, systemImage: "timer")
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(minHeight: 28)
            .modulaGlass(in: Capsule(), interactive: false)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
    }
}

struct ChatThemeBackground: View {
    let theme: String
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let strength = reduceTransparency ? 0.10 : (scheme == .dark ? 0.30 : 0.22)
        LinearGradient(colors: ChatThemePalette.background(theme).map { $0.opacity(strength) },
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/// Chat info -> shared theme (8 server presets). Group non-admins get the server's 403 as a note.
struct ChatThemePicker: View {
    let conversationID: ConversationID
    @Environment(AppEnvironment.self) private var app
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        let current = app.messaging.conversation(id: conversationID)?.theme ?? "default"
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "swatchpalette").frame(width: 32)
                Text("Chat theme").font(.body)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(app.messaging.capabilities.features4.chatThemes, id: \.self) { id in
                        let on = current == id
                        Button {
                            guard !on else { return }
                            busy = true
                            HapticEngine.shared.play(.selection)
                            Task {
                                error = await app.messaging.setTheme(id, for: conversationID)
                                busy = false
                            }
                        } label: {
                            Circle()
                                .fill(swatch(id))
                                .frame(width: 36, height: 36)
                                .overlay(Circle().strokeBorder(on ? Color.primary : Color.primary.opacity(0.15), lineWidth: on ? 3 : 1))
                                .padding(2)
                                .contentShape(Circle())
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
                        .disabled(busy)
                        .accessibilityLabel(ChatThemePalette.title(id))
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.leading, 44)
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.secondary).padding(.leading, 44)
            } else {
                Text("Everyone in this chat sees the theme.").font(.footnote).foregroundStyle(.secondary).padding(.leading, 44)
            }
        }
        .accessibilityIdentifier("messages.info.theme")
    }

    private func swatch(_ id: String) -> AnyShapeStyle {
        let colors = ChatThemePalette.background(id)
        if colors.isEmpty { return AnyShapeStyle(Color.primary.opacity(0.35)) }
        return AnyShapeStyle(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

/// Forward with attribution to up to `maxTargets` chats in one call; shows each chat's result.
struct MultiForwardSheet: View {
    let message: Message
    let excluding: ConversationID
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var selected: [ConversationID] = []
    @State private var results: [ConversationID: ForwardResult] = [:]
    @State private var sending = false
    @State private var query = ""

    private var maxTargets: Int { app.messaging.capabilities.features4.forwardingMaxTargets }

    var body: some View {
        NavigationStack {
            let q = query.trimmingCharacters(in: .whitespaces).lowercased()
            let chats = app.messaging.visibleConversations.filter { $0.id != excluding && (q.isEmpty || $0.title.lowercased().contains(q)) }
            List(chats) { conversation in
                let on = selected.contains(conversation.id)
                let result = results[conversation.id]
                Button {
                    toggle(conversation.id)
                } label: {
                    HStack(spacing: 12) {
                        ConversationAvatar(participants: conversation.participants, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(conversation.title).font(.body.weight(.medium)).lineLimit(1)
                            if let result {
                                Text(result.ok ? "Sent" : ForwardFailureText.text(result.reason))
                                    .font(.caption)
                                    .foregroundStyle(result.ok ? Color.green : Color.orange)
                            }
                        }
                        Spacer(minLength: 8)
                        Image(systemName: result?.ok == true ? "checkmark.circle.fill" : (on ? "checkmark.circle.fill" : "circle"))
                            .font(.title3)
                            .foregroundStyle(on || result?.ok == true ? Color.primary : Color.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(sending || results[conversation.id]?.ok == true || (!on && selected.count >= maxTargets))
                .listRowBackground(Color.clear)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .searchable(text: $query, prompt: "Search chats")
            .safeAreaInset(edge: .bottom) {
                Button(action: send) {
                    Group {
                        if sending { ProgressView().tint(Color.modulaOnPrimary) }
                        else { Text(selected.isEmpty ? "Choose up to \(maxTargets)" : "Forward to \(selected.count)") }
                    }
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: .lightImpact))
                .modulaPrimaryCTA()
                .disabled(selected.isEmpty || sending)
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.bottom, 8)
                .accessibilityIdentifier("messages.forward.send")
            }
            .navigationTitle("Forward")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { MessagesDoneButton { dismiss() } }
            }
        }
        .accessibilityIdentifier("messages.forward.multi")
    }

    private func toggle(_ id: ConversationID) {
        if let i = selected.firstIndex(of: id) { selected.remove(at: i) }
        else if selected.count < maxTargets { selected.append(id) }
        HapticEngine.shared.play(.selection)
    }

    private func send() {
        let targets = selected
        sending = true
        Task {
            let out = await app.messaging.forward(message, to: targets)
            for result in out { results[result.conversationID] = result }
            selected = out.filter { !$0.ok }.map(\.conversationID)
            sending = false
            HapticEngine.shared.play(out.allSatisfy(\.ok) ? .success : .warning)
        }
    }
}

enum ForwardFailureText {
    static func text(_ reason: String?) -> String {
        switch reason ?? "" {
        case "blocked": return "Can't forward: blocked"
        case "unsupported-kind": return "Only text can be forwarded"
        case "NOT_FOUND", "not-member": return "Chat not available"
        case "message-request", "requests-only": return "Waiting on a message request"
        case "": return "Didn't send"
        // Store-made sentences (already user-facing) pass through; raw codes don't.
        case let other: return other.contains(" ") ? other : "Didn't send"
        }
    }
}

/// Inbox -> manage server folders: create, rename, reorder, delete, choose chats.
struct ManageChatFoldersSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var naming: ChatFolder?
    @State private var creating = false
    @State private var name = ""
    @State private var emoji = ""
    @State private var choosingChats: ChatFolder?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(app.messaging.serverFolders) { folder in
                        Button { choosingChats = folder } label: {
                            HStack(spacing: 12) {
                                Text(folder.emoji ?? "📁").font(.title3).frame(width: 32)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(folder.name).font(.body.weight(.medium))
                                    Text(folder.conversationIDs.count == 1 ? "1 chat" : "\(folder.conversationIDs.count) chats")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) { Task { await app.messaging.deleteFolder(folder) } }
                            .tint(ModulaSwipeTint.red.color)
                            Button("Rename", systemImage: "pencil") { name = folder.name; emoji = folder.emoji ?? ""; naming = folder }
                            .tint(ModulaSwipeTint.blue.color)
                        }
                        .contextMenu {
                            Button("Choose Chats", systemImage: "checklist") { choosingChats = folder }
                            Button("Rename", systemImage: "pencil") { name = folder.name; emoji = folder.emoji ?? ""; naming = folder }
                            Button("Delete", systemImage: "trash", role: .destructive) { Task { await app.messaging.deleteFolder(folder) } }
                        }
                    }
                    .onMove { source, destination in Task { await app.messaging.moveFolders(from: source, to: destination) } }
                } footer: {
                    Text("Folders sync across your devices. Drag to reorder.")
                }
                if app.messaging.serverFolders.count < app.messaging.capabilities.features4.chatFoldersMax {
                    Button("New Folder", systemImage: "folder.badge.plus") { name = ""; emoji = ""; creating = true }
                        .accessibilityIdentifier("messages.folders.new")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Chat Folders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { MessagesDoneButton { dismiss() } } }
            .alert(creating ? "New folder" : "Rename folder",
                   isPresented: Binding(get: { creating || naming != nil }, set: { if !$0 { creating = false; naming = nil } })) {
                TextField("Name", text: $name)
                TextField("Emoji (optional)", text: $emoji)
                Button(creating ? "Create" : "Save") {
                    let n = name, e = emoji.isEmpty ? nil : String(emoji.prefix(16))
                    if let folder = naming { Task { await app.messaging.renameFolder(folder, to: n, emoji: e) } }
                    else { Task { await app.messaging.createFolder(name: n, emoji: e) } }
                    creating = false; naming = nil
                }
                .disabled(!(1...32).contains(name.trimmingCharacters(in: .whitespaces).count))
                Button("Cancel", role: .cancel) { creating = false; naming = nil }
            }
            .navigationDestination(item: $choosingChats) { folder in FolderChatsPicker(folder: folder) }
        }
        .task { await app.messaging.loadFolders() }
        .accessibilityIdentifier("messages.folders")
    }
}

struct FolderChatsPicker: View {
    let folder: ChatFolder
    @Environment(AppEnvironment.self) private var app
    @State private var chosen: Set<ConversationID> = []
    @State private var accountGeneration: Int?

    var body: some View {
        List(app.messaging.visibleConversations) { conversation in
            let on = chosen.contains(conversation.id)
            Button {
                if on { chosen.remove(conversation.id) } else if chosen.count < 200 { chosen.insert(conversation.id) }
                HapticEngine.shared.play(.selection)
            } label: {
                HStack(spacing: 12) {
                    ConversationAvatar(participants: conversation.participants, size: 36)
                    Text(conversation.title).lineLimit(1)
                    Spacer()
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
        }
        .navigationTitle(folder.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            accountGeneration = app.messaging.accountGeneration
            chosen = Set(folder.conversationIDs)
        }
        .onDisappear {
            // Never send the previous account's folder edit under the
            // next account's session. The captured generation travels
            // into the store, which re-checks it when the Task runs and
            // again after the request, so a reset in between is caught.
            guard let generation = accountGeneration,
                  generation == app.messaging.accountGeneration else { return }
            let ids = Array(chosen)
            guard Set(ids) != Set(folder.conversationIDs) else { return }
            Task { await app.messaging.setFolderChats(folder, ids, generation: generation) }
        }
    }
}

/// Settings -> Chats -> Quick replies: add / edit / delete. Live via `messaging.quick-replies.updated`.
struct QuickRepliesManageSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var editing: QuickReply?
    @State private var adding = false
    @State private var shortcut = ""
    @State private var text = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(app.messaging.quickReplies) { reply in
                        Button { shortcut = reply.shortcut; text = reply.text; editing = reply } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("/\(reply.shortcut)").font(.body.weight(.semibold)).foregroundStyle(.primary)
                                Text(reply.text).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        let doomed = offsets.map { app.messaging.quickReplies[$0] }
                        Task { for reply in doomed { await app.messaging.deleteQuickReply(reply) } }
                    }
                } footer: {
                    Text("Type / and the shortcut in any chat to drop in the reply.")
                }
                if app.messaging.quickReplies.count < app.messaging.capabilities.features4.quickRepliesMax {
                    Button("New Quick Reply", systemImage: "plus.bubble") { shortcut = ""; text = ""; adding = true }
                }
            }
            .navigationTitle("Quick Replies")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { MessagesDoneButton { dismiss() } } }
            .sheet(isPresented: Binding(get: { adding || editing != nil }, set: { if !$0 { adding = false; editing = nil } })) {
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .form) {
                        QuickReplyEditor(shortcut: $shortcut, text: $text, isNew: editing == nil) {
                            let id = editing?.id, s = shortcut, t = text
                            Task {
                                if await app.messaging.saveQuickReply(id: id, shortcut: s, text: t) { adding = false; editing = nil }
                            }
                        }
                    }
                    }
                .modulaSheetStyle()
            }
        }
        .task { await app.messaging.loadQuickReplies() }
        .accessibilityIdentifier("settings.quickReplies")
    }
}

private struct QuickReplyEditor: View {
    @Binding var shortcut: String
    @Binding var text: String
    let isNew: Bool
    let onSave: () -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 2) {
                        Text("/").foregroundStyle(.secondary)
                        TextField("shortcut", text: $shortcut)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } footer: {
                    Text(QuickReplyMatcher.isValidShortcut(shortcut) || shortcut.isEmpty
                         ? "Letters, numbers, - and _, up to 24."
                         : "Use letters, numbers, - and _ only (up to 24).")
                }
                Section("Reply") {
                    TextField("Message", text: $text, axis: .vertical).lineLimit(3...8)
                }
                if let error = app.messaging.actionError {
                    Section { Text(error).font(.footnote).foregroundStyle(.orange) }
                }
            }
            .navigationTitle(isNew ? "New Quick Reply" : "Edit Quick Reply")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: onSave)
                        .disabled(!QuickReplyMatcher.isValidShortcut(shortcut) || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || text.count > 1000)
                }
            }
        }
    }
}

/// Sidebar -> Saved messages (server list across chats). Tap opens the chat; swipe to remove.
struct SavedMessagesView: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Group {
            if !app.messaging.capabilities.features4.savedMessages {
                ContentUnavailableView("Saved messages aren't available", systemImage: "bookmark.slash")
            } else if app.messaging.savedItems.isEmpty && !app.messaging.savedLoading {
                ContentUnavailableView("No saved messages", systemImage: "bookmark",
                                       description: Text("Hold a message and choose Save to keep it here."))
            } else {
                List {
                    ForEach(app.messaging.savedItems) { item in
                        Button { app.navigation.open(.messages(.conversation(item.conversationID))) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(item.senderName.isEmpty ? "Message" : item.senderName).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    if let at = item.sentAt {
                                        Text(at.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Text(MessagePreviewText.plain(item.text)).font(.body).lineLimit(4)
                                if let chat = app.messaging.conversation(id: item.conversationID) {
                                    Label(chat.title, systemImage: "bubble.left").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button("Remove", systemImage: "bookmark.slash", role: .destructive) { Task { await app.messaging.unsave(item) } }
                            .tint(ModulaSwipeTint.red.color)
                        }
                        .contextMenu {
                            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = MessagePreviewText.humanText(item.text) }
                            Button("Remove from Saved", systemImage: "bookmark.slash", role: .destructive) { Task { await app.messaging.unsave(item) } }
                        }
                        .onAppear { if item.id == app.messaging.savedItems.last?.id { Task { await app.messaging.loadSaved(reset: false) } } }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle("Saved messages")
        .navigationBarTitleDisplayMode(.inline)
        .modulaRefreshable { await app.messaging.loadSaved(reset: true) }
        .task {
            await app.messaging.probeCapabilities()
            await app.messaging.loadSaved(reset: true)
        }
        .accessibilityIdentifier("messages.saved")
    }
}


/// Inputs that change a conversation row's rendering (nicknames / search query are observed inside).
/// What the Read/Unread swipe offers for a chat.
enum MessageInboxReadSwipe: Equatable {
    /// `server`: also tell the server (otherwise only the on-device mark changes).
    case markRead(server: Bool)
    case markUnread(server: Bool)
    case none

    static func choice(serverUnread: Bool, locallyMarkedUnread: Bool, canMarkRead: Bool, canMarkUnreadOnServer: Bool) -> Self {
        if serverUnread { return canMarkRead ? .markRead(server: true) : (locallyMarkedUnread ? .markRead(server: false) : .none) }
        if locallyMarkedUnread { return .markRead(server: false) }
        return .markUnread(server: canMarkUnreadOnServer)
    }
}

struct InboxRowKey: Equatable, Sendable {
    let conversation: Conversation
    let viewerID: String?
    let pinned: Bool
    let draft: String?
    /// Selection mode removes the row's affiliation action, so the
    /// equatable row must re-render when it flips.
    let selecting: Bool
}


/// Picks a day and jumps to the first loaded message on or after it (the last one before, if the
/// day is past the end). Only loaded history is searchable; the footnote says so.
struct ConversationJumpToDateSheet: View {
    let messages: [Message]
    @Binding var date: Date
    var onJump: (MessageID) -> Void
    @Environment(\.dismiss) private var dismiss

    private var range: ClosedRange<Date> {
        let first = messages.first?.sentAt ?? Date()
        let last = max(messages.last?.sentAt ?? Date(), first)
        return Calendar.current.startOfDay(for: first)...last
    }

    private var target: Message? {
        let start = Calendar.current.startOfDay(for: date)
        return messages.first { $0.sentAt >= start } ?? messages.last
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                DatePicker("Day", selection: $date, in: range, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .tint(.primary)
                Text(messages.isEmpty ? "No messages loaded yet." : "Searches the \(messages.count) messages loaded on this device. Scroll up to load older ones.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(16)
            .navigationTitle("Jump to date")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Go") {
                        HapticEngine.shared.play(.navigation)
                        if let target { onJump(target.id) } else { dismiss() }
                    }
                    .disabled(target == nil)
                }
            }
        }
    }
}


/// The one Done button for messaging sheets: black/white primary glass capsule (no accent).
struct MessagesDoneButton: View {
    var action: () -> Void
    var body: some View {
        Button("Done", action: action)
            .font(.body.weight(.semibold))
            .buttonStyle(.modulaPrimary)
            .accessibilityIdentifier("messages.sheet.done")
    }
}

/// A recent emoji/sticker in the composer row: the sticker artwork, never its internal name.
struct MessageRecentTokenLabel: View {
    let token: String

    var body: some View {
        if let sticker = ModulaLocalSticker.extract(token).stickers.first {
            ModulaLocalStickerView(sticker: sticker, size: 26)
                .frame(width: 28, height: 28)
        } else if ChatPendingStickers.unavailableToken(token) != nil {
            Image(systemName: "questionmark.square.dashed").foregroundStyle(.secondary)
        } else if let url = ChatGifLink.url(fromToken: token) {
            ModulaAnimatedRemoteImage(url: url)
                .frame(width: 36, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        } else if token.unicodeScalars.contains(where: { $0.properties.isEmoji }) {
            MessageEmojiLabel(emoji: token, fontSize: 22)
        } else {
            Text(token).font(.title3)
        }
    }
}

// MARK: - Nature wallpapers (procedural, t237u)

/// Procedural nature scenes for chat wallpapers. Canvas-drawn at 15 fps, a still frame for
/// Reduce Motion, Low Power, background, off-screen and picker tiles. Each has light and dark
/// palettes and a soft readability veil so bubbles stay legible.
struct NatureWallpaperView: View {
    enum Kind: String, CaseIterable, Sendable {
        case aurora, waves, forest, rain, snow, starry, sunset, fireflies, sakura
    }

    let kind: Kind
    var animated = true
    /// Base gradient in place of the scene's own, and the readability
    /// veil's strength. The Board passes its luminous resolver colours
    /// and a far lighter veil; chat keeps the quiet defaults.
    var baseOverride: [Color]? = nil
    var veilOpacity: Double? = nil
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var visible = false
    /// Round 8: Settings › Effects (Off freezes the scene) and the app-wide Low Power monitor.
    @AppStorage(ModulaEffectsIntensity.storageKey) private var effectsRaw = ModulaEffectsIntensity.fallback.rawValue

    private var running: Bool { animated && !ModulaEffectGate.reduceMotion(reduceMotion) && !ModulaPowerMonitor.shared.lowPower
        && ModulaEffectsIntensity.stored(effectsRaw) != .off && phase == .active && visible }

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            LinearGradient(colors: baseOverride.flatMap { $0.isEmpty ? nil : $0 } ?? Self.base(kind, dark: dark), startPoint: .top, endPoint: .bottom)
            if animated {
                TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: !running)) { context in
                    scene(time: running ? Self.sceneTime(context.date) : 30, dark: dark)
                }
            } else {
                scene(time: 30, dark: dark)
            }
            // Readability veil + soft edge falloff.
            EllipticalGradient(colors: [.clear, (dark ? Color.black : Color.white).opacity(veilOpacity ?? (dark ? 0.35 : 0.25))],
                               center: .center, startRadiusFraction: 0.2, endRadiusFraction: 0.85)
        }
        .clipped()
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func scene(time t: Double, dark: Bool) -> some View {
        Canvas(rendersAsynchronously: true) { ctx, size in
            guard size.width > 1, size.height > 1 else { return }
            switch kind {
            case .aurora: Self.aurora(&ctx, size, t, dark)
            case .waves: Self.waves(&ctx, size, t, dark)
            case .forest: Self.forest(&ctx, size, t, dark)
            case .rain: Self.rain(&ctx, size, t, dark)
            case .snow: Self.snow(&ctx, size, t, dark)
            case .starry: Self.starry(&ctx, size, t, dark)
            case .sunset: Self.sunset(&ctx, size, t, dark)
            case .fireflies: Self.fireflies(&ctx, size, t, dark)
            case .sakura: Self.sakura(&ctx, size, t, dark)
            }
        }
    }

    /// Scene clock in seconds. Wraps once a day instead of once an hour (each wrap is a visible jump),
    /// and stays small enough for smooth Double trig.
    nonisolated static func sceneTime(_ date: Date) -> Double {
        date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 86_400)
    }

    // MARK: Palettes

    static func base(_ kind: Kind, dark: Bool) -> [Color] {
        func h(_ s: String) -> Color { Color(hex: s) }
        switch (kind, dark) {
        case (.aurora, true): return [h("#020814"), h("#04182A"), h("#061F2A")]
        case (.aurora, false): return [h("#DDEBF5"), h("#E8F3F1"), h("#F2F6F4")]
        case (.waves, true): return [h("#04121F"), h("#072B45"), h("#0A3A5C")]
        case (.waves, false): return [h("#EAF5FB"), h("#CFE8F5"), h("#B6DDF0")]
        case (.forest, true): return [h("#07110C"), h("#0D2016"), h("#08140E")]
        case (.forest, false): return [h("#EEF4EC"), h("#DCE9D8"), h("#C9DEC4")]
        case (.rain, true): return [h("#0A0F16"), h("#121A24"), h("#0D131B")]
        case (.rain, false): return [h("#E6EBF0"), h("#D9E0E8"), h("#E3E8ED")]
        case (.snow, true): return [h("#0B1220"), h("#16223A"), h("#1E2C45")]
        case (.snow, false): return [h("#F3F6FA"), h("#E6EDF5"), h("#DCE5EF")]
        case (.starry, true): return [h("#01030A"), h("#060B1E"), h("#0C1230")]
        case (.starry, false): return [h("#DCE2F5"), h("#E8E6F5"), h("#F3EEF5")]
        case (.sunset, true): return [h("#1A0E2A"), h("#4A1F3A"), h("#8A3B2E")]
        case (.sunset, false): return [h("#FCE3D3"), h("#F9CBB8"), h("#F2B5B8")]
        case (.fireflies, true): return [h("#030805"), h("#08140D"), h("#0B1A10")]
        case (.fireflies, false): return [h("#E9F1E6"), h("#D8E6D2"), h("#CBDDC3")]
        case (.sakura, true): return [h("#1A0F17"), h("#2A1624"), h("#1E1220")]
        case (.sakura, false): return [h("#FDF0F4"), h("#FAE3EB"), h("#F6D8E3")]
        }
    }

    /// Stable pseudo-random in 0…1.
    private static func rnd(_ i: Int, _ salt: Double = 0) -> Double {
        let v = sin(Double(i) * 12.9898 + salt * 78.233) * 43758.5453
        return v - v.rounded(.down)
    }

    // MARK: Scenes

    private static func aurora(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ dark: Bool) {
        if dark { ctx.blendMode = .plusLighter }
        let bands: [(Color, Double, Double)] = [(Color(hex: "#3DFFB0"), 0.28, 0), (Color(hex: "#7B5CFF"), 0.36, 2.1), (Color(hex: "#2FD3FF"), 0.22, 4.0)]
        for (color, yBase, phase) in bands {
            let cols = 70
            let w = s.width / Double(cols)
            for c in 0..<cols {
                let u = Double(c) / Double(cols)
                let y = s.height * (yBase + 0.06 * sin(u * 5 + t * 0.25 + phase) + 0.03 * sin(u * 13 - t * 0.4))
                let height = s.height * (0.18 + 0.10 * (0.5 + 0.5 * sin(u * 9 + t * 0.3 + phase)))
                let rect = CGRect(x: Double(c) * w, y: y, width: w + 0.6, height: height)
                let op = (0.25 + 0.35 * (0.5 + 0.5 * sin(u * 7 + t * 0.5 + phase))) * (dark ? 1 : 0.55)
                ctx.fill(Path(rect), with: .linearGradient(
                    Gradient(colors: [color.opacity(0), color.opacity(op), color.opacity(0)]),
                    startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
            }
        }
        stars(&ctx, s, t, count: dark ? 50 : 0, maxY: 0.5)
    }

    private static func waves(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ dark: Bool) {
        let layers = 5
        for l in 0..<layers {
            let f = Double(l) / Double(layers - 1)
            let baseY = s.height * (0.45 + 0.12 * f)
            var p = Path()
            p.move(to: CGPoint(x: 0, y: s.height))
            let steps = 40
            for i in 0...steps {
                let u = Double(i) / Double(steps)
                let y = baseY + s.height * 0.025 * sin(u * (6 + f * 3) + t * (0.6 + f * 0.4) + Double(l))
                    + s.height * 0.012 * sin(u * 17 - t * 0.9)
                p.addLine(to: CGPoint(x: u * s.width, y: y))
            }
            p.addLine(to: CGPoint(x: s.width, y: s.height))
            p.closeSubpath()
            let c = dark ? Color(hex: "#2E9BD6") : Color(hex: "#1E7FB8")
            ctx.fill(p, with: .color(c.opacity(dark ? 0.10 + 0.06 * f : 0.07 + 0.05 * f)))
            // Foam crest.
            ctx.stroke(p, with: .color(Color.white.opacity(dark ? 0.10 : 0.35)), lineWidth: 0.8)
        }
    }

    private static func forest(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ dark: Bool) {
        let ranks: [(Double, Double, Int)] = [(0.62, 0.22, 9), (0.72, 0.26, 7), (0.84, 0.30, 6)]
        for (r, rank) in ranks.enumerated() {
            let shade = dark ? Color(hex: ["#12301F", "#0E2618", "#091A10"][r]) : Color(hex: ["#A9C9A0", "#8DB585", "#6E9C68"][r])
            for i in 0..<rank.2 {
                let x = s.width * (Double(i) + rnd(i, Double(r))) / Double(rank.2 - 1) - s.width * 0.05
                let h = s.height * rank.1 * (0.7 + 0.5 * rnd(i, Double(r) + 3))
                let w = h * 0.42
                let baseY = s.height * rank.0 + s.height * 0.2
                var tree = Path()
                tree.move(to: CGPoint(x: x, y: baseY - h))
                tree.addLine(to: CGPoint(x: x - w / 2, y: baseY))
                tree.addLine(to: CGPoint(x: x + w / 2, y: baseY))
                tree.closeSubpath()
                ctx.fill(tree, with: .color(shade.opacity(0.9)))
            }
            ctx.fill(Path(CGRect(x: 0, y: s.height * rank.0 + s.height * 0.2, width: s.width, height: s.height)), with: .color(shade))
        }
        // Drifting fog band.
        let fogY = s.height * (0.58 + 0.02 * sin(t * 0.2))
        ctx.fill(Path(CGRect(x: 0, y: fogY - s.height * 0.08, width: s.width, height: s.height * 0.16)),
                 with: .linearGradient(Gradient(colors: [.clear, Color.white.opacity(dark ? 0.06 : 0.35), .clear]),
                                       startPoint: CGPoint(x: 0, y: fogY - s.height * 0.08), endPoint: CGPoint(x: 0, y: fogY + s.height * 0.08)))
        // A few falling leaves.
        for i in 0..<10 {
            let speed = 0.02 + 0.02 * rnd(i, 5)
            let y = ((rnd(i, 6) + t * speed).truncatingRemainder(dividingBy: 1.1) - 0.05) * s.height
            let x = rnd(i, 7) * s.width + 18 * sin(t * 0.8 + Double(i))
            var leaf = ctx
            leaf.translateBy(x: x, y: y)
            leaf.rotate(by: .radians(t * 0.9 + Double(i)))
            leaf.fill(Path(ellipseIn: CGRect(x: -4, y: -2, width: 8, height: 4)),
                      with: .color((dark ? Color(hex: "#C98B3A") : Color(hex: "#B8742A")).opacity(0.7)))
        }
    }

    private static func rain(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ dark: Bool) {
        let c = dark ? Color(hex: "#9FB7D4") : Color(hex: "#5B7593")
        for i in 0..<90 {
            let speed = 0.5 + 0.4 * rnd(i, 1)
            let y = ((rnd(i, 2) + t * speed).truncatingRemainder(dividingBy: 1.2) - 0.1) * s.height
            let x = rnd(i, 3) * s.width * 1.1 - y * 0.12
            let len = 10 + 14 * rnd(i, 4)
            var p = Path()
            p.move(to: CGPoint(x: x, y: y))
            p.addLine(to: CGPoint(x: x - len * 0.18, y: y + len))
            ctx.stroke(p, with: .color(c.opacity(0.18 + 0.25 * rnd(i, 5))), lineWidth: 0.9)
        }
    }

    private static func snow(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ dark: Bool) {
        let c = dark ? Color.white : Color(hex: "#9DB2CC")
        for i in 0..<80 {
            let size = 1.5 + 3.5 * rnd(i, 1)
            let speed = 0.015 + 0.03 * rnd(i, 2) * (size / 5)
            let y = ((rnd(i, 3) + t * speed).truncatingRemainder(dividingBy: 1.05) - 0.02) * s.height
            let x = rnd(i, 4) * s.width + 14 * sin(t * (0.3 + rnd(i, 5) * 0.5) + Double(i))
            ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: size, height: size)),
                     with: .color(c.opacity(0.35 + 0.45 * rnd(i, 6))))
        }
    }

    private static func stars(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, count: Int, maxY: Double) {
        for i in 0..<count {
            let x = rnd(i, 11) * s.width
            let y = rnd(i, 12) * s.height * maxY
            let r = 0.6 + 1.4 * rnd(i, 13)
            let tw = 0.35 + 0.65 * (0.5 + 0.5 * sin(t * (0.6 + rnd(i, 14) * 1.4) + Double(i)))
            ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)), with: .color(Color.white.opacity(0.8 * tw)))
        }
    }

    private static func starry(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ dark: Bool) {
        // Milky Way haze.
        var haze = Path()
        haze.move(to: CGPoint(x: -s.width * 0.1, y: s.height * 0.75))
        haze.addQuadCurve(to: CGPoint(x: s.width * 1.1, y: s.height * 0.1), control: CGPoint(x: s.width * 0.4, y: s.height * 0.35))
        ctx.stroke(haze, with: .color((dark ? Color(hex: "#9C8CFF") : Color(hex: "#7E75C9")).opacity(dark ? 0.10 : 0.16)), lineWidth: s.width * 0.22)
        ctx.stroke(haze, with: .color(Color.white.opacity(dark ? 0.05 : 0.2)), lineWidth: s.width * 0.08)
        if dark {
            stars(&ctx, s, t, count: 160, maxY: 1)
        } else {
            for i in 0..<70 {
                let x = rnd(i, 11) * s.width, y = rnd(i, 12) * s.height
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.4, height: 1.4)), with: .color(Color(hex: "#5A5FA8").opacity(0.35)))
            }
        }
    }

    private static func sunset(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ dark: Bool) {
        let sun = CGPoint(x: s.width * 0.5, y: s.height * 0.62)
        let r = min(s.width, s.height) * 0.16
        ctx.fill(Path(ellipseIn: CGRect(x: sun.x - r * 3, y: sun.y - r * 3, width: r * 6, height: r * 6)),
                 with: .radialGradient(Gradient(colors: [Color(hex: "#FFB36B").opacity(dark ? 0.35 : 0.45), .clear]), center: sun, startRadius: 0, endRadius: r * 3))
        ctx.fill(Path(ellipseIn: CGRect(x: sun.x - r, y: sun.y - r, width: r * 2, height: r * 2)),
                 with: .color(Color(hex: dark ? "#FF9A5A" : "#FFB47A").opacity(0.85)))
        for i in 0..<7 {
            let speed = 0.004 + 0.006 * rnd(i, 1)
            let x = ((rnd(i, 2) + t * speed).truncatingRemainder(dividingBy: 1.4) - 0.2) * s.width
            let y = s.height * (0.15 + 0.5 * rnd(i, 3))
            let w = s.width * (0.3 + 0.3 * rnd(i, 4)), h = w * 0.18
            ctx.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: h / 2),
                     with: .color((dark ? Color(hex: "#3A1E3A") : Color.white).opacity(dark ? 0.55 : 0.45)))
        }
    }

    private static func fireflies(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ dark: Bool) {
        if dark { ctx.blendMode = .plusLighter }
        let glow = dark ? Color(hex: "#E8FF7A") : Color(hex: "#9BB82A")
        for i in 0..<34 {
            let x = s.width * (rnd(i, 1) + 0.06 * sin(t * (0.2 + 0.3 * rnd(i, 2)) + Double(i)))
            let y = s.height * (0.25 + 0.7 * rnd(i, 3) + 0.05 * cos(t * (0.25 + 0.2 * rnd(i, 4)) + Double(i) * 1.7))
            let pulse = 0.25 + 0.75 * max(0, sin(t * (0.8 + rnd(i, 5)) + Double(i) * 2.3))
            let r = 10.0 * (0.6 + 0.6 * rnd(i, 6))
            ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                     with: .radialGradient(Gradient(colors: [glow.opacity(0.55 * pulse), .clear]), center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r))
            ctx.fill(Path(ellipseIn: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4)), with: .color(glow.opacity(0.9 * pulse)))
        }
    }

    private static func sakura(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ dark: Bool) {
        let petal = dark ? Color(hex: "#F3A6C4") : Color(hex: "#E889AE")
        for i in 0..<40 {
            let speed = 0.02 + 0.025 * rnd(i, 1)
            let y = ((rnd(i, 2) + t * speed).truncatingRemainder(dividingBy: 1.1) - 0.05) * s.height
            let x = (rnd(i, 3) * 1.2 - 0.1) * s.width + 26 * sin(t * 0.5 + Double(i)) + y * 0.15
            let size = 5 + 5 * rnd(i, 4)
            var p = ctx
            p.translateBy(x: x, y: y)
            p.rotate(by: .radians(t * (0.5 + rnd(i, 5)) + Double(i)))
            p.scaleBy(x: 1, y: 0.55 + 0.45 * abs(sin(t * 1.3 + Double(i))))
            p.fill(Path(ellipseIn: CGRect(x: -size / 2, y: -size / 3, width: size, height: size * 0.66)),
                   with: .color(petal.opacity(0.55 + 0.3 * rnd(i, 6))))
        }
    }
}


// MARK: - Chat screen effects (keyword-triggered, 2D, local only)

enum ChatScreenEffect: String, CaseIterable, Sendable {
    case confetti, hearts, balloons, sparkles

    /// Words and emoji that trigger each effect (checked on send).
    static func match(_ text: String) -> ChatScreenEffect? {
        guard ModulaPreferencesChatEffects.enabled else { return nil }
        // Find 253a B2 neighbour: balloons for a hidden "happy birthday"
        // would announce the spoiler's contents, so effects read only
        // the visible source.
        let t = ModulaRichText.redactingHiddenContent(in: text).lowercased()
        if t.contains("happy birthday") || t.contains("🎂") || t.contains("🎈") { return .balloons }
        if t.contains("congrat") || t.contains("well done") || t.contains("🎉") || t.contains("🥳") { return .confetti }
        if t.contains("love you") || t.contains("❤️") || t.contains("😍") || t.contains("🥰") { return .hearts }
        if t.contains("happy new year") || t.contains("✨") || t.contains("🎆") { return .sparkles }
        return nil
    }

    /// Incoming messages: only live ones (sent in the last 2 minutes), not your own, not unsent.
    static func incoming(text: String, isOwn: Bool, isDeleted: Bool, sentAt: Date, now: Date = Date()) -> ChatScreenEffect? {
        guard !isOwn, !isDeleted, !text.isEmpty, abs(now.timeIntervalSince(sentAt)) < 120 else { return nil }
        return match(text)
    }
}

/// "Replay Effect" in the message menu: only when effects are on, the text triggers one, and Reduce Motion is
/// off (the overlay never draws under Reduce Motion, so the action would do nothing).
enum MessageEffectReplay {
    @MainActor static func isOffered(text: String, reduceMotion: Bool = UIAccessibility.isReduceMotionEnabled) -> Bool {
        !reduceMotion && ChatScreenEffect.match(text) != nil
    }
}

enum ModulaPreferencesChatEffects {
    static var enabled: Bool { UserDefaults.standard.object(forKey: "chat.screenEffects") as? Bool ?? true }
}

@MainActor @Observable
final class ChatScreenEffectCenter {
    static let shared = ChatScreenEffectCenter()
    private(set) var current: ChatScreenEffect?
    private(set) var startedAt = Date.distantPast
    func play(_ effect: ChatScreenEffect) {
        current = effect
        startedAt = Date()
        HapticEngine.shared.play(.success)
        let started = startedAt
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(ChatScreenEffectOverlay.duration + 0.1))
            if self.startedAt == started { self.current = nil }
        }
    }
}

struct ChatScreenEffectOverlay: View {
    static let duration: Double = 2.6
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var center: ChatScreenEffectCenter { ChatScreenEffectCenter.shared }

    var body: some View {
        if let effect = center.current, !reduceMotion {
            let start = center.startedAt
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                let t = ctx.date.timeIntervalSince(start)
                Canvas { gc, size in
                    draw(effect, t: t, in: &gc, size: size)
                }
            }
            .ignoresSafeArea()
            .transition(.opacity)
            .id(start)
            .accessibilityHidden(true)
        }
    }

    private struct Seed: Sendable { let x, speed, phase, size, spin: Double; let hue: Int }
    private static let seeds: [Seed] = {
        var rng = SystemRandomNumberGenerator()
        return (0..<70).map { _ in
            Seed(x: .random(in: 0...1, using: &rng), speed: .random(in: 0.6...1.3, using: &rng),
                 phase: .random(in: 0...(2 * .pi), using: &rng), size: .random(in: 0.7...1.3, using: &rng),
                 spin: .random(in: -3...3, using: &rng), hue: .random(in: 0..<6, using: &rng))
        }
    }()
    private static let palette: [Color] = [.yellow, .pink, .blue, .green, .orange, .purple]

    private func draw(_ effect: ChatScreenEffect, t: Double, in gc: inout GraphicsContext, size: CGSize) {
        let fade = t > Self.duration - 0.5 ? max(0, (Self.duration - t) / 0.5) : 1
        gc.opacity = fade
        switch effect {
        case .confetti:
            for s in Self.seeds {
                let y = -20 + (t * s.speed * 0.55) * size.height * 1.1
                let x = s.x * size.width + sin(t * 3 + s.phase) * 18
                var g = gc
                g.translateBy(x: x, y: y)
                g.rotate(by: .radians(t * s.spin + s.phase))
                let w = 7 * s.size, h = 12 * s.size * abs(cos(t * 4 + s.phase))
                g.fill(Path(CGRect(x: -w / 2, y: -h / 2, width: w, height: max(2, h))), with: .color(Self.palette[s.hue]))
            }
        case .hearts, .balloons:
            let glyph = gc.resolve(Text(effect == .hearts ? "❤️" : "🎈").font(.system(size: 34)))
            for s in Self.seeds.prefix(effect == .hearts ? 26 : 18) {
                let y = size.height + 40 - (t * s.speed * 0.5) * size.height * 1.2
                let x = s.x * size.width + sin(t * 2 + s.phase) * 24
                var g = gc
                g.translateBy(x: x, y: y)
                g.scaleBy(x: s.size, y: s.size)
                g.draw(glyph, at: .zero)
            }
        case .sparkles:
            let glyph = gc.resolve(Text("✨").font(.system(size: 26)))
            for (i, s) in Self.seeds.prefix(30).enumerated() {
                let delay = Double(i % 10) * 0.12
                let local = t - delay
                guard local > 0 else { continue }
                let pulse = sin(min(1, local / 0.9) * .pi)
                var g = gc
                g.opacity = fade * pulse
                g.translateBy(x: s.x * size.width, y: (0.15 + 0.6 * ((s.phase / (2 * .pi)))) * size.height)
                g.scaleBy(x: 0.6 + pulse * s.size, y: 0.6 + pulse * s.size)
                g.draw(glyph, at: .zero)
            }
        }
    }
}


/// Everything a chat bubble renders from (see `ModulaEquatableRow`).
struct BubbleRowKey: Equatable, Sendable {
    let message: Message
    let position: MessageGroupPosition
    let showsStatus: Bool
    let selecting: Bool
    let isSelected: Bool
    let replyCount: Int
}


/// The chat-list swipe-right action (Settings › Gestures).
enum InboxSwipeAction: String, CaseIterable, Identifiable {
    case readToggle, pin, mute, archive

    /// Round 61: trailing = the chosen action first (it full-swipes), then Archive and Mute when
    /// the server has them; never Pin twice (Pin lives on the leading edge).
    static func trailingOrder(first: InboxSwipeAction?, canArchive: Bool, canMute: Bool) -> [InboxSwipeAction] {
        var order: [InboxSwipeAction] = []
        if let first { order.append(first) }
        if canArchive, !order.contains(.archive) { order.append(.archive) }
        if canMute, !order.contains(.mute) { order.append(.mute) }
        return order.filter { ($0 != .archive || canArchive) && ($0 != .mute || canMute) }
    }

    /// Round 61: leading = the chosen action (full swipe), then Pin and Read/Unread, no repeats.
    static func leadingOrder(first: InboxSwipeAction) -> [InboxSwipeAction] {
        var order = [first]
        for item in [InboxSwipeAction.readToggle, .pin] where !order.contains(item) { order.append(item) }
        return order
    }
    static let storageKey = "messages.swipe.leading"
    static let trailingKey = "messages.swipe.trailing"
    var id: String { rawValue }
    var title: String {
        switch self { case .readToggle: "Read / Unread"; case .pin: "Pin"; case .mute: "Mute"; case .archive: "Archive" }
    }
    var symbol: String {
        switch self { case .readToggle: "checkmark.message"; case .pin: "pin"; case .mute: "bell.slash"; case .archive: "archivebox" }
    }
}


/// Round 61: what a second tap on Chats scrolls to: the top when scrolled, else the first unread.
enum InboxReselect {
    static func target(scrolled: Bool, firstUnread: ConversationID?, top: String) -> AnyHashable {
        if !scrolled, let firstUnread { return AnyHashable(firstUnread) }
        return AnyHashable(top)
    }
}
