import SwiftUI

// MARK: - Personalisation (unique — not Appearance shortcuts)

struct PersonalisationSettingsHost: View {
    let route: PersonalisationSettingsRoute
    @Environment(AppEnvironment.self) private var app
    @AppStorage("settings.personalisation.suggestedPeople") private var suggestedPeople = true
    @AppStorage("settings.personalisation.moduleSuggestions") private var moduleSuggestions = true
    @AppStorage("settings.personalisation.storyAutoAdvance") private var storyAutoAdvance = true
    @AppStorage("settings.personalisation.captionSize") private var captionSize = "standard"

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(
                    title: "Personalisation",
                    subtitle: "How Modula ranks and presents content for you — separate from theme, type, and Edge Picker.",
                    symbol: "slider.horizontal.3"
                )
                SettingsSceneGraphic(style: .constellation)
                SettingsGroup(title: "Destinations") {
                    VStack(spacing: 0) {
                        SettingsNavigationRow(
                            title: "Recommendations",
                            subtitle: "Suggested people and modules",
                            symbol: "sparkles"
                        ) { app.navigation.open(.settings(.personalisation(.recommendations))) }
                        SettingsDivider()
                        SettingsNavigationRow(
                            title: "Stories",
                            subtitle: "Auto-advance and viewing prefs",
                            symbol: "circle.dashed"
                        ) { app.navigation.open(.settings(.personalisation(.stories))) }
                        SettingsDivider()
                        SettingsNavigationRow(
                            title: "Captions",
                            subtitle: "Post caption density",
                            symbol: "text.alignleft"
                        ) { app.navigation.open(.settings(.personalisation(.captions))) }
                    }
                }
                SettingsAPIFootnote(text: "Saved on this device only. Theme and Edge Picker options are in Appearance.")
            }
            .navigationTitle("Personalisation")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("settings.personalisation")
        case .recommendations:
            SettingsScrollCanvas {
                SettingsGroup(title: "", subtitle: "Controls the suggested people and featured modules on Discover → Trending. Search and the People and Modules tabs aren’t affected.") {
                    SettingsToggleCard {
                        Toggle("Suggested people", isOn: $suggestedPeople).settingsAnchor("settings.personalisation.suggestedPeople")
                        Toggle("Suggested modules", isOn: $moduleSuggestions).settingsAnchor("settings.personalisation.moduleSuggestions")
                
                    }
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Recommendations")
            .navigationBarTitleDisplayMode(.inline)
        case .stories:
            SettingsScrollCanvas {
                SettingsGroup(title: "", subtitle: "Saved on this device.") {
                    SettingsToggleCard {
                        Toggle("Auto-advance stories", isOn: $storyAutoAdvance)
                
                    }
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Stories")
            .navigationBarTitleDisplayMode(.inline)
        case .captions:
            SettingsScrollCanvas {
                SettingsGroup(title: "Caption density", subtitle: "Changes post text size, line spacing and how much shows before “Show more”.") {
                    SettingsToggleCard {
                        Picker("Size", selection: $captionSize) {
                            Text("Compact").tag("compact")
                            Text("Standard").tag("standard")
                            Text("Comfortable").tag("comfortable")
                        }
                        .pickerStyle(.inline).settingsAnchor("settings.personalisation.captionSize")
                
                    }
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Captions")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Language / Media / Feed / Battery / Safety

struct LanguageSettingsHost: View {
    let route: LanguageSettingsRoute
    @Environment(AppEnvironment.self) private var app
    @Environment(\.openURL) private var openURL
    @AppStorage("settings.language.translationHints") private var translationHints = true

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(
                    title: "Language & Region",
                    subtitle: "Display language for Modula on this device.",
                    symbol: "globe"
                )
                // The in-app override was never applied anywhere. iOS already
                // offers a per-app language picker, so link to it instead.
                SettingsGroup(title: "App language", subtitle: "iOS keeps a separate language for each app. Tapping opens Modula in iOS Settings, where you pick it; Modula restarts in that language.") {
                    VStack(spacing: 0) {
                        SettingsNavigationRow(
                            title: "App Language",
                            subtitle: "\(currentLanguageName) · Change in iOS Settings",
                            symbol: "globe"
                        ) {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                }
                SettingsGroup(title: "Posts in other languages", subtitle: "When on, posts written in a language other than yours show a small “Translated from …” hint so you know what you’re reading.") {
                    SettingsToggleCard {
                        Toggle("Show translation hints", isOn: $translationHints).settingsAnchor("settings.language.translationHints")
                    }
                }
                SettingsGroup(title: "Region", subtitle: "Translation options and how times and measurements are shown on this device.") {
                    VStack(spacing: 0) {
                        SettingsNavigationRow(title: "Translate", subtitle: "Translation hints", symbol: "character.book.closed") {
                            app.navigation.open(.settings(.translate(.root)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Time & Units", subtitle: "Clocks and measurement", symbol: "clock") {
                            app.navigation.open(.settings(.timeUnits(.root)))
                        }
                    }
                }
                SettingsAPIFootnote(text: "Modula uses the language you choose for it in iOS Settings.")
            }
            .navigationTitle("Language")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("settings.language")
        }
    }

    private var currentLanguageName: String {
        let code = Bundle.main.preferredLocalizations.first ?? Locale.current.identifier
        return Locale.current.localizedString(forIdentifier: code) ?? code
    }
}

struct MediaSettingsHost: View {
    let route: MediaSettingsRoute
    @Environment(AppEnvironment.self) private var app
    @AppStorage("settings.media.videoQuality") private var videoQuality = "auto"
    @AppStorage("settings.media.muteStart") private var muteStart = true
    @AppStorage("modula.video.autoPiP") private var autoPiP = true
    @AppStorage("settings.media.highResUploads") private var highResUploads = true
    @AppStorage("settings.media.saveOriginals") private var saveOriginals = false

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(
                    title: "Media",
                    subtitle: "Playback and upload quality on this device.",
                    symbol: "photo.on.rectangle.angled"
                )
                MediaQualityGraphic(quality: videoQuality)
                LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                    SettingsFeatureTile(title: "Video", detail: "Quality & mute", symbol: "film", tint: app.appearance.liveAccent)
                    SettingsFeatureTile(title: "Images", detail: "Upload originals", symbol: "photo", tint: app.appearance.liveAccent)
                }
                SettingsGroup(title: "Open") {
                    VStack(spacing: 0) {
                        SettingsNavigationRow(title: "Video", subtitle: "Playback quality", symbol: "film") {
                            app.navigation.open(.settings(.media(.video)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Images", subtitle: "Upload preferences", symbol: "photo") {
                            app.navigation.open(.settings(.media(.images)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Downloads", subtitle: "Offline media", symbol: "arrow.down.circle") {
                            app.navigation.open(.settings(.media(.downloads)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Camera", subtitle: "Capture framing and save", symbol: "camera") {
                            app.navigation.open(.settings(.camera(.root)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Photos", subtitle: "Library access and saves", symbol: "photo.on.rectangle") {
                            app.navigation.open(.settings(.photos(.root)))
                        }
                    }
                }
                SettingsAPIFootnote(text: "Saved on this device.")
            }
            .navigationTitle("Media")
            .navigationBarTitleDisplayMode(.inline)
        case .video:
            SettingsScrollCanvas {
                SettingsGroup(title: "", subtitle: "Auto streams feed videos ahead of time on Wi‑Fi only. Data saver waits until you tap Play video. High streams ahead except on expensive networks. Streamed videos also play at a lower bitrate in Data saver, and in Auto on cellular.") {
                    SettingsToggleCard {
                        Picker("Playback quality", selection: $videoQuality) {
                            Text("Auto").tag("auto")
                            Text("Data saver").tag("saver")
                            Text("High").tag("high")
                        }.settingsAnchor("settings.media.videoQuality")
                        Toggle("Start muted", isOn: $muteStart).settingsAnchor("settings.media.muteStart")
                    }
                }
                if ModulaPiP.isSupported {
                    SettingsGroup(title: "", subtitle: "A video playing with sound keeps playing in a floating window when you go to another app. Long-press a reel or use a video's Keep watching menu for the in-app mini player.") {
                        SettingsToggleCard {
                            Toggle("Picture in Picture when leaving the app", isOn: $autoPiP)
                        }
                    }
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Video")
            .navigationBarTitleDisplayMode(.inline)
        case .images:
            SettingsScrollCanvas {
                SettingsGroup(title: "", subtitle: "High resolution uploads photos up to 4096 px (2048 px when off or with Data saver). Photos you add in the composer and in comments are re-encoded so location and camera details stay on your iPhone, unless you keep original file data with high-resolution uploads on. If a photo cannot be re-encoded, it is not added. GIFs and videos are uploaded as they are, so any details inside those files go with them.") {
                    SettingsToggleCard {
                        Toggle("Prefer high-resolution uploads", isOn: $highResUploads).settingsAnchor("settings.media.highResUploads")
                        Toggle("Keep original file data", isOn: $saveOriginals).settingsAnchor("settings.media.saveOriginals")
                    }
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Images")
            .navigationBarTitleDisplayMode(.inline)
        case .downloads:
            MediaDownloadsView()
        }
    }
}

struct FeedSettingsHost: View {
    let route: FeedSettingsRoute
    @Environment(AppEnvironment.self) private var app
    @AppStorage("settings.feed.defaultMode") private var defaultMode = "following"
    @AppStorage("settings.feed.mediaOnly") private var mediaOnly = false
    @AppStorage("settings.feed.hideModulePosts") private var hideModulePosts = false
    @AppStorage("settings.feed.showReplies") private var showReplies = true

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(
                    title: "Feed",
                    subtitle: "Home defaults — distinct from Personalisation recommendations and Appearance.",
                    symbol: "rectangle.stack"
                )
                FeedCompositionGraphic(mode: defaultMode)
                SettingsGroup(title: "Default Home mode", anchor: "settings.feed.defaultMode") {
                    VStack(spacing: 0) {
                        feedMode("Following", "People you follow", "following", "person.2")
                        SettingsDivider()
                        feedMode("For You", "Ranked for this device", "for-you", "sparkles")
                        SettingsDivider()
                        feedMode("Modules", "Module activity", "modules", "shippingbox")
                    }
                }
                SettingsToggleCard {
                    Toggle("Media only by default", isOn: $mediaOnly).settingsAnchor("settings.feed.mediaOnly")
                    Toggle("Hide module posts by default", isOn: $hideModulePosts).settingsAnchor("settings.feed.hideModulePosts")
                    Toggle("Expand reply threads in posts", isOn: $showReplies).settingsAnchor("settings.feed.showReplies")
                }
                SettingsAPIFootnote(text: "Home opens on your default feed next time Modula starts. Media only and Hide module posts apply to every Home feed until you change that feed’s own filter on Home. Reply threads open automatically for the first few comments on a post.")
            }
            .navigationTitle("Feed")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("settings.feed")
        }
    }

    private func feedMode(_ title: String, _ subtitle: String, _ tag: String, _ symbol: String) -> some View {
        Button {
            defaultMode = tag
            HapticEngine.shared.play(.selection)
        } label: {
            HStack(spacing: 13) {
                Image(systemName: symbol).frame(width: 28).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if defaultMode == tag {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.primary)
                }
            }
            .padding(.vertical, 8)
            .frame(minHeight: ModulaLayout.minimumTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(defaultMode == tag ? .isSelected : [])
    }
}

struct BatterySettingsHost: View {
    let route: BatterySettingsRoute
    @AppStorage("settings.battery.dataSaver") private var dataSaver = false
    @AppStorage("settings.battery.reduceMotionExtra") private var reduceMotionExtra = false
    @AppStorage("settings.battery.pauseAutoplayOnLowPower") private var pauseAutoplay = true

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(
                    title: "Battery & Data",
                    subtitle: "Keep Modula light when power or cellular is constrained.",
                    symbol: "battery.100.bolt"
                )
                BatteryDataGraphic(dataSaver: dataSaver, pauseAutoplay: pauseAutoplay)
                SettingsToggleCard {
                    Toggle("Data saver", isOn: $dataSaver)
                        .settingsAnchor("battery.dataSaver")
                    Toggle("Pause autoplay in Low Power Mode", isOn: $pauseAutoplay)
                        .settingsAnchor("battery.lowPower")
                    Toggle("Extra motion reduction", isOn: $reduceMotionExtra)
                        .settingsAnchor("battery.motion")
                }
                SettingsAPIFootnote(text: "Data saver stops feed videos downloading on their own, stops autoplay on cellular, skips chat link previews and uploads smaller photos. Extra motion reduction calms animations and Metal effects across Modula, like Reduce Motion. Low Power Mode and Low Data Mode are set in iOS Settings.")
            }
            .navigationTitle("Battery & Data")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct SafetySettingsHost: View {
    let route: SafetySettingsRoute
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(
                    title: "Safety",
                    subtitle: "Reporting, muting, and sensitive content controls.",
                    symbol: "shield.checkered"
                )
                SettingsGroup(title: "Tools") {
                    VStack(spacing: 0) {
                        SettingsNavigationRow(title: "Reporting", subtitle: "How reports work", symbol: "exclamationmark.bubble") {
                            app.navigation.open(.settings(.safety(.reporting)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Muted", subtitle: "Words and accounts", symbol: "speaker.slash") {
                            app.navigation.open(.settings(.safety(.muted)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Sensitive content", subtitle: "Media warnings", symbol: "eye.trianglebadge.exclamationmark") {
                            app.navigation.open(.settings(.safety(.sensitive)))
                        }
                    }
                }
                SettingsAPIFootnote(text: "You can block or mute people from their posts and profiles, and report a safety concern from Help → Contact.")
            }
            .navigationTitle("Safety")
            .navigationBarTitleDisplayMode(.inline)
        case .reporting:
            MyReportsView()
        case .muted:
            // "Words and accounts": words were missing. Words editor on top, accounts below.
            MutedWordsAndAccountsView()
        case .sensitive:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Sensitive content", subtitle: "Warnings before opening media.", symbol: "eye.trianglebadge.exclamationmark")
                SettingsGroup(title: "What you can do now") {
                    VStack(spacing: 0) {
                        SettingsNavigationRow(title: "Report a safety concern", subtitle: "Open a case with the team", symbol: "shield.lefthalf.filled") {
                            app.navigation.open(.settings(.help(.contact)))
                        }
                    }
                }
                SettingsAPIFootnote(text: "Modula doesn’t label sensitive media yet, so there’s no warning to switch on. You can report a post or profile from its menu.")
            }
            .navigationTitle("Sensitive content")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Connectors / Integrations / Monetisation (designed UI + honesty)

struct ConnectorsSettingsHost: View {
    let route: ConnectorsSettingsRoute

    var body: some View {
        ConnectorsSettingsView()
    }
}

struct IntegrationsSettingsHost: View {
    let route: IntegrationsSettingsRoute

    var body: some View {
        SettingsDesignedUnavailableCanvas(
            title: "Integrations",
            subtitle: "Modules and services that extend Modula — not Profile social connections.",
            symbol: "puzzlepiece.extension",
            tiles: [
                ("Webhooks", "Outbound events", "antenna.radiowaves.left.and.right"),
                ("Zapier-style", "Automation bridges", "arrow.triangle.branch"),
                ("Slack", "Team alerts", "number"),
                ("Custom", "Bring your own", "plus.square.on.square")
            ],
            previewRows: [
                ("Installed", "Active integrations", "checkmark.seal"),
                ("Browse", "Catalogue", "square.grid.2x2"),
                ("Developer", "API keys", "key")
            ],
            apiNote: SettingsRegistry.destination(for: .integrations(.root))?.unavailableReason
                ?? "Integrations aren’t available yet.",
                alternatives: [
                    ("Modules", "Install and manage modules", "shippingbox", .modules(.root))
                ]
        )
        .navigationTitle("Integrations")
    }
}

struct MonetisationSettingsHost: View {
    let route: MonetisationSettingsRoute
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(
                    title: "Monetisation",
                    subtitle: "Plans, payouts, and invoices.",
                    symbol: "creditcard"
                )
                SettingsSceneGraphic(style: .meter)
                LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                    SettingsFeatureTile(title: "Plans", detail: "Subscriptions", symbol: "rectangle.stack", tint: app.appearance.liveAccent)
                    SettingsFeatureTile(title: "Payouts", detail: "Creator earnings", symbol: "banknote", tint: app.appearance.liveAccent)
                }
                SettingsGroup(title: "Browse") {
                    VStack(spacing: 0) {
                        SettingsNavigationRow(title: "Creator dashboard", subtitle: "Subscriptions, tips and gifts", symbol: "heart.circle") {
                            app.navigation.open(.settings(.monetisation(.dashboard)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Plans", subtitle: "Subscription tiers", symbol: "rectangle.stack") {
                            app.navigation.open(.settings(.monetisation(.plans)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Payouts", subtitle: "Creator balance", symbol: "banknote") {
                            app.navigation.open(.settings(.monetisation(.payouts)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Invoices", subtitle: "Billing history", symbol: "doc.richtext") {
                            app.navigation.open(.settings(.monetisation(.invoices)))
                        }
                    }
                }
                SettingsAPIFootnote(text: SettingsRegistry.destination(for: .monetisation(.root))?.unavailableReason
                    ?? "Plans and pricing aren’t available yet.")
            }
            .navigationTitle("Monetisation")
            .navigationBarTitleDisplayMode(.inline)
        case .plans:
            SettingsDesignedUnavailableCanvas(
                title: "Plans",
                subtitle: "Choose a Modula plan when billing is live.",
                symbol: "rectangle.stack",
                tiles: [
                    ("Free", "Core social", "gift"),
                    ("Plus", "Extras", "plus.circle"),
                    ("Pro", "Creators", "star.circle"),
                    ("Team", "Orgs", "person.3")
                ],
                previewRows: [
                    ("Compare", "Feature matrix", "tablecells"),
                    ("Restore", "App Store purchases", "arrow.clockwise")
                ],
                apiNote: "Modula plans can’t be purchased in the app yet.",
                alternatives: [
                    ("Contact support", "Ask about plans for your team", "envelope", .help(.contact))
                ]
            )
        case .dashboard:
            CreatorDashboardView()
        case .payouts:
            PayoutsLedgerView()
        case .invoices:
            InvoicesListView()
        }
    }
}

// MARK: - Chats / Audio (expanded unique UI)

struct ChatsSettingsHost: View {
    let route: ChatsSettingsRoute
    @Environment(AppEnvironment.self) private var app
    @AppStorage("settings.chats.enterToSend") private var enterToSend = false
    @AppStorage("settings.chats.previewMedia") private var previewMedia = true
    @AppStorage("settings.chats.linkPreviews") private var linkPreviews = true
    @AppStorage("settings.links.openInApp") private var openLinksInApp = true
    @AppStorage("settings.links.blockTrackers") private var blockTrackers = true
    @AppStorage("settings.links.inspectChatLinks") private var inspectChatLinks = false
    @AppStorage("settings.links.keepBrowsingData") private var keepBrowsingData = false
    @AppStorage("settings.chats.spellCheck") private var spellCheck = true
    @AppStorage("settings.chats.readReceiptsDisplay") private var readReceiptsDisplay = true
    @AppStorage(MessagesPinnedGridPreference.key) private var pinnedAsGrid = true
    @State private var showsQuickReplies = false
    @State private var browserExtensions = ModulaBrowserExtensions.shared
    @State private var showsBrowserExtensions = false
    @State private var confirmsClearBrowsingData = false
    /// A retention wipe or Clear is running; the browsing-data controls
    /// wait for it, so a fast off-then-on cannot race the erase.
    @State private var browserDataBusy = false

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(
                    title: "Chats",
                    subtitle: "Composer, previews, and local privacy defaults.",
                    symbol: "bubble.left.and.bubble.right"
                )
                ChatsPrivacyGraphic(receipts: readReceiptsDisplay)
                SettingsGroup(title: "Open") {
                    VStack(spacing: 0) {
                        SettingsNavigationRow(title: "Composer", subtitle: "Moliboo, enter to send, spell check", symbol: "keyboard") {
                            app.navigation.open(.settings(.chats(.composer)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Previews", subtitle: "Media and links", symbol: "eye") {
                            app.navigation.open(.settings(.chats(.previews)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Chat privacy", subtitle: app.messaging.capabilities.privacyControls ? "Receipts, typing, last seen, lock screen" : "Receipts on this device", symbol: "lock.rectangle.on.rectangle") {
                            app.navigation.open(.settings(.chats(.privacy)))
                        }
                        if app.messaging.capabilities.features4.quickReplies {
                            SettingsDivider()
                            SettingsNavigationRow(title: "Quick replies", subtitle: "Type / in a chat to use them", symbol: "text.bubble") {
                                showsQuickReplies = true
                            }
                            .accessibilityIdentifier("settings.chats.quickReplies")
                        }
                    }
                }
                .sheet(isPresented: $showsQuickReplies) { QuickRepliesManageSheet().modulaSheetStyle() }
                // Round 15: pinned chats as a grid of avatars at the top of the inbox.
                SettingsGroup(title: "Inbox") {
                    ModulaGlassToggleRow(title: "Pinned chats as avatars", detail: "Big avatars at the top, with unread messages above them",
                                         symbol: "pin.circle", isOn: $pinnedAsGrid)
                        .accessibilityIdentifier("settings.chats.pinnedGrid")
                }
                SettingsAPIFootnote(text: "These change how chats look and behave on this iPhone.")
            }
            .navigationTitle("Chats")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("settings.chats")
        case .composer:
            SettingsScrollCanvas {
                SettingsGroup(title: "") {
                    SettingsToggleCard {
                        Toggle("Enter to send", isOn: $enterToSend)
                        Toggle("Spell check", isOn: $spellCheck)
                    }
                }
                ComposerMascotSettingsSection()
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Composer")
            .navigationBarTitleDisplayMode(.inline)
        case .previews:
            SettingsScrollCanvas {
                SettingsGroup(title: "", subtitle: "Image links in messages show as images. Other links show a preview card. Post and comment previews are fetched through Modula’s link preview service. Data saver turns link previews off.") {
                    SettingsToggleCard {
                        Toggle("Preview media inline", isOn: $previewMedia).settingsAnchor("settings.chats.previewMedia")
                        Toggle("Link previews", isOn: $linkPreviews).settingsAnchor("settings.chats.linkPreviews")
                    }
                }
                SettingsGroup(title: "Links", subtitle: "Web links from posts, chats, bios, comments and notifications open in Modula’s browser, with the post or chat kept at hand. Modula links open right in the app, and links that belong to an installed app, like YouTube or Maps, still open in that app. Block trackers stops a short list of well-known ad and tracking services from loading. Check chat links first shows where every chat link goes before opening it (unusual links always get this check). Turn off Open links in Modula to use Safari; the browsing data controls below stay available either way.") {
                    SettingsToggleCard {
                    Toggle("Open links in Modula", isOn: $openLinksInApp).settingsAnchor("settings.links.openInApp")
                        .accessibilityIdentifier("settings.links.openInApp")
                        // Browser extensions: hidden unless the server advertises them.
                        .task { await ModulaBrowserExtensions.shared.probeIfNeeded(client: app.client) }
                    if openLinksInApp {
                        Toggle("Block trackers", isOn: $blockTrackers)
                            .accessibilityIdentifier("settings.links.blockTrackers")
                        Toggle("Check chat links first", isOn: $inspectChatLinks)
                            .accessibilityIdentifier("settings.links.inspectChatLinks")
                    }
                    }
                }
                // S02: one truthful retention setting, and Clear always
                // reachable. This group used to sit inside the Open links
                // in Modula branch, so choosing Safari hid the only way
                // to erase what the in-app browser had already saved.
                SettingsGroup(title: "Browsing data", subtitle: "Keep browsing data is off by default. While it is on, Modula saves cookies, browser cache and website storage, your history, reading positions, per-site text size, sites set to always use Reader and browser extension site permissions on this iPhone. Turning it off erases that saved browsing data, the persistent website store included, and stops saving it: cookies, website storage and extension site permissions then stay in memory only, until Modula closes or you clear them. Reader appearance and installed browser extensions are separate choices and stay. Clear browsing data erases all of it, Reader settings and installed browser extensions included. It does not clear Safari, other apps, or data held by websites.") {
                    SettingsToggleCard {
                        Toggle("Keep browsing data", isOn: Binding(
                            get: { keepBrowsingData },
                            set: { enabled in
                                keepBrowsingData = enabled
                                browserDataBusy = true
                                Task {
                                    await ModulaBrowserWarmup.applyKeepBrowsingDataChange(enabled: enabled)
                                    browserDataBusy = false
                                }
                            }
                        ))
                        .disabled(browserDataBusy)
                        .accessibilityIdentifier("settings.links.keepBrowsingData")
                        if browserExtensions.enabled {
                            Button("Browser extensions") { showsBrowserExtensions = true }
                                .accessibilityIdentifier("settings.links.extensions")
                                .sheet(isPresented: $showsBrowserExtensions) {
                                    Group {
                                        // Shared-sheet step 5.
                                        ModulaSheet(sizing: .form) {
                                            ModulaBrowserExtensionsView()
                                        }
                                    }
                                    .modulaSheetStyle()
                                }
                        }
                        Button("Clear browsing data", role: .destructive) {
                            confirmsClearBrowsingData = true
                        }
                        .disabled(browserDataBusy)
                        .accessibilityIdentifier("settings.links.clearData")
                        .confirmationDialog("Clear browsing data?", isPresented: $confirmsClearBrowsingData, titleVisibility: .visible) {
                            Button("Clear browsing data", role: .destructive) {
                                browserDataBusy = true
                                Task {
                                    await ModulaBrowserWarmup.clearBrowsingData()
                                    browserDataBusy = false
                                    HapticEngine.shared.play(.success)
                                    ModulaToastCenter.shared.show("Browsing data cleared", symbol: "checkmark.circle")
                                }
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("This erases cookies, browser cache and website storage, history, reading positions, per-site text size, Reader settings, sites set to always use Reader, and installed browser extensions with their site permissions, on this iPhone. It does not clear Safari or data held by websites. This cannot be undone.")
                        }
                        Button("Reset reader settings") {
                            ModulaBrowserWarmup.resetReaderSettings()
                            HapticEngine.shared.play(.success)
                            ModulaToastCenter.shared.show("Reader settings reset", symbol: "checkmark.circle")
                        }
                        .disabled(browserDataBusy)
                        .accessibilityIdentifier("settings.links.resetReader")
                    }
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Previews")
            .navigationBarTitleDisplayMode(.inline)
        case .privacy:
            SettingsScrollCanvas {
                if app.messaging.capabilities.privacyControls {
                    SettingsGroup(title: "", subtitle: "These apply across your chats. Turning receipts or last seen off is reciprocal — you won't see other people's either. One exception: opening a disappearing encrypted message sends the read signal that starts its timer, so its disappearance can reveal roughly when you opened it.") {
                        SettingsToggleCard {
                        Toggle("Read receipts", isOn: Binding(
                            get: { app.messaging.privacy.readReceipts },
                            set: { value in Task { await app.messaging.setReadReceipts(value) } }
                        ))
                        Toggle("Typing indicators", isOn: Binding(
                            get: { app.messaging.privacy.typingIndicators },
                            set: { value in Task { await app.messaging.setTypingIndicators(value) } }
                        ))
                        Picker("Last seen & online", selection: Binding(
                            get: { app.messaging.privacy.presenceVisibility },
                            set: { value in Task { await app.messaging.setPresenceVisibility(value) } }
                        )) {
                            ForEach(PresenceVisibility.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        }
                    }
                    SettingsGroup(title: "", subtitle: "Controls what a message notification can show on the lock screen. Your phone still needs notifications allowed.") {
                        SettingsToggleCard {
                        Picker("Lock screen preview", selection: Binding(
                            get: { app.messaging.privacy.notificationPreview },
                            set: { value in Task { await app.messaging.setNotificationPreview(value) } }
                        )) {
                            ForEach(NotificationPreviewSetting.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        }
                    }
                }
                SettingsGroup(title: "", subtitle: "Only changes what you see on this iPhone. It doesn’t change what others see.") {
                    SettingsToggleCard {
                        Toggle("Show read receipts (display)", isOn: $readReceiptsDisplay).settingsAnchor("settings.chats.readReceiptsDisplay")
                    }
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Chat privacy")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                await app.messaging.probeCapabilities()
                await app.messaging.loadPrivacyIfNeeded()
            }
        }
    }
}

struct AudioSettingsHost: View {
    let route: AudioSettingsRoute
    @Environment(AppEnvironment.self) private var app
    @AppStorage("settings.audio.hapticOnPlay") private var hapticOnPlay = true
    @AppStorage("settings.audio.autoplayPreviews") private var autoplayPreviews = false
    @AppStorage("settings.audio.voicePlaybackSpeed") private var voiceSpeed = 1.0
    @AppStorage("settings.audio.raiseToListen") private var raiseToListen = false
    @AppStorage(ModulaFeedback.interfaceSoundsKey) private var interfaceSounds = true

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(
                    title: "Audio",
                    subtitle: "Playback, voice notes, and haptics.",
                    symbol: "speaker.wave.2"
                )
                AudioWaveGraphic()
                SettingsGroup(title: "Open") {
                    VStack(spacing: 0) {
                        SettingsNavigationRow(title: "Playback", subtitle: "Autoplay and quality feel", symbol: "play.circle") {
                            app.navigation.open(.settings(.audio(.playback)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Voice", subtitle: "Voice note speed", symbol: "waveform") {
                            app.navigation.open(.settings(.audio(.voice)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Haptics", subtitle: "Feel on play", symbol: "hand.tap") {
                            app.navigation.open(.settings(.audio(.haptics)))
                        }
                    }
                }
                SettingsGroup(title: "Interface", subtitle: "Small sounds for opening, sending and completing things. The silent switch always silences them, and a sound is never the only sign something happened.") {
                    SettingsToggleCard {
                        Toggle("Interface sounds", isOn: $interfaceSounds)
                            .settingsAnchor("settings.audio.interfaceSounds")
                            .accessibilityIdentifier("settings.audio.interfaceSounds")
                    }
                }
                SettingsAPIFootnote(text: "Applies to audio posts and video in Modula. Volume is managed by iOS.")
            }
            .navigationTitle("Audio")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("settings.audio")
        case .playback:
            SettingsScrollCanvas {
                SettingsGroup(title: "", subtitle: "Starts audio as soon as you open it.") {
                    SettingsToggleCard {
                        Toggle("Autoplay previews", isOn: $autoplayPreviews).settingsAnchor("settings.audio.autoplayPreviews")
                    }
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Playback")
            .navigationBarTitleDisplayMode(.inline)
        case .voice:
            SettingsScrollCanvas {
                SettingsGroup(title: "", subtitle: "While audio plays, holding your iPhone to your ear switches to the earpiece (only if Modula already has microphone access, which iOS requires for the earpiece).") {
                    SettingsToggleCard {
                        Toggle("Raise to listen", isOn: $raiseToListen).settingsAnchor("settings.audio.raiseToListen")
                    }
                }
                SettingsGroup(title: "") {
                    SettingsToggleCard {
                        VStack(alignment: .leading) {
                            Text("Voice playback speed")
                            Slider(value: $voiceSpeed, in: 0.75...2.0, step: 0.25)
                                .accessibilityLabel("Voice playback speed")
                                .accessibilityValue(voiceSpeed.formatted(.number.precision(.fractionLength(0...2))) + " times").settingsAnchor("settings.audio.voicePlaybackSpeed")
                            Text(voiceSpeed.formatted(.number.precision(.fractionLength(0...2))) + "×")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Voice")
            .navigationBarTitleDisplayMode(.inline)
        case .haptics:
            SettingsScrollCanvas {
                SettingsGroup(title: "") {
                    SettingsToggleCard {
                        Toggle("Haptic on play", isOn: $hapticOnPlay)
                            .settingsAnchor("audio.haptics")
                    }
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Haptics")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct AudioWaveGraphic: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            ForEach(0..<18, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(app.appearance.liveAccent.opacity(0.35 + Double(index % 4) * 0.15))
                    .frame(width: 6, height: CGFloat(12 + (index % 5) * 8))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(app.appearance.liveAccent.opacity(0.08))
        }
        .accessibilityHidden(true)
    }
}


struct MutedWordsAndAccountsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var tab = Tab.words
    enum Tab: String, CaseIterable, Identifiable { case words = "Words", accounts = "Accounts"; var id: String { rawValue } }

    var body: some View {
        VStack(spacing: 0) {
            ModulaSegmentedControl("Muted", selection: $tab, options: Tab.allCases, symbol: { $0 == .words ? "textformat" : "person.crop.circle.badge.xmark" }, identifier: { "safety.muted.\($0.rawValue.lowercased())" }) { $0.rawValue }
                .padding(.horizontal, 16).padding(.vertical, 8)
            switch tab {
            case .words: MutedWordsEditor()
            case .accounts: RelationshipListView(kind: .muted)
            }
        }
        .navigationTitle("Muted")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct MutedWordsEditor: View {
    @Environment(AppEnvironment.self) private var app
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        SettingsScrollCanvas {
            SettingsGroup(title: "", subtitle: "Posts containing these are hidden from Home. Saved on this device only.") {
                SettingsToggleCard {
                    HStack {
                        TextField("Add a word, phrase or #tag", text: $draft)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focused)
                            .submitLabel(.done)
                            .onSubmit(add)
                        Button("Add", action: add)
                            .disabled(draft.trimmingCharacters(in: .whitespaces).count < 2)
                    }
                }
            }
            if !app.home.mutedWords.isEmpty {
                SettingsGroup(title: "\(app.home.mutedWords.count) muted") {
                    SettingsToggleCard {
                        ForEach(app.home.mutedWords, id: \.self) { word in
                            HStack {
                                Label(word, systemImage: "speaker.slash")
                                Spacer(minLength: 8)
                                Button {
                                    app.home.setMutedWords(app.home.mutedWords.filter { $0 != word })
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove \(word)")
                            }
                        }
                    }
                }
            }
        }
    }

    private func add() {
        let word = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard word.count >= 2 else { return }
        app.home.setMutedWords([word] + app.home.mutedWords)
        draft = ""
        HapticEngine.shared.play(.selection)
    }
}
