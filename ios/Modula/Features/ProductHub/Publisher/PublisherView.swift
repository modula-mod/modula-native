import SwiftUI

/// A publisher, from the one catalogue the Hub already loaded (overhaul B).
/// The server has no publisher-page contract — no avatar, biography or
/// links — so none is invented: the name the catalogue carries, trust only
/// when the server verified it, and their real products, each once. A deep
/// link before the catalogue loads waits for it instead of showing an
/// empty page under a raw identifier.
struct PublisherView: View {
    let publisherID: String
    @Environment(AppEnvironment.self) private var app

    private var products: [CatalogueProduct] {
        var seen = Set<String>()
        return app.catalogue.products
            .filter { $0.publisherId == publisherID && seen.insert($0.id).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func publisherName(in products: [CatalogueProduct]) -> String? {
        let name = products.first?.publisherName.trimmingCharacters(in: .whitespacesAndNewlines)
        return (name?.isEmpty ?? true) ? nil : name
    }

    /// Verified only when every product here carries a verified trust level;
    /// one unverified record never borrows another's seal.
    private static func isVerified(_ products: [CatalogueProduct]) -> Bool {
        !products.isEmpty && products.allSatisfy { ProductHubHonesty.isVerified(trust: $0.trustLevel) }
    }

    var body: some View {
        // Batch I: products filters, dedupes and locale-sorts the whole
        // catalogue. Name, verification (twice per read, three reads),
        // count, trust, kind rail, each kind check and each shelf all
        // ran it again in one render. Bind the page data once.
        let products = self.products
        let publisherName = Self.publisherName(in: products)
        let verified = Self.isVerified(products)
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.lg) {
                if !app.catalogue.loaded && app.catalogue.error == nil {
                    ModulaLoadingState(title: "Loading publisher…")
                } else if !app.catalogue.loaded {
                    VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                        Text("Couldn’t load the catalogue, so this publisher cannot be shown just now.")
                            .foregroundStyle(.secondary)
                        Button("Try again") { Task { await app.catalogue.load() } }
                    }
                } else if let publisherName {
                    HStack(spacing: ModulaSpacing.md) {
                        Circle()
                            .fill(app.appearance.liveAccent.opacity(0.2))
                            .frame(width: 64, height: 64)
                            .overlay {
                                Text(String(publisherName.prefix(1)).uppercased())
                                    .font(.title.bold())
                            }
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                            if verified {
                                Label(publisherName, systemImage: "checkmark.seal.fill")
                                    .font(.title2.bold())
                            } else {
                                Text(publisherName).font(.title2.bold())
                            }
                            Text(products.count == 1 ? "1 product in the Hub"
                                 : "\(products.count) products in the Hub")
                                .foregroundStyle(.secondary)
                            if verified, let trust = products.first?.trustLevel {
                                Text(ProductHubHonesty.trustTitle(trust))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Publisher \(publisherName)\(verified ? ", verified" : "")")

                    // One shelf per real kind when there is more than one
                    // kind to tell apart; a single-kind publisher stays
                    // one honest list. Counts above derive from this
                    // same collection, so they cannot disagree.
                    let kinds = ProductHubKinds.rail(
                        present: Set(products.map { ProductHubKinds.normalize($0.productKind) }))
                        .filter { kind in products.contains { ProductHubKinds.normalize($0.productKind) == kind } }
                    if kinds.count > 1 {
                        ForEach(kinds, id: \.self) { kind in
                            ProductShelf(
                                title: ProductHubKinds.plural(kind),
                                products: products.filter { ProductHubKinds.normalize($0.productKind) == kind },
                                installedIDs: app.catalogue.installedIDs
                            ) { product in
                                app.navigation.open(.productHub(.module(product.id, .overview)))
                            }
                        }
                    } else {
                        ProductShelf(
                            title: "Products",
                            products: products,
                            installedIDs: app.catalogue.installedIDs
                        ) { product in
                            app.navigation.open(.productHub(.module(product.id, .overview)))
                        }
                    }
                    if app.catalogue.catalogueTruncated {
                        Text("The server may have more products than this app could load, so this page may be incomplete.")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                        Text("Publisher not found").font(.title3.bold())
                        Text("No product in the Hub is published under this publisher.")
                            .foregroundStyle(.secondary)
                        Button("Browse the Product Hub") {
                            app.navigation.open(.productHub(.collection(.featured)))
                        }
                    }
                }
            }
            .padding(ModulaLayout.contentInset)
            .padding(.bottom, 140)
        }
        .modulaSoftScrollEdge()
        .modulaCanvas()
        .navigationTitle(publisherName ?? "Publisher")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("publisher.\(publisherID)")
        .task { if !app.catalogue.loaded { await app.catalogue.load() } }
    }
}
