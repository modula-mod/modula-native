import SwiftUI
import UIKit

// MARK: - Shared dock state
//
// One object, owned by `CommunicationShell`, shared by the dock, the switcher, the create button
// and (through the environment) the hub's pages. Round 59: it is the single source of truth for
// the hub's mode AND its selected tab per mode. Tabs and modes change the hub in place; they no
// longer replace the navigation route (which slid a new screen in, rebuilt this state, and made
// Back from Requests go Home).

/// The ONE selected destination in the Communication Dock (audit 9). The
/// switcher always shows the active mode, but active mode and selected
/// destination are different things: Chat's home is the inbox where the
/// folder chips live, so Folders is the selected destination there and the
/// switcher is not; the other modes' homes have no dock item, so the
/// switcher itself is selected. Capsule and VoiceOver's selected trait both
/// derive from this value, so exactly one dock element is ever selected.
enum CommunicationDockSelection: Equatable, Sendable {
    case modeHome
    case item(CommunicationDockItem)

    static func resolve(mode: CommunicationMode, item: CommunicationDockItem?) -> CommunicationDockSelection {
        if let item, CommunicationDockItem.items(for: mode).contains(item) {
            return .item(item)
        }
        // No tab (or a tab that belongs to another mode, which the hub also
        // shows as this mode's home): Chat's home selects Folders.
        // Light-mode pass: Chat's home (the inbox) selects the Chat switcher itself,
        // so Folders no longer shows the selection pill while Chat looks active.
        return .modeHome
    }

    var switcherIsSelected: Bool { self == .modeHome }

    func isSelected(_ item: CommunicationDockItem) -> Bool { self == .item(item) }
}

@MainActor @Observable
final class CommunicationDockState {
    /// UserDefaults key for the persisted mode.
    static let modeKey = "communication.mode"

    var mode: CommunicationMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey) }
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
    /// "Search correspondence" was picked: the mail inbox should focus its search field.
    var focusMailSearch = false
    /// Round 61: the inbox is selecting chats; its action bar replaces the dock.
    var selectingChats = false
    /// Round 61: bumps when Chats is tapped again while already showing; the inbox scrolls.
    private(set) var inboxReselectTick = 0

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

    // MARK: - Slidable dock (Round 62, swipe only)
    //
    // Addition-1 C0 also kept every visited hub page mounted in a pager. That
    // half is deliberately NOT ported: since C0, each hub page draws its own
    // trailing toolbar group (CommunicationHeaderActions, 2026-12-08), so
    // hidden mounted pages would each contribute a toolbar item, and their
    // tasks, sheets and focus observers would stay live off-screen. The hub
    // keeps main's one-page scaffold; only the dock swipe lands.

    /// The mode order the dock swipe walks: Chat, In-Mail, Voice.
    /// CommunicationMode.allCases is declared in this order, so the swipe
    /// order is the enum order.
    static var modeOrder: [CommunicationMode] { CommunicationMode.allCases }

    /// The neighbour of a mode in the swipe order, or nil past the ends (the
    /// swipe clamps: no wrap-around, so a swipe past Chat or Voice goes nowhere).
    static func neighbour(of mode: CommunicationMode, step: Int) -> CommunicationMode? {
        let order = modeOrder
        guard let index = order.firstIndex(of: mode) else { return nil }
        let next = index + step
        guard order.indices.contains(next) else { return nil }
        return order[next]
    }

    /// The mode a dock swipe is currently dragging toward, if the finger is
    /// moving toward a mode that exists. Nil at rest, or when dragging past an
    /// end (clamped). Negative translation = left = next mode.
    var modeDragTarget: CommunicationMode? {
        guard modeDragTranslation != 0 else { return nil }
        return Self.neighbour(of: mode, step: modeDragTranslation < 0 ? 1 : -1)
    }

    /// How far the finger must travel for a dock swipe to commit.
    static let modeDragCommitThreshold: CGFloat = 80

    /// The mode a completed dock swipe commits to, or nil when the swipe was
    /// too short (snap back), mostly vertical (a scroll that started on the
    /// dock, not a mode swipe), or ran past an end (clamped).
    func mode(afterSwipe translation: CGSize) -> CommunicationMode? {
        guard abs(translation.width) >= Self.modeDragCommitThreshold,
              abs(translation.width) > abs(translation.height) else { return nil }
        return Self.neighbour(of: mode, step: translation.width < 0 ? 1 : -1)
    }

    /// The one selected dock destination (see `CommunicationDockSelection`).
    var selection: CommunicationDockSelection {
        CommunicationDockSelection.resolve(mode: mode, item: tabs[mode])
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
    /// The route this shell's screen was opened with; a list route
    /// makes it the hub, unless the split view hosts it (iPad), where
    /// the list screen keeps the dock and create button but the
    /// sidebar, not the hub pages, draws the lists.
    let route: AppRoute?
    let usesSplit: Bool
    let content: Content

    @State private var dockState = CommunicationDockState()
    /// One namespace for the dock's travel, owned here because the shell
    /// hosts both halves: the selected capsule moving between dock cells,
    /// and the switcher surface becoming the mode menu above the dock.
    @Namespace private var morphNamespace
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// System Reduce Motion or Modula's extra motion reduction. The shell
    /// used to read the system flag raw, so extra motion reduction was
    /// silently bypassed here.
    private var reducedMotion: Bool { ModulaEffectGate.reduceMotion(reduceMotion) }

    init(route: AppRoute? = nil, usesSplit: Bool = false, @ViewBuilder content: () -> Content) {
        self.route = route
        self.usesSplit = usesSplit
        self.content = content()
    }

    private var isListScreen: Bool { route.map { CommunicationDockState.isListRoute($0) } ?? false }
    private var isHub: Bool { isListScreen && !usesSplit }

    /// Route-local, never the global current route (2026-12-16
    /// freeze): this shell is one screen in the stack, and reading
    /// where navigation has moved to mutated the hub's dock and
    /// toolbar in the middle of the push transition — the previous
    /// screen's pill left standing over a chat with no header. A
    /// pushed screen covers the hub; the hub does not need to empty
    /// itself because another screen exists.
    private var dockVisible: Bool {
        isListScreen
            && !dockState.keyboardVisible
            && !dockState.selectingChats
            && app.calls.session == nil
    }

    /// The header create button is part of the shared header group (people,
    /// +, overflow, black +), not of the dock: it rides on every hub page —
    /// Chats included — and stays while the keyboard is up, so the pill is
    /// identical on every hub screen (the Contacts search lost it before,
    /// because it was gated on `dockVisible`, which the keyboard hides).
    /// It belongs to the hub screen alone (a pushed chat's shell
    /// creates no toolbar at all), and hides during chat selection
    /// and in a call.
    private var createButtonVisible: Bool {
        !dockState.selectingChats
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
                        withAnimation(reducedMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.22)) {
                            dockState.switcherOpen = false
                        }
                    }
                    .ignoresSafeArea()
            }

            if dockVisible {
                VStack(spacing: 0) {
                    if dockState.switcherOpen {
                        CommunicationModeMenu(dockState: dockState, morphNamespace: morphNamespace)
                    }
                    // Light-mode pass: the create action lives beside the floating dock
                    // (capsule on the left, matching circular Liquid Glass + orb on the right).
                    HStack(alignment: .center, spacing: 10) {
                        CommunicationDock(dockState: dockState, morphNamespace: morphNamespace)
                        CommunicationBottomCreateButton(dockState: dockState)
                    }
                    .padding(.trailing, ModulaLayout.contentInset)
                }
                .transition(reducedMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .environment(dockState)
        .animation(reducedMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.22), value: dockVisible)
        .animation(reducedMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.22), value: dockState.switcherOpen)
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
                Label("New chat", systemImage: "square.and.pencil")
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
            Button {
                HapticEngine.shared.play(.navigation)
                dockState.focusMailSearch = true
                dockState.showHome(.inMail)
            } label: {
                Label("Search correspondence", systemImage: "magnifyingglass")
            }
        }
    }

    // MARK: Voice

    @ViewBuilder
    private var voiceActions: some View {
        Section {
            // Items that would only re-select the page already showing are
            // omitted on that page: "New call" on the Keypad and
            // "Search contacts" on Contacts — a tap there did nothing.
            // There is no "Video call" item: it only opened Contacts, the
            // exact destination of "Search contacts", and never started a
            // call, so the honest item is the one that remains.
            if dockState.page != .keypad {
                Button {
                    HapticEngine.shared.play(.navigation)
                    dockState.show(.keypad, in: .voice)
                } label: {
                    Label("New call", systemImage: "phone")
                }
            }
            Button { HapticEngine.shared.play(.navigation); dockState.showAddContact = true } label: {
                Label("Add contact", systemImage: "person.crop.circle.badge.plus")
            }
        }
        Section {
            Button { HapticEngine.shared.play(.navigation); dockState.showCallPreferences = true } label: {
                Label("Call preferences", systemImage: "gearshape")
            }
            if dockState.page != .contacts {
                Button { HapticEngine.shared.play(.navigation); dockState.show(.contacts, in: .voice) } label: {
                    Label("Search contacts", systemImage: "magnifyingglass")
                }
            }
        }
    }
}

// MARK: - Shared header action group
//
// The people · + · overflow half of the shared top-right header pill. The
// shell's black create button (above) is the other half. Every hub page
// renders this one group in its trailing toolbar — Chats draws its own
// (the reference, in `ConversationListView`); the other pages use this —
// so the pill is identical on every hub screen: exactly one people, one
// +, one overflow, one black +. Before, only Chats had the group; the
// other pages showed the black + alone, the Keypad added a second
// overflow of its own, and the black + vanished whenever the keyboard
// was up because it was gated on the dock's visibility.
//
// Contents follow the current mode and page, and every item is wired to
// a destination or sheet the shell already owns — no placeholder items.
// An item that would only re-select the page already showing is omitted
// on that page (a tap there did nothing). A page with options of its own
// (the Keypad) passes them as `extras`; they land in the same single
// overflow menu instead of a second one.

struct CommunicationHeaderActions<Extras: View>: View {
    @Bindable var dockState: CommunicationDockState
    @Environment(AppEnvironment.self) private var app
    private let extras: Extras

    init(dockState: CommunicationDockState, @ViewBuilder extras: () -> Extras) {
        self.dockState = dockState
        self.extras = extras()
    }

    var body: some View {
        // Light-mode pass: one ••• per hub page. Contacts and create moved out of the
        // top bar (create now sits beside the bottom dock), so nothing duplicates.
        overflowMenu
            .frame(minWidth: 40, minHeight: 40)
            .contentShape(Rectangle())
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.primary)
            .accessibilityIdentifier("communication.header.overflow")
    }

    // MARK: People

    /// Contacts is one shared destination for Chat and Voice (see
    /// `CommunicationDockItem.contacts`); from In-Mail it opens through
    /// Chat, whose contacts are the same directory. On the Contacts page
    /// itself the button adds a contact instead (the device-contacts
    /// sheet the page's own "Find friends" row opens).
    @ViewBuilder
    private var peopleButton: some View {
        if dockState.page == .contacts {
            Button {
                HapticEngine.shared.play(.navigation)
                dockState.showAddContact = true
            } label: {
                Image(systemName: "person.2")
            }
            .accessibilityLabel("Add Contact")
            .accessibilityIdentifier("communication.header.people")
        } else {
            Button {
                HapticEngine.shared.play(.navigation)
                switch dockState.mode {
                case .chat: dockState.show(.contacts, in: .chat)
                case .voice: dockState.show(.contacts, in: .voice)
                case .inMail: dockState.show(.contacts, in: .chat)
                }
            } label: {
                Image(systemName: "person.2")
            }
            .accessibilityLabel("Contacts")
            .accessibilityIdentifier("communication.header.people")
        }
    }

    // MARK: Create (+)

    /// The mode's quick-create actions — the first section of the black
    /// create button's menu, on the plain + the other hub pages lacked.
    private var createMenu: some View {
        Menu {
            switch dockState.mode {
            case .chat: chatCreateItems
            case .inMail: mailCreateItems
            case .voice: voiceCreateItems
            }
        } label: {
            Image(systemName: "plus")
                .font(.body.weight(.bold))
        }
        .accessibilityLabel("Create, \(dockState.mode.title)")
        .accessibilityIdentifier("communication.header.create")
    }

    @ViewBuilder
    private var chatCreateItems: some View {
        Button { HapticEngine.shared.play(.navigation); dockState.showNewChat = true } label: {
            Label("New chat", systemImage: "square.and.pencil")
        }
        Button { HapticEngine.shared.play(.navigation); dockState.showNewGroup = true } label: {
            Label("New group", systemImage: "person.2.badge.plus")
        }
        Button { HapticEngine.shared.play(.navigation); dockState.showManageFolders = true } label: {
            Label("Create folder", systemImage: "folder.badge.plus")
        }
    }

    @ViewBuilder
    private var mailCreateItems: some View {
        Button { HapticEngine.shared.play(.navigation); app.navigation.push(.messages(.inMail(.compose))) } label: {
            Label("Compose mail", systemImage: "square.and.pencil")
        }
        Button { HapticEngine.shared.play(.navigation); app.navigation.push(.drafts(.inMail)) } label: {
            Label("New draft", systemImage: "doc.badge.plus")
        }
        Button { HapticEngine.shared.play(.navigation); app.navigation.push(.messages(.inMail(.folders))) } label: {
            Label("Create mailbox folder", systemImage: "folder.badge.plus")
        }
    }

    @ViewBuilder
    private var voiceCreateItems: some View {
        if dockState.page != .keypad {
            Button { HapticEngine.shared.play(.navigation); dockState.show(.keypad, in: .voice) } label: {
                Label("New call", systemImage: "phone")
            }
        }
        // No "Video call" item here either: it only opened Contacts (the
        // "Search contacts" destination) and never started a call.
        Button { HapticEngine.shared.play(.navigation); dockState.showAddContact = true } label: {
            Label("Add contact", systemImage: "person.crop.circle.badge.plus")
        }
    }

    // MARK: Overflow

    /// The mode's options, plus the page's own extras in the same menu.
    private var overflowMenu: some View {
        Menu {
            switch dockState.mode {
            case .chat: chatOverflowItems
            case .inMail: mailOverflowItems
            case .voice: voiceOverflowItems
            }
            extras
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("More options")
        .accessibilityIdentifier("communication.header.more")
    }

    @ViewBuilder
    private var chatOverflowItems: some View {
        Button {
            HapticEngine.shared.play(.navigation)
            dockState.focusInboxSearch = true
            dockState.showHome(.chat)
        } label: {
            Label("Search conversations", systemImage: "magnifyingglass")
        }
        Button { HapticEngine.shared.play(.navigation); app.navigation.push(.settings(.chats(.root))) } label: {
            Label("Messaging settings", systemImage: "gearshape")
        }
        Button { HapticEngine.shared.play(.navigation); dockState.showHome(.voice) } label: {
            Label("Calls", systemImage: "phone")
        }
    }

    @ViewBuilder
    private var mailOverflowItems: some View {
        Button {
            HapticEngine.shared.play(.navigation)
            dockState.focusMailSearch = true
            dockState.showHome(.inMail)
        } label: {
            Label("Search correspondence", systemImage: "magnifyingglass")
        }
        Button { HapticEngine.shared.play(.navigation); app.navigation.push(.messages(.inMail(.preferences))) } label: {
            Label("Mail preferences", systemImage: "gearshape")
        }
        Button { HapticEngine.shared.play(.navigation); app.navigation.push(.messages(.inMail(.folders))) } label: {
            Label("Folders", systemImage: "folder")
        }
    }

    @ViewBuilder
    private var voiceOverflowItems: some View {
        if dockState.page != .contacts {
            Button { HapticEngine.shared.play(.navigation); dockState.show(.contacts, in: .voice) } label: {
                Label("Search contacts", systemImage: "magnifyingglass")
            }
        }
        // The Keypad's own options carry this as "Speed Dial & Call
        // Settings" (same sheet), so it is not repeated there.
        if dockState.page != .keypad {
            Button { HapticEngine.shared.play(.navigation); dockState.showCallPreferences = true } label: {
                Label("Call preferences", systemImage: "gearshape")
            }
        }
    }
}

extension CommunicationHeaderActions where Extras == EmptyView {
    init(dockState: CommunicationDockState) {
        self.init(dockState: dockState) { EmptyView() }
    }
}

// MARK: - Bottom create orb (Light-mode pass)
//
// A circular Liquid Glass "+" beside the floating communication dock, within thumb reach.
// Context-aware: Chat opens New chat (touch and hold for New group / New folder),
// In-Mail composes a new message, Voice opens the Keypad to start a new call.
// Menu icons use symbols that exist on the deployment target, so they stay visible in Light Mode.
struct CommunicationBottomCreateButton: View {
    @Bindable var dockState: CommunicationDockState
    @Environment(AppEnvironment.self) private var app

    private static let diameter: CGFloat = 62

    var body: some View {
        Group {
            if dockState.mode == .chat {
                Menu {
                    Button { HapticEngine.shared.play(.navigation); dockState.showNewChat = true } label: {
                        Label("New chat", systemImage: "square.and.pencil")
                    }
                    Button { HapticEngine.shared.play(.navigation); dockState.showNewGroup = true } label: {
                        Label("New group", systemImage: "person.2.badge.plus")
                    }
                    Button { HapticEngine.shared.play(.navigation); dockState.showManageFolders = true } label: {
                        Label("New folder", systemImage: "folder.badge.plus")
                    }
                } label: {
                    orb
                } primaryAction: {
                    HapticEngine.shared.play(.navigation)
                    dockState.showNewChat = true
                }
            } else {
                Button {
                    HapticEngine.shared.play(.navigation)
                    switch dockState.mode {
                    case .inMail: app.navigation.push(.messages(.inMail(.compose)))
                    case .voice: dockState.show(.keypad, in: .voice)
                    case .chat: dockState.showNewChat = true
                    }
                } label: {
                    orb
                }
            }
        }
        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
        // The dock capsule carries its own 6 pt bottom padding, so its layout
        // box is 6 pt taller than the visible pill. Give the orb the same
        // bottom padding so the centred HStack lines up the pill's and the
        // orb's top and bottom edges (both are 62 pt tall).
        .padding(.bottom, CommunicationDock.bottomInset)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityIdentifier("communication.dock.create")
    }

    private var orb: some View {
        Image(systemName: "plus")
            .font(.title2.weight(.semibold))
            .foregroundStyle(Color.primary)
            .frame(width: Self.diameter, height: Self.diameter)
            .contentShape(Circle())
            .modulaGlass(in: Circle(), interactive: true, specular: true)
            .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
    }

    private var accessibilityTitle: String {
        switch dockState.mode {
        case .chat: "New chat"
        case .inMail: "Compose mail"
        case .voice: "New call"
        }
    }
}
