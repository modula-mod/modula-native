import SwiftUI
import UIKit

/// A tab a module can contribute to the composer media panel (the + in the tab row).
/// The panel reads the registry when it renders; `PanelExtensionFeedStore` feeds it
/// from the server's composerPanel contributions, and hand-registered (first-party /
/// test) extensions can sit beside those. Registration is in-memory only and happens
/// on the main actor; the observed feed re-renders an open panel when a refresh lands.
struct ModulaMediaPanelExtension: Hashable {
    let id: String
    let title: String
    let systemImage: String
    let content: () -> AnyView
    /// Surfaces this tab may appear on. Chat first (coordinator decision 5);
    /// other surfaces opt in by declaring them.
    let surfaces: Set<PanelExtensionSurface>
    /// Insert-only capabilities this tab declares (`composer.insertText`,
    /// `composer.insertMedia`). Gated by the feed against
    /// the insert-only set; any other capability keeps the whole
    /// contribution out of the registry.
    let capabilities: Set<String>
    /// Declarative pick list the host renders (host-mediated rendering:
    /// never raw composer access, no downloaded executable JS). Empty for
    /// hand-fed extensions, which render `content()` instead.
    let items: [PanelExtensionItem]
    /// Host-provided pick handler, set by the panel from its `onPanelPick`.
    /// Nil while no surface wires a handler: the grid renders disabled.
    var onPick: ((PanelExtensionPick) -> Void)? = nil
    /// Owning module, for the Extensions section in Settings. Nil for
    /// hand-fed (test / first-party) extensions.
    let moduleID: String?
    let moduleVersion: String?


    /// Explicit memberwise init: the synthesized one omits `let` properties
    /// with defaults (surfaces, capabilities, items, moduleID, moduleVersion),
    /// so the feed — which must set them — needs this.
    init(
        id: String,
        title: String,
        systemImage: String,
        content: @escaping () -> AnyView,
        surfaces: Set<PanelExtensionSurface> = [.chat],
        capabilities: Set<String> = [],
        items: [PanelExtensionItem] = [],
        onPick: ((PanelExtensionPick) -> Void)? = nil,
        moduleID: String? = nil,
        moduleVersion: String? = nil
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.content = content
        self.surfaces = surfaces
        self.capabilities = capabilities
        self.items = items
        self.onPick = onPick
        self.moduleID = moduleID
        self.moduleVersion = moduleVersion
    }

    /// Equality and hashing are by id only: re-registering an extension (e.g. after a
    /// module update) replaces it without breaking a selected tab.
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

/// The in-memory registry of panel tabs contributed by modules, fed by
/// `PanelExtensionFeedStore`. While it is empty the + opens an honest empty state.
@MainActor
enum ModulaMediaPanelExtensionRegistry {
    private static var registered: [ModulaMediaPanelExtension] = []

    static var extensions: [ModulaMediaPanelExtension] { registered }

    /// Tabs for one composer surface only. A tab registered for chat never
    /// appears in comments, creation or stories until it declares them.
    static func extensions(for surface: PanelExtensionSurface) -> [ModulaMediaPanelExtension] {
        registered.filter { $0.surfaces.contains(surface) }
    }

    /// Tabs a surface may actually offer. A declarative item tab needs a wired
    /// pick handler or it is a dead, fully disabled grid (stories today), so it
    /// is excluded when the surface has none. Hand-registered tabs render their
    /// own content and stay. The tab row and the + sheet both read this, so the
    /// sheet can never offer a tab the row refused.
    static func extensions(for surface: PanelExtensionSurface, canPickDeclarative: Bool) -> [ModulaMediaPanelExtension] {
        extensions(for: surface).filter { $0.items.isEmpty || canPickDeclarative }
    }

    /// Registers an extension, replacing any previous registration with the same id.
    static func register(_ ext: ModulaMediaPanelExtension) {
        if let index = registered.firstIndex(where: { $0.id == ext.id }) {
            registered[index] = ext
        } else {
            registered.append(ext)
        }
    }

    static func unregister(id: String) {
        registered.removeAll { $0.id == id }
    }
}

/// The sheet behind the panel's + button: the registered extension tabs, or the honest
/// empty state while none are registered. The empty state speaks the panel's own
/// language — glass disc icon, headline, supporting copy, capsule Done — centred in a
/// medium detent, instead of a bare list lost in a tall white sheet.
struct ModulaMediaPanelExtensionsSheet: View {
    /// Composer surface this sheet lists tabs for. The panel passes its own.
    var surface: PanelExtensionSurface = .chat
    /// Whether the surface wired a pick handler. Fails closed: without one,
    /// declarative tabs are not listed here either, exactly as in the tab row.
    var canPickDeclarative: Bool = false
    var onSelect: (ModulaComposerMediaPanel.PanelTab) -> Void
    @Environment(\.dismiss) private var dismiss

    private var listed: [ModulaMediaPanelExtension] {
        ModulaMediaPanelExtensionRegistry.extensions(for: surface, canPickDeclarative: canPickDeclarative)
    }

    var body: some View {
        VStack(spacing: ModulaSpacing.md) {
            if listed.isEmpty {
                Spacer(minLength: 0)
                VStack(spacing: 10) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 60, height: 60)
                        .modulaGlass(in: Circle(), interactive: false, specular: true)
                    Text("Panel extensions")
                        .font(.headline)
                    Text("No extensions can be used here yet — modules can add tabs to this panel.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 280)
                }
                Spacer(minLength: 0)
            } else {
                Text("Panel extensions")
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(listed, id: \.id) { ext in
                            Button {
                                onSelect(.extensionTab(ext))
                            } label: {
                                Label(ext.title, systemImage: ext.systemImage)
                                    .font(.callout.weight(.semibold))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("composer.panel.extension.\(ext.id)")
                        }
                    }
                }
            }
            Button("Done") { dismiss() }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, ModulaSpacing.md)
                .frame(height: 36)
                .modulaGlass(in: Capsule())
                .accessibilityIdentifier("composer.panel.extensions.done")
        }
        .padding(ModulaSpacing.md)
    }
}



// MARK: - Panel extension declarations (server-fed)

/// Composer surface a panel tab may appear on. Chat first; other surfaces
/// opt in by declaring them (coordinator decision 5).
enum PanelExtensionSurface: String, Codable, Hashable, Sendable, CaseIterable {
    case chat, comments, creation, stories
}

/// A pick a panel tab reports to the host. The host applies it to the
/// composer; the tab never touches the composer itself. `.media` carries a
/// URL the host resolves — in chat it is inserted as text, exactly like a
/// GIF pick today (see `MessageComposer`).
enum PanelExtensionPick: Hashable, Sendable {
    case text(String)
    case media(URL)
}

/// One declarative pickable item in a panel tab, rendered by the host.
struct PanelExtensionItem: Hashable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable { case text, media }

    let id: String
    let title: String
    let kind: Kind
    /// For `.text`: the literal text inserted on pick.
    let text: String?
    /// For `.media`: the image shown and the URL reported on pick.
    let imageURL: URL?

    /// Failable decode from a manifest item. An invalid item is skipped by
    /// the caller, never guessed: `.text` needs non-empty `text`, `.media`
    /// needs an `https` `imageURL`.
    init?(json: JSONValue) {
        guard let id = json["id"]?.string, !id.isEmpty, id.count <= 128,
              let title = json["title"]?.string, !title.isEmpty, title.count <= 120,
              let kindRaw = json["kind"]?.string,
              let kind = Kind(rawValue: kindRaw) else { return nil }
        self.id = id
        self.title = title
        self.kind = kind
        switch kind {
        case .text:
            guard let text = json["text"]?.string, !text.isEmpty, text.count <= 2000 else { return nil }
            self.text = text
            self.imageURL = nil
        case .media:
            guard let urlString = json["imageURL"]?.string,
                  let url = URL(string: urlString), url.scheme == "https", url.host != nil, url.user == nil, url.password == nil else { return nil }
            self.text = nil
            self.imageURL = url
        }
    }
}

/// Host rendering of a declarative panel tab: a grid of pick buttons.
/// No downloaded code runs here — items are data, the host renders them.
struct ModulaPanelExtensionItemGrid: View {
    let items: [PanelExtensionItem]
    var onPick: ((PanelExtensionPick) -> Void)? = nil

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                ForEach(items) { item in
                    Button { pick(item) } label: {
                        VStack(spacing: 6) {
                            if item.kind == .media, let url = item.imageURL {
                                // Conscious privacy call: the preview loads the
                                // module-declared https URL directly, so its host
                                // sees the request — but only after the person
                                // opens this enabled module's tab. Picking the
                                // item downloads through the bounded, validated
                                // path in creation and comments (chat inserts
                                // the URL as text), never this preview.
                                AsyncImage(url: url) { phase in
                                    switch phase {
                                    case .success(let image): image.resizable().scaledToFit()
                                    default: Image(systemName: "photo").foregroundStyle(.secondary)
                                    }
                                }
                                .frame(width: 56, height: 56)
                            } else {
                                Text(item.text ?? item.title)
                                    .font(.callout)
                                    .lineLimit(3)
                            }
                            Text(item.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, minHeight: 88)
                        .padding(8)
                    }
                    .buttonStyle(.plain)
                    .modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
                    .disabled(onPick == nil)
                    .accessibilityIdentifier("composer.panel.extension.item.\(item.id)")
                }
            }
            .padding(.horizontal, ModulaSpacing.sm)
            .padding(.top, 4)
        }
    }

    private func pick(_ item: PanelExtensionItem) {
        switch item.kind {
        case .text:
            if let text = item.text { onPick?(.text(text)) }
        case .media:
            if let url = item.imageURL { onPick?(.media(url)) }
        }
    }
}

/// One row of `GET /v1/modules/contributions` (server `contribution-service.ts`
/// `list()`). The server returns the envelope `data` array; the client
/// unwraps it (see `GreenfieldClient.moduleContributions()`).
struct ModuleContribution: Hashable, Sendable {
    let moduleId: String
    let version: String?
    let type: String
    /// Contribution key, unique per module; the panel extension id.
    let id: String
    /// The contribution manifest JSONB — for a `composerPanel` row, the
    /// panel declaration (title, systemImage, surface, capabilities, items).
    /// Server contract: Standard 2.1 composerPanels, migration 139.
    /// Unknown fields are ignored; a row missing
    /// the fields below decodes as nil and is skipped, never faked.
    let manifest: JSONValue
    /// The server's availability verdict. Not sufficient on its own for a
    /// panel tab: composerPanel rows are stored with execution_required =
    /// false, so this stays true while the module installation is disabled.
    let available: Bool
    let disabledReason: String?
    let installationStatus: String?
    /// The account's own on/off preference for this contribution (server
    /// D6), already folded with the manifest default.
    let enabled: Bool

    /// Registry id: module-namespaced, so two modules can use the same
    /// contribution key without colliding or stealing selection.
    var extensionID: String { moduleId + "." + id }

    /// Equality and hashing are by module + contribution key (the identity),
    /// like `ModulaMediaPanelExtension`: the manifest is data, not identity,
    /// and `JSONValue` is not `Hashable`.
    func hash(into hasher: inout Hasher) {
        hasher.combine(moduleId)
        hasher.combine(id)
    }
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.moduleId == rhs.moduleId && lhs.id == rhs.id
    }

    init?(json: JSONValue) {
        guard let moduleId = json["moduleId"]?.string,
              let type = json["type"]?.string,
              let id = json["id"]?.string else { return nil }
        self.moduleId = moduleId
        self.version = json["version"]?.string
        self.type = type
        self.id = id
        self.manifest = json["manifest"] ?? .null
        self.available = json["available"]?.bool ?? false
        self.disabledReason = json["disabledReason"]?.string
        self.installationStatus = json["installationStatus"]?.string
        self.enabled = json["enabled"]?.bool ?? self.available
    }
}

/// Server feed for composer panel extensions: fetches
/// `GET /v1/modules/contributions`, keeps the enabled `composerPanel` rows
/// in the registry, and holds the full row list for the Extensions section
/// in Settings (which must also show disabled rows). Single feed source of
/// truth for the panel and the section.
@MainActor @Observable
final class PanelExtensionFeedStore {
    static let shared = PanelExtensionFeedStore()

    /// All contribution rows from the last fetch (every type), in server
    /// order (by contribution key).
    private(set) var contributions: [ModuleContribution] = []
    /// Ids this store registered in `ModulaMediaPanelExtensionRegistry`,
    /// so a refresh can replace exactly its own rows and never touch
    /// hand-registered extensions.
    private var fedIDs: Set<String> = []
    @ObservationIgnored private var lastRefresh: Date?
    /// Bumped when a refresh starts and on account reset. A refresh applies
    /// its rows only while its generation is still current, so a fetch that
    /// was in flight across a reset can never re-register the previous
    /// account's tabs, and concurrent refreshes resolve newest-wins instead
    /// of an older response resurrecting a just-disabled tab.
    @ObservationIgnored private var refreshGeneration = 0
    /// Installation generation the current rows were fetched at. An install,
    /// update, rollback or uninstall bumps the shared generation, so the
    /// throttled panel path refetches on the next open instead of hiding a
    /// new composer panel (or keeping a removed one) for up to a minute.
    @ObservationIgnored private var fetchedInstallationGeneration: Int?

    /// Panel rows only, for the Extensions section.
    var panelContributions: [ModuleContribution] {
        contributions.filter { $0.type == "composerPanel" }
    }

    /// Pure mapping, no network: row → registry extension. Returns nil for
    /// any row that must not become a tab (wrong type, not available,
    /// module not enabled, unsupported capability, unparsable manifest).
    /// Fails closed: a row we cannot understand is skipped, never guessed.
    static func panelExtension(from row: ModuleContribution) -> ModulaMediaPanelExtension? {
        // installationStatus must be exactly "enabled", checked natively and
        // fail-closed on nil or any other server status (disabled,
        // installedDisabled, quarantined, failed, ...). available alone
        // cannot carry this: composerPanel declarations have no
        // executionRequired field, the server stores execution_required =
        // false, and contribution-service then reports available = true even
        // for a disabled installation. enabled is checked too so a stale row
        // cannot resurrect a tab the account turned off.
        guard row.type == "composerPanel", row.installationStatus == "enabled",
              row.available, row.enabled else { return nil }
        let manifest = row.manifest
        guard let title = manifest["title"]?.string, !title.isEmpty, title.count <= 80 else { return nil }
        // Insert-only, and only those two: a panel declaration naming any other
        // capability (secureStorage, share, a read path) is refused whole, even
        // if the host supports it elsewhere. Items are then kept only where the
        // matching insert capability was declared.
        let capabilities = Set(manifest["capabilities"]?.array?.compactMap(\.string) ?? [])
        let insertCapabilities: Set<String> = ["composer.insertText", "composer.insertMedia"]
        // Deliberately not ModuleCapabilityBroker.supported: that set answers
        // session capability.invoke, and no module session may invoke the
        // composer — only a host-rendered tab pick inserts, through the surface.
        guard !capabilities.isEmpty, capabilities.isSubset(of: insertCapabilities) else { return nil }
        let surface: PanelExtensionSurface
        if let raw = manifest["surface"]?.string {
            guard let parsed = PanelExtensionSurface(rawValue: raw) else { return nil }
            surface = parsed
        } else if manifest["surface"] != nil {
            return nil
        } else {
            surface = .chat
        }
        let declaredImage = manifest["systemImage"]?.string ?? ""
        let systemImage = UIImage(systemName: declaredImage) != nil ? declaredImage : "puzzlepiece.extension"
        var seen: Set<String> = []
        let items = (manifest["items"]?.array ?? []).prefix(200).compactMap(PanelExtensionItem.init(json:)).filter { item in
            let allowed = item.kind == .text ? capabilities.contains("composer.insertText")
                                             : capabilities.contains("composer.insertMedia")
            return allowed && seen.insert(item.id).inserted
        }
        guard !items.isEmpty else { return nil }
        return ModulaMediaPanelExtension(
            id: row.extensionID,
            title: title,
            systemImage: systemImage,
            content: { AnyView(EmptyView()) },
            surfaces: [surface],
            capabilities: capabilities,
            items: items,
            moduleID: row.moduleId,
            moduleVersion: row.version
        )
    }

    /// Applies fetched rows: replaces exactly this store's previous
    /// registrations with the newly mapped ones. Hand-registered
    /// extensions are untouched. Testable without the network.
    func apply(_ rows: [ModuleContribution],
               installationGeneration: Int = ModuleInstallationChanges.shared.generation) {
        fetchedInstallationGeneration = installationGeneration
        contributions = rows
        let next = rows.compactMap(Self.panelExtension(from:))
        for id in fedIDs where !next.contains(where: { $0.id == id }) {
            ModulaMediaPanelExtensionRegistry.unregister(id: id)
        }
        for ext in next { ModulaMediaPanelExtensionRegistry.register(ext) }
        fedIDs = Set(next.map(\.id))
        lastRefresh = Date()
    }

    /// Fetches and applies. Failures leave the previous registrations in
    /// place and rethrow, so a failed refresh never blanks the panel.
    func refresh(client: GreenfieldClient) async throws {
        try await refresh { try await client.moduleContributions() }
    }

    /// The refresh itself, with the fetch injected so the account-isolation
    /// and ordering guards are testable without the network. A result (or
    /// failure) whose generation was superseded while it was in flight is
    /// dropped whole: it applies nothing and never stamps `lastRefresh`, so
    /// the throttled panel path cannot keep a previous account's tabs alive.
    func refresh(fetch: @MainActor () async throws -> [ModuleContribution]) async throws {
        refreshGeneration += 1
        let generation = refreshGeneration
        // Captured before the fetch: an install landing mid-fetch leaves
        // these rows known-stale, so the next panel open refetches.
        let installationGeneration = ModuleInstallationChanges.shared.generation
        let rows: [ModuleContribution]
        do {
            rows = try await fetch()
        } catch {
            guard generation == refreshGeneration else { return }
            throw error
        }
        guard generation == refreshGeneration else { return }
        apply(rows, installationGeneration: installationGeneration)
    }

    /// Throttled refresh for panel opens (at most once a minute): the
    /// panel opens often, and a contribution list changes rarely.
    func refreshIfNeeded(client: GreenfieldClient) async {
        await refreshIfNeeded { try await client.moduleContributions() }
    }

    func refreshIfNeeded(fetch: @MainActor () async throws -> [ModuleContribution]) async {
        if let lastRefresh, Date().timeIntervalSince(lastRefresh) < 60,
           fetchedInstallationGeneration == ModuleInstallationChanges.shared.generation { return }
        try? await refresh(fetch: fetch)
    }

    /// Sign-out / account change: drop the feed and its registrations, and
    /// invalidate any refresh still in flight for the previous account.
    func resetForAccountChange() {
        refreshGeneration += 1
        for id in fedIDs { ModulaMediaPanelExtensionRegistry.unregister(id: id) }
        fedIDs = []
        contributions = []
        lastRefresh = nil
        fetchedInstallationGeneration = nil
    }
}
