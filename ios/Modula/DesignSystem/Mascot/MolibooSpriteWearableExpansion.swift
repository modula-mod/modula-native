import SwiftUI

// Moliboo sprite wearables EXPANSION (2026-12-13).
//
// Andrei 14:24: "Make them better, much better, make sure that all the
// wearables are fitting perfectly. Add more things, make them much better."
// 59 additions to PR #720's 57 set items (10 pruned ids restored only as
// genuinely different silhouettes, 37 new): playful helmets, cosmetic toy
// weapons/tools, auras/trails, hand props, back pieces, face pieces,
// seasonal/weather, and designed outfit sets. Cosmetic only: no prices,
// stats, rarity, ownership, RNG or fake inventory. A wooden sword is a toy
// in a paw, never a stat block.
//
// Fitting law, learned from the #720 sheets (08/09/10) and ART-QA:
//  * BIGGER and simpler than the first wave. Current capes barely peek past
//    the body and props crowd the cream tail tip; here drapes fall outside
//    the outline, back pieces live on the LEFT (tail and hand own the
//    right), and long props angle up-right BEYOND the tail tip with the paw
//    grip redrawn over the handle.
//  * Helmets are SPLIT DOMES: two halves with a centre crest channel
//    (|x| < 0.085), so sprout, droplet, curl, crystal, plume and antennae
//    grow through the hat instead of being deleted by it. No centre crown
//    point, no centre stem. Cub brims narrow to sit between ears; cheek
//    guards shorten for lop/muffs; earmuffs are cub-only and switch centres
//    by the actual ear read.
//  * Mouth is -0.435 and nothing crosses it: neck pieces sit at -0.36 or
//    lower with body colour showing, garments top out at -0.38, lenses are
//    clear so eyes stay crisp. No chin bars, no floor-mat capes, no rings.
//  * Extents respect the dressed crop (u 0.74, centre): |x| <= 0.66,
//    top >= -1.0 at rest. Raised-arm poses can still push a long prop to
//    the edge — sheet wave/jump before claiming fit.
//  * Family truth unchanged: wisp head/face/tail/aura, orb no hand/feet/
//    tail, sprite no back/feet/tail, puff no feet/tail, boots and earmuffs
//    cub only. Kite/balloons/banner hang from a harness, never a paw, so
//    the armless-in-hand orb can wear them honestly.
//
// HONESTY: this file is uncompiled and unrendered isolated code. The PR
// implementer must compile it, render every item on every legal family,
// lop/tall/antenna/sprout head tests, hard palettes, 32pt, and motion,
// then tune geometry from the sheets. Numbers here are measured from the
// renderer/anchor code, not proved by a picture.
//
// Integration (one call): in MolibooSpriteWearablePainter.drawDressed, add
// these items to the catalogue lookup (MolibooSpriteOutfit.wearable should
// also search MolibooSpriteWearableExpansion.items, and restored ids must
// be REMOVED from legacyIDMap/artPruned so they stop resolving to a
// neighbour), then inside the layer closure call
//   MolibooSpriteWearableExpansion.draw(layer: layer, itemIDs: worn.map(\.id),
//       look: look, pose: pose, anchors: anchors, u: u, in: c)
// Slots are exclusive, so expansion and first-wave pieces never paint the
// same slot; this file applies the same face/head/neck shifts as #720.

enum MolibooSpriteWearableExpansion {

    static let items: [MolibooSpriteWearable] = [
        // head
        .init(id: "duskpaper-fan-circlet", name: "Paper fan circlet", slot: .head, families: MolibooSpriteWearablesCatalogue.all),
        .init(id: "hedgerow-acorn-helmet", name: "Acorn helmet", slot: .head, families: MolibooSpriteWearablesCatalogue.all),
        .init(id: "storybook-tin-helm", name: "Tin knight helm", slot: .head, families: MolibooSpriteWearablesCatalogue.all),
        .init(id: "hedgerow-mushroom-cap", name: "Mushroom cap", slot: .head, families: MolibooSpriteWearablesCatalogue.all),
        .init(id: "observatory-bent-wizard-hat", name: "Bent wizard hat", slot: .head, families: MolibooSpriteWearablesCatalogue.all),
        .init(id: "tidepool-rain-hat", name: "Rain hat", slot: .head, families: MolibooSpriteWearablesCatalogue.all),
        .init(id: "cinder-snow-earmuffs", name: "Snow earmuffs", slot: .head, families: ["cub"]),
        .init(id: "storybook-crown", name: "Storybook crown", slot: .head, families: MolibooSpriteWearablesCatalogue.all),
        // face
        .init(id: "hedgerow-leaf-cheeks", name: "Leaf cheek paint", slot: .face, families: MolibooSpriteWearablesCatalogue.all),
        .init(id: "duskpaper-star-spectacles", name: "Star-frame spectacles", slot: .face, families: MolibooSpriteWearablesCatalogue.all),
        .init(id: "geargarden-monocle", name: "Monocle", slot: .face, families: MolibooSpriteWearablesCatalogue.all),
        // neck
        .init(id: "duskpaper-big-bow-tie", name: "Big bow tie", slot: .neck, families: MolibooSpriteWearablesCatalogue.torso),
        .init(id: "mosslight-flower-garland", name: "Flower garland", slot: .neck, families: MolibooSpriteWearablesCatalogue.torso),
        .init(id: "cinder-brass-bell-collar", name: "Brass bell collar", slot: .neck, families: MolibooSpriteWearablesCatalogue.torso),
        // body
        .init(id: "duskpaper-capelet", name: "Folded-paper capelet", slot: .body, families: MolibooSpriteWearablesCatalogue.torso),
        .init(id: "storybook-breastplate", name: "Knight breastplate", slot: .body, families: MolibooSpriteWearablesCatalogue.torso),
        .init(id: "tidepool-raincoat", name: "Raincoat", slot: .body, families: MolibooSpriteWearablesCatalogue.torso),
        .init(id: "hedgerow-dungarees", name: "Dungarees", slot: .body, families: MolibooSpriteWearablesCatalogue.torso),
        .init(id: "cinder-snow-parka", name: "Snow parka", slot: .body, families: MolibooSpriteWearablesCatalogue.torso),
        // satchel
        .init(id: "geargarden-tool-roll", name: "Tool roll", slot: .satchel, families: MolibooSpriteWearablesCatalogue.torso),
        .init(id: "hedgerow-post-bag", name: "Post bag", slot: .satchel, families: MolibooSpriteWearablesCatalogue.torso),
        .init(id: "tidepool-fish-creel", name: "Fish creel", slot: .satchel, families: MolibooSpriteWearablesCatalogue.torso),
        // back
        .init(id: "duskpaper-ribbon-cape", name: "Ribbon cape", slot: .back, families: MolibooSpriteWearablesCatalogue.backs),
        .init(id: "cinder-ember-cape", name: "Ember cape", slot: .back, families: MolibooSpriteWearablesCatalogue.backs),
        .init(id: "meadow-kite", name: "Kite", slot: .back, families: MolibooSpriteWearablesCatalogue.backs),
        .init(id: "duskpaper-balloon-bunch", name: "Balloon bunch", slot: .back, families: MolibooSpriteWearablesCatalogue.backs),
        .init(id: "storybook-banner", name: "Banner", slot: .back, families: MolibooSpriteWearablesCatalogue.backs),
        .init(id: "hedgerow-shell-backpack", name: "Snail shell backpack", slot: .back, families: MolibooSpriteWearablesCatalogue.backs),
        // hand
        .init(id: "storybook-wooden-sword", name: "Wooden sword", slot: .hand, families: MolibooSpriteWearablesCatalogue.hands),
        .init(id: "storybook-round-shield", name: "Round shield", slot: .hand, families: MolibooSpriteWearablesCatalogue.hands),
        .init(id: "observatory-moon-staff", name: "Moon staff", slot: .hand, families: MolibooSpriteWearablesCatalogue.hands),
        .init(id: "hedgerow-bow", name: "Woodland bow", slot: .hand, families: MolibooSpriteWearablesCatalogue.hands),
        .init(id: "tidepool-umbrella", name: "Umbrella", slot: .hand, families: MolibooSpriteWearablesCatalogue.hands),
        .init(id: "tidepool-fishing-rod", name: "Fishing rod", slot: .hand, families: MolibooSpriteWearablesCatalogue.hands),
        .init(id: "duskpaper-paintbrush", name: "Big paintbrush", slot: .hand, families: MolibooSpriteWearablesCatalogue.hands),
        .init(id: "cinder-lute", name: "Lute", slot: .hand, families: MolibooSpriteWearablesCatalogue.hands),
        .init(id: "meadow-butterfly-net", name: "Butterfly net", slot: .hand, families: MolibooSpriteWearablesCatalogue.hands),
        // feet
        .init(id: "prism-slate-boots", name: "Plated boots", slot: .feet, families: ["cub"]),
        .init(id: "observatory-star-slippers", name: "Curled star slippers", slot: .feet, families: ["cub"]),
        .init(id: "duskpaper-roller-skates", name: "Roller skates", slot: .feet, families: ["cub"]),
        // tail
        .init(id: "tidepool-shell-bell", name: "Shell tail bell", slot: .tail, families: MolibooSpriteWearablesCatalogue.tails),
        .init(id: "duskpaper-tail-lantern", name: "Tail lantern", slot: .tail, families: MolibooSpriteWearablesCatalogue.tails),
        // aura
        .init(id: "geargarden-brass-sparks", name: "Orbiting gears", slot: .aura, families: MolibooSpriteWearablesCatalogue.all),
        .init(id: "cinder-snowfall", name: "Snowfall", slot: .aura, families: MolibooSpriteWearablesCatalogue.all),
        .init(id: "cinder-music-notes", name: "Music notes", slot: .aura, families: MolibooSpriteWearablesCatalogue.all),
        .init(id: "meadow-butterflies", name: "Butterflies", slot: .aura, families: MolibooSpriteWearablesCatalogue.all),
        .init(id: "tidepool-rainbow-trail", name: "Rainbow trail", slot: .aura, families: MolibooSpriteWearablesCatalogue.all),
        // District wave (Andrei posters 2026-12-13): silhouette + one
        // beloved prop, never a named citizen copied into a birth.
        .init(id: "tideborn-coral-crown", name: "Coral crown", slot: .head, families: MolibooSpriteWearablesCatalogue.all),
        .init(id: "tideborn-bubble-backpack", name: "Bubble backpack", slot: .back, families: MolibooSpriteWearablesCatalogue.backs),
        .init(id: "skyweavers-cloud-cap", name: "Cloud cap", slot: .head, families: MolibooSpriteWearablesCatalogue.all),
        .init(id: "skyweavers-compass", name: "Brass compass", slot: .neck, families: MolibooSpriteWearablesCatalogue.torso),
        .init(id: "neon-headset", name: "Arcade headset", slot: .head, families: MolibooSpriteWearablesCatalogue.all),
        .init(id: "neon-controller", name: "Little controller", slot: .hand, families: MolibooSpriteWearablesCatalogue.hands),
        .init(id: "inkbound-quill", name: "Great quill", slot: .hand, families: MolibooSpriteWearablesCatalogue.hands),
        .init(id: "clocklings-wrench", name: "Tinker wrench", slot: .hand, families: MolibooSpriteWearablesCatalogue.hands),
        .init(id: "sugarvale-cupcake-cap", name: "Cupcake cap", slot: .head, families: MolibooSpriteWearablesCatalogue.all),
        .init(id: "aurora-ribbon-scarf", name: "Aurora scarf", slot: .neck, families: MolibooSpriteWearablesCatalogue.torso),
        .init(id: "cinder-flame-hood", name: "Flame hood", slot: .head, families: MolibooSpriteWearablesCatalogue.all),
        .init(id: "lantern-star-scarf", name: "Festival star scarf", slot: .neck, families: MolibooSpriteWearablesCatalogue.torso),
    ]

    /// Pruned #720 ids this file restores as different silhouettes. The
    /// implementer must delete these from `legacyIDMap` / `artPruned`.
    /// NOT restored, deliberately: half-moon reading glasses (a fourth
    /// glasses), velvet circlet, mustard scarf, pocket/reading vests,
    /// slate capelet, scroll satchel, work boots, hearth slippers, ember
    /// ribbon, warm motes, pearl cheeks, tinkerer spectacles — at sprite
    /// size they are still their neighbours, and counting them would lie.
    static let restoredIDs = [
        "duskpaper-fan-circlet", "hedgerow-leaf-cheeks", "duskpaper-capelet",
        "geargarden-tool-roll", "duskpaper-ribbon-cape", "cinder-ember-cape",
        "prism-slate-boots", "observatory-star-slippers", "tidepool-shell-bell",
        "geargarden-brass-sparks",
    ]

    struct OutfitSet: Equatable, Sendable, Identifiable {
        var id: String
        var name: String
        var itemIDs: [String]   // ordinary per-slot ids, mixable, removable
        var note: String
    }

    /// Designed sets: at most 4 slots, chin exclusivity respected (never
    /// neck + capelet + cape clasp together), one loud piece each. These
    /// are suggestions over ordinary ids, not bundles, prices or locks.
    /// Cub shown; per-family substitutions are in EXPANSION.md and must be
    /// filtered through the family table, never greyed-out impossible UI.
    static let sets: [OutfitSet] = [
        .init(id: "storybook-knight", name: "Storybook knight",
              itemIDs: ["storybook-tin-helm", "storybook-breastplate",
                        "storybook-wooden-sword", "prism-slate-boots"],
              note: "No cape: the clasp would fight the plate."),
        .init(id: "rainy-day", name: "Rainy day",
              itemIDs: ["tidepool-rain-hat", "tidepool-raincoat",
                        "tidepool-umbrella", "tidepool-rain-boots"],
              note: "Coral coat, teal hat, yellow boots: three colours, one joke."),
        .init(id: "snow-day", name: "Snow day",
              itemIDs: ["cinder-snow-earmuffs", "cinder-snow-parka",
                        "cinder-cocoa-mug", "cinder-snowfall"],
              note: "Hover families swap earmuffs for the knit headband."),
        .init(id: "meadow", name: "Meadow",
              itemIDs: ["hedgerow-mushroom-cap", "hedgerow-dungarees",
                        "meadow-butterfly-net", "meadow-butterflies"],
              note: "Net right, butterflies behind: nothing on the face."),
        .init(id: "observatory", name: "Observatory",
              itemIDs: ["observatory-bent-wizard-hat", "observatory-moon-staff",
                        "observatory-star-slippers", "observatory-pages"],
              note: "No collar: hat and staff are loud enough."),
        .init(id: "tidepool-fisher", name: "Tidepool fisher",
              itemIDs: ["tidepool-shell-circlet", "tidepool-fish-creel",
                        "tidepool-fishing-rod", "tidepool-bubbles"],
              note: "Creel left, rod right, bubbles behind."),
        .init(id: "festival", name: "Festival",
              itemIDs: ["duskpaper-fan-circlet", "duskpaper-ribbon-cape",
                        "duskpaper-tail-lantern", "cinder-music-notes"],
              note: "Ribbons and notes move; the being stays readable."),
        .init(id: "post-courier", name: "Post courier",
              itemIDs: ["duskpaper-big-bow-tie", "hedgerow-post-bag",
                        "duskpaper-roller-skates"],
              note: "Three pieces. Speed is the outfit."),
        .init(id: "district-tideborn", name: "Tideborn", itemIDs: ["tideborn-coral-crown", "tideborn-bubble-backpack", "tidepool-pearl-necklace", "tidepool-bubbles"], note: "Coral, bubbles, pearls."),
        .init(id: "district-skyweavers", name: "Skyweavers", itemIDs: ["skyweavers-cloud-cap", "skyweavers-compass", "meadow-kite"], note: "Cloud, compass, kite."),
        .init(id: "district-cinderlings", name: "Cinderlings", itemIDs: ["cinder-flame-hood", "cinder-ember-cape", "cinder-cocoa-mug"], note: "Flame silhouette, ember drape."),
        .init(id: "district-mosslight", name: "Mosslight Grove", itemIDs: ["hedgerow-mushroom-cap", "mosslight-flower-garland", "hedgerow-seedling", "meadow-butterflies"], note: "Mushroom, flowers, seedling."),
        .init(id: "district-aurora", name: "Aurora Vale", itemIDs: ["prism-shard-circlet", "aurora-ribbon-scarf", "cinder-snowfall"], note: "Crystal, aurora ribbon, snow."),
        .init(id: "district-clocklings", name: "Clocklings", itemIDs: ["geargarden-goggles", "clocklings-wrench", "geargarden-brass-sparks"], note: "Goggles, wrench, gears."),
        .init(id: "district-sugarvale", name: "Sugarvale", itemIDs: ["sugarvale-cupcake-cap", "duskpaper-big-bow-tie", "honeycrumb-apron"], note: "Cupcake, bow, apron."),
        .init(id: "district-inkbound", name: "Inkbound Atelier", itemIDs: ["inkbound-quill", "hedgerow-post-bag", "observatory-pages"], note: "Quill, satchel, pages."),
        .init(id: "district-neon", name: "Neon Arcade", itemIDs: ["neon-headset", "neon-controller", "cinder-music-notes"], note: "Headset and controller."),
        .init(id: "district-lantern", name: "Lantern Parade", itemIDs: ["duskpaper-fan-circlet", "lantern-star-scarf", "duskpaper-tail-lantern", "cinder-music-notes"], note: "Fan, stars, lantern."),
    ]

    static func item(id: String) -> MolibooSpriteWearable? { items.first { $0.id == id } }

    /// Paint this file's pieces for one renderer layer, inside the pose
    /// transform. Same shifts as #720: face follows faceOffset exactly,
    /// head halfway plus short-body ease, neck halfway.
    static func draw(layer: MolibooSpriteLayer, itemIDs: [String],
                     look: MolibooSpriteLook, pose: MolibooSpritePose,
                     anchors: [String: MolibooSpriteAnchor], u: Double,
                     in ctx: GraphicsContext) {
        let worn = items.filter { itemIDs.contains($0.id) && $0.families.contains(look.family) }
        guard !worn.isEmpty else { return }
        let w = X(u: u, look: look, pose: pose, anchors: anchors, c: ctx)
        func ids(_ slots: [MolibooSpriteWearableSlot]) -> [MolibooSpriteWearable] {
            slots.flatMap { slot in worn.filter { $0.slot == slot } }
        }
        switch layer {
        case .back:
            ids([.aura, .back]).forEach { w.behind($0.id) }
        case .body:
            ids([.back, .body, .satchel]).forEach { w.front($0.id) }
            let neck = w.shifted(y: look.faceOffset * 0.5)
            ids([.neck]).forEach { neck.front($0.id) }
        case .limbs:
            ids([.feet, .tail, .hand]).forEach { w.front($0.id) }
        case .head:
            let face = w.shifted(y: look.faceOffset)
            ids([.face]).forEach { face.front($0.id) }
            let ease = max(0, 0.68 - look.bodyHeight) * 0.5 + look.faceOffset * 0.5
            let head = w.shifted(y: ease)
            ids([.head]).forEach { head.front($0.id) }
        }
    }

    // MARK: painter (own primitives: #720's W is private to its file;
    // same weights, same ink, same round-cap trick, so the waves match)

    private struct X {
        var u: Double; var look: MolibooSpriteLook; var pose: MolibooSpritePose
        var anchors: [String: MolibooSpriteAnchor] = [:]
        var c: GraphicsContext
        func shifted(y: Double) -> X {
            var copy = self; copy.c.translateBy(x: 0, y: CGFloat(y * u)); return copy
        }
        var ink: Color { look.outline.color }
        var line: Double { max(1.7, u * 0.027) }
        var bw: Double { look.bodyWidth }
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * u, y: y * u) }

        func paw(_ s: Double) -> (Double, Double) {
            if let a = anchors[s < 0 ? "handL" : "handR"] { return (a.x, a.y) }
            let raise = (s < 0 ? pose.armL : pose.armR) * .pi / 180
            let sx = s * (bw / 2 - 0.05), ang = 0.5 + raise
            return (sx + s * sin(ang) * 0.155, -0.36 + cos(ang) * 0.155)
        }
        func foot(_ s: Double) -> (Double, Double) {
            if let a = anchors[s < 0 ? "footL" : "footR"] { return (a.x, a.y) }
            let ph = s * pose.legPhase
            return (s * 0.15 + ph * 0.10 + s * 0.02, -0.025 - max(0, ph) * 0.07)
        }
        var tailBand: (Double, Double) {
            // Variant-true anchors from the 2026-12-13 fit sheets: a
            // curl-tail band floated off plume, pom and motes tails.
            if look.family == "wisp" {
                switch look.tail {
                case "plume": return (0.22, -0.08)
                case "pom": return (0.18, -0.06)
                case "ribbon": return (0.14, -0.02)
                case "motes": return (0.18, -0.04)
                default: return (0.20, -0.03)
                }
            }
            let anchor: (Double, Double) = switch look.tail {
            case "plume": (0.46, -0.32)
            case "pom": (0.46, -0.27)
            case "ribbon": (0.50, -0.30)
            case "motes": (0.40, -0.22)
            default: (0.47, -0.355)
            }
            let a = pose.tailDeg * .pi / 180, x = anchor.0, y = anchor.1
            return (0.18 + (x - 0.18) * cos(a) - (y + 0.14) * sin(a),
                    -0.14 + (x - 0.18) * sin(a) + (y + 0.14) * cos(a))
        }
        func fill(_ p: Path, _ color: MolibooRGB, stroke: Bool = true) {
            c.fill(p, with: .color(color.color))
            if stroke { c.stroke(p, with: .color(ink),
                                 style: StrokeStyle(lineWidth: line, lineJoin: .round)) }
        }
        func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, rot: Double = 0) -> Path {
            var p = Path()
            for i in 0...40 {
                let a = Double(i) / 40 * 2 * .pi, x = rx * cos(a), y = ry * sin(a)
                let q = pt(cx + x * cos(rot) - y * sin(rot), cy + x * sin(rot) + y * cos(rot))
                if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
            }
            p.closeSubpath(); return p
        }
        func dot(_ x: Double, _ y: Double, _ r: Double, _ color: MolibooRGB, stroke: Bool = true) {
            fill(ellipse(x, y, r, r), color, stroke: stroke)
        }
        func poly(_ pts: [(Double, Double)]) -> Path {
            var p = Path()
            for (i, q) in pts.enumerated() {
                if i == 0 { p.move(to: pt(q.0, q.1)) } else { p.addLine(to: pt(q.0, q.1)) }
            }
            p.closeSubpath(); return p
        }
        func rrect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double = 0.03) -> Path {
            Path(roundedRect: CGRect(x: x * u, y: y * u, width: w * u, height: h * u),
                 cornerRadius: r * u)
        }
        func curve(_ a: (Double, Double), _ ctrl: (Double, Double), _ b: (Double, Double),
                   _ width: Double, _ color: MolibooRGB) {
            var p = Path(); p.move(to: pt(a.0, a.1))
            p.addQuadCurve(to: pt(b.0, b.1), control: pt(ctrl.0, ctrl.1))
            c.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: width * u + line * 2, lineCap: .round))
            c.stroke(p, with: .color(color.color), style: StrokeStyle(lineWidth: width * u, lineCap: .round))
        }
        func seg(_ a: (Double, Double), _ b: (Double, Double), _ width: Double, _ color: MolibooRGB) {
            curve(a, ((a.0 + b.0) / 2, (a.1 + b.1) / 2), b, width, color)
        }
        func inkLine(_ a: (Double, Double), _ b: (Double, Double), _ w: Double = 0.8) {
            var p = Path(); p.move(to: pt(a.0, a.1)); p.addLine(to: pt(b.0, b.1))
            c.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: line * w, lineCap: .round))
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
        func starPath(_ cx: Double, _ cy: Double, _ r: Double) -> Path {
            var pts: [(Double, Double)] = []
            for i in 0..<10 {
                let a = -Double.pi / 2 + Double(i) * .pi / 5, d = i % 2 == 0 ? r : r * 0.48
                pts.append((cx + d * cos(a), cy + d * sin(a)))
            }
            return poly(pts)
        }
        func star(_ cx: Double, _ cy: Double, _ r: Double, _ color: MolibooRGB, stroke: Bool = true) {
            fill(starPath(cx, cy, r), color, stroke: stroke)
        }
        func crescent(_ cx: Double, _ cy: Double, _ s: Double, _ color: MolibooRGB) {
            var p = Path(); p.move(to: pt(cx + s * 0.45, cy - s))
            p.addCurve(to: pt(cx + s * 0.45, cy + s), control1: pt(cx - s, cy - s * 0.8),
                       control2: pt(cx - s, cy + s * 0.8))
            p.addCurve(to: pt(cx + s * 0.45, cy - s), control1: pt(cx - s * 0.1, cy + s * 0.45),
                       control2: pt(cx - s * 0.1, cy - s * 0.45))
            p.closeSubpath(); fill(p, color)
        }
        func band(_ width: Double, _ color: MolibooRGB, y: Double = -0.59, lift: Double = 0.08,
                  half: Double = 0.255) {
            curve((-half, y), (0, y - lift * 2), (half, y), width, color)
        }
        func grip() { let p = paw(1); dot(p.0, p.1, 0.055, look.body) }
        /// Satchel strap: thin, curved, shoulder to opposite hip, behind
        /// the near arm because .body paints before the renderer's arms.
        func strap(_ color: MolibooRGB = C.brown) {
            curve((0.19, -0.40), (-0.02, -0.30), (-0.38, -0.22), 0.015, color)
        }

        // MARK: behind — auras (face disc clear, |x| <= 0.62) and back
        // pieces. Back pieces live LEFT: the cub tail and every hand prop
        // own the right, which is exactly where wave one collided.
        func behind(_ id: String) {
            switch id {
            case "geargarden-brass-sparks":
                for (x, y, r, col) in [(-0.50, -0.68, 0.085, C.gold), (0.54, -0.76, 0.065, C.steel),
                                       (-0.56, -0.28, 0.060, C.steel)] {
                    for i in 0..<8 {
                        let a = Double(i) * .pi / 4
                        dot(x + cos(a) * r, y + sin(a) * r, r * 0.34, col)
                    }
                    dot(x, y, r, col); dot(x, y, r * 0.42, C.cream)
                }
                star(0.58, -0.36, 0.045, C.gold); star(-0.42, -0.88, 0.038, C.gold)
                star(0.46, -0.10, 0.035, C.gold)
            case "cinder-snowfall":
                for (x, y, r) in [(-0.50, -0.74, 0.070), (0.52, -0.82, 0.058), (-0.58, -0.40, 0.055),
                                  (0.58, -0.46, 0.068), (-0.44, -0.12, 0.048), (0.48, -0.08, 0.050)] {
                    for i in 0..<3 {
                        let a = Double(i) * .pi / 3 + 0.4
                        seg((x - cos(a) * r, y - sin(a) * r), (x + cos(a) * r, y + sin(a) * r),
                            0.026, C.sky)
                    }
                    dot(x, y, 0.026, C.white)
                }
            case "cinder-music-notes":
                for (x, y, col) in [(-0.52, -0.62, C.navy), (0.54, -0.72, C.rose),
                                    (-0.56, -0.24, C.rose), (0.56, -0.30, C.navy)] {
                    fill(ellipse(x, y, 0.055, 0.042, rot: -0.35), col)
                    seg((x + 0.050, y - 0.01), (x + 0.050, y - 0.17), 0.022, col)
                    fill(petal(x + 0.050, y - 0.17, 2.2, 0.11, 0.038), col)
                }
            case "meadow-butterflies":
                for (x, y, col, pale) in [(-0.50, -0.70, C.rose, C.pink), (0.54, -0.78, C.teal, C.sky),
                                          (-0.56, -0.30, C.gold, C.cream)] {
                    for s in [-1.0, 1.0] {
                        fill(ellipse(x + s * 0.065, y - 0.045, 0.070, 0.048, rot: s * -0.6), col)
                        fill(ellipse(x + s * 0.055, y + 0.045, 0.055, 0.040, rot: s * 0.5), pale)
                    }
                    seg((x, y - 0.07), (x, y + 0.07), 0.030, C.ink2)
                }
            case "tidepool-rainbow-trail":
                // Arc trailing low-left; the pose facing flip mirrors it to
                // the true travel side for free. Cloud caps both ends.
                for (d, col) in [(0.0, C.rose), (0.055, C.gold), (0.11, C.teal)] {
                    curve((-0.60, -0.10 - d), (-0.52, -0.52 - d), (-0.20, -0.60 - d), 0.045, col)
                }
                for (x, y) in [(-0.58, -0.08), (-0.18, -0.66)] {
                    dot(x, y, 0.065, C.white); dot(x + 0.07, y + 0.02, 0.052, C.white)
                    dot(x - 0.06, y + 0.025, 0.048, C.white)
                }
            case "cinder-ember-cape":
                drapes(C.rust)
                for s in [-1.0, 1.0] {   // flame hem, above the feet
                    for d in [0.38, 0.47, 0.55] {
                        fill(petal(s * d, -0.07, s * 0.15, 0.13, 0.045), C.amber)
                    }
                    star(s * 0.47, -0.34, 0.040, C.gold, stroke: false)
                }
            case "duskpaper-ribbon-cape":
                for (s, cols) in [(-1.0, [C.rose, C.cream]), (1.0, [C.teal, C.rose])] {
                    for (i, col) in cols.enumerated() {
                        let o = Double(i) * 0.09
                        curve((s * 0.15, -0.44), (s * (0.44 + o), -0.34),
                              (s * (0.40 + o), -0.06 - Double(i) * 0.03), 0.075, col)
                    }
                }
            case "meadow-kite":
                inkLine((-0.44, -0.66), (-0.18, -0.40), 0.65)   // string to harness
                fill(poly([(-0.48, -0.94), (-0.34, -0.78), (-0.48, -0.62)]), C.teal)
                fill(poly([(-0.48, -0.94), (-0.62, -0.78), (-0.48, -0.62)]), C.rose)
                inkLine((-0.62, -0.78), (-0.34, -0.78), 0.6)
                curve((-0.48, -0.62), (-0.58, -0.48), (-0.50, -0.34), 0.016, C.ink2)
                for (x, y, col) in [(-0.545, -0.52, C.gold), (-0.52, -0.40, C.teal)] {
                    for s in [-1.0, 1.0] { fill(petal(x, y, s * 1.4, 0.075, 0.030), col) }
                }
            case "duskpaper-balloon-bunch":
                for (x, y, col) in [(-0.52, -0.78, C.rose), (-0.36, -0.86, C.teal),
                                    (-0.58, -0.56, C.gold)] {
                    inkLine((x, y + 0.13), (-0.18, -0.40), 0.6)
                    fill(ellipse(x, y, 0.105, 0.125), col)
                    dot(x - 0.035, y - 0.045, 0.028, C.white, stroke: false)
                    fill(poly([(x - 0.025, y + 0.125), (x + 0.025, y + 0.125), (x, y + 0.165)]), col)
                }
            case "storybook-banner":
                seg((-0.46, -0.10), (-0.46, -0.92), 0.032, C.brown)
                dot(-0.46, -0.94, 0.040, C.gold)
                var p = Path(); p.move(to: pt(-0.46, -0.90))
                p.addQuadCurve(to: pt(-0.14, -0.86), control: pt(-0.30, -0.94))
                p.addLine(to: pt(-0.20, -0.76))
                p.addQuadCurve(to: pt(-0.46, -0.70), control: pt(-0.32, -0.72))
                p.closeSubpath(); fill(p, C.navy)
                star(-0.35, -0.80, 0.055, C.gold, stroke: false)
            case "hedgerow-shell-backpack":
                // Offset left so the spiral is actually seen front-on; a
                // centred shell would hide its whole point behind the body.
                fill(ellipse(-0.30, -0.38, 0.26, 0.28), C.tan)
                fill(ellipse(-0.34, -0.38, 0.19, 0.21), C.rust)
                fill(ellipse(-0.37, -0.38, 0.125, 0.14), C.tan)
                fill(ellipse(-0.39, -0.38, 0.065, 0.075), C.brown)
                fill(ellipse(0.36, -0.34, 0.09, 0.20), C.tan)   // rim peep right
                fill(petal(-0.44, -0.62, -0.7, 0.15, 0.055), C.mint)
            case "tideborn-bubble-backpack":
                fill(ellipse(-0.34, -0.38, 0.20, 0.24), C.sky)
                fill(ellipse(-0.34, -0.30, 0.15, 0.15), C.teal)
                for (x, y, r) in [(-0.42, -0.48, 0.055), (-0.28, -0.38, 0.040), (-0.40, -0.24, 0.045), (-0.50, -0.64, 0.050)] {
                    dot(x, y, r, C.white)
                }
                fill(ellipse(0.35, -0.36, 0.07, 0.17), C.sky)
            default: break
            }
        }
        /// Cape drapes OUTSIDE the outline (wave one hid inside it): from
        /// the shoulders to a hem above the feet, wide enough to read as a
        /// cape at 32pt, never a mat.
        func drapes(_ base: MolibooRGB) {
            for s in [-1.0, 1.0] {
                var p = Path(); p.move(to: pt(s * 0.14, -0.47))
                p.addCurve(to: pt(s * 0.57, -0.36), control1: pt(s * 0.38, -0.50),
                           control2: pt(s * 0.55, -0.47))
                p.addCurve(to: pt(s * 0.56, -0.10), control1: pt(s * 0.59, -0.24),
                           control2: pt(s * 0.59, -0.17))
                p.addQuadCurve(to: pt(s * 0.30, -0.12), control: pt(s * 0.44, -0.05))
                p.addCurve(to: pt(s * 0.14, -0.47), control1: pt(s * 0.26, -0.28),
                           control2: pt(s * 0.19, -0.39))
                p.closeSubpath(); fill(p, base)
            }
        }

        // MARK: front
        func front(_ id: String) {
            switch id {
            // Back pieces' front half: clasp or harness, belly centre free
            case "cinder-ember-cape", "duskpaper-ribbon-cape":
                curve((-0.19, -0.375), (0, -0.325), (0.19, -0.375), 0.026, C.brown)
                dot(0, -0.342, 0.044, C.gold)
            case "meadow-kite", "duskpaper-balloon-bunch", "storybook-banner",
                 "hedgerow-shell-backpack", "tideborn-bubble-backpack":
                for s in [-1.0, 1.0] {
                    curve((s * 0.18, -0.39), (s * 0.25, -0.28), (s * 0.21, -0.13), 0.045, C.brown)
                }
                dot(-0.225, -0.26, 0.030, C.gold)
            // Body — tops at -0.38 or lower, mouth (-0.435) always clear,
            // arms draw over everything here (.body seam)
            case "duskpaper-capelet":
                for s in [-1.0, 1.0] {   // two folded points, open belly
                    fill(poly([(s * 0.06, -0.365), (s * 0.38, -0.32), (s * 0.30, -0.16),
                               (s * 0.20, -0.21), (s * 0.13, -0.15), (s * 0.07, -0.26)]), C.lilac)
                    inkLine((s * 0.08, -0.35), (s * 0.20, -0.20), 0.6)
                    fill(poly([(s * 0.30, -0.16), (s * 0.20, -0.21), (s * 0.24, -0.27)]), C.cream)
                }
                dot(0, -0.34, 0.040, C.rose)
            case "storybook-breastplate":
                for s in [-1.0, 1.0] { dot(s * 0.28, -0.35, 0.075, C.steel) }  // cops
                var p = Path(); p.move(to: pt(-0.20, -0.38))
                p.addQuadCurve(to: pt(0.20, -0.38), control: pt(0, -0.335))
                p.addCurve(to: pt(0.17, -0.11), control1: pt(0.24, -0.26), control2: pt(0.22, -0.16))
                p.addQuadCurve(to: pt(-0.17, -0.11), control: pt(0, -0.06))
                p.addCurve(to: pt(-0.20, -0.38), control1: pt(-0.22, -0.16), control2: pt(-0.24, -0.26))
                p.closeSubpath(); fill(p, C.silver)
                seg((0, -0.34), (0, -0.10), 0.028, C.steel)
                curve((-0.19, -0.365), (0, -0.325), (0.19, -0.365), 0.030, C.gold)
                star(0, -0.23, 0.055, C.gold)
            case "tidepool-raincoat", "cinder-snow-parka":
                let rain = id == "tidepool-raincoat"
                let base = rain ? C.coral : C.teal
                curve((-0.20, -0.37), (0, -0.40), (0.20, -0.37), 0.060,
                      rain ? C.coral : C.cream)   // hood roll, below mouth
                panels(base, inner: 0.10, hem: -0.06)
                for s in [-1.0, 1.0] {
                    curve((s * 0.115, -0.37), (s * 0.14, -0.22), (s * 0.15, -0.07), 0.040, C.cream)
                    if rain {
                        fill(rrect(s * 0.30 - (s < 0 ? 0 : 0.11), -0.20, 0.11, 0.09, 0.02), C.cream)
                    } else {
                        for y in [-0.30, -0.20] { seg((s * 0.13, y), (s * 0.20, y), 0.028, C.rose) }
                    }
                }
            case "hedgerow-dungarees":
                for s in [-1.0, 1.0] {
                    seg((s * 0.13, -0.40), (s * 0.13, -0.29), 0.055, C.denim)
                    dot(s * 0.13, -0.295, 0.028, C.gold)
                }
                var p = Path(); p.move(to: pt(-0.17, -0.31)); p.addLine(to: pt(0.17, -0.31))
                p.addCurve(to: pt(0.24, -0.06), control1: pt(0.22, -0.18), control2: pt(0.24, -0.12))
                p.addQuadCurve(to: pt(-0.24, -0.06), control: pt(0, -0.015))
                p.addCurve(to: pt(-0.17, -0.31), control1: pt(-0.24, -0.12), control2: pt(-0.22, -0.18))
                p.closeSubpath(); fill(p, C.denim)
                fill(rrect(-0.075, -0.24, 0.15, 0.11, 0.025), C.sky)
                fill(petal(0.03, -0.25, 0.5, 0.09, 0.035), C.mint)   // leaf in pocket
            // Satchel — left hip, above the foot, thin strap
            case "geargarden-tool-roll":
                strap()
                for (x, col) in [(-0.50, C.steel), (-0.42, C.gold), (-0.34, C.steel)] {
                    seg((x, -0.20), (x + 0.02, -0.32), 0.035, col)   // tool handles
                }
                fill(rrect(-0.56, -0.24, 0.32, 0.17, 0.07), C.olive)
                for x in [-0.48, -0.34] { seg((x, -0.24), (x, -0.07), 0.035, C.tan) }
                dot(-0.41, -0.155, 0.032, C.gold)
            case "hedgerow-post-bag":
                strap(C.ink2)
                fill(rrect(-0.50, -0.30, 0.17, 0.12, 0.015), C.cream)  // envelope
                fill(rrect(-0.375, -0.29, 0.045, 0.045, 0.008), C.rose)
                fill(rrect(-0.55, -0.23, 0.30, 0.20, 0.04), C.rust)
                var p = Path(); p.move(to: pt(-0.55, -0.23)); p.addLine(to: pt(-0.25, -0.23))
                p.addQuadCurve(to: pt(-0.55, -0.23), control: pt(-0.40, -0.06))
                p.closeSubpath(); fill(p, C.tan)
                dot(-0.40, -0.14, 0.036, C.gold)
            case "tidepool-fish-creel":
                strap()
                fill(petal(-0.34, -0.24, 0.9, 0.16, 0.065), C.teal)   // fish tail out
                fill(poly([(-0.55, -0.22), (-0.25, -0.22), (-0.29, -0.04), (-0.51, -0.04)]), C.tan)
                fill(ellipse(-0.40, -0.235, 0.16, 0.045), C.brown)
                for y in [-0.16, -0.10] { inkLine((-0.53, y), (-0.27, y), 0.6) }
            // Neck — all below the mouth with body colour showing
            case "duskpaper-big-bow-tie":
                for s in [-1.0, 1.0] {
                    fill(poly([(s * 0.03, -0.34), (s * 0.20, -0.39), (s * 0.20, -0.26),
                               (s * 0.03, -0.30)]), C.rose)
                    dot(s * 0.14, -0.325, 0.020, C.cream, stroke: false)
                }
                dot(0, -0.32, 0.048, C.cream)
            case "mosslight-flower-garland":
                curve((-0.22, -0.36), (0, -0.16), (0.22, -0.36), 0.022, C.leaf)
                for (x, y, col) in [(-0.20, -0.34, C.pink), (-0.12, -0.285, C.cream),
                                    (0.0, -0.255, C.pink), (0.12, -0.285, C.cream),
                                    (0.20, -0.34, C.pink)] {
                    for i in 0..<5 {
                        let a = Double(i) / 5 * 2 * .pi
                        dot(x + cos(a) * 0.038, y + sin(a) * 0.038, 0.034, col)
                    }
                    dot(x, y, 0.026, C.gold)
                }
            case "cinder-brass-bell-collar":
                curve((-0.22, -0.365), (0, -0.31), (0.22, -0.365), 0.042, C.teal)
                dot(0, -0.255, 0.075, C.gold)
                inkLine((-0.045, -0.225), (0.045, -0.225), 0.8)
                dot(0, -0.205, 0.020, C.ink2, stroke: false)
                dot(-0.028, -0.285, 0.018, C.white, stroke: false)
            case "skyweavers-compass":
                curve((-0.20, -0.37), (0, -0.30), (0.20, -0.37), 0.022, C.brown)
                dot(0, -0.24, 0.105, C.gold); dot(0, -0.24, 0.082, C.cream)
                star(0, -0.24, 0.065, C.teal, stroke: false); dot(0, -0.24, 0.020, C.rose)
            case "aurora-ribbon-scarf", "lantern-star-scarf":
                let cols = id == "aurora-ribbon-scarf" ? [C.teal, C.lilac, C.mint] : [C.navy, C.rose, C.gold]
                curve((-0.23, -0.36), (0, -0.295), (0.23, -0.36), 0.085, cols[0])
                curve((-0.20, -0.325), (0, -0.27), (0.20, -0.325), 0.035, cols[1])
                curve((0.13, -0.32), (0.22, -0.22), (0.17, -0.10), 0.075, cols[0])
                if id == "lantern-star-scarf" { star(0, -0.31, 0.045, C.gold, stroke: false); star(0.18, -0.15, 0.038, C.gold, stroke: false) }
                else { dot(-0.10, -0.315, 0.022, cols[2], stroke: false); dot(0.08, -0.30, 0.022, cols[2], stroke: false) }
            case "prism-slate-boots", "observatory-star-slippers", "duskpaper-roller-skates":
                footwear(id)
            case "tidepool-shell-bell":
                let t = tailBand, d = look.family == "wisp" ? 0.07 : 0.11
                seg(t, (t.0, t.1 + d - 0.04), 0.018, C.teal)
                fill(ellipse(t.0, t.1 + d + 0.03, 0.075, 0.09, rot: 0.5), C.pink)
                fill(ellipse(t.0 + 0.02, t.1 + d + 0.01, 0.045, 0.055, rot: 0.5), C.cream)
                dot(t.0 + 0.035, t.1 + d - 0.01, 0.022, C.rose, stroke: false)
            case "duskpaper-tail-lantern":
                let t = tailBand, d = look.family == "wisp" ? 0.06 : 0.10
                seg(t, (t.0, t.1 + d), 0.016, C.brown)
                fill(ellipse(t.0, t.1 + d + 0.075, 0.070, 0.080), C.amber)
                fill(rrect(t.0 - 0.035, t.1 + d - 0.02, 0.07, 0.032, 0.01), C.ink2)
                star(t.0, t.1 + d + 0.075, 0.034, C.cream, stroke: false)
                dot(t.0, t.1 + d + 0.175, 0.022, C.rose)
            case "storybook-wooden-sword", "storybook-round-shield", "observatory-moon-staff",
                 "hedgerow-bow", "tidepool-umbrella", "tidepool-fishing-rod",
                 "duskpaper-paintbrush", "cinder-lute", "meadow-butterfly-net",
                 "neon-controller", "inkbound-quill", "clocklings-wrench":
                hand(id)
            case "hedgerow-leaf-cheeks":
                let col = look.body.luminance > 0.42 ? C.leaf : C.mint
                for s in [-1.0, 1.0] {
                    fill(petal(s * 0.17, -0.43, s * 1.9, 0.13, 0.045), col, stroke: false)
                    inkLine((s * 0.175, -0.435), (s * 0.27, -0.475), 0.55)
                }
            case "duskpaper-star-spectacles", "geargarden-monocle":
                eyewear(id)
            default:
                head(id)
            }
        }
        /// Open garment panels following the body curve; belly never
        /// swallowed, sprite panels stop inside the wing roots.
        func panels(_ base: MolibooRGB, inner: Double, hem: Double) {
            let outer = look.family == "sprite" ? 0.29 : 0.325
            for s in [-1.0, 1.0] {
                var p = Path(); p.move(to: pt(s * inner, -0.38))
                p.addCurve(to: pt(s * outer, -0.34), control1: pt(s * 0.24, -0.405),
                           control2: pt(s * outer, -0.39))
                p.addCurve(to: pt(s * (outer - 0.04), hem), control1: pt(s * (outer + 0.01), -0.20),
                           control2: pt(s * outer, -0.11))
                p.addLine(to: pt(s * (inner + 0.05), hem - 0.01))
                p.addCurve(to: pt(s * inner, -0.38), control1: pt(s * (inner + 0.06), -0.22),
                           control2: pt(s * (inner + 0.02), -0.31))
                p.closeSubpath(); fill(p, base)
            }
        }
        func footwear(_ id: String) {
            for s in [-1.0, 1.0] {
                let f = foot(s), x = f.0, y = f.1
                switch id {
                case "prism-slate-boots":
                    fill(rrect(x - 0.082, y - 0.145, 0.164, 0.13, 0.035), C.silver)
                    fill(ellipse(x + s * 0.02, y, 0.115, 0.062, rot: s * 0.08), C.silver)
                    for d in [-0.11, -0.07] { inkLine((x - 0.08, y + d), (x + 0.08, y + d), 0.7) }
                    curve((x - 0.082, y - 0.15), (x, y - 0.13), (x + 0.082, y - 0.15), 0.032, C.gold)
                    dot(x, y - 0.09, 0.024, C.gold)
                case "observatory-star-slippers":
                    fill(ellipse(x, y + 0.005, 0.105, 0.058, rot: s * 0.08), C.navy)
                    curve((x + s * 0.08, y - 0.01), (x + s * 0.15, y - 0.05),
                          (x + s * 0.11, y - 0.12), 0.045, C.navy)   // curled toe
                    star(x + s * 0.11, y - 0.135, 0.042, C.gold)
                default:   // roller skates: boot, plate, two big wheels
                    fill(rrect(x - 0.078, y - 0.17, 0.156, 0.13, 0.035), C.rose)
                    fill(ellipse(x + s * 0.02, y - 0.045, 0.11, 0.055, rot: s * 0.08), C.rose)
                    seg((x - 0.09, y + 0.005), (x + 0.10, y + 0.005), 0.028, C.steel)
                    for d in [-0.065, 0.075] {
                        dot(x + d, y + 0.045, 0.042, C.teal); dot(x + d, y + 0.045, 0.016, C.cream)
                    }
                    inkLine((x - 0.04, y - 0.13), (x + 0.04, y - 0.115), 0.7)
                }
            }
        }

        /// Hand props: in the real paw (anchor), grip redrawn over the
        /// handle, long pieces angled up-right beyond the cub tail tip
        /// (0.47/-0.45) instead of tangling with it. Cosmetic toys only.
        func hand(_ id: String) {
            let p = paw(1), x = p.0, y = p.1
            switch id {
            case "storybook-wooden-sword":
                fill(poly([(x + 0.055, y - 0.075), (x + 0.285, y - 0.435), (x + 0.315, y - 0.405),
                           (x + 0.115, y - 0.035)]), C.wood)          // blade
                inkLine((x + 0.09, y - 0.06), (x + 0.29, y - 0.40), 0.55)
                seg((x + 0.005, y - 0.115), (x + 0.135, y + 0.005), 0.040, C.rose)  // guard
                seg((x - 0.045, y + 0.065), (x + 0.045, y - 0.035), 0.042, C.brown)
                dot(x - 0.055, y + 0.075, 0.034, C.gold)
            case "storybook-round-shield":
                dot(x + 0.15, y - 0.05, 0.175, C.teal)
                dot(x + 0.15, y - 0.05, 0.135, C.cream)
                star(x + 0.15, y - 0.05, 0.085, C.rose)
                dot(x + 0.15, y - 0.05, 0.042, C.gold)
            case "observatory-moon-staff":
                seg((x + 0.10, y + 0.20), (x + 0.14, y - 0.44), 0.038, C.brown)
                crescent(x + 0.15, y - 0.53, 0.105, C.gold)
                dot(x + 0.19, y - 0.50, 0.032, C.teal)
                star(x + 0.26, y - 0.38, 0.035, C.gold, stroke: false)
            case "hedgerow-bow":
                curve((x + 0.10, y - 0.34), (x + 0.24, y - 0.05), (x + 0.10, y + 0.24), 0.042, C.brown)
                inkLine((x + 0.10, y - 0.34), (x + 0.10, y + 0.24), 0.7)
                fill(petal(x + 0.13, y - 0.32, 0.8, 0.11, 0.040), C.mint)
                dot(x + 0.175, y - 0.05, 0.030, C.rose)
            case "tidepool-umbrella":
                seg((x - 0.01, y + 0.08), (x + 0.09, y - 0.36), 0.030, C.brown)
                curve((x - 0.01, y + 0.08), (x - 0.07, y + 0.10), (x - 0.06, y + 0.03), 0.028, C.brown)
                var pth = Path(); pth.move(to: pt(x - 0.14, y - 0.34))
                pth.addCurve(to: pt(x + 0.32, y - 0.34), control1: pt(x - 0.10, y - 0.56),
                             control2: pt(x + 0.28, y - 0.56))
                pth.addQuadCurve(to: pt(x + 0.17, y - 0.34), control: pt(x + 0.24, y - 0.40))
                pth.addQuadCurve(to: pt(x + 0.02, y - 0.34), control: pt(x + 0.09, y - 0.40))
                pth.addQuadCurve(to: pt(x - 0.14, y - 0.34), control: pt(x - 0.06, y - 0.40))
                pth.closeSubpath(); fill(pth, C.rose)
                inkLine((x + 0.09, y - 0.52), (x + 0.02, y - 0.36), 0.6)
                inkLine((x + 0.09, y - 0.52), (x + 0.17, y - 0.36), 0.6)
                dot(x + 0.09, y - 0.55, 0.028, C.gold)
            case "tidepool-fishing-rod":
                curve((x - 0.05, y + 0.09), (x + 0.12, y - 0.22), (x + 0.30, y - 0.50), 0.026, C.brown)
                seg((x - 0.05, y + 0.09), (x + 0.02, y - 0.03), 0.045, C.tan)   // cork
                inkLine((x + 0.30, y - 0.50), (x + 0.30, y - 0.22), 0.6)
                dot(x + 0.30, y - 0.19, 0.040, C.rose); dot(x + 0.30, y - 0.205, 0.040, C.cream)
                dot(x + 0.06, y + 0.02, 0.038, C.steel)                          // reel
            case "duskpaper-paintbrush":
                seg((x - 0.04, y + 0.08), (x + 0.13, y - 0.16), 0.048, C.tan)
                seg((x + 0.13, y - 0.16), (x + 0.18, y - 0.23), 0.070, C.silver)
                fill(petal(x + 0.17, y - 0.22, 0.65, 0.19, 0.062), C.teal)
                dot(x + 0.30, y - 0.42, 0.032, C.teal); dot(x + 0.22, y - 0.47, 0.022, C.teal)
            case "cinder-lute":
                seg((x + 0.10, y - 0.02), (x + 0.24, y - 0.28), 0.052, C.brown)
                dot(x + 0.26, y - 0.31, 0.055, C.brown)
                fill(ellipse(x + 0.10, y + 0.08, 0.145, 0.165, rot: 0.5), C.tan)
                dot(x + 0.10, y + 0.08, 0.062, C.cream)
                dot(x + 0.10, y + 0.08, 0.040, C.ink2)
                inkLine((x + 0.10, y + 0.08), (x + 0.25, y - 0.29), 0.55)
            case "neon-controller":
                fill(rrect(x - 0.02, y - 0.10, 0.30, 0.17, 0.08), C.navy)
                dot(x + 0.05, y - 0.02, 0.035, C.sky); dot(x + 0.20, y - 0.05, 0.026, C.rose)
                dot(x + 0.24, y - 0.005, 0.026, C.gold); star(x + 0.13, y - 0.03, 0.032, C.lilac, stroke: false)
            case "inkbound-quill":
                fill(petal(x + 0.02, y - 0.02, 0.65, 0.52, 0.11), C.navy)
                fill(petal(x + 0.04, y - 0.04, 0.65, 0.42, 0.055), C.sky, stroke: false)
                seg((x - 0.04, y + 0.08), (x + 0.20, y - 0.34), 0.022, C.cream)
            case "clocklings-wrench":
                seg((x - 0.02, y + 0.10), (x + 0.16, y - 0.22), 0.060, C.steel)
                dot(x + 0.19, y - 0.27, 0.095, C.silver)
                fill(poly([(x + 0.19, y - 0.27), (x + 0.30, y - 0.36), (x + 0.25, y - 0.20)]), C.cream, stroke: false)
            default:   // butterfly net
                seg((x - 0.03, y + 0.07), (x + 0.12, y - 0.20), 0.032, C.brown)
                c.fill(ellipse(x + 0.19, y - 0.33, 0.125, 0.145, rot: 0.4),
                       with: .color(C.sky.color.opacity(0.35)))
                c.stroke(ellipse(x + 0.19, y - 0.33, 0.125, 0.145, rot: 0.4),
                         with: .color(ink), style: StrokeStyle(lineWidth: line * 1.5))
                for s in [-1.0, 1.0] {
                    fill(ellipse(x + 0.19 + s * 0.045, y - 0.35, 0.048, 0.034, rot: s * -0.6), C.rose)
                }
                seg((x + 0.19, y - 0.39), (x + 0.19, y - 0.30), 0.022, C.ink2)
            }
            grip()
        }
        func eyewear(_ id: String) {
            let gx = pose.gazeX * 0.035, gy = pose.gazeY * 0.025
            if id == "geargarden-monocle" {
                let cx = 0.115 + gx, cy = -0.52 + gy
                curve((cx + 0.09, cy + 0.04), (0.30, -0.42), (0.26, -0.32), 0.016, C.gold)
                c.stroke(ellipse(cx, cy, 0.098, 0.098), with: .color(ink),
                         style: StrokeStyle(lineWidth: line * 1.7))
                c.stroke(ellipse(cx, cy, 0.098, 0.098), with: .color(C.gold.color),
                         style: StrokeStyle(lineWidth: line * 0.8))
                dot(cx, cy - 0.105, 0.026, C.gold)
                return
            }
            for s in [-1.0, 1.0] {   // star frames, CLEAR lenses: eyes stay crisp
                let cx = s * 0.115 + gx, cy = -0.52 + gy
                seg((cx + s * 0.10, cy - 0.02), (s * 0.30, cy - 0.05), 0.020, C.rose)
                c.stroke(starPath(cx, cy, 0.125), with: .color(ink),
                         style: StrokeStyle(lineWidth: line * 1.6, lineJoin: .round))
                c.stroke(starPath(cx, cy, 0.125), with: .color(C.rose.color),
                         style: StrokeStyle(lineWidth: line * 0.75, lineJoin: .round))
            }
            curve((-0.03 + gx, -0.545 + gy), (gx, -0.575 + gy), (0.03 + gx, -0.545 + gy),
                  0.018, C.rose)
        }

        // MARK: head — split domes with a crest channel, ear-aware spans
        /// Two dome halves; the centre channel (|x| < 0.085) is where the
        /// crest lives. This is the whole helmet trick: the hat fits the
        /// being instead of replacing its silhouette.
        func splitDome(_ base: MolibooRGB, top: Double = -0.815, half: Double = 0.26,
                       brow: Double = -0.625) {
            for s in [-1.0, 1.0] {
                var p = Path(); p.move(to: pt(s * 0.05, brow))
                p.addCurve(to: pt(s * 0.10, top), control1: pt(s * 0.045, brow - 0.10),
                           control2: pt(s * 0.055, top + 0.03))
                p.addCurve(to: pt(s * half, brow - 0.02), control1: pt(s * 0.20, top - 0.01),
                           control2: pt(s * half, top + 0.08))
                p.addQuadCurve(to: pt(s * 0.05, brow), control: pt(s * 0.18, brow + 0.035))
                p.closeSubpath(); fill(p, base)
            }
            // Rendered: two halves alone read as goggles. One brow band
            // joins the hat; the crest still grows through the channel.
            band(0.055, base, y: brow + 0.01, lift: 0.045, half: half - 0.01)
        }
        func head(_ id: String) {
            let cub = look.family == "cub"
            let droopy = cub && (look.side == "lop" || look.side == "muffs")
            switch id {
            case "duskpaper-fan-circlet":
                band(0.030, C.brown)
                // One open fan at the right temple: semicircle + ribs.
                var p = Path(); p.move(to: pt(0.20, -0.66))
                p.addCurve(to: pt(0.38, -0.86), control1: pt(0.16, -0.82), control2: pt(0.24, -0.90))
                p.addCurve(to: pt(0.20, -0.66), control1: pt(0.42, -0.78), control2: pt(0.34, -0.68))
                p.closeSubpath(); fill(p, C.rose)
                for q in [(0.20, -0.85), (0.28, -0.88), (0.36, -0.82)] {
                    inkLine((0.21, -0.67), q, 0.6)
                }
                dot(0.20, -0.66, 0.038, C.gold)
                star(-0.16, -0.665, 0.034, C.gold, stroke: false)
            case "hedgerow-acorn-helmet":
                splitDome(C.tan)
                for s in [-1.0, 1.0] {
                    curve((s * 0.085, -0.655), (s * 0.18, -0.625), (s * 0.265, -0.645), 0.055, C.brown)
                    dot(s * 0.15, -0.76, 0.024, C.cream, stroke: false)
                }
                curve((0.17, -0.81), (0.20, -0.88), (0.26, -0.89), 0.032, C.brown)  // stem, off-centre
                fill(petal(0.26, -0.89, 1.2, 0.11, 0.040), C.mint)
            case "storybook-tin-helm":
                fill(petal(0.24, -0.78, 1.05, 0.24, 0.070), C.rose)   // side plume
                splitDome(C.silver)
                for s in [-1.0, 1.0] {
                    seg((s * 0.17, -0.80), (s * 0.17, -0.65), 0.026, C.steel)
                    let drop = droopy ? -0.55 : -0.47   // lop/muffs: shorter guards
                    fill(rrect(s * 0.285 - (s < 0 ? 0 : 0.085), -0.65, 0.085,
                               drop + 0.65, 0.035), C.steel)
                    dot(s * 0.242, -0.60, 0.022, C.gold)
                }
                band(0.045, C.gold, y: -0.615, lift: 0.05, half: 0.25)
            case "hedgerow-mushroom-cap":
                let half = cub ? 0.285 : 0.35   // cub cap sits between the ears
                splitDome(C.rose, top: -0.84, half: half, brow: -0.66)
                for s in [-1.0, 1.0] {
                    curve((s * 0.08, -0.66), (s * 0.20, -0.625), (s * (half + 0.02), -0.65),
                          0.045, C.cream)
                    dot(s * 0.16, -0.78, 0.042, C.cream, stroke: false)
                    dot(s * 0.24, -0.71, 0.028, C.cream, stroke: false)
                }
            case "observatory-bent-wizard-hat":
                // Narrow cone between tall ears/antennae, tip bent aside so
                // the crest still shows; brim ends before the ears.
                var p = Path(); p.move(to: pt(-0.13, -0.65))
                p.addCurve(to: pt(0.06, -0.98), control1: pt(-0.08, -0.84), control2: pt(-0.02, -0.92))
                p.addCurve(to: pt(0.20, -0.92), control1: pt(0.13, -0.99), control2: pt(0.18, -0.97))
                p.addCurve(to: pt(0.13, -0.65), control1: pt(0.10, -0.84), control2: pt(0.12, -0.75))
                p.closeSubpath(); fill(p, C.navy)
                star(-0.02, -0.80, 0.042, C.gold, stroke: false)
                star(0.07, -0.70, 0.032, C.gold, stroke: false)
                dot(0.20, -0.92, 0.036, C.gold)
                band(0.075, C.navy, y: -0.625, lift: 0.035, half: cub ? 0.26 : 0.30)
                band(0.035, C.gold, y: -0.655, lift: 0.035, half: 0.15)
            case "tidepool-rain-hat":
                splitDome(C.teal, top: -0.80)
                for s in [-1.0, 1.0] {   // sloping side brim, forehead open
                    curve((s * 0.10, -0.64), (s * 0.26, -0.63), (s * 0.34, -0.56), 0.055, C.teal)
                    curve((s * 0.10, -0.625), (s * 0.26, -0.615), (s * 0.335, -0.55), 0.020, C.cream)
                }
                dot(0.16, -0.75, 0.026, C.sky, stroke: false)
            case "cinder-snow-earmuffs":
                // Cub only; centres follow the actual ear read in the renderer.
                let ear: (Double, Double) = look.side == "lop" ? (0.35, -0.52)
                    : look.side == "tall" ? (0.19, -0.78)
                    : look.side == "muffs" ? (0.34, -0.48) : (0.27, -0.70)
                for s in [-1.0, 1.0] {
                    curve((s * 0.09, -0.76), (s * 0.20, -0.82), (s * ear.0, ear.1 - 0.06),
                          0.035, C.ink2)   // two arcs: crest channel stays open
                    dot(s * ear.0, ear.1, 0.105, C.rose)
                    dot(s * ear.0, ear.1, 0.068, C.cream)
                }
            case "storybook-crown":
                for s in [-1.0, 1.0] {   // four points, NO centre point
                    fill(poly([(s * 0.07, -0.66), (s * 0.11, -0.80), (s * 0.16, -0.68),
                               (s * 0.21, -0.78), (s * 0.25, -0.65), (s * 0.25, -0.60),
                               (s * 0.07, -0.60)]), C.gold)
                    dot(s * 0.11, -0.815, 0.028, C.rose)
                    dot(s * 0.21, -0.795, 0.024, C.teal)
                }
                band(0.050, C.gold, y: -0.60, lift: 0.04, half: 0.25)
                dot(0, -0.615, 0.036, C.rose)
            case "tideborn-coral-crown":
                band(0.040, C.teal, y: -0.60, lift: 0.05, half: 0.26)
                for (x, h, col) in [(-0.22, 0.20, C.coral), (-0.12, 0.28, C.rose), (0.12, 0.28, C.coral), (0.22, 0.20, C.rose)] {
                    curve((x, -0.64), (x * 1.1, -0.64 - h * 0.6), (x * 0.9, -0.64 - h), 0.055, col)
                    curve((x, -0.72), (x + 0.07, -0.78), (x + 0.09, -0.86), 0.038, col)
                    dot(x * 0.9, -0.65 - h, 0.032, C.pink)
                }
                star(0, -0.65, 0.045, C.gold)
            case "skyweavers-cloud-cap":
                for (x, y, r) in [(-0.20, -0.68, 0.115), (-0.08, -0.76, 0.13), (0.08, -0.76, 0.13), (0.20, -0.68, 0.115), (0.0, -0.70, 0.12)] {
                    dot(x, y, r, C.white)
                }
                band(0.040, C.sky, y: -0.605, lift: 0.04, half: 0.26)
                star(0.18, -0.80, 0.042, C.gold)
            case "neon-headset":
                for s in [-1.0, 1.0] {
                    curve((s * 0.06, -0.80), (s * 0.24, -0.84), (s * 0.31, -0.62), 0.045, C.navy)
                    fill(rrect(s * 0.31 - 0.065, -0.68, 0.13, 0.20, 0.06), C.navy)
                    dot(s * 0.31, -0.58, 0.048, s < 0 ? C.sky : C.rose)
                }
                curve((0.31, -0.48), (0.28, -0.38), (0.16, -0.37), 0.022, C.navy)
                dot(0.14, -0.37, 0.032, C.rose)
            case "sugarvale-cupcake-cap":
                splitDome(C.pink, top: -0.86, half: 0.27, brow: -0.66)
                for x in [-0.20, -0.10, 0.10, 0.20] { seg((x, -0.67), (x * 0.85, -0.58), 0.030, C.tan) }
                band(0.050, C.tan, y: -0.595, lift: 0.035, half: 0.25)
                dot(0.14, -0.88, 0.055, C.rose); curve((0.14, -0.92), (0.18, -0.98), (0.24, -0.98), 0.018, C.brown)
                for (x, y, col) in [(-0.16, -0.78, C.teal), (-0.06, -0.72, C.gold), (0.08, -0.79, C.rose), (0.18, -0.72, C.sky)] { dot(x, y, 0.022, col, stroke: false) }
            case "cinder-flame-hood":
                for (x, h, col) in [(-0.22, 0.24, C.coral), (-0.11, 0.34, C.amber), (0.11, 0.34, C.coral), (0.22, 0.24, C.amber)] {
                    fill(petal(x, -0.62, x * 1.2, h, 0.085), col)
                }
                band(0.060, C.rust, y: -0.60, lift: 0.045, half: 0.26)
                dot(0, -0.615, 0.038, C.gold)
            default: break
            }
        }
    }

    private enum C {
        static func h(_ s: String) -> MolibooRGB { MolibooRGB(hex: s)! }
        static let cream = h("#FFF1D6"), white = h("#FFFFFF"), gold = h("#F2C14E")
        static let rose = h("#E4576B"), pink = h("#F6B8C4"), rust = h("#C65D3B")
        static let coral = h("#E86A4E"), amber = h("#F6B73C"), wood = h("#E8C88F")
        static let teal = h("#2E8C9E"), sky = h("#8FD0E8"), navy = h("#2C3468")
        static let denim = h("#3E62A6"), lilac = h("#C9B8FF"), silver = h("#C7CEE0")
        static let steel = h("#7E8AA8"), leaf = h("#4E9A63"), mint = h("#8FD6A4")
        static let olive = h("#7A8450"), tan = h("#D9A866"), brown = h("#8A5A36")
        static let ink2 = h("#3A3560")
    }
}
