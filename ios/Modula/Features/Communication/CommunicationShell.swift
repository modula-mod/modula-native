import SwiftUI
import UIKit

// MARK: - Shell-hosted destinations
//
// Dock destinations that have no AppRoute yet. They render as a page over the
// Messages content (own header + back button, dock still visible below) so the
// dock needs no changes to AppRoute to ship. A future step can promote these
// to real AppRoute cases; the dock items and this shell will not need to change.

enum CommunicationDockDestination: Hashable, Sendable {
    /// The ONE shared contact system for Chat and Voice: `CallsContactsList`,
    /// the directory the Calls tab already uses (search, @handle, filters,
    /// per-contact call / video / message actions).
    case sharedContacts
    /// In-Mail secondary screens (see CommunicationDock.swift).
    case mailImportant
    case mailSent
    case mailMore
}

// MARK: - Shared dock state
//
// One object, owned by `CommunicationShell`, shared by the dock, the switcher
// and the create button. It is the single source of truth for:
//   - the current mode (persisted across launches in UserDefaults);
//   - the last route per mode, so switching back restores where you were
//     (screen state; scroll and drafts live where they already do — the lists'
//     own @AppStorage and DraftStore);
//   - the switcher menu, the keyboard, and the shell-hosted destination;
//   - the create button's sheets.
//
// Per-mode state that already persists elsewhere is deliberately NOT duplicated
// here: the calls tab lives in AppStorage ("calls.tab"), the inbox filter in
// AppStorage ("messages.inbox.filter"), and compose drafts in DraftStore.

@MainActor @Observable
final class CommunicationDockState {
    /// UserDefaults key for the persisted mode.
    static let modeKey = "communication.mode"

    var mode: CommunicationMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey) }
    }

    /// Last Messages route per mode, for this session. Restored on switch-back.
    private var lastRoute: [CommunicationMode: AppRoute] = [:]

    /// The switcher menu is open.
    var switcherOpen = false
    /// The software keyboard is up (dock hides while it is).
    var keyboardVisible = false
    /// A shell-hosted destination page is showing (shared Contacts, In-Mail
    /// secondary screens). Nil means the normal list content shows.
    var destination: CommunicationDockDestination?
    /// "Search conversations" was picked: the inbox should focus its search
    /// field. Wired into ConversationListView (see INTEGRATION.md); the flag
    /// clears itself once consumed.
    var focusInboxSearch = false

    /// Create-button sheets, owned here so the button only sets flags.
    var showNewChat = false
    var showNewGroup = false
    var showManageFolders = false
    var showCallPreferences = false
    var showAddContact = false

    init() {
        let raw = UserDefaults.standard.string(forKey: Self.modeKey) ?? ""
        self.mode = CommunicationMode(rawValue: raw) ?? .chat
    }

    /// List roots: the only routes the dock is shown on. Everything else
    /// (a conversation, a thread, compose, a pushed page) hides it.
    static func isListRoute(_ route: AppRoute) -> Bool {
        guard case .messages(let messages) = route else { return false }
        switch messages {
        case .inbox, .requests, .calls:
            return true
        case .inMail(let mail):
            return mail == .inbox
        default:
            return false
        }
    }

    /// Keep the mode and the remembered route in sync with navigation. Called
    /// whenever the current route changes (and once on appear). Opening a
    /// detail screen clears any shell-hosted destination, so a pushed screen
    /// is never covered by it.
    func sync(with route: AppRoute) {
        switcherOpen = false
        guard let routeMode = CommunicationMode.mode(for: route) else { return }
        if routeMode != mode { mode = routeMode }
        lastRoute[routeMode] = route
        if !Self.isListRoute(route) { destination = nil }
    }

    /// Pick a mode from the switcher menu. Picking the already-active mode
    /// goes to that mode's home (Chat inbox, In-Mail inbox, Voice Recents).
    /// Otherwise restores the mode's last route, or its home when there is
    /// none yet.
    func select(_ next: CommunicationMode, app: AppEnvironment) {
        switcherOpen = false
        if next == mode {
            if next == .voice {
                UserDefaults.standard.set(CallsHomeView.Tab.recents.rawValue, forKey: CommunicationDock.callsTabKey)
            }
            mode = next
            app.navigation.replaceTop(with: next.homeRoute)
            lastRoute[next] = next.homeRoute
        } else {
            mode = next
            let route = lastRoute[next] ?? next.homeRoute
            app.navigation.replaceTop(with: route)
        }
    }

    /// Perform one of the dock's per-mode items.
    func perform(_ item: CommunicationDockItem, app: AppEnvironment) {
        switcherOpen = false
        switch item {
        case .folders:
            destination = nil
            app.navigation.replaceTop(with: .messages(.inbox))
        case .requests:
            destination = nil
            app.navigation.replaceTop(with: .messages(.requests))
        case .contacts:
            destination = .sharedContacts
        case .important:
            destination = .mailImportant
        case .sent:
            destination = .mailSent
        case .more:
            destination = .mailMore
        case .favourites:
            destination = nil
            UserDefaults.standard.set(CallsHomeView.Tab.favourites.rawValue, forKey: CommunicationDock.callsTabKey)
            app.navigation.replaceTop(with: .messages(.calls))
        case .keypad:
            destination = nil
            UserDefaults.standard.set(CallsHomeView.Tab.keypad.rawValue, forKey: CommunicationDock.callsTabKey)
            app.navigation.replaceTop(with: .messages(.calls))
        }
    }

    /// Which dock item (if any) is selected for a route. Chat's home is the
    /// inbox, where the folder chips live, so the inbox selects Folders.
    /// Voice reads the persisted calls tab; Recents (the Voice home) selects
    /// nothing.
    func selectedItem(route: AppRoute) -> CommunicationDockItem? {
        if destination == .sharedContacts { return .contacts }
        if destination == .mailImportant { return .important }
        if destination == .mailSent { return .sent }
        if destination == .mailMore { return .more }
        guard case .messages(let messages) = route else { return nil }
        switch messages {
        case .inbox:
            return .folders
        case .requests:
            return .requests
        case .calls:
            switch UserDefaults.standard.string(forKey: CommunicationDock.callsTabKey) {
            case CallsHomeView.Tab.favourites.rawValue: return .favourites
            case CallsHomeView.Tab.contacts.rawValue: return .contacts
            case CallsHomeView.Tab.keypad.rawValue: return .keypad
            default: return nil
            }
        default:
            return nil
        }
    }

    /// Open an In-Mail thread from a dock destination: the destination clears
    /// first so the pushed thread is never covered by it.
    func openMailThread(_ id: InMailThreadID, app: AppEnvironment) {
        destination = nil
        app.navigation.push(.messages(.inMail(.thread(id))))
    }

    func clearDestination() {
        destination = nil
    }
}

// MARK: - Shell
//
// Hosts the Communications surface: the existing Messages content, the Dock
// floating above it, the switcher menu above the Dock, and the adaptive
// create button in the top-right toolbar.
//
// Mount point (see INTEGRATION.md): wrap the content of `MessagesRootView`
// in this shell. The shell does not replace the system tab bar — the Dock is
// the in-Messages navigation; the app tab bar (Home / Discover / …) stays.
//
// The Dock (and the create button) only appear on list roots. They hide when
// a conversation or thread is open, while composing, while the keyboard is
// up, or while a call is active — and reappear when you come back.

struct CommunicationShell<Content: View>: View {
    let content: Content

    @State private var dockState = CommunicationDockState()
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    private var dockVisible: Bool {
        CommunicationDockState.isListRoute(app.navigation.currentRoute)
            && !dockState.keyboardVisible
            && app.calls.session == nil
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            content

            // Shell-hosted destination page (shared Contacts, In-Mail
            // secondary screens). Only on list routes, so a pushed screen
            // underneath is never covered.
            if let destination = dockState.destination,
               CommunicationDockState.isListRoute(app.navigation.currentRoute) {
                destinationView(destination)
            }

            // Tapping anywhere outside the switcher menu dismisses it. Below
            // the dock in z-order, so the dock itself still receives taps.
            if dockState.switcherOpen {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.22)) {
                            dockState.switcherOpen = false
                        }
                    }
                    .ignoresSafeArea()
            }

            if dockVisible {
                VStack(spacing: 0) {
                    if dockState.switcherOpen {
                        CommunicationModeMenu(dockState: dockState)
                    }
                    CommunicationDock(dockState: dockState)
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.22), value: dockVisible)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.22), value: dockState.switcherOpen)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.22), value: dockState.destination)
        .toolbar {
            if dockVisible {
                ToolbarItem(placement: .primaryAction) {
                    CommunicationCreateButton(dockState: dockState)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            dockState.keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            dockState.keyboardVisible = false
        }
        .onChange(of: app.navigation.currentRoute) { _, route in
            dockState.sync(with: route)
            if dockState.mode == .voice,
               UserDefaults.standard.string(forKey: CommunicationDock.callsTabKey) == CallsHomeView.Tab.recents.rawValue {
                CommunicationUnread.markMissedCallsSeen(app: app)
            }
        }
        .onAppear {
            dockState.sync(with: app.navigation.currentRoute)
        }
        .sheet(isPresented: $dockState.showNewChat) {
            NavigationStack { NewConversationView(presentedAsSheet: true) }
                .presentationDetents([.large])
                .modulaSheetStyle()
        }
        .sheet(isPresented: $dockState.showNewGroup) {
            NavigationStack { NewGroupView(presentedAsSheet: true) }
                .presentationDetents([.large])
                .modulaSheetStyle()
        }
        .sheet(isPresented: $dockState.showManageFolders) {
            ManageChatFoldersSheet()
                .modulaSheetStyle()
        }
        .sheet(isPresented: $dockState.showCallPreferences) {
            CallsPreferencesSheet()
                .modulaSheetStyle()
        }
        .sheet(isPresented: $dockState.showAddContact) {
            CallsDeviceContactsSheet()
                .modulaSheetStyle()
        }
    }

    @ViewBuilder
    private func destinationView(_ destination: CommunicationDockDestination) -> some View {
        switch destination {
        case .sharedContacts:
            CommunicationDestinationPage(title: "Contacts", onBack: { dockState.clearDestination() }) {
                CallsContactsList()
            }
        case .mailImportant:
            CommunicationDestinationPage(title: "Important", onBack: { dockState.clearDestination() }) {
                CommunicationMailImportantView(dockState: dockState)
            }
        case .mailSent:
            CommunicationDestinationPage(title: "Sent", onBack: { dockState.clearDestination() }) {
                CommunicationMailSentView(dockState: dockState)
            }
        case .mailMore:
            CommunicationDestinationPage(title: "More", onBack: { dockState.clearDestination() }) {
                CommunicationMailMoreView(dockState: dockState)
            }
        }
    }
}

// MARK: - Adaptive create button
//
// The top-right create button. One button, three menus — its actions follow
// the current mode, so the user never has to guess where "new" lives.
// Gated items (no backing API yet) do not open onto nothing: they say so in
// a toast instead of pretending to work.

struct CommunicationCreateButton: View {
    @Bindable var dockState: CommunicationDockState
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Menu {
            switch dockState.mode {
            case .chat: chatActions
            case .inMail: mailActions
            case .voice: voiceActions
            }
        } label: {
            Image(systemName: "plus")
                .font(.body.weight(.bold))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modulaPrimaryCTA(in: Circle())
        .accessibilityLabel("Create, \(dockState.mode.title)")
        .accessibilityIdentifier("communication.create")
    }

    // MARK: Chat

    @ViewBuilder
    private var chatActions: some View {
        Section {
            Button { HapticEngine.shared.play(.navigation); dockState.showNewChat = true } label: {
                Label("New chat", systemImage: "message.badge.plus")
            }
            Button { HapticEngine.shared.play(.navigation); dockState.showNewGroup = true } label: {
                Label("New group", systemImage: "person.2.badge.plus")
            }
            Button { HapticEngine.shared.play(.navigation); dockState.showManageFolders = true } label: {
                Label("Create folder", systemImage: "folder.badge.plus")
            }
        }
        Section {
            Button { HapticEngine.shared.play(.navigation); app.navigation.push(.settings(.chats(.root))) } label: {
                Label("Messaging settings", systemImage: "gearshape")
            }
            Button {
                HapticEngine.shared.play(.navigation)
                dockState.focusInboxSearch = true
                app.navigation.replaceTop(with: .messages(.inbox))
            } label: {
                Label("Search conversations", systemImage: "magnifyingglass")
            }
        }
    }

    // MARK: In-Mail

    @ViewBuilder
    private var mailActions: some View {
        Section {
            Button { HapticEngine.shared.play(.navigation); app.navigation.replaceTop(with: .messages(.inMail(.compose))) } label: {
                Label("Compose mail", systemImage: "square.and.pencil")
            }
            Button {
                HapticEngine.shared.play(.navigation)
                dockState.clearDestination()
                app.navigation.replaceTop(with: .drafts(.inMail))
            } label: {
                Label("New draft", systemImage: "doc.badge.plus")
            }
            Button {
                HapticEngine.shared.play(.navigation)
                app.navigation.flash("Mailbox folders are coming soon", symbol: "folder", actionTitle: "OK", action: {})
            } label: {
                Label("Create mailbox folder", systemImage: "folder.badge.plus")
            }
        }
        Section {
            Button {
                HapticEngine.shared.play(.navigation)
                app.navigation.flash("Mail preferences are coming soon", symbol: "gearshape", actionTitle: "OK", action: {})
            } label: {
                Label("Mail preferences", systemImage: "gearshape")
            }
            Button { HapticEngine.shared.play(.navigation); app.navigation.replaceTop(with: .messages(.inMail(.inbox))) } label: {
                Label("Search correspondence", systemImage: "magnifyingglass")
            }
        }
    }

    // MARK: Voice

    @ViewBuilder
    private var voiceActions: some View {
        Section {
            Button {
                HapticEngine.shared.play(.navigation)
                dockState.clearDestination()
                UserDefaults.standard.set(CallsHomeView.Tab.keypad.rawValue, forKey: CommunicationDock.callsTabKey)
                app.navigation.replaceTop(with: .messages(.calls))
            } label: {
                Label("New call", systemImage: "phone")
            }
            Button { HapticEngine.shared.play(.navigation); dockState.destination = .sharedContacts } label: {
                Label("Video call", systemImage: "video")
            }
            Button { HapticEngine.shared.play(.navigation); dockState.showAddContact = true } label: {
                Label("Add contact", systemImage: "person.crop.circle.badge.plus")
            }
        }
        Section {
            Button { HapticEngine.shared.play(.navigation); dockState.showCallPreferences = true } label: {
                Label("Call preferences", systemImage: "gearshape")
            }
            Button { HapticEngine.shared.play(.navigation); dockState.destination = .sharedContacts } label: {
                Label("Search contacts", systemImage: "magnifyingglass")
            }
        }
    }
}
