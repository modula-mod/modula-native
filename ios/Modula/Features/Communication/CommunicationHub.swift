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

/// The hub's content: the selected page for the current mode, in the shared scaffold, over the
/// same chat wallpaper Chats always had (nothing when no default wallpaper is set: plain canvas).
struct CommunicationHubPages: View {
    @Bindable var dockState: CommunicationDockState

    var body: some View {
        let page = dockState.page
        ModulaHubScaffold(title: page.title, page: page) { current in
            pageView(current)
                .contentMargins(.bottom, CommunicationDock.barClearance, for: .scrollContent)
        } background: {
            MessagesWallpaper(conversationID: nil)
        }
        .accessibilityIdentifier("communication.hub.\(page.rawValue)")
    }

    @ViewBuilder
    private func pageView(_ page: CommunicationHubPage) -> some View {
        switch page {
        case .chats: ConversationListView()
        case .requests: MessageRequestsView(showsHeaderActions: true)
        case .contacts: CallsContactsList(showsHeaderActions: true)
        case .mailInbox: InMailInboxView(showsHeaderActions: true)
        case .mailImportant: CommunicationMailImportantView(dockState: dockState)
        case .mailSent: CommunicationMailSentView(dockState: dockState)
        case .mailMore: CommunicationMailMoreView(dockState: dockState)
        case .recents: CallsHomeView(forcedTab: .recents, showsHeaderActions: true)
        case .favourites: CallsHomeView(forcedTab: .favourites, showsHeaderActions: true)
        case .keypad: CallsHomeView(forcedTab: .keypad, showsHeaderActions: true)
        }
    }
}
