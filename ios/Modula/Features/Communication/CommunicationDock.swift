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
    /// Owned by `CommunicationShell`, which hosts the dock and the switcher
    /// menu: one namespace lets the selected capsule travel between the
    /// switcher and the dock items, and the switcher surface travel into
    /// the menu (see `CommunicationModeSwitcher`).
    let morphNamespace: Namespace.ID
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ModulaLivePalette private var palette

    /// One `.dragThreshold` tick per swipe: latched when the drag first
    /// reaches the commit line, cleared when the gesture ends, so holding
    /// or wobbling across the line never buzzes repeatedly.
    @State private var dragCrossedCommitLine = false

    /// System Reduce Motion or Modula's extra motion reduction.
    private var reducedMotion: Bool { ModulaEffectGate.reduceMotion(reduceMotion) }

    /// Room the floating dock takes above the home indicator (pill + bottom
    /// padding). Same value as `CallsHomeView.barClearance`, by design.
    static let barClearance: CGFloat = 76

    /// Bottom padding under the floating capsule (see `body`). The create orb
    /// beside it uses the same inset so the two stay vertically aligned.
    static let bottomInset: CGFloat = 6

    /// The AppStorage key `CallsHomeView` persists the calls tab under.
    /// The dock reads it to know which Voice item is selected, and writes it
    /// when a Voice item is tapped.
    static let callsTabKey = "calls.tab"

    var body: some View {
        HStack(spacing: ModulaSpacing.hairline) {
            CommunicationModeSwitcher(dockState: dockState, morphNamespace: morphNamespace)
            ForEach(CommunicationDockItem.items(for: dockState.mode)) { item in
                dockItem(item)
            }
        }
        // The selected capsule slides to the newly selected cell instead of
        // fading out here and in there (the shared selection background
        // carries the matched geometry; the dock cannot BE a
        // `ModulaSegmentedControl` — its first cell opens a menu, the whole
        // capsule swipes between modes, and the items change per mode — so
        // it borrows the thumb, exactly as the shell tab bar does). Mode is
        // animated as well as selection: Contacts is selected in both Chat
        // and Voice but sits in a different cell, and the capsule should
        // travel rather than jump. Indicator only: no page is mounted,
        // previewed or kept live for this (the shell's one-page decision
        // stands). Instant under reduced motion. Neither value changes
        // during a drag, so the finger-following offset is never animated.
        .animation(reducedMotion ? nil : .snappy(duration: 0.22), value: dockState.selection)
        .animation(reducedMotion ? nil : .snappy(duration: 0.22), value: dockState.mode)
        .padding(5)
        .modulaGlass(in: Capsule(), interactive: false, specular: true)
        // Opaque backing: the glass alone is translucent by design, so list
        // text scrolling underneath showed through the pill.
        .background(palette.canvas, in: Capsule())
        .shadow(color: .black.opacity(0.10), radius: 14, y: 5)
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.bottom, Self.bottomInset)
        // Round 62: the capsule follows the finger at a fifth of the drag,
        // clamped, so a mode swipe is visible without the dock leaving its
        // place. Zero at rest and under Reduce Motion (no translation is
        // recorded there); the swipe still commits on release.
        .offset(x: min(max(dockState.modeDragTranslation * 0.2, -18), 18))
        // The swipe lives ONLY on the dock capsule. A full-width swipe over
        // the content would fight the lists' swipe actions and the shell's
        // tab bar and accessory gestures; dragging the dock fights nothing.
        .gesture(swipeGesture())
        // The pill must be a group element: without this, the identifier set
        // here replaces the identifiers of the buttons inside it (switcher and
        // dock items all reported as "communication.dock"), and no
        // otherElements entry exists for the dock at all.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("communication.dock")
    }

    // MARK: - Slidable dock (Round 62)
    //
    // Dragging horizontally on the dock capsule slides to the next or previous
    // mode (Chat, In-Mail, Voice, clamped at the ends, no wrap).
    // minimumDistance 12 keeps plain taps on the switcher and dock items
    // working: a tap never moves 12 pt, so the drag never steals it.

    private func swipeGesture() -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onChanged { value in
                // A swipe dismisses the switcher menu, like a tap outside does.
                dockState.switcherOpen = false
                // One tick the moment the drag first reaches the line that
                // would commit on release. The test is `mode(afterSwipe:)`
                // itself, so the tick can never disagree with the commit:
                // no tick past an end (nothing to commit to), none for a
                // mostly-vertical drag, and none before the existing 80 pt
                // threshold. The target mode is never shown as selected
                // before release — this is feel, not a preview. Haptics are
                // not motion, so the tick fires under reduced motion too,
                // where the dock gives no visual travel; `HapticEngine`'s
                // gate still silences it when haptics are off.
                if !dragCrossedCommitLine, dockState.mode(afterSwipe: value.translation) != nil {
                    dragCrossedCommitLine = true
                    HapticEngine.shared.play(.dragThreshold)
                }
                guard !reducedMotion else { return }
                let raw = value.translation.width
                // Past an end the dock resists instead of following the finger:
                // a quarter of the drag, and it can never commit.
                if CommunicationDockState.neighbour(of: dockState.mode, step: raw < 0 ? 1 : -1) == nil {
                    dockState.modeDragTranslation = raw * 0.25
                } else {
                    dockState.modeDragTranslation = raw
                }
            }
            .onEnded { value in
                dragCrossedCommitLine = false
                let target = dockState.mode(afterSwipe: value.translation)
                withAnimation(reducedMotion ? nil : .snappy(duration: 0.22)) {
                    dockState.modeDragTranslation = 0
                    if let target {
                        HapticEngine.shared.play(.navigation)
                        dockState.select(target, app: app)
                    }
                }
            }
    }

    @ViewBuilder
    private func dockItem(_ item: CommunicationDockItem) -> some View {
        let on = dockState.selection.isSelected(item)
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
            // The one shared selection capsule (segmented-control home):
            // neutral and contrast-aware, and it travels to this cell
            // rather than fading in place. Exactly one cell is selected
            // (`CommunicationDockSelection`), so there is only ever one.
            .background {
                ModulaShellTabSelectionBackground(isSelected: on, namespace: morphNamespace)
            }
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
            let count = app.inMail.threads.filter { $0.important && $0.unread }.count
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
// The mode's home is the real In-Mail inbox (`InMailInboxView`, backed by
// `InMailBackendCapabilities.production`). These secondary destinations are
// the same inbox list locked to one filter (server `?folder=` / `?important=`
// queries, migration 106). While the folders flag is off in production the
// list degrades to the unfiltered inbox filtered locally, with a notice.

/// Important: threads flagged Important (`?important=true`), newest first.
/// Rows open the thread exactly like the inbox does.
struct CommunicationMailImportantView: View {
    @Bindable var dockState: CommunicationDockState
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        InMailInboxView(
            lockedFilter: InMailListFilter(folder: .system(.inbox), importantOnly: true),
            showsFolderPicker: false,
            showsNavigationTitle: false,
            showsHeaderActions: true
        )
        .accessibilityIdentifier("communication.mail.important")
    }
}

/// Sent: the real Sent folder (`?folder=sent`), same list as the inbox.
struct CommunicationMailSentView: View {
    @Bindable var dockState: CommunicationDockState
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        InMailInboxView(
            lockedFilter: InMailListFilter(folder: .system(.sent)),
            showsFolderPicker: false,
            showsNavigationTitle: false,
            showsHeaderActions: true
        )
        .accessibilityIdentifier("communication.mail.sent")
    }
}

/// More: Drafts is real (the Drafts destination has an In-Mail section);
/// Spam, Archive and Trash are the real server folders now, as are All Mail,
/// Folders and Mail preferences. Spam stays under More unless promoted later.
struct CommunicationMailMoreView: View {
    @Bindable var dockState: CommunicationDockState
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        // A6b: grouped sections in the Settings language instead of the flat
        // plain list - Drafts, Mailboxes (with unread counts), Manage.
        // Every destination and identifier is unchanged; the dock bar itself
        // is untouched.
        List {
            Section("Mailbox") {
                accountRows
            }
            Section {
                Button {
                    app.navigation.push(.drafts(.inMail))
                } label: {
                    Label("Drafts", systemImage: "doc.badge.plus")
                }
                .accessibilityIdentifier("communication.mail.more.drafts")
            }
            Section("Mailboxes") {
                folderRow(system: .spam)
                folderRow(system: .archive)
                folderRow(system: .trash)
                Button {
                    app.navigation.push(.messages(.inMail(.folder(.all))))
                } label: {
                    Label("All Mail", systemImage: "tray.2")
                }
                .accessibilityIdentifier("communication.mail.more.all")
            }
            Section("Manage") {
                Button {
                    app.navigation.push(.messages(.inMail(.folders)))
                } label: {
                    Label("Folders", systemImage: "folder")
                }
                .accessibilityIdentifier("communication.mail.more.folders")
                Button {
                    app.navigation.push(.messages(.inMail(.preferences)))
                } label: {
                    Label("Mail preferences", systemImage: "gearshape")
                }
                .accessibilityIdentifier("communication.mail.more.preferences")
            }
        }
        .modulaSoftScrollEdge()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                CommunicationHeaderActions(dockState: dockState)
            }
        }
        // NOTE: a List exposes itself as a CollectionView under the
        // destination page identifier, so there is no otherElements entry
        // for "communication.mail.more" -- the test keys on the Drafts row
        // instead (see CommunicationDockUITests).
        .accessibilityIdentifier("communication.mail.more")
        .task {
            await app.inMail.loadFoldersIfNeeded()
            await app.inMail.loadMailIdentityIfNeeded()
        }
    }

    /// Account section rows (A9): the user's own @modula.digital address,
    /// status, storage (only when the server reports a quota) and
    /// forwarding. A missing identity is not an error — the mailbox just
    /// isn't provisioned yet — so it reads as the same "isn't connected
    /// yet" copy the send path uses.
    @ViewBuilder
    private var accountRows: some View {
        switch app.inMail.mailIdentityState {
        case .loaded:
            if let identity = app.inMail.mailIdentity {
                LabeledContent("Address") {
                    Text(identity.address)
                        .textSelection(.enabled)
                }
                .accessibilityIdentifier("communication.mail.more.account.address")
                LabeledContent("Status", value: identity.status.label)
                    .accessibilityIdentifier("communication.mail.more.account.status")
                if let storage = identity.storageSummary {
                    LabeledContent("Storage", value: storage)
                        .accessibilityIdentifier("communication.mail.more.account.storage")
                }
                LabeledContent("Forwarding", value: identity.forwardingSummary)
                    .accessibilityIdentifier("communication.mail.more.account.forwarding")
            } else {
                Text("Your mailbox isn't connected yet — try again shortly.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("communication.mail.more.account.unavailable")
            }
        case .failed:
            Text("Couldn't load your mailbox.")
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("communication.mail.more.account.error")
        case .idle, .loading, .refreshing:
            ProgressView("Loading mailbox…")
                .accessibilityIdentifier("communication.mail.more.account.loading")
        }
    }

    private func folderRow(system: InMailSystemFolder) -> some View {
        Button {
            app.navigation.push(.messages(.inMail(.folder(.system(system)))))
        } label: {
            HStack {
                Label(system.title, systemImage: system.symbol)
                Spacer()
                if !app.inMail.foldersDisabled {
                    let counts = app.inMail.count(for: system)
                    if counts.unread > 0 {
                        ModulaUnreadIndicator(count: counts.unread, tone: .accent, maximum: 99)
                    }
                    Text("\(counts.total)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityIdentifier("communication.mail.more.\(system.rawValue)")
    }
}
