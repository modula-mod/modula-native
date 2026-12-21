import SwiftUI

// Moliboo sprite language (Andrei, 2026-12-13 13:29: "How about something
// like this?"). Inspiration only — the reference character is never copied;
// these are Modula's own five families and silhouettes.
//
// The law, ruthlessly simple so it can be flawless:
//   one bold dark outline · two flat colours + cream belly · tiny dark eyes
//   one big silhouette feature per being · no gradients, no texture, no
//   pattern wallpaper · detail only in ears / crest / wings / tail
// Posters remain collectible painted art; in-app beings are sprites, because
// a sprite is readable at 32pt, recolours exactly from DNA, layers wearables
// cleanly, and animates expressively. Family truth is structural:
//   cub grounded (ears, tail, arms, feet) · puff hovers (fluff, sprout, paws)
//   orb hovers (fins, no paws/feet) · wisp glides (bell + tendrils, armless)
//   sprite flies (big wings, paws, no feet)
// No RNG, no Date() in painters: a pose is a pure value, animation states are
// pure functions of phase, so sheets, tests and the live stage agree.

struct MolibooSpriteLook: Equatable, Sendable {
    var family: String            // puff / orb / wisp / sprite / cub
    var body: MolibooRGB          // DNA ramp mid
    var accent: MolibooRGB        // DNA ramp accent (crest / wings / inner ear)
    var cream: MolibooRGB         // DNA ramp belly
    /// Pruned painter reads, never raw catalogue ids (MolibooSpriteAdapter).
    var crest: String = "sprout"  // sprout bud curl tuft antenna circlet plume halo crystal
    var side: String = "round"    // family dialect; see adapter tables
    var tail: String = "curl"     // curl plume pom ribbon motes
    var featureScale: Double = 1
    var bodyWidth: Double = 0.64
    var bodyHeight: Double = 0.68
    var faceOffset: Double = 0
    var eyeClass: String = "round"   // round small lidded large
    var mouthClass: String = "smile" // smile open cat small (rest only)
    var marking: String = "clean" // clean glyph spots stripe
    var outline: MolibooRGB = MolibooRGB(red: 0.13, green: 0.12, blue: 0.29)
    // Richer deterministic DNA visual variants (safe defaults preserve all callers)
    var bodyVariant: String = "plush"
    var handStyle: String = "paws"
    var eyeStyle: String = "sparkleOval"
    var cheekStyle: String = "roseGlow"
    var markingStyle: String = "clean"
}

/// Wearable draw passes inside the pose transform. The wearables track
/// supplies the closure; this renderer owns only order and transform.
enum MolibooSpriteLayer: Equatable, Sendable { case back, body, limbs, head }

struct MolibooSpritePose: Equatable, Sendable {
    var lift: Double = 0          // design units above ground
    var squashX: Double = 1
    var squashY: Double = 1
    var tiltDeg: Double = 0
    var facing: Double = 1        // 1 right/front, -1 left
    var armL: Double = 0          // degrees from rest, + raises outward
    var armR: Double = 0
    var legPhase: Double = 0      // -1...1 run cycle, cub only
    var wingDeg: Double = 0
    var tailDeg: Double = 0
    var crestDeg: Double = 0
    var eyes: String = "open"     // open blink happy sleepy sad
    var mouth: String = "smile"   // smile open small frown
    var gazeX: Double = 0         // -1...1
    var gazeY: Double = 0
    static let rest = MolibooSpritePose()
}

enum MolibooSpritePainter {
    // Design space: 1.0 = figure unit, origin ground centre, y down.
    // Body .64 x .68, eyes at -.53, belly centre -.21. One outline weight.
    static func draw(_ look: MolibooSpriteLook, pose: MolibooSpritePose,
                     u: Double, in ctx: GraphicsContext,
                     wearable: (MolibooSpriteLayer, [String: MolibooSpriteAnchor],
                                Double, GraphicsContext) -> Void = { _, _, _, _ in }) {
        var c = ctx
        let w = look.bodyWidth
        let h = look.bodyHeight
        let hover: Double = look.family == "cub" ? 0 : 0.07
        c.translateBy(x: 0, y: CGFloat(-(pose.lift + hover) * u))
        c.rotate(by: .degrees(pose.tiltDeg))
        c.scaleBy(x: CGFloat(pose.squashX * pose.facing), y: CGFloat(pose.squashY))
        let d = Draw(u: u, look: look, pose: pose, w: w, h: h)
        let anchors = MolibooSpriteAnchors.anchors(look: look, pose: pose)
        wearable(.back, anchors, u, c)
        d.behind(c)
        d.body(c)
        wearable(.body, anchors, u, c)
        d.front(c)
        wearable(.limbs, anchors, u, c)
        d.face(c)
        wearable(.head, anchors, u, c)
    }

    private struct Draw {
        var u: Double; var look: MolibooSpriteLook; var pose: MolibooSpritePose
        var w: Double; var h: Double
        var ink: Color { look.outline.color }
        var line: Double { max(1.7, u * 0.027) }
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * u, y: y * u) }

        func fill(_ p: Path, _ color: MolibooRGB, _ c: GraphicsContext, stroke: Bool = true) {
            c.fill(p, with: .color(color.color))
            if stroke { c.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: line, lineJoin: .round)) }
        }
        func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double,
                     rot: Double = 0) -> Path {
            var p = Path()
            for i in 0...48 {
                let a = Double(i) / 48 * 2 * .pi
                let x = rx * cos(a), y = ry * sin(a)
                let q = pt(cx + x * cos(rot) - y * sin(rot), cy + x * sin(rot) + y * cos(rot))
                if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
            }
            p.closeSubpath(); return p
        }
        /// A limb/tail/tendril: one round-cap curve stroked dark, then colour.
        /// This is the whole trick — bold outline for free, no ribbon maths.
        func limb(_ a: (Double, Double), _ ctrl: (Double, Double), _ b: (Double, Double),
                  width: Double, color: MolibooRGB, _ c: GraphicsContext) {
            var p = Path(); p.move(to: pt(a.0, a.1))
            p.addQuadCurve(to: pt(b.0, b.1), control: pt(ctrl.0, ctrl.1))
            c.stroke(p, with: .color(ink),
                     style: StrokeStyle(lineWidth: width * u + line * 2, lineCap: .round))
            c.stroke(p, with: .color(color.color),
                     style: StrokeStyle(lineWidth: width * u, lineCap: .round))
        }
        func petal(_ bx: Double, _ by: Double, _ ang: Double, _ len: Double, _ wid: Double) -> Path {
            let dx = sin(ang), dy = -cos(ang), px = cos(ang), py = sin(ang)
            func q(_ t: Double, _ s: Double) -> CGPoint {
                pt(bx + dx * len * t + px * s * wid, by + dy * len * t + py * s * wid)
            }
            var p = Path(); p.move(to: pt(bx, by))
            p.addCurve(to: q(1, 0), control1: q(0.15, 1.05), control2: q(0.68, 0.95))
            p.addCurve(to: pt(bx, by), control1: q(0.68, -0.95), control2: q(0.15, -1.05))
            p.closeSubpath(); return p
        }
        func rotated(_ c: GraphicsContext, _ x: Double, _ y: Double, _ deg: Double) -> GraphicsContext {
            var r = c; r.translateBy(x: CGFloat(x * u), y: CGFloat(y * u))
            r.rotate(by: .degrees(deg)); r.translateBy(x: CGFloat(-x * u), y: CGFloat(-y * u)); return r
        }

        // MARK: behind — the silhouette
        // Pruned reads only (MolibooSpriteAdapter): neighbours in the
        // Track A/B id lists that share a silhouette share a painter.
        func behind(_ c: GraphicsContext) {
            let top = -h - 0.05
            let k = look.featureScale
            trailing(c, k: k)
            switch look.family {
            case "cub":
                for s in [-1.0, 1.0] {
                    switch look.side {
                    case "lop":
                        // A real droop, not stiff ovals glued to the cheeks:
                        // high root, out over the cheek, soft tip below it.
                        limb((s * 0.20, top + 0.07), (s * 0.40, -0.64), (s * 0.37, -0.25),
                             width: 0.13 * k, color: look.body, c)
                        limb((s * 0.25, top + 0.10), (s * 0.38, -0.60), (s * 0.36, -0.30),
                             width: 0.065 * k, color: look.accent, c)
                    case "tall":
                        fill(petal(s * 0.17, top + 0.08, s * 0.38, 0.42 * k, 0.105 * k), look.body, c)
                        fill(petal(s * 0.18, top + 0.07, s * 0.38, 0.30 * k, 0.055 * k), look.accent, c, stroke: false)
                    case "muffs":
                        for (dx, dy, r) in [(0.30, -0.62, 0.13), (0.38, -0.46, 0.12), (0.32, -0.32, 0.10)] {
                            fill(ellipse(s * dx, dy, r * k, r * k), look.body, c)
                        }
                        fill(ellipse(s * 0.34, -0.48, 0.06 * k, 0.06 * k), look.accent, c, stroke: false)
                    case "tufted":
                        fill(ellipse(s * 0.27, top + 0.03, 0.13 * k, 0.13 * k), look.body, c)
                        fill(ellipse(s * 0.27, top + 0.04, 0.07 * k, 0.07 * k), look.accent, c, stroke: false)
                        for a in [-0.35, 0.05, 0.45] {
                            fill(petal(s * 0.30, top - 0.06, s * a + s * 0.2, 0.17 * k, 0.04 * k), look.body, c)
                        }
                    default:  // round
                        fill(ellipse(s * 0.27, top + 0.03, 0.135 * k, 0.135 * k), look.body, c)
                        fill(ellipse(s * 0.27, top + 0.04, 0.075 * k, 0.075 * k), look.accent, c, stroke: false)
                    }
                }
            case "sprite":
                for s in [-1.0, 1.0] {
                    let r = rotated(c, s * 0.08, -0.46, s * -pose.wingDeg)
                    switch look.side {
                    case "petal":
                        fill(petal(s * 0.08, -0.42, s * 1.35, 0.54 * k, 0.20 * k), look.accent, r)
                    case "ribbon":
                        limb((s * 0.08, -0.44), (s * 0.42, -0.58), (s * 0.58 * k, -0.30),
                             width: 0.075, color: look.accent, r)
                        limb((s * 0.08, -0.36), (s * 0.36, -0.28), (s * 0.52 * k, -0.08),
                             width: 0.06, color: look.accent, r)
                    case "crescent":
                        fill(petal(s * 0.08, -0.40, s * 0.95, 0.58 * k, 0.10 * k), look.accent, r)
                    case "fan":
                        for a in [0.75, 1.25, 1.75, 2.2] {
                            fill(petal(s * 0.08, -0.42, s * a, 0.46 * k, 0.085 * k), look.accent, r)
                        }
                    default:  // double
                        fill(petal(s * 0.08, -0.46, s * 1.38, 0.50 * k, 0.17 * k), look.accent, r)
                        fill(petal(s * 0.08, -0.38, s * 2.05, 0.38 * k, 0.13 * k), look.accent, r)
                    }
                    fill(ellipse(s * 0.42, -0.52, 0.045, 0.045), look.cream, r, stroke: false)
                }
            default:  // puff cheek fluff / orb fins / wisp side wisps
                for s in [-1.0, 1.0] {
                    let r = rotated(c, s * 0.20, -0.38,
                                    look.family == "orb" ? s * -pose.wingDeg : 0)
                    let base = look.family == "puff" ? w / 2 - 0.08 : 0.18
                    switch look.side {
                    case "frill":
                        for a in [0.8, 1.25, 1.7, 2.1] {
                            fill(petal(s * base, -0.40, s * a, 0.30 * k, 0.075 * k), look.body, r)
                        }
                    case "orbs":
                        fill(petal(s * base, -0.38, s * 1.45, 0.30 * k, 0.12 * k), look.body, r)
                        for (dx, dy) in [(0.46, -0.58), (0.54, -0.42), (0.46, -0.26)] {
                            fill(ellipse(s * dx * k, dy, 0.055 * k, 0.055 * k), look.accent, r)
                        }
                    case "streamers":
                        // Two broad ribbons, not spidery legs.
                        fill(petal(s * base, -0.44, s * 1.85, 0.34 * k, 0.105 * k), look.body, r)
                        fill(petal(s * base, -0.34, s * 2.35, 0.28 * k, 0.085 * k), look.accent, r)
                    default:  // tufts; an orb's tuft is its one satin fin
                        if look.family == "orb" {
                            fill(petal(s * base, -0.38, s * 1.45, 0.42 * k, 0.14 * k), look.body, r)
                            fill(ellipse(s * 0.42, -0.40, 0.035, 0.035), look.cream, r, stroke: false)
                        } else {
                            for a in [1.0, 1.55, 2.05] {
                                fill(petal(s * base, -0.42, s * a, 0.24 * k, 0.09 * k), look.body, r)
                            }
                        }
                    }
                }
            }
            crest(c, top: top)
        }

        func trailing(_ c: GraphicsContext, k: Double) {
            if look.family == "wisp" {
                let sway = pose.tailDeg / 90
                switch look.tail {
                case "plume":
                    for x in [-0.22, -0.11, 0.0, 0.11, 0.22] {
                        fill(petal(x, -0.18, 3.14 + x * 1.2 + sway, 0.26 * k, 0.085 * k), look.body, c)
                    }
                case "pom":
                    for x in [-0.18, 0.0, 0.18] {
                        fill(ellipse(x + sway * 0.3, -0.06, 0.11 * k, 0.13 * k), look.body, c)
                    }
                case "ribbon":
                    for s in [-1.0, 1.0] {
                        limb((s * 0.10, -0.16), (s * 0.22 + sway, 0.0), (s * 0.06 - sway, 0.16 * k),
                             width: 0.055, color: look.body, c)
                    }
                case "motes":
                    for (i, x) in [-0.18, -0.06, 0.06, 0.18].enumerated() {
                        limb((x, -0.16), (x + sway, -0.04), (x - sway * 0.6, 0.04),
                             width: 0.075, color: look.body, c)
                        fill(ellipse(x * 1.4, 0.10 + Double(i % 2) * 0.07, 0.045 * k, 0.045 * k),
                             look.accent, c)
                    }
                default:  // curl tendrils
                    for (i, x) in [-0.20, -0.07, 0.07, 0.20].enumerated() {
                        let sw = sway + (i % 2 == 0 ? 0.05 : -0.05)
                        limb((x, -0.16), (x + sw, -0.02),
                             (x - sw * 0.6, (0.06 + (i % 2 == 0 ? 0.05 : 0)) * k),
                             width: 0.085, color: look.body, c)
                    }
                }
                return
            }
            let t = rotated(c, 0.18, -0.14, pose.tailDeg)
            let big = look.family == "cub" ? 1.0 : 0.72
            switch look.tail {
            case "plume":
                fill(petal(0.18, -0.10, 0.85, 0.52 * k * big, 0.16 * k), look.body, t)
                fill(petal(0.24, -0.12, 0.85, 0.38 * k * big, 0.09 * k), look.cream, t, stroke: false)
            case "pom":
                for (x, y, r) in [(0.38, -0.16, 0.15), (0.48, -0.28, 0.12), (0.34, -0.30, 0.11)] {
                    fill(ellipse(x, y, r * k * big + 0.02, r * k * big + 0.02), look.body, t)
                }
            case "ribbon":
                limb((0.16, -0.12), (0.50, -0.22), (0.44, -0.52 * k * big - 0.08),
                     width: 0.065, color: look.accent, t)
                limb((0.16, -0.10), (0.54, -0.06), (0.58 * k, -0.34 * big),
                     width: 0.055, color: look.accent, t)
            case "motes":
                limb((0.16, -0.12), (0.36, -0.10), (0.40, -0.24), width: 0.09, color: look.body, t)
                for (x, y) in [(0.48, -0.34), (0.58, -0.48), (0.50, -0.62)] {
                    fill(ellipse(x * k, y * big - 0.04, 0.055 * k, 0.055 * k), look.accent, t)
                }
            default:  // curl, cream tip
                limb((0.16, -0.12), (0.52, -0.10), (0.47, -0.44 * k * big - 0.06),
                     width: 0.15 * big + 0.03, color: look.body, t)
                fill(ellipse(0.47, -0.45 * k * big - 0.06, 0.078 * k, 0.085 * k), look.cream, t)
            }
        }

        func crest(_ c: GraphicsContext, top: Double) {
            let r = rotated(c, 0, top + 0.04, pose.crestDeg)
            let k = look.featureScale * (look.family == "cub" ? 0.78 : 1)
            switch look.crest {
            case "bud":
                limb((0, top + 0.06), (0.02, top - 0.06), (0, top - 0.12), width: 0.035, color: look.accent, r)
                fill(petal(0, top - 0.10, 0.08, 0.24 * k, 0.11 * k), look.accent, r)
                fill(ellipse(0, top - 0.20 * k, 0.045 * k, 0.07 * k), look.cream, r, stroke: false)
            case "curl":
                limb((0, top + 0.06), (0.04, top - 0.20 * k), (0.20 * k, top - 0.24 * k),
                     width: 0.07, color: look.accent, r)
                limb((0.20 * k, top - 0.24 * k), (0.30 * k, top - 0.16 * k), (0.18 * k, top - 0.10 * k),
                     width: 0.06, color: look.accent, r)
            case "tuft":
                for (a, len) in [(-0.6, 0.20), (-0.05, 0.27), (0.5, 0.21)] {
                    fill(petal(sin(a) * 0.05, top + 0.06, a, len * k, 0.07 * k),
                         look.family == "cub" ? look.body : look.accent, r)
                }
            case "antenna":
                for s in [-1.0, 1.0] {
                    limb((s * 0.07, top + 0.05), (s * 0.16, top - 0.12 * k), (s * 0.24 * k, top - 0.16 * k),
                         width: 0.018, color: look.outline, r)
                    fill(ellipse(s * 0.26 * k, top - 0.17 * k, 0.065 * k, 0.065 * k), look.accent, r)
                }
            case "circlet":
                for i in -2...2 {
                    let x = Double(i) * 0.13 * k
                    fill(petal(x, top + 0.08 - abs(Double(i)) * 0.015, Double(i) * 0.35,
                               0.17 * k, 0.06 * k), look.accent, r)
                }
            case "plume":
                fill(petal(0, top + 0.06, 0.55, 0.42 * k, 0.11 * k), look.accent, r)
                fill(petal(0.02, top + 0.04, 0.55, 0.30 * k, 0.055 * k), look.cream, r, stroke: false)
            case "halo":
                for i in 0...6 {
                    let a = Double(i) / 6 * .pi
                    fill(ellipse(cos(a) * 0.26 * k, top - 0.10 * k - sin(a) * 0.13 * k,
                                 0.045 * k, 0.045 * k), look.accent, r)
                }
            case "crystal":
                for (x, a, len) in [(-0.12, -0.45, 0.20), (0.0, 0.0, 0.30), (0.12, 0.45, 0.22)] {
                    fill(petal(x * k, top + 0.07, a, len * k, 0.055 * k), look.accent, r)
                    fill(ellipse(x * k + sin(a) * len * 0.5 * k, top + 0.07 - cos(a) * len * 0.5 * k,
                                 0.022 * k, 0.05 * k, rot: a), look.cream, r, stroke: false)
                }
            default:  // sprout
                limb((0, top + 0.06), (0.03, top - 0.08), (0, top - 0.16 * k), width: 0.035, color: look.accent, r)
                for s in [-1.0, 1.0] {
                    fill(petal(0, top - 0.13 * k, s * 0.95, 0.23 * k, 0.09 * k), look.accent, r)
                }
                fill(ellipse(0, top - 0.20 * k, 0.055 * k, 0.075 * k), look.cream, r)
            }
        }

        // MARK: body — DNA-driven silhouettes + soft 3D subsurface shading & rim lighting
        func starPath(cx: Double, cy: Double, r: Double) -> Path {
            var p = Path()
            for i in 0..<8 {
                let rad = i % 2 == 0 ? r : r * 0.38
                let a = Double(i) * .pi / 4 - .pi / 2
                let q = pt(cx + cos(a) * rad, cy + sin(a) * rad)
                if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
            }
            p.closeSubpath()
            return p
        }

        func bodyPath() -> Path {
            let top = -h - 0.05, base = -0.05
            if look.family == "puff" || look.bodyVariant == "cloud" {
                var p = Path()
                let lobes = look.bodyVariant == "cloud" ? 10.0 : 9.0
                let amp = look.bodyVariant == "cloud" ? 0.042 : 0.030
                for i in 0...120 {
                    let a = Double(i) / 120 * 2 * .pi
                    let r = 1 + amp * cos(lobes * a)
                    let q = pt(w / 2 * r * sin(a), (top + base) / 2 - h / 2 * r * cos(a))
                    if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
                p.closeSubpath(); return p
            }
            let waistW: Double = switch look.bodyVariant {
            case "mochi": w * 0.56
            case "sprout": w * 0.44
            case "acorn": w * 0.52
            case "crystal": w * 0.49
            default: w * 0.50
            }
            let crownSpread: Double = switch look.bodyVariant {
            case "sprout": w * 0.24
            case "acorn": w * 0.38
            case "mochi": w * 0.36
            default: w * 0.32
            }
            var p = Path()
            p.move(to: pt(0, top))
            p.addCurve(to: pt(waistW, -0.34), control1: pt(crownSpread, top), control2: pt(waistW, top + 0.14))
            if look.family == "wisp" || look.bodyVariant == "spirit" {
                p.addCurve(to: pt(0.24, -0.13), control1: pt(waistW, -0.20), control2: pt(0.30, -0.12))
                p.addQuadCurve(to: pt(0.08, -0.13), control: pt(0.16, -0.20))
                p.addQuadCurve(to: pt(-0.08, -0.13), control: pt(0, -0.20))
                p.addQuadCurve(to: pt(-0.24, -0.13), control: pt(-0.16, -0.20))
                p.addCurve(to: pt(-waistW, -0.34), control1: pt(-0.30, -0.12), control2: pt(-waistW, -0.20))
            } else {
                p.addCurve(to: pt(w * 0.32, base + 0.01), control1: pt(waistW, -0.14), control2: pt(w * 0.48, -0.07))
                p.addCurve(to: pt(-w * 0.32, base + 0.01), control1: pt(w * 0.14, base + 0.07), control2: pt(-w * 0.14, base + 0.07))
                p.addCurve(to: pt(-waistW, -0.34), control1: pt(-w * 0.48, -0.07), control2: pt(-waistW, -0.14))
            }
            p.addCurve(to: pt(0, top), control1: pt(-waistW, top + 0.14), control2: pt(-crownSpread, top))
            p.closeSubpath(); return p
        }

        func body(_ c: GraphicsContext) {
            let bp = bodyPath()
            // Rich 3D-like subsurface base gradient
            let topLight = Color(
                red: min(1, look.body.red + 0.12),
                green: min(1, look.body.green + 0.12),
                blue: min(1, look.body.blue + 0.10)
            )
            let baseShade = Color(
                red: max(0, look.body.red - 0.11),
                green: max(0, look.body.green - 0.11),
                blue: max(0, look.body.blue - 0.06)
            )
            c.fill(
                bp,
                with: .linearGradient(
                    Gradient(colors: [topLight, look.body.color, baseShade]),
                    startPoint: pt(-0.12, -h - 0.05),
                    endPoint: pt(0.10, -0.03)
                )
            )
            // Clipped internal lighting: pastel ombre, top-left dome sheen, and warm rim bounce
            var clipped = c
            clipped.clip(to: bp)
            if u >= 44 && look.markingStyle == "ombreCrown" {
                clipped.fill(
                    bp,
                    with: .linearGradient(
                        Gradient(colors: [look.accent.color.opacity(0.36), .clear]),
                        startPoint: pt(0, -h - 0.05),
                        endPoint: pt(0, -h * 0.45)
                    )
                )
            }
            if u >= 44 {
                // Soft top-left specular dome highlight
                clipped.fill(
                    ellipse(-w * 0.16, -h + 0.08, w * 0.22, h * 0.12, rot: -0.35),
                    with: .color(Color.white.opacity(0.24))
                )
                // Soft lower-right bounce rim highlight
                clipped.fill(
                    ellipse(w * 0.24, -0.18, w * 0.16, h * 0.14, rot: 0.35),
                    with: .color(look.cream.color.opacity(0.22))
                )
            }

            // Belly patch with soft inner glow
            if look.family != "wisp" {
                let belly = ellipse(0, -0.205, 0.19, 0.158)
                c.fill(belly, with: .radialGradient(
                    Gradient(colors: [Color.white.opacity(0.35), look.cream.color]),
                    center: pt(-0.04, -0.25),
                    startRadius: 0,
                    endRadius: CGFloat(0.20 * u)
                ))
                c.stroke(belly, with: .color(ink.opacity(0.55)),
                         style: StrokeStyle(lineWidth: line * 0.65, lineCap: .round, lineJoin: .round))
            } else {
                fill(ellipse(0, -0.24, 0.135, 0.105), look.cream, c)
                for (x, y) in [(-0.19, -0.62), (0.15, -0.66), (0.24, -0.52)] {
                    fill(ellipse(x, y, 0.032, 0.032), look.cream, c, stroke: false)
                }
            }

            // DNA-derived coat markings
            switch u < 44 ? "clean" : look.markingStyle {
            case "foreheadStar":
                c.fill(starPath(cx: 0, cy: -h + 0.11, r: 0.052), with: .color(look.accent.color))
                c.fill(ellipse(0, -h + 0.11, 0.015, 0.015), with: .color(.white.opacity(0.85)))
            case "bellyCrescent":
                var cr = Path()
                cr.addArc(center: pt(0, -0.21), radius: CGFloat(0.058 * u),
                          startAngle: .degrees(-50), endAngle: .degrees(215), clockwise: false)
                c.stroke(cr, with: .color(look.accent.color.opacity(0.85)),
                         style: StrokeStyle(lineWidth: line * 0.9, lineCap: .round))
            case "constellation":
                for (x, y, r) in [(-0.22, -0.58, 0.022), (-0.15, -0.64, 0.016), (0.21, -0.56, 0.024), (0.14, -0.63, 0.015)] {
                    c.fill(ellipse(x, y, r, r), with: .color(look.accent.color.opacity(0.85)))
                }
            case "glyph":
                fill(petal(0, -0.60, 0, 0.09, 0.035), look.accent, c, stroke: false)
            case "spots":
                for (x, y) in [(-0.24, -0.58), (0.25, -0.44), (-0.27, -0.30)] {
                    fill(ellipse(x, y, 0.04, 0.04), look.accent, c, stroke: false)
                }
            case "stripe":
                var p = Path(); p.move(to: pt(-0.10, -h - 0.02))
                p.addQuadCurve(to: pt(0.02, -0.58), control: pt(-0.02, -0.66))
                p.addQuadCurve(to: pt(0.12, -h - 0.02), control: pt(0.08, -0.66))
                p.closeSubpath(); fill(p, look.accent, c, stroke: false)
            default: break
            }

            // Crisp outer body outline
            c.stroke(bp, with: .color(ink), style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
        }

        // MARK: front — 6 DNA-driven animated hand & limb variants
        func front(_ c: GraphicsContext) {
            if look.family == "cub" {
                for s in [-1.0, 1.0] {
                    let ph = s * pose.legPhase
                    let fx = s * 0.15 + ph * 0.135, fy = -0.025 - max(0, ph) * 0.11
                    limb((s * 0.13, -0.10), (s * 0.15 + ph * 0.05, -0.06), (fx, fy),
                         width: 0.09, color: look.body, c)
                    fill(ellipse(fx + s * 0.02, fy, 0.095, 0.055, rot: s * 0.1), look.body, c)
                }
            }
            for s in [-1.0, 1.0] {
                let raise = (s < 0 ? pose.armL : pose.armR) * .pi / 180
                let sx = s * (w / 2 - 0.045), sy = -0.36
                let ang = 0.52 + raise
                let reach = look.handStyle == "sleeves" ? 0.175 : 0.16
                let hx = sx + s * sin(ang) * reach, hy = sy + cos(ang) * reach

                switch look.handStyle {
                case "spirit":
                    // Floating glowing spirit hands (works for orb, wisp, and spirit variants!)
                    let fx = sx + s * sin(ang) * 0.19, fy = sy + cos(ang) * 0.17
                    c.fill(ellipse(fx, fy, 0.068, 0.068), with: .color(look.accent.color.opacity(0.28)))
                    fill(ellipse(fx, fy, 0.048, 0.048), look.cream, c)
                    if u >= 44 {
                        c.fill(ellipse(fx - 0.012, fy - 0.014, 0.014, 0.014), with: .color(.white.opacity(0.85)))
                    }
                case "paws":
                    limb((sx, sy), (sx + s * 0.07, (sy + hy) / 2), (hx, hy),
                         width: 0.088, color: look.body, c)
                    fill(ellipse(hx, hy, 0.054, 0.048, rot: -s * raise * 0.5), look.body, c)
                    if u >= 44 {
                        // Cute contrasting toe-bean pads
                        c.fill(ellipse(hx, hy + 0.008, 0.022, 0.018), with: .color(look.accent.color.opacity(0.85)))
                        for dx in [-0.018, 0.0, 0.018] {
                            c.fill(ellipse(hx + dx, hy - 0.014, 0.009, 0.009), with: .color(look.accent.color.opacity(0.85)))
                        }
                    }
                case "leafy":
                    limb((sx, sy), (sx + s * 0.07, (sy + hy) / 2), (hx, hy),
                         width: 0.078, color: look.body, c)
                    fill(petal(hx, hy, s * (0.4 - raise), 0.095, 0.048), look.accent, c)
                case "starCuffs":
                    limb((sx, sy), (sx + s * 0.07, (sy + hy) / 2), (hx, hy),
                         width: 0.084, color: look.body, c)
                    fill(ellipse(hx, hy, 0.052, 0.044), look.cream, c)
                    if u >= 44 {
                        c.fill(starPath(cx: hx, cy: hy, r: 0.030), with: .color(look.accent.color))
                    }
                case "sleeves":
                    limb((sx, sy), (sx + s * 0.08, (sy + hy) / 2), (hx, hy),
                         width: 0.102, color: look.body, c)
                    fill(ellipse(hx, hy, 0.054, 0.046), look.cream, c)
                default: // mittens
                    limb((sx, sy), (sx + s * 0.07, (sy + hy) / 2), (hx, hy),
                         width: 0.090, color: look.body, c)
                    fill(ellipse(hx, hy, 0.056, 0.050), look.cream, c)
                }
            }
        }

        // MARK: face — tiny dark eyes, small mouth, nothing else
        func face(_ c: GraphicsContext) {
            let gy = pose.gazeY * 0.025, gx = pose.gazeX * 0.035
            // One bead eye, shared by the resting face and the wink's
            // open side (Slice 2, D1).
            func beadEye(_ cx: Double, _ cy: Double) {
                let eye: (Double, Double) = switch look.eyeStyle {
                case "buttonBright": (0.046, 0.054)
                case "sleepyCrescent": (0.056, 0.046)
                case "starryWide": (0.062, 0.080)
                case "catCurious": (0.055, 0.066)
                case "almondGentle": (0.056, 0.062)
                default: (0.052, 0.070)
                }
                let es = u < 44 ? 1.18 : 1.0
                let rx = eye.0 * es, ry = eye.1 * es
                c.fill(ellipse(cx, cy, rx, ry), with: .color(ink))
                if u >= 44 {
                    // Subtle colored lower iris crescent for lively warmth
                    c.fill(ellipse(cx, cy + ry * 0.34, rx * 0.62, ry * 0.32),
                           with: .color(look.accent.color.opacity(0.55)))
                    if look.eyeStyle == "starryWide" {
                        c.fill(starPath(cx: cx - rx * 0.26, cy: cy - ry * 0.28, r: rx * 0.44),
                               with: .color(.white))
                        c.fill(ellipse(cx + rx * 0.26, cy + ry * 0.28, 0.009, 0.011),
                               with: .color(.white.opacity(0.9)))
                    } else if look.eyeStyle == "buttonBright" {
                        c.fill(ellipse(cx - rx * 0.28, cy - ry * 0.28, 0.017, 0.017), with: .color(.white))
                        c.fill(ellipse(cx + rx * 0.22, cy - ry * 0.14, 0.009, 0.009), with: .color(.white.opacity(0.9)))
                        c.fill(ellipse(cx + rx * 0.12, cy + ry * 0.30, 0.008, 0.008), with: .color(.white.opacity(0.75)))
                    } else {
                        c.fill(ellipse(cx - rx * 0.30, cy - ry * 0.32, 0.019, 0.023), with: .color(.white))
                        c.fill(ellipse(cx + rx * 0.24, cy + ry * 0.30, 0.009, 0.011), with: .color(.white.opacity(0.85)))
                    }
                    if look.eyeStyle == "sleepyCrescent" {
                        // Dreamy half-lid sweep
                        var lid = Path()
                        lid.move(to: pt(cx - rx * 1.05, cy - ry * 0.35))
                        lid.addQuadCurve(to: pt(cx + rx * 1.05, cy - ry * 0.35),
                                         control: pt(cx, cy - ry * 0.05))
                        c.stroke(lid, with: .color(ink), style: StrokeStyle(lineWidth: line * 0.9, lineCap: .round))
                    } else if look.eyeStyle == "catCurious" {
                        let dir: Double = cx < 0 ? -1 : 1
                        var flick = Path()
                        flick.move(to: pt(cx + dir * rx * 0.72, cy - ry * 0.55))
                        flick.addLine(to: pt(cx + dir * (rx + 0.022), cy - ry * 0.78))
                        c.stroke(flick, with: .color(ink), style: StrokeStyle(lineWidth: line * 0.75, lineCap: .round))
                    }
                }
            }
            for s in u < 44 ? [Double]() : [-1.0, 1.0] {
                let bx = s * 0.215, by = -0.44 + look.faceOffset
                let blushColor = Color(red: 0.97, green: 0.52, blue: 0.54)
                c.fill(ellipse(bx, by, 0.062, 0.034, rot: s * -0.18),
                       with: .color(blushColor.opacity(0.55)))
                switch look.cheekStyle {
                case "freckles":
                    for (dx, dy) in [(-0.022, 0.004), (0.0, -0.008), (0.022, 0.006)] {
                        c.fill(ellipse(bx + dx, by + dy, 0.009, 0.009),
                               with: .color(blushColor.opacity(0.90)))
                    }
                case "starFreckles":
                    c.fill(starPath(cx: bx, cy: by, r: 0.022), with: .color(.white.opacity(0.85)))
                case "warmStripes":
                    for dy in [-0.010, 0.012] {
                        var st = Path()
                        st.move(to: pt(bx - 0.026, by + dy))
                        st.addLine(to: pt(bx + 0.026, by + dy - s * 0.006))
                        c.stroke(st, with: .color(blushColor.opacity(0.85)),
                                 style: StrokeStyle(lineWidth: line * 0.55, lineCap: .round))
                    }
                default:
                    c.fill(ellipse(bx, by, 0.040, 0.022, rot: s * -0.18),
                           with: .color(blushColor.opacity(0.40)))
                }
            }
            for s in [-1.0, 1.0] {
                let cx = s * 0.115 + gx, cy = -0.52 + look.faceOffset + gy
                switch pose.eyes {
                case "blink", "sleepy":
                    var p = Path(); p.move(to: pt(cx - 0.045, cy))
                    p.addQuadCurve(to: pt(cx + 0.045, cy), control: pt(cx, cy + 0.055))
                    c.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: line * 0.95, lineCap: .round))
                case "happy":
                    var p = Path(); p.move(to: pt(cx - 0.05, cy + 0.02))
                    p.addQuadCurve(to: pt(cx + 0.05, cy + 0.02), control: pt(cx, cy - 0.085))
                    c.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: line * 0.95, lineCap: .round))
                case "wink":
                    // The tease wink (Slice 2, D1): the local-left eye
                    // closes into the narrow lid, finished with an
                    // upward flick at its outer end; the other eye
                    // stays a bead. One eye pair, drawn asymmetric —
                    // the face the tease clip always meant.
                    if s < 0 {
                        var p = Path(); p.move(to: pt(cx - 0.048, cy + 0.004))
                        p.addQuadCurve(to: pt(cx + 0.046, cy + 0.004), control: pt(cx, cy + 0.060))
                        p.addLine(to: pt(cx + 0.062, cy - 0.020))
                        c.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: line * 0.95, lineCap: .round, lineJoin: .round))
                    } else {
                        beadEye(cx, cy)
                    }
                case "proud":
                    // Raised happy arcs with a brow tick above each
                    // (Slice 2, D1): pride reads in the brows.
                    var p = Path(); p.move(to: pt(cx - 0.05, cy + 0.02))
                    p.addQuadCurve(to: pt(cx + 0.05, cy + 0.02), control: pt(cx, cy - 0.090))
                    c.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: line * 0.95, lineCap: .round))
                    var b = Path(); b.move(to: pt(cx - 0.046, cy - 0.082))
                    b.addQuadCurve(to: pt(cx + 0.046, cy - 0.088), control: pt(cx, cy - 0.112))
                    c.stroke(b, with: .color(ink.opacity(0.75)), style: StrokeStyle(lineWidth: line * 0.7, lineCap: .round))
                default:
                    beadEye(cx, cy)
                    if pose.eyes == "sad" {   // one worried brow, expression only
                        var p = Path(); p.move(to: pt(cx - s * 0.05, cy - 0.10))
                        p.addLine(to: pt(cx + s * 0.04, cy - 0.075))
                        c.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: line * 0.8, lineCap: .round))
                    }
                }
            }
            let my = -0.435 + look.faceOffset + gy * 0.5
            // Expression wins; a resting smile is the being's own mouth.
            switch pose.mouth == "smile" ? look.mouthClass : pose.mouth {
            case "open":
                var p = Path(); p.move(to: pt(-0.045 + gx, my - 0.01))
                p.addQuadCurve(to: pt(0.045 + gx, my - 0.01), control: pt(gx, my + 0.005))
                p.addQuadCurve(to: pt(-0.045 + gx, my - 0.01), control: pt(gx, my + 0.11))
                p.closeSubpath()
                c.fill(p, with: .color(ink))
                c.fill(ellipse(gx, my + 0.038, 0.024, 0.014),
                       with: .color(Color(red: 0.96, green: 0.55, blue: 0.58)))
            case "frown":
                var p = Path(); p.move(to: pt(-0.035, my + 0.025))
                p.addQuadCurve(to: pt(0.035, my + 0.025), control: pt(0, my - 0.02))
                c.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: line * 0.85, lineCap: .round))
            case "cat":
                for s in [-1.0, 1.0] {
                    var p = Path(); p.move(to: pt(gx, my - 0.005))
                    p.addQuadCurve(to: pt(gx + s * 0.055, my - 0.005), control: pt(gx + s * 0.028, my + 0.045))
                    c.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: line * 0.85, lineCap: .round))
                }
            case "smirk":
                // One corner up, the other nearly flat (Slice 2, D1):
                // the tease's mouth, asymmetric like its wink.
                var p = Path(); p.move(to: pt(-0.042 + gx, my + 0.004))
                p.addQuadCurve(to: pt(0.010 + gx, my + 0.006), control: pt(-0.016 + gx, my + 0.038))
                p.addQuadCurve(to: pt(0.048 + gx, my - 0.020), control: pt(0.034 + gx, my + 0.002))
                c.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: line * 0.85, lineCap: .round))
            case "proud":
                // A settled, satisfied smile (Slice 2, D1): wider and
                // shallower than the resting smile, corners level.
                var p = Path(); p.move(to: pt(-0.052 + gx, my - 0.004))
                p.addQuadCurve(to: pt(0.052 + gx, my - 0.004), control: pt(gx, my + 0.052))
                c.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: line * 0.85, lineCap: .round))
            case "small":
                c.fill(ellipse(gx, my + 0.01, 0.016, 0.020), with: .color(ink))
            default:
                var p = Path(); p.move(to: pt(-0.04 + gx, my - 0.008))
                p.addQuadCurve(to: pt(0.04 + gx, my - 0.008), control: pt(gx, my + 0.05))
                c.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: line * 0.85, lineCap: .round))
            }
        }
    }
}

struct MolibooSpriteView: View {
    var look: MolibooSpriteLook
    var pose: MolibooSpritePose = .rest
    var drawsShadow: Bool = true
    var body: some View {
        Canvas { ctx, size in
            let u = Double(min(size.width, size.height)) * 0.82
            var c = ctx
            c.translateBy(x: size.width / 2, y: size.height * 0.93)
            if drawsShadow {
                let k = max(0.35, 1 - pose.lift * 1.4)
                c.fill(Path(ellipseIn: CGRect(x: -0.30 * u * k, y: -0.025 * u,
                                              width: 0.60 * u * k, height: 0.07 * u)),
                       with: .color(Color(red: 0.20, green: 0.16, blue: 0.35).opacity(0.16 * k)))
            }
            MolibooSpritePainter.draw(look, pose: pose, u: u, in: c)
        }
    }
}
