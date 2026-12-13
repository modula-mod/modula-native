import SwiftUI

// Moliboo sprite wearables (2026-12-13). Track C's 80 painterly set items
// repainted in the sprite language of MolibooSpriteRenderer.swift: one bold
// dark outline, two flat colours per item, no gradients, no texture, no
// wallpaper, readable small. Inspiration law only; no reference character.
//
// Honesty first: 57 of Track C's 80 are in this first wave. Of the rest,
// 10 came back only as genuinely different silhouettes in the expansion
// file, 12 still collapse into a neighbour at sprite size (a third knit
// scarf, dots-that-are-embers vs dots-that-are-sparks) and live in
// `legacyIDMap`, and the half-moon reading glasses stay art-pruned.
// Pruned ids are never counted. Recolours are not items. Cosmetic only: no
// prices, stats, rarity, ownership or RNG anywhere in this file.
//
// Integrated 2026-12-13 through the renderer's own layer seam
// (MolibooSpriteLayer): aura/capes in .back, garments/satchel/neck and cape
// clasps in .body (so the real arms draw over them), feet/tail/hand props in
// .limbs, face/head in .head — all inside the one pose transform, using
// MolibooSpriteAnchors for paws and feet. The ten resident wardrobe items
// already in the app are refit here under their OWN ids (never renamed into
// a neighbour); see MolibooSpriteOutfit for the no-drop gate. This catalogue
// is renderer truth, not a shop listing: the wardrobe still offers only the
// ten resident pieces until Andrei decides how the 158 are offered, so no
// fake inventory or free-for-all is invented here.
//
// Anchors re-measured from the renderer code, design units, origin ground
// centre, y down, default steps (see SPRITE-WEARABLES.md for the table):
// body top -0.73, widest +/-0.32 at -0.34, eyes +/-0.115/-0.52, mouth
// -0.435, belly 0/-0.205 r 0.185x0.155, shoulder +/-0.27/-0.36, paw rest
// +/-0.344/-0.224 (arm circle radius 0.155 — the sprite-animation anchors
// file used 0.20, which floats props past the paw; corrected here), cub
// foot centres +/-0.17/-0.025 on the run cycle, cub tail cream tip
// 0.47/-0.45, hover 0.07 for non-cub. Face geometry in the renderer is
// fixed (it does not follow heightStep), so head/face/neck items anchor to
// the face, not the crown.

enum MolibooSpriteWearableSlot: String, CaseIterable, Sendable {
    case head, face, neck, body, satchel, back, hand, feet, tail, aura
}

struct MolibooSpriteWearable: Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var slot: MolibooSpriteWearableSlot
    var families: [String]   // family truth, enforced by the painter too
}

enum MolibooSpriteWearablesCatalogue {
    // Family truth: wisp is armless/legless with no neck or torso garment;
    // orb has fins, no paws or feet; sprite wings own the back, no feet or
    // tail; puff hovers with no feet or tail; only the cub wears boots.
    static let all = ["cub", "puff", "orb", "wisp", "sprite"]
    static let torso = ["cub", "puff", "orb", "sprite"]     // neck/body/satchel
    static let backs = ["cub", "puff", "orb"]                // not sprite/wisp
    static let hands = ["cub", "puff", "sprite"]
    static let tails = ["cub", "wisp"]

    static let items: [MolibooSpriteWearable] = [
        // Head (6) — bands and circlets sit on the forehead, crest/ears free
        .init(id: "tidepool-shell-circlet", name: "Shell and pearl circlet", slot: .head, families: all),
        .init(id: "honeycrumb-gingham-bow", name: "Gingham bow band", slot: .head, families: all),
        .init(id: "hedgerow-acorn-wreath", name: "Acorn and leaf wreath", slot: .head, families: all),
        .init(id: "prism-shard-circlet", name: "Crystal shard circlet", slot: .head, families: all),
        .init(id: "geargarden-goggles", name: "Brass goggles, pushed up", slot: .head, families: all),
        .init(id: "cinder-knit-headband", name: "Ember knit headband", slot: .head, families: all),
        // Face (4)
        .init(id: "honeycrumb-jam-cheeks", name: "Jam heart cheeks", slot: .face, families: all),
        .init(id: "duskpaper-star-freckles", name: "Gold star freckles", slot: .face, families: all),
        .init(id: "prism-spectacles", name: "Prism spectacles", slot: .face, families: all),
        .init(id: "cinder-amber-glasses", name: "Amber glasses", slot: .face, families: all),
        // Neck (7)
        .init(id: "tidepool-pearl-necklace", name: "Pearl necklace", slot: .neck, families: torso),
        .init(id: "honeycrumb-neckerchief", name: "Cream neckerchief", slot: .neck, families: torso),
        .init(id: "duskpaper-ribbon-scarf", name: "Long ribbon scarf", slot: .neck, families: torso),
        .init(id: "prism-crystal-pendant", name: "Crystal pendant", slot: .neck, families: torso),
        .init(id: "geargarden-key-lanyard", name: "Key lanyard", slot: .neck, families: torso),
        .init(id: "cinder-chunky-scarf", name: "Chunky hearth scarf", slot: .neck, families: torso),
        .init(id: "observatory-star-collar", name: "Star collar", slot: .neck, families: torso),
        // Body (4) — open panels, belly never swallowed whole
        .init(id: "tidepool-sailcloth-vest", name: "Sailcloth vest", slot: .body, families: torso),
        .init(id: "honeycrumb-apron", name: "Picnic apron", slot: .body, families: torso),
        .init(id: "geargarden-work-vest", name: "Canvas work vest", slot: .body, families: torso),
        .init(id: "cinder-quilted-capelet", name: "Quilted hearth capelet", slot: .body, families: torso),
        // Satchel (6)
        .init(id: "tidepool-chart-case", name: "Chart case", slot: .satchel, families: torso),
        .init(id: "honeycrumb-hamper", name: "Picnic hamper", slot: .satchel, families: torso),
        .init(id: "hedgerow-seed-satchel", name: "Seed satchel", slot: .satchel, families: torso),
        .init(id: "prism-specimen-pouch", name: "Specimen pouch", slot: .satchel, families: torso),
        .init(id: "cinder-cocoa-canteen", name: "Cocoa canteen", slot: .satchel, families: torso),
        .init(id: "observatory-book-satchel", name: "Book satchel", slot: .satchel, families: torso),
        // Back (6)
        .init(id: "tidepool-wave-cape", name: "Wave cape", slot: .back, families: backs),
        .init(id: "honeycrumb-quilt-cape", name: "Picnic quilt cape", slot: .back, families: backs),
        .init(id: "hedgerow-leaf-cape", name: "Leaf cape", slot: .back, families: backs),
        .init(id: "prism-shard-cloak", name: "Shard cloak", slot: .back, families: backs),
        .init(id: "geargarden-plans-backpack", name: "Plans backpack", slot: .back, families: backs),
        .init(id: "observatory-constellation-quilt", name: "Constellation quilt", slot: .back, families: backs),
        // Hand (8) — in the paw, grip redrawn over the handle
        .init(id: "tidepool-bubble-wand", name: "Bubble wand", slot: .hand, families: hands),
        .init(id: "honeycrumb-wooden-spoon", name: "Wooden spoon", slot: .hand, families: hands),
        .init(id: "duskpaper-light-wand", name: "Paper light wand", slot: .hand, families: hands),
        .init(id: "hedgerow-seedling", name: "Seedling in a pot", slot: .hand, families: hands),
        .init(id: "prism-hand-crystal", name: "Hand crystal", slot: .hand, families: hands),
        .init(id: "geargarden-pocket-watch", name: "Pocket watch", slot: .hand, families: hands),
        .init(id: "cinder-cocoa-mug", name: "Cocoa mug", slot: .hand, families: hands),
        .init(id: "observatory-little-book", name: "Little book", slot: .hand, families: hands),
        // Feet (4) — cub only, on the run cycle
        .init(id: "tidepool-rain-boots", name: "Yellow rain boots", slot: .feet, families: ["cub"]),
        .init(id: "honeycrumb-picnic-shoes", name: "Picnic shoes", slot: .feet, families: ["cub"]),
        .init(id: "duskpaper-ribbon-slippers", name: "Ribbon slippers", slot: .feet, families: ["cub"]),
        .init(id: "hedgerow-trail-boots", name: "Trail boots", slot: .feet, families: ["cub"]),
        // Tail (6) — cub tail band under the cream tip, wisp tendril charm
        .init(id: "honeycrumb-gingham-bow-tail", name: "Gingham tail bow", slot: .tail, families: tails),
        .init(id: "duskpaper-streamers", name: "Paper streamers", slot: .tail, families: tails),
        .init(id: "hedgerow-acorn-ribbon", name: "Acorn tail ribbon", slot: .tail, families: tails),
        .init(id: "prism-crystal-drop", name: "Crystal tail drop", slot: .tail, families: tails),
        .init(id: "geargarden-gear-charm", name: "Gear tail charm", slot: .tail, families: tails),
        .init(id: "observatory-moon-bell", name: "Moon tail bell", slot: .tail, families: tails),
        // Aura (6) — behind the being, face disc kept clear
        .init(id: "tidepool-bubbles", name: "Bubble aura", slot: .aura, families: all),
        .init(id: "duskpaper-floating-lights", name: "Floating paper lights", slot: .aura, families: all),
        .init(id: "hedgerow-petals", name: "Drifting petals", slot: .aura, families: all),
        .init(id: "prism-crystal-dust", name: "Crystal dust", slot: .aura, families: all),
        .init(id: "cinder-embers", name: "Rising embers", slot: .aura, families: all),
        .init(id: "observatory-pages", name: "Pages and stars", slot: .aura, families: all),
    ]

    /// Art-QA pruned 2026-12-13 (do not ship as painted, not counted,
    /// and NOT resolved to a neighbour: an equipped one makes the
    /// no-drop gate keep the rig). Paper fan read as feather spikes,
    /// paper-trim capelet as a toothed ring, half-moon glasses slipped.
    // Fan and paper capelet were redrawn as real silhouettes in the
    // expansion wave; the slipped half-moon glasses stay pruned.
    static let artPruned = ["observatory-reading-glasses"]

    /// The 12 still-pruned Track C ids and the implemented item each collapses
    /// into at sprite size. A stored pruned id resolves, never dangles.
    static let legacyIDMap: [String: String] = [
        "observatory-velvet-circlet": "cinder-knit-headband",       // plain band
        "tidepool-pearl-cheeks": "duskpaper-star-freckles",         // cheek dots
        "geargarden-tinkerer-spectacles": "prism-spectacles",       // round rims
        "hedgerow-mustard-scarf": "cinder-chunky-scarf",            // knit scarf
        "hedgerow-pocket-vest": "geargarden-work-vest",             // pocket vest
        "observatory-reading-vest": "geargarden-work-vest",         // button vest
        "prism-slate-capelet": "cinder-quilted-capelet",            // plain capelet
        "duskpaper-scroll-satchel": "hedgerow-seed-satchel",        // flap satchel
        "geargarden-work-boots": "hedgerow-trail-boots",            // laced boot
        "cinder-hearth-slippers": "duskpaper-ribbon-slippers",      // slipper
        "cinder-ember-ribbon": "hedgerow-acorn-ribbon",             // tail ribbon
        "honeycrumb-warm-motes": "cinder-embers",                   // warm dots
    ]

    static func item(id: String) -> MolibooSpriteWearable? { items.first { $0.id == id } }
    static func resolved(id: String) -> MolibooSpriteWearable? {
        item(id: id) ?? legacyIDMap[id].flatMap { item(id: $0) }
    }
    static func items(family: String) -> [MolibooSpriteWearable] {
        items.filter { $0.families.contains(family) }
    }
    /// First wave + expansion, the fitted catalogue (resident ten apart).
    static var allItems: [MolibooSpriteWearable] { items + MolibooSpriteWearableExpansion.items }
    static func allItems(family: String) -> [MolibooSpriteWearable] {
        allItems.filter { $0.families.contains(family) }
    }
}

/// The no-drop gate for a dressed DNA v2 sprite. Returns the sprite item
/// ids only when EVERY equipped piece can be drawn truthfully on this
/// family; nil otherwise, and the stage then keeps the old rig rather than
/// silently dropping an outfit. Nil cases: an unknown id, an id in the
/// wrong slot, and a family-impossible piece — notably the resident hand
/// lantern on an orb, whose sprite body has fins and no paw to hold it
/// (the rig's floating body had arms, so the rig stays honest there).
enum MolibooSpriteOutfit {
    /// The ten resident wardrobe items, refit under their own ids.
    /// Families are sprite truth, which is narrower than the rig table
    /// where the bodies differ (orb lantern, above).
    static let resident: [String: MolibooSpriteWearable] = {
        let c = MolibooSpriteWearablesCatalogue.self
        let rows: [MolibooSpriteWearable] = [
            .init(id: "mosslight-flower-crown", name: "Mosslight flower crown", slot: .head, families: c.all),
            .init(id: "lantern-moon-circlet", name: "Lantern moon circlet", slot: .head, families: c.all),
            .init(id: "round-brass-glasses", name: "Round brass glasses", slot: .face, families: c.all),
            .init(id: "teal-explorer-scarf", name: "Teal explorer scarf", slot: .neck, families: c.torso),
            .init(id: "compass-satchel", name: "Compass satchel", slot: .satchel, families: c.torso),
            .init(id: "starlight-cape", name: "Starlight cape", slot: .back, families: c.backs),
            .init(id: "cream-capelet", name: "Cream capelet", slot: .body, families: c.torso),
            .init(id: "warm-hand-lantern", name: "Warm hand lantern", slot: .hand, families: c.hands),
            .init(id: "cub-explorer-boots", name: "Cub explorer boots", slot: .feet, families: ["cub"]),
            .init(id: "firefly-aura", name: "Firefly aura", slot: .aura, families: c.all),
        ]
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
    }()

    static func wearable(id: String) -> MolibooSpriteWearable? {
        resident[id] ?? MolibooSpriteWearableExpansion.item(id: id)
            ?? MolibooSpriteWearablesCatalogue.resolved(id: id)
    }

    /// Bare resolves to []. Any piece that cannot be drawn makes the
    /// whole outfit nil — partial outfits are never shown as the outfit.
    static func resolve(_ outfit: ResidentOutfit, family: String) -> [String]? {
        var ids: [String] = []
        for (slot, id) in outfit.items {
            guard let item = wearable(id: id),
                  item.slot.rawValue == slot.rawValue,
                  item.families.contains(family) else { return nil }
            ids.append(item.id)
        }
        return ids.sorted()
    }
}

enum MolibooSpriteWearablePainter {

    /// Exclusive painter routing: expansion ids are painted only by
    /// MolibooSpriteWearableExpansion (which filters to its own items),
    /// never also by a first-wave case. The restored paper fan was
    /// double-painted with its old pruned feather-petal art before this
    /// partition; a stale case here can no longer reach an expansion id.
    static func firstWaveItems(_ worn: [MolibooSpriteWearable]) -> [MolibooSpriteWearable] {
        let expansion = Set(MolibooSpriteWearableExpansion.items.map(\.id))
        return worn.filter { !expansion.contains($0.id) }
    }

    /// One being, one pose transform: the renderer's layer seam draws
    /// aura/capes behind, garments before the real arms, limb props with
    /// the limbs and head/face last. The painter still refuses unknown,
    /// duplicate-slot and family-impossible ids as a second fence, but
    /// callers that must not drop an outfit gate on MolibooSpriteOutfit
    /// first — this filter is defence, never the product decision.
    /// Detail floor: at list size an aura and a tail charm turn a
    /// dressed being into a knot, so they rest; head, face and clothes
    /// stay, because that is who they are today. The outfit itself is
    /// untouched — open them and everything is there.
    static func paintedItems(itemIDs: [String], family: String, u: Double) -> [MolibooSpriteWearable] {
        var seen = Set<MolibooSpriteWearableSlot>()
        return itemIDs.compactMap { MolibooSpriteOutfit.wearable(id: $0) }
            .filter { $0.families.contains(family) && seen.insert($0.slot).inserted
                && (u >= 44 || ![.aura, .tail].contains($0.slot)) }
    }

    static func drawDressed(_ look: MolibooSpriteLook, pose: MolibooSpritePose,
                            itemIDs: [String], u: Double, in ctx: GraphicsContext) {
        let worn = paintedItems(itemIDs: itemIDs, family: look.family, u: u)
        let firstWave = firstWaveItems(worn)
        MolibooSpritePainter.draw(look, pose: pose, u: u, in: ctx) { layer, anchors, u, c in
            let w = W(u: u, look: look, pose: pose, anchors: anchors, c: c)
            func ids(_ slots: [MolibooSpriteWearableSlot]) -> [MolibooSpriteWearable] {
                slots.flatMap { slot in firstWave.filter { $0.slot == slot } }
            }
            switch layer {
            case .back:
                ids([.aura, .back]).forEach { w.behind($0.id) }
                // The teal scarf's tail hangs behind, its wrap in .body.
                if firstWave.contains(where: { $0.id == "teal-explorer-scarf" }) {
                    w.curve((0.20, -0.38), (0.36, -0.26), (0.33, -0.08), 0.10, W.tealDark)
                }
            case .body:
                // Cape clasp / backpack straps, then garment, satchel, neck.
                ids([.back, .body, .satchel]).forEach { w.front($0.id) }
                let neck = w.shifted(y: look.faceOffset * 0.5)
                ids([.neck]).forEach { neck.front($0.id) }
            case .limbs:
                ids([.feet, .tail, .hand]).forEach { w.front($0.id) }
            case .head:
                // Face pieces follow the DNA face offset exactly; head
                // bands follow it halfway and ease down on a short body
                // so they never float above a low crown.
                let face = w.shifted(y: look.faceOffset)
                ids([.face]).forEach { face.front($0.id) }
                let ease = max(0, 0.68 - look.bodyHeight) * 0.5 + look.faceOffset * 0.5
                let head = w.shifted(y: ease)
                ids([.head]).forEach { head.front($0.id) }
            }
            MolibooSpriteWearableExpansion.draw(
                layer: layer, itemIDs: worn.map(\.id), look: look, pose: pose,
                anchors: anchors, u: u, in: c)
        }
    }

    private struct W {
        var u: Double; var look: MolibooSpriteLook; var pose: MolibooSpritePose
        var anchors: [String: MolibooSpriteAnchor] = [:]
        var c: GraphicsContext
        static var tealDark: MolibooRGB { C.teal }
        /// Draw with the whole piece eased vertically (face/head fit).
        func shifted(y: Double) -> W {
            var copy = self
            copy.c.translateBy(x: 0, y: CGFloat(y * u))
            return copy
        }
        var ink: Color { look.outline.color }
        var line: Double { max(1.7, u * 0.027) }
        var bw: Double { look.bodyWidth }
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * u, y: y * u) }

        // Anchors, copied from the renderer's own maths (see file header).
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

        // MARK: primitives — flat fill, one bold outline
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
        /// Thick round-cap curve, dark then colour — the renderer's limb trick.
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
        func star(_ cx: Double, _ cy: Double, _ r: Double, _ color: MolibooRGB, stroke: Bool = true) {
            var pts: [(Double, Double)] = []
            for i in 0..<10 {
                let a = -Double.pi / 2 + Double(i) * .pi / 5, d = i % 2 == 0 ? r : r * 0.45
                pts.append((cx + d * cos(a), cy + d * sin(a)))
            }
            fill(poly(pts), color, stroke: stroke)
        }
        func heart(_ cx: Double, _ cy: Double, _ s: Double, _ color: MolibooRGB) {
            var p = Path(); p.move(to: pt(cx, cy + s))
            p.addCurve(to: pt(cx - s, cy - s * 0.3), control1: pt(cx - s * 0.9, cy + s * 0.3),
                       control2: pt(cx - s, cy - s * 0.9))
            p.addQuadCurve(to: pt(cx, cy - s * 0.25), control: pt(cx - s * 0.45, cy - s * 0.95))
            p.addQuadCurve(to: pt(cx + s, cy - s * 0.3), control: pt(cx + s * 0.45, cy - s * 0.95))
            p.addCurve(to: pt(cx, cy + s), control1: pt(cx + s, cy - s * 0.9),
                       control2: pt(cx + s * 0.9, cy + s * 0.3))
            p.closeSubpath(); fill(p, color, stroke: false)
        }
        func crystal(_ cx: Double, _ cy: Double, _ h: Double, _ color: MolibooRGB, _ pale: MolibooRGB) {
            let w = h * 0.34
            fill(poly([(cx, cy - h / 2), (cx + w, cy - h * 0.12), (cx + w * 0.7, cy + h / 2),
                       (cx - w * 0.7, cy + h / 2), (cx - w, cy - h * 0.12)]), color)
            fill(poly([(cx, cy - h / 2), (cx + w, cy - h * 0.12), (cx, cy + h * 0.1)]), pale, stroke: false)
            inkLine((cx - w, cy - h * 0.12), (cx + w, cy - h * 0.12), 0.6)
        }
        func bow(_ cx: Double, _ cy: Double, _ s: Double, _ color: MolibooRGB, _ pale: MolibooRGB) {
            for d in [-1.0, 1.0] {
                fill(ellipse(cx + d * s * 0.85, cy, s * 0.85, s * 0.55, rot: d * -0.35), color)
                dot(cx + d * s * 0.95, cy - s * 0.1, s * 0.16, pale, stroke: false)
            }
            dot(cx, cy, s * 0.42, pale)
        }
        func band(_ width: Double, _ color: MolibooRGB, y: Double = -0.59, lift: Double = 0.08) {
            curve((-0.255, y), (0, y - lift * 2), (0.255, y), width, color)
        }
        func grip() { let p = paw(1); dot(p.0, p.1, 0.052, look.body) }

        // MARK: behind — aura, capes, backpack
        func behind(_ id: String) {
            switch id {
            case "tidepool-bubbles":
                for (x, y, r) in [(-0.48, -0.62, 0.075), (-0.56, -0.34, 0.05), (0.50, -0.70, 0.06),
                                  (0.58, -0.40, 0.085), (-0.42, -0.10, 0.045), (0.44, -0.08, 0.05)] {
                    c.fill(ellipse(x, y, r, r), with: .color(C.sky.color.opacity(0.60)))
                    c.stroke(ellipse(x, y, r, r), with: .color(ink), style: StrokeStyle(lineWidth: line * 0.8))
                    dot(x - r * 0.35, y - r * 0.35, r * 0.22, C.white, stroke: false)
                }
            case "duskpaper-floating-lights":
                for (x, y, col) in [(-0.50, -0.66, C.amber), (0.52, -0.74, C.rose),
                                    (-0.58, -0.30, C.rose), (0.58, -0.34, C.amber)] {
                    fill(ellipse(x, y, 0.075, 0.095), col)
                    fill(rrect(x - 0.035, y - 0.125, 0.07, 0.035, 0.01), C.ink2)
                    inkLine((x, y + 0.095), (x, y + 0.16), 0.7); dot(x, y + 0.18, 0.02, C.gold)
                }
            case "hedgerow-petals":
                for (x, y, a) in [(-0.50, -0.68, 0.7), (0.48, -0.78, -0.5), (-0.58, -0.36, 1.8),
                                  (0.60, -0.42, 2.4), (-0.44, -0.08, 0.2), (0.50, -0.12, 1.2)] {
                    fill(petal(x, y, a, 0.17, 0.065), C.pink)
                }
            case "prism-crystal-dust":
                for (x, y, h) in [(-0.50, -0.66, 0.16), (0.52, -0.72, 0.20), (-0.58, -0.30, 0.12),
                                  (0.60, -0.36, 0.13), (0.44, -0.06, 0.10)] {
                    crystal(x, y, h, C.violet, C.lilac)
                }
            case "cinder-embers":
                for (x, y, r, col) in [(-0.46, -0.16, 0.045, C.ember), (0.48, -0.22, 0.055, C.amber),
                                       (-0.54, -0.44, 0.038, C.amber), (0.56, -0.52, 0.042, C.ember),
                                       (-0.42, -0.72, 0.03, C.ember), (0.44, -0.80, 0.032, C.amber)] {
                    fill(petal(x, y + r, 0.2, r * 4.6, r * 1.5), col)
                }
            case "observatory-pages":
                for (x, y, a) in [(-0.52, -0.62, -0.3), (0.54, -0.70, 0.35), (-0.56, -0.26, 0.2)] {
                    var p = Path()
                    let cs = cos(a), sn = sin(a)
                    func q(_ dx: Double, _ dy: Double) -> (Double, Double) {
                        (x + dx * cs - dy * sn, y + dx * sn + dy * cs)
                    }
                    p = poly([q(-0.07, -0.09), q(0.07, -0.09), q(0.07, 0.09), q(-0.07, 0.09)])
                    fill(p, C.cream)
                    inkLine(q(-0.045, -0.03), q(0.045, -0.03), 0.55)
                    inkLine(q(-0.045, 0.02), q(0.045, 0.02), 0.55)
                }
                star(0.58, -0.34, 0.06, C.gold); star(-0.44, -0.86, 0.05, C.gold)
                star(0.46, -0.08, 0.045, C.gold)
            case "geargarden-plans-backpack":
                fill(rrect(-0.47, -0.56, 0.94, 0.50, 0.10), C.olive)
                fill(rrect(-0.47, -0.56, 0.94, 0.16, 0.07), C.tan)          // lid
                curve((-0.38, -0.60), (0, -0.70), (0.38, -0.60), 0.085, C.cream) // bedroll
                for s in [-1.0, 1.0] { seg((s * 0.18, -0.62), (s * 0.18, -0.52), 0.025, C.brown) }
                dot(-0.43, -0.20, 0.05, C.gold)                              // canteen peep
            case "firefly-aura":
                for (x, y, r) in [(-0.50, -0.66, 0.040), (0.52, -0.74, 0.034),
                                  (-0.58, -0.32, 0.032), (0.59, -0.36, 0.042),
                                  (-0.44, -0.08, 0.030), (0.46, -0.06, 0.032)] {
                    c.fill(ellipse(x, y, r * 2.1, r * 2.1),
                           with: .color(C.amber.color.opacity(0.28)))
                    dot(x, y, r, C.gold)
                }
                star(-0.42, -0.86, 0.045, C.gold, stroke: false)
                star(0.44, -0.88, 0.038, C.gold, stroke: false)
            case "tidepool-wave-cape", "honeycrumb-quilt-cape", "hedgerow-leaf-cape",
                 "prism-shard-cloak", "observatory-constellation-quilt", "starlight-cape":
                cape(id)
            default: break
            }
        }
        func cape(_ id: String) {
            let base: MolibooRGB = ["tidepool-wave-cape": C.teal, "honeycrumb-quilt-cape": C.rose,
                                    "hedgerow-leaf-cape": C.leaf, "prism-shard-cloak": C.slate,
                                    "observatory-constellation-quilt": C.navy,
                                    "starlight-cape": C.navy][id] ?? C.teal
            // Front-on a cape is two drapes falling beside the body from
            // the shoulders, hem above the feet — never a mat on the
            // floor (art QA, 2026-12-13). Motion trailing is the pose
            // transform's tilt; a separate trail needs sheeting first.
            for s in [-1.0, 1.0] {
                // Rendered 2026-12-13: narrower drapes hid behind the
                // body and tail and read as a side pouch, so the drape
                // clears the silhouette and falls to just above the feet.
                var p = Path(); p.move(to: pt(s * 0.16, -0.47))
                p.addCurve(to: pt(s * 0.60, -0.32), control1: pt(s * 0.38, -0.50),
                           control2: pt(s * 0.58, -0.45))
                p.addCurve(to: pt(s * 0.58, -0.07), control1: pt(s * 0.62, -0.22),
                           control2: pt(s * 0.62, -0.14))
                p.addQuadCurve(to: pt(s * 0.32, -0.10), control: pt(s * 0.46, -0.03))
                p.addCurve(to: pt(s * 0.16, -0.47), control1: pt(s * 0.28, -0.26),
                           control2: pt(s * 0.20, -0.39))
                p.closeSubpath(); fill(p, base)
                switch id {   // one motif per drape, where it actually shows
                case "tidepool-wave-cape":
                    curve((s * 0.42, -0.20), (s * 0.50, -0.28), (s * 0.58, -0.20), 0.028, C.cream)
                case "honeycrumb-quilt-cape":
                    fill(rrect(s * 0.58 - (s < 0 ? 0 : 0.13), -0.34, 0.13, 0.13, 0.02), C.cream)
                    fill(rrect(s * 0.58 - (s < 0 ? 0 : 0.13), -0.20, 0.13, 0.10, 0.02), C.gold)
                case "hedgerow-leaf-cape":
                    fill(petal(s * 0.49, -0.11, s * 0.4, 0.22, 0.075), C.mint)
                case "prism-shard-cloak":
                    crystal(s * 0.51, -0.24, 0.17, C.violet, C.lilac)
                default:
                    star(s * 0.52, -0.34, 0.055, C.gold, stroke: false)
                    star(s * 0.47, -0.16, 0.042, C.gold, stroke: false)
                }
            }
        }
        // MARK: front
        func front(_ id: String) {
            switch id {
            // Back items' front half: clasp or straps, nothing over the face
            case "geargarden-plans-backpack":
                for s in [-1.0, 1.0] {
                    curve((s * 0.17, -0.42), (s * 0.24, -0.28), (s * 0.20, -0.12), 0.055, C.brown)
                    dot(s * 0.215, -0.24, 0.028, C.gold)
                }
            case "tidepool-wave-cape", "honeycrumb-quilt-cape", "hedgerow-leaf-cape",
                 "prism-shard-cloak", "observatory-constellation-quilt", "starlight-cape":
                curve((-0.20, -0.38), (0, -0.32), (0.20, -0.38), 0.028, C.brown)
                dot(0, -0.348, 0.042, C.gold)
            // Body
            case "tidepool-sailcloth-vest", "geargarden-work-vest": vest(id)
            case "honeycrumb-apron":
                for s in [-1.0, 1.0] { seg((s * 0.10, -0.42), (s * 0.13, -0.33), 0.028, C.rose) }
                var p = Path(); p.move(to: pt(-0.155, -0.355)); p.addLine(to: pt(0.155, -0.355))
                p.addCurve(to: pt(0.21, -0.07), control1: pt(0.19, -0.22), control2: pt(0.21, -0.15))
                p.addQuadCurve(to: pt(-0.21, -0.07), control: pt(0, -0.02))
                p.addCurve(to: pt(-0.155, -0.355), control1: pt(-0.21, -0.15), control2: pt(-0.19, -0.22))
                p.closeSubpath(); fill(p, C.pink)
                curve((-0.15, -0.27), (0, -0.245), (0.15, -0.27), 0.035, C.rose)
                fill(rrect(-0.075, -0.19, 0.15, 0.10, 0.025), C.pink)
                heart(0, -0.145, 0.032, C.rose)
            case "cinder-quilted-capelet", "cream-capelet":
                // Open front, below the mouth, hem above the belly centre,
                // arms draw over it in the .body seam (art QA: the old
                // closed ring read as a beard and deleted the face).
                let cream = id == "cream-capelet"
                for s in [-1.0, 1.0] {
                    var p = Path(); p.move(to: pt(s * 0.07, -0.355))
                    p.addCurve(to: pt(s * 0.37, -0.27), control1: pt(s * 0.26, -0.37),
                               control2: pt(s * 0.36, -0.34))
                    p.addQuadCurve(to: pt(s * 0.15, -0.175), control: pt(s * 0.30, -0.16))
                    p.addCurve(to: pt(s * 0.07, -0.355), control1: pt(s * 0.10, -0.26),
                               control2: pt(s * 0.08, -0.30))
                    p.closeSubpath(); fill(p, cream ? C.cream : C.rust)
                    if cream {
                        for d in [0.18, 0.27, 0.35] { dot(s * d, -0.185 - (d - 0.18) * 0.25, 0.038, C.cream) }
                    } else {
                        curve((s * 0.12, -0.33), (s * 0.24, -0.30), (s * 0.30, -0.21), 0.014, C.cream)
                    }
                }
                dot(0, -0.335, 0.038, C.gold)
            // Satchel — strap from the right shoulder, container at the left hip
            case "tidepool-chart-case", "honeycrumb-hamper", "hedgerow-seed-satchel",
                 "prism-specimen-pouch", "cinder-cocoa-canteen", "observatory-book-satchel",
                 "compass-satchel":
                satchel(id)
            // Neck
            case "tidepool-pearl-necklace":
                for i in 0...8 {
                    let t = Double(i) / 8, a = .pi * (0.12 + 0.76 * t)
                    dot(cos(a) * 0.20, -0.385 + sin(a) * 0.080, 0.030, C.white)
                }
                dot(0, -0.275, 0.042, C.pink)
            case "honeycrumb-neckerchief":
                curve((-0.22, -0.375), (0, -0.32), (0.22, -0.375), 0.05, C.cream)
                fill(poly([(-0.13, -0.36), (0.13, -0.36), (0, -0.19)]), C.cream)
                dot(0, -0.36, 0.045, C.rose); dot(0, -0.27, 0.022, C.rose, stroke: false)
            case "duskpaper-ribbon-scarf":
                curve((0.16, -0.38), (0.30, -0.26), (0.26, -0.06), 0.07, C.rose)
                curve((0.10, -0.38), (0.20, -0.28), (0.15, -0.12), 0.06, C.pink)
                curve((-0.24, -0.375), (0, -0.30), (0.24, -0.375), 0.065, C.rose)
                dot(0.17, -0.355, 0.05, C.pink)
            case "prism-crystal-pendant":
                seg((-0.19, -0.385), (0, -0.315), 0.016, C.gold)
                seg((0.19, -0.385), (0, -0.315), 0.016, C.gold)
                crystal(0, -0.25, 0.17, C.violet, C.lilac)
            case "geargarden-key-lanyard":
                seg((-0.18, -0.385), (0, -0.32), 0.024, C.rose)
                seg((0.18, -0.385), (0, -0.32), 0.024, C.rose)
                dot(0, -0.295, 0.070, C.gold); dot(0, -0.295, 0.036, C.cream)
                seg((0, -0.23), (0, -0.09), 0.042, C.gold)
                seg((0, -0.135), (0.085, -0.135), 0.034, C.gold)
                seg((0, -0.085), (0.070, -0.085), 0.034, C.gold)
            case "cinder-chunky-scarf":
                curve((0.16, -0.34), (0.27, -0.22), (0.24, -0.09), 0.085, C.mustard)
                for x in [0.20, 0.24, 0.28] { seg((x, -0.075), (x, -0.03), 0.016, C.rust) }
                // Below the mouth (-0.435) with body colour showing.
                curve((-0.25, -0.345), (0, -0.265), (0.25, -0.345), 0.075, C.mustard)
                for x in [-0.16, -0.05, 0.06, 0.17] {
                    inkLine((x, -0.375 + abs(x) * 0.12), (x + 0.02, -0.305 + abs(x) * 0.12), 0.6)
                }
            case "observatory-star-collar":
                curve((-0.22, -0.35), (0, -0.295), (0.22, -0.35), 0.045, C.navy)
                for x in [-0.14, 0.14] { dot(x, -0.332, 0.016, C.gold, stroke: false) }
                star(0, -0.255, 0.065, C.gold)
            case "teal-explorer-scarf":
                curve((-0.25, -0.345), (0, -0.265), (0.25, -0.345), 0.075, C.teal)
                curve((0.10, -0.36), (0.17, -0.27), (0.14, -0.17), 0.085, C.teal)
                for x in [0.10, 0.14, 0.18] { seg((x, -0.155), (x, -0.11), 0.016, C.gold) }
                for x in [-0.16, -0.05, 0.06] {
                    inkLine((x, -0.375 + abs(x) * 0.12), (x + 0.02, -0.31 + abs(x) * 0.12), 0.6)
                }
            // Feet
            case "tidepool-rain-boots", "honeycrumb-picnic-shoes",
                 "duskpaper-ribbon-slippers", "hedgerow-trail-boots", "cub-explorer-boots":
                footwear(id)
            // Tail
            case "honeycrumb-gingham-bow-tail":
                let t = tailBand; bow(t.0, t.1, 0.085, C.rose, C.cream)
            case "duskpaper-streamers":
                let t = tailBand
                for (d, col) in [(-0.10, C.rose), (0.0, C.gold), (0.10, C.teal)] {
                    curve(t, (t.0 + d * 1.4, t.1 + 0.09), (t.0 + d, t.1 + 0.15), 0.045, col)
                }
                dot(t.0, t.1, 0.045, C.cream)
            case "hedgerow-acorn-ribbon":
                let t = tailBand
                curve((t.0 - 0.07, t.1 - 0.02), (t.0, t.1 + 0.03), (t.0 + 0.07, t.1 - 0.02), 0.05, C.leaf)
                fill(ellipse(t.0 + 0.03, t.1 + 0.10, 0.055, 0.075), C.tan)
                fill(ellipse(t.0 + 0.03, t.1 + 0.045, 0.062, 0.035), C.brown)
            case "prism-crystal-drop":
                let t = tailBand
                seg(t, (t.0, t.1 + 0.07), 0.018, C.gold)
                crystal(t.0, t.1 + 0.15, 0.16, C.violet, C.lilac)
            case "geargarden-gear-charm":
                let t = tailBand
                seg(t, (t.0, t.1 + 0.05), 0.018, C.brown)
                for i in 0..<8 {
                    let a = Double(i) * .pi / 4
                    dot(t.0 + cos(a) * 0.075, t.1 + 0.13 + sin(a) * 0.075, 0.032, C.gold)
                }
                dot(t.0, t.1 + 0.13, 0.075, C.gold); dot(t.0, t.1 + 0.13, 0.032, C.cream)
            case "observatory-moon-bell":
                let t = tailBand
                curve((t.0 - 0.07, t.1 - 0.02), (t.0, t.1 + 0.03), (t.0 + 0.07, t.1 - 0.02), 0.05, C.navy)
                dot(t.0, t.1 + 0.12, 0.090, C.gold)
                dot(t.0 + 0.030, t.1 + 0.105, 0.052, C.navy, stroke: false)
                dot(t.0, t.1 + 0.215, 0.024, C.brown)
            // Hand
            case "tidepool-bubble-wand", "honeycrumb-wooden-spoon", "duskpaper-light-wand",
                 "hedgerow-seedling", "prism-hand-crystal", "geargarden-pocket-watch",
                 "cinder-cocoa-mug", "observatory-little-book", "warm-hand-lantern":
                hand(id)
            // Face
            case "honeycrumb-jam-cheeks":
                for s in [-1.0, 1.0] { heart(s * 0.205, -0.445, 0.068, C.rose) }
            case "duskpaper-star-freckles":
                // Gold vanishes on honey: dark stars on light bodies.
                let col = look.body.luminance > 0.42 ? C.navy : C.gold
                for s in [-1.0, 1.0] {
                    star(s * 0.20, -0.455, 0.072, col, stroke: false)
                    star(s * 0.26, -0.50, 0.032, col, stroke: false)
                    dot(s * 0.15, -0.42, 0.016, col, stroke: false)
                }
            case "prism-spectacles", "cinder-amber-glasses", "observatory-reading-glasses",
                 "round-brass-glasses":
                glasses(id)
            // Head
            default: head(id)
            }
        }

        func vest(_ id: String) {
            let sail = id.hasPrefix("tide")
            for s in [-1.0, 1.0] {
                var p = Path(); p.move(to: pt(s * 0.10, -0.385))
                p.addCurve(to: pt(s * 0.315, -0.34), control1: pt(s * 0.24, -0.405), control2: pt(s * 0.31, -0.385))
                p.addCurve(to: pt(s * 0.27, -0.075), control1: pt(s * 0.325, -0.20), control2: pt(s * 0.30, -0.12))
                p.addLine(to: pt(s * 0.155, -0.095))
                p.addCurve(to: pt(s * 0.10, -0.385), control1: pt(s * 0.17, -0.24), control2: pt(s * 0.13, -0.32))
                p.closeSubpath(); fill(p, sail ? C.sky : C.olive)
                if sail {
                    curve((s * 0.115, -0.38), (s * 0.15, -0.25), (s * 0.17, -0.10), 0.035, C.navy)
                    dot(s * 0.145, -0.24, 0.024, C.gold); dot(s * 0.155, -0.16, 0.024, C.gold)
                } else {
                    fill(rrect(s * 0.29 - (s < 0 ? 0 : 0.115), -0.22, 0.115, 0.10, 0.02), C.tan)
                    seg((s * 0.24, -0.30), (s * 0.24, -0.22), 0.028, C.gold)  // tool peep
                }
            }
            if sail {   // sailor knot
                fill(poly([(-0.05, -0.375), (0.05, -0.375), (0.018, -0.285), (-0.018, -0.285)]), C.rose)
            }
        }
        func satchel(_ id: String) {
            // Rendered 2026-12-13: the strap ended at the far paw and
            // read as a held stick, with the bag behind the near arm.
            // It now ends at the shoulder and the bag clears the arm.
            curve((0.19, -0.40), (-0.02, -0.30), (-0.38, -0.22), 0.015, C.brown)
            let x = -0.44, y = -0.15
            switch id {
            case "tidepool-chart-case":   // slung tube, cap and chart peep
                seg((x - 0.06, y + 0.13), (x + 0.10, y - 0.16), 0.13, C.teal)
                seg((x + 0.065, y - 0.095), (x + 0.10, y - 0.16), 0.135, C.gold)
                dot(x - 0.06, y + 0.13, 0.045, C.cream)
            case "honeycrumb-hamper":
                fill(poly([(x - 0.13, y - 0.05), (x + 0.13, y - 0.05),
                           (x + 0.10, y + 0.13), (x - 0.10, y + 0.13)]), C.tan)
                fill(ellipse(x, y - 0.07, 0.14, 0.055), C.brown)
                curve((x - 0.10, y - 0.06), (x, y - 0.24), (x + 0.10, y - 0.06), 0.028, C.brown)
                for d in [-0.06, 0.0, 0.06] { inkLine((x + d, y - 0.02), (x + d * 0.8, y + 0.12), 0.55) }
                dot(x + 0.07, y - 0.12, 0.04, C.rose)   // jam jar peep
            case "prism-specimen-pouch":
                fill(ellipse(x, y + 0.03, 0.125, 0.13), C.violet)
                curve((x - 0.07, y - 0.08), (x, y - 0.045), (x + 0.07, y - 0.08), 0.035, C.gold)
                crystal(x, y + 0.04, 0.13, C.lilac, C.cream)
            case "cinder-cocoa-canteen":
                fill(ellipse(x, y + 0.02, 0.115, 0.135), C.rust)
                fill(rrect(x - 0.04, y - 0.16, 0.08, 0.055, 0.015), C.gold)
                curve((x - 0.115, y + 0.02), (x, y + 0.06), (x + 0.115, y + 0.02), 0.04, C.cream)
                heart(x, y + 0.03, 0.035, C.rose)
            case "observatory-book-satchel":
                fill(rrect(x - 0.125, y - 0.08, 0.25, 0.22, 0.035), C.navy)
                fill(rrect(x - 0.07, y - 0.17, 0.14, 0.12, 0.015), C.rose)   // book peep
                fill(rrect(x - 0.125, y - 0.08, 0.25, 0.10, 0.035), C.slate)
                star(x, y + 0.06, 0.05, C.gold, stroke: false)
            case "compass-satchel":
                fill(rrect(x - 0.13, y - 0.07, 0.26, 0.21, 0.04), C.brown)
                fill(rrect(x - 0.13, y - 0.07, 0.26, 0.10, 0.04), C.tan)
                dot(x, y + 0.045, 0.062, C.gold); dot(x, y + 0.045, 0.046, C.cream)
                star(x, y + 0.045, 0.040, C.teal, stroke: false)
                dot(x, y + 0.045, 0.012, C.rose, stroke: false)
            default:   // seed satchel: flap, clasp, sprout
                fill(rrect(x - 0.13, y - 0.07, 0.26, 0.21, 0.04), C.leaf)
                var p = Path(); p.move(to: pt(x - 0.13, y - 0.07)); p.addLine(to: pt(x + 0.13, y - 0.07))
                p.addQuadCurve(to: pt(x - 0.13, y - 0.07), control: pt(x, y + 0.10))
                p.closeSubpath(); fill(p, C.mint)
                dot(x, y + 0.015, 0.035, C.tan)
                fill(petal(x + 0.06, y - 0.08, 0.6, 0.11, 0.04), C.mint)
            }
        }
        func footwear(_ id: String) {
            for s in [-1.0, 1.0] {
                let f = foot(s), x = f.0, y = f.1
                switch id {
                case "tidepool-rain-boots":
                    fill(rrect(x - 0.075, y - 0.16, 0.15, 0.17, 0.035), C.gold)
                    fill(ellipse(x + s * 0.015, y, 0.105, 0.06, rot: s * 0.08), C.gold)
                    curve((x - 0.075, y - 0.165), (x, y - 0.145), (x + 0.075, y - 0.165), 0.03, C.rust)
                case "hedgerow-trail-boots", "cub-explorer-boots":
                    fill(rrect(x - 0.08, y - 0.13, 0.16, 0.12, 0.035), C.brown)
                    fill(ellipse(x + s * 0.015, y, 0.11, 0.062, rot: s * 0.08), C.brown)
                    for d in [-0.10, -0.065] { inkLine((x - 0.045, y + d), (x + 0.045, y + d + 0.018), 0.7) }
                    curve((x - 0.10, y + 0.045), (x, y + 0.065), (x + 0.11, y + 0.045), 0.035, C.ink2)
                case "duskpaper-ribbon-slippers":
                    fill(ellipse(x + s * 0.015, y + 0.005, 0.105, 0.058, rot: s * 0.08), C.pink)
                    bow(x + s * 0.05, y - 0.055, 0.05, C.rose, C.cream)
                default:   // picnic shoes: red, cream toe
                    fill(ellipse(x + s * 0.015, y, 0.108, 0.062, rot: s * 0.08), C.rose)
                    fill(ellipse(x + s * 0.085, y + 0.012, 0.045, 0.045), C.cream)
                    seg((x - 0.03, y - 0.045), (x + 0.03, y - 0.045), 0.025, C.cream)
                }
            }
        }
        func hand(_ id: String) {
            let p = paw(1), x = p.0 + 0.04, y = p.1 + 0.02
            switch id {
            case "tidepool-bubble-wand":
                seg((x - 0.02, y + 0.05), (x + 0.13, y - 0.16), 0.032, C.teal)
                c.stroke(ellipse(x + 0.19, y - 0.25, 0.085, 0.085), with: .color(ink),
                         style: StrokeStyle(lineWidth: line * 1.6))
                c.fill(ellipse(x + 0.19, y - 0.25, 0.085, 0.085), with: .color(C.sky.color.opacity(0.30)))
                dot(x + 0.30, y - 0.42, 0.045, C.sky); dot(x + 0.10, y - 0.46, 0.032, C.sky)
            case "honeycrumb-wooden-spoon":
                seg((x - 0.02, y + 0.07), (x + 0.10, y - 0.14), 0.038, C.tan)
                fill(ellipse(x + 0.15, y - 0.22, 0.075, 0.105, rot: 0.5), C.tan)
                fill(ellipse(x + 0.15, y - 0.22, 0.045, 0.075, rot: 0.5), C.brown, stroke: false)
            case "duskpaper-light-wand":
                seg((x - 0.02, y + 0.05), (x + 0.12, y - 0.13), 0.030, C.brown)
                fill(ellipse(x + 0.17, y - 0.24, 0.095, 0.115), C.amber)
                fill(rrect(x + 0.125, y - 0.385, 0.09, 0.04, 0.01), C.ink2)
                inkLine((x + 0.17, y - 0.13), (x + 0.17, y - 0.06), 0.7)
                dot(x + 0.17, y - 0.04, 0.025, C.rose)
                star(x + 0.17, y - 0.24, 0.045, C.cream, stroke: false)
            case "hedgerow-seedling":
                fill(poly([(x + 0.02, y - 0.06), (x + 0.22, y - 0.06),
                           (x + 0.19, y + 0.09), (x + 0.05, y + 0.09)]), C.rust)
                fill(rrect(x, y - 0.10, 0.24, 0.055, 0.015), C.brown)
                seg((x + 0.12, y - 0.09), (x + 0.12, y - 0.20), 0.026, C.leaf)
                for s in [-1.0, 1.0] { fill(petal(x + 0.12, y - 0.18, s * 0.9, 0.13, 0.05), C.mint) }
            case "prism-hand-crystal":
                crystal(x + 0.08, y - 0.12, 0.30, C.violet, C.lilac)
                star(x + 0.22, y - 0.30, 0.035, C.gold, stroke: false)
            case "geargarden-pocket-watch":
                curve(p, (x + 0.10, y - 0.04), (x + 0.13, y - 0.01), 0.016, C.gold)
                dot(x + 0.14, y + 0.09, 0.105, C.gold)
                dot(x + 0.14, y + 0.09, 0.082, C.cream)
                inkLine((x + 0.14, y + 0.09), (x + 0.14, y + 0.03), 0.9)
                inkLine((x + 0.14, y + 0.09), (x + 0.19, y + 0.12), 0.9)
                dot(x + 0.14, y - 0.035, 0.032, C.gold)
            case "cinder-cocoa-mug":
                curve((x + 0.20, y - 0.08), (x + 0.30, y - 0.02), (x + 0.20, y + 0.05), 0.032, C.rose)
                fill(rrect(x + 0.02, y - 0.11, 0.19, 0.20, 0.035), C.rose)
                fill(ellipse(x + 0.115, y - 0.11, 0.095, 0.032), C.brown)
                dot(x + 0.08, y - 0.13, 0.035, C.cream); dot(x + 0.15, y - 0.14, 0.030, C.cream)
                heart(x + 0.115, y - 0.005, 0.04, C.cream)
            case "warm-hand-lantern":
                curve(p, (x + 0.10, y - 0.10), (x + 0.16, y - 0.06), 0.018, C.brown)
                fill(rrect(x + 0.075, y - 0.06, 0.17, 0.24, 0.035), C.gold)
                fill(rrect(x + 0.10, y - 0.025, 0.12, 0.17, 0.025), C.cream)
                fill(petal(x + 0.16, y + 0.12, 0.15, 0.13, 0.045), C.ember)
                dot(x + 0.16, y + 0.085, 0.028, C.amber, stroke: false)
                fill(rrect(x + 0.06, y - 0.095, 0.20, 0.045, 0.015), C.brown)
            default:   // little book, open
                fill(poly([(x - 0.02, y - 0.16), (x + 0.12, y - 0.11), (x + 0.12, y + 0.08),
                           (x - 0.02, y + 0.03)]), C.cream)
                fill(poly([(x + 0.26, y - 0.16), (x + 0.12, y - 0.11), (x + 0.12, y + 0.08),
                           (x + 0.26, y + 0.03)]), C.cream)
                inkLine((x + 0.015, y - 0.08), (x + 0.09, y - 0.05), 0.55)
                inkLine((x + 0.15, y - 0.05), (x + 0.225, y - 0.08), 0.55)
                star(x + 0.185, y + 0.005, 0.032, C.gold, stroke: false)
            }
            grip()
        }
        func glasses(_ id: String) {
            let gx = pose.gazeX * 0.035, gy = pose.gazeY * 0.025
            for s in [-1.0, 1.0] {
                let cx = s * 0.115 + gx, cy = -0.52 + gy
                seg((cx + s * 0.085, cy - 0.03), (s * 0.30, cy - 0.06), 0.020,
                    id.hasPrefix("cinder") ? C.brown : C.gold)
                switch id {
                case "cinder-amber-glasses":
                    c.fill(ellipse(cx, cy, 0.098, 0.098), with: .color(C.amber.color.opacity(0.38)))
                    c.stroke(ellipse(cx, cy, 0.098, 0.098), with: .color(ink),
                             style: StrokeStyle(lineWidth: line * 1.25))
                case "observatory-reading-glasses":
                    var p = Path(); p.move(to: pt(cx - 0.09, cy + 0.01))
                    p.addQuadCurve(to: pt(cx + 0.09, cy + 0.01), control: pt(cx, cy + 0.20))
                    p.closeSubpath()
                    c.fill(p, with: .color(C.sky.color.opacity(0.22)))
                    c.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: line, lineJoin: .round))
                default:
                    c.stroke(ellipse(cx, cy, 0.088, 0.088), with: .color(ink),
                             style: StrokeStyle(lineWidth: line * 1.15))
                    dot(cx + s * 0.088, cy - 0.05, 0.022, id == "round-brass-glasses" ? C.gold : C.violet)
                }
            }
            curve((-0.035 + gx, -0.545 + gy), (gx, -0.575 + gy), (0.035 + gx, -0.545 + gy),
                  0.018, C.gold)
        }
        func head(_ id: String) {
            switch id {
            case "tidepool-shell-circlet":
                band(0.028, C.gold)
                for s in [-1.0, 1.0] { dot(s * 0.16, -0.65, 0.030, C.white) }
                var p = Path(); p.move(to: pt(0, -0.665))
                p.addCurve(to: pt(-0.085, -0.76), control1: pt(-0.07, -0.68), control2: pt(-0.09, -0.71))
                p.addQuadCurve(to: pt(0, -0.80), control: pt(-0.05, -0.81))
                p.addQuadCurve(to: pt(0.085, -0.76), control: pt(0.05, -0.81))
                p.addCurve(to: pt(0, -0.665), control1: pt(0.09, -0.71), control2: pt(0.07, -0.68))
                p.closeSubpath(); fill(p, C.pink)
                for d in [-0.05, 0.0, 0.05] { inkLine((0, -0.675), (d, -0.775), 0.55) }
                dot(0, -0.66, 0.032, C.white)
            case "honeycrumb-gingham-bow":
                band(0.055, C.rose)
                for x in [-0.18, -0.06, 0.06] { dot(x, -0.675 + abs(x) * 0.18, 0.016, C.cream, stroke: false) }
                bow(0.20, -0.71, 0.105, C.rose, C.cream)
            case "hedgerow-acorn-wreath":
                band(0.035, C.leaf)
                for (x, y, a) in [(-0.23, -0.65, -1.1), (-0.13, -0.71, -0.55), (0.0, -0.73, 0.0),
                                  (0.13, -0.71, 0.55), (0.23, -0.65, 1.1)] {
                    fill(petal(x, y, a, 0.13, 0.05), C.mint)
                }
                for s in [-1.0, 1.0] {
                    fill(ellipse(s * 0.175, -0.665, 0.042, 0.058), C.tan)
                    fill(ellipse(s * 0.175, -0.705, 0.048, 0.028), C.brown)
                }
            case "prism-shard-circlet":
                band(0.028, C.slate)
                crystal(0, -0.76, 0.22, C.violet, C.lilac)
                crystal(-0.13, -0.72, 0.14, C.sky, C.cream)
                crystal(0.13, -0.72, 0.14, C.sky, C.cream)
            case "geargarden-goggles":
                band(0.06, C.brown, y: -0.635)
                for s in [-1.0, 1.0] {
                    dot(s * 0.115, -0.695, 0.098, C.gold)
                    dot(s * 0.115, -0.695, 0.072, C.sky)
                    dot(s * 0.115 - 0.025, -0.72, 0.022, C.white, stroke: false)
                }
                seg((-0.03, -0.695), (0.03, -0.695), 0.035, C.brown)
            case "cinder-knit-headband":
                band(0.105, C.rust, y: -0.60)
                for x in [-0.18, -0.09, 0.0, 0.09, 0.18] {
                    inkLine((x, -0.72 + abs(x) * 0.30), (x + 0.015, -0.645 + abs(x) * 0.30), 0.6)
                }
                dot(0.22, -0.72, 0.065, C.cream)   // pom
            case "mosslight-flower-crown":
                band(0.040, C.leaf)
                for (x, y) in [(-0.24, -0.64), (-0.12, -0.70), (0.0, -0.72),
                               (0.12, -0.70), (0.24, -0.64)] {
                    fill(petal(x, y + 0.03, x * 2.2, 0.10, 0.038), C.mint)
                }
                for (x, y, col) in [(-0.18, -0.69, C.cream), (0.0, -0.74, C.pink),
                                    (0.18, -0.69, C.cream)] {
                    for i in 0..<5 {
                        let a = Double(i) / 5 * 2 * .pi
                        dot(x + cos(a) * 0.042, y + sin(a) * 0.042, 0.036, col)
                    }
                    dot(x, y, 0.028, C.gold)
                }
            case "lantern-moon-circlet":
                band(0.026, C.gold)
                var moon = Path(); moon.move(to: pt(0.045, -0.815))
                moon.addCurve(to: pt(0.045, -0.655), control1: pt(-0.095, -0.80),
                              control2: pt(-0.095, -0.67))
                moon.addCurve(to: pt(0.045, -0.815), control1: pt(-0.012, -0.70),
                              control2: pt(-0.012, -0.77))
                moon.closeSubpath(); fill(moon, C.gold)
                seg((0, -0.66), (0, -0.62), 0.014, C.gold)
                dot(0, -0.60, 0.026, C.teal)
                for s in [-1.0, 1.0] { star(s * 0.17, -0.68, 0.032, C.gold, stroke: false) }
            default: break
            }
        }
    }

    private enum C {
        static func h(_ s: String) -> MolibooRGB { MolibooRGB(hex: s)! }
        static let cream = h("#FFF1D6"), white = h("#FFFFFF"), gold = h("#F2C14E")
        static let rose = h("#E4576B"), pink = h("#F6B8C4"), rust = h("#C65D3B")
        static let ember = h("#F07B3F"), amber = h("#F6B73C"), mustard = h("#E3A72F")
        static let teal = h("#2E8C9E"), sky = h("#8FD0E8"), navy = h("#2C3468")
        static let slate = h("#5B6486"), violet = h("#8B6FD8"), lilac = h("#C9B8FF")
        static let leaf = h("#4E9A63"), mint = h("#8FD6A4"), olive = h("#7A8450")
        static let tan = h("#D9A866"), brown = h("#8A5A36"), ink2 = h("#3A3560")
    }
}

struct MolibooSpriteDressedView: View {
    var look: MolibooSpriteLook
    var pose: MolibooSpritePose = .rest
    var itemIDs: [String] = []
    var drawsShadow: Bool = true
    var body: some View {
        Canvas { ctx, size in
            let u = Double(min(size.width, size.height)) * (itemIDs.isEmpty ? 0.82 : 0.74)  // aura/cape margin
            var c = ctx
            c.translateBy(x: size.width / 2, y: size.height * 0.93)
            if drawsShadow {
                let k = max(0.35, 1 - pose.lift * 1.4)
                c.fill(Path(ellipseIn: CGRect(x: -0.30 * u * k, y: -0.025 * u,
                                              width: 0.60 * u * k, height: 0.07 * u)),
                       with: .color(Color(red: 0.20, green: 0.16, blue: 0.35).opacity(0.16 * k)))
            }
            MolibooSpriteWearablePainter.drawDressed(look, pose: pose, itemIDs: itemIDs, u: u, in: c)
        }
    }
}
