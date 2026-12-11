import Foundation

/// Search matches every word of the query in any order across a
/// module's name, publisher, kind and description (diacritic- and case-insensitive), and ranks
/// results so name matches come first. Pure and nonisolated so tests can call it directly.
enum ProductHubSearch {
    nonisolated static func score(name: String, publisher: String, kind: String, description: String, query: String) -> Int? {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let words = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return 0 }
        let kindText = kind.replacingOccurrences(of: "-", with: " ")
        var total = 0
        for word in words {
            if name.range(of: word, options: options.union(.anchored)) != nil { total += 100 }
            else if name.range(of: word, options: options) != nil { total += 60 }
            else if publisher.range(of: word, options: options) != nil { total += 30 }
            else if kindText.range(of: word, options: options) != nil { total += 20 }
            else if description.range(of: word, options: options) != nil { total += 10 }
            else { return nil }
        }
        return total
    }

    nonisolated static func rank(_ products: [CatalogueProduct], query: String) -> [CatalogueProduct] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return products }
        return products
            .compactMap { product -> (CatalogueProduct, Int)? in
                score(name: product.name, publisher: product.publisherName, kind: product.productKind,
                      description: product.description, query: trimmed).map { (product, $0) }
            }
            .sorted { lhs, rhs in
                lhs.1 != rhs.1 ? lhs.1 > rhs.1 : lhs.0.name.localizedStandardCompare(rhs.0.name) == .orderedAscending
            }
            .map(\.0)
    }
}

extension ProductHubSearch {
    /// The unified Hub search: registry products and Gubic games ranked by
    /// the same scoring, matching name, publisher, kind language, summary
    /// and — for games — genre and categories. One search, everything.
    nonisolated static func rank(_ items: [ProductHubItem], query: String) -> [ProductHubItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        return items
            .compactMap { item -> (ProductHubItem, Int)? in
                score(name: item.name, publisher: item.publisher, kind: item.kind,
                      description: item.searchText, query: trimmed).map { (item, $0) }
            }
            .sorted { lhs, rhs in
                lhs.1 != rhs.1 ? lhs.1 > rhs.1 : lhs.0.name.localizedStandardCompare(rhs.0.name) == .orderedAscending
            }
            .map(\.0)
    }
}
