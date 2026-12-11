import SwiftUI

/// Local presentation of the Product Hub. The catalogue itself always comes from
/// `GET /v1/registry/products` and `GET /v1/modules/installed`.
enum ProductHubLayout: String, CaseIterable, Identifiable, Codable {
    case story, list, space, store
    var id: String { rawValue }
    var title: String {
        switch self {
        case .story: "Story"
        case .list: "List"
        case .space: "Your space"
        case .store: "Store"
        }
    }
}

enum ProductHubSpaceSegment: String, CaseIterable, Identifiable {
    case discover, installed, updates
    var id: String { rawValue }
    var title: String {
        switch self {
        case .discover: "Discover"
        case .installed: "Installed"
        case .updates: "Updates"
        }
    }
}

struct ProductHubPurpose: Equatable, Identifiable, Sendable {
    var id: String { kind }
    let kind: String
    let title: String
    let count: Int

    var symbol: String {
        switch kind.lowercased() {
        case "game": "gamecontroller"
        case "tool", "utility", "utilities": "wrench.and.screwdriver"
        case "function": "function"
        case "plugin": "puzzlepiece.extension"
        case "widget": "square.dashed"
        case "connection": "link"
        default: "square.grid.2x2"
        }
    }
}

enum ProductHubCatalogue {
    /// What the hub may present as a product: installable now, or already
    /// installed. Registry placeholder rows (CRM, GAIA Atlas, Tasks and
    /// friends, none installable) used to fill "Recommended for you", the
    /// featured rail, the derived collections and the category counts —
    /// three letter tiles wearing a recommendation engine's costume. They
    /// stay reachable only through the explicit Coming soon collection
    /// and search, where the label says what they are.
    static func browsable(_ products: [CatalogueProduct], installed: Set<String>) -> [CatalogueProduct] {
        products.filter { $0.installable || installed.contains($0.id) }
    }

    static func featured(in products: [CatalogueProduct], installed: Set<String>) -> CatalogueProduct? {
        let browsable = browsable(products, installed: installed)
        return browsable.first(where: { $0.installable && !installed.contains($0.id) })
            ?? browsable.first { $0.moduleId == "digital.modula.vault-notes" }
            ?? browsable.first
    }

    static func installedProducts(_ products: [CatalogueProduct], installed: Set<String>) -> [CatalogueProduct] {
        products.filter { installed.contains($0.id) }
    }

    static func discoverable(_ products: [CatalogueProduct], installed: Set<String>) -> [CatalogueProduct] {
        products.filter { $0.installable && !installed.contains($0.id) }
    }

    /// The one update definition, shared by the Hub, the detail page and
    /// the Modules Dock: both versions published and the registry version
    /// newer. The dock used to read the server's `updateAvailable` status
    /// instead, so panel and Hub could disagree about the same module.
    static func hasUpdate(_ product: CatalogueProduct, installations: [String: ModuleInstallation]) -> Bool {
        guard let current = installations[product.id]?.version, let latest = product.latestVersion else { return false }
        return ModuleVersion.isOlder(current, than: latest)
    }

    static func updates(products: [CatalogueProduct], installations: [String: ModuleInstallation]) -> [CatalogueProduct] {
        products.filter { hasUpdate($0, installations: installations) }
    }

    static func purposes(in products: [CatalogueProduct]) -> [ProductHubPurpose] {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for product in products {
            let kind = product.productKind.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !kind.isEmpty else { continue }
            if counts[kind] == nil { order.append(kind) }
            counts[kind, default: 0] += 1
        }
        return order.map { ProductHubPurpose(kind: $0, title: $0.replacingOccurrences(of: "-", with: " ").capitalized, count: counts[$0] ?? 0) }
    }

    static func matching(_ products: [CatalogueProduct], query: String, kind: String?) -> [CatalogueProduct] {
        products.filter { product in
            let matchesKind = kind == nil || product.productKind == kind
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard matchesKind else { return false }
            guard !trimmed.isEmpty else { return true }
            return product.name.localizedCaseInsensitiveContains(trimmed)
                || product.description.localizedCaseInsensitiveContains(trimmed)
                || product.publisherName.localizedCaseInsensitiveContains(trimmed)
        }
    }

    static func comingSoon(_ products: [CatalogueProduct]) -> [CatalogueProduct] {
        products.filter { !$0.installable }
    }
}

struct ProductHubVariantView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let layout: ProductHubLayout
    let products: [CatalogueProduct]
    let installedIDs: Set<String>
    let installations: [String: ModuleInstallation]
    var category: String?
    @Binding var segment: ProductHubSpaceSegment
    var onCategory: (String) -> Void
    var onOpen: (CatalogueProduct) -> Void
    var onWhatsNew: (CatalogueProduct) -> Void
    var onUpdates: () -> Void
    @State private var recommendedExpanded = false

    private var catalogue: [CatalogueProduct] { ProductHubCatalogue.browsable(products, installed: installedIDs) }
    private var scoped: [CatalogueProduct] { ProductHubCatalogue.matching(catalogue, query: "", kind: category) }
    private var installed: [CatalogueProduct] { ProductHubCatalogue.installedProducts(scoped, installed: installedIDs) }
    private var discover: [CatalogueProduct] { ProductHubCatalogue.discoverable(scoped, installed: installedIDs) }
    private var updates: [CatalogueProduct] { ProductHubCatalogue.updates(products: scoped, installations: installations) }
    private var purposes: [ProductHubPurpose] { ProductHubCatalogue.purposes(in: catalogue) }

    var body: some View {
        if scoped.isEmpty {
            ModulaEmptyState(title: "No modules in this category", message: "The registry has no products of this kind.", symbol: "square.grid.2x2")
            purposeGrid
        } else {
            switch layout {
            case .story: story
            case .list: list
            case .space: space
            case .store: store
            }
        }
    }

    @ViewBuilder private var story: some View {
        ProductHubFeaturedCarousel(
            products: featuredRail,
            installedIDs: installedIDs,
            onOpen: onOpen,
            onCategory: onCategory,
            onWhatsNew: onWhatsNew
        )
        ProductHubChipRow(purposes: purposes, total: catalogue.count, selected: category, onCategory: onCategory)
        let recent = ProductHubRecents.load().compactMap { id in installed.first { $0.id == id } }
        if !recent.isEmpty {
            sectionHeader("Continue where you left off")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(recent.prefix(6)) { product in
                        ProductHubContinueCard(product: product) { onOpen(product) }
                    }
                }
            }
            .modulaHorizontalRail()
            .scrollClipDisabled()
        }
        let saved = ProductHubSaved.load().compactMap { id in products.first { $0.id == id } }
        if !saved.isEmpty {
            sectionHeader("Saved")
            ForEach(saved) { product in
                ProductCard(product: product, installed: installedIDs.contains(product.id)) { onOpen(product) }
                    .modulaScrollReveal(depth: true)
            }
        }
        if !updates.isEmpty {
            HStack(spacing: 8) {
                ModulaSectionHeader(title: "Updates available").fixedSize(horizontal: true, vertical: false)
                Text("\(updates.count)").font(.caption.weight(.bold)).foregroundStyle(Color.modulaOnPrimary)
                    .padding(.horizontal, 8).frame(height: 22).modulaPrimaryCTA()
                Spacer()
            }
            VStack(spacing: 8) {
                ForEach(updates) { product in
                    ProductHubVersionRow(product: product, installation: installations[product.id]) { onOpen(product) }
                }
            }
        }
        if !discover.isEmpty || !installed.isEmpty {
            let recommended = discover + installed
            HStack(alignment: .firstTextBaseline) {
                Text("Recommended for you").font(.title3.bold())
                Spacer()
                if recommended.count > 4 {
                    Button(recommendedExpanded ? "Show less" : "See all") {
                        withAnimation(reduceMotion ? nil : .snappy) { recommendedExpanded.toggle() }
                        HapticEngine.shared.play(.selection)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("product-hub.recommended.see-all")
                }
            }
            .accessibilityAddTraits(.isHeader)
            if recommendedExpanded {
                // See all: the full list, as full-width cards, in place. No new route —
                // the same products, the same open action, just all of them.
                VStack(spacing: 10) {
                    ForEach(recommended) { product in
                        ProductCard(product: product, installed: installedIDs.contains(product.id)) { onOpen(product) }
                    }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(recommended.prefix(10)) { product in
                            ProductHubRecommendedCard(product: product, installed: installedIDs.contains(product.id), onOpen: onOpen)
                        }
                    }
                }
                .modulaHorizontalRail()
                .scrollClipDisabled()
            }
        }
        let withShots = scoped.filter { !($0.presentation?.screenshots ?? []).compactMap(\.url).isEmpty }
        if !withShots.isEmpty {
            sectionHeader("Module previews")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(withShots.prefix(6)) { product in
                        ProductHubPreviewCard(product: product) { onOpen(product) }
                    }
                }
            }
            .modulaHorizontalRail()
            .scrollClipDisabled()
        }
        ForEach(ProductHubCollections.make(scoped)) { collection in
            sectionHeader(collection.title)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(collection.products.prefix(8)) { product in
                        ProductHubRecommendedCard(product: product, installed: installedIDs.contains(product.id), onOpen: onOpen)
                    }
                }
            }
            .modulaHorizontalRail()
            .scrollClipDisabled()
        }
        if !installed.isEmpty {
            HStack(spacing: 8) {
                ModulaSectionHeader(title: "Installed").fixedSize(horizontal: true, vertical: false)
                Text("\(installed.count)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .padding(.horizontal, 8).frame(height: 22)
                    .modulaGlass(in: Capsule(), interactive: false)
                Spacer()
                Button(action: onUpdates) {
                    Label("Updates", systemImage: "arrow.triangle.2.circlepath")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).frame(height: 34)
                        .frame(minHeight: 44)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .modulaGlass(in: Capsule(), interactive: true)
            }
            VStack(spacing: 10) {
                ForEach(installed) { product in
                    ProductHubInstalledRow(product: product, version: installations[product.id]?.version ?? product.latestVersion, onOpen: onOpen)
                }
            }
        }
        categorySprout
    }

    private var featuredRail: [CatalogueProduct] {
        var out: [CatalogueProduct] = []
        if let f = ProductHubCatalogue.featured(in: scoped, installed: installedIDs) { out.append(f) }
        for p in scoped where !out.contains(where: { $0.id == p.id }) && out.count < 5 { out.append(p) }
        return out
    }

    @ViewBuilder private var list: some View {
        if let featured = ProductHubCatalogue.featured(in: scoped, installed: installedIDs) {
            ProductHero(product: featured) { onOpen(featured) }
        }
        if !installed.isEmpty {
            sectionHeader("Installed", action: "Updates", handler: onUpdates)
            Text("Your modules, ready to open").font(.subheadline).foregroundStyle(.secondary)
            ForEach(installed) { product in
                ProductCard(product: product, installed: true) { onOpen(product) }
            }
        }
        if !discover.isEmpty {
            sectionHeader("Discover something new")
            Text("From the registry").font(.subheadline).foregroundStyle(.secondary)
            LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                ForEach(discover.prefix(4)) { product in
                    ProductHubDiscoverCard(product: product, installed: false, prominent: true) { onOpen(product) }
                }
            }
        }
        categorySprout
    }

    @ViewBuilder private var space: some View {
        SpaceHeader()
        ModulaSegmentedControl("Library", selection: $segment, segments: [(ProductHubSpaceSegment.discover, "Discover"), (ProductHubSpaceSegment.installed, "Installed \(installed.count)"), (ProductHubSpaceSegment.updates, "Updates")])
        .accessibilityIdentifier("product-hub.segments")
        switch segment {
        case .discover:
            if !installed.isEmpty {
                sectionHeader("Ready when you are", action: "Updates", handler: onUpdates)
                LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                    ForEach(installed.prefix(4)) { product in
                        ProductHubInstalledTile(product: product, installed: true) { onOpen(product) }
                    }
                }
            }
            purposeGrid
            if !discover.isEmpty {
                sectionHeader("Discover next")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(discover.prefix(8)) { product in
                            ProductHubDiscoverCard(product: product, installed: false) { onOpen(product) }
                        }
                    }
                }
                .modulaHorizontalRail()
                .scrollClipDisabled()
            }
        case .installed:
            if installed.isEmpty {
                ModulaEmptyState(title: "Nothing installed", message: "Modules you install on this account show up here.", symbol: "square.and.arrow.down")
            } else {
                ForEach(installed) { product in
                    ProductCard(product: product, installed: true) { onOpen(product) }
                }
                updatesButton
            }
        case .updates:
            updatesList
        }
        categorySprout
    }

    @ViewBuilder private var store: some View {
        let featured = Array(ProductHubCatalogue.discoverable(scoped, installed: installedIDs).prefix(5))
        if !featured.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(featured.enumerated()), id: \.element.id) { index, product in
                        ProductHero(product: product, marksFeatured: index == 0) { onOpen(product) }
                            .frame(width: 320)
                    }
                }
            }
            .modulaHorizontalRail()
            .scrollClipDisabled()
        }
        ProductCategoryChips(products: catalogue, selected: category, onOpen: onCategory)
        categorySprout
        if !discover.isEmpty {
            sectionHeader("Recommended for you")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(discover.prefix(8)) { product in
                        ProductHubDiscoverCard(product: product, installed: installedIDs.contains(product.id)) { onOpen(product) }
                            .frame(width: 150)
                    }
                }
            }
            .modulaHorizontalRail()
            .scrollClipDisabled()
        }
        if !installed.isEmpty {
            sectionHeader("Installed \(installed.count)", action: "Updates", handler: onUpdates)
            ForEach(installed) { product in
                ProductHubVersionRow(product: product, installation: installations[product.id]) { onOpen(product) }
            }
        }
    }

    @ViewBuilder private var purposeGrid: some View {
        if !purposes.isEmpty {
            sectionHeader("Explore by purpose")
            LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                ForEach(purposes) { purpose in
                    Button {
                        onCategory(purpose.kind)
                        HapticEngine.shared.play(.selection)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(purpose.title).font(.headline).foregroundStyle(.primary)
                                Text("\(purpose.count) \(purpose.count == 1 ? "module" : "modules")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: purpose.symbol).foregroundStyle(.secondary)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                        .background(Color.primary.opacity(category == purpose.kind ? 0.1 : 0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("product-hub.purpose.\(purpose.kind)")
                    .accessibilityAddTraits(category == purpose.kind ? .isSelected : [])
                }
            }
        }
    }

    @ViewBuilder private var categorySprout: some View {
        if let category, let sprout = SproutIllustration.matching(text: category) {
            SproutIllustrationView(illustration: sprout, height: 132)
                .accessibilityIdentifier("product-hub.category.sprout")
        }
    }

    private var updatesButton: some View {
        Button(action: onUpdates) {
            Label("Check for updates", systemImage: "arrow.triangle.2.circlepath")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: nil))
        .accessibilityIdentifier("product-hub.updates")
    }

    @ViewBuilder private var updatesList: some View {
        if updates.isEmpty {
            ModulaEmptyState(
                title: "No updates",
                message: "Installed modules match the latest version the registry published, or a version wasn’t included.",
                symbol: "checkmark.circle"
            )
            .accessibilityIdentifier("product-hub.updates.empty")
        } else {
            ForEach(updates) { product in
                ProductHubVersionRow(product: product, installation: installations[product.id]) { onOpen(product) }
            }
        }
    }

    private func sectionHeader(_ title: String, action: String? = nil, handler: @escaping () -> Void = {}) -> some View {
        ModulaSectionHeader(title: title, actionTitle: action, action: action == nil ? nil : handler)
    }
}

private struct SpaceHeader: View {
    @Environment(AppEnvironment.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch app.appearance.brandWordmark {
            case .modula: ModulaWordmark(height: 22)
            case .moliboos: MoliboosWordmark(height: 26)
            }
            Text("PRODUCT HUB")
                .font(.caption.weight(.bold))
                .tracking(1.1)
                .foregroundStyle(app.appearance.liveAccent)
            Text("Your space.\nYour modules.")
                .font(.largeTitle.bold())
            Text("Make Modula work the way you do.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Product Hub. Your space. Your modules.")
    }
}

struct ProductHubInstalledTile: View {
    let product: CatalogueProduct
    let installed: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    ProductArtwork(product: product, size: 48)
                    Spacer(minLength: 0)
                }
                Text(product.name).font(.headline).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.75)
                Text(product.displayDescription).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                HStack {
                    Label("Installed", systemImage: "circle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                        .labelStyle(.titleAndIcon)
                    Spacer(minLength: 4)
                    ProductGetOpenControl(product: product, installed: installed)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 148, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("product.\(product.moduleId)")
    }
}

struct ProductHubDiscoverCard: View {
    let product: CatalogueProduct
    let installed: Bool
    var prominent = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ProductArtwork(product: product, size: prominent ? 56 : 44)
                Text(product.name).font(.headline).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.75)
                Text(product.displayDescription).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if installed {
                    Text("Installed").font(.caption2.weight(.semibold)).foregroundStyle(.green)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: prominent ? 160 : 132, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("product-hub.discover.\(product.moduleId)")
    }
}

struct ProductHubVersionRow: View {
    let product: CatalogueProduct
    let installation: ModuleInstallation?
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ProductArtwork(product: product, size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(product.name).font(.headline).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.75)
                    Text(product.displayDescription).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Text(versionLine).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                ProductGetOpenControl(product: product, installed: true)
            }
            .padding(12)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("product.\(product.moduleId)")
    }

    private var versionLine: String {
        let publisher = product.publisherName
        if let installed = installation?.version {
            return "\(publisher) · installed \(installed)"
        }
        if let latest = product.latestVersion {
            return "\(publisher) · \(latest)"
        }
        return publisher
    }
}


// MARK: - Reference-style Product Hub pieces (real registry + installation data only)

struct ProductHubFeaturedCarousel: View {
    let products: [CatalogueProduct]
    let installedIDs: Set<String>
    var onOpen: (CatalogueProduct) -> Void
    var onCategory: (String) -> Void
    var onWhatsNew: (CatalogueProduct) -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = 0

    var body: some View {
        if !products.isEmpty {
            VStack(spacing: 8) {
                TabView(selection: $page) {
                    ForEach(Array(products.enumerated()), id: \.element.id) { index, product in
                        card(product).tag(index).padding(.horizontal, 2)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: 300)
                HStack(spacing: 6) {
                    ForEach(products.indices, id: \.self) { i in
                        Capsule().fill(i == page ? app.appearance.liveAccent : Color.primary.opacity(0.18))
                            .frame(width: i == page ? 18 : 6, height: 6)
                            .animation(reduceMotion ? nil : .snappy, value: page)
                    }
                }
                .accessibilityHidden(true)
            }
        }
    }

    private func card(_ product: CatalogueProduct) -> some View {
        let installed = installedIDs.contains(product.id)
        return ZStack(alignment: .trailing) {
            Button { onOpen(product); HapticEngine.shared.play(.navigation) } label: {
                ZStack(alignment: .leading) {
                    ProductBackdrop(product: product)
                    LinearGradient(colors: [.black.opacity(0.6), .black.opacity(0.1)], startPoint: .leading, endPoint: .trailing)
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(installed ? "INSTALLED" : "FEATURED")
                                .font(.caption2.weight(.bold)).foregroundStyle(.white)
                                .padding(.horizontal, 10).frame(height: 24)
                                .modulaGlass(in: Capsule(), interactive: false)
                            Text(product.name).font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                            Text(product.displayDescription).font(.subheadline).foregroundStyle(.white.opacity(0.88)).lineLimit(3)
                            HStack(spacing: 8) { Text("View module"); Image(systemName: "arrow.right") }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.black.opacity(0.85))
                                .padding(.horizontal, 16).frame(height: 40)
                                .background(.white, in: Capsule())
                        }
                        Spacer(minLength: 8)
                        ProductArtwork(product: product, size: 96)
                            .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
                    }
                    .padding(20)
                    // Clear the floating action stack on the right edge.
                    .padding(.trailing, 52)
                }
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 0.8))
            }
            .buttonStyle(.modulaPressTilt)
            .accessibilityLabel("Featured: \(product.name)")
            // Three quick actions down the right edge, siblings of the card button
            // (never nested inside it): install/open, filter by this kind, what's new.
            VStack(spacing: 10) {
                Button {
                    HapticEngine.shared.play(.navigation)
                    if installed { app.openInstalledModule(product.id) } else { onOpen(product) }
                } label: {
                    Image(systemName: installed ? "arrow.up.forward.app" : "arrow.down.circle")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .modulaGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(installed ? "Open \(product.name)" : "Install \(product.name)")
                Button {
                    HapticEngine.shared.play(.selection)
                    onCategory(product.productKind)
                } label: {
                    Image(systemName: "tag")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .modulaGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More \(product.productKind) modules")
                Button {
                    HapticEngine.shared.play(.navigation)
                    onWhatsNew(product)
                } label: {
                    Image(systemName: "sparkles")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .modulaGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("What’s new in \(product.name)")
            }
            .padding(.trailing, 12)
        }
    }
}

struct ProductHubChipRow: View {
    let purposes: [ProductHubPurpose]
    let total: Int
    let selected: String?
    var onCategory: (String) -> Void

    /// "" = All. Shared segmented control; scrolls past 5 kinds and keeps the selection in view.
    var body: some View {
        ModulaSegmentedControl(
            segments: [.init(id: "", title: "All \(total)", systemImage: "square.grid.2x2")]
                + purposes.map { .init(id: $0.kind, title: $0.title, systemImage: $0.symbol) },
            selection: Binding(get: { selected ?? "" }, set: { next in
                if next.isEmpty { if let selected { onCategory(selected) } } else { onCategory(next) }
            }),
            accessibilityLabel: "Product kind",
            identifier: { "producthub.kind.\($0.isEmpty ? "all" : $0)" }
        )
    }
}

struct ProductHubRecommendedCard: View {
    let product: CatalogueProduct
    let installed: Bool
    var onOpen: (CatalogueProduct) -> Void
    @Environment(AppEnvironment.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { onOpen(product) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    ProductArtwork(product: product, size: 72)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(app.appearance.liveAccent.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    Text(product.name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    Text(product.productKind.replacingOccurrences(of: "-", with: " ").capitalized).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack(spacing: 6) {
                // The pill is a real action, not a label: Open goes straight into the
                // module; Install goes to the module page, where the permission review
                // lives (installing must never skip it).
                Button {
                    HapticEngine.shared.play(.navigation)
                    if installed { app.openInstalledModule(product.id) } else { onOpen(product) }
                } label: {
                    Group {
                        if installed {
                            Label("Installed", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.green)
                                .frame(maxWidth: .infinity).frame(height: 30)
                                .background(Color.green.opacity(0.12), in: Capsule())
                        } else {
                            Text(product.installable ? "Install" : "Soon")
                                .font(.caption.weight(.bold))
                                .frame(maxWidth: .infinity).frame(height: 30)
                                .modulaPrimaryCTA()
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(!installed && !product.installable)
                .accessibilityLabel(installed ? "Open \(product.name)" : (product.installable ? "Install \(product.name)" : "\(product.name) coming soon"))
                Menu {
                    Button("View module", systemImage: "square.grid.2x2") { onOpen(product) }
                    Button("What’s New", systemImage: "sparkles") {
                        app.navigation.open(.productHub(.module(product.id, .whatsNew)))
                    }
                    Button("Share", systemImage: "square.and.arrow.up") {
                        app.navigation.presented = .universalShare(.module(id: product.id, name: product.name, publisher: product.publisherName))
                    }
                    // No Uninstall here on purpose: uninstall (with its confirmation
                    // dialog and password step-up for delete-data) lives on the module
                    // page, and a menu item labelled Uninstall that only opened the
                    // page would be a lie.
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .modulaGlass(in: Circle(), interactive: true)
                }
                .accessibilityLabel("More actions for \(product.name)")
            }
            .padding(.top, 2)
        }
        .padding(10)
        .frame(width: 150)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: true)
        .accessibilityLabel("\(product.name), \(installed ? "installed" : "not installed")")
    }
}

struct ProductHubInstalledRow: View {
    let product: CatalogueProduct
    let version: String?
    var onOpen: (CatalogueProduct) -> Void
    @Environment(AppEnvironment.self) private var app
    var body: some View {
        HStack(spacing: 10) {
            Button { onOpen(product) } label: {
                HStack(spacing: 12) {
                    ProductArtwork(product: product, size: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(product.name).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                        Text(product.description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.seal.fill").font(.caption2)
                            Text([product.publisherName, version.map { "v\($0)" }].compactMap { $0 }.joined(separator: " · "))
                        }
                        .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { app.openInstalledModule(product.id) } label: {
                Text("Open")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 14).frame(height: 32)
                    .modulaPrimaryCTA()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(product.name)")
            Menu {
                Button("View module", systemImage: "square.grid.2x2") { onOpen(product) }
                Button("What’s New", systemImage: "sparkles") {
                    app.navigation.open(.productHub(.module(product.id, .whatsNew)))
                }
                Button("Version History", systemImage: "clock.arrow.circlepath") {
                    app.navigation.open(.productHub(.module(product.id, .versionHistory)))
                }
                Button("Share", systemImage: "square.and.arrow.up") {
                    app.navigation.presented = .universalShare(.module(id: product.id, name: product.name, publisher: product.publisherName))
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .modulaGlass(in: Circle(), interactive: true)
            }
            .accessibilityLabel("More actions for \(product.name)")
        }
        .padding(12)
        .frame(minHeight: 80)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
        .accessibilityLabel("\(product.name), open")
    }
}


// MARK: - Continue / previews / collections (real data; on-device recents)

/// Modules the user opened from the Hub, newest first. Stored on this iPhone only — there is no
/// "recently used modules" route.
enum ProductHubRecents {
    static let key = "productHub.recentModules"
    static func load() -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    /// When each module was last opened, recorded alongside the order. A second
    /// key (not the order array) so older installs keep working - modules opened
    /// before timestamps landed simply have no date.
    static let openedAtKey = "productHub.recentModules.openedAt"
    static func note(_ id: String) {
        var list = load().filter { $0 != id }
        list.insert(id, at: 0)
        UserDefaults.standard.set(Array(list.prefix(12)), forKey: key)
        var openedAt = openedAtMap()
        openedAt[id] = Date().timeIntervalSince1970
        UserDefaults.standard.set(openedAt, forKey: openedAtKey)
    }
    /// When this module was last opened, if recorded.
    static func lastOpened(_ id: String) -> Date? {
        guard let interval = openedAtMap()[id] else { return nil }
        return Date(timeIntervalSince1970: interval)
    }
    private static func openedAtMap() -> [String: Double] {
        var map: [String: Double] = [:]
        for (key, value) in UserDefaults.standard.dictionary(forKey: openedAtKey) ?? [:] {
            if let number = value as? NSNumber { map[key] = number.doubleValue }
        }
        return map
    }
}

/// Modules the user bookmarked from a module page, newest first. Stored on this
/// iPhone only, same pattern as recents — there is no "saved modules" route.
enum ProductHubSaved {
    static let key = "productHub.savedModules"
    static func load() -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func contains(_ id: String) -> Bool { load().contains(id) }
    static func toggle(_ id: String) -> Bool {
        var list = load()
        if let index = list.firstIndex(of: id) {
            list.remove(at: index)
            UserDefaults.standard.set(list, forKey: key)
            return false
        }
        list.insert(id, at: 0)
        UserDefaults.standard.set(Array(list.prefix(50)), forKey: key)
        return true
    }
}

extension AppEnvironment {
    /// The one launch choke point for an installed module. Opens it
    /// directly only when the installation is runnable and its verified
    /// frontend is already cached for the installed version; disabled,
    /// transitioning, unknown or uncached goes to the module page, where
    /// enable, progress and the redownload prompt live. Mirrors
    /// ModuleDetailV2View.openInstalledRelease's guard, without its
    /// confirmation sheet. Only a real launch notes a recent — looking at
    /// a store page never does.
    func openInstalledModule(_ id: String) {
        guard ModulesDockLaunch.decision(installation: catalogue.installations[id]) == .launch else {
            navigation.open(.productHub(.module(id, .overview)))
            return
        }
        let installed = catalogue.installations[id]?.version
        let account = runtime.accountID ?? auth.account?.accountId
        let cached = moduleActivation.active(accountID: account, moduleId: id)?.version
        if let installed, cached != installed {
            navigation.open(.productHub(.module(id, .overview)))
            return
        }
        ProductHubRecents.note(id)
        navigation.open(.module(id, localPath: nil))
    }
}

struct ProductHubContinueCard: View {
    let product: CatalogueProduct
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ProductArtwork(product: product, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(product.name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    Text("Resume").font(.caption).foregroundStyle(.secondary)
                }
                Image(systemName: "play.fill").font(.caption.weight(.bold))
                    .frame(width: 32, height: 32).modulaPrimaryCTA(in: Circle())
            }
            .padding(10)
            .frame(minHeight: 64)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Continue \(product.name)")
    }
}

/// Registry screenshots only. Ratings aren't shown: the registry has no ratings field or route.
struct ProductHubPreviewCard: View {
    let product: CatalogueProduct
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array((product.presentation?.screenshots ?? []).compactMap { $0.url.flatMap(URL.init(string:)) }.prefix(3).enumerated()), id: \.offset) { _, url in
                            ModulaRemoteImage(url: url, cacheKey: "hub-shot:\(url.absoluteString)", maximumPixelSize: 600) { phase in
                                switch phase {
                                case .success(let image): Image(uiImage: image).resizable().scaledToFill()
                                default: Color.primary.opacity(0.06)
                                }
                            }
                            .frame(width: 96, height: 180)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
                .modulaHorizontalRail()
                HStack(spacing: 8) {
                    ProductArtwork(product: product, size: 32)
                    Text(product.name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            .padding(10)
            .frame(width: 320, alignment: .leading)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(product.name) previews")
    }
}

/// Collections derived from registry fields (publisher, kind, installability). There is no
/// editorial collections route, so nothing is hand-picked.
struct ProductHubDerivedCollection: Identifiable { let id: String; let title: String; let products: [CatalogueProduct] }
enum ProductHubCollections {
    static func make(_ products: [CatalogueProduct]) -> [ProductHubDerivedCollection] {
        var out: [ProductHubDerivedCollection] = []
        let modula = products.filter { $0.publisherName.localizedCaseInsensitiveContains("modula") }
        if modula.count >= 2 { out.append(.init(id: "modula", title: "Made by Modula", products: modula)) }
        let games = products.filter { $0.productKind.lowercased() == "game" }
        if games.count >= 2 { out.append(.init(id: "games", title: "Games", products: games)) }
        return out
    }
}
