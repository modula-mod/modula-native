import SwiftUI

// MARK: - Communication Dock
//
// The ONE adaptive floating bottom dock for Communications. It replaces the top
// segmented bar (Chats / In-Mail / Requests / Calls) that used to sit in
// `MessagesScopePicker`. The dock is a glass pill in the exact shape of the
// proven Calls tab bar (`CallsHomeView.tabBar`): same dimensions, same glass,
// same position, same haptics — so the dock never moves or resizes when the
// mode changes; only the icons and labels animate.
//
// Layout: four items. The first is always the Communication Switcher
// (`CommunicationModeSwitcher`); the other three change per mode:
//   Chat:    Chat (switcher) | Folders | Requests | Contacts
//   In-Mail: In-Mail (switcher) | Important | Sent | More
//   Voice:   Voice (switcher) | Favourites | Contacts | Keypad
//
// The dock is only shown on list roots (inbox, requests, In-Mail inbox, Calls).
// `CommunicationShell` hides it when a conversation or thread is open, while
// composing, while the keyboard is up, or while a call is active. Lists give it
// room with `.contentMargins(.bottom, CommunicationDock.barClearance,
// for: .scrollContent)` — `CallsHomeView` already does this; see INTEGRATION.md
// for the two list views that still need it.

struct CommunicationDock: View {
    @Bindable var dockState: CommunicationDockState
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Room the floating dock takes above the home indicator (pill + bottom
    /// padding). Same value as `CallsHomeView.barClearance`, by design.
    static let barClearance: CGFloat = 76

    /// The AppStorage key `CallsHomeView` persists the calls tab under.
    /// The dock reads it to know which Voice item is selected, and writes it
    /// when a Voice item is tapped.
    static let callsTabKey = "calls.tab"

    var body: some View {
        HStack(spacing: 2) {
            CommunicationModeSwitcher(dockState: dockState)
            ForEach(CommunicationDockItem.items(for: dockState.mode)) { item in
                dockItem(item)
            }
        }
        .padding(5)
        .modulaGlass(in: Capsule(), interactive: false)
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.bottom, 6)
        // The pill must be a group element: without this, the identifier set
        // here replaces the identifiers of the buttons inside it (switcher and
        // dock items all reported as "communication.dock"), and no
        // otherElements entry exists for the dock at all.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("communication.dock")
    }

    @ViewBuilder
    private func dockItem(_ item: CommunicationDockItem) -> some View {
        let on = dockState.selectedItem(route: app.navigation.currentRoute) == item
        Button {
            HapticEngine.shared.play(.selection)
            dockState.perform(item, app: app)
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: on ? item.selectedSymbol : item.symbol)
                        .font(.system(size: 19, weight: .semibold))
                    if let badge = item.badgeCount(app: app), badge > 0 {
                        ModulaUnreadIndicator(count: badge, tone: .accent, maximum: 99)
                            .scaleEffect(0.72)
                            .offset(x: 10, y: -8)
                            .accessibilityHidden(true)
                    }
                }
                Text(item.title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(on ? Color.primary : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background { if on { Capsule().fill(Color.primary.opacity(0.1)) } }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityLabel(item.accessibilityLabel(app: app))
        .accessibilityIdentifier("communication.dock.\(item.rawValue)")
    }
}

// MARK: - Dock items

/// The three non-switcher items for one mode. One contact system is shared by
/// Chat and Voice: both modes' Contacts item opens the same shared contacts
/// destination (`CommunicationDockDestination.sharedContacts`), which renders
/// `CallsContactsList` — the directory the Calls tab already uses.
enum CommunicationDockItem: String, Identifiable, CaseIterable, Sendable {
    case folders
    case requests
    case contacts
    case important
    case sent
    case more
    case favourites
    case keypad

    var id: String { rawValue }

    var title: String {
        switch self {
        case .folders: "Folders"
        case .requests: "Requests"
        case .contacts: "Contacts"
        case .important: "Important"
        case .sent: "Sent"
        case .more: "More"
        case .favourites: "Favourites"
        case .keypad: "Keypad"
        }
    }

    var symbol: String {
        switch self {
        case .folders: "folder"
        case .requests: "tray.and.arrow.down"
        case .contacts: "person.crop.circle"
        case .important: "star"
        case .sent: "paperplane"
        case .more: "ellipsis.circle"
        case .favourites: "star"
        case .keypad: "circle.grid.3x3"
        }
    }

    var selectedSymbol: String {
        switch self {
        case .folders: "folder.fill"
        case .requests: "tray.and.arrow.down.fill"
        case .contacts: "person.crop.circle.fill"
        case .important: "star.fill"
        case .sent: "paperplane.fill"
        case .more: "ellipsis.circle.fill"
        case .favourites: "star.fill"
        case .keypad: "circle.grid.3x3.fill"
        }
    }

    static func items(for mode: CommunicationMode) -> [CommunicationDockItem] {
        switch mode {
        case .chat: [.folders, .requests, .contacts]
        case .inMail: [.important, .sent, .more]
        case .voice: [.favourites, .contacts, .keypad]
        }
    }

    /// Per-item badge. Only Requests (waiting requests) and Important (unread
    /// mail) carry one; everything else is covered by the switcher's aggregate.
    @MainActor func badgeCount(app: AppEnvironment) -> Int? {
        switch self {
        case .requests:
            let count = app.messaging.requests.count
            return count > 0 ? count : nil
        case .important:
            let count = app.inMail.threads.filter(\.unread).count
            return count > 0 ? count : nil
        default:
            return nil
        }
    }

    @MainActor func accessibilityLabel(app: AppEnvironment) -> String {
        if let badge = badgeCount(app: app), badge > 0 {
            return "\(title), \(badge) waiting"
        }
        return title
    }
}

// MARK: - In-Mail secondary destinations
//
// In-Mail is a shell over a mail system that is only partly wired. The mode's
// home is the real In-Mail inbox (`InMailInboxView`, backed by
// `InMailBackendCapabilities.production`: list / thread / send / reply / unread
// are all live). These secondary destinations only use data that actually
// exists; anything without a backing API is an explicit "coming soon" card,
// never a blank screen.

/// Important: the unread threads from the real In-Mail list, newest first.
/// Rows open the thread exactly like the inbox does.
struct CommunicationMailImportantView: View {
    @Bindable var dockState: CommunicationDockState
    @Environment(AppEnvironment.self) private var app

    private var unreadThreads: [InMailThread] {
        app.inMail.visibleThreads.filter(\.unread)
    }

    var body: some View {
        Group {
            if unreadThreads.isEmpty {
                MessagesFriendlyEmpty(scope: .inMail)
            } else {
                List(unreadThreads) { thread in
                    Button {
                        dockState.openMailThread(thread.id, app: app)
                    } label: {
                        InMailRow(thread: thread)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .modulaSoftScrollEdge()
            }
        }
        .task { await app.inMail.loadIfNeeded() }
        .refreshable { await app.inMail.refresh() }
        .accessibilityIdentifier("communication.mail.important")
    }
}

/// Sent: there is no server "sent" folder in the In-Mail list API, so this is
/// an explicit gated state — not a blank screen, and not faked data. It says
/// so and offers the inbox instead. (The composer itself works: sending mail
/// is live in production.)
struct CommunicationMailSentView: View {
    @Bindable var dockState: CommunicationDockState
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        VStack(spacing: 16) {
            ModulaEmptyState(
                title: "Sent mail is coming soon",
                message: "Mail you send lives in your mailbox, and the Sent folder isn't wired into Modula yet. Your In-Mail inbox works today.",
                symbol: "paperplane"
            )
            Button {
                dockState.select(.inMail, app: app)
            } label: {
                Text("Open In-Mail inbox")
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.modulaPrimary)
            .padding(.horizontal, ModulaLayout.contentInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("communication.mail.sent")
    }
}

/// More: Drafts is real (the Drafts destination has an In-Mail section);
/// Spam, Archive and Trash have no backing API yet, so they sit here — under
/// More, by default — as clearly-marked coming-soon rows. Spam stays under
/// More unless it is promoted later.
struct CommunicationMailMoreView: View {
    @Bindable var dockState: CommunicationDockState
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        List {
            Button {
                dockState.clearDestination()
                app.navigation.replaceTop(with: .drafts(.inMail))
            } label: {
                Label("Drafts", systemImage: "doc.badge.plus")
            }
            .accessibilityIdentifier("communication.mail.more.drafts")
            moreRow(title: "Spam", symbol: "tray", note: "Spam stays here for now")
            moreRow(title: "Archive", symbol: "archivebox", note: "Coming soon")
            moreRow(title: "Trash", symbol: "trash", note: "Coming soon")
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .modulaSoftScrollEdge()
        // NOTE: a List exposes itself as a CollectionView under the
        // destination page identifier, so there is no otherElements entry
        // for "communication.mail.more" -- the test keys on the Drafts row
        // instead (see CommunicationDockUITests).
        .accessibilityIdentifier("communication.mail.more")
    }

    @ViewBuilder
    private func moreRow(title: String, symbol: String, note: String) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            Text(note)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(.secondary)
        .accessibilityLabel("\(title), \(note)")
    }
}

// MARK: - Shell-hosted destination page
//
// Destinations the dock opens that have no AppRoute yet (the shared Contacts
// list, the In-Mail secondary screens) render as a page over the Messages
// content: their own header with a back button, the dock still visible below.
// Opening anything from inside a destination (a chat, a thread, a call) clears
// it — see `CommunicationDockState.sync(with:)` — so a pushed screen is never
// covered. A future step can promote these to real AppRoute cases; the dock
// items will not need to change.

struct CommunicationDestinationPage<Content: View>: View {
    let title: String
    let onBack: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    HapticEngine.shared.play(.navigation)
                    onBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                Text(title)
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.vertical, 6)
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentMargins(.bottom, CommunicationDock.barClearance, for: .scrollContent)
        }
        .modulaCanvas()
        .accessibilityIdentifier("communication.destination")
    }
}
