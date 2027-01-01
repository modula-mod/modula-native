import SwiftUI

struct CommandCenterView: View {
    var context: CommandContext = .global
    /// True only for the pushed `.command` route; the central sheet is
    /// the default. Which one this view is cannot be read off
    /// `navigation.presented` (that only says some sheet was up), and
    /// the two leave differently: the sheet's transition dismisses it,
    /// the pushed route is removed from the path before a route opens.
    var isPushedRoute = false
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var queryFocused: Bool
    @State private var query = ""
    @State private var selectedIndex = 0
    /// Momentary selection of the quick-actions segmented control.
    @State private var quickSelection = ""
    @State private var searchTask: Task<Void, Never>?
    /// Shown inline (the sheet would cover a shell banner) when a command can't run.
    @State private var notice: String?
    /// Find 59: the nested page being shown, nil at the root. Resolved
    /// against fresh pages on every render, so a page whose commands all
    /// went away (sign-out, uninstall) falls back to the root.
    @State private var pageID: String?

    private var capabilities: CommandCapabilitySnapshot {
        app.commandCapabilities()
    }

    private var commands: [ModulaCommand] {
        CommandRegistry.visible(capabilities: capabilities)
    }

    private var pages: [CommandPage] {
        CommandRegistry.pages(capabilities: capabilities)
    }

    private var currentPage: CommandPage? {
        pageID.flatMap { id in pages.first { $0.id == id } }
    }

    private var matches: [CommandMatch] {
        // Inside a page, typing searches that page. At the root it searches
        // every visible command, so sub-actions that live on a page still
        // surface directly when typed.
        CommandMatcher.match(query: query, in: currentPage?.commands ?? commands,
                             recentIDs: app.commandRecents.recentIDs)
    }

    private var trimmed: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Live search hits from the Discover store (the retired glass palette's
    /// search). Guarded on the store's query matching the typed query so stale
    /// results from a previous query never flash while a new search is in flight.
    private var hits: [SearchHit] {
        guard currentPage == nil, !trimmed.isEmpty, app.discover.search.query == trimmed else { return [] }
        return app.discover.search.results
    }

    private var people: [SearchHit] { Array(hits.filter { $0.entityType == "profile" }.prefix(4)) }
    private var posts: [SearchHit] { Array(hits.filter { $0.entityType == "post" }.prefix(4)) }

    private var modules: [CatalogueProduct] {
        guard !trimmed.isEmpty else { return [] }
        let local = app.catalogue.products.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
        let remoteIDs = hits.compactMap(\.moduleID)
        let remote = remoteIDs.compactMap { app.catalogue.product($0) }.filter { r in !local.contains(where: { $0.id == r.id }) }
        return Array((local + remote).prefix(4))
    }

    private var sections: [CommandSectionModel] {
        if let page = currentPage {
            if trimmed.isEmpty {
                return [.init(id: "page.\(page.id)", title: page.title, commands: page.commands)]
            }
            return matches.isEmpty ? [] : [.init(id: "results", title: page.title, commands: matches.map(\.command))]
        }
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return CommandRegistry.emptyQuerySections(
                context: context,
                capabilities: capabilities,
                recentIDs: app.commandRecents.recentIDs,
                useCounts: app.commandRecents.useCounts,
                pinnedIDs: app.commandRecents.pinnedIDs
            )
        }
        var result: [CommandSectionModel] = []
        if !matches.isEmpty {
            result.append(contentsOf: CommandRegistry.searchSections(matches: matches))
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            result.append(.init(
                id: "search-fallback",
                title: "Search",
                commands: [
                    ModulaCommand(
                        id: CommandID(rawValue: "search.fallback"),
                        title: "Search modula for “\(trimmed)”",
                        icon: .init("magnifyingglass"),
                        category: .search,
                        action: .searchStart(query: trimmed),
                        accessibilityHint: "Opens Search with this query"
                    )
                ]
            ))
        }
        return result
    }

    private var flatCommands: [ModulaCommand] {
        sections.flatMap(\.commands)
    }

    /// Pinned commands that are still visible right now, in pin order.
    /// A pin whose command went away (module uninstalled, signed out)
    /// simply does not render — and runs nothing — until it is back.
    private var pinnedCommands: [ModulaCommand] {
        let byID = Dictionary(uniqueKeysWithValues: commands.map { ($0.id, $0) })
        return app.commandRecents.pinnedIDs.compactMap { byID[$0] }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                CommandSearchField(text: $query, focused: $queryFocused)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 8)
                    // The keyboard's Go key runs the top result, like
                    // Return on a hardware keyboard already did.
                    .onSubmit { executeSelected() }

                // Quick actions from the retired pull chooser: Refresh / Search / AI Mode.
                // Shown only before typing, so they never compete with search results.
                if let page = currentPage {
                    HStack(spacing: 8) {
                        Button {
                            leavePage()
                        } label: {
                            Label("All commands", systemImage: "chevron.left")
                                .font(.subheadline.weight(.semibold))
                        }
                        .accessibilityIdentifier("command.page.back")
                        Spacer(minLength: 0)
                        Text(page.title).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                } else if trimmed.isEmpty {
                    quickActions
                }

                if let notice {
                    Label(notice, systemImage: "info.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, ModulaSpacing.md)
                        .padding(.bottom, ModulaSpacing.xs)
                        .transition(.opacity)
                        .accessibilityIdentifier("command.notice")
                }

                if currentPage == nil, trimmed.isEmpty, !pinnedCommands.isEmpty {
                    favouritesStrip
                }

                // Speed: the sections (fuzzy match over every command) and the row → keyboard index map
                // are built once per render. Before, each row re-ran `flatCommands`, which rebuilt every
                // section and re-matched every command: O(rows²) matcher passes per keystroke.
                let sectionList = sections
                let indexByID = Self.indexByID(sectionList)
                // Batch P: each hit section read its computed list for
                // the empty check and again for the rows, so modules
                // scanned the catalogue twice per keystroke render.
                // All three already answer empty for an empty query.
                let people = self.people
                let posts = self.posts
                let modules = self.modules
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: sectionSpacing, pinnedViews: []) {
                            if !trimmed.isEmpty {
                                if !people.isEmpty {
                                    CommandSectionView(title: "People") {
                                        ForEach(people) { personRow($0) }
                                    }
                                }
                                if !posts.isEmpty {
                                    CommandSectionView(title: "Posts") {
                                        ForEach(posts) { postRow($0) }
                                    }
                                }
                                if !modules.isEmpty {
                                    CommandSectionView(title: "Modules") {
                                        ForEach(modules) { moduleRow($0) }
                                    }
                                }
                                if app.discover.search.loadState == .loading {
                                    ProgressView().frame(maxWidth: .infinity)
                                }
                            }
                            if currentPage == nil, trimmed.isEmpty {
                                // Batch P: the registry pages were built
                                // for the empty check and again for the rows.
                                let pages = self.pages
                                if !pages.isEmpty {
                                    CommandSectionView(title: "Pages") {
                                        ForEach(pages) { page in pageRow(page) }
                                    }
                                }
                            }
                            if let page = currentPage, sectionList.isEmpty {
                                Text("No commands in \(page.title) match that.")
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 10)
                                    .accessibilityIdentifier("command.page.empty")
                            }
                            ForEach(sectionList) { section in
                                CommandSectionView(
                                    title: section.title,
                                    headerActionTitle: section.id == "recent" ? "Clear" : nil,
                                    headerAction: section.id == "recent"
                                        ? { app.commandRecents.clearRecents() }
                                        : nil
                                ) {
                                    ForEach(section.commands, id: \.id) { command in
                                        let globalIndex = indexByID[command.id] ?? 0
                                        CommandRow(
                                            command: command,
                                            selected: globalIndex == selectedIndex && !query.isEmpty
                                        ) {
                                            run(command)
                                        }
                                        .id(command.id.rawValue)
                                        .contextMenu { pinMenu(for: command) }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 24)
                    }
                    .modulaSoftScrollEdge()
                    .onChange(of: selectedIndex) { _, index in
                        // Batch P: flatCommands rebuilds every section,
                        // matcher included; the bounds check and the
                        // row it scrolls to read one copy.
                        let commands = flatCommands
                        guard index >= 0, index < commands.count else { return }
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.12)) {
                            proxy.scrollTo(commands[index].id.rawValue, anchor: .center)
                        }
                    }
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle(currentPage?.title ?? "Command Centre")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .keyboardShortcut(.escape, modifiers: [])
                }
            }
            .modulaCanvas()
            .tint(.primary)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Command Centre")
            .accessibilityIdentifier("command.center")
            .onAppear {
                queryFocused = true
                HapticEngine.shared.play(.contextOpen)
            }
            .onChange(of: query) { _, _ in
                // No haptic per keystroke: typing already has keyboard feedback.
                selectedIndex = 0
                notice = nil
                scheduleSearch()
            }
            .onDisappear { searchTask?.cancel() }
            .onKeyPress(.upArrow) {
                moveSelection(-1)
                return .handled
            }
            .onKeyPress(.downArrow) {
                moveSelection(1)
                return .handled
            }
            .onKeyPress(.return) {
                executeSelected()
                return .handled
            }
            .onKeyPress(.escape) {
                if currentPage != nil { leavePage() } else { dismiss() }
                return .handled
            }
        }
    }

    /// First keyboard index of each command across the flattened sections.
    static func indexByID(_ sections: [CommandSectionModel]) -> [CommandID: Int] {
        var map: [CommandID: Int] = [:]
        for (index, command) in sections.flatMap(\.commands).enumerated() where map[command.id] == nil {
            map[command.id] = index
        }
        return map
    }

    private var sectionSpacing: CGFloat {
        app.appearance.density == .compact ? 10 : 16
    }

    private func moveSelection(_ delta: Int) {
        let commands = flatCommands
        guard !commands.isEmpty else { return }
        selectedIndex = max(0, min(commands.count - 1, selectedIndex + delta))
        HapticEngine.shared.play(.selection)
    }

    private func executeSelected() {
        let commands = flatCommands
        guard selectedIndex >= 0, selectedIndex < commands.count else { return }
        run(commands[selectedIndex])
    }

    private func pageRow(_ page: CommandPage) -> some View {
        Button {
            pageID = page.id
            query = ""
            selectedIndex = 0
            notice = nil
            HapticEngine.shared.play(.navigation)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: page.icon.systemName)
                    .font(.body.weight(.semibold))
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(page.title).font(.body.weight(.medium))
                    Text(page.subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text("\(page.commands.count)").font(.caption).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: .navigation))
        .accessibilityLabel("\(page.title), \(page.commands.count) commands")
        .accessibilityHint("Opens the \(page.title) page in the Command Centre")
        .accessibilityIdentifier("command.page.\(page.id)")
    }

    private func leavePage() {
        pageID = nil
        query = ""
        selectedIndex = 0
        notice = nil
    }

    // MARK: - Favourites (pinned commands)

    /// The pinned strip: one tap runs the command, a long press removes
    /// it. Pins are the user's own curation, stored on this device only.
    private var favouritesStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("FAVOURITES")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 20)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(pinnedCommands) { command in
                        Button {
                            run(command)
                        } label: {
                            Label(command.title, systemImage: command.icon.systemName)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .modulaGlass(in: Capsule(), interactive: true)
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: .navigation))
                        .contextMenu {
                            Button(role: .destructive) {
                                app.commandRecents.unpin(command.id)
                            } label: {
                                Label("Remove from Favourites", systemImage: "pin.slash")
                            }
                        }
                        .accessibilityLabel("Pinned: \(command.title)")
                        .accessibilityHint("Runs the command. Long press to remove it from Favourites.")
                        .accessibilityIdentifier("command.pin.\(command.id.rawValue)")
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.bottom, 8)
        .accessibilityIdentifier("command.favourites")
    }

    /// Long-press menu for any command row: pin it to the Favourites
    /// strip, or take it back off. The store refuses commands that must
    /// not be remembered (share payloads, free-form searches), so those
    /// rows simply never appear in the strip.
    @ViewBuilder
    private func pinMenu(for command: ModulaCommand) -> some View {
        if app.commandRecents.isPinned(command.id) {
            Button(role: .destructive) {
                app.commandRecents.unpin(command.id)
            } label: {
                Label("Remove from Favourites", systemImage: "pin.slash")
            }
        } else {
            Button {
                app.commandRecents.pin(command)
            } label: {
                Label("Pin to Favourites", systemImage: "pin")
            }
        }
    }

    private func run(_ shown: ModulaCommand) {
        // Permission is rechecked here, not trusted from when the row was
        // drawn: an uninstalled module or a signed-out action does not run.
        // The search fallback is built from the typed query and opens
        // Search only, so it has no registry entry to resolve.
        guard let command = shown.id.rawValue == "search.fallback"
            ? shown
            : CommandRegistry.rechecked(shown, capabilities: app.commandCapabilities()) else {
            HapticEngine.shared.play(.failure)
            let message = "\u{201C}\(shown.title)\u{201D} isn\u{2019}t available right now."
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { notice = message }
            AccessibilityNotification.Announcement(message).post()
            return
        }
        // In the central sheet the executor's transition owns the
        // dismissal (queue, clear, run from onDismiss); dismissing here
        // too is what killed the composer it had just queued. Pushed as
        // a route, a route destination first takes this view off the
        // path and a presentation leaves it underneath: dismiss() after
        // either popped the destination just opened.
        let outcome = CommandExecutor.execute(
            command,
            navigation: app.navigation,
            signedIn: app.auth.isSignedIn,
            ownIdentity: app.ownIdentitySharePayload,
            beforeOpeningRoute: { leavePushedCommandForRoute() }
        ) { presentation in
            app.navigation.present(presentation)
        }
        switch outcome {
        case .executed:
            app.commandRecents.record(command)
            HapticEngine.shared.play(.confirmation)
        case .requiresSignIn(let route):
            leavePushedCommandForRoute()
            app.navigation.requestAuthentication(returningTo: route)
        case .unavailable, .unsupported:
            HapticEngine.shared.play(.failure)
            let message = "“\(command.title)” isn’t available right now."
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { notice = message }
            AccessibilityNotification.Announcement(message).post()
        }
    }

    // MARK: - Quick actions (the pull chooser's slots)

    /// The route this sheet is covering. When the sheet is a pushed `.command`
    /// route, the route underneath it; otherwise the current route.
    private var underlyingRoute: AppRoute {
        let current = app.navigation.currentRoute
        guard current == .command else { return current }
        let path = app.navigation.paths[app.navigation.selectedTab] ?? []
        return path.dropLast().last ?? app.navigation.root(for: app.navigation.selectedTab)
    }

    /// Only the two feed tabs have a pull refresh to mirror, so Refresh only
    /// appears over Home and Discover — never a dead button elsewhere.
    private var canRefreshUnderlying: Bool {
        switch underlyingRoute {
        case .home, .discover: true
        default: false
        }
    }

    /// One segmented control for the three modes (plus Lock when App
    /// Lock is on) instead of a row of separate pills. The selection is
    /// momentary: a segment fires its action and the control springs
    /// back to unselected, because these are actions, not a state.
    private var quickActionSegments: [ModulaSegmentedControl<String>.Segment] {
        var items: [ModulaSegmentedControl<String>.Segment] = []
        if canRefreshUnderlying {
            items.append(.init(id: "refresh", title: "Refresh", systemImage: "arrow.clockwise"))
        }
        items.append(.init(id: "search", title: "Search", systemImage: "magnifyingglass"))
        items.append(.init(id: "ai", title: "AI Mode", systemImage: "pencil.and.scribble"))
        // Only when App Lock is on: lock modula straight from the palette.
        if app.appLock.enabled {
            items.append(.init(id: "lock", title: "Lock", systemImage: "lock.fill"))
        }
        return items
    }

    private var quickActions: some View {
        ModulaSegmentedControl(
            segments: quickActionSegments,
            selection: $quickSelection,
            accessibilityLabel: "Quick actions"
        )
        .withoutSelectionHaptic()
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .onChange(of: quickSelection) { _, value in
            guard !value.isEmpty else { return }
            quickSelection = ""
            HapticEngine.shared.play(.navigation)
            switch value {
            case "refresh": refreshUnderlying()
            case "search": openSearch()
            case "ai": openIntelligence()
            case "lock": lockNow()
            default: break
            }
        }
        .accessibilityIdentifier("command.quickActions")
    }

    /// Refreshes the feed underneath the sheet, mirroring that feed's own
    /// pull-to-refresh exactly (same store call, same haptic), then closes so
    /// the refreshed feed is visible.
    private func refreshUnderlying() {
        let route = underlyingRoute
        dismiss()
        switch route {
        case .home(let feedID):
            Task {
                await ModulaToastCenter.shared.runRefresh {
                    if let mode = HomeMode(rawValue: feedID) {
                        await app.home.refresh(mode, signedIn: app.auth.isSignedIn)
                    } else {
                        await app.feeds.refreshFeed(feedID)
                    }
                    await app.stories.refresh()
                }
                HapticEngine.shared.play(.lightImpact)
                ModulaMascotEvent.post(.refresh)
            }
        case .discover(let scope):
            Task {
                await ModulaToastCenter.shared.runRefresh { await app.discover.refresh(scope) }
                HapticEngine.shared.play(.confirmation)
            }
        default:
            break
        }
    }

    private func lockNow() {
        dismiss()
        // Let the sheet start closing so the lock fades in over the shell, not under the sheet.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            app.lockNow()
        }
    }

    /// The pushed route leaving for another route: off the path first,
    /// never a dismiss() after the destination has opened. In the sheet
    /// this is a no-op and the central transition owns the dismissal.
    private func leavePushedCommandForRoute() {
        if isPushedRoute { app.navigation.removePushedCommandRoute() }
    }

    private func openSearch() {
        leavePushedCommandForRoute()
        app.navigation.openWhenPresentationClears(.search(.root(nil)))
    }

    private func openIntelligence() {
        // A presentation: the central transition dismisses the sheet
        // first, and the pushed route stays underneath the new sheet.
        PresentationCoordinator.present(.intelligenceChat, in: app.navigation)
    }

    // MARK: - Live search results (from the retired glass palette)

    /// Debounced live search, as the palette did: 260ms after the last keystroke.
    private func scheduleSearch() {
        searchTask?.cancel()
        let text = trimmed
        guard currentPage == nil, !text.isEmpty else { return }
        searchTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            await app.discover.performSearch(query: text, section: nil)
        }
    }

    // Round 11 speed: generic icon (was AnyView), so SwiftUI can diff result rows structurally while typing.
    private func hitRow<Icon: View>(icon: Icon, title: String, subtitle: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon.frame(width: 32, height: 32).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.medium)).lineLimit(2)
                    if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: .navigation))
    }

    private func personRow(_ hit: SearchHit) -> some View {
        let person = hit.person
        return hitRow(
            icon: ModulaAvatar(initials: String((person?.displayName ?? hit.title).prefix(1)), url: person?.avatarURL, size: 32, name: person?.displayName ?? hit.title),
            title: person?.displayName ?? hit.title,
            subtitle: person.map { "@\($0.handle)" } ?? hit.handle.map { "@\($0)" }
        ) { open(hit) }
    }

    private func postRow(_ hit: SearchHit) -> some View {
        hitRow(
            icon: Image(systemName: "text.bubble").font(.body.weight(.semibold)),
            title: hit.post?.text ?? hit.title,
            subtitle: hit.post?.author.map { "@\($0.handle)" } ?? hit.excerpt
        ) { open(hit) }
    }

    private func moduleRow(_ product: CatalogueProduct) -> some View {
        hitRow(
            icon: ProductArtwork(product: product, size: 32),
            title: product.name,
            subtitle: app.catalogue.installedIDs.contains(product.id) ? "Installed" : "Module"
        ) {
            leavePushedCommandForRoute()
            app.navigation.openWhenPresentationClears(.productHub(.module(product.id, .overview)))
        }
    }

    private func open(_ hit: SearchHit) {
        guard let destination = hit.destination else { return }
        leavePushedCommandForRoute()
        app.navigation.openWhenPresentationClears(destination)
    }
}

struct CommandSearchField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("What do you want to do?", text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused(focused)
                .submitLabel(.go)
                .accessibilityLabel("Search commands")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        // Shared Liquid Glass input surface (design system).
        .modulaGlass(in: Capsule(), interactive: false)
        .accessibilityIdentifier("command.search")
    }
}

struct CommandSectionView<Content: View>: View {
    let title: String
    /// Optional quiet action at the section header's trailing edge
    /// (Recent's Clear). Nil for every other section.
    var headerActionTitle: String? = nil
    var headerAction: (() -> Void)? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title.uppercased())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let headerActionTitle, let headerAction {
                    Button(headerActionTitle, action: headerAction)
                        .font(.caption.weight(.semibold))
                        .accessibilityLabel("\(headerActionTitle) \(title.lowercased())")
                }
            }
            .padding(.leading, 4)
            content
        }
    }
}

struct CommandRow: View {
    @Environment(AppEnvironment.self) private var app
    let command: ModulaCommand
    var selected = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: command.icon.systemName)
                    .font(.body.weight(.semibold))
                    .frame(width: 28, height: 28).frame(minWidth: 44, minHeight: 44).contentShape(Circle())
                    .foregroundStyle(.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(command.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    if let subtitle = command.subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if command.category == .create {
                    Text("Create")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(app.appearance.liveAccent)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(app.appearance.liveAccent.opacity(0.16), in: Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .background(selected ? app.appearance.liveAccent.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(command.title)
        .accessibilityValue("command")
        .accessibilityHint(command.accessibilityHint ?? "")
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("command.row.\(command.id.rawValue)")
    }
}

struct CreateActionPicker: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var showsLive = false
    /// Server capability probe for the Go Live entry (A-D2): the entry
    /// follows the server, not a local flag.
    @State private var liveGate: LiveBroadcastGate?

    private var capabilities: CommandCapabilitySnapshot {
        CommandCapabilitySnapshot(
            signedIn: app.auth.isSignedIn,
            storyCreate: app.stories.capabilities.create,
            messagingSend: app.messaging.capabilities.send,
            inMailCompose: app.inMail.capabilities.send,
            installedModuleIDs: app.catalogue.installedIDs
        )
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(CreateActionRegistry.actions(capabilities: capabilities).filter { $0.availability == .available || $0.availability == .requiresSignIn }) { item in
                    Button {
                        run(item)
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                if let subtitle = item.subtitle {
                                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        } icon: {
                            Image(systemName: item.icon.systemName)
                        }
                    }
                    .disabled(item.availability == .requiresSignIn && !app.auth.isSignedIn)
                    .accessibilityLabel(item.title)
                }
                if liveGate?.canBroadcast == true {
                    Button {
                        showsLive = true
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Go Live")
                                Text("Live video to your followers").font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(.red)
                        }
                    }
                    .accessibilityIdentifier("create.live")
                }
                Button {
                    app.navigation.openWhenPresentationClears(.audioRooms(.list))
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Start an audio room")
                            Text("Live voice with speakers and listeners").font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "waveform").foregroundStyle(.orange)
                    }
                }
                .accessibilityIdentifier("create.audioRoom")
            }
            .fullScreenCover(isPresented: $showsLive) { LiveHostFlow() }
            .task {
                if liveGate == nil {
                    let created = LiveBroadcastGate(client: app.client)
                    liveGate = created
                    await created.load()
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Create")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .keyboardShortcut(.escape, modifiers: [])
                }
            }
        }
        // Detents/chrome come from the central ModulaSheet (shared-sheet step 3).
        .accessibilityIdentifier("create.picker")
        .onAppear { HapticEngine.shared.play(.contextOpen) }
    }

    private func run(_ item: CreateAction) {
        let command = ModulaCommand(
            id: CommandID(rawValue: "create.\(item.id)"),
            title: item.title,
            icon: item.icon,
            category: .create,
            availability: item.availability,
            action: item.action
        )
        // The picker is only ever the central sheet: the executor queues
        // the composer or route, clears the sheet, and onDismiss
        // delivers it. No dismiss() here, or the queued destination dies
        // with the picker (the Create flicker).
        let outcome = CommandExecutor.execute(
            command,
            navigation: app.navigation,
            signedIn: app.auth.isSignedIn,
            ownIdentity: app.ownIdentitySharePayload
        ) { presentation in
            app.navigation.present(presentation)
        }
        if outcome == .executed {
            HapticEngine.shared.play(.confirmation)
        } else if case .requiresSignIn(let route) = outcome {
            app.navigation.requestAuthentication(returningTo: route)
        }
    }
}

