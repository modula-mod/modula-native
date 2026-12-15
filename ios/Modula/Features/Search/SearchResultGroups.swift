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

/// Round 49: search shortcuts. "@ann" searches People for "ann" and "#design" searches Topics for
/// "design", like the rest of the app writes handles and tags. Only the first character counts,
/// and a lone "@" or "#" is left alone.
enum SearchQuerySyntax {
    enum Hint: Equatable { case people, topics }

    static func hint(_ query: String) -> Hint? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count > 1, let first = q.first else { return nil }
        switch first {
        case "@": return .people
        case "#": return .topics
        default: return nil
        }
    }

    /// What goes to the server: the query without its leading "@" / "#".
    static func term(_ query: String) -> String {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hint(q) != nil else { return query }
        return String(q.dropFirst())
    }
}


// MARK: - Find 440: the filters as a sentence, the pills as the truth
//
// Search's active state read back as one plain sentence ("Everything
// matching “design”, without modules, people first."), collapsing to
// editable pills once the person scrolls into the results. The sentence
// is only ever rendered FROM the filter state — prose is never parsed
// back into hidden filters, so the pills (and the scope tabs and field
// above them) stay the single source of truth. Clause assembly lives in
// this one pure function so a future localisation replaces the whole
// sentence shape, not scattered fragments; the source language is en-GB.
enum SearchFilterSentence {
    /// Scroll past this and the sentence gives way to the pills.
    static let collapseOffset: CGFloat = 64
    /// Back above this and the sentence returns. The gap between the two
    /// is hysteresis: the bar sits outside the scroll view, so its own
    /// height change must never flip it straight back.
    static let expandOffset: CGFloat = 8
    /// The pills are the advertised VoiceOver/motor route, so they meet
    /// the full touch minimum, never a compact-chip height.
    static let pillMinHeight: CGFloat = GeneratedDesignContract.Layout.minimumTouchTarget

    /// The active filters as one sentence, or nil when there is no query
    /// to describe (idle Search keeps its clean start). The two All-scope
    /// preferences are named only in All, and only when they change what
    /// is shown: a default that changes nothing earns no clause.
    static func sentence(query: String, scopeID: String, scopeTitle: String,
                         includesModules: Bool, peopleFirst: Bool) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // The term the server is actually asked for ("@ann" reads as the
        // People search for "ann" it really is).
        let term = SearchQuerySyntax.term(trimmed)
        var clauses = [scopeID == "all"
            ? "Everything matching “\(term)”"
            : "\(scopeTitle) matching “\(term)”"]
        if scopeID == "all" {
            if !includesModules { clauses.append("without modules") }
            if peopleFirst { clauses.append("people first") }
        }
        return clauses.joined(separator: ", ") + "."
    }

    /// Collapse state after a scroll offset, with hysteresis.
    static func collapsed(current: Bool, offset: CGFloat) -> Bool {
        if offset > collapseOffset { return true }
        if offset < expandOffset { return false }
        return current
    }
}

/// The pinned bar under Search's field and scope tabs: the sentence at
/// rest, the editable pills when collapsed by scrolling or opened with
/// "Edit filters" — the visible control means the pills are never
/// scroll-only (VoiceOver and motor access reach them at the top, and
/// Reduce Motion simply swaps the two states without animation). The
/// pills themselves are built by the screen, over its real filter state.
struct SearchSentenceHeader<Pills: View>: View {
    let sentence: String
    let collapsed: Bool
    @Binding var showsPills: Bool
    @ViewBuilder var pills: () -> Pills

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var pillsShown: Bool { collapsed || showsPills }

    var body: some View {
        Group {
            if pillsShown {
                pills()
                    .transition(.opacity)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: ModulaSpacing.sm) {
                    Text(sentence)
                        .font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("search.sentence")
                    Spacer(minLength: 0)
                    Button("Edit filters") { showsPills = true }
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .accessibilityIdentifier("search.sentence.edit")
                }
                .transition(.opacity)
            }
        }
        .animation(ModulaEffectGate.reduceMotion(reduceMotion) ? nil : .snappy, value: pillsShown)
    }
}
