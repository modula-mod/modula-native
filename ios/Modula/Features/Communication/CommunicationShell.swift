import SwiftUI
import UIKit

// MARK: - Shared dock state
//
// One object, owned by `CommunicationShell`, shared by the dock, the switcher, the create button
// and (through the environment) the hub's pages. Round 59: it is the single source of truth for
// the hub's mode AND its selected tab per mode. Tabs and modes change the hub in place; they no
// longer replace the navigation route (which slid a new screen in, rebuilt this state, and made
// Back from Requests go Home).

@MainActor @Observable
final class CommunicationDockState {
    /// UserDefaults key for the persisted mode.
    static let modeKey = "communication.mode"

    var mode: CommunicationMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey)
            visitedModes.insert(mode)
        }
    }

    /// Selected dock item per mode; absent = the mode's home page. Kept per mode, so going back to
    /// a mode shows the tab you left it on.
    private(set) var tabs: [CommunicationMode: CommunicationDockItem] = [:]
    /// The hub took its starting page from the route it was opened with.
    private var adopted = false

    /// The switcher menu is open.
    var switcherOpen = false
    /// The software keyboard is up (dock hides while it is).
    var keyboardVisible = false
    /// "Search conversations" was picked: the inbox should focus its search field.
    var focusInboxSearch = false
    /// Round 61: the inbox is selecting chats; its action bar replaces the dock.
    var selectingChats = false
    /// Round 61: bumps when Chats is tapped again while already showing; the inbox scrolls.
    private(set) var inboxReselectTick = 0

    /// Round 62 (slidable tab bar): modes whose hub page is mounted. The hub keeps every
    /// visited mode's page alive (only the active one visible), so a mode's list keeps
    /// its scroll position across mode switches. Grows only: a mode mounts on first
    /// visit and never unmounts.
    private(set) var visitedModes: Set<CommunicationMode> = []

    /// Round 62: live horizontal drag on the dock capsule, in points. Negative = the
    /// finger moved left (toward the next mode), positive = right (previous mode).
    /// Transient; never persisted. Zero unless a dock swipe is in progress.
    var modeDragTranslation: CGFloat = 0

    /// Create-button sheets, owned here so the button only sets flags.
    var showNewChat = false
    var showNewGroup = false
    var showManageFolders = false
    var showCallPreferences = false
    var showAddContact = false

    init() {
        let raw = UserDefaults.standard.string(forKey: Self.modeKey) ?? ""
        self.mode = CommunicationMode(rawValue: raw) ?? .chat
        self.visitedModes = [mode]
    }

    /// The page the hub shows now.
    var page: CommunicationHubPage { CommunicationHubPage.page(mode: mode, item: tabs[mode]) }

    /// List roots: the routes that open the hub (and the only ones the dock shows on).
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

    /// Once, when the hub appears: start on the page its route names (a deep link to Requests,
    /// Calls or In-Mail lands there). Later route changes are pushed screens, not the hub's.
    func adopt(_ route: AppRoute) {
        guard !adopted, case .messages(let messages) = route else { return }
        adopted = true
        switch messages {
        case .inbox:
            mode = .chat
            tabs[.chat] = nil
        case .requests:
            mode = .chat
            tabs[.chat] = .requests
        case .calls:
            mode = .voice
            switch UserDefaults.standard.string(forKey: CommunicationDock.callsTabKey) {
            case CallsHomeView.Tab.favourites.rawValue: tabs[.voice] = .favourites
            case CallsHomeView.Tab.contacts.rawValue: tabs[.voice] = .contacts
            case CallsHomeView.Tab.keypad.rawValue: tabs[.voice] = .keypad
            default: tabs[.voice] = nil
            }
        case .inMail:
            mode = .inMail
            tabs[.inMail] = nil
        default:
            break
        }
    }

    /// Called whenever the current route changes: a pushed screen closes the switcher menu.
    func sync(with route: AppRoute) {
        switcherOpen = false
    }

    /// Pick a mode from the switcher. Picking the active mode again goes to its home page;
    /// another mode shows the tab it was left on.
    func select(_ next: CommunicationMode, app: AppEnvironment) {
        switcherOpen = false
        if next == mode {
            if next == .chat, tabs[.chat] == nil { inboxReselectTick &+= 1 }
            tabs[next] = nil
        }
        mode = next
        rememberCallsTab()
    }

    /// Perform one of the dock's per-mode items: swaps the page in place.
    func perform(_ item: CommunicationDockItem, app: AppEnvironment) {
        switcherOpen = false
        if item == .folders, mode == .chat, tabs[.chat] == nil { inboxReselectTick &+= 1 }
        tabs[mode] = item == .folders ? nil : item
        rememberCallsTab()
    }

    /// Show a mode's home page (e.g. "Open Inbox" from Sent).
    func showHome(_ target: CommunicationMode) {
        switcherOpen = false
        mode = target
        tabs[target] = nil
        rememberCallsTab()
    }

    /// Show one item of a mode (e.g. Requests from the Chats title menu, Keypad from "New call").
    func show(_ item: CommunicationDockItem, in target: CommunicationMode) {
        switcherOpen = false
        mode = target
        tabs[target] = item == .folders ? nil : item
        rememberCallsTab()
    }

    /// Calls screens outside the hub still read the persisted calls tab.
    private func rememberCallsTab() {
        guard mode == .voice else { return }
        let tab: CallsHomeView.Tab
        switch tabs[.voice] {
        case .favourites: tab = .favourites
        case .contacts: tab = .contacts
        case .keypad: tab = .keypad
        default: tab = .recents
        }
        UserDefaults.standard.set(tab.rawValue, forKey: CommunicationDock.callsTabKey)
    }

    // MARK: - Slidable tab bar (Round 62)

    /// The mode order the dock swipe walks: Chat → In-Mail → Voice.
    /// `CommunicationMode.allCases` is declared in this order, so the swipe order
    /// is the enum order.
    static var modeOrder: [CommunicationMode] { CommunicationMode.allCases }

    /// The neighbour of a mode in the swipe order, or nil past the ends (the swipe
    /// clamps: no wrap-around, so a swipe past Chat or past Voice goes nowhere).
    static func neighbour(of mode: CommunicationMode, step: Int) -> CommunicationMode? {
        let order = modeOrder
        guard let index = order.firstIndex(of: mode) else { return nil }
        let next = index + step
        guard order.indices.contains(next) else { return nil }
        return order[next]
    }

    /// The mode a dock swipe is currently dragging toward (the page peeking in), if
    /// the finger is moving toward a mode that exists. Nil at rest, or when dragging
    /// past an end (clamped). Negative translation = left = next mode; positive =
    /// right = previous mode.
    var modeDragTarget: CommunicationMode? {
        guard modeDragTranslation != 0 else { return nil }
        return Self.neighbour(of: mode, step: modeDragTranslation < 0 ? 1 : -1)
    }

    /// How far the finger must travel for a dock swipe to commit to the next mode.
    static let modeDragCommitThreshold: CGFloat = 80

    /// The mode a completed dock swipe commits to, or nil when the swipe was too
    /// short (snap back) or ran past an end (clamped — stays on the current mode).
    func mode(afterSwipe translation: CGFloat) -> CommunicationMode? {
        guard abs(translation) >= Self.modeDragCommitThreshold else { return nil }
        return Self.neighbour(of: mode, step: translation < 0 ? 1 : -1)
    }

    /// Which dock item is selected. Chat's home is the inbox, where the folder chips live, so it
    /// selects Folders; the other modes' homes select only the switcher.
    func selectedItem(route: AppRoute) -> CommunicationDockItem? {
        if let item = tabs[mode] { return item }
        return mode == .chat ? .folders : nil
    }

    /// Open an In-Mail thread from a hub page.
    func openMailThread(_ id: InMailThreadID, app: AppEnvironment) {
        app.navigation.push(.messages(.inMail(.thread(id))))
    }
}

// MARK: - Shell
//
// Hosts Communications: on a list root it shows the hub (pages swapped in place), elsewhere the
// route's own content (a conversation, a thread, compose). The dock floats above list roots; the
// switcher menu sits above the dock; the adaptive create button is in the top-right toolbar.

struct CommunicationShell<Content: View>: View {
    /// The route this shell's screen was opened with; a list route makes it the hub.
    let route: AppRoute?
    let content: Content

    @State private var dockState = CommunicationDockState()
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(route: AppRoute? = nil, @ViewBuilder content: () -> Content) {
        self.route = route
        self.content = content()
    }

    private var isHub: Bool { route.map { CommunicationDockState.isListRoute($0) } ?? false }

    private var dockVisible: Bool {
        CommunicationDockState.isListRoute(app.navigation.currentRoute)
            && !dockState.keyboardVisible
            && !dockState.selectingChats
            && app.calls.session == nil
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if isHub {
                CommunicationHubPages(dockState: dockState)
            } else {
                content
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
        .environment(dockState)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.22), value: dockVisible)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.22), value: dockState.switcherOpen)
        .toolbar {
            // Round 61: on the Chats page the inbox draws + inside its own header glass group.
            if dockVisible, dockState.page != .chats {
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
        }
        .onChange(of: dockState.page) { _, page in
            if page == .recents { CommunicationUnread.markMissedCallsSeen(app: app) }
        }
        .onAppear {
            if let route, isHub { dockState.adopt(route) }
            if dockState.page == .recents, isHub { CommunicationUnread.markMissedCallsSeen(app: app) }
        }
        .sheet(isPresented: $dockState.showNewChat) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .full) {
                    NavigationStack { NewConversationView(presentedAsSheet: true) }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $dockState.showNewGroup) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .full) {
                    NavigationStack { NewGroupView(presentedAsSheet: true) }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $dockState.showManageFolders) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    ManageChatFoldersSheet()
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $dockState.showCallPreferences) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    CallsPreferencesSheet()
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $dockState.showAddContact) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    CallsDeviceContactsSheet()
                }
            }
            .modulaSheetStyle()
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
                dockState.showHome(.chat)
            } label: {
                Label("Search conversations", systemImage: "magnifyingglass")
            }
        }
    }

    // MARK: In-Mail

    @ViewBuilder
    private var mailActions: some View {
        Section {
            Button { HapticEngine.shared.play(.navigation); app.navigation.push(.messages(.inMail(.compose))) } label: {
                Label("Compose mail", systemImage: "square.and.pencil")
            }
            Button {
                HapticEngine.shared.play(.navigation)
                app.navigation.push(.drafts(.inMail))
            } label: {
                Label("New draft", systemImage: "doc.badge.plus")
            }
            Button {
                HapticEngine.shared.play(.navigation)
                app.navigation.push(.messages(.inMail(.folders)))
            } label: {
                Label("Create mailbox folder", systemImage: "folder.badge.plus")
            }
        }
        Section {
            Button {
                HapticEngine.shared.play(.navigation)
                app.navigation.push(.messages(.inMail(.preferences)))
            } label: {
                Label("Mail preferences", systemImage: "gearshape")
            }
            Button { HapticEngine.shared.play(.navigation); dockState.showHome(.inMail) } label: {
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
                dockState.show(.keypad, in: .voice)
            } label: {
                Label("New call", systemImage: "phone")
            }
            Button { HapticEngine.shared.play(.navigation); dockState.show(.contacts, in: .voice) } label: {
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
            Button { HapticEngine.shared.play(.navigation); dockState.show(.contacts, in: .voice) } label: {
                Label("Search contacts", systemImage: "magnifyingglass")
            }
        }
    }
}
