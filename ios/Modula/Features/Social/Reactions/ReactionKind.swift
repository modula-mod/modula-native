import Foundation

/// The one post-reaction vocabulary: the server's own eight
/// `SocialReaction` kinds. This file used to decode summaries into a
/// second, lossy client vocabulary (fire, insightful and curious all
/// became "Wow", celebrate became "Love"), so a fire reaction showed
/// as fire on the post and as Wow in the reactions panel, even after a
/// refresh re-decoded the same server truth. There is no sad or angry
/// kind on the server today; those picker glyphs are a local glyph on
/// a Like, and nothing here invents a Sad or Angry row for them.
extension SocialReaction {
    var emoji: String {
        switch self {
        case .like: "❤️"
        case .love: "😍"
        case .laugh: "😂"
        case .fire: "🔥"
        case .celebrate: "🎉"
        case .insightful: "💡"
        case .support: "🙏"
        case .curious: "😮"
        }
    }
}

struct ReactionSummary: Hashable, Sendable {
    var total: Int
    var viewerReaction: SocialReaction?
    var breakdown: [SocialReaction: Int]

    static let empty = ReactionSummary(total: 0, viewerReaction: nil, breakdown: [:])

    /// Decode only from explicit payload. Never fabricate from visible
    /// people, and never relabel a kind this build does not know: an
    /// unknown server string is dropped from the breakdown rather than
    /// shown under a name it does not have.
    static func decode(from value: JSONValue?) -> ReactionSummary? {
        guard let value else { return nil }
        let breakdownValue = value["breakdown"]
            ?? value["reactionBreakdown"]
            ?? value["byType"]
            ?? value["by_type"]
        if let breakdownValue {
            var breakdown: [SocialReaction: Int] = [:]
            if case .object(let object) = breakdownValue {
                for (key, count) in object {
                    if let kind = SocialReaction(rawValue: key.lowercased()),
                       let amount = count.int, amount > 0 {
                        breakdown[kind, default: 0] += amount
                    }
                }
            }
            let viewer = (value["viewerReaction"]?.string ?? value["viewer_reaction"]?.string)
                .flatMap { SocialReaction(rawValue: $0.lowercased()) }
            let total = value["total"]?.int ?? breakdown.values.reduce(0, +)
            return ReactionSummary(total: total, viewerReaction: viewer, breakdown: breakdown)
        }
        return nil
    }

    func count(for kind: SocialReaction) -> Int {
        breakdown[kind] ?? 0
    }

    var presentKinds: [SocialReaction] {
        SocialReaction.allCases.filter { count(for: $0) > 0 }
    }

    /// Present kinds, most first; ties keep the server vocabulary's
    /// order so the chip and the panel never shuffle between renders.
    var rankedKinds: [SocialReaction] {
        presentKinds.sorted { lhs, rhs in
            if count(for: lhs) != count(for: rhs) { return count(for: lhs) > count(for: rhs) }
            let order = SocialReaction.allCases
            return (order.firstIndex(of: lhs) ?? 0) < (order.firstIndex(of: rhs) ?? 0)
        }
    }

    /// The optimistic summary for a viewer change, pure so tests can
    /// hold it. With a real breakdown the viewer's one count moves.
    /// Without one, a summary is only predicted when the whole truth
    /// is known (the post had no reactions, or the viewer's was the
    /// only one); an unknown mixed breakdown stays unknown and the
    /// server response fills it in, rather than a guessed breakdown
    /// flashing on screen.
    static func predicted(
        existing: ReactionSummary?,
        previous: SocialReaction?,
        next: SocialReaction?,
        newTotal: Int
    ) -> ReactionSummary? {
        if var summary = existing {
            if let previous {
                let remaining = (summary.breakdown[previous] ?? 0) - 1
                summary.breakdown[previous] = remaining > 0 ? remaining : nil
            }
            if let next {
                summary.breakdown[next, default: 0] += 1
            }
            summary.total = max(0, newTotal)
            summary.viewerReaction = next
            return summary
        }
        if previous == nil, newTotal == (next == nil ? 0 : 1) {
            return ReactionSummary(
                total: max(0, newTotal),
                viewerReaction: next,
                breakdown: next.map { [$0: 1] } ?? [:])
        }
        if previous != nil, newTotal <= 1 {
            return ReactionSummary(
                total: max(0, newTotal),
                viewerReaction: next,
                breakdown: next.map { [$0: 1] } ?? [:])
        }
        return nil
    }
}

enum ReactionBackendCapabilities {
    /// GET `/v1/posts/:id/reactions` is live (`viewerReaction`, `total`, `byType`).
    /// Mutation is live too: PUT/DELETE `/v1/posts/:id/reaction` is registered in
    /// production (verified 2026-12-08 against api.modula.digital, production commit
    /// a230515b: unauthenticated PUT answers 401, not 404) and the server reaction
    /// type set matches the client SocialReaction vocabulary exactly. Multi-reactions
    /// enabled by Andrei's go 2026-12-08 (flaw-hunt H9).
    static let multiReactionHTTP = true
    static let breakdownHTTP = true
    static let reactionsListHTTP = false
}
