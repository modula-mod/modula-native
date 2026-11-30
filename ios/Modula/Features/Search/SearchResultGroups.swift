import SwiftUI

// Round 35: Search results layout. In the All scope, results are grouped into People, Topics, Posts,
// Modules (and Other) sections, in the order they first appear, each with a compact header, its count,
// and "See all" that switches to that scope once a group has more than it previews. One kind of
// result (or any other scope) keeps the plain list.

struct SearchResultGroup: Identifiable {
    let key: String
    var hits: [SearchHit]
    var id: String { key }

    var title: String {
        switch key {
        case "people": "People"
        case "topics": "Topics"
        case "posts": "Posts"
        case "modules": "Modules"
        default: "More"
        }
    }

    var symbol: String {
        switch key {
        case "people": "person.2.fill"
        case "topics": "number"
        case "posts": "text.bubble.fill"
        case "modules": "shippingbox.fill"
        default: "ellipsis.circle.fill"
        }
    }
}

enum SearchResultGrouping {
    /// Rows shown per group before "See all".
    static let previewCount = 3

    static func key(for entityType: String) -> String {
        switch entityType {
        case "profile": "people"
        case "topic": "topics"
        case "post": "posts"
        case "module", "module-release": "modules"
        default: "other"
        }
    }

    /// Groups in first-appearance order; order inside a group is kept.
    static func groups(_ hits: [SearchHit]) -> [SearchResultGroup] {
        var order: [String] = []
        var buckets: [String: [SearchHit]] = [:]
        for hit in hits {
            let k = key(for: hit.entityType)
            if buckets[k] == nil { order.append(k) }
            buckets[k, default: []].append(hit)
        }
        return order.map { SearchResultGroup(key: $0, hits: buckets[$0] ?? []) }
    }

    static func showsSeeAll(_ group: SearchResultGroup) -> Bool {
        group.key != "other" && group.hits.count > previewCount
    }
}
