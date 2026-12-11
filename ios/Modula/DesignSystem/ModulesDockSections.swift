import SwiftUI

/// Modules Dock icon-launcher sections (2026-12-11, STARTMENU-DESIGN).
///
/// Layout inspiration only — search on top, a pinned icon grid, a real
/// recently-used band, All with categories, the identity at the bottom —
/// drawn as Modula: the existing full-body frost untouched, registry
/// module art, SF Symbols for Modula's own destinations, no card, no
/// per-tile glass, and no "Recommended" label (no such signal exists;
/// Recently used and Explore are the honest equivalents).

// MARK: - Pure sectioning

/// One category tile's worth of truth: a filter that exists only because
/// installed members exist, with the members themselves for the mini icons.
struct ModulesDockCategoryGroup: Equatable, Identifiable {
    let filter: InstalledModulesFilter
    let members: [CatalogueProduct]
    var id: String {
        switch filter {
        case .all: return "all"
        case .recent: return "recent"
        case .updates: return "updates"
        case .kind(let kind): return "kind.\(kind)"
        case .folder(let id, _): return "folder.\(id)"
        }
    }
    var title: String { filter.title }
}

/// Which sections a library of this size has earned (§4). A two-module
/// account is one grid, not the same two modules repeated across Pinned,
/// Recent and All; unpinned modules are never labelled "Pinned", so a
/// small library with some pins shows Pinned plus the rest of Your modules.
struct ModulesDockSectionData: Equatable {
    /// Pins joined against installed, pin order kept, dead pins dropped.
    let pinned: [CatalogueProduct]
    /// Installed recents, newest first, at most 4.
    let recents: [CatalogueProduct]
    let installedCount: Int

    /// The panel's existing sense of "long enough", now for sectioning.
    static let largeThreshold = 9
    static let pinnedPreviewCount = 8

    var isLarge: Bool { installedCount >= Self.largeThreshold }
    var showsPinned: Bool { !pinned.isEmpty }
    /// The time band only where the library is big enough that everything
    /// is not already on screen as icons.
    var showsRecentBand: Bool { isLarge && !recents.isEmpty }
    /// The full filtered grid (titled All with pins, Your modules without).
    var showsAll: Bool { isLarge && installedCount > 0 }
}

enum ModulesDockSections {
    static func make(installed: [CatalogueProduct], pins: [String],
                     recents: [String]) -> ModulesDockSectionData {
        let byID = Dictionary(installed.map { ($0.moduleId, $0) },
                              uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        let pinned = pins.compactMap { id -> CatalogueProduct? in
            guard seen.insert(id).inserted else { return nil }
            return byID[id]
        }
        var recentSeen = Set<String>()
        let recent = recents.compactMap { id -> CatalogueProduct? in
            guard recentSeen.insert(id).inserted else { return nil }
            return byID[id]
        }
        return ModulesDockSectionData(pinned: pinned,
                                      recents: Array(recent.prefix(4)),
                                      installedCount: installed.count)
    }

    /// Category tiles for kinds and folders actually present: kind tiles
    /// only when at least two kinds are installed (one kind is not a
    /// category system), a folder tile for every folder holding an
    /// installed module. No members, no tile.
    static func categoryGroups(installed: [CatalogueProduct],
                               folders: [ModulesDockFolder]) -> [ModulesDockCategoryGroup] {
        var groups: [ModulesDockCategoryGroup] = []
        let kinds = Array(Set(installed.map(\.productKind))).sorted()
        if kinds.count > 1 {
            for kind in kinds {
                let members = installed.filter { $0.productKind == kind }
                if !members.isEmpty {
                    groups.append(ModulesDockCategoryGroup(filter: .kind(kind), members: members))
                }
            }
        }
        let byID = Dictionary(installed.map { ($0.moduleId, $0) },
                              uniquingKeysWith: { first, _ in first })
        for folder in folders {
            let members = folder.moduleIDs.compactMap { byID[$0] }
            if !members.isEmpty {
                groups.append(ModulesDockCategoryGroup(
                    filter: .folder(id: folder.id, name: folder.name), members: members))
            }
        }
        return groups
    }

    /// Search results, honestly split: installed matches first, then
    /// installable-not-installed. Non-installable registry placeholders
    /// stay out of the launcher (the Hub's Coming soon is where they live,
    /// labelled). Ranking is the Hub's, not a weaker contains-filter.
    static func search(installed: [CatalogueProduct], products: [CatalogueProduct],
                       installedIDs: Set<String>, query: String)
        -> (yours: [CatalogueProduct], available: [CatalogueProduct]) {
        let available = ProductHubCatalogue.discoverable(products, installed: installedIDs)
        return (ProductHubSearch.rank(installed, query: query),
                ProductHubSearch.rank(available, query: query))
    }
}

/// Where a tap on an installed module may go. Only a runnable installation
/// launches; disabled, transitioning or unknown states go to the module's
/// Product Hub page, where enable and progress live.
enum ModulesDockLaunch: Equatable {
    case launch
    case detail

    static func decision(installation: ModuleInstallation?) -> ModulesDockLaunch {
        installation?.isRunnable == true ? .launch : .detail
    }

    /// The caption under a tile whose state is not simply "opens", or nil.
    static func statusCaption(installation: ModuleInstallation?) -> String? {
        guard let installation, !installation.isRunnable else { return nil }
        if installation.needsEnable { return "Disabled" }
        switch installation.status {
        case "resolving": return "Preparing…"
        case "permissionReview": return "Needs review"
        case "installing": return "Installing…"
        case "enabling": return "Enabling…"
        case "updating": return "Updating…"
        case "uninstalling": return "Removing…"
        case "disabling": return "Disabling…"
        default: return nil
        }
    }
}

// MARK: - Grid and tiles

/// The launcher grid: 4 columns on a phone, more where the full-body
/// panel is wider, fewer at accessibility sizes instead of crushed names.
struct ModulesDockGrid<Content: View>: View {
    @ScaledMetric(relativeTo: .caption) private var minimumTileWidth: CGFloat = 76
    @ViewBuilder let content: () -> Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumTileWidth,
                                                maximum: max(96, minimumTileWidth)),
                                      spacing: 12, alignment: .top)],
                  alignment: .leading, spacing: 16) {
            content()
        }
        .padding(.bottom, ModulaSpacing.sm)
    }
}

/// One module as an icon on the frost: registry art, name below, nothing
/// behind it — no fill, no border, no glass.
struct ModulesDockTile: View {
    let product: CatalogueProduct
    var hasUpdate = false
    var installation: ModuleInstallation?
    let identifier: String
    let action: () -> Void
    @Environment(AppEnvironment.self) private var app
    @ScaledMetric(relativeTo: .caption) private var labelHeight: CGFloat = 34

    var body: some View {
        let caption = ModulesDockLaunch.statusCaption(installation: installation)
        Button(action: action) {
            VStack(spacing: 6) {
                ProductArtwork(product: product, size: 56)
                    .opacity(installation?.needsEnable == true ? 0.45
                             : installation?.isTransitioning == true ? 0.65 : 1)
                    .overlay(alignment: .topTrailing) {
                        if hasUpdate {
                            Circle().fill(app.appearance.liveAccent)
                                .frame(width: 10, height: 10)
                                .overlay(Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 1.5))
                                .offset(x: 2, y: -2)
                                .accessibilityHidden(true)
                        }
                    }
                VStack(spacing: 1) {
                    Text(product.name)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    if let caption {
                        Text(caption)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(minHeight: labelHeight, alignment: .top)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
        .accessibilityLabel(accessibilityLabel(caption: caption))
        .accessibilityHint(ModulesDockLaunch.decision(installation: installation) == .launch
                           ? "Opens \(product.name)"
                           : "Opens \(product.name) in Product Hub")
        .accessibilityIdentifier(identifier)
    }

    private func accessibilityLabel(caption: String?) -> String {
        var parts = [product.name]
        if let caption { parts.append(caption) }
        if hasUpdate { parts.append("update available") }
        return parts.joined(separator: ", ")
    }
}

/// A Modula destination in the same tile geometry, read as Modula's own
/// place rather than registry art: a symbol (or the Moliboo figure) in a
/// quiet flat square. No glass, no shadow.
struct ModulesDockDestinationTile<Icon: View>: View {
    let title: String
    let identifier: String
    var accessibilityLabel: String?
    var hint: String?
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon
    @ScaledMetric(relativeTo: .caption) private var labelHeight: CGFloat = 34

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                icon()
                    .frame(width: 56, height: 56)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 56 * 0.24, style: .continuous))
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: labelHeight, alignment: .top)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
        .accessibilityLabel(accessibilityLabel ?? title)
        .accessibilityHint(hint ?? "")
        .accessibilityIdentifier(identifier)
    }
}

/// A recently-used entry: smaller icon, name, and the real "Opened …"
/// time when one was recorded — no hint rather than a guess when not.
struct ModulesDockRecentRow: View {
    let product: CatalogueProduct
    var openedLabel: String?
    var hasUpdate = false
    var installation: ModuleInstallation?
    let action: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button(action: action) {
            HStack(spacing: ModulaSpacing.xs) {
                ProductArtwork(product: product, size: 40)
                    .opacity(installation?.needsEnable == true ? 0.45 : 1)
                    .overlay(alignment: .topTrailing) {
                        if hasUpdate {
                            Circle().fill(app.appearance.liveAccent)
                                .frame(width: 9, height: 9)
                                .overlay(Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 1.5))
                                .offset(x: 2, y: -2)
                                .accessibilityHidden(true)
                        }
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(product.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let openedLabel {
                        Text(openedLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.panelRow)
        .accessibilityLabel("\(product.name), \(openedLabel ?? "recently opened")\(hasUpdate ? ", update available" : "")")
        .accessibilityHint("Opens \(product.name)")
        .accessibilityIdentifier("accessory.modules.recent.\(product.moduleId)")
    }
}

/// A category that exists because members exist: name, real count, and up
/// to four real mini icons. Flat wash only — no blur, no shadow.
struct ModulesDockCategoryTile: View {
    let group: ModulesDockCategoryGroup
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                HStack(spacing: 4) {
                    Text(group.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("\(group.members.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    ForEach(Array(group.members.prefix(4))) { product in
                        ProductArtwork(product: product, size: 28)
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(ModulaSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: nil))
        .accessibilityLabel("\(group.title), \(group.members.count) installed")
        .accessibilityHint("Shows \(group.title)")
        .accessibilityIdentifier("accessory.modules.category.\(group.id)")
    }
}

/// A section title with one trailing control (Show all, the Category
/// menu), in PanelSectionTitle's style rather than a fork of it.
struct ModulesDockSectionHeader<Trailing: View>: View {
    let title: String
    var identifier: String?
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: ModulaSpacing.xs) {
            PanelSectionTitle(title: title, identifier: identifier)
            trailing()
        }
    }
}

// MARK: - Identity

/// The identity image, shared by the tab-bar capsule and the dock footer
/// so the two can never disagree: acting as a saved identity is its image
/// rounded-square with the accent ring; primary is the tab-bar photo when
/// loaded, else the own identity's image, in a circle.
struct IdentityImageView: View {
    var actingName: String?
    var actingAvatarURL: URL?
    let size: CGFloat
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        if let acting = actingName {
            ModulaAvatar(initials: String(acting.prefix(1)).uppercased(),
                         url: actingAvatarURL, size: size, name: acting)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                        .stroke(app.appearance.liveAccent, lineWidth: 1.5)
                }
        } else if let image = app.profile.tabBarAvatar {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            ModulaAvatar(
                initials: Self.initials(of: app.profile.ownProfile?.displayName),
                url: app.profile.ownProfile?.avatarURL,
                size: size,
                name: app.profile.ownProfile?.displayName
            )
            .clipShape(Circle())
        }
    }

    static func initials(of name: String?) -> String {
        guard let name, !name.isEmpty else { return "?" }
        return name.split(separator: " ").prefix(2).map { String($0.prefix(1)).uppercased() }.joined()
    }
}

/// Who you are, and Settings, fixed under the scroll. A hairline and
/// nothing else — the frost continues through it. Identity switching and
/// Focus stay in the tab bar; there is no power action and no sign-out
/// one stray tap from a launcher.
struct ModulesDockIdentityFooter: View {
    let closePanel: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.5)
            HStack(spacing: ModulaSpacing.xs) {
                Button {
                    closePanel()
                    app.navigation.select(.profile)
                    HapticEngine.shared.play(.navigation)
                } label: {
                    HStack(spacing: ModulaSpacing.xs) {
                        IdentityImageView(actingName: app.actingActor.actingIdentityName,
                                          actingAvatarURL: app.actingActor.actingAvatarURL,
                                          size: 32)
                        Text(identityLabel)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.panelRow)
                .accessibilityLabel(identityLabel)
                .accessibilityHint("Opens your identity")
                .accessibilityIdentifier("accessory.modules.identity")
                Spacer(minLength: 0)
                Button {
                    closePanel()
                    app.navigation.open(.settings(.root))
                    HapticEngine.shared.play(.navigation)
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.panelRow)
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("accessory.modules.settings")
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.vertical, ModulaSpacing.xxs)
        }
        .accessibilityIdentifier("accessory.modules.footer")
    }

    /// "Acting as <identity name>" verbatim when non-primary, as the
    /// capsule says it; the primary identity's own name otherwise.
    private var identityLabel: String {
        if let acting = app.actingActor.actingIdentityName {
            return "Acting as \(acting)"
        }
        return app.profile.ownProfile?.displayName
            ?? app.identities.primaryIdentity?.displayName ?? "You"
    }
}
