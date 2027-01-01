import SwiftUI

// MARK: - Communication mode
//
// The three modes of the Adaptive Communication Dock. One dock, three workspaces;
// the first dock item is always the switcher for these modes.
//
// The mode is derived from the current Messages route (see `mode(for:)`), so deep
// links, tab switches and the Phone / In-Mail bar destinations all land on the
// right mode without any extra wiring. The selected mode is persisted in
// AppStorage ("communication.mode") so a relaunch restores the workspace.

enum CommunicationMode: String, CaseIterable, Identifiable, Sendable {
    case chat
    case inMail = "in-mail"
    case voice

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chat: "Chat"
        case .inMail: "In-Mail"
        case .voice: "Voice"
        }
    }

    /// The first dock item always shows the switcher; these are the mode glyphs.
    var symbol: String {
        switch self {
        case .chat: "bubble.left.and.bubble.right"
        case .inMail: "envelope"
        case .voice: "phone"
        }
    }

    var selectedSymbol: String {
        switch self {
        case .chat: "bubble.left.and.bubble.right.fill"
        case .inMail: "envelope.fill"
        case .voice: "phone.fill"
        }
    }

    /// One-line description for the switcher menu.
    var blurb: String {
        switch self {
        case .chat: "Chats, folders and requests"
        case .inMail: "Longer mail, in modula"
        case .voice: "Calls, contacts and keypad"
        }
    }

    /// The mode's home: where the switcher lands when its mode is picked.
    /// Voice lands on Recents (the calls home); the dock's Favourites / Contacts /
    /// Keypad items set the calls tab from there.
    var homeRoute: AppRoute {
        switch self {
        case .chat: .messages(.inbox)
        case .inMail: .messages(.inMail(.inbox))
        case .voice: .messages(.calls)
        }
    }

    /// Which mode a Messages route belongs to. Returns nil outside Communications,
    /// so the shell only re-syncs the mode while the user is inside Messages.
    static func mode(for route: AppRoute) -> CommunicationMode? {
        guard case .messages(let messages) = route else { return nil }
        switch messages {
        case .inbox, .requests, .saved, .new, .conversation, .direct:
            return .chat
        case .inMail:
            return .inMail
        case .calls:
            return .voice
        }
    }
}

// MARK: - Aggregate unread
//
// The switcher carries ONE aggregate badge: unread chats + unread mail + missed
// calls the user has not seen yet. That is what makes unread in an inactive mode
// discoverable without opening it.
//
// - Chats: `MessagingStore.accountUnreadCount` (the same count the Messages tab
//   badge uses in RootView).
// - Mail: threads in `InMailStore` with `unread == true`.
// - Missed calls: `CallManager.recents` filtered by `CallCopy.isMissed`, minus the
//   ones already seen. "Seen" is a persisted count, advanced whenever the user
//   opens the Voice mode or Recents, so the badge only ever counts *new* missed
//   calls and never sticks on old history.

@MainActor
enum CommunicationUnread {
    /// AppStorage key for the number of missed calls the user has already seen.
    static let seenMissedCallsKey = "communication.missedCalls.seen.v1"

    static func chatCount(app: AppEnvironment) -> Int {
        app.messaging.accountUnreadCount ?? 0
    }

    static func mailCount(app: AppEnvironment) -> Int {
        app.inMail.threads.filter(\.unread).count
    }

    static func missedCallCount(app: AppEnvironment) -> Int {
        let total = app.calls.recents.filter { CallCopy.isMissed($0) }.count
        let seen = UserDefaults.standard.integer(forKey: seenMissedCallsKey)
        return max(0, total - seen)
    }

    static func total(app: AppEnvironment) -> Int {
        chatCount(app: app) + mailCount(app: app) + missedCallCount(app: app)
    }

    /// Per-mode count, shown next to that mode in the switcher menu.
    static func count(for mode: CommunicationMode, app: AppEnvironment) -> Int {
        switch mode {
        case .chat: chatCount(app: app)
        case .inMail: mailCount(app: app)
        case .voice: missedCallCount(app: app)
        }
    }

    /// Mark every missed call seen so far. Called when the Voice mode is opened
    /// (or Recents is shown); the badge then only counts calls missed after that.
    static func markMissedCallsSeen(app: AppEnvironment) {
        let total = app.calls.recents.filter { CallCopy.isMissed($0) }.count
        UserDefaults.standard.set(total, forKey: seenMissedCallsKey)
    }
}

// MARK: - Mode switcher (first dock item)
//
// The first item of the Communication Dock. It shows the current mode, carries
// the aggregate unread badge, and opens a menu upward from the dock (native
// glass, haptic feedback). Picking the already-active mode goes to that mode's
// home (Chat inbox, In-Mail inbox, Voice Recents).

/// The switcher surface and the menu panel are one shape in two states:
/// while the menu is closed the shape rests, invisible, behind the switcher
/// cell; opening the menu moves it to the panel, so the panel grows out of
/// the switcher and shrinks back into it. This is a panel morph, not a
/// selection indicator — selection is the shared capsule's job.
private let communicationSwitcherMenuMorphID = "communication.switcher.menu"

struct CommunicationModeSwitcher: View {
    @Bindable var dockState: CommunicationDockState
    /// The shell's namespace (see `CommunicationDock.morphNamespace`).
    let morphNamespace: Namespace.ID
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// System Reduce Motion or Modula's extra motion reduction.
    private var reducedMotion: Bool { ModulaEffectGate.reduceMotion(reduceMotion) }

    /// The dropdown is rendered by the shell (above the dock); the switcher only
    /// owns the open state so the shell and the button stay in sync.
    var body: some View {
        // Audit 9: the capsule and the selected trait mean selected
        // DESTINATION, and there is exactly one (`CommunicationDockSelection`).
        // Chat's home selects Folders, so the switcher is not selected there
        // either — it used to light and announce both. The active MODE is
        // shown distinctly instead: filled glyph and primary label, always,
        // with no capsule of its own.
        let isSelected = dockState.selection.switcherIsSelected
        Button {
            HapticEngine.shared.play(.selection)
            withAnimation(reducedMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.22)) {
                dockState.switcherOpen.toggle()
            }
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: isSelected ? dockState.mode.selectedSymbol : dockState.mode.symbol)
                        .font(.system(size: 19, weight: .semibold))
                    if CommunicationUnread.total(app: app) > 0 {
                        ModulaUnreadIndicator(count: CommunicationUnread.total(app: app), tone: .accent, maximum: 99)
                            .scaleEffect(0.72)
                            .offset(x: 10, y: -8)
                            .accessibilityHidden(true)
                    }
                }
                HStack(spacing: ModulaSpacing.hairline) {
                    Text(dockState.mode.title)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()
                    Image(systemName: "chevron.up")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(dockState.switcherOpen ? 180 : 0))
                }
            }
            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background {
                ZStack {
                    // The menu panel's resting place. Invisible, because the
                    // switcher must not look selected when it is not (audit
                    // 9): only its geometry is here, so the panel can grow
                    // from this cell and return to it. Withheld while the
                    // menu is open (the panel holds the shape then — one
                    // shape, never two) and under reduced motion, where the
                    // menu simply fades. The switcher itself never leaves:
                    // it stays visible, tappable and in the VoiceOver order
                    // while the menu is open, and the dock never resizes.
                    if !dockState.switcherOpen, !reducedMotion {
                        Capsule()
                            .fill(Color.clear)
                            .matchedGeometryEffect(id: communicationSwitcherMenuMorphID, in: morphNamespace)
                            .accessibilityHidden(true)
                    }
                    // The shared selection capsule, as on the dock items.
                    ModulaShellTabSelectionBackground(isSelected: isSelected, namespace: morphNamespace)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityLabel("Communication mode, \(dockState.mode.title), current mode. \(CommunicationUnread.total(app: app)) unread in total.")
        .accessibilityIdentifier("communication.mode.switcher")
    }
}

// MARK: - Switcher menu (opens upward from the dock)
//
// A glass panel floating just above the dock, listing the three modes with their
// own unread counts. Tapping a mode switches to it (or to its home when it is
// already active); tapping outside dismisses. The panel is drawn by
// `CommunicationShell`, directly above `CommunicationDock`, so it never moves
// the dock itself.

struct CommunicationModeMenu: View {
    @Bindable var dockState: CommunicationDockState
    /// The shell's namespace (see `CommunicationDock.morphNamespace`).
    let morphNamespace: Namespace.ID
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// System Reduce Motion or Modula's extra motion reduction.
    private var reducedMotion: Bool { ModulaEffectGate.reduceMotion(reduceMotion) }

    /// The panel's one glass surface, exactly the glass the menu always
    /// had — now a background shape so it can travel on its own while the
    /// rows fade, instead of the rows being squeezed through the morph.
    @ViewBuilder
    private var panelSurface: some View {
        if reducedMotion {
            Color.clear.modulaGlass(
                in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous),
                interactive: false
            )
        } else {
            Color.clear.modulaGlass(
                in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous),
                interactive: false
            )
            .matchedGeometryEffect(id: communicationSwitcherMenuMorphID, in: morphNamespace)
        }
    }

    var body: some View {
        VStack(spacing: ModulaSpacing.hairline) {
            ForEach(CommunicationMode.allCases) { mode in
                let active = mode == dockState.mode
                let count = CommunicationUnread.count(for: mode, app: app)
                Button {
                    HapticEngine.shared.play(.navigation)
                    dockState.select(mode, app: app)
                } label: {
                    HStack(spacing: ModulaSpacing.sm) {
                        Image(systemName: active ? mode.selectedSymbol : mode.symbol)
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(mode.title)
                                .font(.body.weight(active ? .semibold : .regular))
                            Text(mode.blurb)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if count > 0 {
                            ModulaUnreadIndicator(count: count, tone: .accent, maximum: 99)
                                .accessibilityHidden(true)
                        }
                        if active {
                            Image(systemName: "checkmark")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background { if active { Capsule().fill(Color.primary.opacity(0.08)) } }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(mode.title), \(mode.blurb)\(count > 0 ? ", \(count) unread" : "")\(active ? ", current mode" : "")")
                .accessibilityIdentifier("communication.mode.\(mode.rawValue)")
            }
        }
        .padding(6)
        // The rows only ever fade; the travel belongs to the surface
        // behind them, which grows out of the switcher cell (or, under
        // reduced motion, appears with them — no movement at all).
        .transition(.opacity)
        .background { panelSurface }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.bottom, ModulaSpacing.xs)
        // Group element (see CommunicationDock): without this, this identifier
        // replaces the identifiers of the mode buttons inside the menu.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("communication.mode.menu")
    }
}
