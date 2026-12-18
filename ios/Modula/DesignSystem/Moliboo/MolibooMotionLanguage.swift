import SwiftUI

/// The one motion language for every Moliboo surface (Moliboo
/// Overhaul §3). Before this file, every Moliboo screen invented its
/// own springs and durations — a 0.34/0.82 here, an easeInOut there —
/// so nothing in the World moved alike, and the section switcher
/// hid the mismatch behind a 180 ms sleep-then-push choreography.
///
/// The contract this file owns (Overhaul §3, rules 1–6):
///
/// - Every Moliboo spring derives from the four tokens below.
///   Durations are never typed inline in a Moliboo view again.
/// - Selection state changes immediately and the morph IS the
///   transition: each token is a spring on state, so reversing
///   mid-flight retargets instead of queueing.
/// - Reduce Motion is a rendering mode, not an afterthought:
///   `resolve(_:reduceMotion:)` collapses every token to the calm
///   crossfade, decided here, once, from the same reduce-motion
///   answer the caller already resolved (the system setting or
///   modula's own calm choice).
enum MolibooMotionLanguage {
    /// Tab morphs, stage swaps, room light blends.
    static let morph: Animation = .spring(response: 0.52, dampingFraction: 0.86)
    /// Need bubble, sticker send, piece placement settle, press feedback.
    static let pop: Animation = .spring(response: 0.34, dampingFraction: 0.68)
    /// Every panel detent and every in-shell panel presentation.
    static let panel: Animation = .spring(response: 0.46, dampingFraction: 0.86)
    /// Binder page turns, certificate present.
    static let page: Animation = .spring(response: 0.48, dampingFraction: 0.92)
    /// Reduce Motion / calm mode: an opacity crossfade — the only
    /// animation allowed there.
    static let calm: Animation = .easeInOut(duration: 0.25)

    enum Token {
        case morph, pop, panel, page
    }

    static func spring(_ token: Token) -> Animation {
        switch token {
        case .morph: return morph
        case .pop: return pop
        case .panel: return panel
        case .page: return page
        }
    }

    /// The animation a token means in the current motion mode: the
    /// token's spring, or the calm crossfade under Reduce Motion.
    static func resolve(_ token: Token, reduceMotion: Bool) -> Animation {
        reduceMotion ? calm : spring(token)
    }
}
