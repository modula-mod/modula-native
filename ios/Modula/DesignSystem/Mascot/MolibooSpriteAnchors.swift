import Foundation

// Wearable anchors for the sprite being (2026-12-13).
//
// One rule makes wearables free: draw them INSIDE the pose transform the
// sprite painter already applies (lift, tilt, squash, facing), in the same
// design space, between its passes — back items before the body, neck and
// body after it, hand and feet with the limbs, head and face last. Then
// every frame table in MolibooSpriteStates.swift animates every outfit
// with no per-state wearable work, exactly as rig anchors did.
//
// Points read the look body dimensions and replicate the painter arm
// circle, foot cycle and tail root; written tests pin the arm/foot maths,
// and the wearables track must sheet a dressed being in every state.

struct MolibooSpriteAnchor: Equatable, Sendable {
    var x: Double
    var y: Double
    var rotationDeg: Double = 0
    /// 1 = cloth, rides the squash whole; 0 = rigid (lantern, glasses),
    /// counter-scaled by the drawer so it stays itself.
    var squashFollow: Double = 0.7
}

enum MolibooSpriteAnchors {

    static func anchors(look: MolibooSpriteLook,
                        pose: MolibooSpritePose) -> [String: MolibooSpriteAnchor] {
        let w = look.bodyWidth
        let h = look.bodyHeight
        let top = -h - 0.05
        func rot(_ x: Double, _ y: Double, around cx: Double, _ cy: Double,
                 deg: Double) -> (Double, Double) {
            let a = deg * .pi / 180
            return (cx + (x - cx) * cos(a) - (y - cy) * sin(a),
                    cy + (x - cx) * sin(a) + (y - cy) * cos(a))
        }
        var out: [String: MolibooSpriteAnchor] = [
            // Headwear sits on the crown and takes a damped crest lag;
            // it must be fitted AROUND the crest/ears, never over them
            // (Track A extents are the fit contract, not this point).
            "headTop": .init(x: 0, y: top + 0.05, rotationDeg: pose.crestDeg * 0.35,
                             squashFollow: 0.45),
            "face": .init(x: pose.gazeX * 0.035, y: -0.52 + look.faceOffset + pose.gazeY * 0.025,
                          squashFollow: 0.3),
            "neck": .init(x: 0, y: -0.385, squashFollow: 0.9),
            "chest": .init(x: 0, y: -0.29, squashFollow: 0.9),
            "waist": .init(x: 0, y: -0.15, squashFollow: 0.9),
            "back": .init(x: 0, y: -0.34, squashFollow: 0.9),
            "aura": .init(x: 0, y: -0.40, squashFollow: 0),
            "ground": .init(x: 0, y: 0, squashFollow: 0),
        ]

        // Hands: the painter's arm circle, exactly. Only families with
        // arms get hands — a wisp lantern hangs from the aura or not
        // at all, and the fit table, not this file, decides.
        if ["cub", "puff", "sprite"].contains(look.family) {
            for s in [-1.0, 1.0] {
                let raise = (s < 0 ? pose.armL : pose.armR) * .pi / 180
                let sx = s * (w / 2 - 0.05), sy = -0.36
                let ang = 0.5 + raise
                out[s < 0 ? "handL" : "handR"] = .init(
                    x: sx + s * sin(ang) * 0.155, y: sy + cos(ang) * 0.155,
                    rotationDeg: (s < 0 ? pose.armL : pose.armR) * 0.35,
                    squashFollow: 0.25)
            }
        }
        // Feet: cub only, on the run cycle, so boots run.
        if look.family == "cub" {
            for s in [-1.0, 1.0] {
                let ph = s * pose.legPhase
                out[s < 0 ? "footL" : "footR"] = .init(
                    x: s * 0.15 + ph * 0.10 + s * 0.02,
                    y: -0.025 - max(0, ph) * 0.07, squashFollow: 0.3)
            }
            let tip = rot(0.47, -0.45 * look.featureScale - 0.06, around: 0.18, -0.14, deg: pose.tailDeg)  // curl cream tip
            out["tailTip"] = .init(x: tip.0, y: tip.1,
                                   rotationDeg: pose.tailDeg, squashFollow: 0.5)
        }
        if look.family == "wisp" {
            out["tailTip"] = .init(x: 0.20 - pose.tailDeg / 90 * 0.6, y: -0.03,
                                   squashFollow: 0.4)
        }
        if look.family == "sprite" {
            // Cape/back fit must stay off the wings; the roots are where
            // that is judged.
            out["wingL"] = .init(x: -0.08, y: -0.46, rotationDeg: pose.wingDeg)
            out["wingR"] = .init(x: 0.08, y: -0.46, rotationDeg: -pose.wingDeg)
        }
        return out
    }

    /// Counter-scale for a rigid item drawn inside the pose transform:
    /// squashFollow 1 keeps the being's squash, 0 cancels it whole.
    static func itemScale(anchor: MolibooSpriteAnchor,
                          pose: MolibooSpritePose) -> (x: Double, y: Double) {
        func f(_ s: Double) -> Double {
            s == 0 ? 1 : pow(abs(s), -(1 - min(1, max(0, anchor.squashFollow))))
        }
        return (f(pose.squashX), f(pose.squashY))
    }
}
