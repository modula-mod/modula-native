import Foundation

enum SettingsAvailability: String, Hashable, Sendable {
    case implemented
    case capabilityUnavailable
    case developerOnly

    var auditLabel: String {
        switch self {
        case .implemented: "IMPLEMENTED"
        case .capabilityUnavailable: "CAPABILITY-UNAVAILABLE"
        case .developerOnly: "DEVELOPER-ONLY"
        }
    }
}

struct SettingsDestination: Identifiable, Hashable, Sendable {
    var id: String { RouteSerializer.serialize(.settings(route)) }
    let route: SettingsRoute
    let title: String
    let subtitle: String
    let symbol: String
    let availability: SettingsAvailability
    let searchTerms: [String]
    /// Control to reveal after search navigation. Only shared pages carry
    /// one (a destination with its own page needs none); Battery and
    /// Network are resolved from the typed words in SettingsAnchorResolver.
    let anchor: String?
    /// Factual reason when availability is capabilityUnavailable.
    let unavailableReason: String?

    var commandID: CommandID {
        let path = id.hasPrefix("/") ? String(id.dropFirst()) : id
        let dotted = path.replacingOccurrences(of: "/", with: ".")
        return CommandID(rawValue: dotted == "settings" ? "settings.root" : dotted)
    }
}

/// The one place that decides whether a Settings destination may be
/// offered, and as what. The root rows that are not hand-curated
/// unconditionally, Settings search, the Command Centre and search
/// suggestions all ask here, so a destination cannot be hidden from
/// search yet presented as a working command (audit S06).
///
/// Every finite typed route has a disposition here (audit M08): a
/// registry destination, or an in-flow route below. A route with
/// neither (the dynamic per-module route, or a new route nobody has
/// dispositioned yet) fails closed as hidden, and the completeness
/// test fails until the new route is given a disposition. This is an
/// eligibility statement about the surfaces that offer destinations,
/// not a navigation block: in-flow screens still open from their
/// parent flow. Settings recents and deep links do not ask here yet;
/// that boundary is a parked follow-up, not covered by this decision.
enum SettingsEligibility {
    enum Decision: Equatable, Hashable, Sendable {
        /// A real, working destination.
        case available
        /// Listable so people can find an honest explanation, but never
        /// an actionable command.
        case unavailable
        /// Debug builds only.
        case developerOnly
        /// Reached only from its parent flow, never offered as a
        /// destination in its own right (see inFlowRoutes).
        case inFlow
        /// Not offered on any surface.
        case hidden

        /// Whether a destination surface (root, search, commands,
        /// suggestions) may offer this at all.
        var isOffered: Bool { self != .hidden && self != .inFlow }
    }

    /// Typed routes with no registry destination, on purpose (M08).
    /// Registering them as implemented would surface them in search
    /// and the Command Centre as standalone destinations:
    /// - The Family subflows are steps inside Family Centre, which is
    ///   itself available in Release; they are opened in-flow from
    ///   there.
    /// - Intelligence Missions is entered from the Intelligence root
    ///   as a presentation; the typed route only hosts that screen,
    ///   so advertising it would offer a second, different entry.
    static let inFlowRoutes: Set<SettingsRoute> = [
        .family(.teenSettings), .family(.linkTeen),
        .family(.dashboard), .family(.limits),
        .intelligence(.missions)
    ]

    /// Debug is the only developer mode the app has; Release is not.
    static var currentDeveloperMode: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    /// Routes that only preview features without a backend. Debug only.
    /// Family Centre is deliberately absent: its screens are real and
    /// server-driven (the family safety routes are registered on the
    /// server, and the screen says so honestly if a server has not
    /// shipped them), and the Settings root already offers it in
    /// Release, so search and commands must offer it too.
    static func previewOnly(_ route: SettingsRoute) -> Bool {
        switch route {
        case .privacy(.glassPrivacy), .connectors, .integrations, .monetisation,
             .widgets, .location, .passkeys, .labs, .developer, .features, .updates:
            return true
        default:
            return false
        }
    }

    static func decision(for destination: SettingsDestination, developerMode: Bool) -> Decision {
        // Defensive: an in-flow route registered by mistake still
        // must not surface as a standalone destination.
        if inFlowRoutes.contains(destination.route) {
            return .inFlow
        }
        if destination.availability == .developerOnly {
            return developerMode ? .developerOnly : .hidden
        }
        if previewOnly(destination.route) && !developerMode {
            return .hidden
        }
        if destination.availability == .capabilityUnavailable {
            return .unavailable
        }
        return .available
    }

    static func decision(forRoute route: SettingsRoute, developerMode: Bool) -> Decision {
        if inFlowRoutes.contains(route) { return .inFlow }
        guard let destination = SettingsRegistry.destination(for: route) else { return .hidden }
        return decision(for: destination, developerMode: developerMode)
    }
}

enum SettingsRegistry {
    static let destinations: [SettingsDestination] = makeDestinations()

    /// Every finite typed Settings route: each nested enum in full,
    /// plus the routes with no nested enum. The one dynamic route,
    /// a named module and its section, is not finite and has no
    /// destination; it fails closed in SettingsEligibility. The
    /// completeness test checks each route here is either a registry
    /// destination or an in-flow route, never both, never neither,
    /// so a new nested case cannot ship undispositioned.
    static let allFiniteRoutes: [SettingsRoute] = {
        var routes: [SettingsRoute] = [.root, .moliboo, .verification]
        routes += AccountSettingsRoute.allCases.map(SettingsRoute.account)
        routes += AppearanceSettingsRoute.allCases.map(SettingsRoute.appearance)
        routes += PersonalisationSettingsRoute.allCases.map(SettingsRoute.personalisation)
        routes += IntelligenceSettingsRoute.allCases.map(SettingsRoute.intelligence)
        routes += ChatsSettingsRoute.allCases.map(SettingsRoute.chats)
        routes += PremiumSettingsRoute.allCases.map(SettingsRoute.premium)
        routes += AudioSettingsRoute.allCases.map(SettingsRoute.audio)
        routes += LanguageSettingsRoute.allCases.map(SettingsRoute.language)
        routes += MediaSettingsRoute.allCases.map(SettingsRoute.media)
        routes += FeedSettingsRoute.allCases.map(SettingsRoute.feed)
        routes += BatterySettingsRoute.allCases.map(SettingsRoute.battery)
        routes += SafetySettingsRoute.allCases.map(SettingsRoute.safety)
        routes += CameraSettingsRoute.allCases.map(SettingsRoute.camera)
        routes += GesturesSettingsRoute.allCases.map(SettingsRoute.gestures)
        routes += FinderSettingsRoute.allCases.map(SettingsRoute.finder)
        routes += SharingSettingsRoute.allCases.map(SettingsRoute.sharing)
        routes += LocationSettingsRoute.allCases.map(SettingsRoute.location)
        routes += WidgetsSettingsRoute.allCases.map(SettingsRoute.widgets)
        routes += LabsSettingsRoute.allCases.map(SettingsRoute.labs)
        routes += PhotosSettingsRoute.allCases.map(SettingsRoute.photos)
        routes += NetworkSettingsRoute.allCases.map(SettingsRoute.network)
        routes += DigestsSettingsRoute.allCases.map(SettingsRoute.digests)
        routes += HelpSettingsRoute.allCases.map(SettingsRoute.help)
        routes += WhatsNewSettingsRoute.allCases.map(SettingsRoute.whatsNew)
        routes += MigrationSettingsRoute.allCases.map(SettingsRoute.migration)
        routes += CreatorSettingsRoute.allCases.map(SettingsRoute.creator)
        routes += FocusSettingsRoute.allCases.map(SettingsRoute.focus)
        routes += PasskeysSettingsRoute.allCases.map(SettingsRoute.passkeys)
        routes += TranslateSettingsRoute.allCases.map(SettingsRoute.translate)
        routes += QRCodeSettingsRoute.allCases.map(SettingsRoute.qrCode)
        routes += FamilySettingsRoute.allCases.map(SettingsRoute.family)
        routes += TimeUnitsSettingsRoute.allCases.map(SettingsRoute.timeUnits)
        routes += KeyboardSettingsRoute.allCases.map(SettingsRoute.keyboard)
        routes += ConnectorsSettingsRoute.allCases.map(SettingsRoute.connectors)
        routes += IntegrationsSettingsRoute.allCases.map(SettingsRoute.integrations)
        routes += MonetisationSettingsRoute.allCases.map(SettingsRoute.monetisation)
        routes += NotificationSettingsRoute.allCases.map(SettingsRoute.notifications)
        routes += PrivacySettingsRoute.allCases.map(SettingsRoute.privacy)
        routes += [ModuleSettingsRoute.root, .installed, .updates, .autoUpdates, .permissions, .extensions]
            .map(SettingsRoute.modules)
        routes += DataSettingsRoute.allCases.map(SettingsRoute.dataStorage)
        routes += AccessibilitySettingsRoute.allCases.map(SettingsRoute.accessibility)
        routes += FeatureSettingsRoute.allCases.map(SettingsRoute.features)
        routes += UpdateSettingsRoute.allCases.map(SettingsRoute.updates)
        routes += DeveloperSettingsRoute.allCases.map(SettingsRoute.developer)
        routes += AboutSettingsRoute.allCases.map(SettingsRoute.about)
        return routes
    }()

    /// Compile-time guard for allFiniteRoutes: this switch is
    /// exhaustive, so a new SettingsRoute family does not compile
    /// until it is added here and to allFiniteRoutes above.
    static func routeFamilyIsEnumerated(_ route: SettingsRoute) -> Bool {
        switch route {
        case .root, .account(_), .appearance(_), .personalisation(_),
             .intelligence(_), .chats(_), .moliboo, .verification,
             .premium(_), .audio(_), .language(_), .media(_), .feed(_),
             .battery(_), .safety(_), .camera(_), .gestures(_), .finder(_),
             .sharing(_), .location(_), .widgets(_), .labs(_), .photos(_),
             .network(_), .digests(_), .help(_), .whatsNew(_), .migration(_),
             .creator(_), .focus(_), .passkeys(_), .translate(_), .qrCode(_),
             .family(_), .timeUnits(_), .keyboard(_), .connectors(_),
             .integrations(_), .monetisation(_), .notifications(_),
             .privacy(_), .modules(_), .dataStorage(_), .accessibility(_),
             .features(_), .updates(_), .developer(_), .about(_):
            true
        }
    }

    static func destination(for route: SettingsRoute) -> SettingsDestination? {
        destinations.first { $0.route == route }
    }

    static func search(query: String, includeDeveloper: Bool) -> [SettingsDestination] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return visibleRoots(includeDeveloper: includeDeveloper) }
        // Round 25 speed: the folded haystacks are built once, not per
        // destination per keystroke. Cluster 6: every typed word must match,
        // in any order, instead of the whole query having to appear as one
        // phrase ("undo shake", "uploads wifi" and "lock app" found nothing).
        // Folding is case- and diacritic-insensitive, so "capitalise" style
        // queries with accents still land. Substring words keep the old
        // behaviour for partial words ("haptic", "monetis").
        let words = searchWords(trimmed)
        guard !words.isEmpty else { return [] }
        return zip(destinations, haystacks).compactMap { destination, haystack in
            if !SettingsEligibility.decision(for: destination, developerMode: includeDeveloper).isOffered { return nil }
            return words.allSatisfy { haystack.contains($0) } ? destination : nil
        }
    }

    /// Folded query words. Punctuation only separates words, so "wi-fi",
    /// "24-hour" and "double-tap" search as the words people mean.
    static func searchWords(_ query: String) -> [String] {
        fold(query).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Title + subtitle + search terms per destination, folded once (same order as `destinations`).
    static let haystacks: [String] = destinations.map { destination in
        fold(([destination.title, destination.subtitle] + destination.searchTerms).joined(separator: " "))
    }

    static func visibleRoots(includeDeveloper: Bool) -> [SettingsDestination] {
        destinations.filter { destination in
            if !SettingsEligibility.decision(for: destination, developerMode: includeDeveloper).isOffered { return false }
            return isRoot(destination.route)
        }
    }

    static func commands(signedIn: Bool, developerMode: Bool) -> [ModulaCommand] {
        destinations.compactMap { destination in
            let availability: CommandAvailability
            switch SettingsEligibility.decision(for: destination, developerMode: developerMode) {
            case .hidden, .inFlow:
                return nil
            case .developerOnly:
                availability = .developerOnly
            case .unavailable:
                // Never a working action: CommandRegistry.visible hides
                // these and CommandExecutor refuses them.
                availability = .unavailable
            case .available:
                if requiresSignIn(destination.route) && !signedIn {
                    availability = .requiresSignIn
                } else {
                    availability = .available
                }
            }
            return ModulaCommand(
                id: destination.commandID,
                title: destination.title,
                subtitle: destination.subtitle,
                icon: .init(destination.symbol),
                category: .manage,
                availability: availability,
                action: .settingsOpen(destination.route),
                aliases: destination.searchTerms,
                accessibilityHint: "Opens \(destination.title)"
            )
        }
    }

    private static func requiresSignIn(_ route: SettingsRoute) -> Bool {
        switch route {
        case .account, .privacy(.appLock), .privacy(.biometrics), .privacy(.blocked):
            true
        default:
            false
        }
    }

    static func auditRows() -> [(route: String, status: String, title: String)] {
        destinations.map {
            (RouteSerializer.serialize(.settings($0.route)), $0.availability.auditLabel, $0.title)
        }
    }

    private static func isRoot(_ route: SettingsRoute) -> Bool {
        switch route {
        case .root, .account(.root), .appearance(.root), .personalisation(.root),
             .intelligence(.root), .chats(.root), .moliboo, .verification, .premium(.root), .audio(.root),
             .language(.root), .media(.root), .feed(.root), .battery(.root), .safety(.root),
             .camera(.root), .gestures(.root), .finder(.root), .sharing(.root),
             .location(.root), .widgets(.root), .labs(.root), .photos(.root),
             .network(.root), .digests(.root),
             .help(.root), .whatsNew(.root), .migration(.root), .creator(.root), .focus(.root),
             .passkeys(.root), .translate(.root), .qrCode(.root), .family(.root),
             .timeUnits(.root), .keyboard(.root),
             .connectors(.root), .integrations(.root), .monetisation(.root),
             .notifications(.root), .privacy(.root),
             .modules(.root), .dataStorage(.root), .accessibility(.root), .features(.root),
             .updates(.root), .developer(.root), .about(.root):
            true
        default: false
        }
    }

    private static func item(
        _ route: SettingsRoute,
        _ title: String,
        _ subtitle: String,
        _ symbol: String,
        _ availability: SettingsAvailability,
        terms: [String] = [],
        anchor: String? = nil,
        reason: String? = nil
    ) -> SettingsDestination {
        SettingsDestination(
            route: route,
            title: title,
            subtitle: subtitle,
            symbol: symbol,
            availability: availability,
            searchTerms: terms,
            anchor: anchor,
            unavailableReason: reason
        )
    }

    private static func makeDestinations() -> [SettingsDestination] {
        [
            item(.root, "Settings", "Account, appearance, security and more", "gearshape", .implemented, terms: ["settings", "prefs"]),
            item(.account(.root), "Account", "Personal information, sessions and sign out", "person.crop.circle", .implemented, terms: ["account", "login", "profile", "linked accounts", "sign in with apple", "deactivate"]),
            item(.account(.personalInformation), "Personal Information", "Private account details", "person.text.rectangle", .implemented, terms: ["name", "account id", "profile info"]),
            item(.account(.username), "Username", "Change your handle", "at", .implemented, terms: ["username", "handle", "@", "rename"]),
            item(.account(.email), "Email", "Account email", "envelope", .capabilityUnavailable, terms: ["email", "email address", "change email"], reason: "Changing your email isn’t available in the app yet."),
            item(.account(.password), "Password", "Reset your password", "key", .implemented, terms: ["password", "change password", "reset password", "forgot password"]),
            item(.account(.sessions), "Sessions", "Devices signed into this account", "laptopcomputer.and.iphone", .implemented, terms: ["sessions", "devices", "sign out", "log out", "active sessions", "where you’re signed in"]),
            item(.account(.deleteAccount), "Delete Account", "Schedule deletion with a 7-day grace period", "trash", .implemented, terms: ["delete", "close account", "deactivate", "remove account", "grace period"]),
            item(.appearance(.root), "Appearance", "Theme, type, motion and branding", "paintpalette", .implemented, terms: ["theme", "oled", "dim", "paper", "midnight", "forest", "plum", "canvas", "blur", "font", "accent", "dark", "light"]),
            item(.appearance(.theme), "Theme", "Light, dark or system", "circle.lefthalf.filled", .implemented, terms: ["light", "dark", "system theme"], anchor: "appearance.theme"),
            item(.appearance(.darkStyle), "Dark Canvas", "Standard, Dim, OLED, Midnight, Forest or Plum", "moon", .implemented, terms: ["oled", "dim", "midnight", "forest", "plum", "paper", "canvas", "dark"], anchor: "appearance.theme"),
            item(.appearance(.accent), "Accent", "modula Teal and accents", "drop", .implemented, terms: ["teal", "colour", "color"], anchor: "appearance.accent"),
            item(.appearance(.typography), "Typography", "Font family and text size", "textformat", .implemented, terms: ["font", "type"], anchor: "appearance.typography"),
            item(.appearance(.fontFamily), "Font Family", "System, rounded, mono and more", "textformat", .implemented, terms: ["font family"], anchor: "appearance.fontFamily"),
            item(.appearance(.textSize), "Text Size", "Compact, standard or large", "textformat.size", .implemented, terms: ["text size", "font size"], anchor: "appearance.textSize"),
            item(.appearance(.appIcon), "App Icon", "Original, Ember, Porcelain, Neon or Mono", "app.badge", .implemented, terms: ["icon"]),
            item(.appearance(.density), "Density", "Spacing scale", "arrow.up.left.and.arrow.down.right", .implemented, terms: ["density", "compact"], anchor: "appearance.density"),
            item(.appearance(.motion), "Motion Personality", "Calm, standard or expressive", "waveform.path", .implemented, terms: ["motion", "reduce motion"], anchor: "appearance.motion"),
            item(.appearance(.haptics), "Haptic Intensity", "Off through strong", "hand.tap", .implemented, terms: ["haptics"], anchor: "appearance.haptics"),
            item(.appearance(.contrastTransparency), "Contrast & Transparency", "Contrast and reduce transparency", "circle.righthalf.filled", .implemented, terms: ["contrast", "transparency"], anchor: "appearance.contrastTransparency"),
            item(.appearance(.iconStyle), "Icon Style", "Outline, balanced or filled", "circle.grid.cross", .implemented, terms: ["icons"], anchor: "appearance.iconStyle"),
            item(.appearance(.interfaceShape), "Interface Shape", "Soft, balanced or precise", ModulaSystemSymbol.validated("rectangle.roundedtop", fallback: "rectangle"), .implemented, terms: ["shape"], anchor: "appearance.interfaceShape"),
            item(.appearance(.moduleBranding), "Module Branding", "How modules use their colour", "paintbrush", .implemented, terms: ["branding"], anchor: "appearance.moduleBranding"),
            item(.appearance(.tabBar), "Custom navigation", "Choose your tab bar destinations", "dock.rectangle", .implemented, terms: ["tab bar", "tabs", "navigation", "bottom bar", "customise", "customize"]),
            item(.appearance(.engagement), "Engagement & Swipes", "Post action row, counts, order and swipe actions", "hand.thumbsup", .implemented, terms: ["engagement", "metrics", "counts", "hide counts", "like count", "action row", "post actions", "swipe", "swipe to share", "swipe to save", "swipe actions", "reorder actions"]),
            item(.appearance(.postPresentation), "Post & Media", "Feed card density, media framing and composer tools", "rectangle.stack", .implemented, terms: ["post", "media", "density", "cozy", "balanced", "compact", "rounded", "edge to edge", "composer", "quick actions", "toolbar", "autoplay"]),
            item(.appearance(.preview), "Appearance Preview", "Live contract preview", "rectangle.inset.filled", .implemented, terms: ["preview"]),
            item(.personalisation(.root), "Personalisation", "Recommendations, stories and captions", "slider.horizontal.3", .implemented, terms: ["personalisation", "personalization", "recommendations", "stories", "captions"]),
            item(.personalisation(.recommendations), "Recommendations", "Suggested people and modules", "sparkles", .implemented, terms: ["suggested", "recommendations"]),
            item(.personalisation(.stories), "Stories", "Auto-advance stories", "circle.dashed", .implemented, terms: ["stories", "auto-advance"]),
            item(.personalisation(.captions), "Captions", "Caption density", "text.alignleft", .implemented, terms: ["captions"]),
            item(.intelligence(.root), "Intelligence", "On-device models, knowledge and privacy", "brain", .implemented, terms: ["intelligence", "ai", "models", "local"]),
            item(.intelligence(.models), "Models", "Registered local intelligence providers", "cpu", .implemented, terms: ["models", "providers", "nodus", "apple"]),
            item(.intelligence(.knowledge), "Knowledge", "Local knowledge surfaces", "books.vertical", .implemented, terms: ["knowledge", "corpus"]),
            item(.intelligence(.privacy), "Intelligence Privacy", "Local-only fail-closed policy", "hand.raised.fill", .implemented, terms: ["privacy", "local-only"]),
            item(.intelligence(.tools), "Tools", "Registered intelligence tools", "wrench.and.screwdriver", .implemented, terms: ["tools", "tool registry"]),
            item(.premium(.root), "modula Premium", "Plans, comparison and FAQ (preview)", "sun.horizon.fill", .developerOnly, terms: ["premium", "horizon", "plus", "studio", "subscription", "membership", "upgrade", "badge"]),
            item(.verification, "Verification", "Proof of identity, applications and appeals", "checkmark.seal.fill", .implemented, terms: ["verification", "verified", "badge", "identity", "trusted verifier", "apply", "appeal"]),
            item(.premium(.badge), "Premium badge", "Membership mark on your identity", "seal", .developerOnly, terms: ["badge", "pearl", "horizon", "obsidian", "membership mark"]),
            item(.premium(.compare), "Compare plans", "Core, Plus, Horizon, Horizon Plus and Studio", "checklist", .developerOnly, terms: ["compare", "plans", "pricing"]),
            item(.premium(.intro), "Horizon", "What Horizon adds", "sun.horizon", .developerOnly, terms: ["horizon", "intro", "reach"]),
            item(.premium(.dashboard), "Premium dashboard", "Your plan on this device", "square.grid.2x2", .developerOnly, terms: ["dashboard", "horizon"]),
            item(.premium(.features), "Choose features", "What each plan includes", "checklist", .developerOnly, terms: ["features"]),
            item(.premium(.manage), "Manage subscription", "Plan, invoices and badge", "creditcard", .developerOnly, terms: ["manage", "cancel", "subscription"]),
            item(.premium(.studio), "Studio", "Premium workspace tools", "building.2", .developerOnly, terms: ["studio"]),
            item(.premium(.storage), "Storage & Files", "Catalogue allowance", "internaldrive", .developerOnly, terms: ["storage", "files"]),
            item(.premium(.visitors), "Visitor insights", "Identity visitors are not tracked", "chart.bar", .developerOnly, terms: ["visitors", "insights"]),
            item(.premium(.creator), "Creator tools", "Analytics and payouts", "paintbrush.pointed", .developerOnly, terms: ["creator", "storefront"]),
            item(.premium(.possibilities), "More possibilities", "Core, Plus and Horizon", "sparkles", .developerOnly, terms: ["possibilities", "upgrade"]),
            item(.premium(.purchase), "Apple Sandbox purchase", "Signed StoreKit transaction", "creditcard", .developerOnly, terms: ["purchase", "sandbox", "storekit"]),
            item(.premium(.welcome), "You’re Premium", "Verified sandbox membership", "checkmark.seal", .developerOnly, terms: ["welcome"]),
            item(.premium(.profile), "Your Premium identity", "Membership mark on your identity", "person.crop.circle", .developerOnly, terms: ["premium profile"]),
            item(.premium(.settings), "Premium settings", "Badge and subscription", "gearshape", .developerOnly, terms: ["premium settings"]),
            item(.premium(.upsell), "Upgrade preview", "Next plan, no urgency", "arrow.up.circle", .developerOnly, terms: ["upsell", "upgrade"]),
            item(.moliboo, MolibooWorldEntry.title, MolibooWorldEntry.blurb, MolibooWorldEntry.symbol, .implemented, terms: ["moliboo", "moliboos", "world", "mascot", "companion", "care", "chat", "wardrobe", "studio", "stickers", "pebble", "3d"]),
            item(.chats(.root), "Chats", "Composer, previews and chat privacy", "bubble.left.and.bubble.right", .implemented, terms: ["chats", "messages", "messaging", "links", "open links in modula", "browser", "safari", "trackers", "reader", "browsing data"]),
            item(.chats(.composer), "Composer", "Enter to send and spell check", "keyboard", .implemented, terms: ["composer", "enter to send", "spell check"]),
            item(.chats(.previews), "Chat Previews", "Media and link previews", "eye", .implemented, terms: ["previews", "links", "preview media inline", "link previews", "open links in modula", "block trackers", "browsing data"]),
            item(.chats(.privacy), "Chat Privacy", "Read receipts display", "lock.rectangle.on.rectangle", .implemented, terms: ["receipts", "read receipts"]),
            item(.audio(.root), "Audio", "Playback, voice and haptics", "speaker.wave.2", .implemented, terms: ["audio", "sound", "playback", "interface sounds"]),
            item(.audio(.playback), "Playback", "Autoplay previews", "play.circle", .implemented, terms: ["autoplay", "autoplay previews"]),
            item(.audio(.voice), "Voice", "Voice note speed", "waveform", .implemented, terms: ["voice", "speed", "raise to listen", "voice message speed"]),
            item(.audio(.haptics), "Audio Haptics", "Haptic on play", "hand.tap", .implemented, terms: ["haptics", "haptic"], anchor: "audio.haptics"),
            item(.language(.root), "Language", "App language on this device", "globe", .implemented, terms: ["language", "locale", "region", "translate", "english"]),
            item(.media(.root), "Media", "Video and image quality", "photo.on.rectangle.angled", .implemented, terms: ["media", "video", "images"]),
            item(.media(.video), "Video", "Playback quality", "film", .implemented, terms: ["video quality", "start muted", "picture in picture", "pip"]),
            item(.media(.images), "Images", "Upload preferences", "photo", .implemented, terms: ["images", "upload", "high-resolution uploads", "keep original file data", "photo metadata"]),
            item(.media(.downloads), "Media Downloads", "Offline media", "arrow.down.circle", .implemented, terms: ["downloads"]),
            item(.feed(.root), "Feed", "Home defaults for this device", "rectangle.stack", .implemented, terms: ["feed", "home", "following", "for you", "media only by default", "hide module posts", "expand reply threads"]),
            item(.battery(.root), "Battery & Data", "Data saver and Low Power", "battery.100.bolt", .implemented, terms: ["battery", "data saver", "data usage", "low power", "autoplay", "autoplay feed videos", "cellular", "autoplay on cellular", "downloads on wifi only", "wifi only", "video quality", "preload", "prefetch", "metered"]),
            item(.safety(.root), "Safety", "Reporting and sensitive content", ModulaSystemSymbol.validated("shield.checkered", fallback: "shield"), .implemented, terms: ["safety", "report", "mute"]),
            item(.safety(.reporting), "Reporting", "Your reports and their status", "exclamationmark.bubble", .implemented, terms: ["report"]),
            item(.safety(.muted), "Muted", "Accounts you’ve muted", "speaker.slash", .implemented, terms: ["mute"]),
            item(.safety(.sensitive), "Sensitive content", "Media warnings", "eye.trianglebadge.exclamationmark", .capabilityUnavailable, terms: ["sensitive"], reason: "Posts don’t carry a sensitive-media label yet, so there is no warning to configure."),
            item(.camera(.root), "Camera", "Capture framing and save behaviour", "camera", .implemented, terms: ["camera", "capture"]),
            item(.camera(.capture), "Capture", "Grid, mirror, format", "viewfinder", .implemented, terms: ["grid", "mirror", "show grid", "mirror front camera", "save to photos", "heic", "jpeg"]),
            item(.camera(.permissions), "Camera Permissions", "Camera & mic access", "hand.raised.square", .implemented, terms: ["camera permission", "microphone"]),
            item(.gestures(.root), "Gestures", "Touch shortcuts", "hand.draw", .implemented, terms: ["gestures", "swipe", "double tap", "gesture navigation", "edge swipe to go back", "pull down for search", "product hub edge reel", "shake to undo", "swipe posts to save or share", "double-tap to like", "swipe to reply in chats", "chat screen effects", "keep screen on in reels", "keep screen on in reader", "double-tap reaction", "swipe right on a chat", "swipe left on a chat"], anchor: "behaviour.gestures"),
            item(.finder(.root), "Search", "Lookup behaviour on this device", "magnifyingglass", .implemented, terms: ["search", "finder", "history", "include modules in results", "show people first"], anchor: "behaviour.search"),
            item(.sharing(.root), "Sharing", "Share sheet defaults", "square.and.arrow.up", .implemented, terms: ["sharing", "share sheet", "system share sheet", "include handle in share text", "copy link instead of opening sheet"], anchor: "behaviour.sharing"),
            item(.location(.root), "Location", "Precise and approximate access", "location", .capabilityUnavailable, terms: ["location", "gps", "map"], reason: "Location features aren’t available yet."),
            item(.location(.map), "Map posts", "Place attachments", "map", .capabilityUnavailable, terms: ["map posts"], reason: "Adding places to posts isn’t available yet."),
            item(.widgets(.root), "Widgets", "Home Screen surfaces", "rectangle.on.rectangle.angled", .capabilityUnavailable, terms: ["widgets", "widgetkit"], reason: "Widgets aren’t available yet."),
            item(.widgets(.gallery), "Widget gallery", "Sizes and timelines", "square.grid.3x3", .capabilityUnavailable, terms: ["widget gallery"], reason: "Widgets aren’t available yet."),
            item(.labs(.root), "Labs", "Optional local experiments", "flask", .implemented, terms: ["labs", "experiments"]),
            item(.photos(.root), "Photos", "Library access and save behaviour", "photo.on.rectangle", .implemented, terms: ["photos", "library", "save stories you post", "explain photo access"], anchor: "behaviour.photos"),
            item(.network(.root), "Network", "Upload and preload behaviour", "network", .implemented, terms: ["network", "wifi", "preload"], anchor: "battery.network"),
            item(.digests(.root), "Digests", "Weekly and morning summaries", "envelope.open", .implemented, terms: ["digest", "email summary"]),
            item(.help(.root), "Help", "Guides, contact and status", "questionmark.circle", .implemented, terms: ["help", "support", "faq", "problem"]),
            item(.help(.guides), "Guides", "How the main settings work", "book", .implemented, terms: ["guides", "howto"]),
            item(.help(.contact), "Contact", "Open a case or email support", "envelope", .implemented, terms: ["contact", "support", "email", "bug", "report a problem"]),
            item(.help(.status), "Status", "Live service health", "waveform.path.ecg", .implemented, terms: ["status", "uptime", "outage"]),
            item(.whatsNew(.root), "What’s New", "Release highlights", "sparkles", .implemented, terms: ["whats new", "release notes"]),
            item(.migration(.root), "Migration", "Explanation only — moving your account isn’t available yet", "arrow.triangle.swap", .capabilityUnavailable, terms: ["migration", "node", "home node", "federation", "transfer", "identity", "portability", "identity portability", "move account"], reason: "Moving your account isn’t available yet; these pages only explain how it is intended to work."),
            item(.migration(.node), "My GreenField Node", "What this app connects to", "server.rack", .capabilityUnavailable, terms: ["greenfield node", "home node", "server"], reason: "Moving your account isn’t available yet; these pages only explain how it is intended to work."),
            item(.migration(.data), "Data Portability", "What a transfer would and wouldn’t include", "tray.and.arrow.up", .capabilityUnavailable, terms: ["portability", "data portability", "export"], reason: "Moving your account isn’t available yet; these pages only explain how it is intended to work."),
            item(.migration(.identity), "Identity & Recovery", "Portable identity explained", "person.badge.shield.checkmark", .capabilityUnavailable, terms: ["identity", "portable identity", "principal"], reason: "Moving your account isn’t available yet; these pages only explain how it is intended to work."),
            item(.migration(.help), "Migration Help", "Nodes, federation and moving explained", "questionmark.circle", .capabilityUnavailable, terms: ["federation", "what is a node", "migration help"], reason: "Moving your account isn’t available yet; these pages only explain how it is intended to work."),
            item(.creator(.root), "Creator", "Studio defaults", "paintbrush.pointed", .implemented, terms: ["creator", "studio"]),
            item(.creator(.studio), "Studio defaults", "Audience and hints", "slider.horizontal.2.square", .implemented, terms: ["audience", "default audience", "insights tip after publish"]),
            item(.creator(.insights), "Insights", "Engagement and followers from real activity", "chart.line.uptrend.xyaxis", .implemented, terms: ["insights", "analytics", "stats", "your stats"]),
            item(.focus(.root), "Focus", "Behaviour during iOS Focus", "moon.stars", .implemented, terms: ["focus", "dnd", "hide tab badges", "dim activity", "still allow mentions"], anchor: "behaviour.focus"),
            item(.passkeys(.root), "Passkeys", "Passkeys on your account", "person.badge.key", .implemented, terms: ["passkey", "webauthn", "face id sign in", "passwordless"]),
            item(.translate(.root), "Translate", "Translation hints for posts", "character.book.closed", .implemented, terms: ["translate", "language detect", "auto-detect language", "show translate on posts", "translation target"]),
            item(.qrCode(.root), "modula Code", "Identity QR and scanner", "qrcode", .implemented, terms: ["qr", "modula code"]),
            item(.family(.root), "Family Centre", "Teen accounts, parental controls and screen time", "figure.2.and.child.holdinghands", .implemented, terms: ["family", "family centre", "parental", "teen", "teen account", "screen time", "quiet hours", "parent dashboard"]),
            item(.timeUnits(.root), "Time & Units", "Clocks and measurement", "clock", .implemented, terms: ["time", "units", "metric", "24-hour", "relative timestamps", "distance units", "temperature units", "celsius", "fahrenheit"]),
            item(.keyboard(.root), "Keyboard", "Typing shortcuts in modula", "keyboard", .implemented, terms: ["keyboard", "typing", "autocorrect in composers", "auto-capitalise sentences", "autocapitalize"], anchor: "behaviour.typing"),
            item(.connectors(.root), "Connectors", "Services modula can connect to", "link", .implemented, terms: ["connectors", "oauth", "link account"]),
            item(.integrations(.root), "Integrations", "Extend modula with services", "puzzlepiece.extension", .capabilityUnavailable, terms: ["integrations", "third party"], reason: "Integrations aren’t available yet."),
            item(.monetisation(.root), "Monetisation", "Tips preview — payments not working yet", "creditcard", .capabilityUnavailable, terms: ["monetisation", "monetization", "tips"], reason: "Payments aren’t available yet; tips are the only planned first step."),
            item(.monetisation(.dashboard), "Creator dashboard", "Insights and creator tools", "heart.circle", .implemented, terms: ["creator dashboard", "creator tools"]),
            item(.monetisation(.plans), "Plans", "No creator plans in tips-only v1", "rectangle.stack", .capabilityUnavailable, terms: ["plans"], reason: "There are no creator plans in tips-only v1, and nothing here can be purchased."),
            item(.monetisation(.payouts), "Payouts", "Tips ledger preview — payments not working yet", "banknote", .implemented, terms: ["payouts"]),
            item(.monetisation(.invoices), "Invoices", "Billing history", "doc.richtext", .implemented, terms: ["invoices"]),
            item(.notifications(.root), "Notifications", "Push, social and modules", "bell", .implemented, terms: ["notifications"]),
            item(.notifications(.push), "Push", "iOS authorization state", "iphone.radiowaves.left.and.right", .implemented, terms: ["push", "alerts"]),
            item(.notifications(.social), "Social Notifications", "Follows, likes, comments and mentions", "heart", .implemented, terms: ["reactions", "comments", "follows", "mentions", "messages"]),
            item(.notifications(.modules), "Module Notifications", "Module, connector and Nodus alerts", "shippingbox", .implemented, terms: ["module alerts"]),
            item(.notifications(.quietHours), "Quiet Hours", "One window: hold push, digests and the badge overnight", "moon.zzz", .implemented, terms: ["quiet hours", "dnd"]),
            item(.privacy(.root), "Privacy & Security", "App Lock, biometrics and blocked accounts", "lock.shield", .implemented, terms: ["privacy", "security", "face id", "app lock", "dashboard"]),
            item(.privacy(.privacy), "Privacy", "Identity visibility and data", "hand.raised", .implemented, terms: ["visibility"], anchor: "privacy.privacy"),
            item(.privacy(.security), "Security Centre", "Passkeys, recovery codes, devices and App Lock", "lock.shield.fill", .implemented, terms: ["security", "security centre", "security center", "2fa", "two-factor", "two factor", "recovery codes", "passkeys", "sign out other devices", "login alerts", "sign in with apple", "authenticator", "totp", "add passkey", "link apple"]),
            item(.privacy(.glassPrivacy), "Glass Privacy", "Conversation privacy levels", "bubble.left.and.bubble.right", .capabilityUnavailable, terms: ["protected chat", "vault chat", "glass"], reason: "Protected chats aren’t available yet."),
            item(.privacy(.blocked), "Blocked Accounts", "People you’ve blocked", "nosign", .implemented, terms: ["blocked", "block list"]),
            item(.privacy(.appLock), "App Lock", "Passcode lock for this device", "lock.fill", .implemented, terms: ["app lock", "passcode", "pin", "hide in app switcher", "lock now", "unlock method", "pattern", "lock backdrop"], anchor: "privacy.appLock"),
            item(.privacy(.biometrics), "Face ID & Biometrics", "Unlock with Face ID or Touch ID", "faceid", .implemented, terms: ["face id", "touch id", "biometrics"], anchor: "privacy.biometrics"),
            item(.modules(.root), "Modules", "Installed modules and permissions", "shippingbox", .implemented, terms: ["modules"]),
            item(.modules(.installed), "Installed Modules", "Modules on this account", "arrow.down.circle", .implemented, terms: ["installed"]),
            item(.modules(.updates), "Module Updates", "Catalogue versions", "arrow.triangle.2.circlepath", .implemented, terms: ["updates"]),
            item(.modules(.autoUpdates), "Auto Updates", "Module auto-update policy", "arrow.clockwise", .capabilityUnavailable, terms: ["auto updates"], reason: "Automatic module updates aren’t available yet. App updates are managed by the App Store."),
            item(.modules(.permissions), "Module Permissions", "HostBridge grants", "switch.2", .implemented, terms: ["permissions"]),
            item(.modules(.extensions), "Extensions", "Composer panel tabs from modules", "puzzlepiece.extension", .implemented, terms: ["extensions", "panel extensions"]),
            item(.dataStorage(.root), "Data & Storage", "Cache, downloads, backup and export", "internaldrive", .implemented, terms: ["storage", "cache", "data", "space", "free up", "device settings export", "restore settings", "sync"]),
            item(.dataStorage(.storage), "Storage", "Measured local usage", "externaldrive", .implemented, terms: ["storage", "mb"]),
            item(.dataStorage(.packages), "Storage & Downloads", "Downloaded packages and shared runtimes", "square.stack.3d.up", .implemented, terms: ["packages", "games", "runtimes", "models", "downloads over cellular"]),
            item(.dataStorage(.cache), "Cache", "Clear rebuildable cache", "xmark.bin", .implemented, terms: ["cache", "clear"]),
            item(.dataStorage(.downloads), "Downloads", "Downloaded content", "arrow.down.to.line", .implemented, terms: ["downloads"]),
            item(.dataStorage(.backup), "Backup", "Account or module backup", "arrow.clockwise.icloud", .capabilityUnavailable, terms: ["backup"], reason: "Backup isn’t available yet."),
            item(.dataStorage(.export), "Export", "Account data export", "square.and.arrow.up", .implemented, terms: ["export", "download my data", "gdpr"]),
            item(.accessibility(.root), "Accessibility", "Complements system accessibility", "accessibility", .implemented, terms: ["accessibility", "voiceover", "dynamic type", "text size", "reduce motion", "contrast", "reduce transparency"]),
            item(.accessibility(.text), "Text", "Uses system Dynamic Type", "textformat.size", .implemented, terms: ["dynamic type", "text"]),
            item(.accessibility(.contrast), "Contrast", "Follows system and appearance", "circle.righthalf.filled", .implemented, terms: ["contrast"]),
            item(.accessibility(.motion), "Motion", "Reduce Motion stays with the system", "figure.walk.motion", .implemented, terms: ["reduce motion"]),
            item(.features(.root), "Features", "Typed feature registry", "switch.2", .implemented, terms: ["features", "flags"]),
            item(.features(.enabled), "Enabled Features", "Shipped capabilities", "checkmark.seal", .implemented, terms: ["enabled"]),
            item(.features(.experimental), "Experimental Features", "Explicitly exposed experiments", "flask", .implemented, terms: ["experimental", "labs"]),
            item(.updates(.root), "Updates", "Distribution channel truth", "arrow.triangle.2.circlepath", .implemented, terms: ["updates", "version"]),
            item(.updates(.channel), "Update Channel", "App Store or TestFlight", "antenna.radiowaves.left.and.right", .implemented, terms: ["channel", "testflight", "app store"]),
            item(.updates(.stable), "Stable Channel", "App Store release", "checkmark.seal", .implemented, terms: ["stable"]),
            item(.updates(.unstable), "Unstable Channel", "Internal / TestFlight", "hammer", .developerOnly, terms: ["unstable"]),
            item(.updates(.versionLock), "Version Lock", "Module version policy", "lock.rotation", .implemented, terms: ["version lock"]),
            item(.developer(.root), "Developer", "Runtime and diagnostics", "hammer", .developerOnly, terms: ["developer"]),
            item(.developer(.runtime), "Runtime", "Hermes and native diagnostics", "memorychip", .developerOnly, terms: ["runtime"]),
            item(.developer(.modules), "Developer Modules", "Installed runtime modules", "shippingbox", .developerOnly, terms: ["modules"]),
            item(.developer(.network), "Network", "API origin without secrets", "network", .developerOnly, terms: ["network", "api"]),
            item(.developer(.featureFlags), "Feature Flags", "Internal flags", "flag", .developerOnly, terms: ["flags"]),
            item(.developer(.environment), "Environment", "Build configuration", "gearshape.2", .developerOnly, terms: ["environment"]),
            item(.developer(.components), "Components", "Visual catalog", "square.grid.3x3", .developerOnly, terms: ["catalog"]),
            item(.developer(.diagnostics), "Diagnostics", "Runtime evidence", "stethoscope", .developerOnly, terms: ["diagnostics"]),
            item(.developer(.intelligence), "Local Intelligence", "Native intelligence diagnostics", "brain", .developerOnly, terms: ["intelligence", "ai", "local"]),
            item(.developer(.dimon), "DIMON · Devnet", "Devnet chain status — valueless test asset", "link", .developerOnly, terms: ["dimon", "devnet", "tdim"]),
            item(.developer(.nodusChat), "Nodus Chat", "Local Nodus conversation testing", "bubble.left.and.bubble.right", .developerOnly, terms: ["nodus", "chat", "intelligence"]),
            // M08: the rest of the Nodus developer workspace, which
            // lives inside the DEBUG developer host like Nodus Chat.
            item(.developer(.nodus), "Nodus", "Local Nodus developer workspace", "brain", .developerOnly, terms: ["nodus", "workspace", "intelligence"]),
            item(.developer(.nodusKnowledge), "Nodus Knowledge", "Local Nodus knowledge testing", "books.vertical", .developerOnly, terms: ["nodus", "knowledge"]),
            item(.developer(.nodusMemory), "Nodus Memory", "Local Nodus memory testing", "brain.head.profile", .developerOnly, terms: ["nodus", "memory"]),
            item(.developer(.nodusLearning), "Nodus Learning", "Local Nodus learning testing", "graduationcap", .developerOnly, terms: ["nodus", "learning"]),
            item(.developer(.nodusModel), "Nodus Diagnostics", "Local Nodus model diagnostics", "cpu", .developerOnly, terms: ["nodus", "model", "diagnostics"]),
            item(.developer(.nodusSearch), "Nodus Online Search", "Local Nodus online search testing", "magnifyingglass", .developerOnly, terms: ["nodus", "online search"]),
            item(.about(.root), "About", "Version, licences and legal", "info.circle", .implemented, terms: ["about", "version", "build", "legal", "licenses", "terms", "privacy policy"]),
            item(.about(.version), "Version", "Bundle version and build", "number", .implemented, terms: ["version", "build"]),
            item(.about(.licenses), "Licences", "Third-party notices", "doc.plaintext", .implemented, terms: ["licenses", "oss"]),
            item(.about(.privacy), "Privacy Policy", "What modula keeps and how you control it", "hand.raised", .implemented, terms: ["privacy policy", "privacy", "data", "legal"]),
            item(.about(.terms), "Terms of Service", "Ground rules for using modula", "doc.text", .implemented, terms: ["terms", "terms of service", "tos", "legal"])
        ]
    }
}

struct FeatureFlag: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let detail: String
    let exposedToProduction: Bool
    let enabled: Bool
}

enum FeatureFlagRegistry {
    static let all: [FeatureFlag] = [
        .init(id: "shell.native", title: "Native shell", detail: "SwiftUI shell is the product surface.", exposedToProduction: true, enabled: true),
        .init(id: "post.like", title: "Post likes", detail: "Like toggle against Greenfield.", exposedToProduction: true, enabled: true),
        .init(id: "reactions.v2", title: "Multi-reactions", detail: "On in Release. Greenfield reaction types verified against the client vocabulary and PUT /v1/posts/:id/reaction is live in production (flaw-hunt H9, enabled 2026-12-08).", exposedToProduction: true, enabled: true),
        .init(id: "app.lock", title: "App Lock", detail: "Local passcode and biometrics.", exposedToProduction: true, enabled: true),
        .init(id: "command.center", title: "Command Centre", detail: "Native command palette.", exposedToProduction: true, enabled: true),
        .init(id: "community.shell", title: "Community shell", detail: "On in Release (flaw-hunt H11, enabled 2026-12-08). Greenfield serves /v1/communities routes in production.", exposedToProduction: true, enabled: true),
        .init(id: "community.api", title: "GreenField community APIs", detail: "Live /v1/communities client. On in Release (flaw-hunt H11, enabled 2026-12-08). Off by default in Debug.", exposedToProduction: true, enabled: true),
        .init(id: "channels.shell", title: "Channels shell", detail: "Real v1, on by default in Debug and Release (2026-12-14); a stored local switch is the only off. Greenfield serves /v1/channels in production.", exposedToProduction: true, enabled: true),
        .init(id: "channels.api", title: "GreenField channels APIs", detail: "Live /v1/channels client: public channels, follow, text announcements and polls, react and vote. On by default in Debug and Release (2026-12-14); uploaded channel media, private channels, search, unread, mute and notifications are not offered because the server does not have them production-real.", exposedToProduction: true, enabled: true),
        .init(id: "collections.drafts.sync", title: "Collection and draft server sync", detail: "GreenField /v1/me/collections and /v1/me/drafts. On in Release. In Debug it follows the dev key (off by default) so the local-first path can still be exercised.", exposedToProduction: true, enabled: true),
        .init(id: "profile.progression", title: "Profile levels & badges", detail: "Level ring and achievement badges. Off until Greenfield serves profile progression.", exposedToProduction: false, enabled: false),
        .init(id: "profile.pinnedPosts", title: "Pinned posts", detail: "Pinned posts shelf. Off until Greenfield exposes post pinning on profiles.", exposedToProduction: false, enabled: false)
    ]

    /// Static gate for UI that waits on a backend capability. Unknown ids are off.
    static func isEnabled(_ id: String) -> Bool { all.first { $0.id == id }?.enabled ?? false }

    static var productionVisible: [FeatureFlag] { all.filter(\.exposedToProduction) }
    static var experimentalVisible: [FeatureFlag] { all.filter { $0.exposedToProduction == false } }
}
