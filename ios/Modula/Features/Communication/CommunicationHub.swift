import SwiftUI

/// Round 59: every page the Communications hub can show in place. The dock's items pick one per
/// mode; the switcher's mode button goes back to that mode's home page.
enum CommunicationHubPage: String, Hashable, Sendable, CaseIterable {
    case chats, requests, contacts
    case mailInbox, mailImportant, mailSent, mailMore
    case recents, favourites, keypad

    var title: String {
        switch self {
        case .chats: "Chats"
        case .requests: "Requests"
        case .contacts: "Contacts"
        case .mailInbox: "In-Mail"
        case .mailImportant: "Important"
        case .mailSent: "Sent"
        case .mailMore: "More"
        case .recents: "Recents"
        case .favourites: "Favourites"
        case .keypad: "Keypad"
        }
    }

    /// The page for a mode and its selected dock item (nil = the mode's home).
    static func page(mode: CommunicationMode, item: CommunicationDockItem?) -> CommunicationHubPage {
        switch mode {
        case .chat:
            if item == .requests { return .requests }
            if item == .contacts { return .contacts }
            return .chats
        case .inMail:
            if item == .important { return .mailImportant }
            if item == .sent { return .mailSent }
            if item == .more { return .mailMore }
            return .mailInbox
        case .voice:
            if item == .favourites { return .favourites }
            if item == .contacts { return .contacts }
            if item == .keypad { return .keypad }
            return .recents
        }
    }
}

/// The hub's content: one page per mode, all mounted, only the active one visible.
///
/// Round 62 (slidable tab bar): the three modes' current pages stay alive in a horizontal
/// pager — the active page at offset 0, its neighbours one page-width off-screen — instead
/// of swapping a single page in place. That is what preserves a mode's list scroll
/// position across mode switches: the page never leaves the hierarchy, so its list
/// keeps its state. (Within one mode, a tab switch still rebuilds that mode's page
/// through its per-mode `.id(page)` — the same 0.16 s crossfade as before — so
/// scroll resets on a tab switch, just not on a mode switch.)
///
/// This deliberately does NOT go through `ModulaHubScaffold`: the scaffold keys its
/// content with `.id(page)`, which rebuilds the whole content subtree — every mode's
/// page — on any page change, and that rebuild is exactly what drops scroll state.
/// The hub replicates the scaffold's chrome here instead (full frame, hidden scroll
/// background, shared wallpaper, inline title), with a stable identity per mode and a
/// per-mode `.id(page)` so a tab switch inside one mode still crossfades (0.16 s)
/// exactly like before, while the other modes are untouched.
struct CommunicationHubPages: View {
    @Bindable var dockState: CommunicationDockState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                ForEach(CommunicationMode.allCases) { mode in
                    if dockState.visitedModes.contains(mode) {
                        modePage(mode, width: proxy.size.width)
                            .offset(x: slideOffset(for: mode, width: proxy.size.width))
                            .opacity(mode == dockState.mode || mode == dockState.modeDragTarget ? 1 : 0)
                            .disabled(mode != dockState.mode)
                            .accessibilityHidden(mode != dockState.mode)
                            .allowsHitTesting(mode == dockState.mode)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            // One slide animation for the whole pager: a mode change slides the pages
            // (.snappy 0.22 s, the shell's timing). A drag translation is not animated
            // here, so the pages follow the finger directly and only the commit /
            // snap-back animates. Reduce Motion: instant switch, no slide.
            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: dockState.mode)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scrollContentBackground(.hidden)
        .background { MessagesWallpaper(conversationID: nil).ignoresSafeArea() }
        .navigationTitle(dockState.page.title)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("communication.hub.\(dockState.page.rawValue)")
    }

    /// Horizontal offset of one mode's page: its slot in the pager (± one page width
    /// per step from the active mode) plus the live dock-drag translation, so the
    /// pages track the finger during a swipe and settle on commit / snap-back.
    private func slideOffset(for mode: CommunicationMode, width: CGFloat) -> CGFloat {
        let order = CommunicationMode.allCases
        let active = order.firstIndex(of: dockState.mode) ?? 0
        let index = order.firstIndex(of: mode) ?? 0
        return CGFloat(index - active) * width + dockState.modeDragTranslation
    }

    /// One mode's current page, mounted with a stable identity per mode. The page is
    /// keyed by its own tab (`.id(page)`) so a tab switch inside the mode still
    /// crossfades exactly like before — but a mode switch never touches this mode's
    /// identity, so its list keeps its scroll position while it sits hidden.
    @ViewBuilder
    private func modePage(_ mode: CommunicationMode, width: CGFloat) -> some View {
        let page = CommunicationHubPage.page(mode: mode, item: dockState.tabs[mode])
        pageView(page)
            .contentMargins(.bottom, CommunicationDock.barClearance, for: .scrollContent)
            .frame(width: width)
            .clipped()
            .id(page)
            .transition(.opacity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: page)
    }

    @ViewBuilder
    private func pageView(_ page: CommunicationHubPage) -> some View {
        switch page {
        case .chats: ConversationListView()
        case .requests: MessageRequestsView()
        case .contacts: CallsContactsList()
        case .mailInbox: InMailInboxView()
        case .mailImportant: CommunicationMailImportantView(dockState: dockState)
        case .mailSent: CommunicationMailSentView(dockState: dockState)
        case .mailMore: CommunicationMailMoreView(dockState: dockState)
        case .recents: CallsHomeView(forcedTab: .recents)
        case .favourites: CallsHomeView(forcedTab: .favourites)
        case .keypad: CallsHomeView(forcedTab: .keypad)
        }
    }
}
