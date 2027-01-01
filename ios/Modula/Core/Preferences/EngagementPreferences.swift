import SwiftUI
import Observation

// MARK: - Engagement metrics & post swipes (Settings › Appearance › Engagement & Swipes)
//
// One local preference for how the post action row is drawn (which real
// actions, in which order, with or without counts, how they are spaced)
// and what a horizontal swipe on a post does in each direction. Stored
// on this iPhone only, like Custom navigation.

/// A real post action the action row can show. Every case is wired to the
/// same closure the card already uses for that action.
enum PostMetricAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case react, comment, repost, save, share, copyLink

    var id: String { rawValue }

    var title: String {
        switch self {
        case .react: "React"
        case .comment: "Comment"
        case .repost: "Repost"
        case .save: "Save"
        case .share: "Share"
        case .copyLink: "Copy link"
        }
    }

    var symbol: String {
        switch self {
        case .react: "heart"
        case .comment: "bubble.right"
        case .repost: "arrow.2.squarepath"
        case .save: "bookmark"
        case .share: "paperplane"
        case .copyLink: "link"
        }
    }

    /// The row as it has always been drawn.
    static let defaultOrder: [PostMetricAction] = [.react, .comment, .repost, .save, .share, .copyLink]
    /// Copy link lives in the post menu by default; it can be added to the row.
    static let defaultHidden: Set<PostMetricAction> = [.copyLink]
}

/// How the visible actions sit across the row.
enum PostMetricLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    /// modula's default: the first actions on the left, the last two on the right.
    case split
    /// Equal gaps between every action, edge to edge.
    case even
    /// All actions packed together on the left.
    case compact

    var id: String { rawValue }
    var title: String {
        switch self {
        case .split: "Split"
        case .even: "Even"
        case .compact: "Compact"
        }
    }
}

/// What a horizontal swipe on a post does. Every choice is a real action.
enum PostSwipeChoice: String, Codable, CaseIterable, Identifiable, Sendable {
    case off, save, share, react, comment, repost, copyLink

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Off"
        case .save: "Save"
        case .share: "Share"
        case .react: "React"
        case .comment: "Comment"
        case .repost: "Repost"
        case .copyLink: "Copy link"
        }
    }

    static let defaultRight: PostSwipeChoice = .save
    static let defaultLeft: PostSwipeChoice = .share
}

/// The stored shape, sanitised on every read and write so a damaged or
/// older blob can never drop or duplicate an action.
struct EngagementSnapshot: Codable, Equatable, Sendable {
    var order: [String] = PostMetricAction.defaultOrder.map(\.rawValue)
    var hidden: [String] = PostMetricAction.defaultHidden.map(\.rawValue)
    var showCounts = true
    var showBar = true
    var layout: String = PostMetricLayout.split.rawValue
    var swipeRight: String = PostSwipeChoice.defaultRight.rawValue
    var swipeLeft: String = PostSwipeChoice.defaultLeft.rawValue

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        order = try c.decodeIfPresent([String].self, forKey: .order) ?? order
        hidden = try c.decodeIfPresent([String].self, forKey: .hidden) ?? hidden
        showCounts = try c.decodeIfPresent(Bool.self, forKey: .showCounts) ?? showCounts
        showBar = try c.decodeIfPresent(Bool.self, forKey: .showBar) ?? showBar
        layout = try c.decodeIfPresent(String.self, forKey: .layout) ?? layout
        swipeRight = try c.decodeIfPresent(String.self, forKey: .swipeRight) ?? swipeRight
        swipeLeft = try c.decodeIfPresent(String.self, forKey: .swipeLeft) ?? swipeLeft
    }

    /// Known actions once each, in stored order, then any missing ones in
    /// their default order; unknown names and duplicates are dropped.
    static func sanitizedOrder(_ raw: [String]) -> [PostMetricAction] {
        var seen: [PostMetricAction] = []
        for name in raw {
            guard let action = PostMetricAction(rawValue: name), !seen.contains(action) else { continue }
            seen.append(action)
        }
        for action in PostMetricAction.defaultOrder where !seen.contains(action) { seen.append(action) }
        return seen
    }

    var sanitized: EngagementSnapshot {
        var copy = self
        copy.order = Self.sanitizedOrder(order).map(\.rawValue)
        var hiddenSet = Set(hidden.compactMap(PostMetricAction.init(rawValue:)))
        // A row with nothing in it would look broken; React always stays.
        if hiddenSet.count == PostMetricAction.allCases.count { hiddenSet.remove(.react) }
        copy.hidden = PostMetricAction.defaultOrder.filter(hiddenSet.contains).map(\.rawValue)
        if PostMetricLayout(rawValue: layout) == nil { copy.layout = PostMetricLayout.split.rawValue }
        if PostSwipeChoice(rawValue: swipeRight) == nil { copy.swipeRight = PostSwipeChoice.defaultRight.rawValue }
        if PostSwipeChoice(rawValue: swipeLeft) == nil { copy.swipeLeft = PostSwipeChoice.defaultLeft.rawValue }
        return copy
    }
}

@MainActor @Observable
final class EngagementPreferences {
    static let shared = EngagementPreferences()
    static let storageKey = "modula.engagement.v1"

    @ObservationIgnored private let defaults: UserDefaults
    private var state: EngagementSnapshot { didSet { save() } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode(EngagementSnapshot.self, from: data) {
            state = saved.sanitized
        } else {
            state = EngagementSnapshot()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: Self.storageKey) }
    }

    var order: [PostMetricAction] { EngagementSnapshot.sanitizedOrder(state.order) }
    var hidden: Set<PostMetricAction> { Set(state.hidden.compactMap(PostMetricAction.init(rawValue:))) }
    /// Actions drawn in the row, in the user's order.
    var visibleActions: [PostMetricAction] {
        let hidden = hidden
        return order.filter { !hidden.contains($0) }
    }
    var showCounts: Bool { state.showCounts }
    var showBar: Bool { state.showBar }
    var layout: PostMetricLayout { PostMetricLayout(rawValue: state.layout) ?? .split }
    var swipeRight: PostSwipeChoice { PostSwipeChoice(rawValue: state.swipeRight) ?? .save }
    var swipeLeft: PostSwipeChoice { PostSwipeChoice(rawValue: state.swipeLeft) ?? .share }

    func isVisible(_ action: PostMetricAction) -> Bool { !hidden.contains(action) }

    func setVisible(_ action: PostMetricAction, _ visible: Bool) {
        var next = state
        var set = hidden
        if visible { set.remove(action) } else { set.insert(action) }
        next.hidden = set.map(\.rawValue)
        state = next.sanitized
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        var list = order
        list.move(fromOffsets: source, toOffset: destination)
        setOrder(list)
    }

    /// Moves one action by a step (VoiceOver / menu reorder).
    func move(_ action: PostMetricAction, by delta: Int) {
        var list = order
        guard let index = list.firstIndex(of: action) else { return }
        let target = index + delta
        guard list.indices.contains(target) else { return }
        list.swapAt(index, target)
        setOrder(list)
    }

    func setOrder(_ list: [PostMetricAction]) {
        var next = state
        next.order = list.map(\.rawValue)
        state = next.sanitized
    }

    func setShowCounts(_ value: Bool) { var n = state; n.showCounts = value; state = n.sanitized }
    func setShowBar(_ value: Bool) { var n = state; n.showBar = value; state = n.sanitized }
    func setLayout(_ value: PostMetricLayout) { var n = state; n.layout = value.rawValue; state = n.sanitized }
    func setSwipeRight(_ value: PostSwipeChoice) { var n = state; n.swipeRight = value.rawValue; state = n.sanitized }
    func setSwipeLeft(_ value: PostSwipeChoice) { var n = state; n.swipeLeft = value.rawValue; state = n.sanitized }

    var isDefault: Bool { state.sanitized == EngagementSnapshot() }

    func reset() { state = EngagementSnapshot() }

    /// Short summary for the Appearance entry row.
    var summary: String {
        if isDefault { return "Default actions, counts and swipes" }
        var parts: [String] = []
        if !showBar { parts.append("Bar hidden") } else {
            parts.append(visibleActions.map(\.title).joined(separator: " · "))
            if !showCounts { parts.append("counts hidden") }
        }
        return parts.joined(separator: ", ")
    }
}
