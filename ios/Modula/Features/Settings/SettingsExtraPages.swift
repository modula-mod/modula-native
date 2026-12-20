import SwiftUI
import UIKit

// MARK: - Help

struct HelpSettingsHost: View {
    let route: HelpSettingsRoute
    @Environment(AppEnvironment.self) private var app
    @State private var tipsReplayRequested = false

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Help", subtitle: "Guides, support requests, and live service status.", symbol: "questionmark.circle", showsTitle: false)
                SettingsSceneGraphic(style: .badges)
                SettingsGroup(title: "Get help", subtitle: "Start with a guide; if it doesn’t answer your question, open a case and a person replies by email. Check Status first if something looks broken for everyone.") {
                    VStack(spacing: 0) {
                        ModulaListRow(title: "Guides", subtitle: "How the main settings work", symbol: "book", action: {
                            app.navigation.open(.settings(.help(.guides)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Contact", subtitle: "Open a case or email support", symbol: "envelope", action: {
                            app.navigation.open(.settings(.help(.contact)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Status", subtitle: "Live service health", symbol: "waveform.path.ecg", action: {
                            app.navigation.open(.settings(.help(.status)))
                        }, style: .settingsTile)
                    }
                }
                SettingsGroup(title: "About this app", subtitle: "Legal documents, version details and what changed in this build.") {
                    VStack(spacing: 0) {
                        ModulaListRow(title: "About & Legal", subtitle: "Version, privacy policy, terms", symbol: "info.circle", action: {
                            app.navigation.open(.settings(.about(.root)))
                        }, style: .settingsTile)
                    }
                }
                SettingsGroup(title: "Tips", subtitle: "Occasional hints in context, at most one a day. They stop once you have done the thing they describe.") {
                    VStack(spacing: 0) {
                        ModulaListRow(title: "Replay tips", subtitle: tipsReplayRequested
                                ? "Tips will start again next time you open modula"
                                : "Show modula’s hints again from the beginning", symbol: "lightbulb", action: {
                            // TipKit can only wipe its datastore before it
                            // configures, so this takes effect next launch
                            // and says so (ModulaTips).
                            ModulaTips.requestReset()
                            tipsReplayRequested = true
                        }, style: .settingsTile)
                        .accessibilityIdentifier("settings.help.replayTips")
                    }
                }
                SettingsAPIFootnote(text: "Support requests and status come straight from modula’s servers.")
            }
            .navigationTitle("Help")
            .navigationBarTitleDisplayMode(.inline)
        case .guides:
            HelpGuidesView()
        case .contact:
            HelpContactView()
        case .status:
            HelpStatusView()
        }
    }
}

// MARK: - What's New

struct WhatsNewSettingsHost: View {
    let route: WhatsNewSettingsRoute
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "What’s New", subtitle: "12–13 December, honestly: what you can see, where it is, and what changed where you can’t see it.", symbol: "sparkles", showsTitle: false)
                SettingsSceneGraphic(style: .ribbon)
                SettingsGroup(title: "See it now", subtitle: "Each row opens the real place. Nothing here needs fake content to exist.") {
                    VStack(spacing: 0) {
                        ModulaListRow(title: "Eight canvases", subtitle: "Appearance — tap Midnight, Forest, Plum or Paper and it applies straight away, including from System", symbol: "paintpalette", action: {
                            app.navigation.open(.settings(.appearance(.root)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Handles, near the top", subtitle: "Product Hub, Discover with no filters — find a handle and, where the server provides it, see how rare its shape is. Handles can’t be bought or sold", symbol: "at.circle", action: {
                            // The featured route keeps wherever the Hub
                            // was left (Yours, a kind, a search, Coming
                            // soon), so this explicit tap clears the
                            // shared session to unfiltered Discover
                            // first — the row must land where it says.
                            ProductHubSession.shared.landUnfilteredDiscover()
                            app.navigation.open(.productHub(.collection(.featured)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Break Reminder", subtitle: "Gestures, Typing and Sharing — off until you turn it on", symbol: "cup.and.saucer", action: {
                            app.navigation.open(.settings(.gestures(.root)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Downloads", subtitle: "What you have actually downloaded — empty until you download something", symbol: "arrow.down.to.line", action: {
                            app.navigation.open(.settings(.dataStorage(.downloads)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Board", subtitle: "If the Focus timer widget is on your Board, starting it is the step that should put it on the Lock Screen", symbol: "square.grid.2x2", action: {
                            app.navigation.open(.board)
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Your notification rules", subtitle: "Notifications, signed in — the corrections you made from Activity, viewable and deletable. Empty until you make one", symbol: "bell.badge", action: {
                            app.navigation.open(.settings(.notifications(.root)))
                        }, style: .settingsTile)
                    }
                }
                SettingsGroup(title: "When the moment comes", subtitle: "Real, but they only appear with the right content in front of you.") {
                    VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                        bullet("Gather images: a post with several photos, in Home or Discover")
                        bullet("Share Safely: create a post, attach a still photo, long-press it, then Share Safely to cover sensitive parts on this iPhone")
                        bullet("Live Text: open a still image that contains text and select the text in the viewer")
                        bullet("Identity panel: with Gesture Navigation on, Identity now fills the whole width with square edges")
                        bullet("Canvas-true blur: scroll content under a header — the grey wash should settle into your canvas colour")
                        bullet("Notification reasons: new notifications in Activity carry their tier and a plain-language reason, and a long-press on a single notification that is not an announcement corrects it; stacked rows and announcements offer no correction. Older notifications gain neither — no reason is invented for them")
                        bullet("Gubic activity sharing: with Gubic on (on by default in Debug unless switched off; off in Release unless switched on) and signed in, Library — recently played and achievements are shared only if you turn them on, and an Invisible Focus hides your activity either way")
                    }
                    .padding(.vertical, ModulaSpacing.xs)
                }
                SettingsGroup(title: "Work you won’t see", subtitle: "Most of 12–13 December was this kind of work. A normal session should look the same, so we won’t sell it as new screens.") {
                    VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                        bullet("Privacy and account-change purges, so one identity leaves nothing behind for the next")
                        bullet("Fail-closed install and lock checks, and honest empty states instead of invented shelves")
                        bullet("Invented trending removed — Discover may look emptier, correctly")
                        bullet("Encryption and reliability fixes under the hood, with no screen change")
                    }
                    .padding(.vertical, ModulaSpacing.xs)
                }
                SettingsGroup(title: "Not yet", subtitle: "Named here so nobody has to go hunting for them.") {
                    VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                        bullet("Finance is not available to install until it is a real published product")
                        bullet("More installable modules and games need signed, published packages — the Hub only shows what is really there")
                    }
                    .padding(.vertical, ModulaSpacing.xs)
                }
                SettingsAPIFootnote(text: "Written from what actually merged on 12–13 December. If a row above does not show what it promises, that is a bug worth reporting.")
            }
            .navigationTitle("What’s New")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.primary)
                .accessibilityHidden(true)
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Creator

struct CreatorSettingsHost: View {
    let route: CreatorSettingsRoute
    @Environment(AppEnvironment.self) private var app
    @AppStorage("settings.creator.showInsightsHint") private var insightsHint = true
    @AppStorage("settings.creator.defaultAudience") private var audience = "public"

    var body: some View {
        switch route {
        case .insights:
            CreatorInsightsView()
        case .root, .studio:
            // Studio defaults were one picker and one switch behind a menu.
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Creator", subtitle: "Studio defaults for people who publish.", symbol: "paintbrush.pointed", showsTitle: false)
                SproutIllustrationView(illustration: .painter, height: 148)
                SettingsGroup(title: "New posts", subtitle: "New posts start with this audience. You can still change it in the composer.") {
                    SettingsToggleCard {
                        Picker("Default audience", selection: $audience) {
                            Text("Everyone").tag("public")
                            Text("Followers").tag("followers")
                            Text("Only me").tag("private")
                        }.settingsAnchor("settings.creator.defaultAudience")
                        Toggle("Show insights tip after publish", isOn: $insightsHint).settingsAnchor("settings.creator.showInsightsHint")
                    }
                }
                SettingsGroup(title: "Your work") {
                    VStack(spacing: 0) {
                        ModulaListRow(title: "Insights", subtitle: "Reach overview, when real data is available", symbol: "chart.line.uptrend.xyaxis", action: {
                            app.navigation.open(.settings(.creator(.insights)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Open Creator Studio", subtitle: "Create, reply and analytics", symbol: "paintbrush.pointed", action: {
                            app.navigation.open(.creatorStudio)
                        }, style: .settingsTile)
                    }
                }
                SettingsAPIFootnote(text: "These are defaults for new posts. Insights appear only when real data is available.")
            }
            .navigationTitle(route == .studio ? "Studio defaults" : "Creator")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("settings.creator")
        }
    }
}

// MARK: - Focus

struct FocusSettingsHost: View {
    let route: FocusSettingsRoute
    @AppStorage("settings.focus.hideBadges") private var hideBadges = false
    @AppStorage("settings.focus.dimActivity") private var dimActivity = true
    @AppStorage("settings.focus.allowMentions") private var allowMentions = true

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Focus", subtitle: "How modula behaves when iOS Focus is on.", symbol: "moon.stars", showsTitle: false)
                FocusAdaptationGraphic(dimActivity: dimActivity, hideBadges: hideBadges, allowMentions: allowMentions)
                SettingsToggleCard {
                    Toggle("Hide tab badges during Focus", isOn: $hideBadges)
                        .settingsAnchor("focus.hideBadges")
                    Toggle("Dim Activity list", isOn: $dimActivity)
                        .settingsAnchor("focus.dimActivity")
                    Toggle("Still allow @mentions", isOn: $allowMentions)
                        .settingsAnchor("focus.mentions")
                }
                SettingsAPIFootnote(text: "To use these, add the modula filter to a Focus: iOS Settings → Focus → choose a Focus → Add Filter → modula. While that Focus is on, the Activity and Chats tab badges and the Activity list follow these choices. Nothing is hidden inside Chats or Activity themselves.")
            }
            .navigationTitle("Focus")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Passkeys

struct PasskeysSettingsHost: View {
    let route: PasskeysSettingsRoute

    var body: some View {
        switch route {
        case .root:
            PasskeysSettingsView()
        }
    }
}

// MARK: - Translate

struct TranslateSettingsHost: View {
    let route: TranslateSettingsRoute
    /// Find 180: what Apple Translation can actually do on this iOS, asked
    /// at runtime instead of a hand-kept list. The old list had no Romanian
    /// and could offer pairs the OS cannot do; now a language appears the
    /// day Apple supports it, and not before.
    @State private var supported: [String] = []

    /// Supported identifiers, plus a previously chosen target that is no
    /// longer (or not yet, while the list loads) among them, so the picker
    /// never shows a blank selection or silently changes the setting.
    static func targets(supported: [String], current: String) -> [String] {
        var seen = Set<String>()
        var result = supported.filter { seen.insert($0).inserted }
        if current != "system", current != "original", !seen.contains(current) {
            result.append(current)
        }
        return result
    }

    static func targetName(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code) ?? code
    }
    @AppStorage("settings.translate.autoDetect") private var autoDetect = true
    @AppStorage("settings.translate.showButton") private var showButton = true
    @AppStorage("settings.translate.target") private var target = "system"

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Translate", subtitle: "On-device translation hints for posts.", symbol: "character.book.closed", showsTitle: false)
                SettingsSceneGraphic(style: .ribbon)
                SettingsGroup(title: "Posts in other languages") {
                  SettingsToggleCard {
                    Toggle("Auto-detect language", isOn: $autoDetect).settingsAnchor("settings.translate.autoDetect")
                    Toggle("Show Translate on posts", isOn: $showButton).settingsAnchor("settings.translate.showButton")
                    LabeledContent("Target language") {
                        Picker("Target language", selection: $target) {
                            Text("System").tag("system")
                            ForEach(TranslateSettingsHost.targets(supported: supported, current: target), id: \.self) { code in
                                Text(TranslateSettingsHost.targetName(code)).tag(code)
                            }
                            Text("Keep original").tag("original")
                        }
                        .labelsHidden()
                        .pickerStyle(.menu).settingsAnchor("settings.translate.target")
                    }
                  }
                }
                SettingsAPIFootnote(text: "Posts are translated on your iPhone with Apple Translation — the text isn’t sent anywhere. iOS may ask to download a language the first time. “Keep original” hides Translate.")
            }
            .navigationTitle("Translate")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                // Nonisolated helper: LanguageAvailability is not Sendable
                // and must not be created in this main-actor closure.
                let identifiers = await PostTranslationPolicy.supportedLanguageIdentifiers()
                supported = identifiers
                    .sorted { TranslateSettingsHost.targetName($0).localizedCaseInsensitiveCompare(TranslateSettingsHost.targetName($1)) == .orderedAscending }
            }
        }
    }
}

// MARK: - QR / Modula Code

struct QRCodeSettingsHost: View {
    let route: QRCodeSettingsRoute
    @Environment(AppEnvironment.self) private var app
    @State private var presentedMode: ModulaCodeMode?

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "modula Code", subtitle: "Your identity code and scanner.", symbol: "qrcode", showsTitle: false)
                preview
                SettingsGroup(title: "Actions") {
                    VStack(spacing: 0) {
                        ModulaListRow(title: "Show My modula Code", subtitle: "Share, save or copy your identity code", symbol: "qrcode", action: {
                            presentedMode = .myCode
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Scan a Code", subtitle: "Camera, torch or a photo", symbol: "qrcode.viewfinder", action: {
                            presentedMode = .scan
                        }, style: .settingsTile)
                    }
                }
                SettingsAPIFootnote(text: "Your code only contains your public identity link.")
            }
            .navigationTitle("modula Code")
            .navigationBarTitleDisplayMode(.inline)
            .fullScreenCover(item: $presentedMode) { mode in
                SettingsQRModal(initialMode: mode) { presentedMode = nil }
            }
        }
    }

    @ViewBuilder
    private var preview: some View {
        let accent = app.appearance.liveAccent
        Button {
            HapticEngine.shared.play(.selection)
            presentedMode = app.profile.ownProfile == nil ? .scan : .myCode
        } label: {
            Group {
                if let profile = app.profile.ownProfile, let matrix = ModulaQRMatrix.make(profile.shareURL.absoluteString) {
                    ModulaBrandedQRCode(matrix: matrix, accent: accent) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white)
                            .overlay(ModulaUnitTile(variant: .teal, cornerFraction: 0.2).padding(3))
                    }
                    .padding(14)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
                } else {
                    Image(systemName: "qrcode")
                        .font(.system(size: 72, weight: .regular))
                        .foregroundStyle(accent.opacity(0.85))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous)
                            .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6, 6]))
                            .foregroundStyle(accent.opacity(0.45)))
                }
            }
            .frame(width: 180, height: 180)
            .shadow(color: accent.opacity(0.18), radius: 14, y: 6)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .padding(.vertical, ModulaSpacing.xs)
        .accessibilityLabel("Open my modula Code")
    }
}

// MARK: - Family

/// P17 — Teen Accounts + Family Centre. The placeholder "not available"
/// canvas is gone: the real screens live in Features/FamilyCentre and
/// say so honestly themselves when the server routes have not shipped.
struct FamilySettingsHost: View {
    let route: FamilySettingsRoute

    var body: some View {
        switch route {
        case .root:
            FamilyCentreView()
        case .teenSettings:
            TeenSafetySettingsView()
        case .linkTeen:
            FamilyLinkTeenView()
        case .dashboard:
            FamilyDashboardView()
        case .limits:
            FamilyLimitsEditorView()
        }
    }
}

// MARK: - Time & Units

struct TimeUnitsSettingsHost: View {
    let route: TimeUnitsSettingsRoute
    @AppStorage("settings.time.use24h") private var use24h = false
    @AppStorage("settings.time.relative") private var relative = true
    @AppStorage("settings.units.distance") private var distance = "metric"
    @AppStorage("settings.units.temperature") private var temperature = "c"

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Time & Units", subtitle: "Clocks and measurement on this device.", symbol: "clock", showsTitle: false)
                SettingsSceneGraphic(style: .orbit)
                SettingsGroup(title: "Time") {
                  SettingsToggleCard {
                    Toggle("24-hour time", isOn: $use24h).settingsAnchor("settings.time.use24h")
                    Toggle("Relative timestamps", isOn: $relative).settingsAnchor("settings.time.relative")
                  }
                }
                SettingsGroup(title: "Units") {
                  SettingsToggleCard {
                    LabeledContent("Distance") {
                        Picker("Distance", selection: $distance) {
                            Text("Metric").tag("metric")
                            Text("Imperial").tag("imperial")
                        }
                        .labelsHidden()
                        .pickerStyle(.menu).settingsAnchor("settings.units.distance")
                    }
                    LabeledContent("Temperature") {
                        Picker("Temperature", selection: $temperature) {
                            Text("Celsius").tag("c")
                            Text("Fahrenheit").tag("f")
                        }
                        .labelsHidden()
                        .pickerStyle(.menu).settingsAnchor("settings.units.temperature")
                    }
                  }
                }
                SettingsAPIFootnote(text: "Applies to timestamps across modula (feed, comments, chats, Activity, drafts) and is shared with modules for distances and temperatures. Doesn’t change your iOS region settings.")
            }
            .navigationTitle("Time & Units")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Keyboard

struct KeyboardSettingsHost: View {
    let route: KeyboardSettingsRoute
    @AppStorage("settings.keyboard.periodShortcut") private var periodShortcut = true
    @AppStorage("settings.keyboard.capsLock") private var capsLock = true

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Keyboard", subtitle: "Typing shortcuts inside modula.", symbol: "keyboard", showsTitle: false)
                SettingsSceneGraphic(style: .pulse)
                SettingsToggleCard {
                    Toggle("Autocorrect in composers", isOn: $periodShortcut)
                    Toggle("Auto-capitalise sentences", isOn: $capsLock)
                }
                SettingsAPIFootnote(text: "Applies to the post composer and chat composer. Double-space period, Caps Lock and keyboard layouts are iOS keyboard settings (Settings → General → Keyboard), which apps can’t change.")
            }
            .navigationTitle("Keyboard")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Migration (Settings Atlas v5.0 extension M-01, stage MX-00 "Explain")

/// The settled migration facts, in one place so every page says the same thing.
/// Source: server decentralisation atlas, policy positions (mailbox and module
/// licences). Two of these are categorical and one is deliberately undecided:
/// licences do not transfer, the @modula.digital address is guaranteed to stay,
/// and repurchase versus reissue without charge is not established. Do not soften
/// the first two into "may have limits", and do not resolve the third here.
enum MigrationCopy {
    static let addressContinuity = "Your @modula.digital address is guaranteed to stay the same. It is independent of your home node, so moving would not mean changing your email address."
    static let mailbox = "Your mailbox is not part of an automatic move. Its contents and attachments could move only with your explicit, separate approval. Mail passwords, provider credentials and reusable tokens never transfer automatically."
    static let moduleLicences = "Module licences do not transfer. Modules would be installed afresh at the destination from verified releases, with a fresh permission review. Whether a paid licence would need to be bought again or would be reissued without charge has not been decided yet, so neither is promised here."

    static let dataRows: [(String, String)] = [
        ("Home-node authority", "Moves only inside a supported, approved migration."),
        ("Public identity & media", "Supported identity details, listed field by field."),
        ("Public posts & replies", "Optional, when supported. Public copies elsewhere can persist."),
        ("Follows & social graph", "Optional, when supported; some connections may not map."),
        ("Blocks, mutes, drafts & preferences", "Reviewed per item before consent."),
        ("Your @modula.digital address", addressContinuity),
        ("Mailbox contents & attachments", mailbox),
        ("Private messages", "Not included. Needs separate secure support."),
        ("Private notes & Vault Notes", "Not included unless the module supports encrypted portability and you choose it."),
        ("Moliboo identity & wardrobe", "Only module-supported items; keeps its native 2D look."),
        ("Installed modules", "Installed afresh from verified releases, with a fresh permission review."),
        ("Module licences", moduleLicences),
        ("Agent memories & automations", "Not included by default; agents stay paused."),
        ("Connected services & sessions", "Never copied. You reconnect after a move."),
        ("Wallet keys & seed phrases", "Never part of account migration."),
        ("Device-only settings", "Stay on this device."),
    ]
}

/// Host-owned Settings destination. Explanation only: no discovery, transfer, import, export or
/// recovery actions exist yet, and nothing here shows node names, counts or readiness that
/// weren't genuinely verified. Copy follows MIGRATION-DESIGN-HANDOFF.md (MX-00).
struct MigrationSettingsHost: View {
    let route: MigrationSettingsRoute

    var body: some View {
        switch route {
        case .root: MigrationOverviewPage()
        case .node: MigrationNodePage()
        case .data: MigrationDataPage()
        case .identity: MigrationIdentityPage()
        case .help: MigrationHelpPage()
        }
    }
}

private struct MigrationOverviewPage: View {
    @Environment(AppEnvironment.self) private var app
    @State private var showsWhat = false
    @State private var showsWhyNot = false

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(title: "Migration Overview", subtitle: "Your account, with a choice of home.", symbol: "arrow.triangle.swap", showsTitle: false)
            SettingsGroup(title: "Status") {
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    Label("Not yet available", systemImage: "clock.badge.questionmark")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("This section explains how migration is intended to work. You can’t start a move here.")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Migration is designed to let you move your account to another GreenField node — the service operated to host your account. You would review the destination, supported data and any limits before deciding.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        app.navigation.open(.settings(.migration(.help)))
                    } label: {
                        Text("Learn about migration").font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: .selection))
                    .modulaPrimaryCTA()
                    .padding(.top, ModulaSpacing.xxs)
                    .accessibilityIdentifier("settings.migration.learn")
                }
                .padding(.vertical, ModulaSpacing.xs)
                .accessibilityElement(children: .contain)
            }
            SettingsGroup(title: "About migration") {
                VStack(spacing: 0) {
                    ModulaListRow(title: "What is Migration?", subtitle: "Changing your account’s home node", symbol: "info.circle", action: { showsWhat = true }, style: .settingsTile)
                    SettingsDivider()
                    ModulaListRow(title: "Why isn’t migration available?", subtitle: "Stage MX-00 — Explain", symbol: "questionmark.circle", action: { showsWhyNot = true }, style: .settingsTile)
                    SettingsDivider()
                    ModulaListRow(title: "My GreenField Node", subtitle: "What this app connects to", symbol: "server.rack", action: {
                        app.navigation.open(.settings(.migration(.node)))
                    }, style: .settingsTile)
                    SettingsDivider()
                    ModulaListRow(title: "Data Portability", subtitle: "What a transfer would and wouldn’t include", symbol: "tray.and.arrow.up", action: {
                        app.navigation.open(.settings(.migration(.data)))
                    }, style: .settingsTile)
                    SettingsDivider()
                    ModulaListRow(title: "Identity & Recovery", subtitle: "Portable identity explained", symbol: "person.badge.shield.checkmark", action: {
                        app.navigation.open(.settings(.migration(.identity)))
                    }, style: .settingsTile)
                    SettingsDivider()
                    ModulaListRow(title: "Migration Help", subtitle: "Nodes, federation and moving", symbol: "book", action: {
                        app.navigation.open(.settings(.migration(.help)))
                    }, style: .settingsTile)
                }
            }
            SettingsGroup(title: "Learn more") {
                VStack(alignment: .leading, spacing: 0) {
                    MigrationDisclosure(title: "What could move?", text: "Your plan would list supported identity data, eligible social records and module data individually. Private messages and notes are excluded by default, and your mailbox is never part of an automatic move. Wallet keys and seed phrases are never included. Connected services would need to be authorised again.")
                    Divider()
                    MigrationDisclosure(title: "What stays the same?", text: MigrationCopy.addressContinuity + " A portable identity is intended to remain stable where the protocol guarantees it. Your local account ID may change, and your handle may need a new name or node qualification. Your iPhone is not your home node.")
                    Divider()
                    MigrationDisclosure(title: "What about my mail?", text: MigrationCopy.mailbox)
                    Divider()
                    MigrationDisclosure(title: "What about module licences?", text: MigrationCopy.moduleLicences)
                }
            }
            SettingsGroup(title: "Move My Account") {
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    // Not a disabled button: there is no action to enable,
                    // so this is a status, not a control that looks tappable.
                    Label("Moving your account isn’t available yet", systemImage: "clock.badge.questionmark")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .accessibilityLabel("Move My Account, unavailable")
                    .accessibilityHint("Not available yet. It needs portable identity and a secure node handoff.")
                    .accessibilityIdentifier("settings.migration.move")
                    Text("Not available yet: needs portable identity and secure node handoff.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, ModulaSpacing.xs)
            }
            SettingsAPIFootnote(text: "Guidance only. Nothing on these screens contacts another node or changes your account.")
        }
        .navigationTitle("Migration")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsWhat) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    MigrationInfoSheet(
                        title: "What is Migration?",
                        paragraphs: ["Migration would change your account’s authoritative home node: the operator responsible for its account records. Only supported records included in your plan would move. Moving your account is different from setting up a new phone, importing a file or transferring a wallet."]
                    ) { app.navigation.open(.settings(.migration(.help))) }
                }
                }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsWhyNot) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    MigrationInfoSheet(
                        title: "Migration isn’t available yet",
                        paragraphs: [
                            "Stage: MX-00 — Explain.",
                            "Account moves require verified portable identity, signed node discovery, destination acceptance and a secure handoff with recovery. These requirements must be confirmed for your account and destination before a transfer can be offered.",
                            "If capability checks are unavailable, that is not evidence that your account is ready to move."
                        ]
                    ) { app.navigation.open(.settings(.migration(.help))) }
                }
                }
            .modulaSheetStyle()
        }
    }
}

private struct MigrationNodePage: View {
    private var configuredHost: String? {
        (Bundle.main.object(forInfoDictionaryKey: "ModulaAPIURL") as? String)
            .flatMap(URL.init(string:))?
            .host()
    }

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(title: "My GreenField Node", subtitle: "The node responsible for your account’s home-node records.", symbol: "server.rack", showsTitle: false)
            SettingsGroup(title: "This app connects to", subtitle: "Set in this build of the app. It is the server address in use, not a signed node identity.") {
                MigrationFactRow(label: "Server", value: configuredHost ?? "Not available")
            }
            SettingsGroup(title: "Signed node information", subtitle: "Shown only once signed node discovery exists. Nothing here is guessed.") {
                VStack(spacing: 0) {
                    MigrationFactRow(label: "Node identity", value: "Not available yet")
                    MigrationFactRow(label: "Operator", value: "Not available yet")
                    MigrationFactRow(label: "Signing key fingerprint", value: "Not available yet")
                    MigrationFactRow(label: "Protocol & federation", value: "Not available yet")
                    MigrationFactRow(label: "Jurisdiction & policies", value: "Not available yet")
                }
            }
            SettingsAPIFootnote(text: "Signature verified would confirm who signed node information. It does not rate the operator or guarantee service quality.")
        }
        .navigationTitle("My GreenField Node")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MigrationDataPage: View {
    private let rows = MigrationCopy.dataRows

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(title: "Data Portability", subtitle: "Exporting records does not change your account’s home node.", symbol: "tray.and.arrow.up", showsTitle: false)
            SettingsGroup(title: "Export isn’t migration") {
                Text("A migration plan must separately verify identity, destination acceptance and supported data. Portability support hasn’t been verified for your account’s data.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, ModulaSpacing.xs)
            }
            SettingsGroup(title: "How each kind of data would be handled", subtitle: "Intended handling, not a check of your account.") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.0) { index, row in
                        VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                            Text(row.0).font(.subheadline.weight(.semibold))
                            Text(row.1).font(.footnote).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, ModulaSpacing.xs)
                        .accessibilityElement(children: .combine)
                        if index < rows.count - 1 { Divider() }
                    }
                }
            }
            SettingsAPIFootnote(text: "Consent would be per item and never pre-ticked.")
        }
        .navigationTitle("Data Portability")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MigrationIdentityPage: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(title: "Identity & Recovery", subtitle: "Your portable principal identifies you across supported nodes.", symbol: "person.badge.shield.checkmark", showsTitle: false)
            SettingsGroup(title: "How identity would work") {
                Text("A node’s local account ID can differ from your portable principal, and your handle may need to change. " + MigrationCopy.addressContinuity + " Private signing keys are never stored in identity data or shown here.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, ModulaSpacing.xs)
            }
            SettingsGroup(title: "Your account") {
                VStack(spacing: 0) {
                    MigrationFactRow(label: "Portable identity", value: "Not available yet")
                    MigrationFactRow(label: "Recovery readiness", value: "Hasn’t been verified")
                }
            }
            SettingsGroup(title: "Security") {
                ModulaListRow(title: "Open Security Centre", subtitle: "Passkeys, sessions and sign-in protection", symbol: "lock.shield", action: {
                    app.navigation.open(.settings(.privacy(.security)))
                }, style: .settingsTile)
            }
        }
        .navigationTitle("Identity & Recovery")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MigrationHelpPage: View {
    private let faqs: [(String, String)] = [
        ("What is a GreenField node?", "A GreenField node is a service instance run by an operator with its own controlled data store. Under supported federation rules, nodes can discover peers, verify identities and signed events, and exchange authorised records. Your home node is the node responsible for your account’s authoritative records. It is not your iPhone."),
        ("Is federation the same as full decentralisation?", "No. Independent operators can connect under shared rules without every part of the system being fully decentralised. Each operator can have different policies, capabilities and responsibilities. A verified signature identifies the signer of node information; it is not a recommendation or a guarantee of service quality."),
        ("What would change when I move?", "Your account’s home-node operator would change. The move would include only the supported records shown in your reviewed plan. Your portable identity is intended to stay stable where the protocol guarantees it, but your local account ID can change. Your handle and social connections may have limits that must be reviewed first, module licences do not transfer at all, and your @modula.digital address is guaranteed to stay the same."),
        ("Would my private messages and notes move?", "Private messages and private notes are excluded by default. They need their own independently supported secure portability design. Module data, including Vault Notes, can move only under that module’s supported encrypted contract and your explicit choice. Your plan must show exclusions before you approve."),
        ("Would my mail move with me?", MigrationCopy.addressContinuity + " " + MigrationCopy.mailbox),
        ("What happens to modules I have paid for?", MigrationCopy.moduleLicences),
        ("What happens to connected services and agents?", "Connected-service tokens and sessions are not copied to a new operator. Supported services need to be authorised again. Agents and automations must stay paused until you review and authorise their permissions for the destination."),
        ("Does a move erase old public content?", "Not necessarily. Your former operator may retain records under its policy, and other operators may already hold permitted public copies. A migration receipt records transfer operations; it does not prove that every peer erased historical content. Review each operator’s retention and deletion policy."),
        ("Is this for a new phone or a wallet?", "No. Setting up another phone belongs in Devices, Storage & Sync. Running your own node is a separate operator workflow. DIMON settlement and financial recovery are separate from account migration. Ordinary settings, chats and notes do not depend on settlement finality. Wallet keys and seed phrases are never included in this migration."),
        ("Why can’t I start a move here?", "In MX-00 — Explain, this section is guidance only. Account moves require verified identity portability, signed node discovery, destination acceptance and a secure handoff with recovery. A move must not be offered until the requirements are confirmed for your account and destination."),
        ("What if a future transfer is interrupted?", "Review the last verified job status before trying again. Before the authority handoff, cancellation may be available if the service confirms that it is reversible. After the handoff is committed, use recovery or a separately approved reverse migration. Leaving the screen is not the same as cancelling the transfer."),
    ]
    private let glossary: [(String, String)] = [
        ("Operator", "The organisation or person running a node and setting its policies."),
        ("Home node", "The one authoritative node for your account at a given handoff checkpoint."),
        ("Portable principal ID", "The identity intended to remain stable across supported node moves."),
        ("Local account ID", "A node-specific identifier that can differ at the destination."),
        ("Signed discovery", "Node information whose signature and validity are checked under the protocol."),
        ("Cutover / authority handoff", "The committed change of the account’s authoritative home node."),
        ("Receipt", "Tamper-evident evidence of recorded migration operations, not a universal deletion certificate."),
        ("Recovery", "A verified action to resume or repair from a durable checkpoint, not an automatic undo."),
    ]

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(title: "Migration Help", subtitle: "Nodes, federation and what moving would mean.", symbol: "book", showsTitle: false)
            SettingsGroup(title: "Questions") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(faqs.enumerated()), id: \.element.0) { index, faq in
                        MigrationDisclosure(title: faq.0, text: faq.1)
                        if index < faqs.count - 1 { Divider() }
                    }
                }
            }
            SettingsGroup(title: "Glossary") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(glossary, id: \.0) { term in
                        VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                            Text(term.0).font(.subheadline.weight(.semibold))
                            Text(term.1).font(.footnote).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, ModulaSpacing.xs)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .navigationTitle("Migration Help")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MigrationDisclosure: View {
    let title: String
    let text: String
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        DisclosureGroup(isExpanded: Binding(
            get: { expanded },
            set: { value in withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { expanded = value } }
        )) {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, ModulaSpacing.xs)
        } label: {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                .frame(minHeight: 44, alignment: .leading)
        }
    }
}

private struct MigrationFactRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.subheadline)
            Spacer(minLength: 12)
            Text(value).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

private struct MigrationInfoSheet: View {
    let title: String
    let paragraphs: [String]
    var onReadHelp: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(paragraphs, id: \.self) { paragraph in
                        Text(paragraph).font(.body).fixedSize(horizontal: false, vertical: true)
                    }
                    Button {
                        dismiss()
                        onReadHelp()
                    } label: {
                        Text("Read migration help").font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: .selection))
                    .modulaPrimaryCTA()
                    .padding(.top, 6)
                }
                .padding(20)
            }
            .settingsFlowPage()
            .modulaSoftScrollEdge()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
