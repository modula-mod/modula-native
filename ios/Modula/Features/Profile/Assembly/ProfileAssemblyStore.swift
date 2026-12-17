import Foundation
import Observation

/// Assembly-profile state for the signed-in account (DESIGN §7): the list,
/// the active binding, and every lifecycle operation. Joins the
/// account-isolation reset funnel via `resetForAccountChange()` — a switched
/// account never sees the previous account's profile list or active profile.
@MainActor @Observable
final class ProfileAssemblyStore {
    private(set) var profiles: [ProfileAssemblySummary] = []
    private(set) var activeProfileId: String?
    private(set) var isLoading = false
    private(set) var lastError: String?
    /// Full detail of the active profile, loaded on activate/refresh so the
    /// Profiles surface can show its arrangement without a second fetch.
    private(set) var activeDetail: ProfileAssemblyDetail?

    @ObservationIgnored private let client: GreenfieldClient
    /// Bumped on account change. loadTask was never assigned, so cancelling
    /// it cancelled nothing and a departing account's in-flight load or
    /// mutation could repopulate this store for the next account.
    @ObservationIgnored private var accountGeneration = 0

    init(client: GreenfieldClient) {
        self.client = client
    }

    var activeSummary: ProfileAssemblySummary? {
        profiles.first { $0.id == activeProfileId }
    }

    func loadIfNeeded() async {
        guard profiles.isEmpty, !isLoading else { return }
        await load()
    }

    func load() async {
        let generation = accountGeneration
        isLoading = true
        defer { if generation == accountGeneration { isLoading = false } }
        do {
            let result = try await client.listAssemblyProfiles()
            guard generation == accountGeneration else { return }
            profiles = result.profiles
            activeProfileId = result.activeProfileId
            lastError = nil
            if let activeProfileId {
                let detail = try? await client.assemblyProfile(id: activeProfileId)
                guard generation == accountGeneration else { return }
                activeDetail = detail
            } else {
                activeDetail = nil
            }
        } catch {
            guard generation == accountGeneration else { return }
            lastError = Self.message(error, fallback: "Unable to load arrangements.")
        }
    }

    @discardableResult
    func createBlank(name: String) async -> ProfileAssemblyDetail? {
        await mutate { try await client.createAssemblyProfile(name: name) }
    }

    /// Import from a picked file. The 256 KiB cap is enforced here as well
    /// as on the server; the parsed document is posted verbatim.
    @discardableResult
    func importPackage(name: String, fileData: Data) async -> ProfileAssemblyDetail? {
        guard fileData.count <= 256 * 1024 else {
            lastError = "That file is larger than the 256 KB arrangement-package limit."
            return nil
        }
        guard let package = try? JSONDecoder().decode(JSONValue.self, from: fileData) else {
            lastError = "That file is not an arrangement package."
            return nil
        }
        return await mutate { try await client.importAssemblyProfile(name: name, package: package) }
    }

    @discardableResult
    func duplicate(id: String, name: String) async -> ProfileAssemblyDetail? {
        await mutate { try await client.duplicateAssemblyProfile(name: name, fromProfileId: id) }
    }

    @discardableResult
    func rename(id: String, name: String, expectedVersion: Int) async -> ProfileAssemblyDetail? {
        await mutate {
            try await client.patchAssemblyProfile(id: id, name: name, expectedVersion: expectedVersion)
        }
    }

    @discardableResult
    func setVisibility(id: String, isPublic: Bool, expectedVersion: Int) async -> ProfileAssemblyDetail? {
        await mutate {
            try await client.patchAssemblyProfile(
                id: id, visibility: isPublic ? "public" : "private", expectedVersion: expectedVersion
            )
        }
    }

    func delete(id: String) async {
        let generation = accountGeneration
        do {
            try await client.deleteAssemblyProfile(id: id)
            guard generation == accountGeneration else { return }
            profiles.removeAll { $0.id == id }
            if activeProfileId == id {
                activeProfileId = nil
                activeDetail = nil
            }
            lastError = nil
        } catch {
            lastError = Self.message(error, fallback: "Unable to delete that arrangement.")
        }
    }

    /// Activate on the server, then apply locally. Capture of the outgoing
    /// profile happens inside the applier, before the switch.
    @discardableResult
    func activate(id: String, applier: ProfileAssemblyApplier) async -> ProfileAssemblyDetail? {
        let generation = accountGeneration
        do {
            let outgoingId = activeProfileId
            let detail = try await client.activateAssemblyProfile(id: id)
            guard generation == accountGeneration else { return nil }
            activeProfileId = detail.id
            activeDetail = detail
            lastError = nil
            await applier.apply(detail, capturingOutgoing: outgoingId, store: self)
            guard generation == accountGeneration else { return nil }
            await load()
            return detail
        } catch {
            lastError = Self.message(error, fallback: "Unable to switch arrangements.")
            return nil
        }
    }

    /// Writes the exported package to a temp file and returns its URL for
    /// sharing. The file holds the server's exact bytes (DESIGN §7).
    func exportFile(id: String, name: String) async -> URL? {
        do {
            let data = try await client.exportAssemblyProfileData(id: id)
            let safeName = name.components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }.joined(separator: "-")
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(safeName.isEmpty ? "profile" : safeName).modula-profile.json")
            try data.write(to: url, options: [.atomic])
            lastError = nil
            return url
        } catch {
            lastError = Self.message(error, fallback: "Unable to export that arrangement.")
            return nil
        }
    }

    func publicProfiles(handle: String) async -> [PublicAssemblySummary] {
        do {
            return try await client.publicAssemblies(handle: handle)
        } catch {
            lastError = Self.message(error, fallback: "Unable to find public arrangements for that handle.")
            return []
        }
    }

    @discardableResult
    func fork(handle: String, sourceProfileId: String, name: String?) async -> ProfileAssemblyDetail? {
        await mutate { try await client.forkAssemblyProfile(handle: handle, sourceProfileId: sourceProfileId, name: name) }
    }

    /// Capture helper for the applier: replace a profile's stored sections.
    func capture(id: String, detail: ProfileAssemblyDetail) async {
        let generation = accountGeneration
        do {
            let updated = try await client.patchAssemblyProfile(
                id: id, identity: detail.identity, assembly: detail.assembly,
                settings: detail.settings, expectedVersion: detail.summary.version
            )
            guard generation == accountGeneration else { return }
            if let index = profiles.firstIndex(where: { $0.id == id }) {
                profiles[index] = updated.summary
            }
            if activeProfileId == id { activeDetail = updated }
        } catch {
            // Capture is best-effort on switch-out: a conflict means another
            // device already saved a newer snapshot; the switch still runs.
            // Deliberately no `lastError`: the activation itself succeeded,
            // and surfacing the capture failure made Set Active look failed.
            _ = error
        }
    }

    func detail(id: String) async -> ProfileAssemblyDetail? {
        do {
            return try await client.assemblyProfile(id: id)
        } catch {
            lastError = Self.message(error, fallback: "Unable to load that arrangement.")
            return nil
        }
    }

    /// Account-isolation funnel (DESIGN §4): everything in-memory goes.
    func resetForAccountChange() {
        accountGeneration &+= 1
        profiles = []
        activeProfileId = nil
        activeDetail = nil
        isLoading = false
        lastError = nil
    }

    private func mutate(_ operation: () async throws -> ProfileAssemblyDetail) async -> ProfileAssemblyDetail? {
        let generation = accountGeneration
        do {
            let detail = try await operation()
            guard generation == accountGeneration else { return nil }
            if let index = profiles.firstIndex(where: { $0.id == detail.id }) {
                profiles[index] = detail.summary
            } else {
                profiles.append(detail.summary)
            }
            lastError = nil
            return detail
        } catch {
            lastError = Self.message(error, fallback: "That didn't work. Try again.")
            return nil
        }
    }

    static func message(_ error: Error, fallback: String) -> String {
        if case APIError.rejected(_, let code) = error {
            switch code {
            case "VALIDATION_FAILED": return "That didn't look right. Check it and try again."
            case "CONFLICT": return "That arrangement changed elsewhere. Reload and try again."
            case "NOT_FOUND": return "That arrangement isn't available."
            case "RATE_LIMITED": return "Too many attempts. Try again in a few minutes."
            case "UNAUTHENTICATED": return "Sign in again to continue."
            default: break
            }
        }
        return fallback
    }
}

/// The owner's live profile-tab store (DESIGN §10.4): the strip editor and
/// the applier both work through this, never through raw client calls, so
/// ordering/hidden state stays consistent. Also joins the reset funnel.
@MainActor @Observable
final class ProfileTabStore {
    private(set) var tabs: [ProfileTabDto] = []
    private(set) var isLoading = false
    private(set) var lastError: String?

    @ObservationIgnored private let client: GreenfieldClient

    init(client: GreenfieldClient) {
        self.client = client
    }

    var visibleTabs: [ProfileTabDto] { tabs.filter { !$0.hidden } }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            tabs = try await client.listOwnProfileTabs()
            lastError = nil
        } catch {
            lastError = ProfileAssemblyStore.message(error, fallback: "Unable to load identity tabs.")
        }
    }

    @discardableResult
    func create(kind: String, title: String, icon: String?, target: ProfileTabTarget) async -> ProfileTabDto? {
        do {
            let tab = try await client.createProfileTab(kind: kind, title: title, icon: icon, target: target)
            tabs.append(tab)
            lastError = nil
            return tab
        } catch {
            lastError = ProfileAssemblyStore.message(error, fallback: "Unable to create that tab.")
            return nil
        }
    }

    func rename(_ tab: ProfileTabDto, title: String) async {
        await patch(tab, title: title)
    }

    func setHidden(_ tab: ProfileTabDto, hidden: Bool) async {
        await patch(tab, hidden: hidden)
    }

    func retarget(_ tab: ProfileTabDto, target: ProfileTabTarget) async {
        await patch(tab, target: target)
    }

    private func patch(_ tab: ProfileTabDto, title: String? = nil, hidden: Bool? = nil, target: ProfileTabTarget? = nil) async {
        do {
            let updated = try await client.patchProfileTab(
                id: tab.id, title: title, target: target, hidden: hidden, expectedVersion: tab.version
            )
            if let index = tabs.firstIndex(where: { $0.id == tab.id }) { tabs[index] = updated }
            lastError = nil
        } catch {
            lastError = ProfileAssemblyStore.message(error, fallback: "Unable to update that tab.")
        }
    }

    func reorder(to orderedIds: [String]) async {
        do {
            tabs = try await client.reorderProfileTabs(tabIds: orderedIds)
            lastError = nil
        } catch {
            lastError = ProfileAssemblyStore.message(error, fallback: "Unable to reorder tabs.")
            await load()
        }
    }

    func delete(_ tab: ProfileTabDto) async {
        guard !tab.isBuiltin else {
            lastError = "Built-in tabs can't be deleted — hide the tab instead."
            return
        }
        do {
            try await client.deleteProfileTab(id: tab.id)
            tabs.removeAll { $0.id == tab.id }
            lastError = nil
        } catch {
            lastError = ProfileAssemblyStore.message(error, fallback: "Unable to delete that tab.")
        }
    }

    func resetForAccountChange() {
        tabs = []
        isLoading = false
        lastError = nil
    }
}

/// Capture-then-apply for profile switches (DESIGN §4/§7/§10.3).
///
/// Capture (switch-out): the live arrangement — Board widget ids from
/// `BoardStore`, the server appearance + app preferences, and the live
/// profile-tab set — is written back into the outgoing profile. The merged
/// server validator rejects `assembly.profileTabs` inside a profile PATCH,
/// and the live tab store IS the tab source of truth, so tabs need no
/// capture write: they already live server-side in the tab store.
///
/// Apply (switch-in):
/// - Board: the profile's widget ids replace the live Board layout through
///   `BoardStore.restore` (known kinds only) and are synced to the server
///   Board store with optimistic concurrency.
/// - Appearance / preferences: PATCHed to the live server stores, and the
///   shareable subset is mirrored into the local `AppearanceStore`.
/// - Shell tabs: assembly tab ids that name an `AppTab` re-point the local
///   navigation customisation (`AppearanceStore.tabBar`); unknown ids are
///   ignored (honest degradation, DESIGN §2).
/// - Profile tabs: REPLACED — see `applyProfileTabs`.
@MainActor
final class ProfileAssemblyApplier {
    private let client: GreenfieldClient
    private let appearance: AppearanceStore
    private let collections: CollectionStore
    private let feeds: FeedsStore
    private let catalogue: ProductHubStore
    private let tabStore: ProfileTabStore

    init(
        client: GreenfieldClient, appearance: AppearanceStore,
        collections: CollectionStore, feeds: FeedsStore,
        catalogue: ProductHubStore, tabStore: ProfileTabStore
    ) {
        self.client = client
        self.appearance = appearance
        self.collections = collections
        self.feeds = feeds
        self.catalogue = catalogue
        self.tabStore = tabStore
    }

    func apply(_ detail: ProfileAssemblyDetail, capturingOutgoing outgoingId: String?, store: ProfileAssemblyStore) async {
        if let outgoingId, outgoingId != detail.id {
            await captureOutgoing(id: outgoingId, store: store)
        }
        await applyBoard(detail.assembly.boardWidgetIds)
        await applySettings(detail.settings)
        applyShellTabs(detail.assembly.tabs)
        await applyProfileTabs(from: detail)
    }

    // MARK: Capture

    /// The profile-package validator only accepts lowercase ids
    /// (`^[a-z0-9][a-z0-9._-]{0,79}$`), unique, at most 48 — while
    /// `BoardWidgetKind` raw values are camelCase (`worldClock`) and a
    /// multi-page Board can repeat a kind. Sending raw values made every
    /// switch-out capture fail validation. Wire form is kebab-case.
    static func boardWidgetWireIDs(_ kinds: [BoardWidgetKind]) -> [String] {
        var seen = Set<String>()
        var ids: [String] = []
        for kind in kinds {
            var id = ""
            for character in kind.rawValue {
                if character.isUppercase {
                    id.append("-")
                    id.append(contentsOf: character.lowercased())
                } else {
                    id.append(character)
                }
            }
            if seen.insert(id).inserted { ids.append(id) }
            if ids.count == 48 { break }
        }
        return ids
    }

    /// Inverse of `boardWidgetWireIDs`; also accepts a legacy camelCase
    /// raw value so an older stored document still applies.
    static func boardWidgetKind(wireID: String) -> BoardWidgetKind? {
        if let kind = BoardWidgetKind(rawValue: wireID) { return kind }
        let parts = wireID.split(separator: "-")
        guard let first = parts.first else { return nil }
        let raw = String(first) + parts.dropFirst().map { $0.prefix(1).uppercased() + String($0.dropFirst()) }.joined()
        return BoardWidgetKind(rawValue: raw)
    }

    private func captureOutgoing(id: String, store: ProfileAssemblyStore) async {
        guard let current = await store.detail(id: id) else { return }
        var captured = current
        captured.assembly.boardWidgetIds = Self.boardWidgetWireIDs(
            BoardStore.shared.layout.pages.flatMap(\.widgets).map(\.kind)
        )
        if let serverAppearance = try? await client.serverAppearance() {
            captured.settings.appearance = serverAppearance
        }
        let preferences = await (try? client.serverAppPreferences()) ?? [:]
        if !preferences.isEmpty { captured.settings.preferences = preferences }
        await store.capture(id: id, detail: captured)
    }

    // MARK: Board

    private func applyBoard(_ widgetIds: [String]) async {
        let kinds = widgetIds.compactMap(Self.boardWidgetKind(wireID:))
        if !kinds.isEmpty {
            let widgets = kinds.map { BoardWidget(kind: $0, size: .medium) }
            BoardStore.shared.restore(BoardLayout(pages: [BoardPage(name: "Board", widgets: widgets)]))
            BoardStore.shared.flush()
        }
        // Server sync: the live Board store is per-account (DESIGN §4).
        if let live = try? await client.boardLayout() {
            _ = try? await client.patchBoardLayout(boardWidgetIds: widgetIds, expectedVersion: live.version)
        }
    }

    // MARK: Settings

    private func applySettings(_ settings: ProfilePackageSettings) async {
        if let appearance = settings.appearance {
            _ = try? await client.patchServerAppearance(appearance)
            mirrorAppearance(appearance)
        }
        if let preferences = settings.preferences, !preferences.isEmpty {
            _ = try? await client.patchServerAppPreferences(preferences)
        }
    }

    /// Mirrors the shareable appearance subset into the local store using
    /// the closest local vocabulary; values with no local equivalent are
    /// left untouched rather than approximated silently in the other
    /// direction (the server copy above is the portable truth).
    private func mirrorAppearance(_ server: ProfilePackageAppearance) {
        switch server.mode {
        case "light": appearance.theme = .light
        case "dark", "dim", "oled":
            appearance.theme = .dark
            appearance.darkStyle = server.mode == "oled" ? .oled : (server.mode == "dim" ? .dim : .standard)
        case "system": appearance.theme = .system
        default:
            // The server vocabulary is light / dark / dim / oled today;
            // it has no Paper, Midnight, Forest or Plum yet. A mode this
            // build does not know leaves the person's local canvas
            // alone rather than snapping it to System.
            break
        }
        if let custom = server.customAccent {
            appearance.selectCustomAccent(hex: custom)
        } else if let accent = AppearanceStore.Accent(rawValue: server.accentId) {
            appearance.selectNamedAccent(accent)
        }
        switch server.textScale {
        case ..<0.97: appearance.textSize = .compact
        case 1.03...: appearance.textSize = .large
        default: appearance.textSize = .standard
        }
        if server.reduceTransparency {
            appearance.contrastTransparency = .reduceTransparency
        } else if server.increaseContrast {
            appearance.contrastTransparency = .higherContrast
        } else {
            appearance.contrastTransparency = .standard
        }
    }

    // MARK: Shell tabs

    private func applyShellTabs(_ tabs: [ProfileAssemblyTabRef]) {
        let appTabs = tabs.compactMap { AppTab(rawValue: $0.id) }
        guard !appTabs.isEmpty else { return }
        appearance.tabBar = AppTab.sanitizedBar(appTabs)
    }

    // MARK: Profile tabs — §10.3 replace semantics

    /// WIRING FINDING (verified against the merged server, main 5ba619e6):
    /// the server's apply path, `ProfileTabsService.importTabs`, APPENDS —
    /// it inserts each imported custom tab at max(position)+1 and never
    /// removes the owner's existing custom tabs (it only updates built-in
    /// hidden flags). It is also not exposed over HTTP: no route calls it.
    /// DESIGN §10.3 intends the profile's tab set to REPLACE the live set,
    /// so the replacement is implemented here, client-side, over the
    /// profile-tabs endpoints:
    /// 1. Resolve each section entry against the owner's own content
    ///    (collection by name, feed by title, module by installed id,
    ///    link verbatim). Unresolvable entries are created hidden with
    ///    `unresolved` kept in the local editor state — the server create
    ///    endpoint validates targets against real contracts, so an
    ///    unresolved entry cannot be created server-side; it is surfaced
    ///    in the editor as "Not linked" from the profile detail instead
    ///    (see `ProfileAssemblyDetail.assembly.profileTabs`), and becomes
    ///    a real tab only when the owner picks a target.
    /// 2. Delete live custom tabs the profile does not contain.
    /// 3. Create the profile's resolvable custom tabs that are missing.
    /// 4. Patch built-in hidden flags to match, then rewrite the order.
    func applyProfileTabs(from detail: ProfileAssemblyDetail) async {
        guard let section = detail.assembly.profileTabs else {
            // Profiles whose document carries no tab section (everything the
            // current server composes) leave the live tab set untouched:
            // the live store is the source of truth for tabs (DESIGN §10.3
            // capture rule), so there is nothing to replace from.
            return
        }
        await tabStore.load()
        await collections.refresh()
        await feeds.loadMyFeedsIfNeeded()

        let resolved = resolve(section)
        let liveCustoms = tabStore.tabs.filter { !$0.isBuiltin }
        let wantedKeys = Set(resolved.map(\.matchKey))

        for tab in liveCustoms where !wantedKeys.contains(Self.matchKey(for: tab)) {
            await tabStore.delete(tab)
        }
        for entry in resolved {
            if liveCustoms.contains(where: { Self.matchKey(for: $0) == entry.matchKey }) { continue }
            guard let target = entry.creatableTarget else { continue }
            _ = await tabStore.create(kind: entry.entry.kind, title: entry.entry.title, icon: entry.entry.icon, target: target)
        }
        // Built-in hidden flags follow the profile.
        for entry in section where entry.kind == "builtin" {
            if let live = tabStore.tabs.first(where: { $0.builtinKey == entry.builtinKey }),
               live.hidden != entry.hidden {
                await tabStore.setHidden(live, hidden: entry.hidden)
            }
        }
        // Order: profile order first (by match key), any survivors after.
        await tabStore.load()
        var ordered: [String] = []
        for entry in section {
            let key = entry.kind == "builtin" ? "builtin:\(entry.builtinKey ?? "")" : ResolvedTab(entry: entry, collections: [], feeds: [], installed: []).matchKey
            if let live = tabStore.tabs.first(where: { Self.matchKey(for: $0) == key || $0.builtinKey == entry.builtinKey && entry.kind == "builtin" }),
               !ordered.contains(live.id) {
                ordered.append(live.id)
            }
        }
        for tab in tabStore.tabs where !ordered.contains(tab.id) { ordered.append(tab.id) }
        if ordered.count == tabStore.tabs.count, !ordered.isEmpty {
            await tabStore.reorder(to: ordered)
        }
    }

    private struct ResolvedTab {
        var entry: ProfileTabSectionEntry
        var collections: [ModulaCollection]
        var feeds: [ModulaFeed]
        var installed: Set<String>

        var matchKey: String {
            switch entry.kind {
            case "collection": return "collection:\(entry.target.collectionName?.lowercased() ?? "")"
            case "feed": return "feed:\(entry.target.feedTitle?.lowercased() ?? "")"
            case "module": return "module:\(entry.target.moduleId ?? "")"
            case "link": return "link:\(entry.target.url ?? "")"
            default: return "\(entry.kind):\(entry.title)"
            }
        }

        /// The target to create with, re-pointed at the owner's own content
        /// (§10.3). Nil when unresolvable — the entry stays hidden +
        /// unresolved in the editor, never pointing at someone else's ids.
        var creatableTarget: ProfileTabTarget? {
            switch entry.kind {
            case "collection":
                guard let name = entry.target.collectionName,
                      let own = collections.first(where: { $0.name.lowercased() == name.lowercased() })
                else { return nil }
                return ProfileTabTarget(collectionId: own.id, collectionName: own.name)
            case "feed":
                guard let title = entry.target.feedTitle,
                      let own = feeds.first(where: { $0.title.lowercased() == title.lowercased() && $0.isCustom })
                else { return nil }
                return ProfileTabTarget(feedId: own.id, feedTitle: own.title)
            case "module":
                guard let moduleId = entry.target.moduleId, installed.contains(moduleId) else { return nil }
                return ProfileTabTarget(moduleId: moduleId)
            case "link":
                guard let url = entry.target.url else { return nil }
                return ProfileTabTarget(url: url)
            default:
                return nil
            }
        }
    }

    private func resolve(_ section: [ProfileTabSectionEntry]) -> [ResolvedTab] {
        section.filter { $0.kind != "builtin" }.map {
            ResolvedTab(entry: $0, collections: collections.collections, feeds: feeds.myFeeds, installed: catalogue.installedIDs)
        }
    }

    private static func matchKey(for tab: ProfileTabDto) -> String {
        switch tab.kind {
        case "collection": return "collection:\(tab.target.collectionName?.lowercased() ?? "")"
        case "feed": return "feed:\(tab.target.feedTitle?.lowercased() ?? "")"
        case "module": return "module:\(tab.target.moduleId ?? "")"
        case "link": return "link:\(tab.target.url ?? "")"
        default: return "\(tab.kind):\(tab.title)"
        }
    }
}
