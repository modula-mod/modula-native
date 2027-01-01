import Foundation

enum AppTab: String, CaseIterable, Codable, Hashable, Identifiable {
    case home, discover, modules, accessories, activity, profile
    /// Optional bar destinations (Settings › Appearance › Custom navigation).
    case messages, search, reels, saved, drafts, communities, channels, teams
    /// More bar destinations (t226u): Phone (calls), In-Mail, Moliboo world, Modula Connect.
    case phone, inMail = "in-mail", moliboo, connect
    /// Widget console (t240u).
    case board
    var id: Self { self }
    var title: String {
        switch self {
        case .profile: "Identity"
        case .messages: "Chats"
        case .inMail: "In-Mail"
        default: rawValue.capitalized
        }
    }
    /// One-line description for the Custom navigation editor.
    var blurb: String {
        switch self {
        case .home: "Your feed"
        case .discover: "Trending, people and topics"
        case .modules: "Product hub and modules"
        case .accessories: "Modules Dock and accessories"
        case .activity: "Notifications and mentions"
        case .profile: "Your identity"
        case .messages: "Chats inbox"
        case .search: "Search everything"
        case .reels: "Short videos"
        case .saved: "Bookmarks and collections"
        case .drafts: "Unfinished posts"
        case .communities: "Your communities"
        case .channels: "Broadcast channels from creators you follow"
        case .teams: "No longer available"
        case .phone: "Calls, contacts and keypad"
        case .inMail: "Longer messages"
        case .moliboo: "Your Moliboo world"
        case .connect: "modula Connect (preview)"
        case .board: "Widgets console"
        }
    }
    var icon: String {
        switch self {
        case .home: "house"
        case .discover: "safari"
        case .modules: "shippingbox"
        case .accessories: "puzzlepiece.extension"
        case .activity: "bell"
        case .profile: "person.crop.circle"
        case .messages: "bubble.left.and.bubble.right"
        case .search: "magnifyingglass"
        case .reels: "play.rectangle"
        case .saved: "bookmark"
        case .drafts: "doc.text"
        case .communities: "person.3"
        case .channels: "megaphone"
        case .teams: "person.2.badge.gearshape"
        case .phone: "phone"
        case .inMail: "envelope"
        case .moliboo: "pawprint"
        case .connect: "antenna.radiowaves.left.and.right"
        case .board: "square.grid.2x2"
        }
    }
    var selectedIcon: String {
        switch self {
        case .home: "house.fill"
        case .discover: "safari.fill"
        case .modules: "shippingbox.fill"
        case .accessories: "puzzlepiece.extension.fill"
        case .activity: "bell.fill"
        case .profile: "person.crop.circle.fill"
        case .messages: "bubble.left.and.bubble.right.fill"
        case .search: "magnifyingglass"
        case .reels: "play.rectangle.fill"
        case .saved: "bookmark.fill"
        case .drafts: "doc.text.fill"
        case .communities: "person.3.fill"
        case .channels: "megaphone.fill"
        case .teams: "person.2.badge.gearshape.fill"
        case .phone: "phone.fill"
        case .inMail: "envelope.fill"
        case .moliboo: "pawprint.fill"
        case .connect: "antenna.radiowaves.left.and.right"
        case .board: "square.grid.2x2.fill"
        }
    }
    var defaultRoute: AppRoute {
        switch self {
        case .home: .home(ModulaPreferences.feedDefaultMode.rawValue)
        case .discover: .discover(.trending)
        case .modules: .productHub(.featured)
        case .activity: .activity(.all)
        case .profile: .me(.overview)
        case .messages: .messages(.inbox)
        case .search: .search(.root(nil))
        case .reels: .reels(.feed)
        case .saved: .saved(.root)
        case .drafts: .drafts(.root)
        case .communities: .community(.hub)
        case .channels: .channel(.list)
        case .teams: .home(ModulaPreferences.feedDefaultMode.rawValue) // Legacy stored bars only: Teams was erased (E-D1); a pinned Teams tab lands on Home.
        case .accessories: .home(ModulaPreferences.feedDefaultMode.rawValue) // Never routed: Accessories opens the Modules Dock instead of navigating (tab-bar DESIGN §1.2a); this only satisfies the model.
        case .phone: .messages(.calls)
        case .inMail: .messages(.inMail(.inbox))
        case .moliboo: .settings(.moliboo)
        case .connect: .module(ConnectPreview.moduleID, localPath: nil)
        case .board: .board
        }
    }

    /// Default bottom bar: Home · Discover · Modules · Activity (four tabs).
    /// The Modules Dock opens by swiping up on the bar. Identity is not a strip tab: it lives in the
    /// bar's identity capsule, and opens from the right-edge swipe, the
    /// sidebar, or the VoiceOver "Open Identity" action.
    static let defaultBar: [AppTab] = [.home, .discover, .modules, .activity]
    /// Everything the user can put in the bar, in picker order (Home always first).
    /// Moliboo sits right after the default five, not near the end: the
    /// 2026-12-11 phone check could not find Moliboo World at all, and a
    /// picker that buries it behind ten other destinations is part of why.
    static let barCandidates: [AppTab] = [.home, .discover, .modules, .accessories, .activity, .moliboo, .messages, .search, .reels, .saved, .drafts, .communities, .channels, .phone, .inMail, .connect, .board]
    static let minBarCount = 2
    static let maxBarCount = 4

    /// Valid bar: known candidates, no duplicates, Home first, 2…4 items.
    /// A saved arrangement with more than four drops the Modules Dock
    /// (puzzle) tab first — the Dock still opens by swiping up on the bar —
    /// then keeps the first four. Dropped tabs stay available in the editor.
    static func sanitizedBar(_ tabs: [AppTab]) -> [AppTab] {
        var out: [AppTab] = [.home]
        for tab in tabs where tab != .home && barCandidates.contains(tab) && !out.contains(tab) {
            out.append(tab)
        }
        if out.count > maxBarCount, let puzzle = out.firstIndex(of: .accessories) {
            out.remove(at: puzzle)
        }
        if out.count > maxBarCount { out = Array(out.prefix(maxBarCount)) }
        if out.count < minBarCount { return defaultBar }
        return out
    }

    /// True when `route` is this optional tab's own screen family (so it opens in that tab).
    func hosts(_ route: AppRoute) -> Bool {
        switch (self, route) {
        case (.phone, .messages(.calls)), (.inMail, .messages(.inMail)), (.moliboo, .settings(.moliboo)):
            true
        case (.connect, .module(let id, _)):
            id == ConnectPreview.moduleID
        case (.board, .board):
            true
        case (.messages, .messages(.calls)), (.messages, .messages(.inMail)):
            false
        case (.messages, .messages), (.search, .search), (.reels, .reels), (.saved, .saved),
             (.drafts, .drafts), (.communities, .community), (.channels, .channel):
            true
        default:
            false
        }
    }
}

/// The one Moliboo World entry contract (2026-12-11 phone check).
///
/// Moliboo World was never missing from the build: the Settings Moliboo
/// route renders MolibooWorldView, and the Modules panel, the sidebar and
/// Settings all opened it. Nothing said so. The panel row showed only the
/// companion's name and a mood line, the sidebar said "Moliboos", Settings
/// said "Moliboo — Your 2D companion: choose, dress up, motion and
/// sounds", and the screen itself is headed by the moliboos wordmark with
/// Home / Studio / Stickers. Andrei opened it in the video and still did
/// not see Moliboo World.
///
/// The tab bar is not the fix on its own: the decided default is five
/// tabs (DESIGN section 7 Q1), the bar caps at five, and a saved bar is
/// restored as saved, so changing the default would not reach a phone
/// that already has one. The always-present surfaces carry the entry
/// instead — the Modules panel header card and the sidebar primary list
/// are not customisable away — and they name it with this title, so the
/// surfaces cannot drift back to three different names. The optional
/// Moliboo tab stays available in Custom navigation for anyone who wants
/// it in the bar.
enum MolibooWorldEntry {
    static let title = "Moliboo World"
    static let route: AppRoute = .settings(.moliboo)
    static let symbol = "pawprint.fill"
    /// What is actually inside, for entry subtitles: the home stage and
    /// chat, care, the Studio and stickers. Nothing promised beyond it.
    static let blurb = "Your Moliboo's home: chat, care, Studio and stickers"
}

enum HomeMode: String, CaseIterable, Codable, Hashable { case following, forYou = "for-you", modules }
enum DiscoverRoute: String, CaseIterable, Codable, Hashable { case trending, explore, people, topics, posts, modules }
enum SearchSection: String, CaseIterable, Codable, Hashable { case people, posts, modules, topics }
enum ActivityMode: String, CaseIterable, Codable, Hashable { case all, mentions, requests }
enum ProfileSection: String, CaseIterable, Codable, Hashable {
    case overview, posts, modules, followers, following, connections, links, edit
    /// Identity shelf filters in the address itself (find 399), so a
    /// shared link opens the view it names, never a default.
    case textPosts = "text-posts"
    case media, photos, videos
}
enum ComposeRoute: String, CaseIterable, Codable, Hashable { case post, photo, video, link, poll, carousel, audio, movie }
enum PostSection: String, CaseIterable, Codable, Hashable { case root, comments, reactions, quotes, edit }
enum AuthRoute: String, CaseIterable, Codable, Hashable { case root, login, register, verify, forgotPassword = "forgot-password", resetPassword = "reset-password", welcome }
enum ModuleDetailSection: String, CaseIterable, Codable, Hashable {
    case overview, whatsNew = "whats-new", permissions, privacy, information, screenshots, dependencies
    case versionHistory = "version-history", compatibility, publisher, support, configure
}
enum ProductHubCollection: String, CaseIterable, Codable, Hashable {
    case featured, modules, tools, functions, plugins, connections, widgets, installed, updates, comingSoon = "coming-soon", developer
}
enum ProductHubRoute: Hashable {
    case collection(ProductHubCollection)
    case category(String)
    case publisher(String)
    case search(String?)
    case module(String, ModuleDetailSection)
    /// GUBIC games hub (feature-flagged).
    case gubic
    static let featured = Self.collection(.featured)
}

enum AccountSettingsRoute: String, CaseIterable, Codable, Hashable {
    case root, personalInformation = "personal-information", username, email, password, sessions, deleteAccount = "delete-account"
}
enum AppearanceSettingsRoute: String, CaseIterable, Codable, Hashable {
    case root, theme, darkStyle = "dark-style", accent, typography, fontFamily = "font-family", textSize = "text-size"
    /// Custom navigation: which destinations sit in the bottom tab bar.
    case tabBar = "tab-bar"
    /// Engagement & Swipes: post action row and post swipe actions.
    case engagement
    /// Post & Media presentation: feed card density, media framing, and composer quick-actions.
    case postPresentation = "post-presentation"
    case appIcon = "app-icon", density, motion, haptics, contrastTransparency = "contrast-transparency"
    case iconStyle = "icon-style", interfaceShape = "interface-shape", moduleBranding = "module-branding"
    case preview
}
enum NotificationSettingsRoute: String, CaseIterable, Codable, Hashable { case root, push, social, modules, quietHours = "quiet-hours" }
enum PrivacySettingsRoute: String, CaseIterable, Codable, Hashable { case root, privacy, security, glassPrivacy = "glass-privacy", blocked, appLock = "app-lock", biometrics }
enum DataSettingsRoute: String, CaseIterable, Codable, Hashable { case root, storage, packages = "storage-downloads", cache, downloads, backup, export }
enum AccessibilitySettingsRoute: String, CaseIterable, Codable, Hashable { case root, text, contrast, motion }
enum FeatureSettingsRoute: String, CaseIterable, Codable, Hashable { case root, enabled, experimental }
enum UpdateSettingsRoute: String, CaseIterable, Codable, Hashable { case root, channel, stable, unstable, versionLock = "version-lock" }
enum DeveloperSettingsRoute: String, CaseIterable, Codable, Hashable {
    case root, runtime, modules, network, featureFlags = "feature-flags", environment, components, diagnostics, intelligence
    case dimon
    case nodus, nodusChat = "nodus-chat", nodusKnowledge = "nodus-knowledge"
    case nodusMemory = "nodus-memory", nodusLearning = "nodus-learning"
    case nodusModel = "nodus-model", nodusSearch = "nodus-search"
}
enum AboutSettingsRoute: String, CaseIterable, Codable, Hashable { case root, version, licenses, privacy, terms }
enum IntelligenceSettingsRoute: String, CaseIterable, Codable, Hashable { case root, models, knowledge, privacy, tools, missions }
enum PersonalisationSettingsRoute: String, CaseIterable, Codable, Hashable {
    case root, recommendations, stories, captions
}
enum ConnectorsSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum IntegrationsSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum MonetisationSettingsRoute: String, CaseIterable, Codable, Hashable { case root, plans, payouts, invoices, dashboard }
/// Modula Premium (gated by `PremiumFeatureFlags`, off in Release).
enum PremiumSettingsRoute: String, CaseIterable, Codable, Hashable {
    case root, badge, compare, intro
    case dashboard, features, manage, studio, storage, visitors, creator, possibilities
    case purchase, welcome, profile, settings, upsell
}
enum ChatsSettingsRoute: String, CaseIterable, Codable, Hashable {
    case root, composer, previews, privacy
}
enum AudioSettingsRoute: String, CaseIterable, Codable, Hashable {
    case root, playback, voice, haptics
}
enum LanguageSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum MediaSettingsRoute: String, CaseIterable, Codable, Hashable { case root, video, images, downloads }
enum FeedSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum BatterySettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum SafetySettingsRoute: String, CaseIterable, Codable, Hashable { case root, reporting, muted, sensitive }
enum CameraSettingsRoute: String, CaseIterable, Codable, Hashable { case root, capture, permissions }
enum GesturesSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum FinderSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum SharingSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum LocationSettingsRoute: String, CaseIterable, Codable, Hashable { case root, map }
enum WidgetsSettingsRoute: String, CaseIterable, Codable, Hashable { case root, gallery }
enum LabsSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum PhotosSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum NetworkSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum DigestsSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum HelpSettingsRoute: String, CaseIterable, Codable, Hashable { case root, guides, contact, status }
enum WhatsNewSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
/// Settings › Migration (Atlas v5.0 extension M-01). MX-00 "Explain" only: overview, My
/// GreenField Node, Data Portability, Identity & Recovery, Help. No transfer routes exist.
enum MigrationSettingsRoute: String, CaseIterable, Codable, Hashable { case root, node, data, identity, help }
enum CreatorSettingsRoute: String, CaseIterable, Codable, Hashable { case root, studio, insights }
enum FocusSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum PasskeysSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum TranslateSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum QRCodeSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum FamilySettingsRoute: String, CaseIterable, Codable, Hashable { case root, teenSettings = "teen-settings", linkTeen = "link-teen", dashboard, limits }
enum TimeUnitsSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum KeyboardSettingsRoute: String, CaseIterable, Codable, Hashable { case root }
enum ModuleSettingsSection: String, CaseIterable, Codable, Hashable { case general, permissions, data, updates, diagnostics, about }
enum ModuleSettingsRoute: Hashable {
    case root, installed, updates, autoUpdates, permissions, extensions
    case module(String, ModuleSettingsSection)
}
enum SettingsRoute: Hashable {
    case root
    case account(AccountSettingsRoute)
    case appearance(AppearanceSettingsRoute)
    case personalisation(PersonalisationSettingsRoute)
    case intelligence(IntelligenceSettingsRoute)
    case chats(ChatsSettingsRoute)
    case moliboo
    case verification
    case premium(PremiumSettingsRoute)
    case audio(AudioSettingsRoute)
    case language(LanguageSettingsRoute)
    case media(MediaSettingsRoute)
    case feed(FeedSettingsRoute)
    case battery(BatterySettingsRoute)
    case safety(SafetySettingsRoute)
    case camera(CameraSettingsRoute)
    case gestures(GesturesSettingsRoute)
    case finder(FinderSettingsRoute)
    case sharing(SharingSettingsRoute)
    case location(LocationSettingsRoute)
    case widgets(WidgetsSettingsRoute)
    case labs(LabsSettingsRoute)
    case photos(PhotosSettingsRoute)
    case network(NetworkSettingsRoute)
    case digests(DigestsSettingsRoute)
    case help(HelpSettingsRoute)
    case whatsNew(WhatsNewSettingsRoute)
    case migration(MigrationSettingsRoute)
    case creator(CreatorSettingsRoute)
    case focus(FocusSettingsRoute)
    case passkeys(PasskeysSettingsRoute)
    case translate(TranslateSettingsRoute)
    case qrCode(QRCodeSettingsRoute)
    case family(FamilySettingsRoute)
    case timeUnits(TimeUnitsSettingsRoute)
    case keyboard(KeyboardSettingsRoute)
    case connectors(ConnectorsSettingsRoute)
    case integrations(IntegrationsSettingsRoute)
    case monetisation(MonetisationSettingsRoute)
    case notifications(NotificationSettingsRoute)
    case privacy(PrivacySettingsRoute)
    case modules(ModuleSettingsRoute)
    case dataStorage(DataSettingsRoute)
    case accessibility(AccessibilitySettingsRoute)
    case features(FeatureSettingsRoute)
    case updates(UpdateSettingsRoute)
    case developer(DeveloperSettingsRoute)
    case about(AboutSettingsRoute)
}
enum MessagesRoute: Hashable {
    case inbox
    case requests
    /// Saved messages across chats (`savedMessages` capability).
    case saved
    case inMail(InMailRoute)
    case new
    case conversation(String)
    /// 1:1 chat with a person (handle or profile id): opens the existing conversation, else a starter
    /// addressed to them. Never the inbox.
    case direct(String)
    /// Phone-style Calls: Favourites / Recents / Contacts / Keypad (gated on the calls capability).
    case calls
}
enum InMailRoute: Hashable {
    case inbox, compose, thread(String)
    /// Folder management (list system + custom folders, create/rename/delete).
    case folders
    /// Mail Preferences (digests, notifications, push, quiet hours, display).
    case preferences
    /// Inbox list locked to one folder (e.g. Sent from the dock, Spam from More).
    case folder(InMailFolderFilter)
}
enum StoriesRoute: Hashable { case root, create, story(String) }
enum ReelsRoute: Hashable { case feed, reel(String) }
enum DeveloperRoute: String, CaseIterable, Codable, Hashable { case components, appearance, modules, runtime, bridge, diagnostics, studio, callScreens = "call-screens" }
enum SearchRoute: Hashable { case root(String?), section(SearchSection, String?) }
enum SavedRoute: Hashable { case root, posts, modules, links }
enum CollectionsRoute: Hashable { case root, collection(String) }
enum DraftsRoute: Hashable { case root, posts, inMail, stories }

enum FeedsRoute: Hashable { case list, feed(String) }

enum StarterPackRoute: Hashable { case list, detail(String), create }
enum AudioRoomsRoute: Hashable { case list, room(String) }

enum AppRoute: Hashable {
    case boot
    case auth(AuthRoute)
    /// Home, carrying the selected feed's id (`following`, `for-you`,
    /// `modules`, `video`, `discover`, `week-summary`, …) — the segments
    /// ARE the feeds, so the route carries a feed id, not a mode. The three
    /// Home modes are feeds whose ids are the `HomeMode` raw values, so old
    /// deep links (`/home/for-you`) keep working unchanged. A custom feed
    /// travels as its UUID.
    case home(String)
    case discover(DiscoverRoute)
    case search(SearchRoute)
    /// P10 — hashtag timeline. The tag is stored raw (no '#'); the canonical path
    /// carries it as `?q=` so unicode tags survive the ASCII-only path validation.
    case hashtag(String)
    /// P10 — curated topic-feed detail. The slug is the server topic-feed slug
    /// (e.g. "stem"); the canonical path is `/topics/<slug>`.
    case topicFeed(String)
    case post(String, PostSection)
    case compose(ComposeRoute)
    case activity(ActivityMode)
    case notification(String?)
    case profile(String, ProfileSection)
    case me(ProfileSection)
    case productHub(ProductHubRoute)
    case module(String, localPath: String?)
    case settings(SettingsRoute)
    case messages(MessagesRoute)
    case stories(StoriesRoute)
    case reels(ReelsRoute)
    case developer(DeveloperRoute)
    /// Transient Command Center surface — not a sixth root tab.
    case command
    case saved(SavedRoute)
    case collections(CollectionsRoute)
    case drafts(DraftsRoute)
    /// Community surfaces. Kept outside the five root tabs and opened from product navigation.
    case community(CommunityRoute)
    case channel(ChannelRoute)
    /// Board: the widget console (t240u).
    case board
    /// Creator Studio home: create, reply, analytics, earnings.
    case creatorStudio
    case feeds(FeedsRoute)
    /// P11 Starter Packs (FEATURES.md §12): list, one pack, create.
    case starterPack(StarterPackRoute)
    /// Live audio rooms (P5): list / one room.
    case audioRooms(AudioRoomsRoute)

    var tab: AppTab? {
        switch self {
        case .home: .home
        case .discover, .search, .hashtag, .topicFeed: .discover
        case .feeds, .audioRooms, .starterPack: .discover
        case .productHub, .module: .modules
        case .activity, .notification: .activity
        case .profile, .me, .saved, .collections, .drafts, .creatorStudio: .profile
        default: nil
        }
    }
}

enum RouteRegistry {
    static let globalTabs = AppTab.barCandidates
    static func canonicalPath(for route: AppRoute) -> String { RouteSerializer.serialize(route) }
    static func parse(_ value: String) -> AppRoute? { RouteParser.parse(value) }
}

enum RouteParser {
    static func parse(_ value: String) -> AppRoute? {
        guard let normalized = normalize(value) else { return nil }
        let p = normalized.parts
        let q = normalized.query
        if p.isEmpty { return .boot }
        switch p[0] {
        case "auth":
            guard p.count <= 2 else { return nil }
            if p.count == 1 { return .auth(.root) }
            return AuthRoute(rawValue: p[1]).map(AppRoute.auth)
        case "home":
            guard p.count <= 2 else { return nil }
            if p.count == 1 { return .home("following") }
            // Built-in slugs or a custom feed's UUID only: accepting any
            // segment made /home/unknown a real screen instead of a
            // rejected deep link.
            guard ModulaFeed.builtInIDs.contains(p[1]) || UUID(uuidString: p[1]) != nil else { return nil }
            return .home(p[1])
        case "discover":
            guard p.count <= 2 else { return nil }
            if p.count == 1 { return .discover(.trending) }
            return DiscoverRoute(rawValue: p[1]).map(AppRoute.discover)
        case "search":
            guard p.count <= 2 else { return nil }
            let query = q["q"]
            if p.count == 1 { return .search(.root(query)) }
            guard let section = SearchSection(rawValue: p[1]) else { return nil }
            return .search(.section(section, query))
        case "hashtag":
            // P10 — canonical form is "/hashtag?q=<tag>" (see the serializer).
            guard p.count == 1, let tag = q["q"], HashtagTag.isValid(tag) else { return nil }
            return .hashtag(HashtagTag.normalized(tag))
        case "topics":
            // P10 — curated topic-feed detail, canonical form "/topics/<slug>".
            guard p.count == 2, validID(p[1]) else { return nil }
            return .topicFeed(p[1])
        case "post":
            guard p.count == 2 || p.count == 3, validID(p[1]) else { return nil }
            let section = p.count == 2 ? PostSection.root : PostSection(rawValue: p[2])
            return section.map { .post(p[1], $0) }
        case "compose":
            guard p.count == 2, let route = ComposeRoute(rawValue: p[1]) else { return nil }
            return .compose(route)
        case "activity":
            guard p.count <= 2 else { return nil }
            if p.count == 1 { return .activity(.all) }
            return ActivityMode(rawValue: p[1]).map(AppRoute.activity)
        case "notifications":
            guard p.count <= 2, p.count == 1 || validID(p[1]) else { return nil }
            return .notification(p.count == 2 ? p[1] : nil)
        case "profile":
            guard p.count == 2 || p.count == 3, validID(p[1]) else { return nil }
            let section = p.count == 2 ? ProfileSection.overview : ProfileSection(rawValue: p[2])
            return section.map { .profile(p[1], $0) }
        case "me":
            guard p.count <= 2 else { return nil }
            if p.count == 1 { return .me(.overview) }
            return ProfileSection(rawValue: p[1]).map(AppRoute.me)
        case "product-hub": return parseProductHub(p, query: q)
        case "module":
            guard p.count >= 2, validID(p[1]), p.dropFirst(2).allSatisfy(validSegment) else { return nil }
            let local = p.count > 2 ? "/" + p.dropFirst(2).joined(separator: "/") : nil
            return .module(p[1], localPath: local)
        case "settings": return parseSettings(p)
        case "messages": return parseMessages(p)
        case "stories":
            guard p.count <= 2 else { return nil }
            if p.count == 1 { return .stories(.root) }
            if p[1] == "create" { return .stories(.create) }
            return validID(p[1]) ? .stories(.story(p[1])) : nil
        case "reels":
            guard p.count <= 2 else { return nil }
            if p.count == 1 { return .reels(.feed) }
            return validID(p[1]) ? .reels(.reel(p[1])) : nil
        case "developer":
            guard p.count == 2, let route = DeveloperRoute(rawValue: p[1]) else { return nil }
            return .developer(route)
        case "command":
            guard p.count == 1 else { return nil }
            return .command
        case "board":
            return p.count == 1 ? .board : nil
        case "creator-studio":
            return p.count == 1 ? .creatorStudio : nil
        case "feeds":
            guard p.count <= 2 else { return nil }
            if p.count == 1 { return .feeds(.list) }
            return validID(p[1]) ? .feeds(.feed(p[1])) : nil
        case "starter-packs":
            guard p.count <= 2 else { return nil }
            if p.count == 1 { return .starterPack(.list) }
            if p[1] == "create" { return .starterPack(.create) }
            return validID(p[1]) ? .starterPack(.detail(p[1])) : nil
        case "audio-rooms":
            guard p.count <= 2 else { return nil }
            if p.count == 1 { return .audioRooms(.list) }
            return validID(p[1]) ? .audioRooms(.room(p[1])) : nil
        case "saved":
            guard p.count <= 2 else { return nil }
            if p.count == 1 { return .saved(.root) }
            switch p[1] {
            case "posts": return .saved(.posts)
            case "modules": return .saved(.modules)
            case "links": return .saved(.links)
            default: return nil
            }
        case "collections":
            guard p.count <= 2 else { return nil }
            if p.count == 1 { return .collections(.root) }
            return validID(p[1]) ? .collections(.collection(p[1])) : nil
        case "drafts":
            guard p.count <= 2 else { return nil }
            if p.count == 1 { return .drafts(.root) }
            switch p[1] {
            case "posts": return .drafts(.posts)
            case "in-mail": return .drafts(.inMail)
            case "stories": return .drafts(.stories)
            default: return nil
            }
        case "community":
            guard p.count <= 2 else { return nil }
            if p.count == 1 { return .community(.hub) }
            return CommunityRoute(rawValue: p[1]).map(AppRoute.community)
        case "channels":
            guard p.count <= 2 else { return nil }
            if p.count == 1 { return .channel(.list) }
            if p[1] == "create" { return .channel(.create) }
            guard validID(p[1]) else { return nil }
            return .channel(.channel(p[1]))
        case "sign-in":
            return p.count == 1 ? .auth(.login) : nil
        case "builders":
            // Server seed / web shape; the real native screen is the
            // builders community, never a marketing page in a browser.
            return p.count == 1 ? .community(.builders) : nil
        case "products":
            guard p.count == 2 else { return nil }
            switch p[1] {
            case "gubic": return .productHub(.gubic)
            case "moliboo": return .settings(.moliboo)
            case "vault-notes": return .productHub(.module("digital.modula.vault-notes", .overview))
            default: return nil
            }
        default: return nil
        }
    }

    private static func parseMessages(_ p: [String]) -> AppRoute? {
        if p.count == 1 { return .messages(.inbox) }
        switch p[1] {
        case "inbox":
            guard p.count == 2 else { return nil }
            return .messages(.inbox)
        case "requests":
            guard p.count == 2 else { return nil }
            return .messages(.requests)
        case "saved":
            guard p.count == 2 else { return nil }
            return .messages(.saved)
        case "calls":
            guard p.count == 2 else { return nil }
            return .messages(.calls)
        case "new":
            guard p.count == 2 else { return nil }
            return .messages(.new)
        case "to":
            guard p.count == 3, validID(p[2]) else { return nil }
            return .messages(.direct(p[2]))
        case "in-mail":
            if p.count == 2 { return .messages(.inMail(.inbox)) }
            if p.count == 4, p[2] == "folder", let folder = InMailFolderFilter(queryValue: p[3]) {
                return .messages(.inMail(.folder(folder)))
            }
            guard p.count == 3 else { return nil }
            if p[2] == "new" { return .messages(.inMail(.compose)) }
            if p[2] == "folders" { return .messages(.inMail(.folders)) }
            if p[2] == "preferences" { return .messages(.inMail(.preferences)) }
            return validID(p[2]) ? .messages(.inMail(.thread(p[2]))) : nil
        default:
            guard p.count == 2, validID(p[1]) else { return nil }
            return .messages(.conversation(p[1]))
        }
    }

    private static func parseProductHub(_ p: [String], query: [String: String]) -> AppRoute? {
        if p.count == 1 { return .productHub(.featured) }
        if p[1] == "category", p.count == 3, validID(p[2]) { return .productHub(.category(p[2])) }
        if p[1] == "publisher", p.count == 3, validID(p[2]) { return .productHub(.publisher(p[2])) }
        if p[1] == "search", p.count == 2 { return .productHub(.search(query["q"])) }
        if p[1] == "gubic", p.count == 2 { return .productHub(.gubic) }
        if p[1] == "module", p.count == 3 || p.count == 4, validID(p[2]) {
            let section = p.count == 3 ? ModuleDetailSection.overview : ModuleDetailSection(rawValue: p[3])
            return section.map { .productHub(.module(p[2], $0)) }
        }
        guard p.count == 2, let collection = ProductHubCollection(rawValue: p[1]) else { return nil }
        return .productHub(.collection(collection))
    }

    private static func parseSettings(_ p: [String]) -> AppRoute? {
        if p.count == 1 { return .settings(.root) }
        // Mail templates emit these two shapes; both have real screens.
        if p == ["settings", "security"] { return .settings(.privacy(.security)) }
        if p == ["settings", "account", "modula-mail"] { return .messages(.inMail(.preferences)) }
        let tail = p.count > 2 ? p[2] : "root"
        switch p[1] {
        case "account": return AccountSettingsRoute(rawValue: tail).map { .settings(.account($0)) }
        case "appearance":
            if p.count == 4, p[2] == "typography" { return AppearanceSettingsRoute(rawValue: p[3]).map { .settings(.appearance($0)) } }
            return AppearanceSettingsRoute(rawValue: tail).map { .settings(.appearance($0)) }
        case "notifications": return NotificationSettingsRoute(rawValue: tail).map { .settings(.notifications($0)) }
        case "privacy-security": return PrivacySettingsRoute(rawValue: tail).map { .settings(.privacy($0)) }
        case "modules":
            if p.count == 2 { return .settings(.modules(.root)) }
            if p.count == 3 {
                switch p[2] {
                case "installed": return .settings(.modules(.installed))
                case "updates": return .settings(.modules(.updates))
                case "auto-updates": return .settings(.modules(.autoUpdates))
                case "permissions": return .settings(.modules(.permissions))
                case "extensions": return .settings(.modules(.extensions))
                default: return validID(p[2]) ? .settings(.modules(.module(p[2], .general))) : nil
                }
            }
            guard p.count == 4, validID(p[2]), let section = ModuleSettingsSection(rawValue: p[3]) else { return nil }
            return .settings(.modules(.module(p[2], section)))
        case "data-storage": return DataSettingsRoute(rawValue: tail).map { .settings(.dataStorage($0)) }
        case "accessibility": return AccessibilitySettingsRoute(rawValue: tail).map { .settings(.accessibility($0)) }
        case "features": return FeatureSettingsRoute(rawValue: tail).map { .settings(.features($0)) }
        case "updates":
            guard p.count <= 4 else { return nil }
            if p.count == 4, p[2] == "channel" { return UpdateSettingsRoute(rawValue: p[3]).map { .settings(.updates($0)) } }
            return UpdateSettingsRoute(rawValue: tail).map { .settings(.updates($0)) }
        case "developer": return DeveloperSettingsRoute(rawValue: tail).map { .settings(.developer($0)) }
        case "about": return AboutSettingsRoute(rawValue: tail).map { .settings(.about($0)) }
        case "intelligence": return IntelligenceSettingsRoute(rawValue: tail).map { .settings(.intelligence($0)) }
        case "personalisation": return PersonalisationSettingsRoute(rawValue: tail).map { .settings(.personalisation($0)) }
        case "connectors": return ConnectorsSettingsRoute(rawValue: tail).map { .settings(.connectors($0)) }
        case "integrations": return IntegrationsSettingsRoute(rawValue: tail).map { .settings(.integrations($0)) }
        case "monetisation": return MonetisationSettingsRoute(rawValue: tail).map { .settings(.monetisation($0)) }
        case "moliboo": return .settings(.moliboo)
        case "verification": return .settings(.verification)
        case "premium": return PremiumSettingsRoute(rawValue: tail).map { .settings(.premium($0)) }
        case "chats": return ChatsSettingsRoute(rawValue: tail).map { .settings(.chats($0)) }
        case "audio": return AudioSettingsRoute(rawValue: tail).map { .settings(.audio($0)) }
        case "language": return LanguageSettingsRoute(rawValue: tail).map { .settings(.language($0)) }
        case "media": return MediaSettingsRoute(rawValue: tail).map { .settings(.media($0)) }
        case "feed": return FeedSettingsRoute(rawValue: tail).map { .settings(.feed($0)) }
        case "battery": return BatterySettingsRoute(rawValue: tail).map { .settings(.battery($0)) }
        case "safety": return SafetySettingsRoute(rawValue: tail).map { .settings(.safety($0)) }
        case "camera": return CameraSettingsRoute(rawValue: tail).map { .settings(.camera($0)) }
        case "gestures": return GesturesSettingsRoute(rawValue: tail).map { .settings(.gestures($0)) }
        case "finder": return FinderSettingsRoute(rawValue: tail).map { .settings(.finder($0)) }
        case "sharing": return SharingSettingsRoute(rawValue: tail).map { .settings(.sharing($0)) }
        case "location": return LocationSettingsRoute(rawValue: tail).map { .settings(.location($0)) }
        case "widgets": return WidgetsSettingsRoute(rawValue: tail).map { .settings(.widgets($0)) }
        case "labs": return LabsSettingsRoute(rawValue: tail).map { .settings(.labs($0)) }
        case "photos": return PhotosSettingsRoute(rawValue: tail).map { .settings(.photos($0)) }
        case "network": return NetworkSettingsRoute(rawValue: tail).map { .settings(.network($0)) }
        case "digests": return DigestsSettingsRoute(rawValue: tail).map { .settings(.digests($0)) }
        case "help": return HelpSettingsRoute(rawValue: tail).map { .settings(.help($0)) }
        case "whats-new": return WhatsNewSettingsRoute(rawValue: tail).map { .settings(.whatsNew($0)) }
        case "migration": return MigrationSettingsRoute(rawValue: tail).map { .settings(.migration($0)) }
        case "creator": return CreatorSettingsRoute(rawValue: tail).map { .settings(.creator($0)) }
        case "focus": return FocusSettingsRoute(rawValue: tail).map { .settings(.focus($0)) }
        case "passkeys": return PasskeysSettingsRoute(rawValue: tail).map { .settings(.passkeys($0)) }
        case "translate": return TranslateSettingsRoute(rawValue: tail).map { .settings(.translate($0)) }
        case "qr-code": return QRCodeSettingsRoute(rawValue: tail).map { .settings(.qrCode($0)) }
        case "family": return FamilySettingsRoute(rawValue: tail).map { .settings(.family($0)) }
        case "time-units": return TimeUnitsSettingsRoute(rawValue: tail).map { .settings(.timeUnits($0)) }
        case "keyboard": return KeyboardSettingsRoute(rawValue: tail).map { .settings(.keyboard($0)) }
        default: return nil
        }
    }

    private static func normalize(_ value: String) -> (parts: [String], query: [String: String])? {
        guard !value.isEmpty, value.count <= 2_048 else { return nil }
        let unsafe = value.lowercased()
        guard !unsafe.contains("/../"), !unsafe.hasSuffix("/.."), !unsafe.contains("%2f"), !unsafe.contains("%5c"), !unsafe.contains("%2e%2e") else { return nil }
        let components: URLComponents?
        if value.contains("://") {
            guard let url = URLComponents(string: value), let scheme = url.scheme?.lowercased() else { return nil }
            if scheme == "https" || scheme == "http" {
                // Exact app hosts only, and no userinfo or port tricks:
                // a lookalike, an API host, or modula.digital@evil.example
                // is never a native route. http routes natively without
                // any network load, so it is never downgraded to a page.
                guard let host = url.host?.lowercased(), ModulaIncomingLink.hosts.contains(host),
                      url.user == nil, url.password == nil, url.port == nil else { return nil }
                components = url
            } else if scheme == "modula" {
                guard url.user == nil, url.password == nil, url.port == nil else { return nil }
                var rebuilt = URLComponents()
                rebuilt.path = (url.host.map { "/" + $0 } ?? "") + url.path
                rebuilt.queryItems = url.queryItems
                components = rebuilt
            } else { return nil }
        } else { components = URLComponents(string: value.hasPrefix("/") ? value : "/" + value) }
        guard let components else { return nil }
        guard !components.percentEncodedPath.contains("//") else { return nil }
        var parts = components.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        // The server and older native builds emit /@handle; the canonical
        // builder emits /profile/<handle>. Both land on the same identity.
        if let first = parts.first, first.hasPrefix("@"), first.count > 1 {
            parts = ["profile", String(first.dropFirst())] + Array(parts.dropFirst())
        }
        var query: [String: String] = [:]
        // Web app hash routes (app.modula.digital/#post/<id> and friends):
        // translated to the canonical parts, then validated by the same
        // parser. Shapes with no native screen (a community by id) stay
        // unparsed and become the honest unavailable state.
        if parts.isEmpty, let fragment = components.fragment, !fragment.isEmpty {
            let f = fragment.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            switch f.first {
            case "post", "reels", "stories", "feeds", "channels", "profile", "settings", "messages", "search", "discover", "home", "notifications", "activity":
                parts = f
            case "identity" where f.count >= 2: parts = ["profile"] + Array(f.dropFirst())
            case "chats": parts = f.count >= 2 ? ["messages", f[1]] : ["messages", "inbox"]
            case "packs": parts = ["starter-packs"] + Array(f.dropFirst())
            case "in-mail": parts = ["messages", "in-mail"] + Array(f.dropFirst())
            case "hashtag" where f.count == 2:
                parts = ["hashtag"]; query["q"] = f[1]
            case "communities" where f.count == 1: parts = ["community"]
            default: return nil
            }
        }
        guard parts.allSatisfy(validSegment) else { return nil }
        for item in components.queryItems ?? [] where item.name == "q" {
            if let value = item.value, value.count <= 256 { query[item.name] = value }
        }
        return (parts, query)
    }

    static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 160 && value != "." && value != ".." &&
        value.range(of: "^[A-Za-z0-9._:-]+$", options: .regularExpression) != nil
    }
    private static func validSegment(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 160 && value != "." && value != ".." &&
        value.range(of: "^[A-Za-z0-9._~:-]+$", options: .regularExpression) != nil
    }
}

// MARK: - One classification for every link that reaches the app

/// What a tapped or incoming URL is. This is the single decision behind
/// DMs, posts, comments, bios, notifications, search, QR, the in-app
/// browser, custom-scheme opens and Universal Links, so no surface can
/// quietly send a modula address to Safari or a web view.
///
/// - `route`: a real native screen (the API still gates private, deleted
///   or missing content on that screen; a link never grants access).
/// - `unavailable`: a modula address with no native screen (marketing
///   pages, /n/<number> with no resolver, live streams with no route,
///   unknown shapes). Shown as an honest in-app state, never a browser.
/// - `reserved`: flows that already own their handling and must not be
///   reinterpreted here -- password reset and email verification (their
///   existing flow, never logged or stored by the router), OAuth, the
///   Stripe return, mini-app cards and internal placeholders.
/// - `external`: everything else, including the API host and lookalikes.
enum ModulaIncomingLink: Equatable {
    case route(AppRoute)
    case unavailable
    case reserved
    case external

    static let hosts: Set<String> = ["modula.digital", "app.modula.digital"]
    private static let reservedWebPaths: Set<String> = ["reset-password", "verify-email", "oauth"]
    private static let reservedSchemeHosts: Set<String> = [
        "stripe-redirect", "oauth", "miniapp", "comment-media", "avatar", "local-export",
    ]

    static func classify(_ url: URL) -> ModulaIncomingLink {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "modula" {
            if let host = url.host?.lowercased(), reservedSchemeHosts.contains(host) { return .reserved }
            return RouteParser.parse(url.absoluteString).map(ModulaIncomingLink.route) ?? .unavailable
        }
        guard scheme == "https" || scheme == "http",
              let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil else { return .external }
        // The one API-host address the server hands people to share. Every
        // other api.modula.digital URL (including tokenised reads) stays
        // external to this router and keeps its existing flow.
        if host == "api.modula.digital" {
            let p = url.path.split(separator: "/").map(String.init)
            if p.count == 3, p[0] == "v1", p[1] == "starter-packs", RouteParser.validID(p[2]) {
                return .route(.starterPack(.detail(p[2])))
            }
            return .external
        }
        guard hosts.contains(host) else { return .external }
        if let first = url.path.split(separator: "/").first, reservedWebPaths.contains(String(first).lowercased()) {
            return .reserved
        }
        return RouteParser.parse(url.absoluteString).map(ModulaIncomingLink.route) ?? .unavailable
    }

    /// True only for a link a browser may load or speculatively fetch.
    static func isExternalWeb(_ url: URL) -> Bool {
        classify(url) == .external && ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }
}

enum RouteSerializer {
    static func serialize(_ route: AppRoute) -> String {
        switch route {
        case .boot: "/"
        case .auth(let r): path("auth", r.rawValue == "root" ? nil : r.rawValue)
        case .home(let feedID): path("home", feedID)
        case .discover(let route): path("discover", route.rawValue)
        case .search(let route):
            switch route { case .root(let q): queryPath("/search", q); case .section(let section, let q): queryPath("/search/\(section.rawValue)", q) }
        case .hashtag(let tag): queryPath("/hashtag", HashtagTag.normalized(tag))
        case .topicFeed(let slug): path("topics", slug)
        case .post(let id, let section): path("post", id, section == .root ? nil : section.rawValue)
        case .compose(let route): path("compose", route.rawValue)
        case .activity(let mode): path("activity", mode.rawValue)
        case .notification(let id): path("notifications", id)
        case .profile(let id, let section): path("profile", id, section.rawValue)
        case .me(let section): path("me", section == .overview ? nil : section.rawValue)
        case .productHub(let route): productHub(route)
        case .module(let id, let local): "/module/\(id)\(local ?? "")"
        case .settings(let route): settings(route)
        case .messages(let route):
            switch route {
            case .inbox: "/messages/inbox"
            case .requests: "/messages/requests"
            case .saved: "/messages/saved"
            case .calls: "/messages/calls"
            case .new: "/messages/new"
            case .conversation(let id): "/messages/\(id)"
            case .direct(let person): "/messages/to/\(person)"
            case .inMail(let mail):
                switch mail {
                case .inbox: "/messages/in-mail"
                case .compose: "/messages/in-mail/new"
                case .thread(let id): "/messages/in-mail/\(id)"
                case .folders: "/messages/in-mail/folders"
                case .preferences: "/messages/in-mail/preferences"
                case .folder(let filter): "/messages/in-mail/folder/\(filter.queryValue)"
                }
            }
        case .stories(let route):
            switch route {
            case .root: "/stories"
            case .create: "/stories/create"
            case .story(let id): "/stories/\(id)"
            }
        case .reels(let route):
            switch route {
            case .feed: "/reels"
            case .reel(let id): "/reels/\(id)"
            }
        case .developer(let route): path("developer", route.rawValue)
        case .command: "/command"
        case .saved(let route):
            switch route {
            case .root: "/saved"
            case .posts: "/saved/posts"
            case .modules: "/saved/modules"
            case .links: "/saved/links"
            }
        case .collections(let route):
            switch route {
            case .root: "/collections"
            case .collection(let id): "/collections/\(id)"
            }
        case .board: "/board"
        case .creatorStudio: "/creator-studio"
        case .feeds(let route):
            switch route { case .list: "/feeds"; case .feed(let id): "/feeds/\(id)" }
        case .starterPack(let route):
            switch route { case .list: "/starter-packs"; case .create: "/starter-packs/create"; case .detail(let id): "/starter-packs/\(id)" }
        case .audioRooms(let route):
            switch route { case .list: "/audio-rooms"; case .room(let id): "/audio-rooms/\(id)" }
        case .drafts(let route):
            switch route {
            case .root: "/drafts"
            case .posts: "/drafts/posts"
            case .inMail: "/drafts/in-mail"
            case .stories: "/drafts/stories"
            }
        case .community(let route):
            route == .hub ? "/community" : path("community", route.rawValue)
        case .channel(let route):
            switch route {
            case .list: "/channels"
            case .create: "/channels/create"
            case .channel(let id): "/channels/\(id)"
            }
        }
    }
    private static func productHub(_ route: ProductHubRoute) -> String {
        switch route {
        case .collection(let section): path("product-hub", section.rawValue)
        case .category(let id): path("product-hub", "category", id)
        case .publisher(let id): path("product-hub", "publisher", id)
        case .search(let q): queryPath("/product-hub/search", q)
        case .module(let id, let section): path("product-hub", "module", id, section == .overview ? nil : section.rawValue)
        case .gubic: path("product-hub", "gubic")
        }
    }
    private static func settings(_ route: SettingsRoute) -> String {
        switch route {
        case .root: "/settings"
        case .account(let r): setting("account", r.rawValue)
        case .appearance(let r):
            if r == .fontFamily || r == .textSize { path("settings", "appearance", "typography", r.rawValue) }
            else { setting("appearance", r.rawValue) }
        case .notifications(let r): setting("notifications", r.rawValue)
        case .privacy(let r): setting("privacy-security", r.rawValue)
        case .modules(let r):
            switch r {
            case .root: "/settings/modules"
            case .installed: "/settings/modules/installed"
            case .updates: "/settings/modules/updates"
            case .autoUpdates: "/settings/modules/auto-updates"
            case .permissions: "/settings/modules/permissions"
            case .extensions: "/settings/modules/extensions"
            case .module(let id, let section): path("settings", "modules", id, section == .general ? nil : section.rawValue)
            }
        case .dataStorage(let r): setting("data-storage", r.rawValue)
        case .accessibility(let r): setting("accessibility", r.rawValue)
        case .features(let r): setting("features", r.rawValue)
        case .updates(let r):
            if r == .stable || r == .unstable { path("settings", "updates", "channel", r.rawValue) }
            else { setting("updates", r.rawValue) }
        case .developer(let r): setting("developer", r.rawValue)
        case .about(let r): setting("about", r.rawValue)
        case .intelligence(let r): setting("intelligence", r.rawValue)
        case .personalisation(let r): setting("personalisation", r.rawValue)
        case .connectors(let r): setting("connectors", r.rawValue)
        case .integrations(let r): setting("integrations", r.rawValue)
        case .monetisation(let r): setting("monetisation", r.rawValue)
        case .moliboo: setting("moliboo", "root")
        case .verification: setting("verification", "root")
        case .premium(let r): setting("premium", r.rawValue)
        case .chats(let r): setting("chats", r.rawValue)
        case .audio(let r): setting("audio", r.rawValue)
        case .language(let r): setting("language", r.rawValue)
        case .media(let r): setting("media", r.rawValue)
        case .feed(let r): setting("feed", r.rawValue)
        case .battery(let r): setting("battery", r.rawValue)
        case .safety(let r): setting("safety", r.rawValue)
        case .camera(let r): setting("camera", r.rawValue)
        case .gestures(let r): setting("gestures", r.rawValue)
        case .finder(let r): setting("finder", r.rawValue)
        case .sharing(let r): setting("sharing", r.rawValue)
        case .location(let r): setting("location", r.rawValue)
        case .widgets(let r): setting("widgets", r.rawValue)
        case .labs(let r): setting("labs", r.rawValue)
        case .photos(let r): setting("photos", r.rawValue)
        case .network(let r): setting("network", r.rawValue)
        case .digests(let r): setting("digests", r.rawValue)
        case .help(let r): setting("help", r.rawValue)
        case .whatsNew(let r): setting("whats-new", r.rawValue)
        case .migration(let r): setting("migration", r.rawValue)
        case .creator(let r): setting("creator", r.rawValue)
        case .focus(let r): setting("focus", r.rawValue)
        case .passkeys(let r): setting("passkeys", r.rawValue)
        case .translate(let r): setting("translate", r.rawValue)
        case .qrCode(let r): setting("qr-code", r.rawValue)
        case .family(let r): setting("family", r.rawValue)
        case .timeUnits(let r): setting("time-units", r.rawValue)
        case .keyboard(let r): setting("keyboard", r.rawValue)
        }
    }
    private static func setting(_ root: String, _ raw: String) -> String { path("settings", root, raw == "root" ? nil : raw) }
    private static func queryPath(_ path: String, _ query: String?) -> String {
        guard let query, !query.isEmpty else { return path }
        var components = URLComponents(); components.path = path; components.queryItems = [URLQueryItem(name: "q", value: query)]
        return components.string ?? path
    }
    private static func path(_ values: String?...) -> String { "/" + values.compactMap { $0 }.joined(separator: "/") }
}

/// Future push payloads resolve here. N4C does not implement APNs.
enum NotificationRouteResolver {
    static func route(kind: String, identifier: String) -> AppRoute? {
        guard RouteParser.validID(identifier) else { return nil }
        switch kind.lowercased() {
        case "conversation", "message", "chat":
            return .messages(.conversation(identifier))
        case "in-mail", "inmail", "in_mail":
            return .messages(.inMail(.thread(identifier)))
        case "story":
            return .stories(.story(identifier))
        case "reel":
            return .reels(.reel(identifier))
        case "channel":
            return .channel(.channel(identifier))
        default:
            return nil
        }
    }
}
