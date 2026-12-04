import SwiftUI

// MARK: - Browser speed (glass morph)
//
// The entrance morph that replaced the Metal warp (PR 3): the old warp ran a
// custom shader over a snapshot of the web view, and shaders can't rasterise
// a live WKWebView — so the snapshot was blank until first paint and the user
// stared at a blank cover for ~0.5 s. The morph below runs over the LIVE web
// view instead: a real iOS 26 `glassEffect` veil samples the live page as its
// backdrop, so first paint shows through the morph the moment it lands. No
// snapshot is taken anywhere; the live page is never covered by an opaque
// layer, and the morph ends when its spring ends (~0.46 s), not when the page
// paints — paint is visible throughout.
//
// The veil is deliberately NOT `modulaGlass`: that helper's fallbacks (Reduce
// Transparency, Low Power / thermal "lighter" mode) render an opaque fill,
// which would re-introduce exactly the blank cover this removes. The veil is
// direct `Glass.clear`, gated on the same conditions by `shouldMorph`, so it
// is translucent by construction. On iOS < 26 the veil renders as nothing and
// only the rect morph runs.
//
// The morph origin is the tapped LINK: `ModulaBrowserSource.linkFrame` (the
// link's rect, resolved at tap time from the finger's touch-down point),
// falling back to the post's frame (`originFrame`) and then to the full card.
// The card interpolates its rect from that start rect to the open rect, so it
// grows out of the actual link and shrinks back into it on close — instead of
// unrolling from the post's top edge, which is what the pre-17 entrance did
// and which read as a slide whenever the post filled the screen (post detail).
// A `glassEffectID` cross-view morph was considered and rejected: the browser
// sheet is a separate `UIHostingController` presented `.overFullScreen`, so no
// shared `GlassEffectContainer` can contain both the tapped link and the
// sheet — see the PR body.
// Pure helpers (no state), so this is deliberately NOT @MainActor: the rect
// math is called from nonisolated code too (`ModulaFrameBox.linkRect`) as
// well as from views.
enum ModulaBrowserMorph {
    /// The card's start size at the link: a visible sliver of the link line,
    /// wide enough to read as a card, never wider than the post.
    static let linkStartWidth: CGFloat = 260
    static let linkStartHeight: CGFloat = 32

    /// Veil strength at a given drawer progress (0 = post, 1 = page open):
    /// none at rest, peak mid-morph. The glass fades out as the card docks,
    /// so at rest nothing sits over the page at all.
    static func veilOpacity(progress: CGFloat) -> Double {
        let clamped = min(max(progress, 0), 1)
        return sin(.pi * clamped)
    }

    /// The card's start rect: a small card centred on the tap point, clamped
    /// inside the post frame. Nil when the geometry is degenerate (zero-size
    /// post frame, or the tap outside it) — the caller falls back to the post
    /// frame, then to the full card.
    static func linkRect(around point: CGPoint, in postFrame: CGRect) -> CGRect? {
        guard postFrame.width > 0, postFrame.height > 0, postFrame.contains(point) else { return nil }
        let width = min(postFrame.width, linkStartWidth)
        let height = min(postFrame.height, linkStartHeight)
        let x = min(max(point.x - width / 2, postFrame.minX), postFrame.maxX - width)
        let y = min(max(point.y - height / 2, postFrame.minY), postFrame.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// The card's rect at a morph progress: linear interpolation from the
    /// start rect (the link) to the open rect. The spring on `progress`
    /// supplies the easing, so this stays a plain lerp.
    static func cardRect(progress: CGFloat, from start: CGRect, to end: CGRect) -> CGRect {
        let p = min(max(progress, 0), 1)
        func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * p }
        return CGRect(
            x: lerp(start.minX, end.minX),
            y: lerp(start.minY, end.minY),
            width: lerp(start.width, end.width),
            height: lerp(start.height, end.height))
    }

    /// The bottom bar (close / domain / reload) stays hidden while the card
    /// is still growing, so it never floats over the page mid-morph; it fades
    /// in only once the card is nearly docked.
    static func bottomBarOpacity(progress: CGFloat) -> Double {
        let p = min(max(progress, 0), 1)
        guard p > 0.85 else { return 0 }
        let t = (p - 0.85) / 0.15
        return Double(t * t * (3 - 2 * t))
    }

    /// The morph runs only when motion is allowed, transparency is allowed,
    /// and glass is not thinned to opaque (Low Power / thermal). `calm` is
    /// `ModulaEffectGate.reduceMotion(systemReduceMotion)` resolved by the
    /// caller, so this stays a pure function of its inputs.
    static func shouldMorph(calm: Bool, reduceTransparency: Bool, lighterGlass: Bool) -> Bool {
        !calm && !reduceTransparency && !lighterGlass
    }
}
