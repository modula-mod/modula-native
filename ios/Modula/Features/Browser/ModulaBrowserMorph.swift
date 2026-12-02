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
// only the scale morph runs.
//
// The morph origin is the tapped link: `ModulaBrowserSource.originFrame`
// (the post's global frame, plumbed by the link router). No origin (debug
// hook, notification, chat link without a post) falls back to the card
// centre. A `glassEffectID` cross-view morph was considered and rejected:
// the browser sheet is a separate `UIHostingController` presented
// `.overFullScreen`, so no shared `GlassEffectContainer` can contain both the
// tapped link and the sheet — see the PR body.
@MainActor
enum ModulaBrowserMorph {
    /// Veil strength at a given drawer progress (0 = post, 1 = page open):
    /// none at rest, peak mid-morph. The glass fades out as the card docks,
    /// so at rest nothing sits over the page at all.
    static func veilOpacity(progress: CGFloat) -> Double {
        let clamped = min(max(progress, 0), 1)
        return sin(.pi * clamped)
    }

    /// Scale anchor for the card, from the tapped post's global frame: the
    /// card grows out of the link. Falls back to the centre when there is no
    /// origin (or the geometry is degenerate).
    static func anchor(originFrame: CGRect?, size: CGSize) -> UnitPoint {
        guard let originFrame, size.width > 0, size.height > 0 else { return .center }
        let x = min(max(originFrame.midX / size.width, 0), 1)
        let y = min(max(originFrame.midY / size.height, 0), 1)
        return UnitPoint(x: x, y: y)
    }

    /// The morph runs only when motion is allowed, transparency is allowed,
    /// and glass is not thinned to opaque (Low Power / thermal). `calm` is
    /// `ModulaEffectGate.reduceMotion(systemReduceMotion)` resolved by the
    /// caller, so this stays a pure function of its inputs.
    static func shouldMorph(calm: Bool, reduceTransparency: Bool, lighterGlass: Bool) -> Bool {
        !calm && !reduceTransparency && !lighterGlass
    }
}
