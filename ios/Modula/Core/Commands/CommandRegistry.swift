import Foundation

/// Builds the native typed command catalogue from capabilities. No arbitrary closures.
enum CommandRegistry {
    static func commands(capabilities: CommandCapabilitySnapshot) -> [ModulaCommand] {
        var items: [ModulaCommand] = []
        items.append(contentsOf: navigateCommands())
        items.append(contentsOf: createCommands(capabilities: capabilities))
        items.append(contentsOf: openCommands(capabilities: capabilities))
        items.append(contentsOf: settingsCommands(capabilities: capabilities))
        items.append(contentsOf: libraryCommands(capabilities: capabilities))
        items.append(contentsOf: searchCommands())
        items.append(contentsOf: moduleCommands(capabilities: capabilities))
        if capabilities.developerMode {
            items.append(contentsOf: developerCommands())
        }
        return deduplicate(items)
    }

    static func visible(
        capabilities: CommandCapabilitySnapshot,
        includeUnavailableInDeveloper: Bool = false
    ) -> [ModulaCommand] {
        commands(capabilities: capabilities).filter { command in
            switch command.availability {
            case .available:
                return true
            case .requiresSignIn:
                return capabilities.signedIn
            case .developerOnly:
                return capabilities.developerMode
            case .unavailable:
                return includeUnavailableInDeveloper && capabilities.developerMode
            }
        }
    }

    /// Find 59 nested pages, built fresh from the visible commands on
    /// every read. There is no module action manifest in the runtime yet
    /// (CommandAction.functionInvoke stays unsupported), so the Modules
    /// page contains only the host's own open routes for installed
    /// modules -- no module-registered or destructive actions are claimed.
    /// A page with fewer than two commands is not a page; those commands
    /// stay reachable from the root list and from search.
    static func pages(capabilities: CommandCapabilitySnapshot) -> [CommandPage] {
        let visible = visible(capabilities: capabilities)
        let modules = visible.filter {
            if case .moduleOpen = $0.action { return true }
            return $0.id.rawValue.hasPrefix("module.")
        }
        let moduleIDs = Set(modules.map(\.id))
        func page(_ id: String, _ title: String, _ subtitle: String, _ icon: String,
                  _ commands: [ModulaCommand]) -> CommandPage? {
            commands.count >= 2
                ? CommandPage(id: id, title: title, subtitle: subtitle,
                              icon: .init(icon), commands: commands)
                : nil
        }
        return [
            page("create", "Create", "Posts, stories and messages", "plus.circle",
                 visible.filter { $0.category == .create && $0.id.rawValue != "create.picker" }),
            page("go", "Go to", "Places in modula", "arrow.right.circle",
                 visible.filter {
                     !moduleIDs.contains($0.id)
                         && [.navigate, .open, .search, .share].contains($0.category)
                 }),
            page("manage", "Settings", "Your identity, privacy and preferences", "gearshape",
                 visible.filter { $0.category == .manage }),
            page("modules", "Modules", "Installed modules on this phone", "shippingbox", modules),
            page("developer", "Developer", "Debug builds only", "hammer",
                 visible.filter { $0.category == .developer }),
        ].compactMap { $0 }
    }

    /// Permission recheck at run time: resolve a shown command against a
    /// fresh capability snapshot. Nil means it is no longer offered --
    /// signed out, module uninstalled, capability withdrawn -- and the
    /// stale copy must not execute.
    static func rechecked(_ command: ModulaCommand,
                          capabilities: CommandCapabilitySnapshot) -> ModulaCommand? {
        visible(capabilities: capabilities).first { $0.id == command.id }
    }

    static func contextualSuggestions(
        context: CommandContext,
        capabilities: CommandCapabilitySnapshot
    ) -> [ModulaCommand] {
        let all = Dictionary(uniqueKeysWithValues: visible(capabilities: capabilities).map { ($0.id, $0) })
        let ids: [CommandID]
        switch context {
        case .home:
            ids = ["create.post", "navigate.home", "open.activity", "create.picker"]
        case .discover:
            ids = ["search.modula", "navigate.discover", "open.product-hub"]
        case .modules:
            ids = ["search.modules", "open.product-hub.installed", "open.product-hub"]
        case .activity:
            ids = ["navigate.activity", "open.notifications.settings"]
        case .profile:
            ids = ["manage.edit-profile", "share.profile", "open.saved", "open.drafts"]
        case .settings:
            ids = ["settings.appearance", "settings.account", "settings.root"]
        case .messages:
            ids = ["open.messages", "create.message", "create.in-mail"]
        case .global:
            ids = ["create.post", "navigate.home", "open.product-hub", "settings.appearance"]
        }
        return ids.compactMap { all[$0] }
    }

    static func emptyQuerySections(
        context: CommandContext,
        capabilities: CommandCapabilitySnapshot,
        recentIDs: [CommandID],
        useCounts: [CommandID: Int] = [:],
        pinnedIDs: [CommandID] = []
    ) -> [CommandSectionModel] {
        let visible = visible(capabilities: capabilities)
        let byID = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, $0) })
        var sections: [CommandSectionModel] = []

        // Each command once, in the first section that earns it: Suggested
        // used to offer Create Post and the Create section directly below
        // offered it again (2026-12-12 phone video). Filtering before the
        // limit means a section still fills with commands not yet shown.
        // Pinned commands render in the Favourites strip above the list,
        // so they seed the shown set and never repeat below it.
        var shown: Set<CommandID> = Set(pinnedIDs.filter { byID[$0] != nil })
        func add(_ id: String, _ title: String, _ commands: [ModulaCommand], limit: Int) {
            let fresh = Array(commands.filter { !shown.contains($0.id) }.prefix(limit))
            guard !fresh.isEmpty else { return }
            shown.formUnion(fresh.map(\.id))
            sections.append(.init(id: id, title: title, commands: fresh))
        }
        add("recent", "Recent", recentIDs.compactMap { byID[$0] }, limit: 6)
        // Suggested is earned, not written: the commands actually run
        // most on this device come first (count, then recency), and the
        // contextual list only fills the room that is left — on a fresh
        // device, with no counts yet, it is the whole section, as before.
        let recency = Dictionary(uniqueKeysWithValues: recentIDs.enumerated().map { ($0.element, $0.offset) })
        let frequent = visible
            .filter { (useCounts[$0.id] ?? 0) > 0 }
            .sorted { lhs, rhs in
                let l = useCounts[lhs.id] ?? 0
                let r = useCounts[rhs.id] ?? 0
                if l != r { return l > r }
                let lo = recency[lhs.id] ?? Int.max
                let ro = recency[rhs.id] ?? Int.max
                if lo != ro { return lo < ro }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        add("suggested", "Suggested",
            frequent + contextualSuggestions(context: context, capabilities: capabilities),
            limit: 4)
        add("create", "Create", visible.filter { $0.category == .create }, limit: 6)
        add("navigate", "Navigate", visible.filter { $0.category == .navigate }, limit: 6)
        add("modules", "Modules", visible.filter {
            if case .moduleOpen = $0.action { return true }
            return $0.id.rawValue.hasPrefix("module.")
        }, limit: 6)

        return sections
    }

    /// Typed-search results grouped by kind (Create, Go to, Settings,
    /// Modules, Search, Developer), best match first inside each group
    /// and the group holding the best match first overall — instead of
    /// one flat "Commands" list where a settings page and a create
    /// action ranked purely against each other.
    static func searchSections(matches: [CommandMatch]) -> [CommandSectionModel] {
        func group(of command: ModulaCommand) -> (id: String, title: String) {
            if case .moduleOpen = command.action { return ("modules", "Modules") }
            if command.id.rawValue.hasPrefix("module.") { return ("modules", "Modules") }
            switch command.category {
            case .create: return ("create", "Create")
            case .manage: return ("settings", "Settings")
            case .developer: return ("developer", "Developer")
            case .search: return ("search", "Search")
            case .navigate, .open, .share: return ("go", "Go to")
            }
        }
        var order: [String] = []
        var titles: [String: String] = [:]
        var grouped: [String: [CommandMatch]] = [:]
        for match in matches {
            let g = group(of: match.command)
            if grouped[g.id] == nil {
                order.append(g.id)
                titles[g.id] = g.title
                grouped[g.id] = []
            }
            grouped[g.id]?.append(match)
        }
        // Matches arrive score-sorted, so a group's first member is its
        // best; order groups by that, first appearance breaks ties.
        let ranked = order.sorted { lhs, rhs in
            let l = grouped[lhs]?.first?.score ?? 0
            let r = grouped[rhs]?.first?.score ?? 0
            if l != r { return l > r }
            return (order.firstIndex(of: lhs) ?? 0) < (order.firstIndex(of: rhs) ?? 0)
        }
        return ranked.map { id in
            CommandSectionModel(id: "results.\(id)", title: titles[id] ?? id,
                                commands: (grouped[id] ?? []).map(\.command))
        }
    }

    // MARK: - Builders

    private static func navigateCommands() -> [ModulaCommand] {
        [
            .init(
                id: "navigate.home",
                title: "Go to Home",
                subtitle: "Following feed",
                icon: .init("house"),
                category: .navigate,
                action: .routeOpen(.home("following")),
                aliases: ["feed", "timeline"],
                accessibilityHint: "Opens the Home tab"
            ),
            .init(
                id: "navigate.discover",
                title: "Open Discover",
                icon: .init("safari"),
                category: .navigate,
                action: .routeOpen(.discover(.trending)),
                aliases: ["explore", "trending"],
                accessibilityHint: "Opens Discover"
            ),
            .init(
                id: "navigate.activity",
                title: "Go to Activity",
                icon: .init("bell"),
                category: .navigate,
                action: .routeOpen(.activity(.all)),
                aliases: ["notifications", "alerts"],
                accessibilityHint: "Opens Activity"
            ),
            .init(
                id: "navigate.profile",
                title: "Open My Identity",
                icon: .init("person.crop.circle"),
                category: .navigate,
                action: .routeOpen(.me(.overview)),
                aliases: ["me", "account profile"],
                accessibilityHint: "Opens your identity"
            ),
            .init(
                id: "open.product-hub",
                title: "Open Product Hub",
                subtitle: "Modules and products",
                icon: .init("shippingbox"),
                category: .navigate,
                action: .routeOpen(.productHub(.featured)),
                aliases: ["modules", "store", "marketplace", "hub"],
                accessibilityHint: "Opens Product Hub"
            )
        ]
    }

    private static func createCommands(capabilities: CommandCapabilitySnapshot) -> [ModulaCommand] {
        var items: [ModulaCommand] = [
            .init(
                id: "create.picker",
                title: "Create",
                subtitle: "Choose what to create",
                icon: .init("plus.circle"),
                category: .create,
                action: .createPicker,
                aliases: ["new", "compose"],
                accessibilityHint: "Opens the create picker"
            )
        ]
        if capabilities.postCompose {
            items.append(.init(
                id: "create.post",
                title: "Create Post",
                icon: .init("square.and.pencil"),
                category: .create,
                availability: capabilities.signedIn ? .available : .requiresSignIn,
                action: .composeStart(.post),
                aliases: ["write", "post", "compose post"],
                accessibilityHint: "Opens the post composer"
            ))
        }
        if capabilities.photoCompose {
            items.append(.init(
                id: "create.photo",
                title: "Create Photo Post",
                icon: .init("photo"),
                category: .create,
                availability: capabilities.signedIn ? .available : .requiresSignIn,
                action: .composeStart(.photo),
                aliases: ["photo", "image"],
                accessibilityHint: "Opens the photo composer"
            ))
        }
        if capabilities.pollCompose {
            items.append(.init(
                id: "create.poll",
                title: "Create Poll",
                icon: .init(ModulaSystemSymbol.validated("chart.bar.doc.horizontal", fallback: "chart.bar")),
                category: .create,
                availability: capabilities.signedIn ? .available : .requiresSignIn,
                action: .composeStart(.poll),
                aliases: ["poll"],
                accessibilityHint: "Opens the poll composer"
            ))
        }
        if capabilities.storyCreate {
            items.append(.init(
                id: "create.story",
                title: "Create Story",
                icon: .init("circle.dashed"),
                category: .create,
                availability: capabilities.signedIn ? .available : .requiresSignIn,
                action: .routeOpen(.stories(.create)),
                aliases: ["story"],
                accessibilityHint: "Opens story creation"
            ))
        }
        // Messaging send gated — navigation to inbox may still exist separately.
        if capabilities.messagingSend || capabilities.messagingInbox {
            items.append(.init(
                id: "create.message",
                title: "New Message",
                icon: .init("bubble.left.and.bubble.right"),
                category: .create,
                availability: capabilities.messagingSend
                    ? (capabilities.signedIn ? .available : .requiresSignIn)
                    : .unavailable,
                action: .routeOpen(.messages(.new)),
                aliases: ["dm", "chat", "message"],
                accessibilityHint: "Starts a new message"
            ))
        }
        if capabilities.inMailCompose || capabilities.inMailInbox {
            items.append(.init(
                id: "create.in-mail",
                title: "New In-Mail",
                icon: .init("envelope"),
                category: .create,
                availability: capabilities.inMailCompose
                    ? (capabilities.signedIn ? .available : .requiresSignIn)
                    : .unavailable,
                action: .routeOpen(.messages(.inMail(.compose))),
                aliases: ["inmail", "mail", "letter"],
                accessibilityHint: "Opens In-Mail composer"
            ))
        }
        return items
    }

    private static func openCommands(capabilities: CommandCapabilitySnapshot) -> [ModulaCommand] {
        var items: [ModulaCommand] = [
            .init(
                id: "open.intelligence.chat",
                title: IntelligenceChatIdentity.title,
                subtitle: IntelligenceChatIdentity.subtitle,
                icon: .init("sparkle"),
                category: .open,
                availability: .available,
                action: .presentIntelligenceChat,
                aliases: IntelligenceChatIdentity.aliases,
                accessibilityHint: "Opens \(IntelligenceChatIdentity.title)"
            ),
            .init(
                id: "open.messages",
                title: "Open Messages",
                icon: .init("bubble.left.and.bubble.right"),
                category: .open,
                availability: capabilities.messagingInbox ? .available : .unavailable,
                action: .routeOpen(.messages(.inbox)),
                aliases: ["inbox", "chat", "dm"],
                accessibilityHint: "Opens Messages"
            ),
            .init(
                id: "open.in-mail",
                title: "Open In-Mail",
                icon: .init("envelope"),
                category: .open,
                availability: capabilities.inMailInbox ? .available : .unavailable,
                action: .routeOpen(.messages(.inMail(.inbox))),
                aliases: ["mail inbox"],
                accessibilityHint: "Opens In-Mail inbox"
            ),
            .init(
                id: "open.product-hub.installed",
                title: "Installed Modules",
                icon: .init("checkmark.circle"),
                category: .open,
                action: .routeOpen(.productHub(.collection(.installed))),
                aliases: ["installed"],
                accessibilityHint: "Opens installed modules"
            ),
            .init(
                id: "open.stories",
                title: "View Stories",
                icon: .init("circle.dashed"),
                category: .open,
                availability: .available,
                action: .routeOpen(.stories(.root)),
                aliases: ["stories"],
                accessibilityHint: "Opens Stories"
            ),
            .init(
                id: "open.reels",
                title: "Reels",
                icon: .init("play.rectangle"),
                category: .open,
                availability: .unavailable,
                action: .routeOpen(.reels(.feed)),
                aliases: ["shorts"],
                accessibilityHint: "Opens Reels"
            )
        ]
        return items
    }

    private static func settingsCommands(capabilities: CommandCapabilitySnapshot) -> [ModulaCommand] {
        var items = SettingsRegistry.commands(signedIn: capabilities.signedIn, developerMode: capabilities.developerMode)
        items.append(.init(
            id: "manage.edit-profile",
            title: "Edit Identity",
            icon: .init("pencil"),
            category: .manage,
            availability: capabilities.signedIn ? .available : .requiresSignIn,
            action: .routeOpen(.me(.edit)),
            accessibilityHint: "Opens identity editing"
        ))
        items.append(.init(
            id: "open.notifications.settings",
            title: "Notification Settings",
            icon: .init("bell.badge"),
            category: .manage,
            action: .settingsOpen(.notifications(.root))
        ))
        items.append(.init(
            id: "settings.privacy",
            title: "Privacy & Security",
            icon: .init("lock.shield"),
            category: .manage,
            action: .settingsOpen(.privacy(.root)),
            aliases: ["security", "privacy", "face id", "app lock"]
        ))
        return items
    }

    private static func libraryCommands(capabilities: CommandCapabilitySnapshot) -> [ModulaCommand] {
        [
            .init(
                id: "open.saved",
                title: "View Saved",
                subtitle: "Bookmarked content",
                icon: .init("bookmark"),
                category: .open,
                availability: capabilities.signedIn ? .available : .requiresSignIn,
                action: .routeOpen(.saved(.root)),
                aliases: ["bookmarks", "saved posts"],
                accessibilityHint: "Opens Saved"
            ),
            .init(
                id: "open.collections",
                title: "Collections",
                icon: .init("rectangle.stack"),
                category: .open,
                availability: capabilities.collectionsLocal ? .available : .unavailable,
                action: .collectionOpen(collectionID: nil),
                aliases: ["folders", "albums"],
                accessibilityHint: "Opens Collections"
            ),
            .init(
                id: "open.drafts",
                title: "View Drafts",
                icon: .init("doc.text"),
                category: .open,
                availability: capabilities.drafts ? .available : .unavailable,
                action: .routeOpen(.drafts(.root)),
                aliases: ["unfinished"],
                accessibilityHint: "Opens Drafts"
            ),
            .init(
                id: "share.profile",
                title: "Share Identity",
                icon: .init("square.and.arrow.up"),
                category: .share,
                availability: capabilities.signedIn ? .available : .requiresSignIn,
                action: .shareStart(.profile("me")),
                accessibilityHint: "Shares your identity"
            )
        ]
    }

    private static func searchCommands() -> [ModulaCommand] {
        [
            .init(
                id: "search.modula",
                title: "Search modula",
                icon: .init("magnifyingglass"),
                category: .search,
                action: .searchStart(query: nil),
                aliases: ["find", "lookup"],
                accessibilityHint: "Opens Search"
            ),
            .init(
                id: "search.modules",
                title: "Search Modules",
                icon: .init("magnifyingglass"),
                category: .search,
                action: .routeOpen(.productHub(.search(nil))),
                aliases: ["find modules"],
                accessibilityHint: "Searches Product Hub"
            )
        ]
    }

    private static func moduleCommands(capabilities: CommandCapabilitySnapshot) -> [ModulaCommand] {
        // Only trusted installed modules with known open routes.
        var items: [ModulaCommand] = []
        let vaultID = "digital.modula.vault-notes"
        if capabilities.installedModuleIDs.contains(vaultID) {
            items.append(.init(
                id: "module.vault-notes.open",
                title: "Open Vault Notes",
                subtitle: "Installed module",
                icon: .init("lock.doc"),
                category: .open,
                action: .moduleOpen(moduleID: vaultID, localPath: nil),
                aliases: ["vault", "notes", "vault notes"],
                accessibilityHint: "Opens the Vault Notes module"
            ))
            items.append(.init(
                id: "module.vault-notes.hub",
                title: "View Vault Notes in Product Hub",
                subtitle: "Product page",
                icon: .init("shippingbox"),
                category: .open,
                action: .routeOpen(.productHub(.module(vaultID, .overview))),
                aliases: ["vault product"],
                accessibilityHint: "Opens Vault Notes product information"
            ))
        }
        return items
    }

    private static func developerCommands() -> [ModulaCommand] {
        [
            .init(
                id: "developer.components",
                title: "Component Catalog",
                icon: .init("square.grid.3x3"),
                category: .developer,
                availability: .developerOnly,
                action: .routeOpen(.developer(.components)),
                accessibilityHint: "Opens the developer component catalog"
            ),
            .init(
                id: "developer.runtime",
                title: "Runtime Diagnostics",
                icon: .init("gauge.with.dots.needle.67percent"),
                category: .developer,
                availability: .developerOnly,
                action: .settingsOpen(.developer(.runtime))
            )
        ]
    }

    private static func deduplicate(_ items: [ModulaCommand]) -> [ModulaCommand] {
        var seen = Set<CommandID>()
        var result: [ModulaCommand] = []
        for item in items {
            guard !seen.contains(item.id) else { continue }
            seen.insert(item.id)
            result.append(item)
        }
        return result
    }
}
